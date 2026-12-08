-- RoboToolsCore, back end: the sync between TSM and RoboTools (ADR 0018 and 0020). Two jobs, kept in one place:
--
-- 1. Who wins. Which source is the authority for each kind of thing is DATA, not a code path (Robot 2026-12-07: "TSM
--    will be the truth for now, but eventually our saves may become the source of truth"). `Sync.Winner(kind, sides)`
--    reads the table; today every kind says TSM. A future stream (Auctionator, a custom source, other auction house
--    data, the player's own flags) registers a source with a priority and the same code decides. Nothing outside this
--    file asks "is it TSM?".
-- 2. What differs. A snapshot of each TSM profile's groups at the last sync (saved, Core.UseSyncStore) is compared
--    with TSM's groups now and with what RoboTools has waiting, so the sync knows which side changed what.
--    `Sync.Diff` lists it; the Suite's popup (Suite/Sync.lua) asks, and nothing is written here.

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM
local Order = Core.Order

local Sync = {}
Core.Sync = Sync

-- The kinds of thing that have an authority
Sync.KINDS = { "groupNames", "membership", "itemFlags", "prices" }
Sync.TSM_SOURCE, Sync.ROBOTOOLS_SOURCE = "tsm", "robotools"

local getStore -- fn() -> { [TSM profile] = snapshot }, or nil
local sources = {} -- name -> { priority, kinds = { [kind] = true } }

-- The Suite offers where the snapshots are saved (called once when the Suite loads; Core.UseMovesStore's pattern)
---@param get fun(): table|nil
function Core.UseSyncStore(get)
  getStore = get
end

-- A source of data (a stream) says what it can be the authority for. kinds = a list of Sync.KINDS (every kind when
-- left out); the higher priority wins a conflict. Registering a name again replaces it.
---@param name string
---@param definition { priority: number, kinds: string[]|nil }
function Sync.RegisterSource(name, definition)
  local kinds = {}
  for _, kind in ipairs(definition.kinds or Sync.KINDS) do kinds[kind] = true end
  sources[name] = { priority = tonumber(definition.priority) or 0, kinds = kinds }
end

Sync.RegisterSource(Sync.TSM_SOURCE, { priority = 100 }) -- (the truth for now)
Sync.RegisterSource(Sync.ROBOTOOLS_SOURCE, { priority = 10 }) -- (RoboTools' own saves, the player's picks)

-- Which of these sources decides a conflict over this kind of thing: the one with the highest priority that can be
-- the authority for it (the first listed when they tie). nil when none of them can.
---@param kind string one of Sync.KINDS
---@param sides string[] the sources that changed it
---@return string|nil winner
function Sync.Winner(kind, sides)
  local winner, best
  for _, name in ipairs(sides) do
    local source = sources[name]
    if source and source.kinds[kind] and (best == nil or source.priority > best) then
      winner, best = name, source.priority
    end
  end
  return winner
end

-- ============================================================================
-- The snapshot
-- ============================================================================

-- What TSM's groups are now: every group's path (as TSM has it, numbers and all) and which have operations of their
-- own. nil + why when TSM's data isn't there.
---@param profile string|nil
---@return table|nil snapshot { paths = { [path] = true }, own = { [path] = true } }, string|nil why
function Sync.Capture(profile)
  local paths, why = TSM.RawGroupPaths(profile)
  if not paths then return nil, why end
  local snapshot = { paths = {}, own = {} }
  for _, path in ipairs(paths) do
    snapshot.paths[path] = true
    if TSM.GroupHasOwnOperations(path, profile) == true then snapshot.own[path] = true end
  end
  return snapshot
end

-- The snapshot saved for a TSM profile, or nil when the sync hasn't seen it yet
---@param profile string|nil
---@return table|nil
function Sync.Snapshot(profile)
  local store = getStore and getStore()
  return store and store[profile or TSM.Profile() or ""] or nil
end

-- Saves what TSM's groups are now as the new "last sync" (called when the player agrees to a resync, and the first time
-- a profile is seen). Returns true, or false + why not.
---@param profile string|nil
---@return boolean saved, string|nil why
function Sync.Save(profile)
  local store = getStore and getStore()
  if not store then return false, "The Suite's settings aren't loaded." end
  local snapshot, why = Sync.Capture(profile)
  if not snapshot then return false, why end
  store[profile or TSM.Profile() or ""] = snapshot
  return true
end

-- ============================================================================
-- What differs
-- ============================================================================

-- A path's parent without the numbers, and its last level without the number: a rename that only changes a number is
-- the same plain path (ADR 0020: "010 - Equipment" to "020 - Equipment")
local function PlainOf(path)
  return Order.PlainPath(path):lower()
end

-- The changes between the last sync and now, as { side, what, from, to, dropped }:
--   side "tsm" or "robotools" (who changed it); what "added", "deleted", "renumbered" (the number changed, the name
--   didn't), "moved" (RoboTools' waiting rename or move), "operations" (an own operation added or removed on the
--   group: it flips Do Not Sell); from / to = the paths; dropped = the other side's change this one overrides (Winner),
--   named on the loser's entry too, so the popup can say which of the player's changes it dropped.
-- Returns {} (nothing differs) when the profile has no snapshot yet: the caller saves one (Sync.Save) the first time.
---@param profile string|nil
---@return table[] changes
---@return string|nil why
function Sync.Diff(profile)
  local old = Sync.Snapshot(profile)
  local now, why = Sync.Capture(profile)
  if not now then return {}, why end
  if not old then return {} end
  local changes = {}
  -- TSM's side
  local removed, added = {}, {}
  for path in pairs(old.paths) do if not now.paths[path] then removed[#removed + 1] = path end end
  for path in pairs(now.paths) do if not old.paths[path] then added[#added + 1] = path end end
  table.sort(removed)
  table.sort(added)
  local taken = {}
  for _, from in ipairs(removed) do
    for _, to in ipairs(added) do
      if not taken[to] and PlainOf(from) == PlainOf(to) then
        taken[to] = true
        changes[#changes + 1] = { side = Sync.TSM_SOURCE, what = "renumbered", from = from, to = to }
        from = nil
        break
      end
    end
    if from then changes[#changes + 1] = { side = Sync.TSM_SOURCE, what = "deleted", from = from } end
  end
  for _, to in ipairs(added) do
    if not taken[to] then changes[#changes + 1] = { side = Sync.TSM_SOURCE, what = "added", to = to } end
  end
  local operated = {}
  for path in pairs(now.own) do if old.paths[path] and not old.own[path] then operated[path] = true end end
  for path in pairs(old.own) do if now.paths[path] and not now.own[path] then operated[path] = true end end
  for path in pairs(operated) do
    changes[#changes + 1] = { side = Sync.TSM_SOURCE, what = "operations", from = path }
  end
  -- RoboTools' side: what waits for the reload
  local waiting = TSM.WaitingGroupChanges()
  for _, path in ipairs(waiting.newGroups) do
    changes[#changes + 1] = { side = Sync.ROBOTOOLS_SOURCE, what = "added", to = path }
  end
  for _, move in ipairs(waiting.moves) do
    changes[#changes + 1] = { side = Sync.ROBOTOOLS_SOURCE, what = move.to and "moved" or "deleted", from = move.from,
      to = move.to or nil }
  end
  -- A group both sides touched: the authority table decides, and the other side's change is dropped
  local tsmTouched = {}
  for _, change in ipairs(changes) do
    if change.side == Sync.TSM_SOURCE then
      for _, path in ipairs({ change.from or "", change.to or "" }) do
        if path ~= "" then tsmTouched[PlainOf(path)] = change end
      end
    end
  end
  for _, change in ipairs(changes) do
    if change.side == Sync.ROBOTOOLS_SOURCE then
      local theirs = tsmTouched[PlainOf(change.from or change.to or "")]
      if theirs then
        local winner = Sync.Winner("groupNames", { Sync.TSM_SOURCE, Sync.ROBOTOOLS_SOURCE })
        local loser = change
        if winner == Sync.ROBOTOOLS_SOURCE then loser = theirs end
        loser.dropped = true
      end
    end
  end
  return changes
end
