-- RoboToolsCore, front end: options pages (shown in the settings window, Core/OptionsWindow.lua) and the
-- Ace3-style profile section.
--
-- A page scrolls. Every setting saves right away: checkboxes, sliders and dropdowns on change, text boxes on
-- Enter or when you click away (Esc undoes typing). A change that needs a reload shows a Reload UI button at
-- the bottom (Options.SetReloadNeeded). Help goes in hover tooltips (Options.AddTip), not gray text.
--
-- How a page is built: Options.NewPage(M) makes it, then each widget call (page:Header, page:CheckRow,
-- page:EditRow, ...) takes the thing to sit under (`anchor`) and returns the next anchor, so a page reads top to
-- bottom. Every widget adds a row with Load() (show the saved value) and optionally IsDirty() / Commit().
-- A page with opts.parent is a tab after the first page's. opts.shortTitle = a shorter name for its tab.
-- Files, in load order: Options.lua (this: the palette, glow, buttons, the pick arrow, a page and its section
-- boxes, the words every page shares), Options/Gate.lua (a page's reload), Options/Rows.lua (a page's rows),
-- Options/Profiles.lua (the profile section), Options/Lists.lua (the reorder list), Options/Keys.lua (the key
-- choice row),
-- Options/Register.lua (the pages in the settings window). They all add to `Core.Options`.

local _, ns = ...
local Core = ns.Core
local UI = Core.UI

local Options = {}
Core.Options = Options

---@alias RoboTools.Anchor Frame|FontString what the next thing on a page goes under

---@class RoboTools.Page
---@field M RoboTools.Module the module whose page it is
---@field outer Frame what the settings window shows for this page
---@field panel Frame the scrolling panel everything sits on
---@field rows table[] every row with a Load()
---@field opts table what Options.NewPage was given
local Page = {}
Page.__index = Page
Options.Page = Page -- (Options/Gate.lua, Rows.lua, Lists.lua and Register.lua add its methods)

-- The words every page shares, typed once here (a second copy fails the layout check): like sections on two pages
-- carry the same name, and one word marks the one in use everywhere
Options.ACTIVE = "(Active)" -- the entry in use in a dropdown (Options.MarkActive)
Options.LOOK_AND_FEEL = "Look and Feel" -- the look section (the Suite's page, RT Bags')
Options.HOW_TO_USE = "How to use:" -- a module page's how-to title (Page:HowToUse)

-- A checkbox's tip title by what a click would do now: "Disable <thing>" while it's ticked, "Enable <thing>" while not
---@param thing string
---@param on boolean|nil
---@return string
function Options.ToggleTitle(thing, on)
  return (on and "Disable " or "Enable ") .. thing
end

-- A module's one line: the first line of its spec.description, written once and used on its page, in the setup and
-- in its tips ("" when it has none yet)
---@param M RoboTools.Module
---@return string
function Options.ModuleLine(M)
  return (tostring(M.spec.description or ""):match("^[^\n]*"))
end

-- A dropdown's entries with Options.ACTIVE after the one in use: each becomes { text, value } (plain names or
-- { text, value } entries go in), so only the shown text changes, never the value a pick hands back
---@param list (string|{ text: string, value: any })[]
---@param isActive fun(value: any): boolean
---@return { text: string, value: any }[]
function Options.MarkActive(list, isActive)
  local marked = {}
  for index, entry in ipairs(list) do
    local text, value = entry, entry
    if type(entry) == "table" then text, value = entry.text, entry.value end
    marked[index] = { text = isActive(value) and (text .. " " .. Options.ACTIVE) or text, value = value }
  end
  return marked
end

-- Settings-page colors, by role: each names a Core.Theme color, so every page follows the player's TSM theme
-- (and Theme.Refresh repaints it). Kept here once for every page; pages ask Options.RGB / Options.Code.
Options.COLORS = {
  key = "accent",       -- gold: headers, the word to notice, drop markers
  value = "text",       -- white: values, hovered handles
  dim = "textDim",      -- grey: less important, turned off
  good = "positive",    -- green: OK, done
  warn = "warning",     -- amber: check this
  bad = "negative",     -- red: a problem
  section = "box",      -- a section box's fill (see SECTION.fillAlpha)
  sectionEdge = "border", -- its outline
  wash = "background",  -- the tour's wash over a section ahead (at Theme.DIM_ALPHA)
}

-- Section boxes: every Page:Header starts a section, drawn as a box around the header and what's under it
-- (down to the next header, or the end of the page).
local SECTION = {
  pad = 8,          -- box edge to the header above it / the last thing in it
  between = 8,      -- one box to the next
  side = 6,         -- box edge to the page's left and right
  space = 14,       -- extra room a header leaves above itself for the two box edges
  line = 1,         -- outline thickness
  fillAlpha = 0.6,
  edgeAlpha = 0.6,
}

-- Group boxes: a bigger box around several sections that belong together (Page:Group ... Page:EndGroup), so
-- you can tell what a setting affects. Its sections sit inside it, indented.
local GROUP = {
  indent = 10,      -- its sections' boxes and content, in from the group's box
  pad = 8,          -- its box's bottom edge below its last section's box
  space = 6,        -- extra room above a group's header
  edgeAlpha = 0.9,  -- a stronger outline than a section's
  dividerAlpha = 0.35, -- the thin line between two of its sections
}
Options.SECTION, Options.GROUP = SECTION, GROUP -- (the header rows in Options/Rows.lua lay out by them too)

-- r, g, b (0-1) for a role
---@param role string an Options.COLORS key
---@return number r, number g, number b
function Options.RGB(role)
  return Core.Theme.RGB(Options.COLORS[role])
end

-- "|cffRRGGBB" for a role, to color part of a line; close it with "|r"
---@param role string an Options.COLORS key
---@return string
function Options.Code(role)
  return Core.Theme.Code(Options.COLORS[role])
end

-- Every save / click on a page runs through Core.SafeCall, named for the page's module
---@param page RoboTools.Page
---@param context string what it does, in plain words
---@param fn function
---@param ... any what fn is given
function Options.Safe(page, context, fn, ...)
  return Core.SafeCall(page.M, context, fn, ...)
end

-- A soft pulsing glow around a button: "do this first" (the Suite page's setup steps that aren't done yet).
-- Options.Glow(button, on) turns it on / off; made the first time it's turned on. While the tour runs it
-- owns the one glow (Options.Guide), so the pages' own stay off; guided = true is its own.
local GLOW = { pad = 6, alphaLow = 0.35, alphaHigh = 1, pulse = 0.8 } -- size past the button; pulse in seconds
Options.GLOW = GLOW -- (the tour's section edge pulses the same way)
---@param button Button
---@param on boolean
---@param guided boolean|nil
function Options.Glow(button, on, guided)
  if on and not guided and Options.Guide and Options.Guide() then on = false end
  local glow = button.rtGlow
  if not glow then
    if not on then return end
    glow = button:CreateTexture(nil, "BACKGROUND")
    glow:SetTexture("Interface\\Buttons\\UI-Panel-Button-Glow")
    glow:SetTexCoord(0, 0.75, 0, 0.609375)
    glow:SetBlendMode("ADD")
    glow:SetVertexColor(Options.RGB("key"))
    glow:SetPoint("TOPLEFT", -GLOW.pad, GLOW.pad)
    glow:SetPoint("BOTTOMRIGHT", GLOW.pad, -GLOW.pad)
    local pulse = glow.CreateAnimationGroup and glow:CreateAnimationGroup()
    if pulse and pulse.CreateAnimation then
      pulse:SetLooping("BOUNCE")
      local fade = pulse:CreateAnimation("Alpha")
      if fade then
        fade:SetFromAlpha(GLOW.alphaLow)
        fade:SetToAlpha(GLOW.alphaHigh)
        fade:SetDuration(GLOW.pulse)
      end
      glow.pulse = pulse
    end
    button.rtGlow = glow
  end
  glow:SetShown(on and true or false)
  if glow.pulse then
    if on then glow.pulse:Play() else glow.pulse:Stop() end
  end
end

local BUTTON_HEIGHT = 22 -- a settings-page button
Options.BUTTON_HEIGHT = BUTTON_HEIGHT -- (the settings pages' drag ghosts, UI.DragGhost, are as tall)
local SWATCH_SIZE = 18 -- a color square

-- A settings-page button: the core's flat button, with its text
---@param parent Frame
---@param text string
---@param width number
---@return Button
function Options.SmallButton(parent, text, width)
  local button = UI.Button(parent, width, BUTTON_HEIGHT)
  button:SetText(text)
  return button
end

-- Opens the game's color picker on color = { r, g, b }; onPick({ r, g, b }) runs as it changes, and
-- onPick(the starting color, true) if it's cancelled. Modern picker where the client has it, else the old one.
---@param color number[] { r, g, b }, each 0 to 1
---@param onPick fun(color: number[], cancelled: boolean|nil)
function Options.PickColor(color, onPick)
  local picker = ColorPickerFrame
  if not picker then return end
  local r, g, b = color[1], color[2], color[3]
  local function Current() return { picker:GetColorRGB() } end
  local function Cancel() onPick({ r, g, b }, true) end
  if picker.SetupColorPickerAndShow then
    picker:SetupColorPickerAndShow({ r = r, g = g, b = b, hasOpacity = false,
      swatchFunc = function() onPick(Current()) end, cancelFunc = Cancel })
  else
    picker.hasOpacity, picker.previousValues = false, { r = r, g = g, b = b }
    picker.func, picker.cancelFunc = function() onPick(Current()) end, Cancel
    picker:SetColorRGB(r, g, b)
    picker:Hide() -- (hide then show: an open picker only takes the new setup when it's shown again)
    picker:Show()
  end
end

-- A small color square: click opens the color picker, right-click goes back to the default.
-- getColor() = { r, g, b } to show, then true when that's the default (nothing picked yet);
-- setColor({ r, g, b }) or setColor(nil) for the default. Cancelling the picker puts back what was there,
-- so a default stays the default. Call swatch.Refresh() after the color changes some other way, and
-- swatch.Detach() when the swatch now stands for something else (a list row reused for another entry):
-- a picker still open for the old one is ignored from then on. M = the module, for error messages.
---@param parent Frame
---@param M RoboTools.Module
---@param getColor fun(): number[], boolean|nil
---@param setColor fun(color: number[]|nil)
---@return Button swatch
function Options.ColorSwatch(parent, M, getColor, setColor)
  local pickId = 0 -- which opening of the picker may still set this swatch's color
  local swatch = CreateFrame("Button", nil, parent)
  swatch:SetSize(SWATCH_SIZE, SWATCH_SIZE)
  local border = swatch:CreateTexture(nil, "BACKGROUND")
  border:SetAllPoints()
  border:SetColorTexture(Options.RGB("dim"))
  local fill = swatch:CreateTexture(nil, "ARTWORK")
  fill:SetPoint("TOPLEFT", 2, -2)
  fill:SetPoint("BOTTOMRIGHT", -2, 2)
  swatch.fill = fill
  function swatch.Refresh()
    local color = getColor()
    fill:SetColorTexture(color[1], color[2], color[3])
  end
  function swatch.Detach()
    pickId = pickId + 1
  end
  swatch:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  swatch:SetScript("OnClick", Core.Guard(M, "picking a color", function(_, mouseButton)
    swatch.Detach() -- (a picker left open from an earlier click no longer counts)
    if mouseButton == "RightButton" then
      setColor(nil)
      swatch.Refresh()
      return
    end
    local thisPick = pickId
    local startColor, wasDefault = getColor()
    Options.PickColor(startColor, Core.Guard(M, "picking a color", function(picked, cancelled)
      if thisPick ~= pickId then return end
      if cancelled and wasDefault then picked = nil end
      setColor(picked)
      swatch.Refresh()
    end))
  end))
  UI.AddTip(swatch, { text = "Select a color. Right-click to reset to default color.", module = M,
    context = "showing a color swatch's tip" })
  return swatch
end

-- ============================================================================
-- Reload UI: a change that only takes effect after a reload (turning a module on / off) shows a Reload UI
-- button at the bottom of every page. Nothing asks until it's pressed; then "Reload UI now?".
-- ============================================================================

Options.pages = {}
Options.reloadNeeded = false

UI.Confirm("ROBOTOOLS_RELOAD_UI", "Reload UI now?", function() UI.Reload() end, { context = "reloading the UI" })

-- needed = true / false: whether something waits for a reload (shows / hides the button on every page)
---@param needed boolean
function Options.SetReloadNeeded(needed)
  Options.reloadNeeded = needed and true or false
  -- (the tour asks for its own reload: no button of the page's own meanwhile)
  local shown = Options.reloadNeeded and not (Options.Guide and Options.Guide())
  for _, page in ipairs(Options.pages) do
    if page.reloadButton then page.reloadButton:SetShown(shown) end
  end
end

-- Hooks the Suite sets: Options.EnableRow(page) adds a module page's Enable checkbox and its Reset button
Options.EnableRow = nil

local PAGE_WIDTH = 650 -- the scrolling panel every page's content sits on
Options.PAGE_WIDTH = PAGE_WIDTH -- (the settings window never gets narrower than this plus its side list)
local PAGE_START_HEIGHT = 1000 -- until the page first opens and Page:FitHeight measures what's on it
local PAGE_BOTTOM_ROOM = 40 -- under the page's scroll area, for the Reload UI button
Options.PAGE_FOOTER = PAGE_BOTTOM_ROOM -- (a page's own fixed buttons can sit there too)
local PAGE_BOTTOM_MARGIN, PAGE_MIN_HEIGHT = 30, 100 -- under the lowest thing on a page; a near-empty page
Options.PAGE_BOTTOM_MARGIN = PAGE_BOTTOM_MARGIN -- (Page:RoomBelow, Options/Gate.lua)
local PICK_ARROW_SIZE = 18 -- the arrow's click area
local PICK_ROW_HEIGHT, PICK_MAX_ROWS, PICK_EDGE = 20, 15, 4 -- the list's rows, the most it shows, its edge
local PICK_HINT_GAP, PICK_HINT_INSET = 4, 6 -- above the list's hint line; its text in from the edge

-- A pick arrow inside a text box: TSM's caret at its right end; a click opens a list of choices under the box,
-- above everything (the game's settings window too: its own menu opened behind it); a pick fills the box. A
-- click anywhere else, or the box going away, closes it. choices() -> { names }; onPick(name). hint = a gray line
-- under the choices that can't be picked (what's missing and why), shown even when there are none.
---@param box Frame the text box it sits in
---@param choices fun(): string[]
---@param onPick fun(name: string)
---@param module RoboTools.Module
---@param hint string|nil
---@return Button arrow
function Options.PickArrow(box, choices, onPick, module, hint)
  local arrow = CreateFrame("Button", nil, box)
  arrow:SetSize(PICK_ARROW_SIZE, PICK_ARROW_SIZE)
  arrow:SetPoint("RIGHT", box, "RIGHT", -2, 0)
  arrow.icon = arrow:CreateTexture(nil, "ARTWORK")
  arrow.icon:SetPoint("CENTER")
  UI.SetIcon(arrow.icon, "caretDown", "textDim")
  local menu = CreateFrame("Frame", nil, UIParent, UI.BACKDROP_TEMPLATE) -- (UI.FloatList: never cut off)
  menu:SetFrameStrata("FULLSCREEN_DIALOG")
  menu:SetPoint("TOPLEFT", box, "BOTTOMLEFT", -PICK_EDGE, -2)
  menu:SetPoint("TOPRIGHT", box, "BOTTOMRIGHT", 0, -2)
  menu:EnableMouse(true)
  menu:Hide()
  UI.MenuBox(menu)
  menu.rows = {}
  arrow.menu = menu
  if hint then
    menu.hint = Core.Theme.Text(menu:CreateFontString(nil, "ARTWORK"), "dim")
    menu.hint:SetJustifyH("LEFT")
    menu.hint:SetJustifyV("TOP")
    menu.hint:SetWordWrap(true)
    menu.hint:SetText(hint)
  end
  local function Close() menu:Hide() end
  local function Row(index)
    local pickRow = menu.rows[index]
    if pickRow then return pickRow end
    pickRow = CreateFrame("Button", nil, menu)
    pickRow:SetHeight(PICK_ROW_HEIGHT)
    local rowTop = -PICK_EDGE - (index - 1) * PICK_ROW_HEIGHT
    pickRow:SetPoint("TOPLEFT", menu, "TOPLEFT", PICK_EDGE, rowTop)
    pickRow:SetPoint("TOPRIGHT", menu, "TOPRIGHT", -PICK_EDGE, rowTop)
    UI.HoverFill(pickRow)
    pickRow.text = Core.Theme.Text(pickRow:CreateFontString(nil, "ARTWORK"), "text")
    pickRow.text:SetPoint("LEFT", pickRow, "LEFT", 6, 0)
    pickRow:SetScript("OnEnter", function(self) UI.SetHover(self, true) end)
    pickRow:SetScript("OnLeave", function(self) UI.SetHover(self, false) end)
    pickRow:SetScript("OnClick", function(self)
      Close()
      Core.SafeCall(module, "picking a name", onPick, self.choice)
    end)
    UI.AddDevInfo(pickRow, "pick row", module, function(self) return { { "Choice", tostring(self.choice) } } end)
    menu.rows[index] = pickRow
    return pickRow
  end
  local function Open()
    local list = Core.SafeCall(module, "listing the choices", choices) or {}
    local shown = math.min(#list, PICK_MAX_ROWS)
    if shown == 0 and not menu.hint then return end
    for index = 1, shown do
      local pickRow = Row(index)
      pickRow.choice = list[index]
      pickRow.text:SetText(list[index])
      pickRow:Show()
    end
    for index = shown + 1, #menu.rows do menu.rows[index]:Hide() end
    UI.FloatList(menu, box)
    local height = shown * PICK_ROW_HEIGHT + 2 * PICK_EDGE
    if menu.hint then -- (under the last row)
      -- Its width is set, not left to the anchors, and its height measured from that width: a hint sized before
      -- the list was laid out kept its first height and cut off with dots.
      local top = -PICK_EDGE - shown * PICK_ROW_HEIGHT - PICK_HINT_GAP
      local hintWidth = (tonumber(box:GetWidth()) or 0) + PICK_EDGE - 2 * (PICK_EDGE + PICK_HINT_INSET)
      menu.hint:ClearAllPoints()
      menu.hint:SetPoint("TOPLEFT", menu, "TOPLEFT", PICK_EDGE + PICK_HINT_INSET, top)
      if hintWidth > 0 then menu.hint:SetWidth(hintWidth) end
      local hintHeight = tonumber(menu.hint:GetStringHeight()) or 0
      menu.hint:SetHeight(hintHeight)
      height = height + PICK_HINT_GAP + hintHeight
    end
    menu:SetHeight(height)
    menu:Show()
  end
  arrow:SetScript("OnClick", function() if menu:IsShown() then Close() else Open() end end)
  arrow:SetScript("OnEnter", function(self) self.icon:SetVertexColor(Options.RGB("value")) end)
  arrow:SetScript("OnLeave", function(self) UI.SetIcon(self.icon, "caretDown", "textDim") end)
  UI.HideOnClickAway(menu, arrow, "closing a pick list")
  arrow:SetScript("OnHide", Close)
  UI.AddDevInfo(arrow, "pick arrow", module, function()
    return { { "List open", tostring(menu:IsShown() and true or false) } }
  end, "Pick arrow")
  return arrow
end

-- opts.title (default M.title), opts.parent (a page: this one shows under it),
-- opts.onChange() runs after a setting changes (e.g. redraw the module's UI),
-- opts.profileText = { copy = ..., reset = ... } overrides the confirm popups' wording,
-- opts.popupPrefix names the popups (<prefix>_COPY_PROFILE etc.), unique per module,
-- opts.noEnable = no Enable checkbox and no Reset button (pages that aren't a module's own, like Profiles),
-- opts.noReset = no Reset <Module> Settings button beside the Enable checkbox (a turned-off module's page),
-- opts.noReload = no Reload UI button (a page with a reload of its own).
-- The footer, under the page's scroll area (Options.PAGE_FOOTER high): page.outer, for buttons a redraw must not move.
-- Every setting saves right away; there's no Save button.
---@param M RoboTools.Module
---@param opts table|nil
---@return RoboTools.Page
function Options.NewPage(M, opts)
  opts = opts or {}
  local outer = CreateFrame("Frame")
  outer.name = opts.title or M.title
  local scroll, panel = UI.ScrollList(outer, PAGE_WIDTH)
  -- (the page is always PAGE_WIDTH wide and sits in the middle of the window's page area, its thin scrollbar
  -- just right of it, so a wider window leaves equal room on both sides; under it, room for the Reload UI button)
  local centerShift = -Core.Theme.SIZE.gutter / 2
  scroll:SetPoint("TOP", outer, "TOP", centerShift, -4)
  scroll:SetPoint("BOTTOM", outer, "BOTTOM", centerShift, PAGE_BOTTOM_ROOM)
  scroll:SetWidth(PAGE_WIDTH)
  UI.SetListHeight(scroll, panel, PAGE_START_HEIGHT)

  local page = setmetatable({ M = M, outer = outer, scroll = scroll, panel = panel, rows = {}, opts = opts }, Page)
  page.onChange = opts.onChange or function() end

  local title = Core.Theme.Text(panel:CreateFontString(nil, "ARTWORK"), "headline")
  title:SetPoint("TOPLEFT", 16, -16)
  title:SetText(outer.name .. "  " .. Options.Code("dim") .. "v" .. Core.Version() .. "|r")
  page.title = title

  if not opts.noReload then
    local reloadButton = Options.SmallButton(outer, "Reload UI", 120)
    reloadButton:SetPoint("BOTTOMRIGHT", outer, "BOTTOMRIGHT", -16, 10)
    reloadButton:SetScript("OnClick", function() UI.ShowConfirm("ROBOTOOLS_RELOAD_UI") end)
    Options.AddTip(reloadButton, "Reload UI", "Some changes on these pages take effect after a reload.", M)
    reloadButton:SetShown(Options.reloadNeeded)
    page.reloadButton = reloadButton
  end
  Options.pages[#Options.pages + 1] = page

  if Options.EnableRow and not opts.noEnable then Options.EnableRow(page) end

  -- Fills in the saved values each time the page opens. Frames start shown, so hide it now, or the
  -- first open isn't a hidden -> shown change and OnShow wouldn't run (the page would open empty).
  outer:SetScript("OnShow", function() page:Reload() end) -- (Reload also lays the page out)
  outer:Hide()
  return page
end

-- Whether a text, button or row on a page counts toward its height: shown, and neither a section box's part nor an
-- anchor only (a group's end marker hangs under the group's last part, which may be hidden)
---@param content table a region or child frame of the page's panel
---@return boolean
function Options.CountsForHeight(content)
  return not content.rtSectionBox and not content.rtAnchorOnly and content.IsShown ~= nil and content:IsShown()
    and content.GetBottom ~= nil
end

-- Makes the scrolling panel as tall as what's on it (the lowest shown text, button or row, plus a margin),
-- and draws the section boxes around what's there now
function Page:FitHeight()
  local panel = self.panel
  local top = panel:GetTop()
  if type(top) ~= "number" then return end
  if self.beforeFit then self.beforeFit() end -- (a part that sizes itself to the room left: Page:RoomBelow)
  local lowest = top -- the screen height of the lowest thing showing on the page
  local function Measure(content)
    if Options.CountsForHeight(content) then
      local bottom = content:GetBottom()
      if type(bottom) == "number" and bottom < lowest then lowest = bottom end
    end
  end
  for _, region in ipairs({ panel:GetRegions() }) do Measure(region) end -- its text and textures
  for _, child in ipairs({ panel:GetChildren() }) do Measure(child) end -- its buttons, boxes, lists
  -- (the tour's Continue under the page's last section, when that one is lit: Options/Guided.lua)
  if Options.GuideFootRoom then lowest = lowest - Options.GuideFootRoom(self) end
  self:LayoutSections(top, lowest)
  if Options.PlaceGuide then Options.PlaceGuide(self, top) end -- (Options/Guided.lua)
  UI.SetListHeight(self.scroll, panel, math.max(top - lowest + PAGE_BOTTOM_MARGIN, PAGE_MIN_HEIGHT))
  if Options.ShowGuideUnit then Options.ShowGuideUnit(self, top) end -- (the tour's lit section, scrolled into view)
end

-- Colors one part of a section's box (its fill, an edge or its divider) in a role at an alpha
local function PaintPart(texture)
  local r, g, b = Options.RGB(texture.rtRole)
  texture:SetColorTexture(r, g, b, texture.rtAlpha)
end

-- A section's box: a faint fill and a thin outline, drawn on the panel itself (under its text and widgets)
---@param panel Frame the page's scrolling panel
---@param edgeAlpha number|nil
---@return table box
function Options.SectionBox(panel, edgeAlpha)
  local box = { parts = {} }
  local function Part(layer, role, alpha)
    local texture = panel:CreateTexture(nil, layer)
    texture.rtRole, texture.rtAlpha = role, alpha
    PaintPart(texture)
    texture.rtSectionBox = true -- (not content: FitHeight skips it)
    texture:Hide()
    box.parts[#box.parts + 1] = texture
    return texture
  end
  box.fill = Part("BACKGROUND", "section", SECTION.fillAlpha)
  for _, side in ipairs({ "TOP", "BOTTOM", "LEFT", "RIGHT" }) do
    local edge = Part("BORDER", "sectionEdge", edgeAlpha or SECTION.edgeAlpha)
    -- A flat edge (top / bottom) runs corner to corner along that side; an upright one (left / right) likewise
    local isFlat = side == "TOP" or side == "BOTTOM"
    local startCorner = isFlat and (side .. "LEFT") or ("TOP" .. side)
    local endCorner = isFlat and (side .. "RIGHT") or ("BOTTOM" .. side)
    edge:SetPoint(startCorner, box.fill, startCorner)
    edge:SetPoint(endCorner, box.fill, endCorner)
    if isFlat then edge:SetHeight(SECTION.line) else edge:SetWidth(SECTION.line) end
  end
  function box:SetShown(shown)
    for _, part in ipairs(self.parts) do part:SetShown(shown) end
  end
  -- Inside a group a section has no box of its own: a thin dim line above it divides it from the one before
  box.divider = panel:CreateTexture(nil, "BORDER")
  box.divider.rtRole, box.divider.rtAlpha = "sectionEdge", GROUP.dividerAlpha
  PaintPart(box.divider)
  box.divider:SetHeight(SECTION.line)
  box.divider.rtSectionBox = true
  box.divider:Hide()
  return box
end

-- A theme switch repaints every page's boxes (they hold their colors in their parts)
Core.Theme.OnRefresh(function()
  for _, page in ipairs(Options.pages) do
    for _, list in ipairs({ page.groups or {}, page.sections or {} }) do
      for _, section in ipairs(list) do
        for _, part in ipairs(section.box.parts) do PaintPart(part) end
        PaintPart(section.box.divider)
      end
    end
  end
end)

-- Places each box: from just above its header down to where the next box starts (or the lowest thing on the
-- page). A group's box runs to the first thing after it that isn't one of its sections; its last section's
-- box stops GROUP.pad above that. panelTop / lowest are screen heights, as FitHeight measured them.
---@param panelTop number
---@param lowest number
function Page:LayoutSections(panelTop, lowest)
  -- Every section and group whose header shows, top to bottom (a group just before its first section).
  -- Each is { header, box, group = the group a section is in, isGroup = true for a group, top = set here }.
  local shown = {}
  local function Collect(list)
    for _, section in ipairs(list or {}) do
      local top = section.header:IsShown() and section.header:GetTop()
      section.laidOut = type(top) == "number" -- (with section.top and .bottom: what Options/Guided.lua reads)
      if type(top) == "number" then
        section.top = top
        shown[#shown + 1] = section
      else
        section.box:SetShown(false)
        section.box.divider:Hide()
      end
    end
  end
  Collect(self.groups)
  Collect(self.sections)
  table.sort(shown, function(a, b)
    if a.top ~= b.top then return a.top > b.top end
    return a.isGroup and not b.isGroup
  end)
  -- Where the box before `section` has to stop: just above section's own box
  local function JustAbove(section) return section.top + SECTION.pad + SECTION.between end
  for index, section in ipairs(shown) do
    local bottom -- the screen height this one's box runs down to
    if section.isGroup then
      local firstAfterGroup
      for laterIndex = index + 1, #shown do
        if shown[laterIndex].group ~= section then
          firstAfterGroup = shown[laterIndex]
          break
        end
      end
      bottom = firstAfterGroup and JustAbove(firstAfterGroup) or (lowest - SECTION.pad - GROUP.pad)
    else
      local nextSection = shown[index + 1]
      bottom = nextSection and JustAbove(nextSection) or (lowest - SECTION.pad)
      if section.group and nextSection and nextSection.group ~= section.group then bottom = bottom + GROUP.pad end
    end
    section.bottom = bottom
    local side = SECTION.side + (section.group and GROUP.indent or 0)
    local top = section.top + SECTION.pad - panelTop
    local box = section.box
    if section.group then
      -- No box in a group: a divider line above it, unless it's the group's first section
      box:SetShown(false)
      local previous = shown[index - 1]
      local isFirstInGroup = previous == nil or previous.group ~= section.group
      box.divider:ClearAllPoints()
      box.divider:SetPoint("TOPLEFT", self.panel, "TOPLEFT", side, top)
      box.divider:SetPoint("TOPRIGHT", self.panel, "TOPRIGHT", -side, top)
      box.divider:SetShown(not isFirstInGroup)
    else
      box.divider:Hide()
      box.fill:ClearAllPoints()
      box.fill:SetPoint("TOPLEFT", self.panel, "TOPLEFT", side, top)
      box.fill:SetPoint("BOTTOMRIGHT", self.panel, "TOPRIGHT", -side, bottom - panelTop)
      box:SetShown(true)
    end
  end
end

