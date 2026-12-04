-- RoboToolsCore, front end: the Suite's own settings window.
--
-- Every options page (Core/Options.lua) draws into its own frame; this window just hosts them: one button per
-- page in a list down the left, the page itself filling the rest. The game's Options > AddOns shows one small
-- page of ours instead, with a button that opens this window (Options.RegisterLink).
--
-- Settings keep saving right away; closing the window doesn't undo or apply anything. The window's size is
-- kept like the other core windows' (UI.SavedSizes); which page was open is not. Dragging its corner grows or
-- shrinks it around its center (it stays centered), never narrower than the side list plus a page's width,
-- and never shorter than its default height.

local _, ns = ...
local Core = ns.Core
local UI, Theme, Options = Core.UI, Core.Theme, Core.Options
local SIZE = Theme.SIZE

local WINDOW_NAME = "RoboToolsOptions"
local EDGE = SIZE.pad -- the window's edge to what's in it
local TITLE_HEIGHT = 30 -- the title row, where the close button sits
local BODY_GAP = 8 -- between the page list and the page
local PAGE_LIST_WIDTH = 172 -- the side list of page buttons
-- the page's own width (Options.PAGE_WIDTH) plus its scrollbar's room, beside the list: the window never goes narrower
local WINDOW_MIN_WIDTH = EDGE + PAGE_LIST_WIDTH + BODY_GAP + Options.PAGE_WIDTH + SIZE.gutter + EDGE
local WINDOW_WIDTH, WINDOW_HEIGHT = WINDOW_MIN_WIDTH, 660 -- (it opens at its narrowest; wider is the player's call)
local WINDOW_MIN_HEIGHT = WINDOW_HEIGHT
local TITLE_SUFFIX = " - Settings Panel"
local LINK_TEXT_WIDTH = 600 -- the text on the game's settings page, and its button's width
local LINK_BUTTON_WIDTH = 220

local win -- the window, made the first time it opens (every page is registered by then)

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
end

-- One button for every registered page, in the order they were registered (the Suite, Profiles, the modules a-z),
-- in a list down the window's left
local function BuildTabs()
  if win.tabBar then win.tabBar:Hide() end
  local tabs = {}
  for index, page in ipairs(Options.windowPages) do
    tabs[index] = { key = index, label = page.opts.shortTitle or page.outer.name }
  end
  win.tabBar = UI.TabBar(win, tabs, function(index)
    local page = Options.windowPages[index]
    if page then ShowPage(page) end
  end, nil, true)
  -- (centered up and down in the area under the title, so it stays in the middle whatever height the window is)
  win.tabBar:SetPoint("LEFT", win, "LEFT", EDGE, -(TITLE_HEIGHT - EDGE) / 2)
  win.tabBar:SetWidth(PAGE_LIST_WIDTH)
  win.tabCount = #Options.windowPages
end

-- Sizes the window around its center, so it stays centered whatever its size (and wherever it was dragged to)
local function SizeWindow(width, height)
  UI.PinCenter(win)
  win:SetSize(width, height)
end

-- ============================================================================
-- The window
-- ============================================================================

local function CreateWindow()
  win = CreateFrame("Frame", WINDOW_NAME, UIParent, UI.BACKDROP_TEMPLATE)
  UI.settingsWindow = win -- (popups raised from a page center on it: UI.PopupOwner)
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

  win.content = CreateFrame("Frame", nil, win)
  win.content:SetPoint("TOPLEFT", win, "TOPLEFT", EDGE + PAGE_LIST_WIDTH + BODY_GAP, -TITLE_HEIGHT)
  win.content:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", -EDGE, EDGE)

  -- (a page that was showing when the window closed shows again as a fresh open, so it reads its saved values)
  win:SetScript("OnHide", function(self)
    if self.page then self.page.outer:Hide() end
  end)
  win.grip = UI.SavedSizeGrip(win, WINDOW_NAME, { context = "resizing the settings window",
    minWidth = WINDOW_MIN_WIDTH, minHeight = WINDOW_MIN_HEIGHT, fromCenter = true, apply = SizeWindow,
    defaultWidth = WINDOW_WIDTH, defaultHeight = WINDOW_HEIGHT })
end

local function OpenWindowNow(page)
  if not win then CreateWindow() end
  if win.tabCount ~= #Options.windowPages then BuildTabs() end
  local first = Options.windowPages[1]
  win.title:SetText(first and (first.outer.name .. TITLE_SUFFIX) or "")
  SizeWindow(win.grip:SavedSize())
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
  -- (the game's own red button: this page sits in the game's settings window, where our look would stand out.
  -- The only stock Blizzard widget in the Suite; test_layout allows it in this file alone)
  local button = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
  button:SetSize(LINK_BUTTON_WIDTH, SIZE.button)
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
