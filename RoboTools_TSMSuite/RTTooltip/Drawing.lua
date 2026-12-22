-- RT Tooltip: puts the rows Tooltip.lua made on the game's tooltip: headers, dividers, plain lines, and the Crafting
-- and Disenchant blocks as tables. The game's tooltip has only lines with a left and a right text, so the rest is ours,
-- laid over its lines and reused: a divider's thin line, and a table's columns after the names.

local _, ns = ...
local Core, M = ns.Core, ns.RTTooltip
local Theme = Core.Theme

local INDENT = "  " -- lines sit indented under the heading, like TSM's own sections
local TEXT_INSET = 10 -- from the edge of the game's tooltip to its text, each side (the game's own number)
local COLUMN_GAP = 10 -- between two columns of a table
local PAIR_GAP = 4 -- between what a row comes to and the price of one beside it
local SMALLER = 2 -- how much smaller the price of one is than the tooltip's own text

-- ============================================================================
-- What we lay over the game's lines
-- ============================================================================

-- overlays[tooltip] = { thinLines = { textures..., used = how many show }, cells = { font strings..., used },
-- minWidth = the width our tables asked for, or nil }
local overlays = {}

-- A tooltip is as wide as its longest line, known only once the game lays it out, so ours follow its width: a thin line
-- spans it, and a table's columns keep their distance from its right edge (names get the room to spare)
local function FitOverlay(tooltip)
  local overlay = overlays[tooltip]
  -- (nothing of ours on it: any other tooltip's size is none of our business, and the game may keep it secret)
  if not overlay or (overlay.thinLines.used == 0 and overlay.cells.used == 0) then return end
  -- (its width counts the padding the game puts beside the text, e.g. for a linked item's close button)
  local right, _, left = 0, 0, 0
  if tooltip.GetPadding then right, _, left = tooltip:GetPadding() end
  local padding = (tonumber(right) or 0) + (tonumber(left) or 0)
  local width = math.max((tonumber(tooltip:GetWidth()) or 0) - padding - TEXT_INSET * 2, 1)
  for index = 1, overlay.thinLines.used do overlay.thinLines[index]:SetWidth(width) end
  for index = 1, overlay.cells.used do
    local cell = overlay.cells[index]
    -- (never left of where the table needs it: the tooltip is still its old width while it fills)
    cell:SetPoint(cell.edge, cell.line, "LEFT", math.max(width, cell.tableWidth) - cell.fromRight, 0)
  end
end

local function HideParts(parts)
  for index = 1, parts.used do parts[index]:Hide() end
  parts.used = 0
end

local function ClearOverlay(tooltip)
  local overlay = overlays[tooltip]
  if not overlay then return end
  HideParts(overlay.thinLines)
  for index = 1, overlay.cells.used do overlay.cells[index]:SetText("") end -- (nothing reads old mats out loud)
  HideParts(overlay.cells)
  if overlay.minWidth then
    overlay.minWidth = nil
    tooltip:SetMinimumWidth(0)
  end
end

-- The tooltip's own lines go each time the game fills it again, so ours go with them
local function OverlayOf(tooltip)
  if not overlays[tooltip] then
    overlays[tooltip] = { thinLines = { used = 0 }, cells = { used = 0 } }
    tooltip:HookScript("OnTooltipCleared", Core.Guard(M, "clearing a tooltip's dividers and tables", ClearOverlay))
    tooltip:HookScript("OnSizeChanged", Core.Guard(M, "fitting a tooltip's dividers and tables", FitOverlay))
  end
  return overlays[tooltip]
end

-- The next free one of our parts, made when there is none to reuse
local function NextPart(parts, create)
  parts.used = parts.used + 1
  parts[parts.used] = parts[parts.used] or create()
  return parts[parts.used]
end

-- The two texts of the tooltip's last line (nil where the game doesn't name them)
local function LastLine(tooltip)
  local name, line = tooltip:GetName() or "", tooltip:NumLines()
  return _G[name .. "TextLeft" .. line], _G[name .. "TextRight" .. line]
end

-- ============================================================================
-- Dividers
-- ============================================================================

-- Adds a divider: an empty line, with a thin line through its middle unless it's a blank one
local function AddDivider(tooltip, format)
  tooltip:AddLine(" ")
  if format == "blank" then return end
  local text = LastLine(tooltip)
  if not text then return end
  local thinLine = NextPart(OverlayOf(tooltip).thinLines, function()
    local texture = tooltip:CreateTexture(nil, "ARTWORK")
    texture:SetHeight(1)
    return texture
  end)
  thinLine:SetColorTexture(Theme.Color("textDim"))
  thinLine:ClearAllPoints()
  thinLine:SetPoint("LEFT", text, "LEFT", 0, 0)
  thinLine:Show()
  FitOverlay(tooltip)
end

-- ============================================================================
-- The Crafting and Disenchant blocks (Blocks.lua says what they hold), as tables
-- ============================================================================

local MATS_UNKNOWN = "Mats not known for this item level"
local COUNT_STEP = 1000 -- a mat's count to three decimals, as TSM has it (a cast that makes 200 takes 0.01 of a mat)
-- The column names: the material, how many or how likely, and what the row comes to with the price of one beside it
local CRAFTING_COLUMNS = { "Material", "Qty", "Cost (Per Item)" }
local DISENCHANT_COLUMNS = { "Material", "Chance [Qty]", "Value (Per Item)" }

-- "20" of 20, "0.01" of 0.0100: a count with no zeros to spare
local function CountText(count)
  return ("%.10g"):format(math.floor(count * COUNT_STEP + 0.5) / COUNT_STEP)
end

-- "75% [2-5]": a mat's chance and how many drop, "about 20% [1-2]" where the guides disagree, "under 1% [1]"
local function ChanceText(mat)
  local lead = mat.isUnder and "under " or mat.isAbout and "about " or ""
  local range = mat.least == mat.most and tostring(mat.least) or ("%d-%d"):format(mat.least, mat.most)
  return ("%s%s%% [%s]"):format(lead, CountText(mat.chance), range)
end

-- An amount in a table: "7s 08c", so the coins line up under each other; a dash for none
local function Amount(copper)
  return copper and Core.Item.MoneyColumns(copper, true) or M.NO_VALUE
end

-- A block's line as one row to draw: { table = { lines }, label = its title, color }. Each line of the table is
-- { left, middle, color } and either heading (the last column's name) or value and perItem (what the row comes to, and
-- the price of one): a row of column names, a row per mat, then its totals. quantity = the stack being priced: it
-- multiplies what a row comes to and a recipe's mat counts, never the price of one, a chance or how many one item can
-- drop.
---@param priced table a block's entry in M.BuildLines' list
---@param quantity number
---@return table
function M.TableRow(priced, quantity)
  local line, block, lines = priced.line, priced.block, {}
  local textColor, dimColor = M.DefaultTextColor(), { Theme.Color("textDim") }
  local label = line.label ~= "" and line.label or M.BLOCK_LABELS[priced.source:lower()]
  if quantity > 1 then label = label .. " x" .. quantity end
  local function Add(left, value) lines[#lines + 1] = { left = left, value = value, color = textColor } end
  if block.isUnknown then Add(MATS_UNKNOWN) end
  if #block.mats > 0 then
    local names = block.isCrafting and CRAFTING_COLUMNS or DISENCHANT_COLUMNS
    lines[#lines + 1] = { left = names[1], middle = names[2], heading = names[3], color = dimColor }
  end
  for _, mat in ipairs(block.mats) do
    local count = block.isCrafting and mat.quantity * quantity
    local worth = mat.worth and mat.worth * quantity
    if count then worth = mat.price and mat.price * count end
    lines[#lines + 1] = { left = mat.name, middle = count and CountText(count) or ChanceText(mat), color = textColor,
      value = Amount(worth), perItem = mat.price and "(" .. Amount(mat.price) .. ")" }
  end
  Add(block.isCrafting and "Total Cost" or "Total Value", Amount(M.BlockTotal(block, quantity)))
  if block.profit then
    local code = Theme.Code(block.profit >= 0 and "positive" or "negative")
    Add("Profit", code .. Amount(block.profit * quantity) .. "|r")
  end
  return { table = lines, label = label, color = M.LineColor(line) }
end

-- One of our texts in a column of the tooltip's last line, in that line's own font
local function AddCell(tooltip, lineText, text, color, isSmall)
  local cell = NextPart(OverlayOf(tooltip).cells, function() return tooltip:CreateFontString(nil, "ARTWORK") end)
  local font = lineText.GetFontObject and lineText:GetFontObject()
  if font then cell:SetFontObject(font) end
  if (isSmall or not font) and lineText.GetFont then
    local file, size, flags = lineText:GetFont()
    if file and size then cell:SetFont(file, size - (isSmall and SMALLER or 0), flags) end
  end
  cell:SetTextColor(unpack(color))
  cell:SetText(text)
  cell:ClearAllPoints()
  cell.line = lineText
  cell:Show()
  return cell
end

local function WidthOf(text)
  return text and text.GetStringWidth and tonumber(text:GetStringWidth()) or 0
end

local CELL_COLUMNS = { "middle", "value", "perItem" }

-- Draws a table's lines: the names and the last column's heading are the game's own left and right text, the rest ours.
-- Amounts line up by their right edge, each price of one small and dim beside them. The tooltip is asked to be wide
-- enough for all of it.
local function AddTable(tooltip, lines)
  local dimColor = { Theme.Color("textDim") }
  local cells, widths = {}, { left = 0, heading = 0, middle = 0, value = 0, perItem = 0 }
  for _, line in ipairs(lines) do
    local r, g, b = unpack(line.color)
    if line.heading then
      tooltip:AddDoubleLine(INDENT .. line.left, line.heading, r, g, b, r, g, b)
    else
      tooltip:AddLine(INDENT .. line.left, r, g, b)
    end
    local leftText, rightText = LastLine(tooltip)
    widths.left = math.max(widths.left, WidthOf(leftText))
    if line.heading then widths.heading = math.max(widths.heading, WidthOf(rightText)) end
    for _, column in ipairs(CELL_COLUMNS) do
      if leftText and line[column] then
        local isPerItem = column == "perItem"
        local cell = AddCell(tooltip, leftText, line[column], isPerItem and dimColor or line.color, isPerItem)
        cell.column = column
        widths[column] = math.max(widths[column], WidthOf(cell))
        cells[#cells + 1] = cell
      end
    end
  end
  if #cells == 0 then return end
  local besideValue = widths.perItem > 0 and widths.perItem + PAIR_GAP or 0
  local lastWidth = math.max(widths.heading, widths.value + besideValue)
  local fromRight = { middle = lastWidth + COLUMN_GAP + widths.middle, value = besideValue, perItem = 0 }
  local tableWidth = widths.left + COLUMN_GAP + (widths.middle > 0 and fromRight.middle or lastWidth)
  for _, cell in ipairs(cells) do
    cell.edge = cell.column == "middle" and "LEFT" or "RIGHT"
    cell.fromRight, cell.tableWidth = fromRight[cell.column], tableWidth
  end
  local overlay = OverlayOf(tooltip)
  overlay.minWidth = math.max(overlay.minWidth or 0, math.ceil(tableWidth) + TEXT_INSET * 2)
  tooltip:SetMinimumWidth(overlay.minWidth)
  FitOverlay(tooltip)
end

-- ============================================================================
-- The rows
-- ============================================================================

-- Draws the rows, laid out like a TSM section: a gap, a heading, then the lines indented under it. A table is a
-- section too: its title, its lines, and a gap before a plain line that follows it. No gap where a divider already made
-- one, nor between a header and the table right under it.
---@param tooltip GameTooltip
---@param rows table[] M.RowsToDraw's
function M.DrawRows(tooltip, rows)
  local previous
  for _, row in ipairs(rows) do
    local kind = row.table and "table" or row.section
    if kind == "divider" then
      AddDivider(tooltip, row.format)
    elseif kind then
      if previous ~= "divider" and not (kind == "table" and previous == "header") then tooltip:AddLine(" ") end
      tooltip:AddLine(row.label, unpack(row.color))
      if row.table then AddTable(tooltip, row.table) end
    else
      if previous == "table" then tooltip:AddLine(" ") end
      local r, g, b = unpack(row.color)
      if row.flag then
        tooltip:AddLine(INDENT .. row.label, r, g, b)
      else
        tooltip:AddDoubleLine(INDENT .. row.label, row.text, r, g, b, r, g, b)
      end
    end
    previous = kind
  end
end
