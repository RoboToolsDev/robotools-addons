-- RoboToolsCore, front end: the Suite's own settings window.
--
-- Every options page (Core/Toolkit/Options.lua) draws into its own frame; this window just hosts them: one button per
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
local EDGE = SIZE.edge -- the window's edge to what's in it
local BODY_GAP = SIZE.pad -- between the two boxes: page list, page area
local BODY_TOP = UI.WINDOW_BODY_TOP -- the boxes start right under the title strip (UI.WindowChrome)
local PAGE_LIST_WIDTH = 172 -- the side list of page buttons
local LIST_PAD = SIZE.pad -- in from the page list's box to its buttons
local LIST_BOX_WIDTH = PAGE_LIST_WIDTH + 2 * LIST_PAD
local CONTENT_PAD = SIZE.pad -- in from the page area's box to the page, each side
-- the page's own width (Options.PAGE_WIDTH) plus its scrollbar's room, in its box, beside the list's box: the
-- window never goes narrower
local WINDOW_MIN_WIDTH = EDGE + LIST_BOX_WIDTH + BODY_GAP + CONTENT_PAD + Options.PAGE_WIDTH + SIZE.gutter
  + CONTENT_PAD + EDGE
-- (it opens at its narrowest; wider is the player's call)
local WINDOW_WIDTH, WINDOW_HEIGHT = WINDOW_MIN_WIDTH, SIZE.windows.settings.height
local WINDOW_MIN_HEIGHT = WINDOW_HEIGHT
local TITLE_SUFFIX = " - Settings Panel"
-- The tour's guide bubble, in the page list: its pad, the air under its words and between its buttons
local BUBBLE_PAD, BUBBLE_GAP, BUBBLE_BUTTON_GAP = SIZE.pad, 10, 6
local BUBBLE_LEVEL = 30 -- frame levels above the page list's own buttons
local BUBBLE_PULSE_ROLE = "text" -- what the bubble's edge and its Skip tour pulse to, and back to their own gray
local BACK_TEXT = "Back to the tour"
local AWAY_LINE = "The tour carries on at %s."
local AHEAD_TAB_TIP, OFF_TAB_TIP = "Comes later in the tour.", "Not part of the tour: open it after."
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

-- Shows a page in the window (the one before it steps aside). A page that isn't in the list shows alone, with the
-- list hidden.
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
  Options.RefreshGuideWindow()
end

-- Asked as the window opens with no tour running: it may begin one (Options.SetGuideStarter)
local guideStarter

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

  -- Under the title strip (UI.WindowChrome), two boxes with the theme's outline split the window: the page list down
  -- the left, the page area filling the rest. (Made before what goes in them, so they sit behind it.)
  win.pageList = CreateFrame("Frame", nil, win, UI.BACKDROP_TEMPLATE)
  win.pageList:SetPoint("TOPLEFT", win, "TOPLEFT", EDGE, -BODY_TOP)
  win.pageList:SetPoint("BOTTOMLEFT", win, "BOTTOMLEFT", EDGE, EDGE)
  win.pageList:SetWidth(LIST_BOX_WIDTH)
  UI.SectionBox(win.pageList)
  win.content = CreateFrame("Frame", nil, win, UI.BACKDROP_TEMPLATE)
  win.content:SetPoint("TOPLEFT", win, "TOPLEFT", EDGE + LIST_BOX_WIDTH + BODY_GAP, -BODY_TOP)
  win.content:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", -EDGE, EDGE)
  UI.SectionBox(win.content)

  UI.WindowChrome(win, { context = "closing the settings window" })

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

-- ============================================================================
-- The tour's part of the window (Options.SetGuide; a page's part is Options/Guided.lua): pages ahead, and pages with
-- no step, are locked in the list; the step's page glows in the list while another page shows; the guide bubble
-- sits in the list, level with the lit section and linked to it; a page that is locked opens the step's page instead
-- ============================================================================

-- The page to show for `page` while guided: itself when it is done or current, else the step's page
local function GuidedPage(page)
  local guide = Options.Guide()
  if not guide then return page end
  local state = page and Options.GuidePageState(page)
  if state == "done" or state == "current" then return page end
  return Core.SafeCall(nil, "finding the setup's page", guide.CurrentPage) or page
end

-- The guide bubble: a small box in the page list, level with the lit section and linked to it by a short gold line,
-- that says what the section is for, with Skip tour under the words (Continue is inside the lit section itself:
-- Options/Guided.lua). Its edge and Skip tour's pulse white and back. It may cover the list's page buttons. While
-- another page shows than the one the tour is on, it sits under those buttons instead, says where the tour is and
-- has a button back there. Made the first time a guide shows. bubble.text, .back, .skip, .link.
local function GuideBubble()
  if win.guideBubble then return win.guideBubble end
  local bubble = CreateFrame("Frame", nil, win.pageList, UI.BACKDROP_TEMPLATE)
  bubble:SetFrameLevel(win.pageList:GetFrameLevel() + BUBBLE_LEVEL)
  bubble:SetWidth(PAGE_LIST_WIDTH)
  UI.PopupBox(bubble)
  UI.AddWindowMouse(bubble)
  local text = Theme.Text(bubble:CreateFontString(nil, "ARTWORK"), "text")
  text:SetPoint("TOPLEFT", bubble, "TOPLEFT", BUBBLE_PAD, -BUBBLE_PAD)
  text:SetWidth(PAGE_LIST_WIDTH - 2 * BUBBLE_PAD)
  text:SetJustifyH("LEFT")
  local back = Options.SmallButton(bubble, BACK_TEXT, PAGE_LIST_WIDTH - 2 * BUBBLE_PAD)
  back:SetPoint("TOPLEFT", text, "BOTTOMLEFT", 0, -BUBBLE_GAP)
  local skip = Options.SmallButton(bubble, "Skip tour", PAGE_LIST_WIDTH - 2 * BUBBLE_PAD)
  Options.AddTip(skip, nil, "Ends the tour. What you changed stays. /rts setup brings it back.", nil)
  back:SetScript("OnClick", Core.Guard(nil, "going back to the tour's page", function()
    local guide = Options.Guide()
    local page = guide and guide.CurrentPage()
    if page then page:Open() end
  end))
  skip:SetScript("OnClick", Core.Guard(nil, "skipping the tour", function()
    local guide = Options.Guide()
    if guide then guide.Skip() end
  end))
  -- (from the bubble's side to the lit section's edge, at the height of the section's header)
  local link = bubble:CreateTexture(nil, "OVERLAY")
  link:SetHeight(Options.GUIDE_LINE)
  link:SetPoint("TOPLEFT", bubble, "TOPRIGHT", 0, -BUBBLE_PAD)
  link:Hide()
  -- (the lit section moves as the page scrolls or the window is resized: the bubble follows it)
  bubble:SetScript("OnUpdate", function() Options.PlaceGuideBubble() end)
  bubble.text, bubble.back, bubble.skip, bubble.link = text, back, skip, link
  -- (the note's own edge and Skip tour's pulse to the text color and back, in step, at the lit section's pace: the
  -- section and its Continue pulse gold, the note beside them white)
  UI.PulseEdge(bubble, BUBBLE_PULSE_ROLE, Options.GLOW.pulse)
  UI.PulseEdge(skip, BUBBLE_PULSE_ROLE, Options.GLOW.pulse)
  bubble:Hide()
  win.guideBubble = bubble
  return bubble
end

-- Where the bubble sits now: level with the lit section's top, over the list's page buttons when that is where the
-- section is, never past the list's top or foot; with no lit section to stand beside (another page shows, or the
-- page isn't laid out yet), under the page buttons. Its link shows only while it is level with the section. Called
-- as a page is laid out (Options.PlaceGuide) and while the bubble shows.
function Options.PlaceGuideBubble()
  local bubble = win and win.guideBubble
  if not (bubble and bubble:IsShown()) then return end
  local edge = not bubble.away and win.page and win.page.guideEdge
  local listTop, edgeTop = win.pageList:GetTop(), edge and edge:IsShown() and edge:GetTop()
  local tabsBottom = win.tabBar and win.tabBar:GetBottom()
  if type(listTop) ~= "number" then return end
  local beside = type(edgeTop) == "number"
  local underTabs = type(tabsBottom) == "number" and (listTop - tabsBottom + BUBBLE_GAP) or LIST_PAD
  local least = beside and LIST_PAD or underTabs
  local most = (tonumber(win.pageList:GetHeight()) or 0) - (tonumber(bubble:GetHeight()) or 0) - LIST_PAD
  local level = beside and (listTop - edgeTop) or underTabs
  local offset = math.max(least, math.min(level, math.max(most, least)))
  if bubble.offset == offset then return end
  bubble.offset = offset
  bubble:ClearAllPoints()
  bubble:SetPoint("TOPLEFT", win.pageList, "TOPLEFT", LIST_PAD, -offset)
  local edgeLeft, bubbleRight = beside and offset == level and edge:GetLeft(), bubble:GetRight()
  local reach = type(edgeLeft) == "number" and type(bubbleRight) == "number" and (edgeLeft - bubbleRight) or 0
  bubble.link:SetShown(reach > 0)
  if reach > 0 then
    bubble.link:SetWidth(reach)
    bubble.link:SetColorTexture(Options.RGB("key"))
  end
end

-- The bubble's words and buttons for where the tour stands, then its place
local function RefreshGuideBubble(guide)
  if not (guide or win.guideBubble) then return end
  local bubble = GuideBubble()
  bubble:SetShown(guide ~= nil)
  if not guide then return end
  local current = Core.SafeCall(nil, "finding the tour's page", guide.CurrentPage)
  bubble.away = win.page ~= current
  if bubble.away then
    local name = current and (current.opts.shortTitle or current.outer.name) or ""
    bubble.text:SetText(AWAY_LINE:format(name))
  else
    bubble.text:SetText(Core.SafeCall(nil, "reading the tour's line", guide.Text) or "")
    -- (the place or the flow may have changed since the page loaded: its lit section, and the Continue in it, which
    -- reads Finish on the last step; the page is fitted again when Continue's room moved)
    if win.page and Options.RefreshGuide(win.page) then win.page:Relayout() end
  end
  -- (Back to the tour only away from the step's page; Skip tour under it, or right under the words)
  bubble.back:SetShown(bubble.away)
  bubble.skip:ClearAllPoints()
  if bubble.away then
    bubble.skip:SetPoint("TOPLEFT", bubble.back, "BOTTOMLEFT", 0, -BUBBLE_BUTTON_GAP)
  else
    bubble.skip:SetPoint("TOPLEFT", bubble.text, "BOTTOMLEFT", 0, -BUBBLE_GAP)
  end
  local buttons = bubble.away and (2 * Options.BUTTON_HEIGHT + BUBBLE_BUTTON_GAP) or Options.BUTTON_HEIGHT
  bubble:SetHeight(BUBBLE_PAD + (tonumber(bubble.text:GetStringHeight()) or 0) + BUBBLE_GAP + buttons + BUBBLE_PAD)
  bubble.link:Hide()
  bubble.offset = nil
  Options.PlaceGuideBubble()
end

-- Shows the guide's state in the window: the list's locks and glow, the bubble (or takes them away with no guide)
function Options.RefreshGuideWindow()
  if not win then return end
  local guide = Options.Guide()
  local locked, states = {}, {}
  for index, page in ipairs(Options.windowPages) do
    states[index] = Options.GuidePageState(page)
    if guide and states[index] ~= "done" and states[index] ~= "current" then
      locked[index] = states[index] == "ahead" and AHEAD_TAB_TIP or OFF_TAB_TIP
    end
  end
  if win.tabBar then
    win.tabBar:SetLockedTabs(guide and locked or nil)
    win.tabBar:Select(win.tabBar.selected)
    for index, button in ipairs(win.tabBar.buttons) do
      Options.Glow(button, states[index] == "current" and not button.selected, true)
    end
  end
  if guide and win:IsShown() and win.page and GuidedPage(win.page) ~= win.page then
    ShowPage(GuidedPage(win.page)) -- (which comes back here for the bubble)
    return
  end
  RefreshGuideBubble(guide)
end

local function OpenWindowNow(page)
  Theme.Refresh() -- picks up a theme switched in TSM since the last time
  if not win then CreateWindow() end
  if win.tabCount ~= #Options.windowPages then BuildTabs() end
  local first = Options.windowPages[1]
  win.title:SetText(first and (first.outer.name .. TITLE_SUFFIX) or "")
  -- (centered as it opens; already up, it stays where the player put it)
  if not win:IsShown() then SizeWindow(win.grip:SavedSize()) end
  win:Show()
  win:Raise()
  if not Options.Guide() and guideStarter then Core.SafeCall(nil, "starting the tour", guideStarter) end
  -- (no page asked for while a tour runs: the page it stands on, not the first one)
  local guide = Options.Guide()
  local toured = not page and guide and Core.SafeCall(nil, "finding the tour's page", guide.CurrentPage)
  ShowPage(GuidedPage(page or toured or first))
end

-- Asked each time the window opens with no tour running (every way in: a command, the minimap, the game's AddOns
-- button, a module's gear, a page reopened after a reload): fn() may begin one (Options.SetGuide), and the window
-- then shows the step's page instead of the one asked for when that one is ahead or has no step. One asker (the
-- Suite: a tour saved in the middle carries on; a new player's setup still to do gets the welcome popup).
---@param fn fun()
function Options.SetGuideStarter(fn)
  guideStarter = fn
end

local openedListeners, closedListeners = {}, {}

-- Whoever needs to know the settings window was opened (the Suite's sync check)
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
