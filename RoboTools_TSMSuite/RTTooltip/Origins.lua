--[[
  RT Tooltip: where a source comes from, for the options page: who (the Data Source column, and "From: <who>" in its
  hover), and a line of 5 to 10 words.
  Looked up by the source's lowercase key, never by TSM's label, since TSM translates its labels. No frames here.
]]

local _, ns = ...
local Core = ns.Core
local M = ns.RTTooltip
local Flags = Core.Flags
local NET_SOURCES = Core.Config.NET_SOURCES

local FROM_RT = Core.Config.TITLE:match("^[^:]+") -- the Suite's own name, before the ": TSM ..."
local FROM_TSM, FROM_GAME = "TradeSkillMaster", "Blizzard"

--[[
  [key] = { from, line }
  RoboTools' are the default logic's names, the settings an older setup left in TSM (uvar...), and the tooltip's own
  lines. The flags are added below, with each one's meaning from Core.Flags. An add-on's say which add-on, since TSM
  reads their prices for it.
]]
local SOURCE_ORIGINS = {
  [NET_SOURCES.ahNet] = { FROM_RT, "What you'd net selling it on the AH." },
  ["rt:heading"] = { FROM_RT, "The title over your lines." }, -- M.HEADING_SOURCE
  ahprofit = { FROM_RT, "Predicted sale price after the AH cut and deposits." },
  craftvalue = { FROM_RT, "The best of its AH, disenchant or vendor value." },
  crashing = { FROM_RT, "1 when the recent price fell well below market." },
  hardcrashing = { FROM_RT, "1 when the recent price fell far below market." },
  rising = { FROM_RT, "1 when the recent price climbed well above market." },
  hardrising = { FROM_RT, "1 when the recent price climbed far above market." },
  defloor = { FROM_RT, "Lowest destroy value TSM's Destroying window lists, if set there." },
  [NET_SOURCES.deNet] = { FROM_RT, "What you'd net from disenchanting it, after the AH cut." },
  depositloss = { FROM_RT, "The deposits you'd likely lose to expired auctions." },
  listweight = { FROM_RT, "How much current listings count in the predicted price." },
  matcostestimate = { FROM_RT, "Cheapest way to get it: AH, crafting or vendor." },
  maxpostprice = { FROM_RT, "Highest posting price: three times the minimum post." },
  minbuyoutcorrected = { FROM_RT, "Lowest AH buyout, held near the market average." },
  minpostprice = { FROM_RT, "Lowest price RoboTools posts at, never below vendor." },
  mktavgprice = { FROM_RT, "Market average, leaning on the most recent value." },
  normalpostprice = { FROM_RT, "Normal posting price: one and a half times minimum." },
  predictedsaleprice = { FROM_RT, "What it will likely sell for, from listings and sales." },
  saleratepct = { FROM_RT, "Region sale rate, as a percent of auctions." },
  uvardailysoldmin = { FROM_RT, "Setting: fewest sold per day to post on the AH." },
  uvarhardmovepct = { FROM_RT, "Setting: percent move that counts as a hard swing." },
  uvarhighsaleratemin = { FROM_RT, "Setting: lowest sale rate for a high-value item." },
  uvarhighvalue = { FROM_RT, "Setting: price where an item counts as high value." },
  uvarmaxexpires = { FROM_RT, "Setting: most expired auctions counted in deposit loss." },
  uvarmovepct = { FROM_RT, "Setting: percent move that counts as rising or crashing." },
  uvarposthours = { FROM_RT, "Setting: auction length in hours, for the deposit math." },
  uvarsaleratemin = { FROM_RT, "Setting: lowest sale rate worth posting on the AH." },
  [NET_SOURCES.vendorFloor] = { FROM_RT, "Vendor price plus 20 percent: the AH must beat it." },
  [NET_SOURCES.vendorNet] = { FROM_RT, "What a vendor pays for it, or 1 copper." },
  ["rt:crafting"] = { FROM_RT, "What it costs to craft, your profit and the mats." },
  ["rt:disenchant"] = { FROM_RT, "What it disenchants into, with each mat's chance and value." },
  ["rt:suggest"] = { FROM_RT, "What to do with it: keep, vendor, disenchant or post." },
  ["rt:header"] = { FROM_RT, "Your own title for the lines under it." },
  ["rt:divider"] = { FROM_RT, "Splits the lines above it from those below." },
  ["rt:tsmgroup"] = { FROM_RT, "Debug: the TSM group this item sits in." },
  -- TSM's own: AuctionDB, Accounting, Crafting, its operations and the player's inventory
  dbmarket = { FROM_TSM, "Your realm's market value, from TSM's AuctionDB data." },
  dbminbuyout = { FROM_TSM, "Lowest buyout on your realm's AH in TSM's data." },
  dbrecent = { FROM_TSM, "Your realm's market value from the most recent data." },
  dbhistorical = { FROM_TSM, "Your realm's long-term historical price, from TSM's data." },
  dbnumauctions = { FROM_TSM, "How many auctions your realm's AH has for it." },
  dbaltmarket = { FROM_TSM, "Market value from TSM's alt realm data." },
  dbaltminbuyout = { FROM_TSM, "Lowest buyout from TSM's alt realm data." },
  dbaltrecent = { FROM_TSM, "Recent market value from TSM's alt realm data." },
  dbalthistorical = { FROM_TSM, "Historical price from TSM's alt realm data." },
  dbaltnumauctions = { FROM_TSM, "Number of auctions from TSM's alt realm data." },
  dbregionmarketavg = { FROM_TSM, "Average market value across your whole region." },
  dbregionhistorical = { FROM_TSM, "Long-term historical price across your whole region." },
  dbregionsaleavg = { FROM_TSM, "Average price it actually sold for in your region." },
  dbregionsalerate = { FROM_TSM, "Share of your region's auctions for it that sold." },
  dbregionsoldperday = { FROM_TSM, "How many sell per day across your region." },
  avgsell = { FROM_TSM, "Your average sale price, from TSM's records." },
  maxsell = { FROM_TSM, "Your highest sale price, from TSM's records." },
  minsell = { FROM_TSM, "Your lowest sale price, from TSM's records." },
  avgbuy = { FROM_TSM, "Your average purchase price, from TSM's records." },
  smartavgbuy = { FROM_TSM, "Average price you paid for the copies you own." },
  maxbuy = { FROM_TSM, "Your highest purchase price, from TSM's records." },
  minbuy = { FROM_TSM, "Your lowest purchase price, from TSM's records." },
  numexpires = { FROM_TSM, "Your auctions of it that expired since your last sale." },
  salerate = { FROM_TSM, "Your own sale rate for it, from TSM's records." },
  destroy = { FROM_TSM, "Value of what you get from destroying it." },
  crafting = { FROM_TSM, "Cheapest cost to craft it, from TSM's Crafting." },
  matprice = { FROM_TSM, "What it costs as a crafting material, from TSM." },
  auctioningopmin = { FROM_TSM, "Min price from its first Auctioning operation." },
  auctioningopmax = { FROM_TSM, "Max price from its first Auctioning operation." },
  auctioningopnormal = { FROM_TSM, "Normal price from its first Auctioning operation." },
  shoppingopmax = { FROM_TSM, "Max price from its Shopping operation in TSM." },
  sniperopmax = { FROM_TSM, "Max price from its Sniper operation in TSM." },
  numinventory = { FROM_TSM, "How many you own across all your characters." },
  -- The game's own item data, which TSM passes on
  vendorbuy = { FROM_GAME, "What a vendor charges you to buy it." },
  [NET_SOURCES.vendorSell] = { FROM_GAME, "What a vendor pays when you sell it." },
  itemquality = { FROM_GAME, "The item's quality, from poor to legendary." },
  itemlevel = { FROM_GAME, "The item's item level, from the game." },
  requiredlevel = { FROM_GAME, "The level a character needs to use it." },
  maxstack = { FROM_GAME, "How many of it fit in one stack." },
  -- Other add-ons TSM reads prices from
  aucappraiser = { "Auctioneer", "Auctioneer's Appraiser price for the item." },
  aucminbuyout = { "Auctioneer", "Lowest buyout Auctioneer saw on the AH." },
  aucmarket = { "Auctioneer", "Auctioneer's market value for the item." },
  atrvalue = { "Auctionator", "Auctionator's auction value from its last scan." },
  oerealm = { "Oribos Exchange", "Oribos Exchange's price for it on your realm." },
  oeregion = { "Oribos Exchange", "Oribos Exchange's price for it across your region." },
  ahdbminbuyout = { "AHDB", "Lowest buyout the AHDB add-on saw." },
  ahdbminbid = { "AHDB", "Lowest bid the AHDB add-on saw." },
  ahdbmedianbuyout = { "AHDB", "Median buyout the AHDB add-on saw." },
}

-- The flags, under their names now and from before their rename, which a TSM setup from then still has
for _, key in ipairs(Flags.Keys()) do
  local row = Flags.Row(key)
  if row.source and row.meaning then
    SOURCE_ORIGINS[row.source] = { FROM_RT, row.meaning }
  end

  if row.oldSource then
    SOURCE_ORIGINS[row.oldSource] = { FROM_RT, "Old name of RoboTools' " .. row.suggestion .. " flag." }
  end
end

M.SOURCE_ORIGINS = SOURCE_ORIGINS

--[[
  Find where a source comes from: who ("Blizzard", "TradeSkillMaster", "RoboTools" or the add-on's name), and a short
  line about it.
  tsmLabel is TSM's description of it, nil for a custom source. isCustom says it's one of the player's custom sources.
  One that isn't in the table is the player's own custom source, or another of TSM's with its description as the line.
]]
---@return string from
---@return string line
function M.SourceOrigin(source, tsmLabel, isCustom)
  local origin = SOURCE_ORIGINS[strtrim(source or ""):lower()]
  if origin then
    return origin[1], origin[2]
  end

  if isCustom then
    return FROM_TSM, "Your own custom source, made in TSM."
  end

  return FROM_TSM, tsmLabel or "A TSM price source."
end
