--[[
  RT Tooltip: dragging the line editor's rows (the editor itself is Options.lua). A row in either list drags by the row
  itself, on the core's drag (UI.CursorDrag): its ghost follows the cursor, the page scrolls near its top and bottom
  edge, and the gold drop line shows where it lands in the player's lines.
  Letting go hands the drop to M.Drop (Options.lua), which edits the working copy.
  In here, "down" is how far below the editor's top something is.
]]

local _, ns = ...
local Core, M = ns.Core, ns.RTTooltip
local Options, UI = Core.Options, Core.UI

-- The editor's rows, which Options.lua and AddList.lua lay out by too
M.EDITOR_LAYOUT = {
  rowWidth = 560, -- a row in either list
  headingTop = 24, -- the first header's row, below "Your lines"
  linesTop = 50, -- the first line's row, below the first header (M.LinesTop: higher while that one is off)
  lineRowHeight = 26, -- a row of your lines
}
local LAYOUT = M.EDITOR_LAYOUT
local ADD_DROP_MARGIN = 9 -- a row dropped this close above the "Add sources" header already counts as on it
local GHOST_WIDTH = 220 -- the box that follows the cursor while a row is dragged

local editor

-- The core's drag, whose item is { line } or { source }, and the gold drop line
local drag, marker

--- Get where the player's lines start, below the editor's top: under the first header, or in its place while it's off
function M.LinesTop()
  return M.Draft().top.on and LAYOUT.linesTop or LAYOUT.headingTop
end

--[[
  Find where a drop this far down lands: a slot in the player's lines (1 is the top, count + 1 the bottom), or "add" for
  the add list.
  line is the one being dropped, if it is one: a header with lines of its own lands between two headers (M.LandingSlot).
]]
function M.DropTarget(down, line)
  if down >= editor.addTop - ADD_DROP_MARGIN then
    return "add"
  end

  local slot = math.floor((down - M.LinesTop()) / LAYOUT.lineRowHeight + 0.5) + 1
  slot = math.max(1, math.min(slot, editor.count + 1))
  return line and M.LandingSlot(M.ShownLines(M.Draft().lines), line, slot) or slot
end

--- Stop a drag without dropping it, as the page closes or opens again
function M.EndDrag()
  if drag then
    drag:Stop()
  elseif ResetCursor then
    ResetCursor()
  end
end

--[[
  Mark where a drag would land, every frame after the ghost moved: the gold drop line, or the Add sources header lit
  while a line is over it, since dropping it there takes it off.
]]
local function MarkLanding(item)
  local down = UI.CursorBelowTop(editor)
  local target = down and M.DropTarget(down, item.line)
  if type(target) == "number" then
    -- The block's own heading always goes on top
    if item.source and item.source.key == M.HEADING_SOURCE then
      target = 1
    end

    marker:ClearAllPoints()
    marker:SetPoint("TOPLEFT", editor, "TOPLEFT", 0, -(M.LinesTop() + (target - 1) * LAYOUT.lineRowHeight) + 1)
    marker:Show()
  else
    marker:Hide()
  end

  editor.addHeader:SetTextColor(Options.RGB(target == "add" and item.line and "value" or "key"))
end

--- Make the drag for the editor on editorPage (Options.lua calls this once, as it builds the editor)
function M.CreateDrag(editorPage, editorFrame)
  editor = editorFrame
  local ghost = UI.DragGhost(GHOST_WIDTH, Options.BUTTON_HEIGHT)
  drag = UI.CursorDrag({
    owner = editorPage.outer,
    module = M,
    context = "dragging a tooltip line",
    hideContext = "closing its options page",
    ghost = ghost,
    edgeScroll = editorPage.scroll,
    cursor = true,
    onMove = MarkLanding,
    onEnd = function()
      marker:Hide()
      editor.addHeader:SetTextColor(Options.RGB("key"))
    end,
  })

  marker = Options.DropMarker(editor, LAYOUT.rowWidth)
  M.dragFrame = drag.driver
end

--- Start a drag: item is { line } or { source }, text is what the ghost at the cursor says
local function StartDrag(item, text)
  drag:Start(item, text)
end

local function StopDrag()
  local item = drag:Stop()
  if item then
    M.Drop(item, UI.CursorBelowTop(editor))
  end
end

--[[
  Make a row drag by the row itself, like the group lists, with no handle. Its boxes, buttons and swatch keep their
  clicks, and a press anywhere else on it starts the drag. Its empty space takes the mouse like a window's, so the side
  buttons still reach their key bindings.
  itemOf() gives what the drag carries, { line } or { source }, and the ghost's text.
]]
function M.DragByRow(row, itemOf)
  UI.AddWindowMouse(row, M)
  row.dragStart = Core.Guard(M, "dragging a tooltip line", function()
    StartDrag(itemOf())
  end)

  row.dragStop = Core.Guard(M, "dropping a tooltip line", StopDrag)
  row:RegisterForDrag("LeftButton")
  row:SetScript("OnDragStart", row.dragStart)
  row:SetScript("OnDragStop", row.dragStop)
end

--- Let a text on the row with a hover of its own (a source's name, a description) start the row's drag too
function M.DragFromText(row, fontString)
  local hover = fontString.rtTipHover
  if not hover then
    return
  end

  hover:RegisterForDrag("LeftButton")
  hover:SetScript("OnDragStart", row.dragStart)
  hover:SetScript("OnDragStop", row.dragStop)
end
