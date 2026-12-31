--[[
  What another account sends of the shared groups, checked before any of it goes into ours. Of a part of a tree
  (SharedGroups.lua) each group and item stands on its own: a bad one is left out, and the rest still counts.

  What an unlinked account changed after it was out doesn't count, as for the settings (AccountSync/Settings.lua). It
  can come through an account that hadn't heard yet, so it isn't refused but given up: it gets a time before all others,
  the same on every account, and then whatever else there is wins over it
]]

local _, ns = ...
local Core = ns.Core
local AccountSync, SharedGroups = Core.AccountSync, Core.SharedGroups
local Members = AccountSync.Members

local TOP = SharedGroups.TOP
local STAMP_PATTERN = "^(" .. ("%d"):rep(10) .. "):(%x+)$" -- time, account
local GROUP_ID_PATTERN = "^(" .. ("%d"):rep(10) .. ":%x+):%d%d%d%d%d+$" -- the stamp it was made with
local ITEM_PATTERN = "^[ip]:%d"
local MAX_NAME, MAX_JOB, MAX_ITEM, MAX_GROUP_ID = 200, 50, 200, 40 -- bytes
local MAX_OPERATIONS, MAX_OPERATION, MAX_SOURCE = 20000, 20000, 10000 -- bytes, in one group and of one of each

--- Check whether a stamp is one that an account of the player's can have made by now
local function IsStamp(stamp)
  local changedAt, account = tostring(stamp):match(STAMP_PATTERN)
  return changedAt ~= nil and Members.IsID(account) and tonumber(changedAt) <= GetServerTime() + Members.MAX_AHEAD
end

local function IsGroupID(groupID)
  local madeAt = type(groupID) == "string" and #groupID <= MAX_GROUP_ID and groupID:match(GROUP_ID_PATTERN)
  return madeAt and IsStamp(madeAt) or false
end

--- Check whether a value can be this field's
local CHECKS = {
  name = function(name)
    return AccountSync.IsText(name, MAX_NAME) and name ~= "" and not name:find(Core.TSM.GROUP_SEPARATOR, 1, true)
  end,
  parent = function(parent) return parent == TOP or IsGroupID(parent) end,
  number = function(number)
    return number == false
      or (type(number) == "number" and number == math.floor(number) and number >= 0 and number <= Core.Order.MAX)
  end,
  job = function(job)
    return job == false or (AccountSync.IsText(job, MAX_JOB) and job ~= "")
  end,
  deleted = function(isDeleted) return type(isDeleted) == "boolean" end,
  operations = function(text)
    return type(text) == "string" and #text <= MAX_OPERATIONS and SharedGroups.IsOwnText(text)
  end,
}
CHECKS.kept = CHECKS.operations

--- Get a stamp as it counts: given up when its account was unlinked by then
local function GetCountedStamp(link, stamp)
  local account = stamp:match(STAMP_PATTERN) and select(2, stamp:match(STAMP_PATTERN))
  local removedAt = account and link.removed[account]
  if removedAt and SharedGroups.GetStampTime(stamp) > removedAt then
    return SharedGroups.BuildStamp(SharedGroups.GIVEN_UP, account)
  end

  return stamp
end

--- Read a group, all of it or some fields, or nil when any of it isn't right
local function ReadGroup(link, theirGroup)
  if type(theirGroup) ~= "table" or type(theirGroup.stamps) ~= "table" then
    return nil
  end

  local group = { stamps = {} }
  for _, field in ipairs(SharedGroups.FIELDS) do
    local value, stamp = theirGroup[field], theirGroup.stamps[field]
    if value ~= nil or stamp ~= nil then
      if value == nil or not IsStamp(stamp) or not CHECKS[field](value) then
        return nil
      end

      group[field], group.stamps[field] = value, GetCountedStamp(link, stamp)
    end
  end

  return group
end

--- Check whether a key and its value can be one of this kind's
local TEXT_CHECKS = {
  items = function(itemString, groupID)
    return AccountSync.IsText(itemString, MAX_ITEM)
      and itemString:find(ITEM_PATTERN) ~= nil
      and (groupID == TOP or IsGroupID(groupID))
  end,
  operations = function(key, text)
    return #text <= MAX_OPERATION and SharedGroups.IsOperation(key, text)
  end,
  sources = function(name, text)
    return #text <= MAX_SOURCE and SharedGroups.IsSource(name, text)
  end,
}

local crossingTexts = {} -- [kind .. key] = the last text that was looked at, and whether it can cross

--- Check whether another account would take this operation or source of ours. An empty source, say, it wouldn't
---@param kind string "operations" or "sources"
---@param key string
---@param text string
---@return boolean
function SharedGroups.CanCross(kind, key, text)
  local known = crossingTexts[kind .. key]
  if not known or known.text ~= text then
    known = { text = text, canCross = TEXT_CHECKS[kind](key, text) }
    crossingTexts[kind .. key] = known
  end

  return known.canCross
end

--- Read an item's text, an operation's or a source's, or nil when it isn't one
local function ReadText(link, kind, key, theirText)
  if type(key) ~= "string" or type(theirText) ~= "string" then
    return nil
  end

  local stamp, value = SharedGroups.SplitItemText(theirText)
  if not stamp or not IsStamp(stamp) or not TEXT_CHECKS[kind](key, value) then
    return nil
  end

  return SharedGroups.BuildItemText(GetCountedStamp(link, stamp), value)
end

--- Check whether what another account sent has the shape of a part of a tree, whatever is in it
---@param theirTree any
---@return boolean
function SharedGroups.IsPart(theirTree)
  if type(theirTree) ~= "table" then
    return false
  end

  for _, kind in ipairs(SharedGroups.KINDS) do
    if type(theirTree[kind]) ~= "table" then
      return false
    end
  end

  return true
end

--- Read a part of another account's tree, with nothing else in it, or nil when it isn't one
---@param link table
---@param theirTree any
---@return table|nil part
function SharedGroups.ReadPart(link, theirTree)
  if not SharedGroups.IsPart(theirTree) then
    return nil
  end

  local part = SharedGroups.NewPart()
  for groupID, theirGroup in pairs(theirTree.groups) do
    local isKnownID = IsGroupID(groupID) or groupID == SharedGroups.BASE
    part.groups[groupID] = isKnownID and ReadGroup(link, theirGroup) or nil
  end
  for _, kind in ipairs(SharedGroups.TEXT_KINDS) do
    for key, theirText in pairs(theirTree[kind]) do
      part[kind][key] = ReadText(link, kind, key, theirText)
    end
  end

  return part
end

--- Give up what unlinked accounts changed in our tree after they were out. Returns whether there was any
---@param link table
---@param tree table
---@return boolean hasGivenUp
function SharedGroups.GiveUpUnlinked(link, tree)
  local hasGivenUp = false
  if not next(link.removed) then
    return hasGivenUp
  end

  for groupID, group in pairs(tree.groups) do
    for field, stamp in pairs(group.stamps) do
      local countedStamp = GetCountedStamp(link, stamp)
      if countedStamp ~= stamp then
        SharedGroups.SetGroup(tree, groupID, { [field] = group[field] }, countedStamp)
        hasGivenUp = true
      end
    end
  end

  for _, kind in ipairs(SharedGroups.TEXT_KINDS) do
    for key, text in pairs(tree[kind]) do
      local stamp, value = SharedGroups.SplitItemText(text)
      local countedStamp = GetCountedStamp(link, stamp)
      if countedStamp ~= stamp then
        SharedGroups.SetText(tree, kind, key, value, countedStamp)
        hasGivenUp = true
      end
    end
  end

  return hasGivenUp
end
