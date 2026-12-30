-- Side panels: the collapse toggle, docking, finding TSM's windows, and reloading

local _, ns = ...
local Core = ns.Core
local Theme = Core.Theme
local UI = Core.UI
local SIZE = Theme.SIZE

--- Settings

-- As tall as TSM's window header, so the toggle's < / > lines up with the close X
local TOGGLE_WIDTH, TOGGLE_HEIGHT = 18, 40
local GEAR_ROOM = 20 -- how much taller the gear makes the toggle
local DOCK_GAP = 2 -- between a docked window and the window it docks to
local DOCK_LEVELS_ABOVE = 20 -- above the target, so the target's own children never cover it
local DOCK_CONTEXT = "following a window that opened or closed"
local DOCK_WATCH_SECONDS = 0.2
local TSM_SWITCH_TEXT = "TSM" -- on the button TSM puts on Blizzard's window, to switch back to its own
local TSM_GROUPS_TAB = "Groups"
local TAB_SEARCH_DEPTH = 4 -- how far down TSM's window to look
local DEFAULT_STRIP_WIDTH = 24 -- unless options.stripWidth is given
-- The toggle is a tab joined to the open window, so the corners where they touch are square
local JOIN_WINDOW, JOIN_TAB = { TOPRIGHT = true }, { TOPLEFT = true, BOTTOMLEFT = true }
-- The same mirrored, for a panel docked on the left
local JOIN_WINDOW_LEFT, JOIN_TAB_LEFT = { TOPLEFT = true }, { TOPRIGHT = true, BOTTOMRIGHT = true }

--- Timers

--- Run callback every so many seconds while a frame is shown
---@param frame Frame
---@param seconds number
---@param callback fun()
---@param module RoboTools.Module|nil
---@param context string|nil
function UI.Throttle(frame, seconds, callback, module, context)
  local waitedSeconds = 0
  frame:SetScript("OnUpdate", function(_, sinceLastFrame)
    waitedSeconds = waitedSeconds + sinceLastFrame
    if waitedSeconds < seconds then
      return
    end

    waitedSeconds = 0
    Core.RunSafely(module, context or "updating its window", callback)
  end)
end

--- The collapse toggle

--- Make a < / > collapse toggle, white like TSM's close X. getTipText() gives its tip, onClick(toggle) flips the state
---@param parent Frame
---@param getTipText fun(): string
---@param onClick fun(toggle: Button)
---@param module RoboTools.Module|nil
---@return Button
function UI.CreateCollapseToggle(parent, getTipText, onClick, module)
  local toggle = CreateFrame("Button", nil, parent, UI.BACKDROP_TEMPLATE)
  toggle:SetSize(TOGGLE_WIDTH, TOGGLE_HEIGHT) -- UI.ApplyCollapsed places it
  toggle.glyph = Theme.StyleText(toggle:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge"), "glyph")
  toggle.glyph:SetPoint("CENTER", toggle, "TOP", 0, -TOGGLE_HEIGHT / 2) -- in line with TSM's X, with a gear or not
  toggle:SetScript("OnClick", function(self)
    Core.RunSafely(module, "collapsing or expanding its window", onClick, self)
  end)

  toggle:SetScript("OnEnter", function(self)
    self.glyph:SetTextColor(Theme.GetColor("accent"))
  end)

  toggle:SetScript("OnLeave", function(self)
    Theme.StyleText(self.glyph, "glyph")
  end)

  UI.AddTip(toggle, {
    title = function() return getTipText() end,
    module = module,
    context = "showing what the collapse toggle does",
  })
  UI.AddDevInfo(toggle, "collapse toggle", module, function()
    return { { "Glyph", tostring(toggle.glyph:GetText() or "") } }
  end, function()
    return getTipText()
  end)

  return toggle
end

--- Add a settings gear under a toggle's < / >. opens is what its tip names, like "RT Mail"
---@param toggle Button from UI.CreateCollapseToggle
---@param onClick fun()
---@param module RoboTools.Module|nil
---@param opens string|nil
---@return Button gear
function UI.AddOptionsGear(toggle, onClick, module, opens)
  local gear = UI.CreateSettingsButton(
    toggle,
    "roboTools",
    { bare = true, onClick = onClick, module = module, opens = opens, context = "opening its settings" }
  )
  gear:SetPoint("CENTER", toggle, "TOP", 0, -(TOGGLE_HEIGHT + GEAR_ROOM / 2) + 2)
  toggle.gear = gear
  return gear
end

--- Size a window open or as a thin strip, and place its toggle. isOnLeft is for one docked on the left
---@param window Frame
---@param body Frame everything in it but the toggle
---@param toggle Button from UI.CreateCollapseToggle
---@param isCollapsed boolean
---@param width number
---@param stripWidth number
---@param isOnLeft boolean|nil the window sits on the left of what it's docked to
function UI.ApplyCollapsed(window, body, toggle, isCollapsed, width, stripWidth, isOnLeft)
  window:SetWidth(isCollapsed and stripWidth or width)
  body:SetShown(not isCollapsed)

  local glyph = ">"
  if isCollapsed == (isOnLeft and true or false) then
    glyph = "<"
  end

  toggle.glyph:SetText(glyph)
  toggle:SetSize(TOGGLE_WIDTH, TOGGLE_HEIGHT + (toggle.gear and GEAR_ROOM or 0))

  toggle:ClearAllPoints()
  if isCollapsed then
    toggle:SetPoint("TOP", window, "TOP", 0, 0)
  elseif isOnLeft then
    toggle:SetPoint("TOPRIGHT", window, "TOPLEFT", 0, 0)
  else
    toggle:SetPoint("TOPLEFT", window, "TOPRIGHT", 0, 0)
  end
end

--- Docking

--[[
  Dock a frame to a window's right edge, or its left one with isOnLeft. It follows the window's height
  isFlush: true for no gap, so the two read as one
  ownHeight: a height of its own, hung from the window's top, for a window that's too short
]]
---@param frame Frame
---@param target Frame
---@param isOnLeft boolean|nil
---@param isFlush boolean|nil
---@param ownHeight number|nil
function UI.DockFrame(frame, target, isOnLeft, isFlush, ownHeight)
  local gap = isFlush and 0 or DOCK_GAP
  frame:ClearAllPoints()

  if isOnLeft then
    frame:SetPoint("TOPRIGHT", target, "TOPLEFT", -gap, 0)
    if not ownHeight then
      frame:SetPoint("BOTTOMRIGHT", target, "BOTTOMLEFT", -gap, 0)
    end
  else
    frame:SetPoint("TOPLEFT", target, "TOPRIGHT", gap, 0)
    if not ownHeight then
      frame:SetPoint("BOTTOMLEFT", target, "BOTTOMRIGHT", gap, 0)
    end
  end

  if ownHeight then
    frame:SetHeight(ownHeight)
  end

  frame:SetFrameStrata(target:GetFrameStrata())
  -- Never lower than it is now, so a panel the player raised stays in front
  frame:SetFrameLevel(math.max(frame:GetFrameLevel() or 0, target:GetFrameLevel() + DOCK_LEVELS_ABOVE))
end

--- Docking on another module's window by a name, since modules never call each other

local dockWindows, dockListeners = {}, {} -- the windows showing now, and who hears about them, by name

--- Say which window is showing under a docking name, or nil when it closed
---@param name string the window's name for docking ("bags")
---@param window Frame|nil the window that just opened, or nil when it closed
function UI.SetDockWindow(name, window)
  if dockWindows[name] == window then
    return
  end

  dockWindows[name] = window
  if dockListeners[name] then
    dockListeners[name].Tell(window)
  end
end

--- Hear when a named window opens or closes, and right away when it's open already
---@param name string
---@param callback fun(window: Frame|nil)
function UI.OnDockWindow(name, callback)
  dockListeners[name] = dockListeners[name] or Core.Listeners.NewList(nil, DOCK_CONTEXT)
  dockListeners[name].Add(callback)
  if dockWindows[name] then
    Core.RunSafely(nil, DOCK_CONTEXT, callback, dockWindows[name])
  end
end

--- Get the window open under a docking name
---@param name string
---@return Frame|nil
function UI.GetDockWindow(name)
  return dockWindows[name]
end

--[[
  Some windows say nothing when they open or close: TSM's API has no callback for its mail window, and a switch between
  TSM's and Blizzard's fires no event. One frame here asks for all of them, so no module has to.
]]
local watchedDocks = {} -- name -> { find, module, context }
local dockWatcher -- made at the first watch

local function CheckWatchedDocks()
  for name, watch in pairs(watchedDocks) do
    UI.SetDockWindow(name, Core.RunSafely(watch.module, watch.context, watch.find))
  end
end

--[[
  Watch a window under a docking name until UI.StopWatchingDockWindow. find() gives the window, or nil
  The first answer is always told, even the same window or none, so a mailbox opened again places its panel afresh
]]
---@param name string the window's name for docking ("mail")
---@param find fun(): Frame|nil the window showing now, or nil
---@param module RoboTools.Module|nil
---@param context string|nil
function UI.WatchDockWindow(name, find, module, context)
  watchedDocks[name] = { find = find, module = module, context = context or DOCK_CONTEXT }
  if not dockWatcher then
    dockWatcher = CreateFrame("Frame", nil, UIParent)
    dockWatcher:SetSize(1, 1)
    UI.Throttle(dockWatcher, DOCK_WATCH_SECONDS, CheckWatchedDocks, nil, DOCK_CONTEXT)
    UI.dockWatcher = dockWatcher -- for tests
  end

  dockWatcher:Show()
  dockWindows[name] = false -- so the first answer counts as a change
  UI.SetDockWindow(name, Core.RunSafely(module, watchedDocks[name].context, find))
end

--- Stop watching a window, which counts as closed then
---@param name string
function UI.StopWatchingDockWindow(name)
  watchedDocks[name] = nil
  if dockWatcher and next(watchedDocks) == nil then
    dockWatcher:Hide()
  end

  UI.SetDockWindow(name, nil)
end

--- Finding TSM's windows

--- Find a TSM window that has no API callback, like "MAILING". isUp is whether TSM says it's up
---@param isUp boolean whether TSM says the window is up
---@return Frame|nil
function UI.FindTSMWindow(isUp)
  if not isUp then
    return
  end

  -- TSM puts each of its windows on the game's Esc list and gives it a resize button
  for _, name in ipairs(UISpecialFrames) do
    local frame = _G[name]
    if type(frame) == "table" and frame.resizeBtn and frame.resizeIcon and frame.IsShown and frame:IsShown() then
      return frame
    end
  end
end

--- Check if one of the frame's regions says this text
local function HasText(frame, text)
  for _, region in ipairs({ frame:GetRegions() }) do
    if region.GetText and Core.GetReadable(region:GetText()) == text then
      return true
    end
  end

  return false
end

--- Check if one of the frame's children says this text
local function HasChildWithText(frame, text)
  for _, child in ipairs({ frame:GetChildren() }) do
    if child.GetRegions and HasText(child, text) then
      return true
    end
  end

  return false
end

--- Find TSM's switch button on one of Blizzard's windows, by its text
---@param frame Frame Blizzard's window (MailFrame)
---@return Frame|nil
function UI.FindTSMSwitchButton(frame)
  if not (frame and frame.GetChildren) then
    return
  end

  for _, child in ipairs({ frame:GetChildren() }) do
    if child.IsShown and Core.GetReadable(child:IsShown()) and child.GetRegions then
      if HasText(child, TSM_SWITCH_TEXT) or HasChildWithText(child, TSM_SWITCH_TEXT) then
        return child
      end
    end
  end
end

--- Find a shown button by its text in a frame's children, up to depth levels down
local function FindButtonWithText(frame, text, depth)
  if depth <= 0 or not frame.GetChildren then
    return nil
  end

  for _, child in ipairs({ frame:GetChildren() }) do
    local isShown = child.IsShown and Core.GetReadable(child:IsShown())
    if isShown and child.Click and child.GetRegions and HasText(child, text) then
      return child
    end

    local foundButton = FindButtonWithText(child, text, depth - 1)
    if foundButton then
      return foundButton
    end
  end
end

--- Find TSM's main window while it's open: the one with a Groups tab
local function FindTSMMainWindow()
  for _, name in ipairs(UISpecialFrames or {}) do
    local frame = _G[name]
    if
      type(frame) == "table"
      and frame.resizeBtn
      and frame.IsShown
      and frame:IsShown()
      and FindButtonWithText(frame, TSM_GROUPS_TAB, TAB_SEARCH_DEPTH)
    then
      return frame
    end
  end
end

--- Open TSM's Groups page by clicking its tab, since TSM has no call for it. Returns false when TSM isn't there
---@return boolean
function UI.OpenTSMGroups()
  local function ClickGroupsTab()
    local window = FindTSMMainWindow()
    local tab = window and FindButtonWithText(window, TSM_GROUPS_TAB, TAB_SEARCH_DEPTH)
    if tab then
      tab:Click()
    end
  end

  -- Already open, and /tsm would close it
  if FindTSMMainWindow() then
    ClickGroupsTab()
    return true
  end

  local openTSM = SlashCmdList and SlashCmdList.TSM
  if type(openTSM) ~= "function" then
    return false
  end

  openTSM("")
  -- TSM draws its window this frame, so its tab is there on the next one
  if C_Timer then
    C_Timer.After(0, function()
      Core.RunSafely(nil, "opening TSM's Groups page", ClickGroupsTab)
    end)
  else
    ClickGroupsTab()
  end

  return true
end

--- Side panel: the window a module docks beside one of TSM's, Blizzard's or ours

local sidePanels = {} -- every one made, for UI.BringToFront and UI.LayoutPanels

--- Get the frame under the mouse that gets the click
---@return Frame|nil
function UI.GetMouseTopFrame()
  if GetMouseFoci then
    local frames = GetMouseFoci()
    return frames and frames[1]
  end

  return GetMouseFocus and GetMouseFocus()
end

local GetMouseTopFrame = UI.GetMouseTopFrame

--- Check if a frame is inside another
local function IsInside(frame, ancestor)
  while frame do
    if frame == ancestor then
      return true
    end

    -- Asking one of the game's protected frames for its parent is an error
    if frame.IsForbidden and frame:IsForbidden() == true then
      return false
    end

    frame = frame.GetParent and frame:GetParent() or nil
  end

  return false
end

--- Bring a panel and its window in front on a click on either. SetToplevel misses clicks on buttons and lists
local function OnAnyMouseDown(panel)
  local window, target = panel.window, panel.target
  if not target then
    return
  end

  local clickedFrame = GetMouseTopFrame()
  if not clickedFrame then
    return
  end

  if IsInside(clickedFrame, window) then
    target:Raise() -- BringToFront puts the panel back above it
  elseif not IsInside(clickedFrame, target) then
    return
  end

  UI.BringToFront(target)
  -- Again a frame later: SetToplevel's own raise runs after this, and can lift one window back over the other
  if C_Timer and C_Timer.After then
    C_Timer.After(
      0,
      Core.Guard(panel.options.module, "bringing a side panel and its window to the front", function()
        if panel.target == target and window:IsShown() then
          UI.BringToFront(target)
        end
      end)
    )
  end
end

--- Make the panel's window, and its body with everything but the toggle
local function AddPanelWindow(panel)
  local options = panel.options
  local window = CreateFrame("Frame", options.frameName, UIParent, UI.BACKDROP_TEMPLATE)
  window:SetWidth(options.width)
  UI.AddWindowMouse(window, options.module) -- so clicks don't reach the world
  window:SetToplevel(true) -- a click on it brings it to the front
  window:Hide()

  UI.AddDevInfo(window, "side panel", options.module, function()
    local target = panel.target
    local dockedOn = "nothing"
    if target then
      dockedOn = UI.GetFrameName(target) or "unnamed window"
    end

    return {
      { "Docked on", dockedOn },
      { "Side", panel.isOnLeft and "left" or "right" },
      { "Collapsed", tostring(options.collapsed and options.collapsed() and true or false) },
      { "Taller than its window", tostring(panel.isTaller and true or false) },
    }
  end, options.name)

  window:HookScript("OnShow", function() UI.BringToFront(window) end)
  window:HookScript("OnShow", function()
    Core.RegisterEvent(window, "GLOBAL_MOUSE_DOWN", function()
      OnAnyMouseDown(panel)
    end, "bringing a side panel and its window to the front")
  end)

  window:HookScript("OnHide", function()
    Core.UnregisterEvent(window, "GLOBAL_MOUSE_DOWN")
  end)

  local body = CreateFrame("Frame", nil, window)
  body:SetAllPoints()
  panel.window, panel.body = window, body
end

--- Dock the panel on its target, at its own least height when the target is shorter
local function FitPanel(panel)
  local options, target = panel.options, panel.target
  if not target then
    return
  end

  local targetHeight = tonumber(target.GetHeight and target:GetHeight()) or 0
  local ownHeight = nil
  if options.minHeight and targetHeight < options.minHeight then
    ownHeight = options.minHeight
  end

  UI.DockFrame(panel.window, target, panel.isOnLeft, options.flush, ownHeight)
  local isTaller = ownHeight ~= nil
  if isTaller ~= (panel.isTaller or false) then
    panel.isTaller = isTaller
    panel:Layout() -- its bottom corner is round while it hangs past the target
  end
end

--- Find the panel's square corners, where the tab and the target join it. Nil while collapsed
local function FindSquareCorners(panel, isCollapsed)
  if isCollapsed then
    return nil
  end

  local options, isOnLeft = panel.options, panel.isOnLeft
  local square = {}
  if not options.hideToggle then
    local joined = JOIN_WINDOW
    if isOnLeft then
      joined = JOIN_WINDOW_LEFT
    end

    square = Core.Copy(joined)
  end

  if options.flush then
    -- Hung past a shorter target, its bottom corner stays round
    square[isOnLeft and "TOPRIGHT" or "TOPLEFT"] = true
    if not panel.isTaller then
      square[isOnLeft and "BOTTOMRIGHT" or "BOTTOMLEFT"] = true
    end
  end

  return square
end

--- Square the target's corners on the panel's edge while the panel is open, and round them again after
local function JoinTargetCorners(panel, isCollapsed)
  local joinedCorners = nil
  if not isCollapsed and panel.window:IsShown() then
    local side = "RIGHT"
    if panel.isOnLeft then
      side = "LEFT"
    end

    joinedCorners = { ["TOP" .. side] = true, ["BOTTOM" .. side] = true }
  end

  UI.JoinCorners(panel.target, joinedCorners)
end

--- Fit the panel again whenever its target's size changes, hooked once a target
local function WatchTargetSize(panel, target)
  if not panel.options.minHeight or panel.watchedTargets[target] or not target.HookScript then
    return
  end

  panel.watchedTargets[target] = true
  target:HookScript(
    "OnSizeChanged",
    Core.Guard(panel.options.module, "fitting its side panel", function()
      if panel.target == target and panel.window:IsShown() then
        FitPanel(panel)
      end
    end)
  )
end

local SidePanelMethods = {}

--- Apply the collapsed state and the opacity
function SidePanelMethods:Layout()
  local options, window = self.options, self.window
  local isCollapsed, isOnLeft = options.collapsed(), self.isOnLeft
  UI.ApplyCollapsed(
    window,
    self.body,
    self.toggle,
    isCollapsed,
    options.width,
    options.stripWidth or DEFAULT_STRIP_WIDTH,
    isOnLeft
  )

  self.toggle:SetShown(not options.hideToggle)
  UI.AddWindowBox(window, FindSquareCorners(self, isCollapsed))

  if options.flush and self.target then
    JoinTargetCorners(self, isCollapsed)
  end

  local toggleOpacity = 0
  if not isCollapsed then
    toggleOpacity = UI.GetOpacity()
  end

  local toggleCorners = JOIN_TAB
  if isOnLeft then
    toggleCorners = JOIN_TAB_LEFT
  end

  UI.AddBox(self.toggle, toggleOpacity, "background", false, SIZE.windowRadius, toggleCorners)
  self.grip:Refresh()
end

--- Put the panel back above its target, after the target was raised
function SidePanelMethods:Restack()
  if self.target and self.window:IsShown() then
    FitPanel(self)
  end
end

--- Show the panel beside a target, or hide it for nil
---@param target Frame|nil
---@param isOnLeft boolean|nil
function SidePanelMethods:Dock(target, isOnLeft)
  local options, window = self.options, self.window
  if options.flush and self.target and self.target ~= target then
    UI.JoinCorners(self.target, nil)
  end

  self.target, self.isOnLeft = target, isOnLeft and true or false
  if target then
    Theme.Refresh() -- for a theme switched in TSM since the last time
    FitPanel(self)
    WatchTargetSize(self, target)
    window:Show()
    self:Layout()
  else
    window:Hide()
  end
end

--[[
  Make a side panel, with a < / > toggle and a grip that resizes the TSM window it's docked on
  options.name, options.frameName: its name in tooltips, and its global frame name or nil
  options.width, options.stripWidth: its width open, and collapsed (24 unless given)
  options.collapsed(), options.setCollapsed(collapsed): read and keep whether it's collapsed
  options.onToggle(): runs after the toggle's click
  options.flush: true for no gap, on one of our own windows
  options.minHeight: the least height its content needs, kept on a shorter window
  options.hideToggle: true for no toggle or gear. Whatever shuts it calls Dock(nil), or an empty strip stays
  options.openOptions(): opens its settings, for a gear under the toggle
  options.module: for error messages
]]
---@param options table
---@return table panel { window, body, toggle, grip, gear (with options.openOptions) } and its methods above
function UI.CreateSidePanel(options)
  -- watchedTargets: the targets that fit the panel again when their size changes
  local panel = { options = options, watchedTargets = setmetatable({}, { __mode = "k" }) }
  UI.AddMethods(panel, SidePanelMethods)
  AddPanelWindow(panel)
  -- On the body, so it hides when the panel collapses
  panel.grip = UI.ForwardGrip(panel.body, function()
    return panel.target
  end, { module = options.module, context = "resizing TSM's window" })

  panel.toggle = UI.CreateCollapseToggle(panel.window, function()
    return (options.collapsed() and "Expand %s Panel" or "Collapse %s Panel"):format(options.name)
  end, function()
    options.setCollapsed(not options.collapsed())
    panel:Layout()
    if options.onToggle then
      options.onToggle()
    end
  end, options.module)

  if options.openOptions then
    panel.gear = UI.AddOptionsGear(panel.toggle, options.openOptions, options.module, options.name)
  end

  sidePanels[#sidePanels + 1] = panel
  panel:Layout()
  return panel
end

--- Bring a window and the panels docked on it in front, so two that overlap never draw through each other
---@param window Frame
function UI.BringToFront(window)
  window:Raise()
  for _, panel in ipairs(sidePanels) do
    if panel.target == window then
      panel:Restack()
    end
  end
end

--- Apply a changed opacity to every window and side panel, open or not
function UI.LayoutPanels()
  Theme.ApplyBoxes()
  for _, panel in ipairs(sidePanels) do panel:Layout() end
end

--- Reload: every UI reload goes through UI.Reload.

-- Made as the file loads, so nothing new is made inside the click
local reloadListeners = Core.Listeners.NewList(nil, "getting ready for the reload")

--[[
  Reload the UI, first thing in a click. The game blocks a reload put off by even one frame, or one asked for after a
  frame was shown or hidden
  frame: one of our own to hide after that. Never the confirm popup, which hides once its accept has run
  prepare(): work the reload has to save that may show or hide frames. The game reloads once the click's code is done
]]
---@param frame Frame|nil
---@param prepare fun()|nil
function UI.Reload(frame, prepare)
  ReloadUI()
  if prepare then
    Core.RunSafely(nil, "getting the reload's changes ready", prepare)
  end

  reloadListeners.Tell()
  if frame and frame.Hide then
    frame:Hide()
  end
end

--- Hear a reload right after it's asked for, to save something before it happens
---@param callback fun()
function UI.OnReload(callback)
  reloadListeners.Add(callback)
end
