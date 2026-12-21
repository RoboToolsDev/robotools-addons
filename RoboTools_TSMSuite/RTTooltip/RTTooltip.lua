-- RT Tooltip (RoboTools: TSM Enhancement Suite module; was Price Tooltip): adds a block to item tooltips with
-- your TSM custom sources, in your order, with readable labels and formats. TSM's own tooltip can only list
-- custom sources a-z by their lowercase names; turn those lines off in TSM's tooltip settings so nothing shows twice.
-- Values come from the price provider (TSM's own API today) through Core.Prices, never from TSM's internals, and the
-- default logic's own names (the flags, the nets, their helpers) from the Suite (Core.Prices too), so a line still has
-- its value once TSM keeps only the short list RT Setup writes.
-- Files: RTTooltip.lua (this: settings, the lines and their values; no frames), Blocks.lua (the Crafting and Disenchant
-- blocks: what they hold, never while TSM shows its own; TSMBlocks.lua: the page's button for TSM's), Tooltip.lua
-- (turns the values into text and draws the block on item tooltips), Options.lua (its page: the line editor),
-- ShowKeys.lua (the page's top: Visibility Settings and the head of Tooltip Settings; the swatch and source hovers).

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

-- ============================================================================
-- Saved settings, through M.db (RoboTools_TSMSuiteDB.modules.RTTooltip; the key was PriceTooltip until the RT
-- rename, the root migration 2 in Suite.lua moves it). Account-wide: TSM custom sources are account-wide too, so
-- there are no per realm + faction profiles.
--   schema = 2 (1: 1.1.0 first saved settings; 2: Show loses "shift", since Shift already means "price the
--     whole stack": a saved "shift" becomes "ctrl")
--   global.show = "always" / "ctrl" / "alt" / "shift" / "custom" (only while that key is held; custom = the key
--     bound to "RT Tooltip: show prices" in the game's Keybindings; "shift" is a Show key again, the schema 2
--     migration below only ever moved a saved "shift" from before 1.1.0)
--   global.stackKey = the same choices, for pricing the whole stack (default "shift", as it always was); a key
--     the defaults fill in, so no schema bump
--   global.heading = the block's heading text; nil = M.HEADING
--   global.headingColor = { r, g, b }; nil = TSM's accent gold
--   global.lines = { { source, label, format, hideZero, on, color }, ... } in tooltip order; nil = the
--     defaults below (so default changes in a release reach everyone who hasn't edited their list)
--     source: any TSM price string (usually one source name), or a block of ours (M.BLOCKS: "rt:crafting")
--     format: "gold" / "percent" / "number" / "flag" (flag: just the label, only when the value is above 0)
--       / "trend" (gold with TSM's market trend in front, like its "Market value and trend" line; other
--       prices get the same trend against dbhistorical) / "block" (a block's only one)
--     hideZero: hide the line when the value is 0 (a missing value always hides it)
--     on: shown in the tooltip (off lines keep their label and format for when they're turned back on)
--     color: { r, g, b } for the line; nil = TSM's text color (green for flags)
--   global.tsmBlocks = TSM's settings for its own two blocks as they were before the page's button turned them off
--     (TSM.OwnBlockSettings' shape), for turning them back on; nil while they weren't turned off here
-- ============================================================================

-- One line of the block. on = shown in the tooltip; hideZero defaults to true (pass false to show a 0).
local function Line(source, label, format, on, hideZero, color)
  return { source = source, label = label, format = format, on = on, hideZero = hideZero ~= false, color = color }
end

-- The default lines' own colors (the player can change any of them on the page; nil = TSM's text color)
local LINE_COLORS = Core.Config.LINE_COLORS

local Flags, SUGGEST = Core.Flags, Core.Config.SUGGEST_PREFIX
local NET_SOURCES = Core.Config.NET_SOURCES

-- A suggestion's line as the defaults have it: the flag's source, "Suggest: <what>", in that flag's color
local function DefaultSuggestionLine(key)
  local row = Flags.Row(key)
  return Line(row.source, SUGGEST .. row.suggestion, "flag", true, true, row.color)
end

-- The blocks' names until the player renames them (Blocks.lua has the rest of each)
local BLOCK_LABELS = { ["rt:crafting"] = "Crafting Cost", ["rt:disenchant"] = "Disenchant Value" }

-- The guide's sources, grouped: vendor prices, AH prices, market activity, the blocks, best action (a line per flag, in
-- the flags' one order: Vendor, Disenchant, AH), then the extras (off). A value TSM has a source of its own for is
-- read from that source (dbminbuyout, dbnumauctions...), never from a custom source that only copies it. Each is
-- Line(source, label, format, on, hideZero, color).
local DEFAULT_LINES = {
  Line("vendorbuy", "Vendor Buy", "gold", true, true, LINE_COLORS.vendorBuy),
  Line(NET_SOURCES.vendorSell, "Vendor Sell", "gold", true, true, LINE_COLORS.vendorSell),
  Line("dbminbuyout", "Min Buyout", "gold", true),
  Line("mktavgprice", "Market Avg", "trend", true),
  Line("dbnumauctions", "Current Listings", "number", true),
  Line("dbregionsoldperday", "Avg Sold Per Day", "number", true),
  Line("saleratepct", "Sale Rate", "percent", true),
  Line("rt:crafting", BLOCK_LABELS["rt:crafting"], "block", true),
  Line("rt:disenchant", BLOCK_LABELS["rt:disenchant"], "block", true),
}
for _, key in ipairs(Flags.Keys()) do DEFAULT_LINES[#DEFAULT_LINES + 1] = DefaultSuggestionLine(key) end
for _, line in ipairs({
  Line("dbmarket", "Market Value", "trend", false),
  Line("predictedsaleprice", "Predicted Sale", "gold", false),
  Line(NET_SOURCES.ahNet, "AH Net", "gold", false),
  Line(NET_SOURCES.deNet, "DE Net", "gold", false),
  Line(NET_SOURCES.vendorNet, "Vendor Net", "gold", false),
  Line("craftvalue", "Craft Value", "gold", false),
  Line("matcostestimate", "Mat Cost", "gold", false),
  Line("minpostprice", "Min Post", "gold", false),
  Line("normalpostprice", "Normal Post", "gold", false),
  Line("maxpostprice", "Max Post", "gold", false),
  Line("dbregionsaleavg", "Region Sale Avg", "gold", false),
}) do DEFAULT_LINES[#DEFAULT_LINES + 1] = line end

-- The suggestion lines as the defaults have them, made the first time each is asked for: what M.LinesForCopy adds
-- for a suggestion when the player's own list has no line for it
local DEFAULT_SUGGESTION_LINES = {}

local M = Core:NewModule("RTTooltip", {
  title = "RT Tooltip",
  order = 3, -- (every module list: after RT Group Picker)
  description = "Adds your choice of TSM prices to item tooltips.",
  schema = 2,
  migrations = {
    -- 2: Shift is no longer a Show key (it prices the whole stack). Whoever had it keeps a held key: Ctrl.
    [2] = function(saved)
      if saved.global and saved.global.show == "shift" then saved.global.show = "ctrl" end
    end,
  },
  profiles = false,
  defaults = { global = { show = "always", stackKey = "shift" }, profile = {} },
  -- (its page's Reset button says this in its ask)
  resetNote = "Your tooltip lines, their order and the heading go back to RoboTools' own.",
})
ns.RTTooltip = M
M.DEFAULT_LINES, M.BLOCK_LABELS = DEFAULT_LINES, BLOCK_LABELS

-- The line list in use: the player's own, or the defaults until they edit it
function M.Lines()
  return M.db.global.lines or DEFAULT_LINES
end

-- A copy of a color ({ r, g, b }), or nil for no color
local function CopyColor(color)
  return type(color) == "table" and { color[1], color[2], color[3] } or nil
end
M.CopyColor = CopyColor

local function CopyLine(line)
  return { source = line.source, label = line.label, format = line.format, on = line.on and true or false,
    hideZero = line.hideZero and true or false, color = CopyColor(line.color) }
end

-- A copy of a line list, safe to edit
function M.CopyLines(lines)
  local copy = {}
  for index, line in ipairs(lines) do copy[index] = CopyLine(line) end
  return copy
end

local function SameColor(a, b)
  if a == nil or b == nil then return a == b end
  return a[1] == b[1] and a[2] == b[2] and a[3] == b[3]
end
M.SameColor = SameColor

-- Whether two lines show the same thing (everything but on / off)
local function SameLine(a, b)
  return a.source == b.source and a.label == b.label and a.format == b.format
    and (a.hideZero and true) == (b.hideZero and true) and SameColor(a.color, b.color)
end

-- Whether two line lists give the same tooltip and remember the same off lines: the on lines in order, the
-- off ones in any order
function M.SameLines(linesA, linesB)
  -- A list's on lines in order, and its off lines by source name (lowercase)
  local function Split(lines)
    local shown, hiddenBySource = {}, {}
    for _, line in ipairs(lines) do
      if line.on then shown[#shown + 1] = line else hiddenBySource[(line.source or ""):lower()] = line end
    end
    return shown, hiddenBySource
  end
  local shownA, hiddenA = Split(linesA)
  local shownB, hiddenB = Split(linesB)
  if #shownA ~= #shownB then return false end
  for index, line in ipairs(shownA) do
    if not SameLine(line, shownB[index]) then return false end
  end
  for source, line in pairs(hiddenA) do
    if not hiddenB[source] or not SameLine(line, hiddenB[source]) then return false end
  end
  for source in pairs(hiddenB) do
    if not hiddenA[source] then return false end
  end
  return true
end

-- Saves a line list; one that matches the defaults is stored as nil (so later default changes reach it)
function M.SaveLines(lines)
  M.db.global.lines = not M.SameLines(lines, DEFAULT_LINES) and M.CopyLines(lines) or nil
  M.SettingsChanged()
end

M.FORMATS = { "gold", "trend", "percent", "number", "flag" }

-- Info lines: text about the item itself, not a TSM price. Offered under Add sources only while debug mode is on
-- (a player adds one, it's off until then); a line already added keeps showing. key -> { label, text(itemString) }.
M.INFO_SOURCES = {}

-- Sources TSM shows a trend for, and what it compares them to (LibTSMApp Tooltip/Internal/AuctionDB.lua)
local TREND_REFERENCE = {
  dbmarket = "dbhistorical",
  dbregionmarketavg = "dbregionhistorical",
  dbaltmarket = "dbalthistorical",
}

-- true for the sources TSM itself shows a trend for
function M.TSMHasTrend(source)
  return TREND_REFERENCE[strtrim(source or ""):lower()] ~= nil
end

-- The source a Gold + trend line compares against: TSM's own pair for its three, dbhistorical for any
-- other price (e.g. a custom market average), with the same math as TSM's
function M.TrendReference(source)
  return TREND_REFERENCE[strtrim(source or ""):lower()] or "dbhistorical"
end

-- The key choices both settings offer (global.show: when the block shows, global.stackKey: when gold lines price
-- the whole stack), in the order the page lists them. Their names and the check for a held key are the core's
-- (Core.Keybinds.CHOICES, ChoiceHeld). "custom" is a key the player binds in the game's Keybindings (the actions
-- below, listed in Bindings.xml).
M.KEY_OFFERS = { "always", "ctrl", "alt", "shift", "custom" }
M.KEY_OFFERED = {}
for _, choice in ipairs(M.KEY_OFFERS) do M.KEY_OFFERED[choice] = true end
M.SHOW_ACTION = "ROBOTOOLS_RTTOOLTIP_SHOW" -- the "RT Tooltip: show prices" binding
M.STACK_ACTION = "ROBOTOOLS_RTTOOLTIP_STACK" -- the "RT Tooltip: stack total" binding
-- What the core's same-key note calls each setting
M.SHOW_LABEL, M.STACK_LABEL = "RT Tooltip: Show", "RT Tooltip: Stack total"
Core.Keybinds.UseChoice(M, M.SHOW_LABEL, function() return M.db and M.db.global.show end)
Core.Keybinds.UseChoice(M, M.STACK_LABEL, function() return M.db and M.db.global.stackKey end)

local CACHE_SECONDS = 1 -- an item's values are reused this long (tooltips redraw several times a second)
M.HEADING = "Pricing Info" -- the block's heading until the player renames it

function M.Heading()
  local heading = M.db.global.heading
  return type(heading) == "string" and heading ~= "" and heading or M.HEADING
end

-- Saves the heading, its color and the lines (the page's editor)
function M.SaveLook(heading, headingColor, lines)
  local saved = M.db.global
  saved.heading = (heading and heading ~= "" and heading ~= M.HEADING) and heading or nil
  saved.headingColor = CopyColor(headingColor)
  M.SaveLines(lines)
end

-- ============================================================================
-- Sources for the options page: every TSM price source, yours first
-- ============================================================================

-- TSM's name for a custom source's format -> this module's format
local TSM_FORMATS = { gold = "gold", number = "number", pct = "percent" }

-- A built-in source's starting format, guessed from its name: the ones that aren't prices (counts, rates,
-- item info) start as plain numbers
local NUMBER_NAME_PARTS = { "num", "rate", "sold", "quality", "level" }
local function BuiltInFormat(sourceName)
  for _, part in ipairs(NUMBER_NAME_PARTS) do
    if sourceName:find(part) then return "number" end
  end
  return "gold"
end

-- { { key, label = TSM's description or nil, custom = true/false, format = a starting format }, ... }:
-- your custom sources a-z, then TSM's built-in ones a-z
function M.AllSources()
  local sources, builtIn = {}, {} -- sources starts as the custom ones; the blocks and the built-in ones come after
  local listed = {}
  for name, tsmFormat in pairs(TSM.CustomSources()) do
    sources[#sources + 1] = { key = name, custom = true, format = TSM_FORMATS[tsmFormat] or "gold" }
    listed[name:lower()] = true
  end
  -- (the default logic's names TSM doesn't keep: the Suite has their values, so they can be lines too)
  for name, format in pairs(Core.Prices.Formats()) do
    if not listed[name] then
      sources[#sources + 1] = { key = name, custom = true, format = TSM_FORMATS[format] or "gold" }
    end
  end
  for _, tsmSource in ipairs(Core.Prices.SourceList()) do
    local key = tsmSource.key:lower()
    builtIn[#builtIn + 1] = { key = key, label = tsmSource.label, custom = false, format = BuiltInFormat(key) }
  end
  local byKey = function(a, b) return a.key < b.key end
  table.sort(sources, byKey)
  table.sort(builtIn, byKey)
  for index, block in ipairs(M.BlockSources()) do table.insert(sources, index, block) end
  for _, source in ipairs(builtIn) do sources[#sources + 1] = source end
  if Core.IsDebugOn() then
    for key, info in pairs(M.INFO_SOURCES) do
      sources[#sources + 1] = { key = key, label = "Debug - " .. info.label, custom = false, format = "text",
        info = true }
    end
    table.sort(sources, function(a, b)
      if a.info ~= b.info then return b.info == true end
      return a.key < b.key
    end)
  end
  return sources
end

-- A new line for a source: TSM's description without its "AuctionDB - " part (or the source's name)
-- as the label, and the source's starting format (Gold + trend for the ones TSM shows a trend for)
function M.NewLine(source)
  local label = source.label and (source.label:match("^.- %- (.+)$") or source.label) or source.key
  local format = M.TSMHasTrend(source.key) and "trend" or source.format or "gold"
  return Line(source.key, label, format, true)
end

-- TSM's market trend, the same way its AuctionDB tooltip works it out: the % the value is above (or
-- below) the reference, rounded half up. nil when there's no reference to compare to.
function M.Trend(value, reference)
  if type(value) ~= "number" or type(reference) ~= "number" or reference == 0 then return nil end
  return math.floor((value - reference) * 100 / reference + 0.5)
end

M.INFO_SOURCES["rt:tsmgroup"] = { label = "TSM Group", text = function(item) return M.GroupText(item) end }

-- ============================================================================
-- Where a source comes from, for its hover on the options page: "From: <who>" and a 5 to 10 word line. Looked up
-- by the source's lowercase key, never by TSM's label (TSM translates its labels).
-- ============================================================================

local FROM_RT = Core.Config.TITLE:match("^[^:]+") -- (the Suite's own name, before the ": TSM ...")
local FROM_TSM, FROM_GAME = "TSM", "Blizzard"
-- key -> { from, line }. RoboTools' are the sources RT Setup adds to TSM (the flags, each row's meaning in
-- Core.Flags, and the nets they're worked out from by their names in Core.Config); an add-on's say which add-on (TSM
-- reads their prices for it).
local SOURCE_ORIGINS = {
  [NET_SOURCES.ahNet] = { FROM_RT, "What you'd net selling it on the AH." },
  ahprofit = { FROM_RT, "Predicted sale price after the AH cut and deposits." },
  craftvalue = { FROM_RT, "The best of its AH, disenchant or vendor value." },
  crashing = { FROM_RT, "1 when the recent price fell well below market." },
  hardcrashing = { FROM_RT, "1 when the recent price fell far below market." },
  rising = { FROM_RT, "1 when the recent price climbed well above market." },
  hardrising = { FROM_RT, "1 when the recent price climbed far above market." },
  defloor = { FROM_RT, "Lowest price worth it for disenchanting, before the AH cut." },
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
  ["rt:disenchant"] = { FROM_RT, "What it disenchants into, and what that's worth." },
  ["rt:tsmgroup"] = { FROM_RT, "Debug: the TSM group this item sits in." },
  -- TSM's own (AuctionDB, Accounting, Crafting, its operations, your inventory)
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
  -- The game's own item data (TSM passes it on)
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
-- The flags, under their names now and from before their rename (a TSM setup from then still has them)
for _, key in ipairs(Flags.Keys()) do
  local row = Flags.Row(key)
  if row.source and row.meaning then SOURCE_ORIGINS[row.source] = { FROM_RT, row.meaning } end
  if row.oldSource then
    SOURCE_ORIGINS[row.oldSource] = { FROM_RT, "Old name of RoboTools' " .. row.suggestion .. " flag." }
  end
end
M.SOURCE_ORIGINS = SOURCE_ORIGINS

-- Where a source comes from: who ("Blizzard", "TSM", "RoboTools" or the add-on's name) and a short line about
-- it. tsmLabel = TSM's description of it (nil for a custom source); isCustom = one of your TSM custom sources.
-- A source not in the table: your own custom source, or another of TSM's with its description as the line.
---@return string from
---@return string line
function M.SourceOrigin(source, tsmLabel, isCustom)
  local origin = SOURCE_ORIGINS[strtrim(source or ""):lower()]
  if origin then return origin[1], origin[2] end
  if isCustom then return FROM_TSM, "Your own custom source, made in TSM." end
  return FROM_TSM, tsmLabel or "A TSM price source."
end

-- ============================================================================
-- Values for one item (cached for a second: tooltips refresh often while shown)
-- ============================================================================

local cache = { item = nil, time = 0, lines = nil }
local validity = {} -- source -> true once TSM said it's valid, until the settings change

-- Call after the line list or a line changes
function M.SettingsChanged()
  cache.item, cache.lines = nil, nil
  validity = {}
  Core.Suggest.Clear() -- (the Suggest is read again too: a source or a line may have changed)
end

-- Only a yes is remembered: a source TSM doesn't have yet is asked about again, so a custom source made in
-- TSM after login shows up without a reload
local function IsValid(source)
  if not validity[source] and Core.Prices.IsValid(source) then validity[source] = true end
  return validity[source] == true
end

-- Whether a line's source has values right now (the options page marks lines whose source is gone): one of the
-- default logic's names always does (the Suite works it out, under a flag's new or old name), any other while TSM
-- has it
function M.SourceExists(source)
  if M.INFO_SOURCES[strtrim(source or ""):lower()] or M.BlockOf(source) then return true end
  if Flags.KeyOf(source) or Core.Prices.IsFormula(source) then return true end
  return Core.Prices.IsValid(source) and true or false
end

-- The item's values for every line that's on and that TSM has: { { line, source, value, reference }, ... } in
-- tooltip order. reference = a Gold + trend line's reference value (false when TSM has none for this item); block = a
-- block's rows instead of a value (M.ReadBlock).
-- Tooltip.lua turns them into text (and hides the ones that say so, like zero values).
function M.BuildLines(itemString)
  local now = Core.Now()
  if cache.item == itemString and cache.lines and now - cache.time < CACHE_SECONDS then return cache.lines end
  local priced = {}
  for _, line in ipairs(M.Lines()) do
    local source = strtrim(line.source or "")
    local info = M.INFO_SOURCES[source:lower()]
    if info and line.on then
      local text = info.text(itemString)
      if text then priced[#priced + 1] = { line = line, source = source, text = text } end
    end
    local kind = M.BlockOf(source)
    local block = kind and line.on and M.ReadBlock(kind, itemString)
    if block then priced[#priced + 1] = { line = line, source = source, block = block } end
    -- (a RoboTools flag's line, saved under its new or its old name, reads the flag; it and the default logic's
    -- other names have the Suite's value whether TSM has them or not: Core.Prices.Value)
    local flagKey = Flags.KeyOf(source)
    if flagKey then source = Flags.Source(flagKey) end
    local fromSuite = flagKey or Core.Prices.IsFormula(source)
    if line.on and not info and not kind and source ~= "" and (fromSuite or IsValid(source)) then
      local value, reference = Core.Prices.Value(source, itemString, IsValid), nil
      local referenceSource = line.format == "trend" and M.TrendReference(source)
      if referenceSource and value then
        reference = IsValid(referenceSource) and Core.Prices.Provided(referenceSource, itemString) or false
      end
      if type(value) == "number" then
        priced[#priced + 1] = { line = line, source = source, value = value, reference = reference }
      end
    end
  end
  cache.item, cache.time, cache.lines = itemString, now, priced
  return priced
end

-- Which flag row a priced line is (its key), or nil for any other line
local function EntryFlagKey(entry)
  if entry.line.format ~= "flag" then return nil end
  return Flags.KeyOf(entry.source)
end

-- The player's own flag line for a suggestion (under the flag's new or old name), else the default one
local function SuggestionLine(key)
  for _, line in ipairs(M.Lines()) do
    if line.format == "flag" and Flags.KeyOf(line.source) == key then return line end
  end
  DEFAULT_SUGGESTION_LINES[key] = DEFAULT_SUGGESTION_LINES[key] or DefaultSuggestionLine(key)
  return DEFAULT_SUGGESTION_LINES[key]
end

-- The core's Suggest for the copy being hovered. A copy in a bag slot is asked the one way for a bag copy
-- (Core.Bags.SuggestOf over the slot's entry), so the tooltip says what RT Bags and RT Mail say; anything else (a link
-- in chat, the auction house, a worn item) by the item alone. entry = the core's entry for the bag slot the tooltip
-- shows (Core.Bags.SlotAt), or nil; isBound = whether a copy outside the bags is soulbound.
---@param itemString string
---@param link string
---@param entry table|nil
---@param isBound boolean|nil
---@return table
function M.SuggestForCopy(itemString, link, entry, isBound)
  if entry then return (Core.Bags.SuggestOf(entry, itemString)) end
  return Core.Suggest.For(itemString, Core.Item.SlotFacts(link, nil, nil, isBound))
end

-- The lines for the copy being hovered, after the core's Suggest (Core.Suggest.For: the answer RT Bags, RT Mail and
-- RT Group Picker go by, and the one home of its rules). TSM's flags only know the item. The Suggest also knows what
-- you keep (a Do Not Sell group, equipment, a key, a quest item), junk, and this copy (soulbound, in an equipment
-- set), so a flag line TSM lit can be wrong here. Something you keep shows none of the flag lines. What the Suggest
-- takes away goes; what it adds shows in the spot of the first line it took away, else where your own line for it
-- sits, else at the end (your line for it, else the default one). priced = M.BuildLines(...); it's cached, so a
-- changed list is a new one.
-- suggest = the copy's Suggest (M.SuggestForCopy). Returns the lines.
function M.LinesForCopy(priced, suggest)
  local says = suggest.isKept and {} or suggest.says
  local flagged = {}
  for _, entry in ipairs(priced) do
    local key = EntryFlagKey(entry)
    if key and entry.value > 0 then flagged[key] = true end
  end
  -- (a line is only added with nothing taken away for junk: its Vendor never rests on prices, while the Suggest's
  -- other flags are the session's kept ones and could be older than these lines)
  local changed = suggest.isJunk and not flagged[Flags.JunkKey()]
  for key in pairs(flagged) do
    if not says[key] then changed = true end
  end
  if not changed then return priced end
  local forCopy, spot, ownSpot = {}, nil, nil
  for _, entry in ipairs(priced) do
    local key = EntryFlagKey(entry)
    if key and entry.value > 0 and not says[key] then
      spot = spot or (#forCopy + 1)
    else
      -- (your own line for a flag the Suggest adds, unlit: the added line goes there when nothing was taken away)
      if key and says[key] and not flagged[key] then ownSpot = ownSpot or (#forCopy + 1) end
      forCopy[#forCopy + 1] = entry
    end
  end
  spot = spot or ownSpot or (#forCopy + 1)
  for _, key in ipairs(Flags.Keys()) do
    if says[key] and not flagged[key] then
      table.insert(forCopy, spot, { line = SuggestionLine(key), source = Flags.Source(key), value = 1 })
      spot = spot + 1
    end
  end
  return forCopy
end

-- TSM's item string for a link (or nil)
function M.ItemString(link)
  return TSM.ItemString(link)
end

-- The Group line's text: the item's group as the core's file system has it ("Sell > Mats", a move still waiting for
-- Sync counted), or "Ungrouped" when it's in none
---@param itemString string
---@return string
function M.GroupText(itemString)
  local path = Core.FileSystem.FolderOf(itemString)
  return path and TSM.FormatGroup(path) or "Ungrouped"
end

-- ============================================================================
-- Start up
-- ============================================================================

-- Its page (Options.lua) and the block on item tooltips (Tooltip.lua)
function M:OnEnable()
  M.CreateOptions()
  M.EnableHook()
end
