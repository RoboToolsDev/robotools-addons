--[[
  A window's chrome: the parts every window of ours places the same way (ui-design.md, "Window anatomy").
  No window places them itself, and test_layout checks that.
]]

local _, ns = ...
local Core = ns.Core
local Theme = Core.Theme
local UI = Core.UI
local SIZE = Theme.SIZE

UI.WINDOW_BODY_TOP = SIZE.windowTitle -- a window's first row starts right under its title strip
local STRIP_BUTTON_TOP = (SIZE.windowTitle - SIZE.button) / 2 -- the X and the gear, centered in the strip
local GRIP_ROOM = SIZE.icon -- kept clear by a footer's right button, for the resize grip

--[[
  Add a window's title strip, its close X, its name and its gear
  opts.title, opts.titleRole: its name, and the text role when it isn't windowName
  opts.ownTitle: true when the window puts a title of its own in the strip
  opts.onClose(): runs on the X, or nil to hide the window
  opts.gear: UI.SettingsButton's opts and target ("roboTools" or "tsm"), or nil for no gear
  opts.module, opts.context: for error messages
]]
---@param win Frame
---@param opts table
---@return Frame win
function UI.WindowChrome(win, opts)
  local module = opts.module
  win.titleStrip = CreateFrame("Frame", nil, win) -- takes no mouse, so a drag on it moves the window
  win.titleStrip:SetPoint("TOPLEFT", win, "TOPLEFT", 0, 0)
  win.titleStrip:SetPoint("TOPRIGHT", win, "TOPRIGHT", 0, 0)
  win.titleStrip:SetHeight(SIZE.windowTitle)
  win.close = UI.CloseButton(win, opts.onClose or function()
    win:Hide()
  end, module, opts.context)

  win.close:SetPoint("TOPRIGHT", win, "TOPRIGHT", -SIZE.pad, -STRIP_BUTTON_TOP)
  local buttonsRoom = SIZE.pad + SIZE.button -- what the buttons take of the strip's right end
  if opts.gear then
    local gear = {}
    for key, value in pairs(opts.gear) do gear[key] = value end
    gear.module, gear.height = gear.module or module, SIZE.button
    win.settings = UI.SettingsButton(win, gear.target or "roboTools", gear)
    win.settings:SetPoint("RIGHT", win.close, "LEFT", -SIZE.gap, 0)
    buttonsRoom = buttonsRoom + SIZE.gap + (tonumber(win.settings:GetWidth()) or SIZE.button)
  end

  if not opts.ownTitle then
    win.title = Theme.Text(win:CreateFontString(nil, "ARTWORK", "GameFontNormal"), opts.titleRole or "windowName")
    -- The same room on both sides, so the name sits in the window's middle
    UI.PlaceWindowTitle(win.title, win, buttonsRoom, buttonsRoom)
    win.title:SetText(opts.title or "")
  end

  return win
end

--- Place something at the left end of a window's title strip
---@param region Region
---@param win Frame
function UI.PlaceStripLeft(region, win)
  region:ClearAllPoints()
  region:SetPoint("LEFT", win, "TOPLEFT", SIZE.edge, -SIZE.windowTitle / 2)
end

--- Add a popup's close X in its top-right corner
---@param popup Frame
---@param onClose fun()
---@param module RoboTools.Module|nil
---@param context string|nil
---@return Button
function UI.PopupCloseButton(popup, onClose, module, context)
  local close = UI.CloseButton(popup, onClose, module, context)
  close:SetPoint("TOPRIGHT", popup, "TOPRIGHT", -SIZE.pad, -SIZE.pad)
  popup.close = close
  return close
end

--- Place a footer's buttons, main left and other right, opts.edge in. opts.grip keeps the resize grip's corner clear
---@param frame Frame
---@param main Button|nil
---@param other Button|nil
---@param opts table|nil
function UI.FooterRow(frame, main, other, opts)
  opts = opts or {}
  local edge = opts.edge or SIZE.edge
  if main then
    main:ClearAllPoints()
    main:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", edge, edge)
  end

  if other then
    other:ClearAllPoints()
    other:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -(edge + (opts.grip and GRIP_ROOM or 0)), edge)
  end
end

--- Get the width of a footer's two buttons when they share the row evenly
---@param width number the frame's width
---@param edge number|nil the footer's edge (default SIZE.edge)
---@return number
function UI.FooterButtonWidth(width, edge)
  edge = edge or SIZE.edge
  return (width - 2 * edge - SIZE.section) / 2
end

--- The Sync footer: the changes that wait, with Sync and Cancel. Its words come from Core.Sync.FooterState

-- The pulse around Sync: how far past the button, how faint and how bright it gets, and seconds for one fade
local SYNC_GLOW_SPREAD, SYNC_GLOW_MIN_ALPHA, SYNC_GLOW_MAX_ALPHA, SYNC_GLOW_SECONDS = 3, 0.05, 0.6, 1.2

--- Add a gold pulse behind Sync while the footer shows, so a waiting reload isn't missed
local function AddSyncPulse(frame)
  local glow = frame:CreateTexture(nil, "BORDER")
  glow:SetPoint("TOPLEFT", frame.confirm, "TOPLEFT", -SYNC_GLOW_SPREAD, SYNC_GLOW_SPREAD)
  glow:SetPoint("BOTTOMRIGHT", frame.confirm, "BOTTOMRIGHT", SYNC_GLOW_SPREAD, -SYNC_GLOW_SPREAD)
  local function PaintGlow() glow:SetColorTexture(Theme.Color("accent")) end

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

--- Add Sync and Cancel. Sync's click does nothing before the reload: showing or hiding anything first blocks it
local function AddSyncButtons(frame, opts)
  local module = opts.module
  frame.confirm = UI.Button(frame, opts.buttonWidth, opts.buttonHeight)
  frame.confirm:SetText("Sync")
  frame.confirm:SetScript(
    "OnClick",
    Core.Guard(module, "syncing TSM and RoboTools", function()
      Core.Sync.Sync()
    end)
  )

  UI.AddTip(frame.confirm, {
    kind = "preview",
    module = module,
    context = "previewing the waiting changes",
    text = function()
      local lines, state = { Core.Config.SYNC_TIP }, Core.Sync.FooterState()
      for _, line in ipairs(state and state.lines or {}) do
        lines[#lines + 1] = line
      end
      return table.concat(lines, "\n")
    end,
  })

  frame.cancel = UI.Button(frame, opts.buttonWidth, opts.buttonHeight)
  frame.cancel:SetText("Cancel")
  frame.cancel:SetScript(
    "OnClick",
    Core.Guard(module, "cancelling the waiting changes", function()
      Core.Sync.Cancel()
      if opts.onCancel then
        opts.onCancel()
      end
    end)
  )

  UI.AddTip(frame.cancel, { text = Core.Config.CANCEL_TIP, module = module })
end

--- Get the label's text: the title, then a line for each kind of change
local function FooterText(state)
  local text = { state.title }
  for _, line in ipairs(state.lines) do text[#text + 1] = line end
  return table.concat(text, "\n")
end

--[[
  Build the Sync footer in a frame the module has placed. The module calls frame.Draw() when that place opens or shuts
  opts.layout: "foot" (a label over the buttons, the groups sidebar) or "row" (the buttons alone, RT Bags)
  opts.width, opts.height, opts.edge, opts.lineHeight: the foot's sizes. height is with a label of one line
  opts.buttonWidth, opts.buttonHeight: the buttons' sizes. The foot works out its own buttonWidth
  opts.showIf(): false while the place is taken
  opts.onCancel(), opts.onResize(): run after a Cancel, and after the frame is shown, hidden or resized
  opts.module: for error messages
]]
---@param frame Frame
---@param opts table
---@return Frame frame
function UI.SyncFooter(frame, opts)
  local isFoot = opts.layout == "foot"
  if isFoot then
    opts.buttonWidth = UI.FooterButtonWidth(opts.width, opts.edge)
    frame.label = Theme.Text(frame:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "title")
    frame.label:SetPoint("TOP", frame, "TOP", 0, -opts.edge)
    frame.label:SetWidth(opts.width - 2 * opts.edge)
    frame.label:SetJustifyH("LEFT")
  end

  AddSyncButtons(frame, opts)
  --- Place Sync and Cancel, or Sync alone in the middle when there is nothing of the player's to cancel
  local function PlaceButtons(withCancel)
    frame.confirm:ClearAllPoints()

    if isFoot and withCancel then
      UI.FooterRow(frame, frame.confirm, frame.cancel, { edge = opts.edge })
    elseif isFoot then
      frame.confirm:SetPoint("BOTTOM", frame, "BOTTOM", 0, opts.edge)
    elseif withCancel then
      frame.confirm:SetPoint("RIGHT", frame, "CENTER", -SIZE.gap, 0)
      frame.cancel:ClearAllPoints()
      frame.cancel:SetPoint("LEFT", frame, "CENTER", SIZE.gap, 0)
    else
      frame.confirm:SetPoint("CENTER", frame, "CENTER", 0, 0)
    end
  end

  PlaceButtons(true)
  AddSyncPulse(frame)
  local built = false -- no onResize for the first draw: the module doesn't have its frame back yet
  function frame.Draw()
    local state = Core.Sync.FooterState()
    local shown = state ~= nil and (not opts.showIf or opts.showIf() ~= false)
    local heightBefore, shownBefore = frame:GetHeight(), frame:IsShown() and true or false

    if isFoot and state then
      frame.label:SetText(FooterText(state))
      local labelHeight = tonumber(frame.label:GetStringHeight()) or 0
      frame:SetHeight(math.max(opts.height, labelHeight + opts.height - opts.lineHeight))
    end

    frame:SetShown(shown)
    frame.confirm:SetShown(shown)
    frame.cancel:SetShown(shown and state.canCancel == true)
    if shown then
      PlaceButtons(state.canCancel == true)
    end

    if built and opts.onResize and (shown ~= shownBefore or heightBefore ~= frame:GetHeight()) then
      opts.onResize()
    end
  end

  Core.Sync.OnFooterChanged(frame.Draw)
  frame.Draw()
  built = true
  return frame
end
