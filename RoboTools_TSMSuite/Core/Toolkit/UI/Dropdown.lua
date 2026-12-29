-- The TSM-style dropdown, and the list that opens under a control

local _, ns = ...
local Core = ns.Core
local Theme = Core.Theme
local UI = Core.UI
local SIZE = Theme.SIZE

--[[
  Fit a list to the control it opens under, each time it opens. Returns the room below, down to the screen's edge
  The list is a child of UIParent, never of the control: a scrolling settings page would cut it off
]]
---@param list Frame
---@param owner Frame the control it opens under
---@return number|nil room
function UI.FloatList(list, owner)
  local ownerScale = tonumber(owner.GetEffectiveScale and owner:GetEffectiveScale())
  local parentScale = tonumber(UIParent.GetEffectiveScale and UIParent:GetEffectiveScale())
  if ownerScale and parentScale and parentScale > 0 then
    list:SetScale(ownerScale / parentScale)
  end

  -- The list has the control's scale now, so this is in its units too
  return tonumber(owner.GetBottom and owner:GetBottom())
end

local DROPDOWN_WIDTH = 120 -- unless opts.width is given
local DROPDOWN_ROW_HEIGHT = SIZE.button
local DROPDOWN_MAX_HEIGHT = 400
local DROPDOWN_MIN_ROWS = 3 -- shown even right at the screen's bottom
local DROPDOWN_GAP, SCREEN_MARGIN = 2, 8 -- from the box to its list, and from the list to the screen's bottom edge
local MENU_EDGE = 4 -- to its rows
UI.DROPDOWN_ROW_HEIGHT, UI.MENU_EDGE = DROPDOWN_ROW_HEIGHT, MENU_EDGE -- for the right-click menu
local MENU_SCROLL_ROOM = 10 -- for the thin bar
-- The list grows past its box to show its longest choice whole, up to this
local DROPDOWN_MAX_LIST_WIDTH = 520
local ROW_TEXT_LEFT, ROW_TEXT_RIGHT = 6, 24 -- a row's words, from its edges. The right side fits the checkmark

--- Get the list's entries. A plain name is its own key, and one with a heading can't be picked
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

--- Get the picked key, or nil for a menu that only acts
local function Current(dropdown)
  local opts = dropdown.opts
  if opts.get then
    return Core.SafeCall(opts.module, opts.context or "reading a list's choice", opts.get)
  end
end

--- Check if a multi-select entry is ticked
local function IsTicked(dropdown, key)
  local opts = dropdown.opts
  return Core.SafeCall(opts.module, opts.context or "reading a list's choices", opts.isOn, key) and true or false
end

--- Get how tall the list may be before it scrolls
local function MaxHeight(dropdown)
  local below = UI.FloatList(dropdown.menu, dropdown)
  if not below then
    return DROPDOWN_MAX_HEIGHT
  end

  local fits = below - DROPDOWN_GAP - 2 * MENU_EDGE - SCREEN_MARGIN
  return math.max(math.min(DROPDOWN_MAX_HEIGHT, fits), DROPDOWN_MIN_ROWS * DROPDOWN_ROW_HEIGHT)
end

--- Get a list row, made the first time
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
  row.text:SetPoint("RIGHT", row, "RIGHT", -ROW_TEXT_RIGHT, 0) -- stops before the checkmark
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

--- Get the list's width: the box's, or wider for its longest choice. room is the scrollbar's
local function ListWidth(dropdown, count, room)
  local widest = 0
  for index = 1, count do
    local text = dropdown.menu.rows[index].text
    widest = math.max(widest, tonumber(text.GetUnboundedStringWidth and text:GetUnboundedStringWidth()) or 0)
  end

  local needed = math.ceil(widest) + ROW_TEXT_LEFT + ROW_TEXT_RIGHT + 2 * MENU_EDGE + room
  return math.max(dropdown.boxWidth, math.min(needed, DROPDOWN_MAX_LIST_WIDTH))
end

--- Fill the list and size it. keepScroll keeps its place on a redraw, like after a tick in a long list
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
      Theme.Text(row.text, "header") -- gold, since it can't be picked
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

local DropdownMethods = {}

--- Redraw the shown choice, and the list while it's open
function DropdownMethods:Refresh()
  local opts = self.opts
  local entries, current = DropdownEntries(opts), Current(self)
  local shown, picked = opts.placeholder or "", false

  if opts.multi then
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

  -- A color code, so the box's own repaint on hover keeps it gray
  if opts.dimPlaceholder and not picked and shown ~= "" then
    shown = Theme.Code("textDim") .. shown .. "|r"
  end

  self:SetText(shown)
  self:SetEnabled(#entries > 0)
  if self.menu:IsShown() then
    Populate(self, true)
  end
end

--- Pick an entry by its key
---@param key any an entry's key
function DropdownMethods:Pick(key)
  local opts = self.opts
  if opts.multi then
    Core.SafeCall(opts.module, opts.context or "picking from a list", opts.set, key, not IsTicked(self, key))
    self:Refresh() -- the open list too
    return
  end

  self.menu:Hide()
  Core.SafeCall(opts.module, opts.context or "picking from a list", opts.set, key)
  self:Refresh()
end

--- Get a dropdown's dev tooltip lines
local function DropdownFields(dropdown)
  local opts = dropdown.opts
  local entries, ticked = DropdownEntries(opts), 0
  -- With no summary, the ticked entries are counted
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

--- Make the list that opens under the box
local function CreateMenu(dropdown, width)
  local menu = CreateFrame("Frame", nil, UIParent, UI.BACKDROP_TEMPLATE)
  dropdown.menu = menu
  menu:SetFrameStrata("FULLSCREEN_DIALOG")
  menu:SetPoint("TOPLEFT", dropdown, "BOTTOMLEFT", 0, -DROPDOWN_GAP)
  menu:SetWidth(width)
  menu:SetClampedToScreen(true) -- a wide list stays on the screen

  menu:EnableMouse(true)
  menu:Hide()
  UI.MenuBox(menu)
  menu.listWidth = width - 2 * MENU_EDGE

  menu.scroll, menu.content = UI.ScrollList(menu, menu.listWidth)
  menu.rows = {}
  return menu
end

--[[
  Make a TSM-style dropdown: a box with the choice, and a list under it that scrolls when it's long
  opts.items: { { key, label }, ... }, or a function for it. A plain name works too, and { heading } is a label
  opts.get(): the picked key. Without it the box is a menu: it keeps the placeholder, and set does the action
  opts.set(key): runs on a pick, as set(key, on) with multi
  opts.multi: true to tick several while the list stays open
  opts.isOn(key), opts.summary(): with multi, whether one is ticked, and the box's words
  opts.placeholder: the box's words while nothing is picked, gray with opts.dimPlaceholder
  opts.textRole: the text role of the box's words, like "text" to match a text box beside it
  opts.width, opts.module, opts.context: its width, and the words for error messages
  Call box:Refresh() when the choice or the items change some other way
]]
---@param parent Frame
---@param opts table
---@return Button
function UI.Dropdown(parent, opts)
  local width = opts.width or DROPDOWN_WIDTH
  local dropdown = UI.Button(parent, width)
  dropdown.opts, dropdown.boxWidth = opts, width

  dropdown.label:ClearAllPoints()
  dropdown.label:SetPoint("LEFT", dropdown, "LEFT", 8, 0)
  dropdown.label:SetPoint("RIGHT", dropdown, "RIGHT", -24, 0) -- stops before the caret
  dropdown.label:SetJustifyH("LEFT")
  dropdown.label:SetWordWrap(false) -- a cut choice shows in full on a pause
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
  -- A tip the page sets later keeps this reveal for when it has nothing to say
  UI.AddTip(
    dropdown,
    { kind = "reveal", reveals = dropdown.label, module = opts.module, context = "showing a list's full choice" }
  )
  dropdown:Refresh()
  UI.AddDevInfo(dropdown, "dropdown", opts.module, DropdownFields)
  return dropdown
end
