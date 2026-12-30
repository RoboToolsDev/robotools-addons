--[[
  Mail targets: which character an item gets mailed to. A row is a character and its picks, each pick a group. Every
  window that asks "who gets this" asks here.
  - Blizzard first: a bound item goes to no one
  - The picks alone decide. A group's pick takes every item in it, whatever its Suggest says. The pick of one of the
    Suggest's groups takes what the Suggest puts in that box, so never an item that is kept
  - One item, one target: the most specific pick wins (a subgroup, its group, a part of Suggest, Suggest itself), then
    the row higher in the list
  - A row with picks but no character yet still claims its items, so no lower row gets them
]]

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

local MailTargets = {}
Core.MailTargets = MailTargets

local SUGGEST = "suggest" -- the job of the Suggest group itself, whose pick takes every flag's items
-- Every group of the player's is 1 or more specific, so both of these lose to it
local SUGGEST_RANK, PART_RANK = -1, 0
local UNREADABLE_RANK = SUGGEST_RANK - 1 -- a pick nobody can read never beats one that can be

-- The flags each Suggest pick takes, by job. Kept, so a bag scan doesn't copy a list per item
local flagsByRole = {}

local function RebuildFlagsByRole()
  flagsByRole = { [SUGGEST] = Core.Flags.GetKeys() }
  for _, key in ipairs(flagsByRole[SUGGEST]) do flagsByRole[key] = { key } end
end

RebuildFlagsByRole()
Core.Flags.OnChanged(RebuildFlagsByRole)

local getStore -- callback() -> the saved list of rows, nil until the saved settings are ready

--- Set where the rows are saved
---@param get fun(): table|nil
function MailTargets.UseStore(get)
  getStore = get
end

--- Get every row in order: { name = "Bankalt", picks = { { role = job }, { group = "Sell`Mats" } } }
---@return table[]
function MailTargets.GetRows()
  local rows = getStore and getStore()
  return type(rows) == "table" and rows or {}
end

--- Check whether a row has no character and no picks, like the empty line after the last filled one
---@param row table|nil
---@return boolean
function MailTargets.IsBlank(row)
  if type(row) ~= "table" then
    return true
  end

  local hasPicks = type(row.picks) == "table" and #row.picks > 0
  return (row.name or "") == "" and not hasPicks
end

--- Keep exactly one blank row, at the end. Call it after any change to a row
---@return table[]
function MailTargets.KeepOneBlankRow()
  local rows = MailTargets.GetRows()
  if not (getStore and getStore()) then
    return rows
  end

  for index = #rows, 1, -1 do
    if MailTargets.IsBlank(rows[index]) then
      table.remove(rows, index)
    end
  end

  rows[#rows + 1] = { name = "", picks = {} }
  return rows
end

--- Get a group's path as picks are compared: without its numbers, any case, so a group TSM renumbered is still picked
---@param path string
---@return string
function MailTargets.GetGroupKey(path)
  return Core.Order.GetPlainPath(path):lower()
end

--- Check whether a job is one of the Suggest's groups
local function IsSuggestRole(role)
  return role ~= nil and flagsByRole[role] ~= nil
end

--- Find which of the Suggest's groups a group is (its job), nil for any other group
local function FindSuggestRole(path)
  if type(path) ~= "string" then
    return nil
  end

  local role = Core.FileSystem.GetGroupAttr(path, Core.FileSystem.ROLE_ATTR)
  if IsSuggestRole(role) then
    return role
  end

  return nil
end

--- Build the pick for ticking a group: { role = job } for one of the Suggest's groups, else { group = path }
---@param path string
---@return table
function MailTargets.BuildGroupPick(path)
  -- By job and not by path: a renamed or moved Suggest group stays picked, and it works before those groups are built
  local role = FindSuggestRole(path)
  if role then
    return { role = role }
  end
  return { group = path }
end

--- Find the Suggest group's job a pick stands for, or nil for a group of the player's. An old pick by path counts too
---@param pick table
---@return string|nil
function MailTargets.FindPickRole(pick)
  if type(pick) ~= "table" then
    return nil
  end

  if IsSuggestRole(pick.role) then
    return pick.role
  end

  return FindSuggestRole(pick.group)
end

--[[
  Find what a pick's Suggest group does with an item (Core.Flags.MOVE), or nil for Suggest itself or the player's own
  group.
]]
---@param pick table
---@return string|nil
function MailTargets.FindPickMove(pick)
  return Core.Flags.GetMove(MailTargets.FindPickRole(pick))
end

--- Get the text that says whether two picks are the same one
---@param pick table
---@return string
function MailTargets.GetPickID(pick)
  local role = MailTargets.FindPickRole(pick)
  if role then
    return "role:" .. role
  end
  return "group:" .. MailTargets.GetGroupKey(tostring(type(pick) == "table" and pick.group or ""))
end

--- Get how specific a pick is: a group counts its levels, and a Suggest group is under every group of the player's
---@param pick table { group = path } or { role = job }
---@return integer
function MailTargets.GetSpecificity(pick)
  local role = MailTargets.FindPickRole(pick)
  if role then
    return role == SUGGEST and SUGGEST_RANK or PART_RANK
  end

  if type(pick) == "table" and type(pick.group) == "string" then
    return math.max(#TSM.SplitGroupPath(pick.group), 1)
  end

  return UNREADABLE_RANK
end

--- Get a pick's name for people: the last level of a group's path ("Potions"), or what the Suggest group is called
---@param pick table
---@return string
function MailTargets.GetPickLabel(pick)
  if type(pick) ~= "table" then
    return ""
  end

  local path = pick.group
  if pick.role then
    path = Core.DNSGroup.GetRolePath(pick.role)
  end

  if not path then
    if not pick.role then
      return ""
    end
    return Core.DNSGroup.GetDefaultName(pick.role) or Core.Flags.GetLabel(pick.role) or tostring(pick.role)
  end

  local levels = TSM.GetPlainLevels(path)
  return levels[#levels] or tostring(path)
end

--- Get a row's tab text, the character's name
---@param row table
---@return string
function MailTargets.GetTabLabel(row)
  return row and row.name or ""
end

--- Check whether the pick of a Suggest group claims an item
local function DoesRolePickMatch(role, record)
  -- A kept item is in no Suggest box, but its flags can still say AH
  if record.suggest.isKept then
    return false
  end

  for _, flag in ipairs(flagsByRole[role]) do
    if record.suggest.says[flag] == true then
      return true
    end
  end

  return false
end

--- Check whether a pick claims an item. record = Core.FileSystem.GetItemRecord's
local function DoesPickMatch(pick, record)
  local role = MailTargets.FindPickRole(pick)
  if role then
    return DoesRolePickMatch(role, record)
  end

  return type(pick.group) == "string"
    and record.folder ~= nil
    and Core.FileSystem.IsUnder(MailTargets.GetGroupKey(record.folder), MailTargets.GetGroupKey(pick.group))
end

--- Find the most specific of a row's picks that claims an item, and how specific it is
local function FindMostSpecificPick(picks, record)
  local bestPick, bestRank
  for _, pick in ipairs(picks) do
    if DoesPickMatch(pick, record) then
      local rank = MailTargets.GetSpecificity(pick)
      if not bestRank or rank > bestRank then
        bestPick, bestRank = pick, rank
      end
    end
  end

  return bestPick, bestRank
end

--- Find the row an item goes to and the pick that claimed it, from its record (Core.FileSystem.GetItemRecord)
---@param record table the item's record, from Core.FileSystem.GetItemRecord
---@return integer|nil index, table|nil pick
function MailTargets.FindRowForRecord(record)
  if record.isBound then
    return nil
  end

  local bestIndex, bestPick, bestRank
  for index, row in ipairs(MailTargets.GetRows()) do
    local pick, rank = FindMostSpecificPick(row.picks or {}, record)
    -- Only a more specific pick takes it from a row higher up
    if pick and (not bestRank or rank > bestRank) then
      bestIndex, bestPick, bestRank = index, pick, rank
    end
  end

  return bestIndex, bestPick
end

--- Find the row an item goes to, the pick that claimed it and its record. facts: see Core.FileSystem.GetItemRecord
---@param itemString string
---@param facts table|nil
---@return integer|nil index, table|nil pick, table|nil record
function MailTargets.FindRow(itemString, facts)
  local record = Core.FileSystem.GetItemRecord(itemString, facts)
  local index, pick = MailTargets.FindRowForRecord(record)
  if not index then
    return nil
  end

  return index, pick, record
end
