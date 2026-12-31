--[[
  The shared groups on this account: where they are saved, how they start from TSM's own, which TSM group each one is,
  and the view that every read of a group answers from while they're on (TSM/Groups.lua, TSM/Moves.lua, FileSystem.lua).
  They are on for one TSM profile, and off nothing is saved and every read is TSM's own. TSM is only read here.

  Saved where the Suite says (UseStore), only while they're on
  profile: the TSM profile they belong to. nil once that one is deleted: they show nowhere then, but aren't lost
  account: this account's ID in the stamps
  tree: the groups and items (SharedGroups.lua has its shape)
  tsmGroups: { [group path in TSM] = group ID }, which of them TSM has here, and under what path
  edits: what Cancel would put back, nil when there's nothing (Edits.lua has its shape)
]]

local _, ns = ...
local Core = ns.Core
local TSM, FileSystem, SharedGroups = Core.TSM, Core.FileSystem, Core.SharedGroups

local TOP, BASE_GROUP = SharedGroups.TOP, TSM.BASE_GROUP
local WHY_ON = "The shared groups are on already."
local WHY_WAITING = "Some of your group changes still wait. Sync or Cancel them first."
SharedGroups.WHY_NOT_YET = "RoboTools can't do this with the shared groups yet. Nothing was changed."

local getStore -- callback() -> the saved table above, or nil while they're off
local setStore -- callback(table or nil): puts another one in its place
local currentView -- what GetView worked out last, until something changes

--- Take where the shared groups are saved from the Suite, once as it loads
---@param getter fun(): table|nil
---@param setter fun(saved: table|nil)
function SharedGroups.UseStore(getter, setter)
  getStore, setStore = getter, setter
end

--- Get what is saved, whatever TSM profile is in use. nil: they're off
---@return table|nil
function SharedGroups.GetSaved()
  local saved = getStore and getStore()
  return type(saved) == "table" and saved or nil
end

--- The view

--- Get the last level of a path, number and all
local function GetLastLevel(path)
  local levels = TSM.SplitGroupPath(path)
  return levels[#levels]
end

--- Work out the view of the saved groups (GetView has its shape)
local function CreateView(saved)
  local shown = SharedGroups.CalculateShown(saved.tree)
  local view = { saved = saved, shown = shown, paths = {}, jobs = {}, savedPaths = {}, shownPaths = {} }
  local tsmPaths = {} -- group ID -> its path in TSM
  for path, groupID in pairs(saved.tsmGroups) do tsmPaths[groupID] = path end

  for _, group in pairs(shown.groups) do
    view.paths[#view.paths + 1] = group.path
    if group.job then
      view.jobs[group.path] = { [FileSystem.ROLE_ATTR] = group.job }
    end

    for _, memberID in ipairs(group.members) do
      local tsmPath = tsmPaths[memberID]
      if tsmPath then
        view.shownPaths[tsmPath] = group.path
        view.savedPaths[group.path] = view.savedPaths[group.path] or tsmPath
      end
    end
  end

  table.sort(view.paths)
  return view
end

--[[
  Get what every read of a group answers from, or nil while TSM's own groups answer: the shared ones are off, or belong
  to another TSM profile than the one in use. Only read it.
    saved: what is saved
    shown: SharedGroups.CalculateShown's answer
    paths: every group's path, sorted
    jobs: [path] = its saved attributes, as in FileSystem's groupAttrs
    savedPaths: [path] = where TSM has the group, and shownPaths the other way round. Neither has one TSM hasn't got
]]
---@return table|nil view
function SharedGroups.GetView()
  local saved = SharedGroups.GetSaved()
  if not saved or not saved.profile or saved.profile ~= TSM.GetProfile() then
    return nil
  end

  if not currentView or currentView.saved ~= saved then
    currentView = CreateView(saved)
  end

  return currentView
end

--- Check whether a write of a whole setup is refused for now: the shared groups are what shows, or it goes into theirs
---@param profile string|nil the TSM profile it goes into, when that isn't the one in use
---@return boolean
function SharedGroups.IsReadOnly(profile)
  local saved = SharedGroups.GetSaved()
  return SharedGroups.GetView() ~= nil or (saved ~= nil and profile ~= nil and saved.profile == profile)
end

--- Work the view out again at the next read
local function ForgetView()
  currentView = nil
end

SharedGroups.parts = { ForgetView = ForgetView } -- for Edits.lua

--- Work the view out again, and have everything that shows a group redraw
function SharedGroups.TellChanged()
  ForgetView()
  FileSystem.Refresh()
  TSM.TellGroupsChanged()
end

--- Get the path of the group an item was put in itself, or nil
local function GetOwnPath(view, itemString)
  local groupID = SharedGroups.GetShownGroupID(view.saved.tree, view.shown, itemString)
  if groupID and groupID ~= TOP then
    return view.shown.groups[groupID].path
  end
end

--- Check whether an item was put in a group itself, one that shows
---@param view table
---@param itemString string
---@return boolean
function SharedGroups.HasOwnGroup(view, itemString)
  return GetOwnPath(view, itemString) ~= nil
end

--- Get the path of an item's group, or nil. As in TSM, one with no group of its own is where its base item is
---@param view table
---@param itemString string
---@return string|nil path
function SharedGroups.GetItemPath(view, itemString)
  local path = GetOwnPath(view, itemString)
  if path then
    return path
  end

  local baseItem = Core.Item.GetKey(itemString)
  return baseItem and GetOwnPath(view, baseItem)
end

--- Run callback(itemString, path) for every item that was put in a group
---@param view table
---@param callback fun(itemString: string, path: string)
function SharedGroups.ForEachItem(view, callback)
  for itemString in pairs(view.saved.tree.items) do
    local path = GetOwnPath(view, itemString)
    if path then
      callback(itemString, path)
    end
  end
end

--- Which TSM group each one is

--- Sort TSM's groups by the path of the group they're in, as { path, fullName, plainName }
local function GetTSMLevels(paths)
  local levels = {}
  for _, path in ipairs(paths) do
    local parentPath, fullName = TSM.GetParentGroup(path), GetLastLevel(path)
    levels[parentPath] = levels[parentPath] or {}
    table.insert(
      levels[parentPath],
      { path = path, fullName = fullName, plainName = Core.Order.GetPlainName(fullName) }
    )
  end

  return levels
end

--- Sort the shown groups by the ID of the group they're in
local function GetShownLevels(view)
  local levels = {}
  for _, path in ipairs(view.paths) do
    local group = view.shown.groups[view.shown.ids[path]]
    levels[group.parent] = levels[group.parent] or {}
    table.insert(levels[group.parent], group)
  end

  return levels
end

--- Find a group of TSM's with this name that no shared group is yet. An order number doesn't matter unless isExact
local function FindTSMGroup(tsmGroups, level, fullName, isExact)
  local plainName = Core.Order.GetPlainName(fullName)
  for _, group in ipairs(level) do
    local isSame = group.fullName == fullName or (not isExact and group.plainName == plainName)
    if isSame and not tsmGroups[group.path] then
      return group.path
    end
  end
end

--[[
  Note which TSM group each shared one is, by its name and place, for those that have none yet. One that was noted keeps
  its TSM group whatever either is called now, until TSM doesn't have it any more. Returns whether a note changed
]]
local function MatchGroups(saved)
  local paths = TSM.GetRawGroupPaths(saved.profile)
  -- TSM's data isn't there, which doesn't mean its groups are gone
  if not paths then
    return false
  end

  local isInTSM, isChanged, tsmGroups = {}, false, saved.tsmGroups
  for _, path in ipairs(paths) do isInTSM[path] = true end
  for path in pairs(tsmGroups) do
    if not isInTSM[path] then
      tsmGroups[path], isChanged = nil, true
    end
  end

  local view = CreateView(saved)
  local tsmLevels, shownLevels = GetTSMLevels(paths), GetShownLevels(view)

  local function MatchLevel(parentID, tsmParentPath)
    local groups, tsmLevel = shownLevels[parentID] or {}, tsmLevels[tsmParentPath] or {}
    -- The same name with its number first, or "Herbs" could take the "010 - Herbs" that is another group's
    for _, isExact in ipairs({ true, false }) do
      for _, group in ipairs(groups) do
        local tsmPath = not view.savedPaths[group.path] and FindTSMGroup(tsmGroups, tsmLevel, group.fullName, isExact)
        if tsmPath then
          tsmGroups[tsmPath], view.savedPaths[group.path], isChanged = group.id, tsmPath, true
        end
      end
    end

    for _, group in ipairs(groups) do
      local tsmPath = view.savedPaths[group.path]
      -- TSM can list a group without the one above it, so look in there too. In one it does list, only when it's ours
      local missingPath = tsmParentPath == BASE_GROUP and group.fullName
        or (tsmParentPath .. TSM.GROUP_SEPARATOR .. group.fullName)
      if tsmPath or not isInTSM[missingPath] then
        MatchLevel(group.id, tsmPath or missingPath)
      end
    end
  end

  MatchLevel(TOP, BASE_GROUP)
  return isChanged
end

--- Look again which TSM group each shared one is, after TSM's groups may have changed
function SharedGroups.FollowTSM()
  local saved = SharedGroups.GetSaved()
  if saved and saved.profile and MatchGroups(saved) then
    ForgetView()
  end
end

--- On and off

--- Read a TSM profile's groups, their jobs and their items into a new tree. None of it is anyone's change. nil + why
local function ReadTSM(profile, account)
  local paths, whyGroups = TSM.GetRawGroupPaths(profile)
  if not paths then
    return nil, whyGroups
  end

  local items, whyItems = TSM.GetProfileTable("groupItems", profile)
  if not items then
    return nil, whyItems
  end

  local tree, groupIDs, lastCount = SharedGroups.NewTree(), { [BASE_GROUP] = TOP }, 0
  local stamp = SharedGroups.BuildStamp(SharedGroups.UNCHANGED, account)
  local readAt = SharedGroups.BuildStamp(GetServerTime(), account)

  --- Add a group, and first the ones above it. Returns its ID
  local function AddGroup(path)
    if groupIDs[path] then
      return groupIDs[path]
    end

    local parentID, level = AddGroup(TSM.GetParentGroup(path)), GetLastLevel(path)
    groupIDs[path], lastCount = SharedGroups.NewGroupID(tree, readAt, lastCount)
    SharedGroups.SetGroup(tree, groupIDs[path], {
      name = Core.Order.GetPlainName(level),
      parent = parentID,
      number = Core.Order.GetNumber(level) or false,
      job = FileSystem.GetGroupAttr(path, FileSystem.ROLE_ATTR, profile) or false,
      deleted = false,
    }, stamp)
    return groupIDs[path]
  end

  for _, path in ipairs(paths) do AddGroup(path) end
  for itemString, path in pairs(items) do
    local groupID = groupIDs[path]
    if groupID and groupID ~= TOP then
      SharedGroups.SetItem(tree, itemString, groupID, stamp)
    end
  end

  return tree
end

--- Turn the shared groups on for the TSM profile in use, starting from the groups it has. False comes with why
---@return boolean started, string|nil reason
function SharedGroups.Start()
  if SharedGroups.GetSaved() then
    return false, WHY_ON
  end

  local profile = TSM.GetProfile()
  if not profile then
    return false, TSM.WHY_NO_PROFILE
  end

  if TSM.CountWaiting() > 0 then
    return false, WHY_WAITING
  end

  local link = Core.AccountSync.GetSavedLink()
  local account = link and link.id or Core.AccountSync.Members.NewID()
  local tree, reason = ReadTSM(profile, account)
  if not tree then
    return false, reason
  end

  local saved = { profile = profile, account = account, tree = tree, tsmGroups = {} }
  MatchGroups(saved)
  setStore(saved)
  SharedGroups.TellChanged()
  return true
end

--- Turn the shared groups off and forget them. Every window shows TSM's own groups again
function SharedGroups.Stop()
  setStore(nil)
  SharedGroups.TellChanged()
end

-- A deleted TSM profile's name can be a renamed one's next, so that one lets go first
Core.ProfileMatch.OnGone(function(profile)
  local saved = SharedGroups.GetSaved()
  if saved and saved.profile == profile then
    saved.profile = nil
  end
end)

Core.ProfileMatch.OnRenamed(function(oldName, newName)
  local saved = SharedGroups.GetSaved()
  if saved and saved.profile == oldName then
    saved.profile = newName
  end
end)
