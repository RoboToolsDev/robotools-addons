-- RT Tooltip: the player's own headers and dividers. Each is one line in the player's list, added, moved and taken off
-- like any other, and there can be many. A header is a title over the lines under it, drawn like the block's own
-- heading; a divider splits the lines above it from those below, as a thin line or a blank one. This file says what
-- they are and which ones show; Tooltip.lua draws them. No frames here.
-- In the saved list a header is { source = "rt:header", label = its title, format = "header", color }, a divider
-- { source = "rt:divider", format = "line" / "blank" }. A version without them has no such source: it leaves them out.

local _, ns = ...
local M = ns.RTTooltip

-- source -> what it is: kind, name = what the page calls it, label = its title until the player types one, formats =
-- the looks its line can have, the first one its own to start with
M.SECTIONS = {
  ["rt:header"] = { kind = "header", name = "Header", label = "New Header", formats = { "header" } },
  ["rt:divider"] = { kind = "divider", name = "Divider", label = "", formats = { "line", "blank" } },
}
-- (the page's two buttons, in order)
M.SECTION_SOURCES = { "rt:header", "rt:divider" }

-- What a line's source names: one of M.SECTIONS, or nil for a price, a flag or a block
---@param source string|nil
---@return table|nil
function M.SectionOf(source)
  return M.SECTIONS[strtrim(source or ""):lower()]
end

-- A new header or divider line
---@param source string "rt:header" / "rt:divider"
---@return table line
function M.NewSection(source)
  local section = M.SECTIONS[source]
  return { source = source, label = section.label, format = section.formats[1], on = true, hideZero = true }
end

-- The rows to draw, of everything the item could show. Rows with row.section ("header" / "divider") are the headings,
-- the block's own first, and the dividers. A header with nothing under it before the next one is left out; so is a
-- divider with nothing above or nothing below it, and of several in a row only the first shows.
---@param rows table[]
---@return table[]
function M.RowsToDraw(rows)
  local isFilled, header = {}, nil -- isFilled[a header's row] = something shows under it
  for _, row in ipairs(rows) do
    if row.section == "header" then
      header = row
    elseif not row.section and header then
      isFilled[header] = true
    end
  end
  local drawn, waiting = {}, nil -- waiting = a divider that shows once something follows it
  for _, row in ipairs(rows) do
    if row.section == "divider" then
      if #drawn > 0 then waiting = waiting or row end
    elseif row.section ~= "header" or isFilled[row] then
      if waiting then drawn[#drawn + 1] = waiting end
      waiting = nil
      drawn[#drawn + 1] = row
    end
  end
  return drawn
end
