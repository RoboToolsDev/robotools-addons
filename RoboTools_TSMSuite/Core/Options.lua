-- RoboToolsCore, front end: options pages (Options > AddOns) and the Ace3-style profile section.
--
-- A page scrolls. Every setting saves right away: checkboxes, sliders and dropdowns on change, text boxes on
-- Enter or when you click away (Esc undoes typing). A change that needs a reload shows a Reload UI button at
-- the bottom (Options.SetReloadNeeded). Help goes in hover tooltips (Options.AddTip), not gray text.
--
-- How a page is built: Options.NewPage(M) makes it, then each widget call (page:Header, page:CheckRow,
-- page:EditRow, ...) takes the thing to sit under (`anchor`) and returns the next anchor, so a page reads top to
-- bottom. Every widget adds a row with Load() (show the saved value) and optionally IsDirty() / Commit().
-- A page with opts.parent shows as a child (+) under that page in the AddOns list.

local _, ns = ...
local Core = ns.Core
local UI = Core.UI
local ADDON_NAME = Core.ADDON_NAME

local Options = {}
Core.Options = Options

---@alias RoboTools.Anchor Frame|FontString what the next thing on a page goes under

---@class RoboTools.Page
---@field M RoboTools.Module the module whose page it is
---@field outer Frame what the game's settings show
---@field panel Frame the scrolling panel everything sits on
---@field rows table[] every row with a Load()
---@field opts table what Options.NewPage was given
local Page = {}
Page.__index = Page

-- Settings-page colors, by role. These pages are built on Blizzard's widgets (a TSM-styled settings window
-- is planned), so they use Blizzard's palette, kept here once for every page: when that window lands, point
-- these at Core.Theme and every page follows.
Options.COLORS = {
  key = { 1, 0.82, 0 },    -- gold: headers, the word to notice, drop markers
  value = { 1, 1, 1 },     -- white: values, hovered handles
  dim = { 0.6, 0.6, 0.6 }, -- grey: less important, turned off
  good = { 0.4, 1, 0.4 },  -- green: OK, done
  warn = { 1, 0.69, 0.13 }, -- orange: check this
  bad = { 1, 0.4, 0.4 },   -- red: a problem
  section = { 0, 0, 0 },   -- a section box's fill (see SECTION.fillAlpha)
  sectionEdge = { 0.45, 0.45, 0.45 }, -- its outline
}

-- Section boxes: every Page:Header starts a section, drawn as a box around the header and what's under it
-- (down to the next header, or the end of the page).
local SECTION = {
  pad = 8,          -- box edge to the header above it / the last thing in it
  between = 8,      -- one box to the next
  side = 6,         -- box edge to the page's left and right
  space = 14,       -- extra room a header leaves above itself for the two box edges
  line = 1,         -- outline thickness
  fillAlpha = 0.25,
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

-- r, g, b (0-1) for a role
---@param role string an Options.COLORS key
---@return number r, number g, number b
function Options.RGB(role)
  local color = Options.COLORS[role]
  return color[1], color[2], color[3]
end

-- "|cffRRGGBB" for a role, to color part of a line; close it with "|r"
---@param role string an Options.COLORS key
---@return string
function Options.Code(role)
  return Core.Theme.HexCode(Options.RGB(role))
end

-- Every save / click on a page runs through Core.SafeCall, named for the page's module
local function Safe(page, context, fn, ...)
  return Core.SafeCall(page.M, context, fn, ...)
end

-- A soft pulsing glow around a button: "do this first" (the Suite page's setup steps that aren't done yet).
-- Options.Glow(button, on) turns it on / off; made the first time it's turned on.
local GLOW = { pad = 6, alphaLow = 0.35, alphaHigh = 1, pulse = 0.8 } -- size past the button; pulse in seconds
---@param button Button
---@param on boolean
function Options.Glow(button, on)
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
local SWATCH_SIZE = 18 -- a color square

-- A settings-page button (the game's own look, like the rest of the page)
---@param parent Frame
---@param text string
---@param width number
---@return Button
function Options.SmallButton(parent, text, width)
  local button = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  button:SetSize(width, BUTTON_HEIGHT)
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
  swatch:SetScript("OnEnter", function(self)
    Core.Tooltip.Show(self, function(tooltip)
      tooltip:AddLine("Click: pick a color. Right-click: default color.", Core.Theme.Color("text"))
    end, { module = M, context = "showing a color swatch's tip" })
  end)
  swatch:SetScript("OnLeave", function() Core.Tooltip.Hide() end)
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
  for _, page in ipairs(Options.pages) do
    if page.reloadButton then page.reloadButton:SetShown(Options.reloadNeeded) end
  end
end

-- Hooks the Suite sets: Options.EnableRow(page) adds a module page's Enable checkbox
Options.EnableRow = nil

local PAGE_WIDTH = 650 -- the scrolling panel every page's content sits on
local PAGE_START_HEIGHT = 1000 -- until the page first opens and Page:FitHeight measures what's on it
local PAGE_BOTTOM_MARGIN, PAGE_MIN_HEIGHT = 30, 100 -- under the lowest thing on a page; a near-empty page
local TEXT_WIDTH = 600 -- a paragraph on a page, unless its caller says otherwise
-- The columns every label + control + status row shares, so rows line up down the page
local LABEL_WIDTH, CONTROL_WIDTH, STATUS_WIDTH = 170, 180, 240
local PICK_ARROW_ROOM = 22 -- room kept at a text box's right end for its pick arrow (Page:EditRow's choices)
local PICK_ARROW_SIZE = 18 -- the arrow's click area
local PICK_ROW_HEIGHT, PICK_MAX_ROWS, PICK_EDGE = 20, 15, 4 -- the list's rows, the most it shows, its edge

-- A pick arrow inside a text box: TSM's caret at its right end; a click opens a list of choices under the box,
-- above everything (the game's settings window too: its own menu opened behind it); a pick fills the box. A
-- click anywhere else, or the box going away, closes it. choices() -> { names }; onPick(name).
local function PickArrow(box, choices, onPick, module)
  local arrow = CreateFrame("Button", nil, box)
  arrow:SetSize(PICK_ARROW_SIZE, PICK_ARROW_SIZE)
  arrow:SetPoint("RIGHT", box, "RIGHT", -2, 0)
  arrow.icon = arrow:CreateTexture(nil, "ARTWORK")
  arrow.icon:SetPoint("CENTER")
  UI.SetIcon(arrow.icon, "caretDown", "textDim")
  local menu = CreateFrame("Frame", nil, arrow, UI.BACKDROP_TEMPLATE)
  menu:SetFrameStrata("FULLSCREEN_DIALOG")
  menu:SetPoint("TOPLEFT", box, "BOTTOMLEFT", -PICK_EDGE, -2)
  menu:SetPoint("TOPRIGHT", box, "BOTTOMRIGHT", 0, -2)
  menu:EnableMouse(true)
  menu:Hide()
  UI.MenuBox(menu)
  menu.rows = {}
  arrow.menu = menu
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
    pickRow.text = pickRow:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    pickRow.text:SetPoint("LEFT", pickRow, "LEFT", 6, 0)
    pickRow:SetScript("OnEnter", function(self) UI.SetHover(self, true) end)
    pickRow:SetScript("OnLeave", function(self) UI.SetHover(self, false) end)
    pickRow:SetScript("OnClick", function(self)
      Close()
      Core.SafeCall(module, "picking a name", onPick, self.choice)
    end)
    menu.rows[index] = pickRow
    return pickRow
  end
  local function Open()
    local list = Core.SafeCall(module, "listing the choices", choices) or {}
    local shown = math.min(#list, PICK_MAX_ROWS)
    if shown == 0 then return end
    for index = 1, shown do
      local pickRow = Row(index)
      pickRow.choice = list[index]
      pickRow.text:SetText(list[index])
      pickRow:Show()
    end
    for index = shown + 1, #menu.rows do menu.rows[index]:Hide() end
    menu:SetHeight(shown * PICK_ROW_HEIGHT + 2 * PICK_EDGE)
    menu:Show()
  end
  arrow:SetScript("OnClick", function() if menu:IsShown() then Close() else Open() end end)
  arrow:SetScript("OnEnter", function(self) self.icon:SetVertexColor(Options.RGB("value")) end)
  arrow:SetScript("OnLeave", function(self) UI.SetIcon(self.icon, "caretDown", "textDim") end)
  UI.HideOnClickAway(menu, arrow, "closing a pick list")
  arrow:SetScript("OnHide", Close)
  return arrow
end

-- opts.title (default M.title), opts.parent (a page: this one shows under it),
-- opts.onChange() runs after a setting changes (e.g. redraw the module's UI),
-- opts.profileText = { copy = ..., reset = ... } overrides the confirm popups' wording,
-- opts.popupPrefix names the popups (<prefix>_COPY_PROFILE etc.), unique per module,
-- opts.noEnable = no Enable checkbox (pages that aren't a module's own, like Profiles).
-- Every setting saves right away; there's no Save button.
---@param M RoboTools.Module
---@param opts table|nil
---@return RoboTools.Page
function Options.NewPage(M, opts)
  opts = opts or {}
  local outer = CreateFrame("Frame")
  outer.name = opts.title or M.title
  local scroll = CreateFrame("ScrollFrame", nil, outer, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", 0, -4)
  scroll:SetPoint("BOTTOMRIGHT", -28, 40) -- room for the scrollbar, and for the Reload UI button
  local panel = CreateFrame("Frame", nil, scroll)
  panel:SetSize(PAGE_WIDTH, PAGE_START_HEIGHT)
  scroll:SetScrollChild(panel)

  local page = setmetatable({ M = M, outer = outer, scroll = scroll, panel = panel, rows = {}, opts = opts }, Page)
  page.onChange = opts.onChange or function() end

  local title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
  title:SetPoint("TOPLEFT", 16, -16)
  title:SetText(outer.name .. "  " .. Options.Code("dim") .. "v" .. Core.Version() .. "|r")
  page.title = title

  local reloadButton = Options.SmallButton(outer, "Reload UI", 120)
  reloadButton:SetPoint("BOTTOMRIGHT", outer, "BOTTOMRIGHT", -16, 10)
  reloadButton:SetScript("OnClick", function() StaticPopup_Show("ROBOTOOLS_RELOAD_UI") end)
  Options.AddTip(reloadButton, "Reload UI", "Some changes on these pages take effect after a reload.", M)
  reloadButton:SetShown(Options.reloadNeeded)
  page.reloadButton = reloadButton
  Options.pages[#Options.pages + 1] = page

  if Options.EnableRow and not opts.noEnable then Options.EnableRow(page) end

  -- Fills in the saved values each time the page opens. Frames start shown, so hide it now, or the
  -- first open isn't a hidden -> shown change and OnShow wouldn't run (the page would open empty).
  outer:SetScript("OnShow", function() page:Reload() end) -- (Reload also lays the page out)
  outer:Hide()
  return page
end

-- Makes the scrolling panel as tall as what's on it (the lowest shown text, button or row, plus a margin),
-- and draws the section boxes around what's there now
function Page:FitHeight()
  local panel = self.panel
  local top = panel:GetTop()
  if type(top) ~= "number" then return end
  local lowest = top -- the screen height of the lowest thing showing on the page
  local function Measure(content)
    if not content.rtSectionBox and content.IsShown and content:IsShown() and content.GetBottom then
      local bottom = content:GetBottom()
      if type(bottom) == "number" and bottom < lowest then lowest = bottom end
    end
  end
  for _, region in ipairs({ panel:GetRegions() }) do Measure(region) end -- its text and textures
  for _, child in ipairs({ panel:GetChildren() }) do Measure(child) end -- its buttons, boxes, lists
  self:LayoutSections(top, lowest)
  panel:SetHeight(math.max(top - lowest + PAGE_BOTTOM_MARGIN, PAGE_MIN_HEIGHT))
end

-- A section's box: a faint fill and a thin outline, drawn on the panel itself (under its text and widgets)
local function SectionBox(panel, edgeAlpha)
  local box = { parts = {} }
  local function Part(layer, role, alpha)
    local texture = panel:CreateTexture(nil, layer)
    local r, g, b = Options.RGB(role)
    texture:SetColorTexture(r, g, b, alpha)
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
  local r, g, b = Options.RGB("sectionEdge")
  box.divider = panel:CreateTexture(nil, "BORDER")
  box.divider:SetColorTexture(r, g, b, GROUP.dividerAlpha)
  box.divider:SetHeight(SECTION.line)
  box.divider.rtSectionBox = true
  box.divider:Hide()
  return box
end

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

-- ============================================================================
-- First-run setup steps: while one is waiting, every settings page shows only that step in place of its
-- settings (a new player goes through setup before anything else). The Suite decides
-- which step is up; the core only shows it:
--   Options.SetGate(currentStep): currentStep() -> nil when there's nothing to ask, else { title,
--     text = fn() -> the step's words, yes = its button, no = the other (false = none), onYes / onNo =
--     fn() (inside the click, so onYes may reload), page = a page that shows its settings anyway (the one
--     the step sends you to), module }
-- ============================================================================

Options.gate = nil
---@param currentStep fun(): table|nil
function Options.SetGate(currentStep)
  Options.gate = currentStep
end

-- A setup step's layout: everything centered on the page, the title big, the two buttons the same size (as wide
-- as the longer label needs, never narrower than GATE_BUTTON_MIN_WIDTH) side by side under a "pick one" line
local GATE_TOP, GATE_TEXT_WIDTH = 30, 520
local GATE_BUTTON_MIN_WIDTH, GATE_BUTTON_HEIGHT, GATE_BUTTON_GAP = 140, 30, 16
local GATE_LABEL_ROOM = 30 -- a button's label to its edges
local GATE_PICK_ONE = "Pick one to go on."

-- After an answer: every page that's open shows what it should now (the question or its settings)
local function ReloadOpenPages()
  for _, page in ipairs(Options.pages) do
    if page.outer:IsShown() then page:Reload() end
  end
end

-- The question on one page, made the first time it's needed
local function GateFrame(page)
  if page.gateFrame then return page.gateFrame end
  local gateFrame = CreateFrame("Frame", nil, page.outer)
  gateFrame:SetPoint("TOPLEFT", page.outer, "TOPLEFT", 16, -16)
  gateFrame:SetPoint("BOTTOMRIGHT", page.outer, "BOTTOMRIGHT", -16, 40)
  gateFrame.title = gateFrame:CreateFontString(nil, "ARTWORK", "GameFontNormalHuge")
  gateFrame.title:SetPoint("TOP", gateFrame, "TOP", 0, -GATE_TOP)
  gateFrame.title:SetWidth(GATE_TEXT_WIDTH)
  gateFrame.title:SetJustifyH("CENTER")
  -- (the text block is centered on the page; its lines stay left-aligned, so a list reads as a list)
  gateFrame.text = gateFrame:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
  gateFrame.text:SetPoint("TOP", gateFrame.title, "BOTTOM", 0, -18)
  gateFrame.text:SetWidth(GATE_TEXT_WIDTH)
  gateFrame.text:SetJustifyH("LEFT")
  gateFrame.text:SetSpacing(3)
  gateFrame.pickOne = gateFrame:CreateFontString(nil, "ARTWORK", "GameFontNormal")
  gateFrame.pickOne:SetPoint("TOP", gateFrame.text, "BOTTOM", 0, -22)
  gateFrame.pickOne:SetText(GATE_PICK_ONE)
  gateFrame.yes = Options.SmallButton(gateFrame, "", GATE_BUTTON_MIN_WIDTH)
  gateFrame.no = Options.SmallButton(gateFrame, "", GATE_BUTTON_MIN_WIDTH)
  for _, button in ipairs({ gateFrame.yes, gateFrame.no }) do button:SetHeight(GATE_BUTTON_HEIGHT) end
  -- (each button answers the step it was drawn for)
  gateFrame.yes:SetScript("OnClick", function(button)
    local step = button:GetParent().step
    if step and step.onYes then Core.SafeCall(step.module, "going on with the setup", step.onYes) end
    ReloadOpenPages()
  end)
  gateFrame.no:SetScript("OnClick", function(button)
    local step = button:GetParent().step
    if step and step.onNo then Core.SafeCall(step.module, "skipping a setup step", step.onNo) end
    ReloadOpenPages()
  end)
  page.gateFrame = gateFrame
  return gateFrame
end

-- Shows the setup step that's up in place of the page's settings (not on the page that step sends you to).
-- Returns whether it did.
local function ShowGate(page)
  local step = Options.gate and Core.SafeCall(nil, "checking the setup", Options.gate)
  if type(step) ~= "table" or step.page == page then
    if page.gateFrame then page.gateFrame:Hide() end
    page.scroll:Show()
    return false
  end
  local gateFrame = GateFrame(page)
  gateFrame.step = step
  gateFrame.title:SetText(step.title or "")
  gateFrame.text:SetText((step.text and Core.SafeCall(step.module, "showing a setup step", step.text)) or "")
  gateFrame.yes:SetText(step.yes or YES or "Yes")
  local hasNo = step.no ~= false
  gateFrame.no:SetText(hasNo and (step.no or NO or "No") or "")
  gateFrame.no:SetShown(hasNo)
  gateFrame.pickOne:SetShown(hasNo) -- (one button: nothing to pick between)
  -- Both buttons the same size, as wide as the longer label needs, centered side by side (or one, centered)
  local function LabelWidth(button)
    return tonumber(button.GetTextWidth and button:GetTextWidth()) or 0
  end
  local width = math.max(GATE_BUTTON_MIN_WIDTH, LabelWidth(gateFrame.yes) + GATE_LABEL_ROOM,
    hasNo and (LabelWidth(gateFrame.no) + GATE_LABEL_ROOM) or 0)
  gateFrame.yes:SetWidth(width)
  gateFrame.no:SetWidth(width)
  local below = hasNo and gateFrame.pickOne or gateFrame.text
  gateFrame.yes:ClearAllPoints()
  gateFrame.no:ClearAllPoints()
  if hasNo then
    gateFrame.yes:SetPoint("TOPRIGHT", below, "BOTTOM", -GATE_BUTTON_GAP / 2, -14)
    gateFrame.no:SetPoint("TOPLEFT", below, "BOTTOM", GATE_BUTTON_GAP / 2, -14)
  else
    gateFrame.yes:SetPoint("TOP", below, "BOTTOM", 0, -22)
  end
  -- (both glow the same: neither answer is pushed on the player)
  Options.Glow(gateFrame.yes, true)
  Options.Glow(gateFrame.no, hasNo)
  page.scroll:Hide()
  gateFrame:Show()
  return true
end

-- Fills every row with its saved value, then (next frame, once it's laid out) sizes the scroll area and the
-- section boxes to what's showing, so a long page never cuts off and a box follows what's in it. While the
-- question (Options.SetGate) is still asked, it shows that instead.
function Page:Reload()
  if ShowGate(self) then return end
  for _, row in ipairs(self.rows) do Safe(self, "showing its options", row.Load) end
  self:Relayout()
end

-- Re-fits the page and its boxes next frame: for a page that moves its own things around (adds a row, ...)
function Page:Relayout()
  if C_Timer then C_Timer.After(0, function() Safe(self, "laying out its options", self.FitHeight, self) end) end
end

-- Adds a row (anything with Load()); returns anchor so calls chain
---@param anchor RoboTools.Anchor
---@param row { Load: fun() }
---@return RoboTools.Anchor anchor
function Page:Add(anchor, row)
  self.rows[#self.rows + 1] = row
  return anchor
end

-- A row that only refreshes something when the page loads
---@param load fun()
function Page:Loader(load)
  self.rows[#self.rows + 1] = { Load = load }
end

-- A hover tooltip on a frame (help lives here, not in gray text on the page). title in the theme's gold, text
-- in its text color. text may be a function, read each time it shows. M = the page's module, for error messages.
---@param frame Frame
---@param title string
---@param text string|(fun(): string)|nil
---@param M RoboTools.Module
function Options.AddTip(frame, title, text, M)
  UI.AddTip(frame, title, text, M, "showing a setting's tip")
end

-- A see-through frame over a font string, so hovering the text shows a tooltip
---@param fontString FontString
---@param title string
---@param text string|(fun(): string)|nil
---@return Frame hoverArea
function Page:TipOver(fontString, title, text)
  local hoverArea = CreateFrame("Frame", nil, self.panel)
  hoverArea:SetAllPoints(fontString)
  Options.AddTip(hoverArea, title, text, self.M)
  return hoverArea
end

-- Text under anchor. font defaults to white (the page's normal size), gap (the space under anchor, a
-- negative number) to -6, width to TEXT_WIDTH.
---@param anchor RoboTools.Anchor
---@param text string
---@param font string|nil a Blizzard font object's name
---@param gap number|nil
---@param width number|nil
---@return FontString
function Page:Text(anchor, text, font, gap, width)
  local fontString = self.panel:CreateFontString(nil, "ARTWORK", font or "GameFontHighlight")
  fontString:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, gap or -6)
  fontString:SetWidth(width or TEXT_WIDTH)
  fontString:SetJustifyH("LEFT")
  fontString:SetText(text or "")
  return fontString
end

-- The page's Enable row (Options.EnableRow) sits under the title and description, just above the first
-- section: the first header or group goes under it. Returns the anchor to put that header under.
local function PlaceEnableRow(page, anchor)
  local row = page.enableRow
  if not row or page.enablePlaced then return anchor end
  page.enablePlaced = true
  row:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -8)
  return row
end

-- For a page with no sections (a turned-off module's): puts the Enable row under anchor. Returns what to
-- anchor the next thing under.
---@param anchor RoboTools.Anchor
---@return RoboTools.Anchor
function Page:EnableUnder(anchor)
  return PlaceEnableRow(self, anchor)
end

local HEADER_GAP = -16 -- the space a section's or group's header leaves under what's above it, unless told

-- A section's header. Everything from here to the next header is that section and gets a box around it
-- (Page:LayoutSections), so every page is laid out in the same boxed sections. gap = the space under anchor.
-- Inside a group (Page:Group), its first header steps in by GROUP.indent; everything after chains from there.
---@param anchor RoboTools.Anchor
---@param text string
---@param gap number|nil
---@return FontString header
function Page:Header(anchor, text, gap)
  anchor = PlaceEnableRow(self, anchor)
  local group = self.openGroup
  local header = self.panel:CreateFontString(nil, "ARTWORK", "GameFontNormal")
  header:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", (group and anchor == group.header) and GROUP.indent or 0,
    (gap or HEADER_GAP) - SECTION.space)
  header:SetText(text)
  return self:AddSection(header)
end

-- A header a page places itself (inside a frame that lays itself out, like Price Tooltip's line editor) that
-- starts a section like Page:Header's. Leave Options.SECTION_SPACE extra room above it for the box edges.
Options.SECTION_SPACE = SECTION.space
---@param header FontString
---@return FontString header
function Page:AddSection(header)
  self.sections = self.sections or {}
  self.sections[#self.sections + 1] = { header = header, box = SectionBox(self.panel), group = self.openGroup }
  return header
end

-- A group: a bigger box around the sections (Page:Header) that come after it, up to Page:EndGroup, so the
-- page shows which settings belong together. Its header is a size up from a section's. Returns the header.
---@param anchor RoboTools.Anchor
---@param text string
---@param gap number|nil
---@return FontString header
function Page:Group(anchor, text, gap)
  anchor = PlaceEnableRow(self, anchor)
  local header = self.panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
  header:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, (gap or HEADER_GAP) - SECTION.space - GROUP.space)
  header:SetText(text)
  local group = { header = header, box = SectionBox(self.panel, GROUP.edgeAlpha), isGroup = true }
  self.groups = self.groups or {}
  self.groups[#self.groups + 1] = group
  self.openGroup = group
  return header
end

-- Ends the open group; returns an anchor back at the page's own left edge for what comes next
---@param anchor RoboTools.Anchor
---@return RoboTools.Anchor
function Page:EndGroup(anchor)
  local group = self.openGroup
  self.openGroup = nil
  if not group or anchor == group.header then return anchor end
  return self:Marker(anchor, -GROUP.indent, 0) -- (stepped back out by the group's indent)
end

-- An unseen 1px frame at an offset from under `anchor`, for the next thing on the page to anchor under: where
-- a row has to start somewhere its neighbor's own edges don't give (below a dropdown, back out of an indent).
-- Without an anchor it's left unplaced, for a page that moves it around itself.
---@param anchor RoboTools.Anchor|nil
---@param x number|nil
---@param y number|nil
---@return Frame marker
function Page:Marker(anchor, x, y)
  local marker = CreateFrame("Frame", nil, self.panel)
  marker:SetSize(1, 1)
  if anchor then marker:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", x or 0, y or 0) end
  return marker
end

-- Green "OK" or a red error next to a box
---@param status FontString
---@param ok boolean
---@param text string|nil
function Options.SetCheckStatus(status, ok, text)
  status:SetText(text or "")
  status:SetTextColor(Options.RGB(ok and "good" or "bad"))
end

-- Label + edit box + status text (check(statusFontString) fills it). Saves on Enter or when you click away;
-- Esc puts the saved value back. tip = hover help on the label and box. Returns the label, for anchoring.
---@param anchor RoboTools.Anchor
---@param label string
---@param getter fun(): string
---@param setter fun(text: string)
---@param check (fun(status: FontString))|nil
---@param tip string|nil
---@param choices (fun(): string[])|nil a pick arrow inside the box: picking one fills the box and saves it
---@return RoboTools.Anchor
function Page:EditRow(anchor, label, getter, setter, check, tip, choices)
  local panel, page = self.panel, self
  local text = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
  text:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -10)
  text:SetWidth(LABEL_WIDTH)
  text:SetJustifyH("LEFT")
  text:SetText(label)

  local box = CreateFrame("EditBox", nil, panel, "InputBoxTemplate")
  box:SetSize(CONTROL_WIDTH, 20)
  box:SetPoint("LEFT", text, "RIGHT", 8, 0)
  box:SetAutoFocus(false)

  local status = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
  status:SetPoint("LEFT", box, "RIGHT", 10, 0)
  status:SetWidth(STATUS_WIDTH)
  status:SetJustifyH("LEFT")

  local row, refreshPickArrow = {}, nil -- (refreshPickArrow: the arrow only shows while there's a choice)
  if choices then -- one field: the pick arrow sits inside the box's right end (typing stays open)
    local arrow = PickArrow(box, choices, function(choice)
      box:SetText(choice)
      row.Commit()
    end, page.M)
    box:SetTextInsets(0, PICK_ARROW_ROOM, 0, 0)
    if tip then Options.AddTip(arrow, label, tip, page.M) end
    refreshPickArrow = function()
      arrow:SetShown(#(Core.SafeCall(page.M, "listing the choices", choices) or {}) > 0)
    end
  end

  function row.Load()
    box:SetText(getter() or "")
    box:SetCursorPosition(0)
    if check then check(status) end
    if refreshPickArrow then refreshPickArrow() end
  end
  function row.IsDirty()
    return strtrim(box:GetText() or "") ~= strtrim(getter() or "")
  end
  -- Saves what's typed (if it changed), shows the saved value back, and applies it
  function row.Commit()
    if not row.IsDirty() then return end
    Safe(page, "saving " .. label, setter, box:GetText())
    row.Load()
    Safe(page, "applying " .. label, page.onChange)
  end
  box:SetScript("OnEnterPressed", function(self)
    row.Commit()
    self:ClearFocus()
  end)
  box:SetScript("OnEscapePressed", function(self)
    row.Load() -- back to the saved value, so leaving the box saves nothing
    self:ClearFocus()
  end)
  box:SetScript("OnEditFocusLost", function() row.Commit() end)
  if tip then
    page:TipOver(text, label, tip)
    Options.AddTip(box, label, tip, page.M)
  end
  return self:Add(text, row)
end

-- Label + a value the player can't edit + status text, lined up with EditRow's label, box and status:
-- for something found on its own (fill(value, status) fills both each time the page loads). tip = hover help
-- on the whole row. Returns the label, for anchoring.
---@param anchor RoboTools.Anchor
---@param label string
---@param fill fun(value: FontString, status: FontString)
---@param tip string|(fun(): string)|nil
---@return RoboTools.Anchor
function Page:InfoRow(anchor, label, fill, tip)
  local panel = self.panel
  local text = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
  text:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -10)
  text:SetWidth(LABEL_WIDTH)
  text:SetJustifyH("LEFT")
  text:SetText(label)

  -- (an edit box's typed text starts 6px inside the box: the value starts and ends where that text would)
  local value = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
  value:SetPoint("LEFT", text, "RIGHT", 14, 0)
  value:SetWidth(CONTROL_WIDTH - 6)
  value:SetJustifyH("LEFT")
  value:SetWordWrap(false)

  local status = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
  status:SetPoint("LEFT", value, "RIGHT", 10, 0)
  status:SetWidth(STATUS_WIDTH)
  status:SetJustifyH("LEFT")

  if tip then
    local hoverArea = CreateFrame("Frame", nil, panel)
    hoverArea:SetPoint("TOPLEFT", text, "TOPLEFT")
    hoverArea:SetPoint("BOTTOMRIGHT", status, "BOTTOMRIGHT")
    Options.AddTip(hoverArea, label, tip, self.M)
  end
  local page = self
  return self:Add(text, { Load = function() Safe(page, "showing " .. label, fill, value, status) end })
end

local CHECKBOX_SIZE = 26 -- the game's checkbox, and the row it sits in
Options.CHECKBOX_SIZE = CHECKBOX_SIZE -- (the Suite's Enable row on every module page is the same size)

-- Checkbox that saves on click. after() runs next (default: the page's onChange). tip = hover help on the
-- box and its label. Returns the row's holder frame (for anchoring); the checkbox is holder.check.
---@param anchor RoboTools.Anchor
---@param label string
---@param getter fun(): boolean
---@param setter fun(on: boolean)
---@param after (fun())|nil
---@param tip string|(fun(): string)|nil
---@return Frame holder
function Page:CheckRow(anchor, label, getter, setter, after, tip)
  local panel = self.panel
  after = after or self.onChange
  local holder = CreateFrame("Frame", nil, panel)
  holder:SetSize(CHECKBOX_SIZE, CHECKBOX_SIZE)
  holder:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -4)
  local checkbox = CreateFrame("CheckButton", nil, holder, "UICheckButtonTemplate")
  checkbox:SetSize(CHECKBOX_SIZE, CHECKBOX_SIZE)
  checkbox:SetPoint("TOPLEFT", -4, 0) -- (the box's art has a little room on its left)
  holder.check = checkbox
  local text = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
  text:SetPoint("LEFT", checkbox, "RIGHT", 4, 0)
  text:SetText(label)
  holder.label = text
  local page = self
  local function Load() checkbox:SetChecked(getter()) end
  if tip then
    Options.AddTip(checkbox, label, tip, page.M)
    page:TipOver(text, label, tip)
  end
  checkbox:SetScript("OnClick", function(self)
    local on = self:GetChecked() and true or false
    Safe(page, "saving " .. label, function()
      setter(on)
      after()
    end)
  end)
  return self:Add(holder, { Load = Load })
end

-- Label + slider + percent text, saving as it moves. Built by hand (no template) so it looks the
-- same on every client. after() runs on each step (default: the page's onChange). tip = hover help.
---@param anchor RoboTools.Anchor
---@param label string
---@param minValue number
---@param maxValue number
---@param step number
---@param getter fun(): number
---@param setter fun(value: number)
---@param after (fun())|nil
---@param tip string|nil
---@return RoboTools.Anchor
function Page:SliderRow(anchor, label, minValue, maxValue, step, getter, setter, after, tip)
  local panel = self.panel
  after = after or self.onChange
  local text = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
  text:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -12)
  if tip then self:TipOver(text, label, tip) end
  text:SetWidth(LABEL_WIDTH)
  text:SetJustifyH("LEFT")
  text:SetText(label)

  local slider = CreateFrame("Slider", nil, panel, UI.BACKDROP_TEMPLATE)
  slider:SetOrientation("HORIZONTAL")
  slider:SetSize(CONTROL_WIDTH, 17)
  slider:SetPoint("LEFT", text, "RIGHT", 8, 0)
  if slider.SetBackdrop then
    slider:SetBackdrop({
      bgFile = "Interface\\Buttons\\UI-SliderBar-Background",
      edgeFile = "Interface\\Buttons\\UI-SliderBar-Border",
      tile = true, tileSize = 8, edgeSize = 8,
      insets = { left = 3, right = 3, top = 6, bottom = 6 },
    })
  end
  slider:SetThumbTexture("Interface\\Buttons\\UI-SliderBar-Button-Horizontal")
  slider:SetMinMaxValues(minValue, maxValue)
  slider:SetValueStep(step)
  if slider.SetObeyStepOnDrag then slider:SetObeyStepOnDrag(true) end
  slider:EnableMouseWheel(true)

  local percentText = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
  percentText:SetPoint("LEFT", slider, "RIGHT", 10, 0)
  local function ShowPercent(value) percentText:SetText(("%d%%"):format(math.floor(value * 100 + 0.5))) end

  local loading, page = false, self -- loading = Load is setting the slider: show it, don't save it
  slider:SetScript("OnValueChanged", function(_, value)
    value = math.floor(value / step + 0.5) * step -- (snapped to a step: dragging can land in between)
    ShowPercent(value)
    if loading then return end
    Safe(page, "saving " .. label, function()
      setter(value)
      after()
    end)
  end)
  slider:SetScript("OnMouseWheel", function(self, wheelDirection) -- 1 = wheel up, -1 = wheel down
    self:SetValue(self:GetValue() + wheelDirection * step)
  end)
  return self:Add(text, { Load = function()
    loading = true
    slider:SetValue(getter())
    ShowPercent(getter())
    loading = false
  end })
end

local dropdownCount = 0 -- old-style dropdowns need a frame name each
-- A dropdown's list scrolls past this height (a TSM group list can be very long)
local DROPDOWN_MAX_HEIGHT = 400
-- An old-style dropdown's art has room on its left: it's set this far left to line up with the labels
local OLD_DROPDOWN_OFFSET = -16

-- getList()'s entries as { text, value }: a plain name is both
local function DropdownEntries(getList)
  local entries = {}
  for index, item in ipairs(getList()) do
    if type(item) == "table" then
      entries[index] = { text = item.text, value = item.value }
    else
      entries[index] = { text = item, value = item }
    end
  end
  return entries
end

-- Dropdown of names (profiles, formats, backups...). With isSelected it's a pick-one list that shows the
-- choice (Set active profile); without, a pick-to-act menu (Copy From, Delete).
-- getList() gives the entries: plain names, or { text = shown, value = handed to isSelected / onPick } when
-- two entries can share a name (backups).
-- Uses the modern dropdown where the client has it, else the old UIDropDownMenu.
-- Returns the frame, a function that refreshes it (after the list or the choice changed) and the x offset to
-- line it up with labels.
---@param parent Frame
---@param width number
---@param placeholder string
---@param getList fun(): (string|{ text: string, value: any })[]
---@param isSelected (fun(value: any): boolean)|nil
---@param onPick fun(value: any)
---@return Frame dropdown, fun() refresh, number xOffset
function Options.Dropdown(parent, width, placeholder, getList, isSelected, onPick)
  local ok, dropdown = pcall(CreateFrame, "DropdownButton", nil, parent, "WowStyle1DropdownTemplate")
  if ok and dropdown and dropdown.SetupMenu then
    dropdown:SetWidth(width)
    if dropdown.SetDefaultText then dropdown:SetDefaultText(placeholder) end
    dropdown:SetupMenu(function(_, menu)
      if menu.SetScrollMode then menu:SetScrollMode(DROPDOWN_MAX_HEIGHT) end -- a long list scrolls
      for _, entry in ipairs(DropdownEntries(getList)) do
        if isSelected then
          menu:CreateRadio(entry.text, function() return isSelected(entry.value) end,
            function() onPick(entry.value) end)
        else
          menu:CreateButton(entry.text, function() onPick(entry.value) end)
        end
      end
    end)
    return dropdown, function()
      dropdown:GenerateMenu()
      dropdown:SetEnabled(#getList() > 0)
    end, 0
  end
  -- The old UIDropDownMenu (clients without the modern one)
  dropdownCount = dropdownCount + 1
  dropdown = CreateFrame("Frame", ADDON_NAME .. "Dropdown" .. dropdownCount, parent, "UIDropDownMenuTemplate")
  UIDropDownMenu_SetWidth(dropdown, width - 30) -- (the template adds about 30px of its own art)
  UIDropDownMenu_Initialize(dropdown, function(_, level)
    for _, entry in ipairs(DropdownEntries(getList)) do
      local info = UIDropDownMenu_CreateInfo()
      info.text = entry.text
      info.notCheckable = not isSelected
      info.checked = isSelected and isSelected(entry.value) or nil
      info.func = function() onPick(entry.value); CloseDropDownMenus() end
      UIDropDownMenu_AddButton(info, level)
    end
  end)
  return dropdown, function()
    local shownText = placeholder
    if isSelected then
      for _, entry in ipairs(DropdownEntries(getList)) do
        if isSelected(entry.value) then shownText = entry.text end
      end
    end
    UIDropDownMenu_SetText(dropdown, shownText)
    if #getList() > 0 then UIDropDownMenu_EnableDropDown(dropdown) else UIDropDownMenu_DisableDropDown(dropdown) end
  end, OLD_DROPDOWN_OFFSET
end

-- The profile section, laid out like the Ace3 profile panel most addons use: one column,
-- a short description above each control. Reset / New / Set active / Copy From / Delete,
-- with confirm popups, all driven by M.db (the Suite's: profiles are shared by every module).
-- intro = an extra sentence for the description. Starts its own boxed section ("Profile"), like every setting.
---@param anchor RoboTools.Anchor
---@param intro string|nil
---@return RoboTools.Anchor
function Page:ProfileSection(anchor, intro)
  local page, M, panel = self, self.M, self.panel
  local db = function() return M.db end
  local prefix = self.opts.popupPrefix or ("ROBOTOOLS_" .. M.name:upper())
  local texts = self.opts.profileText or {}
  local function Done()
    page:Reload()
    page.onChange()
  end

  UI.Confirm(prefix .. "_COPY_PROFILE",
    texts.copy or "Copy every setting from \"%s\" into \"%s\"? This replaces its settings.",
    function(_, source)
      local target = db():GetProfileName()
      db():CopyProfile(source)
      M:Print(("Copied \"%s\" into \"%s\"."):format(source, target))
      Done()
    end, { module = M, context = "copying a profile" })
  UI.Confirm(prefix .. "_RESET_PROFILE", texts.reset or "Reset profile \"%s\" to the defaults?",
    function(_, name)
      db():ResetProfile(name)
      M:Print(("Reset profile \"%s\" to the defaults."):format(name))
      Done()
    end, { accept = OKAY or "Okay", module = M, context = "resetting a profile" })
  UI.Confirm(prefix .. "_DELETE_PROFILE",
    "Delete profile \"%s\"? Anything using it goes back to its own realm - faction profile.",
    function(_, name)
      if db():DeleteProfile(name) then
        M:Print("Deleted profile \"" .. name .. "\". Now using \"" .. db():GetProfileName() .. "\".")
      end
      Done()
    end, { accept = DELETE or "Delete", module = M, context = "deleting a profile" })

  local profileHeader = self:Header(anchor, "Profile")
  local CONTROLS_WIDTH = 400 -- the name box and the three dropdowns

  -- A gold label under `above`, `gap` below it (a negative number, default -8)
  local function Label(above, text, gap)
    local label = panel:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    label:SetPoint("TOPLEFT", above, "BOTTOMLEFT", 0, gap or -8)
    label:SetText(text)
    return label
  end

  -- The current profile (hover: how profiles work), then Reset Profile. Help lives in tooltips.
  local currentText = self:Text(profileHeader, "", nil, -10)
  self:TipOver(currentText, "Profiles", function()
    return ("Each realm and faction gets its own profile, shared by your characters there (you're on %s)."):
      format(Core.RealmFaction()) .. (intro and (" " .. intro) or "")
  end)
  local resetButton = Options.SmallButton(panel, "Reset Profile", 200)
  resetButton:SetPoint("TOPLEFT", currentText, "BOTTOMLEFT", 0, -8)
  resetButton:SetScript("OnClick", function()
    local name = db():GetProfileName()
    StaticPopup_Show(prefix .. "_RESET_PROFILE", name, nil, name)
  end)
  Options.AddTip(resetButton, "Reset Profile", "Puts the active profile back to its defaults. Asks first.", M)
  page.profileText = currentText

  -- New, or pick an existing profile
  local newLabel = Label(resetButton, "New", -12)
  page:TipOver(newLabel, "New profile", "Type a name and press Enter. This realm and faction switch to it.")
  local newBox = CreateFrame("EditBox", nil, panel, "InputBoxTemplate")
  newBox:SetSize(CONTROLS_WIDTH, 20)
  newBox:SetAutoFocus(false)
  newBox:SetPoint("TOPLEFT", newLabel, "BOTTOMLEFT", 6, -4)
  newBox:SetScript("OnEnterPressed", function(self)
    local name = strtrim(self:GetText() or "")
    self:SetText("")
    self:ClearFocus()
    if name == "" then return end
    Safe(page, "switching profiles", function()
      if db():HasProfile(name) then
        M:Print("Switched to existing profile \"" .. name .. "\".")
      else
        M:Print("Created profile \"" .. name .. "\". " .. Core.RealmFaction() .. " now uses it.")
      end
      db():UseProfile(name)
      Done()
    end)
  end)
  newBox:SetScript("OnEscapePressed", function(self) self:SetText(""); self:ClearFocus() end)
  page.newProfileBox = newBox

  local activeLabel = Label(newLabel, "Set active profile", -30)
  local activeDropdown, refreshActive, dropdownOffset = Options.Dropdown(panel, CONTROLS_WIDTH, "",
    function() return db():ListProfiles() end,
    function(name) return name == db():GetProfileName() end,
    function(name) Safe(page, "switching profiles", function() db():UseProfile(name); Done() end) end)
  activeDropdown:SetPoint("TOPLEFT", activeLabel, "BOTTOMLEFT", dropdownOffset, -4)

  -- Copy From
  local copyLabel = Label(activeLabel, "Copy From", -40)
  page:TipOver(copyLabel, "Copy From", "Copies another profile's settings into the active one. Asks first.")
  local copyDropdown, refreshCopy =Options.Dropdown(panel, CONTROLS_WIDTH, "",
    function() return db():OtherProfiles() end, nil,
    function(name) StaticPopup_Show(prefix .. "_COPY_PROFILE", name, db():GetProfileName(), name) end)
  copyDropdown:SetPoint("TOPLEFT", copyLabel, "BOTTOMLEFT", dropdownOffset, -4)

  -- Delete a Profile
  local deleteLabel = Label(copyLabel, "Delete a Profile", -40)
  page:TipOver(deleteLabel, "Delete a Profile", "Deletes a profile you don't use. Asks first.")
  local deleteDropdown, refreshDelete =Options.Dropdown(panel, CONTROLS_WIDTH, "",
    function() return db():OtherProfiles() end, nil,
    function(name) StaticPopup_Show(prefix .. "_DELETE_PROFILE", name, nil, name) end)
  deleteDropdown:SetPoint("TOPLEFT", deleteLabel, "BOTTOMLEFT", dropdownOffset, -4)

  local sectionEnd = self:Marker(deleteLabel, 0, -30) -- (under the last dropdown)

  -- Copy From / Delete labels go grey when there's nothing to pick, like Ace3
  local function SetLabelEnabled(label, enabled)
    label:SetTextColor(Options.RGB(enabled and "key" or "dim"))
  end

  self:Loader(function()
    currentText:SetText(("Current Profile: %s%s|r"):format(Options.Code("key"), db():GetProfileName()))
    refreshActive()
    refreshCopy()
    refreshDelete()
    local hasOthers = #db():OtherProfiles() > 0
    SetLabelEnabled(copyLabel, hasOthers)
    SetLabelEnabled(deleteLabel, hasOthers)
  end)
  return sectionEnd
end

-- ============================================================================
-- Reorder list: rows you drag by their grip (three bars on the right) to reorder; a gold line shows where
-- it lands. Optionally a minus on each row removes it, and a second list of what you can add with a plus
-- (added at the bottom). Saves right away (the callbacks write the setting).
-- opts = { items = fn() -> { { key, label }, ... }, move = fn(key, toIndex) (optional: no grip without it),
--   remove = fn(key) (optional), available = fn() -> { { key, label }, ... } and add = fn(key) (optional),
--   availableTitle (optional): a short label over the rows you can add ("Turned off"),
--   width (300), rowHeight (24), module, context,
--   rename = fn(key, text) (optional): the row's name is a box you can type in (saves on Enter / click-away),
--   nameWidth (150): the name's width when rename is used,
--   changed = fn() (optional): runs after any change the list made (to redraw what else shows it) }
-- An item may also carry fixed = true (no minus and no name box on that row: it can't be removed or renamed),
-- keep = true (no minus: it can be renamed, not removed),
-- plain = true (no name box, but it can be removed), note = a short line after its controls (bad = true
-- shows it in red), and removeTip = what hovering its minus says. opts.addTip = what hovering a plus says.
-- Returns the list frame (anchor below it); list.Refresh() redraws; list.MoveTo(key, index), list.Remove(key),
-- list.Rename(key, text) and list.Add(key) do what the row's controls do. list.addRows = the rows you can add
-- (row.key, row.plus), list.addTitle = their label.
--
-- nested = true: rows can sit inside other rows, one level deep (containers and what's in them). The items
-- come in the order shown, each with depth = 0 or 1 (1 = inside the depth-0 row above it); holds = true marks
-- a row others can be dragged into (drawn with a faint band; it moves with what it holds and never goes
-- inside another); top = true a row that only ever moves between the depth-0 rows. The minus sits on the
-- right here, by the grip (on the left, a row's minus would sit right under its holder's). Where a dragged row lands
-- (the gold line shows it, indented when that's inside a holder):
--   * between two rows inside a holder, or right under a holder that has rows: inside it, at that spot;
--   * on the lower half of a holder's last row (or of an empty holder itself): inside it, at the end;
--   * anywhere else: between the depth-0 rows.
-- move is then fn(key, beforeKey, intoKey): beforeKey = the row it lands right above at its level (nil = at
-- the end), intoKey = the holder it lands in (nil = between the depth-0 rows). list.DropSlot(key, rowsDown)
-- works that out for a cursor rowsDown rows below the list's top ({ before, into, after = the row the gold
-- line sits under }); list.Place(key, beforeKey, intoKey) does what the drop does.
-- ============================================================================

local LIST_WIDTH = 300 -- unless opts.width says otherwise
local LIST_ROW_HEIGHT = 24
local LIST_NAME_WIDTH = 150 -- a row's name box
local LIST_EDIT_INSET = 6 -- the game's input box draws its left edge this far outside itself
local LIST_INDENT = 22 -- how far in a row inside another sits (nested lists)
local LIST_HOLDER_ALPHA = 0.1 -- the faint band behind a row that holds others
local LIST_ADD_GAP, LIST_TITLE_HEIGHT = 8, 18 -- above the rows you can add; their label's line
local LIST_BUTTON_SIZE = 20 -- a row's + or - button
local LIST_BUTTON_ROOM = 24 -- that button plus the gap to what's next to it
local LIST_GRIP_ROOM = 28 -- the grip plus its gap, on a row's right
local GRIP_SIZE = 22 -- a row's drag handle
-- What hovering a row's - or + says, unless the row (item.removeTip) or the list (opts.addTip) says more
local LIST_REMOVE_TIP, LIST_ADD_TIP = "Takes this row out of the list.", "Adds this row back to the list."
local GRIP_BAR_WIDTH, GRIP_BAR_HEIGHT, GRIP_BAR_SPACING = 12, 2, 5 -- its three bars

-- A row's drag handle: three grey bars, white while hovered. onStart / onStop run when a drag starts / ends
-- (pass them guarded). The caller places it.
---@param parent Frame
---@param onStart fun()
---@param onStop fun()
---@return Frame grip
function Options.Grip(parent, onStart, onStop)
  local grip = CreateFrame("Frame", nil, parent)
  grip:SetSize(GRIP_SIZE, GRIP_SIZE)
  local bars = {}
  for position = -1, 1 do -- below, at and above the middle
    local bar = grip:CreateTexture(nil, "ARTWORK")
    bar:SetSize(GRIP_BAR_WIDTH, GRIP_BAR_HEIGHT)
    bar:SetPoint("CENTER", 0, position * GRIP_BAR_SPACING)
    bars[#bars + 1] = bar
  end
  local function Tint(role) for _, bar in ipairs(bars) do bar:SetColorTexture(Options.RGB(role)) end end
  Tint("dim")
  grip:EnableMouse(true)
  grip:RegisterForDrag("LeftButton")
  grip:SetScript("OnEnter", function() Tint("value") end)
  grip:SetScript("OnLeave", function() Tint("dim") end)
  grip:SetScript("OnDragStart", onStart)
  grip:SetScript("OnDragStop", onStop)
  return grip
end

-- What follows the cursor while a row is dragged: a small box with the row's name (ghost.text). Hidden
-- until the drag starts.
---@param width number
---@return Frame ghost
function Options.DragGhost(width)
  local ghost = CreateFrame("Frame", nil, UIParent, UI.BACKDROP_TEMPLATE)
  ghost:SetSize(width, BUTTON_HEIGHT)
  ghost:SetFrameStrata("TOOLTIP")
  UI.PopupBox(ghost)
  ghost.text = ghost:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
  ghost.text:SetPoint("LEFT", 8, 0)
  ghost:Hide()
  return ghost
end

-- The line that shows where a dragged row lands. Hidden until the drag starts.
---@param parent Frame
---@param width number
---@return Texture marker
function Options.DropMarker(parent, width)
  local marker = parent:CreateTexture(nil, "OVERLAY")
  marker:SetColorTexture(Options.RGB("key"))
  marker:SetSize(width, 2)
  marker:Hide()
  return marker
end

---@param page RoboTools.Page
---@param anchor RoboTools.Anchor
---@param opts table
---@return Frame list
function Options.ReorderList(page, anchor, opts)
  local width = opts.width or LIST_WIDTH
  local rowHeight = opts.rowHeight or LIST_ROW_HEIGHT
  local M = opts.module or page.M
  local context = opts.context or "reordering a list"
  local list = CreateFrame("Frame", nil, page.panel)
  list:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -6)
  list:SetWidth(width)
  list.rows, list.addRows = {}, {}

  -- After a change the list made: redraw it, then let the page redraw whatever else shows the same thing
  local function Changed()
    list.Refresh()
    if opts.changed then Core.SafeCall(M, context, opts.changed) end
  end

  -- Dragging: a ghost of the row follows the cursor; the gold line shows where it lands
  local ghost = Options.DragGhost(width - 40)
  local marker = Options.DropMarker(list, width)
  local dragKey -- the key of the row being dragged, nil when none is

  -- How many rows below the list's top edge the cursor is (1.5 = halfway down the second row)
  local function CursorRowsDown()
    local listTop = list:GetTop()
    if not (GetCursorPosition and type(listTop) == "number") then return nil end
    local _, cursorY = GetCursorPosition()
    local scale = list:GetEffectiveScale()
    if type(cursorY) ~= "number" or type(scale) ~= "number" or scale == 0 then return nil end
    return (listTop - cursorY / scale) / rowHeight
  end

  -- The index the cursor points at (1 = top, #items + 1 = after the last)
  local function TargetIndex()
    local rowsDown = CursorRowsDown()
    if not rowsDown then return nil end
    return math.max(1, math.min(#opts.items() + 1, math.floor(rowsDown + 0.5) + 1))
  end

  -- Nested lists: where the row `key` lands for a cursor `rowsDown` rows below the list's top (see the notes
  -- above Options.ReorderList). Returns { before, into, after }, or nil when the list has no such row.
  function list.DropSlot(key, rowsDown)
    local items = opts.items()
    local itemCount = #items
    local function Depth(index) return items[index] and items[index].depth or 0 end
    local draggedIndex
    for index, item in ipairs(items) do
      if item.key == key then draggedIndex = index end
    end
    if not draggedIndex then return nil end
    -- The rows that move: the dragged one, plus (for a holder) the rows inside it, which travel with it
    local dragged, lastMovingIndex = items[draggedIndex], draggedIndex
    while dragged.holds and items[lastMovingIndex + 1] and Depth(lastMovingIndex + 1) > 0 do
      lastMovingIndex = lastMovingIndex + 1
    end
    -- The key of the holder the row at `index` is in (or is), or nil when it's a plain depth-0 row
    local function HolderOf(index)
      while index > 1 and Depth(index) > 0 do index = index - 1 end
      return items[index].holds and items[index].key or nil
    end
    rowsDown = math.max(0, math.min(itemCount, rowsDown))
    local after, into -- the gold line sits under row number `after`; `into` = the holder's key, if it lands in one
    if dragged.holds or dragged.top then
      -- Between whole depth-0 rows: above or below the block under the cursor (a depth-0 row and the rows
      -- inside it), whichever is nearer
      local blockFirst = math.max(1, math.min(itemCount, math.floor(rowsDown) + 1))
      while blockFirst > 1 and Depth(blockFirst) > 0 do blockFirst = blockFirst - 1 end
      local blockLast = blockFirst
      while items[blockLast + 1] and Depth(blockLast + 1) > 0 do blockLast = blockLast + 1 end
      local blockMiddle = (blockFirst - 1 + blockLast) / 2
      after = rowsDown < blockMiddle and blockFirst - 1 or blockLast
    else
      after = math.max(0, math.min(itemCount, math.floor(rowsDown + 0.5)))
      local rowAbove = items[after]
      if items[after + 1] and Depth(after + 1) > 0 then
        into = HolderOf(after + 1)
      elseif rowAbove and (Depth(after) > 0 or rowAbove.holds) and rowsDown < after then
        into = HolderOf(after)
      end
    end
    -- The first row after the line, at the level it lands on, that isn't moving itself
    local before
    for index = after + 1, itemCount do
      local isMoving = index >= draggedIndex and index <= lastMovingIndex
      if into and Depth(index) == 0 then break end -- (past the end of that holder: it lands at its end)
      if not isMoving and (into or Depth(index) == 0) then
        before = items[index].key
        break
      end
    end
    return { before = before, into = into, after = after }
  end

  -- While a row is dragged: every frame, the ghost follows the cursor and the gold line moves to where it lands
  local dragUpdater = CreateFrame("Frame", nil, list)
  dragUpdater:Hide()
  dragUpdater:SetScript("OnUpdate", function()
    if not dragKey or not GetCursorPosition then return end
    local cursorX, cursorY = GetCursorPosition()
    local scale = UIParent:GetEffectiveScale()
    ghost:ClearAllPoints()
    ghost:SetPoint("LEFT", UIParent, "BOTTOMLEFT", cursorX / scale + 16, cursorY / scale)
    local after, inset -- the line sits under row number `after`, `inset` from the list's left edge
    if opts.nested then
      local rowsDown = CursorRowsDown()
      local slot = rowsDown and list.DropSlot(dragKey, rowsDown)
      if slot then after, inset = slot.after, slot.into and LIST_INDENT or 0 end
    else
      local target = TargetIndex()
      if target then after, inset = target - 1, 0 end
    end
    if after then
      marker:ClearAllPoints()
      marker:SetPoint("TOPLEFT", list, "TOPLEFT", inset, -after * rowHeight + 1)
      marker:SetWidth(width - inset)
      marker:Show()
    end
  end)

  local function EndDrag()
    dragKey = nil
    ghost:Hide()
    marker:Hide()
    dragUpdater:Hide()
  end
  page.outer:HookScript("OnHide", EndDrag)

  function list.MoveTo(key, index)
    Core.SafeCall(M, context, opts.move, key, index)
    Changed()
  end

  function list.Remove(key)
    Core.SafeCall(M, context, opts.remove, key)
    Changed()
  end

  function list.Rename(key, text)
    Core.SafeCall(M, context, opts.rename, key, text)
    Changed()
  end

  function list.Place(key, before, into)
    Core.SafeCall(M, context, opts.move, key, before, into)
    Changed()
  end

  function list.Add(key)
    Core.SafeCall(M, context, opts.add, key)
    Changed()
  end

  if opts.availableTitle then
    list.addTitle = list:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
    list.addTitle:SetText(opts.availableTitle)
    list.addTitle:SetTextColor(Options.RGB("dim"))
    list.addTitle:Hide()
  end

  -- Where a row's name starts: right of the minus. A nested list has its minus on the right instead, by the
  -- grip, so the left edge only shows what's inside what (and no two minuses sit stacked).
  local minusOnRight = opts.nested and opts.remove and true or false
  local nameLeft = (opts.remove and not minusOnRight) and LIST_BUTTON_ROOM or 2
  -- (room on a row's right for the grip and, in a nested list, the minus)
  local rightRoom = (opts.move and LIST_GRIP_ROOM or 4) + (minusOnRight and LIST_BUTTON_ROOM or 0)
  local nameWidth = opts.nameWidth or LIST_NAME_WIDTH

  -- A row's name as a box to type in: saves on Enter or a click away, Esc puts the saved name back
  local function AddNameBox(row)
    local box = CreateFrame("EditBox", nil, row, "InputBoxTemplate")
    box:SetSize(nameWidth - LIST_EDIT_INSET, 20)
    box:SetPoint("LEFT", row, "LEFT", nameLeft + LIST_EDIT_INSET, 0)
    box:SetAutoFocus(false)
    local function Commit()
      local text = strtrim(box:GetText() or "")
      if text ~= (row.label or "") then list.Rename(row.key, text) end
    end
    box:SetScript("OnEnterPressed", function(self)
      Commit()
      self:ClearFocus()
    end)
    box:SetScript("OnEscapePressed", function(self)
      self:SetText(row.label or "")
      self:ClearFocus()
    end)
    box:SetScript("OnEditFocusLost", Commit)
    row.edit = box
  end

  -- The index-th row of the list, made the first time it's needed and reused after
  local function ListRow(index)
    local row = list.rows[index]
    if row then return row end
    row = CreateFrame("Frame", nil, list)
    row:SetSize(width, rowHeight)
    row:SetPoint("TOPLEFT", list, "TOPLEFT", 0, -(index - 1) * rowHeight)
    row.text = row:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    row.text:SetPoint("LEFT", row, "LEFT", nameLeft, 0)
    if opts.nested then
      row.band = row:CreateTexture(nil, "BACKGROUND")
      row.band:SetAllPoints(row)
      row.band:SetColorTexture(Options.RGB("key"))
      row.band:SetAlpha(LIST_HOLDER_ALPHA)
    end
    if opts.remove then
      row.minus = Options.SmallButton(row, "-", LIST_BUTTON_SIZE)
      if minusOnRight then
        row.minus:SetPoint("RIGHT", row, "RIGHT", -LIST_GRIP_ROOM, 0)
      else
        row.minus:SetPoint("LEFT", row, "LEFT", 0, 0)
      end
      row.minus:SetScript("OnClick", function() list.Remove(row.key) end)
      Options.AddTip(row.minus, "Remove", function() return row.removeTip or LIST_REMOVE_TIP end, M)
    end
    if opts.rename then
      AddNameBox(row)
      row.note = row:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
      row.note:SetPoint("LEFT", row, "LEFT", nameLeft + nameWidth + 12, 0)
      row.note:SetPoint("RIGHT", row, "RIGHT", -rightRoom, 0) -- (a long note stops short of the controls)
      row.note:SetJustifyH("LEFT")
      row.note:SetWordWrap(false)
    end
    if not opts.move then
      list.rows[index] = row
      return row
    end
    row.grip = Options.Grip(row,
      Core.Guard(M, context, function() -- the drag starts
        dragKey = row.key
        ghost.text:SetText(row.label)
        ghost:Show()
        dragUpdater:Show()
      end),
      Core.Guard(M, context, function() -- the row is dropped
        local key = dragKey
        local rowsDown = opts.nested and CursorRowsDown()
        local target = not opts.nested and TargetIndex()
        EndDrag()
        if key and rowsDown then
          local slot = list.DropSlot(key, rowsDown)
          if slot then list.Place(key, slot.before, slot.into) end
        elseif key and target then
          local fromIndex
          for itemIndex, item in ipairs(opts.items()) do
            if item.key == key then fromIndex = itemIndex end
          end
          -- the gold line sits between rows: dropping below yourself lands one higher
          if fromIndex and target > fromIndex then target = target - 1 end
          list.MoveTo(key, target)
        end
      end))
    row.grip:SetPoint("RIGHT", row, "RIGHT", -2, 0)
    list.rows[index] = row
    return row
  end

  -- The index-th row of the "you can add these" list under it
  local function AvailableRow(index)
    local row = list.addRows[index]
    if row then return row end
    row = CreateFrame("Frame", nil, list)
    row:SetSize(width, rowHeight)
    row.plus = Options.SmallButton(row, "+", LIST_BUTTON_SIZE)
    row.plus:SetPoint("LEFT", row, "LEFT", 0, 0)
    row.plus:SetScript("OnClick", function() list.Add(row.key) end)
    Options.AddTip(row.plus, "Put back", function() return opts.addTip or LIST_ADD_TIP end, M)
    row.text = row:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    row.text:SetPoint("LEFT", row, "LEFT", LIST_BUTTON_ROOM, 0)
    list.addRows[index] = row
    return row
  end

  function list.Refresh()
    local items = opts.items()
    for index, item in ipairs(items) do
      local row = ListRow(index)
      row.key, row.label, row.removeTip = item.key, item.label, item.removeTip
      row.text:SetText(item.label)
      local fixed = item.fixed and true or false
      local plain = fixed or (item.plain and true or false)
      if row.minus then row.minus:SetShown(not fixed and not item.keep) end
      if row.edit then
        row.edit:SetShown(not plain)
        row.text:SetShown(plain)
        if not (row.edit.HasFocus and row.edit:HasFocus()) then -- (never under what's being typed)
          row.edit:SetText(item.label)
          row.edit:SetCursorPosition(0)
        end
      end
      if opts.nested then -- a row inside another sits further in; its grip stays at the list's right edge
        local indent = (item.depth or 0) * LIST_INDENT
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", list, "TOPLEFT", indent, -(index - 1) * rowHeight)
        row:SetWidth(width - indent)
        row.band:SetShown(item.holds and true or false)
      end
      if row.note then
        row.note:SetText(item.note or "")
        row.note:SetTextColor(Options.RGB(item.bad and "bad" or "dim"))
      end
      row:Show()
    end
    for index = #items + 1, #list.rows do list.rows[index]:Hide() end
    local height = #items * rowHeight
    local available = opts.available and opts.available() or {}
    local addTop = height + LIST_ADD_GAP -- where the rows you can add start
    if list.addTitle then
      list.addTitle:ClearAllPoints()
      list.addTitle:SetPoint("TOPLEFT", list, "TOPLEFT", 2, -addTop)
      list.addTitle:SetShown(#available > 0)
      addTop = addTop + LIST_TITLE_HEIGHT
    end
    for index, item in ipairs(available) do
      local row = AvailableRow(index)
      row.key = item.key
      row.text:SetText(item.label)
      row:ClearAllPoints()
      row:SetPoint("TOPLEFT", list, "TOPLEFT", 0, -(addTop + (index - 1) * rowHeight))
      row:Show()
    end
    for index = #available + 1, #list.addRows do list.addRows[index]:Hide() end
    if #available > 0 then height = addTop + #available * rowHeight end
    list:SetHeight(math.max(height, 1))
  end
  page:Loader(list.Refresh)
  return list
end

-- Child pages wait until every module has made its page, then go in together in order (Options.RegisterChildren)
Options.pendingChildren = {}
Options.childrenRegistered = false

-- Adds the page to Options > AddOns: top level right away; a child (+) under opts.parent once
-- Options.RegisterChildren runs (or right away, if that already happened)
function Page:Register()
  if self.opts.parent and not Options.childrenRegistered then
    Options.pendingChildren[#Options.pendingChildren + 1] = self
    return
  end
  self:RegisterNow()
end

-- The child pages, in order: first(page) pages first (the Suite's Profiles), then the rest a-z by name
---@param first (fun(page: RoboTools.Page): boolean)|nil
function Options.RegisterChildren(first)
  local pages = Options.pendingChildren
  table.sort(pages, function(a, b)
    local aGoesFirst, bGoesFirst = first and first(a) or false, first and first(b) or false
    if aGoesFirst ~= bGoesFirst then return aGoesFirst end
    return tostring(a.outer.name):lower() < tostring(b.outer.name):lower()
  end)
  Options.childrenRegistered = true
  Options.childOrder = {}
  for _, page in ipairs(pages) do
    page:RegisterNow()
    Options.childOrder[#Options.childOrder + 1] = page.outer.name
  end
  Options.pendingChildren = {}
  Options.CreateSettingsDragHandle()
end

-- ============================================================================
-- The game's settings window (Options > AddOns). It's Blizzard's and other addons share it, so nothing of it
-- is replaced: our entry starts expanded (its pages listed under it), and a small frame of ours over its title
-- lets it be dragged. Where it sits isn't kept: the game centers it again after a reload.
-- ============================================================================

local DRAG_HANDLE_HEIGHT = 24 -- the strip along the window's top that drags it
local DRAG_HANDLE_CLOSE_ROOM = 32 -- left free at the strip's right end, for the window's own close button

-- Our entry in the game's category list starts expanded: the field the list reads when it draws (other addons
-- on this client set it the same way), and the method where the client has one
local function ExpandCategory(category)
  if type(category) ~= "table" then return end
  category.expanded = true
  if type(category.SetExpanded) == "function" then pcall(category.SetExpanded, category, true) end
end

-- A strip of our own over the settings window's title: drag it to move the window (not in combat). Made once,
-- after our pages are in (Options.dragHandle).
function Options.CreateSettingsDragHandle()
  local window = SettingsPanel
  if Options.dragHandle or type(window) ~= "table" or not window.SetMovable then return end
  local handle = CreateFrame("Frame", nil, window)
  handle:SetPoint("TOPLEFT", window, "TOPLEFT", 0, 0)
  handle:SetPoint("TOPRIGHT", window, "TOPRIGHT", -DRAG_HANDLE_CLOSE_ROOM, 0)
  handle:SetHeight(DRAG_HANDLE_HEIGHT)
  handle:EnableMouse(true)
  handle:SetScript("OnMouseDown", Core.Guard(nil, "moving the settings window", function(_, button)
    if button ~= "LeftButton" or (InCombatLockdown and InCombatLockdown()) then return end
    window:SetMovable(true)
    window:SetClampedToScreen(true)
    window:StartMoving()
    handle.isMoving = true
  end))
  handle:SetScript("OnMouseUp", Core.Guard(nil, "moving the settings window", function()
    if not handle.isMoving then return end
    handle.isMoving = false
    window:StopMovingOrSizing()
    -- (the game remembers a frame a player moved; this one goes back to the middle at the next reload)
    if window.SetUserPlaced then pcall(window.SetUserPlaced, window, false) end
  end))
  Options.dragHandle = handle
end

-- Puts the page in the game's settings now (the modern Settings panel, or the old options frame)
function Page:RegisterNow()
  local parent = self.opts.parent
  if Settings and Settings.RegisterCanvasLayoutCategory then
    if parent and parent.category and Settings.RegisterCanvasLayoutSubcategory then
      self.category = Settings.RegisterCanvasLayoutSubcategory(parent.category, self.outer, self.outer.name)
      ExpandCategory(parent.category) -- (its pages show under it without clicking its arrow)
    else
      self.category = Settings.RegisterCanvasLayoutCategory(self.outer, self.outer.name)
      Settings.RegisterAddOnCategory(self.category)
    end
  elseif InterfaceOptions_AddCategory then
    if parent then self.outer.parent = parent.outer.name end
    InterfaceOptions_AddCategory(self.outer)
  end
end

-- Opens the game's settings on this page. Not in combat: the game blocks addons from opening its settings
-- then, so every way in (slash commands, the minimap button, a window's gear) says so instead.
function Page:Open()
  if InCombatLockdown and InCombatLockdown() then
    self.M:Print("Settings open after combat.")
    return
  end
  if self.category and Settings and Settings.OpenToCategory then
    Settings.OpenToCategory(self.category:GetID())
    -- Some clients open the parent for a child page's ID; select the child directly then
    local settings = SettingsPanel
    if self.opts.parent and settings and settings.GetCurrentCategory and settings.SelectCategory then
      pcall(function()
        if settings:GetCurrentCategory() ~= self.category then settings:SelectCategory(self.category) end
      end)
    end
  elseif InterfaceOptionsFrame_OpenToCategory then
    InterfaceOptionsFrame_OpenToCategory(self.outer)
    InterfaceOptionsFrame_OpenToCategory(self.outer) -- old client bug: first call can land on the wrong page
  end
end
