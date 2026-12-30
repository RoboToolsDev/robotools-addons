-- RT Tooltip: turns the lines' values into rows on the item tooltips. Drawing.lua puts them there

local _, ns = ...
local Core, M = ns.Core, ns.RTTooltip
local Theme = Core.Theme

local FLAG_PERCENT = 50 -- a flag line is the green TSM gives 50% to 80%
M.FLAG_COLOR = { Theme.GetPercentColor(FLAG_PERCENT) }

local FormatGold = Core.Item.GetMoneyText

-- TSM's caret, from its own icon file. It points down, and swapping its top and bottom (%s) points it up
local CARET = "|T" .. Core.UI.ICON_FILE .. ":12:12:0:0:256:256:134:146:%s:%d:%d:%d|t"
local CARET_UP, CARET_DOWN = "104:92", "92:104"

-- One plain dash for no trend, since TSM's own "[---]" read as noise
local NO_TREND = "-"
M.NO_VALUE = NO_TREND

-- The part of the game's modifier name ("LSHIFT", "RCTRL") each choice looks for
local MODIFIER_TOKENS = { ctrl = "CTRL", alt = "ALT", shift = "SHIFT" }

local STACK_COUNT_RETURN = 4 -- GetInboxItem and GetSendMailItem give the stack size as their 4th return

--- Get the color of a heading without one of its own
function M.GetDefaultHeadingColor()
  return Theme.GetPalette().accent
end

--- Get the color of a line without one of its own
function M.GetDefaultTextColor()
  return Theme.GetPalette().text
end

function M.GetHeadingColor()
  return M.db.global.headingColor or M.GetDefaultHeadingColor()
end

--- Get a line's color: its own, or its format's
function M.GetLineColor(line)
  if line.color then
    return line.color
  end

  if line.format == "header" or line.format == M.BLOCK_FORMAT then
    return M.GetHeadingColor()
  end

  if line.format == "flag" then
    return M.FLAG_COLOR
  end

  return M.GetDefaultTextColor()
end

--- Formatting a value

--- Format a number: one decimal for a small fraction, else rounded with thousands separators
local function FormatNumber(value)
  if value ~= math.floor(value) and math.abs(value) < 100 then
    return ("%.1f"):format(value)
  end

  value = math.floor(value + 0.5)
  local addSeparators = FormatLargeNumber or BreakUpLargeNumbers
  return addSeparators and addSeparators(value) or tostring(value)
end

--- Format a trend: "[^3%]" in TSM's green (0% counts as up, like TSM), "[v1%]" in its red
function M.FormatTrend(trend)
  if not trend then
    return NO_TREND
  end

  local isUp = trend >= 0

  -- These are 0 to 255, what the texture code takes
  local r, g, b = unpack(isUp and Theme.POSITIVE or Theme.NEGATIVE)
  local caret = CARET:format(isUp and CARET_UP or CARET_DOWN, r, g, b)
  return "[" .. caret .. Theme.GetCode(isUp and "positive" or "negative") .. ("%d%%|r"):format(math.abs(trend)) .. "]"
end

--- Format one value, or return nil when the line should be hidden. quantity multiplies gold values only
function M.FormatValue(line, value, quantity, reference)
  if type(value) ~= "number" then
    return nil
  end

  if line.format == "flag" then
    return value > 0 and "" or nil
  end

  if line.hideZero and value == 0 then
    return nil
  end

  if line.format == "gold" then
    return FormatGold(value * (quantity or 1))
  end

  if line.format == "trend" then
    local gold = FormatGold(value * (quantity or 1))
    if reference == nil then
      return gold
    end

    return M.FormatTrend(M.CalculateTrend(value, reference)) .. " " .. gold
  end

  if line.format == "percent" then
    return Theme.GetPercentCode(value) .. FormatNumber(value) .. "%|r"
  end

  return FormatNumber(value)
end

--- Our lines on item tooltips

--- Check whether our lines show now. A Custom key with nothing bound yet shows them, so they never vanish silently
local function ShouldShowLines()
  local show = M.db.global.show
  if not M.KEY_OFFERED[show] then
    return true
  end

  if show == "custom" and not Core.Keybinds.FindKeyText(M.SHOW_ACTION) then
    return true
  end

  return Core.Keybinds.IsChoiceHeld(show, M.SHOW_ACTION)
end

--- Redraw the item tooltips on screen
local function RefreshTooltip()
  for _, itemTooltip in ipairs({ GameTooltip, ItemRefTooltip }) do
    -- Only with an item on it: a player's or a mob's can hold secret colors in a fight, and our redraw errors on them
    local hasItem = Core.GetReadable(itemTooltip:IsShown()) and Core.Item.GetTooltipLink(itemTooltip)
    if hasItem and itemTooltip.RefreshData then
      itemTooltip:RefreshData()
    end
  end
end

-- The two rows in the game's Keybindings (Bindings.xml)
Core.Keybinds.Register(M, M.SHOW_ACTION, "RT Tooltip: show prices", RefreshTooltip)
Core.Keybinds.Register(M, M.STACK_ACTION, "RT Tooltip: stack total", RefreshTooltip)

--- Count how many the hovered slot holds, or 1 for anything else
local function CountStack(tooltip, tooltipData)
  local location = Core.Item.GetTooltipBagLocation(tooltipData)
  if location then
    if C_Item.GetStackCount then
      return C_Item.GetStackCount(location)
    end

    local entry = Core.Bags.FindSlot(location.bagID, location.slotIndex)
    return entry and entry.count
  end

  -- Otherwise ask the game function that filled the tooltip, with the arguments it was called with
  local filledBy = Core.Item.GetTooltipSource(tooltip)
  local getterName, getterArguments = filledBy and filledBy.getterName, filledBy and filledBy.getterArgs
  if type(getterArguments) ~= "table" then
    return 1
  end

  if getterName == "GetInboxItem" and GetInboxItem then
    return (select(STACK_COUNT_RETURN, GetInboxItem(getterArguments[1], getterArguments[2] or 1)))
  end

  if getterName == "GetSendMailItem" and GetSendMailItem then
    return (select(STACK_COUNT_RETURN, GetSendMailItem(getterArguments[1])))
  end

  if getterName == "GetBagItem" then
    local entry = Core.Bags.FindSlot(getterArguments[1], getterArguments[2])
    return entry and entry.count
  end

  return 1
end

M.CountStack = CountStack

--- Get the stack size to price while the stack total key is held, else 1
local function GetQuantity(tooltip, tooltipData)
  if not Core.Keybinds.IsChoiceHeld(M.db.global.stackKey, M.STACK_ACTION) then
    return 1
  end

  -- The extra parentheses keep it to one value: with nothing to read nothing is returned, and tonumber() errors on that
  local stackSize = tonumber((Core.RunSafely(M, "reading the stack size", CountStack, tooltip, tooltipData)))
  return stackSize and stackSize > 1 and math.floor(stackSize) or 1
end

--- Make the Suggest's row: what to do with the copy being hovered
---@param line table
---@param suggest table M.GetSuggestForCopy's
---@param hasValue boolean
---@return table|nil
function M.BuildSuggestRow(line, suggest, hasValue)
  if not (suggest.isKept or suggest.kind) then
    if not hasValue then
      return nil
    end
    return { label = Core.Config.NO_SUGGESTION, isLabelOnly = true, color = { Theme.GetColor("textDim") } }
  end

  local flag = not suggest.isKept and Core.Flags.GetRow(suggest.kind)
  local ownColor
  if flag then
    ownColor = flag.color or M.FLAG_COLOR
  else
    ownColor = M.GetDefaultTextColor()
  end

  local name = line.label ~= "" and line.label or Core.Config.SUGGEST_NAME
  return {
    label = name .. ": " .. Core.Suggest.GetSuggestText(suggest),
    isLabelOnly = true,
    color = line.color or ownColor,
  }
end

--- Get a line's value for the copy in a bag slot: with used charges the game pays less than TSM's Vendor Sell says
local function GetValueForCopy(lineEntry, entry, tooltipData)
  -- One item only: the game's price is for the whole stack
  local isVendorSell = lineEntry.source:lower() == Core.Config.NET_SOURCES.vendorSell
  if not (isVendorSell and lineEntry.value and entry and entry.count == 1) then
    return lineEntry.value
  end

  local gamePrice = Core.Item.GetTooltipSellPrice(tooltipData)
  return gamePrice and math.min(gamePrice, lineEntry.value) or lineEntry.value
end

--- Get the core's entry for the bag slot the tooltip shows, nil anywhere else
local function FindHoveredEntry(tooltipData, itemString)
  local location = Core.Item.GetTooltipBagLocation(tooltipData)
  if not (location and location.GetBagAndSlot) then
    return nil
  end

  local entry = Core.Bags.FindSlot(location:GetBagAndSlot())

  -- The slot changed under the tooltip
  if entry and M.GetItemString(entry.link) ~= itemString then
    return nil
  end

  return entry
end

--- Make the row for a header or a divider
local function BuildSectionRow(lineEntry)
  local line = lineEntry.line
  local label = line.label ~= "" and line.label or M.GetSourceSection(lineEntry.source).label
  return { section = lineEntry.section, label = label, color = M.GetLineColor(line), format = line.format }
end

--- Make the row for a line with a value, its label saying how many a gold one is priced for
local function BuildValueRow(lineEntry, text, quantity)
  local line = lineEntry.line
  local label = line.label ~= "" and line.label or lineEntry.source
  local isGold = line.format == "gold" or line.format == "trend"
  if quantity > 1 and isGold then
    label = label .. " x" .. quantity
  end

  return { label = label, text = text, isLabelOnly = line.format == "flag", color = M.GetLineColor(line) }
end

--[[
  Make what is drawn: { label, text, isLabelOnly, color } for a line, { section, label, color, format } for a header or
  divider, and M.BuildTableRow's for a block
]]
local function BuildRows(tooltipData, itemString, link, quantity)
  local rows = {}
  if M.IsHeadingOn() then
    rows[1] = { section = "header", label = M.GetHeading(), color = M.GetHeadingColor() }
  end

  local lineEntries = M.BuildLineEntries(itemString)

  -- The Suggest for a copy in a bag slot is asked through the core's entry for it, so the bags and mail say the same
  local entry = FindHoveredEntry(tooltipData, itemString)
  local suggest = M.GetSuggestForCopy(
    itemString,
    link,
    entry,
    not entry and Core.Item.IsTooltipBound(tooltipData),
    not entry and Core.Item.IsTooltipWorn(tooltipData)
  )

  -- The Suggest's row goes in last, since what it says needs hasValue: whether any line has a value
  local suggestLine, suggestAt, hasValue = nil, nil, false

  for _, lineEntry in ipairs(lineEntries) do
    local line = lineEntry.line
    local text = lineEntry.text
      or M.FormatValue(line, GetValueForCopy(lineEntry, entry, tooltipData), quantity, lineEntry.reference)
    if lineEntry.isSuggest then
      suggestLine, suggestAt = line, #rows + 1
    elseif lineEntry.section then
      rows[#rows + 1] = BuildSectionRow(lineEntry)
    elseif lineEntry.block then
      rows[#rows + 1] = M.BuildTableRow(lineEntry, quantity)
    elseif text then
      rows[#rows + 1] = BuildValueRow(lineEntry, text, quantity)
    end

    if not lineEntry.section and (lineEntry.block or text) then
      hasValue = true
    end
  end

  local suggestRow = suggestLine and M.BuildSuggestRow(suggestLine, suggest, hasValue)
  if suggestRow then
    table.insert(rows, suggestAt, suggestRow)
  end

  return rows
end

--- Work out the rows for the item on a tooltip, and draw them
local function AddLinesToTooltip(tooltip, tooltipData)
  if tooltip ~= GameTooltip and tooltip ~= ItemRefTooltip then
    return
  end

  if not ShouldShowLines() then
    return
  end

  local link = Core.Item.GetTooltipLink(tooltip)
  if not Core.Item.GetItemID(link) then
    return
  end

  local itemString = M.GetItemString(link)
  if not itemString then
    return
  end

  -- A theme switched in TSM shows here too, and in any window of ours that's open
  if Theme.ReadTSMTheme() then
    Theme.Refresh()
  end

  -- More than 1 only on a stack, with the stack key held or set to Always
  local quantity = GetQuantity(tooltip, tooltipData)
  M.DrawRows(tooltip, M.GetRowsToDraw(BuildRows(tooltipData, itemString, link, quantity)))
end

--- Run callback for every item tooltip, through the game's newer hook or the older tooltip script
local function HookItemTooltips(callback)
  if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, callback)
    return
  end

  for _, itemTooltip in ipairs({ GameTooltip, ItemRefTooltip }) do
    if itemTooltip and itemTooltip.HookScript then
      itemTooltip:HookScript("OnTooltipSetItem", callback)
    end
  end
end

--- Redraw when the key that went down or up is one a setting waits for
local function OnModifierChanged(_, key)
  if type(key) ~= "string" then
    return
  end

  for _, choice in ipairs({ M.db.global.show, M.db.global.stackKey }) do
    local token = MODIFIER_TOKENS[choice]
    if token and key:find(token) then
      RefreshTooltip()
      return
    end
  end
end

--- Put our lines on item tooltips. A tooltip hook can't be taken off, so turning the module off takes a reload
function M.EnableHook()
  HookItemTooltips(Core.Guard(M, "adding prices to an item tooltip", AddLinesToTooltip))

  -- Another of the player's accounts changed the lines, or what the Suggest is worked out from
  Core.AccountSync.OnSettingsArrived(function()
    M.OnSettingsChanged()
    RefreshTooltip()
  end)

  -- A Custom key redraws through its binding, above
  M:RegisterEvent("MODIFIER_STATE_CHANGED", OnModifierChanged, "redrawing the tooltip for the show key")
end
