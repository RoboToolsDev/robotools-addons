--- RT Tooltip: turns the lines' values into rows on the item tooltips. Drawing.lua puts them there

local _, ns = ...
local Core, M = ns.Core, ns.RTTooltip
local Theme = Core.Theme

local FLAG_PERCENT = 50 -- a flag line is the green TSM gives 50% to 80%
M.FLAG_COLOR = { Theme.GetPercentColor(FLAG_PERCENT) }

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
  if line.format == "header" or line.format == M.BLOCK_FORMAT then
    return line.color or M.GetHeadingColor()
  end
  return line.color or (line.format == "flag" and M.FLAG_COLOR or M.GetDefaultTextColor())
end

--- Formatting a value

--- Write a number: one decimal for a small fraction, else rounded with thousands separators
local function FormatNumber(value)
  if value ~= math.floor(value) and math.abs(value) < 100 then
    return ("%.1f"):format(value)
  end

  value = math.floor(value + 0.5)
  local addSeparators = FormatLargeNumber or BreakUpLargeNumbers
  return addSeparators and addSeparators(value) or tostring(value)
end

local FormatGold = Core.Item.GetMoneyText

-- TSM's caret, from its own icon file. It points down, and swapping its top and bottom (%s) points it up
local CARET = "|T" .. Core.UI.ICON_FILE .. ":12:12:0:0:256:256:134:146:%s:%d:%d:%d|t"
local CARET_UP, CARET_DOWN = "104:92", "92:104"

-- One plain dash for no trend, since TSM's own "[---]" read as noise
local NO_TREND = "-"
M.NO_VALUE = NO_TREND

--- Write a trend: "[^3%]" in TSM's green (0% counts as up, like TSM), "[v1%]" in its red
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

--- Write one value, or return nil when the line should be hidden. quantity multiplies gold values only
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

--- The block on item tooltips

--- Check whether the block shows now. A Custom key with nothing bound yet shows it, so it never vanishes silently
local function ShouldShowBlock()
  local show = M.db.global.show
  if not M.KEY_OFFERED[show] then
    return true
  end

  if show == "custom" and not Core.Keybinds.GetKeyText(M.SHOW_ACTION) then
    return true
  end

  return Core.Keybinds.IsChoiceHeld(show, M.SHOW_ACTION)
end

-- The part of the game's modifier name ("LSHIFT", "RCTRL") each choice looks for
local MODIFIER_TOKENS = { ctrl = "CTRL", alt = "ALT", shift = "SHIFT" }

--- Redraw the item tooltips on screen
local function RefreshTooltip()
  for _, itemTooltip in ipairs({ GameTooltip, ItemRefTooltip }) do
    -- Only with an item on it: a player's or a mob's can hold secret colors in a fight, and our redraw errors on them
    local hasItem = itemTooltip:IsShown() and Core.Item.GetTooltipLink(itemTooltip)
    if hasItem and itemTooltip.RefreshData then
      itemTooltip:RefreshData()
    end
  end
end

-- The two rows in the game's Keybindings (Bindings.xml)
Core.Keybinds.Register(M, M.SHOW_ACTION, "RT Tooltip: show prices", RefreshTooltip)
Core.Keybinds.Register(M, M.STACK_ACTION, "RT Tooltip: stack total", RefreshTooltip)

local STACK_COUNT_RETURN = 4 -- GetInboxItem and GetSendMailItem give the stack size as their 4th return

--- Count how many the hovered slot holds, or 1 for anything else
local function CountStack(tooltip, data)
  local location = Core.Item.GetTooltipBagLocation(data)
  if location then
    if C_Item.GetStackCount then
      return C_Item.GetStackCount(location)
    end

    local entry = Core.Bags.GetSlot(location.bagID, location.slotIndex)
    return entry and entry.count
  end

  -- Otherwise ask the game function that filled the tooltip, with the arguments it was called with
  local filledBy = Core.Item.GetTooltipSource(tooltip)
  local getter, args = filledBy and filledBy.getterName, filledBy and filledBy.getterArgs
  if type(args) ~= "table" then
    return 1
  end

  if getter == "GetInboxItem" and GetInboxItem then
    return (select(STACK_COUNT_RETURN, GetInboxItem(args[1], args[2] or 1)))
  end

  if getter == "GetSendMailItem" and GetSendMailItem then
    return (select(STACK_COUNT_RETURN, GetSendMailItem(args[1])))
  end

  if getter == "GetBagItem" then
    local entry = Core.Bags.GetSlot(args[1], args[2])
    return entry and entry.count
  end

  return 1
end

M.CountStack = CountStack

--- Get the stack size to price while the stack total key is held, else 1
local function GetQuantity(tooltip, data)
  if not Core.Keybinds.IsChoiceHeld(M.db.global.stackKey, M.STACK_ACTION) then
    return 1
  end

  -- The extra parentheses keep it to one value: with nothing to read nothing is returned, and tonumber() errors on that
  local stackSize = tonumber((Core.RunSafely(M, "reading the stack size", CountStack, tooltip, data)))
  return stackSize and stackSize > 1 and math.floor(stackSize) or 1
end

--- Make the Suggest's row: what to do with the copy being hovered
---@param line table
---@param suggest table M.GetSuggestForCopy's
---@param hasValue boolean
---@return table|nil
function M.BuildSuggestRow(line, suggest, hasValue)
  if not (suggest.isKept or suggest.kind) then
    return hasValue and { label = Core.Config.NO_SUGGESTION, flag = true, color = { Theme.GetColor("textDim") } } or nil
  end

  local flag = not suggest.isKept and Core.Flags.GetRow(suggest.kind)
  local ownColor = flag and (flag.color or M.FLAG_COLOR) or M.GetDefaultTextColor()
  local name = line.label ~= "" and line.label or Core.Config.SUGGEST_NAME
  return { label = name .. ": " .. Core.Suggest.GetSuggestText(suggest), flag = true, color = line.color or ownColor }
end

--- Get a line's value for the copy in a bag slot: with used charges the game pays less than TSM's Vendor Sell says
local function GetValueForCopy(pricedLine, entry, data)
  -- One item only: the game's price is for the whole stack
  local isVendorSell = pricedLine.source:lower() == Core.Config.NET_SOURCES.vendorSell
  if not (isVendorSell and pricedLine.value and entry and entry.count == 1) then
    return pricedLine.value
  end

  local gamePrice = Core.Item.GetTooltipSellPrice(data)
  return gamePrice and math.min(gamePrice, pricedLine.value) or pricedLine.value
end

--- Work out the rows for the item on a tooltip, and draw them
local function AddBlock(tooltip, data)
  if tooltip ~= GameTooltip and tooltip ~= ItemRefTooltip then
    return
  end

  if not ShouldShowBlock() then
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
  local quantity = GetQuantity(tooltip, data)

  -- What gets drawn: { label, text, flag, color } for a line, { section, label, color, format } for a header or divider
  local rows = {}
  if M.IsHeadingOn() then
    rows[1] = { section = "header", label = M.GetHeading(), color = M.GetHeadingColor() }
  end

  local hasValue = false -- whether any line has a value

  -- The Suggest's row goes in last, since what it says needs hasValue
  local suggestLine, suggestAt = nil, nil
  local pricedLines = M.BuildLines(itemString)

  -- The Suggest for a copy in a bag slot is asked through the core's entry for it, so the bags and mail say the same
  local location = Core.Item.GetTooltipBagLocation(data)
  local entry = nil
  if location and location.GetBagAndSlot then
    entry = Core.Bags.GetSlot(location:GetBagAndSlot())
  end

  -- The slot changed under the tooltip
  if entry and M.GetItemString(entry.link) ~= itemString then
    entry = nil
  end

  local suggest = M.GetSuggestForCopy(
    itemString,
    link,
    entry,
    not entry and Core.Item.IsTooltipBound(data),
    not entry and Core.Item.IsTooltipWorn(data)
  )

  for _, pricedLine in ipairs(pricedLines) do
    local line = pricedLine.line
    local text = pricedLine.text
      or M.FormatValue(line, GetValueForCopy(pricedLine, entry, data), quantity, pricedLine.reference)
    if pricedLine.isSuggest then
      suggestLine, suggestAt = line, #rows + 1
    elseif pricedLine.section then
      local label = line.label ~= "" and line.label or M.GetSourceSection(pricedLine.source).label
      rows[#rows + 1] =
        { section = pricedLine.section, label = label, color = M.GetLineColor(line), format = line.format }
    elseif pricedLine.block then
      rows[#rows + 1] = M.BuildTableRow(pricedLine, quantity)
    elseif text then
      local label = line.label ~= "" and line.label or pricedLine.source
      local isGold = line.format == "gold" or line.format == "trend"
      if quantity > 1 and isGold then
        label = label .. " x" .. quantity
      end

      rows[#rows + 1] = { label = label, text = text, flag = line.format == "flag", color = M.GetLineColor(line) }
    end

    hasValue = hasValue or not pricedLine.section and (pricedLine.block or text) ~= nil
  end

  local suggestRow = suggestLine and M.BuildSuggestRow(suggestLine, suggest, hasValue)
  if suggestRow then
    table.insert(rows, suggestAt, suggestRow)
  end

  M.DrawRows(tooltip, M.GetRowsToDraw(rows))
end

--- Put the block on item tooltips. A tooltip hook can't be taken off, so turning the module off takes a reload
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

  -- Another of the player's accounts changed the lines, or what the Suggest is worked out from
  Core.AccountSync.OnArrived(function()
    M.OnSettingsChanged()
    RefreshTooltip()
  end)

  -- A Custom key redraws through its binding, above
  M:RegisterEvent("MODIFIER_STATE_CHANGED", function(_, key)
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
  end, "redrawing the tooltip for the show key")
end
