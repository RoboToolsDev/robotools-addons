-- RoboToolsCore, front end: cursor tooltip and UI widgets (boxes, buttons, search box, lists, side panel,
-- text window, popups). Every module builds its windows from these, with colors, fonts and sizes from
-- Theme.lua, so they all look and act the same. Clicks, tooltips and window updates in these widgets run
-- through Core.SafeCall (Errors.lua), so errors land in the log.

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

-- ============================================================================
-- Tooltip at the cursor. Show() remembers the owner and redraws while it still owns
-- GameTooltip: on Shift/Ctrl/Alt changes (modifier = true) and when item info arrives
-- (items = true). The events are only registered while such a tooltip is up.
-- ============================================================================

local Tooltip = {}
Core.Tooltip = Tooltip
local ttOwner, ttBuild, ttOpts

local function DrawTooltip()
  GameTooltip:SetOwner(ttOwner, "ANCHOR_CURSOR")
  Core.SafeCall(ttOpts.module, ttOpts.context or "showing a tooltip", ttBuild, GameTooltip)
  GameTooltip:Show()
end

local function StopTooltipEvents()
  Core.UnregisterEvent(Tooltip, "MODIFIER_STATE_CHANGED")
  Core.UnregisterEvent(Tooltip, "GET_ITEM_INFO_RECEIVED")
end

local function OnTooltipEvent()
  if not ttOwner then return end
  if not GameTooltip:IsOwned(ttOwner) then
    ttOwner, ttBuild = nil, nil
    StopTooltipEvents()
    return
  end
  DrawTooltip()
end

-- build(tooltip) adds the lines; opts = { modifier = true, items = true, module = M (for error messages),
-- context = "previewing a craft's message" (default "showing a tooltip") }
---@param owner Frame
---@param build fun(tooltip: GameTooltip)
---@param opts table|nil
function Tooltip.Show(owner, build, opts)
  ttOwner, ttBuild, ttOpts = owner, build, opts or {}
  StopTooltipEvents()
  DrawTooltip()
  if ttOpts.modifier then Core.RegisterEvent(Tooltip, "MODIFIER_STATE_CHANGED", OnTooltipEvent) end
  if ttOpts.items then Core.RegisterEvent(Tooltip, "GET_ITEM_INFO_RECEIVED", OnTooltipEvent) end
end

-- Redraw now (after a click changed what it says), if owner's tooltip is still up
---@param owner Frame
function Tooltip.Refresh(owner)
  if ttOwner == owner and GameTooltip:IsOwned(owner) then DrawTooltip() end
end

-- Hides the tooltip, whoever's it is
function Tooltip.Hide()
  ttOwner, ttBuild = nil, nil
  StopTooltipEvents()
  GameTooltip_Hide()
end

-- ============================================================================
-- UI widgets
-- ============================================================================

local UI = {}
Core.UI = UI
UI.BACKDROP_TEMPLATE = BackdropTemplateMixin and "BackdropTemplate" or nil
local Theme = Core.Theme
local SIZE = Theme.SIZE

-- The width a list gets inside a window `width` wide: padding on the left, the scrollbar's gutter on the right
---@param width number
---@return number
function UI.ListWidth(width)
  return width - SIZE.pad - SIZE.gutter
end

-- ============================================================================
-- Esc. UI.CloseOnEscape(name): Esc closes that named window (the game's own list of such windows).
-- UI.EscapeFirst(frame, name): a popup that sits on top of our other windows (the group picker). While it's
-- shown, our other windows come off the game's list, so the first Esc closes only the popup and the next
-- one the windows under it. They go back on the list the moment it hides. Call it after the popup's own
-- SetScript("OnShow" / "OnHide") calls, since it hooks them.
-- ============================================================================

local escNames, escFirst = {}, {} -- every window name of ours on the list; the popups that close first
local escFirstShown = 0

local function EscListed(name)
  for i, n in ipairs(UISpecialFrames) do
    if n == name then return i end
  end
end

-- Puts our windows on (or takes them off) the game's Esc list, to match whether a close-first popup is up
local function SyncEscList()
  for name in pairs(escNames) do
    local wanted = escFirstShown == 0 or escFirst[name] == true
    local at = EscListed(name)
    if wanted and not at then
      table.insert(UISpecialFrames, name)
    elseif not wanted and at then
      table.remove(UISpecialFrames, at)
    end
  end
end

---@param name string the window's global name
function UI.CloseOnEscape(name)
  if not UISpecialFrames then return end
  escNames[name] = true
  SyncEscList()
end

local escFirstHidAt -- GetTime() when a close-first popup last hid

-- True while a close-first popup is up, or it closed this very frame (the same Esc press). Esc also runs the
-- game's "close all bags", so windows that close on that (our bags) ask this first and stay open.
---@return boolean
function UI.EscapeFirstBusy()
  if escFirstShown > 0 then return true end
  return escFirstHidAt ~= nil and GetTime ~= nil and GetTime() == escFirstHidAt
end

---@param frame Frame the popup
---@param name string its global name
function UI.EscapeFirst(frame, name)
  if not UISpecialFrames then return end
  escFirst[name] = true
  UI.CloseOnEscape(name)
  local shown = false -- (counted once per show, whatever order the game fires things in)
  local function Set(now)
    if now == shown then return end
    shown = now
    escFirstShown = escFirstShown + (now and 1 or -1)
    if now then
      SyncEscList()
      return
    end
    if GetTime then escFirstHidAt = GetTime() end
    -- Our windows go back on the list next frame, not now: the popup is usually closing because the game is
    -- going through that same list for this Esc press, and it would close them in the same pass.
    if C_Timer then C_Timer.After(0, SyncEscList) else SyncEscList() end
  end
  frame:HookScript("OnShow", function() Set(true) end)
  frame:HookScript("OnHide", function() Set(false) end)
  if frame:IsShown() then Set(true) end
end

-- Background opacity for every side panel. The Suite points this at its setting.
---@return number alpha 0 to 1
function UI.Opacity()
  return Core.Config.PANEL_OPACITY
end

-- A filled rounded rectangle on f's BACKGROUND layer, `inset` from f's edges, like TSM's rounded boxes.
-- WoW has no rounded-rect texture, so it's 4 quarter-circle corners and 3 bands that never overlap (a
-- see-through color stays even). rr:SetRadius(r), rr:SetColor(r, g, b, a), rr:SetShown(v).
local CIRCLE = "Interface\\CharacterFrame\\TempPortraitAlphaMask" -- a white circle, part of the game
local CORNERS = { -- point, texcoords of that quarter of the circle, x / y direction into the frame
  { "TOPLEFT", 0, 0.5, 0, 0.5, 1, -1 }, { "TOPRIGHT", 0.5, 1, 0, 0.5, -1, -1 },
  { "BOTTOMLEFT", 0, 0.5, 0.5, 1, 1, 1 }, { "BOTTOMRIGHT", 0.5, 1, 0.5, 1, -1, 1 },
}

local RoundRect = {}
RoundRect.__index = RoundRect

local function NewRoundRect(f, sublevel, inset)
  local rr = setmetatable({ f = f, inset = inset, corners = {}, bands = {} }, RoundRect)
  for i, c in ipairs(CORNERS) do
    local t = f:CreateTexture(nil, "BACKGROUND", nil, sublevel)
    t:SetTexture(CIRCLE)
    t:SetTexCoord(c[2], c[3], c[4], c[5])
    t:SetPoint(c[1], f, c[1], c[6] * inset, c[7] * inset)
    rr.corners[i] = t
  end
  for i = 1, 3 do rr.bands[i] = f:CreateTexture(nil, "BACKGROUND", nil, sublevel) end
  return rr
end

---@param r number
function RoundRect:SetRadius(r)
  if self.radius == r then return end
  self.radius = r
  local f, i = self.f, self.inset
  for _, t in ipairs(self.corners) do t:SetSize(r, r) end
  local top, bottom, middle = self.bands[1], self.bands[2], self.bands[3]
  top:ClearAllPoints()
  top:SetPoint("TOPLEFT", f, "TOPLEFT", i + r, -i)
  top:SetPoint("BOTTOMRIGHT", f, "TOPRIGHT", -i - r, -i - r)
  bottom:ClearAllPoints()
  bottom:SetPoint("TOPLEFT", f, "BOTTOMLEFT", i + r, i + r)
  bottom:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -i - r, i)
  middle:ClearAllPoints()
  middle:SetPoint("TOPLEFT", f, "TOPLEFT", i, -i - r)
  middle:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -i, i + r)
end

-- self.square = { TOPRIGHT = true, ... }: those corners are drawn square (where two boxes join)
---@param r number
---@param g number
---@param b number
---@param a number|nil
function RoundRect:SetColor(r, g, b, a)
  for i, t in ipairs(self.corners) do
    local c = CORNERS[i]
    if self.square and self.square[c[1]] then
      t:SetVertexColor(1, 1, 1, 1)
      t:SetColorTexture(r, g, b, a)
    else
      t:SetTexture(CIRCLE)
      t:SetTexCoord(c[2], c[3], c[4], c[5])
      t:SetVertexColor(r, g, b, a)
    end
  end
  for _, t in ipairs(self.bands) do t:SetColorTexture(r, g, b, a) end
end

---@param shown boolean
function RoundRect:SetShown(shown)
  for _, t in ipairs(self.corners) do t:SetShown(shown) end
  for _, t in ipairs(self.bands) do t:SetShown(shown) end
end

local function ApplyBox(f, box)
  local rr = f.rtRound
  if not rr then
    rr = { outer = NewRoundRect(f, -8, 0), inner = NewRoundRect(f, -7, 1) }
    f.rtRound = rr
  end
  local r, g, b = Theme.Color(box.fill)
  rr.outer.square, rr.inner.square = box.square, box.square
  rr.outer:SetRadius(box.radius)
  rr.outer:SetShown(true)
  if box.edge then -- a 1px rounded outline: the edge color, with the fill drawn 1px inside it
    rr.outer:SetColor(Theme.Color(box.edge))
    rr.inner:SetRadius(box.radius - 1)
    rr.inner:SetColor(r, g, b, 1) -- opaque, or the outline color would show through
    rr.inner:SetShown(true)
  else
    rr.outer:SetColor(r, g, b, box.alpha)
    rr.inner:SetShown(false)
  end
end
Theme.ApplyBoxes = function()
  for f, box in pairs(Theme.boxes) do ApplyBox(f, box) end
end

-- A box in the theme's look: TSM-style rounded corners (radius, default 4) filled with the theme's
-- `fill` color (default the window background) at `alpha`, with a 1px rounded outline in `edge` (default
-- the border color; false = no outline, like TSM's windows). square = { TOPRIGHT = true, ... } keeps those
-- corners square (where two boxes join). Follows theme changes (Core.Theme.Refresh).
---@param f Frame
---@param alpha number 0 to 1
---@param fill RoboTools.ColorRole|nil
---@param edge RoboTools.ColorRole|false|nil
---@param radius number|nil
---@param square table<string, boolean>|nil
function UI.Box(f, alpha, fill, edge, radius, square)
  if not f.SetBackdrop then return end
  if edge == nil then edge = "border" end
  local box = {
    alpha = alpha, fill = fill or "bg", edge = edge or nil, radius = radius or SIZE.radius, square = square,
  }
  Theme.boxes[f] = box
  ApplyBox(f, box)
end

-- The named looks, so every window of a kind matches (use these, not UI.Box with your own numbers):
-- A window (a side panel, the bags): the player's Window background opacity, no outline, like TSM's windows.
-- square = the corners to keep square where another box joins it.
---@param f Frame
---@param square table<string, boolean>|nil
function UI.WindowBox(f, square)
  UI.Box(f, UI.Opacity(), "bg", false, SIZE.windowRadius, square)
end

-- A popup over the game (the group picker, text windows, small info boxes): nearly solid, outlined
---@param f Frame
function UI.PopupBox(f)
  UI.Box(f, Theme.POPUP_ALPHA, "bg", "border", SIZE.windowRadius)
end

-- A menu that drops out of a control: like a popup, with a control's smaller corners
---@param f Frame
function UI.MenuBox(f)
  UI.Box(f, Theme.POPUP_ALPHA, "bg", "border", SIZE.radius)
end

-- An input (a search box, the box around editable text): the control color, outlined
---@param f Frame
function UI.InputBox(f)
  UI.Box(f, 1, "box", "border", SIZE.radius)
end

-- A row's hover highlight: a fill in the theme's hover color behind its text, like TSM's lists. Make it
-- once (row.hl), then UI.SetHover(row, true / false) from the row's OnEnter / OnLeave.
---@param row Frame
---@return Texture
function UI.HoverFill(row)
  local hl = row:CreateTexture(nil, "BACKGROUND")
  hl:SetAllPoints()
  hl:Hide()
  row.hl = hl
  return hl
end

---@param row Frame a row UI.HoverFill was called on
---@param on boolean
function UI.SetHover(row, on)
  if on then row.hl:SetColorTexture(Theme.Color("boxHigh")) end -- read each time, so it follows the theme
  row.hl:SetShown(on and true or false)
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
  local b = CreateFrame("Button", nil, parent, templates)
  b:SetSize(width, height or SIZE.button)
  local label = b:CreateFontString(nil, "ARTWORK")
  Theme.Text(label, "title")
  label:SetPoint("CENTER", 0, 0)
  b:SetFontString(label)
  b.label = label
  local function Paint(hover)
    local enabled = b:IsEnabled()
    UI.Box(b, 1, hover and enabled and "boxHigh" or "box", "border")
    label:SetTextColor(Theme.Color(enabled and "text" or "textDim"))
  end
  b:SetScript("OnEnter", function() Paint(true) end)
  b:SetScript("OnLeave", function() Paint(false) end)
  b:SetScript("OnEnable", function() Paint(false) end)
  b:SetScript("OnDisable", function() Paint(false) end)
  Theme.OnRefresh(function() Paint(false) end)
  Paint(false)
  return b
end

-- TSM's icon sheet (LibTSMApp Config/TexturePacks.lua, 14x14 icons): used from TSM's folder, never copied
UI.ICON_FILE = Theme.MEDIA .. "IconPack.tga"
UI.ICONS = { -- name = { left, right, top, bottom } in pixels on the 256x256 sheet
  caretDown = { 40, 54, 160, 174 },
  caretRight = { 40, 54, 176, 190 },
  check = { 40, 54, 208, 222 },
  search = { 236, 250, 72, 86 },
  close = { 56, 70, 144, 158 },
  configure = { 56, 70, 160, 174 },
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
  local b = UI.Button(parent, size, size)
  b.icon = b:CreateTexture(nil, "ARTWORK")
  b.icon:SetPoint("CENTER")
  UI.SetIcon(b.icon, icon, "textDim")
  b:HookScript("OnEnter", function(self)
    self.icon:SetVertexColor(Theme.Color("text"))
    if tip then
      Core.Tooltip.Show(self, function(tt)
        tt:AddLine(tip, Theme.Color("accent"))
        local r, g, bl = Theme.Color("text")
        if tipText then tt:AddLine(tipText, r, g, bl, true) end
      end, { module = module })
    end
  end)
  b:HookScript("OnLeave", function(self)
    self.icon:SetVertexColor(Theme.Color("textDim"))
    if tip then Core.Tooltip.Hide() end
  end)
  return b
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
  local b = UI.IconButton(parent, size or SIZE.button, "close", nil, nil, module)
  b:SetScript("OnClick", function() Core.SafeCall(module, context or "closing its window", onClose) end)
  return b
end

-- One of TSM's icons on a texture, tinted in a theme role (default "text"), and re-tinted when the theme
-- changes (Core.Theme.Refresh). tex.icon = the icon's name.
local icons = setmetatable({}, { __mode = "k" }) -- texture -> its role
---@param tex Texture
---@param name string a UI.ICONS name
---@param role RoboTools.ColorRole|nil
function UI.SetIcon(tex, name, role)
  local c = UI.ICONS[name]
  tex:SetTexture(UI.ICON_FILE)
  local sheet = ICON_SHEET_SIZE
  tex:SetTexCoord(c[1] / sheet, c[2] / sheet, c[3] / sheet, c[4] / sheet)
  tex:SetSize(SIZE.icon, SIZE.icon)
  tex.icon = name
  icons[tex] = role or "text"
  tex:SetVertexColor(Theme.Color(icons[tex]))
end
Theme.OnRefresh(function()
  for tex, role in pairs(icons) do tex:SetVertexColor(Theme.Color(role)) end
end)

-- A TSM-style pick-one dropdown: a box showing the choice with TSM's caret; click opens a list under it
-- (TSM's checkmark on the choice). A pick, a click anywhere else, or hiding the box closes it.
-- opts = { width, items = { { key, label }, ... }, get = fn() -> key, set = fn(key), module, context }.
-- Returns the box; box:Refresh() redraws the shown choice, box.menu is the list, box:Pick(key) picks.
local DD_ROW_H = SIZE.button
---@param parent Frame
---@param opts table
---@return Button
function UI.Dropdown(parent, opts)
  local dd = UI.Button(parent, opts.width or 120)
  dd.items = opts.items
  dd.label:ClearAllPoints()
  dd.label:SetPoint("LEFT", dd, "LEFT", 8, 0)
  dd.label:SetPoint("RIGHT", dd, "RIGHT", -24, 0)
  dd.label:SetJustifyH("LEFT")
  dd.caret = dd:CreateTexture(nil, "ARTWORK")
  dd.caret:SetPoint("RIGHT", dd, "RIGHT", -6, 0)
  UI.SetIcon(dd.caret, "caretDown", "textDim")

  local menu = CreateFrame("Frame", nil, dd, UI.BACKDROP_TEMPLATE)
  dd.menu = menu
  menu:SetFrameStrata("FULLSCREEN_DIALOG")
  menu:SetPoint("TOPLEFT", dd, "BOTTOMLEFT", 0, -2)
  menu:SetPoint("TOPRIGHT", dd, "BOTTOMRIGHT", 0, -2)
  menu:SetHeight(#opts.items * DD_ROW_H + 8)
  menu:EnableMouse(true)
  menu:Hide()
  UI.MenuBox(menu)
  menu.rows = {}
  for i, item in ipairs(opts.items) do
    local row = CreateFrame("Button", nil, menu)
    row:SetHeight(DD_ROW_H)
    row:SetPoint("TOPLEFT", menu, "TOPLEFT", 4, -4 - (i - 1) * DD_ROW_H)
    row:SetPoint("TOPRIGHT", menu, "TOPRIGHT", -4, -4 - (i - 1) * DD_ROW_H)
    row.key = item.key
    UI.HoverFill(row)
    row.text = Theme.Text(row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
    row.text:SetPoint("LEFT", row, "LEFT", 6, 0)
    row.text:SetText(item.label)
    row.check = row:CreateTexture(nil, "ARTWORK")
    row.check:SetPoint("RIGHT", row, "RIGHT", -4, 0)
    UI.SetIcon(row.check, "check", "accent")
    row:SetScript("OnEnter", function(self) UI.SetHover(self, true) end)
    row:SetScript("OnLeave", function(self) UI.SetHover(self, false) end)
    row:SetScript("OnClick", function(self) dd:Pick(self.key) end)
    menu.rows[i] = row
  end

  function dd:Refresh()
    local current = opts.get()
    for _, item in ipairs(opts.items) do
      if item.key == current then self:SetText(item.label) end
    end
    for _, row in ipairs(menu.rows) do row.check:SetShown(row.key == current) end
  end
  function dd:Pick(key)
    menu:Hide()
    Core.SafeCall(opts.module, opts.context or "picking from a list", opts.set, key)
    self:Refresh()
  end
  local function Close() menu:Hide() end
  menu:SetScript("OnShow", function()
    -- A click anywhere else closes it (the click that opened it was already down)
    Core.RegisterEvent(menu, "GLOBAL_MOUSE_DOWN", function()
      if not (menu:IsMouseOver() or dd:IsMouseOver()) then Close() end
    end, "closing a dropdown")
  end)
  menu:SetScript("OnHide", function() Core.UnregisterEvent(menu, "GLOBAL_MOUSE_DOWN") end)
  dd:SetScript("OnClick", function()
    if menu:IsShown() then Close() else dd:Refresh() menu:Show() end
  end)
  dd:SetScript("OnHide", Close)
  dd:Refresh()
  return dd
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
  local box = CreateFrame("EditBox", nil, parent, UI.BACKDROP_TEMPLATE)
  box:SetHeight(SIZE.tsmRow)
  box:SetAutoFocus(false) -- typing only goes here after you click it, so movement keys keep working
  UI.InputBox(box)
  local font = Theme.Font("text")
  if font then box:SetFontObject(font) end
  local function Paint() box:SetTextColor(Theme.Color("text")) end
  Theme.OnRefresh(Paint)
  Paint()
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
  clear.tex = clear:CreateTexture(nil, "ARTWORK")
  clear.tex:SetPoint("CENTER")
  UI.SetIcon(clear.tex, "close", "textDim")
  clear:Hide()
  box.clear = clear

  local function Sync() -- the hint shows while it's empty, the x while it isn't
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
    Sync()
  end
  box:SetScript("OnTextChanged", function(_, user)
    Sync()
    if user then Changed() end
  end)
  box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
  clear:SetScript("OnClick", function()
    box:SetSearch("")
    Changed()
  end)
  return box
end

-- Scrollbar only when the list (scroll.contentH) is taller than the space it has, with a thumb as long
-- as the share of the list you can see. Checked on every list update and whenever the scroll area
-- resizes or shows. Height 0 = not laid out yet; OnSizeChanged rechecks.
---@param sf ScrollFrame one made by UI.ScrollList
function UI.FitScrollBar(sf)
  local sb, h = sf.ScrollBar, sf:GetHeight()
  if type(sb) ~= "table" or type(h) ~= "number" or h <= 0 then return end
  local content = sf.contentH or 0
  local overflow = content > h + 1
  sb:SetShown(overflow)
  if not overflow then
    sf:SetVerticalScroll(0)
    return
  end
  local range = content - h
  sb:SetMinMaxValues(0, range)
  if sb.thumb then sb.thumb:SetHeight(math.max(20, h * h / content)) end
  local v = sb:GetValue()
  if type(v) == "number" and v > range then sb:SetValue(range) end
end

local SCROLLBAR_WIDTH, SCROLL_STEP = 4, 40 -- like TSM's: a 4px thumb, no track or arrows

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
  bar:SetHitRectInsets(-6, -6, 0, 0) -- easier to grab than 4px
  bar:SetValueStep(1)
  if bar.SetObeyStepOnDrag then bar:SetObeyStepOnDrag(true) end
  local thumb = bar:CreateTexture(nil, "OVERLAY")
  thumb:SetSize(SCROLLBAR_WIDTH, 20)
  bar:SetThumbTexture(thumb)
  bar.thumb = thumb
  local function Paint(hover)
    thumb:SetColorTexture(Theme.Color(hover and "textDim" or "outline"))
  end
  bar:SetScript("OnEnter", function() Paint(true) end)
  bar:SetScript("OnLeave", function() Paint(false) end)
  bar:SetScript("OnValueChanged", function(_, v) scroll:SetVerticalScroll(v) end)
  Theme.OnRefresh(function() Paint(false) end)
  Paint(false)
  bar:Hide()
  scroll.ScrollBar = bar

  scroll:EnableMouseWheel(true)
  scroll:SetScript("OnMouseWheel", function(self, delta)
    local sb = self.ScrollBar
    if not sb:IsShown() then return end
    local _, max = sb:GetMinMaxValues()
    sb:SetValue(math.min(math.max(sb:GetValue() - delta * SCROLL_STEP, 0), max or 0))
  end)
  scroll:HookScript("OnSizeChanged", UI.FitScrollBar)
  scroll:HookScript("OnShow", UI.FitScrollBar)
  return scroll, child
end

-- Content height of a list, then show or hide its scrollbar
---@param scroll ScrollFrame
---@param child Frame
---@param h number
function UI.SetListHeight(scroll, child, h)
  child:SetHeight(math.max(h, 1))
  scroll.contentH = h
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
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(size, size)
  b.glyph = Theme.Text(b:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge"), "action")
  b.glyph:SetPoint("CENTER", 0, 1)
  b:SetScript("OnEnter", function(self)
    self.glyph:SetTextColor(Theme.Color("text"))
    if tipText then
      Tooltip.Show(self, function(tt)
        local r, g, bl = Theme.Color("text")
        tt:AddLine(tipText(self), r, g, bl, true)
      end, { module = module })
    end
  end)
  b:SetScript("OnLeave", function(self)
    Theme.Text(self.glyph, "action")
    Tooltip.Hide()
  end)
  return b
end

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
    if self.hl then UI.SetHover(self, true) end
    if self.onEnter then self.onEnter(self) end
  end)
  row:SetScript("OnLeave", function(self)
    if self.hl then UI.SetHover(self, false) end
    if self.onLeave then self.onLeave(self) end
  end)
  row.icon = row:CreateTexture(nil, "ARTWORK")
  row.icon:SetSize(16, 16)
  if opts.action then
    row.action = UI.GlyphButton(row, 18, opts.actionTip, opts.module)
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
local TOGGLE_W, TOGGLE_H = 18, 40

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
  toggle:SetSize(TOGGLE_W, TOGGLE_H) -- placed by UI.ApplyCollapsed
  toggle.glyph = Theme.Text(toggle:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge"), "glyph")
  toggle.glyph:SetPoint("CENTER", 0, 0)
  toggle:SetScript("OnClick", function(self)
    Core.SafeCall(module, "collapsing or expanding its window", onClick, self)
    Tooltip.Refresh(self)
  end)
  toggle:SetScript("OnEnter", function(self)
    self.glyph:SetTextColor(Theme.Color("accent"))
    Tooltip.Show(self, function(tt) tt:AddLine(tipText(), Theme.Color("accent")) end, { module = module })
  end)
  toggle:SetScript("OnLeave", function(self)
    Theme.Text(self.glyph, "glyph")
    Tooltip.Hide()
  end)
  return toggle
end

-- Full width with body shown (the toggle is a tab on the outside of the right edge, from the top down,
-- so the window's content doesn't have to make room for it), or a thin strip with just the toggle.
-- < collapses, > expands.
---@param f Frame the window
---@param body Frame everything in it but the toggle
---@param toggle Button from UI.CollapseToggle
---@param collapsed boolean
---@param width number
---@param stripWidth number
function UI.ApplyCollapsed(f, body, toggle, collapsed, width, stripWidth)
  f:SetWidth(collapsed and stripWidth or width)
  body:SetShown(not collapsed)
  toggle.glyph:SetText(collapsed and ">" or "<")
  toggle:SetSize(TOGGLE_W, TOGGLE_H)
  toggle:ClearAllPoints()
  if collapsed then
    toggle:SetPoint("TOP", f, "TOP", 0, 0)
  else
    toggle:SetPoint("TOPLEFT", f, "TOPRIGHT", 0, 0)
  end
end

-- Dock f to the right edge of target, top to bottom, so its height follows target's
---@param f Frame
---@param target Frame
function UI.DockRight(f, target)
  f:ClearAllPoints()
  f:SetPoint("TOPLEFT", target, "TOPRIGHT", 2, 0)
  f:SetPoint("BOTTOMLEFT", target, "BOTTOMRIGHT", 2, 0)
  f:SetFrameStrata(target:GetFrameStrata())
  f:SetFrameLevel(target:GetFrameLevel() + 20)
end

-- Run fn every `seconds` while f is shown. module + context ("updating the craft list") name it in
-- error messages; an error is logged once and chat hears about it once, not every tick.
---@param f Frame
---@param seconds number
---@param fn fun()
---@param module RoboTools.Module|nil
---@param context string|nil
function UI.Throttle(f, seconds, fn, module, context)
  local elapsed = 0
  f:SetScript("OnUpdate", function(_, dt)
    elapsed = elapsed + dt
    if elapsed < seconds then return end
    elapsed = 0
    Core.SafeCall(module, context or "updating its window", fn)
  end)
end

-- A TSM window that has no API callback (e.g. "MAILING"). Every TSM window registers itself
-- in UISpecialFrames (so Esc closes it) and has a resize button.
---@param ui string TSM's name for the window ("MAILING")
---@return Frame|nil
function UI.FindTSMWindow(ui)
  if not TSM.IsUIVisible(ui) then return end
  for _, name in ipairs(UISpecialFrames) do
    local f = _G[name]
    if type(f) == "table" and f.resizeBtn and f.resizeIcon and f.IsShown and f:IsShown() then
      return f
    end
  end
end

-- ============================================================================
-- Side panel: the window every module docks next to a TSM or Blizzard window.
-- See-through box (UI.Opacity()), a body for the module's content, and a < / > button that
-- collapses it to a thin strip. opts = { name ("Craft Links", for tooltips), module = M (error messages),
-- width, stripWidth (24), collapsed = fn() -> bool, setCollapsed = fn(bool), onToggle = fn() (optional) }.
-- panel:Dock(target) shows it on target's right edge (nil hides it); panel:Layout() re-applies
-- collapsed state and opacity.
-- ============================================================================

local panels = {}

---@param opts table
---@return table panel { win, body, toggle, Layout, Dock }
function UI.SidePanel(opts)
  local p = { opts = opts }
  local win = CreateFrame("Frame", nil, UIParent, UI.BACKDROP_TEMPLATE)
  win:SetWidth(opts.width)
  win:EnableMouse(true) -- don't click through to the world
  win:Hide()
  local body = CreateFrame("Frame", nil, win) -- everything but the collapse button
  body:SetAllPoints()
  p.win, p.body = win, body

  -- Like TSM's windows: 6px rounded corners and no outline. While open, the toggle is a tab joined to
  -- the window's top-right (those corners square, so they read as one shape) in the same background;
  -- collapsed it sits inside the strip with no background of its own.
  local JOIN_WINDOW, JOIN_TAB = { TOPRIGHT = true }, { TOPLEFT = true, BOTTOMLEFT = true }
  function p:Layout()
    local collapsed = opts.collapsed()
    UI.ApplyCollapsed(win, body, p.toggle, collapsed, opts.width, opts.stripWidth or 24)
    UI.WindowBox(win, not collapsed and JOIN_WINDOW or nil)
    UI.Box(p.toggle, collapsed and 0 or UI.Opacity(), "bg", false, SIZE.windowRadius, JOIN_TAB)
  end

  p.toggle = UI.CollapseToggle(win,
    function() return (opts.collapsed() and "Expand %s Panel" or "Collapse %s Panel"):format(opts.name) end,
    function()
      opts.setCollapsed(not opts.collapsed())
      p:Layout()
      if opts.onToggle then opts.onToggle() end
    end, opts.module)

  function p:Dock(target)
    if target then
      Theme.Refresh() -- picks up a theme switched in TSM since the last time
      UI.DockRight(win, target)
      win:Show()
      p:Layout()
    else
      win:Hide()
    end
  end

  panels[#panels + 1] = p
  p:Layout()
  return p
end

-- After a shared look setting changed (opacity): re-apply it to every side panel
function UI.RelayoutPanels()
  for _, p in ipairs(panels) do p:Layout() end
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
-- context = what accepting does, in plain words ("deleting a backup") }.
-- ============================================================================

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
    OnAccept = function(popup, data)
      Core.SafeCall(opts.module, opts.context or "answering a popup", onAccept, popup, data)
    end,
  }
  return StaticPopupDialogs[name]
end

-- ============================================================================
-- Text window: a movable TSM-style window with a title, a hint line, the TSM close X and a big text box
-- (TSM's font, a thin scrollbar). UI.TextWindow(name, opts) makes one (Esc closes it):
--   opts = { width (620), height (420), title, hint, readOnly = true (typing puts win.text back),
--   bottom = room left under the text box for buttons (12), strata ("FULLSCREEN_DIALOG"), module = M }
-- win.box is the text box, win.title / win.hint the lines on top.
-- UI.ShowCopyWindow(title, text): read-only text to select and copy (the error report, a setup export).
-- ============================================================================

local TEXT_EDGE = 12 -- a text window's margin: its edge to the title, the text box and the buttons
---@param name string the window's global name
---@param opts table
---@return Frame win
function UI.TextWindow(name, opts)
  local width = opts.width or 620
  local w = CreateFrame("Frame", name, UIParent, UI.BACKDROP_TEMPLATE)
  w:SetSize(width, opts.height or 420)
  w:SetPoint("CENTER")
  w:SetFrameStrata(opts.strata or "FULLSCREEN_DIALOG") -- above the options it's opened from
  w:SetToplevel(true)
  w:SetClampedToScreen(true)
  w:EnableMouse(true)
  w:SetMovable(true)
  w:RegisterForDrag("LeftButton")
  w:SetScript("OnDragStart", w.StartMoving)
  w:SetScript("OnDragStop", w.StopMovingOrSizing)
  UI.PopupBox(w)
  UI.CloseOnEscape(name)

  w.close = UI.CloseButton(w, function() w:Hide() end, opts.module)
  w.close:SetPoint("TOPRIGHT", w, "TOPRIGHT", -SIZE.pad, -SIZE.pad)
  w.title = Theme.Text(w:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "title")
  w.title:SetPoint("TOPLEFT", w, "TOPLEFT", TEXT_EDGE, -TEXT_EDGE)
  w.title:SetPoint("RIGHT", w.close, "LEFT", -SIZE.pad, 0)
  w.title:SetJustifyH("LEFT")
  w.title:SetWordWrap(false)
  w.title:SetText(opts.title or "")
  w.hint = Theme.Text(w:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  w.hint:SetPoint("TOPLEFT", w.title, "BOTTOMLEFT", 0, -6)
  w.hint:SetText(opts.hint or "")

  -- The text sits in an input-style box; it scrolls with the wheel or the thin bar
  local frame = CreateFrame("Frame", nil, w, UI.BACKDROP_TEMPLATE)
  frame:SetPoint("TOPLEFT", w, "TOPLEFT", TEXT_EDGE, -54) -- under the title and hint lines
  frame:SetPoint("BOTTOMRIGHT", w, "BOTTOMRIGHT", -TEXT_EDGE, opts.bottom or TEXT_EDGE)
  UI.InputBox(frame)
  local textW = UI.ListWidth(width - 2 * TEXT_EDGE) -- the box, minus its padding and the scrollbar
  local scroll = UI.ScrollList(frame, textW)
  scroll:SetPoint("TOPLEFT", frame, "TOPLEFT", SIZE.pad, -6)
  scroll:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -SIZE.gutter, 6)
  -- The text box itself is what scrolls (the scroll frame's child, like the game's own scrolling text boxes):
  -- a multi-line box only draws and grows with its text there. Inside another holder frame it stays blank.
  local box = CreateFrame("EditBox", nil, scroll)
  box:SetMultiLine(true)
  box:SetAutoFocus(false)
  box:SetMaxLetters(0)
  box:SetWidth(textW)
  scroll:SetScrollChild(box)
  local font = Theme.Font("text")
  if font then box:SetFontObject(font) end
  local function Paint() box:SetTextColor(Theme.Color("text")) end
  Theme.OnRefresh(Paint)
  Paint()
  -- A multi-line box grows with its text: the list follows, and keeps the cursor in view while typing
  box:SetScript("OnSizeChanged", function(self)
    scroll.contentH = self:GetHeight() or 0 -- (its height is the box's own business: only the scrollbar follows)
    UI.FitScrollBar(scroll)
  end)
  box:SetScript("OnCursorChanged", function(_, _, y, _, h)
    local bar, view = scroll.ScrollBar, scroll:GetHeight()
    if not (bar:IsShown() and type(y) == "number" and type(view) == "number") then return end
    local top, now = -y, scroll:GetVerticalScroll()
    if top < now then bar:SetValue(top) elseif top + (h or 0) > now + view then bar:SetValue(top + (h or 0) - view) end
  end)
  box:SetScript("OnEscapePressed", function() w:Hide() end)
  if opts.readOnly then
    box:SetScript("OnTextChanged", function(self, user) if user then self:SetText(w.text or "") end end)
  end
  -- A click anywhere in the box puts the cursor in it
  frame:EnableMouse(true)
  frame:SetScript("OnMouseDown", function() box:SetFocus() end)
  w.box, w.scroll = box, scroll
  return w
end

local copyWin
---@param title string
---@param text string
---@return Frame win
function UI.ShowCopyWindow(title, text)
  if not copyWin then
    copyWin = UI.TextWindow("RoboToolsCopyWindow", { hint = "Ctrl+A then Ctrl+C to copy", readOnly = true })
  end
  copyWin.text = text
  copyWin.title:SetText(title)
  copyWin.box:SetText(text)
  copyWin:Show()
  copyWin:Raise()
  copyWin.box:SetFocus()
  copyWin.box:HighlightText()
  return copyWin
end

-- ============================================================================
-- TSM group tree: a search box over your TSM groups, drawn like TSM's own tree (24px rows, 13px indents, its
-- carets and checkmark). Click a group to pick it; its caret opens and closes its subgroups; typing searches
-- every group by name (a flat list with full paths); Enter picks the first match of what's typed.
-- UI.GroupTree(parent, opts): opts = { width, maxRows (14: more scroll), module = M, context = what picking
--   does ("moving an item to a TSM group"), onPick = fn(path), onEscape = fn() (Esc in the search box),
--   isChecked = fn(path) -> true for a row that gets the checkmark (default: the current group),
--   onLayout = fn(height) after every redraw (the tree is as tall as what it shows) }
-- tree:Open(current) reads TSM's groups again and shows them with only current's branch open, in gold;
-- tree:SetCurrent(path) moves the current group (gold + checkmark) and leaves the search and open groups as they
-- are; tree:Refresh() redraws. Its parts: tree.search, tree.scroll, tree.child, tree.empty. tree.rows = what's
-- shown ({ node, depth, label }), tree.rowPool = the row buttons (row.node, row.check, row.expander),
-- tree.collapsed = { [path] = true }, tree.filter = the search text.
-- UI.GroupPopup(name, opts) is a popup that asks for a group: a title, the close X and the tree.
-- ============================================================================

local TREE_INDENT, TREE_EXPANDER_W, TREE_MAX_ROWS = 13, 16, 14 -- TSM's GroupTree
local TREE_GAP = 6 -- between the search box and the tree
local TREE_SCROLL_W = 10 -- room on the tree's right for the thin scrollbar

---@param parent Frame
---@param opts table
---@return Frame tree
function UI.GroupTree(parent, opts)
  local module, rowH = opts.module, SIZE.tsmRow
  local listW = opts.width - TREE_SCROLL_W
  local listMax = (opts.maxRows or TREE_MAX_ROWS) * rowH
  local t = CreateFrame("Frame", nil, parent)
  t:SetWidth(opts.width)
  t.rowPool, t.rows, t.collapsed, t.nodes, t.filter = {}, {}, {}, {}, ""

  local function Pick(path)
    Core.SafeCall(module, opts.context or "picking a TSM group", opts.onPick, path)
  end

  local search = UI.SearchBox(t, { hint = "Search groups", module = module, context = "searching your groups",
    onChange = function(text)
      t.filter = text
      t:Refresh()
    end })
  t.search = search
  search:SetPoint("TOPLEFT", t, "TOPLEFT", 0, 0)
  search:SetPoint("TOPRIGHT", t, "TOPRIGHT", 0, 0)
  search:SetScript("OnEscapePressed", function(box)
    if opts.onEscape then
      Core.SafeCall(module, "closing the group list", opts.onEscape)
    else
      box:ClearFocus()
    end
  end)
  -- Enter picks the first match of what's typed. With nothing typed the first row is just the top of the
  -- whole tree, so Enter picks nothing then.
  search:SetScript("OnEnterPressed", function(box)
    if strtrim(t.filter or "") == "" then
      box:ClearFocus()
      return
    end
    local first = t.rows[1]
    if first then Pick(first.node.path) end
  end)

  t.scroll, t.child = UI.ScrollList(t, listW)
  t.scroll:SetPoint("TOPLEFT", search, "BOTTOMLEFT", 0, -TREE_GAP)
  t.scroll:SetWidth(listW)
  t.empty = Theme.Text(t.child:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  t.empty:SetPoint("TOPLEFT", t.child, "TOPLEFT", 4, -6)
  t.empty:SetWidth(listW - 10)
  t.empty:SetJustifyH("LEFT")

  local function Row(i)
    local row = t.rowPool[i]
    if row then return row end
    row = CreateFrame("Button", nil, t.child)
    row:SetSize(listW, rowH)
    UI.HoverFill(row)
    row.expander = CreateFrame("Button", nil, row)
    row.expander:SetSize(TREE_EXPANDER_W, rowH)
    row.expander.row = row
    row.expander.tex = row.expander:CreateTexture(nil, "ARTWORK")
    row.expander.tex:SetPoint("CENTER")
    row.check = row:CreateTexture(nil, "ARTWORK")
    row.check:SetPoint("RIGHT", row, "RIGHT", -6, 0)
    UI.SetIcon(row.check, "check", "accent")
    row.text = Theme.Text(row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
    row.text:SetJustifyH("LEFT")
    row.text:SetWordWrap(false)
    row:SetScript("OnEnter", function(self) UI.SetHover(self, true) end)
    row:SetScript("OnLeave", function(self) UI.SetHover(self, false) end)
    row:SetScript("OnClick", function(self) Pick(self.node.path) end)
    row.expander:SetScript("OnClick", Core.Guard(module, "opening a group in the list", function(self)
      local path = self.row.node.path
      t.collapsed[path] = not t.collapsed[path] or nil
      t:Refresh()
    end))
    t.rowPool[i] = row
    return row
  end

  -- Redraws the tree for the current search and open / closed groups
  function t:Refresh()
    local rows = TSM.GroupRows(self.nodes, self.collapsed, self.filter)
    self.rows = rows
    local searching = strtrim(self.filter or "") ~= ""
    for i, r in ipairs(rows) do
      local row = Row(i)
      row.node = r.node
      local indent = 4 + r.depth * TREE_INDENT
      local hasKids = #r.node.children > 0 and not searching
      row.expander:ClearAllPoints()
      row.expander:SetPoint("LEFT", row, "LEFT", indent, 0)
      row.expander:SetShown(hasKids)
      if hasKids then
        UI.SetIcon(row.expander.tex, self.collapsed[r.node.path] and "caretRight" or "caretDown", "textDim")
      end
      row.text:ClearAllPoints()
      row.text:SetPoint("LEFT", row, "LEFT", indent + TREE_EXPANDER_W + 2, 0)
      row.text:SetPoint("RIGHT", row.check, "LEFT", -4, 0)
      row.text:SetText(r.label)
      -- The current group and the groups above it in gold (TSM's accent), the rest in its text color
      Theme.Text(row.text, TSM.GroupContains(r.node, self.current) and "header" or "text")
      local checked = r.node.path == self.current
      if opts.isChecked then checked = opts.isChecked(r.node.path) and true or false end
      row.check:SetShown(checked)
      row:ClearAllPoints()
      row:SetPoint("TOPLEFT", self.child, "TOPLEFT", 0, -(i - 1) * rowH)
      row:Show()
    end
    for i = #rows + 1, #self.rowPool do self.rowPool[i]:Hide() end
    local empty = ""
    if #rows == 0 then
      empty = #self.nodes == 0 and "No TSM groups yet. Make some in /tsm > Groups." or "No groups match."
    end
    self.empty:SetText(empty)
    local listH = math.min(math.max(#rows, 1) * rowH, listMax)
    self.scroll:SetHeight(listH)
    UI.SetListHeight(self.scroll, self.child, #rows * rowH)
    local height = rowH + TREE_GAP + listH
    self:SetHeight(height)
    if opts.onLayout then opts.onLayout(height) end
  end

  function t:Open(current)
    self.current = current
    self.nodes = TSM.GroupTree()
    self.collapsed = TSM.CollapsedGroups(self.nodes, current)
    self.filter = ""
    search:SetSearch("")
    self:Refresh()
  end

  ---@param current string|nil the group to mark as current (nil = none)
  function t:SetCurrent(current)
    self.current = current
    self:Refresh()
  end
  return t
end

-- A popup that asks for a TSM group: a title, the close X and the group tree. popup:OpenAt(anchor, current)
-- shows it under anchor (the button that asked). A pick, Esc, the X or a click anywhere else closes it.
-- opts = { title ("Pick a TSM group"), width (a side panel's), module = M, context = what picking does,
--   onPick = fn(path), isChecked = fn(path) (see UI.GroupTree) }. popup.tree is the tree.
local GROUP_POPUP_EDGE = 10 -- the popup's edge to its title and tree
---@param name string the popup's global name
---@param opts table
---@return Frame popup
function UI.GroupPopup(name, opts)
  local width = opts.width or SIZE.panel
  local f = CreateFrame("Frame", name, UIParent, UI.BACKDROP_TEMPLATE)
  f:SetFrameStrata("FULLSCREEN_DIALOG") -- above the settings it's opened from
  f:SetClampedToScreen(true)
  f:EnableMouse(true)
  f:SetWidth(width)
  f:Hide()
  UI.PopupBox(f)
  f.close = UI.CloseButton(f, function() f:Hide() end, opts.module, "closing the group list")
  f.close:SetPoint("TOPRIGHT", f, "TOPRIGHT", -SIZE.pad, -SIZE.pad)
  f.title = Theme.Text(f:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "title")
  f.title:SetPoint("LEFT", f, "TOPLEFT", GROUP_POPUP_EDGE, -SIZE.pad - SIZE.button / 2) -- level with the X
  f.title:SetPoint("RIGHT", f.close, "LEFT", -SIZE.pad, 0)
  f.title:SetJustifyH("LEFT")
  f.title:SetWordWrap(false)
  f.title:SetText(opts.title or "Pick a TSM group")
  local top = SIZE.pad + SIZE.button + SIZE.pad -- the tree starts under the title's row
  f.tree = UI.GroupTree(f, {
    width = width - 2 * GROUP_POPUP_EDGE, module = opts.module, context = opts.context, isChecked = opts.isChecked,
    onPick = function(path)
      f:Hide()
      opts.onPick(path)
    end,
    onEscape = function() f:Hide() end,
    onLayout = function(height) f:SetHeight(top + height + GROUP_POPUP_EDGE) end,
  })
  f.tree:SetPoint("TOPLEFT", f, "TOPLEFT", GROUP_POPUP_EDGE, -top)
  f:SetScript("OnShow", function()
    -- A click anywhere else closes it (not one on the button that opens it: that button closes it itself)
    Core.RegisterEvent(f, "GLOBAL_MOUSE_DOWN", function()
      if f:IsMouseOver() or (f.anchor and f.anchor:IsMouseOver()) then return end
      f:Hide()
    end, "closing the group list")
  end)
  f:SetScript("OnHide", function() Core.UnregisterEvent(f, "GLOBAL_MOUSE_DOWN") end)
  UI.CloseOnEscape(name)

  function f:OpenAt(anchor, current)
    Theme.Refresh() -- picks up a TSM theme switch
    self.anchor = anchor
    self.tree:Open(current)
    self:ClearAllPoints()
    self:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -2)
    self:Show()
    self:Raise()
  end
  return f
end

-- ============================================================================
-- Tabs and sectioned lists
-- ============================================================================

-- Row of tabs across the top of a window. tabs = { { key, label, tip (text or function) }, ... };
-- onSelect(key) runs on a click. bar:Select(key) shows which one is open (bright box) without calling
-- onSelect. The tabs share the bar's width evenly; anchor the bar's left and right edges.
-- module = M, for error messages.
---@param parent Frame
---@param tabs { key: string, label: string, tip: string|(fun(): string)|nil }[]
---@param onSelect fun(key: string)
---@param module RoboTools.Module|nil
---@return Frame bar
function UI.TabBar(parent, tabs, onSelect, module)
  local bar = CreateFrame("Frame", nil, parent)
  bar:SetHeight(SIZE.button)
  bar.buttons = {}
  local n = #tabs
  for i, tab in ipairs(tabs) do
    local b = CreateFrame("Button", nil, bar, UI.BACKDROP_TEMPLATE)
    b.key = tab.key
    b:SetHeight(SIZE.button)
    b.text = Theme.Text(b:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall"), "header")
    b.text:SetPoint("CENTER", 0, 0)
    b.text:SetText(tab.label)
    b:SetScript("OnClick", function(self)
      Core.SafeCall(module, "switching to the " .. tostring(tab.label) .. " tab", onSelect, self.key)
    end)
    b:SetScript("OnEnter", function(self)
      if not self.selected then self.text:SetTextColor(Theme.Color("text")) end
      if tab.tip then
        Tooltip.Show(self, function(tt)
          local r, g, bl = Theme.Color("text")
          tt:AddLine(type(tab.tip) == "function" and tab.tip() or tab.tip, r, g, bl, true)
        end, { module = module })
      end
    end)
    b:SetScript("OnLeave", function()
      bar:Select(bar.selected)
      Tooltip.Hide()
    end)
    bar.buttons[i] = b
  end
  local function Place()
    local w = bar:GetWidth()
    if type(w) ~= "number" or w <= 0 then return end
    local each = (w - (n - 1) * 2) / n
    for i, b in ipairs(bar.buttons) do
      b:ClearAllPoints()
      b:SetPoint("TOPLEFT", bar, "TOPLEFT", (i - 1) * (each + 2), 0)
      b:SetWidth(each)
    end
  end
  bar:SetScript("OnSizeChanged", Place)

  function bar:Select(key)
    Place() -- in case the bar got its width before OnSizeChanged was hooked
    self.selected = key
    for _, b in ipairs(self.buttons) do
      b.selected = b.key == key
      -- open tab: brighter box with a gold border and gold text; the others dim
      UI.Box(b, b.selected and 0.9 or 0.35, b.selected and "boxHigh" or "box", b.selected and "accent" or "border")
      b.text:SetTextColor(Theme.Color(b.selected and "accent" or "textDim"))
    end
  end
  Theme.OnRefresh(function() if bar.selected then bar:Select(bar.selected) end end)
  return bar
end

-- A scroll list in sections, each with a small header that hides when the section is empty.
-- list:Set(sections, emptyText) where sections = { { title, items, rowType, rowHeight, fill(row, item) }, ... };
-- makeRow(rowType, child) builds a row of that type (rows are pooled per type).
-- list.footer (optional FontString on list.child) sits under the last row, or under the empty text.
-- list.scroll / list.child are the frames (anchor list.scroll); list.shown = shown rows, top to bottom.
---@param parent Frame
---@param width number
---@param makeRow fun(rowType: string, child: Frame): Frame
---@return table list
function UI.SectionList(parent, width, makeRow)
  local scroll, child = UI.ScrollList(parent, width)
  local list = { scroll = scroll, child = child, pools = {}, headers = {}, shown = {} }
  list.empty = Theme.Text(child:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  list.empty:SetPoint("TOPLEFT", child, "TOPLEFT", 2, -4)
  list.empty:SetWidth(width - 4)
  list.empty:SetJustifyH("LEFT")

  local function Header(i)
    local h = list.headers[i]
    if not h then
      h = Theme.Text(child:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall"), "header")
      h:SetJustifyH("LEFT")
      list.headers[i] = h
    end
    return h
  end

  function list:Set(sections, emptyText)
    local used, y, total = {}, 0, 0
    self.shown = {}
    for i, section in ipairs(sections) do
      local h = Header(i)
      local items = section.items or {}
      if #items > 0 then
        h:ClearAllPoints()
        h:SetPoint("TOPLEFT", child, "TOPLEFT", 2, -(y + 2))
        h:SetText(section.title)
        h:Show()
        y = y + 16
        local pool = self.pools[section.rowType] or {}
        self.pools[section.rowType] = pool
        for _, item in ipairs(items) do
          used[section.rowType] = (used[section.rowType] or 0) + 1
          local n = used[section.rowType]
          local row = pool[n]
          if not row then
            row = makeRow(section.rowType, child)
            pool[n] = row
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
        y = y + 4
      else
        h:Hide()
      end
    end
    for i = #sections + 1, #self.headers do self.headers[i]:Hide() end
    for rowType, pool in pairs(self.pools) do
      for n = (used[rowType] or 0) + 1, #pool do pool[n]:Hide() end
    end
    self.empty:SetText(total == 0 and (emptyText or "") or "")
    if total == 0 then y = 20 end
    if self.footer then
      self.footer:ClearAllPoints()
      self.footer:SetPoint("TOPLEFT", child, "TOPLEFT", 2, -(y + 2))
      y = y + 24 -- room for the footer (2 lines if it wraps)
    end
    UI.SetListHeight(scroll, child, y)
    self.count = total
    return total
  end
  return list
end
