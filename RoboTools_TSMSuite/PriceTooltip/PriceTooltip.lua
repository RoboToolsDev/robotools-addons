-- Price Tooltip (RoboTools TSM Suite module): adds a block to item tooltips with your TSM custom sources,
-- in your order, with readable labels and formats. TSM's own tooltip can only list custom sources a-z by
-- their lowercase names; turn those lines off in TSM's tooltip settings so nothing shows twice.
-- Values only come from TSM_API.GetCustomPriceValue (through Core.TSM), never from TSM's internals.
-- Options page: PriceTooltip/Options.lua.

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

-- ============================================================================
-- Saved settings, through M.db (RoboTools_TSMSuiteDB.modules.PriceTooltip). Account-wide: TSM custom
-- sources are account-wide too, so there are no per realm + faction profiles.
--   schema = 1 (1: 1.1.0 first saved settings)
--   global.show = "always" / "shift" / "ctrl" / "alt" (only while that key is held)
--   global.lines = { { source, label, format, hideZero, on }, ... } in tooltip order; nil = the defaults
--     below (so default changes in a release reach everyone who hasn't edited their list)
--     source: any TSM price string (usually one custom source name)
--     format: "gold" / "percent" / "number" / "flag" (flag: just the label, only when the value is 1+)
--     hideZero: hide the line when the value is 0 (a missing value always hides it)
-- ============================================================================

local function Line(source, label, format, on, hideZero)
  return { source = source, label = label, format = format, on = on, hideZero = hideZero ~= false }
end

-- Robot's custom sources, grouped: prices, market activity, best action, then the extras (off)
local DEFAULT_LINES = {
  Line("minbuyout", "Min Buyout", "gold", true),
  Line("mktavgprice", "Market Avg", "gold", true),
  Line("totlistings", "Listings", "number", true, false),
  Line("saleratepct", "Sale Rate", "percent", true),
  Line("regiondailysold", "Sold per Day", "number", true),
  Line("zpostaucnow", "Suggest: Post Auction", "flag", true),
  Line("zdenow", "Suggest: Disenchant", "flag", true),
  Line("zvendornow", "Suggest: Vendor Item", "flag", true),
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
  Line("crashing", "Crashing", "flag", false),
  Line("rising", "Rising", "flag", false),
}

local M = Core:NewModule("PriceTooltip", {
  title = "Price Tooltip",
  description = "Adds your TSM custom sources to item tooltips in your own order, with readable labels "
    .. "(gold, %, counts, and flags like Post to AH).",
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

-- Back to the default lines (and future default changes)
function M.ResetLines()
  M.db.global.lines = nil
  M.SettingsChanged()
end

M.FORMATS = { "gold", "percent", "number", "flag" }
M.SHOW = { always = "Always", shift = "While Shift is held", ctrl = "While Ctrl is held", alt = "While Alt is held" }
M.SHOW_ORDER = { "always", "shift", "ctrl", "alt" }

local CACHE_SECONDS = 1
M.HEADING = "RoboTools Prices"

-- Colors from TSM's default theme, so the block looks like TSM's own tooltip sections:
-- heading = "accent/main", lines = "on/surface" (LibTSMApp ThemeColorSets), % = its auction percent colors
local HEADING_R, HEADING_G, HEADING_B = 0.88, 0.73, 0
local TEXT_R, TEXT_G, TEXT_B = 0.925, 0.955, 0.955
local FLAG_R, FLAG_G, FLAG_B = 0.31, 0.97, 0.13
local PERCENT_COLORS = { -- below value: color (TSM's Theme AUCTION_PCT_COLORS)
  { 50, "ff2076f7" }, { 80, "ff4ff720" }, { 110, "ffe1f720" }, { 135, "fff77a20" }, { math.huge, "fff72d20" },
}
M.HEADING_COLOR, M.TEXT_COLOR, M.FLAG_COLOR = { HEADING_R, HEADING_G, HEADING_B }, { TEXT_R, TEXT_G, TEXT_B },
  { FLAG_R, FLAG_G, FLAG_B }

-- ============================================================================
-- Formatting
-- ============================================================================

local function Number(v)
  if v ~= math.floor(v) and math.abs(v) < 100 then return ("%.1f"):format(v) end
  v = math.floor(v + 0.5)
  local big = FormatLargeNumber or BreakUpLargeNumbers
  return big and big(v) or tostring(v)
end

local function PercentColor(v)
  for _, c in ipairs(PERCENT_COLORS) do
    if v < c[1] then return c[2] end
  end
end

-- Copper as gold/silver/copper with coin icons (the client's own helper where it has one)
local function Gold(copper)
  copper = math.floor(copper + 0.5)
  local coin = (C_CurrencyInfo and C_CurrencyInfo.GetCoinTextureString) or GetCoinTextureString
  if coin then return coin(copper) end
  if GetMoneyString then return GetMoneyString(copper, true) end
  local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
  if g > 0 then return ("%dg %ds %dc"):format(g, s, c) end
  if s > 0 then return ("%ds %dc"):format(s, c) end
  return ("%dc"):format(c)
end

-- The text for one value, or nil when the line should be hidden
function M.FormatValue(line, value)
  if type(value) ~= "number" then return nil end
  if line.format == "flag" then return value >= 1 and "" or nil end
  if line.hideZero and value == 0 then return nil end
  if line.format == "gold" then return Gold(value) end
  if line.format == "percent" then return "|c" .. PercentColor(value) .. Number(value) .. "%|r" end
  return Number(value)
end

-- ============================================================================
-- Lines for one item (cached for a second: tooltips refresh often while shown)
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

-- { { label, text, flag }, ... } for the item's tooltip block
function M.BuildLines(itemString)
  local now = GetTime and GetTime() or 0
  if cache.item == itemString and cache.lines and now - cache.time < CACHE_SECONDS then return cache.lines end
  local out = {}
  for _, line in ipairs(M.Lines()) do
    local source = strtrim(line.source or "")
    if line.on and source ~= "" and IsValid(source) then
      local text = M.FormatValue(line, TSM.PriceValue(source, itemString))
      if text then out[#out + 1] = { label = line.label ~= "" and line.label or source, text = text,
        flag = line.format == "flag" } end
    end
  end
  cache.item, cache.time, cache.lines = itemString, now, out
  return out
end

-- ============================================================================
-- Tooltip hook
-- ============================================================================

local function ModifierHeld()
  local show = M.db.global.show
  if show == "shift" then return IsShiftKeyDown and IsShiftKeyDown() end
  if show == "ctrl" then return IsControlKeyDown and IsControlKeyDown() end
  if show == "alt" then return IsAltKeyDown and IsAltKeyDown() end
  return true
end

-- The item link a tooltip is showing, or nil
local function ShownLink(tooltip)
  if TooltipUtil and TooltipUtil.GetDisplayedItem then
    local _, link = TooltipUtil.GetDisplayedItem(tooltip)
    if link then return link end
  end
  if tooltip.GetItem then
    local _, link = tooltip:GetItem()
    if type(link) == "string" then return link end
  end
end

local function AddBlock(tooltip)
  if tooltip ~= GameTooltip and tooltip ~= ItemRefTooltip then return end
  if not ModifierHeld() then return end
  local link = ShownLink(tooltip)
  if not link or not link:match("item:%d+") then return end
  local itemString = TSM.ItemString(link)
  if not itemString then return end
  local lines = M.BuildLines(itemString)
  if #lines == 0 then return end
  -- Laid out like a TSM section: a gap, the heading, then the lines indented under it
  tooltip:AddLine(" ")
  tooltip:AddLine(M.HEADING, HEADING_R, HEADING_G, HEADING_B)
  for _, l in ipairs(lines) do
    if l.flag then
      tooltip:AddLine("  " .. l.label, FLAG_R, FLAG_G, FLAG_B)
    else
      tooltip:AddDoubleLine("  " .. l.label, l.text, TEXT_R, TEXT_G, TEXT_B, TEXT_R, TEXT_G, TEXT_B)
    end
  end
end
M.AddBlock = AddBlock

-- Hooked once when the module turns on (tooltip hooks can't be removed; turning the module off
-- takes a /reload, like every module)
function M.EnableHook()
  local add = Core.Guard(M, "adding prices to an item tooltip", AddBlock)
  if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, add)
  else
    for _, tt in ipairs({ GameTooltip, ItemRefTooltip }) do
      if tt and tt.HookScript then tt:HookScript("OnTooltipSetItem", add) end
    end
  end
  -- Show-on-modifier: redraw the tooltip when the key goes down or up
  M:RegisterEvent("MODIFIER_STATE_CHANGED", function()
    if M.db.global.show == "always" or not (GameTooltip and GameTooltip:IsShown()) then return end
    if GameTooltip.RefreshData then GameTooltip:RefreshData() end
  end, "redrawing the tooltip for the show key")
end
