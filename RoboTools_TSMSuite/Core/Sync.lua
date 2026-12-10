-- RoboToolsCore, back end: the sync between TSM and RoboTools (ADR 0024: sync works like a file system; ADR 0018's
-- "TSM wins", ADR 0020's order). TSM's groups are the disk and RoboTools' windows are views of them. An edit made in
-- TSM is saved: the views redraw, nothing is asked. Only RoboTools' own edits wait (Core/TSM/Moves.lua), until the
-- player clicks Sync (written, backup first, one reload) or Cancel (thrown away). Three jobs, kept in one place:
--
-- 1. Who wins. Which source is the authority for each kind of thing is DATA, not a code path (Robot 2026-12-07: "TSM
--    will be the truth for now, but eventually our saves may become the source of truth"). `Sync.Winner(kind, sides)`
--    reads the table; today every kind says TSM. Nothing outside this file asks "is it TSM?".
-- 2. What TSM changed. A snapshot of each TSM profile's groups (saved, Core.UseSyncStore) is compared with TSM's
--    groups now (`Sync.Diff`), so a group renamed in TSM keeps its identity (point 6: the same number, else the same
--    items) and its attributes move with it. The snapshot is for that only, never for undoing (point 9).
-- 3. The one Sync. The Suite offers what Sync and Cancel do and the footer's line (Suite/Sync.lua); the RT Group
--    Picker's footer and RT Bags' bottom row show them through here.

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

-- An item's number, for a group's item signature
local function ItemNumber(itemString)
  return tonumber(tostring(itemString):match("%d+")) or #tostring(itemString)
end

-- What TSM's groups are now: every group's path (as TSM has it, numbers and all), which have operations of their own,
-- and each group's own items as a short `signature` (count and sum: the same items give the same one; a rename with
-- no number is matched by it, point 6). nil + why when TSM's data isn't there.
---@param profile string|nil
---@return table|nil snapshot { paths = { [path] = true }, own = { [path] = true }, signature = { [path] = string } }
---@return string|nil why
function Sync.Capture(profile)
  local paths, why = TSM.RawGroupPaths(profile)
  if not paths then return nil, why end
  local snapshot = { paths = {}, own = {}, signature = {} }
  for _, path in ipairs(paths) do
    snapshot.paths[path] = true
    if TSM.GroupHasOwnOperations(path, profile) == true then snapshot.own[path] = true end
  end
  local counts, sums = {}, {}
  for itemString, path in pairs(TSM.ProfileTable("groupItems", profile) or {}) do
    if snapshot.paths[path] then
      counts[path] = (counts[path] or 0) + 1
      sums[path] = ((sums[path] or 0) + ItemNumber(itemString) % 99991) % 2147483647
    end
  end
  for path, count in pairs(counts) do snapshot.signature[path] = count .. ":" .. sums[path] end
  return snapshot
end

-- A short fingerprint of TSM's groups and which group each item is in, cheap enough to read every second: it changes
-- when the player changes either in TSM (the Suite's watcher while an RT window is open, Suite/Sync.lua). nil when
-- TSM's data isn't there.
---@param profile string|nil
---@return string|nil
function Sync.Fingerprint(profile)
  local paths = TSM.RawGroupPaths(profile)
  local items = TSM.ProfileTable("groupItems", profile)
  if not paths or type(items) ~= "table" then return nil end
  local pathHash, count, sum = {}, 0, 0
  for index, path in ipairs(paths) do pathHash[path] = index + 1 end
  for itemString, path in pairs(items) do
    count = count + 1
    sum = (sum + (ItemNumber(itemString) % 99991) * (pathHash[path] or 1)) % 2147483647
  end
  return table.concat(paths, "/") .. "|" .. count .. "|" .. sum
end

-- The snapshot saved for a TSM profile, or nil when the sync hasn't seen it yet
---@param profile string|nil
---@return table|nil
function Sync.Snapshot(profile)
  local store = getStore and getStore()
  return store and store[profile or TSM.Profile() or ""] or nil
end

-- Saves what TSM's groups are now as the snapshot (every check point does, after it read what changed; and the
-- first time a profile is seen). An older build's whole copy of TSM (ADR 0023) goes with it. true, or false + why.
---@param profile string|nil
---@return boolean saved, string|nil why
function Sync.Save(profile)
  local store = getStore and getStore()
  if not store then return false, "The Suite's settings aren't loaded." end
  local snapshot, why = Sync.Capture(profile)
  if not snapshot then return false, why end
  local key = profile or TSM.Profile() or ""
  store[key] = snapshot
  store["declined:" .. key] = nil -- (an older build's "Not now": gone with the popup)
  return true
end

-- What the player chose about numbering their own groups ("accepted" or "declined"; nil = not asked), per profile
---@param profile string|nil
---@return string|nil
function Sync.NumberingChoice(profile)
  local store = getStore and getStore()
  return store and store["numbering:" .. (profile or TSM.Profile() or "")] or nil
end

---@param profile string|nil
---@param choice string|nil "accepted", "declined" or nil
function Sync.SetNumberingChoice(profile, choice)
  local store = getStore and getStore()
  if store then store["numbering:" .. (profile or TSM.Profile() or "")] = choice end
end

-- A Sync (or RT Setup's Apply or restore, the same write) is reloading: at the next login TSM has what we wrote, so
-- that is the new snapshot and nothing reads as a TSM change. MarkSyncing before the reload, TakeSyncing at login
-- (true once).
---@param profile string|nil
function Sync.MarkSyncing(profile)
  local store = getStore and getStore()
  if store then store["syncing:" .. (profile or TSM.Profile() or "")] = true end
end

---@param profile string|nil
---@return boolean synced
function Sync.TakeSyncing(profile)
  local store = getStore and getStore()
  local key = "syncing:" .. (profile or TSM.Profile() or "")
  if not (store and store[key]) then return false end
  store[key] = nil
  return true
end

-- The modules offer a check point (the bags opening, login...) and the Suite answers it. Sync.Check(reason) runs
-- every listener, each guarded.
local checkListeners = {}
---@param fn fun(reason: string)
function Sync.OnCheck(fn)
  checkListeners[#checkListeners + 1] = fn
end

---@param reason string
function Sync.Check(reason)
  for _, fn in ipairs(checkListeners) do
    Core.SafeCall("Sync", "checking whether TSM and RoboTools agree", fn, reason)
  end
end

-- ============================================================================
-- Sync and Cancel (ADR 0024 point 3): the Suite offers them, the footers show them
-- ============================================================================

local offer = {} -- { sync = fn, cancel = fn, line = fn() -> string|nil }
local footerListeners = {}

-- The Suite says what Sync and Cancel do and what the footer says (Suite/Sync.lua, once)
---@param definition { sync: fun(), cancel: fun(), line: fun(): string|nil }
function Sync.Offer(definition)
  offer = definition or {}
end

-- Writes RoboTools' waiting edits (and a shape repair) to TSM, backup first, and reloads: the footer's Sync
function Sync.Sync()
  if offer.sync then Core.SafeCall("Sync", "syncing TSM and RoboTools", offer.sync) end
end

-- Throws RoboTools' waiting edits away; TSM is untouched, no reload: the footer's Cancel
function Sync.Cancel()
  if offer.cancel then Core.SafeCall("Sync", "cancelling RoboTools' waiting changes", offer.cancel) end
end

-- Whether a RoboTools edit waits (the footer's Cancel shows only then)
---@return boolean
function Sync.HasWaiting()
  return TSM.WaitingCount() > 0
end

-- What the footer says (its title and a count per kind), or nil while nothing waits and nothing needs repairing: the
-- RT Group Picker's footer, or RT Bags' bottom row while the Picker is shut
---@return string|nil
function Sync.FooterLine()
  if not offer.line then return nil end
  return Core.SafeCall("Sync", "saying what Sync writes", offer.line)
end

-- Runs fn whenever the footer may have changed: a RoboTools edit made or cancelled, or a check point that read TSM
---@param fn fun()
function Sync.OnFooterChanged(fn)
  footerListeners[#footerListeners + 1] = fn
  TSM.OnWaitingChanged(fn)
end

-- The same, but only after a check point (for a footer that already redraws on every waiting change)
---@param fn fun()
function Sync.OnFooterChecked(fn)
  footerListeners[#footerListeners + 1] = fn
end

-- The Suite tells the footers to look again (a check point read TSM: a shape repair may be due, or done)
function Sync.FooterChanged()
  for _, fn in ipairs(footerListeners) do
    Core.SafeCall("Sync", "showing what waits for Sync", fn)
  end
end

-- ============================================================================
-- What TSM changed
-- ============================================================================

local SEPARATOR = TSM.GROUP_SEPARATOR
local PARENT_AND_LAST = "^(.*)" .. SEPARATOR .. "([^" .. SEPARATOR .. "]*)$"

-- A path's parent and its last level, split
local function Split(path)
  local parent, last = path:match(PARENT_AND_LAST)
  if parent then return parent, last end
  return "", path
end

-- A path without its numbers (a rename that only changes a number is the same plain path, ADR 0020)
local function PlainOf(path)
  return Order.PlainPath(path):lower()
end

-- How many levels deep a path is (a top-level group: 1)
local function Depth(path)
  return select(2, path:gsub(SEPARATOR, "")) + 1
end

-- The changes made in TSM since the last snapshot, as { side = "tsm", what, from, to, gained }: what "added",
-- "deleted", "renumbered" (the number changed, the name didn't), "renamed" (the same group by its number, else by its
-- items: point 6; the groups in it come along and aren't listed), "operations" (own operations came or went: it flips
-- Do Not Sell; gained = they came). {} when the profile has no snapshot yet (the caller saves one).
---@param profile string|nil
---@return table[] changes
---@return string|nil why
function Sync.Diff(profile)
  local old = Sync.Snapshot(profile)
  local now, why = Sync.Capture(profile)
  if not now then return {}, why end
  if not old or type(old.paths) ~= "table" then return {} end
  local oldSignatures = type(old.signature) == "table" and old.signature or {}
  local removed, added = {}, {}
  for path in pairs(old.paths) do if not now.paths[path] then removed[#removed + 1] = path end end
  for path in pairs(now.paths) do if not old.paths[path] then added[#added + 1] = path end end
  -- (parents first, so a renamed group's own groups are matched through it)
  table.sort(removed, function(a, b)
    if Depth(a) ~= Depth(b) then return Depth(a) < Depth(b) end
    return a < b
  end)
  table.sort(added)
  local changes, taken, renamed = {}, {}, {}
  local function Through(path)
    for _, rename in ipairs(renamed) do
      local moved = TSM.MovePath(path, rename.from, rename.to)
      if moved and moved ~= path then return moved end
    end
    return path
  end
  local function Match(_, test)
    for _, to in ipairs(added) do
      if not taken[to] and test(to) then return to end
    end
  end
  for _, from in ipairs(removed) do
    local carried = Through(from)
    if carried ~= from and now.paths[carried] and not taken[carried] then
      taken[carried] = true -- (inside a group renamed or moved in TSM: it came along)
    else
      local parent, last = Split(from)
      local number = Order.NumberOf(last)
      local what = "renumbered"
      local to = Match(from, function(candidate) return PlainOf(candidate) == PlainOf(from) end)
      if not to and number then
        what = "renamed"
        to = Match(from, function(candidate)
          local candidateParent, candidateLast = Split(candidate)
          return Through(parent) == candidateParent and Order.NumberOf(candidateLast) == number
        end)
      end
      if not to and oldSignatures[from] then
        what = "renamed"
        to = Match(from, function(candidate) return now.signature[candidate] == oldSignatures[from] end)
      end
      if to then
        taken[to] = true
        renamed[#renamed + 1] = { from = from, to = to }
        changes[#changes + 1] = { side = Sync.TSM_SOURCE, what = what, from = from, to = to }
      else
        changes[#changes + 1] = { side = Sync.TSM_SOURCE, what = "deleted", from = from }
      end
    end
  end
  for _, to in ipairs(added) do
    if not taken[to] then changes[#changes + 1] = { side = Sync.TSM_SOURCE, what = "added", to = to } end
  end
  -- Own operations that came or went, on a group that was there before (under its old path when TSM renamed it)
  local oldOwn = type(old.own) == "table" and old.own or {}
  local function Before(path)
    if old.paths[path] then return path end
    for _, rename in ipairs(renamed) do
      local back = TSM.MovePath(path, rename.to, rename.from)
      if back and back ~= path and old.paths[back] then return back end
    end
  end
  local operated = {}
  for path in pairs(now.paths) do
    local was = Before(path)
    if was and (now.own[path] == true) ~= (oldOwn[was] == true) then operated[#operated + 1] = path end
  end
  table.sort(operated)
  for _, path in ipairs(operated) do
    changes[#changes + 1] = { side = Sync.TSM_SOURCE, what = "operations", from = path, gained = now.own[path] == true }
  end
  return changes
end

-- ============================================================================
-- In words
-- ============================================================================

local MAX_LINES = 6 -- lines per list before "and N more"

local function Name(path)
  return path and TSM.FormatGroup(path) or "?"
end

-- One change as a line of plain words
---@param change table from Sync.Diff
---@return string
function Sync.Line(change)
  if change.what == "added" then return ("A new group in TSM: %s"):format(Name(change.to)) end
  if change.what == "deleted" then return ("%s was deleted in TSM"):format(Name(change.from)) end
  if change.what == "renumbered" then return ("%s moved in TSM's order"):format(Name(change.to)) end
  if change.what == "renamed" then return ("%s was renamed in TSM to %s"):format(Name(change.from), Name(change.to)) end
  if change.what == "operations" then
    if change.gained then
      return ("%s got operations of its own in TSM, so it isn't Do Not Sell"):format(Name(change.from))
    end
    return ("%s lost its own operations in TSM"):format(Name(change.from))
  end
  return Name(change.from or change.to)
end

-- The changes as lines under "Changed in TSM:" (the dev tooltip's detail). Lines past MAX_LINES are counted. "" when
-- nothing changed.
---@param changes table[] from Sync.Diff
---@return string
function Sync.Summary(changes)
  local lines = {}
  for _, change in ipairs(changes or {}) do lines[#lines + 1] = Sync.Line(change) end
  if #lines == 0 then return "" end
  local shown = { "Changed in TSM:" }
  for index = 1, math.min(#lines, MAX_LINES) do shown[#shown + 1] = "- " .. lines[index] end
  if #lines > MAX_LINES then shown[#shown + 1] = ("- and %d more"):format(#lines - MAX_LINES) end
  return table.concat(shown, "\n")
end
