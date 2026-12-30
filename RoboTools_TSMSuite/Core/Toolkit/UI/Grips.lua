-- The resize grip and the split handle

local _, ns = ...
local Core = ns.Core
local Theme = Core.Theme
local UI = Core.UI
local SIZE = Theme.SIZE

--- Settings

local GRIP_SIZE = SIZE.icon -- just its icon, like TSM's
local GRIP_LEVELS_ABOVE = 10 -- frame levels, so the window's content never covers it
local RESIZE_TIP = Core.Config.RESIZE_TIP -- every grip's and split handle's tip
local RESIZE_CONTEXT = "resizing a window"
local SPLIT_CONTEXT = "resizing two boxes"
local SPLIT_MIN_ROWS = 2 -- the least a box keeps beyond its header, which its caller turns into px
local SPLIT_BAR_WIDTH, SPLIT_BAR_HEIGHT = 36, 3 -- the small bar in the middle of the strip, so it reads as a handle
local SPLIT_LINE_ALPHA = 0.35 -- the line across the whole strip
local SPLIT_REACH = 2 -- px past its top and bottom that still take the mouse. No more, since headers start 2 down
local SPLIT_LEVELS_ABOVE = 10 -- frame levels, so the boxes' own frames never sit over it
UI.SPLIT_MIN_ROWS = SPLIT_MIN_ROWS

--- Resize grips: TSM's corner icon in a window's bottom-right corner

--- Check that a handle isn't being dragged: the mouse can leave it and come back mid-drag
local function IsNotDragging(handle)
  return not handle.isDragging
end

--- Get the saved sizes of the core's own windows by name, nil until they're loaded. The Suite puts its own in place
---@return table<string, { width: number, height: number }>|nil
function UI.GetSavedSizes()
  return nil
end

--- Make the grip itself, in the window's bottom-right corner
local function CreateGrip(window, text, module)
  local grip = CreateFrame("Button", nil, window)
  grip:SetSize(GRIP_SIZE, GRIP_SIZE)
  grip:SetPoint("BOTTOMRIGHT", window, "BOTTOMRIGHT", 0, 0)
  grip:SetFrameLevel(window:GetFrameLevel() + GRIP_LEVELS_ABOVE)
  grip:RegisterForClicks("RightButtonUp")

  UI.AddDevInfo(grip, "resize grip", module, function()
    local width, height = tonumber(window:GetWidth()) or 0, tonumber(window:GetHeight()) or 0
    return {
      { "Resizes", UI.GetFrameName(window) or "an unnamed window" },
      { "Window size", UI.GetSizeText(width, height) },
    }
  end, "Resize grip")

  grip.icon = grip:CreateTexture(nil, "OVERLAY")
  grip.icon:SetPoint("CENTER")
  UI.SetIcon(grip.icon, "resize", "textDim")

  grip:SetScript("OnEnter", function(self)
    self.icon:SetVertexColor(Theme.GetColor("text"))
  end)

  grip:SetScript("OnLeave", function(self)
    self.icon:SetVertexColor(Theme.GetColor("textDim"))
  end)

  UI.AddTip(grip, { text = text, when = IsNotDragging, module = module })
  return grip
end

--- Pin a window by its top-left corner, so a new size grows it right and down
local function PinTopLeft(window)
  local left, top = window:GetLeft(), window:GetTop()
  if not (left and top) then
    return
  end

  window:ClearAllPoints()
  window:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top)
end

--- Pin a window by its center, so a new size grows it on every side. A drag of its grip pins the corner again
---@param window Frame
function UI.PinCenter(window)
  local centerX, centerY = window:GetCenter()
  if not (centerX and centerY) then
    return
  end

  window:ClearAllPoints()
  window:SetPoint("CENTER", UIParent, "BOTTOMLEFT", centerX, centerY)
end

--- Get the cursor in a window's own units
local function GetCursorIn(window)
  local cursorX, cursorY = GetCursorPosition()
  local scale = window:GetEffectiveScale()
  return cursorX / scale, cursorY / scale
end

--- Snap a width to widthBase plus whole steps, never past the maximum and at least the minimum
local function SnapWidth(width, options, minimum, maximum)
  if not options.widthStep then
    return width
  end

  local baseWidth, step = options.widthBase or 0, options.widthStep
  local steps = math.floor((width - baseWidth) / step + 0.5)
  if baseWidth + steps * step > maximum then
    steps = math.floor((maximum - baseWidth) / step)
  end

  return math.max(baseWidth + steps * step, minimum)
end

--- Get the size a drag asks for: the corner follows the cursor, kept on the screen and above the smallest size
local function CalculateDraggedSize(window, options, start, smallest)
  local cursorX, cursorY = GetCursorIn(window)
  local toWindowUnits = UIParent:GetEffectiveScale() / window:GetEffectiveScale()
  -- The top-left stays put, so the window can grow to the screen's right and bottom edges
  local left, top = window:GetLeft() or 0, window:GetTop() or 0
  local maxWidth = UIParent:GetRight() * toWindowUnits - left

  local width = math.min(start.width + cursorX - start.cursorX, maxWidth)
  local height = math.min(start.height - (cursorY - start.cursorY), top)
  width = SnapWidth(math.max(width, smallest.width), options, smallest.width, maxWidth)
  return width, math.max(height, smallest.height)
end

--- Size a window by options.apply, which lays it out too, or else just its size
local function ApplyGripSize(window, options, width, height)
  if options.apply then
    options.apply(width, height)
  else
    window:SetSize(width, height)
  end
end

--- Check if a window can be resized right now
local function CanResize(options)
  return not options.canResize or options.canResize()
end

--- Go back to the default size on a right-click
local function AddResetClick(grip, options)
  grip:SetScript(
    "OnClick",
    Core.Guard(options.module, options.context or RESIZE_CONTEXT, function()
      if CanResize(options) and options.reset then
        options.reset()
      end
    end)
  )
end

--[[
  Add a grip that resizes a window. The corner follows the mouse, and a right-click goes back to the default size
  options.minWidth, options.minHeight: the smallest it goes. The largest is what fits on the screen
  options.widthStep, options.widthBase: the width snaps to widthBase plus whole steps, like the bags' columns
  options.apply(width, height): sizes the window and lays it out, or nil for just its size
  options.save(width, height), options.reset(): run when a drag ends, and on a right-click
  options.canResize(): false while it can't be resized, like in combat
  options.module, options.context: for error messages
]]
---@param window Frame
---@param options table
---@return Button grip
function UI.AddResizeGrip(window, options)
  local module = options.module
  local grip = CreateGrip(window, RESIZE_TIP, module)
  local smallest = { width = options.minWidth or 1, height = options.minHeight or 1 }
  local start -- while dragging: { cursorX, cursorY, width, height } at the press
  local lastWidth, lastHeight

  local function Follow()
    if not IsMouseButtonDown("LeftButton") then
      grip:StopDrag()
      return
    end

    local width, height = CalculateDraggedSize(window, options, start, smallest)
    if width == lastWidth and height == lastHeight then
      return
    end

    lastWidth, lastHeight = width, height
    ApplyGripSize(window, options, width, height)
  end

  function grip:StopDrag()
    if not start then
      return
    end

    start = nil
    self.isDragging = false
    self:SetScript("OnUpdate", nil)
    if options.save and lastWidth then
      Core.RunSafely(module, options.context or RESIZE_CONTEXT, options.save, lastWidth, lastHeight)
    end
  end

  grip:SetScript("OnMouseDown", function(self, mouseButton)
    if mouseButton ~= "LeftButton" or not CanResize(options) then
      return
    end

    PinTopLeft(window)
    local cursorX, cursorY = GetCursorIn(window)
    start = { cursorX = cursorX, cursorY = cursorY, width = window:GetWidth(), height = window:GetHeight() }
    lastWidth, lastHeight = nil, nil
    self.isDragging = true
    self:SetScript("OnUpdate", Core.Guard(module, options.context or RESIZE_CONTEXT, Follow))
  end)

  grip:SetScript("OnMouseUp", function(self) self:StopDrag() end)
  grip:SetScript("OnHide", function(self) self:StopDrag() end)
  AddResetClick(grip, options)
  return grip
end

--- Split handle: the strip between two stacked boxes, dragged to share the room between them

--- Get the upper box's height from its share, keeping both minimums. When they can't both fit, it's half
---@param share number|nil the upper box's share of the room, 0 to 1
---@param space number the room the two share, in pixels
---@param minTop number
---@param minBottom number
---@return number height
function UI.CalculateSplitTop(share, space, minTop, minBottom)
  if minTop + minBottom >= space then
    return math.floor(space / 2)
  end

  local wantedHeight = math.floor(space * (tonumber(share) or 0.5) + 0.5)
  return math.max(minTop, math.min(wantedHeight, space - minBottom))
end

--- Color the handle's line and bar, lit while the mouse is on it or drags it
local function PaintHandle(handle, isLit)
  handle.bar:SetColorTexture(Theme.GetColor(isLit and "accent" or "text"))
  handle.line:SetColorTexture(Theme.GetColor(isLit and "accent" or "textDim"))
  handle.line:SetAlpha(isLit and 1 or SPLIT_LINE_ALPHA)
end

--- Add the line across the strip and the bar in its middle
local function AddHandleArt(handle)
  handle.line = handle:CreateTexture(nil, "ARTWORK")
  handle.line:SetHeight(1)
  handle.line:SetPoint("LEFT", handle, "LEFT", 0, 0)
  handle.line:SetPoint("RIGHT", handle, "RIGHT", 0, 0)

  handle.bar = handle:CreateTexture(nil, "OVERLAY")
  handle.bar:SetSize(SPLIT_BAR_WIDTH, SPLIT_BAR_HEIGHT)
  handle.bar:SetPoint("CENTER")

  PaintHandle(handle, false)
  Theme.OnRefresh(function() PaintHandle(handle, false) end)
end

--- Get a box's least height from a number or a function
local function GetMinimum(value)
  if type(value) == "function" then
    return value()
  end

  return value or 0
end

--- Get the least height each box keeps
local function GetSplitMinimums(options)
  return GetMinimum(options.minTop), GetMinimum(options.minBottom)
end

--- Let a left drag on the handle move the line between the boxes
local function AddSplitDrag(handle, options)
  local start -- while dragging: { cursorY, top } at the press

  --- Follow the cursor with the line, keeping each box's minimum
  local function Follow()
    if not IsMouseButtonDown("LeftButton") then
      handle:StopDrag()
      return
    end

    local _, cursorY = GetCursorIn(handle)
    local space = options.space()
    if not space or space <= 0 then
      return
    end

    local minTop, minBottom = GetSplitMinimums(options)
    local top = UI.CalculateSplitTop((start.top + start.cursorY - cursorY) / space, space, minTop, minBottom)
    if top == handle.lastTop then
      return
    end

    handle.lastTop = top
    options.save(top / space)
    options.apply()
  end

  function handle:StopDrag()
    if not start then
      return
    end

    start, self.isDragging = nil, false
    self:SetScript("OnUpdate", nil)
    PaintHandle(self, self:IsMouseOver())
  end

  handle:SetScript("OnMouseDown", function(self, mouseButton)
    if mouseButton ~= "LeftButton" then
      return
    end

    local space = options.space()
    if not space or space <= 0 then
      return
    end

    local minTop, minBottom = GetSplitMinimums(options)
    local _, cursorY = GetCursorIn(self)
    start = { cursorY = cursorY, top = UI.CalculateSplitTop(options.share(), space, minTop, minBottom) }
    self.lastTop, self.isDragging = nil, true
    self:SetScript("OnUpdate", Core.Guard(options.module, options.context or SPLIT_CONTEXT, Follow))
  end)

  handle:SetScript("OnMouseUp", function(self) self:StopDrag() end)
  handle:SetScript("OnHide", function(self) self:StopDrag() end)
end

--[[
  Make the handle between two boxes. A drag moves the line, a right-click evens it. The caller places the boxes
  options.share(), options.space(): the upper box's saved share, nil for even, and the px the two boxes share
  options.minTop, options.minBottom: the least each box keeps, a number or a function
  options.save(share): keeps a new share, or nil for even
  options.apply(): lays the boxes out again
  options.module, options.context: for error messages
]]
---@param parent Frame
---@param options table
---@return Button handle
function UI.CreateSplitHandle(parent, options)
  local module = options.module
  local handle = CreateFrame("Button", nil, parent)
  handle:EnableMouse(true)
  handle:RegisterForClicks("RightButtonUp")

  --- Raise the handle again each time it shows, since a window's levels move when it docks
  local function RaiseHandle()
    handle:SetFrameLevel((parent:GetFrameLevel() or 0) + SPLIT_LEVELS_ABOVE)
  end

  RaiseHandle()
  handle:SetScript("OnShow", RaiseHandle)

  -- A little past the strip, so it's easy to hit
  handle:SetHitRectInsets(0, 0, -SPLIT_REACH, -SPLIT_REACH)
  UI.AddDevInfo(handle, "split handle", module, function()
    local share = options.share and options.share()
    return { { "Upper box's share", share and ("%.2f"):format(share) or "even (nothing saved)" } }
  end, "Split handle")

  AddHandleArt(handle)
  AddSplitDrag(handle, options)
  handle:SetScript(
    "OnClick",
    Core.Guard(module, options.context or SPLIT_CONTEXT, function()
      options.save(nil)
      options.apply()
    end)
  )

  handle:SetScript("OnEnter", function(self) PaintHandle(self, true) end)
  handle:SetScript("OnLeave", function(self)
    if not self.isDragging then
      PaintHandle(self, false)
    end
  end)

  UI.AddTip(handle, { text = RESIZE_TIP, when = IsNotDragging, module = module })
  return handle
end

--[[
  Add a grip that keeps the window's size under name. grip:GetSavedSize() gives that size, or the default
  options takes UI.AddResizeGrip's, but save and reset are the grip's own here
  options.defaultWidth, options.defaultHeight: what a right-click goes back to
  options.sizes(): the table to keep sizes in, or nil for UI.GetSavedSizes
]]
---@param window Frame
---@param name string
---@param options table
---@return Button grip
function UI.AddSavedSizeGrip(window, name, options)
  local apply = options.apply or function(width, height)
    window:SetSize(width, height)
  end

  local function GetSizes() return (options.sizes or UI.GetSavedSizes)() end

  local gripOptions = setmetatable({
    save = function(width, height)
      local sizes = GetSizes()
      if sizes then
        sizes[name] = { width = width, height = height }
      end
    end,
    reset = function()
      local sizes = GetSizes()
      if sizes then
        sizes[name] = nil
      end

      apply(options.defaultWidth, options.defaultHeight)
    end,
  }, { __index = options })

  local grip = UI.AddResizeGrip(window, gripOptions)

  function grip:GetSavedSize()
    local sizes = GetSizes()
    local saved = sizes and sizes[name]
    if type(saved) == "table" and tonumber(saved.width) and tonumber(saved.height) then
      return math.max(saved.width, options.minWidth or 1), math.max(saved.height, options.minHeight or 1)
    end

    return options.defaultWidth, options.defaultHeight
  end

  return grip
end

--- Add a docked panel's grip, which resizes TSM's window. Call grip:Refresh() after docking or a layout change
---@param window Frame the panel
---@param getTarget fun(): Frame|nil
---@param options table { module = M, context = what it does }
---@return Button grip
function UI.ForwardGrip(window, getTarget, options)
  local module = options.module
  local grip = CreateGrip(window, RESIZE_TIP .. " Shift-drag: scale.", module)
  local context = options.context or "resizing TSM's window"
  UI.AddDevInfo(grip, "panel resize grip", module, function()
    local target = getTarget()
    local resized = "none docked"
    if target then
      resized = UI.GetFrameName(target) or "an unnamed window"
    end

    return { { "Resizes TSM's window", resized } }
  end, "Resize grip")

  --- Get the corner button of TSM's window while it shows. TSM hides it when its windows are locked
  local function GetTSMCorner()
    local target = getTarget()
    local corner = target and target.resizeBtn
    if type(corner) == "table" and corner.IsShown and corner:IsShown() and corner.GetScript then
      return corner
    end
  end

  --- Run the corner button's own script for this mouse event, so TSM sizes and saves its window itself
  local function Forward(scriptName, mouseButton)
    local corner = GetTSMCorner()
    local script = corner and corner:GetScript(scriptName)
    if script then
      script(corner, mouseButton)
    end
  end

  for _, scriptName in ipairs({ "OnMouseDown", "OnMouseUp", "OnClick" }) do
    grip:SetScript(
      scriptName,
      Core.Guard(module, context, function(_, mouseButton)
        Forward(scriptName, mouseButton)
      end)
    )
  end

  function grip:Refresh()
    self:SetFrameLevel(window:GetFrameLevel() + GRIP_LEVELS_ABOVE) -- the panel's level moves when it docks
    self:SetShown(GetTSMCorner() ~= nil)
  end

  return grip
end
