-- RoboToolsCore, front end: cursor tooltip and UI widgets (boxes, buttons, search box, lists, side panel,
-- text window, popups). Every module builds its windows from these, with colors, fonts and sizes from
-- Theme.lua, so they all look and act the same. Clicks, tooltips and window updates in these widgets run
-- through Core.SafeCall (Errors.lua), so errors land in the log.
-- Files, in load order (they all add to the one `Core.UI`):
--   UI.lua (this: the tooltip, boxes and the named looks, the button, the icon table),
--   UI/DevTooltip.lua (the dev tooltip, and the tag every builder gives its frames),
--   UI/Grips.lua (resize grips, split handle),
--   UI/Controls.lua (an icon's tint, text box, checkbox, slider, search box, scroll lists, list rows),
--   UI/Dropdown.lua (the dropdown and the list under a control), UI/Menu.lua (the right-click menu),
--   UI/Buttons.lua (icon, settings, close and glyph buttons, the click catcher),
--   UI/Panels.lua (collapse toggle, docking, TSM's windows, side panel, reload),
--   UI/Confirm.lua (the confirm popup and the dim behind it), UI/TextWindows.lua (text popup, text window),
--   UI/Offers.lua (what one module offers the others through the core),
--   UI/GroupTreeViews.lua, UI/GroupTreeDrag.lua, UI/GroupTree.lua, UI/GroupTreeRows.lua (the group tree: its view
--   rows, dragging, the tree itself, its rows), UI/GroupPopup.lua (a popup that asks for a group),
--   UI/Tabs.lua (tab bar, sectioned list).

-- Naming: a field we add to a frame that isn't ours alone (a Blizzard template's, or one a test looks at)
-- starts with "rt" (frame.rtRound), so it can't collide with the game's own fields.

local _, ns = ...
local Core = ns.Core
local Theme = Core.Theme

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
---@param role RoboTools.ColorRole|"positive"|"negative"|"warning"|nil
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

-- Gives a widget what its kind can do: every function in `methods`, under its own name. A kind of widget there are
-- many of (a group tree, a dropdown, a tab bar, a side panel) keeps its methods once, in one table, and each one made
-- gets them here.
---@param widget table a frame, or a plain table like a side panel
---@param methods table<string, function>
---@return table widget
function UI.AddMethods(widget, methods)
  for name, method in pairs(methods) do widget[name] = method end
  return widget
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

-- UI.CloseOnEscapeAlone(frame, onEscape): for a small popup that sits on top of a window (the confirm popup, the
-- right-click menu) and is NOT on the game's list. It takes the keyboard while it shows: Esc runs onEscape(frame) and
-- stops there (the window under it stays), every other key goes on to the game. Out of combat only: the game blocks
-- SetPropagateKeyboardInput in combat, so each key pressed then threw "Interface action failed because of an AddOn".
-- These frames let go of the keyboard as combat starts (PLAYER_REGEN_DISABLED comes just before the lockdown) and
-- take it back when it ends; neither keyboard call is ever made in combat. In combat Esc is the game's.
local escapeAlone = {} -- frame -> true: every frame that takes the keyboard for its own Esc

local keyboardsOn = true -- false from PLAYER_REGEN_DISABLED to PLAYER_REGEN_ENABLED

local function SetKeyboards(isOn)
  keyboardsOn = isOn
  for frame in pairs(escapeAlone) do frame:EnableKeyboard(isOn) end
end

-- (registered as the file loads, not with the first frame: a popup first made while the core hands out
-- PLAYER_REGEN_ENABLED, like the welcome put off by combat, would add a handler to the list being walked)
if not Core.otherCopy then
  Core.RegisterEvent(escapeAlone, "PLAYER_REGEN_DISABLED", function() SetKeyboards(false) end,
    "letting go of the keyboard for combat")
  Core.RegisterEvent(escapeAlone, "PLAYER_REGEN_ENABLED", function() SetKeyboards(true) end,
    "taking the keyboard back after combat")
end

---@param frame Frame
---@param onEscape fun(frame: Frame)
function UI.CloseOnEscapeAlone(frame, onEscape)
  escapeAlone[frame] = true
  -- (a frame made in combat, or as it starts, waits for combat's end)
  if keyboardsOn and not (InCombatLockdown and InCombatLockdown()) then frame:EnableKeyboard(true) end
  frame:SetScript("OnKeyDown", function(self, key)
    if key == "ESCAPE" then
      self:SetPropagateKeyboardInput(false)
      onEscape(self)
    else
      self:SetPropagateKeyboardInput(true)
    end
  end)
end

-- UI.PassMouseThrough(frame): for a small frame that sits on a row only for a hover tip of its own (a group row's
-- type icon). It takes the mouse for that tip and hands every click and the hover on to the row under it. Out of
-- combat only: the game blocks SetPropagateMouseClicks and SetPropagateMouseMotion in combat, so each row first made
-- mid-fight threw both and its icon kept the mouse to itself until a reload. A frame made in combat leaves the mouse
-- alone instead (the row under it gets everything, only the frame's own tip waits) and is set up when combat ends.
-- Call it after the frame's scripts are set, so the mouse stays off behind them.
local passThroughWaiting = {} -- the frames made in combat, waiting for it to end

local function SetPassThrough(frame)
  frame:EnableMouse(true)
  if frame.SetPropagateMouseClicks then frame:SetPropagateMouseClicks(true) end
  if frame.SetPropagateMouseMotion then frame:SetPropagateMouseMotion(true) end
end

-- (registered as the file loads, like the keyboards above: never while the core hands the event out)
if not Core.otherCopy then
  Core.RegisterEvent(passThroughWaiting, "PLAYER_REGEN_ENABLED", function()
    for index = #passThroughWaiting, 1, -1 do
      SetPassThrough(passThroughWaiting[index])
      passThroughWaiting[index] = nil
    end
  end, "giving the rows made in combat their hover tips")
end

---@param frame Frame
function UI.PassMouseThrough(frame)
  if InCombatLockdown and InCombatLockdown() then
    frame:EnableMouse(false)
    passThroughWaiting[#passThroughWaiting + 1] = frame
    return
  end
  SetPassThrough(frame)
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
    rounded.outer:SetColor(r, g, b, box.followsOpacity and UI.Opacity() or box.alpha)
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
  -- (it follows the setting live: a change redraws every window box, open or not)
  if Theme.boxes[frame] then Theme.boxes[frame].followsOpacity = true end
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

UI.FOLD_HEADER_HEIGHT = 22 -- a fold header's row
local FOLD_HEADER_EDGE, FOLD_HEADER_GAP = 6, 4 -- its arrow in from the left; the arrow to the name

-- A section header (what sits on top of a UI.SectionBox): TSM's arrow (right while folded, down while open) and the
-- section's name; a click folds or opens it. opts = { title, folded = true when it starts folded,
-- onToggle = fn(isFolded), module = M, context = what clicking does, in plain words }. header:SetFolded(isFolded)
-- paints the arrow; header.isFolded. The caller places it.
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
  UI.AddDevInfo(header, "fold header", opts.module, function()
    return { { "Folded", tostring(header.isFolded) } }
  end, opts.title)
  return header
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

local DISABLED_ALPHA = 0.45 -- how faint a disabled button is drawn

-- Flat button in the theme's colors, like TSM's: box color, 1px border, title font, brighter while
-- hovered, dim text and faint while disabled. :SetText / :GetText work as usual. Use HookScript for OnEnter /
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
    button:SetAlpha(enabled and 1 or DISABLED_ALPHA) -- (dim text alone wasn't enough: a dead button read as live)
  end
  button:SetScript("OnEnter", function() Paint(true) end)
  button:SetScript("OnLeave", function() Paint(false) end)
  button:SetScript("OnEnable", function() Paint(false) end)
  button:SetScript("OnDisable", function() Paint(false) end)
  Theme.OnRefresh(function() Paint(false) end)
  Paint(false)
  UI.AddDevInfo(button, "button", nil)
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
  sync = { 172, 186, 60, 74 }, -- TSM's circle arrow ("14x14/Reset"): a group tree's synced-with-TSM mark
}
UI.ICON_SHEET_SIZE = 256 -- (UI.SetIcon, in UI/Controls.lua, counts in it)

-- (the icon buttons, UI.SettingsButton and UI.CloseButton are in UI/Buttons.lua)
