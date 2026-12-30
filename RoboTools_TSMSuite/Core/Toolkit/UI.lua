--[[
  The UI widgets every module builds its windows from, with colors, fonts and sizes from Theme.lua. UI/ holds the rest.
  A field we add to a frame that isn't ours alone starts with "rt" (frame.rtRound), so it can't clash with the game's.
]]

local _, ns = ...
local Core = ns.Core
local Theme = Core.Theme

local UI = {}
Core.UI = UI
UI.BACKDROP_TEMPLATE = BackdropTemplateMixin and "BackdropTemplate" or nil
local SIZE = Theme.SIZE

--- Settings

-- A rounded rectangle is 4 quarter circles and 3 bands. They never overlap, so a see-through color stays even
local CIRCLE = "Interface\\CharacterFrame\\TempPortraitAlphaMask" -- a white circle, part of the game
-- Each corner: the quarter of the circle it shows, and which way x and y run from it into the frame
local CORNERS = {
  { point = "TOPLEFT", left = 0, right = 0.5, top = 0, bottom = 0.5, intoX = 1, intoY = -1 },
  { point = "TOPRIGHT", left = 0.5, right = 1, top = 0, bottom = 0.5, intoX = -1, intoY = -1 },
  { point = "BOTTOMLEFT", left = 0, right = 0.5, top = 0.5, bottom = 1, intoX = 1, intoY = 1 },
  { point = "BOTTOMRIGHT", left = 0.5, right = 1, top = 0.5, bottom = 1, intoX = -1, intoY = 1 },
}
local OUTER_SUBLEVEL, INNER_SUBLEVEL = -8, -7 -- both on the BACKGROUND layer, the outline under the fill
local SECTION_BOX_ALPHA = 0.35 -- how solid a section's box is over the window behind it

UI.FOLD_HEADER_HEIGHT = 22 -- a fold header's row
local FOLD_HEADER_EDGE, FOLD_HEADER_GAP = 6, 4 -- the arrow in from the left, and from the arrow to the name
UI.WINDOW_TITLE_MIDDLE = SIZE.windowTitle / 2 + 1 -- 1 under the strip's middle, since Montserrat sits high

-- TSM's icon sheet, used from TSM's folder, never copied. Each icon is { left, right, top, bottom } in pixels
UI.ICON_FILE = Theme.MEDIA .. "IconPack.tga"
UI.ICONS = {
  caretDown = { 40, 54, 160, 174 },
  caretRight = { 40, 54, 176, 190 },
  caretLeft = { 54, 40, 176, 190 }, -- caretRight, mirrored
  check = { 40, 54, 208, 222 },
  search = { 236, 250, 72, 86 },
  close = { 56, 70, 144, 158 },
  configure = { 56, 70, 160, 174 },
  delete = { 56, 70, 176, 190 }, -- TSM's trash can
  resize = { 188, 202, 60, 74 }, -- the corner grip on TSM's windows
  visible = { 204, 218, 76, 90 }, -- TSM's eye: a group tree's switch to show it
  sync = { 172, 186, 60, 74 }, -- TSM's circle arrow: a group tree's synced-with-TSM mark
}
UI.ICON_SHEET_SIZE = 256 -- UI.SetIcon counts in it

--- Widget helpers

--- Get a list's width inside a window, less the padding on its left and the scrollbar's room on its right
---@param width number
---@return number
function UI.GetListWidth(width)
  return width - SIZE.pad - SIZE.gutter
end

--- Give a widget every function in methods, so widgets of one kind share one table of them
---@param widget table a frame, or a plain table like a side panel
---@param methods table<string, function>
---@return table widget
function UI.AddMethods(widget, methods)
  for name, method in pairs(methods) do widget[name] = method end
  return widget
end

--- Esc and clicks elsewhere

--- Let Esc close this window the game's own way: one Esc closes every open one
---@param name string the window's global name
function UI.CloseOnEscape(name)
  if not UISpecialFrames then
    return
  end

  for _, listedName in ipairs(UISpecialFrames) do
    if listedName == name then
      return
    end
  end

  table.insert(UISpecialFrames, name)
end

--[[
  A small popup on top of a window takes the keyboard for its own Esc. The game blocks SetPropagateKeyboardInput in
  combat, and every key press then threw an error. So these frames let go of the keyboard as combat starts, just
  before the lockdown, and take it back when it ends.
]]
local escapeAloneFrames = {} -- the popups that take Esc themselves

local areKeyboardsOn = true -- false from PLAYER_REGEN_DISABLED to PLAYER_REGEN_ENABLED

--- Give those popups the keyboard, or take it away
local function SetKeyboards(isOn)
  areKeyboardsOn = isOn
  for frame in pairs(escapeAloneFrames) do frame:EnableKeyboard(isOn) end
end

-- Registered as the file loads: a popup first made inside PLAYER_REGEN_ENABLED would add to the list being walked
if not Core.otherCopy then
  Core.RegisterEvent(escapeAloneFrames, "PLAYER_REGEN_DISABLED", function()
    SetKeyboards(false)
  end, "letting go of the keyboard for combat")

  Core.RegisterEvent(escapeAloneFrames, "PLAYER_REGEN_ENABLED", function()
    SetKeyboards(true)
  end, "taking the keyboard back after combat")
end

--- Let Esc close just this popup, not the window under it. In combat Esc is the game's
---@param frame Frame
---@param onEscape fun(frame: Frame)
function UI.CloseOnEscapeAlone(frame, onEscape)
  escapeAloneFrames[frame] = true
  -- A frame made in combat, or as it starts, waits for combat's end
  if areKeyboardsOn and not (InCombatLockdown and InCombatLockdown()) then
    frame:EnableKeyboard(true)
  end

  frame:SetScript("OnKeyDown", function(self, key)
    if key == "ESCAPE" then
      self:SetPropagateKeyboardInput(false)
      onEscape(self)
    -- Every other key goes on to the game
    else
      self:SetPropagateKeyboardInput(true)
    end
  end)
end

local lists = {} -- every frame UI.HideOnClickAway was asked for: the dropdowns' lists, the pick lists, the menus

--- Hide a frame on a click anywhere but on it, or on its opener, which closes it itself
---@param frame Frame a menu or popup
---@param opener Frame|(fun(): Frame|nil)|nil
---@param context string what it does, for error messages ("closing a dropdown")
function UI.HideOnClickAway(frame, opener, context)
  lists[#lists + 1] = frame

  local function OnMouseDownElsewhere()
    local openedBy = opener
    if type(opener) == "function" then
      openedBy = opener()
    end

    if frame:IsMouseOver() or (openedBy and openedBy:IsMouseOver()) then
      return
    end

    frame:Hide()
  end

  frame:SetScript("OnShow", function()
    -- The click that opened it was already down, so only the next one counts
    Core.RegisterEvent(frame, "GLOBAL_MOUSE_DOWN", OnMouseDownElsewhere, context)
  end)

  frame:SetScript("OnHide", function()
    Core.UnregisterEvent(frame, "GLOBAL_MOUSE_DOWN")
  end)
end

--- Check if one of our lists or menus is open
---@return boolean
function UI.IsListOpen()
  for _, list in ipairs(lists) do
    if list:IsShown() then
      return true
    end
  end

  return false
end

--- Window opacity

--- Turn the Background Opacity slider's number into the fill's alpha
---@param value number|nil 0 to 1, as the slider shows it
---@return number alpha 0 to 1
function UI.CalculateOpacityAlpha(value)
  value = math.max(0, math.min(1, tonumber(value) or Core.Config.PANEL_OPACITY))
  return value ^ Core.Config.OPACITY_CURVE
end

--- Get the background alpha of every window and side panel. The Suite puts its own setting in place of this
---@return number alpha 0 to 1
function UI.GetOpacity()
  return UI.CalculateOpacityAlpha(Core.Config.PANEL_OPACITY)
end

--- Rounded boxes

local RoundRect = {}
RoundRect.__index = RoundRect

--- Make a rounded rectangle, inset this far from the frame's edges
local function CreateRoundRect(frame, sublevel, inset)
  local roundRect = setmetatable({ frame = frame, inset = inset, corners = {}, bands = {} }, RoundRect)
  for index, corner in ipairs(CORNERS) do
    local texture = frame:CreateTexture(nil, "BACKGROUND", nil, sublevel)
    texture:SetTexture(CIRCLE)
    texture:SetTexCoord(corner.left, corner.right, corner.top, corner.bottom)
    texture:SetPoint(corner.point, frame, corner.point, corner.intoX * inset, corner.intoY * inset)
    roundRect.corners[index] = texture
  end

  -- Between the top corners, between the bottom corners, and the full-width middle
  for index = 1, 3 do
    roundRect.bands[index] = frame:CreateTexture(nil, "BACKGROUND", nil, sublevel)
  end

  return roundRect
end

---@param radius number
function RoundRect:SetRadius(radius)
  if self.radius == radius then
    return
  end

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

--- Color the rectangle. The corners in self.square ({ TOPRIGHT = true }) are drawn square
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

---@param isShown boolean
function RoundRect:SetShown(isShown)
  for _, corner in ipairs(self.corners) do corner:SetShown(isShown) end
  for _, band in ipairs(self.bands) do band:SetShown(isShown) end
end

--- Get a box's square corners, with those another box is docked on right now (UI.JoinCorners)
local function GetSquareCorners(frame, box)
  if not frame.rtJoined then
    return box.square
  end

  local square = Core.Copy(box.square or {})
  for point in pairs(frame.rtJoined) do square[point] = true end
  return square
end

--- Draw or redraw a frame's box. An outline is the edge color with the fill 1px inside it
local function ApplyBox(frame, box)
  local rounded = frame.rtRound
  if not rounded then
    rounded = { outer = CreateRoundRect(frame, OUTER_SUBLEVEL, 0), inner = CreateRoundRect(frame, INNER_SUBLEVEL, 1) }
    frame.rtRound = rounded
  end

  local r, g, b = Theme.GetColor(box.fill)
  local square = GetSquareCorners(frame, box)
  rounded.outer.square, rounded.inner.square = square, square
  rounded.outer:SetRadius(box.radius)
  rounded.outer:SetShown(true)

  if not box.edge then
    local alpha = box.alpha
    if box.followsOpacity then
      alpha = UI.GetOpacity()
    end

    rounded.outer:SetColor(r, g, b, alpha)
    rounded.inner:SetShown(false)
    return
  end

  -- A state's color wins (UI.SetEdgeRole)
  if frame.rtEdgeRole then
    rounded.outer:SetColor(Theme.GetRGB(frame.rtEdgeRole))
  else
    rounded.outer:SetColor(Theme.GetColor(box.edge))
  end

  rounded.inner:SetRadius(box.radius - 1)
  rounded.inner:SetColor(r, g, b, 1) -- opaque, or the outline color would show through
  rounded.inner:SetShown(true)
end

--- Draw a frame's box again, when it has one
local function ApplyKeptBox(frame)
  local box = Theme.boxes[frame]
  if box then
    ApplyBox(frame, box)
  end
end

Theme.ApplyBoxes = function()
  for frame, box in pairs(Theme.boxes) do ApplyBox(frame, box) end
end

--[[
  Give a frame a rounded box in the theme's colors. edge = false has no outline, square keeps those corners square.
  The frame has to be made with UI.BACKDROP_TEMPLATE
]]
---@param frame Frame
---@param alpha number 0 to 1
---@param fill RoboTools.ColorRole|nil
---@param edge RoboTools.ColorRole|false|nil
---@param radius number|nil
---@param square table<string, boolean>|nil
function UI.AddBox(frame, alpha, fill, edge, radius, square)
  -- Only a frame made with the template has SetBackdrop
  if not frame.SetBackdrop then
    return
  end

  if edge == nil then
    edge = "border"
  end

  local box = {
    alpha = alpha,
    fill = fill or "background",
    edge = edge or nil,
    radius = radius or SIZE.radius,
    square = square,
  }
  Theme.boxes[frame] = box
  ApplyBox(frame, box)
end

--- Give a window its look: the player's background opacity, no outline. Use these named looks, not UI.AddBox
---@param frame Frame
---@param square table<string, boolean>|nil
function UI.AddWindowBox(frame, square)
  frame.rtWindow = true -- a preview tip sits outside this edge
  UI.AddBox(frame, UI.GetOpacity(), "background", false, SIZE.windowRadius, square)
  -- A change of the setting redraws every window box, open or not
  if Theme.boxes[frame] then
    Theme.boxes[frame].followsOpacity = true
  end
end

--- Square a box's corners where another one is docked against it, or none with nil. A redraw keeps them
---@param frame Frame
---@param corners table<string, boolean>|nil
function UI.JoinCorners(frame, corners)
  if not frame then
    return
  end

  frame.rtJoined = nil
  if corners and next(corners) then
    frame.rtJoined = corners
  end

  ApplyKeptBox(frame)
end

--- Color a box's outline by a state, or its own color again with nil. It holds through every redraw
---@param frame Frame
---@param role RoboTools.ColorRole|string|nil a theme role, or "positive" / "negative" / "warning" (Theme.GetRGB)
function UI.SetEdgeRole(frame, role)
  if not frame then
    return
  end

  frame.rtEdgeRole = role
  ApplyKeptBox(frame)
end

--- Pulses and text colors

--- Make a box's pulse: a frame that moves its outline's color while it shows
local function CreateEdgePulse(frame)
  -- A child of the box, so it runs only while the box shows
  local pulse = { driver = CreateFrame("Frame", nil, frame), clock = 0 }
  pulse.driver:SetScript("OnUpdate", function(_, elapsed)
    local box, rounded = Theme.boxes[frame], frame.rtRound
    if not (box and box.edge and rounded) then
      return
    end

    pulse.clock = (pulse.clock + (tonumber(elapsed) or 0)) % (2 * pulse.seconds)
    local share = pulse.clock / pulse.seconds -- 0 to 2: up to the role's color, then back down
    if share > 1 then
      share = 2 - share
    end

    local r, g, b = Theme.GetColor(box.edge)
    local toR, toG, toB = Theme.GetRGB(pulse.role)
    rounded.outer:SetColor(r + (toR - r) * share, g + (toG - g) * share, b + (toB - b) * share)
  end)

  return pulse
end

--- Stop a box's pulse and give its outline its own color back
local function StopEdgePulse(frame)
  local pulse = frame.rtEdgePulse
  if not pulse then
    return
  end

  pulse.driver:Hide()
  ApplyKeptBox(frame)
end

--- Pulse a box's outline from its own color to a role's and back, or stop with nil
---@param frame Frame a box with an outline (UI.AddPopupBox, UI.CreateButton)
---@param role RoboTools.ColorRole|string|nil a theme role (Theme.GetRGB), or nil to stop
---@param seconds number|nil
function UI.PulseEdge(frame, role, seconds)
  if not frame then
    return
  end

  if not role then
    StopEdgePulse(frame)
    return
  end

  local pulse = frame.rtEdgePulse
  if not pulse then
    pulse = CreateEdgePulse(frame)
    frame.rtEdgePulse = pulse
  end

  pulse.role, pulse.seconds = role, seconds or 1
  pulse.driver:Show()
end

--- Make a pulse of a frame's or texture's alpha. The caller plays and stops it, and it's nil where the client has none
---@param region Region
---@param low number
---@param high number
---@param seconds number
---@param smoothing string|nil
---@return AnimationGroup|nil
function UI.AddPulse(region, low, high, seconds, smoothing)
  local pulse = region.CreateAnimationGroup and region:CreateAnimationGroup()
  if not (pulse and pulse.CreateAnimation) then
    return nil
  end

  pulse:SetLooping("BOUNCE")
  local fade = pulse:CreateAnimation("Alpha")
  if fade then
    fade:SetFromAlpha(low)
    fade:SetToAlpha(high)
    fade:SetDuration(seconds)
    if smoothing then
      fade:SetSmoothing(smoothing)
    end
  end

  return pulse
end

--- Make one side of a glow edge, along "TOP", "BOTTOM", "LEFT" or "RIGHT"
local function CreateGlowLine(frame, side)
  local line = frame:CreateTexture(nil, "OVERLAY")
  local isFlat = side == "TOP" or side == "BOTTOM"
  local startPoint, endPoint = "TOP" .. side, "BOTTOM" .. side
  if isFlat then
    startPoint, endPoint = side .. "LEFT", side .. "RIGHT"
  end

  line:SetPoint(startPoint, frame, startPoint)
  line:SetPoint(endPoint, frame, endPoint)
  if isFlat then
    line:SetHeight(Theme.GLOW.line)
  else
    line:SetWidth(Theme.GLOW.line)
  end

  return line
end

--[[
  Add a gold edge that pulses. Give it a frame of its own, since the whole frame fades.
  When you show it, call frame:PaintEdge() and play frame.pulse, where there is one
]]
---@param frame Frame
function UI.AddGlowEdge(frame)
  frame.lines = {}

  for _, side in ipairs({ "TOP", "BOTTOM", "LEFT", "RIGHT" }) do
    frame.lines[#frame.lines + 1] = CreateGlowLine(frame, side)
  end

  frame.pulse = UI.AddPulse(frame, Theme.GLOW.alphaLow, Theme.GLOW.alphaHigh, Theme.GLOW.seconds)

  function frame:PaintEdge()
    for _, line in ipairs(self.lines) do
      line:SetColorTexture(Theme.GetColor("accent"))
    end
  end
end

--- Color a button's or text box's words by a state, or the text color again with nil. It holds through every repaint
---@param frame Button|EditBox
---@param role RoboTools.ColorRole|string|nil a theme role, or "positive" / "negative" / "warning" (Theme.GetRGB)
function UI.SetTextRole(frame, role)
  if not frame then
    return
  end

  frame.rtTextRole = role
  if frame.rtRepaint then
    frame.rtRepaint()
  end
end

--- Named looks

--- Give a frame a section's box. It has to be made with UI.BACKDROP_TEMPLATE
---@param frame Frame
function UI.AddSectionBox(frame)
  UI.AddBox(frame, SECTION_BOX_ALPHA, "box", "border")
end

--- Give a popup its look: nearly solid, with an outline
---@param frame Frame
function UI.AddPopupBox(frame)
  frame.rtWindow = true
  UI.AddBox(frame, Theme.POPUP_ALPHA, "background", "border", SIZE.windowRadius)
end

--- Give a menu its look: a popup's, with a control's smaller corners
---@param frame Frame
function UI.AddMenuBox(frame)
  UI.AddBox(frame, Theme.POPUP_ALPHA, "background", "border", SIZE.radius)
end

--- Give an input its look: the controls' color, with an outline
---@param frame Frame
function UI.AddInputBox(frame)
  UI.AddBox(frame, 1, "box", "border", SIZE.radius)
end

--- Fold headers, rows and buttons

--[[
  Make a section's header with an arrow. A click folds the section or opens it
  options.title, options.folded: its name, and true when it starts folded
  options.onToggle(isFolded): runs after a click
  options.module, options.context: for error messages
]]
---@param parent Frame
---@param options table
---@return Button header
function UI.CreateFoldHeader(parent, options)
  local header = CreateFrame("Button", nil, parent)
  header:SetHeight(UI.FOLD_HEADER_HEIGHT)

  header.caret = header:CreateTexture(nil, "ARTWORK")
  header.caret:SetPoint("LEFT", header, "LEFT", FOLD_HEADER_EDGE, 0)

  header.text = Theme.StyleText(header:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall"), "header")
  header.text:SetPoint("LEFT", header, "LEFT", FOLD_HEADER_EDGE + SIZE.icon + FOLD_HEADER_GAP, 0)
  header.text:SetPoint("RIGHT", header, "RIGHT", -FOLD_HEADER_EDGE, 0)
  header.text:SetJustifyH("LEFT")
  header.text:SetWordWrap(false)
  header.text:SetText(options.title or "")

  function header:SetFolded(isFolded)
    self.isFolded = isFolded and true or false
    UI.SetIcon(self.caret, self.isFolded and "caretRight" or "caretDown", "textDim")
  end

  header:SetScript(
    "OnClick",
    Core.Guard(options.module, options.context or "folding a section", function()
      header:SetFolded(not header.isFolded)
      if options.onToggle then
        options.onToggle(header.isFolded)
      end
    end)
  )

  header:SetScript("OnEnter", function()
    header.caret:SetVertexColor(Theme.GetColor("text"))
  end)

  header:SetScript("OnLeave", function()
    header.caret:SetVertexColor(Theme.GetColor("textDim"))
  end)

  UI.AddTip(
    header,
    { kind = "reveal", reveals = header.text, module = options.module, context = "showing a section's full name" }
  )
  header:SetFolded(options.folded)
  UI.AddDevInfo(header, "fold header", options.module, function()
    return { { "Folded", tostring(header.isFolded) } }
  end, options.title)

  return header
end

--- Give a row a hover fill. Call UI.SetHover from its OnEnter and OnLeave
---@param row Frame
---@return Texture
function UI.AddHoverFill(row)
  local fill = row:CreateTexture(nil, "BACKGROUND")
  fill:SetAllPoints()
  fill:Hide()
  row.hoverFill = fill
  return fill
end

---@param row Frame a row UI.AddHoverFill was called on
---@param isHovered boolean
function UI.SetHover(row, isHovered)
  -- Read each time, so it follows the theme
  if isHovered then
    row.hoverFill:SetColorTexture(Theme.GetColor("boxHigh"))
  end
  row.hoverFill:SetShown(isHovered and true or false)
end

--- Make a flat button in the theme's colors. Use HookScript for OnEnter and OnLeave, or the hover look is lost
---@param parent Frame
---@param width number
---@param height number|nil
---@param template string|nil
---@return Button
function UI.CreateButton(parent, width, height, template)
  local templates = UI.BACKDROP_TEMPLATE
  -- An extra Blizzard template, like one with a secure click script of its own
  if template then
    templates = templates and (templates .. "," .. template) or template
  end

  local button = CreateFrame("Button", nil, parent, templates)
  button:SetSize(width, height or SIZE.button)

  local label = button:CreateFontString(nil, "ARTWORK")
  Theme.StyleText(label, "title")
  label:SetPoint("CENTER", 0, 0)
  button:SetFontString(label)
  button.label = label

  local function Paint(isHovered)
    local isEnabled = button:IsEnabled()
    local fill, textRole, alpha = "box", "textDim", Theme.DISABLED_ALPHA
    if isEnabled then
      textRole, alpha = button.rtTextRole or "text", 1
      if isHovered then
        fill = "boxHigh"
      end
    end

    UI.AddBox(button, 1, fill, "border")
    label:SetTextColor(Theme.GetRGB(textRole))
    button:SetAlpha(alpha)
  end

  button.rtRepaint = function() Paint(false) end
  button:SetScript("OnEnter", function() Paint(true) end)
  button:SetScript("OnLeave", function() Paint(false) end)
  button:SetScript("OnEnable", function() Paint(false) end)
  button:SetScript("OnDisable", function() Paint(false) end)
  Theme.OnRefresh(function() Paint(false) end)
  Paint(false)
  UI.AddDevInfo(button, "button", nil)
  return button
end

--- Window titles

--- Place a window's name in its title strip. It gets no reveal, whose hover frame could take the window's drag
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
