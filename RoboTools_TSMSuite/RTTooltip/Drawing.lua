-- RT Tooltip: puts the rows Tooltip.lua made on the game's tooltip: headers, dividers, plain lines, and the Crafting
-- and Disenchant blocks as tables. The game's tooltip has only lines with a left and a right text, so the rest is ours,
-- laid over its lines and reused: a divider's thin line, and a table's columns after the names.

local _, ns = ...
local Core, M = ns.Core, ns.RTTooltip
local Theme = Core.Theme

local INDENT = "  " -- lines sit indented under the heading, like TSM's own sections
local TEXT_INSET = 10 -- from the edge of the game's tooltip to its text, each side (the game's own number)
local COLUMN_GAP = 8 -- between two columns of a table
local PAIR_GAP = 4 -- between a mat's name and the price of one beside it, and a chance and how many drop
local SMALLER = 2 -- how much smaller the price of one is than the tooltip's own text
local SECRET_WIDTH = 150 -- a thin line's width where the game keeps the tooltip's secret and no table says how wide

-- ============================================================================
-- What we lay over the game's lines
-- ============================================================================

-- overlays[tooltip] = { thinLines = { textures..., used = how many show }, cells = { font strings..., used },
-- minWidth = the width our tables asked for, or nil }
local overlays = {}

-- A tooltip is as wide as its longest line, known only once the game lays it out, so ours follow its width: a thin line
-- spans it, and a table's columns keep their distance from its right edge (names get the room to spare). Where the game
-- keeps its size secret, the width our tables asked for stands in: it's never narrower than that.
local function FitOverlay(tooltip)
  local overlay = overlays[tooltip]
  -- (nothing of ours on it: any other tooltip's size is none of our business, and the game may keep it secret)
  if not overlay or (overlay.thinLines.used == 0 and overlay.cells.used == 0) then return end
  -- (its width counts the padding the game puts beside the text, e.g. for a linked item's close button)
  local right, _, left = 0, 0, 0
  if tooltip.GetPadding then right, _, left = tooltip:GetPadding() end
  local padding = (tonumber(Core.Readable(right)) or 0) + (tonumber(Core.Readable(left)) or 0)
  local tooltipWidth = tooltip:GetWidth()
  local width = overlay.minWidth or SECRET_WIDTH
  if Core.Readable(tooltipWidth) then
    width = math.max((tonumber(tooltipWidth) or 0) - padding - TEXT_INSET * 2, 1)
  end
  for index = 1, overlay.thinLines.used do overlay.thinLines[index]:SetWidth(width) end
  for index = 1, overlay.cells.used do
    local cell = overlay.cells[index]
    -- (never left of where the table needs it: the tooltip is still its old width while it fills. A price of one has no
    -- fromRight: it stays beside its name.)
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
-- The column names: the material with the price of one beside it, how many or how likely, and what the row comes to
local CRAFTING_COLUMNS = { "Material (Per Item)", "Qty", "Cost" }
local DISENCHANT_COLUMNS = { "Material (Per Item)", "Chance [Qty]", "Value" }

-- "20" of 20, "0.01" of 0.0100: a count with no zeros to spare
local function CountText(count)
  return ("%.10g"):format(math.floor(count * COUNT_STEP + 0.5) / COUNT_STEP)
end

-- "75%" and "[2-5]": a mat's chance and how many drop; "about 20%" where the guides disagree, "under 1%"
local function ChanceTexts(mat)
  local lead = mat.isUnder and "under " or mat.isAbout and "about " or ""
  local range = mat.least == mat.most and tostring(mat.least) or ("%d-%d"):format(mat.least, mat.most)
  return lead .. CountText(mat.chance) .. "%", "[" .. range .. "]"
end

-- An amount in a table: "7s 08c", so the coins line up under each other; a dash for none
local function Amount(copper)
  return copper and Core.Item.MoneyColumns(copper, true) or M.NO_VALUE
end

-- A block's line as one row to draw: { table = { lines }, label = its title, color }. Each line of the table is
-- { left, perItem, chance, middle, right, color }: a row of column names, a row per mat, then its totals. perItem = the
-- price of one, beside the name; middle = the count, or how many drop with the chance before it; right = what the row
-- comes to. quantity = the stack being priced: it multiplies what a row comes to and a recipe's mat counts, never the
-- price of one, a chance or how many one item can drop.
---@param priced table a block's entry in M.BuildLines' list
---@param quantity number
---@return table
function M.TableRow(priced, quantity)
  local line, block, lines = priced.line, priced.block, {}
  local textColor, dimColor = M.DefaultTextColor(), { Theme.Color("textDim") }
  local label = line.label ~= "" and line.label or M.BLOCK_LABELS[priced.source:lower()]
  if quantity > 1 then label = label .. " x" .. quantity end
  local function Add(left, right) lines[#lines + 1] = { left = left, right = right, color = textColor } end
  if block.isUnknown then Add(MATS_UNKNOWN) end
  if #block.mats > 0 then
    local names = block.isCrafting and CRAFTING_COLUMNS or DISENCHANT_COLUMNS
    lines[#lines + 1] = { left = names[1], middle = names[2], right = names[3], color = dimColor }
  end
  for _, mat in ipairs(block.mats) do
    local count = block.isCrafting and mat.quantity * quantity
    local worth = mat.worth and mat.worth * quantity
    if count then worth = mat.price and mat.price * count end
    local row = { left = mat.name, perItem = mat.price and "(" .. Amount(mat.price) .. ")", right = Amount(worth),
      color = textColor }
    if count then row.middle = CountText(count) else row.chance, row.middle = ChanceTexts(mat) end
    lines[#lines + 1] = row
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
  cell.line, cell.fromRight = lineText, nil
  cell:Show()
  return cell
end

local measurer -- a text of our own on no tooltip, made when a width is first secret

-- How wide a text on the tooltip is. The game can keep that secret, so then its words, in its font, are measured
-- on a text of ours that sits on nothing secret.
local function WidthOf(text, words)
  if not (text and text.GetStringWidth) then return 0 end
  local width = Core.Readable(text:GetStringWidth())
  if width then return tonumber(width) or 0 end
  if not measurer then
    local holder = CreateFrame("Frame", nil, UIParent)
    holder:Hide()
    measurer = holder:CreateFontString(nil, "ARTWORK", "GameTooltipText")
  end
  local file, size, flags = text:GetFont()
  if file and size then measurer:SetFont(file, size, flags) end
  measurer:SetText(words)
  return tonumber(Core.Readable(measurer:GetStringWidth())) or 0
end

-- Draws a table's lines: the first and the last column are the game's own left and right text, the rest ours. The price
-- of one sits small and dim right after its name; every column after that lines up by its right edge. The tooltip is
-- asked to be wide enough for all of it.
local function AddTable(tooltip, lines)
  local dimColor = { Theme.Color("textDim") }
  local cells, widths = {}, { left = 0, chance = 0, count = 0, heading = 0, right = 0 }
  for index, line in ipairs(lines) do
    local r, g, b = unpack(line.color)
    if line.right then
      tooltip:AddDoubleLine(INDENT .. line.left, line.right, r, g, b, r, g, b)
    else
      tooltip:AddLine(INDENT .. line.left, r, g, b)
    end
    local leftText, rightText = LastLine(tooltip)
    local leftWidth = WidthOf(leftText, INDENT .. line.left)
    if leftText and line.perItem then
      local cell = AddCell(tooltip, leftText, line.perItem, dimColor, true)
      cell:SetPoint("LEFT", leftText, "LEFT", leftWidth + PAIR_GAP, 0)
      leftWidth = leftWidth + PAIR_GAP + WidthOf(cell, line.perItem)
    end
    widths.left = math.max(widths.left, leftWidth)
    if line.right then widths.right = math.max(widths.right, WidthOf(rightText, line.right)) end
    for _, column in ipairs({ "chance", "middle" }) do
      if leftText and line[column] then
        local cell = AddCell(tooltip, leftText, line[column], line.color)
        cell.column = column
        -- (the column's name spans the chance and the count, so it doesn't push them apart)
        local kind = column == "chance" and "chance" or index == 1 and "heading" or "count"
        widths[kind] = math.max(widths[kind], WidthOf(cell, line[column]))
        cells[#cells + 1] = cell
      end
    end
  end
  if #cells == 0 then return end
  local fromRight = { middle = widths.right + COLUMN_GAP }
  fromRight.chance = fromRight.middle + widths.count + PAIR_GAP
  local middleWidth = math.max(widths.heading, widths.count + (widths.chance > 0 and PAIR_GAP + widths.chance or 0))
  local tableWidth = widths.left + COLUMN_GAP + middleWidth + COLUMN_GAP + widths.right
  for _, cell in ipairs(cells) do cell.fromRight, cell.tableWidth = fromRight[cell.column], tableWidth end
  local overlay = OverlayOf(tooltip)
  -- (the text's width: the game adds its own inset each side)
  overlay.minWidth = math.max(overlay.minWidth or 0, math.ceil(tableWidth))
  tooltip:SetMinimumWidth(overlay.minWidth)
  FitOverlay(tooltip)
end

-- ============================================================================
-- The rows
-- ============================================================================

-- Draws the rows, laid out like a TSM section: a gap, a heading, then the lines indented under it. A table is a
-- section too: its title, its lines, and a gap before a plain line that follows it. A gap comes first with no heading
-- either. No gap where a divider already made
-- one, nor between a header and the table right under it.
---@param tooltip GameTooltip
---@param rows table[] M.RowsToDraw's
function M.DrawRows(tooltip, rows)
  local previous
  for index, row in ipairs(rows) do
    local kind = row.table and "table" or row.section
    if kind == "divider" then
      AddDivider(tooltip, row.format)
    elseif kind then
      if previous ~= "divider" and not (kind == "table" and previous == "header") then tooltip:AddLine(" ") end
      tooltip:AddLine(row.label, unpack(row.color))
      if row.table then AddTable(tooltip, row.table) end
    else
      if index == 1 or previous == "table" then tooltip:AddLine(" ") end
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
