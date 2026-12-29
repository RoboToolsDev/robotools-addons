--[[
  Do Not Sell for a group and an item. A group is Do Not Sell when TSM lists no operation of any kind for it. Nothing is
  saved for that, and a name never makes a group Do Not Sell. A click in a RoboTools window is an edit that waits for
  Sync: the windows show it at once, and Cancel drops it. Base Group never is. An item in no group is only when Blizzard
  leaves it no way out (IsDefaultDNS).
  Nothing in here prints.
]]

local _, ns = ...
local Core = ns.Core
local TSM, Item, FileSystem = Core.TSM, Core.Item, Core.FileSystem
local GetStore, TellChanged = FileSystem.parts.GetStore, FileSystem.parts.TellChanged
local NOT_LOADED, GONE = Core.Config.WHY_NOT_LOADED, Core.Config.WHY_GROUP_GONE

local answers = {} -- { isDNS, from, offFrom } by group path, until anything changes
local answersProfile -- the TSM profile they were read in

--- Forget the answers, since TSM's operations or the waiting edits may have changed
function FileSystem.ClearInferred()
  answers = {}
end

TSM.OnWaitingChanged(function() answers = {} end)

--- A group's Do Not Sell

--- Check whether TSM will list no operation for a group after the waiting group changes, and which group makes it so
local function WillTSMListNone(path)
  if TSM.WillHaveOperations(path) ~= false then
    return false
  end

  local from = path
  while from ~= "" and not TSM.GetSavedGroupPath(from) do
    from = FileSystem.GetParent(from)
  end

  -- No group TSM has, so there's nothing to read
  if from == "" then
    return false
  end

  return true, from
end

--[[
  Read a group's Do Not Sell. The nearest waiting edit on it or above it answers, else TSM does. An "on" edit above
  stops at a group with the player's own operations, since Sync leaves those.
  withoutOwn: leave out the group's own edit
]]
local function Read(path, withoutOwn)
  local currentPath, isShielded = path, false
  while currentPath ~= "" do
    local edit
    if not (withoutOwn and currentPath == path) then
      edit = TSM.GetDNSEdit(currentPath)
    end

    if edit == false then
      return false, nil, currentPath
    end

    if edit == true then
      if currentPath == path or not isShielded then
        return true, currentPath
      end

      break
    end

    local saved = TSM.GetSavedGroupPath(currentPath)
    if saved and TSM.HasOwnOperations(saved) == true and not TSM.IsGivenOperations(saved) then
      isShielded = true
    end

    currentPath = FileSystem.GetParent(currentPath)
  end

  return WillTSMListNone(path)
end

--[[
  Check whether a group is Do Not Sell, as TSM will have it once the waiting edits are written.
  from: the group that makes it so. offFrom: the group whose "off" edit answered
]]
---@param path string|nil
---@return boolean isDNS, string|nil from, string|nil offFrom
function FileSystem.IsDNSGroup(path)
  if type(path) ~= "string" or path == "" then
    return false, nil, nil
  end

  local profile = TSM.GetProfile()
  if profile ~= answersProfile then
    answers, answersProfile = {}, profile
  end

  local answer = answers[path]
  if not answer then
    answer = { Read(path) }
    answers[path] = answer
  end

  return answer[1] == true, answer[2], answer[3]
end

--- Check whether Do Not Sell can be changed for a group. Off needs an operation to give it, or it says why not
---@param path string
---@param on boolean
---@return boolean can, string|nil reason
function FileSystem.CanSetDNS(path, on)
  if not GetStore() then
    return false, NOT_LOADED
  end

  if not FileSystem.DoesGroupExist(path) then
    return false, GONE
  end

  if on then
    return true
  end

  local saved = TSM.GetSavedGroupPath(path)
  local parentPath = saved and TSM.GetParentGroup(saved)
  if not saved then
    -- TSM doesn't have this group yet, so the nearest one above that it has gives the operations
    local currentPath = FileSystem.GetParent(path)
    while currentPath ~= "" and not TSM.GetSavedGroupPath(currentPath) do
      currentPath = FileSystem.GetParent(currentPath)
    end

    parentPath = TSM.GetSavedGroupPath(currentPath) or ""
  end

  if TSM.CanGiveOperations(saved, parentPath) then
    return true
  end

  return false,
    ("%s can't be taken off Do Not Sell. %s"):format(
      TSM.FormatGroup(path),
      TSM.WHY_NOTHING_TO_GIVE:gsub("^%l", string.upper)
    )
end

--- Turn Do Not Sell on or off, waiting for Sync. An edit the group doesn't need to read that way is dropped
---@param path string
---@param on boolean
---@return boolean done, string|nil reason
function FileSystem.SetDNS(path, on)
  on = on == true
  local can, reason = FileSystem.CanSetDNS(path, on)
  if not can then
    return false, reason
  end

  if Read(path, true) == on then
    TSM.DropDNSEdit(path)
  else
    local isSet, refusal = TSM.SetDNSEdit(path, on)
    if not isSet then
      return false, refusal
    end
  end

  -- Turning it off is the player's answer to an older build's setting, so the upgrade stops holding that
  if not on and FileSystem.AnswerDNSUpgrade then
    FileSystem.AnswerDNSUpgrade(path)
  end

  TellChanged()
  return true
end

--- An item's Do Not Sell

--[[
  Check whether Blizzard leaves an item no way out: no vendor price, and soulbound. False until the game loads the item.
  isBound: the copy in this bag slot is bound
]]
---@param itemString string|nil
---@param isBound boolean|nil
---@return boolean
function FileSystem.IsDefaultDNS(itemString, isBound)
  if type(itemString) ~= "string" then
    return false
  end

  local info = Item.GetInfo(itemString)
  if not info or info.sellPrice ~= 0 then
    return false
  end

  return isBound == true or Item.DoesBindOnPickup(info.bindType)
end

--- Check whether an item is Do Not Sell, by Blizzard first, then its group. from says what makes it so
---@param itemString string|nil
---@param isBound boolean|nil
---@return boolean isDNS, string|nil from
function FileSystem.GetDNSSource(itemString, isBound)
  if FileSystem.IsDefaultDNS(itemString, isBound) then
    return true, FileSystem.DNS_BLIZZARD
  end
  local isDNS, from = FileSystem.IsDNSGroup(FileSystem.GetItemFolder(itemString))
  return isDNS, from
end

--- Check whether an item is Do Not Sell
---@param itemString string|nil
---@param isBound boolean|nil
---@return boolean
function FileSystem.IsDNS(itemString, isBound)
  return (FileSystem.GetDNSSource(itemString, isBound))
end
