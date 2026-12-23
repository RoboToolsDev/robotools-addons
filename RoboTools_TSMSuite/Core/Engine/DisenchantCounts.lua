-- RoboToolsCore, back end: Core.DisenchantCounts, what the player's own disenchants gave, counted on this PC only. One
-- is counted only when it is sure which item it was; in doubt nothing is. Core.Disenchant puts the counts beside its
-- table's rows, and nobody else reads them. The Suite says where they are saved. Nothing here draws, prints or writes
-- to TSM.

local _, ns = ...
local Core = ns.Core

local DisenchantCounts = {}
Core.DisenchantCounts = DisenchantCounts

local getStore -- fn() -> the saved table, or nil before login

-- The Suite offers where the counts are saved (called once when the Suite loads)
---@param get fun(): table|nil
function DisenchantCounts.UseStore(get)
  getStore = get
end

-- The loot window's slots: { { link = the item's link or nil, sources = { GUID, how many, GUID, ... } }, ... }
local function LootSlots()
  local slots = {}
  for slot = 1, GetNumLootItems() do
    slots[slot] = { link = GetLootSlotLink(slot), sources = { GetLootSourceInfo(slot) } }
  end
  return slots
end

-- How many items were disenchanted between two item levels (both included), and how many of those gave each mat
---@param quality number the game's item quality (2 uncommon, 3 rare, 4 epic)
---@param classID number Item.CLASS.weapon or Item.CLASS.armor (a rare or an epic counts both together)
---@param fromLevel number
---@param toLevel number
---@return number total
---@return table<number, number> times by the mat's item ID
function DisenchantCounts.Between(quality, classID, fromLevel, toLevel)
  return 0, {}
end

-- (the counting goes here)
Core.RegisterEvent(DisenchantCounts, "LOOT_READY", function() LootSlots() end, "counting what you disenchanted")
