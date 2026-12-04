-- RoboToolsCore, front end: the Suite's own settings window.
--
-- Every options page (Core/Options.lua) draws into its own frame; this window just hosts them: one tab per
-- page across the top, the open page's sections listed on the left (a click scrolls the page to that section),
-- the page itself filling the rest. The game's Options > AddOns shows one small page of ours instead, with a
-- button that opens this window (Options.RegisterLink).
--
-- Settings keep saving right away; closing the window doesn't undo or apply anything. The window's size is
-- kept like the other core windows' (UI.SavedSizes); which tab was open is not.

local _, ns = ...
local Core = ns.Core
local UI, Theme, Options = Core.UI, Core.Theme, Core.Options
local SIZE = Theme.SIZE

local WINDOW_NAME = "RoboToolsOptions"
local WINDOW_WIDTH, WINDOW_HEIGHT = 930, 660
local WINDOW_MIN_WIDTH, WINDOW_MIN_HEIGHT = 780, 420
local EDGE = SIZE.pad -- the window's edge to what's in it
local TITLE_HEIGHT = 30 -- the title row, where the close button sits
local BODY_GAP = 8 -- between the tabs, the section list and the page
local SECTION_LIST_WIDTH = 170
local SECTION_ROW_HEIGHT = SIZE.row
local SECTION_INDENT = 10 -- a section inside a group steps in by this
local SCROLL_MARGIN = 12 -- a section's header stops this far below the page's top when jumped to
local LINK_TEXT_WIDTH = 600 -- the text on the game's settings page, and its button's width
local LINK_BUTTON_WIDTH = 220

local win -- the window, made the first time it opens (every page is registered by then)

-- ============================================================================
-- The section list (left)
-- ============================================================================

-- A section header's text without its color codes
---@param header FontString
---@return string
local function PlainText(header)
  local text = header:GetText() or ""
  return (text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end

-- The headers worth listing, top to bottom: a group's own header just before its first section, its sections
-- one step in. { { header, depth }, ... }
---@param page RoboTools.Page
---@return table[] entries
local function SectionEntries(page)
  local entries, lastGroup = {}, nil
  for _, section in ipairs(page.sections or {}) do
    local group = section.group
    if group and group ~= lastGroup then entries[#entries + 1] = { header = group.header, depth = 0 } end
    lastGroup = group
    entries[#entries + 1] = { header = section.header, depth = group and 1 or 0 }
  end
  return entries
end

-- Scrolls the page so the header is at its top (as far as the page scrolls)
---@param page RoboTools.Page
---@param header FontString
local function ScrollToHeader(page, header)
  local panelTop, headerTop = page.panel:GetTop(), header:GetTop()
  if type(panelTop) ~= "number" or type(headerTop) ~= "number" then return end
  local offset = math.max(0, panelTop - headerTop - SCROLL_MARGIN)
  local range = page.scroll:GetVerticalScrollRange()
  if type(range) == "number" then offset = math.min(offset, range) end
  page.scroll:SetVerticalScroll(offset)
end

-- One row of the section list (pooled)
---@param index number
---@return Button row
local function SectionRow(index)
  local row = win.sectionRows[index]
  if row then return row end
  row = CreateFrame("Button", nil, win.sections)
  row:SetHeight(SECTION_ROW_HEIGHT)
  row.text = Theme.Text(row:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall"), "text")
  row.text:SetJustifyH("LEFT")
  row:SetScript("OnEnter", function(self) self.text:SetTextColor(Theme.Color("accent")) end)
  row:SetScript("OnLeave", function(self) self.text:SetTextColor(Theme.Color("text")) end)
  row:SetScript("OnClick", Core.Guard(nil, "jumping to a section of the settings", function(self)
    if win.page and self.header then ScrollToHeader(win.page, self.header) end
  end))
  win.sectionRows[index] = row
  return row
end

-- Lists the open page's sections (the ones that show)
---@param page RoboTools.Page
local function RefreshSectionList(page)
  local shownCount = 0
  for _, entry in ipairs(SectionEntries(page)) do
    if entry.header:IsShown() ~= false then
      shownCount = shownCount + 1
      local row = SectionRow(shownCount)
      row.header = entry.header
      row.text:ClearAllPoints()
      row.text:SetPoint("LEFT", row, "LEFT", entry.depth * SECTION_INDENT, 0)
      row.text:SetPoint("RIGHT", row, "RIGHT", 0, 0)
      row.text:SetText(PlainText(entry.header))
      row:ClearAllPoints()
      row:SetPoint("TOPLEFT", win.sections, "TOPLEFT", 0, -(shownCount - 1) * SECTION_ROW_HEIGHT)
      row:SetPoint("TOPRIGHT", win.sections, "TOPRIGHT", 0, -(shownCount - 1) * SECTION_ROW_HEIGHT)
      row:Show()
    end
  end
  for index = shownCount + 1, #win.sectionRows do win.sectionRows[index]:Hide() end
end

-- ============================================================================
-- Tabs and pages
-- ============================================================================

-- Where a page is in the tab order
---@param page RoboTools.Page
---@return number|nil index
local function TabIndex(page)
  for index, other in ipairs(Options.windowPages) do
    if other == page then return index end
  end
end

-- Shows a page in the window (the one before it steps aside)
---@param page RoboTools.Page
local function ShowPage(page)
  if win.page and win.page ~= page then win.page.outer:Hide() end
  win.page = page
  local outer = page.outer
  outer:SetParent(win.content)
  outer:ClearAllPoints()
  outer:SetAllPoints(win.content)
  outer:Show()
  win.tabBar:Select(TabIndex(page))
  RefreshSectionList(page)
end

-- One tab for every registered page, in the order they were registered (the Suite, Profiles, the modules a-z)
local function BuildTabs()
  if win.tabBar then win.tabBar:Hide() end
  local tabs = {}
  for index, page in ipairs(Options.windowPages) do
    tabs[index] = { key = index, label = page.opts.shortTitle or page.outer.name }
  end
  win.tabBar = UI.TabBar(win, tabs, function(index)
    local page = Options.windowPages[index]
    if page then ShowPage(page) end
  end)
  win.tabBar:SetPoint("TOPLEFT", win, "TOPLEFT", EDGE, -TITLE_HEIGHT)
  win.tabBar:SetPoint("TOPRIGHT", win, "TOPRIGHT", -EDGE, -TITLE_HEIGHT)
  win.tabCount = #Options.windowPages
end

-- ============================================================================
-- The window
-- ============================================================================

local function CreateWindow()
  win = CreateFrame("Frame", WINDOW_NAME, UIParent, UI.BACKDROP_TEMPLATE)
  UI.settingsWindow = win -- (popups raised from a page center on it: UI.PopupOwner)
  win.sectionRows = {}
  win:SetSize(WINDOW_WIDTH, WINDOW_HEIGHT)
  win:SetPoint("CENTER")
  win:SetFrameStrata("HIGH") -- (under the game's popups and the color picker, which sit on DIALOG)
  win:SetClampedToScreen(true)
  win:EnableMouse(true)
  win:SetMovable(true)
  win:RegisterForDrag("LeftButton")
  win:SetScript("OnDragStart", win.StartMoving)
  win:SetScript("OnDragStop", win.StopMovingOrSizing)
  win:Hide()
  UI.WindowBox(win)
  UI.CloseOnEscape(WINDOW_NAME)

  win.close = UI.CloseButton(win, function() win:Hide() end, nil, "closing the settings window")
  win.close:SetPoint("TOPRIGHT", win, "TOPRIGHT", -EDGE, -EDGE)
  win.title = Theme.Text(win:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "title")
  win.title:SetPoint("TOPLEFT", win, "TOPLEFT", EDGE, -EDGE)

  local bodyTop = TITLE_HEIGHT + SIZE.button + BODY_GAP
  win.sections = CreateFrame("Frame", nil, win)
  win.sections:SetPoint("TOPLEFT", win, "TOPLEFT", EDGE, -bodyTop)
  win.sections:SetPoint("BOTTOMLEFT", win, "BOTTOMLEFT", EDGE, EDGE)
  win.sections:SetWidth(SECTION_LIST_WIDTH)
  win.content = CreateFrame("Frame", nil, win)
  win.content:SetPoint("TOPLEFT", win, "TOPLEFT", EDGE + SECTION_LIST_WIDTH + BODY_GAP, -bodyTop)
  win.content:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", -EDGE, EDGE)

  -- (a page that was showing when the window closed shows again as a fresh open, so it reads its saved values)
  win:SetScript("OnHide", function(self)
    if self.page then self.page.outer:Hide() end
  end)
  win.grip = UI.SavedSizeGrip(win, WINDOW_NAME, { context = "resizing the settings window",
    minWidth = WINDOW_MIN_WIDTH, minHeight = WINDOW_MIN_HEIGHT,
    defaultWidth = WINDOW_WIDTH, defaultHeight = WINDOW_HEIGHT })
end

local function OpenWindowNow(page)
  if not win then CreateWindow() end
  if win.tabCount ~= #Options.windowPages then BuildTabs() end
  local first = Options.windowPages[1]
  win.title:SetText(first and first.outer.name or "")
  win:SetSize(win.grip:SavedSize())
  win:Show()
  win:Raise()
  ShowPage(page or first)
end

-- Opens the settings window on a page (the Suite's first page when none is given). Not blocked in combat:
-- it's our own window.
---@param page RoboTools.Page|nil
function Options.OpenWindow(page)
  Core.SafeCall(page and page.M, "opening the settings window", OpenWindowNow, page)
end

-- ============================================================================
-- The game's Options > AddOns: one page of ours with a button that opens the window
-- ============================================================================

-- The page's button: opens the window, and puts the game's settings window away (not in combat: it's the
-- game's, and protected then)
local function OpenFromLink()
  Options.OpenWindow()
  if SettingsPanel and SettingsPanel.IsShown and SettingsPanel:IsShown() and HideUIPanel
      and not (InCombatLockdown and InCombatLockdown()) then
    pcall(HideUIPanel, SettingsPanel)
  end
end

-- Adds the page to the game's settings (once): `name` is the entry's name
---@param name string
function Options.RegisterLink(name)
  if Options.linkPage then return end
  local frame = CreateFrame("Frame")
  frame.name = name
  Options.linkPage = frame
  local text = Theme.Text(frame:CreateFontString(nil, "ARTWORK", "GameFontHighlight"), "text")
  text:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, -16)
  text:SetWidth(LINK_TEXT_WIDTH)
  text:SetJustifyH("LEFT")
  text:SetText("The settings have their own window.")
  local button = UI.Button(frame, LINK_BUTTON_WIDTH)
  button:SetText("Open RoboTools settings")
  button:SetPoint("TOPLEFT", text, "BOTTOMLEFT", 0, -12)
  button:SetScript("OnClick", Core.Guard(nil, "opening the RoboTools settings", OpenFromLink))
  frame.button = button
  if Settings and Settings.RegisterCanvasLayoutCategory then
    local category = Settings.RegisterCanvasLayoutCategory(frame, name)
    Settings.RegisterAddOnCategory(category)
    Options.linkCategory = category
  elseif InterfaceOptions_AddCategory then
    InterfaceOptions_AddCategory(frame)
  end
end
