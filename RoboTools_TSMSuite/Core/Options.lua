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
  local c = Options.COLORS[role]
  return c[1], c[2], c[3]
end

-- "|cffRRGGBB" for a role, to color part of a line; close it with "|r"
---@param role string an Options.COLORS key
---@return string
function Options.Code(role)
  local r, g, b = Options.RGB(role)
  local function Byte(v) return math.floor(v * 255 + 0.5) end
  return ("|cff%02x%02x%02x"):format(Byte(r), Byte(g), Byte(b))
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
    local anim = glow.CreateAnimationGroup and glow:CreateAnimationGroup()
    if anim and anim.CreateAnimation then
      anim:SetLooping("BOUNCE")
      local fade = anim:CreateAnimation("Alpha")
      if fade then
        fade:SetFromAlpha(GLOW.alphaLow)
        fade:SetToAlpha(GLOW.alphaHigh)
        fade:SetDuration(GLOW.pulse)
      end
      glow.anim = anim
    end
    button.rtGlow = glow
  end
  glow:SetShown(on and true or false)
  if glow.anim then
    if on then glow.anim:Play() else glow.anim:Stop() end
  end
end

-- A settings-page button (the game's own look, like the rest of the page)
---@param parent Frame
---@param text string
---@param width number
---@return Button
function Options.SmallButton(parent, text, width)
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetSize(width, 22)
  b:SetText(text)
  return b
end

-- Opens the game's color picker on color = { r, g, b }; onPick({ r, g, b }) runs as it changes, and
-- onPick(the starting color, true) if it's cancelled. Modern picker where the client has it, else the old one.
---@param color number[] { r, g, b }, each 0 to 1
---@param onPick fun(color: number[], cancelled: boolean|nil)
function Options.PickColor(color, onPick)
  local cp = ColorPickerFrame
  if not cp then return end
  local r, g, b = color[1], color[2], color[3]
  local function Current() return { cp:GetColorRGB() } end
  local function Cancel() onPick({ r, g, b }, true) end
  if cp.SetupColorPickerAndShow then
    cp:SetupColorPickerAndShow({ r = r, g = g, b = b, hasOpacity = false,
      swatchFunc = function() onPick(Current()) end, cancelFunc = Cancel })
  else
    cp.hasOpacity, cp.previousValues = false, { r = r, g = g, b = b }
    cp.func, cp.cancelFunc = function() onPick(Current()) end, Cancel
    cp:SetColorRGB(r, g, b)
    cp:Hide()
    cp:Show()
  end
end

-- A small color square: click opens the color picker, right-click goes back to the default.
-- getColor() = { r, g, b } to show, then true when that's the default (nothing picked yet);
-- setColor({ r, g, b }) or setColor(nil) for the default. Cancelling the picker puts back what was there,
-- so a default stays the default. Call swatch.Update() after the color changes some other way, and
-- swatch.Detach() when the swatch now stands for something else (a list row reused for another entry):
-- a picker still open for the old one is ignored from then on. M = the module, for error messages.
---@param parent Frame
---@param M RoboTools.Module
---@param getColor fun(): number[], boolean|nil
---@param setColor fun(color: number[]|nil)
---@return Button swatch
function Options.ColorSwatch(parent, M, getColor, setColor)
  local pickId = 0 -- which opening of the picker may still set this swatch's color
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(18, 18)
  local border = b:CreateTexture(nil, "BACKGROUND")
  border:SetAllPoints()
  border:SetColorTexture(Options.RGB("dim"))
  local fill = b:CreateTexture(nil, "ARTWORK")
  fill:SetPoint("TOPLEFT", 2, -2)
  fill:SetPoint("BOTTOMRIGHT", -2, 2)
  b.fill = fill
  function b.Update()
    local c = getColor()
    fill:SetColorTexture(c[1], c[2], c[3])
  end
  function b.Detach()
    pickId = pickId + 1
  end
  b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  b:SetScript("OnClick", Core.Guard(M, "picking a color", function(_, button)
    b.Detach() -- (a picker left open from an earlier click no longer counts)
    if button == "RightButton" then
      setColor(nil)
      b.Update()
      return
    end
    local mine = pickId
    local start, wasDefault = getColor()
    Options.PickColor(start, Core.Guard(M, "picking a color", function(c, cancelled)
      if mine ~= pickId then return end
      if cancelled and wasDefault then c = nil end
      setColor(c)
      b.Update()
    end))
  end))
  b:SetScript("OnEnter", function(self)
    Core.Tooltip.Show(self, function(tt)
      tt:AddLine("Click: pick a color. Right-click: default color.", Core.Theme.Color("text"))
    end, { module = M, context = "showing a color swatch's tip" })
  end)
  b:SetScript("OnLeave", function() Core.Tooltip.Hide() end)
  return b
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
    if page.reloadBtn then page.reloadBtn:SetShown(Options.reloadNeeded) end
  end
end

-- Hooks the Suite sets: Options.EnableRow(page) adds a module page's Enable checkbox
Options.EnableRow = nil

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
  scroll:SetPoint("BOTTOMRIGHT", -28, 40) -- room for the Reload UI button
  local panel = CreateFrame("Frame", nil, scroll)
  panel:SetSize(650, 1000)
  scroll:SetScrollChild(panel)

  local page = setmetatable({ M = M, outer = outer, scroll = scroll, panel = panel, rows = {}, opts = opts }, Page)
  page.onChange = opts.onChange or function() end

  local title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
  title:SetPoint("TOPLEFT", 16, -16)
  title:SetText(outer.name .. "  " .. Options.Code("dim") .. "v" .. Core.Version() .. "|r")
  page.title = title

  local reloadBtn = Options.SmallButton(outer, "Reload UI", 120)
  reloadBtn:SetPoint("BOTTOMRIGHT", outer, "BOTTOMRIGHT", -16, 10)
  reloadBtn:SetScript("OnClick", function() StaticPopup_Show("ROBOTOOLS_RELOAD_UI") end)
  Options.AddTip(reloadBtn, "Reload UI", "Some changes on these pages take effect after a reload.", M)
  reloadBtn:SetShown(Options.reloadNeeded)
  page.reloadBtn = reloadBtn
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
  local lowest = top
  local function Check(r)
    if not r.rtSectionBox and r.IsShown and r:IsShown() and r.GetBottom then
      local b = r:GetBottom()
      if type(b) == "number" and b < lowest then lowest = b end
    end
  end
  for _, r in ipairs({ panel:GetRegions() }) do Check(r) end
  for _, c in ipairs({ panel:GetChildren() }) do Check(c) end
  self:LayoutSections(top, lowest)
  panel:SetHeight(math.max(top - lowest + 30, 100))
end

-- A section's box: a faint fill and a thin outline, drawn on the panel itself (under its text and widgets)
local function SectionBox(panel, edgeAlpha)
  local box = { parts = {} }
  local function Part(layer, role, alpha)
    local t = panel:CreateTexture(nil, layer)
    local r, g, b = Options.RGB(role)
    t:SetColorTexture(r, g, b, alpha)
    t.rtSectionBox = true -- (not content: FitHeight skips it)
    t:Hide()
    box.parts[#box.parts + 1] = t
    return t
  end
  box.fill = Part("BACKGROUND", "section", SECTION.fillAlpha)
  for _, side in ipairs({ "TOP", "BOTTOM", "LEFT", "RIGHT" }) do
    local edge = Part("BORDER", "sectionEdge", edgeAlpha or SECTION.edgeAlpha)
    -- A flat edge (top / bottom) runs corner to corner along that side; an upright one (left / right) likewise
    local flat = side == "TOP" or side == "BOTTOM"
    local from = flat and (side .. "LEFT") or ("TOP" .. side)
    local to = flat and (side .. "RIGHT") or ("BOTTOM" .. side)
    edge:SetPoint(from, box.fill, from)
    edge:SetPoint(to, box.fill, to)
    if flat then edge:SetHeight(SECTION.line) else edge:SetWidth(SECTION.line) end
  end
  function box:SetShown(shown)
    for _, t in ipairs(self.parts) do t:SetShown(shown) end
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
  local shown = {}
  local function Collect(list)
    for _, s in ipairs(list or {}) do
      local top = s.header:IsShown() and s.header:GetTop()
      if type(top) == "number" then
        s.top = top
        shown[#shown + 1] = s
      else
        s.box:SetShown(false)
        s.box.divider:Hide()
      end
    end
  end
  Collect(self.groups)
  Collect(self.sections)
  table.sort(shown, function(a, b)
    if a.top ~= b.top then return a.top > b.top end
    return a.isGroup and not b.isGroup
  end)
  local function Below(e) return e.top + SECTION.pad + SECTION.between end -- just above e's box
  for i, s in ipairs(shown) do
    local bottom
    if s.isGroup then
      local after
      for j = i + 1, #shown do
        if shown[j].group ~= s then after = shown[j]; break end
      end
      bottom = after and Below(after) or (lowest - SECTION.pad - GROUP.pad)
    else
      local nextOne = shown[i + 1]
      bottom = nextOne and Below(nextOne) or (lowest - SECTION.pad)
      if s.group and nextOne and nextOne.group ~= s.group then bottom = bottom + GROUP.pad end
    end
    local side = SECTION.side + (s.group and GROUP.indent or 0)
    local top = s.top + SECTION.pad - panelTop
    if s.group then
      -- No box in a group: a divider line above it, unless it's the group's first section
      s.box:SetShown(false)
      local prev = shown[i - 1]
      local first = prev == nil or prev.group ~= s.group
      s.box.divider:ClearAllPoints()
      s.box.divider:SetPoint("TOPLEFT", self.panel, "TOPLEFT", side, top)
      s.box.divider:SetPoint("TOPRIGHT", self.panel, "TOPRIGHT", -side, top)
      s.box.divider:SetShown(not first)
    else
      s.box.divider:Hide()
      s.box.fill:ClearAllPoints()
      s.box.fill:SetPoint("TOPLEFT", self.panel, "TOPLEFT", side, top)
      s.box.fill:SetPoint("BOTTOMRIGHT", self.panel, "TOPRIGHT", -side, bottom - panelTop)
      s.box:SetShown(true)
    end
  end
end

-- Fills every row with its saved value, then (next frame, once it's laid out) sizes the scroll area and the
-- section boxes to what's showing, so a long page never cuts off and a box follows what's in it
function Page:Reload()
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
  if not (frame and frame.HookScript) then return end
  if frame.EnableMouse and frame:GetObjectType() == "Frame" then frame:EnableMouse(true) end
  local Theme = Core.Theme
  frame:HookScript("OnEnter", function(self)
    Core.Tooltip.Show(self, function(tt)
      if title then tt:AddLine(title, Theme.Color("accent")) end
      local body = type(text) == "function" and text() or text
      local r, g, b = Theme.Color("text")
      if body and body ~= "" then tt:AddLine(body, r, g, b, true) end
    end, { module = M, context = "showing a setting's tip" })
  end)
  frame:HookScript("OnLeave", function() Core.Tooltip.Hide() end)
end

-- A see-through frame over a font string, so hovering the text shows a tooltip
---@param fs FontString
---@param title string
---@param text string|(fun(): string)|nil
---@return Frame hit
function Page:TipOver(fs, title, text)
  local hit = CreateFrame("Frame", nil, self.panel)
  hit:SetAllPoints(fs)
  Options.AddTip(hit, title, text, self.M)
  return hit
end

-- Text under anchor. font defaults to white (the page's normal size), y to -6, width to 600.
---@param anchor RoboTools.Anchor
---@param text string
---@param font string|nil a Blizzard font object's name
---@param y number|nil
---@param width number|nil
---@return FontString
function Page:Text(anchor, text, font, y, width)
  local fs = self.panel:CreateFontString(nil, "ARTWORK", font or "GameFontHighlight")
  fs:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, y or -6)
  fs:SetWidth(width or 600)
  fs:SetJustifyH("LEFT")
  fs:SetText(text or "")
  return fs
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
  local fs = self.panel:CreateFontString(nil, "ARTWORK", "GameFontNormal")
  fs:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", (group and anchor == group.header) and GROUP.indent or 0,
    (gap or -16) - SECTION.space)
  fs:SetText(text)
  self.sections = self.sections or {}
  self.sections[#self.sections + 1] = { header = fs, box = SectionBox(self.panel), group = group }
  return fs
end

-- A header a page places itself (inside a frame that lays itself out, like Price Tooltip's line editor) that
-- starts a section like Page:Header's. Leave Options.SECTION_SPACE extra room above it for the box edges.
Options.SECTION_SPACE = SECTION.space
---@param fs FontString the header
---@return FontString fs
function Page:AddSection(fs)
  self.sections = self.sections or {}
  self.sections[#self.sections + 1] = { header = fs, box = SectionBox(self.panel), group = self.openGroup }
  return fs
end

-- A group: a bigger box around the sections (Page:Header) that come after it, up to Page:EndGroup, so the
-- page shows which settings belong together. Its header is a size up from a section's. Returns the header.
---@param anchor RoboTools.Anchor
---@param text string
---@param gap number|nil
---@return FontString header
function Page:Group(anchor, text, gap)
  anchor = PlaceEnableRow(self, anchor)
  local fs = self.panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
  fs:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, (gap or -16) - SECTION.space - GROUP.space)
  fs:SetText(text)
  local group = { header = fs, box = SectionBox(self.panel, GROUP.edgeAlpha), isGroup = true }
  self.groups = self.groups or {}
  self.groups[#self.groups + 1] = group
  self.openGroup = group
  return fs
end

-- Ends the open group; returns an anchor back at the page's own left edge for what comes next
---@param anchor RoboTools.Anchor
---@return RoboTools.Anchor
function Page:EndGroup(anchor)
  local group = self.openGroup
  self.openGroup = nil
  if not group or anchor == group.header then return anchor end
  local back = CreateFrame("Frame", nil, self.panel)
  back:SetSize(1, 1)
  back:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", -GROUP.indent, 0)
  return back
end

-- Green "OK" or a red error next to a box
---@param fs FontString
---@param ok boolean
---@param text string|nil
function Options.SetCheckStatus(fs, ok, text)
  fs:SetText(text or "")
  fs:SetTextColor(Options.RGB(ok and "good" or "bad"))
end

-- Label + edit box + status text (check(statusFontString) fills it). Saves on Enter or when you click away;
-- Esc puts the saved value back. tip = hover help on the label and box. Returns the label, for anchoring.
---@param anchor RoboTools.Anchor
---@param label string
---@param getter fun(): string
---@param setter fun(text: string)
---@param check (fun(status: FontString))|nil
---@param tip string|nil
---@return RoboTools.Anchor
function Page:EditRow(anchor, label, getter, setter, check, tip)
  local panel, page = self.panel, self
  local text = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
  text:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -10)
  text:SetWidth(170)
  text:SetJustifyH("LEFT")
  text:SetText(label)

  local box = CreateFrame("EditBox", nil, panel, "InputBoxTemplate")
  box:SetSize(180, 20)
  box:SetPoint("LEFT", text, "RIGHT", 8, 0)
  box:SetAutoFocus(false)

  local status = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
  status:SetPoint("LEFT", box, "RIGHT", 10, 0)
  status:SetWidth(240)
  status:SetJustifyH("LEFT")

  local row = {}
  function row.Load()
    box:SetText(getter() or "")
    box:SetCursorPosition(0)
    if check then check(status) end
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
  box:SetScript("OnEnterPressed", function(b)
    row.Commit()
    b:ClearFocus()
  end)
  box:SetScript("OnEscapePressed", function(b)
    row.Load() -- back to the saved value, so leaving the box saves nothing
    b:ClearFocus()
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
  text:SetWidth(170)
  text:SetJustifyH("LEFT")
  text:SetText(label)

  local value = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
  value:SetPoint("LEFT", text, "RIGHT", 14, 0) -- where EditRow's typed text starts
  value:SetWidth(174)
  value:SetJustifyH("LEFT")
  value:SetWordWrap(false)

  local status = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
  status:SetPoint("LEFT", value, "RIGHT", 10, 0)
  status:SetWidth(240)
  status:SetJustifyH("LEFT")

  if tip then
    local hit = CreateFrame("Frame", nil, panel)
    hit:SetPoint("TOPLEFT", text, "TOPLEFT")
    hit:SetPoint("BOTTOMRIGHT", status, "BOTTOMRIGHT")
    Options.AddTip(hit, label, tip, self.M)
  end
  local page = self
  return self:Add(text, { Load = function() Safe(page, "showing " .. label, fill, value, status) end })
end

-- Checkbox that saves on click. after() runs next (default: the page's onChange). tip = hover help on the
-- box and its label. Returns the row's holder frame (for anchoring); the checkbox is holder.check.
---@param anchor RoboTools.Anchor
---@param label string
---@param getter fun(): boolean
---@param setter fun(on: boolean)
---@param after (fun())|nil
---@param tip string|nil
---@return Frame holder
function Page:CheckRow(anchor, label, getter, setter, after, tip)
  local panel = self.panel
  after = after or self.onChange
  local holder = CreateFrame("Frame", nil, panel)
  holder:SetSize(26, 26)
  holder:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -4)
  local cb = CreateFrame("CheckButton", nil, holder, "UICheckButtonTemplate")
  cb:SetSize(26, 26)
  cb:SetPoint("TOPLEFT", -4, 0)
  holder.check = cb
  local text = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
  text:SetPoint("LEFT", cb, "RIGHT", 4, 0)
  text:SetText(label)
  holder.label = text
  local page = self
  local function Load() cb:SetChecked(getter()) end
  if tip then
    Options.AddTip(cb, label, tip, page.M)
    page:TipOver(text, label, tip)
  end
  cb:SetScript("OnClick", function(b)
    local on = b:GetChecked() and true or false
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
---@param minV number
---@param maxV number
---@param step number
---@param getter fun(): number
---@param setter fun(value: number)
---@param after (fun())|nil
---@param tip string|nil
---@return RoboTools.Anchor
function Page:SliderRow(anchor, label, minV, maxV, step, getter, setter, after, tip)
  local panel = self.panel
  after = after or self.onChange
  local text = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
  text:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -12)
  if tip then self:TipOver(text, label, tip) end
  text:SetWidth(170)
  text:SetJustifyH("LEFT")
  text:SetText(label)

  local slider = CreateFrame("Slider", nil, panel, UI.BACKDROP_TEMPLATE)
  slider:SetOrientation("HORIZONTAL")
  slider:SetSize(180, 17)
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
  slider:SetMinMaxValues(minV, maxV)
  slider:SetValueStep(step)
  if slider.SetObeyStepOnDrag then slider:SetObeyStepOnDrag(true) end
  slider:EnableMouseWheel(true)

  local value = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
  value:SetPoint("LEFT", slider, "RIGHT", 10, 0)

  local loading, page = false, self
  slider:SetScript("OnValueChanged", function(_, v)
    v = math.floor(v / step + 0.5) * step
    value:SetText(("%d%%"):format(math.floor(v * 100 + 0.5)))
    if loading then return end
    Safe(page, "saving " .. label, function()
      setter(v)
      after()
    end)
  end)
  slider:SetScript("OnMouseWheel", function(s, delta)
    s:SetValue(s:GetValue() + delta * step)
  end)
  return self:Add(text, { Load = function()
    loading = true
    slider:SetValue(getter())
    value:SetText(("%d%%"):format(math.floor(getter() * 100 + 0.5)))
    loading = false
  end })
end

local dropdownCount = 0 -- old-style dropdowns need a frame name each
local DROPDOWN_MAX_H = 400 -- a dropdown's list scrolls past this height (a TSM group list can be very long)

-- getList()'s entries as { text, value }: a plain name is both
local function DropdownEntries(getList)
  local entries = {}
  for i, item in ipairs(getList()) do
    if type(item) == "table" then
      entries[i] = { text = item.text, value = item.value }
    else
      entries[i] = { text = item, value = item }
    end
  end
  return entries
end

-- Dropdown of names (profiles, formats, backups...). With isSelected it's a pick-one list that shows the
-- choice (Set active profile); without, a pick-to-act menu (Copy From, Delete).
-- getList() gives the entries: plain names, or { text = shown, value = handed to isSelected / onPick } when
-- two entries can share a name (backups).
-- Uses the modern dropdown where the client has it, else the old UIDropDownMenu.
-- Returns the frame, an update function and the x offset to line it up with labels.
---@param parent Frame
---@param width number
---@param placeholder string
---@param getList fun(): (string|{ text: string, value: any })[]
---@param isSelected (fun(value: any): boolean)|nil
---@param onPick fun(value: any)
---@return Frame dropdown, fun() update, number xOffset
function Options.Dropdown(parent, width, placeholder, getList, isSelected, onPick)
  local ok, dd = pcall(CreateFrame, "DropdownButton", nil, parent, "WowStyle1DropdownTemplate")
  if ok and dd and dd.SetupMenu then
    dd:SetWidth(width)
    if dd.SetDefaultText then dd:SetDefaultText(placeholder) end
    dd:SetupMenu(function(_, root)
      if root.SetScrollMode then root:SetScrollMode(DROPDOWN_MAX_H) end -- a long list scrolls
      for _, e in ipairs(DropdownEntries(getList)) do
        if isSelected then
          root:CreateRadio(e.text, function() return isSelected(e.value) end, function() onPick(e.value) end)
        else
          root:CreateButton(e.text, function() onPick(e.value) end)
        end
      end
    end)
    return dd, function()
      dd:GenerateMenu()
      dd:SetEnabled(#getList() > 0)
    end, 0
  end
  dropdownCount = dropdownCount + 1
  dd = CreateFrame("Frame", ADDON_NAME .. "Dropdown" .. dropdownCount, parent, "UIDropDownMenuTemplate")
  UIDropDownMenu_SetWidth(dd, width - 30)
  UIDropDownMenu_Initialize(dd, function(_, level)
    for _, e in ipairs(DropdownEntries(getList)) do
      local info = UIDropDownMenu_CreateInfo()
      info.text = e.text
      info.notCheckable = not isSelected
      info.checked = isSelected and isSelected(e.value) or nil
      info.func = function() onPick(e.value); CloseDropDownMenus() end
      UIDropDownMenu_AddButton(info, level)
    end
  end)
  return dd, function()
    local text = placeholder
    if isSelected then
      for _, e in ipairs(DropdownEntries(getList)) do if isSelected(e.value) then text = e.text end end
    end
    UIDropDownMenu_SetText(dd, text)
    if #getList() > 0 then UIDropDownMenu_EnableDropDown(dd) else UIDropDownMenu_DisableDropDown(dd) end
  end, -16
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

  local profHeader = self:Header(anchor, "Profile")
  local WIDTH = 400

  local function Label(a, text, y)
    local fs = panel:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    fs:SetPoint("TOPLEFT", a, "BOTTOMLEFT", 0, y or -8)
    fs:SetText(text)
    return fs
  end

  -- The current profile (hover: how profiles work), then Reset Profile. Help lives in tooltips.
  local curText = self:Text(profHeader, "", nil, -10)
  self:TipOver(curText, "Profiles", function()
    return ("Each realm and faction gets its own profile, shared by your characters there (you're on %s)."):
      format(Core.RealmFaction()) .. (intro and (" " .. intro) or "")
  end)
  local resetBtn = Options.SmallButton(panel, "Reset Profile", 200)
  resetBtn:SetPoint("TOPLEFT", curText, "BOTTOMLEFT", 0, -8)
  resetBtn:SetScript("OnClick", function()
    local name = db():GetProfileName()
    StaticPopup_Show(prefix .. "_RESET_PROFILE", name, nil, name)
  end)
  Options.AddTip(resetBtn, "Reset Profile", "Puts the active profile back to its defaults. Asks first.", M)
  page.profileText = curText

  -- New, or pick an existing profile
  local newLabel = Label(resetBtn, "New", -12)
  page:TipOver(newLabel, "New profile", "Type a name and press Enter. This realm and faction switch to it.")
  local newBox = CreateFrame("EditBox", nil, panel, "InputBoxTemplate")
  newBox:SetSize(WIDTH, 20)
  newBox:SetAutoFocus(false)
  newBox:SetPoint("TOPLEFT", newLabel, "BOTTOMLEFT", 6, -4)
  newBox:SetScript("OnEnterPressed", function(b)
    local name = strtrim(b:GetText() or "")
    b:SetText("")
    b:ClearFocus()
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
  newBox:SetScript("OnEscapePressed", function(b) b:SetText(""); b:ClearFocus() end)
  page.newProfileBox = newBox

  local activeLabel = Label(newLabel, "Set active profile", -30)
  local activeDD, activeUpdate, ddX = Options.Dropdown(panel, WIDTH, "",
    function() return db():ListProfiles() end,
    function(name) return name == db():GetProfileName() end,
    function(name) Safe(page, "switching profiles", function() db():UseProfile(name); Done() end) end)
  activeDD:SetPoint("TOPLEFT", activeLabel, "BOTTOMLEFT", ddX, -4)

  -- Copy From
  local copyLabel = Label(activeLabel, "Copy From", -40)
  page:TipOver(copyLabel, "Copy From", "Copies another profile's settings into the active one. Asks first.")
  local copyDD, copyUpdate = Options.Dropdown(panel, WIDTH, "", function() return db():OtherProfiles() end, nil,
    function(name) StaticPopup_Show(prefix .. "_COPY_PROFILE", name, db():GetProfileName(), name) end)
  copyDD:SetPoint("TOPLEFT", copyLabel, "BOTTOMLEFT", ddX, -4)

  -- Delete a Profile
  local delLabel = Label(copyLabel, "Delete a Profile", -40)
  page:TipOver(delLabel, "Delete a Profile", "Deletes a profile you don't use. Asks first.")
  local delDD, delUpdate = Options.Dropdown(panel, WIDTH, "", function() return db():OtherProfiles() end, nil,
    function(name) StaticPopup_Show(prefix .. "_DELETE_PROFILE", name, nil, name) end)
  delDD:SetPoint("TOPLEFT", delLabel, "BOTTOMLEFT", ddX, -4)

  local spacer = CreateFrame("Frame", nil, panel)
  spacer:SetSize(1, 1)
  spacer:SetPoint("TOPLEFT", delLabel, "BOTTOMLEFT", 0, -30)

  -- Copy From / Delete labels go grey when there's nothing to pick, like Ace3
  local function Grey(fs, enabled)
    fs:SetTextColor(Options.RGB(enabled and "key" or "dim"))
  end

  self:Loader(function()
    curText:SetText(("Current Profile: %s%s|r"):format(Options.Code("key"), db():GetProfileName()))
    activeUpdate()
    copyUpdate()
    delUpdate()
    local others = #db():OtherProfiles() > 0
    Grey(copyLabel, others)
    Grey(delLabel, others)
  end)
  return spacer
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
-- plain = true (no name box, but it can be removed), and note = a short line after its controls (bad = true
-- shows it in red).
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

local LIST_ROW_H = 24
local LIST_NAME_W = 150 -- a row's name box
local LIST_EDIT_INSET = 6 -- the game's input box draws its left edge this far outside itself
local LIST_INDENT = 22 -- how far in a row inside another sits (nested lists)
local LIST_HOLDER_ALPHA = 0.1 -- the faint band behind a row that holds others
local LIST_ADD_GAP, LIST_TITLE_H = 8, 18 -- above the rows you can add; their label's line

-- A row's drag handle: three grey bars, white while hovered. onStart / onStop run when a drag starts / ends
-- (pass them guarded). The caller places it.
---@param parent Frame
---@param onStart fun()
---@param onStop fun()
---@return Frame grip
function Options.Grip(parent, onStart, onStop)
  local g = CreateFrame("Frame", nil, parent)
  g:SetSize(22, 22)
  local bars = {}
  for i = -1, 1 do
    local t = g:CreateTexture(nil, "ARTWORK")
    t:SetSize(12, 2)
    t:SetPoint("CENTER", 0, i * 5)
    bars[#bars + 1] = t
  end
  local function Tint(role) for _, t in ipairs(bars) do t:SetColorTexture(Options.RGB(role)) end end
  Tint("dim")
  g:EnableMouse(true)
  g:RegisterForDrag("LeftButton")
  g:SetScript("OnEnter", function() Tint("value") end)
  g:SetScript("OnLeave", function() Tint("dim") end)
  g:SetScript("OnDragStart", onStart)
  g:SetScript("OnDragStop", onStop)
  return g
end

-- What follows the cursor while a row is dragged: a small box with the row's name (ghost.text). Hidden
-- until the drag starts.
---@param width number
---@return Frame ghost
function Options.DragGhost(width)
  local ghost = CreateFrame("Frame", nil, UIParent, UI.BACKDROP_TEMPLATE)
  ghost:SetSize(width, 22)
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
  local width = opts.width or 300
  local rowH = opts.rowHeight or LIST_ROW_H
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
  local dragKey

  -- How many rows below the list's top edge the cursor is (1.5 = halfway down the second row)
  local function CursorRows()
    local top = list:GetTop()
    if not (GetCursorPosition and type(top) == "number") then return nil end
    local _, y = GetCursorPosition()
    local scale = list:GetEffectiveScale()
    if type(y) ~= "number" or type(scale) ~= "number" or scale == 0 then return nil end
    return (top - y / scale) / rowH
  end

  -- The index the cursor points at (1 = top, #items + 1 = after the last)
  local function TargetIndex()
    local at = CursorRows()
    if not at then return nil end
    return math.max(1, math.min(#opts.items() + 1, math.floor(at + 0.5) + 1))
  end

  -- Nested lists: where the row `key` lands for a cursor `at` rows below the list's top (see the notes above
  -- Options.ReorderList). Returns { before, into, after }, or nil when the list has no such row.
  function list.DropSlot(key, at)
    local items = opts.items()
    local n = #items
    local function Depth(i) return items[i] and items[i].depth or 0 end
    local from
    for i, item in ipairs(items) do
      if item.key == key then from = i end
    end
    if not from then return nil end
    local dragged, last = items[from], from -- (a holder's rows travel with it)
    while dragged.holds and items[last + 1] and Depth(last + 1) > 0 do last = last + 1 end
    local function Holder(i) -- the holder row i is in
      while i > 1 and Depth(i) > 0 do i = i - 1 end
      return items[i].holds and items[i].key or nil
    end
    at = math.max(0, math.min(n, at))
    local after, into -- the gold line sits under row `after`
    if dragged.holds or dragged.top then
      -- between whole depth-0 rows: above or below the one under the cursor, whichever is nearer
      local first = math.max(1, math.min(n, math.floor(at) + 1))
      while first > 1 and Depth(first) > 0 do first = first - 1 end
      local final = first
      while items[final + 1] and Depth(final + 1) > 0 do final = final + 1 end
      after = at < (first - 1 + final) / 2 and first - 1 or final
    else
      after = math.max(0, math.min(n, math.floor(at + 0.5)))
      local above = items[after]
      if items[after + 1] and Depth(after + 1) > 0 then
        into = Holder(after + 1)
      elseif above and (Depth(after) > 0 or above.holds) and at < after then
        into = Holder(after)
      end
    end
    local before
    for i = after + 1, n do
      local moving = i >= from and i <= last
      if into and Depth(i) == 0 then break end
      if not moving and (into or Depth(i) == 0) then
        before = items[i].key
        break
      end
    end
    return { before = before, into = into, after = after }
  end

  local updater = CreateFrame("Frame", nil, list)
  updater:Hide()
  updater:SetScript("OnUpdate", function()
    if not dragKey or not GetCursorPosition then return end
    local x, y = GetCursorPosition()
    local s = UIParent:GetEffectiveScale()
    ghost:ClearAllPoints()
    ghost:SetPoint("LEFT", UIParent, "BOTTOMLEFT", x / s + 16, y / s)
    local after, inset
    if opts.nested then
      local at = CursorRows()
      local slot = at and list.DropSlot(dragKey, at)
      if slot then after, inset = slot.after, slot.into and LIST_INDENT or 0 end
    else
      local target = TargetIndex()
      if target then after, inset = target - 1, 0 end
    end
    if after then
      marker:ClearAllPoints()
      marker:SetPoint("TOPLEFT", list, "TOPLEFT", inset, -after * rowH + 1)
      marker:SetWidth(width - inset)
      marker:Show()
    end
  end)

  local function EndDrag()
    dragKey = nil
    ghost:Hide()
    marker:Hide()
    updater:Hide()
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
  local minusRight = opts.nested and opts.remove and true or false
  local nameX = (opts.remove and not minusRight) and 24 or 2
  local rightRoom = (opts.move and 28 or 4) + (minusRight and 24 or 0) -- the grip's and that minus's room
  local nameW = opts.nameWidth or LIST_NAME_W

  -- A row's name as a box to type in: saves on Enter or a click away, Esc puts the saved name back
  local function AddNameBox(row)
    local box = CreateFrame("EditBox", nil, row, "InputBoxTemplate")
    box:SetSize(nameW - LIST_EDIT_INSET, 20)
    box:SetPoint("LEFT", row, "LEFT", nameX + LIST_EDIT_INSET, 0)
    box:SetAutoFocus(false)
    local function Commit()
      local text = strtrim(box:GetText() or "")
      if text ~= (row.label or "") then list.Rename(row.key, text) end
    end
    box:SetScript("OnEnterPressed", function(b)
      Commit()
      b:ClearFocus()
    end)
    box:SetScript("OnEscapePressed", function(b)
      b:SetText(row.label or "")
      b:ClearFocus()
    end)
    box:SetScript("OnEditFocusLost", Commit)
    row.edit = box
  end

  local function Row(i)
    local row = list.rows[i]
    if row then return row end
    row = CreateFrame("Frame", nil, list)
    row:SetSize(width, rowH)
    row:SetPoint("TOPLEFT", list, "TOPLEFT", 0, -(i - 1) * rowH)
    row.text = row:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    row.text:SetPoint("LEFT", row, "LEFT", nameX, 0)
    if opts.nested then
      row.band = row:CreateTexture(nil, "BACKGROUND")
      row.band:SetAllPoints(row)
      row.band:SetColorTexture(Options.RGB("key"))
      row.band:SetAlpha(LIST_HOLDER_ALPHA)
    end
    if opts.remove then
      row.minus = Options.SmallButton(row, "-", 20)
      if minusRight then
        row.minus:SetPoint("RIGHT", row, "RIGHT", -28, 0)
      else
        row.minus:SetPoint("LEFT", row, "LEFT", 0, 0)
      end
      row.minus:SetScript("OnClick", function() list.Remove(row.key) end)
    end
    if opts.rename then
      AddNameBox(row)
      row.note = row:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
      row.note:SetPoint("LEFT", row, "LEFT", nameX + nameW + 12, 0)
      row.note:SetPoint("RIGHT", row, "RIGHT", -rightRoom, 0) -- (a long note stops short of the controls)
      row.note:SetJustifyH("LEFT")
      row.note:SetWordWrap(false)
    end
    if not opts.move then
      list.rows[i] = row
      return row
    end
    row.grip = Options.Grip(row,
      Core.Guard(M, context, function()
        dragKey = row.key
        ghost.text:SetText(row.label)
        ghost:Show()
        updater:Show()
      end),
      Core.Guard(M, context, function()
        local key = dragKey
        local at = opts.nested and CursorRows()
        local target = not opts.nested and TargetIndex()
        EndDrag()
        if key and at then
          local slot = list.DropSlot(key, at)
          if slot then list.Place(key, slot.before, slot.into) end
        elseif key and target then
          local from
          for j, item in ipairs(opts.items()) do
            if item.key == key then from = j end
          end
          -- the gold line sits between rows: dropping below yourself lands one higher
          if from and target > from then target = target - 1 end
          list.MoveTo(key, target)
        end
      end))
    row.grip:SetPoint("RIGHT", row, "RIGHT", -2, 0)
    list.rows[i] = row
    return row
  end

  local function AddRow(i)
    local row = list.addRows[i]
    if row then return row end
    row = CreateFrame("Frame", nil, list)
    row:SetSize(width, rowH)
    row.plus = Options.SmallButton(row, "+", 20)
    row.plus:SetPoint("LEFT", row, "LEFT", 0, 0)
    row.plus:SetScript("OnClick", function() list.Add(row.key) end)
    row.text = row:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    row.text:SetPoint("LEFT", row, "LEFT", 24, 0)
    list.addRows[i] = row
    return row
  end

  function list.Refresh()
    local items = opts.items()
    for i, item in ipairs(items) do
      local row = Row(i)
      row.key, row.label = item.key, item.label
      row.text:SetText(item.label)
      local fixed = item.fixed and true or false
      local plain = fixed or (item.plain and true or false)
      if row.minus then row.minus:SetShown(not fixed) end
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
        row:SetPoint("TOPLEFT", list, "TOPLEFT", indent, -(i - 1) * rowH)
        row:SetWidth(width - indent)
        row.band:SetShown(item.holds and true or false)
      end
      if row.note then
        row.note:SetText(item.note or "")
        row.note:SetTextColor(Options.RGB(item.bad and "bad" or "dim"))
      end
      row:Show()
    end
    for i = #items + 1, #list.rows do list.rows[i]:Hide() end
    local height = #items * rowH
    local available = opts.available and opts.available() or {}
    local addTop = height + LIST_ADD_GAP -- where the rows you can add start
    if list.addTitle then
      list.addTitle:ClearAllPoints()
      list.addTitle:SetPoint("TOPLEFT", list, "TOPLEFT", 2, -addTop)
      list.addTitle:SetShown(#available > 0)
      addTop = addTop + LIST_TITLE_H
    end
    for i, item in ipairs(available) do
      local row = AddRow(i)
      row.key = item.key
      row.text:SetText(item.label)
      row:ClearAllPoints()
      row:SetPoint("TOPLEFT", list, "TOPLEFT", 0, -(addTop + (i - 1) * rowH))
      row:Show()
    end
    for i = #available + 1, #list.addRows do list.addRows[i]:Hide() end
    if #available > 0 then height = addTop + #available * rowH end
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
  local list = Options.pendingChildren
  table.sort(list, function(a, b)
    local fa, fb = first and first(a) or false, first and first(b) or false
    if fa ~= fb then return fa end
    return tostring(a.outer.name):lower() < tostring(b.outer.name):lower()
  end)
  Options.childrenRegistered = true
  Options.childOrder = {}
  for _, page in ipairs(list) do
    page:RegisterNow()
    Options.childOrder[#Options.childOrder + 1] = page.outer.name
  end
  Options.pendingChildren = {}
end

-- Puts the page in the game's settings now (the modern Settings panel, or the old options frame)
function Page:RegisterNow()
  local parent = self.opts.parent
  if Settings and Settings.RegisterCanvasLayoutCategory then
    if parent and parent.category and Settings.RegisterCanvasLayoutSubcategory then
      self.category = Settings.RegisterCanvasLayoutSubcategory(parent.category, self.outer, self.outer.name)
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
    local sp = SettingsPanel
    if self.opts.parent and sp and sp.GetCurrentCategory and sp.SelectCategory then
      pcall(function()
        if sp:GetCurrentCategory() ~= self.category then sp:SelectCategory(self.category) end
      end)
    end
  elseif InterfaceOptionsFrame_OpenToCategory then
    InterfaceOptionsFrame_OpenToCategory(self.outer)
    InterfaceOptionsFrame_OpenToCategory(self.outer) -- old client bug: first call can land on the wrong page
  end
end
