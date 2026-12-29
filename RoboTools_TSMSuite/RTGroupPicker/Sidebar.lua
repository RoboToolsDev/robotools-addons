--- RT Group Picker: the sidebar beside the bags. Picker.lua has its footer

local _, ns = ...
local Core, M = ns.Core, ns.RTGroupPicker
local UI, Theme = Core.UI, Core.Theme
local SIZE = Theme.SIZE
local Parts = M.pickerParts
local AddWaitingControls, GetCountText = Parts.AddWaitingControls, Parts.GetCountText
local RefreshWaiting = Parts.RefreshWaiting
local IsPanelOpen, ShouldOpenOnLeft = Parts.IsPanelOpen, Parts.ShouldOpenOnLeft
local FOOT_HEIGHT = Parts.footHeight

-- Also M.panel, for Picker.lua
local panel

--[[
  The sidebar docks on RT Bags' window through the core (UI.OnDockWindow), so the two modules never call each other.
  panel.selected is the marked group, panel.selectedItem the marked item's string: at most one of the two.
]]

local DOCK_NAME = "bags" -- the window it docks on
local PANEL_WIDTH = SIZE.windows.groupsSidebar.width
local PANEL_EDGE = SIZE.pad -- the sidebar's edge to what's in it
local OPEN_LEVELS = 0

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

--- Check whether the sidebar is shut, as it is until the player opens it
function M.IsPanelCollapsed()
  return M.db.global.panelCollapsed ~= false
end

--- Ask for one line of text in the core's small popup
local function AskText(title, text, onAccept)
  if not M.textPopup then
    M.textPopup = UI.CreateTextPopup(TEXT_POPUP_NAME, {
      module = M,
      context = "taking a name typed in the sidebar",
      window = function() return panel and panel.window end,
    })
  end

  M.textPopup:Ask(title, text, onAccept)
end

--- Ask for a new group's name, and make it inside parent
local function AskNewFolder(parent)
  local title = parent == "" and "New group at the top level" or ("New group inside %s"):format(M.FormatPath(parent))
  AskText(title, M.NewGroupName(parent), function(name)
    M.CreateNewGroup(name, parent)
  end)
end

--- Fit the tree between the title strip and the footer
local function LayoutPanel()
  local height = tonumber(panel.window.GetHeight and panel.window:GetHeight()) or 0
  if height <= 0 then
    height = PANEL_START_HEIGHT
  end

  local footRoom = panel.foot:IsShown() and (tonumber(panel.foot:GetHeight()) or FOOT_HEIGHT) or 0
  panel.tree:ResizeTree(PANEL_WIDTH - 2 * PANEL_EDGE, height - PANEL_TREE_TOP - footRoom - 2 * PANEL_EDGE)
end

--- Open every group above path, and path's own with andPath
local function OpenBranch(path, andPath)
  if not path or path == "" then
    return
  end

  for _, parent in ipairs(M.GetGroupsAbove(path)) do
    if panel.tree.collapsed[parent] then
      panel.tree:SetFolded(parent, false)
    end
  end

  if andPath and panel.tree.collapsed[path] then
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

--- Move an item to path (nil: out of its group) and show where it landed
local function AssignFromPanel(itemString, link, path)
  if not itemString then
    return
  end

  if path == nil and M.GetCurrentGroup(itemString) == nil then
    M:Print(M.NO_GROUP_LINE:format(link or itemString))
  end

  local _, refusal = M.AssignItem(itemString, path, link)

  -- It stays where it was, and chat said why
  if refusal then
    return
  end

  SelectItem(itemString, link)
  ReloadTree(M.GetCurrentGroup(itemString))
  M.LocateMoved(itemString)
end

--- Get the link a row's item goes by, or its item string while the game hasn't loaded it
local function GetFileLink(node)
  return node.link or node.itemString
end

--- Keep the marked group and the open Properties on their groups after a rename or a move
local function FollowGroups(newPathOf)
  if panel.selected then
    panel.selected = newPathOf(panel.selected)
  end
  M.MovePropertiesGroup(newPathOf)
end

--- Move a group into another at the reload, with its folds and eyes, and show where it went
local function MoveGroupFromPanel(from, toParent)
  -- Every group in it keeps its eye: read before the move, put back after
  local toggle = UI.groupToggle
  local eyes = {}
  if toggle then
    for _, path in ipairs(M.GetGroupsUnder(from)) do
      eyes[path] = Core.RunSafely(toggle.module, "checking a group's switch", toggle.isOn, path) and true or false
    end
  end

  local shut = {}
  for path, isShut in pairs(panel.tree.collapsed) do shut[path] = isShut end
  local folds = GetFolds(from)

  -- Chat says why when it can't
  local newPath = M.MoveFolder(from, toParent)
  if not newPath then
    return
  end

  CarryFolds(folds, from, newPath)
  for path, wasOn in pairs(eyes) do
    local movedPath = M.GetPathAfterMove(path, from, newPath)
    Core.RunSafely(toggle.module, "keeping a moved group's switch", function()
      if (toggle.isOn(movedPath) and true or false) ~= wasOn then
        toggle.set(movedPath, wasOn)
      end
    end)
  end

  FollowGroups(function(path)
    return M.GetPathAfterMove(path, from, newPath)
  end)
  panel.tree:Open(newPath)

  local collapsedPaths = {}
  for path, isShut in pairs(shut) do
    collapsedPaths[M.GetPathAfterMove(path, from, newPath)] = isShut
  end

  panel.tree.collapsed = collapsedPaths

  OpenBranch(newPath)
  panel.tree:SetCurrent(panel.selected)
  LayoutPanel()
end

--- Put a group right above or below one beside it. The groups that take a new number keep their folds
local function PlaceGroupFromPanel(from, besidePath, isBelow)
  local renames = M.PlaceFolder(from, besidePath, isBelow)
  if #renames == 0 then
    return
  end

  local function GetRenamedPath(path)
    for _, rename in ipairs(renames) do
      path = M.GetPathAfterMove(path, rename.from, rename.to)
    end
    return path
  end

  local collapsedPaths = {}
  for path, isShut in pairs(panel.tree.collapsed) do
    collapsedPaths[GetRenamedPath(path)] = isShut
  end

  panel.tree.collapsed = collapsedPaths
  FollowGroups(GetRenamedPath)
  panel.tree:Reload()
  panel.tree:SetCurrent(panel.selected)
  LayoutPanel()
end

--- Show the groups as they are now when the sidebar opens
local function OpenPanelTree()
  local item = panel.selectedItem

  panel.foot.Draw()
  panel.tree:Open(panel.selected or item and M.GetCurrentGroup(item) or nil)

  panel.tree:SetCurrent(panel.selected)
  LayoutPanel()
  if not item then
    return
  end

  -- A group lists all it holds, so the row can be far down
  for index, shownRow in ipairs(panel.tree.rows) do
    if shownRow.node.isFile and shownRow.node.itemString == item then
      panel.tree:ScrollToRow(index)
      break
    end
  end
end

--- Show the sidebar's groups and item again
function M.RefreshOpenPanel()
  if panel and IsPanelOpen() then
    OpenPanelTree()
  end
end

--- Make a group inside parent, waiting for the reload, with its eye on so it shows in the bags
function M.CreateNewGroup(name, parent)
  local path = M.NewFolder(name, parent)
  if not path then
    return nil
  end

  local toggle = UI.groupToggle
  if toggle then
    Core.RunSafely(toggle.module, "showing a new group in your bags", function()
      if not toggle.isOn(path) then
        toggle.set(path, true)
      end
    end)
  end

  if panel and IsPanelOpen() then
    ReloadTree(path)
    LayoutPanel()
  end

  return path
end

--- Show the groups again after a change, with focus's branch open. from and to are a renamed or moved group's paths
local function ReopenTree(focus, from, to)
  local function GetMovedPath(path)
    return (from and to) and M.GetPathAfterMove(path, from, to) or path
  end

  local shutPaths, openedPaths = {}, {}
  for path, isShut in pairs(panel.tree.collapsed) do
    shutPaths[GetMovedPath(path)] = isShut
  end

  --- The groups the player has open stay open, or one that lists items would start shut again
  local function Walk(nodes)
    for _, node in ipairs(nodes) do
      if not node.isFile then
        if not panel.tree.collapsed[node.path] then
          openedPaths[GetMovedPath(node.path)] = true
        end

        Walk(node.children)
      end
    end
  end

  Walk(panel.tree.nodes)
  panel.tree:Open(focus)
  for path, isShut in pairs(shutPaths) do
    panel.tree.collapsed[path] = isShut
  end
  for path in pairs(openedPaths) do panel.tree.collapsed[path] = nil end
  OpenBranch(focus)
  panel.tree:SetCurrent(panel.selected)
  LayoutPanel()
end

--- Rename a group from its menu
local function AskRename(path)
  AskText(("Rename %s"):format(M.FormatPath(path)), Core.FileSystem.GetName(path), function(name)
    local folds = GetFolds(path)
    local newPath = M.RenameFolder(path, name)
    if not newPath then
      return
    end

    CarryFolds(folds, path, newPath)
    FollowGroups(function(oldPath)
      return M.GetPathAfterMove(oldPath, path, newPath)
    end)

    ReopenTree(newPath, path, newPath)
  end)
end

--- Build a group's right-click menu. The tree puts the eye's entry where { eye = true } is
local function BuildFolderMenu(path)
  local isDNS = M.IsFolderDNS(path)
  local can, reason = M.CanSetFolderDNS(path, not isDNS)
  return {
    {
      label = "New subgroup",
      onPick = function() AskNewFolder(path) end,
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
    {
      label = isDNS and "Remove Do Not Sell" or "Do Not Sell",
      disabled = not can,
      reason = reason,
      onPick = function()
        if M.SetFolderDNS(path, not isDNS) then
          ReloadTree()
        end
      end,
    },
    { eye = true },
    {
      label = "Properties",
      onPick = function() M.ShowGroupProperties(path) end,
    },
  }
end

--- Build an item's right-click menu
local function BuildFileMenu(node)
  local itemString, link = node.itemString, GetFileLink(node)
  local entries = {}
  for _, key in ipairs({ "equipment" }) do
    local flag = M.LIST_FLAGS[key]
    local name = flag.name
    if not (flag.inGroup and flag.inGroup(itemString)) then
      entries[#entries + 1] = {
        label = flag.has(itemString) and ("Remove " .. name) or name,
        onPick = function()
          flag.toggle(itemString, link)
          SelectItem(itemString, link)
          ReloadTree(M.GetCurrentGroup(itemString))
          M.LocateMoved(itemString)
        end,
      }
    end
  end

  entries[#entries + 1] = {
    label = "Take out of group",
    onPick = function() AssignFromPanel(itemString, link, nil) end,
  }
  entries[#entries + 1] = {
    label = "Properties",
    onPick = function() M.ShowItemProperties(itemString, link) end,
  }
  return entries
end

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
    rowMenu = BuildFolderMenu,
    fileMenu = BuildFileMenu,
    emptyMenu = function()
      return { {
        label = "New group",
        onPick = function() AskNewFolder("") end,
      } }
    end,

    --- A click only marks a row, and a second click on a group lets go of it
    onPick = function(path)
      panel.selectedItem = nil
      panel.selected = panel.selected ~= path and path or nil
      panel.tree:SetCurrent(panel.selected)
    end,
    onPickFile = function(node)
      SelectItem(node.itemString, GetFileLink(node))
      panel.tree:SetCurrent(nil)
    end,
    isPickedFile = function(node)
      return node.itemString == panel.selectedItem
    end,

    isChecked = function() return false end,

    onMoveGroup = MoveGroupFromPanel,
    canMoveGroup = function(from, toParent)
      return M.CheckMoveFolder(from, toParent) ~= nil
    end,

    -- A group dropped on the edge of one beside it goes right above or below it
    onPlaceGroup = PlaceGroupFromPanel,
    canPlaceGroup = function(from, besidePath, isBelow)
      return M.CanPlaceFolder(from, besidePath, isBelow)
    end,

    onMoveFile = function(node, toPath)
      AssignFromPanel(node.itemString, GetFileLink(node), toPath ~= "" and toPath or nil)
    end,
    onDrop = function(path, link)
      AssignFromPanel(M.GetItemString(link), link, path)
    end,
  })
  panel.tree:SetPoint("TOPLEFT", body, "TOPLEFT", PANEL_EDGE, -PANEL_TREE_TOP)
  panel.note = panel.tree.note
  panel.note:SetText(PANEL_HINT)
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
  panel.title = Theme.StyleText(body:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "windowName")
  UI.PlaceWindowTitle(panel.title, body, PANEL_EDGE, PANEL_EDGE)
  panel.title:SetText(PANEL_TITLE)
  CreateTree(body)

  UI.CreateConfirm(
    DELETE_CONFIRM_NAME,
    "Delete the group %s? The groups in it go too; their items move up a level. " .. "TSM gets it at Sync.",
    function(_, path)
      if M.DeleteFolder(path) then
        if panel.selected and Core.FileSystem.IsUnder(panel.selected, path) then
          panel.selected = nil
        end

        ReopenTree(Core.FileSystem.GetParent(path) ~= "" and Core.FileSystem.GetParent(path) or nil)
      end
    end,
    {
      accept = "Delete",
      module = M,
      context = "deleting a group",
      window = function() return panel and panel.window end,
    }
  )

  -- The file system changes from elsewhere too: a check that found an edit made in TSM, or a Cancel
  Core.FileSystem.OnChanged(function()
    if panel and IsPanelOpen() then
      ReloadTree()
      M.RefreshProperties()
    end
  end)

  Core.Bags.OnChanged(function()
    if IsPanelOpen() and M.HaveCarriedItemsChanged() then
      panel.RefreshTree()
    end
  end)

  -- A row whose item the game was still loading gets its name, once a frame however many came
  local reloadWaits = false
  M:RegisterEvent("GET_ITEM_INFO_RECEIVED", function(_, itemID, isFound)
    -- Only a real answer: asking again for an item the game can't find would go round and round
    local isAwaited = isFound ~= false and M.namesLoading ~= nil and M.namesLoading[itemID]
    if reloadWaits or not isAwaited or not IsPanelOpen() then
      return
    end

    reloadWaits = true
    C_Timer.After(
      0,
      Core.Guard(M, "naming the items in the sidebar", function()
        reloadWaits = false
        panel.RefreshTree()
      end)
    )
  end, "naming the items in the sidebar")

  panel.foot = CreateFrame("Frame", nil, body)
  panel.foot:SetPoint("BOTTOMLEFT", body, "BOTTOMLEFT", 0, 0)
  panel.foot:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", 0, 0)
  panel.foot:SetHeight(FOOT_HEIGHT)
  panel.foot:Hide()
  AddWaitingControls(panel.foot, function() LayoutPanel() end)

  function panel.RefreshTree()
    if not (IsPanelOpen() and panel.target) then
      return
    end
    ReloadTree()
    M.RefreshProperties()
  end

  -- A mark or a lever changed on another of the player's accounts
  Core.AccountSync.OnArrived(panel.RefreshTree)

  panel.window:SetScript(
    "OnSizeChanged",
    Core.Guard(M, "fitting the groups sidebar", function()
      if panel.target and not M.IsPanelCollapsed() then
        LayoutPanel()
      end
    end)
  )
end

--- Show the sidebar or put it away. It's there only while the bags are open and the player has it open
function M.OnPanelChanged()
  if IsPanelOpen() then
    if not panel then
      CreatePanel()
    end

    panel:DockPanel(M.dockTarget, ShouldOpenOnLeft())
    OpenPanelTree()
  elseif panel then
    panel:DockPanel(nil)
    panel.tree:StopLocating()

    -- What Properties sets waits in the sidebar's foot, so it shuts too
    M.HideProperties()
  end

  -- Shut, the bags show the footer's Sync and Cancel
  RefreshWaiting()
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

  local waitingBefore, itemsBefore = M.CountWaiting(), M.CountPending()
  local dnsWaiting = M.CountDNSWaiting()
  M.CancelPending(true)

  local waitingNow = M.CountWaiting()
  local cancelledCount = waitingBefore - waitingNow
  if cancelledCount > 0 then
    local line = ("Bags closed: %s cancelled."):format(GetCountText(cancelledCount, itemsBefore - M.CountPending()))
    M:Print(waitingNow > 0 and line .. " " .. SYNC_WAITS or line)
  elseif dnsWaiting > 0 then
    M:Print("Bags closed. " .. SYNC_WAITS)
  end
end

--- Follow RT Bags' window as it opens (window) and closes (nil)
local function OnBagsWindow(window)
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
  UI.OnDockWindow(DOCK_NAME, Core.Guard(M, "docking the groups sidebar on your bags", OnBagsWindow))

  -- No click hook on bag items: a click in the bags is the game's
  M.EnableLocate()
end
