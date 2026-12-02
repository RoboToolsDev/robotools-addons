-- RoboTools Bags: tidying the real bags (what the Sort button does before it orders the window).
-- The window is only a view, so on its own a sort never moves an item. A tidy does, in three steps:
--   1. stacks: partial stacks of the same item are combined, up to the item's max stack;
--   2. special bags: an item that fits the reagent bag or another special bag (soul bag, quiver, herb bag,
--      ...) goes there while it has room;
--   3. packing: the normal bags are filled front to back, so one bag is full before the next one starts.
-- M.TidyMoves works out the next few moves from what's in the bags right now (plain data in, moves out, so
-- it's tested without the game). The run sends those, waits for the game to finish them, and asks again
-- until nothing's left. A move the game refuses (an item a bag won't take, two stacks that won't combine) is
-- left out for the rest of the run, so a run always ends.
-- A sort starts one: the Sort button, and the bags opening when they're set to sort then. Never while the
-- bags are open, and only for the bags (the bank is ordered, not tidied). global.tidy = false turns it off:
-- a sort then only orders the window, like before.

local _, ns = ...
local Core, M = ns.Core, ns.TSMBags

local MOVES_PER_PASS = 8 -- moves sent at once (each on slots of its own); the next ones wait for these
local MAX_PASSES = 200 -- a run never goes on longer than this
local STEP_TIMEOUT = 1 -- seconds to wait for the game's bag update before looking anyway (a refused move sends none)
local LOCK_TIMEOUT = 5 -- seconds an item may stay locked before the run gives up

-- Blizzard's equip slots of bags (an item that is a bag reports the family of what it holds, not where it fits)
local BAG_EQUIP = { INVTYPE_BAG = true, INVTYPE_QUIVER = true }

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

-- The bags as the tidy sees them:
--   bags = { { id, size, reagent = true for the reagent bag, family = its bag family (0 = takes anything) },
--     ... } in bag order (the keyring left out),
--   items = { ["bag:slot"] = { id, count, max, reagent, family, locked } } (an empty slot has none)
function M.TidyState()
  local state = { bags = {}, items = {} }
  for _, bag in ipairs(M.BagIDs()) do
    local size = not M.IsKeyring(bag) and C_Container.GetContainerNumSlots(bag) or 0
    if size > 0 then
      local reagent, family = M.IsReagentBag(bag), 0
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
-- in two of them. One step at a time: while stacks can be combined only those, then only moves into
-- special bags, then the packing. Empty = the bags are tidy. blocked = { [block] = true }.
function M.TidyMoves(state, blocked, limit)
  blocked, limit = blocked or {}, limit or MOVES_PER_PASS
  local items, moves = state.items, {}
  local function Add(kind, from, to, block)
    moves[#moves + 1] = { kind = kind, from = from, to = to, block = block }
  end

  -- Every slot, the special bags' first: that's the order things are filled in
  local special, normal = {}, {}
  for _, bag in ipairs(state.bags) do
    local list = IsSpecial(bag) and special or normal
    for slot = 1, bag.size do list[#list + 1] = { key = SlotKey(bag.id, slot), bag = bag } end
  end

  -- 1. Stacks: the last partial stack of an item goes onto its first one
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
    local keys, found = partial[id], false
    for i = 1, #keys - 1 do
      for j = #keys, i + 1, -1 do
        local block = "stack:" .. keys[j] .. ">" .. keys[i]
        if not found and not blocked[block] then
          Add("stack", keys[j], keys[i], block)
          found = true
        end
      end
    end
    if #moves >= limit then return moves end
  end
  if #moves > 0 then return moves end

  -- 2. Special bags: what fits one goes to its first free slot (from the back of the normal bags, so their
  -- front stays filled)
  local given = {}
  for j = #normal, 1, -1 do
    local it = items[normal[j].key]
    if it and not it.locked then
      for _, s in ipairs(special) do
        local block = "fit:" .. it.id .. ">" .. s.bag.id
        if not items[s.key] and not given[s.key] and not blocked[block] and Fits(it, s.bag) then
          given[s.key] = true
          Add("special", normal[j].key, s.key, block)
          break
        end
      end
      if #moves >= limit then return moves end
    end
  end
  if #moves > 0 then return moves end

  -- 3. Packing: the last item of the normal bags goes into their first empty slot, until the two meet
  local i, j = 1, #normal
  while i < j and #moves < limit do
    local it = items[normal[j].key]
    local block = "pack:" .. normal[j].key .. ">" .. normal[i].key
    if items[normal[i].key] then
      i = i + 1
    elseif not it or it.locked or blocked[block] then
      j = j - 1
    else
      Add("pack", normal[j].key, normal[i].key, block)
      i, j = i + 1, j - 1
    end
  end
  return moves
end

-- ============================================================================
-- A run: send a few moves, wait for the game, ask for the next ones
-- ============================================================================

local run -- the run in progress: { onDone, blocked, passes, moved, sent = the moves being waited for, sentAt, wait }

function M.IsTidying()
  return run ~= nil
end

local function Holding()
  if GetCursorInfo then return GetCursorInfo() ~= nil end
  return CursorHasItem ~= nil and CursorHasItem() or false
end

-- Whether the Sort button tidies the real bags: a setting, on unless the player turned it off
function M.TidyOn()
  return M.db.global.tidy ~= false
end

local function Finish(stopped)
  local done = run
  run = nil
  if done and done.onDone then done.onDone({ moved = done.moved, stopped = stopped }) end
end

-- Stops a run without telling anyone (the bags closed). Moves already sent still land.
function M.StopTidy()
  run = nil
end

local function Send(from, to)
  local fromBag, fromSlot = from:match("^(-?%d+):(%d+)$")
  local toBag, toSlot = to:match("^(-?%d+):(%d+)$")
  C_Container.PickupContainerItem(tonumber(fromBag), tonumber(fromSlot))
  if Holding() then C_Container.PickupContainerItem(tonumber(toBag), tonumber(toSlot)) end
  if Holding() then ClearCursor() end -- (refused: back where it was)
end

local function Signature(state, key)
  local it = state.items[key]
  return it and (it.id .. "x" .. it.count) or ""
end

-- Looks again in a moment even if the game sends no bag update (a refused move sends none)
local function LookLater()
  run.wait = (run.wait or 0) + 1
  local wait = run.wait
  C_Timer.After(STEP_TIMEOUT, Core.Guard(M, "sorting your bags", function()
    if run and run.wait == wait then M.TidyCheck() end
  end))
end

-- One look at the bags during a run: after the game's bag update, or the wait above. Once the moves that
-- were sent are done (nothing of theirs is locked anymore), the ones that changed nothing are left out from
-- now on, and the next ones go out. Nothing left to move ends the run.
function M.TidyCheck()
  if not run then return end
  local state = M.TidyState()
  if run.sent then
    for _, m in ipairs(run.sent) do
      local a, b = state.items[m.from], state.items[m.to]
      if (a and a.locked) or (b and b.locked) then
        if (GetTime and GetTime() or 0) - run.sentAt > LOCK_TIMEOUT then return Finish("locked") end
        return LookLater()
      end
    end
    for _, m in ipairs(run.sent) do
      if Signature(state, m.from) == m.fromWas and Signature(state, m.to) == m.toWas then
        run.blocked[m.block] = true
      else
        run.moved = run.moved + 1
      end
    end
    run.sent = nil
  end
  if Holding() then return Finish("cursor") end -- (the player picked something up: hands off)
  local moves = M.TidyMoves(state, run.blocked, MOVES_PER_PASS)
  if #moves == 0 then return Finish() end
  if run.passes >= MAX_PASSES then return Finish("passes") end
  run.passes = run.passes + 1
  for _, m in ipairs(moves) do
    m.fromWas, m.toWas = Signature(state, m.from), Signature(state, m.to)
    Send(m.from, m.to)
  end
  run.sent, run.sentAt = moves, GetTime and GetTime() or 0
  LookLater()
end

-- Starts a run. onDone({ moved = how many moves landed, stopped = nil when the bags are tidy, else "locked"
-- (an item stayed locked), "cursor" (the player picked something up) or "passes" (it went on too long) })
-- runs when it ends, right away when there's nothing to move. Returns false + why when it can't start.
function M.StartTidy(onDone)
  if run then return false end
  if Holding() then return false, "Put down what you're holding, then sort." end
  run = { onDone = onDone, blocked = {}, passes = 0, moved = 0 }
  M.TidyCheck()
  return true
end
