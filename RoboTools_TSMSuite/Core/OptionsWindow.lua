-- RoboToolsCore, front end: the Suite's own settings window.
--
-- Every options page (Core/Options.lua) draws into its own frame; this window just hosts them: one button per
-- page in a list down the left, the page itself filling the rest. The game's Options > AddOns shows one small
-- page of ours instead, with a button that opens this window (Options.RegisterLink).
--
-- Settings keep saving right away; closing the window doesn't undo or apply anything. The window's size is
-- kept like the other core windows' (UI.SavedSizes); which page was open is not (the Suite reopens a page after
-- one of our own reloads). It opens centered whatever its saved size; dragging its corner keeps the top-left
-- corner where it is. It never gets narrower than the side list plus a page's width, or shorter than its default
-- height.

local _, ns = ...
local Core = ns.Core
local UI, Theme, Options = Core.UI, Core.Theme, Core.Options
local SIZE = Theme.SIZE

local WINDOW_NAME = "RoboToolsOptions"
local EDGE = SIZE.pad -- the window's edge to what's in it
local TITLE_HEIGHT = 38 -- the window's top edge to the bottom of the title strip (its box, with the close button)
local BODY_GAP = 8 -- between the boxes: title strip, page list, page area
local BODY_TOP = TITLE_HEIGHT + BODY_GAP
local PAGE_LIST_WIDTH = 172 -- the side list of page buttons
local LIST_PAD = 8 -- in from the page list's box to its buttons
local LIST_BOX_WIDTH = PAGE_LIST_WIDTH + 2 * LIST_PAD
local CONTENT_PAD = 6 -- in from the page area's box to the page, each side
-- the page's own width (Options.PAGE_WIDTH) plus its scrollbar's room, in its box, beside the list's box: the
-- window never goes narrower
local WINDOW_MIN_WIDTH = EDGE + LIST_BOX_WIDTH + BODY_GAP + CONTENT_PAD + Options.PAGE_WIDTH + SIZE.gutter
  + CONTENT_PAD + EDGE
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

-- The page area: beside the page list, or the whole width when a page shows alone (no list: a page not in it)
---@param alone boolean
local function PlaceContent(alone)
  win.pageList:SetShown(not alone)
  if win.tabBar then win.tabBar:SetShown(not alone) end
  win.content:ClearAllPoints()
  win.content:SetPoint("TOPLEFT", win, "TOPLEFT", alone and EDGE or (EDGE + LIST_BOX_WIDTH + BODY_GAP), -BODY_TOP)
  win.content:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", -EDGE, EDGE)
end

-- Shows a page in the window (the one before it steps aside). A page that isn't in the list (Options.SetSoloPage's)
-- shows alone, with the list hidden.
---@param page RoboTools.Page
local function ShowPage(page)
  if win.page and win.page ~= page then win.page.outer:Hide() end
  win.page = page
  local index = TabIndex(page)
  PlaceContent(index == nil)
  local outer = page.outer
  outer:SetParent(win.content)
  outer:ClearAllPoints()
  outer:SetAllPoints(win.content)
  outer:Show()
  if index then win.tabBar:Select(index) end
end

-- The page the window must show whatever it was opened on, or nil (Options.SetSoloPage)
local soloPage

-- One button for every registered page, in the order they were registered (the Suite, Profiles, the modules in
-- the Suite's order: Core.CompareModules), in a list down the window's left; each one's tip says what it opens
local function BuildTabs()
  if win.tabBar then win.tabBar:Hide() end
  local tabs = {}
  for index, page in ipairs(Options.windowPages) do
    local label = page.opts.shortTitle or page.outer.name
    tabs[index] = { key = index, label = label, heading = page.listHeading, tip = ("Open %s settings"):format(label) }
  end
  win.tabBar = UI.TabBar(win, tabs, function(index)
    local page = Options.windowPages[index]
    if page then ShowPage(page) end
  end, nil, true)
  -- (at the top of the list's box)
  win.tabBar:SetPoint("TOPLEFT", win.pageList, "TOPLEFT", LIST_PAD, -LIST_PAD)
  win.tabBar:SetWidth(PAGE_LIST_WIDTH)
  win.tabCount = #Options.windowPages
end

-- Sizes the window around its center when it opens, so it starts centered whatever its saved size. The corner grip
-- doesn't use it: a drag keeps the top-left corner fixed and the opposite corner follows the cursor, like RT Bags.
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
  UI.AddWindowMouse(win)
  win:SetMovable(true)
  win:RegisterForDrag("LeftButton")
  win:SetScript("OnDragStart", win.StartMoving)
  win:SetScript("OnDragStop", win.StopMovingOrSizing)
  win:Hide()
  UI.WindowBox(win)
  UI.CloseOnEscape(WINDOW_NAME)

  -- Three boxes with the theme's outline split the window into its parts: the title strip across the top, the
  -- page list down the left, the page area filling the rest. (Made before what goes in them, so they sit behind it.)
  win.titleStrip = CreateFrame("Frame", nil, win, UI.BACKDROP_TEMPLATE)
  win.titleStrip:SetPoint("TOPLEFT", win, "TOPLEFT", EDGE, -EDGE)
  win.titleStrip:SetPoint("TOPRIGHT", win, "TOPRIGHT", -EDGE, -EDGE)
  win.titleStrip:SetHeight(TITLE_HEIGHT - EDGE)
  UI.SectionBox(win.titleStrip)
  win.pageList = CreateFrame("Frame", nil, win, UI.BACKDROP_TEMPLATE)
  win.pageList:SetPoint("TOPLEFT", win, "TOPLEFT", EDGE, -BODY_TOP)
  win.pageList:SetPoint("BOTTOMLEFT", win, "BOTTOMLEFT", EDGE, EDGE)
  win.pageList:SetWidth(LIST_BOX_WIDTH)
  UI.SectionBox(win.pageList)
  win.content = CreateFrame("Frame", nil, win, UI.BACKDROP_TEMPLATE)
  win.content:SetPoint("TOPLEFT", win, "TOPLEFT", EDGE + LIST_BOX_WIDTH + BODY_GAP, -BODY_TOP)
  win.content:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", -EDGE, EDGE)
  UI.SectionBox(win.content)

  win.close = UI.CloseButton(win, function() win:Hide() end, nil, "closing the settings window")
  win.close:SetPoint("RIGHT", win.titleStrip, "RIGHT", -6, 0)
  win.title = Theme.Text(win.titleStrip:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "title")
  win.title:SetPoint("LEFT", win.titleStrip, "LEFT", 10, 0)

  -- (a page that was showing when the window closed shows again as a fresh open, so it reads its saved values; then
  -- whoever wanted to know it closed is told, Options.OnWindowClosed)
  win:SetScript("OnHide", function(self)
    if self.page then self.page.outer:Hide() end
    Options.TellWindowClosed()
  end)
  win.grip = UI.SavedSizeGrip(win, WINDOW_NAME, { context = "resizing the settings window",
    minWidth = WINDOW_MIN_WIDTH, minHeight = WINDOW_MIN_HEIGHT,
    defaultWidth = WINDOW_WIDTH, defaultHeight = WINDOW_HEIGHT })
end

local function OpenWindowNow(page)
  Theme.Refresh() -- picks up a theme switched in TSM since the last time
  if not win then CreateWindow() end
  if win.tabCount ~= #Options.windowPages then BuildTabs() end
  local first = Options.windowPages[1]
  win.title:SetText(first and (first.outer.name .. TITLE_SUFFIX) or "")
  -- (centered as it opens; already up, it stays where the player put it: Cancel moving on to the Suite page)
  if not win:IsShown() then SizeWindow(win.grip:SavedSize()) end
  win:Show()
  win:Raise()
  local solo = soloPage and soloPage()
  ShowPage(solo or page or first)
end

-- While fn() returns a page, the window shows only that page, alone, whatever it is opened on (every way in: a
-- command, the minimap, the game's AddOns button, a module's gear, a page reopened after a reload). fn() returns
-- nil the rest of the time. One asker (the Suite: the welcome page while a setup is open).
---@param fn fun(): RoboTools.Page|nil
function Options.SetSoloPage(fn)
  soloPage = fn
end

local openedListeners, closedListeners = {}, {}

-- Whoever needs to know the settings window was opened (the Suite: the first-login welcome is answered by then)
---@param fn fun()
function Options.OnWindowOpened(fn)
  openedListeners[#openedListeners + 1] = fn
end

-- Whoever needs to know the settings window closed, by Esc, its X or anything else that hid it (the Suite: a rerun
-- of the setup closed that way is cancelled)
---@param fn fun()
function Options.OnWindowClosed(fn)
  closedListeners[#closedListeners + 1] = fn
end

-- Tells them (the window's OnHide)
function Options.TellWindowClosed()
  for _, fn in ipairs(closedListeners) do Core.SafeCall(nil, "telling who wanted to know the window closed", fn) end
end

-- Opens the settings window on a page (the Suite's first page when none is given). Not blocked in combat:
-- it's our own window.
---@param page RoboTools.Page|nil
function Options.OpenWindow(page)
  Core.SafeCall(page and page.M, "opening the settings window", OpenWindowNow, page)
  for _, fn in ipairs(openedListeners) do Core.SafeCall(nil, "telling who wanted to know the window opened", fn) end
end

-- The name of the page the settings window shows (its name in the page list), or nil when the window is closed
---@return string|nil
function Options.ShownPageName()
  if not (win and win:IsShown() and win.page) then return nil end
  return win.page.outer.name
end

-- The page with that name in the page list, or nil
---@param name string
---@return RoboTools.Page|nil
function Options.PageNamed(name)
  for _, page in ipairs(Options.windowPages) do
    if page.outer.name == name then return page end
  end
end

-- Puts the settings window away (a page that sends the player to a game window, like Keybindings, calls this)
function Options.CloseWindow()
  if win then win:Hide() end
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
  text:SetPoint("BOTTOM", frame, "CENTER", 0, 6) -- (the text and the button sit in the middle of the page)
  text:SetWidth(LINK_TEXT_WIDTH)
  text:SetJustifyH("CENTER")
  text:SetText("The settings have their own window.")
  -- (the game's own red button: this page sits in the game's settings window, where our look would stand out.
  -- The only stock Blizzard widget in the Suite; test_layout allows it in this file alone)
  local button = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
  button:SetSize(LINK_BUTTON_WIDTH, SIZE.button)
  button:SetText("Open RoboTools settings")
  button:SetPoint("TOP", frame, "CENTER", 0, -6)
  button:SetScript("OnClick", Core.Guard(nil, "opening the RoboTools settings", OpenFromLink))
  frame.button = button
  if Settings and Settings.RegisterCanvasLayoutCategory then
    local category = Settings.RegisterCanvasLayoutCategory(frame, name)
    Settings.RegisterAddOnCategory(category)
  elseif InterfaceOptions_AddCategory then
    InterfaceOptions_AddCategory(frame)
  end
end
