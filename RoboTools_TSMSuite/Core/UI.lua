-- RoboToolsCore, front end: cursor tooltip and UI widgets (boxes, buttons, search box, lists, side panel,
-- text window, popups). Every module builds its windows from these, with colors, fonts and sizes from
-- Theme.lua, so they all look and act the same. Clicks, tooltips and window updates in these widgets run
-- through Core.SafeCall (Errors.lua), so errors land in the log.

-- Naming: a field we add to a frame that isn't ours alone (a Blizzard template's, or one a test looks at)
-- starts with "rt" (frame.rtRound), so it can't collide with the game's own fields.

local _, ns = ...
local Core = ns.Core
local TSM, Theme = Core.TSM, Core.Theme

-- ============================================================================
-- Tooltip at the cursor. Show() remembers the owner and redraws while it still owns
-- GameTooltip: on Shift/Ctrl/Alt changes (modifier = true) and when item info arrives
-- (items = true). The events are only registered while such a tooltip is up.
-- ============================================================================

local Tooltip = {}
Core.Tooltip = Tooltip
local shownOwner, shownBuild, shownOptions -- the tooltip that's up: its frame, what draws it, Show's opts

local function DrawTooltip()
  local module, context, place = shownOptions.module, shownOptions.context or "showing a tooltip", shownOptions.place
  GameTooltip:SetOwner(shownOwner, place and "ANCHOR_NONE" or "ANCHOR_CURSOR")
  if place then Core.SafeCall(module, context, place, GameTooltip, shownOwner) end
  Core.SafeCall(module, context, shownBuild, GameTooltip)
  GameTooltip:Show()
end

local function StopTooltipEvents()
  Core.UnregisterEvent(Tooltip, "MODIFIER_STATE_CHANGED")
  Core.UnregisterEvent(Tooltip, "GET_ITEM_INFO_RECEIVED")
end

local function OnTooltipEvent()
  if not shownOwner then return end
  if not GameTooltip:IsOwned(shownOwner) then
    shownOwner, shownBuild = nil, nil
    StopTooltipEvents()
    return
  end
  DrawTooltip()
end

-- build(tooltip) adds the lines; opts = { modifier = true, items = true, module = M (for error messages),
-- context = "previewing a craft's message" (default "showing a tooltip"),
-- place = fn(tooltip, owner) that anchors the tooltip itself (default: at the cursor) }
---@param owner Frame
---@param build fun(tooltip: GameTooltip)
---@param opts table|nil
function Tooltip.Show(owner, build, opts)
  shownOwner, shownBuild, shownOptions = owner, build, opts or {}
  StopTooltipEvents()
  DrawTooltip()
  if shownOptions.modifier then Core.RegisterEvent(Tooltip, "MODIFIER_STATE_CHANGED", OnTooltipEvent) end
  if shownOptions.items then Core.RegisterEvent(Tooltip, "GET_ITEM_INFO_RECEIVED", OnTooltipEvent) end
end

-- Redraw now (after a click changed what it says), if owner's tooltip is still up
---@param owner Frame
function Tooltip.Refresh(owner)
  if shownOwner == owner and GameTooltip:IsOwned(owner) then DrawTooltip() end
end

-- Hides the tooltip, whoever's it is
function Tooltip.Hide()
  shownOwner, shownBuild = nil, nil
  StopTooltipEvents()
  GameTooltip_Hide()
end

-- A tooltip line that wraps when it's long, in a theme color (default the text color). A short line that
-- never wraps can go straight to tooltip:AddLine(text, Theme.Color(role)).
---@param tooltip GameTooltip
---@param text string
---@param role RoboTools.ColorRole|"positive"|"negative"|nil
function Tooltip.AddWrapped(tooltip, text, role)
  local r, g, b = Theme.RGB(role or "text")
  tooltip:AddLine(text, r, g, b, true)
end

-- ============================================================================
-- UI widgets
-- ============================================================================

local UI = {}
Core.UI = UI
UI.BACKDROP_TEMPLATE = BackdropTemplateMixin and "BackdropTemplate" or nil
local SIZE = Theme.SIZE

-- The width a list gets inside a window `width` wide: padding on the left, the scrollbar's gutter on the right
---@param width number
---@return number
function UI.ListWidth(width)
  return width - SIZE.pad - SIZE.gutter
end

-- ============================================================================
-- Esc. UI.CloseOnEscape(name): Esc closes that named window (the game's own list of such windows), along with
-- every other open one, the game's normal way: one Esc closes them all, and only an Esc with nothing to close
-- opens the game menu.
-- ============================================================================

---@param name string the window's global name
function UI.CloseOnEscape(name)
  if not UISpecialFrames then return end
  for _, listed in ipairs(UISpecialFrames) do
    if listed == name then return end
  end
  table.insert(UISpecialFrames, name)
end

-- A click anywhere else hides frame: while it shows, a mouse press that isn't over it hides it. Nor over
-- `opener`, the button that opens it (that one closes it itself); opener may be a function that gives it.
-- (The click that opened it was already down, so only the next one elsewhere counts.)
---@param frame Frame a menu or popup
---@param opener Frame|(fun(): Frame|nil)|nil
---@param context string what it does, for error messages ("closing a dropdown")
function UI.HideOnClickAway(frame, opener, context)
  frame:SetScript("OnShow", function()
    Core.RegisterEvent(frame, "GLOBAL_MOUSE_DOWN", function()
      local openedBy = opener
      if type(opener) == "function" then openedBy = opener() end
      if frame:IsMouseOver() or (openedBy and openedBy:IsMouseOver()) then return end
      frame:Hide()
    end, context)
  end)
  frame:SetScript("OnHide", function() Core.UnregisterEvent(frame, "GLOBAL_MOUSE_DOWN") end)
end

-- A hover tooltip on a frame: title in the theme's gold, text under it in its text color (wrapped). text may
-- be a function, read each time it shows. module = M and context name it in error messages. place (optional) =
-- fn(tooltip, frame) that anchors it, where the cursor's spot would be in the way (see Tooltip.Show).
---@param frame Frame
---@param title string|nil
---@param text string|(fun(): string)|nil
---@param module RoboTools.Module|nil
---@param context string|nil
---@param place fun(tooltip: GameTooltip, owner: Frame)|nil
function UI.AddTip(frame, title, text, module, context, place)
  if not (frame and frame.HookScript) then return end
  if frame.EnableMouse and frame:GetObjectType() == "Frame" then frame:EnableMouse(true) end
  frame:HookScript("OnEnter", function(self)
    Tooltip.Show(self, function(tooltip)
      if title then tooltip:AddLine(title, Theme.Color("accent")) end
      local body = type(text) == "function" and text() or text
      if body and body ~= "" then Tooltip.AddWrapped(tooltip, body) end
    end, { module = module, context = context, place = place })
  end)
  frame:HookScript("OnLeave", function() Tooltip.Hide() end)
end

-- Background opacity for every side panel. The Suite points this at its setting.
---@return number alpha 0 to 1
function UI.Opacity()
  return Core.Config.PANEL_OPACITY
end

-- A filled rounded rectangle on a frame's BACKGROUND layer, `inset` from the frame's edges, like TSM's rounded
-- boxes. WoW has no rounded-rect texture, so it's 4 quarter-circle corners and 3 bands that never overlap (a
-- see-through color stays even). roundRect:SetRadius(radius), :SetColor(r, g, b, a), :SetShown(shown).
local CIRCLE = "Interface\\CharacterFrame\\TempPortraitAlphaMask" -- a white circle, part of the game
-- Each corner: the frame point it sits on, the quarter of the circle texture it shows (left / right / top /
-- bottom, 0 to 1), and which way x and y run from that point into the frame (1 or -1)
local CORNERS = {
  { point = "TOPLEFT", left = 0, right = 0.5, top = 0, bottom = 0.5, intoX = 1, intoY = -1 },
  { point = "TOPRIGHT", left = 0.5, right = 1, top = 0, bottom = 0.5, intoX = -1, intoY = -1 },
  { point = "BOTTOMLEFT", left = 0, right = 0.5, top = 0.5, bottom = 1, intoX = 1, intoY = 1 },
  { point = "BOTTOMRIGHT", left = 0.5, right = 1, top = 0.5, bottom = 1, intoX = -1, intoY = 1 },
}
local OUTER_SUBLEVEL, INNER_SUBLEVEL = -8, -7 -- draw order on the BACKGROUND layer: the outline under the fill

local RoundRect = {}
RoundRect.__index = RoundRect

local function NewRoundRect(frame, sublevel, inset)
  local roundRect = setmetatable({ frame = frame, inset = inset, corners = {}, bands = {} }, RoundRect)
  for index, corner in ipairs(CORNERS) do
    local texture = frame:CreateTexture(nil, "BACKGROUND", nil, sublevel)
    texture:SetTexture(CIRCLE)
    texture:SetTexCoord(corner.left, corner.right, corner.top, corner.bottom)
    texture:SetPoint(corner.point, frame, corner.point, corner.intoX * inset, corner.intoY * inset)
    roundRect.corners[index] = texture
  end
  -- bands: 1 = between the top corners, 2 = between the bottom corners, 3 = the full-width middle
  for index = 1, 3 do roundRect.bands[index] = frame:CreateTexture(nil, "BACKGROUND", nil, sublevel) end
  return roundRect
end

---@param radius number
function RoundRect:SetRadius(radius)
  if self.radius == radius then return end
  self.radius = radius
  local frame, inset = self.frame, self.inset
  for _, corner in ipairs(self.corners) do corner:SetSize(radius, radius) end
  local top, bottom, middle = self.bands[1], self.bands[2], self.bands[3]
  top:ClearAllPoints()
  top:SetPoint("TOPLEFT", frame, "TOPLEFT", inset + radius, -inset)
  top:SetPoint("BOTTOMRIGHT", frame, "TOPRIGHT", -inset - radius, -inset - radius)
  bottom:ClearAllPoints()
  bottom:SetPoint("TOPLEFT", frame, "BOTTOMLEFT", inset + radius, inset + radius)
  bottom:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -inset - radius, inset)
  middle:ClearAllPoints()
  middle:SetPoint("TOPLEFT", frame, "TOPLEFT", inset, -inset - radius)
  middle:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -inset, inset + radius)
end

-- self.square = { TOPRIGHT = true, ... }: those corners are drawn square (where two boxes join)
---@param r number
---@param g number
---@param b number
---@param a number|nil
function RoundRect:SetColor(r, g, b, a)
  for index, texture in ipairs(self.corners) do
    local corner = CORNERS[index]
    if self.square and self.square[corner.point] then
      texture:SetVertexColor(1, 1, 1, 1)
      texture:SetColorTexture(r, g, b, a)
    else
      texture:SetTexture(CIRCLE)
      texture:SetTexCoord(corner.left, corner.right, corner.top, corner.bottom)
      texture:SetVertexColor(r, g, b, a)
    end
  end
  for _, band in ipairs(self.bands) do band:SetColorTexture(r, g, b, a) end
end

---@param shown boolean
function RoundRect:SetShown(shown)
  for _, corner in ipairs(self.corners) do corner:SetShown(shown) end
  for _, band in ipairs(self.bands) do band:SetShown(shown) end
end

-- Draws (or redraws) a frame's box. frame.rtRound = { outer, inner }: two rounded rectangles, the inner one
-- 1px inside the outer, so an outlined box is the outline color with the fill on top of it.
local function ApplyBox(frame, box)
  local rounded = frame.rtRound
  if not rounded then
    rounded = { outer = NewRoundRect(frame, OUTER_SUBLEVEL, 0), inner = NewRoundRect(frame, INNER_SUBLEVEL, 1) }
    frame.rtRound = rounded
  end
  local r, g, b = Theme.Color(box.fill)
  local square = box.square
  if frame.rtJoined then -- (corners another box is docked on right now: UI.JoinCorners)
    square = Core.Copy(box.square or {})
    for point in pairs(frame.rtJoined) do square[point] = true end
  end
  rounded.outer.square, rounded.inner.square = square, square
  rounded.outer:SetRadius(box.radius)
  rounded.outer:SetShown(true)
  if box.edge then -- a 1px rounded outline: the edge color, with the fill drawn 1px inside it
    rounded.outer:SetColor(Theme.Color(box.edge))
    rounded.inner:SetRadius(box.radius - 1)
    rounded.inner:SetColor(r, g, b, 1) -- opaque, or the outline color would show through
    rounded.inner:SetShown(true)
  else
    rounded.outer:SetColor(r, g, b, box.alpha)
    rounded.inner:SetShown(false)
  end
end
Theme.ApplyBoxes = function()
  for frame, box in pairs(Theme.boxes) do ApplyBox(frame, box) end
end

-- A box in the theme's look: TSM-style rounded corners (radius, default 4) filled with the theme's
-- `fill` color (default the window background) at `alpha`, with a 1px rounded outline in `edge` (default
-- the border color; false = no outline, like TSM's windows). square = { TOPRIGHT = true, ... } keeps those
-- corners square (where two boxes join). Follows theme changes (Core.Theme.Refresh).
---@param frame Frame
---@param alpha number 0 to 1
---@param fill RoboTools.ColorRole|nil
---@param edge RoboTools.ColorRole|false|nil
---@param radius number|nil
---@param square table<string, boolean>|nil
function UI.Box(frame, alpha, fill, edge, radius, square)
  if not frame.SetBackdrop then return end
  if edge == nil then edge = "border" end
  local box = {
    alpha = alpha, fill = fill or "background", edge = edge or nil, radius = radius or SIZE.radius, square = square,
  }
  Theme.boxes[frame] = box
  ApplyBox(frame, box)
end

-- The named looks, so every window of a kind matches (use these, not UI.Box with your own numbers):
-- A window (a side panel, the bags): the player's Window background opacity, no outline, like TSM's windows.
-- square = the corners to keep square where another box joins it.
---@param frame Frame
---@param square table<string, boolean>|nil
function UI.WindowBox(frame, square)
  UI.Box(frame, UI.Opacity(), "background", false, SIZE.windowRadius, square)
end

-- Squares a box's corners where another box is docked right against it (a flush side panel), on top of the
-- box's own square ones, so the seam has no notch. nil = none any more. Kept when the box is drawn again.
---@param frame Frame
---@param corners table<string, boolean>|nil
function UI.JoinCorners(frame, corners)
  if not frame then return end
  frame.rtJoined = corners and next(corners) and corners or nil
  local box = Theme.boxes[frame]
  if box then ApplyBox(frame, box) end
end

local SECTION_BOX_ALPHA = 0.35 -- how solid a section's box is over the window behind it

-- A section's box: a light rounded box with the theme's outline, behind a header and what's under it (RoboTools
-- Bags' units, RT Mail's two lists). For a frame made with UI.BACKDROP_TEMPLATE.
---@param frame Frame
function UI.SectionBox(frame)
  UI.Box(frame, SECTION_BOX_ALPHA, "box", "border")
end

UI.FOLD_HEADER_HEIGHT = 22 -- a fold header's row
local FOLD_HEADER_EDGE, FOLD_HEADER_GAP = 6, 4 -- its arrow in from the left; the arrow to the name

-- A section header: TSM's arrow (right while folded, down while open) and the section's name; a click folds or
-- opens it. opts = { title, folded = true when it starts folded, onToggle = fn(isFolded), module = M, context =
-- what clicking does, in plain words }. header:SetFolded(isFolded) paints the arrow; header.isFolded. The caller
-- places it.
---@param parent Frame
---@param opts table
---@return Button header
function UI.FoldHeader(parent, opts)
  local header = CreateFrame("Button", nil, parent)
  header:SetHeight(UI.FOLD_HEADER_HEIGHT)
  header.caret = header:CreateTexture(nil, "ARTWORK")
  header.caret:SetPoint("LEFT", header, "LEFT", FOLD_HEADER_EDGE, 0)
  header.text = Theme.Text(header:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall"), "header")
  header.text:SetPoint("LEFT", header, "LEFT", FOLD_HEADER_EDGE + SIZE.icon + FOLD_HEADER_GAP, 0)
  header.text:SetPoint("RIGHT", header, "RIGHT", -FOLD_HEADER_EDGE, 0)
  header.text:SetJustifyH("LEFT")
  header.text:SetWordWrap(false)
  header.text:SetText(opts.title or "")
  function header:SetFolded(isFolded)
    self.isFolded = isFolded and true or false
    UI.SetIcon(self.caret, self.isFolded and "caretRight" or "caretDown", "textDim")
  end
  header:SetScript("OnClick", Core.Guard(opts.module, opts.context or "folding a section", function()
    header:SetFolded(not header.isFolded)
    if opts.onToggle then opts.onToggle(header.isFolded) end
  end))
  header:SetScript("OnEnter", function() header.caret:SetVertexColor(Theme.Color("text")) end)
  header:SetScript("OnLeave", function() header.caret:SetVertexColor(Theme.Color("textDim")) end)
  header:SetFolded(opts.folded)
  return header
end

-- A popup over the game (the group picker, text windows, small info boxes): nearly solid, outlined
---@param frame Frame
function UI.PopupBox(frame)
  UI.Box(frame, Theme.POPUP_ALPHA, "background", "border", SIZE.windowRadius)
end

-- A menu that drops out of a control: like a popup, with a control's smaller corners
---@param frame Frame
function UI.MenuBox(frame)
  UI.Box(frame, Theme.POPUP_ALPHA, "background", "border", SIZE.radius)
end

-- An input (a search box, the box around editable text): the control color, outlined
---@param frame Frame
function UI.InputBox(frame)
  UI.Box(frame, 1, "box", "border", SIZE.radius)
end

-- A row's hover highlight: a fill in the theme's hover color behind its text, like TSM's lists. Make it
-- once (row.hoverFill), then UI.SetHover(row, true / false) from the row's OnEnter / OnLeave.
---@param row Frame
---@return Texture
function UI.HoverFill(row)
  local fill = row:CreateTexture(nil, "BACKGROUND")
  fill:SetAllPoints()
  fill:Hide()
  row.hoverFill = fill
  return fill
end

---@param row Frame a row UI.HoverFill was called on
---@param hovered boolean
function UI.SetHover(row, hovered)
  -- (the color is read each time, so it follows the theme)
  if hovered then row.hoverFill:SetColorTexture(Theme.Color("boxHigh")) end
  row.hoverFill:SetShown(hovered and true or false)
end

-- Flat button in the theme's colors, like TSM's: box color, 1px border, title font, brighter while
-- hovered, dim text while disabled. :SetText / :GetText work as usual. Use HookScript for OnEnter /
-- OnLeave so the hover look stays.
-- template = an extra Blizzard template to inherit too (e.g. one that brings its own secure click script)
---@param parent Frame
---@param width number
---@param height number|nil
---@param template string|nil
---@return Button
function UI.Button(parent, width, height, template)
  local templates = UI.BACKDROP_TEMPLATE
  if template then templates = templates and (templates .. "," .. template) or template end
  local button = CreateFrame("Button", nil, parent, templates)
  button:SetSize(width, height or SIZE.button)
  local label = button:CreateFontString(nil, "ARTWORK")
  Theme.Text(label, "title")
  label:SetPoint("CENTER", 0, 0)
  button:SetFontString(label)
  button.label = label
  local function Paint(hovered)
    local enabled = button:IsEnabled()
    UI.Box(button, 1, hovered and enabled and "boxHigh" or "box", "border")
    label:SetTextColor(Theme.Color(enabled and "text" or "textDim"))
  end
  button:SetScript("OnEnter", function() Paint(true) end)
  button:SetScript("OnLeave", function() Paint(false) end)
  button:SetScript("OnEnable", function() Paint(false) end)
  button:SetScript("OnDisable", function() Paint(false) end)
  Theme.OnRefresh(function() Paint(false) end)
  Paint(false)
  return button
end

-- A window's name in the title strip on top of our own windows (SIZE.windowTitle tall): centered between
-- leftRoom and rightRoom from the frame's edges, on the strip's middle line, one line. Windows docked side by
-- side (the bags and the groups sidebar) both place theirs here, so the names sit on one line.
UI.WINDOW_TITLE_MIDDLE = SIZE.windowTitle / 2 + 1 -- (1 under the strip's middle: Montserrat sits high)
---@param text FontString
---@param frame Frame
---@param leftRoom number
---@param rightRoom number
function UI.PlaceWindowTitle(text, frame, leftRoom, rightRoom)
  text:ClearAllPoints()
  text:SetPoint("LEFT", frame, "TOPLEFT", leftRoom, -UI.WINDOW_TITLE_MIDDLE)
  text:SetPoint("RIGHT", frame, "TOPRIGHT", -rightRoom, -UI.WINDOW_TITLE_MIDDLE)
  text:SetJustifyH("CENTER")
  text:SetWordWrap(false)
end

-- TSM's icon sheet (LibTSMApp Config/TexturePacks.lua, 14x14 icons): used from TSM's folder, never copied
UI.ICON_FILE = Theme.MEDIA .. "IconPack.tga"
UI.ICONS = { -- name = { left, right, top, bottom } in pixels on the 256x256 sheet
  caretDown = { 40, 54, 160, 174 },
  caretRight = { 40, 54, 176, 190 },
  caretLeft = { 54, 40, 176, 190 }, -- (caretRight, mirrored)
  check = { 40, 54, 208, 222 },
  search = { 236, 250, 72, 86 },
  close = { 56, 70, 144, 158 },
  configure = { 56, 70, 160, 174 },
  resize = { 188, 202, 60, 74 }, -- the corner grip on TSM's windows
  visible = { 204, 218, 76, 90 }, -- TSM's eye ("14x14/Visible"): a group tree's show-it switch
}
local ICON_SHEET_SIZE = 256

-- A square box button with one of TSM's icons in the middle (like the X on TSM's windows). tip = its
-- tooltip title, tipText = a line under it. module = M, for error messages.
---@param parent Frame
---@param size number
---@param icon string a UI.ICONS name
---@param tip string|nil
---@param tipText string|nil
---@param module RoboTools.Module|nil
---@return Button
function UI.IconButton(parent, size, icon, tip, tipText, module)
  local button = UI.Button(parent, size, size)
  button.icon = button:CreateTexture(nil, "ARTWORK")
  button.icon:SetPoint("CENTER")
  UI.SetIcon(button.icon, icon, "textDim")
  button:HookScript("OnEnter", function(self)
    self.icon:SetVertexColor(Theme.Color("text"))
    if tip then
      Tooltip.Show(self, function(tooltip)
        tooltip:AddLine(tip, Theme.Color("accent"))
        if tipText then Tooltip.AddWrapped(tooltip, tipText) end
      end, { module = module })
    end
  end)
  button:HookScript("OnLeave", function(self)
    self.icon:SetVertexColor(Theme.Color("textDim"))
    if tip then Tooltip.Hide() end
  end)
  return button
end

-- The close X, the same on every window: TSM's X in a boxed button. onClose() runs on a click (through the
-- error capture; module = M and context = "closing your bags" name it in error messages). size defaults to
-- a button's height. The caller places it (a window's top-right corner).
---@param parent Frame
---@param onClose fun()
---@param module RoboTools.Module|nil
---@param context string|nil
---@param size number|nil
---@return Button
function UI.CloseButton(parent, onClose, module, context, size)
  local button = UI.IconButton(parent, size or SIZE.button, "close", nil, nil, module)
  button:SetScript("OnClick", function() Core.SafeCall(module, context or "closing its window", onClose) end)
  return button
end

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
--     canResize = fn() -> false while it can't (combat), tip = the tooltip's first line ("Drag to resize") }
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
    local left, top = win:GetLeft() or 0, win:GetTop() or 0
    local screenRight = UIParent:GetRight() * UIParent:GetEffectiveScale() / win:GetEffectiveScale()
    local maxWidth = screenRight - left -- (the window's top-left stays put: it can grow to the screen's edges)
    local width = math.min(start.width + cursorX - start.cursorX, maxWidth)
    local height = math.min(start.height - (cursorY - start.cursorY), top)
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
    PinTopLeft(win)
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

-- One of TSM's icons on a texture, tinted in a theme role (default "text"), and re-tinted when the theme
-- changes (Core.Theme.Refresh). texture.icon = the icon's name.
local iconRoles = setmetatable({}, { __mode = "k" }) -- texture -> the role it's tinted in
---@param texture Texture
---@param name string a UI.ICONS name
---@param role RoboTools.ColorRole|nil
function UI.SetIcon(texture, name, role)
  local left, right, top, bottom = unpack(UI.ICONS[name])
  local sheet = ICON_SHEET_SIZE
  texture:SetTexture(UI.ICON_FILE)
  texture:SetTexCoord(left / sheet, right / sheet, top / sheet, bottom / sheet)
  texture:SetSize(SIZE.icon, SIZE.icon)
  texture.icon = name
  iconRoles[texture] = role or "text"
  texture:SetVertexColor(Theme.Color(iconRoles[texture]))
end
Theme.OnRefresh(function()
  for texture, role in pairs(iconRoles) do texture:SetVertexColor(Theme.Color(role)) end
end)

-- A TSM-style dropdown: a box showing the choice with TSM's caret; click opens a list under it (TSM's checkmark
-- on the choice). A pick, a click anywhere else, or hiding the box closes it. A list taller than
-- DROPDOWN_MAX_HEIGHT scrolls (a TSM group list can be very long).
-- opts = { width, items, get, set, placeholder, module, context }:
--   items = { { key, label }, ... } or a function that gives it, read each time the list opens or refreshes (a
--     plain name works as both its key and its label);
--   get = fn() -> the picked key: a pick-one list, the box shows the choice and the list checks it. Left out,
--     it's a pick-to-act menu: the box keeps `placeholder` and set(key) does the action;
--   set = fn(key), placeholder = what the box says while nothing is picked.
-- An empty list turns the box off. Returns the box; box:Refresh() redraws the shown choice (call it after the
-- list or the choice changed some other way), box.menu is the list, box:Pick(key) picks.
local DROPDOWN_WIDTH = 120 -- unless opts.width says otherwise
local DROPDOWN_ROW_HEIGHT = SIZE.button
local DROPDOWN_MAX_HEIGHT = 400
local MENU_EDGE = 4 -- a dropdown menu's edge to its rows
local MENU_SCROLL_ROOM = 10 -- a scrolling list's rows stop this far short of its right edge, for the thin bar

-- opts.items as { { key, label }, ... }: a plain name is its own key
---@param opts table a UI.Dropdown's opts
---@return table[] entries
local function DropdownEntries(opts)
  local given = opts.items
  if type(given) == "function" then given = Core.SafeCall(opts.module, "listing the choices", given) end
  local entries = {}
  for index, item in ipairs(given or {}) do
    if type(item) == "table" then
      entries[index] = { key = item.key, label = item.label }
    else
      entries[index] = { key = item, label = item }
    end
  end
  return entries
end

---@param parent Frame
---@param opts table
---@return Button
function UI.Dropdown(parent, opts)
  local width = opts.width or DROPDOWN_WIDTH
  local dropdown = UI.Button(parent, width)
  dropdown.label:ClearAllPoints()
  dropdown.label:SetPoint("LEFT", dropdown, "LEFT", 8, 0)
  dropdown.label:SetPoint("RIGHT", dropdown, "RIGHT", -24, 0) -- (stops short of the caret)
  dropdown.label:SetJustifyH("LEFT")
  dropdown.caret = dropdown:CreateTexture(nil, "ARTWORK")
  dropdown.caret:SetPoint("RIGHT", dropdown, "RIGHT", -6, 0)
  UI.SetIcon(dropdown.caret, "caretDown", "textDim")

  local menu = CreateFrame("Frame", nil, dropdown, UI.BACKDROP_TEMPLATE)
  dropdown.menu = menu
  menu:SetFrameStrata("FULLSCREEN_DIALOG")
  menu:SetPoint("TOPLEFT", dropdown, "BOTTOMLEFT", 0, -2)
  menu:SetPoint("TOPRIGHT", dropdown, "BOTTOMRIGHT", 0, -2)
  menu:EnableMouse(true)
  menu:Hide()
  UI.MenuBox(menu)
  local scroll, content = UI.ScrollList(menu, width - 2 * MENU_EDGE)
  menu.scroll, menu.content, menu.rows = scroll, content, {}

  -- The index-th row of the list, made the first time it's needed and reused after
  local function Row(index)
    local row = menu.rows[index]
    if row then return row end
    row = CreateFrame("Button", nil, content)
    local rowTop = -(index - 1) * DROPDOWN_ROW_HEIGHT
    row:SetHeight(DROPDOWN_ROW_HEIGHT)
    row:SetPoint("TOPLEFT", content, "TOPLEFT", 0, rowTop)
    row:SetPoint("TOPRIGHT", content, "TOPRIGHT", 0, rowTop)
    UI.HoverFill(row)
    row.text = Theme.Text(row:CreateFontString(nil, "ARTWORK"), "text")
    row.text:SetPoint("LEFT", row, "LEFT", 6, 0)
    row.text:SetPoint("RIGHT", row, "RIGHT", -24, 0) -- (stops short of the checkmark)
    row.text:SetJustifyH("LEFT")
    row.text:SetWordWrap(false)
    row.check = row:CreateTexture(nil, "ARTWORK")
    row.check:SetPoint("RIGHT", row, "RIGHT", -4, 0)
    UI.SetIcon(row.check, "check", "accent")
    row:SetScript("OnEnter", function(self) UI.SetHover(self, true) end)
    row:SetScript("OnLeave", function(self) UI.SetHover(self, false) end)
    row:SetScript("OnClick", function(self) dropdown:Pick(self.key) end)
    menu.rows[index] = row
    return row
  end

  -- The picked key (nil for a pick-to-act menu)
  local function Current()
    if opts.get then return Core.SafeCall(opts.module, opts.context or "reading a list's choice", opts.get) end
  end

  -- Fills the list from the items as they are now, and sizes it: its own height up to the most it shows
  local function Populate()
    local entries, current = DropdownEntries(opts), Current()
    local contentHeight = #entries * DROPDOWN_ROW_HEIGHT
    local overflows = contentHeight > DROPDOWN_MAX_HEIGHT
    local room = overflows and MENU_SCROLL_ROOM or 0
    local viewHeight = math.min(contentHeight, DROPDOWN_MAX_HEIGHT)
    scroll:ClearAllPoints()
    scroll:SetPoint("TOPLEFT", menu, "TOPLEFT", MENU_EDGE, -MENU_EDGE)
    scroll:SetPoint("TOPRIGHT", menu, "TOPRIGHT", -MENU_EDGE - room, -MENU_EDGE)
    scroll:SetHeight(math.max(viewHeight, 1))
    menu:SetHeight(viewHeight + 2 * MENU_EDGE)
    content:SetWidth(width - 2 * MENU_EDGE - room)
    for index, entry in ipairs(entries) do
      local row = Row(index)
      row.key = entry.key
      row.text:SetText(entry.label)
      row.check:SetShown(opts.get ~= nil and entry.key == current)
      row:Show()
    end
    for index = #entries + 1, #menu.rows do menu.rows[index]:Hide() end
    UI.SetListHeight(scroll, content, contentHeight)
    scroll:SetVerticalScroll(0)
  end

  function dropdown:Refresh()
    local entries, current = DropdownEntries(opts), Current()
    local shown = opts.placeholder or ""
    if opts.get then
      for _, entry in ipairs(entries) do
        if entry.key == current then shown = entry.label end
      end
    end
    self:SetText(shown)
    self:SetEnabled(#entries > 0)
    if menu:IsShown() then Populate() end
  end
  function dropdown:Pick(key)
    menu:Hide()
    Core.SafeCall(opts.module, opts.context or "picking from a list", opts.set, key)
    self:Refresh()
  end
  local function Close() menu:Hide() end
  UI.HideOnClickAway(menu, dropdown, "closing a dropdown")
  dropdown:SetScript("OnClick", function()
    if menu:IsShown() then
      Close()
    else
      Populate()
      menu:Show()
    end
  end)
  dropdown:SetScript("OnHide", Close)
  dropdown:Refresh()
  return dropdown
end

-- ============================================================================
-- Inputs for settings: a text box, a checkbox and a slider, flat in the theme's colors like the buttons
-- ============================================================================

-- A box to type in: the control color outlined, TSM's text font, the text 6px in from the edges. The caller
-- anchors it and sets its scripts (OnEnterPressed, OnEscapePressed, ...). Typing only goes here after you click
-- it, so movement keys keep working. height defaults to a button's.
---@param parent Frame
---@param width number|nil
---@param height number|nil
---@return EditBox
function UI.TextBox(parent, width, height)
  local box = CreateFrame("EditBox", nil, parent, UI.BACKDROP_TEMPLATE)
  if width then box:SetWidth(width) end
  box:SetHeight(height or SIZE.button)
  box:SetAutoFocus(false)
  UI.InputBox(box)
  local font = Theme.Font("text")
  if font then box:SetFontObject(font) end
  local function Paint() box:SetTextColor(Theme.Color("text")) end
  Theme.OnRefresh(Paint)
  Paint()
  box:SetTextInsets(6, 6, 0, 0)
  return box
end

UI.CHECKBOX_SIZE = SIZE.icon + 4 -- a checkbox's box; TSM's check mark sits in it

-- A checkbox: a small outlined box with TSM's check mark when it's on (:SetChecked / :GetChecked work as
-- usual, and a click toggles it before OnClick runs). Brighter while hovered. The caller anchors it.
---@param parent Frame
---@param size number|nil defaults to UI.CHECKBOX_SIZE
---@return CheckButton
function UI.Checkbox(parent, size)
  local checkbox = CreateFrame("CheckButton", nil, parent, UI.BACKDROP_TEMPLATE)
  checkbox:SetSize(size or UI.CHECKBOX_SIZE, size or UI.CHECKBOX_SIZE)
  local mark = checkbox:CreateTexture(nil, "ARTWORK")
  mark:SetPoint("CENTER")
  UI.SetIcon(mark, "check", "accent")
  checkbox:SetCheckedTexture(mark) -- (the game shows it only while the box is checked)
  checkbox.mark = mark
  local function Paint(hovered)
    UI.Box(checkbox, 1, hovered and checkbox:IsEnabled() and "boxHigh" or "box", "border")
  end
  checkbox:SetScript("OnEnter", function() Paint(true) end)
  checkbox:SetScript("OnLeave", function() Paint(false) end)
  checkbox:SetScript("OnEnable", function() Paint(false) end)
  checkbox:SetScript("OnDisable", function() Paint(false) end)
  Theme.OnRefresh(function() Paint(false) end)
  Paint(false)
  return checkbox
end

local SLIDER_HEIGHT, SLIDER_TRACK_HEIGHT = 16, 4 -- the bar's click area; the line drawn in it
local SLIDER_THUMB_WIDTH, SLIDER_THUMB_HEIGHT = 8, 14

-- A horizontal slider: a thin line in the theme's border color and a thumb in its outline color (the accent
-- while hovered), like the scrollbar's. Values snap to `step` on drag and on the mouse wheel. The caller anchors
-- it and sets OnValueChanged.
---@param parent Frame
---@param width number
---@param minValue number
---@param maxValue number
---@param step number
---@return Slider
function UI.Slider(parent, width, minValue, maxValue, step)
  local slider = CreateFrame("Slider", nil, parent)
  slider:SetOrientation("HORIZONTAL")
  slider:SetSize(width, SLIDER_HEIGHT)
  local track = slider:CreateTexture(nil, "BACKGROUND")
  track:SetPoint("LEFT", slider, "LEFT", 0, 0)
  track:SetPoint("RIGHT", slider, "RIGHT", 0, 0)
  track:SetHeight(SLIDER_TRACK_HEIGHT)
  local thumb = slider:CreateTexture(nil, "OVERLAY")
  thumb:SetSize(SLIDER_THUMB_WIDTH, SLIDER_THUMB_HEIGHT)
  slider:SetThumbTexture(thumb)
  local function Paint(hovered)
    track:SetColorTexture(Theme.Color("border"))
    thumb:SetColorTexture(Theme.Color(hovered and "accent" or "outline"))
  end
  slider:SetScript("OnEnter", function() Paint(true) end)
  slider:SetScript("OnLeave", function() Paint(false) end)
  Theme.OnRefresh(function() Paint(false) end)
  Paint(false)
  slider:SetMinMaxValues(minValue, maxValue)
  slider:SetValueStep(step)
  if slider.SetObeyStepOnDrag then slider:SetObeyStepOnDrag(true) end
  slider:EnableMouseWheel(true)
  slider:SetScript("OnMouseWheel", function(self, wheelDirection) -- 1 = wheel up, -1 = wheel down
    self:SetValue(self:GetValue() + wheelDirection * step)
  end)
  return slider
end

-- A TSM-style search box: a rounded input with TSM's search icon, a dim hint while it's empty and an x that
-- clears it. opts = { hint ("Search"), onChange = fn(text) after typing or the x, module = M, context = what
-- searching does ("searching your bags") }. box:SetSearch(text) sets the text without calling onChange.
-- The caller anchors it and sets its own OnEscapePressed (Enter just leaves the box, unless the caller sets
-- OnEnterPressed too). box.icon / box.hint / box.clear are its parts.
local SEARCH_INSET = SIZE.icon + 10 -- the text starts right of the icon and ends left of the x
---@param parent Frame
---@param opts table|nil
---@return EditBox
function UI.SearchBox(parent, opts)
  opts = opts or {}
  local box = UI.TextBox(parent, nil, SIZE.tsmRow)
  box:SetTextInsets(SEARCH_INSET, SEARCH_INSET, 0, 0)
  box.icon = box:CreateTexture(nil, "ARTWORK")
  box.icon:SetPoint("LEFT", box, "LEFT", 6, 0)
  UI.SetIcon(box.icon, "search", "textDim")
  box.hint = Theme.Text(box:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  box.hint:SetPoint("LEFT", box, "LEFT", SEARCH_INSET, 0)
  box.hint:SetText(opts.hint or "Search")
  local clear = CreateFrame("Button", nil, box)
  clear:SetSize(SIZE.icon + 2, SIZE.icon + 2)
  clear:SetPoint("RIGHT", box, "RIGHT", -6, 0)
  clear.texture = clear:CreateTexture(nil, "ARTWORK")
  clear.texture:SetPoint("CENTER")
  UI.SetIcon(clear.texture, "close", "textDim")
  clear:Hide()
  box.clear = clear

  local function ShowHintOrClear() -- the hint shows while it's empty, the x while it isn't
    local empty = (box:GetText() or "") == ""
    box.hint:SetShown(empty)
    clear:SetShown(not empty)
  end
  local function Changed()
    if not opts.onChange then return end
    Core.SafeCall(opts.module, opts.context or "searching", opts.onChange, box:GetText() or "")
  end
  function box:SetSearch(text)
    self:SetText(text or "")
    ShowHintOrClear()
  end
  box:SetScript("OnTextChanged", function(_, typedByPlayer) -- (false when our own SetText changed it)
    ShowHintOrClear()
    if typedByPlayer then Changed() end
  end)
  box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
  clear:SetScript("OnClick", function()
    box:SetSearch("")
    Changed()
  end)
  return box
end

local SCROLLBAR_WIDTH, SCROLL_STEP = 4, 40 -- like TSM's: a 4px thumb, no track or arrows; px per wheel notch
local MIN_THUMB_HEIGHT = 20 -- however long the list, the thumb stays big enough to grab
local SCROLLBAR_GRAB_MARGIN = 6 -- the mouse catches this far either side of the 4px thumb

-- Where the cursor is below the top of `bar`, in the bar's own units; nil when it can't be told
---@param bar Slider
---@return number|nil
local function CursorBelowBarTop(bar)
  local top, scale = bar:GetTop(), bar:GetEffectiveScale()
  if not (GetCursorPosition and type(top) == "number" and type(scale) == "number" and scale > 0) then return nil end
  local _, cursorY = GetCursorPosition()
  if type(cursorY) ~= "number" then return nil end
  return top - cursorY / scale
end

-- Puts the bar's value where the cursor says: the thumb keeps the spot on it that was grabbed (`grabOffset`
-- down from its top), so a drag down is more value (later rows) and a drag up is less
---@param bar Slider
---@param grabOffset number
local function FollowCursor(bar, grabOffset)
  local below = CursorBelowBarTop(bar)
  local _, range = bar:GetMinMaxValues()
  local thumbHeight, barHeight = bar.thumb:GetHeight(), bar:GetHeight()
  if not (below and type(range) == "number" and type(thumbHeight) == "number" and type(barHeight) == "number") then
    return
  end
  local track = barHeight - thumbHeight -- how far the thumb's top can travel
  if track <= 0 then return end
  local share = math.min(math.max((below - grabOffset) / track, 0), 1)
  bar:SetValue(share * range)
end

-- A press on a scrollbar's grab frame: on the thumb, it keeps the spot grabbed; on the empty bar, the thumb's
-- middle jumps to the cursor. Follows the cursor until UI.StopScrollDrag.
---@param grab Frame the frame over the bar that takes the mouse
---@param bar Slider
function UI.StartScrollDrag(grab, bar)
  local below = CursorBelowBarTop(bar)
  local _, range = bar:GetMinMaxValues()
  local thumbHeight, barHeight, value = bar.thumb:GetHeight(), bar:GetHeight(), bar:GetValue()
  if not (below and type(range) == "number" and range > 0 and type(thumbHeight) == "number"
    and type(barHeight) == "number" and type(value) == "number") then
    return
  end
  local thumbTop = (barHeight - thumbHeight) * value / range
  local grabOffset = below - thumbTop
  if grabOffset < 0 or grabOffset > thumbHeight then grabOffset = thumbHeight / 2 end
  grab.dragging = true
  FollowCursor(bar, grabOffset)
  grab:SetScript("OnUpdate", function() FollowCursor(bar, grabOffset) end) -- (only runs while it's set)
end

-- Lets go of the thumb
---@param grab Frame
---@param bar Slider
---@param paint fun(hovered: boolean) the thumb's color, hovered or not
function UI.StopScrollDrag(grab, bar, paint)
  if not grab.dragging then return end
  grab.dragging = nil
  grab:SetScript("OnUpdate", nil)
  paint(grab:IsMouseOver() and true or false)
end

-- Scrollbar only when the list (scroll.contentHeight) is taller than the space it has, with a thumb as long
-- as the share of the list you can see. Checked on every list update and whenever the scroll area
-- resizes or shows. Height 0 = not laid out yet; OnSizeChanged rechecks.
---@param scroll ScrollFrame one made by UI.ScrollList
function UI.FitScrollBar(scroll)
  local bar, viewHeight = scroll.ScrollBar, scroll:GetHeight()
  if type(bar) ~= "table" or type(viewHeight) ~= "number" or viewHeight <= 0 then return end
  local contentHeight = scroll.contentHeight or 0
  local overflows = contentHeight > viewHeight + 1
  bar:SetShown(overflows)
  if not overflows then
    scroll:SetVerticalScroll(0)
    return
  end
  local scrollRange = contentHeight - viewHeight
  bar:SetMinMaxValues(0, scrollRange)
  if bar.thumb then
    bar.thumb:SetHeight(math.max(MIN_THUMB_HEIGHT, viewHeight * viewHeight / contentHeight))
  end
  local scrolled = bar:GetValue()
  if type(scrolled) == "number" and scrolled > scrollRange then bar:SetValue(scrollRange) end
end

-- A scroll frame with a `width`-wide child for rows. The caller anchors the scroll frame and leaves
-- Theme.SIZE.gutter on its right for the scrollbar (UI.ListWidth works the width out). TSM-style scrollbar:
-- a thin thumb in the theme's outline color (lighter while hovered); the mouse wheel scrolls.
---@param parent Frame
---@param width number
---@return ScrollFrame scroll, Frame child
function UI.ScrollList(parent, width)
  local scroll = CreateFrame("ScrollFrame", nil, parent)
  local child = CreateFrame("Frame", nil, scroll)
  child:SetSize(width, 1)
  scroll:SetScrollChild(child)

  local bar = CreateFrame("Slider", nil, scroll)
  bar:SetOrientation("VERTICAL")
  bar:SetWidth(SCROLLBAR_WIDTH)
  bar:SetPoint("TOPLEFT", scroll, "TOPRIGHT", 4, 0)
  bar:SetPoint("BOTTOMLEFT", scroll, "BOTTOMRIGHT", 4, 0)
  bar:SetValueStep(1)
  local thumb = bar:CreateTexture(nil, "OVERLAY")
  thumb:SetSize(SCROLLBAR_WIDTH, MIN_THUMB_HEIGHT)
  bar:SetThumbTexture(thumb)
  bar.thumb = thumb
  local function Paint(hovered)
    thumb:SetColorTexture(Theme.Color(hovered and "textDim" or "outline"))
  end
  bar:SetScript("OnValueChanged", function(_, scrolled) scroll:SetVerticalScroll(scrolled) end)
  -- (a list scrolled in code, like a page jumping to a section, moves the thumb too)
  scroll:SetScript("OnVerticalScroll", function(_, offset)
    if type(offset) == "number" and bar:GetValue() ~= offset then bar:SetValue(offset) end
  end)
  Theme.OnRefresh(function() Paint(false) end)
  Paint(false)
  bar:Hide()
  scroll.ScrollBar = bar

  -- The thumb is dragged by our own math, not the game's Slider drag (which moved the list backwards, bundle
  -- 1f steps 16 and 19): the slider keeps the value (wheel, FitScrollBar, OnValueChanged), and this frame, laid
  -- over it, takes the mouse. Dragging down always means later rows.
  bar:EnableMouse(false)
  local grab = CreateFrame("Frame", nil, bar)
  grab:SetAllPoints(bar)
  grab:SetHitRectInsets(-SCROLLBAR_GRAB_MARGIN, -SCROLLBAR_GRAB_MARGIN, 0, 0) -- easier to grab than 4px
  grab:EnableMouse(true)
  grab:SetScript("OnEnter", function() Paint(true) end)
  grab:SetScript("OnLeave", function() if not grab.dragging then Paint(false) end end)
  bar:SetScript("OnEnter", function() Paint(true) end) -- (kept for a bar nothing covers)
  bar:SetScript("OnLeave", function() Paint(false) end)
  grab:SetScript("OnMouseDown", function(_, mouseButton)
    if mouseButton == "LeftButton" then UI.StartScrollDrag(grab, bar) end
  end)
  grab:SetScript("OnMouseUp", function() UI.StopScrollDrag(grab, bar, Paint) end)
  grab:SetScript("OnHide", function() UI.StopScrollDrag(grab, bar, Paint) end)

  scroll:EnableMouseWheel(true)
  scroll:SetScript("OnMouseWheel", function(_, wheelDirection) -- 1 = wheel up, -1 = wheel down
    if not bar:IsShown() then return end
    local _, scrollRange = bar:GetMinMaxValues()
    local target = bar:GetValue() - wheelDirection * SCROLL_STEP
    bar:SetValue(math.min(math.max(target, 0), scrollRange or 0))
  end)
  scroll:HookScript("OnSizeChanged", UI.FitScrollBar)
  scroll:HookScript("OnShow", UI.FitScrollBar)
  return scroll, child
end

-- Content height of a list, then show or hide its scrollbar
---@param scroll ScrollFrame
---@param child Frame
---@param height number
function UI.SetListHeight(scroll, child, height)
  child:SetHeight(math.max(height, 1))
  scroll.contentHeight = height
  UI.FitScrollBar(scroll)
end

-- Small bold text button (+, -) in TSM's gold and font, white while hovered. tipText(button) gives its
-- cursor tooltip. module = M, for error messages.
---@param parent Frame
---@param size number
---@param tipText (fun(button: Button): string)|nil
---@param module RoboTools.Module|nil
---@return Button
function UI.GlyphButton(parent, size, tipText, module)
  local button = CreateFrame("Button", nil, parent)
  button:SetSize(size, size)
  button.glyph = Theme.Text(button:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge"), "action")
  button.glyph:SetPoint("CENTER", 0, 1)
  button:SetScript("OnEnter", function(self)
    self.glyph:SetTextColor(Theme.Color("text"))
    if tipText then
      Tooltip.Show(self, function(tooltip) Tooltip.AddWrapped(tooltip, tipText(self)) end, { module = module })
    end
  end)
  button:SetScript("OnLeave", function(self)
    Theme.Text(self.glyph, "action")
    Tooltip.Hide()
  end)
  return button
end

local ROW_ICON_SIZE, ROW_ACTION_SIZE = 16, 18 -- a list row's item icon, and its + / - button

-- List row: icon, no-wrap text, and a right-aligned count the text can't push out of view.
-- opts.action = a GlyphButton on the left (row.action, with row.action.row = row; opts.actionTip(button)
-- for its tooltip); opts.inset = icon/count distance from the edges (default 0); opts.highlight = the row
-- lights up in the theme's hover color on mouseover (like TSM's lists); opts.module = M, for error messages.
-- For a tooltip, set row.onEnter(row) / row.onLeave(row) (not SetScript, which would drop the highlight).
---@param parent Frame
---@param width number
---@param height number
---@param opts table|nil
---@return Button
function UI.ListRow(parent, width, height, opts)
  opts = opts or {}
  local inset = opts.inset or 0
  local row = CreateFrame("Button", nil, parent)
  row:SetSize(width, height)
  if opts.highlight then UI.HoverFill(row) end
  row:SetScript("OnEnter", function(self)
    if self.hoverFill then UI.SetHover(self, true) end
    if self.onEnter then self.onEnter(self) end
  end)
  row:SetScript("OnLeave", function(self)
    if self.hoverFill then UI.SetHover(self, false) end
    if self.onLeave then self.onLeave(self) end
  end)
  row.icon = row:CreateTexture(nil, "ARTWORK")
  row.icon:SetSize(ROW_ICON_SIZE, ROW_ICON_SIZE)
  if opts.action then
    row.action = UI.GlyphButton(row, ROW_ACTION_SIZE, opts.actionTip, opts.module)
    row.action.row = row
    row.action:SetPoint("LEFT", 0, 0)
    row.icon:SetPoint("LEFT", row.action, "RIGHT", 2, 0)
  else
    row.icon:SetPoint("LEFT", inset, 0)
  end
  row.count = Theme.Text(row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "number")
  row.count:SetPoint("RIGHT", row, "RIGHT", -inset, 0)
  row.text = Theme.Text(row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
  row.text:SetPoint("LEFT", row.icon, "RIGHT", 4, 0)
  row.text:SetPoint("RIGHT", row.count, "LEFT", -4, 0)
  row.text:SetJustifyH("LEFT")
  row.text:SetWordWrap(false)
  return row
end

-- TSM's window header is 40px tall with its close X centered in it (20px below the top). The toggle is
-- as tall as that header, so its < / > lines up with the X (side panels dock top to top with TSM's window).
local TOGGLE_WIDTH, TOGGLE_HEIGHT = 18, 40

-- < / > collapse button: bold and white like TSM's close X (gold while hovered). tipText() gives its
-- tooltip line; onClick(self) flips the state; the tooltip follows the new state. module = M, for error
-- messages.
---@param parent Frame
---@param tipText fun(): string
---@param onClick fun(toggle: Button)
---@param module RoboTools.Module|nil
---@return Button
function UI.CollapseToggle(parent, tipText, onClick, module)
  local toggle = CreateFrame("Button", nil, parent, UI.BACKDROP_TEMPLATE)
  toggle:SetSize(TOGGLE_WIDTH, TOGGLE_HEIGHT) -- placed by UI.ApplyCollapsed
  toggle.glyph = Theme.Text(toggle:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge"), "glyph")
  toggle.glyph:SetPoint("CENTER", toggle, "TOP", 0, -TOGGLE_HEIGHT / 2) -- (in line with TSM's X, gear or not)
  toggle:SetScript("OnClick", function(self)
    Core.SafeCall(module, "collapsing or expanding its window", onClick, self)
    Tooltip.Refresh(self)
  end)
  toggle:SetScript("OnEnter", function(self)
    self.glyph:SetTextColor(Theme.Color("accent"))
    Tooltip.Show(self, function(tooltip) tooltip:AddLine(tipText(), Theme.Color("accent")) end,
      { module = module })
  end)
  toggle:SetScript("OnLeave", function(self)
    Theme.Text(self.glyph, "glyph")
    Tooltip.Hide()
  end)
  return toggle
end

-- A settings gear under a collapse toggle's < / >, in the same tab, so it's there open or collapsed (side
-- panels: it opens the module's options page). onClick() opens it; module = M, for error messages.
local GEAR_SIZE, GEAR_ROOM = 16, 20 -- the gear's click area, and how much it makes the toggle's tab taller
---@param toggle Button from UI.CollapseToggle
---@param onClick fun()
---@param module RoboTools.Module|nil
---@return Button gear
function UI.AddOptionsGear(toggle, onClick, module)
  local gear = CreateFrame("Button", nil, toggle)
  gear:SetSize(GEAR_SIZE, GEAR_SIZE)
  gear:SetPoint("CENTER", toggle, "TOP", 0, -(TOGGLE_HEIGHT + GEAR_ROOM / 2) + 2)
  gear.icon = gear:CreateTexture(nil, "ARTWORK")
  gear.icon:SetPoint("CENTER")
  UI.SetIcon(gear.icon, "configure", "textDim")
  gear:SetScript("OnClick", function() Core.SafeCall(module, "opening its settings", onClick) end)
  gear:SetScript("OnEnter", function(self)
    self.icon:SetVertexColor(Theme.Color("text"))
    Tooltip.Show(self, function(tooltip) tooltip:AddLine("Settings", Theme.Color("accent")) end, { module = module })
  end)
  gear:SetScript("OnLeave", function(self)
    UI.SetIcon(self.icon, "configure", "textDim")
    Tooltip.Hide()
  end)
  toggle.gear = gear
  return gear
end

-- Full width with body shown (the toggle is a tab on the outside of the window's far edge, from the top down,
-- so the window's content doesn't have to make room for it), or a thin strip with just the toggle.
-- The arrow points the way the window goes: docked on a window's right, < collapses and > expands; docked on
-- its left (onLeft), it's the other way around and the tab sits on the left edge.
---@param window Frame
---@param body Frame everything in it but the toggle
---@param toggle Button from UI.CollapseToggle
---@param collapsed boolean
---@param width number
---@param stripWidth number
---@param onLeft boolean|nil the window sits on the left of what it's docked to
function UI.ApplyCollapsed(window, body, toggle, collapsed, width, stripWidth, onLeft)
  window:SetWidth(collapsed and stripWidth or width)
  body:SetShown(not collapsed)
  toggle.glyph:SetText(collapsed == (onLeft and true or false) and "<" or ">")
  toggle:SetSize(TOGGLE_WIDTH, TOGGLE_HEIGHT + (toggle.gear and GEAR_ROOM or 0))
  toggle:ClearAllPoints()
  if collapsed then
    toggle:SetPoint("TOP", window, "TOP", 0, 0)
  elseif onLeft then
    toggle:SetPoint("TOPRIGHT", window, "TOPLEFT", 0, 0)
  else
    toggle:SetPoint("TOPLEFT", window, "TOPRIGHT", 0, 0)
  end
end

local DOCK_GAP = 2 -- between a docked window and the window it docks to
local DOCK_LEVELS_ABOVE = 20 -- frame levels above the target, so the target's own children never cover it

-- Dock a frame to the right edge of target (onLeft: to its left edge), top to bottom, so its height follows
-- target's. flush = right against it, no gap (on one of our own windows: the two read as one).
-- ownHeight = a height of its own, hung from target's top corner only (for a target shorter than the frame needs).
---@param frame Frame
---@param target Frame
---@param onLeft boolean|nil
---@param flush boolean|nil
---@param ownHeight number|nil
function UI.DockRight(frame, target, onLeft, flush, ownHeight)
  local gap = flush and 0 or DOCK_GAP
  frame:ClearAllPoints()
  if onLeft then
    frame:SetPoint("TOPRIGHT", target, "TOPLEFT", -gap, 0)
    if not ownHeight then frame:SetPoint("BOTTOMRIGHT", target, "BOTTOMLEFT", -gap, 0) end
  else
    frame:SetPoint("TOPLEFT", target, "TOPRIGHT", gap, 0)
    if not ownHeight then frame:SetPoint("BOTTOMLEFT", target, "BOTTOMRIGHT", gap, 0) end
  end
  if ownHeight then frame:SetHeight(ownHeight) end
  frame:SetFrameStrata(target:GetFrameStrata())
  -- (never lower than it is: a panel the player clicked, or UI.BringToFront raised, stays in front)
  frame:SetFrameLevel(math.max(frame:GetFrameLevel() or 0, target:GetFrameLevel() + DOCK_LEVELS_ABOVE))
end

-- ============================================================================
-- Docking on another module's window. Modules never call each other, so the window's module names it here
-- (UI.SetDockWindow("bags", win) when it opens, nil when it closes) and a module with a side panel for it
-- asks to hear (UI.OnDockWindow("bags", fn): fn(win) when it opens, fn(nil) when it closes).
-- ============================================================================

local dockWindows, dockListeners = {}, {} -- name -> the window showing now; name -> { fn, ... }

---@param name string the window's name for docking ("bags")
---@param win Frame|nil the window that just opened, or nil when it closed
function UI.SetDockWindow(name, win)
  if dockWindows[name] == win then return end
  dockWindows[name] = win
  for _, listener in ipairs(dockListeners[name] or {}) do listener(win) end
end

---@param name string
---@param fn fun(win: Frame|nil)
function UI.OnDockWindow(name, fn)
  dockListeners[name] = dockListeners[name] or {}
  table.insert(dockListeners[name], fn)
  if dockWindows[name] then fn(dockWindows[name]) end
end

-- The window open under a docking name right now, or nil
---@param name string
---@return Frame|nil
function UI.DockWindow(name)
  return dockWindows[name]
end

-- Run fn every `seconds` while a frame is shown. module + context ("updating the craft list") name it in
-- error messages; an error is logged once and chat hears about it once, not every tick.
---@param frame Frame
---@param seconds number
---@param fn fun()
---@param module RoboTools.Module|nil
---@param context string|nil
function UI.Throttle(frame, seconds, fn, module, context)
  local waited = 0
  frame:SetScript("OnUpdate", function(_, sinceLastFrame)
    waited = waited + sinceLastFrame
    if waited < seconds then return end
    waited = 0
    Core.SafeCall(module, context or "updating its window", fn)
  end)
end

-- A TSM window that has no API callback (e.g. "MAILING"). Every TSM window registers itself
-- in UISpecialFrames (so Esc closes it) and has a resize button.
---@param tsmWindow string TSM's name for the window ("MAILING")
---@return Frame|nil
function UI.FindTSMWindow(tsmWindow)
  if not TSM.IsUIVisible(tsmWindow) then return end
  for _, name in ipairs(UISpecialFrames) do
    local frame = _G[name]
    if type(frame) == "table" and frame.resizeBtn and frame.resizeIcon and frame.IsShown and frame:IsShown() then
      return frame
    end
  end
end

-- TSM's small "TSM" button on one of Blizzard's windows, or nil. TSM puts it there (LibTSMUI SwitchButton,
-- parented to that window) while the player uses Blizzard's window on purpose, to switch back. Found by its
-- text, on the button itself or one frame down.
local TSM_SWITCH_TEXT = "TSM"
local function HasText(frame, text)
  for _, region in ipairs({ frame:GetRegions() }) do
    if region.GetText and region:GetText() == text then return true end
  end
  return false
end
---@param frame Frame Blizzard's window (MailFrame)
---@return Frame|nil
function UI.TSMSwitchButton(frame)
  if not (frame and frame.GetChildren) then return end
  for _, child in ipairs({ frame:GetChildren() }) do
    if child.IsShown and child:IsShown() and child.GetRegions then
      if HasText(child, TSM_SWITCH_TEXT) then return child end
      for _, grandchild in ipairs({ child:GetChildren() }) do
        if grandchild.GetRegions and HasText(grandchild, TSM_SWITCH_TEXT) then return child end
      end
    end
  end
end

-- TSM's Groups page: opens TSM's main window (TSM's own /tsm) and clicks its Groups tab. TSM has no call for
-- that page, so the tab is found by its text; if TSM ever changes that, you're left on its main window.
-- Returns false when TSM isn't there to open.
local TSM_GROUPS_TAB = "Groups"
local TAB_SEARCH_DEPTH = 4 -- how far down TSM's window the tab is looked for (its nav bar sits near the top)

-- A shown button with this text, somewhere in frame's children (depth = how many levels down to look)
local function FindButtonWithText(frame, text, depth)
  if depth <= 0 or not frame.GetChildren then return nil end
  for _, child in ipairs({ frame:GetChildren() }) do
    if child.Click and child.IsShown and child:IsShown() and child.GetRegions and HasText(child, text) then
      return child
    end
    local found = FindButtonWithText(child, text, depth - 1)
    if found then return found end
  end
end

-- TSM's main window when it's open (one of TSM's windows, with a Groups tab), else nil
local function TSMMainWindow()
  for _, name in ipairs(UISpecialFrames or {}) do
    local frame = _G[name]
    if type(frame) == "table" and frame.resizeBtn and frame.IsShown and frame:IsShown()
      and FindButtonWithText(frame, TSM_GROUPS_TAB, TAB_SEARCH_DEPTH) then
      return frame
    end
  end
end

---@return boolean
function UI.OpenTSMGroups()
  local function ClickGroupsTab()
    local window = TSMMainWindow()
    local tab = window and FindButtonWithText(window, TSM_GROUPS_TAB, TAB_SEARCH_DEPTH)
    if tab then tab:Click() end
  end
  if TSMMainWindow() then -- (already open: /tsm would close it)
    ClickGroupsTab()
    return true
  end
  local openTSM = SlashCmdList and SlashCmdList.TSM
  if type(openTSM) ~= "function" then return false end
  openTSM("")
  -- (TSM draws its window this frame; its tab is there to click on the next one)
  if C_Timer then
    C_Timer.After(0, function() Core.SafeCall(nil, "opening TSM's Groups page", ClickGroupsTab) end)
  else
    ClickGroupsTab()
  end
  return true
end

-- ============================================================================
-- Side panel: the window every module docks next to a TSM or Blizzard window.
-- See-through box (UI.Opacity()), a body for the module's content, and a < / > button that
-- collapses it to a thin strip. opts = { name ("RT Mat Link", for tooltips), module = M (error messages),
-- frameName = its global frame name ("RoboTools_RTMailPanel"; nil = unnamed),
-- width, stripWidth (24), collapsed = fn() -> bool, setCollapsed = fn(bool), onToggle = fn() (optional),
-- flush = true (docked on one of our own windows: right against it, no gap, square corners where they touch),
-- minHeight = the least height its content needs (docked on a shorter window it keeps that height, hung from the
-- window's top, instead of following it), hideToggle = true (no < / > tab or gear: something else opens and
-- shuts it, and shut it isn't shown at all),
-- openOptions = fn() (optional: a gear under the < / > that opens the module's options page) }.
-- panel:Dock(target, onLeft) shows it on target's right edge, or its left one (onLeft; nil hides it);
-- panel:Layout() re-applies collapsed state and opacity. Its width never changes; its corner grip (panel.grip,
-- open only) resizes the TSM window it's docked to (UI.ForwardGrip; it only shows on a TSM window), and the
-- panel follows that window's height.
-- ============================================================================

local sidePanels = {} -- every side panel made, for UI.RelayoutPanels
local DEFAULT_STRIP_WIDTH = 24 -- a collapsed side panel, unless opts.stripWidth says otherwise

-- The frame under the mouse that gets the click (newer clients have several under it: the top one)
local function MouseTopFrame()
  if GetMouseFoci then
    local frames = GetMouseFoci()
    return frames and frames[1]
  end
  return GetMouseFocus and GetMouseFocus()
end

-- Whether `frame` is `ancestor` or sits somewhere inside it
local function IsInside(frame, ancestor)
  while frame do
    if frame == ancestor then return true end
    frame = frame.GetParent and frame:GetParent() or nil
  end
  return false
end

---@param opts table
---@return table panel { win, body, toggle, Layout, Dock }
function UI.SidePanel(opts)
  local panel = { opts = opts }
  local win = CreateFrame("Frame", opts.frameName, UIParent, UI.BACKDROP_TEMPLATE)
  win:SetWidth(opts.width)
  win:EnableMouse(true) -- don't click through to the world
  win:SetToplevel(true) -- a click on it brings it to the front, like the bags' window (they can overlap)
  win:Hide()
  win:HookScript("OnShow", function() UI.BringToFront(win) end)
  -- (SetToplevel only counts a click on the panel's own empty space, not on its buttons and lists, and never one
  -- on the window it's docked on: so while it shows, a click on any part of either brings both in front)
  win:HookScript("OnShow", function()
    Core.RegisterEvent(win, "GLOBAL_MOUSE_DOWN", function()
      local target = panel.target
      if not target then return end
      local clicked = MouseTopFrame()
      if not clicked then return end
      if IsInside(clicked, win) then
        target:Raise() -- (the window it's docked on comes up with it, then the panel above that)
      elseif not IsInside(clicked, target) then
        return
      end
      UI.BringToFront(target)
      -- (the click's own raise (SetToplevel on whichever window it landed on) runs after this event and can lift
      -- that window back over the other: the bags over the groups sidebar, the TSM mail window over the RT Mail
      -- panel. So once more a frame later, after it)
      if C_Timer and C_Timer.After then
        C_Timer.After(0, Core.Guard(opts.module, "bringing a side panel and its window to the front", function()
          if panel.target == target and win:IsShown() then UI.BringToFront(target) end
        end))
      end
    end, "bringing a side panel and its window to the front")
  end)
  win:HookScript("OnHide", function() Core.UnregisterEvent(win, "GLOBAL_MOUSE_DOWN") end)
  local body = CreateFrame("Frame", nil, win) -- everything but the collapse button
  body:SetAllPoints()
  panel.win, panel.body = win, body

  -- Like TSM's windows: 6px rounded corners and no outline. While open, the toggle is a tab joined to
  -- the window's top-right (those corners square, so they read as one shape) in the same background;
  -- collapsed it sits inside the strip with no background of its own.
  local JOIN_WINDOW, JOIN_TAB = { TOPRIGHT = true }, { TOPLEFT = true, BOTTOMLEFT = true }
  -- (the same, mirrored, for a panel docked on the left: its tab is on its left edge)
  local JOIN_WINDOW_LEFT, JOIN_TAB_LEFT = { TOPLEFT = true }, { TOPRIGHT = true, BOTTOMRIGHT = true }
  -- (on the body, so it goes when the panel collapses to its strip)
  panel.grip = UI.ForwardGrip(body, function() return panel.target end,
    { module = opts.module, context = "resizing TSM's window" })

  function panel:Layout()
    local collapsed, onLeft = opts.collapsed(), panel.onLeft
    UI.ApplyCollapsed(win, body, panel.toggle, collapsed, opts.width, opts.stripWidth or DEFAULT_STRIP_WIDTH, onLeft)
    -- Square corners where the tab joins it, and (opts.flush) along the whole edge that touches the window
    -- it's docked on, so the two read as one
    panel.toggle:SetShown(not opts.hideToggle)
    local square = nil
    if not collapsed then
      square = opts.hideToggle and {} or Core.Copy(onLeft and JOIN_WINDOW_LEFT or JOIN_WINDOW)
      if opts.flush then
        -- (hung past the bottom of a shorter window, its own bottom corner on that edge stays round)
        square[onLeft and "TOPRIGHT" or "TOPLEFT"] = true
        if not panel.isTaller then square[onLeft and "BOTTOMRIGHT" or "BOTTOMLEFT"] = true end
      end
    end
    UI.WindowBox(win, square)
    -- ...and the window it's docked on squares its corners on that edge too, while the panel is open on it
    if opts.flush and panel.target then
      local joined = nil
      if not collapsed and win:IsShown() then
        local side = panel.onLeft and "LEFT" or "RIGHT"
        joined = { ["TOP" .. side] = true, ["BOTTOM" .. side] = true }
      end
      UI.JoinCorners(panel.target, joined)
    end
    UI.Box(panel.toggle, collapsed and 0 or UI.Opacity(), "background", false, SIZE.windowRadius,
      onLeft and JOIN_TAB_LEFT or JOIN_TAB)
    panel.grip:Refresh()
  end

  panel.toggle = UI.CollapseToggle(win,
    function() return (opts.collapsed() and "Expand %s Panel" or "Collapse %s Panel"):format(opts.name) end,
    function()
      opts.setCollapsed(not opts.collapsed())
      panel:Layout()
      if opts.onToggle then opts.onToggle() end
    end, opts.module)
  -- (opts.openOptions: a gear under the < / > opens the module's options page)
  if opts.openOptions then panel.gear = UI.AddOptionsGear(panel.toggle, opts.openOptions, opts.module) end

  -- Hangs the panel on its target: following the target's height, or at its own least height on a target
  -- that's shorter than its content needs (opts.minHeight)
  local watchedTargets = setmetatable({}, { __mode = "k" }) -- targets whose resizes re-fit the panel
  local function Fit()
    local target = panel.target
    if not target then return end
    local targetHeight = tonumber(target.GetHeight and target:GetHeight()) or 0
    local ownHeight = opts.minHeight and targetHeight < opts.minHeight and opts.minHeight or nil
    UI.DockRight(win, target, panel.onLeft, opts.flush, ownHeight)
    local isTaller = ownHeight ~= nil
    if isTaller ~= (panel.isTaller or false) then
      panel.isTaller = isTaller
      panel:Layout() -- (its bottom corner on the seam: round when it hangs past the window, else square)
    end
  end

  -- Back above its target, after the target was raised (see UI.BringToFront)
  function panel:Restack()
    if panel.target and win:IsShown() then Fit() end
  end

  function panel:Dock(target, onLeft)
    if opts.flush and panel.target and panel.target ~= target then UI.JoinCorners(panel.target, nil) end
    panel.target, panel.onLeft = target, onLeft and true or false
    if target then
      Theme.Refresh() -- picks up a theme switched in TSM since the last time
      Fit()
      if opts.minHeight and not watchedTargets[target] and target.HookScript then
        watchedTargets[target] = true
        target:HookScript("OnSizeChanged", Core.Guard(opts.module, "fitting its side panel", function()
          if panel.target == target and win:IsShown() then Fit() end
        end))
      end
      win:Show()
      panel:Layout()
    else
      win:Hide()
    end
  end

  sidePanels[#sidePanels + 1] = panel
  panel:Layout()
  return panel
end

-- Brings one of our windows in front of the others: all of it, children included, so two windows that overlap
-- (the bags and the mail panel at a mailbox) never draw through each other. The side panels docked on it go up
-- with it, so they stay above it. Called when a window shows; a click does the same by itself on a window set
-- SetToplevel(true).
---@param win Frame
function UI.BringToFront(win)
  win:Raise()
  for _, panel in ipairs(sidePanels) do
    if panel.target == win then panel:Restack() end
  end
end

-- After a shared look setting changed (opacity): re-apply it to every side panel
function UI.RelayoutPanels()
  for _, panel in ipairs(sidePanels) do panel:Layout() end
end

-- ============================================================================
-- Reload: every UI reload goes through UI.Reload.
-- ============================================================================

-- Reloads the UI. Right away, inside the click: the game only lets an addon reload during a real click (put
-- off even one frame, it's blocked: "Interface action failed because of an AddOn").
-- The reload is asked for first, before anything else runs: hiding a frame runs other scripts (its OnHide, a
-- tooltip closing), and the game can stop counting the click as a click after those.
-- frame (optional) = one of OUR OWN frames to hide after that (the bar or window whose button was clicked), so
-- it isn't left on screen while the game reloads. Never the game's popup: from a UI.Confirm accept, call
-- UI.Reload() with nothing. Hiding the game's popup inside its own accept gets the reload blocked too.
---@param frame Frame|nil
function UI.Reload(frame)
  ReloadUI()
  if frame and frame.Hide then frame:Hide() end
end

-- ============================================================================
-- Confirm popup: the game's yes / no box, set up once under `name`; show it with
-- StaticPopup_Show(name, textArg1, textArg2, data). text may hold %s (the text args).
-- onAccept(popup, data) runs through the error capture. opts = { accept = its button ("Accept"),
-- cancel = its other button ("Cancel"), editBox = true (a text box: popup.editBox), module = M,
-- context = what accepting does, in plain words ("deleting a backup"), window = the window it's asked from (a
-- frame, or a function that gives one; see UI.PlaceOn), atTop = true (with no window, stay at the top of the
-- screen where the game puts it, not mid-screen) }.
-- It opens centered on the window it's asked from, so the eye is already there (the game puts its popups at the
-- top of the screen, where they're easy to miss).
-- ============================================================================

-- The window a popup belongs to: `window` (a frame, or a function giving one) while it's shown; else our
-- settings window while that's open (UI.settingsWindow, made by Core/OptionsWindow.lua: every popup raised
-- from a settings page, wherever the player dragged it); else nil (the screen)
---@param window Frame|fun(): Frame|nil|nil
---@return Frame|nil
function UI.PopupOwner(window)
  if type(window) == "function" then window = window() end
  if type(window) == "table" and window.IsShown and window:IsShown() then return window end
  local settings = UI.settingsWindow
  if type(settings) == "table" and settings.IsShown and settings:IsShown() then return settings end
  return nil
end

-- Centers a popup on the window it belongs to (UI.PopupOwner), or on the screen when there's none.
-- atTop = true: with no window to belong to, it stays where the game puts a popup (top-middle) so it stands out.
---@param frame Frame
---@param window Frame|fun(): Frame|nil|nil
---@param atTop boolean|nil
function UI.PlaceOn(frame, window, atTop)
  if not (frame and frame.SetPoint) then return end
  local owner = UI.PopupOwner(window)
  if atTop and not owner then return end
  frame:ClearAllPoints()
  frame:SetPoint("CENTER", owner or UIParent, "CENTER", 0, 0)
end

---@param name string the popup's key in StaticPopupDialogs
---@param text string
---@param onAccept fun(popup: Frame, data: any)
---@param opts table|nil
---@return table dialog the StaticPopupDialogs entry
function UI.Confirm(name, text, onAccept, opts)
  opts = opts or {}
  if Core.otherCopy then return {} end -- (a second copy of the Suite leaves the first copy's popups alone)
  StaticPopupDialogs[name] = {
    text = text, button1 = opts.accept or ACCEPT, button2 = opts.cancel or CANCEL,
    timeout = 0, whileDead = true, hideOnEscape = true, hasEditBox = opts.editBox or nil,
    OnShow = function(popup)
      Core.SafeCall(opts.module, "opening a popup on its window", UI.PlaceOn, popup, opts.window, opts.atTop)
    end,
    OnAccept = function(popup, data)
      Core.SafeCall(opts.module, opts.context or "answering a popup", onAccept, popup, data)
    end,
  }
  return StaticPopupDialogs[name]
end

-- ============================================================================
-- Text popup: a small popup in the shared look that asks for one line of text (a name), in place of the game's
-- own text popup. UI.TextPopup(name, opts) makes one:
--   opts = { accept = its first button ("OK"), module = M, context = what accepting does, for error messages,
--     window = the window it's asked from (UI.PlaceOn) }
-- dialog:Ask(title, text, onAccept): shows it centered on that window with that title over the box and `text`
-- in it, selected (typing replaces it). Enter or the first button hands what was typed to onAccept(text); Esc
-- or Cancel closes it with nothing done. dialog.title / .box / .accept / .cancel are its parts.
-- ============================================================================

local TEXT_POPUP_WIDTH, TEXT_POPUP_HEIGHT = 320, 112
local TEXT_POPUP_EDGE = 12 -- the popup's edge to what's in it; also the gap between its two buttons

---@param name string the popup's global name (Esc closes windows by name)
---@param opts table|nil
---@return Frame dialog
function UI.TextPopup(name, opts)
  opts = opts or {}
  local dialog = CreateFrame("Frame", name, UIParent, UI.BACKDROP_TEMPLATE)
  dialog:SetSize(TEXT_POPUP_WIDTH, TEXT_POPUP_HEIGHT)
  dialog:SetFrameStrata("FULLSCREEN_DIALOG")
  dialog:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
  dialog:EnableMouse(true)
  dialog:Hide()
  UI.PopupBox(dialog)
  UI.CloseOnEscape(name)
  dialog.title = Theme.Text(dialog:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "title")
  dialog.title:SetPoint("TOPLEFT", dialog, "TOPLEFT", TEXT_POPUP_EDGE, -TEXT_POPUP_EDGE)
  dialog.title:SetPoint("RIGHT", dialog, "RIGHT", -TEXT_POPUP_EDGE, 0)
  dialog.title:SetJustifyH("LEFT")
  local box = CreateFrame("EditBox", nil, dialog, UI.BACKDROP_TEMPLATE)
  box:SetHeight(SIZE.tsmRow)
  box:SetAutoFocus(false)
  UI.InputBox(box)
  local font = Theme.Font("text")
  if font then box:SetFontObject(font) end
  local function PaintText() box:SetTextColor(Theme.Color("text")) end
  Theme.OnRefresh(PaintText)
  PaintText()
  box:SetTextInsets(8, 8, 0, 0)
  box:SetPoint("BOTTOMLEFT", dialog, "BOTTOMLEFT", TEXT_POPUP_EDGE, TEXT_POPUP_EDGE + SIZE.button + 8)
  box:SetPoint("RIGHT", dialog, "RIGHT", -TEXT_POPUP_EDGE, 0)
  dialog.box = box
  local function Accept()
    local text, onAccept = box:GetText() or "", dialog.onAccept
    dialog:Hide()
    if onAccept then Core.SafeCall(opts.module, opts.context or "answering a popup", onAccept, text) end
  end
  local buttonWidth = (TEXT_POPUP_WIDTH - 3 * TEXT_POPUP_EDGE) / 2
  dialog.accept = UI.Button(dialog, buttonWidth)
  dialog.accept:SetText(opts.accept or "OK")
  dialog.accept:SetPoint("BOTTOMLEFT", dialog, "BOTTOMLEFT", TEXT_POPUP_EDGE, TEXT_POPUP_EDGE)
  dialog.accept:SetScript("OnClick", Accept)
  dialog.cancel = UI.Button(dialog, buttonWidth)
  dialog.cancel:SetText(CANCEL or "Cancel")
  dialog.cancel:SetPoint("BOTTOMRIGHT", dialog, "BOTTOMRIGHT", -TEXT_POPUP_EDGE, TEXT_POPUP_EDGE)
  dialog.cancel:SetScript("OnClick", function() dialog:Hide() end)
  box:SetScript("OnEnterPressed", Accept)
  box:SetScript("OnEscapePressed", function() dialog:Hide() end)

  ---@param title string
  ---@param text string|nil what the box starts with
  ---@param onAccept fun(text: string)
  function dialog:Ask(title, text, onAccept)
    Theme.Refresh() -- picks up a theme switched in TSM since the last time
    self.onAccept = onAccept
    self.title:SetText(title)
    box:SetText(text or "")
    UI.PlaceOn(self, opts.window)
    self:Show()
    self:Raise()
    box:SetFocus()
    box:HighlightText()
    -- Again a moment later: the click that opened this can hand the focus back to what it was on, and the
    -- name should be typeable right away (Enter takes it)
    if C_Timer and C_Timer.After then
      C_Timer.After(0, function()
        if self:IsShown() and not box:HasFocus() then
          box:SetFocus()
          box:HighlightText()
        end
      end)
    end
  end
  return dialog
end

-- ============================================================================
-- Text window: a movable TSM-style window with a title, a hint line, the TSM close X, a big text box
-- (TSM's font, a thin scrollbar) and the resize grip (its size kept under its name). UI.TextWindow(name, opts)
-- makes one (Esc closes it):
--   opts = { width (620), height (420), title, hint, readOnly = true (typing puts win.text back),
--   bottom = room left under the text box for buttons (12), strata ("FULLSCREEN_DIALOG"), module = M,
--   minWidth / minHeight = the smallest a drag makes it (360 x 240) }
-- win.box is the text box, win.title / win.hint the lines on top, win.grip the grip.
-- UI.OpenCopyWindow(title, text): read-only text to select and copy (the error report, a setup export).
-- ============================================================================

local TEXT_WINDOW_WIDTH, TEXT_WINDOW_HEIGHT = 620, 420 -- unless opts.width / opts.height say otherwise
local TEXT_WINDOW_MIN_WIDTH, TEXT_WINDOW_MIN_HEIGHT = 360, 240 -- unless opts.minWidth / opts.minHeight say otherwise
local TEXT_EDGE = 12 -- a text window's margin: its edge to the title, the text box and the buttons
local TEXT_BOX_TOP = 54 -- the text box starts this far down, under the title and hint lines
---@param name string the window's global name
---@param opts table
---@return Frame win
function UI.TextWindow(name, opts)
  local width = opts.width or TEXT_WINDOW_WIDTH
  local win = CreateFrame("Frame", name, UIParent, UI.BACKDROP_TEMPLATE)
  win:SetSize(width, opts.height or TEXT_WINDOW_HEIGHT)
  win:SetPoint("CENTER")
  win:SetFrameStrata(opts.strata or "FULLSCREEN_DIALOG") -- above the options it's opened from
  win:SetToplevel(true)
  win:SetClampedToScreen(true)
  win:EnableMouse(true)
  win:SetMovable(true)
  win:RegisterForDrag("LeftButton")
  win:SetScript("OnDragStart", win.StartMoving)
  win:SetScript("OnDragStop", win.StopMovingOrSizing)
  UI.PopupBox(win)
  UI.CloseOnEscape(name)

  win.close = UI.CloseButton(win, function() win:Hide() end, opts.module)
  win.close:SetPoint("TOPRIGHT", win, "TOPRIGHT", -SIZE.pad, -SIZE.pad)
  win.title = Theme.Text(win:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "title")
  win.title:SetPoint("TOPLEFT", win, "TOPLEFT", TEXT_EDGE, -TEXT_EDGE)
  win.title:SetPoint("RIGHT", win.close, "LEFT", -SIZE.pad, 0)
  win.title:SetJustifyH("LEFT")
  win.title:SetWordWrap(false)
  win.title:SetText(opts.title or "")
  win.hint = Theme.Text(win:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  win.hint:SetPoint("TOPLEFT", win.title, "BOTTOMLEFT", 0, -6)
  win.hint:SetText(opts.hint or "")

  -- The text sits in an input-style box; it scrolls with the wheel or the thin bar
  local textFrame = CreateFrame("Frame", nil, win, UI.BACKDROP_TEMPLATE)
  textFrame:SetPoint("TOPLEFT", win, "TOPLEFT", TEXT_EDGE, -TEXT_BOX_TOP)
  textFrame:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", -TEXT_EDGE, opts.bottom or TEXT_EDGE)
  UI.InputBox(textFrame)
  local textWidth = UI.ListWidth(width - 2 * TEXT_EDGE) -- the box, minus its padding and the scrollbar
  local scroll = UI.ScrollList(textFrame, textWidth)
  scroll:SetPoint("TOPLEFT", textFrame, "TOPLEFT", SIZE.pad, -6)
  scroll:SetPoint("BOTTOMRIGHT", textFrame, "BOTTOMRIGHT", -SIZE.gutter, 6)
  -- The text box itself is what scrolls (the scroll frame's child, like the game's own scrolling text boxes):
  -- a multi-line box only draws and grows with its text there. Inside another holder frame it stays blank.
  local box = CreateFrame("EditBox", nil, scroll)
  box:SetMultiLine(true)
  box:SetAutoFocus(false)
  box:SetMaxLetters(0)
  box:SetWidth(textWidth)
  scroll:SetScrollChild(box)
  local font = Theme.Font("text")
  if font then box:SetFontObject(font) end
  local function Paint() box:SetTextColor(Theme.Color("text")) end
  Theme.OnRefresh(Paint)
  Paint()
  -- A multi-line box grows with its text: the list follows, and keeps the cursor in view while typing
  box:SetScript("OnSizeChanged", function(self)
    -- (its height is the box's own business: only the scrollbar follows)
    scroll.contentHeight = self:GetHeight() or 0
    UI.FitScrollBar(scroll)
  end)
  -- cursorY = the cursor's top edge, counted down from the top of the text (0 or negative)
  box:SetScript("OnCursorChanged", function(_, _, cursorY, _, cursorHeight)
    local bar, viewHeight = scroll.ScrollBar, scroll:GetHeight()
    if not (bar:IsShown() and type(cursorY) == "number" and type(viewHeight) == "number") then return end
    local cursorTop, cursorBottom = -cursorY, -cursorY + (cursorHeight or 0)
    local scrolled = scroll:GetVerticalScroll()
    if cursorTop < scrolled then
      bar:SetValue(cursorTop)
    elseif cursorBottom > scrolled + viewHeight then
      bar:SetValue(cursorBottom - viewHeight)
    end
  end)
  box:SetScript("OnEscapePressed", function() win:Hide() end)
  if opts.readOnly then
    box:SetScript("OnTextChanged", function(self, typedByPlayer)
      if typedByPlayer then self:SetText(win.text or "") end
    end)
  end
  -- A click anywhere in the box puts the cursor in it
  textFrame:EnableMouse(true)
  textFrame:SetScript("OnMouseDown", function() box:SetFocus() end)
  win.box, win.scroll = box, scroll

  -- The grip: the window and its text box take the new size; it opens at the size it was left at
  local function ApplySize(newWidth, newHeight)
    win:SetSize(newWidth, newHeight)
    box:SetWidth(UI.ListWidth(newWidth - 2 * TEXT_EDGE))
  end
  win.grip = UI.SavedSizeGrip(win, name, { module = opts.module, context = "resizing a text window",
    minWidth = opts.minWidth or TEXT_WINDOW_MIN_WIDTH, minHeight = opts.minHeight or TEXT_WINDOW_MIN_HEIGHT,
    defaultWidth = width, defaultHeight = opts.height or TEXT_WINDOW_HEIGHT, apply = ApplySize })
  win:HookScript("OnShow", function() ApplySize(win.grip:SavedSize()) end)
  -- (and now: a new frame counts as shown already, so the caller's first Show() runs no OnShow)
  ApplySize(win.grip:SavedSize())
  return win
end

local copyWindow
---@param title string
---@param text string
---@return Frame win
function UI.OpenCopyWindow(title, text)
  if not copyWindow then
    copyWindow = UI.TextWindow("RoboToolsCopyWindow", { hint = "Ctrl+A then Ctrl+C to copy", readOnly = true })
  end
  copyWindow.text = text
  copyWindow.title:SetText(title)
  copyWindow.box:SetText(text)
  copyWindow:Show()
  copyWindow:Raise()
  copyWindow.box:SetFocus()
  copyWindow.box:HighlightText()
  return copyWindow
end

-- ============================================================================
-- TSM group tree: a search box over your TSM groups, drawn like TSM's own tree (24px rows, 13px indents, its
-- carets and checkmark). Click a group to pick it; its caret opens and closes its subgroups; typing searches
-- every group by name (a flat list with full paths); Enter picks the first match of what's typed.
-- UI.GroupTree(parent, opts): opts = { width, maxRows (14: more scroll), module = M, context = what picking
--   does ("moving an item to a TSM group"), onPick = fn(path), onEscape = fn() (Esc in the search box; without it, Esc
--   empties the search and leaves the box, like the bags' search),
--   isChecked = fn(path) -> true for a row that gets the checkmark (default: the current group),
--   onLayout = fn(height) after every redraw (the tree is as tall as what it shows),
--   openLevels = how many levels start open (2 = the top-level groups and their subgroups; default 0),
--   groupToggle = true: each row gets the eye switch a module offers through UI.SetGroupToggle, when one does,
--   onOpenTSMGroups = fn() before the TSM Groups button (right of the search box) opens TSM's Groups page,
--   note = true: a one-line note under the search box (tree.note, dim; the caller sets its text), so the search
--     row can sit right under a title strip and still line up with a toolbar row beside it,
--   onDrop = fn(path, link): an item held on the cursor (picked up from a bag) was dropped on a group's row, by
--     letting go of the drag over it or by clicking it. The item goes back to its bag slot first. Without it,
--     rows take no drops.
--   onMoveGroup = fn(from, toParent): a group's row was dragged onto another group's row (toParent = that group)
--     or onto the "Top level" row that tops the list while it's dragged (toParent = "", the top level). Without
--     it, rows can't be dragged.
--   canMoveGroup = fn(from, toParent) -> whether the group can go there (a place that can't isn't lit). }
-- tree:Open(current) reads TSM's groups again and shows them with current's branch open, in gold (and the top
-- openLevels levels open);
-- tree:SetCurrent(path) moves the current group (gold + checkmark) and leaves the search and open groups as they
-- are; tree:Refresh() redraws; tree:Resize(width, maxHeight) gives it a new width and the most it grows to
-- (search box included; a resize grip's drag).
-- Its parts: tree.search, tree.scroll, tree.child, tree.empty. tree.rows = what's
-- shown ({ node, depth, label }), tree.rowPool = the row buttons (row.node, row.check, row.expander),
-- tree.collapsed = { [path] = true }, tree.filter = the search text.
-- UI.GroupPopup(name, opts) is a popup that asks for a group: a title, the close X and the tree.
-- ============================================================================

-- A switch for each group that one module offers every group tree that asks for it (RT Bags: show the
-- group as a section in your bags), so another module's tree can show it without the two calling each other.
-- UI.SetGroupToggle({ isOn = fn(path) -> bool, set = fn(path, on), title = its tooltip's title, tip = what it
-- does, module = M }). One at a time; nil = none.
UI.groupToggle = nil
---@param toggle table|nil
function UI.SetGroupToggle(toggle)
  UI.groupToggle = toggle
end
-- A sidebar for your TSM groups that one module offers (RT Group Picker's, beside the bags), so another module's
-- window can have a button for it without the two calling each other.
-- UI.SetGroupPanel({ toggle = fn() opens or folds it, isOpen = fn() -> whether it's open now,
-- isOnLeft = fn() -> whether it opens on the window's left, minHeight = the least height it needs (the window
-- is at least that tall while it's open, so the two bottom edges line up), module = M }). One at a time; nil = none.
UI.groupPanel = nil
---@param groupPanel table|nil
function UI.SetGroupPanel(groupPanel)
  UI.groupPanel = groupPanel
end
-- The parts of a window that aren't TSM groups, as rows one module offers for that sidebar (RT Bags:
-- Suggest and its flags, Quest, Keys, Other), each with the same eye as a group and a name the player can change.
-- UI.SetSectionList({ rows = fn() -> { { key, label, depth (0 or 1), isOn, flagKey (a row that is one of the
--   RoboTools flags: its key in Config.SOURCES) }, ... }, set = fn(key, on), rename = fn(key, label) ("" = its own
--   name back), title = the list's heading, module = M }).
-- One at a time; nil = none.
UI.sectionList = nil
---@param sectionList table|nil
function UI.SetSectionList(sectionList)
  UI.sectionList = sectionList
end

-- A window that shows the logic behind a RoboTools flag, as one module offers it (the Item Logic Editor), so
-- another module can have a button for it without the two calling each other.
-- UI.SetLogicEditor({ open = fn(flagKey) opens it on that flag, module = M }). One at a time; nil = none.
UI.logicEditor = nil
---@param logicEditor table|nil
function UI.SetLogicEditor(logicEditor)
  UI.logicEditor = logicEditor
end

-- The item a module is working on right now (RT Group Picker's sidebar: the item it's showing), for any other module
-- that wants to follow along (the Item Logic Editor's test item). UI.SetPickedItem(link) says it; UI.OnPickedItem(fn)
-- hears it: fn(link) each time a new item is picked.
local pickedItemListeners = {}
---@param link string an item link
function UI.SetPickedItem(link)
  if type(link) ~= "string" then return end
  for _, listener in ipairs(pickedItemListeners) do listener(link) end
end
---@param fn fun(link: string)
function UI.OnPickedItem(fn)
  pickedItemListeners[#pickedItemListeners + 1] = fn
end

local TREE_TOGGLE_OFF_ALPHA = 0.45 -- the eye of something that isn't shown: there, but quiet

-- Paints an eye switch's icon: lit (the accent color) while what it stands for is shown, dim while it isn't
---@param icon Texture
---@param isOn boolean
function UI.PaintEye(icon, isOn)
  UI.SetIcon(icon, "visible", isOn and "accent" or "textDim")
  icon:SetAlpha(isOn and 1 or TREE_TOGGLE_OFF_ALPHA)
end
local TREE_TOGGLE_SIZE = 16 -- the eye switch's click area (the icon itself is TSM's 14px one)
UI.EYE_SIZE = TREE_TOGGLE_SIZE
local TREE_TSM_GROUPS_WIDTH, TREE_BUTTON_GAP = 90, 4 -- the TSM Groups button right of the search box
local TREE_TOGGLE_GAP = 4 -- the eye column to the tree right of it

local TREE_INDENT, TREE_EXPANDER_WIDTH, TREE_MAX_ROWS = 13, 16, 14 -- TSM's GroupTree
local TREE_EDGE = 4 -- a top-level row's caret to the tree's left edge
local TREE_GAP = 6 -- between the search box and the tree
local TREE_NOTE_ROOM, TREE_NOTE_GAP = 16, 4 -- opts.note's line under the search box (its room, its gap above)
local TREE_SCROLLBAR_ROOM = 10 -- room on the tree's right for the thin scrollbar
local TREE_MIN_ROWS = 3 -- however small a drag makes it, the list shows this many rows

-- What follows the cursor while something is dragged in one of our own windows: a small box with a name in it
-- (ghost.text), over everything. Hidden until the drag starts; the caller moves it. (The settings pages keep their
-- own, Options.DragGhost, in their own look.)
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

local TREE_GHOST_MARGIN = 40 -- how much narrower the dragged group's ghost is than the tree
local TREE_GHOST_CURSOR_GAP = 16 -- the ghost, right of the cursor
local TREE_DROP_ALPHA = 0.3 -- the group a dragged group would land in, lit
local TREE_DROP_LEVELS_ABOVE = 5 -- frame levels above the tree's list, so the lit target is over the rows
local TREE_TOP_LEVEL_ROW = { path = "", name = "Top level", children = {}, isTopLevel = true } -- (see StartGroupDrag)

---@param parent Frame
---@param opts table
---@return Frame tree
function UI.GroupTree(parent, opts)
  local module, rowHeight = opts.module, SIZE.tsmRow
  local listWidth = opts.width - TREE_SCROLLBAR_ROOM
  local maxListHeight = (opts.maxRows or TREE_MAX_ROWS) * rowHeight
  local tree = CreateFrame("Frame", nil, parent)
  tree:SetWidth(opts.width)
  tree.rowPool, tree.rows, tree.collapsed, tree.nodes, tree.filter = {}, {}, {}, {}, ""

  local function Pick(path)
    Core.SafeCall(module, opts.context or "picking a TSM group", opts.onPick, path)
  end
  -- An item held on the cursor lands on a group's row: it goes back to its bag slot, and opts.onDrop hears
  -- which item and which group. Returns whether there was an item to drop.
  local function Drop(path)
    local link = opts.onDrop and Core.Item.CursorLink()
    if not link then return false end
    Core.Item.ClearCursor()
    Core.SafeCall(module, "dropping an item on a TSM group", opts.onDrop, path, link)
    return true
  end

  local search = UI.SearchBox(tree, { hint = "Search groups", module = module, context = "searching your groups",
    onChange = function(text)
      tree.filter = text
      tree:Refresh()
    end })
  tree.search = search
  -- TSM Groups, right of the search box: TSM's own Groups page, where groups are made, renamed and moved
  local tsmGroups = UI.Button(tree, TREE_TSM_GROUPS_WIDTH, rowHeight)
  tsmGroups:SetText("TSM Groups")
  tsmGroups:SetPoint("TOPRIGHT", tree, "TOPRIGHT", 0, 0)
  tsmGroups:SetScript("OnClick", Core.Guard(module, "opening TSM's Groups page", function()
    if opts.onOpenTSMGroups then opts.onOpenTSMGroups() end
    UI.OpenTSMGroups()
  end))
  UI.AddTip(tsmGroups, "TSM Groups", "Opens TSM's Groups page: make, rename and move your groups there.", module)
  tree.tsmGroups = tsmGroups
  search:SetPoint("TOPLEFT", tree, "TOPLEFT", 0, 0)
  search:SetPoint("TOPRIGHT", tsmGroups, "TOPLEFT", -TREE_BUTTON_GAP, 0)
  search:SetScript("OnEscapePressed", function(box)
    if opts.onEscape then
      Core.SafeCall(module, "closing the group list", opts.onEscape)
    else
      -- Like the bags' search: Esc empties the search and leaves the box (the tree shows every group again)
      box:SetSearch("")
      tree.filter = ""
      tree:Refresh()
      box:ClearFocus()
    end
  end)
  -- Enter picks the first match of what's typed. With nothing typed the first row is just the top of the
  -- whole tree, so Enter picks nothing then.
  search:SetScript("OnEnterPressed", function(box)
    if strtrim(tree.filter or "") == "" then
      box:ClearFocus()
      return
    end
    local firstMatch = tree.rows[1]
    if firstMatch then Pick(firstMatch.node.path) end
  end)

  local noteRoom = opts.note and TREE_NOTE_ROOM or 0
  if opts.note then
    tree.note = Theme.Text(tree:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
    tree.note:SetPoint("TOPLEFT", search, "BOTTOMLEFT", TREE_EDGE, -TREE_NOTE_GAP)
    tree.note:SetPoint("RIGHT", tree, "RIGHT", 0, 0)
    tree.note:SetJustifyH("LEFT")
    tree.note:SetWordWrap(false)
  end
  tree.scroll, tree.child = UI.ScrollList(tree, listWidth)
  tree.scroll:SetPoint("TOPLEFT", search, "BOTTOMLEFT", 0, -(TREE_GAP + noteRoom))
  tree.scroll:SetWidth(listWidth)
  tree.empty = Theme.Text(tree.child:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  tree.empty:SetPoint("TOPLEFT", tree.child, "TOPLEFT", 4, -6)
  tree.empty:SetWidth(listWidth - 10)
  tree.empty:SetJustifyH("LEFT")

  -- Dragging a group onto another, when opts.onMoveGroup(from, toParent) is given ("" = the top level):
  -- a ghost with the group's name follows the cursor, the group it would go inside is lit, and the "Top level"
  -- row that tops the tree for as long as the drag lasts (not for a group that's top level already) sends it to
  -- the top level. opts.canMoveGroup(from, toParent) says whether a place will do; a group never goes inside
  -- itself or where it already is.
  local dragFrom -- the path of the group being dragged, nil when none is
  if opts.onMoveGroup then
    local ghost = UI.DragGhost(opts.width - TREE_GHOST_MARGIN)
    -- The lit target is its own frame, above the rows: the rows are frames of their own (their hover fill
    -- included) and always draw over anything on tree.child itself (bundle 1 step 35)
    local highlightFrame = CreateFrame("Frame", nil, tree.child)
    highlightFrame:SetAllPoints(tree.child)
    highlightFrame:SetFrameLevel(tree.child:GetFrameLevel() + TREE_DROP_LEVELS_ABOVE)
    highlightFrame:EnableMouse(false)
    local highlight = highlightFrame:CreateTexture(nil, "OVERLAY")
    local function PaintHighlight()
      local r, g, b = Theme.Color("accent")
      highlight:SetColorTexture(r, g, b, TREE_DROP_ALPHA)
    end
    PaintHighlight()
    Theme.OnRefresh(PaintHighlight)
    highlight:Hide()
    tree.ghost, tree.dropHighlight, tree.dropHighlightFrame = ghost, highlight, highlightFrame

    local function CanMove(from, toParent)
      if toParent == from or toParent:sub(1, #from + 1) == from .. TSM.GROUP_SEPARATOR then return false end
      if toParent == TSM.ParentGroup(from) then return false end
      if not opts.canMoveGroup then return true end
      return Core.SafeCall(module, "checking where a group can go", opts.canMoveGroup, from, toParent) and true or false
    end

    -- The place under the cursor a group can be dropped: a group's path over its row (and which row), "" over
    -- the "Top level" row, nil anywhere else
    local function DropTargetAtCursor()
      local top, scale = tree.child:GetTop(), tree.child:GetEffectiveScale()
      if not (GetCursorPosition and type(top) == "number" and type(scale) == "number" and scale > 0) then
        return nil
      end
      local _, cursorY = GetCursorPosition()
      if type(cursorY) ~= "number" or not tree.scroll:IsMouseOver() then return nil end
      local index = math.floor((top - cursorY / scale) / rowHeight) + 1
      local shown = tree.rows[index]
      return shown and shown.node.path or nil, index
    end

    local updater = CreateFrame("Frame", nil, tree)
    tree.dragUpdater = updater
    updater:Hide()
    updater:SetScript("OnUpdate", Core.Guard(module, "dragging a group", function()
      if not (dragFrom and GetCursorPosition) then return end
      local cursorX, cursorY = GetCursorPosition()
      local scale = UIParent:GetEffectiveScale()
      ghost:ClearAllPoints()
      ghost:SetPoint("LEFT", UIParent, "BOTTOMLEFT", cursorX / scale + TREE_GHOST_CURSOR_GAP, cursorY / scale)
      local target, index = DropTargetAtCursor()
      if target and index and CanMove(dragFrom, target) and tree.rowPool[index] then
        highlight:ClearAllPoints()
        highlight:SetAllPoints(tree.rowPool[index])
        highlight:Show()
      else
        highlight:Hide()
      end
    end))

    local function EndGroupDrag()
      local hadTopLevelRow = tree.showTopLevelRow
      dragFrom, tree.showTopLevelRow = nil, nil
      ghost:Hide()
      highlight:Hide()
      updater:Hide()
      if hadTopLevelRow then tree:Refresh() end -- (the "Top level" row goes)
    end
    tree:HookScript("OnHide", EndGroupDrag)

    ---@param row Button the group's row
    function tree.StartGroupDrag(row)
      -- (the "Top level" row isn't a group, and an item in hand isn't one either)
      if dragFrom or not row.node or row.node.isTopLevel or Core.Item.CursorLink() then return end
      dragFrom = row.node.path
      ghost.text:SetText(TSM.FormatGroup(dragFrom))
      ghost:Show()
      updater:Show()
      -- (a top-level group has nowhere higher to go)
      if TSM.ParentGroup(dragFrom) ~= "" then
        tree.showTopLevelRow = true
        tree:Refresh()
      end
    end

    function tree.FinishGroupDrag()
      local from = dragFrom
      local target = from and DropTargetAtCursor()
      EndGroupDrag()
      if from and target and CanMove(from, target) then
        Core.SafeCall(module, opts.context or "moving a TSM group", opts.onMoveGroup, from, target)
      end
    end
  end

  -- The index-th row button, made the first time it's needed and reused after
  local function RowButton(index)
    local row = tree.rowPool[index]
    if row then return row end
    row = CreateFrame("Button", nil, tree.child)
    row:SetSize(listWidth, rowHeight)
    UI.HoverFill(row)
    row.expander = CreateFrame("Button", nil, row) -- the caret that opens / closes its subgroups
    row.expander:SetSize(TREE_EXPANDER_WIDTH, rowHeight)
    row.expander.row = row
    row.expander.texture = row.expander:CreateTexture(nil, "ARTWORK")
    row.expander.texture:SetPoint("CENTER")
    row.check = row:CreateTexture(nil, "ARTWORK")
    row.check:SetPoint("RIGHT", row, "RIGHT", -6, 0)
    UI.SetIcon(row.check, "check", "accent")
    row.text = Theme.Text(row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
    row.text:SetJustifyH("LEFT")
    row.text:SetWordWrap(false)
    row:SetScript("OnEnter", function(self) UI.SetHover(self, true) end)
    row:SetScript("OnLeave", function(self) UI.SetHover(self, false) end)
    -- (a click with an item in hand drops it here; any other click picks the group)
    row:SetScript("OnClick", function(self)
      if self.node.isTopLevel then return end -- (the drag's "Top level" row isn't a group)
      if not Drop(self.node.path) then Pick(self.node.path) end
    end)
    row:SetScript("OnReceiveDrag", function(self)
      if not self.node.isTopLevel then Drop(self.node.path) end
    end)
    if opts.onMoveGroup then -- (a drag from the row itself moves the group)
      row:RegisterForDrag("LeftButton")
      row:SetScript("OnDragStart", Core.Guard(module, "dragging a group", function(self) tree.StartGroupDrag(self) end))
      row:SetScript("OnDragStop", Core.Guard(module, "dropping a group", function() tree.FinishGroupDrag() end))
    end
    row.expander:SetScript("OnClick", Core.Guard(module, "opening a group in the list", function(self)
      local path = self.row.node.path
      tree.collapsed[path] = not tree.collapsed[path] or nil
      tree:Refresh()
    end))
    if opts.groupToggle then
      -- The eye: lit (accent) while the group is shown, dim while it isn't; a click flips it
      row.toggle = CreateFrame("Button", nil, row)
      row.toggle:SetSize(TREE_TOGGLE_SIZE, TREE_TOGGLE_SIZE)
      row.toggle:SetPoint("LEFT", row, "LEFT", TREE_EDGE, 0) -- (one column on the far left, at every depth)
      row.toggle.row = row
      row.toggle.icon = row.toggle:CreateTexture(nil, "ARTWORK")
      row.toggle.icon:SetPoint("CENTER")
      row.toggle:SetScript("OnClick", function(self)
        local toggle = UI.groupToggle
        if not toggle then return end
        local path = self.row.node.path
        local isOn = Core.SafeCall(toggle.module, "checking a group's switch", toggle.isOn, path)
        -- (the eye takes the groups under it along when the module offers that: setBranch)
        local flip = toggle.setBranch or toggle.set
        Core.SafeCall(toggle.module, toggle.title or "switching a group", flip, path, not isOn)
        tree:Refresh()
      end)
      row.toggle:SetScript("OnEnter", function(self)
        local toggle = UI.groupToggle
        if not toggle then return end
        Tooltip.Show(self, function(tooltip)
          tooltip:AddLine(toggle.title or "", Theme.Color("accent"))
          if toggle.tip then Tooltip.AddWrapped(tooltip, toggle.tip) end
        end, { module = toggle.module })
      end)
      row.toggle:SetScript("OnLeave", function() Tooltip.Hide() end)
    end
    tree.rowPool[index] = row
    return row
  end

  -- Redraws the tree for the current search and open / closed groups
  function tree:Refresh()
    local rows = TSM.GroupRows(self.nodes, self.collapsed, self.filter)
    -- (while a nested group is dragged, "Top level" tops the list: the place to drop it to take it out)
    if self.showTopLevelRow then
      table.insert(rows, 1, { node = TREE_TOP_LEVEL_ROW, depth = 0, label = TREE_TOP_LEVEL_ROW.name })
    end
    self.rows = rows
    local searching = strtrim(self.filter or "") ~= ""
    for index, shown in ipairs(rows) do -- shown = { node, depth, label }
      local node = shown.node
      local row = RowButton(index)
      row.node = node
      -- (with the eye column on the left, the tree itself starts right of it)
      local eyeRoom = (row.toggle and UI.groupToggle) and (TREE_TOGGLE_SIZE + TREE_TOGGLE_GAP) or 0
      local indent = TREE_EDGE + eyeRoom + shown.depth * TREE_INDENT
      local isTopLevelRow = node.isTopLevel
      local hasSubgroups = #node.children > 0 and not searching
      row.expander:ClearAllPoints()
      row.expander:SetPoint("LEFT", row, "LEFT", indent, 0)
      row.expander:SetShown(hasSubgroups)
      if hasSubgroups then
        UI.SetIcon(row.expander.texture, self.collapsed[node.path] and "caretRight" or "caretDown", "textDim")
      end
      local toggle = row.toggle and UI.groupToggle
      if row.toggle then
        row.toggle:SetShown(toggle ~= nil and not isTopLevelRow)
        if toggle and not isTopLevelRow then
          local isOn = Core.SafeCall(toggle.module, "checking a group's switch", toggle.isOn, node.path)
          UI.PaintEye(row.toggle.icon, isOn and true or false)
        end
      end
      row.text:ClearAllPoints()
      row.text:SetPoint("LEFT", row, "LEFT", indent + TREE_EXPANDER_WIDTH + 2, 0)
      row.text:SetPoint("RIGHT", row.check, "LEFT", -4, 0)
      row.text:SetText(shown.label)
      -- The current group and the groups above it in gold (TSM's accent), the rest in its text color
      Theme.Text(row.text, isTopLevelRow and "dim"
        or TSM.GroupContains(node, self.current) and "header" or "text")
      local checked = node.path == self.current
      if opts.isChecked then checked = opts.isChecked(node.path) and true or false end
      row.check:SetShown(checked and not isTopLevelRow)
      row:ClearAllPoints()
      row:SetPoint("TOPLEFT", self.child, "TOPLEFT", 0, -(index - 1) * rowHeight)
      row:Show()
    end
    for index = #rows + 1, #self.rowPool do self.rowPool[index]:Hide() end
    local emptyText = ""
    if #rows == 0 then
      emptyText = #self.nodes == 0 and "No TSM groups yet." or "No groups match."
    end
    self.empty:SetText(emptyText)
    local listHeight = math.min(math.max(#rows, 1) * rowHeight, maxListHeight)
    self.scroll:SetHeight(listHeight)
    UI.SetListHeight(self.scroll, self.child, #rows * rowHeight)
    local height = rowHeight + noteRoom + TREE_GAP + listHeight -- the search box, its note, the gap, the list
    self:SetHeight(height)
    if opts.onLayout then opts.onLayout(height) end
  end

  function tree:Open(current)
    self.current = current
    self.nodes = TSM.GroupTree()
    self.collapsed = TSM.CollapsedGroups(self.nodes, current, opts.openLevels)
    self.filter = ""
    search:SetSearch("")
    self:Refresh()
  end

  ---@param current string|nil the group to mark as current (nil = none)
  function tree:SetCurrent(current)
    self.current = current
    self:Refresh()
  end

  ---@param width number
  ---@param maxHeight number the whole tree's, search box included
  function tree:Resize(width, maxHeight)
    listWidth = width - TREE_SCROLLBAR_ROOM
    maxListHeight = math.max(maxHeight - rowHeight - noteRoom - TREE_GAP, TREE_MIN_ROWS * rowHeight)
    self:SetWidth(width)
    self.scroll:SetWidth(listWidth)
    self.child:SetWidth(listWidth)
    self.empty:SetWidth(listWidth - 10)
    for _, row in ipairs(self.rowPool) do row:SetWidth(listWidth) end
    self:Refresh()
  end
  return tree
end

-- The tallest a group tree gets by default (its search box and TREE_MAX_ROWS rows)
UI.GROUP_TREE_HEIGHT = SIZE.tsmRow + TREE_GAP + TREE_MAX_ROWS * SIZE.tsmRow
UI.GROUP_TREE_MIN_HEIGHT = SIZE.tsmRow + TREE_GAP + TREE_MIN_ROWS * SIZE.tsmRow
UI.GROUP_TREE_NOTE_ROOM = TREE_NOTE_ROOM -- what opts.note adds to those

-- A popup that asks for a TSM group: a title, the close X and the group tree. popup:OpenAt(anchor, current)
-- shows it under anchor (the button that asked). A pick, Esc, the X or a click anywhere else closes it.
-- opts = { title ("Pick a TSM group"), width (a side panel's), module = M, context = what picking does,
--   onPick = fn(path), isChecked = fn(path) (see UI.GroupTree), sizes = fn() -> the module's table its size
--   is kept in (under name; default UI.SavedSizes()) }. popup.tree is the tree, popup.grip its resize grip
-- (width, and the most the list grows to).
local GROUP_POPUP_EDGE = 10 -- the popup's edge to its title and tree
---@param name string the popup's global name
---@param opts table
---@return Frame popup
function UI.GroupPopup(name, opts)
  local width = opts.width or SIZE.panel
  local popup = CreateFrame("Frame", name, UIParent, UI.BACKDROP_TEMPLATE)
  popup:SetFrameStrata("FULLSCREEN_DIALOG") -- above the settings it's opened from
  popup:SetClampedToScreen(true)
  popup:EnableMouse(true)
  popup:SetWidth(width)
  popup:Hide()
  UI.PopupBox(popup)
  popup.close = UI.CloseButton(popup, function() popup:Hide() end, opts.module, "closing the group list")
  popup.close:SetPoint("TOPRIGHT", popup, "TOPRIGHT", -SIZE.pad, -SIZE.pad)
  popup.title = Theme.Text(popup:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "title")
  popup.title:SetPoint("LEFT", popup, "TOPLEFT", GROUP_POPUP_EDGE, -SIZE.pad - SIZE.button / 2) -- level with the X
  popup.title:SetPoint("RIGHT", popup.close, "LEFT", -SIZE.pad, 0)
  popup.title:SetJustifyH("LEFT")
  popup.title:SetWordWrap(false)
  popup.title:SetText(opts.title or "Pick a TSM group")
  local treeTop = SIZE.pad + SIZE.button + SIZE.pad -- the tree starts under the title's row
  popup.tree = UI.GroupTree(popup, {
    width = width - 2 * GROUP_POPUP_EDGE, module = opts.module, context = opts.context, isChecked = opts.isChecked,
    onPick = function(path)
      popup:Hide()
      opts.onPick(path)
    end,
    onEscape = function() popup:Hide() end,
    onOpenTSMGroups = function() popup:Hide() end, -- (TSM's window takes over)
    onLayout = function(treeHeight) popup:SetHeight(treeTop + treeHeight + GROUP_POPUP_EDGE) end,
  })
  popup.tree:SetPoint("TOPLEFT", popup, "TOPLEFT", GROUP_POPUP_EDGE, -treeTop)
  -- The grip: a new width, and the most the list grows to (the popup stays as tall as what it shows)
  local frameRoom = treeTop + GROUP_POPUP_EDGE -- the popup's height around its tree
  local function ApplySize(newWidth, newHeight)
    popup:SetWidth(newWidth)
    popup.tree:Resize(newWidth - 2 * GROUP_POPUP_EDGE, newHeight - frameRoom)
  end
  popup.grip = UI.SavedSizeGrip(popup, name, { module = opts.module, context = "resizing the group list",
    sizes = opts.sizes, apply = ApplySize, minWidth = SIZE.panel * 0.75,
    minHeight = frameRoom + UI.GROUP_TREE_MIN_HEIGHT,
    defaultWidth = width, defaultHeight = frameRoom + UI.GROUP_TREE_HEIGHT })
  -- (popup.anchor = the button that opened it: OpenAt sets it)
  UI.HideOnClickAway(popup, function() return popup.anchor end, "closing the group list")
  UI.CloseOnEscape(name)

  function popup:OpenAt(anchor, current)
    Theme.Refresh() -- picks up a TSM theme switch
    self.anchor = anchor
    ApplySize(self.grip:SavedSize())
    self.tree:Open(current)
    self:ClearAllPoints()
    self:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -2)
    self:Show()
    self:Raise()
  end
  return popup
end

-- ============================================================================
-- Tabs and sectioned lists
-- ============================================================================

-- Row of tabs across the top of a window. tabs = { { key, label, tip (text or function) }, ... };
-- onSelect(key) runs on a click. bar:Select(key) shows which one is open (bright box) without calling
-- onSelect. bar:SetShownTabs({ [key] = true, ... }) hides the others (nil = all shown). The shown tabs share
-- the bar's width evenly; anchor the bar's left and right edges. module = M, for error messages.
local TAB_GAP = 2 -- between two tabs
local OPEN_TAB_ALPHA, CLOSED_TAB_ALPHA = 0.9, 0.35 -- how solid the open tab's box is, and the others'
---@param parent Frame
---@param tabs { key: string, label: string, tip: string|(fun(): string)|nil }[]
---@param onSelect fun(key: string)
---@param module RoboTools.Module|nil
---@return Frame bar
function UI.TabBar(parent, tabs, onSelect, module)
  local bar = CreateFrame("Frame", nil, parent)
  bar:SetHeight(SIZE.button)
  bar.buttons = {}
  for index, tab in ipairs(tabs) do
    local button = CreateFrame("Button", nil, bar, UI.BACKDROP_TEMPLATE)
    button.key = tab.key
    button:SetHeight(SIZE.button)
    button.text = Theme.Text(button:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall"), "header")
    button.text:SetPoint("CENTER", 0, 0)
    button.text:SetText(tab.label)
    button:SetScript("OnClick", function(self)
      Core.SafeCall(module, "switching to the " .. tostring(tab.label) .. " tab", onSelect, self.key)
    end)
    button:SetScript("OnEnter", function(self)
      if not self.selected then self.text:SetTextColor(Theme.Color("text")) end
      if tab.tip then
        Tooltip.Show(self, function(tooltip)
          Tooltip.AddWrapped(tooltip, type(tab.tip) == "function" and tab.tip() or tab.tip)
        end, { module = module })
      end
    end)
    button:SetScript("OnLeave", function()
      bar:Select(bar.selected)
      Tooltip.Hide()
    end)
    bar.buttons[index] = button
  end
  -- The shown tabs share the bar's width evenly, TAB_GAP apart (bar.shownTabs = their keys; nil = all)
  local function PlaceTabs()
    local shownButtons = {}
    for _, button in ipairs(bar.buttons) do
      local isShown = bar.shownTabs == nil or bar.shownTabs[button.key] == true
      button:SetShown(isShown)
      if isShown then shownButtons[#shownButtons + 1] = button end
    end
    local barWidth, tabCount = bar:GetWidth(), #shownButtons
    if type(barWidth) ~= "number" or barWidth <= 0 or tabCount == 0 then return end
    local tabWidth = (barWidth - (tabCount - 1) * TAB_GAP) / tabCount
    for index, button in ipairs(shownButtons) do
      button:ClearAllPoints()
      button:SetPoint("TOPLEFT", bar, "TOPLEFT", (index - 1) * (tabWidth + TAB_GAP), 0)
      button:SetWidth(tabWidth)
    end
  end
  bar:SetScript("OnSizeChanged", PlaceTabs)

  ---@param shownKeys table<string, boolean>|nil
  function bar:SetShownTabs(shownKeys)
    self.shownTabs = shownKeys
    PlaceTabs()
  end

  function bar:Select(key)
    PlaceTabs() -- in case the bar got its width before OnSizeChanged was hooked
    self.selected = key
    for _, button in ipairs(self.buttons) do
      local open = button.key == key
      button.selected = open
      -- open tab: brighter box with a gold border and gold text; the others dim
      UI.Box(button, open and OPEN_TAB_ALPHA or CLOSED_TAB_ALPHA, open and "boxHigh" or "box",
        open and "accent" or "border")
      button.text:SetTextColor(Theme.Color(open and "accent" or "textDim"))
    end
  end
  Theme.OnRefresh(function() if bar.selected then bar:Select(bar.selected) end end)
  return bar
end

-- A scroll list in sections, each with a small header that hides when the section is empty.
-- list:Set(sections, emptyText) where sections = { { title, items, rowType, rowHeight, fill(row, item) }, ... };
-- createRow(rowType, child) makes a row of that type (rows are pooled per type).
-- list.footer (optional FontString on list.child) sits under the last row, or under the empty text.
-- list.scroll / list.child are the frames (anchor list.scroll); list.shown = shown rows, top to bottom.
local SECTION_HEADER_HEIGHT = 16 -- a section's title line
local SECTION_GAP = 4 -- under a section's last row
local EMPTY_LIST_HEIGHT = 20 -- the "nothing here" line, when every section is empty
local FOOTER_HEIGHT = 24 -- room for list.footer (2 lines if it wraps)
---@param parent Frame
---@param width number
---@param createRow fun(rowType: string, child: Frame): Frame
---@return table list
function UI.SectionList(parent, width, createRow)
  local scroll, child = UI.ScrollList(parent, width)
  local list = { scroll = scroll, child = child, pools = {}, headers = {}, shown = {} }
  list.empty = Theme.Text(child:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  list.empty:SetPoint("TOPLEFT", child, "TOPLEFT", 2, -4)
  list.empty:SetWidth(width - 4)
  list.empty:SetJustifyH("LEFT")

  -- The index-th section's title line, made the first time it's needed
  local function Header(index)
    local header = list.headers[index]
    if not header then
      header = Theme.Text(child:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall"), "header")
      header:SetJustifyH("LEFT")
      list.headers[index] = header
    end
    return header
  end

  function list:Set(sections, emptyText)
    local usedRows = {} -- rowType -> how many of that type's pooled rows are in use
    local y, total = 0, 0 -- how far down the next thing goes; items shown so far
    self.shown = {}
    for sectionIndex, section in ipairs(sections) do
      local header = Header(sectionIndex)
      local items = section.items or {}
      if #items > 0 then
        header:ClearAllPoints()
        header:SetPoint("TOPLEFT", child, "TOPLEFT", 2, -(y + 2))
        header:SetText(section.title)
        header:Show()
        y = y + SECTION_HEADER_HEIGHT
        local pool = self.pools[section.rowType] or {}
        self.pools[section.rowType] = pool
        for _, item in ipairs(items) do
          local poolIndex = (usedRows[section.rowType] or 0) + 1
          usedRows[section.rowType] = poolIndex
          local row = pool[poolIndex]
          if not row then
            row = createRow(section.rowType, child)
            pool[poolIndex] = row
          end
          row.data, row.section = item, section
          row:ClearAllPoints()
          row:SetPoint("TOPLEFT", child, "TOPLEFT", 0, -y)
          section.fill(row, item)
          row:Show()
          self.shown[#self.shown + 1] = row
          y = y + section.rowHeight
        end
        total = total + #items
        y = y + SECTION_GAP
      else
        header:Hide()
      end
    end
    for index = #sections + 1, #self.headers do self.headers[index]:Hide() end
    for rowType, pool in pairs(self.pools) do
      for index = (usedRows[rowType] or 0) + 1, #pool do pool[index]:Hide() end
    end
    self.empty:SetText(total == 0 and (emptyText or "") or "")
    if total == 0 then y = EMPTY_LIST_HEIGHT end
    if self.footer then
      self.footer:ClearAllPoints()
      self.footer:SetPoint("TOPLEFT", child, "TOPLEFT", 2, -(y + 2))
      y = y + FOOTER_HEIGHT
    end
    UI.SetListHeight(scroll, child, y)
    self.count = total
    return total
  end
  return list
end
