-- RoboToolsCore, back end: mail targets. A mail target is a row: a character and a list of picks,
-- each pick an RT flag (Auction, Disenchant, Vendor) or a group or subgroup. This file answers "which row does this
-- item go to" in one place, so every window that asks gets the same answer (RT Mail's scan is the one asker today).
-- The rows are saved where the Suite or a module says (MailTargets.UseStore); nothing in here reads a module.
--
-- The rules, in order (the picks alone decide; nothing the Suggest says holds a picked item back):
--   1. Blizzard first. An item the game says can't be mailed or moved (it's bound) is never a target.
--   2. A group pick takes every item in that group, whatever its Suggest says (Vendor, Do Not Sell, equipment, a
--      quest item, a key). An RT flag pick takes what the Suggest puts in that flag's box, so it never takes a kept
--      item: a kept item's Suggest is Keep.
--   3. A row with no picks asks nothing. (One with picks but no character yet still claims its items, so no lower
--      row gets them; it has no tab at the mailbox until a character is set.)
--   4. One item, one target: of every row's picks that match the item, the most specific wins (a subgroup beats a
--      group, a group beats a flag); equally specific picks go to the row higher in the list.
-- Nothing prints.

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

local MailTargets = {}
Core.MailTargets = MailTargets

-- The RT flags a pick can name, in the order the picks list shows them, and their short names on a tab
MailTargets.FLAGS = { "ah", "de", "vendor" }
MailTargets.FLAG_LABELS = { ah = "Auction", de = "Disenchant", vendor = "Vendor" }

local getStore -- fn() -> the saved list of rows, or nil until the saved settings are ready

-- The saved settings say where the rows live (called once, when they're ready)
---@param get fun(): table|nil
function MailTargets.UseStore(get)
  getStore = get
end

-- Every row, in order ({} before the saved settings are ready). A row is { name = "Bankalt", picks = { { flag = "ah" },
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
  return type(row) ~= "table" or ((row.name or "") == "" and #(row.picks or {}) == 0)
end

-- Keeps exactly one blank row at the end and none anywhere else: call after any change to a row. Returns the rows.
---@return table[]
function MailTargets.Normalize()
  local rows = MailTargets.Rows()
  if not (getStore and getStore()) then return rows end
  for index = #rows, 1, -1 do
    if MailTargets.IsBlank(rows[index]) then table.remove(rows, index) end
  end
  rows[#rows + 1] = { name = "", picks = {} }
  return rows
end

-- How specific a pick is: a group counts its levels (a subgroup beats its group), a flag is the least specific
---@param pick table { flag = key } or { group = path }
---@return integer
function MailTargets.Specificity(pick)
  if type(pick) == "table" and type(pick.group) == "string" then
    return math.max(#TSM.GroupLevels(pick.group), 1)
  end
  return 0
end

-- A pick's name for people: a flag's short name, or the furthest-down level of a group ("Potions" for Sell > Potions)
---@param pick table
---@return string
function MailTargets.PickLabel(pick)
  if type(pick) ~= "table" then return "" end
  if pick.flag then return MailTargets.FLAG_LABELS[pick.flag] or tostring(pick.flag) end
  local levels = TSM.PlainLevels(pick.group)
  return levels[#levels] or tostring(pick.group or "")
end

-- A row's tab: the character and its first pick ("Bankalt: Potions"); just the name with nothing picked
---@param row table
---@return string
function MailTargets.TabLabel(row)
  local first = row and row.picks and row.picks[1]
  local name = row and row.name or ""
  if not first then return name end
  return name .. ": " .. MailTargets.PickLabel(first)
end

-- A group as picks are matched: its path without the numbers, any case, so a group TSM numbered or renumbered after
-- it was picked ("010 - Mats") is still the group picked ("Mats"). Every compare of a pick with a group uses it.
---@param path string
---@return string
function MailTargets.GroupKey(path)
  return Core.Order.PlainPath(path):lower()
end

-- Whether one pick claims an item, from the item's record (Core.FileSystem.Stat)
local function PickMatches(pick, record)
  if type(pick.group) == "string" then
    return record.folder ~= nil
      and Core.FileSystem.IsUnder(MailTargets.GroupKey(record.folder), MailTargets.GroupKey(pick.group))
  end
  -- (a kept item says Keep, so it's in no flag's box, though its raw flags still say AH or the like: rule 2)
  return pick.flag ~= nil and not record.suggest.isKept and record.suggest.says[pick.flag] == true
end

-- The row an item goes to, for a caller that has the item's record already (Core.FileSystem.Stat): its index and the
-- pick that claimed it, or nil when it goes to no one (bound, or nothing claims it). A bag scan reads the record once
-- and asks with it, so the item's Suggest is worked out once.
---@param record table the item's record, from Core.FileSystem.Stat
---@return integer|nil index, table|nil pick
function MailTargets.ForRecord(record)
  if record.isBound then return nil end
  local bestIndex, bestPick, bestRank
  for index, row in ipairs(MailTargets.Rows()) do
    for _, pick in ipairs(row.picks or {}) do
      if PickMatches(pick, record) then
        local rank = MailTargets.Specificity(pick)
        if not bestRank or rank > bestRank then bestIndex, bestPick, bestRank = index, pick, rank end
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
  if not index then return nil end
  return index, pick, record
end
