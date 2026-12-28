-- RT Group Picker: what you see. The waiting changes (the sidebar's footer) and the sidebar docked beside RT Bags
-- (your groups, drag an item onto one). Everything it shows and changes goes through RTGroupPicker.lua (the module's
-- logic); these files never touch TSM.
-- Files, in load order: Picker.lua (this: the footer's controls), Properties.lua (the Properties window), Locate.lua
-- (the row that glows for the bag item under the mouse), Sidebar.lua (the sidebar, and the start-up).

local _, ns = ...
local Core, M = ns.Core, ns.RTGroupPicker
local UI, Theme = Core.UI, Core.Theme
local SIZE = Theme.SIZE

-- ============================================================================
-- Waiting changes: the core's Sync footer (UI.SyncFooter: the title, a count per kind, Sync and Cancel) while
-- RoboTools' own edits wait (or one of its groups needs repairing). It shows in one place: the foot of the sidebar
-- while that's open beside your bags, RT Bags' bottom row while it's shut. With the bags closed it doesn't show at
-- all: nothing floats on screen. This module only places it (Sidebar.lua, with the sizes below).
-- ============================================================================

-- What this file shares with Sidebar.lua, as fields of the module: M.panel (the sidebar beside the bags, a
-- UI.SidePanel), M.dockTarget (the window it docks on), M.RefreshOpenPanel() (shows the sidebar's groups and item again
-- when it's open). Whether Sync asked for the reload under way is the core's (Core.Sync.IsReloading).
local FOOT_WIDTH, FOOT_HEIGHT = SIZE.panel, 62 -- the footer; its height with a one-line label
local FOOT_EDGE = SIZE.pad -- the footer's edge to its label and buttons (it's the docked sidebar's foot)
local FOOT_LABEL_LINE = 14 -- one line of the label: every line past the first makes the footer that much taller

-- "2 TSM group moves waiting" ("changes" once anything but item moves is among them: a new group, a group move,
-- rename or delete, a Do Not Sell group's operations): the bags-closed chat line
local function WaitingText(count)
  local what = M.PendingCount() < count and "change" or "move"
  return ("%d TSM group %s%s waiting"):format(count, what, count == 1 and "" or "s")
end

-- The Sync footer in the sidebar's foot (a frame Sidebar.lua made and placed); onResize lays the sidebar out again.
-- A Cancel opens the tree again: the cancelled new groups leave it, the item shows its old group.
local function AddWaitingControls(frame, onResize)
  UI.SyncFooter(frame, {
    module = M,
    layout = "foot",
    width = FOOT_WIDTH,
    height = FOOT_HEIGHT,
    edge = FOOT_EDGE,
    lineHeight = FOOT_LABEL_LINE,
    onResize = onResize,
    onCancel = function() M.RefreshOpenPanel() end,
  })
end

-- (M.dockTarget: the window the sidebar docks on, RT Bags' while it's open; nil = none)

--- Whether the sidebar is open beside the bags right now (so the waiting moves show in its foot)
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

--- Every waiting change: the open sidebar shows its tree again (its sync marks and items; the foot redraws itself)
local function RefreshWaiting()
  if M.panel then
    M.panel.RefreshTree()
  end
end

M.PendingChanged = RefreshWaiting

-- What Sidebar.lua takes from this file (it lists what it uses at its top, under these names)
M.pickerParts = {
  AddWaitingControls = AddWaitingControls,
  WaitingText = WaitingText,
  RefreshWaiting = RefreshWaiting,
  PanelIsOpen = PanelIsOpen,
  OpensOnLeft = OpensOnLeft,
  footHeight = FOOT_HEIGHT,
}
