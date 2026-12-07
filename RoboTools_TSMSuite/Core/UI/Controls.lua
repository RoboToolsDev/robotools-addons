-- RoboToolsCore, front end: icons, the dropdown, the settings inputs (text box, checkbox, slider), the search
-- box, scroll lists and list rows (UI widgets, part of UI.lua).

local _, ns = ...
local Core = ns.Core
local Theme = Core.Theme
local UI, Tooltip = Core.UI, Core.Tooltip
local SIZE = Theme.SIZE
local DEV_TEXT_MAX = 60 -- how much of a box's typed text the dev tooltip shows

-- One of TSM's icons on a texture, tinted in a theme role (default "text"), and re-tinted when the theme
-- changes (Core.Theme.Refresh). texture.icon = the icon's name.
local iconRoles = setmetatable({}, { __mode = "k" }) -- texture -> the role it's tinted in
---@param texture Texture
---@param name string a UI.ICONS name
---@param role RoboTools.ColorRole|"positive"|"negative"|"warning"|nil
function UI.SetIcon(texture, name, role)
  local left, right, top, bottom = unpack(UI.ICONS[name])
  local sheet = UI.ICON_SHEET_SIZE
  texture:SetTexture(UI.ICON_FILE)
  texture:SetTexCoord(left / sheet, right / sheet, top / sheet, bottom / sheet)
  texture:SetSize(SIZE.icon, SIZE.icon)
  texture.icon = name
  iconRoles[texture] = role or "text"
  texture:SetVertexColor(Theme.RGB(iconRoles[texture]))
end
Theme.OnRefresh(function()
  for texture, role in pairs(iconRoles) do texture:SetVertexColor(Theme.RGB(role)) end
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
UI.DROPDOWN_ROW_HEIGHT, UI.MENU_EDGE = DROPDOWN_ROW_HEIGHT, MENU_EDGE -- (the right-click menu, UI/Menu.lua, uses both)
local MENU_SCROLL_ROOM = 10 -- a scrolling list's rows stop this far short of its right edge, for the thin bar

-- opts.items as { { key, label }, ... }: a plain name is its own key; { heading = "text" } is a label row that
-- can't be picked (multi-select lists use it to group their choices)
---@param opts table a UI.Dropdown's opts
---@return table[] entries
local function DropdownEntries(opts)
  local given = opts.items
  if type(given) == "function" then given = Core.SafeCall(opts.module, "listing the choices", given) end
  local entries = {}
  for index, item in ipairs(given or {}) do
    if type(item) == "table" then
      entries[index] = { key = item.key, label = item.label, heading = item.heading }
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
    row:SetScript("OnClick", function(self)
      if self.isHeading then return end
      dropdown:Pick(self.key)
    end)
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
      row.key, row.isHeading = entry.key, entry.heading ~= nil
      row.text:SetText(entry.heading or entry.label)
      if row.isHeading then
        Theme.Text(row.text, "header") -- (a heading: gold, not a choice)
        row.check:Hide()
      else
        Theme.Text(row.text, "text")
        if opts.multi then
          row.check:SetShown(Core.SafeCall(opts.module, opts.context or "reading a list's choices", opts.isOn,
            entry.key) and true or false)
        else
          row.check:SetShown(opts.get ~= nil and entry.key == current)
        end
      end
      row:Show()
    end
    for index = #entries + 1, #menu.rows do menu.rows[index]:Hide() end
    UI.SetListHeight(scroll, content, contentHeight)
    scroll:SetVerticalScroll(0)
  end

  function dropdown:Refresh()
    local entries, current = DropdownEntries(opts), Current()
    local shown = opts.placeholder or ""
    if opts.multi then
      -- (a multi-select box says what's picked: opts.summary() -> text, else the placeholder)
      local summary = opts.summary and Core.SafeCall(opts.module, opts.context or "reading a list's choices",
        opts.summary)
      if type(summary) == "string" and summary ~= "" then shown = summary end
    elseif opts.get then
      for _, entry in ipairs(entries) do
        if entry.key == current then shown = entry.label end
      end
    end
    self:SetText(shown)
    self:SetEnabled(#entries > 0)
    if menu:IsShown() then Populate() end
  end
  function dropdown:Pick(key)
    if opts.multi then
      -- (opts.multi: each pick is ticked or unticked, opts.isOn(key) says which and opts.set(key, on) saves it; the
      -- list stays open so several can be picked in a row)
      local context = opts.context or "reading a list's choices"
      local on = Core.SafeCall(opts.module, context, opts.isOn, key) and true or false
      Core.SafeCall(opts.module, opts.context or "picking from a list", opts.set, key, not on)
      self:Refresh()
      if menu:IsShown() then Populate() end
      return
    end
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
  UI.AddDevInfo(dropdown, "dropdown", opts.module, function()
    local entries, ticked = DropdownEntries(opts), 0
    -- (a list may have no summary: the ticked entries are counted then; UAT 1zb r4, the subgroup lists)
    local picked = opts.multi and opts.summary and Core.SafeCall(opts.module, "reading a list's choices", opts.summary)
    for _, entry in ipairs(opts.multi and entries or {}) do
      if not entry.heading and opts.isOn(entry.key) then ticked = ticked + 1 end
    end
    if opts.multi then picked = picked or ("%d ticked"):format(ticked) else picked = Current() end
    return { { "Picked", tostring(picked) }, { "Entries", tostring(#entries) } }
  end)
  return dropdown
end

-- (The right-click menu, UI.OpenMenu, is in UI/Menu.lua.)

-- ============================================================================
-- Inputs for settings: a text box, a checkbox and a slider, flat in the theme's colors like the buttons
-- ============================================================================

-- A box to type in: the control color outlined, TSM's text font, the text 6px in from the edges. The caller
-- anchors it and sets its scripts (OnEnterPressed, OnEscapePressed, ...). Typing only goes here after you click
-- it, so movement keys keep working. height defaults to a button's.
---@param parent Frame
---@param width number|nil
---@param height number|nil
---@param module RoboTools.Module|nil its owner, for the dev tooltip
---@return EditBox
function UI.TextBox(parent, width, height, module)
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
  UI.AddDevInfo(box, "text box", module, function()
    local typed = tostring(box:GetText() or "")
    return { { "Typed", typed:sub(1, DEV_TEXT_MAX) }, { "Has focus", tostring(box:HasFocus() and true or false) } }
  end)
  return box
end

UI.CHECKBOX_SIZE = SIZE.icon + 4 -- a checkbox's box; TSM's check mark sits in it

-- A checkbox: a small outlined box with TSM's check mark when it's on (:SetChecked / :GetChecked work as
-- usual, and a click toggles it before OnClick runs). Brighter while hovered. The caller anchors it.
---@param parent Frame
---@param size number|nil defaults to UI.CHECKBOX_SIZE
---@param module RoboTools.Module|nil its owner, for the dev tooltip
---@return CheckButton
function UI.Checkbox(parent, size, module)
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
  UI.AddDevInfo(checkbox, "checkbox", module, function()
    return { { "Checked", tostring(checkbox:GetChecked() and true or false) } }
  end)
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
---@param module RoboTools.Module|nil its owner, for the dev tooltip
---@return Slider
function UI.Slider(parent, width, minValue, maxValue, step, module)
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
  UI.AddDevInfo(slider, "slider", module, function()
    return { { "Value", tostring(slider:GetValue()) },
      { "Range", ("%s to %s, step %s"):format(minValue, maxValue, step) } }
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
  local box = UI.TextBox(parent, nil, SIZE.tsmRow, opts.module)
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
  UI.AddDevInfo(box, "search box", opts.module, function()
    return { { "Typed", tostring(box:GetText() or ""):sub(1, DEV_TEXT_MAX) }, { "Hint", tostring(box.hint:GetText()) } }
  end, opts.hint or "Search")
  UI.AddDevInfo(clear, "search clear button", opts.module, nil, "Clear search")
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
---@param module RoboTools.Module|nil its owner, for the dev tooltip
---@return ScrollFrame scroll, Frame child
function UI.ScrollList(parent, width, module)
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
  UI.AddDevInfo(scroll, "scroll list", module, function()
    return { { "Scrolled", tostring(scroll:GetVerticalScroll()) }, { "Content height", tostring(scroll.contentHeight) },
      { "Scrollbar shown", tostring(bar:IsShown() and true or false) } }
  end)
  UI.AddDevInfo(grab, "scrollbar", module, nil, "Scrollbar")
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
  UI.AddDevInfo(row, "list row", opts.module, function()
    return { { "Text", row.text:GetText() or "" }, { "Count", row.count:GetText() or "" } }
  end)
  return row
end

