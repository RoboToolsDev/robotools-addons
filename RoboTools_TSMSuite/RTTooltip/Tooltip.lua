-- RT Tooltip: what you see. Adds the price block to item tooltips (laid out like a TSM tooltip section),
-- priced for the whole stack while the stack total key (Shift unless changed) is held. The lines and their
-- values come from RTTooltip.lua (the module's logic); this file never touches TSM.

local _, ns = ...
local Core, M = ns.Core, ns.RTTooltip
local Theme = Core.Theme

local INDENT = "  " -- lines sit indented under the heading, like TSM's own sections

-- ============================================================================
-- Colors: the heading in the player's TSM theme's gold, lines in its text color; flags and % in TSM's fixed
-- auction percent colors (the same in every theme), the trend in TSM's green / red
-- ============================================================================

local FLAG_PERCENT = 50 -- a flag line is the green TSM gives 50% to 80%
M.FLAG_COLOR = { Theme.PercentColor(FLAG_PERCENT) }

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

-- A number as text: one decimal for a small fraction (1.5), else rounded with thousands separators (12,345)
local function FormatNumber(value)
  if value ~= math.floor(value) and math.abs(value) < 100 then return ("%.1f"):format(value) end
  value = math.floor(value + 0.5)
  local addSeparators = FormatLargeNumber or BreakUpLargeNumbers
  return addSeparators and addSeparators(value) or tostring(value)
end

-- Copper as gold/silver/copper with coin icons (the client's own helper where it has one)
local function FormatGold(copper)
  copper = math.floor(copper + 0.5)
  local coinText = (C_CurrencyInfo and C_CurrencyInfo.GetCoinTextureString) or GetCoinTextureString
  if coinText then return coinText(copper) end
  if GetMoneyString then return GetMoneyString(copper, true) end
  return Core.Item.PlainMoney(copper)
end

-- TSM's 12x12 caret from its own icon file (Media/IconPack.tga, LibTSMApp Config/TexturePacks.lua),
-- tinted like TSM tints it. The game's texture code is |Tfile:height:width:x:y:sheetWidth:sheetHeight:
-- left:right:top:bottom:r:g:b|t. The caret sits at 134-146 across and 92-104 down the sheet and points down;
-- giving its top / bottom the other way round (%s) points it up.
local CARET = "|T" .. Core.UI.ICON_FILE .. ":12:12:0:0:256:256:134:146:%s:%d:%d:%d|t"
local CARET_UP, CARET_DOWN = "104:92", "92:104"

-- "[^3%]" in TSM's green (0% counts as up, like TSM), "[v1%]" in its red, "[---]" with no trend
function M.FormatTrend(trend)
  if not trend then return "[---]" end
  local isUp = trend >= 0
  local r, g, b = unpack(isUp and Theme.POSITIVE or Theme.NEGATIVE) -- (0 to 255, what the texture code takes)
  local caret = CARET:format(isUp and CARET_UP or CARET_DOWN, r, g, b)
  return "[" .. caret .. Theme.Code(isUp and "positive" or "negative") .. ("%d%%|r"):format(math.abs(trend)) .. "]"
end

-- The text for one value, or nil when the line should be hidden. quantity (default 1) multiplies
-- gold values only, like TSM's own tooltip with Shift held on a stack. reference: the trend line's
-- reference value (M.TrendReference), false when TSM has none for this item, nil = just the price.
function M.FormatValue(line, value, quantity, reference)
  if type(value) ~= "number" then return nil end
  if line.format == "flag" then return value > 0 and "" or nil end
  if line.hideZero and value == 0 then return nil end
  if line.format == "gold" then return FormatGold(value * (quantity or 1)) end
  if line.format == "trend" then
    local gold = FormatGold(value * (quantity or 1))
    if reference == nil then return gold end -- called without a reference: just the price
    return M.FormatTrend(M.Trend(value, reference)) .. " " .. gold
  end
  if line.format == "percent" then return Theme.PercentCode(value) .. FormatNumber(value) .. "%|r" end
  return FormatNumber(value)
end

-- ============================================================================
-- The block on item tooltips
-- ============================================================================

-- Whether the block shows now (global.show). A Custom key with nothing bound yet shows it (it never vanishes
-- silently: the options page says no key is bound), and so does a value this version doesn't know.
local function ModifierHeld()
  local show = M.db.global.show
  if not M.KEY_OFFERED[show] then return true end
  if show == "custom" and not Core.Keybinds.KeyText(M.SHOW_ACTION) then return true end
  return Core.Keybinds.ChoiceHeld(show, M.SHOW_ACTION)
end

-- The part of the game's modifier name ("LSHIFT", "RCTRL") each modifier choice looks for
local MODIFIER_TOKENS = { ctrl = "CTRL", alt = "ALT", shift = "SHIFT" }

-- Redraws the tooltip being shown (a show or stack key went down or up)
local function RefreshTooltip()
  if GameTooltip and GameTooltip:IsShown() and GameTooltip.RefreshData then GameTooltip:RefreshData() end
end

-- The two rows in the game's Keybindings (Bindings.xml); the key going down or up redraws the tooltip
Core.Keybinds.Register(M, M.SHOW_ACTION, "RT Tooltip: show prices", RefreshTooltip)
Core.Keybinds.Register(M, M.STACK_ACTION, "RT Tooltip: stack total", RefreshTooltip)

local STACK_COUNT_RETURN = 4 -- the game's GetInboxItem / GetSendMailItem give the stack size as their 4th return

-- How many the hovered slot holds, read like TSM does: bag / bank / reagent bag / warbank slots through
-- the item's GUID, mailbox items through the tooltip's getter. 1 for anything else.
local function StackCount(tooltip, data)
  local location = Core.Item.TooltipBagLocation(data)
  if location then
    if C_Item.GetStackCount then return C_Item.GetStackCount(location) end
    local slotInfo = C_Container and C_Container.GetContainerItemInfo(location.bagID, location.slotIndex)
    return slotInfo and slotInfo.stackCount
  end
  -- Otherwise ask the game function that filled the tooltip, with the arguments it was called with
  local filledBy = Core.Item.TooltipSource(tooltip)
  local getter, args = filledBy and filledBy.getterName, filledBy and filledBy.getterArgs
  if type(args) ~= "table" then return 1 end
  if getter == "GetInboxItem" and GetInboxItem then -- (mail index, attachment index)
    return (select(STACK_COUNT_RETURN, GetInboxItem(args[1], args[2] or 1)))
  end
  if getter == "GetSendMailItem" and GetSendMailItem then -- (attachment index)
    return (select(STACK_COUNT_RETURN, GetSendMailItem(args[1])))
  end
  if getter == "GetBagItem" and C_Container then -- (bag, slot)
    local slotInfo = C_Container.GetContainerItemInfo(args[1], args[2])
    return slotInfo and slotInfo.stackCount
  end
  return 1
end
M.StackCount = StackCount

-- The stack size to price while the stack total key is held (global.stackKey, Shift unless changed; 1 without
-- the key, for single items, or if it can't be read)
local function Quantity(tooltip, data)
  if not Core.Keybinds.ChoiceHeld(M.db.global.stackKey, M.STACK_ACTION) then return 1 end
  -- (the extra parentheses keep it to one value: with no stack size to read there's nothing returned at all,
  -- and tonumber() with nothing is an error)
  local stackSize = tonumber((Core.SafeCall(M, "reading the stack size", StackCount, tooltip, data)))
  return stackSize and stackSize > 1 and math.floor(stackSize) or 1
end

local function AddBlock(tooltip, data)
  if tooltip ~= GameTooltip and tooltip ~= ItemRefTooltip then return end
  if not ModifierHeld() then return end
  local link = Core.Item.TooltipLink(tooltip)
  if not link or not link:match("item:%d+") then return end
  local itemString = M.ItemString(link)
  if not itemString then return end
  -- Shift on a stack: gold lines are for the whole stack and their label ends in " x20", like TSM's
  local quantity = Quantity(tooltip, data)
  local rows = {} -- what gets drawn: { label, text, flag, color } for each line with something to show
  -- (whether TSM priced any flag line, whether one showed, and where a "No Suggestion" line goes if none did:
  -- after the last flag line)
  local flagsPriced, suggested, noSuggestionAt = false, false, nil
  local isBound = Core.Item.TooltipIsBound(data) -- (a soulbound copy may get Vendor Item for Disenchant)
  -- Is this copy in an equipment set? By its bag slot when the tooltip knows it, else by the item
  local location = Core.Item.TooltipBagLocation(data)
  local bag, slot = nil, nil
  if location and location.GetBagAndSlot then bag, slot = location:GetBagAndSlot() end
  local inSet = Core.Item.InEquipmentSet(bag, slot, tonumber(link:match("item:(%d+)")))
  local classID = Core.Item.ClassID(link)
  local facts = { inSet = inSet, isQuest = Core.Item.IsQuestItem(bag, slot, classID),
    isKey = Core.Item.IsKey(bag, classID) }
  -- (each priced line: { line, source, value, reference })
  local copyLines, verdict = M.LinesForCopy(M.BuildLines(itemString), itemString, isBound, facts)
  for _, priced in ipairs(copyLines) do
    local line = priced.line
    local text = M.FormatValue(line, priced.value, quantity, priced.reference)
    if text then
      local label = line.label ~= "" and line.label or priced.source
      local isGold = line.format == "gold" or line.format == "trend"
      if quantity > 1 and isGold then label = label .. " x" .. quantity end
      rows[#rows + 1] = { label = label, text = text, flag = line.format == "flag", color = M.LineColor(line) }
    end
    if line.format == "flag" then
      flagsPriced, suggested = true, suggested or text ~= nil
      noSuggestionAt = #rows + 1
    end
  end
  -- TSM priced the flag lines (Suggest: Post Auction / Disenchant / Vendor Item) and none said 1: say so, so an
  -- item with nothing to do (soulbound, no vendor value) reads as "nothing to do", not as missing lines. (No
  -- value at all, like TSM not having those sources: nothing is said.)
  if flagsPriced and not suggested and not verdict.isKept then
    table.insert(rows, noSuggestionAt or #rows + 1,
      { label = Core.Config.NO_SUGGESTION, flag = true, color = { Theme.Color("textDim") } })
  end
  -- Something you keep says why, in place of any suggestion (the DNS flag, or an equipment set: kept, whatever
  -- its other flags say)
  local keepText = verdict.isKept and Core.Config.KEEP_REASON_TEXT[verdict.why]
  if keepText then
    rows[#rows + 1] = { label = keepText.name, text = keepText.text, color = M.DefaultTextColor() }
  end
  -- Last: where the item is. Group = its TSM group (Ungrouped when it has none), RT Group = its RT group (where the
  -- catalog files it). (The block only shows for an item that has something else to say.)
  local category = M.CategoryText(itemString)
  if #rows > 0 or category then
    rows[#rows + 1] = { label = "TSM Group", text = M.GroupText(itemString), color = M.DefaultTextColor() }
  end
  if category then rows[#rows + 1] = { label = "RT Group", text = category, color = M.DefaultTextColor() } end
  if #rows == 0 then return end
  -- Laid out like a TSM section: a gap, the heading, then the lines indented under it
  tooltip:AddLine(" ")
  tooltip:AddLine(M.Heading(), unpack(M.HeadingColor()))
  for _, row in ipairs(rows) do
    local r, g, b = unpack(row.color)
    if row.flag then
      tooltip:AddLine(INDENT .. row.label, r, g, b)
    else
      tooltip:AddDoubleLine(INDENT .. row.label, row.text, r, g, b, r, g, b)
    end
  end
end
M.AddBlock = AddBlock

-- Hooked once when the module turns on (tooltip hooks can't be removed; turning the module off
-- takes a /reload, like every module). From M:OnEnable (RTTooltip.lua).
function M.EnableHook()
  local guardedAddBlock = Core.Guard(M, "adding prices to an item tooltip", AddBlock)
  if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, guardedAddBlock)
  else
    for _, itemTooltip in ipairs({ GameTooltip, ItemRefTooltip }) do
      if itemTooltip and itemTooltip.HookScript then
        itemTooltip:HookScript("OnTooltipSetItem", guardedAddBlock)
      end
    end
  end
  -- Redraw the tooltip when the show key or the stack key goes down or up (a Custom key redraws through its
  -- binding, above)
  M:RegisterEvent("MODIFIER_STATE_CHANGED", function(_, key)
    if type(key) ~= "string" then return end
    for _, choice in ipairs({ M.db.global.show, M.db.global.stackKey }) do
      local token = MODIFIER_TOKENS[choice]
      if token and key:find(token) then
        RefreshTooltip()
        return
      end
    end
  end, "redrawing the tooltip for the show key")
end
