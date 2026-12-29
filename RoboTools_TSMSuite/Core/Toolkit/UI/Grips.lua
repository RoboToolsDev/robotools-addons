-- The resize grip and the split handle

local _, ns = ...
local Core = ns.Core
local Theme = Core.Theme
local UI = Core.UI
local SIZE = Theme.SIZE

--- Resize grips: TSM's corner icon in a window's bottom-right corner

local GRIP_SIZE = SIZE.icon -- just its icon, like TSM's
local GRIP_LEVELS_ABOVE = 10 -- frame levels, so the window's content never covers it
local RESIZE_TIP = Core.Config.RESIZE_TIP -- every grip's and split handle's tip

--- Check that a handle isn't being dragged: the mouse can leave it and come back mid-drag
local function NotDragging(handle)
  return not handle.dragging
end

--- Get the saved sizes of the core's own windows by name, nil until they're loaded. The Suite puts its own in place
---@return table<string, { width: number, height: number }>|nil
function UI.SavedSizes()
  return nil
end

--- Make the grip itself, in the window's bottom-right corner
local function CreateGrip(win, text, module)
  local grip = CreateFrame("Button", nil, win)
  grip:SetSize(GRIP_SIZE, GRIP_SIZE)
  grip:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", 0, 0)
  grip:SetFrameLevel(win:GetFrameLevel() + GRIP_LEVELS_ABOVE)
  grip:RegisterForClicks("RightButtonUp")

  UI.AddDevInfo(grip, "resize grip", module, function()
    local width, height = tonumber(win:GetWidth()) or 0, tonumber(win:GetHeight()) or 0
    return {
      { "Resizes", UI.FrameName(win) or "an unnamed window" },
      { "Window size", UI.SizeText(width, height) },
    }
  end, "Resize grip")

  grip.icon = grip:CreateTexture(nil, "OVERLAY")
  grip.icon:SetPoint("CENTER")
  UI.SetIcon(grip.icon, "resize", "textDim")
  grip:SetScript("OnEnter", function(self)
    self.icon:SetVertexColor(Theme.Color("text"))
  end)

  grip:SetScript("OnLeave", function(self)
    self.icon:SetVertexColor(Theme.Color("textDim"))
  end)

  UI.AddTip(grip, { text = text, when = NotDragging, module = module })
  return grip
end

--- Pin a window by its top-left corner, so a new size grows it right and down
local function PinTopLeft(win)
  local left, top = win:GetLeft(), win:GetTop()
  if not (left and top) then
    return
  end

  win:ClearAllPoints()
  win:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top)
end

--- Pin a window by its center, so a new size grows it on every side. A drag of its grip pins the corner again
---@param win Frame
function UI.PinCenter(win)
  local centerX, centerY = win:GetCenter()
  if not (centerX and centerY) then
    return
  end

  win:ClearAllPoints()
  win:SetPoint("CENTER", UIParent, "BOTTOMLEFT", centerX, centerY)
end

--- Get the cursor in a window's own units
local function CursorIn(win)
  local cursorX, cursorY = GetCursorPosition()
  local scale = win:GetEffectiveScale()
  return cursorX / scale, cursorY / scale
end

--- Snap a width to widthBase plus whole steps, never past the maximum and at least the minimum
local function SnapWidth(width, opts, minimum, maximum)
  if not opts.widthStep then
    return width
  end

  local base, step = opts.widthBase or 0, opts.widthStep
  local steps = math.floor((width - base) / step + 0.5)
  if base + steps * step > maximum then
    steps = math.floor((maximum - base) / step)
  end

  return math.max(base + steps * step, minimum)
end

--[[
  Add a grip that resizes a window. The corner follows the mouse, and a right-click goes back to the default size
  opts.minWidth, opts.minHeight: the smallest it goes. The largest is what fits on the screen
  opts.widthStep, opts.widthBase: the width snaps to widthBase plus whole steps, like the bags' columns
  opts.apply(width, height): sizes the window and lays it out, or nil for just its size
  opts.save(width, height), opts.reset(): run when a drag ends, and on a right-click
  opts.canResize(): false while it can't be resized, like in combat
  opts.module, opts.context: for error messages
]]
---@param win Frame
---@param opts table
---@return Button grip
function UI.ResizeGrip(win, opts)
  local module = opts.module
  local grip = CreateGrip(win, RESIZE_TIP, module)
  local minWidth, minHeight = opts.minWidth or 1, opts.minHeight or 1
  local start -- while dragging: { cursorX, cursorY, width, height } at the press
  local lastWidth, lastHeight

  local function Apply(width, height)
    if opts.apply then
      opts.apply(width, height)
    else
      win:SetSize(width, height)
    end
  end

  --- Follow the cursor with the corner, kept on the screen and above the smallest size
  local function Follow()
    if not IsMouseButtonDown("LeftButton") then
      grip:StopDrag()
      return
    end

    local cursorX, cursorY = CursorIn(win)
    local toWin = UIParent:GetEffectiveScale() / win:GetEffectiveScale()
    -- The top-left stays put, so the window can grow to the screen's right and bottom edges
    local left, top = win:GetLeft() or 0, win:GetTop() or 0
    local maxWidth = UIParent:GetRight() * toWin - left
    local width = math.min(start.width + cursorX - start.cursorX, maxWidth)
    local height = math.min(start.height - (cursorY - start.cursorY), top)
    width = SnapWidth(math.max(width, minWidth), opts, minWidth, maxWidth)
    height = math.max(height, minHeight)
    if width == lastWidth and height == lastHeight then
      return
    end

    lastWidth, lastHeight = width, height
    Apply(width, height)
  end

  function grip:StopDrag()
    if not start then
      return
    end

    start = nil
    self.dragging = false
    self:SetScript("OnUpdate", nil)
    if opts.save and lastWidth then
      Core.SafeCall(module, opts.context or "resizing a window", opts.save, lastWidth, lastHeight)
    end
  end

  grip:SetScript("OnMouseDown", function(self, button)
    if button ~= "LeftButton" then
      return
    end

    if opts.canResize and not opts.canResize() then
      return
    end

    PinTopLeft(win)
    local cursorX, cursorY = CursorIn(win)
    start = { cursorX = cursorX, cursorY = cursorY, width = win:GetWidth(), height = win:GetHeight() }
    lastWidth, lastHeight = nil, nil
    self.dragging = true
    self:SetScript("OnUpdate", Core.Guard(module, opts.context or "resizing a window", Follow))
  end)

  grip:SetScript("OnMouseUp", function(self) self:StopDrag() end)
  grip:SetScript("OnHide", function(self) self:StopDrag() end)
  grip:SetScript(
    "OnClick",
    Core.Guard(module, opts.context or "resizing a window", function()
      if opts.canResize and not opts.canResize() then
        return
      end

      if opts.reset then
        opts.reset()
      end
    end)
  )
  return grip
end

--- Split handle: the strip between two stacked boxes, dragged to share the room between them

local SPLIT_MIN_ROWS = 2 -- the least a box keeps beyond its header, which its caller turns into px
local SPLIT_BAR_WIDTH, SPLIT_BAR_HEIGHT = 36, 3 -- the small bar in the middle of the strip, so it reads as a handle
local SPLIT_LINE_ALPHA = 0.35 -- the line across the whole strip
local SPLIT_REACH = 2 -- px past its top and bottom that still take the mouse. No more, since headers start 2 down
local SPLIT_LEVELS_ABOVE = 10 -- frame levels, so the boxes' own frames never sit over it
UI.SPLIT_MIN_ROWS = SPLIT_MIN_ROWS

--- Get the upper box's height from its share, keeping both minimums. When they can't both fit, it's half
---@param share number|nil the upper box's share of the room, 0 to 1
---@param space number the room the two share, in pixels
---@param minTop number
---@param minBottom number
---@return number height
function UI.SplitTop(share, space, minTop, minBottom)
  if minTop + minBottom >= space then
    return math.floor(space / 2)
  end
  local wanted = math.floor(space * (tonumber(share) or 0.5) + 0.5)
  return math.max(minTop, math.min(wanted, space - minBottom))
end

--[[
  Make the handle between two boxes. A drag moves the line, a right-click evens it. The caller places the boxes
  opts.share(), opts.space(): the upper box's saved share, nil for even, and the px the two boxes share
  opts.minTop, opts.minBottom: the least each box keeps, a number or a function
  opts.save(share): keeps a new share, or nil for even
  opts.apply(): lays the boxes out again
  opts.module, opts.context: for error messages
]]
---@param parent Frame
---@param opts table
---@return Button handle
function UI.SplitHandle(parent, opts)
  local module = opts.module
  local handle = CreateFrame("Button", nil, parent)
  handle:EnableMouse(true)
  handle:RegisterForClicks("RightButtonUp")
  --- Raised again each time it shows, since a window's levels move when it docks
  local function RaiseHandle()
    handle:SetFrameLevel((parent:GetFrameLevel() or 0) + SPLIT_LEVELS_ABOVE)
  end

  RaiseHandle()
  handle:SetScript("OnShow", RaiseHandle)
  -- A little past the strip, so it's easy to hit
  handle:SetHitRectInsets(0, 0, -SPLIT_REACH, -SPLIT_REACH)
  UI.AddDevInfo(handle, "split handle", module, function()
    local share = opts.share and opts.share()
    return { { "Upper box's share", share and ("%.2f"):format(share) or "even (nothing saved)" } }
  end, "Split handle")

  handle.line = handle:CreateTexture(nil, "ARTWORK")
  handle.line:SetHeight(1)
  handle.line:SetPoint("LEFT", handle, "LEFT", 0, 0)
  handle.line:SetPoint("RIGHT", handle, "RIGHT", 0, 0)

  handle.bar = handle:CreateTexture(nil, "OVERLAY")
  handle.bar:SetSize(SPLIT_BAR_WIDTH, SPLIT_BAR_HEIGHT)
  handle.bar:SetPoint("CENTER")

  local function Paint(isLit)
    handle.bar:SetColorTexture(Theme.Color(isLit and "accent" or "text"))
    handle.line:SetColorTexture(Theme.Color(isLit and "accent" or "textDim"))
    handle.line:SetAlpha(isLit and 1 or SPLIT_LINE_ALPHA)
  end

  Paint(false)
  Theme.OnRefresh(function() Paint(false) end)
  local function Min(value)
    return type(value) == "function" and value() or value or 0
  end

  local function Limits() return Min(opts.minTop), Min(opts.minBottom) end
  local start -- while dragging: { cursorY, top } at the press

  --- Follow the cursor with the line, keeping each box's minimum
  local function Follow()
    if not IsMouseButtonDown("LeftButton") then
      handle:StopDrag()
      return
    end

    local _, cursorY = CursorIn(handle)
    local space = opts.space()
    if not space or space <= 0 then
      return
    end

    local minTop, minBottom = Limits()
    local top = UI.SplitTop((start.top + start.cursorY - cursorY) / space, space, minTop, minBottom)
    if top == handle.lastTop then
      return
    end

    handle.lastTop = top
    opts.save(top / space)
    opts.apply()
  end

  function handle:StopDrag()
    if not start then
      return
    end

    start, self.dragging = nil, false
    self:SetScript("OnUpdate", nil)
    Paint(self:IsMouseOver())
  end

  handle:SetScript("OnMouseDown", function(self, button)
    if button ~= "LeftButton" then
      return
    end

    local space = opts.space()
    if not space or space <= 0 then
      return
    end

    local minTop, minBottom = Limits()
    local _, cursorY = CursorIn(self)
    start = { cursorY = cursorY, top = UI.SplitTop(opts.share(), space, minTop, minBottom) }
    self.lastTop, self.dragging = nil, true
    self:SetScript("OnUpdate", Core.Guard(module, opts.context or "resizing two boxes", Follow))
  end)

  handle:SetScript("OnMouseUp", function(self) self:StopDrag() end)
  handle:SetScript("OnHide", function(self) self:StopDrag() end)

  handle:SetScript(
    "OnClick",
    Core.Guard(module, opts.context or "resizing two boxes", function()
      opts.save(nil)
      opts.apply()
    end)
  )

  handle:SetScript("OnEnter", function() Paint(true) end)
  handle:SetScript("OnLeave", function(self)
    if not self.dragging then
      Paint(false)
    end
  end)

  UI.AddTip(handle, { text = RESIZE_TIP, when = NotDragging, module = module })
  return handle
end

--[[
  Add a grip that keeps the window's size under name. grip:SavedSize() gives that size, or the default
  opts takes UI.ResizeGrip's, but save and reset are the grip's own here
  opts.defaultWidth, opts.defaultHeight: what a right-click goes back to
  opts.sizes(): the table to keep sizes in, or nil for UI.SavedSizes
]]
---@param win Frame
---@param name string
---@param opts table
---@return Button grip
function UI.SavedSizeGrip(win, name, opts)
  local apply = opts.apply or function(width, height)
    win:SetSize(width, height)
  end

  local function Sizes() return (opts.sizes or UI.SavedSizes)() end

  local gripOpts = setmetatable({
    save = function(width, height)
      local sizes = Sizes()
      if sizes then
        sizes[name] = { width = width, height = height }
      end
    end,
    reset = function()
      local sizes = Sizes()
      if sizes then
        sizes[name] = nil
      end
      apply(opts.defaultWidth, opts.defaultHeight)
    end,
  }, { __index = opts })

  local grip = UI.ResizeGrip(win, gripOpts)
  function grip:SavedSize()
    local sizes = Sizes()
    local saved = sizes and sizes[name]
    if type(saved) == "table" and tonumber(saved.width) and tonumber(saved.height) then
      return math.max(saved.width, opts.minWidth or 1), math.max(saved.height, opts.minHeight or 1)
    end

    return opts.defaultWidth, opts.defaultHeight
  end

  return grip
end

--- Add a docked panel's grip, which resizes TSM's window. Call grip:Refresh() after docking or a layout change
---@param win Frame the panel
---@param getTarget fun(): Frame|nil
---@param opts table { module = M, context = what it does }
---@return Button grip
function UI.ForwardGrip(win, getTarget, opts)
  local module = opts.module
  local grip = CreateGrip(win, RESIZE_TIP .. " Shift-drag: scale.", module)
  local context = opts.context or "resizing TSM's window"
  UI.AddDevInfo(grip, "panel resize grip", module, function()
    local target = getTarget()
    return { { "Resizes TSM's window", target and (UI.FrameName(target) or "an unnamed window") or "none docked" } }
  end, "Resize grip")

  --- Get the corner button of TSM's window while it shows. TSM hides it when its windows are locked
  local function TSMCorner()
    local target = getTarget()
    local corner = target and target.resizeBtn
    if type(corner) == "table" and corner.IsShown and corner:IsShown() and corner.GetScript then
      return corner
    end
  end

  --- Run the corner button's own script for this mouse event, so TSM sizes and saves its window itself
  local function Forward(scriptName, button)
    local corner = TSMCorner()
    local script = corner and corner:GetScript(scriptName)
    if script then
      script(corner, button)
    end
  end

  grip:SetScript(
    "OnMouseDown",
    Core.Guard(module, context, function(_, button)
      Forward("OnMouseDown", button)
    end)
  )

  grip:SetScript(
    "OnMouseUp",
    Core.Guard(module, context, function(_, button)
      Forward("OnMouseUp", button)
    end)
  )

  grip:SetScript(
    "OnClick",
    Core.Guard(module, context, function(_, button)
      Forward("OnClick", button)
    end)
  )

  function grip:Refresh()
    self:SetFrameLevel(win:GetFrameLevel() + GRIP_LEVELS_ABOVE) -- the panel's level moves when it docks
    self:SetShown(TSMCorner() ~= nil)
  end

  return grip
end
