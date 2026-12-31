--[[
  The shared groups written into TSM. What waits is never kept as a list: it's what the shared groups have and TSM
  hasn't, worked out from how TSM was at the last look (saved.read). So nothing that waits can get lost.

  Written as the game closes, by any reload or logout, with RT Bags off too. TSM loads it at the next login. Whole new
  tables take the place of TSM's own, after a backup. Until the player clicked Sync once, only Sync writes. Nothing is
  written while another TSM profile is in use, while RoboTools isn't set up, or while a loss waits for its answer
]]

local _, ns = ...
local Core = ns.Core
local TSM, FileSystem, Backups, SharedGroups = Core.TSM, Core.FileSystem, Core.Backups, Core.SharedGroups
local ForgetView = SharedGroups.parts.ForgetView

local TOP, BASE, BASE_GROUP = SharedGroups.TOP, SharedGroups.BASE, TSM.BASE_GROUP
local DAY = "^%d+%-%d+%-%d+" -- a backup's date without its time
local MANY_GONE = 5 -- groups or items a write takes out of TSM, or all of them, for a backup of its own

local canWrite -- callback() -> whether RoboTools may write into TSM now

--- Have callback() say whether anything may be written now. The Suite calls it once
---@param callback fun(): boolean
function SharedGroups.SetWriteCheck(callback)
  canWrite = callback
end

--- What TSM should have

--- Check whether TSM said no to exactly this before
local function IsRefused(saved, kind, key, value)
  local refused = saved.refused and saved.refused[kind]
  return refused ~= nil and value ~= nil and refused[key] == value
end

--- Get an operation's or a source's text from the tree, or nil. One that TSM refused stays as TSM has it
local function GetText(saved, kind, key)
  local entry = saved.tree[kind][key]
  local text = entry and (select(2, SharedGroups.SplitItemText(entry)))
  if IsRefused(saved, kind, key, text) then
    local readText = saved.read[kind][key]
    return readText ~= "" and readText or nil
  end

  return text
end

--- Work out which group each item should be in
local function CalculateWantedItems(view)
  local tree, groups, homes = view.saved.tree, view.shown.groups, view.shown.homes
  local readItems, items = view.saved.read.items, {}
  for itemString, itemText in pairs(tree.items) do
    local _, groupID = SharedGroups.SplitItemText(itemText)
    local group = groups[homes[groupID]]
    if group and IsRefused(view.saved, "items", itemString, group.path) then
      items[itemString] = view.shownPaths[readItems[itemString]]
    elseif group then
      items[itemString] = group.path
    elseif groupID ~= TOP and not tree.groups[groupID] then
      -- Its group isn't here yet, so it stays where TSM has it
      items[itemString] = view.shownPaths[readItems[itemString]]
    end
  end

  return items
end

--[[
  Create what answers for operations while more may be on their way: getText(key), the text TSM should have, or nil, and
  canName(key), whether a group in TSM can list it. A new text waits until all it takes a setting from is here
]]
local function CreateOperationReader(saved)
  local tsmOperations = TSM.GetSetupPart("operations", saved.profile)
  local wholeKeys = {}

  local function IsInTSM(key)
    local kind, name = SharedGroups.SplitOperationKey(key)
    local kindOperations = type(tsmOperations) == "table" and tsmOperations[kind]
    return type(kindOperations) == "table" and type(kindOperations[name]) == "table"
  end

  --- One that never crosses, like one that's too big, can still be in this TSM
  local function FindText(key)
    return GetText(saved, "operations", key) or (IsInTSM(key) and "") or nil
  end

  local function IsWhole(key)
    if wholeKeys[key] == nil then
      wholeKeys[key] = SharedGroups.IsWholeOperation(key, FindText)
    end

    return wholeKeys[key]
  end

  local function ReadText(key)
    if IsWhole(key) then
      return GetText(saved, "operations", key)
    end

    local readText = saved.read.operations[key]
    return readText ~= "" and readText or nil
  end

  return ReadText, function(key) return IsWhole(key) or IsInTSM(key) end
end

--- Work out what TSM's profile should have: SharedGroups.ReadTSMProfile's shape
local function CalculateWanted(view)
  local saved, wanted = view.saved, { groups = {} }
  local getOperationText, canName = CreateOperationReader(saved)

  --- readText: what TSM has there. It stays when TSM refused the other before
  local function GetOwnText(path, ownText, readText)
    ownText = SharedGroups.RemoveMissingOperations(ownText, canName)
    return readText and IsRefused(saved, "groups", path, ownText) and readText or ownText
  end

  local base, baseText = saved.tree.groups[BASE], saved.read.groups[BASE_GROUP]
  if base and base.operations then
    baseText = GetOwnText(BASE_GROUP, base.operations, baseText)
  end
  wanted.groups[BASE_GROUP] = baseText or ""

  for _, group in pairs(view.shown.groups) do
    local readText = saved.read.groups[view.savedPaths[group.path]]
    wanted.groups[group.path] = GetOwnText(group.path, group.operations, readText)
  end

  wanted.items = CalculateWantedItems(view)
  wanted.operations = SharedGroups.ListUsedOperations(wanted.groups, getOperationText)
  wanted.sources = SharedGroups.ListUsedSources(wanted.operations, function(name)
    return GetText(view.saved, "sources", name)
  end)
  return wanted
end

--- What waits

--- Note that a shown group has something that waits, and how much of what
local function AddWaiting(waiting, countName, path)
  waiting[countName] = waiting[countName] + 1
  if path then
    waiting.paths[path] = true
  end
end

--- Check whether TSM has a shown group under the same name and in the same place
local function IsInPlace(view, group)
  local tsmPath, parent = view.savedPaths[group.path], view.shown.groups[group.parent]
  if not tsmPath then
    return false
  end

  local tsmParent = BASE_GROUP
  if parent then
    tsmParent = view.savedPaths[parent.path]
  end

  return tsmParent ~= nil and tsmPath == TSM.JoinGroupPath(tsmParent, group.fullName)
end

--- Count the groups that are new, gone, or have another name or place than in TSM
local function AddGroups(view, wanted, waiting)
  for _, group in pairs(view.shown.groups) do
    if not IsInPlace(view, group) and not IsRefused(view.saved, "groups", group.path, wanted.groups[group.path]) then
      AddWaiting(waiting, "groups", group.path)
    end
  end

  for path in pairs(view.saved.read.groups) do
    local shownPath = view.shownPaths[path]
    -- Gone, moved away, or one of two that are one group by now
    if path ~= BASE_GROUP and (not shownPath or view.savedPaths[shownPath] ~= path) then
      AddWaiting(waiting, "groups")
    end

    local parentPath = view.shownPaths[TSM.GetParentGroup(path)]
    if parentPath and (not shownPath or TSM.GetParentGroup(shownPath) ~= parentPath) then
      waiting.parentPaths[parentPath] = true
    end
  end
end

--- Count the items that TSM has somewhere else, or not at all
local function AddItems(view, wanted, waiting)
  local readItems = view.saved.read.items
  for itemString, path in pairs(wanted.items) do
    local readPath = readItems[itemString]
    if (not readPath or view.shownPaths[readPath] ~= path) and not IsRefused(view.saved, "items", itemString, path) then
      AddWaiting(waiting, "items", path)
      waiting.itemStrings[itemString] = true
    end
  end

  for itemString, readPath in pairs(readItems) do
    if wanted.items[itemString] == nil then
      AddWaiting(waiting, "items", view.shownPaths[readPath])
      waiting.itemStrings[itemString] = true
    end
  end
end

--- Count the groups with other operations of their own, and the operations and custom sources that say something else
local function AddOperations(view, wanted, waiting)
  local saved = view.saved
  for path, ownText in pairs(wanted.groups) do
    local tsmPath = path == BASE_GROUP and path or view.savedPaths[path]
    local readText = tsmPath and saved.read.groups[tsmPath]
    if readText and readText ~= ownText and not IsRefused(saved, "groups", path, ownText) then
      AddWaiting(waiting, "operations", path)
    end
  end

  for _, kind in ipairs({ "operations", "sources" }) do
    for key, text in pairs(wanted[kind]) do
      if saved.read[kind][key] ~= text and not IsRefused(saved, kind, key, text) then
        AddWaiting(waiting, "operations")
      end
    end
  end
end

--[[
  Get what waits to go into TSM, or nil when the shared groups aren't what shows. Only read it
    groups, items, operations: how many of each
    paths: { [path] = true }, the shown groups with something of their own that waits
    parentPaths: the same, for those a group was moved or deleted out of
    itemStrings: { [item in TSM's table] = true }, the items that wait
]]
---@return table|nil waiting
function SharedGroups.GetWaiting()
  local view = SharedGroups.GetView()
  if not view or not view.saved.read then
    return nil
  end

  if not view.waiting then
    local wanted = CalculateWanted(view)
    local waiting = { groups = 0, items = 0, operations = 0, paths = {}, parentPaths = {}, itemStrings = {} }
    AddGroups(view, wanted, waiting)
    AddItems(view, wanted, waiting)
    AddOperations(view, wanted, waiting)
    view.waiting = waiting
  end

  return view.waiting
end

--- Check whether any of it waits
---@return boolean
function SharedGroups.HasWaiting()
  local waiting = SharedGroups.GetWaiting()
  return waiting ~= nil and waiting.groups + waiting.items + waiting.operations > 0
end

--- Check whether an item waits to be put in its group, or to be taken out of one
---@param itemString string
---@return boolean
function SharedGroups.IsItemWaiting(itemString)
  local view, waiting = SharedGroups.GetView(), SharedGroups.GetWaiting()
  if not waiting then
    return false
  end

  if waiting.itemStrings[itemString] or SharedGroups.HasOwnGroup(view, itemString) then
    return waiting.itemStrings[itemString] == true
  end

  local baseItem = Core.Item.GetKey(itemString)
  return baseItem ~= nil and waiting.itemStrings[baseItem] == true
end

--- Check whether a reload or logout writes what waits. Until the first Sync, and while the setup is pending, none does
---@return boolean canSync whether Sync would write it
---@return boolean isAutomatic whether any reload or logout does too
function SharedGroups.CanWrite()
  local saved = SharedGroups.GetSaved()
  local canSync = saved ~= nil and not saved.joining and not saved.loss and (not canWrite or canWrite())
  return canSync, canSync and saved.hasSynced == true
end

--- Writing

--- Check that every group's parent and every item's group is in there: TSM drops an item whose group isn't
local function IsWhole(wanted)
  for path in pairs(wanted.groups) do
    if path ~= BASE_GROUP and wanted.groups[TSM.GetParentGroup(path)] == nil then
      return false
    end
  end

  for _, path in pairs(wanted.items) do
    if wanted.groups[path] == nil then
      return false
    end
  end

  return true
end

--- List the operations that differ from TSM's, by kind and name as TSM saves them
local function ListChangedOperations(read, wanted)
  local operations = {}
  for key, text in pairs(wanted.operations) do
    local kind, name = SharedGroups.SplitOperationKey(key)
    local operation = read.operations[key] ~= text and kind and Core.DataText.Deserialize(text)
    if type(operation) == "table" then
      operations[kind] = operations[kind] or {}
      operations[kind][name] = operation
    end
  end

  return operations
end

--- List what a write changes, as { [kind] = { [key] = true } }
local function ListWritten(read, wanted)
  local written = {}
  for kind, entries in pairs(wanted) do
    written[kind] = {}
    for key, value in pairs(entries) do
      if read[kind][key] ~= value then
        written[kind][key] = true
      end
    end
  end

  return written
end

--- Put what TSM should have in its saved data. The caller made a backup. False comes with why
local function WriteWanted(saved, wanted)
  local read, profile = saved.read, saved.profile
  if not IsWhole(wanted) then
    return false, "the groups don't fit together"
  end

  -- First what a group names, so it never names what isn't there
  local operationsKey = TSM.GetSetupKey("operations", profile)
  local skippedKinds, reason = TSM.MergeOperations(operationsKey, ListChangedOperations(read, wanted))
  if not skippedKinds then
    return false, reason
  end

  for name, text in pairs(wanted.sources) do
    local format, priceText = SharedGroups.SplitSourceText(text)
    if read.sources[name] ~= text and priceText then
      TSM.SetCustomSource(name, priceText, format ~= "" and format or nil)
    end
  end

  local groupsBefore = TSM.GetProfileTable("groups", profile)
  local isWritten, whyGroups = TSM.WriteGroupData(profile, "groups", SharedGroups.BuildTSMGroups(wanted.groups), false)
  if not isWritten then
    return false, whyGroups
  end

  local hasItems, whyItems = TSM.WriteGroupData(profile, "groupItems", wanted.items, false)
  if not hasItems then
    -- Half of it would look like the player's edits at the next login
    TSM.WriteGroupData(profile, "groups", groupsBefore, false)
  end

  return hasItems, whyItems
end

--- Check whether today's backup of this TSM profile is there already
local function HasBackupOfToday(profile)
  for _, entry in ipairs(Backups.GetList(Backups.SETUP)) do
    if entry.kind == Backups.GROUPS_KIND then
      return entry.profile == profile and tostring(entry.date):match(DAY) == date("!%Y-%m-%d")
    end
  end

  return false
end

--- Check whether a write takes many groups or items out of TSM. One that moves or gets another name isn't taken out
local function IsTakingMany(view, wanted)
  local read = view.saved.read
  local groupCount, goneGroups, itemCount, goneItems = 0, 0, 0, 0
  for path in pairs(read.groups) do
    if path ~= BASE_GROUP then
      groupCount = groupCount + 1
      goneGroups = goneGroups + (view.shownPaths[path] and 0 or 1)
    end
  end

  for itemString in pairs(read.items) do
    itemCount = itemCount + 1
    goneItems = goneItems + (wanted.items[itemString] and 0 or 1)
  end

  return (goneGroups > 0 and goneGroups >= math.min(MANY_GONE, groupCount))
    or (goneItems > 0 and goneItems >= math.min(MANY_GONE, itemCount))
end

--- Pick the kind of backup a write gets (Backups.lua), or nil when today's is enough. None uses a normal place
local function PickBackupKind(view, wanted, isSync)
  if view.saved.hasJoined then
    return Backups.JOINED_KIND
  end

  if IsTakingMany(view, wanted) then
    return Backups.REMOVED_KIND
  end

  if not HasBackupOfToday(view.saved.profile) then
    return Backups.GROUPS_KIND
  end

  return isSync and Backups.MOVES_KIND or nil
end

--- Run write() with a backup of that kind first, or without one
local function RunWithBackup(saved, kind, write)
  local options = { auto = true, profile = saved.profile, context = "writing the shared groups into TSM" }
  if kind then
    return Backups.RunWithBackup(Backups.SETUP, kind, options, write)
  end

  local hasRun, isWritten, reason = Core.RunSafely("Sync", options.context, function()
    return true, write()
  end)
  return hasRun and isWritten or false, hasRun and reason or Backups.WHY_STOPPED
end

--- Save the shown groups' jobs as TSM's groups' own, so RT Setup and the backups know them, and after unlinking too
local function SaveJobs(view)
  for path, groupID in pairs(view.shown.ids) do
    local job = view.shown.groups[groupID].job or nil
    FileSystem.SaveGroupAttr(path, FileSystem.ROLE_ATTR, job, view.saved.profile)
  end
end

--- Note how TSM is after a write. What no group uses any more is still there as it was
local function NoteWritten(view, wanted)
  local saved = view.saved
  saved.written = ListWritten(saved.read, wanted)
  -- TSM gets something else there now, so what it refused before can be tried again after this
  for kind, refused in pairs(saved.refused or {}) do
    for key in pairs(saved.written[kind] or {}) do
      if refused[key] ~= wanted[kind][key] then
        refused[key] = nil
      end
    end
  end

  for _, kind in ipairs({ "operations", "sources" }) do
    for key, text in pairs(saved.read[kind]) do
      wanted[kind][key] = wanted[kind][key] or text
    end
  end

  saved.read, saved.edits, saved.hasJoined = wanted, nil, nil
  saved.tsmGroups = {}
  for path, groupID in pairs(view.shown.ids) do
    saved.tsmGroups[path] = groupID
  end
  SaveJobs(view)
  Core.Sync.MarkSyncing(saved.profile)
  ForgetView()
end

--[[
  Write what waits into TSM as the game closes. isSync: the player asked for it, and from then on it needs no asking.
  What is written is no edit to cancel any more
]]
---@param isSync boolean
function SharedGroups.WriteOnExit(isSync)
  -- What the player changed in TSM's window since the last look goes first, or the write would undo it
  SharedGroups.FollowTSM(true)
  local view = SharedGroups.GetView()
  local canSync, isAutomatic = SharedGroups.CanWrite()
  if not view or not canSync or not (isSync or isAutomatic) then
    return
  end

  local saved = view.saved
  saved.hasSynced = true
  if not SharedGroups.HasWaiting() then
    -- TSM has all of it. Only RoboTools' own jobs can still be others
    saved.hasJoined = nil
    return SaveJobs(view)
  end

  local wanted = CalculateWanted(view)
  local isWritten, reason = RunWithBackup(saved, PickBackupKind(view, wanted, isSync), function()
    return WriteWanted(saved, wanted)
  end)
  saved.whyNotWritten = not isWritten and tostring(reason) or nil
  if isWritten then
    NoteWritten(view, wanted)
  end
end

--- Take why the last reload or logout couldn't write, once
---@return string|nil reason
function SharedGroups.TakeWriteProblem()
  local saved = SharedGroups.GetSaved()
  local reason = saved and saved.whyNotWritten
  if saved then
    saved.whyNotWritten = nil
  end

  return reason
end
