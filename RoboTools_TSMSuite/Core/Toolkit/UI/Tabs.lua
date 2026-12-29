-- RoboToolsCore, front end: tabs and sectioned lists (UI widgets, part of UI.lua).

local _, ns = ...
local Core = ns.Core
local Theme = Core.Theme
local UI = Core.UI
local SIZE = Theme.SIZE

--- Tabs and sectioned lists

-- Row of tabs across the top of a window. tabs = { { key, label, tip (text or function), tipIsData (true: the tip
-- shows the player's own data, so it stays when help tooltips are off) }, ... };
-- onSelect(key) runs on a click. bar:Select(key) shows which one is open (bright box) without calling
-- onSelect. bar:SetShownTabs({ [key] = true, ... }) hides the others (nil = all shown). The shown tabs share
-- the bar's width evenly; anchor the bar's left and right edges. module = M, for error messages.
-- vertical = true: a column instead (a side list): every tab as wide as the bar, one under the other, and the
-- bar is as tall as they are; anchor the bar's top-left and give it a width. A tab with `heading` (text) gets
-- that label on its own line above it, to start a group of tabs.
-- bar.buttons = the tabs' buttons, bar.selected = the open tab's key, bar.shownTabs = the shown tabs' keys (nil =
-- all); bar.module, bar.onSelect and bar.vertical are what it was made with.
local TAB_GAP = 2 -- between two tabs
local TAB_TEXT_INSET = 4 -- a tab's name stays this far in from each edge
-- a side list's buttons are roomier: 15% taller (and in the next font size up), with air between them
local LIST_TAB_HEIGHT, LIST_TAB_GAP = math.floor(SIZE.button * 1.15 + 0.5), 8
local LIST_TEXT_INSET = 12 -- a side list's button text sits toward the left: this far in from the button's edge
local LIST_HEADING_HEIGHT, LIST_HEADING_GAP = 18, 6 -- a group's heading line, and the air above it
local OPEN_TAB_ALPHA, CLOSED_TAB_ALPHA = 0.9, 0.35 -- how solid the open tab's box is, and the others'

--- Whether a tab is locked (bar:SetLockedTabs): dimmed, and a click on it does nothing
local function IsLocked(bar, button)
  return bar.lockedTabs ~= nil and button.key ~= nil and bar.lockedTabs[button.key] ~= nil
end

--- A tab's tip, if it has one (text or a function giving it); a locked tab's says why (bar:SetLockedTabs)
local function TabTip(button)
  local bar = button:GetParent()
  if bar and IsLocked(bar, button) then
    return bar.lockedTabs[button.key]
  end

  local tip = button.tab and button.tab.tip
  if type(tip) == "function" then
    return tip()
  end

  return tip
end

--- Whether that tip stays when help tooltips are off: the player's own data (tab.tipIsData), never why a tab is locked
local function TabTipIsData(button)
  local bar = button:GetParent()
  if bar and IsLocked(bar, button) then
    return false
  end
  return button.tab and button.tab.tipIsData or false
end

--- One tab's button, kept as bar.buttons[index] (bar:SetTabs reuses the buttons it has and makes more as needed)
local function CreateTab(bar, index, tab)
  local module, vertical = bar.module, bar.vertical
  local button = CreateFrame("Button", nil, bar, UI.BACKDROP_TEMPLATE)
  button.tab = tab
  button.key = tab.key
  button:SetHeight(vertical and LIST_TAB_HEIGHT or SIZE.button)
  button.text =
    Theme.Text(button:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall"), vertical and "title" or "header")
  if vertical then
    button.text:SetPoint("LEFT", button, "LEFT", LIST_TEXT_INSET, 0)
    button.text:SetJustifyH("LEFT")
  else
    button.text:SetPoint("CENTER", 0, 0)
  end

  button.text:SetText(tab.label)
  if vertical and tab.heading then
    button.heading = Theme.Text(bar:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall"), "dim")
    button.heading:SetJustifyH("LEFT")
    button.heading:SetText(tab.heading)
  end

  button:SetScript("OnClick", function(self)
    if IsLocked(bar, self) then
      return
    end
    Core.SafeCall(module, "switching to the " .. tostring(self.tab.label) .. " tab", bar.onSelect, self.key)
  end)

  button:SetScript("OnEnter", function(self)
    if not self.selected and not IsLocked(bar, self) then
      self.text:SetTextColor(Theme.Color("text"))
    end
  end)

  button:SetScript("OnLeave", function() bar:Select(bar.selected) end)
  -- (its tip, when the tab has one; else a name cut to fit shows in full on a pause)
  UI.AddTip(
    button,
    { text = TabTip, data = TabTipIsData, reveals = button.text, module = module, context = "showing a tab's tip" }
  )
  UI.AddDevInfo(button, "tab", module, function()
    return { { "Key", tostring(button.key) }, { "Selected", tostring(button.selected and true or false) } }
  end, tab.label)

  bar.buttons[index] = button
end

-- A side list: every shown tab as wide as the bar, one under the other, a heading over the ones that have one; the
-- bar is as tall as they are
local function PlaceTabsInColumn(bar, shownButtons)
  local y = 0 -- how far down the next thing goes
  for index, button in ipairs(shownButtons) do
    if button.heading then
      if index > 1 then
        y = y + LIST_HEADING_GAP
      end

      button.heading:ClearAllPoints()
      button.heading:SetPoint("TOPLEFT", bar, "TOPLEFT", LIST_TEXT_INSET, -y)
      button.heading:Show()
      y = y + LIST_HEADING_HEIGHT
    end

    button:ClearAllPoints()
    button:SetPoint("TOPLEFT", bar, "TOPLEFT", 0, -y)
    button:SetPoint("TOPRIGHT", bar, "TOPRIGHT", 0, -y)
    y = y + LIST_TAB_HEIGHT + LIST_TAB_GAP
  end

  local wanted = math.max(LIST_TAB_HEIGHT, y - LIST_TAB_GAP)
  if bar:GetHeight() ~= wanted then
    bar:SetHeight(wanted)
  end
end

--- A row of tabs: the shown ones share the bar's width evenly, TAB_GAP apart
local function PlaceTabsInRow(bar, shownButtons)
  local barWidth, tabCount = bar:GetWidth(), #shownButtons
  if type(barWidth) ~= "number" or barWidth <= 0 or tabCount == 0 then
    return
  end

  local tabWidth = (barWidth - (tabCount - 1) * TAB_GAP) / tabCount
  for index, button in ipairs(shownButtons) do
    button:ClearAllPoints()
    button:SetPoint("TOPLEFT", bar, "TOPLEFT", (index - 1) * (tabWidth + TAB_GAP), 0)
    button:SetWidth(tabWidth)
    -- A long name ("Charactername: Auction") ends in ... inside its own tab instead of running over the next one
    -- (its tip, or else a pause on it, says the rest)
    button.text:SetWidth(math.max(tabWidth - 2 * TAB_TEXT_INSET, 1))
    button.text:SetWordWrap(false)
  end
end

--- Shows the tabs bar.shownTabs names (nil = all) and lays them out
local function PlaceTabs(bar)
  local shownButtons = {}
  for _, button in ipairs(bar.buttons) do
    local isShown = bar.shownTabs == nil or bar.shownTabs[button.key] == true
    button:SetShown(isShown)
    if button.heading and not isShown then
      button.heading:Hide()
    end

    if isShown then
      shownButtons[#shownButtons + 1] = button
    end
  end

  if bar.vertical then
    PlaceTabsInColumn(bar, shownButtons)
  else
    PlaceTabsInRow(bar, shownButtons)
  end
end

-- What a tab bar can do: UI.TabBar gives these to each one it makes (UI.AddMethods)
local TabBarMethods = {}

-- A new list of tabs (same shape as the one the bar was made with): the buttons are reused, new ones created, and
-- the ones left over hide. Call bar:Select afterwards.
---@param newTabs { key: string, label: string, tip: string|(fun(): string)|nil }[]
function TabBarMethods:SetTabs(newTabs)
  for index, tab in ipairs(newTabs) do
    local button = self.buttons[index]
    if button then
      button.tab, button.key = tab, tab.key
      button.text:SetText(tab.label)
    else
      CreateTab(self, index, tab)
    end
  end

  for index = #newTabs + 1, #self.buttons do
    self.buttons[index].key = nil
    self.buttons[index].tab = { label = "" }
  end

  local keys = {}
  for _, tab in ipairs(newTabs) do keys[tab.key] = true end
  self.shownTabs = keys
  PlaceTabs(self)
end

---@param shownKeys table<string, boolean>|nil
function TabBarMethods:SetShownTabs(shownKeys)
  self.shownTabs = shownKeys
  PlaceTabs(self)
end

-- Shows which tab is open, without calling onSelect
---@param key string|nil
function TabBarMethods:Select(key)
  PlaceTabs(self) -- in case the bar got its width before OnSizeChanged was hooked
  self.selected = key
  for _, button in ipairs(self.buttons) do
    local open = button.key == key
    button.selected = open
    -- open tab: brighter box with a gold border and gold text; the others dim
    UI.Box(
      button,
      open and OPEN_TAB_ALPHA or CLOSED_TAB_ALPHA,
      open and "boxHigh" or "box",
      open and "accent" or "border"
    )
    button.text:SetTextColor(Theme.Color(open and "accent" or "textDim"))
    button:SetAlpha(IsLocked(self, button) and Theme.DISABLED_ALPHA or 1)
  end
end

-- Locks tabs: each key in `keys` ({ [key] = the tip that says why }, nil = none) is dimmed and a click on it does
-- nothing (the tour: pages ahead of the step it's on, pages with no step). Call bar:Select after.
---@param keys table<any, string>|nil
function TabBarMethods:SetLockedTabs(keys)
  self.lockedTabs = keys
end

---@param parent Frame
---@param tabs { key: string, label: string, tip: string|(fun(): string)|nil, heading: string|nil }[]
---@param onSelect fun(key: string)
---@param module RoboTools.Module|nil
---@param vertical boolean|nil
---@return Frame bar
function UI.TabBar(parent, tabs, onSelect, module, vertical)
  local bar = CreateFrame("Frame", nil, parent)
  bar:SetHeight(SIZE.button)
  bar.buttons, bar.module, bar.onSelect, bar.vertical = {}, module, onSelect, vertical
  UI.AddMethods(bar, TabBarMethods)
  for index, tab in ipairs(tabs) do CreateTab(bar, index, tab) end
  bar:SetScript("OnSizeChanged", PlaceTabs) -- (the bar's own script: PlaceTabs gets the bar as its first argument)
  Theme.OnRefresh(function()
    if bar.selected then
      bar:Select(bar.selected)
    end
  end)

  return bar
end

-- A scroll list in sections, each with a small header that hides when the section is empty.
-- list:Set(sections, emptyText) where sections = { { title, items, rowType, rowHeight, fill(row, item) }, ... };
-- createRow(rowType, child) makes a row of that type (rows are pooled per type).
-- list.footer (optional FontString on list.child) sits under the last row, or under the empty text.
-- list.scroll / list.child are the frames (anchor list.scroll); list.shown = shown rows, top to bottom.
local SECTION_HEADER_HEIGHT = 16 -- a section's title line
local SECTION_GAP = 4 -- under a section's last row
local EMPTY_LIST_HEIGHT = 20 -- the "nothing here" line, when every section is empty
local FOOTER_HEIGHT = 24 -- room for list.footer (2 lines if it wraps)
---@param parent Frame
---@param width number
---@param createRow fun(rowType: string, child: Frame): Frame
---@return table list
function UI.SectionList(parent, width, createRow)
  local scroll, child = UI.ScrollList(parent, width)
  local list = { scroll = scroll, child = child, pools = {}, headers = {}, shown = {} }
  list.empty = Theme.Text(child:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  list.empty:SetPoint("TOPLEFT", child, "TOPLEFT", 2, -4)
  list.empty:SetWidth(width - 4)
  list.empty:SetJustifyH("LEFT")

  --- The index-th section's title line, made the first time it's needed
  local function Header(index)
    local header = list.headers[index]
    if not header then
      header = Theme.Text(child:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall"), "header")
      header:SetJustifyH("LEFT")
      list.headers[index] = header
    end

    return header
  end

  function list:Set(sections, emptyText)
    local usedRows = {} -- rowType -> how many of that type's pooled rows are in use
    local y, total = 0, 0 -- how far down the next thing goes; items shown so far
    self.shown = {}
    for sectionIndex, section in ipairs(sections) do
      local header = Header(sectionIndex)
      local items = section.items or {}
      if #items > 0 then
        header:ClearAllPoints()
        header:SetPoint("TOPLEFT", child, "TOPLEFT", 2, -(y + 2))
        header:SetText(section.title)
        header:Show()
        y = y + SECTION_HEADER_HEIGHT
        local pool = self.pools[section.rowType] or {}
        self.pools[section.rowType] = pool
        for _, item in ipairs(items) do
          local poolIndex = (usedRows[section.rowType] or 0) + 1
          usedRows[section.rowType] = poolIndex
          local row = pool[poolIndex]
          if not row then
            row = createRow(section.rowType, child)
            pool[poolIndex] = row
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
        y = y + SECTION_GAP
      else
        header:Hide()
      end
    end

    for index = #sections + 1, #self.headers do self.headers[index]:Hide() end
    for rowType, pool in pairs(self.pools) do
      for index = (usedRows[rowType] or 0) + 1, #pool do pool[index]:Hide() end
    end

    self.empty:SetText(total == 0 and (emptyText or "") or "")
    if total == 0 then
      y = EMPTY_LIST_HEIGHT
    end

    if self.footer then
      self.footer:ClearAllPoints()
      self.footer:SetPoint("TOPLEFT", child, "TOPLEFT", 2, -(y + 2))
      y = y + FOOTER_HEIGHT
    end

    UI.SetListHeight(scroll, child, y)
    self.count = total
    return total
  end

  return list
end
