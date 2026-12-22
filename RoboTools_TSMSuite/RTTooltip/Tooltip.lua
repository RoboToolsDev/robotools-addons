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

-- A line's color: its own, or the default for its format (a header's: the block's own heading's)
function M.LineColor(line)
  if line.format == "header" then return line.color or M.HeadingColor() end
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

-- Copper as gold/silver/copper with coin icons (the core's one money look, the same as the bags')
local FormatGold = Core.Item.MoneyText

-- TSM's 12x12 caret from its own icon file (Media/IconPack.tga, LibTSMApp Config/TexturePacks.lua),
-- tinted like TSM tints it. The game's texture code is |Tfile:height:width:x:y:sheetWidth:sheetHeight:
-- left:right:top:bottom:r:g:b|t. The caret sits at 134-146 across and 92-104 down the sheet and points down;
-- giving its top / bottom the other way round (%s) points it up.
local CARET = "|T" .. Core.UI.ICON_FILE .. ":12:12:0:0:256:256:134:146:%s:%d:%d:%d|t"
local CARET_UP, CARET_DOWN = "104:92", "92:104"

-- "[^3%]" in TSM's green (0% counts as up, like TSM), "[v1%]" in its red, one plain dash with no trend (TSM's own
-- "[---]" read as noise)
local NO_TREND = "-"
function M.FormatTrend(trend)
  if not trend then return NO_TREND end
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
-- The Crafting and Disenchant blocks (Blocks.lua says what they hold): a main row, then the mats indented under it
-- ============================================================================

local MATS_UNKNOWN = "Mats not known for this item level"
local COUNT_STEP = 1000 -- a mat's count to three decimals, as TSM has it (a cast that makes 200 takes 0.01 of a mat)

-- "20" of 20, "0.01" of 0.0100: a count with no zeros to spare
local function CountText(count)
  return ("%.10g"):format(math.floor(count * COUNT_STEP + 0.5) / COUNT_STEP)
end

-- A mat's chance: "75%", "about 20%" where the guides disagree, "under 1%"
local function ChanceText(mat)
  local lead = mat.isUnder and "under " or mat.isAbout and "about " or ""
  return lead .. CountText(mat.chance) .. "%"
end

-- Adds a block's rows to the ones being drawn. quantity = the stack being priced: it multiplies the money and a
-- recipe's mat counts, never a chance or how many one item can drop. A disenchant row's money: one of the
-- mat, then dim in parentheses what the row adds to an average disenchant.
local function AddBlockRows(rows, priced, quantity)
  local line, block = priced.line, priced.block
  local color = M.LineColor(line)
  local function AddRow(label, text) -- (no text: the label alone, as a flag line is drawn)
    rows[#rows + 1] = { label = label, text = text, flag = not text, color = color }
  end
  local label = line.label ~= "" and line.label or M.BLOCK_LABELS[priced.source:lower()]
  if quantity > 1 then label = label .. " x" .. quantity end
  local text = block.total and FormatGold(block.total * quantity) or NO_TREND
  if block.profit then
    local code = Theme.Code(block.profit >= 0 and "positive" or "negative")
    text = ("%s (%s%s|r profit)"):format(text, code, FormatGold(block.profit * quantity))
  end
  AddRow(label, text)
  if block.isUnknown then AddRow(INDENT .. MATS_UNKNOWN) end
  for _, mat in ipairs(block.mats) do
    if block.isCrafting then
      local count = mat.quantity * quantity
      AddRow(("%s%s x%s"):format(INDENT, mat.name, CountText(count)),
        mat.price and FormatGold(mat.price * count) or NO_TREND)
    else
      local range = mat.least == mat.most and tostring(mat.least) or ("%d to %d"):format(mat.least, mat.most)
      local money = mat.price and FormatGold(mat.price * quantity) or NO_TREND
      if mat.worth then
        money = ("%s %s(%s)|r"):format(money, Theme.Code("textDim"), FormatGold(mat.worth * quantity))
      end
      AddRow(("%s%s: %s, %s"):format(INDENT, mat.name, ChanceText(mat), range), money)
    end
  end
end

-- ============================================================================
-- Headers and dividers (Sections.lua says which show)
-- ============================================================================

local TEXT_INSET = 10 -- from the edge of the game's tooltip to its text, each side (the game's own number)

-- The thin lines drawn on each tooltip: thinLines[tooltip] = { textures..., used = how many show }, reused. A tooltip
-- is as wide as its longest line, known only once the game lays it out, so they follow its width.
local thinLines = {}

local function FitThinLines(tooltip)
  local lines = thinLines[tooltip]
  if not lines or lines.used == 0 then return end
  local width = math.max((tooltip:GetWidth() or 0) - TEXT_INSET * 2, 1)
  for index = 1, lines.used do lines[index]:SetWidth(width) end
end

local function HideThinLines(tooltip)
  local lines = thinLines[tooltip]
  if not lines or lines.used == 0 then return end
  for index = 1, lines.used do lines[index]:Hide() end
  lines.used = 0
end

-- The tooltip's own lines go each time the game fills it again, so ours go with them
local function ThinLinesOf(tooltip)
  if not thinLines[tooltip] then
    thinLines[tooltip] = { used = 0 }
    tooltip:HookScript("OnTooltipCleared", Core.Guard(M, "clearing a tooltip's dividers", HideThinLines))
    tooltip:HookScript("OnSizeChanged", Core.Guard(M, "fitting a tooltip's dividers", FitThinLines))
  end
  return thinLines[tooltip]
end

-- Adds a divider: an empty line, with a thin line through its middle unless it's a blank one
local function AddDivider(tooltip, format)
  tooltip:AddLine(" ")
  if format == "blank" then return end
  local text = _G[(tooltip:GetName() or "") .. "TextLeft" .. tooltip:NumLines()]
  if not text then return end
  local lines = ThinLinesOf(tooltip)
  lines.used = lines.used + 1
  local thinLine = lines[lines.used]
  if not thinLine then
    thinLine = tooltip:CreateTexture(nil, "ARTWORK")
    thinLine:SetHeight(1)
    lines[lines.used] = thinLine
  end
  thinLine:SetColorTexture(Theme.Color("textDim"))
  thinLine:ClearAllPoints()
  thinLine:SetPoint("LEFT", text, "LEFT", 0, 0)
  thinLine:Show()
  FitThinLines(tooltip)
end

-- Draws the rows, laid out like a TSM section: a gap, a heading, then the lines indented under it (no gap where a
-- divider already made one)
local function DrawRows(tooltip, rows)
  local previous
  for _, row in ipairs(rows) do
    if row.section == "divider" then
      AddDivider(tooltip, row.format)
    elseif row.section == "header" then
      if previous ~= "divider" then tooltip:AddLine(" ") end
      tooltip:AddLine(row.label, unpack(row.color))
    else
      local r, g, b = unpack(row.color)
      if row.flag then
        tooltip:AddLine(INDENT .. row.label, r, g, b)
      else
        tooltip:AddDoubleLine(INDENT .. row.label, row.text, r, g, b, r, g, b)
      end
    end
    previous = row.section
  end
end

-- ============================================================================
-- The block on item tooltips
-- ============================================================================

-- Whether the block shows now (global.show). A Custom key with nothing bound yet shows it (it never vanishes
-- silently: the options page says no key is bound), and so does a value this version doesn't know.
local function ShouldShowBlock()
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
    local entry = Core.Bags.SlotAt(location.bagID, location.slotIndex)
    return entry and entry.count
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
  if getter == "GetBagItem" then -- (bag, slot)
    local entry = Core.Bags.SlotAt(args[1], args[2])
    return entry and entry.count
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
  if not ShouldShowBlock() then return end
  local link = Core.Item.TooltipLink(tooltip)
  if not Core.Item.ItemID(link) then return end -- (not an item: nothing to price)
  local itemString = M.ItemString(link)
  if not itemString then return end
  -- (once per tooltip: a theme switched in TSM shows here too, and in any window of ours already open)
  if Theme.ReadTSMTheme() then Theme.Refresh() end
  -- The stack key held on a stack: gold lines are for the whole stack and their label ends in " x20", like TSM's
  local quantity = Quantity(tooltip, data)
  -- What gets drawn: { label, text, flag, color } for each line with something to show, and { section = "header" /
  -- "divider", label, color, format }: the block's own heading first, then the player's
  local rows = { { section = "header", label = M.Heading(), color = M.HeadingColor() } }
  -- (whether TSM priced any flag line, whether one showed, and where a "No Suggestion" line goes if none did:
  -- after the last flag line)
  local flagsPriced, suggested, noSuggestionAt = false, false, nil
  local pricedLines = M.BuildLines(itemString) -- (each priced line: { line, source, value, reference })
  -- The copy in a bag slot is asked about through the core's entry for that slot (bound, in a set, its quality and
  -- quest facts: the same answer the bags and the mailbox give); anything else by the item (M.SuggestForCopy)
  local location = Core.Item.TooltipBagLocation(data)
  local entry = nil
  if location and location.GetBagAndSlot then entry = Core.Bags.SlotAt(location:GetBagAndSlot()) end
  if entry and M.ItemString(entry.link) ~= itemString then entry = nil end -- (the slot changed under the tooltip)
  local suggest = M.SuggestForCopy(itemString, link, entry, not entry and Core.Item.TooltipIsBound(data))
  local copyLines = M.LinesForCopy(pricedLines, suggest)
  local suggestAt = nil -- (where a kept item's line goes: M.BuildLines' suggestAt, as a row)
  for index, priced in ipairs(copyLines) do
    local line = priced.line
    if index == copyLines.suggestAt then suggestAt = #rows + 1 end
    local text = priced.text or M.FormatValue(line, priced.value, quantity, priced.reference)
    if priced.section then
      local label = line.label ~= "" and line.label or M.SectionOf(priced.source).label
      rows[#rows + 1] = { section = priced.section, label = label, color = M.LineColor(line), format = line.format }
    elseif priced.block then
      AddBlockRows(rows, priced, quantity)
    elseif text then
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
  if flagsPriced and not suggested and not suggest.isKept then
    table.insert(rows, noSuggestionAt or #rows + 1,
      { label = Core.Config.NO_SUGGESTION, flag = true, color = { Theme.Color("textDim") } })
  end
  -- Something you keep says what it's kept as, as its one Suggest line in place of any other ("Suggest: DNS >
  -- Equipment / Keys / Quest", or "Suggest: DNS"; never why). Its flags are whatever they are.
  -- It comes last, or where the Suggest lines sit in a list with headers or dividers: under the player's own title.
  if suggest.isKept then
    table.insert(rows, suggestAt or #rows + 1,
      { label = Core.Config.SUGGEST_PREFIX .. Core.Suggest.KeptText(suggest.sub), flag = true,
        color = M.DefaultTextColor() })
  end
  DrawRows(tooltip, M.RowsToDraw(rows))
end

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
