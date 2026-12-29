--[[
  RT Bags: the tidy, what a sort does to the real bags. Stacks combine, special bags fill first, then the normal bags
  from front to back. M.TidyMoves plans from plain data, so it's tested without the game.
]]

local _, ns = ...
local Core, M = ns.Core, ns.RTBags
local Bags = Core.Bags

local MOVES_PER_PASS = 16 -- sent at once, each on slots of its own
local MAX_PASSES = 200 -- in one run
local POLL_SECONDS = 0.1 -- between looks while moves are on their way
local REFUSE_AFTER_SECONDS = 1 -- a move that changed nothing for this long, with nothing locked, counts as refused
local LOCK_TIMEOUT_SECONDS = 5 -- how long an item may stay locked before the run gives up
local SETTLE_SECONDS = 1 -- bag updates this soon after a tidy are its own moves landing

-- An item that is a bag reports the family of what it holds, not of where it fits
local BAG_EQUIP_SLOTS = { INVTYPE_BAG = true, INVTYPE_QUIVER = true }

local GetNow, GetSlotKey, SplitSlotKey = Core.GetNow, M.GetSlotKey, M.SplitSlotKey

--- Reading the bags

local UNKNOWN_ITEM = { max = 1, reagent = false, family = 0 } -- while the game hasn't loaded it: fits nowhere special
local knownItems = {} -- [item ID] = its fit

--- Get what decides where an item fits: its max stack, whether the reagent bag takes it, and its bag family
local function GetFit(itemID)
  local knownItem = knownItems[itemID]
  if knownItem then
    return knownItem
  end

  local info = Core.Item.GetInfo(itemID)
  local maxStack = info and info.stackSize
  -- Not loaded yet, so ask again next time
  if type(maxStack) ~= "number" then
    return UNKNOWN_ITEM
  end

  local family = 0
  if not BAG_EQUIP_SLOTS[info.equipLoc or ""] then
    family = Core.Item.GetFamily(itemID) or 0
  end

  knownItem = { max = maxStack, reagent = info.isReagent and true or false, family = family }
  knownItems[itemID] = knownItem
  return knownItem
end

-- WoW Forever reads a soul bag or a mining bag as a normal one, so a bag that refuses an item is remembered
local refusedBags = {} -- this session, by the bag's spot and item, so one swapped in is read afresh

local function GetBagSessionKey(bag)
  return bag .. ":" .. (Bags.GetBagItemID(bag) or 0)
end

--- Get the bag items that ever refused an item, as saved
local function GetRefusingBagItems()
  local global = M.db and M.db.global
  if not global then
    return {}
  end

  if type(global.refusingBags) ~= "table" then
    global.refusingBags = {}
  end

  return global.refusingBags
end

--- Check whether a bag refused an item, this session or ever
local function IsRefusingBag(bag)
  if refusedBags[GetBagSessionKey(bag)] then
    return true
  end
  local bagItemID = Bags.GetBagItemID(bag)
  return bagItemID ~= nil and GetRefusingBagItems()[bagItemID] == true
end

local function RememberRefusingBag(bag)
  refusedBags[GetBagSessionKey(bag)] = true
  local bagItemID = Bags.GetBagItemID(bag)
  if bagItemID then
    GetRefusingBagItems()[bagItemID] = true
  end
end

--- Forget every bag that refused an item (/rts debug bags reset)
function M.ForgetRefusingBags()
  refusedBags = {}
  if M.db then
    M.db.global.refusingBags = nil
  end
end

--- Read the bags or the bank as they are now: the bags in order, and the items by slot key
function M.ReadTidyState(place)
  local state = { bags = {}, items = {} }
  local read = Bags.Read(place == "bank" and "bank" or "bags", true)
  local tidied = {} -- [bag] = true for one the tidy works on
  for _, bagInfo in ipairs(read.bags) do
    local bag = bagInfo.id
    if not bagInfo.isKeyring and bagInfo.size > 0 then
      local isReagentBag, bagFamily = bagInfo.isReagentBag, 0 -- 0 takes anything
      if IsRefusingBag(bag) then
        bagFamily = Bags.UNKNOWN_FAMILY -- takes nothing
      elseif not isReagentBag then
        bagFamily = Bags.GetBagFamily(bag)
      end

      state.bags[#state.bags + 1] = { id = bag, size = bagInfo.size, reagent = isReagentBag, family = bagFamily }
      tidied[bag] = true
    end
  end

  for _, entry in ipairs(read.entries) do
    if tidied[entry.bag] then
      local itemID = entry.itemID or Core.Item.GetItemID(entry.link) or 0
      local fit = GetFit(itemID)
      state.items[GetSlotKey(entry.bag, entry.slot)] = {
        id = itemID,
        count = entry.count,
        max = fit.max,
        reagent = fit.reagent,
        family = fit.family,
        locked = entry.isLocked,
      }
    end
  end

  return state
end

--- The next moves

--- Check whether two bag families share a kind of bag. Each has a bit per kind, and Lua 5.1 has no bit operations
local function DoFamiliesOverlap(familyA, familyB)
  while familyA > 0 and familyB > 0 do
    -- Both have their lowest bit set
    if familyA % 2 >= 1 and familyB % 2 >= 1 then
      return true
    end

    familyA, familyB = math.floor(familyA / 2), math.floor(familyB / 2) -- the next bit
  end

  return false
end

local function IsSpecial(bag)
  return bag.reagent or bag.family ~= 0
end

--- Check whether a bag takes an item
local function DoesFit(item, bag)
  if bag.reagent then
    return item.reagent
  end
  return bag.family == 0 or DoFamiliesOverlap(item.family, bag.family)
end

--- Plan the next moves, at most limit. No slot is in two of them, so they can all go out at once
function M.TidyMoves(state, blockedMoves, limit)
  blockedMoves, limit = blockedMoves or {}, limit or MOVES_PER_PASS
  local items, moves = state.items, {}
  local inAMove = {} -- [slot key] = true once a move uses it
  --- Add a move. block is the name it's left out under once the game refused it
  local function AddMove(kind, from, to, block)
    inAMove[from], inAMove[to] = true, true
    moves[#moves + 1] = { kind = kind, from = from, to = to, block = block }
  end

  --- Get a slot's item if it can be picked up now
  local function GetMovableItem(slotKey)
    local item = items[slotKey]
    return item and not item.locked and not inAMove[slotKey] and item or nil
  end

  -- The special bags' slots go first, since they fill first
  local specialSlots, normalSlots = {}, {}
  for _, bag in ipairs(state.bags) do
    local slots = IsSpecial(bag) and specialSlots or normalSlots
    for slot = 1, bag.size do
      slots[#slots + 1] = { key = GetSlotKey(bag.id, slot), bag = bag }
    end
  end

  -- 1. Stacks: an item's partial stacks pair up, the last onto the first, the one before it onto the second
  local partialStacks, partialItemIDs = {}, {} -- [item ID] = slot keys, and the IDs in bag order
  for _, slots in ipairs({ specialSlots, normalSlots }) do
    for _, slot in ipairs(slots) do
      local item = items[slot.key]
      if item and not item.locked and item.max > 1 and item.count < item.max then
        if not partialStacks[item.id] then
          partialStacks[item.id] = {}
          partialItemIDs[#partialItemIDs + 1] = item.id
        end

        table.insert(partialStacks[item.id], slot.key)
      end
    end
  end

  for _, itemID in ipairs(partialItemIDs) do
    local stackKeys = partialStacks[itemID]
    for onto = 1, #stackKeys do
      for from = #stackKeys, onto + 1, -1 do
        local ontoKey, fromKey = stackKeys[onto], stackKeys[from]
        local block = "stack:" .. fromKey .. ">" .. ontoKey
        if not inAMove[ontoKey] and not inAMove[fromKey] and not blockedMoves[block] then
          AddMove("stack", fromKey, ontoKey, block)
        end
      end

      if #moves >= limit then
        return moves
      end
    end
  end

  -- 2. Special bags: taken from the back of the normal bags, so their front stays filled
  for index = #normalSlots, 1, -1 do
    local fromKey = normalSlots[index].key
    local item = GetMovableItem(fromKey)
    if item then
      for _, specialSlot in ipairs(specialSlots) do
        local block = "fit:" .. item.id .. ">" .. specialSlot.bag.id
        local isFree = not items[specialSlot.key] and not inAMove[specialSlot.key]
        if isFree and not blockedMoves[block] and DoesFit(item, specialSlot.bag) then
          AddMove("special", fromKey, specialSlot.key, block)
          break
        end
      end

      if #moves >= limit then
        return moves
      end
    end
  end

  -- 3. Packing: the last item of the normal bags goes into their first empty slot, until the two meet
  local frontIndex, backIndex = 1, #normalSlots
  while frontIndex < backIndex and #moves < limit do
    local fromKey, toKey = normalSlots[backIndex].key, normalSlots[frontIndex].key
    if items[toKey] or inAMove[toKey] then
      frontIndex = frontIndex + 1
    elseif not GetMovableItem(fromKey) or blockedMoves["pack:" .. fromKey .. ">" .. toKey] then
      backIndex = backIndex - 1
    else
      AddMove("pack", fromKey, toKey, "pack:" .. fromKey .. ">" .. toKey)
      frontIndex, backIndex = frontIndex + 1, backIndex - 1
    end
  end

  return moves
end

--- A run: send the moves, wait for the game, ask for the next ones

-- The run in progress, one at a time. moved counts the moves that landed, sent has the ones on their way
local run

-- Whether anything changed in the bags / the bank since their last tidy that finished
local changedSinceTidy = { bags = true, bank = true }
local tidyFinishedAt = {} -- when that tidy finished
-- Whose last run the game blocked. Opening them won't tidy again until a run moves something or finishes
local gameBlocks = {}
-- What a special bag refused, so it isn't asked again this session
local refusedFits = {}

--- Check whether a run is going, in those bags or in any
function M.IsTidying(place)
  return run ~= nil and (place == nil or run.where == place)
end

--- Check whether a sort tidies the real bags too
function M.IsTidyOn()
  return M.db.global.tidy ~= false
end

--- Note that the bags changed, so the next sort has something to tidy
function M.OnBagsChanged()
  -- The game doesn't say which bags, so both count, but not a run's own moves landing
  for place in pairs(changedSinceTidy) do
    local finishedAt = tidyFinishedAt[place]
    local isTidysOwnMoves = (run and run.where == place) or (finishedAt and GetNow() - finishedAt < SETTLE_SECONDS)
    if not isTidysOwnMoves then
      changedSinceTidy[place] = true
    end
  end
end

--- Check whether opening those bags should tidy them
function M.NeedsTidy(place)
  return changedSinceTidy[place] and not gameBlocks[place]
end

local function IsCursorHolding()
  if GetCursorInfo then
    return GetCursorInfo() ~= nil
  end
  return CursorHasItem ~= nil and CursorHasItem() or false
end

local mutedErrorLines = false -- true only when a run muted them, since another addon may keep them off

--- Mute the game's red error lines during a run, so the tidy's own refusals don't show
local function MuteErrorLines()
  if mutedErrorLines or not (UIErrorsFrame and UIErrorsFrame.IsEventRegistered) then
    return
  end

  if UIErrorsFrame:IsEventRegistered("UI_ERROR_MESSAGE") then
    UIErrorsFrame:UnregisterEvent("UI_ERROR_MESSAGE")
    mutedErrorLines = true
  end
end

local function RestoreErrorLines()
  if not mutedErrorLines then
    return
  end
  mutedErrorLines = false
  UIErrorsFrame:RegisterEvent("UI_ERROR_MESSAGE")
end

local function IsInCombat()
  return InCombatLockdown ~= nil and InCombatLockdown()
end

--- End the run. stopReason says why it ended early
local function Finish(stopReason)
  local finished = run
  run = nil
  RestoreErrorLines()
  changedSinceTidy[finished.where] = stopReason ~= nil
  if stopReason == "blocked" then
    gameBlocks[finished.where] = true
  end

  if finished.moved > 0 or not stopReason then
    gameBlocks[finished.where] = nil
  end

  if not stopReason then
    tidyFinishedAt[finished.where] = GetNow()
  end

  if finished.onDone then
    finished.onDone({ moved = finished.moved, stopped = stopReason })
  end
end

--- Stop those bags' run without telling anyone (their window closed). Moves already sent still land
function M.StopTidy(place)
  if not M.IsTidying(place) then
    return
  end
  run, changedSinceTidy[place] = nil, true
  RestoreErrorLines()
end

--- Move an item to another slot. False when the game refused it on the spot
local function Send(fromKey, toKey)
  C_Container.PickupContainerItem(SplitSlotKey(fromKey))
  if not IsCursorHolding() then
    return false
  end

  C_Container.PickupContainerItem(SplitSlotKey(toKey))
  if IsCursorHolding() then
    Core.Item.ClearCursor()
    return false
  end

  return true
end

--- Leave a move out for the rest of the run
local function BlockMove(move, gameRefused)
  run.blocked[move.block] = true
  if move.kind == "special" then
    -- That bag isn't asked for the item again this session
    refusedFits[move.block] = true
  elseif move.kind == "pack" and gameRefused then
    -- The bag refused it, so it isn't a normal one after all: nothing goes in it again, ever
    RememberRefusingBag((SplitSlotKey(move.to)))
  end
end

--- Write what's in a slot as text, to tell when it changed
local function GetSlotSignature(state, slotKey)
  local item = state.items[slotKey]
  return item and (item.id .. "x" .. item.count) or ""
end

local function GetCountAt(state, slotKey)
  local item = state.items[slotKey]
  return item and item.count or 0
end

--- Look again in a moment, in case the game sends nothing more
local function LookLater()
  if run.waiting then
    return
  end

  run.waiting = true
  local thisRun = run
  C_Timer.After(
    POLL_SECONDS,
    Core.Guard(M, "sorting your bags", function()
      -- That run ended meanwhile
      if run ~= thisRun then
        return
      end
      run.waiting = false
      M.ContinueTidy()
    end)
  )
end

--- Check whether the moves that were sent are all done: landed, or refused and left out
local function AreSentMovesDone(state)
  local stillWaiting, now = false, GetNow()
  for _, move in ipairs(run.sent) do
    if not move.done then
      local fromItem, toItem = state.items[move.from], state.items[move.to]
      local isChanged = GetSlotSignature(state, move.from) ~= move.fromBefore
        or GetSlotSignature(state, move.to) ~= move.toBefore
      if (fromItem and fromItem.locked) or (toItem and toItem.locked) then
        stillWaiting = true
      elseif isChanged then
        move.done = true
        run.moved = run.moved + 1
        -- The target stack didn't grow: the two swapped places instead of combining
        if move.kind == "stack" and GetCountAt(state, move.to) <= move.toCountBefore then
          BlockMove(move)
        end
      elseif run.gameRefused or now - run.sentAt >= REFUSE_AFTER_SECONDS then
        move.done = true
        BlockMove(move, run.gameRefused)
      else
        stillWaiting = true
      end
    end
  end

  return not stillWaiting
end

--- Take one look: once the sent moves are done, send the next ones, or end the run when there are none
local function Look()
  if IsInCombat() then
    return Finish("combat")
  end

  local state = M.ReadTidyState(run.where)
  if run.sent then
    if not AreSentMovesDone(state) then
      if GetNow() - run.sentAt > LOCK_TIMEOUT_SECONDS then
        return Finish("locked")
      end

      return LookLater()
    end

    run.sent = nil
    -- A normal bag that just refused an item takes nothing from now on, so read the bags again
    if run.gameRefused then
      state = M.ReadTidyState(run.where)
    end
  end

  -- The player picked something up: hands off
  if IsCursorHolding() then
    return Finish("cursor")
  end

  while not run.sent do
    local moves = M.TidyMoves(state, run.blocked, MOVES_PER_PASS)
    if #moves == 0 then
      return Finish()
    end

    if run.passes >= MAX_PASSES then
      return Finish("passes")
    end

    run.passes = run.passes + 1
    local sent, refusedAny = {}, false
    for _, move in ipairs(moves) do
      run.gameBlocked = false
      -- What both slots hold before the move, to tell later whether it landed
      move.fromBefore, move.toBefore = GetSlotSignature(state, move.from), GetSlotSignature(state, move.to)
      move.toCountBefore = GetCountAt(state, move.to)
      if move.kind == "pack" and IsRefusingBag((SplitSlotKey(move.to))) then
        -- Planned before that bag refused another move of this pass, so it isn't sent
        refusedAny = true
      elseif Send(move.from, move.to) then
        sent[#sent + 1] = move
      elseif run.gameBlocked then
        return Finish("blocked") -- the game stopped us, not the bag, so nothing is remembered about it
      else
        BlockMove(move, true)
        refusedAny = true
      end
    end

    if #sent > 0 then
      run.sent, run.sentAt, run.gameRefused = sent, GetNow(), false
    elseif refusedAny then
      state = M.ReadTidyState(run.where) -- all refused on the spot, so plan again from a fresh look
    end
  end

  LookLater()
end

--- Carry on with the run, when an item unlocks, the bags change, or after a short wait
function M.ContinueTidy()
  -- Picking an item up can make the game call this from inside a look
  if not run or run.looking then
    return
  end

  -- Look can end the run, so the flag is cleared on the run it was set on
  local thisRun = run
  thisRun.looking = true
  Look()
  thisRun.looking = false
end

--- Take the game's error line as a no to the sent moves that changed nothing, instead of waiting
function M.OnGameError()
  if not (run and run.sent) then
    return
  end
  run.gameRefused = true
  M.ContinueTidy()
end

--- Note that the game blocked an action. During a look that's the move being sent, whichever addon the game names
function M.OnGameBlocked()
  if run and run.looking then
    run.gameBlocked = true
  end
end

--- Start a run, or return false and why not. onDone gets { moved, stopped }, stopped being nil when it's all tidy
function M.StartTidy(place, onDone)
  if run then
    return false, "busy"
  end

  if IsInCombat() then
    return false, "combat"
  end

  if IsCursorHolding() then
    return false, "holding"
  end

  run = { where = place, onDone = onDone, blocked = {}, passes = 0, moved = 0 }
  for block in pairs(refusedFits) do run.blocked[block] = true end
  MuteErrorLines()
  M.ContinueTidy()
  return true
end
