--[[
  A window's chrome: the parts every window of ours places the same way (ui-design.md, "Window anatomy").
  No window places them itself, and test_layout checks that.
]]

local _, ns = ...
local Core = ns.Core
local Theme = Core.Theme
local UI = Core.UI
local SIZE = Theme.SIZE

--- Settings

UI.WINDOW_BODY_TOP = SIZE.windowTitle -- a window's first row starts right under its title strip
local STRIP_BUTTON_TOP = (SIZE.windowTitle - SIZE.button) / 2 -- the X and the gear, centered in the strip
local GRIP_ROOM = SIZE.icon -- kept clear by a footer's right button, for the resize grip
-- The pulse around Sync: how far past the button, how faint and how bright it gets, and seconds for one fade
local SYNC_GLOW_SPREAD, SYNC_GLOW_MIN_ALPHA, SYNC_GLOW_MAX_ALPHA, SYNC_GLOW_SECONDS = 3, 0.05, 0.6, 1.2

--- Title strip and popups

--- Add the gear left of the X, and get the room it takes of the strip with its gap
local function AddTitleGear(window, gearOptions, module)
  local buttonOptions = {}
  for key, value in pairs(gearOptions) do buttonOptions[key] = value end
  buttonOptions.module, buttonOptions.height = buttonOptions.module or module, SIZE.button

  window.settings = UI.CreateSettingsButton(window, buttonOptions.target or "roboTools", buttonOptions)
  window.settings:SetPoint("RIGHT", window.close, "LEFT", -SIZE.gap, 0)
  return SIZE.gap + (tonumber(window.settings:GetWidth()) or SIZE.button)
end

--[[
  Add a window's title strip, its close X, its name and its gear
  options.title, options.titleRole: its name, and the text role when it isn't windowName
  options.ownTitle: true when the window puts a title of its own in the strip
  options.onClose(): runs on the X, or nil to hide the window
  options.gear: UI.CreateSettingsButton's options and target ("roboTools" or "tsm"), or nil for no gear
  options.module, options.context: for error messages
]]
---@param window Frame
---@param options table
---@return Frame window
function UI.AddWindowChrome(window, options)
  local module = options.module
  window.titleStrip = CreateFrame("Frame", nil, window) -- takes no mouse, so a drag on it moves the window
  window.titleStrip:SetPoint("TOPLEFT", window, "TOPLEFT", 0, 0)
  window.titleStrip:SetPoint("TOPRIGHT", window, "TOPRIGHT", 0, 0)
  window.titleStrip:SetHeight(SIZE.windowTitle)

  window.close = UI.CreateCloseButton(window, options.onClose or function()
    window:Hide()
  end, module, options.context)
  window.close:SetPoint("TOPRIGHT", window, "TOPRIGHT", -SIZE.pad, -STRIP_BUTTON_TOP)

  local buttonsRoom = SIZE.pad + SIZE.button -- what the buttons take of the strip's right end
  if options.gear then
    buttonsRoom = buttonsRoom + AddTitleGear(window, options.gear, module)
  end

  if not options.ownTitle then
    window.title =
      Theme.StyleText(window:CreateFontString(nil, "ARTWORK", "GameFontNormal"), options.titleRole or "windowName")
    -- The same room on both sides, so the name sits in the window's middle
    UI.PlaceWindowTitle(window.title, window, buttonsRoom, buttonsRoom)
    window.title:SetText(options.title or "")
  end

  return window
end

--- Place something at the left end of a window's title strip
---@param region Region
---@param window Frame
function UI.PlaceStripLeft(region, window)
  region:ClearAllPoints()
  region:SetPoint("LEFT", window, "TOPLEFT", SIZE.edge, -SIZE.windowTitle / 2)
end

--- Add a popup's close X in its top-right corner
---@param popup Frame
---@param onClose fun()
---@param module RoboTools.Module|nil
---@param context string|nil
---@return Button
function UI.AddPopupCloseButton(popup, onClose, module, context)
  local close = UI.CreateCloseButton(popup, onClose, module, context)
  close:SetPoint("TOPRIGHT", popup, "TOPRIGHT", -SIZE.pad, -SIZE.pad)
  popup.close = close
  return close
end

--[[
  Place a footer's buttons: the main one left, the other right. options.edge is the room around them,
  and options.grip leaves room for the resize grip
]]
---@param frame Frame
---@param mainButton Button|nil
---@param otherButton Button|nil
---@param options table|nil
function UI.PlaceFooterRow(frame, mainButton, otherButton, options)
  options = options or {}
  local edge = options.edge or SIZE.edge

  if mainButton then
    mainButton:ClearAllPoints()
    mainButton:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", edge, edge)
  end

  if otherButton then
    otherButton:ClearAllPoints()
    local rightRoom = edge
    if options.grip then
      rightRoom = edge + GRIP_ROOM
    end

    otherButton:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -rightRoom, edge)
  end
end

--- Get the width of a footer's two buttons when they share the row evenly
---@param width number the frame's width
---@param edge number|nil the footer's edge (default SIZE.edge)
---@return number
function UI.GetFooterButtonWidth(width, edge)
  edge = edge or SIZE.edge
  return (width - 2 * edge - SIZE.section) / 2
end

--- The Sync footer: the changes that wait, with Sync and Cancel. Its words come from Core.Sync.GetFooterState

--- Add a gold pulse behind Sync while the footer shows, so a waiting reload isn't missed
local function AddSyncPulse(frame)
  local glow = frame:CreateTexture(nil, "BORDER")
  glow:SetPoint("TOPLEFT", frame.confirm, "TOPLEFT", -SYNC_GLOW_SPREAD, SYNC_GLOW_SPREAD)
  glow:SetPoint("BOTTOMRIGHT", frame.confirm, "BOTTOMRIGHT", SYNC_GLOW_SPREAD, -SYNC_GLOW_SPREAD)
  local function PaintGlow() glow:SetColorTexture(Theme.GetColor("accent")) end

  PaintGlow()
  Theme.OnRefresh(PaintGlow)
  frame.glow = glow

  local pulse = UI.AddPulse(glow, SYNC_GLOW_MIN_ALPHA, SYNC_GLOW_MAX_ALPHA, SYNC_GLOW_SECONDS, "IN_OUT")
  if not pulse then
    return
  end

  frame.pulse = pulse
  frame:HookScript("OnShow", function() pulse:Play() end)
  frame:HookScript("OnHide", function() pulse:Stop() end)
end

--- Build the Sync button's hover: what Sync does, then the waiting changes
local function BuildSyncTip()
  local lines, state = { Core.Config.SYNC_TIP }, Core.Sync.GetFooterState()
  for _, line in ipairs(state and state.lines or {}) do
    lines[#lines + 1] = line
  end

  return table.concat(lines, "\n")
end

--- Get what Cancel says on hover: what it does, or why it's grayed out
local function GetCancelTip()
  local state = Core.Sync.GetFooterState()
  return state and state.whyNoCancel and state.whyNoCancel() or Core.Config.CANCEL_TIP
end

--- Add Sync and Cancel. Sync's click does nothing before the reload: showing or hiding anything first blocks it
local function AddSyncButtons(frame, options)
  local module = options.module
  frame.confirm = UI.CreateButton(frame, options.buttonWidth, options.buttonHeight)
  frame.confirm:SetText("Sync")
  frame.confirm:SetScript(
    "OnClick",
    Core.Guard(module, "syncing TSM and RoboTools", function()
      Core.Sync.RunSync()
    end)
  )

  UI.AddTip(
    frame.confirm,
    { kind = "preview", module = module, context = "previewing the waiting changes", text = BuildSyncTip }
  )

  frame.cancel = UI.CreateButton(frame, options.buttonWidth, options.buttonHeight)
  frame.cancel:SetText("Cancel")
  frame.cancel:SetScript(
    "OnClick",
    Core.Guard(module, "cancelling the waiting changes", function()
      Core.Sync.Cancel()
      if options.onCancel then
        options.onCancel()
      end
    end)
  )

  -- The game gives a grayed out button no hover without this
  frame.cancel:SetMotionScriptsWhileDisabled(true)
  UI.AddTip(frame.cancel, { text = GetCancelTip, module = module })
end

--- Build the label's text: the title, then a line for each kind of change
local function BuildFooterText(state)
  local lines = { state.title }
  for _, line in ipairs(state.lines) do lines[#lines + 1] = line end
  return table.concat(lines, "\n")
end

--- Add the label over the foot's buttons
local function AddFooterLabel(frame, options)
  frame.label = Theme.StyleText(frame:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "title")
  frame.label:SetPoint("TOP", frame, "TOP", 0, -options.edge)
  frame.label:SetWidth(options.width - 2 * options.edge)
  frame.label:SetJustifyH("LEFT")
end

--- Place Sync and Cancel, or the only one there is alone in the middle
local function PlaceSyncButtons(frame, isFoot, edge, hasCancel, canSync)
  frame.confirm:ClearAllPoints()
  frame.cancel:ClearAllPoints()

  if hasCancel and canSync then
    if isFoot then
      UI.PlaceFooterRow(frame, frame.confirm, frame.cancel, { edge = edge })
      return
    end

    frame.confirm:SetPoint("RIGHT", frame, "CENTER", -SIZE.gap, 0)
    frame.cancel:SetPoint("LEFT", frame, "CENTER", SIZE.gap, 0)
    return
  end

  local onlyButton = canSync and frame.confirm or frame.cancel
  if isFoot then
    onlyButton:SetPoint("BOTTOM", frame, "BOTTOM", 0, edge)
  else
    onlyButton:SetPoint("CENTER", frame, "CENTER", 0, 0)
  end
end

--- Show the kept state in the footer. True when it was shown, hidden or resized
local function RefreshSyncFooter(frame, options, isFoot)
  local state = Core.Sync.GetFooterState()
  local isShown = state ~= nil and (not options.showIf or options.showIf() ~= false)
  local heightBefore, wasShown = frame:GetHeight(), frame:IsShown() and true or false

  if isFoot and state then
    frame.label:SetText(BuildFooterText(state))
    local labelHeight = tonumber(frame.label:GetStringHeight()) or 0
    frame:SetHeight(math.max(options.height, labelHeight + options.height - options.lineHeight))
  end

  local canSync = isShown and state.canSync == true
  -- Before the frame shows, since that starts the pulse on it
  frame.glow:SetShown(canSync or not isShown)
  frame:SetShown(isShown)
  if canSync and frame.isGlowHidden and frame.pulse then
    frame.pulse:Play()
  end

  frame.isGlowHidden = isShown and not canSync

  frame.confirm:SetShown(canSync)
  local canCancel = isShown and state.canCancel == true
  local hasCancel = canCancel or (isShown and state.whyNoCancel ~= nil)
  frame.cancel:SetShown(hasCancel)
  frame.cancel:SetEnabled(canCancel)
  UI.RefreshTip(frame.cancel)
  if isShown then
    PlaceSyncButtons(frame, isFoot, options.edge, hasCancel, canSync)
  end

  return isShown ~= wasShown or heightBefore ~= frame:GetHeight()
end

--[[
  Build the Sync footer in a frame the module has placed. The module calls frame.Refresh() when that place opens or
  shuts.
  options.layout: "foot" (a label over the buttons, the groups sidebar) or "row" (the buttons alone, RT Bags)
  options.width, options.height, options.edge, options.lineHeight: the foot's sizes. height is with a label of one line
  options.buttonWidth, options.buttonHeight: the buttons' sizes. The foot works out its own buttonWidth
  options.showIf(): false while the place is taken
  options.onCancel(), options.onResize(): run after a Cancel, and after the frame is shown, hidden or resized
  options.module: for error messages
]]
---@param frame Frame
---@param options table
---@return Frame frame
function UI.CreateSyncFooter(frame, options)
  local isFoot = options.layout == "foot"
  if isFoot then
    options.buttonWidth = UI.GetFooterButtonWidth(options.width, options.edge)
    AddFooterLabel(frame, options)
  end

  AddSyncButtons(frame, options)
  PlaceSyncButtons(frame, isFoot, options.edge, true, true)
  AddSyncPulse(frame)

  local isBuilt = false -- no onResize for the first draw: the module doesn't have its frame back yet
  function frame.Refresh()
    local isResized = RefreshSyncFooter(frame, options, isFoot)
    if isBuilt and options.onResize and isResized then
      options.onResize()
    end
  end

  Core.Sync.OnFooterChanged(frame.Refresh)
  frame.Refresh()
  isBuilt = true
  return frame
end
