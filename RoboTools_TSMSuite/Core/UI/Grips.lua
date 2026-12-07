-- RoboToolsCore, front end: the resize grip and the split handle (UI widgets, part of UI.lua).

local _, ns = ...
local Core = ns.Core
local Theme = Core.Theme
local UI, Tooltip = Core.UI, Core.Tooltip
local SIZE = Theme.SIZE

-- ============================================================================
-- Resize grip: TSM's corner icon in a window's bottom-right corner, the same on every window. Drag it and the
-- corner follows the mouse (the window's top-left stays put); right-click puts the window back to its default
-- size, like TSM's. Two kinds:
--   UI.ResizeGrip(win, opts): resizes win. opts = {
--     module = M, context = what resizing does ("resizing your bags"),
--     minWidth, minHeight (the smallest it goes; the largest is what fits on screen),
--     widthStep, widthBase = width snaps to widthBase + a whole number of widthStep (the bags' item columns),
--     apply = fn(width, height): sizes the window and lays it out again (default: win:SetSize),
--     save = fn(width, height) when a drag ends, reset = fn() on a right-click,
--     canResize = fn() -> false while it can't (combat), tip = the tooltip's first line ("Drag to resize"),
--     fromCenter = true: the window's center stays put and it grows on every side (no window uses it now) }
--   UI.ForwardGrip(win, getTarget, opts): a grip on a panel docked to a TSM window that resizes the TSM window
--     instead, by handing the drag to that window's own corner (so TSM sizes and saves it its usual way).
-- Sizes are saved by the window's own module; UI.SavedSizes() is the table the core's own windows use, and
-- UI.SavedSizeGrip(win, name, opts) is a grip that keeps win's size there under its name.
-- ============================================================================

local GRIP_SIZE = SIZE.icon -- the grip is just its icon, like TSM's
local GRIP_LEVELS_ABOVE = 10 -- frame levels above its window, so the window's content never covers it

-- The table the core's own windows (text windows, group popups) keep their sizes in, by window name; nil
-- until saved settings are loaded. The Suite points this at its setting.
---@return table<string, { width: number, height: number }>|nil
function UI.SavedSizes()
  return nil
end

-- The grip itself: TSM's icon, dim until hovered, a tooltip, on top of win in its bottom-right corner
local function NewGrip(win, tipLines, module)
  local grip = CreateFrame("Button", nil, win)
  grip:SetSize(GRIP_SIZE, GRIP_SIZE)
  grip:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", 0, 0)
  grip:SetFrameLevel(win:GetFrameLevel() + GRIP_LEVELS_ABOVE)
  grip:RegisterForClicks("RightButtonUp")
  UI.AddDevInfo(grip, "resize grip", module, function()
    local width, height = tonumber(win:GetWidth()) or 0, tonumber(win:GetHeight()) or 0
    return {
      { "Resizes", UI.FrameName(win) or "an unnamed window" },
      { "Window size", ("%dx%d"):format(width + 0.5, height + 0.5) },
    }
  end, "Resize grip")
  grip.icon = grip:CreateTexture(nil, "OVERLAY")
  grip.icon:SetPoint("CENTER")
  UI.SetIcon(grip.icon, "resize", "textDim")
  grip:SetScript("OnEnter", function(self)
    self.icon:SetVertexColor(Theme.Color("text"))
    if self.dragging then return end
    Tooltip.Show(self, function(tooltip)
      for index, line in ipairs(tipLines) do
        if index == 1 then tooltip:AddLine(line, Theme.Color("accent")) else Tooltip.AddWrapped(tooltip, line) end
      end
    end, { module = module })
  end)
  grip:SetScript("OnLeave", function(self)
    self.icon:SetVertexColor(Theme.Color("textDim"))
    Tooltip.Hide()
  end)
  return grip
end

-- Pins win by its top-left corner where it is now, so a new size grows it right and down
local function PinTopLeft(win)
  local left, top = win:GetLeft(), win:GetTop()
  if not (left and top) then return end
  win:ClearAllPoints()
  win:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top)
end

-- Pins win by its center where it is now, so a new size grows it evenly on every side (it stays centered)
---@param win Frame
function UI.PinCenter(win)
  local centerX, centerY = win:GetCenter()
  if not (centerX and centerY) then return end
  win:ClearAllPoints()
  win:SetPoint("CENTER", UIParent, "BOTTOMLEFT", centerX, centerY)
end

-- The cursor in win's own units (the units its size and offsets are counted in)
local function CursorIn(win)
  local cursorX, cursorY = GetCursorPosition()
  local scale = win:GetEffectiveScale()
  return cursorX / scale, cursorY / scale
end

-- width snapped to the nearest widthBase + whole steps, never past maximum (one step less then), at least minimum
local function SnapWidth(width, opts, minimum, maximum)
  if not opts.widthStep then return width end
  local base, step = opts.widthBase or 0, opts.widthStep
  local steps = math.floor((width - base) / step + 0.5)
  if base + steps * step > maximum then steps = math.floor((maximum - base) / step) end
  return math.max(base + steps * step, minimum)
end

---@param win Frame
---@param opts table
---@return Button grip
function UI.ResizeGrip(win, opts)
  local module = opts.module
  local grip = NewGrip(win, { opts.tip or "Drag to resize", "Right-click: back to the default size." }, module)
  local minWidth, minHeight = opts.minWidth or 1, opts.minHeight or 1
  local start -- while dragging: { cursorX, cursorY, width, height } at the press
  local lastWidth, lastHeight

  local function Apply(width, height)
    if opts.apply then opts.apply(width, height) else win:SetSize(width, height) end
  end

  -- Every frame of a drag: the corner follows the cursor, kept on screen and above the minimum size
  local function Follow()
    if not IsMouseButtonDown("LeftButton") then
      grip:StopDrag()
      return
    end
    local cursorX, cursorY = CursorIn(win)
    local toWin = UIParent:GetEffectiveScale() / win:GetEffectiveScale()
    local screenRight = UIParent:GetRight() * toWin
    local width, height, maxWidth
    if opts.fromCenter then
      -- (the center stays put and both sides move, so the cursor's move counts twice; it stops at the nearer edge)
      local centerX, centerY = win:GetCenter()
      maxWidth = 2 * math.min(centerX, screenRight - centerX)
      width = math.min(start.width + 2 * (cursorX - start.cursorX), maxWidth)
      height = math.min(start.height - 2 * (cursorY - start.cursorY),
        2 * math.min(centerY, UIParent:GetTop() * toWin - centerY))
    else
      local left, top = win:GetLeft() or 0, win:GetTop() or 0
      maxWidth = screenRight - left -- (the window's top-left stays put: it can grow to the screen's edges)
      width = math.min(start.width + cursorX - start.cursorX, maxWidth)
      height = math.min(start.height - (cursorY - start.cursorY), top)
    end
    width = SnapWidth(math.max(width, minWidth), opts, minWidth, maxWidth)
    height = math.max(height, minHeight)
    if width == lastWidth and height == lastHeight then return end
    lastWidth, lastHeight = width, height
    Apply(width, height)
  end

  function grip:StopDrag()
    if not start then return end
    start = nil
    self.dragging = false
    self:SetScript("OnUpdate", nil)
    if opts.save and lastWidth then
      Core.SafeCall(module, opts.context or "resizing a window", opts.save, lastWidth, lastHeight)
    end
  end

  grip:SetScript("OnMouseDown", function(self, button)
    if button ~= "LeftButton" then return end
    if opts.canResize and not opts.canResize() then return end
    Tooltip.Hide()
    if opts.fromCenter then UI.PinCenter(win) else PinTopLeft(win) end
    local cursorX, cursorY = CursorIn(win)
    start = { cursorX = cursorX, cursorY = cursorY, width = win:GetWidth(), height = win:GetHeight() }
    lastWidth, lastHeight = nil, nil
    self.dragging = true
    self:SetScript("OnUpdate", Core.Guard(module, opts.context or "resizing a window", Follow))
  end)
  grip:SetScript("OnMouseUp", function(self) self:StopDrag() end)
  grip:SetScript("OnHide", function(self) self:StopDrag() end)
  grip:SetScript("OnClick", Core.Guard(module, opts.context or "resizing a window", function()
    if opts.canResize and not opts.canResize() then return end
    if opts.reset then opts.reset() end
  end))
  return grip
end

-- ============================================================================
-- Split handle: the thin strip between two boxes stacked one above the other. Dragging it up or down moves the
-- line between them; right-click puts it back in the middle. The caller keeps the share and places the boxes
-- (UI.SplitTop says how tall the upper one is); the handle only reads and writes the share.
-- ============================================================================

local SPLIT_MIN_ROWS = 2 -- the least a split box keeps beyond its header, in rows (callers' minimums say it in px)
local SPLIT_BAR_WIDTH, SPLIT_BAR_HEIGHT = 36, 3 -- the small bar in the middle of the strip, so it reads as a handle
local SPLIT_LINE_ALPHA = 0.35 -- the thin line across the whole strip, so the strip is easy to see
local SPLIT_REACH = 2 -- how far the strip answers the mouse past its top and bottom (px; no more: headers start 2 down)
local SPLIT_LEVELS_ABOVE = 10 -- frame levels above its parent, so the boxes' own frames never sit over it
UI.SPLIT_MIN_ROWS = SPLIT_MIN_ROWS

-- The height of the upper of two boxes that share `space` pixels: `share` of it (nil = half), never leaving
-- the upper one under minTop or the lower one under minBottom (when both can't fit, half and half)
---@param share number|nil the upper box's share of the room, 0 to 1
---@param space number the room the two share, in pixels
---@param minTop number
---@param minBottom number
---@return number height
function UI.SplitTop(share, space, minTop, minBottom)
  if minTop + minBottom >= space then return math.floor(space / 2) end
  local wanted = math.floor(space * (tonumber(share) or 0.5) + 0.5)
  return math.max(minTop, math.min(wanted, space - minBottom))
end

-- opts = { share = fn() -> the upper box's saved share (nil = even), space = fn() -> the room the two share (px),
--   minTop, minBottom = fn() or number: the least each keeps, save = fn(share) (nil = back to even),
--   apply = fn() lays the boxes out again, module = M, context = what dragging does, in plain words }
---@param parent Frame
---@param opts table
---@return Button handle
function UI.SplitHandle(parent, opts)
  local module = opts.module
  local handle = CreateFrame("Button", nil, parent)
  handle:EnableMouse(true)
  handle:RegisterForClicks("RightButtonUp")
  -- (above the boxes' own frames, and again each time it shows: a window that docks moves its levels)
  local function RaiseHandle() handle:SetFrameLevel((parent:GetFrameLevel() or 0) + SPLIT_LEVELS_ABOVE) end
  RaiseHandle()
  handle:SetScript("OnShow", RaiseHandle)
  -- (a little past the strip, top and bottom, so it's easy to hit)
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
  local function Min(value) return type(value) == "function" and value() or value or 0 end
  local function Limits() return Min(opts.minTop), Min(opts.minBottom) end
  local start -- while dragging: { cursorY, top } at the press

  -- Every frame of a drag: the line follows the cursor, with each box above its least
  local function Follow()
    if not IsMouseButtonDown("LeftButton") then
      handle:StopDrag()
      return
    end
    local _, cursorY = CursorIn(handle)
    local space = opts.space()
    if not space or space <= 0 then return end
    local minTop, minBottom = Limits()
    local top = UI.SplitTop((start.top + start.cursorY - cursorY) / space, space, minTop, minBottom)
    if top == handle.lastTop then return end
    handle.lastTop = top
    opts.save(top / space)
    opts.apply()
  end

  function handle:StopDrag()
    if not start then return end
    start, self.dragging = nil, false
    self:SetScript("OnUpdate", nil)
    Paint(self:IsMouseOver())
  end

  handle:SetScript("OnMouseDown", function(self, button)
    if button ~= "LeftButton" then return end
    local space = opts.space()
    if not space or space <= 0 then return end
    Tooltip.Hide()
    local minTop, minBottom = Limits()
    local _, cursorY = CursorIn(self)
    start = { cursorY = cursorY, top = UI.SplitTop(opts.share(), space, minTop, minBottom) }
    self.lastTop, self.dragging = nil, true
    self:SetScript("OnUpdate", Core.Guard(module, opts.context or "resizing two boxes", Follow))
  end)
  handle:SetScript("OnMouseUp", function(self) self:StopDrag() end)
  handle:SetScript("OnHide", function(self) self:StopDrag() end)
  handle:SetScript("OnClick", Core.Guard(module, opts.context or "resizing two boxes", function()
    opts.save(nil)
    opts.apply()
  end))
  handle:SetScript("OnEnter", function(self)
    Paint(true)
    Tooltip.Show(self, function(tooltip)
      tooltip:AddLine("Drag to resize", Theme.Color("accent"))
      Tooltip.AddWrapped(tooltip, "Right-click: back to half and half.")
    end, { module = module })
  end)
  handle:SetScript("OnLeave", function(self)
    if not self.dragging then Paint(false) end
    Tooltip.Hide()
  end)
  return handle
end

-- A grip whose size is kept under name, in opts.sizes() (a module's own table) or else UI.SavedSizes(); opts
-- as UI.ResizeGrip's, plus defaultWidth / defaultHeight (what a right-click goes back to).
-- grip:SavedSize() = the kept width, height (or the defaults).
---@param win Frame
---@param name string
---@param opts table
---@return Button grip
function UI.SavedSizeGrip(win, name, opts)
  local apply = opts.apply or function(width, height) win:SetSize(width, height) end
  local function Sizes() return (opts.sizes or UI.SavedSizes)() end
  local gripOpts = setmetatable({
    save = function(width, height)
      local sizes = Sizes()
      if sizes then sizes[name] = { width = width, height = height } end
    end,
    reset = function()
      local sizes = Sizes()
      if sizes then sizes[name] = nil end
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

-- getTarget() = the TSM window the panel is docked to (or nil). The grip shows only while that window's own
-- corner does (TSM hides it when its windows are locked); call grip:Refresh() after docking or a layout change.
---@param win Frame the panel
---@param getTarget fun(): Frame|nil
---@param opts table { module = M, context = what it does }
---@return Button grip
function UI.ForwardGrip(win, getTarget, opts)
  local module = opts.module
  local grip = NewGrip(win, { "Drag to resize TSM's window",
    "This panel follows its height. Shift-drag: scale it. Right-click: TSM's default size and spot." }, module)
  local context = opts.context or "resizing TSM's window"
  UI.AddDevInfo(grip, "panel resize grip", module, function()
    local target = getTarget()
    return { { "Resizes TSM's window", target and (UI.FrameName(target) or "an unnamed window") or "none docked" } }
  end, "Resize grip")
  -- The TSM window's own corner button, while it shows
  local function TSMCorner()
    local target = getTarget()
    local corner = target and target.resizeBtn
    if type(corner) == "table" and corner.IsShown and corner:IsShown() and corner.GetScript then return corner end
  end
  -- Runs the TSM corner's own script for this mouse event, as if it had been pressed itself
  local function Forward(scriptName, button)
    local corner = TSMCorner()
    local script = corner and corner:GetScript(scriptName)
    if script then script(corner, button) end
  end
  grip:SetScript("OnMouseDown", Core.Guard(module, context, function(_, button)
    Tooltip.Hide()
    Forward("OnMouseDown", button)
  end))
  grip:SetScript("OnMouseUp", Core.Guard(module, context, function(_, button) Forward("OnMouseUp", button) end))
  grip:SetScript("OnClick", Core.Guard(module, context, function(_, button) Forward("OnClick", button) end))
  function grip:Refresh()
    self:SetFrameLevel(win:GetFrameLevel() + GRIP_LEVELS_ABOVE) -- (the panel's level moves when it docks)
    self:SetShown(TSMCorner() ~= nil)
  end
  return grip
end

