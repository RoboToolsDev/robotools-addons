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

local win -- made the first time it opens, when every page is registered

--- Tabs and pages

--- Find a page's place in the list
---@param page RoboTools.Page
---@return number|nil index
local function TabIndex(page)
  for index, other in ipairs(Options.windowPages) do
    if other == page then
      return index
    end
  end
end

--- Place the page area beside the list, or across the whole window for a page that isn't in the list
---@param alone boolean
local function PlaceContent(alone)
  win.pageList:SetShown(not alone)
  if win.tabBar then
    win.tabBar:SetShown(not alone)
  end

  win.content:ClearAllPoints()
  win.content:SetPoint("TOPLEFT", win, "TOPLEFT", alone and EDGE or (EDGE + LIST_BOX_WIDTH + BODY_GAP), -BODY_TOP)
  win.content:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", -EDGE, EDGE)
end

--- Show a page in the window. One that isn't in the list shows alone
---@param page RoboTools.Page
local function ShowPage(page)
  if win.page and win.page ~= page then
    win.page.outer:Hide()
  end

  win.page = page
  local index = TabIndex(page)
  PlaceContent(index == nil)
  local outer = page.outer
  outer:SetParent(win.content)
  outer:ClearAllPoints()
  outer:SetAllPoints(win.content)
  outer:Show()
  if index then
    win.tabBar:Select(index)
  end

  Options.RefreshGuideWindow()
end

local guideStarter -- may start a tour as the window opens (Options.SetGuideStarter)

--- Make the page list: a button for every listed page
local function BuildTabs()
  if win.tabBar then
    win.tabBar:Hide()
  end

  local tabs = {}
  for index, page in ipairs(Options.windowPages) do
    local label = page.opts.shortTitle or page.outer.name
    tabs[index] = { key = index, label = label, heading = page.listHeading, tip = UI.OpenSettingsTip(label) }
  end

  win.tabBar = UI.TabBar(win, tabs, function(index)
    local page = Options.windowPages[index]
    if page then
      ShowPage(page)
    end
  end, nil, true)

  win.tabBar:SetPoint("TOPLEFT", win.pageList, "TOPLEFT", LIST_PAD, -LIST_PAD)
  win.tabBar:SetWidth(PAGE_LIST_WIDTH)
  win.tabCount = #Options.windowPages
end

--- Size the window around its center as it opens. The grip doesn't: a drag keeps the top-left corner still
local function SizeWindow(width, height)
  UI.PinCenter(win)
  win:SetSize(width, height)
end

--- The window

--- Add the boxes for the page list and the page. Made before what goes in them, so they sit behind it
local function AddBoxes(window)
  window.pageList = CreateFrame("Frame", nil, window, UI.BACKDROP_TEMPLATE)
  window.pageList:SetPoint("TOPLEFT", window, "TOPLEFT", EDGE, -BODY_TOP)
  window.pageList:SetPoint("BOTTOMLEFT", window, "BOTTOMLEFT", EDGE, EDGE)
  window.pageList:SetWidth(LIST_BOX_WIDTH)
  UI.SectionBox(window.pageList)
  window.content = CreateFrame("Frame", nil, window, UI.BACKDROP_TEMPLATE)
  window.content:SetPoint("TOPLEFT", window, "TOPLEFT", EDGE + LIST_BOX_WIDTH + BODY_GAP, -BODY_TOP)
  window.content:SetPoint("BOTTOMRIGHT", window, "BOTTOMRIGHT", -EDGE, EDGE)
  UI.SectionBox(window.content)
end

local function CreateWindow()
  UI.Window(WINDOW_NAME, {
    width = WINDOW_WIDTH,
    height = WINDOW_HEIGHT,
    strata = "HIGH", -- under the game's popups and the color picker, which sit on DIALOG
    onCreate = function(window)
      win = window
      UI.settingsWindow = window -- popups raised from a page center on it
    end,
    behind = AddBoxes,
    chrome = { context = "closing the settings window" },
    --- Hiding the page too makes its next open a fresh one, so it reads its saved values
    build = function(window)
      window:SetScript("OnHide", function(self)
        if self.page then
          self.page.outer:Hide()
        end
        Options.TellWindowClosed()
      end)
    end,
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
local function GuidedPage(page)
  local guide = Options.Guide()
  if not guide then
    return page
  end

  local state = page and Options.GuidePageState(page)
  if state == "done" or state == "current" then
    return page
  end

  return Core.SafeCall(nil, "finding the setup's page", guide.CurrentPage) or page
end

--- Get the guide bubble: a small box in the page list with the lit section's line and Skip tour
local function GuideBubble()
  if win.guideBubble then
    return win.guideBubble
  end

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

  back:SetScript(
    "OnClick",
    Core.Guard(nil, "going back to the tour's page", function()
      local guide = Options.Guide()
      local page = guide and guide.CurrentPage()
      if page then
        page:Open()
      end
    end)
  )

  skip:SetScript(
    "OnClick",
    Core.Guard(nil, "skipping the tour", function()
      local guide = Options.Guide()
      if guide then
        guide.Skip()
      end
    end)
  )
  -- From the bubble's side to the lit section's edge
  local link = bubble:CreateTexture(nil, "OVERLAY")
  link:SetHeight(Options.GUIDE_LINE)
  link:SetPoint("TOPLEFT", bubble, "TOPRIGHT", 0, -BUBBLE_PAD)
  link:Hide()
  -- The lit section moves as the page scrolls or the window resizes, and the bubble follows
  bubble:SetScript("OnUpdate", function() Options.PlaceGuideBubble() end)
  bubble.text, bubble.back, bubble.skip, bubble.link = text, back, skip, link
  -- They pulse in the text color, in step with the lit section's gold
  UI.PulseEdge(bubble, BUBBLE_PULSE_ROLE, Options.GLOW.pulse)
  UI.PulseEdge(skip, BUBBLE_PULSE_ROLE, Options.GLOW.pulse)
  bubble:Hide()
  win.guideBubble = bubble
  return bubble
end

--- Place the bubble level with the lit section, or under the page buttons when no lit section shows
function Options.PlaceGuideBubble()
  local bubble = win and win.guideBubble
  if not (bubble and bubble:IsShown()) then
    return
  end

  local edge = not bubble.away and win.page and win.page.guideEdge
  local listTop, edgeTop = win.pageList:GetTop(), edge and edge:IsShown() and edge:GetTop()
  local tabsBottom = win.tabBar and win.tabBar:GetBottom()
  if type(listTop) ~= "number" then
    return
  end

  local beside = type(edgeTop) == "number"
  local underTabs = type(tabsBottom) == "number" and (listTop - tabsBottom + BUBBLE_GAP) or LIST_PAD
  local least = beside and LIST_PAD or underTabs
  local most = (tonumber(win.pageList:GetHeight()) or 0) - (tonumber(bubble:GetHeight()) or 0) - LIST_PAD
  local level = beside and (listTop - edgeTop) or underTabs
  local offset = math.max(least, math.min(level, math.max(most, least)))
  if bubble.offset == offset then
    return
  end

  bubble.offset = offset
  bubble:ClearAllPoints()
  bubble:SetPoint("TOPLEFT", win.pageList, "TOPLEFT", LIST_PAD, -offset)
  -- The link only shows while the bubble is level with the section
  local edgeLeft, bubbleRight = beside and offset == level and edge:GetLeft(), bubble:GetRight()
  local reach = type(edgeLeft) == "number" and type(bubbleRight) == "number" and (edgeLeft - bubbleRight) or 0
  bubble.link:SetShown(reach > 0)
  if reach > 0 then
    bubble.link:SetWidth(reach)
    bubble.link:SetColorTexture(Options.RGB("key"))
  end
end

--- Set the bubble's words and buttons for where the tour stands
local function RefreshGuideBubble(guide)
  if not (guide or win.guideBubble) then
    return
  end

  local bubble = GuideBubble()
  bubble:SetShown(guide ~= nil)
  if not guide then
    return
  end

  local current = Core.SafeCall(nil, "finding the tour's page", guide.CurrentPage)
  bubble.away = win.page ~= current
  if bubble.away then
    local name = current and (current.opts.shortTitle or current.outer.name) or ""
    bubble.text:SetText(AWAY_LINE:format(name))
  else
    bubble.text:SetText(Core.SafeCall(nil, "reading the tour's line", guide.Text) or "")
    -- The tour may have changed since the page loaded: another section lit, or this Continue now the last one
    if win.page and Options.RefreshGuide(win.page) then
      win.page:Relayout()
    end
  end

  -- Back to the tour shows only away from the step's page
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

--- Show where the tour stands: the list's locks and glow, and the bubble. With no guide they go away
function Options.RefreshGuideWindow()
  if not win then
    return
  end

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
    ShowPage(GuidedPage(win.page)) -- comes back here for the bubble
    return
  end

  RefreshGuideBubble(guide)
end

local function OpenWindowNow(page)
  Theme.Refresh() -- for a theme switched in TSM since the last time
  if not win then
    CreateWindow()
  end

  if win.tabCount ~= #Options.windowPages then
    BuildTabs()
  end

  local first = Options.windowPages[1]
  win.title:SetText(first and (first.outer.name .. TITLE_SUFFIX) or "")
  -- Already open, it stays where the player put it
  if not win:IsShown() then
    SizeWindow(win.grip:SavedSize())
  end

  win:Show()
  win:Raise()
  if not Options.Guide() and guideStarter then
    Core.SafeCall(nil, "starting the tour", guideStarter)
  end

  -- No page asked for while a tour runs: show the one it's on
  local guide = Options.Guide()
  local toured = not page and guide and Core.SafeCall(nil, "finding the tour's page", guide.CurrentPage)
  ShowPage(GuidedPage(page or toured or first))
end

--- Set who is asked each time the window opens with no tour running, and may start one. Only one at a time
---@param fn fun()
function Options.SetGuideStarter(fn)
  guideStarter = fn
end

local openedListeners = Core.Listeners.New(nil, "telling who wanted to know the window opened")
local closedListeners = Core.Listeners.New(nil, "telling who wanted to know the window closed")

--- Add someone to tell when the settings window is opened
---@param fn fun()
function Options.OnWindowOpened(fn)
  openedListeners.Add(fn)
end

--- Add someone to tell when the settings window closes, whatever closed it
---@param fn fun()
function Options.OnWindowClosed(fn)
  closedListeners.Add(fn)
end

function Options.TellWindowClosed()
  closedListeners.Tell()
end

--- Open the settings window on a page or the first one, in combat too. A running tour may show its own page instead
---@param page RoboTools.Page|nil
function Options.OpenWindow(page)
  Core.SafeCall(page and page.M, "opening the settings window", OpenWindowNow, page)
  openedListeners.Tell()
end

--- Get the name of the page the settings window shows, or nil while it's closed
---@return string|nil
function Options.ShownPageName()
  if not (win and win:IsShown() and win.page) then
    return nil
  end
  return win.page.outer.name
end

--- Find a listed page by its name
---@param name string
---@return RoboTools.Page|nil
function Options.PageNamed(name)
  for _, page in ipairs(Options.windowPages) do
    if page.outer.name == name then
      return page
    end
  end
end

--- Close the settings window, for a page that sends the player to a game window like Keybindings
function Options.CloseWindow()
  if win then
    win:Hide()
  end
end

--- Our page in the game's Options > AddOns

--- Open our window and put the game's away, except in combat, where the game's is protected
local function OpenFromLink()
  Options.OpenWindow()
  if
    SettingsPanel
    and SettingsPanel.IsShown
    and SettingsPanel:IsShown()
    and HideUIPanel
    and not (InCombatLockdown and InCombatLockdown())
  then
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
  local text = Theme.Text(frame:CreateFontString(nil, "ARTWORK", "GameFontHighlight"), "text")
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
