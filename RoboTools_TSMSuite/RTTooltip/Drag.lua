-- RT Tooltip: dragging the line editor's rows. "down" is how far below the editor's top something is

local _, ns = ...
local Core, M = ns.Core, ns.RTTooltip
local Options, UI = Core.Options, Core.UI

-- The editor's rows, which Options.lua and AddList.lua lay out by too
M.EDITOR_LAYOUT = {
  rowWidth = 560, -- a row in either list
  headingTop = 24, -- the heading's row
  linesTop = 50, -- the first line's row, below the heading
  lineRowHeight = 26, -- a row of your lines
}
local LAYOUT = M.EDITOR_LAYOUT
local ADD_DROP_MARGIN = 9 -- this close above the "Add sources" header already counts as on it
local GHOST_WIDTH = 220 -- the box that follows the cursor

local editor

-- The core's drag, whose item is { line } or { source }, and the gold drop line
local drag, marker

--- Get where the player's lines start, below the editor's top
function M.GetLinesTop()
  return M.GetDraft().heading.on and LAYOUT.linesTop or LAYOUT.headingTop
end

--- Get where a drop this far down lands: a slot in the player's lines, or "add" for the add list
function M.GetDropTarget(down, line)
  if down >= editor.addTop - ADD_DROP_MARGIN then
    return "add"
  end

  local slot = math.floor((down - M.GetLinesTop()) / LAYOUT.lineRowHeight + 0.5) + 1
  slot = math.max(1, math.min(slot, editor.count + 1))
  return line and M.CalculateLandingSlot(M.GetShownLines(M.GetDraft().lines), line, slot) or slot
end

--- Stop a drag without dropping it
function M.CancelDrag()
  if drag then
    drag:Stop()
  elseif ResetCursor then
    ResetCursor()
  end
end

--- Mark where a drag would land
local function MarkLanding(item)
  local down = UI.GetCursorBelowTop(editor)
  local target = down and M.GetDropTarget(down, item.line)
  if type(target) == "number" then
    -- The heading always goes on top
    if item.source and item.source.key == M.HEADING_SOURCE then
      target = 1
    end

    marker:ClearAllPoints()
    marker:SetPoint("TOPLEFT", editor, "TOPLEFT", 0, -(M.GetLinesTop() + (target - 1) * LAYOUT.lineRowHeight) + 1)
    marker:Show()
  else
    marker:Hide()
  end

  editor.addHeader:SetTextColor(Options.GetRGB(target == "add" and item.line and "value" or "key"))
end

local function ClearLanding()
  marker:Hide()
  editor.addHeader:SetTextColor(Options.GetRGB("key"))
end

--- Make the drag for the editor on editorPage
function M.CreateDrag(editorPage, editorFrame)
  editor = editorFrame

  local ghost = UI.CreateDragGhost(GHOST_WIDTH, Options.BUTTON_HEIGHT)
  drag = UI.CreateCursorDrag({
    owner = editorPage.outer,
    module = M,
    context = "dragging a tooltip line",
    hideContext = "closing its options page",
    ghost = ghost,
    edgeScroll = editorPage.scroll,
    cursor = true,
    onMove = MarkLanding,
    onEnd = ClearLanding,
  })

  marker = Options.CreateDropMarker(editor, LAYOUT.rowWidth)
  M.dragFrame = drag.driver
end

--- Start a drag: item is { line } or { source }, text is what the ghost says
local function StartDrag(item, text)
  drag:Start(item, text)
end

--- End the drag, and drop what it held where the cursor is
local function DropDrag()
  local item = drag:Stop()
  if item then
    M.DropDraggedItem(item, UI.GetCursorBelowTop(editor))
  end
end

--- Make a row drag by the row itself. Its empty space takes the mouse like a window's, so the side buttons still work
function M.EnableRowDrag(row, getItem)
  UI.AddWindowMouse(row, M)
  row.dragStart = Core.Guard(M, "dragging a tooltip line", function()
    StartDrag(getItem())
  end)

  row.dragStop = Core.Guard(M, "dropping a tooltip line", DropDrag)
  row:RegisterForDrag("LeftButton")
  row:SetScript("OnDragStart", row.dragStart)
  row:SetScript("OnDragStop", row.dragStop)
end

--- Let a text on the row with a hover of its own start the row's drag too
function M.EnableTextDrag(row, fontString)
  local hover = fontString.rtTipHover
  if not hover then
    return
  end

  hover:RegisterForDrag("LeftButton")
  hover:SetScript("OnDragStart", row.dragStart)
  hover:SetScript("OnDragStop", row.dragStop)
end
