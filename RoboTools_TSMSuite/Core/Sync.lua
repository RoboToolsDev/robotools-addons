-- RoboToolsCore, back end: the sync between TSM and RoboTools (ADR 0018 and 0020). Two jobs, kept in one place:
--
-- 1. Who wins. Which source is the authority for each kind of thing is DATA, not a code path (Robot 2026-12-07: "TSM
--    will be the truth for now, but eventually our saves may become the source of truth"). `Sync.Winner(kind, sides)`
--    reads the table; today every kind says TSM. A future stream (Auctionator, a custom source, other auction house
--    data, the player's own flags) registers a source with a priority and the same code decides. Nothing outside this
--    file asks "is it TSM?".
-- 2. What differs. A snapshot of each TSM profile's groups at the last sync (saved, Core.UseSyncStore) is compared
--    with TSM's groups now and with what RoboTools has waiting, so the sync knows which side changed what.
--    `Sync.Diff` lists it; the Suite's popup (Suite/Sync.lua) asks. The snapshot is kept whole (TSM's groups and
--    items), so the popup's Cancel and Undo can put TSM back (ADR 0023, Sync.Undo: the one write here).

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
-- own; whole = true adds a copy of TSM's groups and items (what Cancel and Undo puts back, ADR 0023). nil + why when
-- TSM's data isn't there.
---@param profile string|nil
---@param whole boolean|nil
---@return table|nil snapshot { paths = { [path] = true }, own = { [path] = true }, groups?, items? }, string|nil why
function Sync.Capture(profile, whole)
  local paths, why = TSM.RawGroupPaths(profile)
  if not paths then return nil, why end
  local snapshot = { paths = {}, own = {} }
  for _, path in ipairs(paths) do
    snapshot.paths[path] = true
    if TSM.GroupHasOwnOperations(path, profile) == true then snapshot.own[path] = true end
  end
  if whole then
    snapshot.groups = Core.Copy(TSM.ProfileTable("groups", profile))
    snapshot.items = Core.Copy(TSM.ProfileTable("groupItems", profile) or {})
  end
  return snapshot
end

-- A short fingerprint of TSM's groups and which group each item is in, cheap enough to read every second: it changes
-- when the player changes either in TSM (the Suite's live check while an RT window is open, Suite/Sync.lua). nil when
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
    local itemNumber = tonumber(tostring(itemString):match("%d+")) or #tostring(itemString)
    sum = (sum + (itemNumber % 99991) * (pathHash[path] or 1)) % 2147483647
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

-- Saves what TSM's groups are now as the new "last sync" (called when the player agrees to a resync, and the first time
-- a profile is seen). Returns true, or false + why not.
---@param profile string|nil
---@return boolean saved, string|nil why
function Sync.Save(profile)
  local store = getStore and getStore()
  if not store then return false, "The Suite's settings aren't loaded." end
  local snapshot, why = Sync.Capture(profile, true)
  if not snapshot then return false, why end
  store[profile or TSM.Profile() or ""] = snapshot
  return true
end

-- ============================================================================
-- Cancel and Undo (ADR 0023)
-- ============================================================================

-- Whether the last sync is kept whole on this profile (a snapshot saved before ADR 0023 has only the names)
---@param profile string|nil
---@return boolean
function Sync.CanUndo(profile)
  local old = Sync.Snapshot(profile)
  return old ~= nil and type(old.groups) == "table" and type(old.items) == "table"
end

-- Where an item can sit after the undo: a group that's there, never a blank shape group (ADR 0022)
local function Holds(groups, path)
  return type(path) == "string" and groups[path] ~= nil and not Core.DNSGroup.IsBlank(path)
end

-- TSM's groups and items put back to the last sync, only as far as they unsynced (ADR 0023 point 2): every group the
-- last sync had, with its operations as they were where its own operations came or went; an item stays in a group
-- that's still there, and goes back to its group at the last sync (or out of groups) when its group went, was renamed
-- or deleted, or is a blank shape group. Written into TSM's saved data: call it in the reload (UI.Reload's prepare),
-- after the waiting changes are cancelled. true, or false + why not.
---@param profile string|nil
---@return boolean done, string|nil why
function Sync.Undo(profile)
  if not Sync.CanUndo(profile) then return false, "The last sync wasn't kept whole on this TSM profile." end
  local old, now = Sync.Snapshot(profile), Sync.Capture(profile)
  local groupsNow, why = TSM.ProfileTable("groups", profile)
  if not (groupsNow and now) then return false, why end
  local itemsNow = TSM.ProfileTable("groupItems", profile) or {}
  local groups, items = {}, {}
  for path, saved in pairs(old.groups) do
    local sameOwn = (old.own[path] == true) == (now.own[path] == true)
    groups[path] = (groupsNow[path] ~= nil and sameOwn) and groupsNow[path] or saved
  end
  for itemString, path in pairs(itemsNow) do
    local was = old.items[itemString]
    if Holds(groups, path) then items[itemString] = path elseif Holds(groups, was) then items[itemString] = was end
  end
  for itemString, path in pairs(old.items) do
    if groupsNow[path] == nil and Holds(groups, path) then items[itemString] = path end
  end
  local done, whyNot = TSM.WriteGroupData(profile, "groups", groups, false)
  if not done then return false, whyNot end
  return TSM.WriteGroupData(profile, "groupItems", items, false)
end

-- What the player chose about numbering their own groups ("accepted" or "declined"; nil = not asked yet), per profile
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

-- "Not now" (ADR 0018 amended 2026-12-08, Robot's card after UAT 1zb r7): the popup asks once per difference. What
-- the player turned down is saved per TSM profile as { key = what differed, text = the popup's short line }; the popup
-- stays quiet while the same difference stands, and the RT Group Picker's footer offers the resync instead. A new
-- difference asks once more; a resync (or the sides matching again) clears it.
local declinedListeners = {}

---@param profile string|nil
---@return table|nil declined { key: string, text: string }
function Sync.Declined(profile)
  local store = getStore and getStore()
  local declined = store and store["declined:" .. (profile or TSM.Profile() or "")]
  return type(declined) == "table" and declined or nil
end

---@param profile string|nil
---@param key string|nil what differed (nil clears it)
---@param text string|nil the popup's short line, for the footer
function Sync.SetDeclined(profile, key, text)
  local store = getStore and getStore()
  if not store then return end
  local slot = "declined:" .. (profile or TSM.Profile() or "")
  local was = store[slot]
  store[slot] = key and { key = key, text = text or "" } or nil
  if (was == nil) == (key == nil) and (was == nil or was.key == key) then return end
  for _, fn in ipairs(declinedListeners) do
    Core.SafeCall("Sync", "showing that TSM and RoboTools are out of sync", fn)
  end
end

-- Runs fn whenever a "Not now" is saved or cleared (the Picker's footer)
---@param fn fun()
function Sync.OnDeclinedChanged(fn)
  declinedListeners[#declinedListeners + 1] = fn
end

-- The resync itself is the Suite's (Suite/Sync.lua offers it, and the footer's line: what it writes in TSM, nil while
-- nothing turned down is out of sync); the Picker's footer asks for both through here
local resyncAction, resyncLine
---@param fn fun()
---@param line fun(): string|nil
function Sync.OfferResync(fn, line)
  resyncAction, resyncLine = fn, line
end

-- The footer's text after a "Not now" (the popup's title and count list), or nil when there's nothing to offer
---@return string|nil
function Sync.ResyncLine()
  if not resyncLine then return nil end
  return Core.SafeCall("Sync", "saying what a resync writes", resyncLine)
end

-- Resyncs and reloads, as the popup's "Sync Now" does (the footer's button after a "Not now")
function Sync.Resync()
  if resyncAction then Core.SafeCall("Sync", "resyncing TSM and RoboTools", resyncAction) end
end

-- What a "Sync Now" footer shows (the Picker's, or the bags' bottom row while the Picker is shut; Robot after UAT 1zb
-- r9): the resync line, or nil while nothing turned down is out of sync or while group moves wait (their own Resync
-- and reload does it then)
---@return string|nil
function Sync.FooterLine()
  if TSM.WaitingCount() > 0 then return nil end
  return Sync.ResyncLine()
end

-- Runs fn whenever the footer's line may have changed: a "Not now" saved or cleared, a move made or cancelled
---@param fn fun()
function Sync.OnFooterChanged(fn)
  Sync.OnDeclinedChanged(fn)
  TSM.OnWaitingChanged(fn)
end

-- A resync said yes (or Cancel and Undo, undone = true) and is reloading: at the next login TSM has what we asked for,
-- so that is the new "last sync" and nothing is asked again. MarkSyncing is called before the reload, TakeSyncing at
-- login (true once, and whether it was an undo).
---@param profile string|nil
---@param undone boolean|nil
function Sync.MarkSyncing(profile, undone)
  local store = getStore and getStore()
  if store then store["syncing:" .. (profile or TSM.Profile() or "")] = undone and "undone" or true end
end

---@param profile string|nil
---@return boolean synced, boolean undone
function Sync.TakeSyncing(profile)
  local store = getStore and getStore()
  local key = "syncing:" .. (profile or TSM.Profile() or "")
  if not (store and store[key]) then return false, false end
  local undone = store[key] == "undone"
  store[key] = nil
  return true, undone
end

-- The modules offer a check point (the bags opening, login...) and the Suite answers it: the Suite is the one that
-- knows how to ask the player. Sync.Check(reason) runs every listener, each guarded.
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
    changes[#changes + 1] = { side = Sync.TSM_SOURCE, what = "operations", from = path, gained = now.own[path] == true }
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

-- ============================================================================
-- In words
-- ============================================================================

local MAX_LINES = 6 -- lines per group of changes before "and N more"

local function Name(path)
  return path and TSM.FormatGroup(path) or "?"
end

-- One change as a line of plain words
---@param change table from Sync.Diff
---@return string
function Sync.Line(change)
  if change.side == Sync.TSM_SOURCE then
    if change.what == "added" then return ("A new group in TSM: %s"):format(Name(change.to)) end
    if change.what == "deleted" then return ("%s was deleted in TSM"):format(Name(change.from)) end
    if change.what == "renumbered" then return ("%s moved in TSM's order"):format(Name(change.to)) end
    if change.what == "operations" then
      if change.gained then
        return ("%s got operations of its own in TSM, so it isn't Do Not Sell"):format(Name(change.from))
      end
      return ("%s lost its own operations in TSM"):format(Name(change.from))
    end
  end
  if change.what == "added" then return ("A new group here: %s"):format(Name(change.to)) end
  if change.what == "deleted" then return ("%s is being deleted"):format(Name(change.from)) end
  if change.what == "moved" then
    return ("%s is being renamed or moved to %s"):format(Name(change.from), Name(change.to))
  end
  return Name(change.from or change.to)
end

-- What differs, grouped by who changed it, as the text a popup shows: the changes the authority table keeps first, then
-- the ones it drops ("TSM wins over: ..."). Lines past MAX_LINES are counted. "" when nothing differs.
---@param changes table[] from Sync.Diff
---@return string
function Sync.Summary(changes)
  local groups = { { title = "Changed in TSM:", side = Sync.TSM_SOURCE },
    { title = "Changed here:", side = Sync.ROBOTOOLS_SOURCE } }
  local dropped, parts = {}, {}
  for _, group in ipairs(groups) do
    local lines = {}
    for _, change in ipairs(changes) do
      if change.side == group.side then
        if change.dropped then dropped[#dropped + 1] = change else lines[#lines + 1] = Sync.Line(change) end
      end
    end
    if #lines > 0 then
      local shown = { group.title }
      for index = 1, math.min(#lines, MAX_LINES) do shown[#shown + 1] = "- " .. lines[index] end
      if #lines > MAX_LINES then shown[#shown + 1] = ("- and %d more"):format(#lines - MAX_LINES) end
      parts[#parts + 1] = table.concat(shown, "\n")
    end
  end
  if #dropped > 0 then
    local winner = Sync.Winner("groupNames", { Sync.TSM_SOURCE, Sync.ROBOTOOLS_SOURCE })
    local shown = { winner == Sync.TSM_SOURCE and "TSM wins over these changes made here:"
      or "RoboTools wins over these changes made in TSM:" }
    for index = 1, math.min(#dropped, MAX_LINES) do shown[#shown + 1] = "- " .. Sync.Line(dropped[index]) end
    if #dropped > MAX_LINES then shown[#shown + 1] = ("- and %d more"):format(#dropped - MAX_LINES) end
    parts[#parts + 1] = table.concat(shown, "\n")
  end
  return table.concat(parts, "\n\n")
end
