-- RT Bags: tidying the real bags (what a sort does before it orders the window).
-- The window is only a view, so on its own a sort never moves an item. A tidy does, three ways at once:
--   1. stacks: partial stacks of the same item are combined, up to the item's max stack;
--   2. special bags: an item that fits the reagent bag or another special bag (soul bag, quiver, herb bag,
--      ...) goes there while it has room;
--   3. packing: the normal bags are filled front to back, so one bag is full before the next one starts.
-- M.TidyMoves works out the next moves from what's in the bags right now (plain data in, moves out, so it's
-- tested without the game). The run sends those, and the moment the game is done with them (their items
-- unlock) asks again, until nothing's left. A move the game refuses (an item a bag won't take, two stacks
-- that won't combine) is left out for the rest of the run, so a run always ends. A bag that read as normal
-- but refused an item is remembered for good (global.refusingBags, by its bag item), so it costs one error
-- line ever, not one on every sort. The game may refuse on the spot (the item stays on the cursor) or a moment
-- later with its red error line; that line tells the run right away, so it doesn't sit out a wait. While a run
-- is going, the game's red error lines are muted (the tidy's own refusals would spam them); they come back the
-- moment it ends.
-- (WoW Forever reads a warlock's soul bag, and a mining bag, as normal bags: robotools-addons#4.)
-- A sort starts one: the Sort button, and the bags opening when they're set to sort then, if anything in
-- the bags changed since the last tidy (M.NeedsTidy). Never while the bags are open. The bank is tidied the
-- same way, on its own (its bags never mix with the ones you carry), while you're at the banker.
-- Never in combat: the game blocks the moves then. A run that meets combat stops there, and the next opening sorts. One
-- the game blocks outside combat stops too, and those bags sort only from the Sort button until a sort gets through.
-- global.tidy = false turns it off: a sort then only orders the window.
--
-- Words used below: a slot key is "bag:slot" (one bag slot); `where` is which bags a tidy works on, "bags"
-- (the ones you carry) or "bank".

local _, ns = ...
local Core, M = ns.Core, ns.RTBags
local Bags = Core.Bags

local MOVES_PER_PASS = 16 -- moves sent at once (each on slots of its own); the next ones wait for these
local MAX_PASSES = 200 -- a run never goes on longer than this
local POLL_SECONDS = 0.1 -- between looks while moves are on their way (the game's own events look sooner)
local REFUSE_AFTER_SECONDS = 1 -- a move that changed nothing for this long, with nothing locked, counts as refused
local LOCK_TIMEOUT_SECONDS = 5 -- how long an item may stay locked before the run gives up
local SETTLE_SECONDS = 1 -- after a tidy, bag updates this soon are still its own moves landing, not a change

-- Blizzard's equip slots of bags (an item that is a bag reports the family of what it holds, not where it fits)
local BAG_EQUIP_SLOTS = { INVTYPE_BAG = true, INVTYPE_QUIVER = true }

local Now, SlotKey, BagAndSlot = Core.Now, M.SlotKey, M.BagAndSlot

-- ============================================================================
-- Reading the bags
-- ============================================================================

-- What decides where an item can go, its fit: { max = its max stack, reagent = whether the reagent bag takes it,
-- family = its bag family (a bit per kind of special bag it fits) }, from the core's item info (Core.Item.Info,
-- Core.Item.Family). Remembered per item ID once the game knows the item.
local UNKNOWN_ITEM = { max = 1, reagent = false, family = 0 } -- until then: treated as fitting nowhere special
local knownItems = {}
local function FitOf(itemID)
  local known = knownItems[itemID]
  if known then return known end
  local info = Core.Item.Info(itemID)
  local maxStack = info and info.stackSize
  if type(maxStack) ~= "number" then return UNKNOWN_ITEM end -- (not loaded yet: ask again)
  local family = 0
  if not BAG_EQUIP_SLOTS[info.equipLoc or ""] then family = Core.Item.Family(itemID) or 0 end
  known = { max = maxStack, reagent = info.isReagent and true or false, family = family }
  knownItems[itemID] = known
  return known
end

-- Bags that refused an item while they read as normal bags (taking anything), so the game must know better:
-- nothing is put in them again. This session: keyed by the container and the bag item in it, so a bag swapped
-- into that spot is read afresh. For good: the bag item itself (global.refusingBags), wherever it's worn.
local refusedBags = {}
local function BagSessionKey(bag)
  return bag .. ":" .. (Bags.BagItemID(bag) or 0)
end

local function RefusingBagItems()
  local global = M.db and M.db.global
  if not global then return {} end
  if type(global.refusingBags) ~= "table" then global.refusingBags = {} end
  return global.refusingBags
end

-- Whether a bag refused an item it read as taking (this session, or its bag item ever)
local function IsRefusingBag(bag)
  if refusedBags[BagSessionKey(bag)] then return true end
  local bagItemID = Bags.BagItemID(bag)
  return bagItemID ~= nil and RefusingBagItems()[bagItemID] == true
end

local function RememberRefusingBag(bag)
  refusedBags[BagSessionKey(bag)] = true
  local bagItemID = Bags.BagItemID(bag)
  if bagItemID then RefusingBagItems()[bagItemID] = true end
end

-- Forgets every bag that refused an item (/rts debug bags reset), so the tidy uses them again
function M.ForgetRefusingBags()
  refusedBags = {}
  if M.db then M.db.global.refusingBags = nil end
end

-- The bags (where = "bags") or the bank's ("bank") as the tidy sees them:
--   bags = { { id, size, reagent = true for the reagent bag, family = its bag family (0 = takes anything,
--     Core.Bags.UNKNOWN_FAMILY = takes nothing from the tidy) },
--     ... } in bag order (the keyring left out),
--   items = { ["bag:slot"] = { id, count, max, reagent, family, locked } } (an empty slot has none)
-- Read fresh from the core's walk (Core.Bags.Read, every bag walked now) each time: the run asks again as its moves
-- land.
function M.TidyState(where)
  local state = { bags = {}, items = {} }
  local read = Bags.Read(where == "bank" and "bank" or "bags", true)
  local tidied = {} -- [bag] = true for a bag the tidy works on
  for _, bagInfo in ipairs(read.bags) do
    local bag = bagInfo.id
    if not bagInfo.isKeyring and bagInfo.size > 0 then
      local isReagentBag, bagFamily = bagInfo.isReagentBag, 0
      if IsRefusingBag(bag) then
        bagFamily = Bags.UNKNOWN_FAMILY -- (it refused an item while read as a normal bag: nothing goes in it now)
      elseif not isReagentBag then
        bagFamily = Bags.BagFamily(bag)
      end
      state.bags[#state.bags + 1] = { id = bag, size = bagInfo.size, reagent = isReagentBag, family = bagFamily }
      tidied[bag] = true
    end
  end
  for _, entry in ipairs(read.entries) do
    if tidied[entry.bag] then
      local itemID = entry.itemID or Core.Item.ItemID(entry.link) or 0
      local fit = FitOf(itemID)
      state.items[SlotKey(entry.bag, entry.slot)] = { id = itemID, count = entry.count, max = fit.max,
        reagent = fit.reagent, family = fit.family, locked = entry.isLocked }
    end
  end
  return state
end

-- ============================================================================
-- The next moves
-- ============================================================================

-- Whether two bag families share a kind of bag (a bitwise "and", worked out in plain arithmetic: Lua 5.1 has
-- no bit operations of its own). Each family is a number with one bit per kind of special bag.
local function FamiliesOverlap(familyA, familyB)
  while familyA > 0 and familyB > 0 do
    if familyA % 2 >= 1 and familyB % 2 >= 1 then return true end -- (both have their lowest bit set)
    familyA, familyB = math.floor(familyA / 2), math.floor(familyB / 2) -- (on to the next bit)
  end
  return false
end

local function IsSpecial(bag)
  return bag.reagent or bag.family ~= 0
end

-- Whether a bag takes an item
local function Fits(item, bag)
  if bag.reagent then return item.reagent end
  return bag.family == 0 or FamiliesOverlap(item.family, bag.family)
end

-- The next moves for these bags: { { kind = "stack" / "special" / "pack", from = "bag:slot", to = "bag:slot",
-- block = the name this move is left out under once the game refused it }, ... }, at most `limit`, no slot
-- in two of them (so they can all go out at once; what they free up is used by the moves after them).
-- Empty = the bags are tidy. blocked = { [block] = true }.
function M.TidyMoves(state, blocked, limit)
  blocked, limit = blocked or {}, limit or MOVES_PER_PASS
  local items, moves = state.items, {}
  local inAMove = {} -- slot key -> true once a move uses that slot
  local function AddMove(kind, from, to, block)
    inAMove[from], inAMove[to] = true, true
    moves[#moves + 1] = { kind = kind, from = from, to = to, block = block }
  end
  -- The item in a slot if it can be picked up now: there, not locked, not in a move already (else nil)
  local function MovableItem(slotKey)
    local item = items[slotKey]
    return item and not item.locked and not inAMove[slotKey] and item or nil
  end

  -- Every slot as { key, bag }, the special bags' first: that's the order things are filled in
  local specialSlots, normalSlots = {}, {}
  for _, bag in ipairs(state.bags) do
    local slots = IsSpecial(bag) and specialSlots or normalSlots
    for slot = 1, bag.size do slots[#slots + 1] = { key = SlotKey(bag.id, slot), bag = bag } end
  end

  -- 1. Stacks: an item's partial stacks pair up, the last onto the first, the one before it onto the second
  local partialStacks, partialItemIDs = {}, {} -- item ID -> its partial stacks' slot keys; the IDs in bag order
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
        if not inAMove[ontoKey] and not inAMove[fromKey] and not blocked[block] then
          AddMove("stack", fromKey, ontoKey, block)
        end
      end
      if #moves >= limit then return moves end
    end
  end

  -- 2. Special bags: what fits one goes to its first free slot (from the back of the normal bags, so their
  -- front stays filled)
  for index = #normalSlots, 1, -1 do
    local fromKey = normalSlots[index].key
    local item = MovableItem(fromKey)
    if item then
      for _, specialSlot in ipairs(specialSlots) do
        local block = "fit:" .. item.id .. ">" .. specialSlot.bag.id
        local isFree = not items[specialSlot.key] and not inAMove[specialSlot.key]
        if isFree and not blocked[block] and Fits(item, specialSlot.bag) then
          AddMove("special", fromKey, specialSlot.key, block)
          break
        end
      end
      if #moves >= limit then return moves end
    end
  end

  -- 3. Packing: the last item of the normal bags goes into their first empty slot, until the two meet
  local front, back = 1, #normalSlots -- front looks for an empty slot, back for an item to put in it
  while front < back and #moves < limit do
    local fromKey, toKey = normalSlots[back].key, normalSlots[front].key
    if items[toKey] or inAMove[toKey] then
      front = front + 1
    elseif not MovableItem(fromKey) or blocked["pack:" .. fromKey .. ">" .. toKey] then
      back = back - 1
    else
      AddMove("pack", fromKey, toKey, "pack:" .. fromKey .. ">" .. toKey)
      front, back = front + 1, back - 1
    end
  end
  return moves
end

-- ============================================================================
-- A run: send the moves, wait for the game, ask for the next ones
-- ============================================================================

-- One run at a time, for the bags or for the bank. The run in progress: { where, onDone, blocked, passes,
-- moved = how many moves landed, sent = the moves on their way, sentAt = when they went out, waiting = a
-- later look is already booked, looking = a look is going on right now, gameBlocked = the game blocked a move }
local run
-- Whether anything changed in the bags / the bank since their last tidy that finished
local changedSinceTidy = { bags = true, bank = true }
local tidyFinishedAt = {} -- when that tidy finished
-- The bags whose last run the game blocked: opening them would only be blocked again, every time
local gameBlocks = {}
-- "fit:" blocks from earlier runs: a bag that refused an item isn't asked again this session
local refusedFits = {}

-- Whether a run is going (where = only one for those bags)
function M.IsTidying(where)
  return run ~= nil and (where == nil or run.where == where)
end

-- Whether a sort tidies the real bags and bank: a setting, on unless the player turned it off
function M.TidyOn()
  return M.db.global.tidy ~= false
end

-- The game says the bags changed (loot, a sale, a split stack, a bank move, ...): the next sort has
-- something to tidy. The game doesn't say which bags, so both count, except the ones a run is working on or
-- has just finished: those updates are its own moves landing.
function M.BagsChanged()
  for where in pairs(changedSinceTidy) do
    local finishedAt = tidyFinishedAt[where]
    local isTidysOwnMoves = (run and run.where == where) or (finishedAt and Now() - finishedAt < SETTLE_SECONDS)
    if not isTidysOwnMoves then changedSinceTidy[where] = true end
  end
end

-- Whether opening those bags should tidy them: something changed since their last tidy that finished, and the game
-- didn't block their last run
function M.NeedsTidy(where)
  return changedSinceTidy[where] and not gameBlocks[where]
end

-- Whether the player's cursor is holding something
local function CursorIsHolding()
  if GetCursorInfo then return GetCursorInfo() ~= nil end
  return CursorHasItem ~= nil and CursorHasItem() or false
end

-- The game's red error lines ("That item doesn't go in that container") while a run is going: muted, so the
-- tidy's own refusals don't spam them, and back the moment it ends. Only put back if the run muted them (another
-- addon may keep them off).
local mutedErrorLines = false
local function MuteErrorLines()
  if mutedErrorLines or not (UIErrorsFrame and UIErrorsFrame.IsEventRegistered) then return end
  if UIErrorsFrame:IsEventRegistered("UI_ERROR_MESSAGE") then
    UIErrorsFrame:UnregisterEvent("UI_ERROR_MESSAGE")
    mutedErrorLines = true
  end
end

local function RestoreErrorLines()
  if not mutedErrorLines then return end
  mutedErrorLines = false
  UIErrorsFrame:RegisterEvent("UI_ERROR_MESSAGE")
end

-- Whether the player is in combat
local function InCombat()
  return InCombatLockdown ~= nil and InCombatLockdown()
end

-- Ends the run. stopped = why it ended early (nil when the bags are tidy).
local function Finish(stopped)
  local finished = run
  run = nil
  RestoreErrorLines()
  changedSinceTidy[finished.where] = stopped ~= nil
  if stopped == "blocked" then gameBlocks[finished.where] = true end
  if finished.moved > 0 or not stopped then gameBlocks[finished.where] = nil end
  if not stopped then tidyFinishedAt[finished.where] = Now() end
  if finished.onDone then finished.onDone({ moved = finished.moved, stopped = stopped }) end
end

-- Stops those bags' run without telling anyone (their window closed). Moves already sent still land; the
-- rest waits for the next sort.
function M.StopTidy(where)
  if not M.IsTidying(where) then return end
  run, changedSinceTidy[where] = nil, true
  RestoreErrorLines()
end

-- Sends one move: picks the item up, then puts it down on the other slot. False when the game refused it on
-- the spot (the item is back where it was).
local function Send(fromKey, toKey)
  C_Container.PickupContainerItem(BagAndSlot(fromKey))
  if not CursorIsHolding() then return false end
  C_Container.PickupContainerItem(BagAndSlot(toKey))
  if CursorIsHolding() then
    Core.Item.ClearCursor()
    return false
  end
  return true
end

-- Leaves a move out for the rest of the run. A special bag that won't take an item isn't asked for it again
-- this session. A bag that the game said refused a pack move (on the spot: the item stayed on the cursor; or
-- with its error line) isn't a normal bag, whatever it read as: nothing goes in it again, ever.
local function Block(move, gameRefused)
  run.blocked[move.block] = true
  if move.kind == "special" then
    refusedFits[move.block] = true
  elseif move.kind == "pack" and gameRefused then
    RememberRefusingBag((BagAndSlot(move.to)))
  end
end

-- What's in a slot, as text ("<item ID>x<count>", "" when it's empty): two looks that differ mean it changed
local function SlotSignature(state, slotKey)
  local item = state.items[slotKey]
  return item and (item.id .. "x" .. item.count) or ""
end

local function CountAt(state, slotKey)
  local item = state.items[slotKey]
  return item and item.count or 0
end

-- Looks again in a moment, in case the game sends nothing more (one wait at a time)
local function LookLater()
  if run.waiting then return end
  run.waiting = true
  local thisRun = run
  C_Timer.After(POLL_SECONDS, Core.Guard(M, "sorting your bags", function()
    if run ~= thisRun then return end -- (that run ended meanwhile)
    run.waiting = false
    M.TidyCheck()
  end))
end

-- Whether the moves that were sent are all done. One that landed counts; one that changed nothing with
-- nothing locked is given a moment, then left out for the rest of the run, right away once the game said no
-- with an error line (run.gameRefused). Two stacks that swapped places instead of combining are left out too.
local function SentDone(state)
  local stillWaiting, now = false, Now()
  for _, move in ipairs(run.sent) do
    if not move.done then
      local fromItem, toItem = state.items[move.from], state.items[move.to]
      local changed = SlotSignature(state, move.from) ~= move.fromBefore
        or SlotSignature(state, move.to) ~= move.toBefore
      if (fromItem and fromItem.locked) or (toItem and toItem.locked) then
        stillWaiting = true
      elseif changed then
        move.done = true
        run.moved = run.moved + 1
        -- (a stack move that didn't make the target stack bigger: the two just swapped places)
        if move.kind == "stack" and CountAt(state, move.to) <= move.toCountBefore then Block(move) end
      elseif run.gameRefused or now - run.sentAt >= REFUSE_AFTER_SECONDS then
        move.done = true
        Block(move, run.gameRefused)
      else
        stillWaiting = true
      end
    end
  end
  return not stillWaiting
end

-- One look at the bags during a run. Once the moves that were sent are done, the next ones go out. Nothing
-- left to move ends the run.
local function Look()
  if InCombat() then return Finish("combat") end -- (moves already sent still land)
  local state = M.TidyState(run.where)
  if run.sent then
    if not SentDone(state) then
      if Now() - run.sentAt > LOCK_TIMEOUT_SECONDS then return Finish("locked") end
      return LookLater()
    end
    run.sent = nil
    if run.gameRefused then state = M.TidyState(run.where) end -- (a bag it refused may read differently now)
  end
  if CursorIsHolding() then return Finish("cursor") end -- (the player picked something up: hands off)
  while not run.sent do
    local moves = M.TidyMoves(state, run.blocked, MOVES_PER_PASS)
    if #moves == 0 then return Finish() end
    if run.passes >= MAX_PASSES then return Finish("passes") end
    run.passes = run.passes + 1
    local sent, refusedAny = {}, false
    for _, move in ipairs(moves) do
      run.gameBlocked = false
      -- (what both slots hold before the move, to tell later whether it landed)
      move.fromBefore, move.toBefore = SlotSignature(state, move.from), SlotSignature(state, move.to)
      move.toCountBefore = CountAt(state, move.to)
      if move.kind == "pack" and IsRefusingBag((BagAndSlot(move.to))) then
        -- (that bag refused a move of this pass already: this one, planned before that, isn't sent, and the next
        -- plan leaves the bag out)
        refusedAny = true
      elseif Send(move.from, move.to) then
        sent[#sent + 1] = move
      elseif run.gameBlocked then
        return Finish("blocked") -- (the game stopped us, the bag didn't: nothing is remembered about it)
      else
        Block(move, true)
        refusedAny = true
      end
    end
    if #sent > 0 then
      run.sent, run.sentAt, run.gameRefused = sent, Now(), false
    elseif refusedAny then
      state = M.TidyState(run.where) -- (all refused on the spot: plan again right away, from a fresh look)
    end
  end
  LookLater()
end

-- Called when the game unlocks an item or updates the bags, and after the short wait above. Does nothing
-- outside a run, or from inside a look (picking an item up can make the game say so right then).
function M.TidyCheck()
  if not run or run.looking then return end
  local thisRun = run -- (Look can end the run: the flag is cleared on the run it was set on)
  thisRun.looking = true
  Look()
  thisRun.looking = false
end

-- The game showed an error line. During a run, with moves on their way, that's the game refusing one of
-- them: the ones that changed nothing are left out now, instead of after a wait.
function M.OnGameError()
  if not (run and run.sent) then return end
  run.gameRefused = true
  M.TidyCheck()
end

-- The game blocked an addon's action (it says so from inside the call): during a look that's the move being sent,
-- whichever addon the game names
function M.OnGameBlocked()
  if run and run.looking then run.gameBlocked = true end
end

-- Starts a run for the bags or the bank. onDone({ moved = how many moves landed, stopped = nil when they're
-- tidy, else "locked" (an item stayed locked), "cursor" (the player picked something up), "combat" (a fight began),
-- "blocked" (the game blocked a move) or "passes" (it went on too long) }) runs when it ends, right away when there's
-- nothing to move. Returns false when it can't start: + "busy" while another run is going, + "combat" in combat,
-- + "holding" while the player holds an item.
function M.StartTidy(where, onDone)
  if run then return false, "busy" end
  if InCombat() then return false, "combat" end
  if CursorIsHolding() then return false, "holding" end
  run = { where = where, onDone = onDone, blocked = {}, passes = 0, moved = 0 }
  for block in pairs(refusedFits) do run.blocked[block] = true end
  MuteErrorLines()
  M.TidyCheck()
  return true
end
