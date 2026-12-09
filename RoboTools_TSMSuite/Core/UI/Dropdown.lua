-- RoboToolsCore, front end: the TSM-style dropdown and the lists that open under a control (UI widgets, part
-- of UI.lua; split from UI/Controls.lua, which loads first).

local _, ns = ...
local Core = ns.Core
local Theme = Core.Theme
local UI = Core.UI
local SIZE = Theme.SIZE

-- A list that opens under a control (a dropdown's, a pick arrow's) is a child of UIParent, never of the control:
-- a settings page scrolls, and a scroll area cuts off whatever hangs out of it (UAT 1zb r14 step 14: RT Mail's
-- "What they get" list lost Keep under the page's bottom edge). It's scaled to match the control so it looks the
-- same. Call it each time the list opens. Returns the room under the control down to the screen's bottom edge, in
-- the list's own units, or nil when the game can't tell yet.
---@param list Frame
---@param owner Frame the control it opens under
---@return number|nil room
function UI.FloatList(list, owner)
  local ownerScale = tonumber(owner.GetEffectiveScale and owner:GetEffectiveScale())
  local parentScale = tonumber(UIParent.GetEffectiveScale and UIParent:GetEffectiveScale())
  if ownerScale and parentScale and parentScale > 0 then list:SetScale(ownerScale / parentScale) end
  -- (the list's scale now equals the control's, so the control's bottom is in the list's units too)
  return tonumber(owner.GetBottom and owner:GetBottom())
end

-- A TSM-style dropdown: a box showing the choice with TSM's caret; click opens a list under it (TSM's checkmark
-- on the choice). A pick, a click anywhere else, or hiding the box closes it. A list taller than
-- DROPDOWN_MAX_HEIGHT, or than the room under the box, scrolls (a TSM group list can be very long).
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
local DROPDOWN_MIN_ROWS = 3 -- a list right at the screen's bottom still shows this many rows (and scrolls)
local DROPDOWN_GAP, SCREEN_MARGIN = 2, 8 -- between the box and its list; kept free above the screen's bottom edge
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

  local menu = CreateFrame("Frame", nil, UIParent, UI.BACKDROP_TEMPLATE) -- (UI.FloatList: never cut off)
  dropdown.menu = menu
  menu:SetFrameStrata("FULLSCREEN_DIALOG")
  menu:SetPoint("TOPLEFT", dropdown, "BOTTOMLEFT", 0, -DROPDOWN_GAP)
  menu:SetPoint("TOPRIGHT", dropdown, "BOTTOMRIGHT", 0, -DROPDOWN_GAP)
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

  -- The most the list shows before it scrolls: DROPDOWN_MAX_HEIGHT, less when the box sits low on the screen
  local function MaxHeight()
    local below = UI.FloatList(menu, dropdown)
    if not below then return DROPDOWN_MAX_HEIGHT end
    local fits = below - DROPDOWN_GAP - 2 * MENU_EDGE - SCREEN_MARGIN
    return math.max(math.min(DROPDOWN_MAX_HEIGHT, fits), DROPDOWN_MIN_ROWS * DROPDOWN_ROW_HEIGHT)
  end

  -- Fills the list from the items as they are now, and sizes it: its own height up to the most it shows
  local function Populate()
    local entries, current = DropdownEntries(opts), Current()
    local contentHeight, maxHeight = #entries * DROPDOWN_ROW_HEIGHT, MaxHeight()
    local overflows = contentHeight > maxHeight
    local room = overflows and MENU_SCROLL_ROOM or 0
    local viewHeight = math.min(contentHeight, maxHeight)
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
