--[[
  Do Not Sell for a group and an item. A group is Do Not Sell when TSM lists no operation of any kind for it. Nothing is
  saved for that, and a name never makes a group Do Not Sell. A click in a RoboTools window is an edit that waits for
  Sync: the windows show it at once, and Cancel drops it. Base Group never is. An item in no group is only when Blizzard
  leaves it no way out (DefaultDNS).
  Nothing in here prints.
]]

local _, ns = ...
local Core = ns.Core
local TSM, Item, FileSystem = Core.TSM, Core.Item, Core.FileSystem
local Store, Changed = FileSystem.parts.Store, FileSystem.parts.Changed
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
local function TSMSays(path)
  if TSM.WillHaveOperations(path) ~= false then
    return false
  end

  local from = path
  while from ~= "" and not TSM.SavedGroupPath(from) do
    from = FileSystem.Parent(from)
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
  local walk, shielded = path, false
  while walk ~= "" do
    local edit
    if not (withoutOwn and walk == path) then
      edit = TSM.DNSEdit(walk)
    end

    if edit == false then
      return false, nil, walk
    end

    if edit == true then
      if walk == path or not shielded then
        return true, walk
      end

      break
    end

    local saved = TSM.SavedGroupPath(walk)
    if saved and TSM.GroupHasOwnOperations(saved) == true and not TSM.IsGivenOperations(saved) then
      shielded = true
    end

    walk = FileSystem.Parent(walk)
  end

  return TSMSays(path)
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

  local profile = TSM.Profile()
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
---@return boolean can, string|nil why
function FileSystem.CanSetDNS(path, on)
  if not Store() then
    return false, NOT_LOADED
  end

  if not FileSystem.Exists(path) then
    return false, GONE
  end

  if on then
    return true
  end

  local saved = TSM.SavedGroupPath(path)
  local above = saved and TSM.ParentGroup(saved)
  if not saved then
    -- TSM doesn't have this group yet, so the nearest one above that it has gives the operations
    local walk = FileSystem.Parent(path)
    while walk ~= "" and not TSM.SavedGroupPath(walk) do
      walk = FileSystem.Parent(walk)
    end

    above = TSM.SavedGroupPath(walk) or ""
  end

  if TSM.CanGiveOperations(saved, above) then
    return true
  end

  return false,
    ("%s can't be taken off Do Not Sell. %s"):format(
      TSM.FormatGroup(path),
      TSM.WHY_NOTHING_TO_GIVE:gsub("^%l", string.upper)
    )
end

--- Turn Do Not Sell on or off, waiting for Sync. When the group reads that way without its own edit, that's dropped
---@param path string
---@param on boolean
---@return boolean done, string|nil why
function FileSystem.SetDNS(path, on)
  on = on == true
  local can, why = FileSystem.CanSetDNS(path, on)
  if not can then
    return false, why
  end

  if Read(path, true) == on then
    TSM.DropDNSEdit(path)
  else
    local set, whyNot = TSM.SetDNSEdit(path, on)
    if not set then
      return false, whyNot
    end
  end

  -- Turning it off is the player's answer to an older build's setting, so the upgrade stops holding that
  if not on and FileSystem.AnswerDNSUpgrade then
    FileSystem.AnswerDNSUpgrade(path)
  end

  Changed()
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
function FileSystem.DefaultDNS(itemString, isBound)
  if type(itemString) ~= "string" then
    return false
  end

  local info = Item.Info(itemString)
  if not info or info.sellPrice ~= 0 then
    return false
  end

  return isBound == true or Item.BindsOnPickup(info.bindType)
end

--- Check whether an item is Do Not Sell, by Blizzard first, then its group. from says what makes it so
---@param itemString string|nil
---@param isBound boolean|nil
---@return boolean isDNS, string|nil from
function FileSystem.DNSFrom(itemString, isBound)
  if FileSystem.DefaultDNS(itemString, isBound) then
    return true, FileSystem.DNS_BLIZZARD
  end
  local isDNS, from = FileSystem.IsDNSGroup(FileSystem.FolderOf(itemString))
  return isDNS, from
end

--- Check whether an item is Do Not Sell
---@param itemString string|nil
---@param isBound boolean|nil
---@return boolean
function FileSystem.IsDNS(itemString, isBound)
  return (FileSystem.DNSFrom(itemString, isBound))
end
