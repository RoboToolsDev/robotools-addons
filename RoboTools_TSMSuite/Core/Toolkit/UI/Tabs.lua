-- Tabs, and the list in sections

local _, ns = ...
local Core = ns.Core
local Theme = Core.Theme
local UI = Core.UI
local SIZE = Theme.SIZE

--- Settings

local TAB_GAP = 2 -- between two tabs
local TAB_TEXT_INSET = 4 -- a tab's name, from each edge
-- A side list's tabs are taller, with more air between them
local LIST_TAB_HEIGHT, LIST_TAB_GAP = math.floor(SIZE.button * 1.15 + 0.5), 8
local LIST_TEXT_INSET = 12 -- from the tab's left edge
local LIST_HEADING_HEIGHT, LIST_HEADING_GAP = 18, 6 -- a group's heading, and the air above it
local OPEN_TAB_ALPHA, CLOSED_TAB_ALPHA = 0.9, 0.35 -- how solid a tab's box is
local SECTION_HEADER_HEIGHT = 16 -- a section's title
local SECTION_GAP = 4 -- under a section's last row
local EMPTY_LIST_HEIGHT = 20 -- the line when every section is empty
local FOOTER_HEIGHT = 24 -- two lines, if it wraps

--- Tabs

--- Check if a tab is locked
local function IsLocked(bar, button)
  return bar.lockReasons ~= nil and button.key ~= nil and bar.lockReasons[button.key] ~= nil
end

--- Get a tab's tip: why it's locked, else its own
local function GetTabTip(button)
  local bar = button:GetParent()
  if bar and IsLocked(bar, button) then
    return bar.lockReasons[button.key]
  end

  local tip = button.tab and button.tab.tip
  if type(tip) == "function" then
    return tip()
  end

  return tip
end

--- Check if a tab's tip is the player's own data, which stays when help tooltips are off
local function IsTabTipData(button)
  local bar = button:GetParent()
  if bar and IsLocked(bar, button) then
    return false
  end
  return button.tab and button.tab.tipIsData or false
end

--- Set what a click does, and the text's color as the mouse comes and goes
local function AddTabScripts(bar, button)
  local module = bar.module
  button:SetScript("OnClick", function(self)
    if IsLocked(bar, self) then
      return
    end
    Core.RunSafely(module, "switching to the " .. tostring(self.tab.label) .. " tab", bar.onSelect, self.key)
  end)

  button:SetScript("OnEnter", function(self)
    if not self.isSelected and not IsLocked(bar, self) then
      self.text:SetTextColor(Theme.GetColor("text"))
    end
  end)

  button:SetScript("OnLeave", function() bar:Select(bar.selected) end)
end

--- Add a tab's tip and its dev tooltip lines
local function AddTabTips(bar, button)
  local module = bar.module
  UI.AddTip(
    button,
    { text = GetTabTip, data = IsTabTipData, reveals = button.text, module = module, context = "showing a tab's tip" }
  )
  UI.AddDevInfo(button, "tab", module, function()
    return { { "Key", tostring(button.key) }, { "Selected", tostring(button.isSelected and true or false) } }
  end, button.tab.label)
end

--- Make a tab's button
local function CreateTab(bar, index, tab)
  local isVertical = bar.isVertical
  local button = CreateFrame("Button", nil, bar, UI.BACKDROP_TEMPLATE)
  button.tab = tab
  button.key = tab.key
  button:SetHeight(isVertical and LIST_TAB_HEIGHT or SIZE.button)
  button.text =
    Theme.StyleText(button:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall"), isVertical and "title" or "header")

  if isVertical then
    button.text:SetPoint("LEFT", button, "LEFT", LIST_TEXT_INSET, 0)
    button.text:SetJustifyH("LEFT")
  else
    button.text:SetPoint("CENTER", 0, 0)
  end

  button.text:SetText(tab.label)
  if isVertical and tab.heading then
    button.heading = Theme.StyleText(bar:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall"), "dim")
    button.heading:SetJustifyH("LEFT")
    button.heading:SetText(tab.heading)
  end

  AddTabScripts(bar, button)
  AddTabTips(bar, button)
  bar.buttons[index] = button
end

--- Place a side list's tabs one under the other, and fit the bar's height
local function PlaceTabsInColumn(bar, shownButtons)
  local y = 0 -- how far down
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

  local wantedHeight = math.max(LIST_TAB_HEIGHT, y - LIST_TAB_GAP)
  if bar:GetHeight() ~= wantedHeight then
    bar:SetHeight(wantedHeight)
  end
end

--- Place a row of tabs, sharing the bar's width evenly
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
    -- A long name is cut inside its own tab
    button.text:SetWidth(math.max(tabWidth - 2 * TAB_TEXT_INSET, 1))
    button.text:SetWordWrap(false)
  end
end

--- Show the tabs named in bar.shownTabs, or all for nil, and place them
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

  if bar.isVertical then
    PlaceTabsInColumn(bar, shownButtons)
  else
    PlaceTabsInRow(bar, shownButtons)
  end
end

local TabBarMethods = {}

--- Change the tabs, and show them all. Reused buttons keep their old heading. Call bar:Select after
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

  local shownKeys = {}
  for _, tab in ipairs(newTabs) do shownKeys[tab.key] = true end
  self.shownTabs = shownKeys
  PlaceTabs(self)
end

--- Show only these tabs, or all for nil
---@param shownKeys table<string, boolean>|nil
function TabBarMethods:SetShownTabs(shownKeys)
  self.shownTabs = shownKeys
  PlaceTabs(self)
end

--- Show which tab is open, without running onSelect
---@param key string|nil
function TabBarMethods:Select(key)
  PlaceTabs(self) -- in case the bar had its width before OnSizeChanged was set
  self.selected = key

  for _, button in ipairs(self.buttons) do
    local isOpen = button.key == key
    button.isSelected = isOpen

    -- The open one is brighter and gold, and the others dim
    UI.AddBox(
      button,
      isOpen and OPEN_TAB_ALPHA or CLOSED_TAB_ALPHA,
      isOpen and "boxHigh" or "box",
      isOpen and "accent" or "border"
    )
    button.text:SetTextColor(Theme.GetColor(isOpen and "accent" or "textDim"))
    button:SetAlpha(IsLocked(self, button) and Theme.DISABLED_ALPHA or 1)
  end
end

--- Lock tabs, by key with a tip that says why, or none for nil. Call bar:Select after
---@param lockReasons table<any, string>|nil
function TabBarMethods:SetLockedTabs(lockReasons)
  self.lockReasons = lockReasons
end

--[[
  Make a row of tabs. The caller places its left and right edges, or gives it a width when it's a side list
  tabs: { key, label, tip } each, and maybe:
    tipIsData: true when the tip is the player's own data, so it stays when help tooltips are off
    heading: a label over the tab in a side list, to start a group
  onSelect(key): runs on a click
  isVertical: true for a side list, one tab under the other
]]
---@param parent Frame
---@param tabs { key: string, label: string, tip: string|(fun(): string)|nil, heading: string|nil }[]
---@param onSelect fun(key: string)
---@param module RoboTools.Module|nil
---@param isVertical boolean|nil
---@return Frame bar
function UI.CreateTabBar(parent, tabs, onSelect, module, isVertical)
  local bar = CreateFrame("Frame", nil, parent)
  bar:SetHeight(SIZE.button)
  bar.buttons, bar.module, bar.onSelect, bar.isVertical = {}, module, onSelect, isVertical
  UI.AddMethods(bar, TabBarMethods)
  for index, tab in ipairs(tabs) do CreateTab(bar, index, tab) end
  bar:SetScript("OnSizeChanged", PlaceTabs) -- PlaceTabs gets the bar as its first argument
  Theme.OnRefresh(function()
    if bar.selected then
      bar:Select(bar.selected)
    end
  end)

  return bar
end

--- Sectioned list

--- Get a section's title line, made the first time
local function GetHeader(list, index)
  local header = list.headers[index]
  if not header then
    header = Theme.StyleText(list.child:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall"), "header")
    header:SetJustifyH("LEFT")
    list.headers[index] = header
  end

  return header
end

--- Show a section's rows from y down, one per item, and get how far down they end
local function ShowSectionRows(list, section, usedRows, y)
  local rowType = section.rowType
  local pool = list.pools[rowType] or {}
  list.pools[rowType] = pool

  for _, item in ipairs(section.items) do
    local poolIndex = (usedRows[rowType] or 0) + 1
    usedRows[rowType] = poolIndex
    local row = pool[poolIndex]
    if not row then
      row = list.createRow(rowType, list.child)
      pool[poolIndex] = row
    end

    row.data, row.section = item, section
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", list.child, "TOPLEFT", 0, -y)
    section.fill(row, item)
    row:Show()
    list.shown[#list.shown + 1] = row
    y = y + section.rowHeight
  end

  return y
end

--- Hide the titles and rows the last Set used and this one didn't
local function HideSpareRows(list, sectionCount, usedRows)
  for index = sectionCount + 1, #list.headers do list.headers[index]:Hide() end
  for rowType, pool in pairs(list.pools) do
    for index = (usedRows[rowType] or 0) + 1, #pool do pool[index]:Hide() end
  end
end

local SectionListMethods = {}

--- Show these sections, and get how many items they hold. An empty list says emptyText
---@param sections table[] { title, items, rowType, rowHeight, fill(row, item) } each
---@param emptyText string|nil
---@return number total
function SectionListMethods:Set(sections, emptyText)
  local usedRows = {} -- rowType -> how many of its rows are in use
  local y, total = 0, 0 -- how far down, and the items so far
  self.shown = {}

  for sectionIndex, section in ipairs(sections) do
    local header = GetHeader(self, sectionIndex)
    local items = section.items or {}
    if #items > 0 then
      header:ClearAllPoints()
      header:SetPoint("TOPLEFT", self.child, "TOPLEFT", 2, -(y + 2))
      header:SetText(section.title)
      header:Show()
      y = ShowSectionRows(self, section, usedRows, y + SECTION_HEADER_HEIGHT) + SECTION_GAP
      total = total + #items
    else
      header:Hide()
    end
  end

  HideSpareRows(self, #sections, usedRows)
  if total == 0 then
    self.empty:SetText(emptyText or "")
    y = EMPTY_LIST_HEIGHT
  else
    self.empty:SetText("")
  end

  if self.footer then
    self.footer:ClearAllPoints()
    self.footer:SetPoint("TOPLEFT", self.child, "TOPLEFT", 2, -(y + 2))
    y = y + FOOTER_HEIGHT
  end

  UI.SetListHeight(self.scroll, self.child, y)
  self.count = total
  return total
end

--[[
  Make a scroll list in sections, for the caller to place by list.scroll. An empty section's title hides
  createRow(rowType, child): makes a row. Rows are reused per type
  list:Set(sections, emptyText): sections are { title, items, rowType, rowHeight, fill(row, item) } each
  list.footer: a text on list.child that sits under the last row, or nil
]]
---@param parent Frame
---@param width number
---@param createRow fun(rowType: string, child: Frame): Frame
---@return table list
function UI.CreateSectionList(parent, width, createRow)
  local scroll, child = UI.CreateScrollList(parent, width)
  local list = { scroll = scroll, child = child, createRow = createRow, pools = {}, headers = {}, shown = {} }
  UI.AddMethods(list, SectionListMethods)
  list.empty = Theme.StyleText(child:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  list.empty:SetPoint("TOPLEFT", child, "TOPLEFT", 2, -4)
  list.empty:SetWidth(width - 4)
  list.empty:SetJustifyH("LEFT")
  return list
end
