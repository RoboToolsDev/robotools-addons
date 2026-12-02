-- RoboTools Bags: tidying the real bags (what a sort does before it orders the window).
-- The window is only a view, so on its own a sort never moves an item. A tidy does, three ways at once:
--   1. stacks: partial stacks of the same item are combined, up to the item's max stack;
--   2. special bags: an item that fits the reagent bag or another special bag (soul bag, quiver, herb bag,
--      ...) goes there while it has room;
--   3. packing: the normal bags are filled front to back, so one bag is full before the next one starts.
-- M.TidyMoves works out the next moves from what's in the bags right now (plain data in, moves out, so it's
-- tested without the game). The run sends those, and the moment the game is done with them (their items
-- unlock) asks again, until nothing's left. A move the game refuses (an item a bag won't take, two stacks
-- that won't combine) is left out for the rest of the run, so a run always ends.
-- A sort starts one: the Sort button, and the bags opening when they're set to sort then, if anything in
-- the bags changed since the last tidy (M.NeedsTidy). Never while the bags are open. The bank is tidied the
-- same way, on its own (its bags never mix with the ones you carry), while you're at the banker.
-- global.tidy = false turns it off: a sort then only orders the window.

local _, ns = ...
local Core, M = ns.Core, ns.TSMBags

local MOVES_PER_PASS = 16 -- moves sent at once (each on slots of its own); the next ones wait for these
local MAX_PASSES = 200 -- a run never goes on longer than this
local POLL = 0.1 -- seconds between looks while moves are on their way (the game's own events look sooner)
local REFUSE_AFTER = 1 -- seconds after which a move that changed nothing, with nothing locked, counts as refused
local LOCK_TIMEOUT = 5 -- seconds an item may stay locked before the run gives up
local SETTLE = 1 -- seconds after a tidy in which bag updates are still its own moves landing, not a change

-- Blizzard's equip slots of bags (an item that is a bag reports the family of what it holds, not where it fits)
local BAG_EQUIP = { INVTYPE_BAG = true, INVTYPE_QUIVER = true }

local function Now()
  return GetTime and GetTime() or 0
end

-- ============================================================================
-- Reading the bags
-- ============================================================================

local function SlotKey(bag, slot)
  return bag .. ":" .. slot
end

-- What decides where an item can go: its max stack, whether the reagent bag takes it, and its bag family (a
-- bit per kind of special bag). Remembered per item ID once the game knows the item.
local facts = {}
local function Facts(itemID, link)
  local f = facts[itemID]
  if f then return f end
  if not (C_Item and C_Item.GetItemInfo) then return { max = 1, reagent = false, family = 0 } end
  local info = { C_Item.GetItemInfo(link) } -- 8 = max stack, 9 = equip slot, 17 = is a crafting reagent
  local max = info[8]
  if type(max) ~= "number" then return { max = 1, reagent = false, family = 0 } end -- (not loaded yet: ask again)
  local family = 0
  if not BAG_EQUIP[info[9] or ""] and C_Item.GetItemFamily then family = C_Item.GetItemFamily(itemID) end
  f = { max = max, reagent = info[17] and true or false, family = type(family) == "number" and family or 0 }
  facts[itemID] = f
  return f
end

-- The bags (where = "bags") or the bank's ("bank") as the tidy sees them:
--   bags = { { id, size, reagent = true for the reagent bag, family = its bag family (0 = takes anything) },
--     ... } in bag order (the keyring left out),
--   items = { ["bag:slot"] = { id, count, max, reagent, family, locked } } (an empty slot has none)
function M.TidyState(where)
  local state = { bags = {}, items = {} }
  local bank = where == "bank"
  for _, bag in ipairs(bank and M.BankIDs() or M.BagIDs()) do
    local size = not M.IsKeyring(bag) and C_Container.GetContainerNumSlots(bag) or 0
    if size > 0 then
      local reagent, family = not bank and M.IsReagentBag(bag), 0
      if not reagent and C_Container.GetContainerNumFreeSlots then
        local _, f = C_Container.GetContainerNumFreeSlots(bag)
        family = type(f) == "number" and f or 0
      end
      state.bags[#state.bags + 1] = { id = bag, size = size, reagent = reagent, family = family }
      for slot = 1, size do
        local info = C_Container.GetContainerItemInfo(bag, slot)
        if info and info.hyperlink then
          local itemID = info.itemID or tonumber(info.hyperlink:match("item:(%d+)")) or 0
          local f = Facts(itemID, info.hyperlink)
          state.items[SlotKey(bag, slot)] = { id = itemID, count = info.stackCount or 1, max = f.max,
            reagent = f.reagent, family = f.family, locked = info.isLocked and true or false }
        end
      end
    end
  end
  return state
end

-- ============================================================================
-- The next moves
-- ============================================================================

-- Whether two bag families share a kind of bag (a bitwise "and", worked out in plain arithmetic)
local function Shares(a, b)
  while a > 0 and b > 0 do
    if a % 2 >= 1 and b % 2 >= 1 then return true end
    a, b = math.floor(a / 2), math.floor(b / 2)
  end
  return false
end

local function IsSpecial(bag)
  return bag.reagent or bag.family ~= 0
end

local function Fits(item, bag)
  if bag.reagent then return item.reagent end
  return bag.family == 0 or Shares(item.family, bag.family)
end

-- The next moves for these bags: { { kind = "stack" / "special" / "pack", from = "bag:slot", to = "bag:slot",
-- block = the name this move is left out under once the game refused it }, ... }, at most `limit`, no slot
-- in two of them (so they can all go out at once; what they free up is used by the moves after them).
-- Empty = the bags are tidy. blocked = { [block] = true }.
function M.TidyMoves(state, blocked, limit)
  blocked, limit = blocked or {}, limit or MOVES_PER_PASS
  local items, moves, used = state.items, {}, {}
  local function Add(kind, from, to, block)
    used[from], used[to] = true, true
    moves[#moves + 1] = { kind = kind, from = from, to = to, block = block }
  end
  -- An item that can be picked up now: there, not locked, not in a move already
  local function Free(key)
    local it = items[key]
    return it and not it.locked and not used[key] and it or nil
  end

  -- Every slot, the special bags' first: that's the order things are filled in
  local special, normal = {}, {}
  for _, bag in ipairs(state.bags) do
    local list = IsSpecial(bag) and special or normal
    for slot = 1, bag.size do list[#list + 1] = { key = SlotKey(bag.id, slot), bag = bag } end
  end

  -- 1. Stacks: an item's partial stacks pair up, the last onto the first, the one before it onto the second
  local partial, ids = {}, {}
  for _, list in ipairs({ special, normal }) do
    for _, s in ipairs(list) do
      local it = items[s.key]
      if it and not it.locked and it.max > 1 and it.count < it.max then
        if not partial[it.id] then
          partial[it.id] = {}
          ids[#ids + 1] = it.id
        end
        table.insert(partial[it.id], s.key)
      end
    end
  end
  for _, id in ipairs(ids) do
    local keys = partial[id]
    for i = 1, #keys do
      for j = #keys, i + 1, -1 do
        local block = "stack:" .. keys[j] .. ">" .. keys[i]
        if not used[keys[i]] and not used[keys[j]] and not blocked[block] then
          Add("stack", keys[j], keys[i], block)
        end
      end
      if #moves >= limit then return moves end
    end
  end

  -- 2. Special bags: what fits one goes to its first free slot (from the back of the normal bags, so their
  -- front stays filled)
  for j = #normal, 1, -1 do
    local it = Free(normal[j].key)
    if it then
      for _, s in ipairs(special) do
        local block = "fit:" .. it.id .. ">" .. s.bag.id
        if not items[s.key] and not used[s.key] and not blocked[block] and Fits(it, s.bag) then
          Add("special", normal[j].key, s.key, block)
          break
        end
      end
      if #moves >= limit then return moves end
    end
  end

  -- 3. Packing: the last item of the normal bags goes into their first empty slot, until the two meet
  local i, j = 1, #normal
  while i < j and #moves < limit do
    local from, to = normal[j].key, normal[i].key
    if items[to] or used[to] then
      i = i + 1
    elseif not Free(from) or blocked["pack:" .. from .. ">" .. to] then
      j = j - 1
    else
      Add("pack", from, to, "pack:" .. from .. ">" .. to)
      i, j = i + 1, j - 1
    end
  end
  return moves
end

-- ============================================================================
-- A run: send the moves, wait for the game, ask for the next ones
-- ============================================================================

-- One run at a time, for the bags or for the bank (`where`, a window's key: "bags" / "bank"). The run in
-- progress: { where, onDone, blocked, passes, moved, sent = the moves on their way, sentAt, waiting }
local run
local touched = { bags = true, bank = true } -- whether anything changed there since its last tidy that finished
local settledAt = {} -- when that tidy finished
local wontFit = {} -- "fit:" blocks from earlier runs: a bag that refused an item isn't asked again this session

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
  for where in pairs(touched) do
    local own = (run and run.where == where) or (settledAt[where] and Now() - settledAt[where] < SETTLE)
    if not own then touched[where] = true end
  end
end

-- Whether anything changed in those bags since their last tidy that finished
function M.NeedsTidy(where)
  return touched[where]
end

local function Holding()
  if GetCursorInfo then return GetCursorInfo() ~= nil end
  return CursorHasItem ~= nil and CursorHasItem() or false
end

local function Finish(stopped)
  local done = run
  run = nil
  if not stopped then touched[done.where], settledAt[done.where] = false, Now() end
  if done.onDone then done.onDone({ moved = done.moved, stopped = stopped }) end
end

-- Stops those bags' run without telling anyone (their window closed). Moves already sent still land; the
-- rest waits for the next sort.
function M.StopTidy(where)
  if not M.IsTidying(where) then return end
  run, touched[where] = nil, true
end

-- Sends one move. False when the game refused it on the spot (the item is back where it was).
local function Send(from, to)
  local fromBag, fromSlot = from:match("^(-?%d+):(%d+)$")
  local toBag, toSlot = to:match("^(-?%d+):(%d+)$")
  C_Container.PickupContainerItem(tonumber(fromBag), tonumber(fromSlot))
  if not Holding() then return false end
  C_Container.PickupContainerItem(tonumber(toBag), tonumber(toSlot))
  if Holding() then
    ClearCursor()
    return false
  end
  return true
end

local function Block(block)
  run.blocked[block] = true
  if block:sub(1, 4) == "fit:" then wontFit[block] = true end
end

local function Signature(state, key)
  local it = state.items[key]
  return it and (it.id .. "x" .. it.count) or ""
end

local function CountAt(state, key)
  local it = state.items[key]
  return it and it.count or 0
end

-- Looks again in a moment, in case the game sends nothing more (one wait at a time)
local function LookLater()
  if run.waiting then return end
  run.waiting = true
  local mine = run
  C_Timer.After(POLL, Core.Guard(M, "sorting your bags", function()
    if run ~= mine then return end
    run.waiting = false
    M.TidyCheck()
  end))
end

-- Whether the moves that were sent are all done. One that landed counts; one that changed nothing with
-- nothing locked is given a moment, then left out for the rest of the run. Two stacks that swapped places
-- instead of combining are left out too.
local function SentDone(state)
  local waiting, now = false, Now()
  for _, m in ipairs(run.sent) do
    if not m.done then
      local a, b = state.items[m.from], state.items[m.to]
      if (a and a.locked) or (b and b.locked) then
        waiting = true
      elseif Signature(state, m.from) ~= m.fromWas or Signature(state, m.to) ~= m.toWas then
        m.done = true
        run.moved = run.moved + 1
        if m.kind == "stack" and CountAt(state, m.to) <= m.toCount then Block(m.block) end
      elseif now - run.sentAt >= REFUSE_AFTER then
        m.done = true
        Block(m.block)
      else
        waiting = true
      end
    end
  end
  return not waiting
end

-- One look at the bags during a run. Once the moves that were sent are done, the next ones go out. Nothing
-- left to move ends the run.
local function Look()
  local state = M.TidyState(run.where)
  if run.sent then
    if not SentDone(state) then
      if Now() - run.sentAt > LOCK_TIMEOUT then return Finish("locked") end
      return LookLater()
    end
    run.sent = nil
  end
  if Holding() then return Finish("cursor") end -- (the player picked something up: hands off)
  while not run.sent do
    local moves = M.TidyMoves(state, run.blocked, MOVES_PER_PASS)
    if #moves == 0 then return Finish() end
    if run.passes >= MAX_PASSES then return Finish("passes") end
    run.passes = run.passes + 1
    local sent = {}
    for _, m in ipairs(moves) do
      m.fromWas, m.toWas, m.toCount = Signature(state, m.from), Signature(state, m.to), CountAt(state, m.to)
      if Send(m.from, m.to) then sent[#sent + 1] = m else Block(m.block) end
    end
    if #sent > 0 then run.sent, run.sentAt = sent, Now() end -- (all refused on the spot: plan again right away)
  end
  LookLater()
end

-- Called when the game unlocks an item or updates the bags, and after the short wait above. Does nothing
-- outside a run, or from inside a look (picking an item up can make the game say so right then).
function M.TidyCheck()
  if not run or run.looking then return end
  local mine = run
  mine.looking = true
  Look()
  mine.looking = false
end

-- Starts a run for the bags or the bank. onDone({ moved = how many moves landed, stopped = nil when they're
-- tidy, else "locked" (an item stayed locked), "cursor" (the player picked something up) or "passes" (it
-- went on too long) }) runs when it ends, right away when there's nothing to move. Returns false when it
-- can't start: + "busy" while another run is going, + "holding" while the player holds an item.
function M.StartTidy(where, onDone)
  if run then return false, "busy" end
  if Holding() then return false, "holding" end
  run = { where = where, onDone = onDone, blocked = {}, passes = 0, moved = 0 }
  for block in pairs(wontFit) do run.blocked[block] = true end
  M.TidyCheck()
  return true
end
