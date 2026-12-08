-- RoboToolsCore, back end: the waiting group moves, the one path every change to TSM's groups goes through
-- (RT Group Picker asks, RT Setup asks; nothing else writes into TSM's groups). TSM_API can read groups but not
-- change them, so a change is written where TSM keeps them, in the saved data of a TSM profile. TSM only reads
-- it when it loads, so the change waits for Confirm & Reload (a reload or logout without it cancels the changes,
-- TSM.CancelWaitingOnExit), and until then the Suite shows it already (Core/TSM/Groups.lua's overlay).
--
-- A batch is the changes made since the last reload: items moved into groups, new groups, groups moved inside
-- groups, renamed or deleted, groups whose operations go (Do Not Sell, ADR 0013). Each batch belongs to ONE TSM
-- profile (the one TSM was on when its first change was made). Its writes and its Cancel go to that profile's
-- tables, and the Suite shows it only while TSM is on that profile. The first change of a batch takes a backup of
-- the player's TSM setup (the core offers the hook, TSM.SetBackupMaker; RT Setup supplies it): no backup, no change.
-- This file: the batch, its reads and the changes. Core/TSM/MovesWrite.lua: writing it, Cancel, and login.
--
-- Where the batch is saved is the Suite's call (TSM.UseMovesStore, the FlagList.UseStore pattern); the table
-- holds:
--   profile      the TSM profile the waiting batch belongs to (nil = nothing waiting)
--   pending      { [item key in TSM's items table] = { to = group path or false (ungrouped), from = group path or
--                  false, link = the item's link, rev = how many group moves were waiting when it was made } }
--   newGroups    { [group path] = rev }: groups made but not in TSM yet (written as the UI reloads or the game closes)
--   groupMoves   { { from = path, to = new path, undo = true when it undoes an earlier move }, ... } oldest first;
--                to = false deletes the group (and the groups in it; their items go up a level)
--   dnsChanges   { [group path] = rev }: groups whose Do Not Sell changed since TSM last heard (on or off); every
--                  write makes TSM's operations match Do Not Sell for every group (ADR 0013), these just say a
--                  change is waiting
--   dnsStash     { [TSM profile] = { [group path] = its operations before Do Not Sell took them off } }: kept
--                  across sessions, so turning Do Not Sell off gives them back
--   dnsGiven     { [TSM profile] = { [group path] = true } }: groups set to not Do Not Sell inside a Do Not Sell group
--                  that RoboTools gave operations of their own (ADR 0021); they aren't the player's own, so Do Not
--                  Sell can take them away again (a new key with no default: no schema bump)
--   lastMoves    { { from, to }, ... } the group moves the last reload wrote, kept so the sidebar can offer Undo
--   lastProfile  the profile lastMoves were made in
--   cancelledOnExit  how many waiting changes the last reload or logout cancelled (it came without Confirm &
--                    Reload), until the next login says so once (TSM.TakeCancelledOnExit)
-- Nothing in here prints: a call that can't do it returns why (the module that asked says it in chat).

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

local NAME_SEPARATOR = ">" -- typed between a group and one inside it: "Food > Fish"

local getStore -- fn() -> the saved table above, or nil
local backupMaker -- fn() -> something true when the backup was made
local changeListeners = {} -- called after the waiting changes changed
local dnsCheck -- fn(path) -> whether a group is Do Not Sell (the core's file system offers it)

-- The Suite offers where the batch is saved (called once when the Suite loads; Core.UseDebugStore's pattern)
---@param get fun(): table|nil
function Core.UseMovesStore(get)
  getStore = get
end

-- The one who can back up the player's TSM setup offers it (RT Setup: a save made before group moves). It's
-- called before the first change of a batch and has to return something true when the backup was made.
---@param fn fun(): any
function TSM.SetBackupMaker(fn)
  backupMaker = fn
end

-- Backs up the player's TSM setup now, with the same maker (Cancel and Undo, ADR 0023): true, or false + why not
---@return boolean made, string|nil why
function TSM.BackUp()
  if not backupMaker then return false, "RoboTools can't back up your TSM setup right now." end
  if not Core.SafeCall("TSM groups", "backing up your TSM setup", backupMaker) then
    return false, "Couldn't back up your TSM setup."
  end
  return true
end

-- fn() runs after the waiting changes changed (a move made or cancelled, a new login): the bar and the sidebar redraw
---@param fn fun()
function TSM.OnWaitingChanged(fn)
  changeListeners[#changeListeners + 1] = fn
end

-- The core's file system offers whether a group is Do Not Sell (its own setting or one above it), and whether its
-- answer is an "off" set inside a Do Not Sell group (it gets operations, ADR 0021); every write makes TSM's
-- operations match it
---@param fn fun(path: string): boolean, boolean
function TSM.SetDNSCheck(fn)
  dnsCheck = fn
end

-- The saved batch (its tables made when missing), or nil when the Suite hasn't offered one
local function Store()
  local saved = getStore and getStore()
  if type(saved) ~= "table" then return nil end
  for _, name in ipairs({ "pending", "newGroups", "groupMoves", "lastMoves", "dnsChanges", "dnsStash", "dnsGiven" }) do
    if type(saved[name]) ~= "table" then saved[name] = {} end
  end
  return saved
end

local function Count(entries)
  local count = 0
  for _ in pairs(entries) do count = count + 1 end
  return count
end

local function WaitingTotal(store)
  return Count(store.pending) + Count(store.newGroups) + #store.groupMoves + Count(store.dnsChanges)
end

-- The saved batch while it applies to the profile TSM is on now (the Suite shows its changes), else nil
local function ShownStore()
  local store = Store()
  if store and (store.profile == nil or store.profile == TSM.Profile()) then return store end
end

-- The core hears every waiting change (so the bags, the tooltip and the mailbox show an item in its new group
-- before TSM has loaded the move), then whoever asked to hear
local function Changed()
  local store = Store()
  if not store then return end
  if WaitingTotal(store) == 0 then store.profile = nil end -- (an emptied batch is over: the next one backs up again)
  TSM.SetWaitingProfile(store.profile)
  -- Every path is shown under the name the waiting group moves give it by now: a path made before a move (its
  -- rev says how many moves there were) goes through the moves after it
  -- (a new group a waiting delete took away again isn't shown)
  local newPaths = {}
  for path, rev in pairs(store.newGroups) do
    newPaths[#newPaths + 1] = TSM.MovedGroupPath(path, store.groupMoves, tonumber(rev) or 0)
  end
  table.sort(newPaths)
  TSM.SetWaitingGroupMoves(store.groupMoves)
  TSM.SetWaitingGroupPaths(newPaths)
  local moves = {}
  for key, move in pairs(store.pending) do moves[key] = TSM.MovedPath(move.to, store.groupMoves, move.rev or 0) end
  TSM.SetWaitingGroups(moves)
  for _, listener in ipairs(changeListeners) do
    Core.SafeCall("TSM groups", "redrawing the waiting changes", listener)
  end
end

-- (what Core/TSM/MovesWrite.lua, the second part of this file, takes: it lists them at its top)
TSM.parts.Moves = { Store = Store, Changed = Changed, WaitingTotal = WaitingTotal,
  IsDNS = function(path) return dnsCheck ~= nil and dnsCheck(path) and true or false end,
  WantsOperations = function(path) return dnsCheck ~= nil and select(2, dnsCheck(path)) and true or false end }

-- Whether the operations a group sets of its own are ones RoboTools gave it (ADR 0021: set to not Do Not Sell
-- inside a Do Not Sell group), not the player's: Do Not Sell can still take those away
---@param path string
---@param profile string|nil the TSM profile (the active one when left out)
---@return boolean
function TSM.IsGivenOperations(path, profile)
  local store = Store()
  local given = store and store.dnsGiven[profile or TSM.Profile()]
  return type(given) == "table" and given[path] == true
end

-- ============================================================================
-- Counts and reads
-- ============================================================================

-- How many items are waiting to move
---@return integer
function TSM.WaitingItemCount()
  local store = Store()
  return store and Count(store.pending) or 0
end

-- How many new groups are waiting for the reload
---@return integer
function TSM.WaitingNewGroupCount()
  local store = Store()
  return store and Count(store.newGroups) or 0
end

-- How many group moves are waiting for the reload
---@return integer
function TSM.WaitingGroupMoveCount()
  local store = Store()
  return store and #store.groupMoves or 0
end

-- The group changes waiting for the reload, as the sync (Core/Sync.lua) lists what RoboTools changed: the new groups'
-- paths, and the moves and renames { from, to } (to = false for a delete), oldest first. Copies.
---@return { newGroups: string[], moves: table[] }
function TSM.WaitingGroupChanges()
  local store, changes = Store(), { newGroups = {}, moves = {} }
  if not store then return changes end
  for path in pairs(store.newGroups) do changes.newGroups[#changes.newGroups + 1] = path end
  table.sort(changes.newGroups)
  for _, move in ipairs(store.groupMoves) do changes.moves[#changes.moves + 1] = { from = move.from, to = move.to } end
  return changes
end

-- Everything waiting for a reload: the item moves, the new groups and the group moves
---@return integer
function TSM.WaitingCount()
  local store = Store()
  return store and WaitingTotal(store) or 0
end

-- The item moves waiting while TSM is on the batch's profile: { [item key] = { to, from, link, rev } }. A read
-- only: change them with TSM.AssignGroup and TSM.CancelWaiting.
---@return table<string, table>
function TSM.WaitingMoves()
  local store = ShownStore()
  return store and store.pending or {}
end

-- The waiting move for an item, or nil
---@param itemString string
---@return table|nil
function TSM.WaitingMove(itemString)
  local store = ShownStore()
  if not store then return nil end
  local items = TSM.ProfileTable("groupItems")
  local key = items and TSM.StoredItemKey(itemString, items)
  return key and store.pending[key] or (not key and store.pending[TSM.NewItemKey(itemString)]) or nil
end

-- How many items are waiting to move into the group at `path` (as shown now)
---@param path string
---@return integer
function TSM.WaitingInto(path)
  local store = ShownStore()
  local count = 0
  for _, move in pairs(store and store.pending or {}) do
    local landsIn = move.to and TSM.MovedPath(move.to, store.groupMoves, move.rev or 0)
    if landsIn == path then count = count + 1 end
  end
  return count
end

-- Whether the group at `path` (as shown now) is a new one waiting to be made
---@param path string
---@return boolean
function TSM.IsGroupWaiting(path)
  local store = ShownStore()
  for newPath, rev in pairs(store and store.newGroups or {}) do
    if TSM.MovedGroupPath(newPath, store.groupMoves, tonumber(rev) or 0) == path then return true end
  end
  return false
end

-- The saved path of a waiting Do Not Sell change for the group at `path` (as shown now), or nil
local function DNSChangeOf(store, path)
  for changedPath, rev in pairs(store and store.dnsChanges or {}) do
    if TSM.MovedGroupPath(changedPath, store.groupMoves, tonumber(rev) or 0) == path then return changedPath end
  end
end

-- Whether the group at `path` (as shown now) has a Do Not Sell change TSM hasn't heard yet (its operations go, or
-- come back, at the next write)
---@param path string
---@return boolean
function TSM.IsDNSChangeWaiting(path)
  return DNSChangeOf(ShownStore(), path) ~= nil
end

-- Whether the group at `path` (as shown now) has a change TSM doesn't have yet: it's new, it was moved or renamed
-- to here, items wait to move in or out of it, or its operations wait to go. (The picker's sync mark.)
---@param path string
---@return boolean
function TSM.GroupHasWaiting(path)
  local store = ShownStore()
  if not store or type(path) ~= "string" then return false end
  if TSM.IsGroupWaiting(path) or TSM.IsDNSChangeWaiting(path) then return true end
  for index, move in ipairs(store.groupMoves) do
    if move.to and TSM.MovedGroupPath(move.to, store.groupMoves, index) == path then return true end
  end
  for _, move in pairs(store.pending) do
    local rev = move.rev or 0
    if (move.to and TSM.MovedPath(move.to, store.groupMoves, rev) == path)
      or (move.from and TSM.MovedPath(move.from, store.groupMoves, 0) == path) then
      return true
    end
  end
  return false
end

-- The group an item is in as it's shown now: the path saved for it, under the names the waiting group moves
-- give. (An item put in a group after a move already has the new name; one saved before the move has the old.)
---@param key string the item's key in TSM's items table
---@param savedPath string|nil
---@return string|nil
local function ShownPath(key, savedPath)
  if not savedPath then return nil end
  local store = ShownStore()
  local move = store and store.pending[key]
  return TSM.MovedPath(savedPath, store and store.groupMoves or {}, move and move.rev or 0)
end

-- The item's group right now, including moves TSM hasn't loaded yet (they're in the same table)
---@param itemString string
---@return string|nil
function TSM.CurrentGroup(itemString)
  local items = TSM.ProfileTable("groupItems")
  if not items then return TSM.GroupPath(itemString) end
  local key = TSM.StoredItemKey(itemString, items)
  return key and ShownPath(key, items[key]) or nil
end

-- How many items each group holds as shown now, its own and not its subgroups': { [group path] = count }. Read from
-- TSM's items table (the waiting moves are in it), under the names the waiting group moves give.
---@return table<string, number>
function TSM.GroupItemCounts()
  local counts, items = {}, TSM.ProfileTable("groupItems")
  if type(items) ~= "table" then return counts end
  for key, saved in pairs(items) do
    local path = type(saved) == "string" and saved ~= "" and ShownPath(key, saved) or nil
    if path then counts[path] = (counts[path] or 0) + 1 end
  end
  return counts
end

-- ============================================================================
-- Starting a batch: the backup comes first
-- ============================================================================

-- The batch a change goes into, started (backup first) when none is waiting. Returns the saved batch, or nil +
-- why not (said in plain words).
---@return table|nil store, string|nil why
local function OpenBatch()
  local store = Store()
  if not store then return nil, "The Suite's settings aren't loaded. Nothing was changed." end
  local profile = TSM.Profile()
  if not profile then return nil, "TSM didn't say which profile is active. Nothing was changed." end
  if WaitingTotal(store) > 0 then
    if store.profile and store.profile ~= profile then
      return nil, ("%d group changes are still waiting in your TSM profile \"%s\". Resync and reload or Cancel moves "
        .. "first. Nothing was changed."):format(WaitingTotal(store), store.profile)
    end
    store.profile = store.profile or profile
    return store
  end
  if not backupMaker then return nil, "RoboTools can't back up your TSM setup right now. Nothing was changed." end
  if not Core.SafeCall("TSM groups", "backing up your TSM setup before the group moves", backupMaker) then
    return nil, "Couldn't back up your TSM setup first. Nothing was changed."
  end
  store.profile = profile
  return store
end

-- ============================================================================
-- The item move
-- ============================================================================

-- Puts the item (TSM item string) in `path`, or takes it out of its group when path is nil. The first change of
-- a batch takes a backup first. Returns true when it was written, false when there was nothing to change, or
-- false + why when it couldn't be done. link is kept for the after-reload message.
-- (In the saved moves, `false` stands for "not in a group": a saved table can't hold nil.)
---@param itemString string
---@param path string|nil
---@param link string|nil
---@return boolean changed, string|nil why
function TSM.AssignGroup(itemString, path, link)
  local items, why = TSM.ProfileTable("groupItems")
  if not items then return false, why end
  if path and not TSM.GroupExists(path) then
    return false, ("TSM has no group %s any more. Nothing was changed."):format(TSM.FormatGroup(path))
  end
  local key = TSM.StoredItemKey(itemString, items)
  local groupBefore = key and items[key] or nil
  if not key then
    if not path then return false end -- not grouped, nothing to take out
    key = TSM.NewItemKey(itemString)
  end
  -- (compared as shown: a group a waiting move renamed is the same group under either name)
  if ShownPath(key, groupBefore) == path then return false end
  local store, whyNot = OpenBatch()
  if not store then return false, whyNot end
  items[key] = path
  -- Remember where it was before this batch's first move, so moving it back cancels the move
  local pending = store.pending
  local originalGroup = pending[key] and pending[key].from
  if originalGroup == nil then originalGroup = groupBefore or false end
  local originalNow = originalGroup and TSM.MovedPath(originalGroup, store.groupMoves, 0) or false
  if originalNow == (path or false) then
    items[key] = originalGroup or nil -- (back to exactly what TSM has: a group move still waiting renames it)
    pending[key] = nil
  else
    -- rev: how many group moves are waiting now, so `path` is read in the names they gave by then
    pending[key] = { to = path or false, from = originalGroup, link = link, rev = #store.groupMoves }
  end
  Changed()
  return true
end

-- ============================================================================
-- New groups and group moves
-- ============================================================================

-- The group a new group goes inside: `parent` when TSM has a group by that path (waiting ones count), else ""
-- (the top level)
---@param parent string|nil
---@return string
function TSM.NewGroupParent(parent)
  if type(parent) == "string" and #TSM.GroupLevels(parent) > 0 and TSM.GroupExists(parent) then return parent end
  return ""
end

-- A new group inside `parent` (the top level when left out), waiting for the reload. name = its name, or several
-- with > between them for a group inside a group ("Food > Fish"; the ones above it are made too). Returns its
-- path, or nil + why not.
---@param name string
---@param parent string|nil
---@return string|nil path, string|nil why
function TSM.AddWaitingGroup(name, parent)
  local levels = TSM.GroupLevels(TSM.NewGroupParent(parent))
  local parentDepth = #levels
  for level in (type(name) == "string" and name or ""):gmatch("[^" .. NAME_SEPARATOR .. "]+") do
    level = strtrim(level)
    if level ~= "" then levels[#levels + 1] = level end
  end
  if #levels == parentDepth then return nil, "A group needs a name." end
  local path = table.concat(levels, TSM.GROUP_SEPARATOR)
  -- (TSM's own separator can't be part of a name: it would be read as another level)
  if #TSM.GroupLevels(path) ~= #levels then return nil, "A group's name can't have a ` in it." end
  if TSM.GroupExists(path, true) or TSM.PlainPathExists(path) then
    return nil, ("There's already a group %s."):format(TSM.FormatGroup(path))
  end
  local store, why = OpenBatch()
  if not store then return nil, why end
  store.newGroups[path] = #store.groupMoves -- (its path is in the names the moves so far gave)
  Changed()
  return path
end

-- Whether a group could be moved inside another (or to the top level, toParent = ""), and the path it would
-- have then. Nothing is changed. Returns the new path, or nil + why not.
---@param from string the group's path as shown now
---@param toParent string the group it would go inside, "" for the top level
---@return string|nil path, string|nil why
function TSM.CheckGroupMove(from, toParent)
  if type(from) ~= "string" or from == "" or not TSM.GroupExists(from) then
    return nil, "That group isn't there any more."
  end
  if type(toParent) ~= "string" or (toParent ~= "" and not TSM.GroupExists(toParent)) then
    return nil, "The group it was going into isn't there any more."
  end
  if toParent == from or toParent:sub(1, #from + 1) == from .. TSM.GROUP_SEPARATOR then
    return nil, "A group can't go inside itself."
  end
  if toParent == TSM.ParentGroup(from) then return nil, "It's already there." end
  local levels = TSM.GroupLevels(from)
  local path = toParent == "" and levels[#levels] or (toParent .. TSM.GROUP_SEPARATOR .. levels[#levels])
  if TSM.GroupExists(path, true) or TSM.PlainPathExists(path, from) then
    return nil, ("There's already a group %s there."):format(TSM.FormatGroup(path))
  end
  return path
end

-- Moves a group, and everything in it, inside another group (or to the top level, toParent = ""). It waits for
-- the reload like every other change: the Suite shows it right away, TSM gets it as the UI reloads or the game
-- closes. Returns the group's new path, or nil + why not.
---@param from string the group's path as shown now
---@param toParent string the group it goes inside, "" for the top level
---@return string|nil path, string|nil why
function TSM.MoveWaitingGroup(from, toParent)
  local path, why = TSM.CheckGroupMove(from, toParent)
  if not path then return nil, why end
  local store, whyNot = OpenBatch()
  if not store then return nil, whyNot end
  store.groupMoves[#store.groupMoves + 1] = { from = from, to = path }
  Changed()
  return path
end

-- Renames a group (it keeps its place; every group and item in it follows), waiting for the reload like a move:
-- it is one, to a new name in the same group. Returns the group's new path, or nil + why not.
---@param from string the group's path as shown now
---@param name string its new name
---@param exact boolean|nil name is the whole level as TSM should have it, number included (the sync numbering groups)
---@return string|nil path, string|nil why
function TSM.RenameWaitingGroup(from, name, exact)
  if type(from) ~= "string" or from == "" or not TSM.GroupExists(from) then
    return nil, "That group isn't there any more."
  end
  name = strtrim(type(name) == "string" and name or "")
  if name == "" then return nil, "A group needs a name." end
  if name:find(TSM.GROUP_SEPARATOR, 1, true) or name:find(NAME_SEPARATOR, 1, true) then
    return nil, "A group's name can't have a ` or a > in it."
  end
  local parent = TSM.ParentGroup(from)
  -- (a numbered group keeps its number: the player renames the plain name, ADR 0020)
  local levels = TSM.GroupLevels(from)
  local number = Core.Order.NumberOf(levels[#levels])
  if number and not exact then name = Core.Order.WithNumber(name, number) end
  local path = parent == "" and name or (parent .. TSM.GROUP_SEPARATOR .. name)
  if path == from then return nil, "It already has that name." end
  if (TSM.GroupExists(path, true) and path:lower() ~= from:lower()) or TSM.PlainPathExists(path, from) then
    return nil, ("There's already a group %s."):format(TSM.FormatGroup(path))
  end
  local store, whyNot = OpenBatch()
  if not store then return nil, whyNot end
  store.groupMoves[#store.groupMoves + 1] = { from = from, to = path }
  Changed()
  return path
end

-- Deletes a group and the groups in it, waiting for the reload like a move: the Suite stops showing them right
-- away, their items show in the group above (out of every group for a top-level one), the way TSM's Groups page
-- deletes. Returns true, or false + why not.
---@param path string the group's path as shown now
---@return boolean deleted, string|nil why
function TSM.DeleteWaitingGroup(path)
  if type(path) ~= "string" or path == "" or not TSM.GroupExists(path) then
    return false, "That group isn't there any more."
  end
  local store, whyNot = OpenBatch()
  if not store then return false, whyNot end
  store.groupMoves[#store.groupMoves + 1] = { from = path, to = false }
  Changed()
  return true
end

-- A group's Do Not Sell was turned on or off (ADR 0013): a waiting change, so the next write makes TSM's
-- operations match (on: they come off it and the groups in it, kept to give back; off: what was kept comes back).
-- Turned back before the write, nothing waits any more. Returns true, or false + why not (backup, another
-- profile's batch).
---@param path string the group's path as shown now
---@return boolean changed, string|nil why
function TSM.MarkDNSChanged(path)
  if type(path) ~= "string" or path == "" or not TSM.GroupExists(path) then
    return false, "That group isn't there any more."
  end
  local shown = ShownStore()
  local waiting = DNSChangeOf(shown, path)
  if waiting then
    shown.dnsChanges[waiting] = nil -- (turned back: TSM already matches)
    Changed()
    return true
  end
  local store, whyNot = OpenBatch()
  if not store then return false, whyNot end
  store.dnsChanges[path] = #store.groupMoves -- (its path is in the names the moves so far gave)
  Changed()
  return true
end

-- Whether there are group moves to offer to undo (made in the profile TSM is on now)
---@return boolean
function TSM.CanUndoMoves()
  local store = Store()
  return store ~= nil and #store.lastMoves > 0 and (store.lastProfile == nil or store.lastProfile == TSM.Profile())
end

-- The group moves the last reload wrote, undone: the same moves the other way round, last one first, waiting
-- like any other. Returns how many, or nil + why not.
---@return integer|nil count, string|nil why
function TSM.UndoLastMoves()
  local store = Store()
  if not store or not TSM.CanUndoMoves() then return nil, "There are no group moves to undo." end
  local count = 0
  for index = #store.lastMoves, 1, -1 do
    local move = store.lastMoves[index]
    local path, why = TSM.MoveWaitingGroup(move.to, TSM.ParentGroup(move.from))
    if not path then
      return count > 0 and count or nil, ("Couldn't undo moving %s: %s"):format(TSM.FormatGroup(move.from), why)
    end
    store.groupMoves[#store.groupMoves].undo = true
    count = count + 1
  end
  return count
end
