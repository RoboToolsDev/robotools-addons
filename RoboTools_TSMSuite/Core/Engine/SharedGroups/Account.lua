--[[
  The shared groups on this account: where they are saved, how they start from TSM's own, which TSM group each one is,
  and the view that every read of a group answers from while they're on (TSM/Groups.lua, TSM/Moves.lua, FileSystem.lua).
  They are on for one TSM profile, and off nothing is saved and every read is TSM's own. TSM is only read here:
  FromTSM.lua takes what changed there, and Write.lua writes.

  Saved where the Suite says (UseStore), only while they're on
  profile: the TSM profile they belong to. nil once that one is deleted: they show nowhere then, but aren't lost
  account: this account's ID in the stamps
  set: which shared groups these are. Every account that joined them has the same one, and only those merge
  joining: true while they come in from another account. TSM's own groups show until all are here
  tree: the groups and items (SharedGroups.lua has its shape)
  tsmGroups: { [group path in TSM] = group ID }, which of them TSM has here, and under what path
  edits: what Cancel would put back, nil when there's nothing (Edits.lua has its shape)
  read: how TSM was at the last look (Operations.lua, ReadTSMProfile), so what is different now was changed there
  written, refused: what the last write changed, and what TSM didn't take of it (FromTSM.lua)
  loss: most of it is gone from TSM and the player hasn't said yet what that is, as counts (FromTSM.lua)
  isExpected: true from RT Setup's Apply or Restore until the next look, so what is gone then is no loss
  hasSynced: the player clicked Sync once, so a reload or logout writes too (Write.lua)
  hasJoined: true from joining until the first write, which keeps its backup
  whyNotWritten: why the last reload or logout couldn't write, until the player was told
  newRefusedCount: how many changes TSM didn't take with the last write, until the player was told
  givenUp: the unlinked accounts whose later changes were given up already, as one text (Crossing.lua)
]]

local _, ns = ...
local Core = ns.Core
local TSM, FileSystem, SharedGroups = Core.TSM, Core.FileSystem, Core.SharedGroups
local AccountSync = Core.AccountSync

local TOP, BASE_GROUP = SharedGroups.TOP, TSM.BASE_GROUP
local FIRST_LOOK_SECONDS = 1 -- between two checks whether the shared groups' TSM profile is in use
local WHY_ON = "The shared groups are on already."
local WHY_WAITING = "Some of your group changes still wait. Sync or Cancel them first."
local WHY_NOT_LINKED = "Link your other account first."
local BASE = SharedGroups.BASE
local WHY_JOIN = "Another of your accounts has shared groups already. Join those."
local WHY_NONE_THERE = "None of your other accounts in the game has shared groups to join."
local WHY_JOINING = "Your other account's groups are still coming in. Nothing was changed."
SharedGroups.WHY_NOT_YET = "RoboTools can't do this with the shared groups yet. Nothing was changed."

local getStore -- callback() -> the saved table above, or nil while they're off
local setStore -- callback(table or nil): puts another one in its place
local currentView -- what GetView worked out last, until something changes
local movedListeners = Core.Listeners.NewList("TSM groups", "keeping what a group had after another account moved it")
local joinedListeners = Core.Listeners.NewList("TSM groups", "saying that the shared groups are here")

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
  Get what every read of a group answers from, or nil while TSM's own groups answer: the shared ones are off, still
  coming in, or belong to another TSM profile than the one in use. Only read it.
    saved: what is saved
    shown: SharedGroups.CalculateShown's answer
    paths: every group's path, sorted
    jobs: [path] = its saved attributes, as in FileSystem's groupAttrs
    savedPaths: [path] = where TSM has the group, and shownPaths the other way round. Neither has one TSM hasn't got
]]
---@return table|nil view
function SharedGroups.GetView()
  local saved = SharedGroups.GetSaved()
  if not saved or saved.joining or not saved.profile or saved.profile ~= TSM.GetProfile() then
    return nil
  end

  if not currentView or currentView.saved ~= saved then
    currentView = CreateView(saved)
  end

  return currentView
end

--[[
  Get why a change that isn't one of the shared groups' own is refused, or nil when it isn't: they are what shows, or
  they're still coming in
]]
---@return string|nil reason
function SharedGroups.GetRefusal()
  local saved = SharedGroups.GetSaved()
  if not saved or not saved.profile or saved.profile ~= TSM.GetProfile() then
    return nil
  end

  return saved.joining and WHY_JOINING or SharedGroups.WHY_NOT_YET
end

--- Get why nothing may write groups into a TSM profile now, or nil when it may: the shared ones are still coming in
---@param profile string|nil the profile it goes into, when that isn't the one in use
---@return string|nil reason
function SharedGroups.GetWriteRefusal(profile)
  local saved = SharedGroups.GetSaved()
  local isTheirs = saved and saved.profile and (saved.profile == TSM.GetProfile() or saved.profile == profile)
  return isTheirs and saved.joining and WHY_JOINING or nil
end

--- Work the view out again at the next read
local function ForgetView()
  currentView = nil
end

--- Work out again what waits for TSM, after anything in the tree changed
function SharedGroups.ForgetWaiting()
  if currentView then
    currentView.waiting = nil
  end
end

SharedGroups.parts = { ForgetView = ForgetView } -- for Edits.lua, FromTSM.lua and Write.lua

--- Work the view out again, and have everything that shows a group redraw
function SharedGroups.TellChanged()
  ForgetView()
  FileSystem.Refresh()
  TSM.TellGroupsChanged()
end

--[[
  Run callback(moves) after another account's changes gave groups another path, and before anything redraws. moves is
  { { from, to }, ... }, one for every such group, the ones inside a moved group too. Whoever keeps something by a
  group's path takes it along here
]]
---@param callback fun(moves: { from: string, to: string }[])
function SharedGroups.OnGroupsMoved(callback)
  movedListeners.Add(callback)
end

--- List the groups that show under another path than before
local function ListMovedGroups(viewBefore, view)
  local moves, before, now = {}, viewBefore.shown, view.shown
  for groupID, group in pairs(before.groups) do
    local shownID = now.homes[groupID]
    local isDeleted = view.saved.tree.groups[groupID].deleted
    -- One that joined a group that was there already leaves that one as it is
    local isItsOwn = shownID == groupID or (shownID and shownID ~= TOP and not isDeleted and not before.groups[shownID])
    if isItsOwn and now.groups[shownID].path ~= group.path then
      moves[#moves + 1] = { from = group.path, to = now.groups[shownID].path }
    end
  end

  table.sort(moves, function(a, b) return a.from < b.from end)
  return moves
end

--- Show what came from another account. viewBefore: GetView from before. isLeaving: at logout, so it's only kept
---@param viewBefore table|nil
---@param isLeaving boolean|nil
function SharedGroups.TellArrived(viewBefore, isLeaving)
  ForgetView()
  local view = SharedGroups.GetView()
  local moves = view and viewBefore and ListMovedGroups(viewBefore, view) or {}
  if #moves > 0 then
    movedListeners.Tell(moves)
  end

  if not isLeaving then
    SharedGroups.TellChanged()
  end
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

local hasLooked = false -- at TSM, since the login
local hasLookedAtTexts = false -- the same, but only at what every TSM profile shares
local isLookPlanned = false -- the first one, for once the shared groups' TSM profile is in use

local PlanFirstLook

--- Look at TSM as soon as the shared groups' profile is in use. Later, an edit would look like TSM's own doing
function PlanFirstLook()
  if isLookPlanned then
    return
  end

  isLookPlanned = true
  C_Timer.After(
    FIRST_LOOK_SECONDS,
    Core.Guard("Sync", "looking at your TSM groups after another profile", function()
      isLookPlanned = false
      local saved = SharedGroups.GetSaved()
      if hasLooked or not saved then
        return
      end

      if saved.profile == TSM.GetProfile() then
        SharedGroups.FollowTSM()
      else
        PlanFirstLook()
      end
    end)
  )
end

--[[
  Look at TSM after its groups may have changed: take what the player changed there (FromTSM.lua), and note again which
  TSM group each shared one is. isLeaving: at logout, so nothing redraws. Returns whether the shared groups changed
]]
---@param isLeaving boolean|nil
---@return boolean isChanged
function SharedGroups.FollowTSM(isLeaving)
  local saved = SharedGroups.GetSaved()
  if not saved or not saved.profile or saved.joining then
    return false
  end

  -- TSM only looks after the profile it's on, so what it refuses of another one shows once that one is in use
  if not hasLooked and TSM.GetProfile() ~= saved.profile then
    if not isLeaving then
      PlanFirstLook()
    end

    local isTextChanged = SharedGroups.TakeSharedTexts(saved, not hasLookedAtTexts)
    hasLookedAtTexts = true
    if isTextChanged then
      SharedGroups.TellArrived(nil, isLeaving)
    end

    return isTextChanged
  end

  local viewBefore, isChanged = SharedGroups.GetView(), false
  if not hasLooked and hasLookedAtTexts then
    -- Since the last look on the other profile these are the player's
    isChanged = SharedGroups.TakeSharedTexts(saved, false)
  end

  isChanged = SharedGroups.TakeFromTSM(saved, not hasLooked) or isChanged
  hasLooked = true
  -- Not while a loss waits for its answer: the notes say which groups are gone
  if not saved.loss and MatchGroups(saved) then
    ForgetView()
  end

  if isChanged then
    SharedGroups.TellArrived(viewBefore, isLeaving)
  end

  return isChanged
end

--- Counts

--- Count the groups that show and the items in them
---@param saved table
---@return integer groupCount
---@return integer itemCount
function SharedGroups.CountShown(saved)
  local view = currentView and currentView.saved == saved and currentView or CreateView(saved)
  local itemCount = 0
  SharedGroups.ForEachItem(view, function() itemCount = itemCount + 1 end)
  return #view.paths, itemCount
end

--- Count the groups and items that came in so far
---@return integer groupCount
---@return integer itemCount
function SharedGroups.CountTree()
  local saved, groupCount, itemCount = SharedGroups.GetSaved(), 0, 0
  for groupID in pairs(saved and saved.tree.groups or {}) do
    groupCount = groupCount + (groupID ~= BASE and 1 or 0)
  end
  for _ in pairs(saved and saved.tree.items or {}) do
    itemCount = itemCount + 1
  end
  return groupCount, itemCount
end

--- Count the groups and items TSM has in the profile in use
---@return integer groupCount
---@return integer itemCount
function SharedGroups.CountTSM()
  local itemCount = 0
  for _ in pairs(TSM.GetProfileTable("groupItems") or {}) do
    itemCount = itemCount + 1
  end
  return #(TSM.GetRawGroupPaths() or {}), itemCount
end

--- On and off

--- Put what was read of a TSM profile in a new tree, with its groups' jobs. None of it is anyone's change. nil + why
local function CreateTree(profile, account, read, keptTexts)
  local paths, whyGroups = TSM.GetRawGroupPaths(profile)
  if not paths then
    return nil, whyGroups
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
      operations = read.groups[path] or "",
      kept = keptTexts[path] or "",
    }, stamp)
    return groupIDs[path]
  end

  for _, path in ipairs(paths) do AddGroup(path) end
  SharedGroups.SetGroup(tree, SharedGroups.BASE, { operations = read.groups[BASE_GROUP] or "" }, stamp)
  for _, kind in ipairs({ "operations", "sources" }) do
    for key, text in pairs(read[kind]) do
      if SharedGroups.CanCross(kind, key, text) then
        SharedGroups.SetText(tree, kind, key, text, stamp)
      end
    end
  end
  for itemString, path in pairs(read.items) do
    local groupID = groupIDs[path]
    if groupID and groupID ~= TOP then
      SharedGroups.SetItem(tree, itemString, groupID, stamp)
    end
  end

  return tree
end

--- Get the TSM profile the shared groups can be turned on for, or nil and why not
local function GetProfileToStart()
  local saved = SharedGroups.GetSaved()
  if saved and saved.profile and not SharedGroups.GetOffer() then
    return nil, WHY_ON
  end

  local profile = TSM.GetProfile()
  if not profile then
    return nil, TSM.WHY_NO_PROFILE
  end

  if TSM.CountWaiting() > 0 then
    return nil, WHY_WAITING
  end

  return profile
end

--- Turn the shared groups on for the TSM profile in use, starting from the groups it has. False comes with why
---@return boolean started, string|nil reason
function SharedGroups.Start()
  local profile, reason = GetProfileToStart()
  if not profile then
    return false, reason
  end

  -- The account the player picked starts anyway, and the others are asked to take its groups
  local link = AccountSync.GetSavedLink()
  if not (link and link.startsGroups) and SharedGroups.Crossing.FindSet() then
    return false, WHY_JOIN
  end

  local account = link and link.id or AccountSync.Members.NewID()
  local keptTexts = {}
  for _, path in ipairs(TSM.GetRawGroupPaths(profile) or {}) do
    keptTexts[path] = SharedGroups.BuildKeptText(path, profile)
  end

  local read, whyNotRead = SharedGroups.ReadTSMProfile(profile, nil, keptTexts)
  if not read then
    return false, whyNotRead
  end

  local tree, whyNoTree = CreateTree(profile, account, read, keptTexts)
  if not tree then
    return false, whyNoTree
  end

  local saved = {
    profile = profile,
    account = account,
    set = AccountSync.Members.NewID(),
    tree = tree,
    tsmGroups = {},
    read = SharedGroups.CopyRead(read),
  }
  MatchGroups(saved)
  hasLooked = true
  if link then
    link.startsGroups = nil
  end

  setStore(saved)
  SharedGroups.TellChanged()
  SharedGroups.Crossing.OnTurnedOn()
  return true
end

--- Check whether this account's groups are the ones all linked accounts start with, and they aren't shared yet
---@return boolean
function SharedGroups.ShouldStart()
  local link = AccountSync.IsLinked() and AccountSync.GetSavedLink()
  return link and link.startsGroups == true and not SharedGroups.GetSaved() or false
end

--[[
  Take the shared groups another linked account has, for the TSM profile in use. This account's own stay in TSM, and
  show until all the shared ones are here (SharedGroups.OnJoined). False comes with why
]]
---@return boolean joining, string|nil reason
function SharedGroups.Join()
  local profile, reason = GetProfileToStart()
  if not profile then
    return false, reason
  end

  if not AccountSync.IsLinked() then
    return false, WHY_NOT_LINKED
  end

  local set = SharedGroups.Crossing.FindSet()
  if not set then
    return false, WHY_NONE_THERE
  end

  -- It may have shared other ones before it was linked
  if SharedGroups.GetSaved() then
    SharedGroups.Stop()
  end

  local account, tree = AccountSync.GetSavedLink().id, SharedGroups.NewTree()
  setStore({ profile = profile, account = account, set = set, joining = true, tree = tree, tsmGroups = {} })
  SharedGroups.TellChanged()
  SharedGroups.Crossing.OnTurnedOn()
  return true
end

--- Run callback() once the shared groups this account joined are all here
---@param callback fun()
function SharedGroups.OnJoined(callback)
  joinedListeners.Add(callback)
end

--- Show the shared groups, once all of them came in
function SharedGroups.FinishJoin()
  local saved = SharedGroups.GetSaved()
  saved.joining, saved.hasJoined = nil, true
  AccountSync.GetSavedLink().takesGroups = nil
  -- The first look only notes how TSM is: what this account had there is no edit
  SharedGroups.FollowTSM()
  SharedGroups.TellChanged()
  joinedListeners.Tell()
end

--- Turn the shared groups off and forget them. Every window shows TSM's own groups again
function SharedGroups.Stop()
  setStore(nil)
  SharedGroups.Crossing.OnTurnedOff()
  SharedGroups.TellChanged()
end

--- Copy a value with another account's ID in place of one, in every text and key
local function CopyWithAccount(value, account, newAccount)
  if type(value) == "string" then
    return (value:gsub(account, newAccount))
  end

  if type(value) ~= "table" then
    return value
  end

  local copy = {}
  for key, entry in pairs(value) do
    copy[CopyWithAccount(key, account, newAccount)] = CopyWithAccount(entry, account, newAccount)
  end

  return copy
end

--[[
  Go by this account's ID in the link. It has another one in the shared groups when they were turned on before it was
  linked, or when that link ended. They are always a set of their own from then on: another account can still have the
  old one, from before the end or with a copied saved file, and with the old ID in it. The two would mix every group
  twice. So the old ID can go everywhere here, and Cancel still knows its edits.
  Some that were still coming in when the link ended never will, so those go. Returns whether it had another one
]]
---@param link table
---@return boolean isChanged
function SharedGroups.UseLinkAccount(link)
  local saved = SharedGroups.GetSaved()
  if not saved or saved.account == link.id then
    return false
  end

  if saved.joining then
    SharedGroups.Stop()
    return true
  end

  local account = saved.account
  saved.set = AccountSync.Members.NewID()
  for _, name in ipairs({ "tree", "tsmGroups", "edits" }) do
    saved[name] = CopyWithAccount(saved[name], account, link.id)
  end

  saved.account = link.id
  ForgetView()
  return true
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
