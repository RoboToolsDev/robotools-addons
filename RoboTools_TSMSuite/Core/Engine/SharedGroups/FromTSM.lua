--[[
  What changed in TSM itself, taken into the shared groups: an edit in TSM's own window, RT Setup's Apply, a restore.
  The saved groups keep how TSM was at the last look (saved.read), so what is different now was changed there. It gets a
  stamp like any edit and crosses. Cancel leaves it alone: it's in TSM already.

  Looked at each check point and as the game closes, right before Write.lua writes. So at a login there is nothing new,
  but for these
    what the last write put in TSM and TSM didn't take: noted as refused, and never sent as a delete
    most of the groups or items are gone, like with a new saved file. That is a loss: nothing is taken from TSM or
      written until the player says what it is (SharedGroups.AnswerLoss)
]]

local _, ns = ...
local Core = ns.Core
local TSM, FileSystem, Order, Sync, SharedGroups = Core.TSM, Core.FileSystem, Core.Order, Core.Sync, Core.SharedGroups
local ForgetView = SharedGroups.parts.ForgetView

local TOP, BASE, BASE_GROUP = SharedGroups.TOP, SharedGroups.BASE, TSM.BASE_GROUP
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
local function TakeRefused(saved, now)
  local before, written = saved.read, saved.written
  saved.written = nil
  for kind, keys in pairs(written or {}) do
    for key in pairs(keys) do
      local value = before[kind][key]
      if value ~= nil and now[kind][key] ~= value then
        saved.refused = saved.refused or {}
        saved.refused[kind] = saved.refused[kind] or {}
        saved.refused[kind][key], before[kind][key] = value, now[kind][key]
        saved.newRefusedCount = (saved.newRefusedCount or 0) + 1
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

--- Check whether so many are gone that it's no edit
local function IsLoss(count, goneCount)
  return goneCount > 0 and (goneCount == count or (goneCount >= LOSS_COUNT and goneCount > count * LOSS_SHARE))
end

--- Get what is gone when it's too much to be an edit, as { groups, items }, both counts, or nil. A rename is no loss
local function FindLoss(before, now, matching)
  local groupCount, goneGroups = CountGone(before.groups, now.groups)
  local itemCount, goneItems = CountGone(before.items, now.items)
  for _ in pairs(matching.takenPaths) do goneGroups = goneGroups - 1 end

  if IsLoss(groupCount, goneGroups) or IsLoss(itemCount, goneItems) then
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

--[[
  Start taking what is different in TSM. What the steps below hand each other:
    saved, tree, shown: the shared groups before it. before, now: TSM at the last look and now
    ids: { [path now] = group ID }, pathsBefore: { [path now] = its path at the last look }
    isTaken: { [group ID] = true }, the ones a TSM group stands for. renamed: the matching's
    stamp: this take's, made with the first change
]]
local function CreateTake(saved, now, matching)
  local take = {
    saved = saved,
    tree = saved.tree,
    shown = SharedGroups.CalculateShown(saved.tree),
    before = saved.read,
    now = now,
    ids = {},
    pathsBefore = {},
    isTaken = {},
    renamed = matching.renamed,
  }

  -- A group that is there under its old path is that one still, and the ones in a renamed group went with it
  for path, groupID in pairs(saved.tsmGroups) do
    local pathNow = now.groups[path] and path or Sync.FollowRenames(path, matching.renamed)
    if now.groups[pathNow] then
      take.ids[pathNow], take.pathsBefore[pathNow], take.isTaken[groupID] = groupID, path, true
    end
  end

  return take
end

--- Get the stamp of what is taken now
local function GetStamp(take)
  take.stamp = take.stamp or SharedGroups.NewStamp(take.tree, take.saved.account)
  return take.stamp
end

--- List the groups one shows as, itself too. One that doesn't show is on its own
local function ListMembers(take, groupID)
  local home = take.shown.groups[take.shown.homes[groupID] or TOP]
  for _, memberID in ipairs(home and home.members or {}) do
    if memberID == groupID then
      return home.members
    end
  end

  return { groupID }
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

--- Take a deleted group. The ones in it are gone with it, so only the one on top says so
local function TakeDelete(take, path)
  local groupID, parentPath = take.saved.tsmGroups[path], TSM.GetParentGroup(path)
  local isParentGone = parentPath ~= BASE_GROUP
    and take.saved.tsmGroups[parentPath] ~= nil
    and not take.now.groups[Sync.FollowRenames(parentPath, take.renamed)]
  if groupID and not isParentGone and not take.tree.groups[groupID].deleted then
    SetFields(take, groupID, { deleted = true })
  end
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
  for _, change in ipairs(changes) do
    if change.what == "deleted" then
      TakeDelete(take, change.from)
    end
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

--- Take other operations on a group that was there before, Base Group too
local function TakeGroupOperations(take)
  for path, ownText in pairs(take.now.groups) do
    local groupID, pathBefore = take.ids[path], take.pathsBefore[path]
    if path == BASE_GROUP then
      groupID, pathBefore = BASE, BASE_GROUP
    end

    local textBefore = pathBefore and take.before.groups[pathBefore]
    if groupID and textBefore and textBefore ~= ownText then
      SetFields(take, groupID, { operations = ownText })
    end
  end
end

--- Take where an item is in TSM now, when that isn't where it was. No path: in no group
local function TakeItem(take, itemString, path)
  local pathBefore, idsBefore = take.before.items[itemString], take.saved.tsmGroups
  if path == pathBefore and take.ids[path] == idsBefore[path] then
    return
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

--- Take the operations and sources that say something else. One that wasn't used before only when nobody has it yet
local function TakeTexts(take)
  for _, kind in ipairs({ "operations", "sources" }) do
    for key, text in pairs(take.now[kind]) do
      local textBefore = take.before[kind][key]
      if (textBefore and textBefore ~= text) or (not textBefore and not take.tree[kind][key]) then
        SharedGroups.SetText(take.tree, kind, key, text, GetStamp(take))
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
local function TakeEdits(saved, now, changes, matching)
  local take = CreateTake(saved, now, matching)
  TakeGroups(take, changes, matching)
  TakeGroupOperations(take)
  TakeItems(take)
  TakeTexts(take)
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
  local now = SharedGroups.ReadTSMProfile(saved.profile)
  -- TSM's data isn't there, which doesn't mean its groups are gone
  if not now then
    return false
  end

  if not saved.read then
    saved.read = SharedGroups.CopyRead(now)
    return false
  end

  if (isLogin or saved.loss) and not saved.isExpected then
    local _, matching = MatchReads(saved.read, now)
    saved.loss = FindLoss(saved.read, now, matching)
    if saved.loss then
      lossListeners.Tell(saved.loss)
      return false
    end
  end

  if isLogin then
    TakeRefused(saved, now)
  end

  if IsSameRead(saved.read, now) then
    saved.isExpected = nil
    return false
  end

  TakeEdits(saved, now, MatchReads(saved.read, now))
  return true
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

--- Take the player's answer about a loss: gone on every account, or back into this TSM with the next write
---@param isDelete boolean
function SharedGroups.AnswerLoss(isDelete)
  local saved = SharedGroups.GetSaved()
  local now = saved and saved.loss and SharedGroups.ReadTSMProfile(saved.profile)
  if not now then
    return
  end

  if isDelete then
    TakeEdits(saved, now, MatchReads(saved.read, now))
  else
    for path in pairs(saved.tsmGroups) do
      if not now.groups[path] then
        saved.tsmGroups[path] = nil
      end
    end

    saved.read, saved.loss, saved.written = SharedGroups.CopyRead(now), nil, nil
  end

  SharedGroups.TellChanged()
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
