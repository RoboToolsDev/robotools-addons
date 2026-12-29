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
local SMALLER = 2 -- how much smaller the price of one is
local SECRET_WIDTH = 150 -- a thin line's width where the game keeps the tooltip's secret and no table says how wide

--- What we lay over the game's lines

-- overlays[tooltip] = { thinLines, cells, minWidth }. used is how many of a list show
local overlays = {}

--- Fit our parts to the tooltip's width. Where the game keeps that secret, the width our tables asked for stands in
local function FitOverlay(tooltip)
  local overlay = overlays[tooltip]

  -- With nothing of ours on it there's nothing to fit, and the game may keep its size secret
  if not overlay or (overlay.thinLines.used == 0 and overlay.cells.used == 0) then
    return
  end

  -- Its width counts the padding the game puts beside the text, like for a linked item's close button
  local right, _, left = 0, 0, 0
  if tooltip.GetPadding then
    right, _, left = tooltip:GetPadding()
  end

  local padding = (tonumber(Core.GetReadable(right)) or 0) + (tonumber(Core.GetReadable(left)) or 0)
  local tooltipWidth = tooltip:GetWidth()
  local width = overlay.minWidth or SECRET_WIDTH
  if Core.GetReadable(tooltipWidth) then
    width = math.max((tonumber(tooltipWidth) or 0) - padding - TEXT_INSET * 2, 1)
  end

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

local MATS_UNKNOWN = "Mats not known for this item level"
local COUNT_STEP = 1000 -- a mat's count to three decimals, as TSM has it

local CRAFTING_COLUMNS = { "Material (Per Item)", "Qty", "Cost" }
local DISENCHANT_COLUMNS = { "Material (Per Item)", "Chance [Qty]", "Value" }

--- Write a count with no zeros to spare
local function WriteCount(count)
  return ("%.10g"):format(math.floor(count * COUNT_STEP + 0.5) / COUNT_STEP)
end

--- Write a mat's chance and how many drop: "75%" and "[2-5]"
local function GetChanceTexts(mat)
  local lead = mat.isUnder and "under " or mat.isAbout and "about " or ""
  local range = mat.least == mat.most and tostring(mat.least) or ("%d-%d"):format(mat.least, mat.most)
  return lead .. WriteCount(mat.chance) .. "%", "[" .. range .. "]"
end

--- Write an amount in a table: "7s 08c", so the coins line up under each other
local function WriteAmount(copper)
  return copper and Core.Item.GetMoneyColumns(copper, true) or M.NO_VALUE
end

--- Make a block's line one row to draw: { table, label, color }. quantity never multiplies the price of one or a chance
---@param lineEntry table a block's entry in M.BuildLines' list
---@param quantity number
---@return table
function M.BuildTableRow(lineEntry, quantity)
  local line, block, lines = lineEntry.line, lineEntry.block, {}
  local textColor, dimColor = M.GetDefaultTextColor(), { Theme.GetColor("textDim") }
  local label = line.label ~= "" and line.label or M.BLOCK_LABELS[lineEntry.source:lower()]
  if quantity > 1 then
    label = label .. " x" .. quantity
  end

  local function Add(left, right)
    lines[#lines + 1] = { left = left, right = right, color = textColor }
  end

  if block.isUnknown then
    Add(MATS_UNKNOWN)
  end

  if #block.mats > 0 then
    local names = block.isCrafting and CRAFTING_COLUMNS or DISENCHANT_COLUMNS
    lines[#lines + 1] = { left = names[1], middle = names[2], right = names[3], color = dimColor }
  end

  for _, mat in ipairs(block.mats) do
    local count = block.isCrafting and mat.quantity * quantity
    local totalWorth = mat.worth and mat.worth * quantity
    if count then
      totalWorth = mat.price and mat.price * count
    end

    local row = {
      left = mat.name,
      perItem = mat.price and "(" .. WriteAmount(mat.price) .. ")",
      right = WriteAmount(totalWorth),
      color = textColor,
    }

    if count then
      row.middle = WriteCount(count)
    else
      row.chance, row.middle = GetChanceTexts(mat)
    end

    lines[#lines + 1] = row
  end

  Add(block.isCrafting and "Total Cost" or "Total Value", WriteAmount(M.CalculateBlockTotal(block, quantity)))
  if block.profit then
    local code = Theme.GetCode(block.profit >= 0 and "positive" or "negative")
    Add("Profit", code .. WriteAmount(block.profit * quantity) .. "|r")
  end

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
      cell:SetFont(file, size - (isSmall and SMALLER or 0), flags)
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

--- Measure how wide a text on the tooltip is. The game can keep that secret, so then its words are measured on our own
local function MeasureWidth(text, words)
  if not (text and text.GetStringWidth) then
    return 0
  end

  local width = Core.GetReadable(text:GetStringWidth())
  if width then
    return tonumber(width) or 0
  end

  if not measurer then
    local holder = CreateFrame("Frame", nil, UIParent)
    holder:Hide()
    measurer = holder:CreateFontString(nil, "ARTWORK", "GameTooltipText")
  end

  local file, size, flags = text:GetFont()
  if file and size then
    measurer:SetFont(file, size, flags)
  end

  measurer:SetText(words)
  return tonumber(Core.GetReadable(measurer:GetStringWidth())) or 0
end

--- Draw a table's lines. The first and the last column are the game's own left and right text, the rest ours
local function AddTable(tooltip, lines)
  local dimColor = { Theme.GetColor("textDim") }
  local cells, widths = {}, { left = 0, chance = 0, count = 0, heading = 0, right = 0 }
  for index, line in ipairs(lines) do
    local r, g, b = unpack(line.color)
    if line.right then
      tooltip:AddDoubleLine(INDENT .. line.left, line.right, r, g, b, r, g, b)
    else
      tooltip:AddLine(INDENT .. line.left, r, g, b)
    end

    local leftText, rightText = GetLastLine(tooltip)
    local leftWidth = MeasureWidth(leftText, INDENT .. line.left)
    if leftText and line.perItem then
      local cell = AddCell(tooltip, leftText, line.perItem, dimColor, true)
      cell:SetPoint("LEFT", leftText, "LEFT", leftWidth + PAIR_GAP, 0)
      leftWidth = leftWidth + PAIR_GAP + MeasureWidth(cell, line.perItem)
    end

    widths.left = math.max(widths.left, leftWidth)
    if line.right then
      widths.right = math.max(widths.right, MeasureWidth(rightText, line.right))
    end

    for _, column in ipairs({ "chance", "middle" }) do
      if leftText and line[column] then
        local cell = AddCell(tooltip, leftText, line[column], line.color)
        cell.column = column

        -- The column's name spans the chance and the count, so it doesn't push them apart
        local kind = column == "chance" and "chance" or index == 1 and "heading" or "count"
        widths[kind] = math.max(widths[kind], MeasureWidth(cell, line[column]))
        cells[#cells + 1] = cell
      end
    end
  end

  if #cells == 0 then
    return
  end

  local fromRight = { middle = widths.right + COLUMN_GAP }
  fromRight.chance = fromRight.middle + widths.count + PAIR_GAP
  local middleWidth = math.max(widths.heading, widths.count + (widths.chance > 0 and PAIR_GAP + widths.chance or 0))
  local tableWidth = widths.left + COLUMN_GAP + middleWidth + COLUMN_GAP + widths.right
  for _, cell in ipairs(cells) do
    cell.fromRight, cell.tableWidth = fromRight[cell.column], tableWidth
  end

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
      if previous ~= "divider" and not (kind == "table" and previous == "header") then
        tooltip:AddLine(" ")
      end

      tooltip:AddLine(row.label, unpack(row.color))
      if row.table then
        AddTable(tooltip, row.table)
      end
    else
      if index == 1 or previous == "table" then
        tooltip:AddLine(" ")
      end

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
