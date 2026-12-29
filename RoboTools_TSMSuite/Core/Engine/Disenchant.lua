-- RoboToolsCore, back end: Core.Disenchant, what a weapon or a piece of armor can disenchant into. The game has no call
-- for it, so the table below is RoboTools' own, put together from the public guides and checked by hand (see CHECKED).
-- Where the guides disagree the row says "about" and holds the widest range any of them gives, and an item level none
-- of them covers has no row at all: "not known" is an answer here, never a guess. The total is the price provider's
-- own number (TSM's destroy value), so it is the same total TSM shows. Nothing here draws, prints or writes.

local _, ns = ...
local Core = ns.Core
local Item, Prices, TSM = Core.Item, Core.Prices, Core.TSM
local CLASS = Item.CLASS

local Disenchant = {}
Core.Disenchant = Disenchant

-- When the table was last checked and the game build it was checked for: look again after a game patch
Disenchant.CHECKED = { build = "1.60.1", date = "2026-12-21" }

local TOTAL_SOURCE = "destroy" -- TSM's price source for what an item breaks down into
local GREEN, BLUE, EPIC = 2, 3, 4 -- the item qualities that can be disenchanted
local NEVER_SLOTS = { INVTYPE_BODY = true, INVTYPE_TABARD = true } -- a shirt and a tabard never can

-- The materials, by the game's item ID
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
---@field price number|nil one of the material, in copper, by the price the total is made of (Disenchant.For only; nil:
---  no price, or the row names two)
---@field worth number|nil what the row adds to an average disenchant: its chance (half of it for an "under" row), the
---  middle of its range, its price

-- Uncommon (green): one band of item levels a row, with the dust, the essence and the shard it can give and how many
-- of the first two (always one shard). `odds` = which row of GREEN_ODDS it goes by.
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

-- The chances of a green item's dust, essence and shard. Armor gives mostly dust, a weapon mostly essence.
local GREEN_ODDS = {
  noShard = { armor = { dust = 80, essence = 20 }, weapon = { dust = 20, essence = 80 } },
  usual = { armor = { dust = 75, essence = 20, shard = 5 }, weapon = { dust = 20, essence = 75, shard = 5 } },
  moreShards = { armor = { dust = 75, essence = 15, shard = 10 }, weapon = { dust = 15, essence = 75, shard = 10 } },
  -- (a weapon from item level 51: the guides give 20 or 22% dust and 3 or 5% shards)
  high = {
    armor = { dust = 75, essence = 20, shard = 5 },
    weapon = { dust = 20, essence = 75, shard = 4, isAbout = true },
  },
}

-- Rare (blue) and epic, weapons and armor alike: each band's rows as they are
local RARE_BANDS = {
  -- (nothing under 21: only one guide names anything there)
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
  -- (the guides disagree on which Brilliant Shard)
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

--- The band an item level falls in, or nil
local function BandFor(bands, itemLevel)
  for _, band in ipairs(bands) do
    if itemLevel >= band.from and itemLevel <= band.to then
      return band
    end
  end

  return nil
end

--- One row of a green item: a drop ({ item ID, least, most }) with its chance
local function GreenMat(drop, odds, name)
  return {
    itemID = drop[1],
    chance = odds[name],
    least = drop[2],
    most = drop[3],
    isAbout = (drop.isAbout or odds.isAbout) and true or nil,
  }
end

-- What an item of this quality, class and item level can disenchant into, the likeliest first, or nil when no guide
-- covers it
---@param quality number the game's item quality (2 uncommon, 3 rare, 4 epic)
---@param classID number Item.CLASS.weapon or Item.CLASS.armor
---@param itemLevel number
---@return RoboTools.DisenchantMat[]|nil
function Disenchant.Mats(quality, classID, itemLevel)
  if quality ~= GREEN then
    local band = BandFor(quality == BLUE and RARE_BANDS or quality == EPIC and EPIC_BANDS or {}, itemLevel)
    if not band then
      return nil
    end

    local mats = {}
    for index, mat in ipairs(band) do mats[index] = mat end
    return mats
  end

  local band = BandFor(GREEN_BANDS, itemLevel)
  if not band then
    return nil
  end

  local odds = GREEN_ODDS[band.odds][classID == CLASS.weapon and "weapon" or "armor"]
  local mats = { GreenMat(band.dust, odds, "dust"), GreenMat(band.essence, odds, "essence") }
  if band.shard then
    mats[#mats + 1] = GreenMat({ band.shard, 1, 1 }, odds, "shard")
  end

  table.sort(mats, function(a, b) return a.chance > b.chance end)
  return mats
end

-- An "under 1%" row counts as half of that, which is where the sources put it (disenchant.md)
local UNDER_SHARE = 0.5

-- A row with its price and what it adds on average. The total stays the provider's, so the rows can miss it by a
-- little: the table holds a range, not a measured average.
local function PricedMat(mat, method)
  local priced = Core.Copy(mat)
  priced.price = not mat.orItemID and Prices.Provided(method, Item.Key(mat.itemID)) or nil
  if priced.price then
    local chance = mat.isUnder and mat.chance * UNDER_SHARE or mat.chance
    priced.worth = priced.price * chance / 100 * (mat.least + mat.most) / 2
  end

  return priced
end

-- Whether every material has a price. TSM values an item only when they all do, so all priced and still no value from
-- TSM means it knows the item can't be disenchanted (the game has no call that says so).
local function AreAllPriced(mats, method)
  local function IsPriced(itemID)
    local price = Prices.Provided(method, Item.Key(itemID))
    return price ~= nil and price > 0
  end

  for _, mat in ipairs(mats) do
    if not IsPriced(mat.itemID) or mat.orItemID and not IsPriced(mat.orItemID) then
      return false
    end
  end

  return true
end

-- What disenchanting an item is worth and gives: { total = copper, or nil when a material has no price, mats = its
-- rows, or nil when they aren't known }, or nil when it can't be disenchanted, there is nothing to say, or the game
-- hasn't loaded it yet. TSM's destroy value also counts milling, prospecting and the rest, so only a weapon or armor of
-- the three qualities is asked about.
---@param itemString string|nil
---@return { total: number|nil, mats: RoboTools.DisenchantMat[]|nil }|nil
function Disenchant.For(itemString)
  local info = type(itemString) == "string" and Item.Info(itemString)
  if not info or not info.quality or not info.itemLevel then
    return nil
  end

  if info.classID ~= CLASS.weapon and info.classID ~= CLASS.armor then
    return nil
  end

  if info.quality < GREEN or info.quality > EPIC or NEVER_SLOTS[info.equipLoc] then
    return nil
  end

  local total = Prices.Provided(TOTAL_SOURCE, itemString)
  local mats, method = Disenchant.Mats(info.quality, info.classID, info.itemLevel), TSM.DestroyPriceMethod()
  if not total or total <= 0 then
    if not mats or AreAllPriced(mats, method) then
      return nil
    end

    total = nil
  end

  for index, mat in ipairs(mats or {}) do
    mats[index] = PricedMat(mat, method)
  end

  return { total = total, mats = mats }
end
