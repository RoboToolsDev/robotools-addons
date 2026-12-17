-- RT Group Picker: what you see. The waiting changes (the sidebar's footer) and the sidebar docked beside RT Bags
-- (your groups, drag an item onto one). Everything it shows and changes goes through RTGroupPicker.lua (the module's
-- logic); these files never touch TSM.
-- Files, in load order: Picker.lua (this: the footer's controls), Sidebar.lua (the sidebar, and the start-up).

local _, ns = ...
local Core, M = ns.Core, ns.RTGroupPicker
local UI, Theme = Core.UI, Core.Theme
local SIZE = Theme.SIZE

-- ============================================================================
-- Waiting changes: the footer's title, a count per kind and two buttons while RoboTools' own edits wait (or one of
-- its groups needs repairing). Sync = write them into TSM and reload; Cancel = throw them away. They show in one
-- place: the foot of the sidebar while that's open beside your bags, RT Bags' bottom row while it's shut. With the
-- bags closed they don't show at all: nothing floats on screen.
-- ============================================================================

-- What this file shares with Sidebar.lua, as fields of the module: M.panel (the sidebar beside the bags, a
-- UI.SidePanel), M.dockTarget (the window it docks on), M.RefreshOpenPanel() (shows the sidebar's groups and item again
-- when it's open), and the flag below
M.isReloading = false -- Sync was clicked: whatever closes on the way must keep the waiting moves
local FOOT_WIDTH, FOOT_HEIGHT = SIZE.panel, 62 -- the footer; its height with a one-line label
local FOOT_EDGE = SIZE.pad -- the footer's edge to its label and buttons (it's the docked sidebar's foot)
local FOOT_LABEL_LINE = 14 -- one line of the label: every line past the first makes the footer that much taller
-- The pulse around Sync: how far it reaches past the button, how faint and how bright it gets, and
-- how long one fade takes
local GLOW_SPREAD, GLOW_MIN_ALPHA, GLOW_MAX_ALPHA, GLOW_SECONDS = 3, 0.05, 0.6, 1.2

-- "2 TSM group moves waiting" ("changes" once anything but item moves is among them: a new group, a group move,
-- rename or delete, a Do Not Sell group's operations)
local function WaitingText(count)
  local what = M.PendingCount() < count and "change" or "move"
  return ("%d TSM group %s%s waiting"):format(count, what, count == 1 and "" or "s")
end

-- The label and the two buttons, Sync and Cancel, in the sidebar's foot
local function AddWaitingControls(frame)
  frame.label = Theme.Text(frame:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "title")
  frame.label:SetPoint("TOP", frame, "TOP", 0, -FOOT_EDGE)
  frame.label:SetWidth(FOOT_WIDTH - 2 * FOOT_EDGE)
  frame.label:SetJustifyH("LEFT")
  local buttonWidth = UI.FooterButtonWidth(FOOT_WIDTH, FOOT_EDGE) -- two buttons side by side
  frame.confirm = UI.Button(frame, buttonWidth)
  frame.confirm:SetText("Sync")
  frame.confirm:SetScript("OnClick", Core.Guard(M, "syncing TSM and RoboTools", function() Core.Sync.Sync() end))
  frame.cancel = UI.Button(frame, buttonWidth)
  frame.cancel:SetText("Cancel")
  UI.FooterRow(frame, frame.confirm, frame.cancel, { edge = FOOT_EDGE })
  frame.cancel:SetScript("OnClick", Core.Guard(M, "cancelling the waiting changes", function()
    Core.Sync.Cancel()
    M.RefreshOpenPanel() -- (the cancelled new groups leave the tree, the item shows its old group)
  end))
  UI.AddTip(frame.confirm, { text = Core.Config.SYNC_TIP, module = M })
  UI.AddTip(frame.cancel, { text = Core.Config.CANCEL_TIP, module = M })
  -- A slow gold pulse around Sync while the foot shows, so a waiting reload isn't missed. It only runs while the
  -- frame is shown.
  local glow = frame:CreateTexture(nil, "BORDER")
  glow:SetPoint("TOPLEFT", frame.confirm, "TOPLEFT", -GLOW_SPREAD, GLOW_SPREAD)
  glow:SetPoint("BOTTOMRIGHT", frame.confirm, "BOTTOMRIGHT", GLOW_SPREAD, -GLOW_SPREAD)
  local function PaintGlow() glow:SetColorTexture(Theme.Color("accent")) end -- (gold, like the header's flash)
  PaintGlow()
  Theme.OnRefresh(PaintGlow)
  frame.glow = glow
  local pulse = glow.CreateAnimationGroup and glow:CreateAnimationGroup()
  if pulse and pulse.CreateAnimation then
    pulse:SetLooping("BOUNCE")
    local fade = pulse:CreateAnimation("Alpha")
    fade:SetFromAlpha(GLOW_MIN_ALPHA)
    fade:SetToAlpha(GLOW_MAX_ALPHA)
    fade:SetDuration(GLOW_SECONDS)
    fade:SetSmoothing("IN_OUT")
    frame.pulse = pulse
    frame:HookScript("OnShow", function() pulse:Play() end)
    frame:HookScript("OnHide", function() pulse:Stop() end)
  end
end

-- (M.dockTarget: the window the sidebar docks on, RT Bags' while it's open; nil = none)

-- Whether the sidebar is open beside the bags right now (so the waiting moves show in its foot)
local function PanelIsOpen()
  return M.dockTarget ~= nil and not M.IsPanelCollapsed()
end

-- Which side of the bags the sidebar goes on: the left where the screen has room for it (the bags sit on the
-- right of the screen unless they were moved), else the right
local function OpensOnLeft()
  local dockTarget = M.dockTarget
  local left = dockTarget and tonumber(dockTarget.GetLeft and dockTarget:GetLeft())
  return left == nil or left >= SIZE.panel -- (the sidebar's width)
end

-- A footer frame fitted to its text: the label, then the buttons under it. line = what the footer says
-- (Core.Sync.FooterLine: the title and a count per kind), asked once by the caller; nil = the plain count. Shows the
-- Cancel button only while something waits (a repair alone has nothing to cancel).
local function FitFoot(frame, count, line)
  frame.label:SetText(line or WaitingText(count))
  local labelHeight = tonumber(frame.label:GetStringHeight()) or 0
  frame:SetHeight(math.max(FOOT_HEIGHT, labelHeight + FOOT_HEIGHT - FOOT_LABEL_LINE))
  frame.cancel:SetShown(count > 0)
end

-- The waiting changes show only with the bags: the sidebar's foot while it's open, RT Bags' bottom row while it's
-- shut. With the bags closed nothing floats on screen; they show again when the bags open.
local function RefreshWaiting()
  if M.panel then M.panel.RefreshFoot(M.WaitingCount()) end
end
M.PendingChanged = RefreshWaiting

-- What Sidebar.lua takes from this file (it lists what it uses at its top, under these names)
M.pickerParts = {
  AddWaitingControls = AddWaitingControls, WaitingText = WaitingText, RefreshWaiting = RefreshWaiting,
  FitFoot = FitFoot, PanelIsOpen = PanelIsOpen, OpensOnLeft = OpensOnLeft,
  footHeight = FOOT_HEIGHT,
}
