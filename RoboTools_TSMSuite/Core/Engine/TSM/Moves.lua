--[[
  The waiting group moves: every change to TSM's groups made in a RoboTools window goes through here (RT Setup's Apply
  and Restore write whole tables instead, after cancelling these). TSM doesn't see a write to its saved groups until it
  loads them again, so a change waits for Sync. A reload or logout without it cancels all but the Do Not Sell changes.
  Nothing in here prints. A call that can't do it returns why. While the shared groups are on, a change is checked
  here and then goes into those instead of the batch (SharedGroups/Edits.lua), and the reads of what shows answer from
  them.

  The batch is what changed since the last reload, saved where the Suite says (Core.UseMovesStore). dnsStash and
  dnsGiven are saved beside it and stay when it's cleared: the stash is the only copy of those operations.
  profile: the TSM profile it was made in, nil when nothing waits. Its writes and its Cancel go to that profile
  pending: { [item key in TSM's items table] = { to, from, link, rev } }. to and from are a group path, or false for
    none. rev is how many group moves were waiting when it was made
  newGroups: { { path, rev }, ... } in the order they were made, groups TSM doesn't have yet. A list, since a path can
    be in it twice: a new group that got another name leaves its first one free for the next
  groupMoves: { { from, to }, ... } oldest first. to = false deletes the group and the groups in it
  dnsChanges: { { path, on, rev, isNew }, ... }, the Do Not Sell edits, a list for the same reason. on = its operations
    come off at the next write, not on = they come back. isNew: on a group TSM didn't have. [group path] = a bare number
    is an older build's edit, left alone for the upgrade (TSM.TakeOldDNSChanges)
  dnsStash: { [profile] = { [group path] = the operations Do Not Sell took off } }, kept to give them back, under the
    path TSM has the group at
  dnsGiven: { [profile] = { [group path] = true } }, groups whose own operations came from RoboTools, not the player, so
    Do Not Sell above them may take those away
  cancelledOnExit: how many changes the last reload or logout cancelled, until the next login says so
  lastMoves and lastProfile were an old Undo's. Never reuse those keys.
]]

local _, ns = ...
local Core = ns.Core
local TSM, SharedGroups = Core.TSM, Core.SharedGroups
local GONE, PARENT_GONE = Core.Config.WHY_GROUP_GONE, Core.Config.WHY_PARENT_GONE

local NAME_SEPARATOR = ">" -- typed between a group and one inside it: "Food > Fish"
-- Why Do Not Sell can't be taken off: nothing kept for the group, and no group above lists an operation
TSM.WHY_NOTHING_TO_GIVE = "no group above it has a TSM operation to give it. Give it one in TSM."

local getStore -- gives the batch's saved table, or nil
local changeListeners = Core.Listeners.NewList("TSM groups", "redrawing the waiting changes")

--- Take where the batch is saved from the Suite, once as it loads
---@param get fun(): table|nil
function Core.UseMovesStore(get)
  getStore = get
end

--- Run callback() after the waiting changes changed
---@param callback fun()
function TSM.OnWaitingChanged(callback)
  changeListeners.Add(callback)
end

--- Get the batch, with any missing table made, or nil when the Suite hasn't offered one
local function GetStore()
  local saved = getStore and getStore()
  if type(saved) ~= "table" then
    return nil
  end

  for _, name in ipairs({ "pending", "newGroups", "groupMoves", "dnsChanges", "dnsStash", "dnsGiven" }) do
    if type(saved[name]) ~= "table" then
      saved[name] = {}
    end
  end

  return saved
end

local function CountEntries(entries)
  local count = 0
  for _ in pairs(entries) do count = count + 1 end
  return count
end

local function CountWaitingTotal(store)
  return CountEntries(store.pending) + #store.newGroups + #store.groupMoves + #store.dnsChanges
end

--- Get the path a new group or a Do Not Sell edit is shown under now. Nil once its group is deleted
local function GetShownEntryPath(store, entry)
  -- A path made before a group move goes through the moves after it, which its rev counts
  return TSM.GetMovedGroupPath(entry.path, store.groupMoves, entry.rev)
end

--- Get the batch if it was made in the profile TSM is on now
local function GetShownStore()
  local store = GetStore()
  if store and (store.profile == nil or store.profile == TSM.GetProfile()) then
    return store
  end
end

--- Get the new groups' paths under the names the group moves give. A deleted one drops out
local function GetShownNewPaths(store)
  local newPaths = {}
  for _, newGroup in ipairs(store.newGroups) do
    newPaths[#newPaths + 1] = GetShownEntryPath(store, newGroup)
  end

  table.sort(newPaths)
  return newPaths
end

--- Get the group each waiting item goes to, under the names the group moves give. False for none
local function GetShownTargets(store)
  local targets = {}
  for key, move in pairs(store.pending) do
    -- Never nil, or the item would show where TSM has it: its new top-level group can be deleted by now
    targets[key] = TSM.GetMovedPath(move.to, store.groupMoves, move.rev or 0) or false
  end
  return targets
end

--- Show the waiting changes all over the Suite, then tell the listeners
local function TellWaitingChanged()
  local store = GetStore()
  if not store then
    return
  end

  -- An emptied batch is over, so the next one takes a new backup
  if CountWaitingTotal(store) == 0 then
    store.profile = nil
  end

  TSM.SetWaitingProfile(store.profile)
  local newPaths = GetShownNewPaths(store)
  TSM.SetWaitingGroupMoves(store.groupMoves)
  TSM.SetWaitingGroupPaths(newPaths)
  TSM.SetWaitingGroups(GetShownTargets(store))
  changeListeners.Tell()
end

-- For MovesWrite.lua and Operations.lua
TSM.parts.Moves = {
  GetStore = GetStore,
  TellWaitingChanged = TellWaitingChanged,
  CountWaitingTotal = CountWaitingTotal,
  GetShownEntryPath = GetShownEntryPath,
}

--- Check whether a group's own operations came from RoboTools, so Do Not Sell may take them away again
---@param path string
---@param profile string|nil the TSM profile (the active one when left out)
---@return boolean
function TSM.IsGivenOperations(path, profile)
  local store = GetStore()
  local givenPaths = store and store.dnsGiven[profile or TSM.GetProfile()]
  return type(givenPaths) == "table" and givenPaths[path] == true
end

--- Counts and reads

--- Count the items waiting to move
---@return integer
function TSM.CountWaitingItems()
  local store = GetStore()
  return store and CountEntries(store.pending) or 0
end

--- Count the new groups waiting for the reload
---@return integer
function TSM.CountWaitingNewGroups()
  local store = GetStore()
  return store and #store.newGroups or 0
end

--- Count the group moves waiting for the reload
---@return integer
function TSM.CountWaitingGroupMoves()
  local store = GetStore()
  return store and #store.groupMoves or 0
end

--- Count everything that waits for the reload
---@return integer
function TSM.CountWaiting()
  local store = GetStore()
  return store and CountWaitingTotal(store) or 0
end

--- Get the item moves that wait in the profile TSM is on. Only read them: TSM.AssignGroup and TSM.CancelWaiting write
---@return table<string, table>
function TSM.GetWaitingMoves()
  local store = GetShownStore()
  return store and store.pending or {}
end

--- Get the group a waiting move takes its item to, as shown now: the one above when it was deleted. Nil for none
---@param move table
---@return string|nil
function TSM.GetMoveTarget(move)
  local store = GetStore()
  return move.to and TSM.GetMovedPath(move.to, store and store.groupMoves or {}, move.rev or 0) or nil
end

--- Get the waiting move of an item, or nil
---@param itemString string
---@return table|nil
function TSM.GetWaitingMove(itemString)
  local store = GetShownStore()
  if not store then
    return nil
  end

  local items = TSM.GetProfileTable("groupItems")
  local key = items and TSM.GetStoredItemKey(itemString, items)
  if not key then
    key = TSM.GetNewItemKey(itemString)
  end

  return store.pending[key]
end

--- Check whether TSM doesn't have an item where it shows yet
---@param itemString string
---@return boolean
function TSM.IsItemWaiting(itemString)
  return TSM.GetWaitingMove(itemString) ~= nil or SharedGroups.IsItemWaiting(itemString)
end

--- Count the items waiting to move into the group shown at a path
---@param path string
---@return integer
function TSM.CountWaitingInto(path)
  local store = GetShownStore()
  local count = 0
  for _, move in pairs(store and store.pending or {}) do
    local landsIn = move.to and TSM.GetMovedPath(move.to, store.groupMoves, move.rev or 0)
    if landsIn == path then
      count = count + 1
    end
  end

  return count
end

--- Find the place in the list of the new group or the Do Not Sell edit shown at a path
local function FindPlace(store, entries, path)
  for place, entry in ipairs(entries) do
    if GetShownEntryPath(store, entry) == path then
      return place
    end
  end
end

--- Get a new group's place in the order they were made, or nil for any other group
---@param path string
---@return integer|nil place
function TSM.GetWaitingGroupPlace(path)
  local store = GetShownStore()
  return store and FindPlace(store, store.newGroups, path) or nil
end

--- Check whether the group shown at a path is a new one
---@param path string
---@return boolean
function TSM.IsGroupWaiting(path)
  return TSM.GetWaitingGroupPlace(path) ~= nil
end

--- Get a group's own Do Not Sell edit: true for on, false for off, nil when none waits for it
---@param path string
---@return boolean|nil on
function TSM.GetDNSEdit(path)
  local store = GetShownStore()
  local place = store and FindPlace(store, store.dnsChanges, path)
  if place then
    return store.dnsChanges[place].on == true
  end

  return nil
end

--- Check whether a Do Not Sell edit waits for a group
---@param path string
---@return boolean
function TSM.IsDNSChangeWaiting(path)
  return TSM.GetDNSEdit(path) ~= nil
end

--- Check whether a group has a change TSM doesn't have yet: its own, or an item moving in or out
---@param path string
---@return boolean
function TSM.HasWaitingChange(path)
  local sharedWaiting = SharedGroups.GetWaiting()
  if sharedWaiting then
    return sharedWaiting.paths[path] == true
  end

  local store = GetShownStore()
  if not store or type(path) ~= "string" then
    return false
  end

  if TSM.IsGroupWaiting(path) or TSM.IsDNSChangeWaiting(path) then
    return true
  end

  for index, move in ipairs(store.groupMoves) do
    if move.to and TSM.GetMovedGroupPath(move.to, store.groupMoves, index) == path then
      return true
    end
  end

  for _, move in pairs(store.pending) do
    local moveCount = move.rev or 0
    if
      (move.to and TSM.GetMovedPath(move.to, store.groupMoves, moveCount) == path)
      or (move.from and TSM.GetMovedPath(move.from, store.groupMoves, 0) == path)
    then
      return true
    end
  end

  return false
end

--- List the groups a group was moved, renamed or deleted out of, so their branch can still show that a change waits
---@return table<string, boolean>
function TSM.GetParentsLeftByMoves()
  local sharedWaiting = SharedGroups.GetWaiting()
  if sharedWaiting then
    return sharedWaiting.parentPaths
  end

  local store, parentPaths = GetShownStore(), {}
  for index, move in ipairs(store and store.groupMoves or {}) do
    -- A move's own path has the names from the moves before it. The ones after it give today's
    local parent = TSM.GetMovedGroupPath(TSM.GetParentGroup(move.from), store.groupMoves, index)
    if parent and parent ~= TSM.BASE_GROUP then
      parentPaths[parent] = true
    end
  end

  return parentPaths
end

--- Get a saved item path under the names the waiting group moves give. An item put there after a move has them already
---@param key string the item's key in TSM's items table
---@param savedPath string|nil
---@return string|nil
local function GetShownPath(key, savedPath)
  if not savedPath then
    return nil
  end

  local store = GetShownStore()
  local move = store and store.pending[key]
  return TSM.GetMovedPath(savedPath, store and store.groupMoves or {}, move and move.rev or 0)
end

--- Get the item's group right now, waiting moves included
---@param itemString string
---@return string|nil
function TSM.GetCurrentGroup(itemString)
  local items = TSM.GetProfileTable("groupItems")
  if not items or SharedGroups.GetView() then
    return TSM.GetGroupPath(itemString)
  end

  local key = TSM.GetStoredItemKey(itemString, items)
  return key and GetShownPath(key, items[key]) or nil
end

--- Count the items in each group as shown now, without its subgroups'
---@return table<string, number>
function TSM.CountGroupItems()
  local counts, view = {}, SharedGroups.GetView()
  if view then
    SharedGroups.ForEachItem(view, function(_, path)
      counts[path] = (counts[path] or 0) + 1
    end)
    return counts
  end

  local items = TSM.GetProfileTable("groupItems")
  if type(items) ~= "table" then
    return counts
  end

  for key, savedPath in pairs(items) do
    local path = type(savedPath) == "string" and savedPath ~= TSM.BASE_GROUP and GetShownPath(key, savedPath) or nil
    if path then
      counts[path] = (counts[path] or 0) + 1
    end
  end

  return counts
end

--- Back up the TSM setup before a batch's first change. False + why when it couldn't
local function CreateSetupBackup()
  local Backups = Core.Backups

  -- One of these is kept: a new one takes the older one's place
  return Core.RunSafely(
    "TSM groups",
    "backing up your TSM setup before the group moves",
    Backups.Create,
    Backups.SETUP,
    Backups.MOVES_KIND,
    { auto = true }
  )
end

--[[
  Get the batch a change goes into, or nil + why. A new one backs up the TSM setup first: no backup, no change.
  Nil too while the shared groups are on or coming in, for a change those can't take yet
]]
---@return table|nil store, string|nil reason
local function OpenBatch()
  local whyShared = SharedGroups.GetRefusal()
  if whyShared then
    return nil, whyShared
  end

  local store = GetStore()
  if not store then
    return nil, Core.Config.WHY_NOT_LOADED
  end

  local profile = TSM.GetProfile()
  if not profile then
    return nil, TSM.WHY_NO_PROFILE .. " Nothing was changed."
  end

  if CountWaitingTotal(store) > 0 then
    if store.profile and store.profile ~= profile then
      return nil,
        (
          '%d group changes are still waiting in your TSM profile "%s". Sync or Cancel '
          .. "first. Nothing was changed."
        ):format(CountWaitingTotal(store), store.profile)
    end

    store.profile = store.profile or profile
    return store
  end

  local isMade, reason = CreateSetupBackup()
  if not isMade then
    return nil,
      ("Couldn't back up your TSM setup first%s. Nothing was changed."):format(
        reason and (" (" .. tostring(reason) .. ")") or ""
      )
  end

  store.profile = profile
  return store
end

--- The item move

--- Write an item's new group into TSM's table and the batch. Back in its old group, its move is dropped
local function RecordItemMove(store, items, key, path, link)
  local groupBefore = items[key]
  items[key] = path

  -- Remember the group from before the batch, so moving the item back cancels the move
  local pendingMoves = store.pending
  local originalGroup = pendingMoves[key] and pendingMoves[key].from
  if originalGroup == nil then
    originalGroup = groupBefore or false
  end

  local originalNow = originalGroup and TSM.GetMovedPath(originalGroup, store.groupMoves, 0) or false
  if originalNow == (path or false) then
    -- The path TSM has, not the shown one, since a waiting group move still renames it
    items[key] = originalGroup or nil
    pendingMoves[key] = nil
  else
    -- `path` has the names the group moves gave by now. rev says how many there were
    pendingMoves[key] = { to = path or false, from = originalGroup, link = link, rev = #store.groupMoves }
  end
end

--- Put an item in a group, or take it out of its group when path is nil. False with no reason: nothing to change
---@param itemString string
---@param path string|nil
---@param link string|nil
---@return boolean changed, string|nil reason
function TSM.AssignGroup(itemString, path, link)
  local items, reason = TSM.GetProfileTable("groupItems")
  if not items then
    return false, reason
  end

  if path and not TSM.DoesGroupExist(path) then
    return false, ("TSM has no group %s any more. Nothing was changed."):format(TSM.FormatGroup(path))
  end

  if SharedGroups.GetView() then
    if TSM.GetGroupPath(itemString) == path then
      return false
    end

    SharedGroups.MoveItem(itemString, path)
    return true
  end

  local key = TSM.GetStoredItemKey(itemString, items)
  local groupBefore = key and items[key] or nil
  if not key then
    if not path then
      -- Not grouped, so there's nothing to take out
      return false
    end

    key = TSM.GetNewItemKey(itemString)
  end

  -- Compared as shown: a renamed group is the same one under either name
  if GetShownPath(key, groupBefore) == path then
    return false
  end

  local store, refusal = OpenBatch()
  if not store then
    return false, refusal
  end

  RecordItemMove(store, items, key, path, link)
  TellWaitingChanged()
  return true
end

--- New groups and group moves

--- Get the group a new group goes in: `parent` if it's there, waiting ones too, else the top level ("")
---@param parent string|nil
---@return string
function TSM.GetNewGroupParent(parent)
  if type(parent) == "string" and #TSM.SplitGroupPath(parent) > 0 and TSM.DoesGroupExist(parent) then
    return parent
  end
  return TSM.BASE_GROUP
end

--- Make a new group, waiting for the reload. "Food > Fish" makes a group inside a group. Gives its path, or nil + why
---@param name string
---@param parent string|nil
---@return string|nil path, string|nil reason
function TSM.AddWaitingGroup(name, parent)
  local levels = TSM.SplitGroupPath(TSM.GetNewGroupParent(parent))
  local parentDepth = #levels
  for level in (type(name) == "string" and name or ""):gmatch("[^" .. NAME_SEPARATOR .. "]+") do
    level = strtrim(level)
    if level ~= "" then
      levels[#levels + 1] = level
    end
  end

  if #levels == parentDepth then
    return nil, TSM.WHY_NO_GROUP_NAME
  end

  local path = table.concat(levels, TSM.GROUP_SEPARATOR)
  -- TSM's own separator in a name would be read as another level
  if #TSM.SplitGroupPath(path) ~= #levels then
    return nil, "A group's name can't have a ` in it."
  end

  if TSM.DoesGroupExist(path, true) or TSM.DoesPlainPathExist(path) then
    return nil, ("There's already a group %s."):format(TSM.FormatGroup(path))
  end

  if SharedGroups.GetView() then
    return SharedGroups.AddGroup(levels)
  end

  local store, reason = OpenBatch()
  if not store then
    return nil, reason
  end

  -- Its path has the names the moves so far gave
  store.newGroups[#store.newGroups + 1] = { path = path, rev = #store.groupMoves }
  TellWaitingChanged()
  return path
end

--- Check whether a group could move inside another. Changes nothing. Gives the path it would get, or nil + why
---@param from string the group's path as shown now
---@param toParent string the group it would go inside, "" for the top level
---@return string|nil path, string|nil reason
function TSM.CheckGroupMove(from, toParent)
  if not TSM.DoesGroupExist(from) then
    return nil, GONE
  end

  if type(toParent) ~= "string" or (toParent ~= TSM.BASE_GROUP and not TSM.DoesGroupExist(toParent)) then
    return nil, PARENT_GONE
  end

  if TSM.IsUnder(toParent, from) then
    return nil, TSM.WHY_INSIDE_ITSELF
  end

  if toParent == TSM.GetParentGroup(from) then
    return nil, "It's already there."
  end

  local levels = TSM.SplitGroupPath(from)
  local path = toParent == TSM.BASE_GROUP and levels[#levels] or (toParent .. TSM.GROUP_SEPARATOR .. levels[#levels])
  if TSM.DoesGroupExist(path, true) or TSM.DoesPlainPathExist(path, from) then
    return nil, ("There's already a group %s there."):format(TSM.FormatGroup(path))
  end

  return path
end

--- Move a group and all in it inside another, waiting for the reload. Gives its new path, or nil + why
---@param from string the group's path as shown now
---@param toParent string the group it goes inside, "" for the top level
---@return string|nil path, string|nil reason
function TSM.MoveWaitingGroup(from, toParent)
  local path, reason = TSM.CheckGroupMove(from, toParent)
  if not path then
    return nil, reason
  end

  if SharedGroups.GetView() then
    return SharedGroups.MoveGroup(from, toParent)
  end

  local store, refusal = OpenBatch()
  if not store then
    return nil, refusal
  end

  store.groupMoves[#store.groupMoves + 1] = { from = from, to = path }
  TellWaitingChanged()
  return path
end

--- Build the path a group gets from a new name, in the same place
local function BuildRenamedPath(from, name, isExact)
  local parent = TSM.GetParentGroup(from)

  -- The player renames the plain name, so a numbered group keeps its number
  local levels = TSM.SplitGroupPath(from)
  local number = Core.Order.GetNumber(levels[#levels])
  if number and not isExact then
    name = Core.Order.AddNumber(name, number)
  end

  return parent == TSM.BASE_GROUP and name or (parent .. TSM.GROUP_SEPARATOR .. name)
end

--- Rename a group, waiting for the reload like a move. Gives its new path, or nil + why
---@param from string the group's path as shown now
---@param name string its new name
---@param isExact boolean|nil name is the whole level as TSM should have it, number included (the sync numbering groups)
---@return string|nil path, string|nil reason
function TSM.RenameWaitingGroup(from, name, isExact)
  if not TSM.DoesGroupExist(from) then
    return nil, GONE
  end

  name = strtrim(type(name) == "string" and name or "")
  if name == "" then
    return nil, TSM.WHY_NO_GROUP_NAME
  end

  if name:find(TSM.GROUP_SEPARATOR, 1, true) or name:find(NAME_SEPARATOR, 1, true) then
    return nil, "A group's name can't have a ` or a > in it."
  end

  local path = BuildRenamedPath(from, name, isExact)
  if path == from then
    return nil, "It already has that name."
  end

  if (TSM.DoesGroupExist(path, true) and path:lower() ~= from:lower()) or TSM.DoesPlainPathExist(path, from) then
    return nil, ("There's already a group %s."):format(TSM.FormatGroup(path))
  end

  if SharedGroups.GetView() then
    local levels = TSM.SplitGroupPath(path)
    return SharedGroups.RenameGroup(from, levels[#levels])
  end

  local store, reason = OpenBatch()
  if not store then
    return nil, reason
  end

  store.groupMoves[#store.groupMoves + 1] = { from = from, to = path }
  TellWaitingChanged()
  return path
end

--- Delete a group and those in it, waiting for the reload. Its items go to the group above, or to none from the top
---@param path string the group's path as shown now
---@return boolean deleted, string|nil reason
function TSM.DeleteWaitingGroup(path)
  if not TSM.DoesGroupExist(path) then
    return false, GONE
  end

  if SharedGroups.GetView() then
    SharedGroups.DeleteGroup(path)
    return true
  end

  local store, reason = OpenBatch()
  if not store then
    return false, reason
  end

  store.groupMoves[#store.groupMoves + 1] = { from = path, to = false }
  TellWaitingChanged()
  return true
end

--[[
  Turn Do Not Sell on or off for a group at the next write. On takes the operations off it and the groups in it, but
  stops at one where the player set operations. Off brings them back. Asking for the same thing twice changes nothing.
  The caller checks whether the edit is needed at all, and drops one that isn't with TSM.DropDNSEdit.
]]
---@param path string the group's path as shown now
---@param isOn boolean
---@return boolean set, string|nil reason
function TSM.SetDNSEdit(path, isOn)
  if not TSM.DoesGroupExist(path) then
    return false, GONE
  end

  isOn = isOn == true
  local shownStore = GetShownStore()
  local place = shownStore and FindPlace(shownStore, shownStore.dnsChanges, path)
  if place then
    if shownStore.dnsChanges[place].on ~= isOn then
      shownStore.dnsChanges[place].on = isOn
      TellWaitingChanged()
    end

    return true
  end

  local store, reason = OpenBatch()
  if not store then
    return false, reason
  end

  -- Its path has the names the moves so far gave
  local isNew = TSM.GetSavedGroupPath(path) == nil
  store.dnsChanges[#store.dnsChanges + 1] = { path = path, on = isOn, rev = #store.groupMoves, isNew = isNew }
  TellWaitingChanged()
  return true
end

--- Drop a group's waiting Do Not Sell edit, because TSM says the same already
---@param path string the group's path as shown now
---@return boolean dropped
function TSM.DropDNSEdit(path)
  local shownStore = GetShownStore()
  local place = shownStore and FindPlace(shownStore, shownStore.dnsChanges, path)
  if not place then
    return false
  end

  table.remove(shownStore.dnsChanges, place)
  TellWaitingChanged()
  return true
end

--- Hand over the edits an older build left, once. They have no direction, so the upgrade queues them again with one
---@return string[] paths the group paths, sorted
function TSM.TakeOldDNSChanges()
  local store, paths = GetStore(), {}
  for path, edit in pairs(store and store.dnsChanges or {}) do
    if type(edit) ~= "table" then
      paths[#paths + 1] = path
      store.dnsChanges[path] = nil
    end
  end

  table.sort(paths)
  return paths
end
