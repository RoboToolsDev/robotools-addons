--[[
  The Suite's own settings window: a list of the pages down the left, and the open page beside it.
  The game's Options > AddOns only has a button of ours that opens it (Options.RegisterLink).
]]

local _, ns = ...
local Core = ns.Core
local UI, Theme, Options = Core.UI, Core.Theme, Core.Options
local SIZE = Theme.SIZE

local WINDOW_NAME = "RoboToolsOptions"
local EDGE = SIZE.edge -- the window's edge to what's in it
local BODY_GAP = SIZE.pad -- between the two boxes: page list, page area
local BODY_TOP = UI.WINDOW_BODY_TOP -- the boxes start right under the title strip
local PAGE_LIST_WIDTH = 172 -- the side list of page buttons
local LIST_PAD = SIZE.pad -- in from the page list's box to its buttons
local LIST_BOX_WIDTH = PAGE_LIST_WIDTH + 2 * LIST_PAD
local CONTENT_PAD = SIZE.pad -- in from the page area's box to the page, each side
-- The narrowest the window goes: the page list, and a page with its scrollbar
local WINDOW_MIN_WIDTH = EDGE
  + LIST_BOX_WIDTH
  + BODY_GAP
  + CONTENT_PAD
  + Options.PAGE_WIDTH
  + SIZE.gutter
  + CONTENT_PAD
  + EDGE
local WINDOW_WIDTH, WINDOW_HEIGHT = WINDOW_MIN_WIDTH, SIZE.windows.settings.height
local WINDOW_MIN_HEIGHT = WINDOW_HEIGHT
local TITLE_SUFFIX = " - Settings Panel"
-- The tour's guide bubble: its pad, the air under its words, and between its buttons
local BUBBLE_PAD, BUBBLE_GAP, BUBBLE_BUTTON_GAP = SIZE.pad, 10, 6
local BUBBLE_LEVEL = 30 -- frame levels above the page list's own buttons
local BUBBLE_PULSE_ROLE = "text" -- what the bubble's edge and Skip tour pulse to
local BACK_TEXT = "Back to the tour"
local AWAY_LINE = "The tour carries on at %s."
local AHEAD_TAB_TIP, OFF_TAB_TIP = "Comes later in the tour.", "Not part of the tour: open it after."
-- On our page in the game's settings: the text and the button
local LINK_TEXT_WIDTH = 600
local LINK_BUTTON_WIDTH = 220

local settingsWindow -- made the first time it opens, when every page is registered
local guideStarter -- may start a tour as the window opens (Options.SetGuideStarter)
local openedListeners = Core.Listeners.NewList(nil, "telling who wanted to know the window opened")
local closedListeners = Core.Listeners.NewList(nil, "telling who wanted to know the window closed")

--- Tabs and pages

--- Find a page's place in the list
---@param page RoboTools.Page
---@return number|nil index
local function FindTabIndex(page)
  for index, otherPage in ipairs(Options.windowPages) do
    if otherPage == page then
      return index
    end
  end
end

--- Place the page area beside the list, or across the whole window for a page that isn't in the list
---@param isAlone boolean
local function PlaceContent(isAlone)
  settingsWindow.pageList:SetShown(not isAlone)
  if settingsWindow.tabBar then
    settingsWindow.tabBar:SetShown(not isAlone)
  end

  settingsWindow.content:ClearAllPoints()
  settingsWindow.content:SetPoint(
    "TOPLEFT",
    settingsWindow,
    "TOPLEFT",
    isAlone and EDGE or (EDGE + LIST_BOX_WIDTH + BODY_GAP),
    -BODY_TOP
  )
  settingsWindow.content:SetPoint("BOTTOMRIGHT", settingsWindow, "BOTTOMRIGHT", -EDGE, EDGE)
end

--- Show a page in the window. One that isn't in the list shows alone
---@param page RoboTools.Page
local function ShowPage(page)
  if settingsWindow.page and settingsWindow.page ~= page then
    settingsWindow.page.outer:Hide()
  end

  settingsWindow.page = page
  local index = FindTabIndex(page)
  PlaceContent(index == nil)

  local outerFrame = page.outer
  outerFrame:SetParent(settingsWindow.content)
  outerFrame:ClearAllPoints()
  outerFrame:SetAllPoints(settingsWindow.content)
  outerFrame:Show()

  if index then
    settingsWindow.tabBar:Select(index)
  end

  Options.RefreshGuideWindow()
end

--- Make the page list: a button for every listed page
local function CreateTabs()
  if settingsWindow.tabBar then
    settingsWindow.tabBar:Hide()
  end

  local tabs = {}
  for index, page in ipairs(Options.windowPages) do
    local label = page.options.shortTitle or page.outer.name
    tabs[index] = { key = index, label = label, heading = page.listHeading, tip = UI.GetSettingsTip(label) }
  end

  settingsWindow.tabBar = UI.CreateTabBar(settingsWindow, tabs, function(index)
    local page = Options.windowPages[index]
    if page then
      ShowPage(page)
    end
  end, nil, true)

  settingsWindow.tabBar:SetPoint("TOPLEFT", settingsWindow.pageList, "TOPLEFT", LIST_PAD, -LIST_PAD)
  settingsWindow.tabBar:SetWidth(PAGE_LIST_WIDTH)
  settingsWindow.tabCount = #Options.windowPages
end

--- Size the window around its center as it opens. The grip doesn't: a drag keeps the top-left corner still
local function SizeWindow(width, height)
  UI.PinCenter(settingsWindow)
  settingsWindow:SetSize(width, height)
end

--- The window

--- Add the boxes for the page list and the page. Made before what goes in them, so they sit behind it
local function AddBoxes(window)
  window.pageList = CreateFrame("Frame", nil, window, UI.BACKDROP_TEMPLATE)
  window.pageList:SetPoint("TOPLEFT", window, "TOPLEFT", EDGE, -BODY_TOP)
  window.pageList:SetPoint("BOTTOMLEFT", window, "BOTTOMLEFT", EDGE, EDGE)
  window.pageList:SetWidth(LIST_BOX_WIDTH)
  UI.AddSectionBox(window.pageList)

  window.content = CreateFrame("Frame", nil, window, UI.BACKDROP_TEMPLATE)
  window.content:SetPoint("TOPLEFT", window, "TOPLEFT", EDGE + LIST_BOX_WIDTH + BODY_GAP, -BODY_TOP)
  window.content:SetPoint("BOTTOMRIGHT", window, "BOTTOMRIGHT", -EDGE, EDGE)
  UI.AddSectionBox(window.content)
end

--- Keep the new window where the pages and popups can reach it
local function KeepWindow(window)
  settingsWindow = window
  UI.settingsWindow = window -- popups raised from a page center on it
end

--- Hide the page along with the window, so its next open is a fresh one that reads its saved values
local function HidePageOnClose(window)
  window:SetScript("OnHide", function(self)
    if self.page then
      self.page.outer:Hide()
    end

    Options.TellWindowClosed()
  end)
end

--- Create the settings window, empty: the page list and the pages go in later
local function CreateSettingsWindow()
  UI.CreateWindow(WINDOW_NAME, {
    width = WINDOW_WIDTH,
    height = WINDOW_HEIGHT,
    strata = "HIGH", -- under the game's popups and the color picker, which sit on DIALOG
    onCreate = KeepWindow,
    behind = AddBoxes,
    chrome = { context = "closing the settings window" },
    build = HidePageOnClose,
    grip = {
      context = "resizing the settings window",
      minWidth = WINDOW_MIN_WIDTH,
      minHeight = WINDOW_MIN_HEIGHT,
      defaultWidth = WINDOW_WIDTH,
      defaultHeight = WINDOW_HEIGHT,
    },
  })
end

--- The tour's part of the window: locked pages, a glow on the step's page, and the guide bubble

--- Get the page to show when this one is asked for: itself if the tour is past it or on it, else the step's page
local function GetGuidedPage(page)
  local guide = Options.GetGuide()
  if not guide then
    return page
  end

  local state = page and Options.GetGuidePageState(page)
  if state == "done" or state == "current" then
    return page
  end

  return Core.RunSafely(nil, "finding the tour's page", guide.GetCurrentPage) or page
end

--- Go to the page the tour is on
local function OpenTourPage()
  local guide = Options.GetGuide()
  local page = guide and guide.GetCurrentPage()
  if page then
    page:Open()
  end
end

local function SkipTour()
  local guide = Options.GetGuide()
  if guide then
    guide.Skip()
  end
end

--- Add the bubble's two buttons, Back to the tour and Skip tour. They're placed at each refresh
local function CreateBubbleButtons(bubble)
  local backButton = Options.CreateSmallButton(bubble, BACK_TEXT, PAGE_LIST_WIDTH - 2 * BUBBLE_PAD)
  backButton:SetPoint("TOPLEFT", bubble.text, "BOTTOMLEFT", 0, -BUBBLE_GAP)

  local skipButton = Options.CreateSmallButton(bubble, "Skip tour", PAGE_LIST_WIDTH - 2 * BUBBLE_PAD)
  Options.AddTip(skipButton, nil, "Ends the tour. What you changed stays. /rts setup brings it back.", nil)

  backButton:SetScript("OnClick", Core.Guard(nil, "going back to the tour's page", OpenTourPage))
  skipButton:SetScript("OnClick", Core.Guard(nil, "skipping the tour", SkipTour))
  bubble.back, bubble.skip = backButton, skipButton
end

--- Add the line from the bubble's side to the lit section's edge
local function AddBubbleLink(bubble)
  local link = bubble:CreateTexture(nil, "OVERLAY")
  link:SetHeight(Options.GUIDE_LINE)
  link:SetPoint("TOPLEFT", bubble, "TOPRIGHT", 0, -BUBBLE_PAD)
  link:Hide()
  bubble.link = link
end

--- Get the guide bubble: a small box in the page list with the lit section's line and Skip tour
local function GetGuideBubble()
  if settingsWindow.guideBubble then
    return settingsWindow.guideBubble
  end

  local bubble = CreateFrame("Frame", nil, settingsWindow.pageList, UI.BACKDROP_TEMPLATE)
  bubble:SetFrameLevel(settingsWindow.pageList:GetFrameLevel() + BUBBLE_LEVEL)
  bubble:SetWidth(PAGE_LIST_WIDTH)
  UI.AddPopupBox(bubble)
  UI.AddWindowMouse(bubble)

  local text = Theme.StyleText(bubble:CreateFontString(nil, "ARTWORK"), "text")
  text:SetPoint("TOPLEFT", bubble, "TOPLEFT", BUBBLE_PAD, -BUBBLE_PAD)
  text:SetWidth(PAGE_LIST_WIDTH - 2 * BUBBLE_PAD)
  text:SetJustifyH("LEFT")
  bubble.text = text

  CreateBubbleButtons(bubble)
  AddBubbleLink(bubble)

  -- The lit section moves as the page scrolls or the window resizes, and the bubble follows
  bubble:SetScript("OnUpdate", function() Options.PlaceGuideBubble() end)

  -- They pulse in the text color, in step with the lit section's gold
  UI.PulseEdge(bubble, BUBBLE_PULSE_ROLE, Options.GLOW.pulse)
  UI.PulseEdge(bubble.skip, BUBBLE_PULSE_ROLE, Options.GLOW.pulse)
  bubble:Hide()
  settingsWindow.guideBubble = bubble
  return bubble
end

--- Draw the line to the lit section. edgeLeft is only a number while the bubble is level with it
local function PlaceBubbleLink(bubble, edgeLeft)
  local bubbleRight = bubble:GetRight()
  local linkWidth = 0
  if type(edgeLeft) == "number" and type(bubbleRight) == "number" then
    linkWidth = edgeLeft - bubbleRight
  end

  bubble.link:SetShown(linkWidth > 0)
  if linkWidth > 0 then
    bubble.link:SetWidth(linkWidth)
    bubble.link:SetColorTexture(Options.GetRGB("key"))
  end
end

--- Calculate how far down the page list the bubble goes, and if that's level with the lit section
local function CalculateBubbleOffset(bubble, listTop, edgeTop)
  local tabsBottom = settingsWindow.tabBar and settingsWindow.tabBar:GetBottom()
  local isBeside = type(edgeTop) == "number"
  local offsetUnderTabs = type(tabsBottom) == "number" and (listTop - tabsBottom + BUBBLE_GAP) or LIST_PAD
  local leastOffset = isBeside and LIST_PAD or offsetUnderTabs
  local listHeight = tonumber(settingsWindow.pageList:GetHeight()) or 0
  local mostOffset = listHeight - (tonumber(bubble:GetHeight()) or 0) - LIST_PAD
  local wantedOffset = isBeside and (listTop - edgeTop) or offsetUnderTabs
  local offset = math.max(leastOffset, math.min(wantedOffset, math.max(mostOffset, leastOffset)))
  return offset, isBeside and offset == wantedOffset
end

--- Place the bubble level with the lit section, or under the page buttons when no lit section shows
function Options.PlaceGuideBubble()
  local bubble = settingsWindow and settingsWindow.guideBubble
  if not (bubble and bubble:IsShown()) then
    return
  end

  local edge = not bubble.isAway and settingsWindow.page and settingsWindow.page.guideEdge
  local listTop, edgeTop = settingsWindow.pageList:GetTop(), edge and edge:IsShown() and edge:GetTop()
  if type(listTop) ~= "number" then
    return
  end

  local offset, isLevel = CalculateBubbleOffset(bubble, listTop, edgeTop)

  -- The link only shows while the bubble is level with the section. A wider window moves only the section's side
  local edgeLeft = nil
  if isLevel then
    edgeLeft = edge:GetLeft()
  end

  if bubble.offset == offset and bubble.edgeLeft == edgeLeft then
    return
  end

  bubble.offset, bubble.edgeLeft = offset, edgeLeft
  bubble:ClearAllPoints()
  bubble:SetPoint("TOPLEFT", settingsWindow.pageList, "TOPLEFT", LIST_PAD, -offset)
  PlaceBubbleLink(bubble, edgeLeft)
end

--- Write the lit section's line, or away from the step's page where the tour carries on
local function SetBubbleText(bubble, guide, currentPage)
  if bubble.isAway then
    local name = currentPage and (currentPage.options.shortTitle or currentPage.outer.name) or ""
    bubble.text:SetText(AWAY_LINE:format(name))
    return
  end

  bubble.text:SetText(Core.RunSafely(nil, "reading the tour's line", guide.GetText) or "")
end

--- Place the buttons under the words and size the bubble to them
local function LayoutBubble(bubble)
  -- Back to the tour shows only away from the step's page
  bubble.back:SetShown(bubble.isAway)
  bubble.skip:ClearAllPoints()
  if bubble.isAway then
    bubble.skip:SetPoint("TOPLEFT", bubble.back, "BOTTOMLEFT", 0, -BUBBLE_BUTTON_GAP)
  else
    bubble.skip:SetPoint("TOPLEFT", bubble.text, "BOTTOMLEFT", 0, -BUBBLE_GAP)
  end

  local buttonsHeight = bubble.isAway and (2 * Options.BUTTON_HEIGHT + BUBBLE_BUTTON_GAP) or Options.BUTTON_HEIGHT
  local textHeight = tonumber(bubble.text:GetStringHeight()) or 0
  bubble:SetHeight(BUBBLE_PAD + textHeight + BUBBLE_GAP + buttonsHeight + BUBBLE_PAD)
end

--- Set the bubble's words and buttons for where the tour stands, and light that section on the page
local function RefreshGuideBubble(guide)
  if not (guide or settingsWindow.guideBubble) then
    return
  end

  local bubble = GetGuideBubble()
  bubble:SetShown(guide ~= nil)
  if not guide then
    return
  end

  local currentPage = Core.RunSafely(nil, "finding the tour's page", guide.GetCurrentPage)
  bubble.isAway = settingsWindow.page ~= currentPage
  SetBubbleText(bubble, guide, currentPage)

  -- The tour may have changed since the page loaded: another section lit, or this Continue now the last one
  if not bubble.isAway and settingsWindow.page and Options.RefreshGuide(settingsWindow.page) then
    settingsWindow.page:LayoutAgain()
  end

  LayoutBubble(bubble)

  bubble.link:Hide()
  bubble.offset = nil
  Options.PlaceGuideBubble()
end

--- Lock the pages the tour hasn't reached and glow on the step's page
local function RefreshPageList(guide)
  local lockReasons, states = {}, {}
  for index, page in ipairs(Options.windowPages) do
    states[index] = Options.GetGuidePageState(page)
    if guide and states[index] ~= "done" and states[index] ~= "current" then
      lockReasons[index] = states[index] == "ahead" and AHEAD_TAB_TIP or OFF_TAB_TIP
    end
  end

  if not settingsWindow.tabBar then
    return
  end

  settingsWindow.tabBar:SetLockedTabs(guide and lockReasons or nil)
  settingsWindow.tabBar:Select(settingsWindow.tabBar.selected)
  for index, button in ipairs(settingsWindow.tabBar.buttons) do
    Options.SetGlow(button, states[index] == "current" and not button.isSelected, true)
  end
end

--- Show where the tour stands: the list's locks and glow, and the bubble. With no guide they go away
function Options.RefreshGuideWindow()
  if not settingsWindow then
    return
  end

  local guide = Options.GetGuide()
  RefreshPageList(guide)

  local shownPage = settingsWindow.page
  if guide and settingsWindow:IsShown() and shownPage then
    local guidedPage = GetGuidedPage(shownPage)
    if guidedPage ~= shownPage then
      ShowPage(guidedPage) -- comes back here for the bubble
      return
    end
  end

  RefreshGuideBubble(guide)
end

--- Opening and closing

--- Open the window, build what it needs and show a page: the one asked for, the tour's, or the first
local function OpenWindowNow(page)
  Theme.Refresh() -- for a theme switched in TSM since the last time
  if not settingsWindow then
    CreateSettingsWindow()
  end

  if settingsWindow.tabCount ~= #Options.windowPages then
    CreateTabs()
  end

  local firstPage = Options.windowPages[1]
  settingsWindow.title:SetText(firstPage and (firstPage.outer.name .. TITLE_SUFFIX) or "")
  -- Already open, it stays where the player put it
  if not settingsWindow:IsShown() then
    SizeWindow(settingsWindow.grip:GetSavedSize())
  end

  settingsWindow:Show()
  settingsWindow:Raise()

  if not Options.GetGuide() and guideStarter then
    Core.RunSafely(nil, "starting the tour", guideStarter)
  end

  -- No page asked for while a tour runs: show the one it's on
  local guide = Options.GetGuide()
  local tourPage = not page and guide and Core.RunSafely(nil, "finding the tour's page", guide.GetCurrentPage)
  ShowPage(GetGuidedPage(page or tourPage or firstPage))
end

--- Set who is asked each time the window opens with no tour running, and may start one. Only one at a time
---@param callback fun()
function Options.SetGuideStarter(callback)
  guideStarter = callback
end

--- Add someone to tell when the settings window is opened
---@param callback fun()
function Options.OnWindowOpened(callback)
  openedListeners.Add(callback)
end

--- Add someone to tell when the settings window closes, whatever closed it
---@param callback fun()
function Options.OnWindowClosed(callback)
  closedListeners.Add(callback)
end

function Options.TellWindowClosed()
  closedListeners.Tell()
end

--- Open the settings window on a page or the first one, in combat too. A running tour may show its own page instead
---@param page RoboTools.Page|nil
function Options.OpenWindow(page)
  Core.RunSafely(page and page.M, "opening the settings window", OpenWindowNow, page)
  openedListeners.Tell()
end

--- Get the name of the page the settings window shows, or nil while it's closed
---@return string|nil
function Options.GetShownPageName()
  if not (settingsWindow and settingsWindow:IsShown() and settingsWindow.page) then
    return nil
  end
  return settingsWindow.page.outer.name
end

--- Find a listed page by its name
---@param name string
---@return RoboTools.Page|nil
function Options.FindPage(name)
  for _, page in ipairs(Options.windowPages) do
    if page.outer.name == name then
      return page
    end
  end
end

--- Close the settings window, for a page that sends the player to a game window like Keybindings
function Options.CloseWindow()
  if settingsWindow then
    settingsWindow:Hide()
  end
end

--- Our page in the game's Options > AddOns

--- Open our window and put the game's away, except in combat, where the game's is protected
local function OpenFromLink()
  Options.OpenWindow()
  local isGameWindowOpen = SettingsPanel and SettingsPanel.IsShown and SettingsPanel:IsShown()
  if not (isGameWindowOpen and HideUIPanel) then
    return
  end

  if not (InCombatLockdown and InCombatLockdown()) then
    pcall(HideUIPanel, SettingsPanel)
  end
end

--- Add our page to the game's settings, once
---@param name string
function Options.RegisterLink(name)
  if Options.linkPage then
    return
  end

  local frame = CreateFrame("Frame")
  frame.name = name
  Options.linkPage = frame

  local text = Theme.StyleText(frame:CreateFontString(nil, "ARTWORK", "GameFontHighlight"), "text")
  text:SetPoint("BOTTOM", frame, "CENTER", 0, 6)
  text:SetWidth(LINK_TEXT_WIDTH)
  text:SetJustifyH("CENTER")
  text:SetText("The settings have their own window.")

  -- The game's own red button, since our look would stand out in the game's settings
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
