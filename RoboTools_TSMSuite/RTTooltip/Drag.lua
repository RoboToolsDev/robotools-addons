-- RT Tooltip: dragging the line editor's rows (the editor itself is Options.lua). A row drags by the row itself,
-- in either list: the core's drag ghost follows the cursor, the gold drop line shows where it lands in your lines,
-- and letting go hands the drop to M.Drop (Options.lua), which edits the working copy. "down" = how far below the
-- editor's top something is.

local _, ns = ...
local Core, M = ns.Core, ns.RTTooltip
local Options, UI = Core.Options, Core.UI

-- The editor's rows, which Options.lua lays out by too
M.EDITOR_LAYOUT = {
  rowWidth = 560,      -- a row in either list
  linesTop = 24,       -- first line row, below "Your lines"
  lineRowHeight = 26,  -- a row of your lines
}
local LAYOUT = M.EDITOR_LAYOUT
local ADD_DROP_MARGIN = 9 -- a row dropped this close above the "Add sources" header already counts as on it
local EDGE_SCROLL_ZONE, EDGE_SCROLL_STEP = 30, 12 -- dragging this near the page's top / bottom scrolls it, this fast
local GHOST_WIDTH = 220 -- the box that follows the cursor while a row is dragged

local page, editor
local dragged -- { line = a line } or { source = a source } while a row is being dragged
local dragFrame, ghost, marker -- what runs the drag, the box at the cursor, the gold drop line

-- Where a drop `down` from the editor's top lands: a slot in your lines (1 = top, count + 1 = bottom), or
-- "add" (the add list)
function M.DropTarget(down)
  if down >= editor.addTop - ADD_DROP_MARGIN then return "add" end
  local slot = math.floor((down - LAYOUT.linesTop) / LAYOUT.lineRowHeight + 0.5) + 1
  return math.max(1, math.min(slot, editor.count + 1))
end

-- The cursor: x, y in UIParent units, and how far down from the editor's top it is (nil when the frames
-- aren't laid out)
local function Cursor()
  if not GetCursorPosition then return end
  local x, y = GetCursorPosition()
  local scale = UIParent:GetEffectiveScale()
  if type(x) ~= "number" or type(scale) ~= "number" then return end
  x, y = x / scale, y / scale
  local editorTop, editorScale = editor:GetTop(), editor:GetEffectiveScale()
  if type(editorTop) ~= "number" or type(editorScale) ~= "number" then return x, y end
  return x, y, editorTop - y * scale / editorScale
end

-- Stops a drag without dropping it (the page closing, or opening again)
function M.EndDrag()
  dragged = nil
  if dragFrame then
    ghost:Hide()
    marker:Hide()
    dragFrame:Hide()
    editor.addHeader:SetTextColor(Options.RGB("key"))
  end
  if ResetCursor then ResetCursor() end
end

-- Follows the cursor: the ghost row, the gold drop line, and scrolling near the page's top / bottom edge
local function FollowCursor()
  if not dragged then return end
  local x, y, down = Cursor()
  if not x then return end
  ghost:ClearAllPoints()
  ghost:SetPoint("LEFT", UIParent, "BOTTOMLEFT", x + 16, y)
  local target = down and M.DropTarget(down)
  if type(target) == "number" then
    marker:ClearAllPoints()
    marker:SetPoint("TOPLEFT", editor, "TOPLEFT", 0, -(LAYOUT.linesTop + (target - 1) * LAYOUT.lineRowHeight) + 1)
    marker:Show()
  else
    marker:Hide()
  end
  -- (the Add sources header lights up while a line is dragged over it: dropping there takes it off)
  editor.addHeader:SetTextColor(Options.RGB(target == "add" and dragged.line and "value" or "key"))
  local scroll = page.scroll
  local scrollTop, scrollBottom, scrollScale = scroll:GetTop(), scroll:GetBottom(), scroll:GetEffectiveScale()
  if type(scrollTop) ~= "number" or type(scrollBottom) ~= "number" or type(scrollScale) ~= "number" then return end
  local cursorY = y * UIParent:GetEffectiveScale() / scrollScale -- the cursor in the scroll frame's units
  local scrolled, scrollRange = scroll:GetVerticalScroll(), scroll:GetVerticalScrollRange()
  if cursorY > scrollTop - EDGE_SCROLL_ZONE then
    scroll:SetVerticalScroll(math.max(0, scrolled - EDGE_SCROLL_STEP))
  elseif cursorY < scrollBottom + EDGE_SCROLL_ZONE then
    scroll:SetVerticalScroll(math.min(scrollRange, scrolled + EDGE_SCROLL_STEP))
  end
end

-- Makes the drag's frames for the editor on `editorPage` (Options.lua, once, as it builds the editor)
function M.CreateDrag(editorPage, editorFrame)
  page, editor = editorPage, editorFrame
  dragFrame = CreateFrame("Frame", nil, page.outer)
  dragFrame:Hide()
  dragFrame:SetScript("OnUpdate", Core.Guard(M, "dragging a tooltip line", FollowCursor))
  ghost = UI.DragGhost(GHOST_WIDTH, Options.BUTTON_HEIGHT)
  marker = Options.DropMarker(editor, LAYOUT.rowWidth)
  page.outer:HookScript("OnHide", Core.Guard(M, "closing its options page", M.EndDrag))
  M.dragFrame = dragFrame
end

-- item = { line } or { source }; text = what the ghost at the cursor says
local function StartDrag(item, text)
  dragged = item
  ghost.text:SetText(text)
  ghost:Show()
  dragFrame:Show()
  if SetCursor then SetCursor("UI_MOVE_CURSOR") end
end

local function StopDrag()
  local item = dragged
  M.EndDrag()
  if item then
    local _, _, down = Cursor()
    M.Drop(item, down)
  end
end

-- A row drags by the row itself, like the group lists: no handle. Its boxes, buttons and swatch keep their
-- clicks; a press anywhere else on the row starts the drag (its empty space takes the mouse like a window's, so
-- the side buttons still reach their key bindings). itemOf() gives what the drag carries ({ line } or { source })
-- and the ghost's text.
function M.DragByRow(row, itemOf)
  UI.AddWindowMouse(row, M)
  row.dragStart = Core.Guard(M, "dragging a tooltip line", function() StartDrag(itemOf()) end)
  row.dragStop = Core.Guard(M, "dropping a tooltip line", StopDrag)
  row:RegisterForDrag("LeftButton")
  row:SetScript("OnDragStart", row.dragStart)
  row:SetScript("OnDragStop", row.dragStop)
end

-- A text on the row with a hover of its own (a source's name, a description): its hover frame starts the drag too
function M.DragFromText(row, fontString)
  local hover = fontString.rtTipHover
  if not hover then return end
  hover:RegisterForDrag("LeftButton")
  hover:SetScript("OnDragStart", row.dragStart)
  hover:SetScript("OnDragStop", row.dragStop)
end
