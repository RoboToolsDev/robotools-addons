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

-- The flags each Suggest pick takes, by job. Kept, so a bag scan doesn't copy a list per item
local suggestRoles = {}
local function ReadRows()
  suggestRoles = { [SUGGEST] = Core.Flags.Keys() }
  for _, key in ipairs(suggestRoles[SUGGEST]) do suggestRoles[key] = { key } end
end

ReadRows()
Core.Flags.OnChanged(ReadRows)

local getStore -- fn() -> the saved list of rows, nil until the saved settings are ready

--- Set where the rows are saved
---@param get fun(): table|nil
function MailTargets.UseStore(get)
  getStore = get
end

--- Get every row in order: { name = "Bankalt", picks = { { role = job }, { group = "Sell`Mats" } } }
---@return table[]
function MailTargets.Rows()
  local rows = getStore and getStore()
  return type(rows) == "table" and rows or {}
end

--- Check whether a row has no character and no picks, like the empty line after the last filled one
---@param row table|nil
---@return boolean
function MailTargets.IsBlank(row)
  return type(row) ~= "table" or ((row.name or "") == "" and #(type(row.picks) == "table" and row.picks or {}) == 0)
end

--- Keep exactly one blank row, at the end. Call it after any change to a row
---@return table[]
function MailTargets.Normalize()
  local rows = MailTargets.Rows()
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
function MailTargets.GroupKey(path)
  return Core.Order.PlainPath(path):lower()
end

--- Get which of the Suggest's groups a group is (its job), or nil for any other group
local function SuggestRoleOf(path)
  if type(path) ~= "string" then
    return nil
  end
  local role = Core.FileSystem.FolderAttr(path, Core.FileSystem.ROLE_ATTR)
  return role ~= nil and suggestRoles[role] and role or nil
end

-- The pick for ticking a group: { role = job } for one of the Suggest's groups, else { group = path }
---@param path string
---@return table
function MailTargets.PickOfGroup(path)
  -- By job and not by path: a renamed or moved Suggest group stays picked, and it works before those groups are built
  local role = SuggestRoleOf(path)
  if role then
    return { role = role }
  end
  return { group = path }
end

--- Get the Suggest group's job a pick stands for, or nil for a group of the player's. An old pick by path counts too
---@param pick table
---@return string|nil
function MailTargets.PickRole(pick)
  if type(pick) ~= "table" then
    return nil
  end

  if pick.role ~= nil and suggestRoles[pick.role] then
    return pick.role
  end

  return SuggestRoleOf(pick.group)
end

--- Get what doing a pick's Suggest group is (Core.Flags.MOVE), or nil for Suggest itself or the player's own group
---@param pick table
---@return string|nil
function MailTargets.PickMove(pick)
  return Core.Flags.Move(MailTargets.PickRole(pick))
end

--- Get the text that says whether two picks are the same one
---@param pick table
---@return string
function MailTargets.PickId(pick)
  local role = MailTargets.PickRole(pick)
  if role then
    return "role:" .. role
  end
  return "group:" .. MailTargets.GroupKey(tostring(type(pick) == "table" and pick.group or ""))
end

--- Get how specific a pick is: a group counts its levels, and a Suggest group is under every group of the player's
---@param pick table { group = path } or { role = job }
---@return integer
function MailTargets.Specificity(pick)
  local role = MailTargets.PickRole(pick)
  if role then
    return role == SUGGEST and SUGGEST_RANK or PART_RANK
  end

  if type(pick) == "table" and type(pick.group) == "string" then
    return math.max(#TSM.GroupLevels(pick.group), 1)
  end

  -- A pick nobody can read never beats one that can be
  return SUGGEST_RANK - 1
end

--- Get a pick's name for people: the last level of a group's path ("Potions"), or what the Suggest group is called
---@param pick table
---@return string
function MailTargets.PickLabel(pick)
  if type(pick) ~= "table" then
    return ""
  end

  local path = pick.group
  if pick.role then
    path = Core.DNSGroup.PathOf(pick.role)
  end

  if not path then
    return pick.role and (Core.DNSGroup.DefaultName(pick.role) or Core.Flags.Label(pick.role) or tostring(pick.role))
      or ""
  end

  local levels = TSM.PlainLevels(path)
  return levels[#levels] or tostring(path)
end

--- Get a row's tab text, the character's name
---@param row table
---@return string
function MailTargets.TabLabel(row)
  return row and row.name or ""
end

--- Check whether a pick claims an item. record = Core.FileSystem.Stat's
local function PickMatches(pick, record)
  local role = MailTargets.PickRole(pick)
  if role then
    -- A kept item is in no Suggest box, but its flags can still say AH
    if record.suggest.isKept then
      return false
    end

    for _, flag in ipairs(suggestRoles[role]) do
      if record.suggest.says[flag] == true then
        return true
      end
    end

    return false
  end

  return type(pick.group) == "string"
    and record.folder ~= nil
    and Core.FileSystem.IsUnder(MailTargets.GroupKey(record.folder), MailTargets.GroupKey(pick.group))
end

--- Find the row an item goes to and the pick that claimed it, from its record (Core.FileSystem.Stat)
---@param record table the item's record, from Core.FileSystem.Stat
---@return integer|nil index, table|nil pick
function MailTargets.ForRecord(record)
  if record.isBound then
    return nil
  end

  local bestIndex, bestPick, bestRank
  for index, row in ipairs(MailTargets.Rows()) do
    for _, pick in ipairs(row.picks or {}) do
      if PickMatches(pick, record) then
        local rank = MailTargets.Specificity(pick)
        if not bestRank or rank > bestRank then
          bestIndex, bestPick, bestRank = index, pick, rank
        end
      end
    end
  end

  return bestIndex, bestPick
end

--- Find the row an item goes to, the pick that claimed it and the item's record. facts = as for Core.FileSystem.Stat
---@param itemString string
---@param facts table|nil
---@return integer|nil index, table|nil pick, table|nil record
function MailTargets.For(itemString, facts)
  local record = Core.FileSystem.Stat(itemString, facts)
  local index, pick = MailTargets.ForRecord(record)
  if not index then
    return nil
  end

  return index, pick, record
end
