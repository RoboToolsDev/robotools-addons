--[[
  RT Tooltip: what you see. This adds the price block to item tooltips, laid out like a TSM tooltip section, and priced
  for the whole stack while the stack total key (Shift unless changed) is held.
  The lines and their values come from RTTooltip.lua, the module's logic: this file never touches TSM. It makes the
  rows, and Drawing.lua puts them on the tooltip.
]]

local _, ns = ...
local Core, M = ns.Core, ns.RTTooltip
local Theme = Core.Theme

--[[
  Colors: the heading is the gold of the player's TSM theme, and lines have its text color.
  Flags and % have TSM's fixed auction percent colors, the same in every theme, and the trend TSM's green and red.
]]

local FLAG_PERCENT = 50 -- a flag line is the green TSM gives 50% to 80%
M.FLAG_COLOR = { Theme.PercentColor(FLAG_PERCENT) }

--- Get the color of a heading without one of its own: the TSM theme's gold
function M.DefaultHeadingColor()
  return Theme.Palette().accent
end

--- Get the color of a line without one of its own: the TSM theme's text color
function M.DefaultTextColor()
  return Theme.Palette().text
end

function M.HeadingColor()
  return M.db.global.headingColor or M.DefaultHeadingColor()
end

--- Get a line's color: its own, or its format's. A header's and a table's title take the block's own heading's
function M.LineColor(line)
  if line.format == "header" or line.format == M.BLOCK_FORMAT then
    return line.color or M.HeadingColor()
  end
  return line.color or (line.format == "flag" and M.FLAG_COLOR or M.DefaultTextColor())
end

--- Formatting a value

--- Write a number: one decimal for a small fraction (1.5), else rounded with thousands separators (12,345)
local function FormatNumber(value)
  if value ~= math.floor(value) and math.abs(value) < 100 then
    return ("%.1f"):format(value)
  end

  value = math.floor(value + 0.5)
  local addSeparators = FormatLargeNumber or BreakUpLargeNumbers
  return addSeparators and addSeparators(value) or tostring(value)
end

-- The core's one look for money, gold, silver and copper with coin icons, the same as the bags'
local FormatGold = Core.Item.MoneyText

--[[
  TSM's 12x12 caret from its own icon file (Media/IconPack.tga, LibTSMApp Config/TexturePacks.lua), tinted like TSM
  does.
  The game's texture code is |Tfile:height:width:x:y:sheetWidth:sheetHeight:left:right:top:bottom:r:g:b|t.
  The caret sits at 134-146 across and 92-104 down the sheet, and points down. Giving its top and bottom the other way
  round (%s) points it up.
]]
local CARET = "|T" .. Core.UI.ICON_FILE .. ":12:12:0:0:256:256:134:146:%s:%d:%d:%d|t"
local CARET_UP, CARET_DOWN = "104:92", "92:104"

-- One plain dash for no trend, since TSM's own "[---]" read as noise. A table's cell with nothing to say has it too
local NO_TREND = "-"
M.NO_VALUE = NO_TREND

--- Write a trend: "[^3%]" in TSM's green (0% counts as up, like TSM), "[v1%]" in its red, or a dash for none
function M.FormatTrend(trend)
  if not trend then
    return NO_TREND
  end

  local isUp = trend >= 0

  -- These are 0 to 255, what the texture code takes
  local r, g, b = unpack(isUp and Theme.POSITIVE or Theme.NEGATIVE)
  local caret = CARET:format(isUp and CARET_UP or CARET_DOWN, r, g, b)
  return "[" .. caret .. Theme.Code(isUp and "positive" or "negative") .. ("%d%%|r"):format(math.abs(trend)) .. "]"
end

--[[
  Write one value, or return nil when the line should be hidden.
  quantity (default 1) multiplies gold values only, like TSM's own tooltip with Shift held on a stack.
  reference is the trend line's reference value (M.TrendReference): false when TSM has none for this item, nil for just
  the price.
]]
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

    return M.FormatTrend(M.Trend(value, reference)) .. " " .. gold
  end

  if line.format == "percent" then
    return Theme.PercentCode(value) .. FormatNumber(value) .. "%|r"
  end

  return FormatNumber(value)
end

--- The block on item tooltips

--[[
  Check whether the block shows now (global.show).
  A Custom key with nothing bound yet shows it, so it never vanishes silently (the options page says no key is bound),
  and so does a value this version doesn't know.
]]
local function ShouldShowBlock()
  local show = M.db.global.show
  if not M.KEY_OFFERED[show] then
    return true
  end

  if show == "custom" and not Core.Keybinds.KeyText(M.SHOW_ACTION) then
    return true
  end

  return Core.Keybinds.ChoiceHeld(show, M.SHOW_ACTION)
end

-- The part of the game's modifier name ("LSHIFT", "RCTRL") each modifier choice looks for
local MODIFIER_TOKENS = { ctrl = "CTRL", alt = "ALT", shift = "SHIFT" }

--- Redraw the item tooltips on screen, a chat link's too
local function RefreshTooltip()
  for _, itemTooltip in ipairs({ GameTooltip, ItemRefTooltip }) do
    -- Only with an item on it: a player's or a mob's can hold secret colors in a fight, and our redraw errors on them
    local hasItem = itemTooltip:IsShown() and Core.Item.TooltipLink(itemTooltip)
    if hasItem and itemTooltip.RefreshData then
      itemTooltip:RefreshData()
    end
  end
end

-- The two rows in the game's Keybindings (Bindings.xml). The key going down or up redraws the tooltip
Core.Keybinds.Register(M, M.SHOW_ACTION, "RT Tooltip: show prices", RefreshTooltip)
Core.Keybinds.Register(M, M.STACK_ACTION, "RT Tooltip: stack total", RefreshTooltip)

local STACK_COUNT_RETURN = 4 -- GetInboxItem and GetSendMailItem give the stack size as their 4th return

--[[
  Count how many the hovered slot holds, read like TSM does: bag, bank, reagent bag and warbank slots through the item's
  GUID, mailbox items through the tooltip's getter. It's 1 for anything else.
]]
local function StackCount(tooltip, data)
  local location = Core.Item.TooltipBagLocation(data)
  if location then
    if C_Item.GetStackCount then
      return C_Item.GetStackCount(location)
    end

    local entry = Core.Bags.SlotAt(location.bagID, location.slotIndex)
    return entry and entry.count
  end

  -- Otherwise ask the game function that filled the tooltip, with the arguments it was called with
  local filledBy = Core.Item.TooltipSource(tooltip)
  local getter, args = filledBy and filledBy.getterName, filledBy and filledBy.getterArgs
  if type(args) ~= "table" then
    return 1
  end

  -- args is the mail's index and the attachment's
  if getter == "GetInboxItem" and GetInboxItem then
    return (select(STACK_COUNT_RETURN, GetInboxItem(args[1], args[2] or 1)))
  end

  -- args is the attachment's index
  if getter == "GetSendMailItem" and GetSendMailItem then
    return (select(STACK_COUNT_RETURN, GetSendMailItem(args[1])))
  end

  -- args is the bag and the slot
  if getter == "GetBagItem" then
    local entry = Core.Bags.SlotAt(args[1], args[2])
    return entry and entry.count
  end

  return 1
end

M.StackCount = StackCount

--- Get the stack size to price while the stack total key is held, or 1 without the key or when it can't be read
local function Quantity(tooltip, data)
  if not Core.Keybinds.ChoiceHeld(M.db.global.stackKey, M.STACK_ACTION) then
    return 1
  end

  -- The extra parentheses keep it to one value: with nothing to read nothing is returned, and tonumber() errors on that
  local stackSize = tonumber((Core.SafeCall(M, "reading the stack size", StackCount, tooltip, data)))
  return stackSize and stackSize > 1 and math.floor(stackSize) or 1
end

--[[
  Make the Suggest's row: what to do with the copy being hovered ("Suggest: Vendor Item"), or "Suggest: DNS" for one the
  player keeps (never why). Each answer has its own color until the player picks one for the line.
  With nothing to do with it (soulbound with no vendor value, say) it's "No Suggestion", so it doesn't read as a missing
  line. It's nil when no line has a value to go by, since TSM may just not know the item.
]]
---@param line table
---@param suggest table M.SuggestForCopy's
---@param hasValue boolean
---@return table|nil
function M.SuggestRow(line, suggest, hasValue)
  if not (suggest.isKept or suggest.kind) then
    return hasValue and { label = Core.Config.NO_SUGGESTION, flag = true, color = { Theme.Color("textDim") } } or nil
  end

  local flag = not suggest.isKept and Core.Flags.Row(suggest.kind)
  local ownColor = flag and (flag.color or M.FLAG_COLOR) or M.DefaultTextColor()
  local name = line.label ~= "" and line.label or Core.Config.SUGGEST_NAME
  return { label = name .. ": " .. Core.Suggest.Text(suggest), flag = true, color = line.color or ownColor }
end

--- Get a line's value for the copy in a bag slot: with used charges the game pays less than TSM's Vendor Sell says
local function ValueForCopy(priced, entry, data)
  -- One item only: the game's price is for the whole stack, and items with charges don't stack
  local isVendorSell = priced.source:lower() == Core.Config.NET_SOURCES.vendorSell
  if not (isVendorSell and priced.value and entry and entry.count == 1) then
    return priced.value
  end

  local gamePrice = Core.Item.TooltipSellPrice(data)
  return gamePrice and math.min(gamePrice, priced.value) or priced.value
end

--- Work out the rows for the item on a tooltip, and draw them
local function AddBlock(tooltip, data)
  if tooltip ~= GameTooltip and tooltip ~= ItemRefTooltip then
    return
  end

  if not ShouldShowBlock() then
    return
  end

  local link = Core.Item.TooltipLink(tooltip)
  -- Not an item, so there's nothing to price
  if not Core.Item.ItemID(link) then
    return
  end

  local itemString = M.ItemString(link)
  if not itemString then
    return
  end

  -- Once per tooltip, so a theme switched in TSM shows here too, and in any window of ours that's already open
  if Theme.ReadTSMTheme() then
    Theme.Refresh()
  end

  -- The stack key held on a stack: gold lines are for the whole stack and their label ends in " x20", like TSM's
  local quantity = Quantity(tooltip, data)

  --[[
    What gets drawn: { label, text, flag, color } for each line with something to show, and { section, label, color,
    format } for a header or divider. The block's own heading comes first, unless it's off, then the player's.
    A table is one row (M.TableRow).
  ]]
  local rows = {}
  if M.IsHeadingOn() then
    rows[1] = { section = "header", label = M.Heading(), color = M.HeadingColor() }
  end

  local hasValue = false -- whether any line has a value

  -- The Suggest's line and its place in rows. It goes in last, since what it says needs hasValue
  local suggestLine, suggestAt = nil, nil
  local pricedLines = M.BuildLines(itemString)

  -- A copy in a bag slot is asked about through the core's entry for that slot, so the bags and the mail say the same
  local location = Core.Item.TooltipBagLocation(data)
  local entry = nil
  if location and location.GetBagAndSlot then
    entry = Core.Bags.SlotAt(location:GetBagAndSlot())
  end

  -- The slot changed under the tooltip
  if entry and M.ItemString(entry.link) ~= itemString then
    entry = nil
  end

  local suggest = M.SuggestForCopy(
    itemString,
    link,
    entry,
    not entry and Core.Item.TooltipIsBound(data),
    not entry and Core.Item.TooltipIsWorn(data)
  )

  for _, priced in ipairs(pricedLines) do
    local line = priced.line
    local text = priced.text or M.FormatValue(line, ValueForCopy(priced, entry, data), quantity, priced.reference)
    if priced.isSuggest then
      suggestLine, suggestAt = line, #rows + 1
    elseif priced.section then
      local label = line.label ~= "" and line.label or M.SectionOf(priced.source).label
      rows[#rows + 1] = { section = priced.section, label = label, color = M.LineColor(line), format = line.format }
    elseif priced.block then
      rows[#rows + 1] = M.TableRow(priced, quantity)
    elseif text then
      local label = line.label ~= "" and line.label or priced.source
      local isGold = line.format == "gold" or line.format == "trend"
      if quantity > 1 and isGold then
        label = label .. " x" .. quantity
      end

      rows[#rows + 1] = { label = label, text = text, flag = line.format == "flag", color = M.LineColor(line) }
    end

    hasValue = hasValue or not priced.section and (priced.block or text) ~= nil
  end

  local suggestRow = suggestLine and M.SuggestRow(suggestLine, suggest, hasValue)
  if suggestRow then
    table.insert(rows, suggestAt, suggestRow)
  end

  M.DrawRows(tooltip, M.RowsToDraw(rows))
end

--[[
  Put the block on item tooltips, once as the module turns on (M:OnEnable calls this). A tooltip hook can't be taken
  off, so turning the module off takes a reload, like every module.
]]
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
    M.SettingsChanged()
    RefreshTooltip()
  end)

  -- Redraw when the show key or the stack key goes down or up. A Custom key redraws through its binding, above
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
