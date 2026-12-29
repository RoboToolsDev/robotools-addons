-- RoboToolsCore, back end: mail targets. A mail target is a row: a character and a list of picks, each pick a group
-- or subgroup. This file answers "which row does this item go to" in one place, so every window that asks gets the
-- same answer (RT Mail's scan is the one asker today). The rows are saved where the Suite or a module says
-- (MailTargets.UseStore); nothing in here reads a module.
--
-- A pick is { group = path }, or { role = job } for one of the Suggest's groups: Suggest itself, or one of its parts,
-- whose job is a flag row's key (Core.Flags; the three with a blank group in the shape, Core.DNSGroup, and any row
-- added later). No item sits in those in TSM (RT Bags fills their boxes from the Suggest), so their pick is saved by
-- the group's job, not its name: a rename or a drag keeps it, and it works before RoboTools' groups are built.
--
-- The rules, in order (the picks alone decide; nothing the Suggest says holds a picked item back):
--   1. Blizzard first. An item the game says can't be mailed or moved (it's bound) is never a target.
--   2. A group pick takes every item in that group, whatever its Suggest says (Vendor, Do Not Sell, equipment, a
--      quest item, a key). A Suggest group's pick takes what the Suggest puts in that box: an item that isn't kept and
--      whose flags say that row's flag (Suggest itself: any flag row's).
--   3. A row with no picks asks nothing. (One with picks but no character yet still claims its items, so no lower
--      row gets them; it has no tab at the mailbox until a character is set.)
--   4. One item, one target: of every row's picks that match the item, the most specific wins (a subgroup beats a
--      group, any group of the player's beats a Suggest group, Suggest > AH beats Suggest); equally specific picks go
--      to the row higher in the list.
-- Nothing prints.

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

local MailTargets = {}
Core.MailTargets = MailTargets

local SUGGEST = "suggest" -- (the Suggest group's own job: its pick takes every flag row's items)
-- How specific a Suggest pick is: under any group of the player's (1 and up), Suggest's parts above Suggest itself
local SUGGEST_RANK, PART_RANK = -1, 0

-- The Suggest's groups a pick can name by job, and the flags each one takes: Suggest every row's, each part its own.
-- Worked out again when the rows change (Core.Flags.OnChanged), so a bag scan reads it without copying a list.
local suggestRoles = {}
local function ReadRows()
  suggestRoles = { [SUGGEST] = Core.Flags.Keys() }
  for _, key in ipairs(suggestRoles[SUGGEST]) do suggestRoles[key] = { key } end
end

ReadRows()
Core.Flags.OnChanged(ReadRows)

local getStore -- fn() -> the saved list of rows, or nil until the saved settings are ready

-- The saved settings say where the rows live (called once, when they're ready)
---@param get fun(): table|nil
function MailTargets.UseStore(get)
  getStore = get
end

-- Every row, in order ({} before the saved settings are ready). A row is { name = "Bankalt", picks = { { role = job },
-- { group = "Sell`Mats" } } }.
---@return table[]
function MailTargets.Rows()
  local rows = getStore and getStore()
  return type(rows) == "table" and rows or {}
end

-- A row with no character and nothing picked (the empty line that follows the last filled one)
---@param row table|nil
---@return boolean
function MailTargets.IsBlank(row)
  return type(row) ~= "table" or ((row.name or "") == "" and #(type(row.picks) == "table" and row.picks or {}) == 0)
end

-- Keeps exactly one blank row at the end and none anywhere else: call after any change to a row. Returns the rows.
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

-- A group as picks are matched: its path without the numbers, any case, so a group TSM numbered or renumbered after
-- it was picked ("010 - Mats") is still the group picked ("Mats"). Every compare of a pick with a group uses it.
---@param path string
---@return string
function MailTargets.GroupKey(path)
  return Core.Order.PlainPath(path):lower()
end

--- The Suggest group's job a group has (Suggest's, or a part's flag key), or nil for any other group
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
  local role = SuggestRoleOf(path)
  if role then
    return { role = role }
  end
  return { group = path }
end

-- The Suggest group's job a pick stands for, or nil for a pick of the player's own group (a group pick on a Suggest
-- group, saved before those picked by job, counts as its job)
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

-- What doing a pick's Suggest group is (Core.Flags.MOVE: a part's flag row says), or nil for Suggest itself or a
-- group of the player's
---@param pick table
---@return string|nil
function MailTargets.PickMove(pick)
  return Core.Flags.Move(MailTargets.PickRole(pick))
end

-- What makes two picks the same pick: "role:" and its job, or "group:" and the group's GroupKey (numbers aside). The
-- one line per group check and the picks list compare with it.
---@param pick table
---@return string
function MailTargets.PickId(pick)
  local role = MailTargets.PickRole(pick)
  if role then
    return "role:" .. role
  end
  return "group:" .. MailTargets.GroupKey(tostring(type(pick) == "table" and pick.group or ""))
end

-- How specific a pick is: a group counts its levels (a subgroup beats its group); a Suggest group sits under every
-- group of the player's (SUGGEST_RANK)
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

  return SUGGEST_RANK - 1 -- (a pick of nothing readable: never beats one that is)
end

-- A pick's name for people: the furthest-down level of a group ("Potions" for Sell > Potions); a Suggest group's as
-- TSM has it now, or the name it's built with before it is ("AH"), or its flag row's label (a row with no group)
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

-- A row's tab: the character's name only ("Bankalt"; its picks are the tab's hover)
---@param row table
---@return string
function MailTargets.TabLabel(row)
  return row and row.name or ""
end

--- Whether one pick claims an item, from the item's record (Core.FileSystem.Stat)
local function PickMatches(pick, record)
  local role = MailTargets.PickRole(pick)
  if role then
    -- (a kept item says Keep, so it's in no Suggest box, though its raw flags still say AH or the like: rule 2)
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

-- The row an item goes to, for a caller that has the item's record already (Core.FileSystem.Stat): its index and the
-- pick that claimed it, or nil when it goes to no one (bound, or nothing claims it). A bag scan reads the record once
-- and asks with it, so the item's Suggest is worked out once.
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

-- The row an item goes to: its index, the pick that claimed it, and the item's record; or nil when it goes to no
-- one. facts = what only the bag slot knows, as for Core.FileSystem.Stat ({ isBound, inSet, isQuest, isKey, itemID }).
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
