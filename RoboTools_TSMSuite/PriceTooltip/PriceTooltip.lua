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

local function Line(source, label, format, on, hideZero)
  return { source = source, label = label, format = format, on = on, hideZero = hideZero ~= false }
end

-- The guide's custom sources, grouped: prices, market activity, best action, then the extras (off)
local DEFAULT_LINES = {
  Line("minbuyout", "Min Buyout", "gold", true),
  Line("mktavgprice", "Market Avg", "gold", true),
  Line("dbmarket", "Market Value", "trend", true),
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
}

local M = Core:NewModule("PriceTooltip", {
  title = "Price Tooltip",
  description = "Adds any TSM sources to item tooltips, in your order, with your own names and colors.",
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

function M.Heading()
  local h = M.db.global.heading
  return type(h) == "string" and h ~= "" and h or M.HEADING
end

-- Default heading / text colors: the TSM theme's gold and text color while the Suite matches TSM's theme
-- (Core/Theme.lua), else TSM's Default theme values above
function M.DefaultHeadingColor()
  return Core.Theme.Enabled() and Core.Theme.Palette().accent or M.HEADING_COLOR
end

function M.DefaultTextColor()
  return Core.Theme.Enabled() and Core.Theme.Palette().text or M.TEXT_COLOR
end

function M.HeadingColor()
  return M.db.global.headingColor or M.DefaultHeadingColor()
end

-- A line's color: its own, or the default for its format
function M.LineColor(line)
  return line.color or (line.format == "flag" and M.FLAG_COLOR or M.DefaultTextColor())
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
    builtIn[#builtIn + 1] = { key = s.key:lower(), label = s.label, custom = false, format = BuiltInFormat(s.key:lower()) }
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

-- TSM's market trend, the same way its AuctionDB tooltip works it out: the % the value is above (or
-- below) the reference, rounded half up. nil when there's no reference to compare to.
function M.Trend(value, reference)
  if type(value) ~= "number" or type(reference) ~= "number" or reference == 0 then return nil end
  return math.floor((value - reference) * 100 / reference + 0.5)
end

-- TSM's 12x12 caret from its own icon file (Media/IconPack.tga, LibTSMApp Config/TexturePacks.lua),
-- tinted like TSM tints it. It points down; flipping the top / bottom coords points it up.
local CARET = "|TInterface\\Addons\\TradeSkillMaster\\Media\\IconPack.tga:12:12:0:0:256:256:134:146:%s:%d:%d:%d|t"

-- "[^3%]" in TSM's green (0% counts as up, like TSM), "[v1%]" in its red, "[---]" with no trend
function M.FormatTrend(trend)
  if not trend then return "[---]" end
  local up = trend >= 0
  local c = up and Core.Theme.POSITIVE or Core.Theme.NEGATIVE
  local caret = CARET:format(up and "104:92" or "92:104", c[1], c[2], c[3])
  return "[" .. caret .. ("|cff%02x%02x%02x%d%%|r"):format(c[1], c[2], c[3], math.abs(trend)) .. "]"
end

-- The text for one value, or nil when the line should be hidden. quantity (default 1) multiplies
-- gold values only, like TSM's own tooltip with Shift held on a stack. reference: the trend line's
-- reference value (M.TrendReference), false when TSM has none for this item, nil = just the price.
function M.FormatValue(line, value, quantity, reference)
  if type(value) ~= "number" then return nil end
  if line.format == "flag" then return value >= 1 and "" or nil end
  if line.hideZero and value == 0 then return nil end
  if line.format == "gold" then return Gold(value * (quantity or 1)) end
  if line.format == "trend" then
    local gold = Gold(value * (quantity or 1))
    if reference == nil then return gold end -- called without a reference: just the price
    return M.FormatTrend(M.Trend(value, reference)) .. " " .. gold
  end
  if line.format == "percent" then return "|c" .. PercentColor(value) .. Number(value) .. "%|r" end
  return Number(value)
end

-- ============================================================================
-- Lines for one item (cached for a second: tooltips refresh often while shown)
-- ============================================================================

local cache = { item = nil, quantity = nil, time = 0, lines = nil }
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

-- { { label, text, flag, color }, ... } for the item's tooltip block. quantity > 1 (Shift on a stack):
-- gold lines are for the whole stack and their label ends in " x20", like TSM's.
function M.BuildLines(itemString, quantity)
  quantity = quantity or 1
  local now = GetTime and GetTime() or 0
  if cache.item == itemString and cache.quantity == quantity and cache.lines and now - cache.time < CACHE_SECONDS then
    return cache.lines
  end
  local out = {}
  for _, line in ipairs(M.Lines()) do
    local source = strtrim(line.source or "")
    if line.on and source ~= "" and IsValid(source) then
      local value, reference = TSM.PriceValue(source, itemString), nil
      local refSource = line.format == "trend" and M.TrendReference(source)
      if refSource and value then
        reference = IsValid(refSource) and TSM.PriceValue(refSource, itemString) or false
      end
      local text = M.FormatValue(line, value, quantity, reference)
      if text then
        local label = line.label ~= "" and line.label or source
        local isGold = line.format == "gold" or line.format == "trend"
        if quantity > 1 and isGold then label = label .. " x" .. quantity end
        out[#out + 1] = { label = label, text = text, flag = line.format == "flag", color = M.LineColor(line) }
      end
    end
  end
  cache.item, cache.quantity, cache.time, cache.lines = itemString, quantity, now, out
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

-- How many the hovered slot holds, read like TSM does: bag / bank / reagent bag / warbank slots through
-- the item's GUID, mailbox items through the tooltip's getter. 1 for anything else.
local function StackCount(tooltip, data)
  if type(data) == "table" and data.guid and C_Item and C_Item.GetItemLocation then
    local loc = C_Item.GetItemLocation(data.guid)
    if loc and loc.IsBagAndSlot and loc:IsBagAndSlot() then
      if C_Item.GetStackCount then return C_Item.GetStackCount(loc) end
      local info = C_Container and C_Container.GetContainerItemInfo(loc.bagID, loc.slotIndex)
      return info and info.stackCount
    end
  end
  local info = tooltip.processingInfo
  if type(info) ~= "table" and tooltip.GetPrimaryTooltipInfo then info = tooltip:GetPrimaryTooltipInfo() end
  local getter, args = type(info) == "table" and info.getterName, type(info) == "table" and info.getterArgs
  if type(args) ~= "table" then return 1 end
  if getter == "GetInboxItem" and GetInboxItem then return (select(4, GetInboxItem(args[1], args[2] or 1))) end
  if getter == "GetSendMailItem" and GetSendMailItem then return (select(4, GetSendMailItem(args[1]))) end
  if getter == "GetBagItem" and C_Container then
    local slot = C_Container.GetContainerItemInfo(args[1], args[2])
    return slot and slot.stackCount
  end
  return 1
end
M.StackCount = StackCount

-- The stack size to price while Shift is held (1 without Shift, for single items, or if it can't be read)
local function Quantity(tooltip, data)
  if not (IsShiftKeyDown and IsShiftKeyDown()) then return 1 end
  local n = tonumber(Core.SafeCall(M, "reading the stack size", StackCount, tooltip, data))
  return n and n > 1 and math.floor(n) or 1
end

local function AddBlock(tooltip, data)
  if tooltip ~= GameTooltip and tooltip ~= ItemRefTooltip then return end
  if not ModifierHeld() then return end
  local link = ShownLink(tooltip)
  if not link or not link:match("item:%d+") then return end
  local itemString = TSM.ItemString(link)
  if not itemString then return end
  local lines = M.BuildLines(itemString, Quantity(tooltip, data))
  if #lines == 0 then return end
  -- Laid out like a TSM section: a gap, the heading, then the lines indented under it
  tooltip:AddLine(" ")
  local h = M.HeadingColor()
  tooltip:AddLine(M.Heading(), h[1], h[2], h[3])
  for _, l in ipairs(lines) do
    local r, g, b = l.color[1], l.color[2], l.color[3]
    if l.flag then
      tooltip:AddLine("  " .. l.label, r, g, b)
    else
      tooltip:AddDoubleLine("  " .. l.label, l.text, r, g, b, r, g, b)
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
  -- Redraw the tooltip when the show key or Shift (stack prices) goes down or up
  M:RegisterEvent("MODIFIER_STATE_CHANGED", function(_, key)
    local shift = type(key) == "string" and key:find("SHIFT")
    if (M.db.global.show == "always" and not shift) or not (GameTooltip and GameTooltip:IsShown()) then return end
    if GameTooltip.RefreshData then GameTooltip:RefreshData() end
  end, "redrawing the tooltip for the show key")
end
