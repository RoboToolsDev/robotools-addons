-- RT Group Picker: the sidebar beside the bags. Picker.lua has its footer

local _, ns = ...
local Core, M = ns.Core, ns.RTGroupPicker
local UI, Theme = Core.UI, Core.Theme
local SIZE = Theme.SIZE
local pickerParts = M.pickerParts
local AddSyncFooter, BuildCountText = pickerParts.AddSyncFooter, pickerParts.BuildCountText
local RefreshPanelTree = pickerParts.RefreshPanelTree
local IsPanelOpen, ShouldOpenOnLeft = pickerParts.IsPanelOpen, pickerParts.ShouldOpenOnLeft
local FOOT_HEIGHT = pickerParts.footHeight

--[[
  The sidebar docks on RT Bags' window through the core (UI.OnDockWindow), so the two modules never call each other.
  panel.selected is the marked group, panel.selectedItem the marked item's string: at most one of the two.
]]

local DOCK_NAME = "bags" -- the window it docks on
local PANEL_WIDTH = SIZE.windows.groupsSidebar.width
local PANEL_EDGE = SIZE.pad -- the sidebar's edge to what's in it
local OPEN_LEVELS = 0 -- how many levels of groups start open

-- Right under the title strip, level with the bags' search row
local PANEL_TREE_TOP = SIZE.windowTitle

-- Its height until the window it's docked on says its own
local PANEL_START_HEIGHT = SIZE.windows.groupsSidebar.height

local PANEL_TITLE, PANEL_HINT = "Group Picker", "Drag an item onto a group."

local SYNC_WAITS = "A Sync is still waiting: open your bags and click Sync."

-- Popups: one asks for a name (Esc closes windows by name), one asks before a group is deleted
local TEXT_POPUP_NAME = "RoboTools_RTGroupPickerTextPopup"
local DELETE_CONFIRM_NAME = "ROBOTOOLS_RTGROUPPICKER_DELETE_FOLDER"

-- Beside shorter bags it keeps this height
local PANEL_MIN_HEIGHT = SIZE.windows.groupsSidebar.minHeight

-- Also M.panel, for Picker.lua and Locate.lua
local panel

--- Check whether the sidebar is shut, as it is until the player opens it
function M.IsPanelCollapsed()
  return M.db.global.panelCollapsed ~= false
end

--- Get the sidebar's window, once the sidebar is made
local function GetPanelWindow()
  return panel and panel.window
end

--- Ask for one line of text in the core's small popup
local function AskText(title, text, onAccept)
  if not M.textPopup then
    M.textPopup = UI.CreateTextPopup(TEXT_POPUP_NAME, {
      module = M,
      context = "taking a name typed in the sidebar",
      window = GetPanelWindow,
    })
  end

  M.textPopup:Ask(title, text, onAccept)
end

--- Ask for a new group's name, and make it inside parent
local function AskNewGroup(parent)
  local title = parent == "" and "New group at the top level" or ("New group inside %s"):format(M.FormatPath(parent))
  AskText(title, M.GetNewGroupName(parent), function(name)
    M.CreateNewGroup(name, parent)
  end)
end

--- Fit the tree between the title strip and the footer
local function LayoutPanel()
  local height = tonumber(panel.window.GetHeight and panel.window:GetHeight()) or 0
  if height <= 0 then
    height = PANEL_START_HEIGHT
  end

  local footRoom = 0
  if panel.foot:IsShown() then
    footRoom = tonumber(panel.foot:GetHeight()) or FOOT_HEIGHT
  end

  panel.tree:ResizeTree(PANEL_WIDTH - 2 * PANEL_EDGE, height - PANEL_TREE_TOP - footRoom - 2 * PANEL_EDGE)
end

--- Folds and eyes

--- Open every group above path, and path's own with shouldOpenPath
local function OpenBranch(path, shouldOpenPath)
  if not path or path == "" then
    return
  end

  for _, parent in ipairs(M.GetGroupsAbove(path)) do
    if panel.tree.collapsed[parent] then
      panel.tree:SetFolded(parent, false)
    end
  end

  if shouldOpenPath and panel.tree.collapsed[path] then
    panel.tree:SetFolded(path, false)
  end
end

--- Read the fold of every group in a branch. Read before a move, since CarryFolds puts them on the new paths after it
local function GetFolds(from)
  local folds, keptFolds = UI.folds, {}
  if not folds then
    return keptFolds
  end

  for _, path in ipairs(M.GetGroupsUnder(from)) do
    keptFolds[path] = Core.RunSafely(folds.module, "reading a group's fold", folds.isFolded, path)
  end

  return keptFolds
end

--- Put the folds GetFolds read on the groups' new paths
local function CarryFolds(keptFolds, from, newPath)
  local folds = UI.folds
  if not folds then
    return
  end

  for path, isFolded in pairs(keptFolds) do
    if isFolded ~= nil then
      local movedPath = M.GetPathAfterMove(path, from, newPath)
      Core.RunSafely(folds.module, "keeping a moved group's fold", folds.setFolded, movedPath, isFolded)
    end
  end
end

--- Read the eye of every group in a branch. Read before a move, since CarryEyes puts them on the new paths after it
local function GetEyes(from)
  local toggle = UI.groupToggle
  local eyes = {}
  if not toggle then
    return eyes
  end

  for _, path in ipairs(M.GetGroupsUnder(from)) do
    eyes[path] = Core.RunSafely(toggle.module, "checking a group's switch", toggle.isOn, path) and true or false
  end

  return eyes
end

--- Switch a group's eye back to how it was, when it isn't
local function RestoreEye(toggle, path, wasOn)
  local isOn = toggle.isOn(path) and true or false
  if isOn ~= wasOn then
    toggle.set(path, wasOn)
  end
end

--- Put the eyes GetEyes read on the groups' new paths
local function CarryEyes(eyes, from, newPath)
  local toggle = UI.groupToggle
  for path, wasOn in pairs(eyes) do
    local movedPath = M.GetPathAfterMove(path, from, newPath)
    Core.RunSafely(toggle.module, "keeping a moved group's switch", RestoreEye, toggle, movedPath, wasOn)
  end
end

--- Copy a table keyed by group path, with every key put on its new path
local function CopyOnNewPaths(valuesByPath, getNewPath)
  local movedValues = {}
  for path, value in pairs(valuesByPath) do
    movedValues[getNewPath(path)] = value
  end

  return movedValues
end

--- Moving items and groups

--- Read the groups and their items again, with path's branch open
local function ReloadTree(path)
  OpenBranch(path, true)
  panel.tree.current = panel.selected
  panel.tree:Reload()
end

--- Mark an item's row in gold, and no group
local function SelectItem(itemString, link)
  panel.selected, panel.selectedItem = nil, itemString

  UI.SetPickedItem(link)
end

--- Show the item's row where it is now, marked and glowing
local function ShowChangedItem(itemString, link)
  SelectItem(itemString, link)
  ReloadTree(M.GetCurrentGroup(itemString))
  M.LocateMoved(itemString)
end

--- Move an item to path (nil: out of its group) and show where it landed
local function MoveItemFromPanel(itemString, link, path)
  if not itemString then
    return
  end

  -- It's in no group already. Chat says that, and its row still gets marked below
  if path == nil and M.GetCurrentGroup(itemString) == nil then
    M:Print(M.NO_GROUP_LINE:format(link or itemString))
  end

  local _, isRefused = M.AssignItem(itemString, path, link)

  -- It stays where it was, and chat said why
  if isRefused then
    return
  end

  ShowChangedItem(itemString, link)
end

--- Get the link a row's item goes by, or its item string while the game hasn't loaded it
local function GetItemRowLink(node)
  return node.link or node.itemString
end

--- Keep the marked group and the open Properties on their groups after a rename or a move
local function FollowGroups(getNewPath)
  if panel.selected then
    panel.selected = getNewPath(panel.selected)
  end
  M.MovePropertiesGroup(getNewPath)
end

--- Move a group into another at the reload, with its folds and eyes, and show where it went
local function MoveGroupFromPanel(from, toParent)
  local eyes = GetEyes(from)

  -- panel.tree:Open works out every fold again, so what's shut now is kept and put back after it
  local shutPaths = {}
  for path, isShut in pairs(panel.tree.collapsed) do
    shutPaths[path] = isShut
  end

  local folds = GetFolds(from)

  -- Chat says why when it can't
  local newPath = M.MoveGroupInto(from, toParent)
  if not newPath then
    return
  end

  local function GetNewPath(path)
    return M.GetPathAfterMove(path, from, newPath)
  end

  CarryFolds(folds, from, newPath)
  CarryEyes(eyes, from, newPath)
  FollowGroups(GetNewPath)
  panel.tree:Open(newPath)
  panel.tree.collapsed = CopyOnNewPaths(shutPaths, GetNewPath)

  OpenBranch(newPath)
  panel.tree:SetCurrent(panel.selected)
  LayoutPanel()
end

--- Put a group right above or below one beside it. The groups that take a new number keep their folds
local function PlaceGroupFromPanel(from, besidePath, isBelow)
  local renames = M.PlaceGroup(from, besidePath, isBelow)
  if #renames == 0 then
    return
  end

  local function GetNewPath(path)
    for _, rename in ipairs(renames) do
      path = M.GetPathAfterMove(path, rename.from, rename.to)
    end
    return path
  end

  panel.tree.collapsed = CopyOnNewPaths(panel.tree.collapsed, GetNewPath)
  FollowGroups(GetNewPath)
  panel.tree:Reload()
  panel.tree:SetCurrent(panel.selected)
  LayoutPanel()
end

--- Opening, new groups and renames

--- Scroll the tree to an item's row
local function ScrollToItem(itemString)
  for index, shownRow in ipairs(panel.tree.rows) do
    if shownRow.node.isFile and shownRow.node.itemString == itemString then
      panel.tree:ScrollToRow(index)
      break
    end
  end
end

--- Show the groups as they are now when the sidebar opens
local function OpenPanelTree()
  local item = panel.selectedItem

  panel.foot.Refresh()

  local openPath = panel.selected
  if not openPath and item then
    openPath = M.GetCurrentGroup(item)
  end
  panel.tree:Open(openPath)

  panel.tree:SetCurrent(panel.selected)
  LayoutPanel()

  -- A group lists all it holds, so the row can be far down
  if item then
    ScrollToItem(item)
  end
end

--- Show the sidebar's groups and item again
function M.RefreshOpenPanel()
  if panel and IsPanelOpen() then
    OpenPanelTree()
  end
end

--- Switch a new group's eye on, so it shows in the bags
local function ShowInBags(path)
  local toggle = UI.groupToggle
  if not toggle then
    return
  end

  Core.RunSafely(toggle.module, "showing a new group in your bags", function()
    if not toggle.isOn(path) then
      toggle.set(path, true)
    end
  end)
end

--- Make a group inside parent, waiting for the reload, with its eye on so it shows in the bags
function M.CreateNewGroup(name, parent)
  local path = M.CreateGroup(name, parent)
  if not path then
    return nil
  end

  ShowInBags(path)
  if panel and IsPanelOpen() then
    ReloadTree(path)
    LayoutPanel()
  end

  return path
end

--- Note the new path of every group that is open in the tree's nodes
local function CollectOpenPaths(nodes, getNewPath, openedPaths)
  for _, node in ipairs(nodes) do
    if not node.isFile then
      if not panel.tree.collapsed[node.path] then
        openedPaths[getNewPath(node.path)] = true
      end

      CollectOpenPaths(node.children, getNewPath, openedPaths)
    end
  end
end

--- Show the groups again, with focus's branch open. from and toPath are a renamed group's old and new path
local function ReopenTree(focus, from, toPath)
  local function GetNewPath(path)
    if from and toPath then
      return M.GetPathAfterMove(path, from, toPath)
    end
    return path
  end

  local shutPaths = CopyOnNewPaths(panel.tree.collapsed, GetNewPath)

  -- The groups the player has open stay open, or one that lists items would start shut again
  local openedPaths = {}
  CollectOpenPaths(panel.tree.nodes, GetNewPath, openedPaths)

  panel.tree:Open(focus)
  for path, isShut in pairs(shutPaths) do
    panel.tree.collapsed[path] = isShut
  end
  for path in pairs(openedPaths) do panel.tree.collapsed[path] = nil end

  OpenBranch(focus)
  panel.tree:SetCurrent(panel.selected)
  LayoutPanel()
end

--- Rename a group, with its folds and eyes, and show it under its new name
local function RenameGroupFromPanel(path, name)
  local folds, eyes = GetFolds(path), GetEyes(path)
  local newPath = M.RenameGroup(path, name)
  if not newPath then
    return
  end

  CarryFolds(folds, path, newPath)
  CarryEyes(eyes, path, newPath)
  FollowGroups(function(oldPath)
    return M.GetPathAfterMove(oldPath, path, newPath)
  end)

  ReopenTree(newPath, path, newPath)
end

--- Rename a group from its menu
local function AskRename(path)
  AskText(("Rename %s"):format(M.FormatPath(path)), Core.FileSystem.GetName(path), function(name)
    RenameGroupFromPanel(path, name)
  end)
end

--- Menus

--- Build a group menu's Do Not Sell entry, which turns it on or off
local function BuildDNSEntry(path)
  local isDNS = M.IsGroupDNS(path)
  local canSet, reason = M.CanSetGroupDNS(path, not isDNS)
  return {
    label = isDNS and "Remove Do Not Sell" or "Do Not Sell",
    disabled = not canSet,
    reason = reason,
    onPick = function()
      if M.SetGroupDNS(path, not isDNS) then
        ReloadTree()
      end
    end,
  }
end

--- Build a group's right-click menu. The tree puts the eye's entry where { eye = true } is
local function BuildGroupMenu(path)
  local dnsEntry = BuildDNSEntry(path)
  return {
    {
      label = "New subgroup",
      onPick = function() AskNewGroup(path) end,
    },
    {
      label = "Rename",
      onPick = function() AskRename(path) end,
    },
    {
      label = "Delete",
      onPick = function()
        UI.ShowConfirm(DELETE_CONFIRM_NAME, M.FormatPath(path), nil, path)
      end,
    },
    dnsEntry,
    { eye = true },
    {
      label = "Properties",
      onPick = function() M.OpenGroupProperties(path) end,
    },
  }
end

--- Build an item's right-click menu
local function BuildItemMenu(node)
  local itemString, link = node.itemString, GetItemRowLink(node)
  local entries = {}

  local flag = M.LIST_FLAGS.equipment
  local name = flag.name
  if not (flag.inGroup and flag.inGroup(itemString)) then
    entries[#entries + 1] = {
      label = flag.has(itemString) and ("Remove " .. name) or name,
      onPick = function()
        flag.toggle(itemString, link)
        ShowChangedItem(itemString, link)
      end,
    }
  end

  entries[#entries + 1] = {
    label = "Take out of group",
    onPick = function() MoveItemFromPanel(itemString, link, nil) end,
  }
  entries[#entries + 1] = {
    label = "Properties",
    onPick = function() M.OpenItemProperties(itemString, link) end,
  }
  return entries
end

--- Build the right-click menu of the tree's empty room
local function BuildEmptyMenu()
  return { {
    label = "New group",
    onPick = function() AskNewGroup("") end,
  } }
end

--- Clicks and drops

--- Mark a clicked group, or let go of it on a second click
local function MarkGroup(path)
  panel.selectedItem = nil
  if panel.selected == path then
    panel.selected = nil
  else
    panel.selected = path
  end

  panel.tree:SetCurrent(panel.selected)
end

--- Mark a clicked item
local function MarkItem(node)
  SelectItem(node.itemString, GetItemRowLink(node))
  panel.tree:SetCurrent(nil)
end

--- Check whether a row's item is the marked one
local function IsMarkedItem(node)
  return node.itemString == panel.selectedItem
end

--- Move a dragged item row to the group it's dropped on, or out of its group
local function MoveItemRow(node, toPath)
  MoveItemFromPanel(node.itemString, GetItemRowLink(node), toPath ~= "" and toPath or nil)
end

--- Move an item dragged from the bags into the group it's dropped on
local function DropItem(path, link)
  MoveItemFromPanel(M.GetItemString(link), link, path)
end

--- Making the sidebar

--- Make the tree
local function CreateTree(body)
  panel.tree = UI.CreateGroupTree(body, {
    width = PANEL_WIDTH - 2 * PANEL_EDGE,
    module = M,
    listName = "Group Picker list",
    model = Core.FileSystem.GetTreeModel(),
    context = "moving an item to a group",
    openLevels = OPEN_LEVELS,
    groupToggle = true,
    note = true,
    columns = true,
    fill = true,
    tsmEntry = false,
    viewRows = true, -- the bags' boxes that are no group (Suggest to Full Inventory)
    folds = true, -- a group folds here, in the bags and on their page alike
    rowFields = M.GetGroupDevFields,
    nodes = M.BuildFileTree,
    rowMenu = BuildGroupMenu,
    fileMenu = BuildItemMenu,
    emptyMenu = BuildEmptyMenu,

    -- A click only marks a row
    onPick = MarkGroup,
    onPickFile = MarkItem,
    isPickedFile = IsMarkedItem,

    isChecked = function() return false end,

    onMoveGroup = MoveGroupFromPanel,
    canMoveGroup = function(from, toParent)
      return M.CheckMoveGroupInto(from, toParent) ~= nil
    end,

    -- A group dropped on the edge of one beside it goes right above or below it
    onPlaceGroup = PlaceGroupFromPanel,
    canPlaceGroup = function(from, besidePath, isBelow)
      return M.CanPlaceGroup(from, besidePath, isBelow)
    end,

    onMoveFile = MoveItemRow,
    onDrop = DropItem,
  })
  panel.tree:SetPoint("TOPLEFT", body, "TOPLEFT", PANEL_EDGE, -PANEL_TREE_TOP)
  panel.note = panel.tree.note
  panel.note:SetText(PANEL_HINT)
end

--- Write the sidebar's name on its title strip
local function AddPanelTitle(body)
  panel.title = Theme.StyleText(body:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "windowName")
  UI.PlaceWindowTitle(panel.title, body, PANEL_EDGE, PANEL_EDGE)
  panel.title:SetText(PANEL_TITLE)
end

--- Delete the group the player confirmed, and show the groups without it
local function DeleteConfirmedGroup(_, path)
  if not M.DeleteGroup(path) then
    return
  end

  if panel.selected and Core.FileSystem.IsUnder(panel.selected, path) then
    panel.selected = nil
  end

  local parent = Core.FileSystem.GetParent(path)
  if parent == "" then
    parent = nil
  end
  ReopenTree(parent)
end

--- Make the popup that asks before a group is deleted
local function CreateDeleteConfirm()
  UI.CreateConfirm(
    DELETE_CONFIRM_NAME,
    "Delete the group %s? The groups in it go too; their items move up a level. TSM gets it at Sync.",
    DeleteConfirmedGroup,
    {
      accept = "Delete",
      module = M,
      context = "deleting a group",
      window = GetPanelWindow,
    }
  )
end

-- Set while the tree waits for the next frame to show item names that arrived
local isNameReloadQueued = false

--- Show the item names the game has sent since the last frame
local function ShowLoadedNames()
  isNameReloadQueued = false
  panel.RefreshTree()
end

--- Queue one tree reload a frame for the item names the sidebar is waiting on
local function OnItemInfoReceived(_, itemID, isFound)
  -- Only a real answer: asking again for an item the game can't find would go round and round
  local isAwaited = isFound ~= false and M.loadingItems ~= nil and M.loadingItems[itemID]
  if isNameReloadQueued or not isAwaited or not IsPanelOpen() then
    return
  end

  isNameReloadQueued = true
  C_Timer.After(0, Core.Guard(M, "naming the items in the sidebar", ShowLoadedNames))
end

--- Keep the tree up to date with the groups, the bags and the item names
local function FollowChanges()
  -- The file system changes from elsewhere too: a check that found an edit made in TSM, or a Cancel
  Core.FileSystem.OnChanged(function()
    if panel and IsPanelOpen() then
      ReloadTree()
      M.RefreshProperties()
    end
  end)

  -- Another of the player's accounts renamed or moved groups. RT Bags carries their eyes and folds
  Core.SharedGroups.OnGroupsMoved(function(moves)
    local newPaths = {}
    for _, move in ipairs(moves) do newPaths[move.from] = move.to end
    local function GetNewPath(path) return newPaths[path] or path end

    panel.tree.collapsed = CopyOnNewPaths(panel.tree.collapsed, GetNewPath)
    FollowGroups(GetNewPath)
  end)

  Core.Bags.OnChanged(function()
    if IsPanelOpen() and M.HaveCarriedItemsChanged() then
      panel.RefreshTree()
    end
  end)

  -- A row whose item the game was still loading gets its name, once a frame however many came
  M:RegisterEvent("GET_ITEM_INFO_RECEIVED", OnItemInfoReceived, "naming the items in the sidebar")
end

--- Make the sidebar's foot, with the Sync footer in it
local function CreateFoot(body)
  panel.foot = CreateFrame("Frame", nil, body)
  panel.foot:SetPoint("BOTTOMLEFT", body, "BOTTOMLEFT", 0, 0)
  panel.foot:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", 0, 0)
  panel.foot:SetHeight(FOOT_HEIGHT)
  panel.foot:Hide()
  AddSyncFooter(panel.foot, function() LayoutPanel() end)
end

--- Reload the docked tree and the open Properties
local function RefreshTree()
  if not (IsPanelOpen() and panel.target) then
    return
  end
  ReloadTree()
  M.RefreshProperties()
end

--- Fit the tree again when the sidebar's size changes
local function OnPanelResized()
  if panel.target and not M.IsPanelCollapsed() then
    LayoutPanel()
  end
end

--- Make the sidebar, and start what draws it again
local function CreatePanel()
  -- No arrow tab or gear of its own: the bags' Groups button opens and shuts it
  panel = UI.CreateSidePanel({
    name = "Groups",
    module = M,
    width = PANEL_WIDTH,
    flush = true,
    hideToggle = true,
    minHeight = PANEL_MIN_HEIGHT,
    collapsed = M.IsPanelCollapsed,
    setCollapsed = function(isCollapsed)
      M.db.global.panelCollapsed = isCollapsed and true or false
    end,
    onToggle = function() M.OnPanelChanged() end,
  })
  M.panel = panel

  local body = panel.body
  AddPanelTitle(body)
  CreateTree(body)
  CreateDeleteConfirm()
  FollowChanges()
  CreateFoot(body)
  panel.RefreshTree = RefreshTree

  -- A mark or a lever changed on another of the player's accounts
  Core.AccountSync.OnSettingsArrived(panel.RefreshTree)

  panel.window:SetScript("OnSizeChanged", Core.Guard(M, "fitting the groups sidebar", OnPanelResized))
end

--- Docking and closing

--- Show the sidebar or put it away. It's there only while the bags are open and the player has it open
function M.OnPanelChanged()
  if IsPanelOpen() then
    if not panel then
      CreatePanel()
    end

    panel:Dock(M.dockTarget, ShouldOpenOnLeft())
    OpenPanelTree()
  elseif panel then
    panel:Dock(nil)
    panel.tree:StopLocating()

    -- What Properties sets waits in the sidebar's foot, so it shuts too
    M.CloseProperties()
  end

  -- Shut, the bags show the footer's Sync and Cancel
  RefreshPanelTree()
  UI.TellGroupPanelChanged()
end

--[[
  Cancel what's still waiting when the bags close, all but the Do Not Sell changes: the bags close when the auction
  house opens, and TSM would be free to post the items. This runs one frame later. A reload hides the bags too, and no
  frame runs after that, so its own exit hook cancels.
]]
local function CancelAfterBagsClosed()
  if M.dockTarget ~= nil or Core.Sync.IsReloading() or M.CountWaiting() == 0 then
    return
  end

  local waitingBefore, itemsBefore = M.CountWaiting(), M.CountWaitingItems()
  local dnsCount = M.CountDNSWaiting()
  M.CancelPending(true)

  local waitingNow = M.CountWaiting()
  local cancelledCount = waitingBefore - waitingNow
  if cancelledCount > 0 then
    local line = ("Bags closed: %s cancelled."):format(
      BuildCountText(cancelledCount, itemsBefore - M.CountWaitingItems())
    )
    if waitingNow > 0 then
      line = line .. " " .. SYNC_WAITS
    end
    M:Print(line)
  elseif dnsCount > 0 then
    M:Print("Bags closed. " .. SYNC_WAITS)
  end
end

--- Follow RT Bags' window as it opens (window) and closes (nil)
local function OnBagsWindowChanged(window)
  local wasClosed = window == nil and M.dockTarget ~= nil
  if window then
    -- A reload the game refused doesn't keep the moves safe for ever
    Core.Sync.SetReloading(false)
  end

  M.dockTarget = window
  if not window and panel then
    panel.selected, panel.selectedItem = nil, nil
  end

  if wasClosed and not Core.Sync.IsReloading() and M.CountWaiting() > 0 then
    C_Timer.After(0, Core.Guard(M, "cancelling the group changes your bags closed on", CancelAfterBagsClosed))
  end

  M.OnPanelChanged()

  -- Do TSM's groups and ours match? Asked once the sidebar has docked, and it draws again when they didn't
  if window then
    Core.Sync.Check("bags")
  end
end

--- Open the sidebar or shut it
function M.TogglePanel()
  if not M.dockTarget then
    return
  end
  M.db.global.panelCollapsed = not M.IsPanelCollapsed()
  M.OnPanelChanged()
end

--- Start the sidebar beside the bags
function M.EnableUI()
  -- isOpen is the player's saved choice, so it's right even while the bags are still opening
  UI.SetGroupPanel({
    toggle = M.TogglePanel,
    isOpen = function() return not M.IsPanelCollapsed() end,
    isOnLeft = ShouldOpenOnLeft,
    minHeight = PANEL_MIN_HEIGHT,
    module = M,
  })
  UI.OnDockWindow(DOCK_NAME, Core.Guard(M, "docking the groups sidebar on your bags", OnBagsWindowChanged))

  -- No click hook on bag items: a click in the bags is the game's
  M.EnableLocate()
end
