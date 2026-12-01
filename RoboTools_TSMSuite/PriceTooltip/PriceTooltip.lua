-- Price Tooltip (RoboTools TSM Suite module): adds a block to item tooltips with your TSM custom sources,
-- in your order, with readable labels and formats. TSM's own tooltip can only list custom sources a-z by
-- their lowercase names; turn those lines off in TSM's tooltip settings so nothing shows twice.
-- Values only come from TSM_API.GetCustomPriceValue (through Core.TSM), never from TSM's internals.
-- Files: PriceTooltip.lua (this: settings, the lines, values and formats; no frames), Tooltip.lua (draws the
-- block on item tooltips), Options.lua (its page).

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

-- ============================================================================
-- Saved settings, through M.db (RoboTools_TSMSuiteDB.modules.PriceTooltip). Account-wide: TSM custom
-- sources are account-wide too, so there are no per realm + faction profiles.
--   schema = 1 (1: 1.1.0 first saved settings)
--   global.show = "always" / "shift" / "ctrl" / "alt" (only while that key is held)
--   global.heading = the block's heading text; nil = M.HEADING
--   global.headingColor = { r, g, b }; nil = TSM's accent gold
--   global.lines = { { source, label, format, hideZero, on, color }, ... } in tooltip order; nil = the
--     defaults below (so default changes in a release reach everyone who hasn't edited their list)
--     source: any TSM price string (usually one source name)
--     format: "gold" / "percent" / "number" / "flag" (flag: just the label, only when the value is 1+)
--       / "trend" (gold with TSM's market trend in front, like its "Market value and trend" line; other
--       prices get the same trend against dbhistorical)
--     hideZero: hide the line when the value is 0 (a missing value always hides it)
--     on: shown in the tooltip (off lines keep their label and format for when they're turned back on)
--     color: { r, g, b } for the line; nil = TSM's text color (green for flags)
-- ============================================================================

local function Line(source, label, format, on, hideZero, color)
  return { source = source, label = label, format = format, on = on, hideZero = hideZero ~= false, color = color }
end

-- The default lines' own colors (the player can change any of them on the page; nil = TSM's text color)
local LINE_COLORS = {
  vendorBuy = { 0, 0.957, 0.827 },      -- teal
  vendorSell = { 0.31, 0.969, 0.129 },  -- green
  ah = { 0.969, 0.89, 0 },              -- yellow
  de = { 0.886, 0, 0.969 },             -- magenta
  vendor = { 0.969, 0.388, 0 },         -- orange
}

-- The guide's custom sources, grouped: vendor prices, AH prices, market activity, best action, then the
-- extras (off)
local SOURCES = Core.Config.SOURCES
local DEFAULT_LINES = {
  Line("vendorbuy", "Vendor Buy", "gold", true, true, LINE_COLORS.vendorBuy),
  Line("vendorsell", "Vendor Sell", "gold", true, true, LINE_COLORS.vendorSell),
  Line("dbminbuyout", "Min Buyout", "gold", true),
  Line("mktavgprice", "Market Avg", "trend", true),
  Line("totlistings", "Listings", "number", true, false),
  Line("regiondailysold", "Sold per Day", "number", true),
  Line("saleratepct", "Sale Rate", "percent", true),
  Line(SOURCES.ah, "Suggest: Post Auction", "flag", true, true, LINE_COLORS.ah),
  Line(SOURCES.de, "Suggest: Disenchant", "flag", true, true, LINE_COLORS.de),
  Line(SOURCES.vendor, "Suggest: Vendor Item", "flag", true, true, LINE_COLORS.vendor),
  Line("dbmarket", "Market Value", "trend", false),
  Line("predictedsaleprice", "Predicted Sale", "gold", false),
  Line("ahnet", "AH Net", "gold", false),
  Line("denet", "DE Net", "gold", false),
  Line("vendornet", "Vendor Net", "gold", false),
  Line("craftvalue", "Craft Value", "gold", false),
  Line("matcostestimate", "Mat Cost", "gold", false),
  Line("minpostprice", "Min Post", "gold", false),
  Line("normalpostprice", "Normal Post", "gold", false),
  Line("maxpostprice", "Max Post", "gold", false),
  Line("regionsaleprice", "Region Sale Avg", "gold", false),
}

local M = Core:NewModule("PriceTooltip", {
  title = "Price Tooltip",
  description = "Adds your choice of TSM prices to item tooltips.",
  schema = 1,
  migrations = {},
  profiles = false,
  defaults = { global = { show = "always" }, profile = {} },
})
ns.PriceTooltip = M
M.DEFAULT_LINES = DEFAULT_LINES

-- The line list in use: the player's own, or the defaults until they edit it
function M.Lines()
  return M.db.global.lines or DEFAULT_LINES
end

local function CopyColor(c)
  return type(c) == "table" and { c[1], c[2], c[3] } or nil
end
M.CopyColor = CopyColor

local function CopyLine(l)
  return { source = l.source, label = l.label, format = l.format, on = l.on and true or false,
    hideZero = l.hideZero and true or false, color = CopyColor(l.color) }
end

-- A copy of a line list, safe to edit
function M.CopyLines(list)
  local out = {}
  for i, l in ipairs(list) do out[i] = CopyLine(l) end
  return out
end

local function SameColor(a, b)
  if a == nil or b == nil then return a == b end
  return a[1] == b[1] and a[2] == b[2] and a[3] == b[3]
end
M.SameColor = SameColor

local function SameLine(x, y)
  return x.source == y.source and x.label == y.label and x.format == y.format
    and (x.hideZero and true) == (y.hideZero and true) and SameColor(x.color, y.color)
end

-- Same tooltip and same remembered off lines: the on lines in order, the off ones in any order
function M.SameLines(a, b)
  local function Split(list)
    local on, off = {}, {}
    for _, l in ipairs(list) do
      if l.on then on[#on + 1] = l else off[(l.source or ""):lower()] = l end
    end
    return on, off
  end
  local onA, offA = Split(a)
  local onB, offB = Split(b)
  if #onA ~= #onB then return false end
  for i, l in ipairs(onA) do
    if not SameLine(l, onB[i]) then return false end
  end
  for k, l in pairs(offA) do
    if not offB[k] or not SameLine(l, offB[k]) then return false end
  end
  for k in pairs(offB) do
    if not offA[k] then return false end
  end
  return true
end

-- Saves a line list; one that matches the defaults is stored as nil (so later default changes reach it)
function M.SaveLines(list)
  M.db.global.lines = not M.SameLines(list, DEFAULT_LINES) and M.CopyLines(list) or nil
  M.SettingsChanged()
end

M.FORMATS = { "gold", "trend", "percent", "number", "flag" }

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

-- When the block shows (global.show): the choices and their names, in the order the page lists them
M.SHOW = { always = "Always", shift = "While Shift is held", ctrl = "While Ctrl is held", alt = "While Alt is held" }
M.SHOW_ORDER = { "always", "shift", "ctrl", "alt" }

local CACHE_SECONDS = 1 -- an item's values are reused this long (tooltips redraw several times a second)
M.HEADING = "Pricing Info" -- the block's heading until the player renames it

function M.Heading()
  local h = M.db.global.heading
  return type(h) == "string" and h ~= "" and h or M.HEADING
end

-- ============================================================================
-- Sources for the options page: every TSM price source, yours first
-- ============================================================================

local TSM_FORMATS = { gold = "gold", number = "number", pct = "percent" }

-- Built-in sources that aren't prices (counts, rates, item info)
local function BuiltInFormat(key)
  if key:find("num") or key:find("rate") or key:find("sold") or key:find("quality") or key:find("level") then
    return "number"
  end
  return "gold"
end

-- { { key, label = TSM's description or nil, custom = true/false, format = a starting format }, ... }:
-- your custom sources a-z, then TSM's built-in ones a-z
function M.AllSources()
  local custom, builtIn = {}, {}
  for name, tsmFormat in pairs(TSM.CustomSources()) do
    custom[#custom + 1] = { key = name, custom = true, format = TSM_FORMATS[tsmFormat] or "gold" }
  end
  for _, s in ipairs(TSM.PriceSources()) do
    local key = s.key:lower()
    builtIn[#builtIn + 1] = { key = key, label = s.label, custom = false, format = BuiltInFormat(key) }
  end
  local byKey = function(a, b) return a.key < b.key end
  table.sort(custom, byKey)
  table.sort(builtIn, byKey)
  for _, s in ipairs(builtIn) do custom[#custom + 1] = s end
  return custom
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

-- ============================================================================
-- Values for one item (cached for a second: tooltips refresh often while shown)
-- ============================================================================

local cache = { item = nil, time = 0, lines = nil }
local validity = {} -- source -> true/false, checked once per source until the settings change

-- Call after the line list or a line changes
function M.SettingsChanged()
  cache.item, cache.lines = nil, nil
  validity = {}
end

local function IsValid(source)
  if validity[source] == nil then validity[source] = TSM.IsPriceValid(source) and true or false end
  return validity[source]
end

-- Whether TSM has this source right now (the options page marks lines whose source is gone)
function M.SourceExists(source)
  return TSM.IsPriceValid(source) and true or false
end

-- The item's values for every line that's on and that TSM has: { { line, source, value, reference }, ... } in
-- tooltip order. reference = a Gold + trend line's reference value (false when TSM has none for this item).
-- Tooltip.lua turns them into text (and hides the ones that say so, like zero values).
function M.BuildLines(itemString)
  local now = GetTime and GetTime() or 0
  if cache.item == itemString and cache.lines and now - cache.time < CACHE_SECONDS then return cache.lines end
  local out = {}
  for _, line in ipairs(M.Lines()) do
    local source = strtrim(line.source or "")
    if line.on and source ~= "" and IsValid(source) then
      local value, reference = TSM.PriceValue(source, itemString), nil
      local refSource = line.format == "trend" and M.TrendReference(source)
      if refSource and value then
        reference = IsValid(refSource) and TSM.PriceValue(refSource, itemString) or false
      end
      if type(value) == "number" then
        out[#out + 1] = { line = line, source = source, value = value, reference = reference }
      end
    end
  end
  cache.item, cache.time, cache.lines = itemString, now, out
  return out
end

-- TSM's item string for a link (or nil)
function M.ItemString(link)
  return TSM.ItemString(link)
end
