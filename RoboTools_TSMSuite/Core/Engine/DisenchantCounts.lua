-- RoboToolsCore, back end: Core.DisenchantCounts, what the player's own disenchants gave, counted on this PC only. One
-- is counted only when it is sure which item it was; in doubt nothing is. Core.Disenchant puts the counts beside its
-- table's rows, and nobody else reads them. The Suite says where they are saved. Nothing here draws, prints or writes
-- to TSM.

local _, ns = ...
local Core = ns.Core
local Item = Core.Item
local MATCH_SECONDS = 5 -- how far apart a disenchant's cast and its loot can come, in either order
local SOURCE_FIELDS = 2 -- each source gives its GUID and amount
local GREEN, BLUE, EPIC = 2, 3, 4 -- the item qualities that can be disenchanted
local KIND = { [Item.CLASS.weapon] = "weapon", [Item.CLASS.armor] = "armor" }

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
  local count = Core.Readable(GetNumLootItems())
  for slot = 1, count or 0 do
    slots[slot] = { link = GetLootSlotLink(slot), sources = { GetLootSourceInfo(slot) } }
  end
  return slots
end

-- What the loot window says one disenchant gave: { quality, kind, level, mats = { [item ID] = true } }, or nil unless
-- every slot is an item out of the same weapon or armor. A window is read once: opened again after a slot was taken,
-- partial loot would look complete.
local seen = {} -- { [GUID] = true } for every item read this session, the ones we can't use too
local function ReadLoot()
  local slots = LootSlots()
  local guid, mats = nil, {}
  local valid = #slots > 0
  for _, slot in ipairs(slots) do
    local mat = Item.LinkItemID(Core.Readable(slot.link))
    if #slot.sources ~= SOURCE_FIELDS or not mat or mat <= 0 then valid = false end
    for index = 1, #slot.sources, SOURCE_FIELDS do
      local source = Core.Readable(slot.sources[index])
      if type(source) ~= "string" or not source:match("^Item%-.+") then
        valid = false
      elseif source ~= guid then
        if guid or seen[source] then valid = false end
        seen[source] = true
        guid = source
      end
    end
    if mat then mats[mat] = true end
  end
  if not valid or not guid then return nil end

  local itemID = Item.LinkItemID(Core.Readable(C_Item.GetItemLinkByGUID(guid)))
  local info = itemID and Item.Info(itemID)
  if not info then return nil end
  local quality = Core.Readable(info.quality)
  local kind = KIND[Core.Readable(info.classID)]
  local level = Core.Readable(info.itemLevel)
  if quality ~= GREEN and quality ~= BLUE and quality ~= EPIC then return nil end
  if not kind or type(level) ~= "number" or level <= 0 then return nil end
  return { quality = quality, kind = kind, level = level, mats = mats }
end

-- Adds one disenchant to the saved counts, under the game build it was done on
local function Count(store, loot)
  local version, build = GetBuildInfo()
  version, build = Core.Readable(version), Core.Readable(build)
  if not version or not build then return end
  local key = version .. "." .. build
  store[key] = store[key] or {}
  local byQuality = store[key]
  byQuality[loot.quality] = byQuality[loot.quality] or {}
  local byKind = byQuality[loot.quality]
  byKind[loot.kind] = byKind[loot.kind] or {}
  local levels = byKind[loot.kind]
  local counts = levels[loot.level] or { total = 0, mats = {} }
  levels[loot.level] = counts
  counts.total = counts.total + 1
  for mat in pairs(loot.mats) do counts.mats[mat] = (counts.mats[mat] or 0) + 1 end
end

-- How many items were disenchanted between two item levels (both included), and how many of those gave each mat
---@param quality number the game's item quality (2 uncommon, 3 rare, 4 epic)
---@param classID number Item.CLASS.weapon or Item.CLASS.armor (a rare or an epic counts both together)
---@param fromLevel number
---@param toLevel number
---@return number total
---@return table<number, number> times by the mat's item ID
function DisenchantCounts.Between(quality, classID, fromLevel, toLevel)
  local total, times = 0, {}
  local store = getStore and getStore()
  if not store then return total, times end
  for _, byQuality in pairs(store) do
    for kind, levels in pairs(byQuality[quality] or {}) do
      if quality ~= GREEN or kind == KIND[classID] then
        for level = fromLevel, toLevel do
          local counts = levels[level]
          if counts then
            total = total + counts.total
            for mat, hits in pairs(counts.mats) do times[mat] = (times[mat] or 0) + hits end
          end
        end
      end
    end
  end
  return total, times
end

-- Brings a cast and its loot together, whichever comes first, and counts them. loot = what was just read, or nil for a
-- cast. Unused casts wait, and only the latest loot does, all for this session alone.
local casts, waiting = {}, nil
local function Match(store, loot)
  local now = Core.Readable(Core.Now())
  if not now then return end
  while casts[1] and now - casts[1] > MATCH_SECONDS do table.remove(casts, 1) end
  if waiting and now - waiting.at > MATCH_SECONDS then waiting = nil end
  if loot then
    loot.at = now
    waiting = loot
  else
    casts[#casts + 1] = now
  end
  if waiting and casts[1] then
    table.remove(casts, 1)
    Count(store, waiting)
    waiting = nil
  end
end

Core.RegisterEvent(DisenchantCounts, "UNIT_SPELLCAST_SUCCEEDED", function(_, unit, castGUID, spellID)
  if Core.Readable(unit) ~= "player" or Core.Readable(spellID) ~= Item.DISENCHANT_SPELL then return end
  local store = getStore and getStore()
  if store then Match(store) end
end, "noting a disenchant")

Core.RegisterEvent(DisenchantCounts, "LOOT_READY", function()
  local store = getStore and getStore()
  if not store then return end
  local loot = ReadLoot()
  if loot then Match(store, loot) end
end, "counting what you disenchanted")
