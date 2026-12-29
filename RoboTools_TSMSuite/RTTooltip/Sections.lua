--[[
  RT Tooltip: the player's own headers and dividers. In the saved list a header is { source = "rt:header", label = its
  title, format = "header", color }, and a divider { source = "rt:divider", format = "line" or "blank" }.
]]

local _, ns = ...
local M = ns.RTTooltip

-- What each is, by source. A new line gets the first of its formats
M.SECTIONS = {
  ["rt:header"] = { kind = "header", name = "Header", label = "New Header", formats = { "header" } },
  ["rt:divider"] = { kind = "divider", name = "Divider", label = "", formats = { "line", "blank" } },
}

-- The page's two buttons, in order
M.SECTION_SOURCES = { "rt:header", "rt:divider" }

-- The block's own heading while it's off, as an entry of the page's Add sources table
M.HEADING_SOURCE = "rt:heading"

--- Get which of M.SECTIONS a line's source names
---@param source string|nil
---@return table|nil
function M.GetSourceSection(source)
  return M.SECTIONS[strtrim(source or ""):lower()]
end

--- Make a new header or divider line
---@param source string "rt:header" / "rt:divider"
---@return table line
function M.NewSection(source)
  local section = M.SECTIONS[source]
  return { source = source, label = section.label, format = section.formats[1], on = true, hideZero = true }
end

--- Make the block's own heading a header line for the page. The saved list never has it
---@param heading string
---@param color number[]|nil
---@param isOn boolean
---@return table line
function M.BuildTopHeader(heading, color, isOn)
  local line = M.NewSection("rt:header")
  line.label, line.color, line.on = heading, color, isOn
  return line
end

--- Get the entry of a block's heading for the page's Add sources table
---@param heading string
---@return table source
function M.GetHeadingSource(heading)
  return { key = M.HEADING_SOURCE, name = heading, variable = "rtheading", custom = false }
end

---@param line table
---@return boolean
function M.IsHeader(line)
  local section = M.GetSourceSection(line.source)
  return section ~= nil and section.kind == "header"
end

---@param lines table[]
---@return table[]
function M.GetShownLines(lines)
  local shownLines = {}
  for _, line in ipairs(lines) do
    if line.on then
      shownLines[#shownLines + 1] = line
    end
  end

  return shownLines
end

--- List what moves when a line is dragged: the line, and with a header every line under it
---@param shownLines table[]
---@param line table
---@return table[]
function M.GetLinesToMove(shownLines, line)
  local movingLines = {}
  for _, otherLine in ipairs(shownLines) do
    if otherLine == line then
      movingLines[1] = line
      if not M.IsHeader(line) then
        break
      end
    elseif movingLines[1] then
      if M.IsHeader(otherLine) then
        break
      end

      movingLines[#movingLines + 1] = otherLine
    end
  end

  return movingLines
end

--- Find where a line dropped at slot lands. A header with lines goes between two headers, so it never splits another's
---@param shownLines table[]
---@param line table
---@param slot number
---@return number
function M.CalculateLandingSlot(shownLines, line, slot)
  if not M.IsHeader(line) or #M.GetLinesToMove(shownLines, line) < 2 then
    return slot
  end

  local nearestSlot = #shownLines + 1
  for index, otherLine in ipairs(shownLines) do
    if M.IsHeader(otherLine) and math.abs(index - slot) < math.abs(nearestSlot - slot) then
      nearestSlot = index
    end
  end

  return nearestSlot
end

--- Pick the rows to draw. A header with nothing under it is left out, and so is a divider with nothing on one side
---@param rows table[]
---@return table[]
function M.GetRowsToDraw(rows)
  -- isFilled[a header's row] = something shows under it
  local isFilled, headerRow = {}, nil
  for _, row in ipairs(rows) do
    if row.section == "header" then
      headerRow = row
    elseif not row.section and headerRow then
      isFilled[headerRow] = true
    end
  end

  -- waitingRow is a divider that shows once something follows it
  local drawnRows, waitingRow = {}, nil
  for _, row in ipairs(rows) do
    if row.section == "divider" then
      if #drawnRows > 0 then
        waitingRow = waitingRow or row
      end
    elseif row.section ~= "header" or isFilled[row] then
      if waitingRow then
        drawnRows[#drawnRows + 1] = waitingRow
      end

      waitingRow = nil
      drawnRows[#drawnRows + 1] = row
    end
  end

  return drawnRows
end
