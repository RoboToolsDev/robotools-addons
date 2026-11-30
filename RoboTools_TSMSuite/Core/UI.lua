-- RoboToolsCore, part 3 of 4: cursor tooltip and UI widgets (side panel, rows, tabs, lists).
-- Every module builds its windows from these, so they all look and act the same. Clicks, tooltips and
-- window updates in these widgets run through Core.SafeCall (Errors.lua), so errors land in the log.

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
function Tooltip.Show(owner, build, opts)
  ttOwner, ttBuild, ttOpts = owner, build, opts or {}
  StopTooltipEvents()
  DrawTooltip()
  if ttOpts.modifier then Core.RegisterEvent(Tooltip, "MODIFIER_STATE_CHANGED", OnTooltipEvent) end
  if ttOpts.items then Core.RegisterEvent(Tooltip, "GET_ITEM_INFO_RECEIVED", OnTooltipEvent) end
end

-- Redraw now (after a click changed what it says), if owner's tooltip is still up
function Tooltip.Refresh(owner)
  if ttOwner == owner and GameTooltip:IsOwned(owner) then DrawTooltip() end
end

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

-- Background opacity for every side panel. The Suite points this at its setting.
function UI.Opacity()
  return 0.75
end

-- TSM-style flat box with a 1px border while matching TSM's theme; Blizzard's tooltip box otherwise
local FLAT_BACKDROP = {
  bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1,
  insets = { left = 1, right = 1, top = 1, bottom = 1 },
}
local TOOLTIP_BACKDROP = {
  bgFile = "Interface\\Tooltips\\UI-Tooltip-Background", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
  edgeSize = 12, insets = { left = 3, right = 3, top = 3, bottom = 3 },
}

local function ApplyBox(f, box)
  local themed = Theme.Enabled() and true or false
  if f.rtThemedBox ~= themed then -- only swap the backdrop when the style changes
    f:SetBackdrop(themed and FLAT_BACKDROP or TOOLTIP_BACKDROP)
    f.rtThemedBox = themed
  end
  local r, g, b = Theme.Color(box.fill)
  f:SetBackdropColor(r, g, b, box.alpha)
  f:SetBackdropBorderColor(Theme.Color(box.edge))
end
Theme.ApplyBoxes = function()
  for f, box in pairs(Theme.boxes) do ApplyBox(f, box) end
end

-- See-through box: background in the theme's `fill` color (default the window background) at `alpha`,
-- border in `edge` (default the border color). Follows theme changes (Core.Theme.Refresh).
function UI.Box(f, alpha, fill, edge)
  if not f.SetBackdrop then return end
  local box = { alpha = alpha, fill = fill or "bg", edge = edge or "border" }
  Theme.boxes[f] = box
  ApplyBox(f, box)
end

-- Flat button in the theme's colors, like TSM's: box color, 1px border, title font, brighter while
-- hovered, dim text while disabled. :SetText / :GetText work as usual. Use HookScript for OnEnter /
-- OnLeave so the hover look stays.
function UI.Button(parent, width, height)
  local b = CreateFrame("Button", nil, parent, UI.BACKDROP_TEMPLATE)
  b:SetSize(width, height or 22)
  local label = b:CreateFontString(nil, "ARTWORK")
  Theme.Text(label, "title")
  label:SetPoint("CENTER", 0, 0)
  b:SetFontString(label)
  b.label = label
  local function Paint(hover)
    local enabled = b:IsEnabled()
    UI.Box(b, 1, hover and enabled and "boxHigh" or "box", "border")
    label:SetTextColor(Theme.Color(enabled and (Theme.Enabled() and "text" or "accent") or "textDim"))
  end
  b:SetScript("OnEnter", function() Paint(true) end)
  b:SetScript("OnLeave", function() Paint(false) end)
  b:SetScript("OnEnable", function() Paint(false) end)
  b:SetScript("OnDisable", function() Paint(false) end)
  Theme.OnRefresh(function() Paint(false) end)
  Paint(false)
  return b
end

-- Scrollbar only when the list (scroll.contentH) is taller than the space it has, with a thumb as long
-- as the share of the list you can see. Checked on every list update and whenever the scroll area
-- resizes or shows. Height 0 = not laid out yet; OnSizeChanged rechecks.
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
-- ~10px on its right for the scrollbar. TSM-style scrollbar: a thin thumb in the theme's outline color
-- (lighter while hovered); the mouse wheel scrolls.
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
function UI.SetListHeight(scroll, child, h)
  child:SetHeight(math.max(h, 1))
  scroll.contentH = h
  UI.FitScrollBar(scroll)
end

-- Small gold text button (+, -, <, >), white while hovered. tipText(button) gives its cursor tooltip.
-- module = M, for error messages.
function UI.GlyphButton(parent, size, tipText, module)
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(size, size)
  b.glyph = b:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
  b.glyph:SetPoint("CENTER", 0, 1)
  b.glyph:SetTextColor(Theme.Color("accent"))
  b:SetScript("OnEnter", function(self)
    self.glyph:SetTextColor(Theme.Color("text"))
    if tipText then
      Tooltip.Show(self, function(tt) tt:AddLine(tipText(self), 1, 1, 1, true) end, { module = module })
    end
  end)
  b:SetScript("OnLeave", function(self)
    self.glyph:SetTextColor(Theme.Color("accent"))
    Tooltip.Hide()
  end)
  return b
end

-- List row: icon, no-wrap text, and a right-aligned count the text can't push out of view.
-- opts.action = a GlyphButton on the left (row.action, with row.action.row = row; opts.actionTip(button)
-- for its tooltip); opts.inset = icon/count distance from the edges (default 0); opts.highlight = highlight on mouseover;
-- opts.module = M, for error messages.
function UI.ListRow(parent, width, height, opts)
  opts = opts or {}
  local inset = opts.inset or 0
  local row = CreateFrame("Button", nil, parent)
  row:SetSize(width, height)
  if opts.highlight then row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD") end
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

-- Plain gold < / > collapse button (text, so it shows on every client); white while hovered.
-- tipText() gives its tooltip line; onClick(self) flips the state; the tooltip follows the new state.
-- module = M, for error messages.
function UI.CollapseToggle(parent, tipText, onClick, module)
  local toggle = CreateFrame("Button", nil, parent, UI.BACKDROP_TEMPLATE)
  toggle:SetSize(16, 28)
  UI.Box(toggle, 1, "box", "border") -- a small handle, like a tab on the window's edge
  toggle.glyph = toggle:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
  toggle.glyph:SetPoint("CENTER", 0, 1)
  toggle.glyph:SetTextColor(Theme.Color("accent"))
  toggle:SetScript("OnClick", function(self)
    Core.SafeCall(module, "collapsing or expanding its window", onClick, self)
    Tooltip.Refresh(self)
  end)
  toggle:SetScript("OnEnter", function(self)
    self.glyph:SetTextColor(Theme.Color("text"))
    Tooltip.Show(self, function(tt) tt:AddLine(tipText()) end, { module = module })
  end)
  toggle:SetScript("OnLeave", function(self)
    self.glyph:SetTextColor(Theme.Color("accent"))
    Tooltip.Hide()
  end)
  return toggle
end

-- Full width with body shown (the toggle is a handle on the outside of the right edge, so the window's
-- content doesn't have to make room for it), or a thin strip with just the toggle, centered at the top.
-- < collapses, > expands. With a label the strip's button reads "DNS >" at normal size, as wide as the strip.
function UI.ApplyCollapsed(f, body, toggle, collapsed, width, stripWidth, label)
  f:SetWidth(collapsed and stripWidth or width)
  body:SetShown(not collapsed)
  if label then
    toggle.glyph:SetFontObject(collapsed and "GameFontNormal" or "GameFontNormalLarge")
    toggle.glyph:SetText(collapsed and (label .. " >") or "<")
    toggle:SetSize(collapsed and stripWidth - 4 or 18, 18)
    -- SetFontObject resets the color
    toggle.glyph:SetTextColor(Theme.Color(toggle:IsMouseOver() and "text" or "accent"))
  else
    toggle.glyph:SetText(collapsed and ">" or "<")
  end
  toggle:ClearAllPoints()
  if collapsed then
    toggle:SetPoint("TOP", f, "TOP", 0, -4)
  else
    toggle:SetPoint("TOPLEFT", f, "TOPRIGHT", -1, -6) -- overlaps the window's 1px border
  end
end

-- Dock f to the right edge of target, top to bottom, so its height follows target's
function UI.DockRight(f, target)
  f:ClearAllPoints()
  f:SetPoint("TOPLEFT", target, "TOPRIGHT", 2, 0)
  f:SetPoint("BOTTOMLEFT", target, "BOTTOMRIGHT", 2, 0)
  f:SetFrameStrata(target:GetFrameStrata())
  f:SetFrameLevel(target:GetFrameLevel() + 20)
end

-- Run fn every `seconds` while f is shown. module + context ("updating the craft list") name it in
-- error messages; an error is logged once and chat hears about it once, not every tick.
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

function UI.SidePanel(opts)
  local p = { opts = opts }
  local win = CreateFrame("Frame", nil, UIParent, UI.BACKDROP_TEMPLATE)
  win:SetWidth(opts.width)
  UI.Box(win, UI.Opacity())
  win:EnableMouse(true) -- don't click through to the world
  win:Hide()
  local body = CreateFrame("Frame", nil, win) -- everything but the collapse button
  body:SetAllPoints()
  p.win, p.body = win, body

  function p:Layout()
    UI.ApplyCollapsed(win, body, p.toggle, opts.collapsed(), opts.width, opts.stripWidth or 24)
    UI.Box(win, UI.Opacity())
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
-- Copy window: a movable box with read-only-ish text you can select and copy (Ctrl+A, Ctrl+C).
-- Used for the error report. UI.ShowCopyWindow(title, text).
-- ============================================================================

local copyWin
function UI.ShowCopyWindow(title, text)
  if not copyWin then
    copyWin = CreateFrame("Frame", "RoboToolsCopyWindow", UIParent, UI.BACKDROP_TEMPLATE)
    copyWin:SetSize(620, 420)
    copyWin:SetPoint("CENTER")
    copyWin:SetFrameStrata("DIALOG")
    UI.Box(copyWin, 0.95)
    copyWin:EnableMouse(true)
    copyWin:SetMovable(true)
    copyWin:RegisterForDrag("LeftButton")
    copyWin:SetScript("OnDragStart", copyWin.StartMoving)
    copyWin:SetScript("OnDragStop", copyWin.StopMovingOrSizing)
    if UISpecialFrames then table.insert(UISpecialFrames, "RoboToolsCopyWindow") end -- Esc closes it

    copyWin.title = Theme.Text(copyWin:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "title")
    copyWin.title:SetPoint("TOPLEFT", 12, -10)
    local hint = Theme.Text(copyWin:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
    hint:SetPoint("TOPRIGHT", -36, -12)
    hint:SetText("Ctrl+A then Ctrl+C to copy")
    local close = CreateFrame("Button", nil, copyWin, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", 0, 0)

    local scroll = CreateFrame("ScrollFrame", nil, copyWin, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 12, -32)
    scroll:SetPoint("BOTTOMRIGHT", -32, 12)
    local box = CreateFrame("EditBox", nil, scroll)
    box:SetMultiLine(true)
    box:SetAutoFocus(false)
    box:SetFontObject("ChatFontNormal")
    box:SetWidth(570)
    box:SetScript("OnEscapePressed", function() copyWin:Hide() end)
    box:SetScript("OnTextChanged", function(self, user) if user then self:SetText(copyWin.text or "") end end)
    scroll:SetScrollChild(box)
    copyWin.box = box
  end
  copyWin.text = text
  copyWin.title:SetText(title)
  copyWin.box:SetText(text)
  copyWin:Show()
  copyWin.box:SetFocus()
  copyWin.box:HighlightText()
  return copyWin
end

-- ============================================================================
-- Tabs and sectioned lists
-- ============================================================================

-- Row of tabs across the top of a window. tabs = { { key, label, tip (text or function) }, ... };
-- onSelect(key) runs on a click. bar:Select(key) shows which one is open (bright box) without calling
-- onSelect. The tabs share the bar's width evenly; anchor the bar's left and right edges.
-- module = M, for error messages.
function UI.TabBar(parent, tabs, onSelect, module)
  local bar = CreateFrame("Frame", nil, parent)
  bar:SetHeight(22)
  bar.buttons = {}
  local n = #tabs
  for i, tab in ipairs(tabs) do
    local b = CreateFrame("Button", nil, bar, UI.BACKDROP_TEMPLATE)
    b.key = tab.key
    b:SetHeight(22)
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
          tt:AddLine(type(tab.tip) == "function" and tab.tip() or tab.tip, 1, 1, 1, true)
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
