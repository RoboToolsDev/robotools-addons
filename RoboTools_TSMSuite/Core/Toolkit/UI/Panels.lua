-- RoboToolsCore, front end: the collapse toggle, docking, TSM's windows, the side panel and reloading (UI widgets,
-- part of UI.lua). The confirm popup is in Confirm.lua.

local _, ns = ...
local Core = ns.Core
local Theme = Core.Theme
local UI = Core.UI
local SIZE = Theme.SIZE

-- TSM's window header is 40px tall with its close X centered in it (20px below the top). The toggle is
-- as tall as that header, so its < / > lines up with the X (side panels dock top to top with TSM's window).
local TOGGLE_WIDTH, TOGGLE_HEIGHT = 18, 40

-- < / > collapse button: bold and white like TSM's close X (gold while hovered). tipText() gives its
-- tooltip line (a click hides it; the next hover says the new state); onClick(self) flips the state. module = M,
-- for error messages.
---@param parent Frame
---@param tipText fun(): string
---@param onClick fun(toggle: Button)
---@param module RoboTools.Module|nil
---@return Button
function UI.CollapseToggle(parent, tipText, onClick, module)
  local toggle = CreateFrame("Button", nil, parent, UI.BACKDROP_TEMPLATE)
  toggle:SetSize(TOGGLE_WIDTH, TOGGLE_HEIGHT) -- placed by UI.ApplyCollapsed
  toggle.glyph = Theme.Text(toggle:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge"), "glyph")
  toggle.glyph:SetPoint("CENTER", toggle, "TOP", 0, -TOGGLE_HEIGHT / 2) -- (in line with TSM's X, gear or not)
  toggle:SetScript("OnClick", function(self)
    Core.SafeCall(module, "collapsing or expanding its window", onClick, self)
  end)

  toggle:SetScript("OnEnter", function(self)
    self.glyph:SetTextColor(Theme.Color("accent"))
  end)

  toggle:SetScript("OnLeave", function(self)
    Theme.Text(self.glyph, "glyph")
  end)

  UI.AddTip(toggle, {
    title = function() return tipText() end,
    module = module,
    context = "showing what the collapse toggle does",
  })
  UI.AddDevInfo(toggle, "collapse toggle", module, function()
    return { { "Glyph", tostring(toggle.glyph:GetText() or "") } }
  end, function()
    return tipText()
  end)

  return toggle
end

-- A settings gear under a collapse toggle's < / >, in the same tab, so it's there open or collapsed (side
-- panels: it opens the module's options page). It's the core's bare settings button (UI.SettingsButton, no label:
-- the tab doesn't change size). onClick() opens it; module = M, for error messages; opens = what it opens, for the
-- tooltip ("RT Mail": "Open RT Mail settings.").
local GEAR_ROOM = 20 -- how much the gear makes the toggle's tab taller
---@param toggle Button from UI.CollapseToggle
---@param onClick fun()
---@param module RoboTools.Module|nil
---@param opens string|nil
---@return Button gear
function UI.AddOptionsGear(toggle, onClick, module, opens)
  local gear = UI.SettingsButton(
    toggle,
    "roboTools",
    { bare = true, onClick = onClick, module = module, opens = opens, context = "opening its settings" }
  )
  gear:SetPoint("CENTER", toggle, "TOP", 0, -(TOGGLE_HEIGHT + GEAR_ROOM / 2) + 2)
  toggle.gear = gear
  return gear
end

-- Full width with body shown (the toggle is a tab on the outside of the window's far edge, from the top down,
-- so the window's content doesn't have to make room for it), or a thin strip with just the toggle.
-- The arrow points the way the window goes: docked on a window's right, < collapses and > expands; docked on
-- its left (onLeft), it's the other way around and the tab sits on the left edge.
---@param window Frame
---@param body Frame everything in it but the toggle
---@param toggle Button from UI.CollapseToggle
---@param collapsed boolean
---@param width number
---@param stripWidth number
---@param onLeft boolean|nil the window sits on the left of what it's docked to
function UI.ApplyCollapsed(window, body, toggle, collapsed, width, stripWidth, onLeft)
  window:SetWidth(collapsed and stripWidth or width)
  body:SetShown(not collapsed)
  toggle.glyph:SetText(collapsed == (onLeft and true or false) and "<" or ">")
  toggle:SetSize(TOGGLE_WIDTH, TOGGLE_HEIGHT + (toggle.gear and GEAR_ROOM or 0))
  toggle:ClearAllPoints()
  if collapsed then
    toggle:SetPoint("TOP", window, "TOP", 0, 0)
  elseif onLeft then
    toggle:SetPoint("TOPRIGHT", window, "TOPLEFT", 0, 0)
  else
    toggle:SetPoint("TOPLEFT", window, "TOPRIGHT", 0, 0)
  end
end

local DOCK_GAP = 2 -- between a docked window and the window it docks to
local DOCK_LEVELS_ABOVE = 20 -- frame levels above the target, so the target's own children never cover it

-- Dock a frame to the right edge of target (onLeft: to its left edge), top to bottom, so its height follows
-- target's. flush = right against it, no gap (on one of our own windows: the two read as one).
-- ownHeight = a height of its own, hung from target's top corner only (for a target shorter than the frame needs).
---@param frame Frame
---@param target Frame
---@param onLeft boolean|nil
---@param flush boolean|nil
---@param ownHeight number|nil
function UI.DockRight(frame, target, onLeft, flush, ownHeight)
  local gap = flush and 0 or DOCK_GAP
  frame:ClearAllPoints()
  if onLeft then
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
  -- (never lower than it is: a panel the player clicked, or UI.BringToFront raised, stays in front)
  frame:SetFrameLevel(math.max(frame:GetFrameLevel() or 0, target:GetFrameLevel() + DOCK_LEVELS_ABOVE))
end

-- ============================================================================
-- Docking on another module's window. Modules never call each other, so the window's module names it here
-- (UI.SetDockWindow("bags", win) when it opens, nil when it closes) and a module with a side panel for it
-- asks to hear (UI.OnDockWindow("bags", fn): fn(win) when it opens, fn(nil) when it closes).
-- ============================================================================

-- (the error line's words, for the list and for the call to a listener that comes late)
local DOCK_CONTEXT = "following a window that opened or closed"
local dockWindows, dockListeners = {}, {} -- name -> the window showing now; name -> its listener list

---@param name string the window's name for docking ("bags")
---@param win Frame|nil the window that just opened, or nil when it closed
function UI.SetDockWindow(name, win)
  if dockWindows[name] == win then
    return
  end

  dockWindows[name] = win
  if dockListeners[name] then
    dockListeners[name].Tell(win)
  end
end

-- fn(win) from now on; told at once when the window is open already (a listener that comes late)
---@param name string
---@param fn fun(win: Frame|nil)
function UI.OnDockWindow(name, fn)
  dockListeners[name] = dockListeners[name] or Core.Listeners.New(nil, DOCK_CONTEXT)
  dockListeners[name].Add(fn)
  if dockWindows[name] then
    Core.SafeCall(nil, DOCK_CONTEXT, fn, dockWindows[name])
  end
end

-- The window open under a docking name right now, or nil
---@param name string
---@return Frame|nil
function UI.DockWindow(name)
  return dockWindows[name]
end

-- A window that says nothing when it opens or closes (TSM's mail window: TSM's API has no callback for it, its
-- frame is made again at each show, and a switch between TSM's and Blizzard's fires no event) is watched here, so
-- no module polls: one core frame asks each watched find() every DOCK_WATCH_SECONDS while any is watched, and
-- UI.SetDockWindow tells the listeners when the answer changes. find stays the module's own (the core asks TSM
-- nothing for it).
local DOCK_WATCH_SECONDS = 0.2
local watchedDocks = {} -- name -> { find, module, context }
local dockWatcher -- the core's one watcher frame, made at the first watch; shown while anything is watched

local function CheckWatchedDocks()
  for name, watch in pairs(watchedDocks) do
    UI.SetDockWindow(name, Core.SafeCall(watch.module, watch.context, watch.find))
  end
end

-- Watch a window under a docking name from now on: asked at once, then every DOCK_WATCH_SECONDS until
-- UI.StopWatchingDockWindow(name). The first answer is always told, even the same window as before or none (a
-- mailbox opened again places its panel afresh). module + context ("docking its window to the mailbox") name it
-- in errors.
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
    UI.dockWatcher = dockWatcher -- (for the tests, which tick it)
  end

  dockWatcher:Show()
  dockWindows[name] = false -- (not placed yet: whatever find answers counts as a change)
  UI.SetDockWindow(name, Core.SafeCall(module, watchedDocks[name].context, find))
end

-- Stop watching it: it counts as closed (its listeners hear nil), and the watcher rests once nothing is watched
---@param name string
function UI.StopWatchingDockWindow(name)
  watchedDocks[name] = nil
  if dockWatcher and next(watchedDocks) == nil then
    dockWatcher:Hide()
  end
  UI.SetDockWindow(name, nil)
end

-- Run fn every `seconds` while a frame is shown. module + context ("updating the craft list") name it in
-- error messages; an error is logged once and chat hears about it once, not every tick.
---@param frame Frame
---@param seconds number
---@param fn fun()
---@param module RoboTools.Module|nil
---@param context string|nil
function UI.Throttle(frame, seconds, fn, module, context)
  local waited = 0
  frame:SetScript("OnUpdate", function(_, sinceLastFrame)
    waited = waited + sinceLastFrame
    if waited < seconds then
      return
    end

    waited = 0
    Core.SafeCall(module, context or "updating its window", fn)
  end)
end

-- A TSM window that has no API callback (e.g. "MAILING"), while TSM says it is up (the caller's logic asks TSM:
-- RT Mail's M.TSMMailOpen). Every TSM window registers itself in UISpecialFrames (so Esc closes it) and has a resize
-- button.
---@param isUp boolean whether TSM says the window is up
---@return Frame|nil
function UI.FindTSMWindow(isUp)
  if not isUp then
    return
  end

  for _, name in ipairs(UISpecialFrames) do
    local frame = _G[name]
    if type(frame) == "table" and frame.resizeBtn and frame.resizeIcon and frame.IsShown and frame:IsShown() then
      return frame
    end
  end
end

-- TSM's small "TSM" button on one of Blizzard's windows, or nil. TSM puts it there (LibTSMUI SwitchButton,
-- parented to that window) while the player uses Blizzard's window on purpose, to switch back. Found by its
-- text, on the button itself or one frame down.
local TSM_SWITCH_TEXT = "TSM"
local function HasText(frame, text)
  for _, region in ipairs({ frame:GetRegions() }) do
    if region.GetText and region:GetText() == text then
      return true
    end
  end

  return false
end

---@param frame Frame Blizzard's window (MailFrame)
---@return Frame|nil
function UI.TSMSwitchButton(frame)
  if not (frame and frame.GetChildren) then
    return
  end

  for _, child in ipairs({ frame:GetChildren() }) do
    if child.IsShown and child:IsShown() and child.GetRegions then
      if HasText(child, TSM_SWITCH_TEXT) then
        return child
      end

      for _, grandchild in ipairs({ child:GetChildren() }) do
        if grandchild.GetRegions and HasText(grandchild, TSM_SWITCH_TEXT) then
          return child
        end
      end
    end
  end
end

-- TSM's Groups page: opens TSM's main window (TSM's own /tsm) and clicks its Groups tab. TSM has no call for
-- that page, so the tab is found by its text; if TSM ever changes that, you're left on its main window.
-- Returns false when TSM isn't there to open.
local TSM_GROUPS_TAB = "Groups"
local TAB_SEARCH_DEPTH = 4 -- how far down TSM's window the tab is looked for (its nav bar sits near the top)

--- A shown button with this text, somewhere in frame's children (depth = how many levels down to look)
local function FindButtonWithText(frame, text, depth)
  if depth <= 0 or not frame.GetChildren then
    return nil
  end

  for _, child in ipairs({ frame:GetChildren() }) do
    if child.Click and child.IsShown and child:IsShown() and child.GetRegions and HasText(child, text) then
      return child
    end

    local found = FindButtonWithText(child, text, depth - 1)
    if found then
      return found
    end
  end
end

--- TSM's main window when it's open (one of TSM's windows, with a Groups tab), else nil
local function TSMMainWindow()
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

---@return boolean
function UI.OpenTSMGroups()
  local function ClickGroupsTab()
    local window = TSMMainWindow()
    local tab = window and FindButtonWithText(window, TSM_GROUPS_TAB, TAB_SEARCH_DEPTH)
    if tab then
      tab:Click()
    end
  end

  if TSMMainWindow() then -- (already open: /tsm would close it)
    ClickGroupsTab()
    return true
  end

  local openTSM = SlashCmdList and SlashCmdList.TSM
  if type(openTSM) ~= "function" then
    return false
  end

  openTSM("")
  -- (TSM draws its window this frame; its tab is there to click on the next one)
  if C_Timer then
    C_Timer.After(0, function()
      Core.SafeCall(nil, "opening TSM's Groups page", ClickGroupsTab)
    end)
  else
    ClickGroupsTab()
  end

  return true
end

-- ============================================================================
-- Side panel: the window every module docks next to a TSM or Blizzard window.
-- See-through box (UI.Opacity()), a body for the module's content, and a < / > button that
-- collapses it to a thin strip. opts = { name ("RT Mat Link", for tooltips), module = M (error messages),
-- frameName = its global frame name ("RoboTools_RTMailPanel"; nil = unnamed),
-- width, stripWidth (24), collapsed = fn() -> bool, setCollapsed = fn(bool), onToggle = fn() (optional),
-- flush = true (docked on one of our own windows: right against it, no gap, square corners where they touch),
-- minHeight = the least height its content needs (docked on a shorter window it keeps that height, hung from the
-- window's top, instead of following it), hideToggle = true (no < / > tab or gear: something else opens and
-- shuts it, and shut it isn't shown at all),
-- openOptions = fn() (optional: a gear under the < / > that opens the module's options page) }.
-- panel:Dock(target, onLeft) shows it on target's right edge, or its left one (onLeft; nil hides it);
-- panel:Layout() re-applies collapsed state and opacity. Its width never changes; its corner grip (panel.grip,
-- open only) resizes the TSM window it's docked to (UI.ForwardGrip; it only shows on a TSM window), and the
-- panel follows that window's height.
-- ============================================================================

local sidePanels = {} -- every side panel made, for UI.RelayoutPanels
local DEFAULT_STRIP_WIDTH = 24 -- a collapsed side panel, unless opts.stripWidth says otherwise

-- The frame under the mouse that gets the click (newer clients have several under it: the top one)
---@return Frame|nil
function UI.MouseTopFrame()
  if GetMouseFoci then
    local frames = GetMouseFoci()
    return frames and frames[1]
  end
  return GetMouseFocus and GetMouseFocus()
end

local MouseTopFrame = UI.MouseTopFrame

-- Whether `frame` is `ancestor` or sits somewhere inside it. A forbidden frame (one of the game's protected frames,
-- which our code may not ask for its parent: an error from tainted code) is nowhere inside ours.
local function IsInside(frame, ancestor)
  while frame do
    if frame == ancestor then
      return true
    end

    if frame.IsForbidden and frame:IsForbidden() == true then
      return false
    end

    frame = frame.GetParent and frame:GetParent() or nil
  end

  return false
end

-- Like TSM's windows: 6px rounded corners and no outline. While open, the toggle is a tab joined to
-- the window's top-right (those corners square, so they read as one shape) in the same background;
-- collapsed it sits inside the strip with no background of its own.
local JOIN_WINDOW, JOIN_TAB = { TOPRIGHT = true }, { TOPLEFT = true, BOTTOMLEFT = true }
-- (the same, mirrored, for a panel docked on the left: its tab is on its left edge)
local JOIN_WINDOW_LEFT, JOIN_TAB_LEFT = { TOPLEFT = true }, { TOPRIGHT = true, BOTTOMRIGHT = true }

-- A mouse press anywhere while a side panel shows. SetToplevel only counts a click on the panel's own empty space,
-- not on its buttons and lists, and never one on the window it's docked on: so a click on any part of either brings
-- both in front.
local function OnAnyMouseDown(panel)
  local win, target = panel.win, panel.target
  if not target then
    return
  end

  local clicked = MouseTopFrame()
  if not clicked then
    return
  end

  if IsInside(clicked, win) then
    target:Raise() -- (the window it's docked on comes up with it, then the panel above that)
  elseif not IsInside(clicked, target) then
    return
  end

  UI.BringToFront(target)
  -- (the click's own raise (SetToplevel on whichever window it landed on) runs after this event and can lift
  -- that window back over the other: the bags over the groups sidebar, the TSM mail window over the RT Mail
  -- panel. So once more a frame later, after it)
  if C_Timer and C_Timer.After then
    C_Timer.After(
      0,
      Core.Guard(panel.opts.module, "bringing a side panel and its window to the front", function()
        if panel.target == target and win:IsShown() then
          UI.BringToFront(target)
        end
      end)
    )
  end
end

--- The panel's window (panel.win) and, filling it, its body (panel.body: everything but the collapse button)
local function AddPanelWindow(panel)
  local opts = panel.opts
  local win = CreateFrame("Frame", opts.frameName, UIParent, UI.BACKDROP_TEMPLATE)
  win:SetWidth(opts.width)
  UI.AddWindowMouse(win, opts.module) -- don't click through to the world
  win:SetToplevel(true) -- a click on it brings it to the front, like the bags' window (they can overlap)
  win:Hide()
  UI.AddDevInfo(win, "side panel", opts.module, function()
    local target = panel.target
    return {
      { "Docked on", target and (UI.FrameName(target) or "unnamed window") or "nothing" },
      { "Side", panel.onLeft and "left" or "right" },
      { "Collapsed", tostring(opts.collapsed and opts.collapsed() and true or false) },
      { "Taller than its window", tostring(panel.isTaller and true or false) },
    }
  end, opts.name)

  win:HookScript("OnShow", function() UI.BringToFront(win) end)
  win:HookScript("OnShow", function()
    Core.RegisterEvent(win, "GLOBAL_MOUSE_DOWN", function()
      OnAnyMouseDown(panel)
    end, "bringing a side panel and its window to the front")
  end)

  win:HookScript("OnHide", function()
    Core.UnregisterEvent(win, "GLOBAL_MOUSE_DOWN")
  end)

  local body = CreateFrame("Frame", nil, win)
  body:SetAllPoints()
  panel.win, panel.body = win, body
end

-- Hangs the panel on its target: following the target's height, or at its own least height on a target
-- that's shorter than its content needs (opts.minHeight)
local function Fit(panel)
  local opts, target = panel.opts, panel.target
  if not target then
    return
  end

  local targetHeight = tonumber(target.GetHeight and target:GetHeight()) or 0
  local ownHeight = opts.minHeight and targetHeight < opts.minHeight and opts.minHeight or nil
  UI.DockRight(panel.win, target, panel.onLeft, opts.flush, ownHeight)
  local isTaller = ownHeight ~= nil
  if isTaller ~= (panel.isTaller or false) then
    panel.isTaller = isTaller
    panel:Layout() -- (its bottom corner on the seam: round when it hangs past the window, else square)
  end
end

-- What a side panel can do: UI.SidePanel gives these to each one it makes (UI.AddMethods)
local SidePanelMethods = {}

--- Re-applies the collapsed state and the opacity
function SidePanelMethods:Layout()
  local opts, win = self.opts, self.win
  local collapsed, onLeft = opts.collapsed(), self.onLeft
  UI.ApplyCollapsed(win, self.body, self.toggle, collapsed, opts.width, opts.stripWidth or DEFAULT_STRIP_WIDTH, onLeft)
  -- Square corners where the tab joins it, and (opts.flush) along the whole edge that touches the window
  -- it's docked on, so the two read as one
  self.toggle:SetShown(not opts.hideToggle)
  local square = nil
  if not collapsed then
    square = opts.hideToggle and {} or Core.Copy(onLeft and JOIN_WINDOW_LEFT or JOIN_WINDOW)
    if opts.flush then
      -- (hung past the bottom of a shorter window, its own bottom corner on that edge stays round)
      square[onLeft and "TOPRIGHT" or "TOPLEFT"] = true
      if not self.isTaller then
        square[onLeft and "BOTTOMRIGHT" or "BOTTOMLEFT"] = true
      end
    end
  end

  UI.WindowBox(win, square)
  -- ...and the window it's docked on squares its corners on that edge too, while the panel is open on it
  if opts.flush and self.target then
    local joined = nil
    if not collapsed and win:IsShown() then
      local side = onLeft and "LEFT" or "RIGHT"
      joined = { ["TOP" .. side] = true, ["BOTTOM" .. side] = true }
    end

    UI.JoinCorners(self.target, joined)
  end

  UI.Box(
    self.toggle,
    collapsed and 0 or UI.Opacity(),
    "background",
    false,
    SIZE.windowRadius,
    onLeft and JOIN_TAB_LEFT or JOIN_TAB
  )
  self.grip:Refresh()
end

--- Back above its target, after the target was raised (see UI.BringToFront)
function SidePanelMethods:Restack()
  if self.target and self.win:IsShown() then
    Fit(self)
  end
end

-- Shows the panel on target's right edge, or its left one (onLeft); no target hides it
---@param target Frame|nil
---@param onLeft boolean|nil
function SidePanelMethods:Dock(target, onLeft)
  local opts, win = self.opts, self.win
  if opts.flush and self.target and self.target ~= target then
    UI.JoinCorners(self.target, nil)
  end

  self.target, self.onLeft = target, onLeft and true or false
  if target then
    Theme.Refresh() -- picks up a theme switched in TSM since the last time
    Fit(self)
    if opts.minHeight and not self.watchedTargets[target] and target.HookScript then
      self.watchedTargets[target] = true
      target:HookScript(
        "OnSizeChanged",
        Core.Guard(opts.module, "fitting its side panel", function()
          if self.target == target and win:IsShown() then
            Fit(self)
          end
        end)
      )
    end

    win:Show()
    self:Layout()
  else
    win:Hide()
  end
end

---@param opts table
---@return table panel { win, body, toggle, grip, gear (with opts.openOptions), Layout, Dock, Restack }
function UI.SidePanel(opts)
  -- (watchedTargets: the targets whose resizes re-fit the panel)
  local panel = { opts = opts, watchedTargets = setmetatable({}, { __mode = "k" }) }
  UI.AddMethods(panel, SidePanelMethods)
  AddPanelWindow(panel)
  -- (on the body, so it goes when the panel collapses to its strip)
  panel.grip = UI.ForwardGrip(panel.body, function()
    return panel.target
  end, { module = opts.module, context = "resizing TSM's window" })

  panel.toggle = UI.CollapseToggle(panel.win, function()
    return (opts.collapsed() and "Expand %s Panel" or "Collapse %s Panel"):format(opts.name)
  end, function()
    opts.setCollapsed(not opts.collapsed())
    panel:Layout()
    if opts.onToggle then
      opts.onToggle()
    end
  end, opts.module)

  -- (opts.openOptions: a gear under the < / > opens the module's options page)
  if opts.openOptions then
    panel.gear = UI.AddOptionsGear(panel.toggle, opts.openOptions, opts.module, opts.name)
  end

  sidePanels[#sidePanels + 1] = panel
  panel:Layout()
  return panel
end

-- Brings one of our windows in front of the others: all of it, children included, so two windows that overlap
-- (the bags and the mail panel at a mailbox) never draw through each other. The side panels docked on it go up
-- with it, so they stay above it. Called when a window shows; a click does the same by itself on a window set
-- SetToplevel(true).
---@param win Frame
function UI.BringToFront(win)
  win:Raise()
  for _, panel in ipairs(sidePanels) do
    if panel.target == win then
      panel:Restack()
    end
  end
end

-- After a shared look setting changed (opacity): re-apply it to every window box (the bags, the settings window...)
-- and every side panel, open or not, so it shows live
function UI.RelayoutPanels()
  Theme.ApplyBoxes()
  for _, panel in ipairs(sidePanels) do panel:Layout() end
end

--- Reload: every UI reload goes through UI.Reload.

-- Reloads the UI. Right away, inside the click: the game only lets an addon reload during a real click (put
-- off even one frame, it's blocked: "Interface action failed because of an AddOn").
-- The reload is asked for first, before anything else runs: hiding a frame runs other scripts (its OnHide, a
-- tooltip closing), and the game can stop counting the click as a click after those.
-- frame (optional) = one of OUR OWN frames to hide after that (the bar or window whose button was clicked), so
-- it isn't left on screen while the game reloads. Never the confirm popup: from a UI.Confirm accept, call
-- UI.Reload() with nothing (the popup hides after the accept has run, so the reload is already asked for).
-- After the reload is asked for, whoever wanted to know runs (the Suite: which settings page to open again).
-- prepare (optional) = work that has to be in the reload but may show or hide frames on its way (queueing a resync's
-- group changes redraws the Group Picker's foot): it runs right after the reload is asked for and before the
-- listeners, never before (a footer that hid itself first got the reload blocked in the game). The game
-- reloads once this click's code is done, so whatever it saves is in the reload.
-- whoever asked to hear of a reload (UI.OnReload); made as the file loads, so nothing new is made inside the click
local reloadListeners = Core.Listeners.New(nil, "getting ready for the reload")

---@param frame Frame|nil
---@param prepare fun()|nil
function UI.Reload(frame, prepare)
  ReloadUI()
  if prepare then
    Core.SafeCall(nil, "getting the reload's changes ready", prepare)
  end

  reloadListeners.Tell()
  if frame and frame.Hide then
    frame:Hide()
  end
end

-- Whoever needs to save something just before one of our reloads (runs after the reload is asked for, so the
-- click still counts; saved settings are written when the reload happens)
---@param fn fun()
function UI.OnReload(fn)
  reloadListeners.Add(fn)
end
