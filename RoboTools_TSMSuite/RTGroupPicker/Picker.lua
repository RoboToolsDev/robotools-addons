--[[
  RT Group Picker: the waiting changes in the sidebar's footer, and what this file shares with the sidebar.
  The module's UI files ask its logic files and the core for what they show and change, and never touch TSM.
  In load order: this one, Properties.lua (the Properties window), Locate.lua (the row that glows for the bag item under
  the mouse), Sidebar.lua (the sidebar and the start-up).
]]

local _, ns = ...
local Core, M = ns.Core, ns.RTGroupPicker
local UI, Theme = Core.UI, Core.Theme
local SIZE = Theme.SIZE

--[[
  Waiting changes: the core's Sync footer (UI.SyncFooter), up while RoboTools' own edits wait or one of its groups needs
  repairing. It shows in one place: the sidebar's foot while that's open, else RT Bags' bottom row. With the bags closed
  it doesn't show at all. This module only places it (Sidebar.lua).
]]

--[[
  Shared with Sidebar.lua as fields of the module:
  M.panel: the sidebar beside the bags, a UI.SidePanel
  M.dockTarget: the window it docks on, RT Bags' while that's open, or nil
  M.RefreshOpenPanel(): shows its groups and item again, while it's open
]]

local FOOT_WIDTH, FOOT_HEIGHT = SIZE.panel, 62 -- the height is for a one-line label
local FOOT_EDGE = SIZE.pad -- the footer's edge to its label and buttons
local FOOT_LABEL_LINE = 14 -- every line of the label past the first makes the footer this much taller

--- Write "2 TSM group moves waiting" for chat, or "changes" once anything but an item's move is among them
local function WaitingText(count)
  local what = M.PendingCount() < count and "change" or "move"
  return ("%d TSM group %s%s waiting"):format(count, what, count == 1 and "" or "s")
end

--- Put the Sync footer in the sidebar's foot. onResize lays the sidebar out again
local function AddWaitingControls(frame, onResize)
  UI.SyncFooter(frame, {
    module = M,
    layout = "foot",
    width = FOOT_WIDTH,
    height = FOOT_HEIGHT,
    edge = FOOT_EDGE,
    lineHeight = FOOT_LABEL_LINE,
    onResize = onResize,

    --- The cancelled new groups leave the tree, and an item shows its old group
    onCancel = function() M.RefreshOpenPanel() end,
  })
end

--- Check whether the sidebar is open beside the bags right now, so the waiting changes show in its foot
local function PanelIsOpen()
  return M.dockTarget ~= nil and not M.IsPanelCollapsed()
end

--- Check whether the sidebar goes on the bags' left: only where the screen has room for it, else it's on their right
local function OpensOnLeft()
  local dockTarget = M.dockTarget
  local left = dockTarget and tonumber(dockTarget.GetLeft and dockTarget:GetLeft())
  return left == nil or left >= SIZE.panel -- the sidebar's width
end

--- Show the open sidebar's tree again after any waiting change (the foot redraws itself)
local function RefreshWaiting()
  if M.panel then
    M.panel.RefreshTree()
  end
end

M.PendingChanged = RefreshWaiting

-- What Sidebar.lua takes from this file
M.pickerParts = {
  AddWaitingControls = AddWaitingControls,
  WaitingText = WaitingText,
  RefreshWaiting = RefreshWaiting,
  PanelIsOpen = PanelIsOpen,
  OpensOnLeft = OpensOnLeft,
  footHeight = FOOT_HEIGHT,
}
