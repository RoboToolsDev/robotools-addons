--[[
  What changed in TSM itself, taken into the shared groups: an edit in TSM's own window, RT Setup's Apply, a restore.
  The saved groups keep how TSM was at the last look (saved.read), so what is different now was changed there. It gets a
  stamp like any edit and crosses. Cancel leaves it alone: it's in TSM already.

  Looked at each check point and as the game closes, right before Write.lua writes. So at a login there is nothing new,
  but for these
    what the last write put in TSM and TSM didn't take: noted as refused, and never sent as a delete
    operations TSM itself brought up to date: taken as barely later than they were, so any edit still wins
  Most of the groups or items gone, at a login or later, is a loss: a new saved file, or a TSM profile that was reset.
  Nothing is taken from TSM or written until they're all back or the player says what it is (SharedGroups.AnswerLoss)
  An account that joined and hasn't written yet still has its own old groups in TSM. Deleting one of those is tidying
  up, so no delete is taken from it until the first write
]]

local _, ns = ...
local Core = ns.Core
local TSM, FileSystem, Order, Sync, SharedGroups = Core.TSM, Core.FileSystem, Core.Order, Core.Sync, Core.SharedGroups
local ForgetView = SharedGroups.parts.ForgetView

local TOP, BASE, BASE_GROUP = SharedGroups.TOP, SharedGroups.BASE, TSM.BASE_GROUP
local TEXT_KINDS, ALL_KINDS = { "operations", "sources" }, { "groups", "items", "operations", "sources" } -- of a read
local LOSS_SHARE, LOSS_COUNT = 0.5, 5 -- a loss is more than this share gone and at least so many, or all of them

local lossListeners = Core.Listeners.NewList("TSM groups", "asking about the groups that are gone from TSM")

--- Copy what was read from TSM, to keep it
---@param read table
---@return table
function SharedGroups.CopyRead(read)
  local copy = {}
  for kind, entries in pairs(read) do
    copy[kind] = {}
    for key, value in pairs(entries) do copy[kind][key] = value end
  end

  return copy
end

--- Check whether two lists hold the same
local function IsSameList(entries, otherEntries)
  for key, value in pairs(entries) do
    if otherEntries[key] ~= value then
      return false
    end
  end

  for key in pairs(otherEntries) do
    if entries[key] == nil then
      return false
    end
  end

  return true
end

--- Check whether two reads are the same
local function IsSameRead(read, otherRead)
  for kind, entries in pairs(read) do
    if not IsSameList(entries, otherRead[kind]) then
      return false
    end
  end

  return true
end

--- What TSM did, not the player

--[[
  Note what the last write put in TSM and TSM doesn't have as it was before: TSM refused it. What waits leaves it out
  until another change of it comes (Write.lua)
]]
local function TakeRefused(saved, now, kinds)
  local before, written = saved.read, saved.written or {}
  for _, kind in ipairs(kinds) do
    local keys = written[kind] or {}
    written[kind] = nil
    for key in pairs(keys) do
      local value = before[kind][key]
      if value ~= nil and now[kind][key] ~= value then
        saved.refused = saved.refused or {}
        saved.refused[kind] = saved.refused[kind] or {}
        -- Said once, not again each time it's refused
        if saved.refused[kind][key] ~= value then
          saved.newRefusedCount = (saved.newRefusedCount or 0) + 1
        end

        saved.refused[kind][key], before[kind][key] = value, now[kind][key]
        if kind == "groups" and now.groups[key] == nil then
          saved.tsmGroups[key] = nil
        end
      end
    end
  end
end

--- Take how many changes TSM didn't take with the last write, once
---@return integer count
function SharedGroups.TakeRefusedCount()
  local saved = SharedGroups.GetSaved()
  local count = saved and saved.newRefusedCount or 0
  if saved then
    saved.newRefusedCount = nil
  end

  return count
end

--- Count the entries of a list, and how many of them are gone
local function CountGone(entries, entriesNow)
  local count, goneCount = 0, 0
  for key in pairs(entries) do
    if key ~= BASE_GROUP then
      count = count + 1
      if entriesNow[key] == nil then
        goneCount = goneCount + 1
      end
    end
  end

  return count, goneCount
end

--- Count what a table has
local function CountEntries(entries)
  local count = 0
  for _ in pairs(entries) do count = count + 1 end
  return count
end

--- Check whether so many are gone that it's no edit
local function IsLoss(count, goneCount, isLogin)
  -- While playing, the only one there is can be taken out on purpose
  local isAll = goneCount == count and (isLogin or count > 1)
  return goneCount > 0 and (isAll or (goneCount >= LOSS_COUNT and goneCount > count * LOSS_SHARE))
end

--[[
  Get what is gone when it's too much to be an edit, as { groups, items }, both counts, or nil. A rename is no loss. One
  that was found before stays one while anything is still gone
]]
local function FindLoss(saved, now, matching, isLogin)
  local groupCount, goneGroups = CountGone(saved.read.groups, now.groups)
  local itemCount, goneItems = CountGone(saved.read.items, now.items)
  for _ in pairs(matching.takenPaths) do goneGroups = goneGroups - 1 end

  local isStillGone = saved.loss and (goneGroups > 0 or goneItems > 0)
  -- Empty groups can't be matched, so with every item still there a new group counts as one that was renamed
  local newCount = goneItems == 0 and #matching.addedPaths - CountEntries(matching.takenPaths) or 0
  local isGroupLoss = IsLoss(groupCount, goneGroups - newCount, isLogin)
  if isStillGone or isGroupLoss or IsLoss(itemCount, goneItems, isLogin) then
    return { groups = math.max(goneGroups, 0), items = goneItems }
  end
end

--- What the player changed in TSM

--- Match the groups of two reads, as Sync.lua does for its snapshots: which one was renamed, and which are new or gone
local function MatchReads(before, now)
  return Sync.MatchGroups(Sync.CreateSnapshot(before.groups, before.items), Sync.CreateSnapshot(now.groups, now.items))
end

--- Get the last level of a path
local function GetLastLevel(path)
  local levels = TSM.SplitGroupPath(path)
  return levels[#levels] or ""
end

--- Find the groups one shows as, itself too, or nil when it doesn't show
local function FindMembers(shown, groupID)
  local home = shown.groups[shown.homes[groupID] or TOP]
  for _, memberID in ipairs(home and home.members or {}) do
    if memberID == groupID then
      return home.members
    end
  end
end

--[[
  Start taking what is different in TSM. What the steps below hand each other:
    saved, tree, shown: the shared groups before it. before, now: TSM at the last look and now
    ids: { [path now] = group ID }, pathsBefore: { [path now] = its path at the last look }
    isTaken: { [group ID] = true }, the ones a TSM group stands for. renamed: the matching's
    pathsGone: { [group ID] = its path at the last look }, those whose TSM group is gone, and what shows as one with it
    ownTexts: the operations of the groups that were made or got others, as text
    isOwnDoing: TSM changed it itself, at a login. stamp: this take's, made with the first change
]]
local function CreateTake(saved, now, matching, isOwnDoing)
  local take = {
    saved = saved,
    tree = saved.tree,
    shown = SharedGroups.CalculateShown(saved.tree),
    before = saved.read,
    now = now,
    ids = {},
    pathsBefore = {},
    isTaken = {},
    pathsGone = {},
    ownTexts = {},
    renamed = matching.renamed,
    isOwnDoing = isOwnDoing,
  }

  -- A group that is there under its old path is that one still, and the ones in a renamed group went with it
  for path, groupID in pairs(saved.tsmGroups) do
    local pathNow = now.groups[path] and path or Sync.FollowRenames(path, matching.renamed)
    if now.groups[pathNow] then
      take.ids[pathNow], take.pathsBefore[pathNow], take.isTaken[groupID] = groupID, path, true
    else
      take.pathsGone[groupID] = path
    end
  end

  -- What showed as one with a gone group was seen under the same path
  for path, groupID in pairs(saved.tsmGroups) do
    for _, memberID in ipairs(take.pathsGone[groupID] == path and FindMembers(take.shown, groupID) or {}) do
      if not take.isTaken[memberID] then
        take.pathsGone[memberID] = take.pathsGone[memberID] or path
      end
    end
  end

  return take
end

--- Get the stamp of what is taken now
local function GetStamp(take)
  take.stamp = take.stamp or SharedGroups.NewStamp(take.tree, take.saved.account)
  return take.stamp
end

--- Get the stamp of operations that changed. TSM's own doing is a second later than what it changed, not now
local function GetOperationStamp(take, stampBefore)
  if take.isOwnDoing and stampBefore then
    return SharedGroups.BuildStamp(SharedGroups.GetStampTime(stampBefore) + 1, take.saved.account)
  end

  return GetStamp(take)
end

--- List the groups one shows as, itself too. One that doesn't show is on its own
local function ListMembers(take, groupID)
  return FindMembers(take.shown, groupID) or { groupID }
end

--- Change fields of a group, and of those it shows as one with
local function SetFields(take, groupID, fields)
  if not next(fields) then
    return
  end

  for _, memberID in ipairs(ListMembers(take, groupID)) do
    SharedGroups.SetGroup(take.tree, memberID, fields, GetStamp(take))
  end
end

--- Find a job RoboTools saved for a TSM group, when no shared group has it: RT Setup's Apply makes groups with one
local function FindOwnJob(take, path)
  local job = FileSystem.GetGroupAttr(path, FileSystem.ROLE_ATTR, take.saved.profile)
  for _, group in pairs(take.shown.groups) do
    if group.job == job then
      return false
    end
  end

  return job or false
end

--- Check whether a TSM group stands for any of these
local function IsAnyTaken(take, memberIDs)
  for _, memberID in ipairs(memberIDs) do
    if take.isTaken[memberID] then
      return true
    end
  end

  return false
end

--- Get the ID of a TSM group: made when it has none, but one with that name that waits for TSM is the same
local function EnsureGroup(take, path)
  if path == BASE_GROUP then
    return TOP
  end

  if take.ids[path] then
    return take.ids[path]
  end

  local parentID, level = EnsureGroup(take, TSM.GetParentGroup(path)), GetLastLevel(path)
  local groupID = SharedGroups.FindChild(take.shown, parentID, level)
  if not groupID or IsAnyTaken(take, take.shown.groups[groupID].members) then
    groupID = SharedGroups.NewGroupID(take.tree, GetStamp(take))
    take.ownTexts[#take.ownTexts + 1] = take.now.groups[path]
    SharedGroups.SetGroup(take.tree, groupID, {
      name = Order.GetPlainName(level),
      parent = parentID,
      number = Order.GetNumber(level) or false,
      job = FindOwnJob(take, path),
      deleted = false,
      operations = take.now.groups[path] or "",
      kept = "",
    }, GetStamp(take))
  elseif take.tree.groups[groupID].deleted then
    -- Its TSM group just went, and this one has the name it was waiting for
    SetFields(take, groupID, { deleted = false, number = Order.GetNumber(level) or false })
  end

  take.ids[path], take.isTaken[groupID] = groupID, true
  return groupID
end

--- Take a group's new name, number or place
local function TakeRename(take, rename)
  local groupID = take.saved.tsmGroups[rename.from]
  if not groupID then
    return
  end

  local fields, levelBefore, level = {}, GetLastLevel(rename.from), GetLastLevel(rename.to)
  if Order.GetPlainName(level) ~= Order.GetPlainName(levelBefore) then
    fields.name, fields.deleted = Order.GetPlainName(level), false
  end

  if Order.GetNumber(level) ~= Order.GetNumber(levelBefore) then
    fields.number = Order.GetNumber(level) or false
  end

  local parent = TSM.GetParentGroup(rename.to)
  if Sync.FollowRenames(TSM.GetParentGroup(rename.from), take.renamed) ~= parent then
    fields.parent, fields.deleted = EnsureGroup(take, parent), false
  end

  SetFields(take, groupID, fields)
end

--- Check whether another TSM group shows as one with this one
local function HasTwin(take, groupID)
  for _, memberID in ipairs(ListMembers(take, groupID)) do
    if memberID ~= groupID and take.isTaken[memberID] then
      return true
    end
  end

  return false
end

--[[
  Note a deleted group, and those in it that are gone with it, in gone: { [group ID] = true }. Also one that another
  account deleted before: what was put in that one since is in the same place
]]
local function AddGone(take, gone, groupID)
  gone[groupID] = true
  for childID, child in pairs(take.tree.groups) do
    if child.parent == groupID and not gone[childID] and (take.pathsGone[childID] or child.deleted) then
      AddGone(take, gone, childID)
    end
  end
end

--- List the groups that go. TSM lists every group in a deleted one too, so only the top ones count
local function ListGone(take, changes)
  local gone, topIDs = {}, {}
  for _, change in ipairs(changes) do
    local groupID, parentPath = take.saved.tsmGroups[change.from], TSM.GetParentGroup(change.from)
    local isParentGone = parentPath ~= BASE_GROUP
      and take.saved.tsmGroups[parentPath] ~= nil
      and not take.now.groups[Sync.FollowRenames(parentPath, take.renamed)]
    if change.what == "deleted" and groupID and not isParentGone and not take.tree.groups[groupID].deleted then
      -- The others it shows as one with go too, unless TSM still has one of them
      for _, memberID in ipairs(HasTwin(take, groupID) and { groupID } or ListMembers(take, groupID)) do
        topIDs[#topIDs + 1] = memberID
      end
    end
  end

  for _, groupID in ipairs(topIDs) do AddGone(take, gone, groupID) end
  return gone, topIDs
end

--[[
  Find where what others put in a gone group goes: the group that showed as one with it, or else the nearest above that
  stays. By what showed, since two groups can be in each other. Returns its ID or TOP, and whether it showed as one with
  a gone group
]]
local function FindRefuge(take, gone, groupID)
  local shown, shownID = take.shown, take.shown.homes[groupID] or TOP
  while shownID ~= TOP do
    local stayingID, hasGone = nil, false
    for _, memberID in ipairs(shown.groups[shownID].members) do
      if gone[memberID] then
        hasGone = true
      elseif not take.tree.groups[memberID].deleted then
        stayingID = stayingID or memberID
      end
    end

    if stayingID then
      return stayingID, hasGone
    end

    shownID = shown.groups[shownID].parent
  end

  return TOP, false
end

--[[
  Take what TSM didn't have in the gone groups out of them: the player didn't see that there. What this TSM has
  somewhere else goes back there, unless a group that showed as one with the gone one takes it, and the rest to the
  refuge. An item without either stays, so in no group
]]
local function KeepOthers(take, gone)
  local tree, stamp, pathsNow, groupIDs, itemStrings = take.tree, GetStamp(take), {}, {}, {}
  for path, groupID in pairs(take.ids) do pathsNow[groupID] = path end
  for groupID, group in pairs(tree.groups) do
    -- Not one that went before already, and no item that was in one
    if gone[group.parent] and not gone[groupID] and FindMembers(take.shown, groupID) then
      groupIDs[#groupIDs + 1] = groupID
    end
  end
  for itemString in pairs(tree.items) do
    local groupID, pathBefore = SharedGroups.GetItemGroupID(tree, itemString), take.before.items[itemString]
    -- In one that was deleted before, it showed in the group above
    local homeID = take.shown.homes[groupID] or TOP
    local pathGone = take.pathsGone[groupID] or take.pathsGone[homeID]
    if gone[groupID] and homeID ~= TOP and not (pathBefore and pathBefore == pathGone) then
      itemStrings[#itemStrings + 1] = itemString
    end
  end

  -- In the same order on every run
  table.sort(groupIDs)
  table.sort(itemStrings)

  local function FindPlace(goneID, path)
    local refugeID, isSame = FindRefuge(take, gone, goneID)
    return path and not isSame and EnsureGroup(take, path) or refugeID
  end

  for _, groupID in ipairs(groupIDs) do
    local path = pathsNow[groupID]
    local parentID = FindPlace(tree.groups[groupID].parent, path and TSM.GetParentGroup(path))
    parentID = parentID ~= groupID and parentID or TOP
    SharedGroups.SetGroup(tree, groupID, { parent = parentID, deleted = false }, stamp)
  end

  for _, itemString in ipairs(itemStrings) do
    local path = take.now.items[itemString]
    local groupID = FindPlace(SharedGroups.GetItemGroupID(tree, itemString), take.now.groups[path] and path)
    if groupID ~= TOP then
      SharedGroups.SetItem(tree, itemString, groupID, stamp)
    end
  end
end

--- Take the deleted groups
local function TakeDeletes(take, changes)
  local gone, topIDs = ListGone(take, changes)
  if #topIDs == 0 then
    return
  end

  -- First, so a group TSM made under the same name since can have the ID again (EnsureGroup)
  for _, groupID in ipairs(topIDs) do
    SharedGroups.SetGroup(take.tree, groupID, { deleted = true }, GetStamp(take))
  end
  KeepOthers(take, gone)
end

--- Put a group under another ID, with all that is in it. Returns the new one
local function ChangeID(take, groupID, madeAt)
  local tree, stamp, group = take.tree, GetStamp(take), take.tree.groups[groupID]
  -- Counted from the clock, so another account doesn't come to the same one
  local newID, fields = SharedGroups.NewGroupID(tree, madeAt, GetServerTime()), {}
  for _, field in ipairs(SharedGroups.FIELDS) do
    fields[field] = group[field]
  end
  SharedGroups.SetGroup(tree, newID, fields, stamp)

  for otherID, other in pairs(tree.groups) do
    if other.parent == groupID and otherID ~= newID then
      SharedGroups.SetGroup(tree, otherID, { parent = newID }, stamp)
    end
  end

  local itemStrings = {}
  for itemString in pairs(tree.items) do
    if SharedGroups.GetItemGroupID(tree, itemString) == groupID then
      itemStrings[#itemStrings + 1] = itemString
    end
  end

  for _, itemString in ipairs(itemStrings) do
    SharedGroups.SetItem(tree, itemString, newID, stamp)
  end
  SharedGroups.SetGroup(tree, groupID, { deleted = true }, stamp)
  return newID
end

--[[
  Keep groups apart that TSM has side by side under one name but for the number ("010 - Herbs" and "020 - Herbs"). Made
  at different times they'd show as one (Shown.lua), and the next write would join them in TSM
]]
local function KeepApart(take)
  local firstIDs, paths = {}, {}
  for path in pairs(take.ids) do paths[#paths + 1] = path end
  table.sort(paths, function(a, b) return take.ids[a] < take.ids[b] end)

  for _, path in ipairs(paths) do
    local groupID = take.ids[path]
    local place = TSM.JoinGroupPath(TSM.GetParentGroup(path), Order.GetPlainName(GetLastLevel(path)))
    local madeAt = firstIDs[place] and SharedGroups.GetMadeAt(firstIDs[place])
    firstIDs[place] = firstIDs[place] or groupID
    if madeAt and madeAt ~= SharedGroups.GetMadeAt(groupID) then
      take.ids[path] = ChangeID(take, groupID, madeAt)
    end
  end
end

--- Take the groups that were renamed, deleted or made
local function TakeGroups(take, changes, matching)
  if #matching.renamed > 0 then
    SharedGroups.KeepCuts(take.tree, take.saved.account)
  end

  for _, rename in ipairs(matching.renamed) do TakeRename(take, rename) end
  if not take.saved.hasJoined then
    TakeDeletes(take, changes)
  end

  for _, path in ipairs(matching.addedPaths) do
    if not matching.takenPaths[path] then
      EnsureGroup(take, path)
    end
  end

  if #matching.renamed > 0 or #matching.addedPaths > 0 then
    KeepApart(take)
  end
end

--- Get a group's operations as TSM has them now, but keep those the last write had to leave out
local function KeepLeftOut(take, group, textBefore, ownText)
  if not group or not group.operations then
    return ownText
  end

  return SharedGroups.KeepMissingOperations(ownText, textBefore, group.operations, function(key)
    local text = take.before.operations[key]
    return text ~= nil and text ~= ""
  end)
end

--- Take other operations on a group that was there before, Base Group too. TSM's own doing: as for TakeTexts
local function TakeGroupOperations(take)
  for path, ownText in pairs(take.now.groups) do
    local groupID, pathBefore = take.ids[path], take.pathsBefore[path]
    if path == BASE_GROUP then
      groupID, pathBefore = BASE, BASE_GROUP
    end

    local textBefore = pathBefore and take.before.groups[pathBefore]
    if groupID and textBefore and textBefore ~= ownText then
      local group = take.tree.groups[groupID]
      if not take.isOwnDoing then
        take.ownTexts[#take.ownTexts + 1] = ownText
        SetFields(take, groupID, { operations = KeepLeftOut(take, group, textBefore, ownText) })
      elseif not group or group.operations == textBefore then
        local stamp = GetOperationStamp(take, group and group.stamps.operations)
        SharedGroups.SetGroup(take.tree, groupID, { operations = ownText }, stamp)
      end
    end
  end
end

--- Check whether the shared group an item showed in shows no more since this take deleted it
local function IsGroupDeleted(take, itemString)
  local groupID = SharedGroups.GetItemGroupID(take.tree, itemString)
  if groupID and not FindMembers(take.shown, groupID) then
    -- Its own was deleted before, so it showed in the one above
    groupID = take.shown.homes[groupID]
  end

  if not groupID or groupID == TOP then
    return false
  end

  take.shownNow = take.shownNow or SharedGroups.CalculateShown(take.tree)
  return not FindMembers(take.shownNow, groupID)
end

--- Take where an item is in TSM now, when that isn't where it was. No path: in no group
local function TakeItem(take, itemString, path)
  local pathBefore, idsBefore = take.before.items[itemString], take.saved.tsmGroups
  if path == pathBefore and take.ids[path] == idsBefore[path] then
    return
  end

  if not path then
    -- It went with its TSM group. Another account may have moved it, or its group, somewhere else before that
    local isGroupGone = not take.now.groups[Sync.FollowRenames(pathBefore, take.renamed)]
    if take.saved.hasJoined or (isGroupGone and not IsGroupDeleted(take, itemString)) then
      return
    end
  end

  -- An item in a group TSM doesn't list shows nowhere
  local groupID = path and take.now.groups[path] and EnsureGroup(take, path) or TOP
  local groupBefore = pathBefore and idsBefore[pathBefore] or TOP
  if groupID ~= groupBefore and groupID ~= SharedGroups.GetItemGroupID(take.tree, itemString) then
    SharedGroups.SetItem(take.tree, itemString, groupID, GetStamp(take))
  end
end

--- Take every item that was moved
local function TakeItems(take)
  for itemString, path in pairs(take.now.items) do
    TakeItem(take, itemString, path)
  end
  for itemString in pairs(take.before.items) do
    if take.now.items[itemString] == nil then
      TakeItem(take, itemString, nil)
    end
  end
end

--- List the operations and sources that the groups taken now use: an account that joined can have had them before
local function ListTaken(take)
  local operations = SharedGroups.ListUsedOperations(take.ownTexts or {}, function(key)
    return take.now.operations[key]
  end)
  local sources = SharedGroups.ListUsedSources(operations, function(name)
    return take.now.sources[name]
  end)
  return { operations = operations, sources = sources }
end

--[[
  Take the operations and sources that say something else. One that wasn't there before, or that a group taken now uses,
  only when nobody has it yet, and TSM's own doing only when the shared one is what TSM had: another one waits to be
  written. None that others wouldn't take (Check.lua)
]]
local function TakeTexts(take, kinds)
  local taken = ListTaken(take)
  for _, kind in ipairs(kinds) do
    for key, text in pairs(take.now[kind]) do
      local textBefore, entry = take.before[kind][key], take.tree[kind][key]
      local stampBefore, sharedText
      if entry then
        stampBefore, sharedText = SharedGroups.SplitItemText(entry)
      end

      local isEdited = textBefore and textBefore ~= text and not (take.isOwnDoing and sharedText ~= textBefore)
      local isNew = not entry and (not textBefore or taken[kind][key] ~= nil)
      if (isEdited or isNew) and SharedGroups.CanCross(kind, key, text) then
        SharedGroups.SetText(take.tree, kind, key, text, GetOperationStamp(take, stampBefore))
      end
    end
  end
end

--- Take the jobs RT Setup's Apply or Restore gave the groups that were there already
local function TakeJobs(take)
  for path, groupID in pairs(take.ids) do
    local group, job = take.tree.groups[groupID], FindOwnJob(take, path)
    if job and group.job ~= job then
      SetFields(take, groupID, { job = job })
    end
  end
end

--- Take all that is different in TSM into the shared groups. changes and matching: MatchReads' for it
local function TakeEdits(saved, now, isOwnDoing, changes, matching)
  local take = CreateTake(saved, now, matching, isOwnDoing)
  TakeGroups(take, changes, matching)
  TakeGroupOperations(take)
  TakeItems(take)
  TakeTexts(take, TEXT_KINDS)
  if saved.isExpected then
    TakeJobs(take)
  end

  saved.tsmGroups = take.ids
  saved.read, saved.isExpected, saved.loss = SharedGroups.CopyRead(now), nil, nil
  ForgetView()
end

--- Looking

--[[
  Take what changed in TSM since the last look into the shared groups. isLogin: the first look after a login. Returns
  whether anything did
]]
---@param saved table
---@param isLogin boolean
---@return boolean isChanged
function SharedGroups.TakeFromTSM(saved, isLogin)
  local now = SharedGroups.ReadTSMProfile(saved.profile, saved.tree)
  -- TSM's data isn't there, which doesn't mean its groups are gone
  if not now then
    return false
  end

  if not saved.read then
    saved.read = SharedGroups.CopyRead(now)
    return false
  end

  --[[
    Before the first write after joining, what is gone are this account's old groups. An Apply or a Restore is no answer
    to a loss from before it
  ]]
  local canBeLoss = saved.loss or not (saved.isExpected or saved.hasJoined)
  if canBeLoss and not IsSameRead(saved.read, now) then
    local _, matching = MatchReads(saved.read, now)
    saved.loss = FindLoss(saved, now, matching, isLogin)
    if saved.loss then
      lossListeners.Tell(saved.loss)
      return false
    end
  end
  saved.loss = nil

  if isLogin then
    TakeRefused(saved, now, ALL_KINDS)
    saved.written = nil
  end

  if IsSameRead(saved.read, now) then
    saved.isExpected = nil
    return false
  end

  TakeEdits(saved, now, isLogin and not saved.isExpected, MatchReads(saved.read, now))
  return true
end

--[[
  The same while another TSM profile is in use, for only what every profile of TSM's shares: the custom sources, and the
  operations when TSM keeps one set of them
]]
---@param saved table
---@param isLogin boolean
---@return boolean isChanged
function SharedGroups.TakeSharedTexts(saved, isLogin)
  local now = saved.read and not saved.loss and SharedGroups.ReadTSMProfile(saved.profile, saved.tree)
  if not now then
    return false
  end

  local kinds, isChanged = TSM.GetGlobal("globalOperations") == true and TEXT_KINDS or { "sources" }, false
  if isLogin then
    TakeRefused(saved, now, kinds)
  end

  TakeTexts({ saved = saved, tree = saved.tree, before = saved.read, now = now, isOwnDoing = isLogin }, kinds)
  for _, kind in ipairs(kinds) do
    isChanged = isChanged or not IsSameList(saved.read[kind], now[kind])
    saved.read[kind] = now[kind]
  end

  return isChanged
end

--- Run callback(loss) while most of the shared groups are gone from TSM and nobody said why. loss: { groups, items }
---@param callback fun(loss: { groups: integer, items: integer })
function SharedGroups.OnLoss(callback)
  lossListeners.Add(callback)
end

--- Check whether a loss waits for its answer, in the TSM profile in use
---@return boolean
function SharedGroups.HasLoss()
  local view = SharedGroups.GetView()
  return view ~= nil and view.saved.loss ~= nil
end

--[[
  Leave out of the last look what is gone from TSM, so it waits to go back in. Only what the player made since then is
  still different after this: new groups, and where items are now
]]
local function ForgetGone(saved, now)
  local before, read = saved.read, SharedGroups.CopyRead(now)
  for path in pairs(now.groups) do
    if before.groups[path] == nil then
      read.groups[path] = nil
    end
  end

  for itemString in pairs(now.items) do
    read.items[itemString] = before.items[itemString]
  end

  for path in pairs(saved.tsmGroups) do
    if not now.groups[path] then
      saved.tsmGroups[path] = nil
    end
  end

  saved.read, saved.written = read, nil
end

--- Take the player's answer about a loss: gone on every account, or back into this TSM with the next write
---@param isDelete boolean
---@return boolean isAnswered false when there was nothing left to answer
function SharedGroups.AnswerLoss(isDelete)
  local saved = SharedGroups.GetSaved()
  local now = saved and saved.loss and SharedGroups.ReadTSMProfile(saved.profile, saved.tree)
  if not now then
    return false
  end

  local _, matching = MatchReads(saved.read, now)
  local isGone = FindLoss(saved, now, matching, false) ~= nil
  if isGone and not isDelete then
    ForgetGone(saved, now)
  end

  TakeEdits(saved, now, false, MatchReads(saved.read, now))
  SharedGroups.TellChanged()
  return isGone
end

--[[
  Go along with an Apply or a Restore that writes groups into a TSM profile, before its reload: what is different then
  is the player's change, and what is gone is no loss. The shared groups move to that profile when it's another one
]]
---@param profile string|nil the profile written, the one in use when left out
function SharedGroups.NoteApply(profile)
  local saved, current = SharedGroups.GetSaved(), TSM.GetProfile()
  profile = profile or current
  if saved and saved.profile and not saved.joining and (saved.profile == current or saved.profile == profile) then
    saved.profile, saved.isExpected = profile, true
    ForgetView()
  end
end
