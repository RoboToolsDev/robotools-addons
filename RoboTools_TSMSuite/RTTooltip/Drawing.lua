--[[
  RT Tooltip: puts the rows Tooltip.lua made on the game's tooltip. That has only lines with a left and a right text, so
  dividers and table columns are ours, laid over its lines and reused.
]]

local _, ns = ...
local Core, M = ns.Core, ns.RTTooltip
local Theme = Core.Theme

local INDENT = "  "
local TEXT_INSET = 10 -- the game's own number, from the tooltip's edge to its text
local COLUMN_GAP = 8 -- between two columns of a table
local PAIR_GAP = 4 -- between a mat's name and the price of one, and a chance and how many drop
local PER_ITEM_SIZE_DROP = 2 -- how much smaller the price of one is
local SECRET_WIDTH = 150 -- a thin line's width where the game keeps the tooltip's secret and no table says how wide

local MATS_UNKNOWN = "Mats not known for this item level"
local COUNT_STEP = 1000 -- a mat's count to three decimals, as TSM has it

local CRAFTING_COLUMNS = { "Material (Per Item)", "Qty", "Cost" }
local DISENCHANT_COLUMNS = { "Material (Per Item)", "Chance [Qty]", "Value" }

-- A table's columns that are our own texts, by their key on a line
local CELL_COLUMNS = { "chance", "middle" }

--- What we lay over the game's lines

-- overlays[tooltip] = { thinLines, cells, minWidth }. used is how many of a list show
local overlays = {}

--- Get how wide our parts may be: the tooltip's width, or where the game keeps that secret, what our tables asked for
local function GetInnerWidth(tooltip, minWidth)
  -- Its width counts the padding the game puts beside the text, like for a linked item's close button
  local right, _, left = 0, 0, 0
  if tooltip.GetPadding then
    right, _, left = tooltip:GetPadding()
  end

  local padding = (tonumber(Core.GetReadable(right)) or 0) + (tonumber(Core.GetReadable(left)) or 0)
  local tooltipWidth = tooltip:GetWidth()
  if not Core.GetReadable(tooltipWidth) then
    return minWidth or SECRET_WIDTH
  end

  return math.max((tonumber(tooltipWidth) or 0) - padding - TEXT_INSET * 2, 1)
end

--- Fit our parts to the tooltip's width
local function FitOverlay(tooltip)
  local overlay = overlays[tooltip]

  -- With nothing of ours on it there's nothing to fit, and the game may keep its size secret
  if not overlay or (overlay.thinLines.used == 0 and overlay.cells.used == 0) then
    return
  end

  local width = GetInnerWidth(tooltip, overlay.minWidth)
  for index = 1, overlay.thinLines.used do
    overlay.thinLines[index]:SetWidth(width)
  end

  for index = 1, overlay.cells.used do
    local cell = overlay.cells[index]

    -- Never left of where the table needs it: the tooltip still has its old width while it fills
    if cell.fromRight then
      cell:SetPoint("RIGHT", cell.line, "LEFT", math.max(width, cell.tableWidth) - cell.fromRight, 0)
    end
  end
end

local function HideParts(parts)
  for index = 1, parts.used do parts[index]:Hide() end
  parts.used = 0
end

--- Take our parts off a tooltip the game is clearing
local function ClearOverlay(tooltip)
  local overlay = overlays[tooltip]
  if not overlay then
    return
  end

  HideParts(overlay.thinLines)

  -- Emptied, so nothing reads old mats out loud
  for index = 1, overlay.cells.used do overlay.cells[index]:SetText("") end
  HideParts(overlay.cells)

  if overlay.minWidth then
    overlay.minWidth = nil
    tooltip:SetMinimumWidth(0)
  end
end

--- Get a tooltip's overlay, made the first time
local function GetOverlay(tooltip)
  if not overlays[tooltip] then
    overlays[tooltip] = { thinLines = { used = 0 }, cells = { used = 0 } }
    tooltip:HookScript("OnTooltipCleared", Core.Guard(M, "clearing a tooltip's dividers and tables", ClearOverlay))
    tooltip:HookScript("OnSizeChanged", Core.Guard(M, "fitting a tooltip's dividers and tables", FitOverlay))
  end

  return overlays[tooltip]
end

--- Take the next free one of our parts
local function TakeNextPart(parts, create)
  parts.used = parts.used + 1
  parts[parts.used] = parts[parts.used] or create()
  return parts[parts.used]
end

--- Get the two texts of the tooltip's last line, nil where the game doesn't name them
local function GetLastLine(tooltip)
  local name, line = tooltip:GetName() or "", tooltip:NumLines()
  return _G[name .. "TextLeft" .. line], _G[name .. "TextRight" .. line]
end

--- Dividers

--- Add a divider: an empty line, with a thin line through its middle unless it's a blank one
local function AddDivider(tooltip, format)
  tooltip:AddLine(" ")
  if format == "blank" then
    return
  end

  local text = GetLastLine(tooltip)
  if not text then
    return
  end

  local thinLine = TakeNextPart(GetOverlay(tooltip).thinLines, function()
    local texture = tooltip:CreateTexture(nil, "ARTWORK")
    texture:SetHeight(1)
    return texture
  end)

  thinLine:SetColorTexture(Theme.GetColor("textDim"))
  thinLine:ClearAllPoints()
  thinLine:SetPoint("LEFT", text, "LEFT", 0, 0)
  thinLine:Show()
  FitOverlay(tooltip)
end

--- The Crafting and Disenchant blocks, as tables

--- Format a count with no zeros to spare
local function FormatCount(count)
  return ("%.10g"):format(math.floor(count * COUNT_STEP + 0.5) / COUNT_STEP)
end

--- Build a mat's chance and how many drop: "75%" and "[2-5]"
local function BuildChanceTexts(mat)
  local lead = ""
  if mat.isUnder then
    lead = "under "
  elseif mat.isAbout then
    lead = "about "
  end

  local range = mat.least == mat.most and tostring(mat.least) or ("%d-%d"):format(mat.least, mat.most)
  return lead .. FormatCount(mat.chance) .. "%", "[" .. range .. "]"
end

--- Format an amount in a table: "7s 08c", so the coins line up under each other
local function FormatAmount(copper)
  return copper and Core.Item.GetMoneyColumns(copper, true) or M.NO_VALUE
end

--- Make a table's row for a mat. quantity never multiplies the price of one or a chance
local function BuildMatRow(mat, isCrafting, quantity, color)
  local row = { left = mat.name, perItem = mat.price and "(" .. FormatAmount(mat.price) .. ")", color = color }
  if isCrafting then
    local count = mat.quantity * quantity
    row.middle = FormatCount(count)
    row.right = FormatAmount(mat.price and mat.price * count)
  else
    row.chance, row.middle = BuildChanceTexts(mat)
    row.right = FormatAmount(mat.worth and mat.worth * quantity)
  end

  return row
end

--- Add the rows under the mats: the total, and a craft's profit
local function AddTotalRows(lines, block, quantity, color)
  local totalLabel = block.isCrafting and "Total Cost" or "Total Value"
  local total = FormatAmount(M.CalculateBlockTotal(block, quantity))
  lines[#lines + 1] = { left = totalLabel, right = total, color = color }

  if block.profit then
    local code = Theme.GetCode(block.profit >= 0 and "positive" or "negative")
    local profit = code .. FormatAmount(block.profit * quantity) .. "|r"
    lines[#lines + 1] = { left = "Profit", right = profit, color = color }
  end
end

--- Turn a block's line into one row to draw: { table, label, color }
---@param lineEntry table a block's entry in M.BuildLineEntries' list
---@param quantity number
---@return table
function M.BuildTableRow(lineEntry, quantity)
  local line, block, lines = lineEntry.line, lineEntry.block, {}
  local textColor, dimColor = M.GetDefaultTextColor(), { Theme.GetColor("textDim") }
  local label = line.label ~= "" and line.label or M.BLOCK_LABELS[lineEntry.source:lower()]
  if quantity > 1 then
    label = label .. " x" .. quantity
  end

  if block.isUnknown then
    lines[#lines + 1] = { left = MATS_UNKNOWN, color = textColor }
  end

  if #block.mats > 0 then
    local names = block.isCrafting and CRAFTING_COLUMNS or DISENCHANT_COLUMNS
    lines[#lines + 1] = { left = names[1], middle = names[2], right = names[3], color = dimColor, isColumnNames = true }
  end

  for _, mat in ipairs(block.mats) do
    lines[#lines + 1] = BuildMatRow(mat, block.isCrafting, quantity, textColor)
  end

  AddTotalRows(lines, block, quantity, textColor)
  return { table = lines, label = label, color = M.GetLineColor(line) }
end

--- Add one of our texts in a column of the tooltip's last line
local function AddCell(tooltip, lineText, text, color, isSmall)
  local cell = TakeNextPart(GetOverlay(tooltip).cells, function()
    return tooltip:CreateFontString(nil, "ARTWORK")
  end)

  local font = lineText.GetFontObject and lineText:GetFontObject()
  if font then
    cell:SetFontObject(font)
  end

  if (isSmall or not font) and lineText.GetFont then
    local file, size, flags = lineText:GetFont()
    if file and size then
      cell:SetFont(file, size - (isSmall and PER_ITEM_SIZE_DROP or 0), flags)
    end
  end

  cell:SetTextColor(unpack(color))
  cell:SetText(text)
  cell:ClearAllPoints()
  cell.line, cell.fromRight = lineText, nil
  cell:Show()
  return cell
end

-- A text of our own on no tooltip, made when a width is first secret
local measurer

--- Get our own text to measure with, made the first time
local function GetMeasurer()
  if not measurer then
    local holder = CreateFrame("Frame", nil, UIParent)
    holder:Hide()
    measurer = holder:CreateFontString(nil, "ARTWORK", "GameTooltipText")
  end

  return measurer
end

--- Measure how wide a text on the tooltip is. The game can keep that secret, so then its words are measured on our own
local function MeasureWidth(text, words)
  if not (text and text.GetStringWidth) then
    return 0
  end

  local width = Core.GetReadable(text:GetStringWidth())
  if width then
    return tonumber(width) or 0
  end

  local ownText = GetMeasurer()
  local file, size, flags = text:GetFont()
  if file and size then
    ownText:SetFont(file, size, flags)
  end

  ownText:SetText(words)
  return tonumber(Core.GetReadable(ownText:GetStringWidth())) or 0
end

--- Put a table's line on the tooltip as the game's own, and return its left and right texts
local function AddGameLine(tooltip, line)
  local r, g, b = unpack(line.color)
  if line.right then
    tooltip:AddDoubleLine(INDENT .. line.left, line.right, r, g, b, r, g, b)
  else
    tooltip:AddLine(INDENT .. line.left, r, g, b)
  end

  return GetLastLine(tooltip)
end

--- Put the price of one after a mat's name. Returns how wide the two are together
local function AddPerItem(tooltip, leftText, perItem, nameWidth, color)
  local cell = AddCell(tooltip, leftText, perItem, color, true)
  cell:SetPoint("LEFT", leftText, "LEFT", nameWidth + PAIR_GAP, 0)
  return nameWidth + PAIR_GAP + MeasureWidth(cell, perItem)
end

--- Add a line's chance and count texts, and widen their columns to fit
local function AddMiddleCells(tooltip, leftText, line, cells, widths)
  for _, column in ipairs(CELL_COLUMNS) do
    if line[column] then
      local cell = AddCell(tooltip, leftText, line[column], line.color)
      cell.column = column

      -- The column's name spans the chance and the count, so it doesn't push them apart
      local kind
      if column == "chance" then
        kind = "chance"
      elseif line.isColumnNames then
        kind = "heading"
      else
        kind = "count"
      end

      widths[kind] = math.max(widths[kind], MeasureWidth(cell, line[column]))
      cells[#cells + 1] = cell
    end
  end
end

--- Set where each cell stands in from the table's right edge. Returns how wide the table is
local function SetCellOffsets(cells, widths)
  local fromRight = { middle = widths.right + COLUMN_GAP }
  fromRight.chance = fromRight.middle + widths.count + PAIR_GAP

  local middleWidth = math.max(widths.heading, widths.count + (widths.chance > 0 and PAIR_GAP + widths.chance or 0))
  local tableWidth = widths.left + COLUMN_GAP + middleWidth + COLUMN_GAP + widths.right
  for _, cell in ipairs(cells) do
    cell.fromRight, cell.tableWidth = fromRight[cell.column], tableWidth
  end

  return tableWidth
end

--- Draw a table's lines. The first and the last column are the game's own left and right text, the rest ours
local function AddTable(tooltip, lines)
  local dimColor = { Theme.GetColor("textDim") }
  local cells, widths = {}, { left = 0, chance = 0, count = 0, heading = 0, right = 0 }
  for _, line in ipairs(lines) do
    local leftText, rightText = AddGameLine(tooltip, line)
    local leftWidth = MeasureWidth(leftText, INDENT .. line.left)
    if leftText and line.perItem then
      leftWidth = AddPerItem(tooltip, leftText, line.perItem, leftWidth, dimColor)
    end

    widths.left = math.max(widths.left, leftWidth)
    if line.right then
      widths.right = math.max(widths.right, MeasureWidth(rightText, line.right))
    end

    if leftText then
      AddMiddleCells(tooltip, leftText, line, cells, widths)
    end
  end

  if #cells == 0 then
    return
  end

  local tableWidth = SetCellOffsets(cells, widths)
  local overlay = GetOverlay(tooltip)

  -- The game adds its own inset on each side
  overlay.minWidth = math.max(overlay.minWidth or 0, math.ceil(tableWidth))
  tooltip:SetMinimumWidth(overlay.minWidth)
  FitOverlay(tooltip)
end

--- Draw the rows, laid out like a TSM section: a gap, a heading, then the lines indented under it
---@param tooltip GameTooltip
---@param rows table[] M.GetRowsToDraw's
function M.DrawRows(tooltip, rows)
  local previous
  for index, row in ipairs(rows) do
    local kind = row.table and "table" or row.section
    if kind == "divider" then
      AddDivider(tooltip, row.format)
    elseif kind then
      -- A gap above, unless it follows a divider, or it's a table right under a header
      if previous ~= "divider" and not (kind == "table" and previous == "header") then
        tooltip:AddLine(" ")
      end

      tooltip:AddLine(row.label, unpack(row.color))
      if row.table then
        AddTable(tooltip, row.table)
      end
    else
      -- A gap before the first line, and after a table
      if index == 1 or previous == "table" then
        tooltip:AddLine(" ")
      end

      local r, g, b = unpack(row.color)
      if row.isLabelOnly then
        tooltip:AddLine(INDENT .. row.label, r, g, b)
      else
        tooltip:AddDoubleLine(INDENT .. row.label, row.text, r, g, b, r, g, b)
      end
    end

    previous = kind
  end
end
