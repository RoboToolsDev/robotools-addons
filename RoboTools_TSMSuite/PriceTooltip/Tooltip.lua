-- Price Tooltip: what you see. Adds the price block to item tooltips (laid out like a TSM tooltip section),
-- priced for the whole stack while Shift is held. The lines and their values come from PriceTooltip.lua (the
-- module's logic); this file never touches TSM.

local _, ns = ...
local Core, M = ns.Core, ns.PriceTooltip
local Theme = Core.Theme

local INDENT = "  " -- lines sit indented under the heading, like TSM's own sections

-- ============================================================================
-- Colors: the heading in the player's TSM theme's gold, lines in its text color; flags and % in TSM's fixed
-- auction percent colors (the same in every theme), the trend in TSM's green / red
-- ============================================================================

local PERCENT_COLORS = { -- below value: color (TSM's Theme AUCTION_PCT_COLORS)
  { 50, "ff2076f7" }, { 80, "ff4ff720" }, { 110, "ffe1f720" }, { 135, "fff77a20" }, { math.huge, "fff72d20" },
}
M.FLAG_COLOR = { 0.31, 0.97, 0.13 } -- that same green (ff4ff720)

-- Default heading / text colors: the TSM theme's gold and text color
function M.DefaultHeadingColor()
  return Theme.Palette().accent
end

function M.DefaultTextColor()
  return Theme.Palette().text
end

function M.HeadingColor()
  return M.db.global.headingColor or M.DefaultHeadingColor()
end

-- A line's color: its own, or the default for its format
function M.LineColor(line)
  return line.color or (line.format == "flag" and M.FLAG_COLOR or M.DefaultTextColor())
end

-- ============================================================================
-- Formatting a value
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

-- TSM's 12x12 caret from its own icon file (Media/IconPack.tga, LibTSMApp Config/TexturePacks.lua),
-- tinted like TSM tints it. It points down; flipping the top / bottom coords points it up.
local CARET = "|T" .. Core.UI.ICON_FILE .. ":12:12:0:0:256:256:134:146:%s:%d:%d:%d|t"

-- "[^3%]" in TSM's green (0% counts as up, like TSM), "[v1%]" in its red, "[---]" with no trend
function M.FormatTrend(trend)
  if not trend then return "[---]" end
  local up = trend >= 0
  local c = up and Theme.POSITIVE or Theme.NEGATIVE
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
-- The block on item tooltips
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
  -- (the extra parentheses keep it to one value: with no stack size to read there's nothing returned at all,
  -- and tonumber() with nothing is an error)
  local n = tonumber((Core.SafeCall(M, "reading the stack size", StackCount, tooltip, data)))
  return n and n > 1 and math.floor(n) or 1
end

local function AddBlock(tooltip, data)
  if tooltip ~= GameTooltip and tooltip ~= ItemRefTooltip then return end
  if not ModifierHeld() then return end
  local link = ShownLink(tooltip)
  if not link or not link:match("item:%d+") then return end
  local itemString = M.ItemString(link)
  if not itemString then return end
  -- Shift on a stack: gold lines are for the whole stack and their label ends in " x20", like TSM's
  local quantity = Quantity(tooltip, data)
  local lines = {}
  for _, e in ipairs(M.BuildLines(itemString)) do
    local line = e.line
    local text = M.FormatValue(line, e.value, quantity, e.reference)
    if text then
      local label = line.label ~= "" and line.label or e.source
      if quantity > 1 and (line.format == "gold" or line.format == "trend") then label = label .. " x" .. quantity end
      lines[#lines + 1] = { label = label, text = text, flag = line.format == "flag", color = M.LineColor(line) }
    end
  end
  if #lines == 0 then return end
  -- Laid out like a TSM section: a gap, the heading, then the lines indented under it
  tooltip:AddLine(" ")
  local h = M.HeadingColor()
  tooltip:AddLine(M.Heading(), h[1], h[2], h[3])
  for _, l in ipairs(lines) do
    local r, g, b = l.color[1], l.color[2], l.color[3]
    if l.flag then
      tooltip:AddLine(INDENT .. l.label, r, g, b)
    else
      tooltip:AddDoubleLine(INDENT .. l.label, l.text, r, g, b, r, g, b)
    end
  end
end
M.AddBlock = AddBlock

-- Hooked once when the module turns on (tooltip hooks can't be removed; turning the module off
-- takes a /reload, like every module). From M:OnEnable (Options.lua).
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
