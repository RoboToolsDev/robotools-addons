--[[
  The groups and items a player's linked accounts share, kept beside TSM's own, and the one rule that merges
  two accounts' copies: the later change is right, whatever order the changes come in. What shows of it is worked out in
  SharedGroups/Shown.lua, SharedGroups/Account.lua saves this account's, SharedGroups/Edits.lua has the player's
  edits, and SharedGroups/Crossing.lua sends them. Nothing here is sent or read from TSM.

  A tree is plain data: { latestAt, groups = { [group ID] = group }, items = { [itemString] = item text } }
    group: { name, parent, number, job, deleted, stamps = { [field] = stamp } }. Each field has a stamp of its own, so a
      new number never beats another account's new name. A deleted group stays in the tree, or it would come back
      name: without its number. parent: a group ID, or TOP. number, job: false for none
    item text: "<stamp>=<group ID>", TOP for an item taken out of its group
    stamp: "<server time>:<account ID>", so of two stamps the later one is also the higher text. Time 0 and 1:
      nobody's change
    group ID: "<stamp>:<count>", the stamp it was made with, or the time its account's TSM groups were read. One reading
      gives all of them the same time
  Part of a tree (a message) has the same shape, and can leave out groups, items and fields
]]

local _, ns = ...
local Core = ns.Core
local DataText = Core.DataText

local SharedGroups = {}
Core.SharedGroups = SharedGroups

SharedGroups.TOP = "" -- the parent of a top-level group, and the group of an item in none
SharedGroups.UNCHANGED = 1 -- the time of what no player changed
SharedGroups.GIVEN_UP = 0 -- that of what an unlinked account changed after it was out: anything else wins
SharedGroups.KINDS = { "groups", "items" } -- what a tree is made of
local FIELDS = { "name", "parent", "number", "job", "deleted" }
SharedGroups.FIELDS = FIELDS
local STAMP_ACCOUNT = ":(.*)$"
local STAMP_FORMAT, STAMP_TIME = "%010d:%s", "^%d+" -- the zeros keep every time as long as the next, to compare as text
local GROUP_ID_FORMAT = "%s:%05d" -- a stamp, count
local ITEM_FORMAT, ITEM_PATTERN = "%s=%s", "^(.-)=(.*)$" -- stamp, group ID

--- Get a new part of a tree, or a list of what's in one: a table for each kind
---@return table part
function SharedGroups.NewPart()
  local part = {}
  for _, kind in ipairs(SharedGroups.KINDS) do part[kind] = {} end
  return part
end

--- Get a new, empty tree
---@return table tree
function SharedGroups.NewTree()
  local tree = SharedGroups.NewPart()
  tree.latestAt = SharedGroups.UNCHANGED
  return tree
end

--- Stamps and IDs

--- Build a stamp from a server time and an account ID
---@param changedAt number
---@param account string
---@return string stamp
function SharedGroups.BuildStamp(changedAt, account)
  return STAMP_FORMAT:format(changedAt, account)
end

--[[
  Get the stamp for one edit of this account's player, the same one for all that edit changes. It is later than anything
  in the tree, also when that came from a clock ahead of ours: the player changed what they saw
]]
---@param tree table
---@param account string
---@return string stamp
function SharedGroups.NewStamp(tree, account)
  tree.latestAt = math.max(GetServerTime(), tree.latestAt + 1)
  return SharedGroups.BuildStamp(tree.latestAt, account)
end

--[[
  Get an ID no group in the tree has. madeAt is the stamp the group is made with, which is how one that nobody moved is
  known, or BuildStamp of the time TSM's groups were read, the same for all of them. With many to make, lastCount is
  what the one before gave, so none of them counts up from 1
]]
---@param tree table
---@param madeAt string
---@param lastCount integer|nil
---@return string groupID, integer count
function SharedGroups.NewGroupID(tree, madeAt, lastCount)
  local count = lastCount or 0
  local groupID
  repeat
    count = count + 1
    groupID = GROUP_ID_FORMAT:format(madeAt, count)
  until not tree.groups[groupID]

  return groupID, count
end

--- Get when a change was made
---@param stamp string
---@return number
function SharedGroups.GetStampTime(stamp)
  return tonumber(stamp:match(STAMP_TIME))
end

--- Check whether a change was made on an account
---@param stamp string
---@param account string
---@return boolean
function SharedGroups.IsStampOf(stamp, account)
  return stamp:match(STAMP_ACCOUNT) == account
end

--- Reading and changing

--- Build an item's text
---@param stamp string
---@param groupID string
---@return string itemText
function SharedGroups.BuildItemText(stamp, groupID)
  return ITEM_FORMAT:format(stamp, groupID)
end

--- Split an item's text
---@param itemText string
---@return string stamp, string groupID
function SharedGroups.SplitItemText(itemText)
  return itemText:match(ITEM_PATTERN)
end

--- Get the group an item was put in: TOP when it was taken out of one, nil when the tree doesn't know the item
---@param tree table
---@param itemString string
---@return string|nil groupID
function SharedGroups.GetItemGroupID(tree, itemString)
  local itemText = tree.items[itemString]
  if itemText then
    return (select(2, SharedGroups.SplitItemText(itemText)))
  end
end

local watchSets -- callback(tree, kind, key)

--- Run callback(tree, kind, key) after each change of any tree: kind is "groups" or "items", key a group ID or an item
---@param callback fun(tree: table, kind: string, key: string)
function SharedGroups.WatchSets(callback)
  watchSets = callback
end

--- Raise the tree's latest time to a stamp's, and tell what was changed with it
local function NoteSet(tree, stamp, kind, key)
  tree.latestAt = math.max(tree.latestAt, SharedGroups.GetStampTime(stamp))
  if watchSets then
    watchSets(tree, kind, key)
  end
end

--[[
  Change some fields of a group, or make it with all of them. It doesn't look which is later: only for a NewStamp, or a
  group nobody else has. A rename or a move also says deleted = false: another account may have deleted the group
  before, and the later change is right. Before either of them comes SharedGroups.KeepCuts
]]
---@param tree table
---@param groupID string
---@param fields table<string, any>
---@param stamp string
function SharedGroups.SetGroup(tree, groupID, fields, stamp)
  local group = tree.groups[groupID]
  if not group then
    group = { stamps = {} }
    tree.groups[groupID] = group
  end

  for field, value in pairs(fields) do
    group[field], group.stamps[field] = value, stamp
  end

  NoteSet(tree, stamp, "groups", groupID)
end

--- Put an item in a group, or take it out of its group with TOP. The stamp: as for SetGroup
---@param tree table
---@param itemString string
---@param groupID string
---@param stamp string
function SharedGroups.SetItem(tree, itemString, groupID, stamp)
  tree.items[itemString] = SharedGroups.BuildItemText(stamp, groupID)
  NoteSet(tree, stamp, "items", itemString)
end

--- Merging

--- Check whether another account's value wins over ours. The hash only decides when one stamp has two values
local function IsLater(theirStamp, theirValue, ownStamp, ownValue)
  if not ownStamp then
    return true
  end

  if theirStamp ~= ownStamp then
    return theirStamp > ownStamp
  end

  if theirValue == ownValue then
    return false
  end

  local theirHash = DataText.CalculateHash(DataText.Serialize(theirValue))
  return theirHash > DataText.CalculateHash(DataText.Serialize(ownValue))
end

--- Take the later fields of another account's group. Returns whether any was
local function MergeGroup(tree, groupID, theirGroup)
  local ownGroup, isChanged = tree.groups[groupID] or { stamps = {} }, false
  for _, field in ipairs(FIELDS) do
    local theirStamp, theirValue = theirGroup.stamps[field], theirGroup[field]
    if
      theirStamp
      and theirValue ~= nil
      and IsLater(theirStamp, theirValue, ownGroup.stamps[field], ownGroup[field])
    then
      SharedGroups.SetGroup(tree, groupID, { [field] = theirValue }, theirStamp)
      ownGroup, isChanged = tree.groups[groupID], true
    end
  end

  return isChanged
end

--- Take another account's item when it is later than ours. Returns whether it was
local function MergeItem(tree, itemString, theirText)
  local ownText = tree.items[itemString]
  if theirText == ownText then
    return false
  end

  local theirStamp, theirGroupID = SharedGroups.SplitItemText(theirText)
  local ownStamp, ownGroupID
  if ownText then
    ownStamp, ownGroupID = SharedGroups.SplitItemText(ownText)
  end

  if not IsLater(theirStamp, theirGroupID, ownStamp, ownGroupID) then
    return false
  end

  SharedGroups.SetItem(tree, itemString, theirGroupID, theirStamp)
  return true
end

--- Merge another account's tree, or part of one, into ours. It has to be checked already. Returns whether ours changed
---@param tree table
---@param theirTree table
---@return boolean isChanged
function SharedGroups.Merge(tree, theirTree)
  local isChanged = false
  for groupID, theirGroup in pairs(theirTree.groups or {}) do
    isChanged = MergeGroup(tree, groupID, theirGroup) or isChanged
  end

  for itemString, theirText in pairs(theirTree.items or {}) do
    isChanged = MergeItem(tree, itemString, theirText) or isChanged
  end

  return isChanged
end
