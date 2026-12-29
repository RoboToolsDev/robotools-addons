-- RoboToolsCore, front end: the one drag that follows the cursor (UI widgets, part of UI.lua). Every drag in our own
-- windows (a group tree's rows, the settings pages' reorder list, RT Tooltip's line editor, a scroll list's thumb)
-- runs on UI.CursorDrag: a frame that works only while something is dragged, the ghost that follows the cursor,
-- and the end that runs the same way on a drop, on Esc or when the window goes. Each caller keeps its own drop maths
-- (where a row lands) and reads the cursor with UI.CursorPosition / UI.CursorBelowTop. The window's own move and
-- the resize grips are the game's StartMoving / StartSizing, not this.

local _, ns = ...
local Core = ns.Core
local Theme = Core.Theme
local UI = Core.UI
local SIZE = Theme.SIZE

local GHOST_CURSOR_GAP = 16 -- the ghost, right of the cursor
local EDGE_SCROLL_ZONE, EDGE_SCROLL_STEP = 30, 12 -- this near a scroll frame's top / bottom, it scrolls this fast

-- What follows the cursor while something is dragged in one of our own windows: a small box with a name in it
-- (ghost.text), over everything, a long name cut at its edge. Hidden until the drag starts; UI.CursorDrag moves it.
-- The one ghost: the group trees, the settings pages' reorder list and RT Tooltip's line editor all use it.
---@param width number
---@param height number|nil
---@return Frame ghost
function UI.DragGhost(width, height)
  local ghost = CreateFrame("Frame", nil, UIParent, UI.BACKDROP_TEMPLATE)
  ghost:SetSize(width, height or SIZE.button)
  ghost:SetFrameStrata("TOOLTIP")
  UI.PopupBox(ghost)
  ghost.text = Theme.Text(ghost:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "text")
  ghost.text:SetPoint("LEFT", ghost, "LEFT", 8, 0)
  ghost.text:SetPoint("RIGHT", ghost, "RIGHT", -8, 0)
  ghost.text:SetJustifyH("LEFT")
  ghost.text:SetWordWrap(false)
  ghost:Hide()
  return ghost
end

-- The cursor in UIParent's units (what a frame placed on UIParent uses); nil when it can't be told
---@return number|nil x, number|nil y
function UI.CursorPosition()
  if not GetCursorPosition then
    return nil
  end

  local x, y = GetCursorPosition()
  local scale = UIParent:GetEffectiveScale()
  if type(x) ~= "number" or type(y) ~= "number" or type(scale) ~= "number" or scale <= 0 then
    return nil
  end

  return x / scale, y / scale
end

-- How far below `frame`'s top edge the cursor is, in the frame's own units (negative above it); nil when the frame
-- isn't laid out or the cursor can't be told. Every "which row is under the cursor" starts here.
---@param frame Frame
---@return number|nil
function UI.CursorBelowTop(frame)
  local top, scale = frame:GetTop(), frame:GetEffectiveScale()
  if not (GetCursorPosition and type(top) == "number" and type(scale) == "number" and scale > 0) then
    return nil
  end

  local _, cursorY = GetCursorPosition()
  if type(cursorY) ~= "number" then
    return nil
  end

  return top - cursorY / scale
end

--- Scrolls `scroll` a step while the cursor (y, UIParent units) is near its top or bottom edge
local function EdgeScroll(scroll, y)
  local scrollTop, scrollBottom, scrollScale = scroll:GetTop(), scroll:GetBottom(), scroll:GetEffectiveScale()
  if type(scrollTop) ~= "number" or type(scrollBottom) ~= "number" or type(scrollScale) ~= "number" then
    return
  end

  local cursorY = y * UIParent:GetEffectiveScale() / scrollScale -- the cursor in the scroll frame's units
  local scrolled, scrollRange = scroll:GetVerticalScroll(), scroll:GetVerticalScrollRange()
  if cursorY > scrollTop - EDGE_SCROLL_ZONE then
    scroll:SetVerticalScroll(math.max(0, scrolled - EDGE_SCROLL_STEP))
  elseif cursorY < scrollBottom + EDGE_SCROLL_ZONE then
    scroll:SetVerticalScroll(math.min(scrollRange, scrolled + EDGE_SCROLL_STEP))
  end
end

-- One frame of a drag: the ghost goes right of the cursor, the caller marks where it would land, the list scrolls
-- near its edge
local function Step(drag)
  if drag.item == nil then
    return
  end

  local opts = drag.opts
  if not (opts.ghost or opts.edgeScroll) then -- (nothing of its own at the cursor: the caller reads it its own way)
    opts.onMove(drag.item)
    return
  end

  local x, y = UI.CursorPosition()
  if not x then
    return
  end

  if opts.ghost then
    opts.ghost:ClearAllPoints()
    opts.ghost:SetPoint("LEFT", UIParent, "BOTTOMLEFT", x + GHOST_CURSOR_GAP, y)
  end

  if opts.onMove then
    opts.onMove(drag.item, x, y)
  end

  if opts.edgeScroll then
    EdgeScroll(opts.edgeScroll, y)
  end
end

local Drag = {}
Drag.__index = Drag

-- Starts the drag: `item` is what is dragged (anything but nil; the caller's own), `text` what the ghost says
---@param item any
---@param text string|nil
function Drag:Start(item, text)
  local opts = self.opts
  self.item = item
  if opts.ghost then
    opts.ghost.text:SetText(text)
    opts.ghost:Show()
  end

  if self.ownDriver then
    self.driver:Show()
  else
    self.driver:SetScript("OnUpdate", self.step)
  end

  if opts.cursor and SetCursor then
    SetCursor("UI_MOVE_CURSOR")
  end
end

-- Ends the drag, dropped or not: the ghost and the driver stop, then opts.onEnd. Safe to call when nothing is
-- dragged (the owner hiding runs it every time). Gives back what was dragged (nil when nothing was, or when the
-- owner is off screen: the let-go of a drag whose window went drops nothing): the caller drops it where its own
-- maths says, only when this gives it back.
---@return any item
function Drag:Stop()
  local opts, item = self.opts, self.item
  self.item = nil
  -- (Esc closing the window mid-drag: in the game the let-go can come before the owner's own OnHide has ended the
  -- drag)
  if opts.owner and not opts.owner:IsVisible() then
    item = nil
  end

  if opts.ghost then
    opts.ghost:Hide()
  end

  if opts.onEnd then
    opts.onEnd()
  end

  if self.ownDriver then
    self.driver:Hide()
  else
    self.driver:SetScript("OnUpdate", nil)
  end

  if opts.cursor and ResetCursor then
    ResetCursor()
  end

  return item
end

-- Whether something is being dragged now
---@return boolean
function Drag:IsDragging()
  return self.item ~= nil
end

-- One drag that follows the cursor. Make it once, with the frames it serves; then drag:Start(item, text) when a
-- drag starts and drag:Stop() when it's let go (it gives back the item). opts:
--   owner       a frame whose hiding ends the drag (drag:Stop, nothing dropped); nil: the caller ends it itself
--   parent      the parent of the drag's own driver frame (default owner)
--   driver      an existing frame to run on instead of one of its own (its OnUpdate is set only while dragging;
--               the scroll thumb's grab frame)
--   module, context   who owns the drag and what it is doing, for the error capture on every frame of it
--               (hideContext: what the owner's hiding is doing, when that reads better than context)
--   ghost       a UI.DragGhost: shown with the text at Start, kept right of the cursor, hidden at Stop
--   onMove(item, x, y)  every frame while dragging, after the ghost moved (x, y: the cursor in UIParent units;
--               a drag with no ghost and no edge scroll passes only item, and the caller reads the cursor itself)
--   onEnd()     at every Stop, after the ghost hid: the caller's drop marks go
--   edgeScroll  a scroll frame that scrolls while the cursor is near its top or bottom edge
--   cursor      true: the game's move cursor while dragging
-- The drag's frame is drag.driver.
---@param opts table
---@return table drag
function UI.CursorDrag(opts)
  local drag = setmetatable({ opts = opts, item = nil }, Drag)
  local function Run() Step(drag) end
  drag.step = opts.module and Core.Guard(opts.module, opts.context or "dragging", Run) or Run
  if opts.driver then
    drag.driver = opts.driver
  else
    drag.ownDriver = true
    drag.driver = CreateFrame("Frame", nil, opts.parent or opts.owner)
    drag.driver:Hide()
    drag.driver:SetScript("OnUpdate", drag.step)
  end

  if opts.owner then
    local function Cancel() drag:Stop() end
    opts.owner:HookScript(
      "OnHide",
      opts.module and Core.Guard(opts.module, opts.hideContext or opts.context or "dragging", Cancel) or Cancel
    )
  end

  return drag
end
