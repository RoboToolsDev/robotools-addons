--[[
  The one drag that follows the cursor (UI.CursorDrag) and its ghost, for everything dragged inside our own windows.
  Each caller works out where a drop lands. Moving a window and its resize grip don't use this.
]]

local _, ns = ...
local Core = ns.Core
local Theme = Core.Theme
local UI = Core.UI
local SIZE = Theme.SIZE

local GHOST_CURSOR_GAP = 16 -- right of the cursor
local EDGE_SCROLL_ZONE, EDGE_SCROLL_STEP = 30, 12 -- px from a scroll frame's edge where it scrolls, and px a frame

--- Make a ghost: a small box with a name in it, which UI.CursorDrag moves with the cursor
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

--- Get the cursor in UIParent's units, or nil when it can't be told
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

--- Get how far the cursor is below a frame's top, in the frame's units. Negative above it, nil when it can't be told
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

--- Scroll a step while the cursor is near the scroll frame's top or bottom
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

--- Run one frame of a drag: move the ghost, tell the caller, and scroll near an edge
local function Step(drag)
  if drag.item == nil then
    return
  end

  local opts = drag.opts
  -- With nothing of its own at the cursor, the caller reads it its own way
  if not (opts.ghost or opts.edgeScroll) then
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

--- Start dragging an item, anything but nil. text is what the ghost says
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

--- End the drag, dropped or not. Returns the item to drop, or nil when there is nothing to drop
---@return any item
function Drag:Stop()
  local opts, item = self.opts, self.item
  self.item = nil
  -- Esc closed the window mid-drag. In the game, the let-go can come before the owner's OnHide has ended the drag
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

--- Check if something is being dragged
---@return boolean
function Drag:IsDragging()
  return self.item ~= nil
end

--[[
  Make a drag that follows the cursor. Make it once, then call drag:Start(item, text) and drag:Stop()
  opts.owner: a frame that ends the drag when it hides, with nothing dropped, or nil when the caller ends it
  opts.parent: the parent of the drag's own frame, or nil for owner
  opts.driver: a frame to run on in place of its own. The drag takes its OnUpdate
  opts.ghost: a UI.DragGhost to show while dragging
  opts.onMove(item, x, y): runs every frame. x and y, in UIParent's units, only come with a ghost or edgeScroll
  opts.onEnd(): runs at every Stop
  opts.edgeScroll: a scroll frame that scrolls while the cursor is near its top or bottom
  opts.cursor: true for the game's move cursor while dragging
  opts.module, opts.context: for error messages, and opts.hideContext for when the owner hides
]]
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
