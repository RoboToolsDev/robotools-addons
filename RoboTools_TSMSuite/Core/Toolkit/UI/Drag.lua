--[[
  The one drag that follows the cursor (UI.CreateCursorDrag) and its ghost, for everything dragged inside our own
  windows. Each caller works out where a drop lands. Moving a window and its resize grip don't use this.
]]

local _, ns = ...
local Core = ns.Core
local Theme = Core.Theme
local UI = Core.UI
local SIZE = Theme.SIZE

local GHOST_CURSOR_GAP = 16 -- right of the cursor
local EDGE_SCROLL_ZONE, EDGE_SCROLL_STEP = 30, 12 -- px from a scroll frame's edge where it scrolls, and px a frame

--- Make a ghost: a small box with a name in it, which UI.CreateCursorDrag moves with the cursor
---@param width number
---@param height number|nil
---@return Frame ghost
function UI.CreateDragGhost(width, height)
  local ghost = CreateFrame("Frame", nil, UIParent, UI.BACKDROP_TEMPLATE)
  ghost:SetSize(width, height or SIZE.button)
  ghost:SetFrameStrata("TOOLTIP")
  UI.AddPopupBox(ghost)

  ghost.text = Theme.StyleText(ghost:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "text")
  ghost.text:SetPoint("LEFT", ghost, "LEFT", 8, 0)
  ghost.text:SetPoint("RIGHT", ghost, "RIGHT", -8, 0)
  ghost.text:SetJustifyH("LEFT")
  ghost.text:SetWordWrap(false)

  ghost:Hide()
  return ghost
end

--- Get the cursor in UIParent's units, or nil when it can't be told
---@return number|nil x, number|nil y
function UI.GetCursorPosition()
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
function UI.GetCursorBelowTop(frame)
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
local function ScrollNearEdge(scroll, y)
  local scrollTop, scrollBottom, scrollScale = scroll:GetTop(), scroll:GetBottom(), scroll:GetEffectiveScale()
  if type(scrollTop) ~= "number" or type(scrollBottom) ~= "number" or type(scrollScale) ~= "number" then
    return
  end

  local cursorY = y * UIParent:GetEffectiveScale() / scrollScale -- the cursor in the scroll frame's units
  local scrollOffset, scrollRange = scroll:GetVerticalScroll(), scroll:GetVerticalScrollRange()
  if cursorY > scrollTop - EDGE_SCROLL_ZONE then
    scroll:SetVerticalScroll(math.max(0, scrollOffset - EDGE_SCROLL_STEP))
  elseif cursorY < scrollBottom + EDGE_SCROLL_ZONE then
    scroll:SetVerticalScroll(math.min(scrollRange, scrollOffset + EDGE_SCROLL_STEP))
  end
end

--- Run one frame of a drag: move the ghost, tell the caller, and scroll near an edge
local function StepDrag(drag)
  if drag.item == nil then
    return
  end

  local options = drag.options
  -- With no ghost and no edge scroll, the caller reads the cursor itself
  if not (options.ghost or options.edgeScroll) then
    options.onMove(drag.item)
    return
  end

  local x, y = UI.GetCursorPosition()
  if not x then
    return
  end

  if options.ghost then
    options.ghost:ClearAllPoints()
    options.ghost:SetPoint("LEFT", UIParent, "BOTTOMLEFT", x + GHOST_CURSOR_GAP, y)
  end

  if options.onMove then
    options.onMove(drag.item, x, y)
  end

  if options.edgeScroll then
    ScrollNearEdge(options.edgeScroll, y)
  end
end

local Drag = {}
Drag.__index = Drag

--- Start dragging an item, anything but nil. text is what the ghost says
---@param item any
---@param text string|nil
function Drag:Start(item, text)
  local options = self.options
  self.item = item
  if options.ghost then
    options.ghost.text:SetText(text)
    options.ghost:Show()
  end

  if self.hasOwnDriver then
    self.driver:Show()
  else
    self.driver:SetScript("OnUpdate", self.step)
  end

  if options.cursor and SetCursor then
    SetCursor("UI_MOVE_CURSOR")
  end
end

--- End the drag, dropped or not. Returns the item to drop, or nil when there is nothing to drop
---@return any item
function Drag:Stop()
  local options, item = self.options, self.item
  self.item = nil
  -- Esc closed the window mid-drag. In the game, the let-go can come before the owner's OnHide has ended the drag
  if options.owner and not options.owner:IsVisible() then
    item = nil
  end

  if options.ghost then
    options.ghost:Hide()
  end

  if options.onEnd then
    options.onEnd()
  end

  if self.hasOwnDriver then
    self.driver:Hide()
  else
    self.driver:SetScript("OnUpdate", nil)
  end

  if options.cursor and ResetCursor then
    ResetCursor()
  end

  return item
end

--- Check if something is being dragged
---@return boolean
function Drag:IsDragging()
  return self.item ~= nil
end

--- Guard a callback when the drag has a module to report its errors under
local function GuardForModule(module, context, callback)
  if module then
    return Core.Guard(module, context, callback)
  end

  return callback
end

--[[
  Make a drag that follows the cursor. Make it once, then call drag:Start(item, text) and drag:Stop()
  options.owner: a frame that ends the drag when it hides, with nothing dropped, or nil when the caller ends it
  options.parent: the parent of the drag's own frame, or nil for owner
  options.driver: a frame to run on in place of its own. The drag takes its OnUpdate
  options.ghost: a UI.CreateDragGhost to show while dragging
  options.onMove(item, x, y): runs every frame. x and y, in UIParent's units, only come with a ghost or edgeScroll
  options.onEnd(): runs at every Stop
  options.edgeScroll: a scroll frame that scrolls while the cursor is near its top or bottom
  options.cursor: true for the game's move cursor while dragging
  options.module, options.context: for error messages, and options.hideContext for when the owner hides
]]
---@param options table
---@return table drag
function UI.CreateCursorDrag(options)
  local drag = setmetatable({ options = options, item = nil }, Drag)
  local function Run() StepDrag(drag) end
  drag.step = GuardForModule(options.module, options.context or "dragging", Run)

  if options.driver then
    drag.driver = options.driver
  else
    drag.hasOwnDriver = true
    drag.driver = CreateFrame("Frame", nil, options.parent or options.owner)
    drag.driver:Hide()
    drag.driver:SetScript("OnUpdate", drag.step)
  end

  if options.owner then
    local function Cancel() drag:Stop() end
    local hideContext = options.hideContext or options.context or "dragging"
    options.owner:HookScript("OnHide", GuardForModule(options.module, hideContext, Cancel))
  end

  return drag
end
