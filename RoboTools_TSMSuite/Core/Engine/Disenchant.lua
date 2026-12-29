--[[
  What a weapon or a piece of armor can disenchant into. The game can't say, so the table is ours, from the public
  guides and checked by hand. Where they disagree a row says "about" and has the widest range, and an item level none of
  them covers has no row: "not known" is an answer, never a guess. The total is TSM's own destroy value.
]]

local _, ns = ...
local Core = ns.Core
local Item, Prices, TSM = Core.Item, Core.Prices, Core.TSM
local CLASS = Item.CLASS

local Disenchant = {}
Core.Disenchant = Disenchant

-- When the table was last checked, and for which game build. Look again after a game patch
Disenchant.CHECKED = { build = "1.60.1", date = "2026-12-21" }

local TOTAL_SOURCE = "destroy" -- TSM's price source for what an item breaks down into
local GREEN, BLUE, EPIC = 2, 3, 4 -- the item qualities that can be disenchanted
local NEVER_SLOTS = { INVTYPE_BODY = true, INVTYPE_TABARD = true } -- a shirt and a tabard never can

-- The materials' item IDs
local DUST = { strange = 10940, soul = 11083, vision = 11137, dream = 11176, illusion = 16204 }
local ESSENCE = {
  lesserMagic = 10938,
  greaterMagic = 10939,
  lesserAstral = 10998,
  greaterAstral = 11082,
  lesserMystic = 11134,
  greaterMystic = 11135,
  lesserNether = 11174,
  greaterNether = 11175,
  lesserEternal = 16202,
  greaterEternal = 16203,
}
local SHARD = {
  smallGlimmering = 10978,
  largeGlimmering = 11084,
  smallGlowing = 11138,
  largeGlowing = 11139,
  smallRadiant = 11177,
  largeRadiant = 11178,
  smallBrilliant = 14343,
  largeBrilliant = 14344,
}
local NEXUS_CRYSTAL = 20725

---@class RoboTools.DisenchantMat
---@field itemID number
---@field orItemID number|nil the other material some guides name for the same drop
---@field chance number in percent
---@field least number how many drop, at least
---@field most number
---@field isAbout boolean|nil the guides disagree on this row
---@field isUnder boolean|nil the chance is "under" this, never exactly it
---@field price number|nil one of the material, in copper, by the price the total is made of (only from
---  Disenchant.GetItemDisenchant; nil: no price, or the row names two)
---@field worth number|nil what the row adds to an average disenchant: its chance (half of it for an "under" row), the
---  middle of its range, its price

-- Green items by item level: dust and essence with how many, the shard (always one, none at 5-15), the GREEN_ODDS row
local GREEN_BANDS = {
  { from = 5, to = 15, dust = { DUST.strange, 1, 2 }, essence = { ESSENCE.lesserMagic, 1, 2 }, odds = "noShard" },
  {
    from = 16,
    to = 20,
    dust = { DUST.strange, 2, 3 },
    essence = { ESSENCE.greaterMagic, 1, 2 },
    shard = SHARD.smallGlimmering,
    odds = "usual",
  },
  {
    from = 21,
    to = 25,
    dust = { DUST.strange, 4, 6 },
    essence = { ESSENCE.lesserAstral, 1, 2 },
    shard = SHARD.smallGlimmering,
    odds = "moreShards",
  },
  {
    from = 26,
    to = 30,
    dust = { DUST.soul, 1, 2 },
    essence = { ESSENCE.greaterAstral, 1, 2 },
    shard = SHARD.largeGlimmering,
    odds = "usual",
  },
  {
    from = 31,
    to = 35,
    dust = { DUST.soul, 2, 5 },
    essence = { ESSENCE.lesserMystic, 1, 2 },
    shard = SHARD.smallGlowing,
    odds = "usual",
  },
  {
    from = 36,
    to = 40,
    dust = { DUST.vision, 1, 2 },
    essence = { ESSENCE.greaterMystic, 1, 2 },
    shard = SHARD.largeGlowing,
    odds = "usual",
  },
  {
    from = 41,
    to = 45,
    dust = { DUST.vision, 2, 5 },
    essence = { ESSENCE.lesserNether, 1, 2 },
    shard = SHARD.smallRadiant,
    odds = "usual",
  },
  {
    from = 46,
    to = 50,
    dust = { DUST.dream, 1, 2 },
    essence = { ESSENCE.greaterNether, 1, 2 },
    shard = SHARD.largeRadiant,
    odds = "usual",
  },
  {
    from = 51,
    to = 55,
    dust = { DUST.dream, 2, 5 },
    essence = { ESSENCE.lesserEternal, 1, 2 },
    shard = SHARD.smallBrilliant,
    odds = "high",
  },
  {
    from = 56,
    to = 60,
    dust = { DUST.illusion, 1, 2 },
    essence = { ESSENCE.greaterEternal, 1, 2 },
    shard = SHARD.largeBrilliant,
    odds = "high",
  },
  {
    from = 61,
    to = 65,
    dust = { DUST.illusion, 2, 5 },
    essence = { ESSENCE.greaterEternal, 1, 3, isAbout = true },
    shard = SHARD.largeBrilliant,
    odds = "high",
  },
}

-- The chances for a green item. Armor gives mostly dust, a weapon mostly essence
local GREEN_ODDS = {
  noShard = { armor = { dust = 80, essence = 20 }, weapon = { dust = 20, essence = 80 } },
  usual = { armor = { dust = 75, essence = 20, shard = 5 }, weapon = { dust = 20, essence = 75, shard = 5 } },
  moreShards = { armor = { dust = 75, essence = 15, shard = 10 }, weapon = { dust = 15, essence = 75, shard = 10 } },
  -- For a weapon from item level 51 the guides give 20 or 22% dust and 3 or 5% shards
  high = {
    armor = { dust = 75, essence = 20, shard = 5 },
    weapon = { dust = 20, essence = 75, shard = 4, isAbout = true },
  },
}

-- Rare (blue) and epic, weapons and armor alike
local RARE_BANDS = {
  -- Nothing under 21: only one guide names anything there
  { from = 21, to = 25, { itemID = SHARD.smallGlimmering, chance = 100, least = 1, most = 1 } },
  { from = 26, to = 30, { itemID = SHARD.largeGlimmering, chance = 100, least = 1, most = 1 } },
  { from = 31, to = 35, { itemID = SHARD.smallGlowing, chance = 100, least = 1, most = 1 } },
  { from = 36, to = 40, { itemID = SHARD.largeGlowing, chance = 100, least = 1, most = 1 } },
  { from = 41, to = 45, { itemID = SHARD.smallRadiant, chance = 100, least = 1, most = 1 } },
  { from = 46, to = 50, { itemID = SHARD.largeRadiant, chance = 100, least = 1, most = 1 } },
  { from = 51, to = 55, { itemID = SHARD.smallBrilliant, chance = 100, least = 1, most = 1 } },
  {
    from = 56,
    to = 65,
    { itemID = SHARD.largeBrilliant, chance = 99, least = 1, most = 1, isAbout = true },
    { itemID = NEXUS_CRYSTAL, chance = 1, least = 1, most = 1, isUnder = true },
  },
}
local EPIC_BANDS = {
  { from = 40, to = 45, { itemID = SHARD.smallRadiant, chance = 100, least = 2, most = 4 } },
  { from = 46, to = 50, { itemID = SHARD.largeRadiant, chance = 100, least = 2, most = 4 } },
  -- The guides disagree on which Brilliant Shard
  {
    from = 51,
    to = 55,
    {
      itemID = SHARD.smallBrilliant,
      orItemID = SHARD.largeBrilliant,
      chance = 100,
      least = 2,
      most = 4,
      isAbout = true,
    },
  },
  { from = 56, to = 60, { itemID = NEXUS_CRYSTAL, chance = 100, least = 1, most = 1 } },
  { from = 61, to = 88, { itemID = NEXUS_CRYSTAL, chance = 100, least = 1, most = 2 } },
}

--- Get the band an item level falls in
local function GetBand(bands, itemLevel)
  for _, band in ipairs(bands) do
    if itemLevel >= band.from and itemLevel <= band.to then
      return band
    end
  end

  return nil
end

--- Make one row of a green item from a drop, { item ID, least, most }, and its chance
local function BuildGreenMat(drop, odds, name)
  return {
    itemID = drop[1],
    chance = odds[name],
    least = drop[2],
    most = drop[3],
    isAbout = (drop.isAbout or odds.isAbout) and true or nil,
  }
end

--- List what an item of this quality, class and level can give, the likeliest first, or nil when no guide covers it
---@param quality number the game's item quality (2 uncommon, 3 rare, 4 epic)
---@param classID number Item.CLASS.weapon or Item.CLASS.armor
---@param itemLevel number
---@return RoboTools.DisenchantMat[]|nil
function Disenchant.GetMats(quality, classID, itemLevel)
  if quality ~= GREEN then
    local band = GetBand(quality == BLUE and RARE_BANDS or quality == EPIC and EPIC_BANDS or {}, itemLevel)
    if not band then
      return nil
    end

    local mats = {}
    for index, mat in ipairs(band) do mats[index] = mat end
    return mats
  end

  local band = GetBand(GREEN_BANDS, itemLevel)
  if not band then
    return nil
  end

  local odds = GREEN_ODDS[band.odds][classID == CLASS.weapon and "weapon" or "armor"]
  local mats = { BuildGreenMat(band.dust, odds, "dust"), BuildGreenMat(band.essence, odds, "essence") }
  if band.shard then
    mats[#mats + 1] = BuildGreenMat({ band.shard, 1, 1 }, odds, "shard")
  end

  table.sort(mats, function(a, b) return a.chance > b.chance end)
  return mats
end

-- An "under 1%" row counts as half of that, which is where the sources put it
local UNDER_SHARE = 0.5

--- Copy a row with its price and what it adds on average. The rows can miss TSM's total by a little: they hold ranges
local function BuildPricedMat(mat, method)
  local pricedMat = Core.Copy(mat)
  pricedMat.price = not mat.orItemID and Prices.GetProvidedValue(method, Item.GetKey(mat.itemID)) or nil
  if pricedMat.price then
    local chance = mat.isUnder and mat.chance * UNDER_SHARE or mat.chance
    pricedMat.worth = pricedMat.price * chance / 100 * (mat.least + mat.most) / 2
  end

  return pricedMat
end

--- Check whether every material has a price. If so and TSM still has no value, the item can't be disenchanted
local function AreAllPriced(mats, method)
  local function IsPriced(itemID)
    local price = Prices.GetProvidedValue(method, Item.GetKey(itemID))
    return price ~= nil and price > 0
  end

  for _, mat in ipairs(mats) do
    if not IsPriced(mat.itemID) or mat.orItemID and not IsPriced(mat.orItemID) then
      return false
    end
  end

  return true
end

--[[
  Get what disenchanting an item is worth and gives, or nil when it can't be, nothing is known, or it isn't loaded yet
  total: copper, nil when a material has no price. mats: nil when they aren't known
]]
---@param itemString string|nil
---@return { total: number|nil, mats: RoboTools.DisenchantMat[]|nil }|nil
function Disenchant.GetItemDisenchant(itemString)
  local info = type(itemString) == "string" and Item.GetInfo(itemString)
  if not info or not info.quality or not info.itemLevel then
    return nil
  end

  if info.classID ~= CLASS.weapon and info.classID ~= CLASS.armor then
    return nil
  end

  if info.quality < GREEN or info.quality > EPIC or NEVER_SLOTS[info.equipLoc] then
    return nil
  end

  -- TSM's destroy value also counts milling, prospecting and the rest, so only gear gets this far
  local total = Prices.GetProvidedValue(TOTAL_SOURCE, itemString)
  local mats, method = Disenchant.GetMats(info.quality, info.classID, info.itemLevel), TSM.GetDestroyPriceMethod()
  if not total or total <= 0 then
    if not mats or AreAllPriced(mats, method) then
      return nil
    end

    total = nil
  end

  for index, mat in ipairs(mats or {}) do
    mats[index] = BuildPricedMat(mat, method)
  end

  return { total = total, mats = mats }
end
