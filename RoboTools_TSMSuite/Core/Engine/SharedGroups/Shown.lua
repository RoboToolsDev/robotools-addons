--[[
  What shows of the groups a player's accounts share. Merged edits can clash without either being wrong. This settles it
  from the tree alone, so every account with the same tree shows the same. None of it is anyone's change, so it isn't
  written into the tree. Only KeepCuts writes, as part of a player's own move or rename.
    Moved into each other: the group moved first goes to the top level. One that nobody moved never does
    Deleted: its items go up to the nearest group above that shows. So does a group made, renamed or moved after that
      delete; one from before it goes too
    Same name in the same place: one group, under the lowest ID (the oldest). Groups one account's TSM had side by side
      ("010 - Herbs", "020 - Herbs") stay apart. The same full name is always one group: two can't have one path.
      Its number is the oldest one's, its job and its operations those of the oldest one that has any
    A parent that isn't in the tree (yet): the top level, so nothing is ever out of sight
]]

local _, ns = ...
local Core = ns.Core
local Order, SharedGroups = Core.Order, Core.SharedGroups

local TOP = SharedGroups.TOP
local MADE_AT = "^(.*):" -- a group ID without its count: the stamp it was made with
local TIME = "^%d+" -- a stamp's time
local NO_TIME = "^0+1?:" -- a stamp of nobody's change
local NEVER_MOVED = "9999999999:" -- later than any move. Typed out: %d can't write a number this high on Windows

--- Check whether a group is whole enough to show. A part of it can come in before the rest
local function IsKnown(group)
  return group ~= nil and group.name ~= nil and group.parent ~= nil
end

--- Get the stamp of a group's last move
local function GetMovedAt(groups, groupID)
  local movedAt = groups[groupID].stamps.parent
  if movedAt:find(NO_TIME) or movedAt == groupID:match(MADE_AT) then
    return NEVER_MOVED
  end

  return movedAt
end

--[[
  Move the group that was moved first in a loop to the top level. groupID is any group in the loop.
  When that group showed as one with others, the same move took all of them along, and they stay together
]]
local function RemoveLoop(groups, parents, cuts, groupID)
  local firstID, currentID = groupID, groupID
  repeat
    local movedAt, firstMovedAt = GetMovedAt(groups, currentID), GetMovedAt(groups, firstID)
    if movedAt < firstMovedAt or (movedAt == firstMovedAt and currentID < firstID) then
      firstID = currentID
    end

    currentID = parents[currentID]
  until currentID == groupID

  local first = groups[firstID]
  for otherID in pairs(parents) do
    local other = groups[otherID]
    if other.parent == first.parent and other.stamps.parent == first.stamps.parent and other.name == first.name then
      parents[otherID] = TOP
      cuts[#cuts + 1] = otherID
    end
  end
end

--[[
  Get each group's parent, deleted groups included, with no loops and none that isn't there. Also returns the cuts: the
  IDs of the groups put on top to end a loop
]]
local function FindParents(groups)
  local parents, cuts = {}, {}
  for groupID, group in pairs(groups) do
    if IsKnown(group) then
      parents[groupID] = IsKnown(groups[group.parent]) and group.parent or TOP
    end
  end

  local walks = {} -- group ID -> the group whose walk up came by first
  for startID in pairs(parents) do
    local groupID = startID
    while groupID ~= TOP and not walks[groupID] do
      walks[groupID] = startID
      groupID = parents[groupID]
    end

    -- Back on its own steps
    if groupID ~= TOP and walks[groupID] == startID then
      RemoveLoop(groups, parents, cuts, groupID)
    end
  end

  table.sort(cuts)
  return parents, cuts
end

--[[
  Get where each group ends up. homes: itself when it's there, else the nearest group above that is, or TOP.
  children: group ID or TOP -> the groups right under it that are there
]]
local function FindHomes(groups, parents)
  local homes, children = {}, { [TOP] = {} }
  local deletedAt = {} -- of one that is gone: the last delete between it and its home

  local function PlaceGroup(groupID)
    if homes[groupID] then
      return
    end

    local parentID, stamps = parents[groupID], groups[groupID].stamps
    local parentHome, parentDeletedAt = TOP, nil
    if parentID ~= TOP then
      PlaceGroup(parentID)
      parentHome, parentDeletedAt = homes[parentID], deletedAt[parentID]
    end

    -- deleted was last written by a delete, or by what made, renamed or moved the group
    local ownDeletedAt = stamps.deleted or stamps.parent
    if groups[groupID].deleted then
      homes[groupID] = parentHome
      deletedAt[groupID] = parentDeletedAt and parentDeletedAt > ownDeletedAt and parentDeletedAt or ownDeletedAt
      return
    end

    if parentDeletedAt and parentDeletedAt >= ownDeletedAt then
      homes[groupID], deletedAt[groupID] = parentHome, parentDeletedAt
      return
    end

    homes[groupID] = groupID
    children[groupID] = children[groupID] or {}
    table.insert(children[parentHome], groupID)
  end

  for groupID in pairs(parents) do PlaceGroup(groupID) end
  return homes, children
end

--- Get the stamp a group was made with. Two with the same one stay apart, whatever they're called
---@param groupID string
---@return string stamp
function SharedGroups.GetMadeAt(groupID)
  return groupID:match(MADE_AT)
end

--- Check whether a group of one set was read from one account's TSM together with a group of the other
local function AreMadeTogether(memberIDs, otherIDs)
  for _, memberID in ipairs(memberIDs) do
    for _, otherID in ipairs(otherIDs) do
      if memberID:match(MADE_AT) == otherID:match(MADE_AT) then
        return true
      end
    end
  end

  return false
end

--- Get the groups with one full name together. groupIDs are those of one level, sorted here
local function GetSameNames(groups, groupIDs)
  local sets, setsByName = {}, {}
  table.sort(groupIDs)
  for _, groupID in ipairs(groupIDs) do
    local group = groups[groupID]
    local fullName = group.number and Order.BuildLevel(group.name, group.number) or group.name
    if not setsByName[fullName] then
      setsByName[fullName] = { fullName = fullName, members = {} }
      sets[#sets + 1] = setsByName[fullName]
    end

    table.insert(setsByName[fullName].members, groupID)
  end

  return sets
end

--- Join the sets whose plain names are the same, unless their groups were made together. Returns what is left
local function JoinPlainNames(sets)
  local level, setsByName = {}, {}
  for _, set in ipairs(sets) do
    local plainName, home = Order.GetPlainName(set.fullName), nil
    setsByName[plainName] = setsByName[plainName] or {}
    for _, otherSet in ipairs(setsByName[plainName]) do
      if not home and not AreMadeTogether(otherSet.members, set.members) then
        home = otherSet
      end
    end

    if home then
      for _, memberID in ipairs(set.members) do
        table.insert(home.members, memberID)
      end
    else
      table.insert(setsByName[plainName], set)
      level[#level + 1] = set
    end
  end

  return level
end

--- Find the job or the operations of a set: those of the first one in ID order that has any, or nothing
local function FindOldest(groups, memberIDs, field, nothing)
  local oldestID
  for _, memberID in ipairs(memberIDs) do
    if (groups[memberID][field] or nothing) ~= nothing and (not oldestID or memberID < oldestID) then
      oldestID = memberID
    end
  end

  return oldestID and groups[oldestID][field] or nothing
end

--[[
  Work out what shows of a tree:
    groups: [group ID] = { id, path, fullName, parent, number, job, operations, members }
      parent: a shown group's ID, or TOP
      members: the ID of every group it stands for, its own first
    ids: [path] = group ID
    homes: [any group's ID] = the shown group its items are in, or TOP. Also for deleted groups and members
]]
---@param tree table
---@return table shown
function SharedGroups.CalculateShown(tree)
  local groups = tree.groups
  local parents = FindParents(groups)
  local homes, children = FindHomes(groups, parents)
  local shown, shownIDs = { groups = {}, ids = {}, homes = {} }, { [TOP] = TOP }

  local function ShowLevel(parentID, parentPath, parentMembers)
    local groupIDs = {}
    for _, memberID in ipairs(parentMembers) do
      for _, groupID in ipairs(children[memberID]) do
        groupIDs[#groupIDs + 1] = groupID
      end
    end

    for _, set in ipairs(JoinPlainNames(GetSameNames(groups, groupIDs))) do
      local shownID, path = set.members[1], parentPath .. set.fullName
      shown.groups[shownID] = {
        id = shownID,
        path = path,
        fullName = set.fullName,
        parent = parentID,
        number = groups[shownID].number,
        job = FindOldest(groups, set.members, "job", false),
        operations = FindOldest(groups, set.members, "operations", ""),
        members = set.members,
      }
      shown.ids[path] = shownID
      for _, memberID in ipairs(set.members) do shownIDs[memberID] = shownID end
      ShowLevel(shownID, path .. Core.TSM.GROUP_SEPARATOR, set.members)
    end
  end

  ShowLevel(TOP, "", { TOP })
  for groupID, homeID in pairs(homes) do
    shown.homes[groupID] = shownIDs[homeID]
  end
  return shown
end

--- Find the shown group with this name in a group: the same full name first, else the oldest with the same plain name
---@param shown table
---@param parentID string
---@param fullName string
---@return string|nil groupID
function SharedGroups.FindChild(shown, parentID, fullName)
  local plainName, childID = Order.GetPlainName(fullName):lower(), nil
  for groupID, group in pairs(shown.groups) do
    if group.parent == parentID then
      if group.fullName == fullName then
        return groupID
      end

      local isSameName = Order.GetPlainName(group.fullName):lower() == plainName
      if isSameName and (not childID or groupID < childID) then
        childID = groupID
      end
    end
  end

  return childID
end

--[[
  Write down which groups are on top only to end a loop, before this account's player moves or renames a group: that can
  end the loop, and then the move that lost would count again and take its group along. The stamp is a second after that
  move, so a later one of another account still wins, and deleted stays as it is. Returns the IDs of those groups
]]
---@param tree table
---@param account string
---@return string[] groupIDs
function SharedGroups.KeepCuts(tree, account)
  local _, cuts = FindParents(tree.groups)
  for _, groupID in ipairs(cuts) do
    local movedAt = tonumber(tree.groups[groupID].stamps.parent:match(TIME))
    SharedGroups.SetGroup(tree, groupID, { parent = TOP }, SharedGroups.BuildStamp(movedAt + 1, account))
  end

  return cuts
end

--- Check whether a stamp of a parent is KeepCuts' for the move with the other stamp, whichever account wrote it
---@param stamp string
---@param movedAt string
---@return boolean
function SharedGroups.IsCutOf(stamp, movedAt)
  return tonumber(stamp:match(TIME)) == tonumber(movedAt:match(TIME)) + 1
end

--- Get the shown group an item is in: TOP when it's in none, or its group isn't here yet. nil: the tree doesn't know it
---@param tree table
---@param shown table CalculateShown's answer for this tree
---@param itemString string
---@return string|nil groupID
function SharedGroups.GetShownGroupID(tree, shown, itemString)
  local groupID = SharedGroups.GetItemGroupID(tree, itemString)
  return groupID and (shown.homes[groupID] or TOP)
end
