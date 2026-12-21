-- RoboToolsCore, front end: a window's chrome, the parts every window of ours places the same way (UI widgets, part
-- of UI.lua). The look's home is docs/brief/ui-design.md, "Window anatomy".
--
-- A standalone window: the title strip across its top (SIZE.windowTitle tall, where it's dragged from), its name
-- centered in it, the close X centered in the strip SIZE.pad from the right edge, and the gear SIZE.gap left of the
-- X. Its first row (a search box, a hint line) starts right under the strip, at UI.WINDOW_BODY_TOP; its sides are
-- SIZE.edge in. A popup (a confirm, the text popup) is a message, not a window: no strip, its title top-left and
-- its X in the top-right corner, SIZE.pad in. A footer row has the main action on the left and the other button on
-- the right, clear of the resize grip's corner. No window places these parts itself; test_layout checks.

local _, ns = ...
local Core = ns.Core
local Theme = Core.Theme
local UI = Core.UI
local SIZE = Theme.SIZE

UI.WINDOW_BODY_TOP = SIZE.windowTitle -- a window's first row starts this far down, right under its strip
local STRIP_BUTTON_TOP = (SIZE.windowTitle - SIZE.button) / 2 -- the X and the gear, centered in the strip
local GRIP_ROOM = SIZE.icon -- the resize grip's corner, kept clear by a footer's right button

-- The chrome of a standalone window. opts = {
--   title = its name (windowName, centered; set it later with win.title:SetText), titleRole = another text role
--     for it (Properties: popupTitle, gold like a header; kitchen T62, N39),
--   ownTitle = true when the window puts its own title in the strip's left end (UI.PlaceStripLeft), no name here,
--   onClose = fn() (default: hide the window), module = M, context = what closing does, in plain words,
--   gear = the settings button's opts (UI.SettingsButton, plus target = "roboTools" or "tsm") or nil = none }.
-- Makes win.titleStrip, win.close, win.settings (with a gear) and win.title (unless ownTitle).
---@param win Frame
---@param opts table
---@return Frame win
function UI.WindowChrome(win, opts)
  local module = opts.module
  win.titleStrip = CreateFrame("Frame", nil, win) -- (no mouse of its own: a drag on it moves the window)
  win.titleStrip:SetPoint("TOPLEFT", win, "TOPLEFT", 0, 0)
  win.titleStrip:SetPoint("TOPRIGHT", win, "TOPRIGHT", 0, 0)
  win.titleStrip:SetHeight(SIZE.windowTitle)
  win.close = UI.CloseButton(win, opts.onClose or function() win:Hide() end, module, opts.context)
  win.close:SetPoint("TOPRIGHT", win, "TOPRIGHT", -SIZE.pad, -STRIP_BUTTON_TOP)
  local buttonsRoom = SIZE.pad + SIZE.button -- the strip's right end the buttons take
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
    -- (the same room both sides, so the name sits in the window's middle)
    UI.PlaceWindowTitle(win.title, win, buttonsRoom, buttonsRoom)
    win.title:SetText(opts.title or "")
  end
  return win
end

-- Puts something at the left end of a window's title strip (the Group Picker's item icon), SIZE.edge in, on the
-- strip's middle line
---@param region Region
---@param win Frame
function UI.PlaceStripLeft(region, win)
  region:ClearAllPoints()
  region:SetPoint("LEFT", win, "TOPLEFT", SIZE.edge, -SIZE.windowTitle / 2)
end

-- A popup's close X, in its top-right corner, SIZE.pad in (a popup's title sits top-left, SIZE.edge in). onClose()
-- runs on a click; module and context name it in error messages.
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

-- A footer row: main (Sync, Apply, OK) in the bottom-left corner, other (Cancel) in the bottom-right, both edge in
-- from the sides and the bottom (default SIZE.edge; a docked panel's SIZE.pad). opts.grip = true keeps the resize
-- grip's corner clear. Either button may be nil.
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

-- How wide each of a footer's two buttons is when they share the row evenly: frame width less the edges and a gap
---@param width number the frame's width
---@param edge number|nil the footer's edge (default SIZE.edge)
---@return number
function UI.FooterButtonWidth(width, edge)
  edge = edge or SIZE.edge
  return (width - 2 * edge - SIZE.section) / 2
end

-- ============================================================================
-- The Sync footer: "Changes wait for Sync.", a count per kind, Sync and Cancel. One widget; the RT
-- Group Picker's sidebar places it in its foot, RT Bags in the middle of its bottom row (while the sidebar is shut).
-- What it says comes from Core.Sync.FooterState, worked out once per redraw for every footer.
-- ============================================================================

-- The gold pulse around Sync while the footer shows, so a waiting reload isn't missed: how far it reaches past the
-- button, how faint and how bright it gets, how long one fade takes
local SYNC_GLOW_SPREAD, SYNC_GLOW_MIN_ALPHA, SYNC_GLOW_MAX_ALPHA, SYNC_GLOW_SECONDS = 3, 0.05, 0.6, 1.2

-- The pulse: a gold square behind Sync that fades in and out while the footer's frame is shown
local function AddSyncPulse(frame)
  local glow = frame:CreateTexture(nil, "BORDER")
  glow:SetPoint("TOPLEFT", frame.confirm, "TOPLEFT", -SYNC_GLOW_SPREAD, SYNC_GLOW_SPREAD)
  glow:SetPoint("BOTTOMRIGHT", frame.confirm, "BOTTOMRIGHT", SYNC_GLOW_SPREAD, -SYNC_GLOW_SPREAD)
  local function PaintGlow() glow:SetColorTexture(Theme.Color("accent")) end -- (gold, like the header's flash)
  PaintGlow()
  Theme.OnRefresh(PaintGlow)
  frame.glow = glow
  local pulse = glow.CreateAnimationGroup and glow:CreateAnimationGroup()
  if not (pulse and pulse.CreateAnimation) then return end
  pulse:SetLooping("BOUNCE")
  local fade = pulse:CreateAnimation("Alpha")
  fade:SetFromAlpha(SYNC_GLOW_MIN_ALPHA)
  fade:SetToAlpha(SYNC_GLOW_MAX_ALPHA)
  fade:SetDuration(SYNC_GLOW_SECONDS)
  fade:SetSmoothing("IN_OUT")
  frame.pulse = pulse
  frame:HookScript("OnShow", function() pulse:Play() end)
  frame:HookScript("OnHide", function() pulse:Stop() end)
end

-- Sync and Cancel with their clicks and hovers. Sync's click is the guard and Core.Sync.Sync, nothing else: the
-- reload has to be asked for before anything is shown or hidden in the click (addon-code.md, ReloadUI). Its hover,
-- the same in both places, is a preview: what Sync does, then the waiting changes, one line per kind.
local function AddSyncButtons(frame, opts)
  local module = opts.module
  frame.confirm = UI.Button(frame, opts.buttonWidth, opts.buttonHeight)
  frame.confirm:SetText("Sync")
  frame.confirm:SetScript("OnClick", Core.Guard(module, "syncing TSM and RoboTools", function() Core.Sync.Sync() end))
  UI.AddTip(frame.confirm, { kind = "preview", module = module, context = "previewing the waiting changes",
    text = function()
      local lines, state = { Core.Config.SYNC_TIP }, Core.Sync.FooterState()
      for _, line in ipairs(state and state.lines or {}) do lines[#lines + 1] = line end
      return table.concat(lines, "\n")
    end })
  frame.cancel = UI.Button(frame, opts.buttonWidth, opts.buttonHeight)
  frame.cancel:SetText("Cancel")
  frame.cancel:SetScript("OnClick", Core.Guard(module, "cancelling the waiting changes", function()
    Core.Sync.Cancel()
    if opts.onCancel then opts.onCancel() end
  end))
  UI.AddTip(frame.cancel, { text = Core.Config.CANCEL_TIP, module = module })
end

-- The text the foot's label shows: the title, then one line per kind
local function FooterText(state)
  local text = { state.title }
  for _, line in ipairs(state.lines) do text[#text + 1] = line end
  return table.concat(text, "\n")
end

-- The Sync footer, built into `frame`, which the module has placed; the widget shows and hides it. opts = {
--   module = M (whose name the clicks' error lines carry),
--   layout = "foot" (the sidebar's: the label, then Sync and Cancel under it in a footer row, the frame's height
--     fitted to the label) or "row" (RT Bags': Sync and Cancel side by side in the middle of the frame, no label),
--   width, height, edge, lineHeight = the foot's width, its height with a one-line label, its edge, one label line,
--   buttonWidth, buttonHeight = the row's buttons (the foot's share its width evenly),
--   showIf = fn() -> false while the place is taken (RT Bags' row while the sidebar is open),
--   onCancel = fn() after a Cancel, onResize = fn() after the frame was shown, hidden or resized }.
-- Gives frame.confirm, frame.cancel, frame.label (foot), frame.glow, frame.pulse, and frame.Draw() (draws it from the
-- kept state, no new ask: the module calls it when its place opens or shuts).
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
  -- Sync and Cancel as a pair (the foot's share its row, the row's sit either side of its middle), or Sync alone in
  -- the middle when there is nothing of the player's to cancel (a repair alone)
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
  local built = false -- (the first draw is part of the build: no onResize before the module has its frame back)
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
    if shown then PlaceButtons(state.canCancel == true) end
    if built and opts.onResize and (shown ~= shownBefore or heightBefore ~= frame:GetHeight()) then
      opts.onResize()
    end
  end
  Core.Sync.OnFooterChanged(frame.Draw)
  frame.Draw()
  built = true
  return frame
end
