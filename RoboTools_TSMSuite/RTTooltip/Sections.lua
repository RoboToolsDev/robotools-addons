--[[
  RT Tooltip: the player's own headers and dividers. Each is one line in the player's list, added, moved and taken off
  like any other, and there can be many.
  A header is a title over the lines under it, drawn like the block's own heading. A divider splits the lines above it
  from those below, as a thin line or a blank one.
  This file says what they are and which ones show, and Drawing.lua draws them. No frames here.

  In the saved list a header is { source = "rt:header", label = its title, format = "header", color }, and a divider
  { source = "rt:divider", format = "line" or "blank" }. A version without them has no such source and leaves them out.
]]

local _, ns = ...
local M = ns.RTTooltip

--[[
  What each is, by source. name: what the page calls it. label: its title until the player types one.
  formats: the looks its line can have. A new line gets the first.
]]
M.SECTIONS = {
  ["rt:header"] = { kind = "header", name = "Header", label = "New Header", formats = { "header" } },
  ["rt:divider"] = { kind = "divider", name = "Divider", label = "", formats = { "line", "blank" } },
}

-- The page's two buttons, in order
M.SECTION_SOURCES = { "rt:header", "rt:divider" }

--- Get which of M.SECTIONS a line's source names, or nil for a price, a flag or a block
---@param source string|nil
---@return table|nil
function M.SectionOf(source)
  return M.SECTIONS[strtrim(source or ""):lower()]
end

--- Make a new header or divider line
---@param source string "rt:header" / "rt:divider"
---@return table line
function M.NewSection(source)
  local section = M.SECTIONS[source]
  return { source = source, label = section.label, format = section.formats[1], on = true, hideZero = true }
end

--- Make the block's own heading a header line for the page, always the first one there. The saved list never has it
---@param heading string
---@param color number[]|nil
---@param isOn boolean
---@return table line
function M.TopHeader(heading, color, isOn)
  local line = M.NewSection("rt:header")
  line.label, line.color, line.on = heading, color, isOn
  return line
end

-- The block's own heading while it's off, as an entry of the page's Add sources table: + shows it again
M.HEADING_SOURCE = "rt:heading"

--- Make that entry
---@param heading string
---@return table source
function M.HeadingSource(heading)
  return { key = M.HEADING_SOURCE, name = heading, variable = "rtheading", custom = false }
end

--- Check whether a line is a header
---@param line table
---@return boolean
function M.IsHeader(line)
  local section = M.SectionOf(line.source)
  return section ~= nil and section.kind == "header"
end

--- List the lines that are on, in tooltip order
---@param lines table[]
---@return table[]
function M.ShownLines(lines)
  local shown = {}
  for _, line in ipairs(lines) do
    if line.on then
      shown[#shown + 1] = line
    end
  end

  return shown
end

--[[
  List what moves when a line is dragged: the line, and with a header every line under it, up to the next header.
  Empty for a line that isn't in the list. shown is what M.ShownLines gives.
]]
---@param shown table[]
---@param line table
---@return table[]
function M.MovesWith(shown, line)
  local moving = {}
  for _, other in ipairs(shown) do
    if other == line then
      moving[1] = line
      if not M.IsHeader(line) then
        break
      end
    elseif moving[1] then
      if M.IsHeader(other) then
        break
      end

      moving[#moving + 1] = other
    end
  end

  return moving
end

--[[
  Find where a line dropped at slot lands: before the slot-th shown line, or at the bottom past the end.
  A header that brings lines of its own goes to the nearest spot between two headers, so it never cuts another one's
  lines in two. One with none lands anywhere, and what follows it is under it from then on.
]]
---@param shown table[]
---@param line table
---@param slot number
---@return number
function M.LandingSlot(shown, line, slot)
  if not M.IsHeader(line) or #M.MovesWith(shown, line) < 2 then
    return slot
  end

  local nearest = #shown + 1
  for index, other in ipairs(shown) do
    if M.IsHeader(other) and math.abs(index - slot) < math.abs(nearest - slot) then
      nearest = index
    end
  end

  return nearest
end

--[[
  Pick the rows to draw, of everything the item could show. A row with row.section is a heading ("header", the block's
  own first) or a "divider".
  A header with nothing under it before the next one is left out. So is a divider with nothing above or nothing below
  it, and of several in a row only the first shows.
]]
---@param rows table[]
---@return table[]
function M.RowsToDraw(rows)
  -- isFilled[a header's row] = something shows under it
  local isFilled, header = {}, nil
  for _, row in ipairs(rows) do
    if row.section == "header" then
      header = row
    elseif not row.section and header then
      isFilled[header] = true
    end
  end

  -- waiting is a divider that shows once something follows it
  local drawn, waiting = {}, nil
  for _, row in ipairs(rows) do
    if row.section == "divider" then
      if #drawn > 0 then
        waiting = waiting or row
      end
    elseif row.section ~= "header" or isFilled[row] then
      if waiting then
        drawn[#drawn + 1] = waiting
      end

      waiting = nil
      drawn[#drawn + 1] = row
    end
  end

  return drawn
end
