-- RoboToolsCore, front end: the TSM-style dropdown and the lists that open under a control (UI widgets, part
-- of UI.lua; split from UI/Controls.lua, which loads first).

local _, ns = ...
local Core = ns.Core
local Theme = Core.Theme
local UI = Core.UI
local SIZE = Theme.SIZE

-- A list that opens under a control (a dropdown's, a pick arrow's) is a child of UIParent, never of the control:
-- a settings page scrolls, and a scroll area cuts off whatever hangs out of it (a list near a page's bottom edge
-- lost its last rows). It's scaled to match the control so it looks the same. Call it each time the list opens.
-- Returns the room under the control down to the screen's bottom edge, in the list's own units, or nil when the
-- game can't tell yet.
---@param list Frame
---@param owner Frame the control it opens under
---@return number|nil room
function UI.FloatList(list, owner)
  local ownerScale = tonumber(owner.GetEffectiveScale and owner:GetEffectiveScale())
  local parentScale = tonumber(UIParent.GetEffectiveScale and UIParent:GetEffectiveScale())
  if ownerScale and parentScale and parentScale > 0 then
    list:SetScale(ownerScale / parentScale)
  end

  -- (the list's scale now equals the control's, so the control's bottom is in the list's units too)
  return tonumber(owner.GetBottom and owner:GetBottom())
end

-- A TSM-style dropdown: a box showing the choice with TSM's caret; click opens a list under it (TSM's checkmark
-- on the choice). A pick, a click anywhere else, or hiding the box closes it. A list taller than
-- DROPDOWN_MAX_HEIGHT, or than the room under the box, scrolls (a TSM group list can be very long).
-- opts = { width, items, get, set, placeholder, module, context }:
--   items = { { key, label }, ... } or a function that gives it, read each time the list opens or refreshes (a
--     plain name works as both its key and its label; { heading = "text" } is a label row that can't be picked);
--   get = fn() -> the picked key: a pick-one list, the box shows the choice and the list checks it. Left out,
--     it's a pick-to-act menu: the box keeps `placeholder` and set(key) does the action;
--   set = fn(key), placeholder = what the box says while nothing is picked;
--   multi = true: each pick is ticked or unticked and the list stays open, so several can be picked in a row.
--     isOn = fn(key) says which are ticked, set = fn(key, on) saves one, summary = fn() -> what the box says
--     (else the placeholder);
--   dimPlaceholder = true: the placeholder shows in gray while nothing is picked (a pick list, not a menu);
--   textRole = the text role of the box's own words (default a button's, "title"): "text" matches a UI.TextBox
--     beside it.
-- An empty list turns the box off. Returns the box; box:Refresh() redraws the shown choice (call it after the
-- list or the choice changed some other way), box.menu is the list, box:Pick(key) picks. box.opts = the options it
-- was made with.
local DROPDOWN_WIDTH = 120 -- unless opts.width says otherwise
local DROPDOWN_ROW_HEIGHT = SIZE.button
local DROPDOWN_MAX_HEIGHT = 400
local DROPDOWN_MIN_ROWS = 3 -- a list right at the screen's bottom still shows this many rows (and scrolls)
local DROPDOWN_GAP, SCREEN_MARGIN = 2, 8 -- between the box and its list; kept free above the screen's bottom edge
local MENU_EDGE = 4 -- a dropdown menu's edge to its rows
UI.DROPDOWN_ROW_HEIGHT, UI.MENU_EDGE = DROPDOWN_ROW_HEIGHT, MENU_EDGE -- (the right-click menu, UI/Menu.lua, uses both)
local MENU_SCROLL_ROOM = 10 -- a scrolling list's rows stop this far short of its right edge, for the thin bar
-- The open list grows past its box's width to show its longest choice whole, up to this (a renamed backup was cut
-- with dots); a choice longer still keeps its row's reveal. A row's words sit ROW_TEXT_LEFT from its left
-- edge and stop ROW_TEXT_RIGHT short of its right one (room for the checkmark).
local DROPDOWN_MAX_LIST_WIDTH = 520
local ROW_TEXT_LEFT, ROW_TEXT_RIGHT = 6, 24

-- opts.items as { { key, label }, ... }: a plain name is its own key; { heading = "text" } is a label row that
-- can't be picked (multi-select lists use it to group their choices)
---@param opts table a UI.Dropdown's opts
---@return table[] entries
local function DropdownEntries(opts)
  local given = opts.items
  if type(given) == "function" then
    given = Core.SafeCall(opts.module, "listing the choices", given)
  end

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

--- The picked key (nil for a pick-to-act menu)
local function Current(dropdown)
  local opts = dropdown.opts
  if opts.get then
    return Core.SafeCall(opts.module, opts.context or "reading a list's choice", opts.get)
  end
end

--- Whether a multi-select list's entry is ticked
local function IsTicked(dropdown, key)
  local opts = dropdown.opts
  return Core.SafeCall(opts.module, opts.context or "reading a list's choices", opts.isOn, key) and true or false
end

--- The most the list shows before it scrolls: DROPDOWN_MAX_HEIGHT, less when the box sits low on the screen
local function MaxHeight(dropdown)
  local below = UI.FloatList(dropdown.menu, dropdown)
  if not below then
    return DROPDOWN_MAX_HEIGHT
  end

  local fits = below - DROPDOWN_GAP - 2 * MENU_EDGE - SCREEN_MARGIN
  return math.max(math.min(DROPDOWN_MAX_HEIGHT, fits), DROPDOWN_MIN_ROWS * DROPDOWN_ROW_HEIGHT)
end

--- The index-th row of the list, made the first time it's needed and reused after
local function MenuRow(dropdown, index)
  local menu = dropdown.menu
  local row = menu.rows[index]
  if row then
    return row
  end

  row = CreateFrame("Button", nil, menu.content)
  local rowTop = -(index - 1) * DROPDOWN_ROW_HEIGHT
  row:SetHeight(DROPDOWN_ROW_HEIGHT)
  row:SetPoint("TOPLEFT", menu.content, "TOPLEFT", 0, rowTop)
  row:SetPoint("TOPRIGHT", menu.content, "TOPRIGHT", 0, rowTop)
  UI.HoverFill(row)
  row.text = Theme.Text(row:CreateFontString(nil, "ARTWORK"), "text")
  row.text:SetPoint("LEFT", row, "LEFT", ROW_TEXT_LEFT, 0)
  row.text:SetPoint("RIGHT", row, "RIGHT", -ROW_TEXT_RIGHT, 0) -- (stops short of the checkmark)
  row.text:SetJustifyH("LEFT")
  row.text:SetWordWrap(false)
  row.check = row:CreateTexture(nil, "ARTWORK")
  row.check:SetPoint("RIGHT", row, "RIGHT", -4, 0)
  UI.SetIcon(row.check, "check", "accent")
  row:SetScript("OnEnter", function(self) UI.SetHover(self, true) end)
  row:SetScript("OnLeave", function(self) UI.SetHover(self, false) end)
  row:SetScript("OnClick", function(self)
    if self.isHeading then
      return
    end
    dropdown:Pick(self.key)
  end)

  UI.AddTip(
    row,
    { kind = "reveal", reveals = row.text, module = dropdown.opts.module, context = "showing a choice's full name" }
  )
  menu.rows[index] = row
  return row
end

-- The list's width: the box's, or wider to show its longest choice whole, up to DROPDOWN_MAX_LIST_WIDTH (room = the
-- scroll bar's, when it scrolls). Reads the rows' words as set; a client that can't measure them keeps the box's.
local function ListWidth(dropdown, count, room)
  local widest = 0
  for index = 1, count do
    local text = dropdown.menu.rows[index].text
    widest = math.max(widest, tonumber(text.GetUnboundedStringWidth and text:GetUnboundedStringWidth()) or 0)
  end

  local needed = math.ceil(widest) + ROW_TEXT_LEFT + ROW_TEXT_RIGHT + 2 * MENU_EDGE + room
  return math.max(dropdown.boxWidth, math.min(needed, DROPDOWN_MAX_LIST_WIDTH))
end

-- Fills the list from the items as they are now, and sizes it: its own height up to the most it shows, and wide
-- enough for its longest choice (ListWidth). A list opens at its top; keepScroll (a redraw while it's open, like a
-- tick in a long multi-select) keeps where it was scrolled to, as far as the list still reaches.
local function Populate(dropdown, keepScroll)
  local opts, menu = dropdown.opts, dropdown.menu
  local scroll, content = menu.scroll, menu.content
  local scrolled = keepScroll and scroll:GetVerticalScroll() or 0
  local entries, current = DropdownEntries(opts), Current(dropdown)
  local contentHeight, maxHeight = #entries * DROPDOWN_ROW_HEIGHT, MaxHeight(dropdown)
  local overflows = contentHeight > maxHeight
  local room = overflows and MENU_SCROLL_ROOM or 0
  local viewHeight = math.min(contentHeight, maxHeight)
  scroll:ClearAllPoints()
  scroll:SetPoint("TOPLEFT", menu, "TOPLEFT", MENU_EDGE, -MENU_EDGE)
  scroll:SetPoint("TOPRIGHT", menu, "TOPRIGHT", -MENU_EDGE - room, -MENU_EDGE)
  scroll:SetHeight(math.max(viewHeight, 1))
  menu:SetHeight(viewHeight + 2 * MENU_EDGE)
  for index, entry in ipairs(entries) do
    local row = MenuRow(dropdown, index)
    row.key, row.isHeading = entry.key, entry.heading ~= nil
    row.text:SetText(entry.heading or entry.label)
    if row.isHeading then
      Theme.Text(row.text, "header") -- (a heading: gold, not a choice)
      row.check:Hide()
    else
      Theme.Text(row.text, "text")
      if opts.multi then
        row.check:SetShown(IsTicked(dropdown, entry.key))
      else
        row.check:SetShown(opts.get ~= nil and entry.key == current)
      end
    end

    row:Show()
  end

  for index = #entries + 1, #menu.rows do menu.rows[index]:Hide() end
  local width = ListWidth(dropdown, #entries, room)
  menu:SetWidth(width)
  menu.listWidth = width - 2 * MENU_EDGE
  content:SetWidth(menu.listWidth - room)
  UI.SetListHeight(scroll, content, contentHeight)
  if type(scrolled) ~= "number" then
    scrolled = 0
  end

  scroll:SetVerticalScroll(math.max(0, math.min(scrolled, contentHeight - viewHeight)))
end

-- What a dropdown can do: UI.Dropdown gives these to each one it makes (UI.AddMethods)
local DropdownMethods = {}

--- Redraws the shown choice, and the list while it's open
function DropdownMethods:Refresh()
  local opts = self.opts
  local entries, current = DropdownEntries(opts), Current(self)
  local shown, picked = opts.placeholder or "", false
  if opts.multi then
    -- (a multi-select box says what's picked: opts.summary() -> text, else the placeholder)
    local summary = opts.summary
      and Core.SafeCall(opts.module, opts.context or "reading a list's choices", opts.summary)
    if type(summary) == "string" and summary ~= "" then
      shown, picked = summary, true
    end
  elseif opts.get then
    for _, entry in ipairs(entries) do
      if entry.key == current then
        shown, picked = entry.label, true
      end
    end
  end

  -- (dimPlaceholder: the placeholder in gray, like a text box's hint; a color code, so the box's own repaint on
  -- hover keeps it)
  if opts.dimPlaceholder and not picked and shown ~= "" then
    shown = Theme.Code("textDim") .. shown .. "|r"
  end

  self:SetText(shown)
  self:SetEnabled(#entries > 0)
  if self.menu:IsShown() then
    Populate(self, true)
  end
end

---@param key any an entry's key
function DropdownMethods:Pick(key)
  local opts = self.opts
  if opts.multi then
    Core.SafeCall(opts.module, opts.context or "picking from a list", opts.set, key, not IsTicked(self, key))
    self:Refresh() -- (the open list too)
    return
  end

  self.menu:Hide()
  Core.SafeCall(opts.module, opts.context or "picking from a list", opts.set, key)
  self:Refresh()
end

--- The dev tooltip's lines for a dropdown (it is handed the tagged frame: the dropdown itself)
local function DropdownFields(dropdown)
  local opts = dropdown.opts
  local entries, ticked = DropdownEntries(opts), 0
  -- (a list may have no summary: the ticked entries are counted then)
  local picked = opts.multi and opts.summary and Core.SafeCall(opts.module, "reading a list's choices", opts.summary)
  for _, entry in ipairs(opts.multi and entries or {}) do
    if not entry.heading and IsTicked(dropdown, entry.key) then
      ticked = ticked + 1
    end
  end

  if opts.multi then
    picked = picked or ("%d ticked"):format(ticked)
  else
    picked = Current(dropdown)
  end

  return { { "Picked", tostring(picked) }, { "Entries", tostring(#entries) } }
end

-- The list that opens under the box: a child of UIParent (UI.FloatList: never cut off), with a scroll list in it.
-- Its left edge lines up with the box's; its width is the box's until Populate widens it for a long choice.
local function CreateMenu(dropdown, width)
  local menu = CreateFrame("Frame", nil, UIParent, UI.BACKDROP_TEMPLATE)
  dropdown.menu = menu
  menu:SetFrameStrata("FULLSCREEN_DIALOG")
  menu:SetPoint("TOPLEFT", dropdown, "BOTTOMLEFT", 0, -DROPDOWN_GAP)
  menu:SetWidth(width)
  menu:SetClampedToScreen(true) -- (a list widened for a long choice stays on screen by a window at the screen's edge)
  menu:EnableMouse(true)
  menu:Hide()
  UI.MenuBox(menu)
  menu.listWidth = width - 2 * MENU_EDGE
  menu.scroll, menu.content = UI.ScrollList(menu, menu.listWidth)
  menu.rows = {}
  return menu
end

---@param parent Frame
---@param opts table
---@return Button
function UI.Dropdown(parent, opts)
  local width = opts.width or DROPDOWN_WIDTH
  local dropdown = UI.Button(parent, width)
  dropdown.opts, dropdown.boxWidth = opts, width
  dropdown.label:ClearAllPoints()
  dropdown.label:SetPoint("LEFT", dropdown, "LEFT", 8, 0)
  dropdown.label:SetPoint("RIGHT", dropdown, "RIGHT", -24, 0) -- (stops short of the caret)
  dropdown.label:SetJustifyH("LEFT")
  dropdown.label:SetWordWrap(false) -- (one line: a long choice is cut, and the reveal below shows it in full)
  if opts.textRole then
    Theme.Text(dropdown.label, opts.textRole)
  end

  dropdown.caret = dropdown:CreateTexture(nil, "ARTWORK")
  dropdown.caret:SetPoint("RIGHT", dropdown, "RIGHT", -6, 0)
  UI.SetIcon(dropdown.caret, "caretDown", "textDim")
  local menu = CreateMenu(dropdown, width)
  UI.AddMethods(dropdown, DropdownMethods)
  UI.HideOnClickAway(menu, dropdown, "closing a dropdown")
  dropdown:SetScript("OnClick", function()
    if menu:IsShown() then
      menu:Hide()
    else
      Populate(dropdown)
      menu:Show()
    end
  end)

  dropdown:SetScript("OnHide", function() menu:Hide() end)
  -- (the shown choice in full when the box cuts it; a tip the page sets on the box later keeps this reveal for
  -- whenever it has nothing to say: UI.AddTip)
  UI.AddTip(
    dropdown,
    { kind = "reveal", reveals = dropdown.label, module = opts.module, context = "showing a list's full choice" }
  )
  dropdown:Refresh()
  UI.AddDevInfo(dropdown, "dropdown", opts.module, DropdownFields)
  return dropdown
end
