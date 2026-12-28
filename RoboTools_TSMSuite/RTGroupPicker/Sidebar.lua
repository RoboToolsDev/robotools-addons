-- RT Group Picker: the sidebar beside the bags. Picker.lua has its footer

local _, ns = ...
local Core, M = ns.Core, ns.RTGroupPicker
local UI, Theme = Core.UI, Core.Theme
local SIZE = Theme.SIZE
local Parts = M.pickerParts
local AddWaitingControls, WaitingText = Parts.AddWaitingControls, Parts.WaitingText
local RefreshWaiting = Parts.RefreshWaiting
local PanelIsOpen, OpensOnLeft = Parts.PanelIsOpen, Parts.OpensOnLeft
local FOOT_HEIGHT = Parts.footHeight

-- The sidebar, a UI.SidePanel made in CreatePanel (also M.panel, for Picker.lua)
local panel

--[[
  The sidebar: the TSM groups beside the bags, like a file browser. It docks flush on RT Bags' window, which the bags
  offer through the core (UI.OnDockWindow), so the two modules never call each other. The bags' Groups button opens and
  shuts it.

  Each group shows its type (Sell or Do Not Sell), its sync mark, its eye (shown as a section in the bags) and, inside
  it, its items that are in the bags, one row per item. An item or a group dragged onto a group moves there, and an
  item dragged onto the "Top level" row leaves every group. A click only marks a row in gold.
  Resting the mouse on an item in the bags makes its row here glow (Locate.lua), and so does moving one.
  The bags' own clicks stay the game's: nothing of ours is on them. TSM changes wait in the sidebar's foot for Sync.

  panel.selected is the marked group, panel.selectedItem the marked item's string: at most one of the two.
]]

local DOCK_NAME = "bags" -- the window it docks on, as RT Bags names it for the core
local PANEL_WIDTH = SIZE.windows.groupsSidebar.width
local PANEL_EDGE = SIZE.pad -- the sidebar's edge to what's in it
local OPEN_LEVELS = 0 -- the tree opens with every group shut

-- Right under the title strip, so the tree's search row is level with the bags' search row
local PANEL_TREE_TOP = SIZE.windowTitle

-- Its height until the window it's docked on says its own
local PANEL_START_HEIGHT = SIZE.windows.groupsSidebar.height

local PANEL_TITLE, PANEL_HINT = "Group Picker", "Drag an item onto a group."

-- Said when the bags close on Do Not Sell moves, which stay waiting while the rest are cancelled
local BAGS_CLOSED_SYNC_WAITS = "Bags closed. A Sync is still waiting: open your bags and click Sync."

-- The popup that asks for a name (Esc closes windows by name), and the one that asks before a group is deleted
local TEXT_POPUP_NAME = "RoboTools_RTGroupPickerTextPopup"
local DELETE_CONFIRM_NAME = "ROBOTOOLS_RTGROUPPICKER_DELETE_FOLDER"

-- The least height it needs, for its title, a few groups and the footer. Beside shorter bags it keeps this
local PANEL_MIN_HEIGHT = SIZE.windows.groupsSidebar.minHeight

--- Check whether the sidebar is shut, as it is until the player opens it (saved: false means open)
function M.IsPanelCollapsed()
  return M.db.global.panelCollapsed ~= false
end

--- Ask for one line of text in the core's small popup, made the first time. onAccept(text) gets what was typed
local function AskText(title, text, onAccept)
  if not M.textPopup then
    M.textPopup = UI.TextPopup(TEXT_POPUP_NAME, {
      module = M,
      context = "taking a name typed in the sidebar",
      window = function() return panel and panel.win end,
    })
  end

  M.textPopup:Ask(title, text, onAccept)
end

--- Ask for a new group's name, saying where it goes, and make it inside parent ("" is the top level)
local function AskNewFolder(parent)
  local title = parent == "" and "New group at the top level" or ("New group inside %s"):format(M.FormatPath(parent))
  AskText(title, M.NewGroupName(parent), function(name)
    M.CreateNewGroup(name, parent)
  end)
end

--- Fit the tree between the title strip and the footer, while that shows. The empty room under the rows is the tree's
local function LayoutPanel()
  local height = tonumber(panel.win.GetHeight and panel.win:GetHeight()) or 0
  if height <= 0 then
    height = PANEL_START_HEIGHT
  end

  local footRoom = panel.foot:IsShown() and (tonumber(panel.foot:GetHeight()) or FOOT_HEIGHT) or 0
  panel.tree:Resize(PANEL_WIDTH - 2 * PANEL_EDGE, height - PANEL_TREE_TOP - footRoom - 2 * PANEL_EDGE)
end

--- Open every group above path, and path's own with andPath. The bags and their page show them open too
local function OpenBranch(path, andPath)
  if not path or path == "" then
    return
  end

  for _, parent in ipairs(M.GroupsAbove(path)) do
    if panel.tree.collapsed[parent] then
      panel.tree:SetFolded(parent, false)
    end
  end

  if andPath and panel.tree.collapsed[path] then
    panel.tree:SetFolded(path, false)
  end
end

--[[
  Read the fold of every group in a branch, by path. A group keeps it through a move or a rename, like its eye: read
  before the move, and put on the new paths after it by CarryFolds. The folds are the bags' (UI.folds), by plain name.
]]
local function FoldsOf(from)
  local folds, kept = UI.folds, {}
  if not folds then
    return kept
  end

  for _, path in ipairs(M.GroupsUnder(from)) do
    kept[path] = Core.SafeCall(folds.module, "reading a group's fold", folds.isFolded, path)
  end

  return kept
end

--- Put the folds FoldsOf read on the groups' new paths
local function CarryFolds(kept, from, newPath)
  local folds = UI.folds
  if not folds then
    return
  end

  for path, folded in pairs(kept) do
    if folded ~= nil then
      local movedPath = M.MovedGroupPath(path, from, newPath)
      Core.SafeCall(folds.module, "keeping a moved group's fold", folds.setFolded, movedPath, folded)
    end
  end
end

--- Read the groups and their items again, with path's branch open so what changed there is in view
local function ReloadTree(path)
  OpenBranch(path, true)
  panel.tree.current = panel.selected
  panel.tree:Reload()
end

--- Mark an item's row in gold, and no group
local function SelectItem(itemString, link)
  panel.selected, panel.selectedItem = nil, itemString

  -- For whatever follows the picked item, like the Flag Editor's test item
  UI.SetPickedItem(link)
end

--- Move an item to path (nil: out of its group) and show where it landed, its group open, its row marked and glowing
local function PanelAssign(itemString, link, path)
  if not itemString then
    return
  end

  if path == nil and M.CurrentGroup(itemString) == nil then
    M:Print(M.NO_GROUP_LINE:format(link or itemString))
  end

  local _, refused = M.Assign(itemString, path, link)

  -- It stays where it was, and chat said why
  if refused then
    return
  end

  SelectItem(itemString, link)
  ReloadTree(M.CurrentGroup(itemString))
  M.LocateMoved(itemString)
end

--- Get the link a row's item goes by, or its item string while the game hasn't loaded it
local function FileLink(node)
  return node.link or node.itemString
end

--- Keep the marked group and the open Properties on their groups after a rename or a move
local function FollowGroups(newPathOf)
  if panel.selected then
    panel.selected = newPathOf(panel.selected)
  end
  M.MovePropertiesGroup(newPathOf)
end

--- Move a group into another ("" is the top level) at the reload, with its folds and eyes, and show where it went
local function PanelMoveGroup(from, toParent)
  -- Every group in it keeps its eye (the bags' switch, when RT Bags offers one): read before the move, put back after
  local toggle = UI.groupToggle
  local eyes = {}
  if toggle then
    for _, path in ipairs(M.GroupsUnder(from)) do
      eyes[path] = Core.SafeCall(toggle.module, "checking a group's switch", toggle.isOn, path) and true or false
    end
  end

  -- The groups the tree has shut are shut after it too
  local shut = {}
  for path, isShut in pairs(panel.tree.collapsed) do shut[path] = isShut end
  local folds = FoldsOf(from)

  -- Chat says why when it can't
  local newPath = M.MoveFolder(from, toParent)
  if not newPath then
    return
  end

  CarryFolds(folds, from, newPath)
  for path, wasOn in pairs(eyes) do
    local movedPath = M.MovedGroupPath(path, from, newPath)
    Core.SafeCall(toggle.module, "keeping a moved group's switch", function()
      if (toggle.isOn(movedPath) and true or false) ~= wasOn then
        toggle.set(movedPath, wasOn)
      end
    end)
  end

  FollowGroups(function(path) return M.MovedGroupPath(path, from, newPath) end)
  panel.tree:Open(newPath)

  local collapsed = {}
  for path, isShut in pairs(shut) do
    collapsed[M.MovedGroupPath(path, from, newPath)] = isShut
  end

  panel.tree.collapsed = collapsed

  -- The groups it landed in are open, so it's there to see
  OpenBranch(newPath)
  panel.tree:SetCurrent(panel.selected)
  LayoutPanel()
end

--[[
  Put a group right above or below one beside it. The groups that take a new number keep what the tree knew by their old
  names (shut or open, marked). Their eyes follow by themselves, since those go by the plain name.
]]
local function PanelPlaceGroup(from, beside, below)
  local renames = M.PlaceFolder(from, beside, below)
  if #renames == 0 then
    return
  end

  local function Renamed(path)
    for _, rename in ipairs(renames) do
      path = M.MovedGroupPath(path, rename.from, rename.to)
    end
    return path
  end

  local collapsed = {}
  for path, isShut in pairs(panel.tree.collapsed) do
    collapsed[Renamed(path)] = isShut
  end

  panel.tree.collapsed = collapsed
  FollowGroups(Renamed)
  panel.tree:Reload()
  panel.tree:SetCurrent(panel.selected)
  LayoutPanel()
end

--- Show the groups as they are now when the sidebar opens, with the marked group's or item's branch open and in view
local function OpenPanelTree()
  local item = panel.selectedItem

  -- Drawn from what the last redraw worked out: opening asks for nothing new
  panel.foot.Draw()
  panel.tree:Open(panel.selected or item and M.CurrentGroup(item) or nil)

  -- With an item marked, its group isn't
  panel.tree:SetCurrent(panel.selected)
  LayoutPanel()
  if not item then
    return
  end

  -- A group lists all it holds, so the row can be far down
  for index, shown in ipairs(panel.tree.rows) do
    if shown.node.isFile and shown.node.itemString == item then
      panel.tree:ScrollToRow(index)
      break
    end
  end
end

--- Show the sidebar's groups and item again, while it's open
function M.RefreshOpenPanel()
  if panel and PanelIsOpen() then
    OpenPanelTree()
  end
end

--[[
  Make a group inside parent (the top level when left out), waiting for the reload. Its eye is on, so it shows in the
  bags wherever it is. Returns its path, or nil when the name won't do, and chat says why.
]]
function M.CreateNewGroup(name, parent)
  local path = M.NewFolder(name, parent)
  if not path then
    return nil
  end

  local toggle = UI.groupToggle
  if toggle then
    Core.SafeCall(toggle.module, "showing a new group in your bags", function()
      if not toggle.isOn(path) then
        toggle.set(path, true)
      end
    end)
  end

  if panel and PanelIsOpen() then
    ReloadTree(path)
    LayoutPanel()
  end

  return path
end

--[[
  Show the groups again after a change, with focus's branch open. The ones the player opened or shut stay that way.
  With from and to, a group was renamed or moved, and its branch keeps that under the new path.
]]
local function ReopenTree(focus, from, to)
  local function Moved(path)
    return (from and to) and M.MovedGroupPath(path, from, to) or path
  end

  local shut, opened = {}, {}
  for path, isShut in pairs(panel.tree.collapsed) do
    shut[Moved(path)] = isShut
  end

  --- The groups the player has open stay open too: one that lists items would start shut again
  local function Walk(nodes)
    for _, node in ipairs(nodes) do
      if not node.isFile then
        if not panel.tree.collapsed[node.path] then
          opened[Moved(node.path)] = true
        end

        Walk(node.children)
      end
    end
  end

  Walk(panel.tree.nodes)
  panel.tree:Open(focus)
  for path, isShut in pairs(shut) do panel.tree.collapsed[path] = isShut end
  for path in pairs(opened) do panel.tree.collapsed[path] = nil end
  OpenBranch(focus)
  panel.tree:SetCurrent(panel.selected)
  LayoutPanel()
end

--- Rename a group from its menu. A marked group stays marked under its new name
local function AskRename(path)
  AskText(("Rename %s"):format(M.FormatPath(path)), Core.FileSystem.Name(path), function(name)
    local folds = FoldsOf(path)
    local newPath = M.RenameFolder(path, name)
    if not newPath then
      return
    end

    CarryFolds(folds, path, newPath)
    FollowGroups(function(oldPath)
      return M.MovedGroupPath(oldPath, path, newPath)
    end)

    ReopenTree(newPath, path, newPath)
  end)
end

--[[
  Build a group's right-click menu. The tree puts the eye's entry (Show or Hide in bags) where { eye = true } is.
  Remove Do Not Sell is grayed, with why on its hover, when there's no TSM operation to give: none on the group, none
  RoboTools kept for it, and none on a group above.
]]
local function FolderMenu(path)
  local isDNS = M.IsFolderDNS(path)
  local can, whyNot = M.CanSetFolderDNS(path, not isDNS)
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
      why = whyNot,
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

--[[
  Build an item's right-click menu. Equipment isn't in it while the item is in that group already.
  Do Not Sell never is: an item gets it from Blizzard or its group.
]]
local function FileMenu(node)
  local itemString, link = node.itemString, FileLink(node)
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
          ReloadTree(M.CurrentGroup(itemString))
          M.LocateMoved(itemString)
        end,
      }
    end
  end

  entries[#entries + 1] = {
    label = "Take out of group",
    onPick = function() PanelAssign(itemString, link, nil) end,
  }
  entries[#entries + 1] = {
    label = "Properties",
    onPick = function() M.ShowItemProperties(itemString, link) end,
  }
  return entries
end

--- Make the tree: the groups and the items in them (the core's file system)
local function CreateTree(body)
  panel.tree = UI.GroupTree(body, {
    width = PANEL_WIDTH - 2 * PANEL_EDGE,
    module = M,
    listName = "Group Picker list",
    model = Core.FileSystem.TreeModel(),
    context = "moving an item to a group",
    openLevels = OPEN_LEVELS,
    groupToggle = true,
    note = true,
    columns = true,
    fill = true,
    tsmEntry = false,
    viewRows = true, -- the bags' boxes that are no group (Suggest to Full Inventory), in the bags' order
    folds = true, -- the bags' folds: a group folds here, in the bags and on their page alike
    rowFields = M.GroupDevFields,
    nodes = M.FileTree,
    rowMenu = FolderMenu,
    fileMenu = FileMenu,
    emptyMenu = function()
      return { {
        label = "New group",
        onPick = function() AskNewFolder("") end,
      } }
    end,

    --- A click only marks a row, and a second click on a group lets go of it. Drags, drops and the menus move things
    onPick = function(path)
      panel.selectedItem = nil
      panel.selected = panel.selected ~= path and path or nil
      panel.tree:SetCurrent(panel.selected)
    end,
    onPickFile = function(node)
      SelectItem(node.itemString, FileLink(node))
      panel.tree:SetCurrent(nil)
    end,
    isPickedFile = function(node)
      return node.itemString == panel.selectedItem
    end,

    --- A marked group is just gold
    isChecked = function() return false end,

    -- A group dragged onto another, or onto "Top level", goes inside it
    onMoveGroup = PanelMoveGroup,
    canMoveGroup = function(from, toParent)
      return M.CheckMoveFolder(from, toParent) ~= nil
    end,

    -- A group dropped on the edge of one beside it goes right above or below it (its number in TSM)
    onPlaceGroup = PanelPlaceGroup,
    canPlaceGroup = function(from, beside, below)
      return M.CanPlaceFolder(from, beside, below)
    end,

    --- An item's row dragged onto a group moves it there, and onto "Top level" out of every group
    onMoveFile = function(node, toPath)
      PanelAssign(node.itemString, FileLink(node), toPath ~= "" and toPath or nil)
    end,
    onDrop = function(path, link)
      PanelAssign(M.ItemString(link), link, path)
    end,
  })
  panel.tree:SetPoint("TOPLEFT", body, "TOPLEFT", PANEL_EDGE, -PANEL_TREE_TOP)
  panel.note = panel.tree.note
  panel.note:SetText(PANEL_HINT)
end

--- Make the sidebar, and start what draws it again
local function CreatePanel()
  -- No arrow tab or gear of its own: the bags' Groups button opens and shuts it, and shut it isn't shown
  panel = UI.SidePanel({
    name = "Groups",
    module = M,
    width = PANEL_WIDTH,
    flush = true,
    hideToggle = true,
    minHeight = PANEL_MIN_HEIGHT,
    collapsed = M.IsPanelCollapsed,
    setCollapsed = function(collapsed)
      M.db.global.panelCollapsed = collapsed and true or false
    end,
    onToggle = function() M.PanelChanged() end,
  })
  M.panel = panel

  -- The same style and spot as the bags' own name, so the two sit on one line
  local body = panel.body
  panel.title = Theme.Text(body:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "windowName")
  UI.PlaceWindowTitle(panel.title, body, PANEL_EDGE, PANEL_EDGE)
  panel.title:SetText(PANEL_TITLE)
  CreateTree(body)

  -- Asked before a group is deleted from its menu
  UI.Confirm(
    DELETE_CONFIRM_NAME,
    "Delete the group %s? The groups in it go too; their items move up a level. " .. "TSM gets it at Sync.",
    function(_, path)
      if M.DeleteFolder(path) then
        if panel.selected and Core.FileSystem.IsUnder(panel.selected, path) then
          panel.selected = nil
        end

        ReopenTree(Core.FileSystem.Parent(path) ~= "" and Core.FileSystem.Parent(path) or nil)
      end
    end,
    {
      accept = "Delete",
      module = M,
      context = "deleting a group",
      window = function() return panel and panel.win end,
    }
  )

  -- The file system changes from elsewhere too: a check that found an edit made in TSM, or a Cancel
  Core.FileSystem.OnChanged(function()
    if panel and PanelIsOpen() then
      ReloadTree()
      M.RefreshProperties()
    end
  end)

  -- The tree lists what's in the bags
  Core.Bags.OnChanged(function()
    if PanelIsOpen() and M.CarriedChanged() then
      panel.RefreshTree()
    end
  end)

  -- A row whose item the game was still loading gets its name, once a frame however many came
  local reloadWaits = false
  M:RegisterEvent("GET_ITEM_INFO_RECEIVED", function(_, itemID, isFound)
    -- Only an item of ours, and only a real answer: asking again for one the game can't find would go round and round
    local isAwaited = isFound ~= false and M.namesLoading ~= nil and M.namesLoading[itemID]
    if reloadWaits or not isAwaited or not PanelIsOpen() then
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

  -- The footer, at the very bottom while something waits or a group needs repairing. It draws itself (UI.SyncFooter)
  panel.foot = CreateFrame("Frame", nil, body)
  panel.foot:SetPoint("BOTTOMLEFT", body, "BOTTOMLEFT", 0, 0)
  panel.foot:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", 0, 0)
  panel.foot:SetHeight(FOOT_HEIGHT)
  panel.foot:Hide()
  AddWaitingControls(panel.foot, function() LayoutPanel() end)

  --- Show the tree again after any change to what's waiting, while the sidebar is open
  function panel.RefreshTree()
    if not (PanelIsOpen() and panel.target) then
      return
    end
    ReloadTree()
    M.RefreshProperties()
  end

  -- A mark or a lever changed on another of the player's accounts
  Core.AccountSync.OnArrived(panel.RefreshTree)

  -- It follows the height of the window it's docked on
  panel.win:SetScript(
    "OnSizeChanged",
    Core.Guard(M, "fitting the groups sidebar", function()
      if panel.target and not M.IsPanelCollapsed() then
        LayoutPanel()
      end
    end)
  )
end

--[[
  Show the sidebar or put it away, after the bags opened or closed or the player opened or shut it.
  It's there only while the bags are open and the player has it open. Shut, nothing of it shows.
]]
function M.PanelChanged()
  if PanelIsOpen() then
    if not panel then
      CreatePanel()
    end

    panel:Dock(M.dockTarget, OpensOnLeft())
    OpenPanelTree()
  elseif panel then
    panel:Dock(nil)
    panel.tree:StopLocating()

    -- What Properties sets waits in the sidebar's foot, so it shuts too
    M.HideProperties()
  end

  -- The waiting changes move with it: shut, the bags show the footer's Sync and Cancel
  RefreshWaiting()
  UI.GroupPanelChanged()
end

--[[
  Cancel the changes still waiting when the bags close (Esc too), and leave no popup on the screen. Chat says so, but
  not when all that's left waiting is a group's own Do Not Sell change.
  Do Not Sell changes stay waiting: cancelling them would leave TSM free to post the item, and the bags close when the
  auction house opens.
  This runs one frame after the bags close. A reload or logout hides the bags on its way out too, and no frame runs
  after that, so its own exit hook cancels them instead and the next login says how many.
]]
local function CancelAfterBagsClosed()
  if M.dockTarget ~= nil or Core.Sync.IsReloading() or M.WaitingCount() == 0 then
    return
  end

  -- Written while they're still there to count
  local waiting = WaitingText(M.WaitingCount())
  local dnsWaiting = M.DNSWaiting()
  M.CancelPending(true)
  if M.WaitingCount() == 0 then
    M:Print(("Bags closed: %s cancelled."):format((waiting:gsub(" waiting$", ""))))
  elseif dnsWaiting > 0 then
    -- The Do Not Sell moves were kept
    M:Print(BAGS_CLOSED_SYNC_WAITS)
  end
end

--- Follow RT Bags' window as it opens (win) and closes (nil)
local function OnBagsWindow(win)
  local wasClosed = win == nil and M.dockTarget ~= nil
  if win then
    -- A reload the game refused doesn't keep the moves safe for ever
    Core.Sync.SetReloading(false)
  end

  M.dockTarget = win
  if not win and panel then
    panel.selected, panel.selectedItem = nil, nil
  end

  if wasClosed and not Core.Sync.IsReloading() and M.WaitingCount() > 0 then
    C_Timer.After(0, Core.Guard(M, "cancelling the group changes your bags closed on", CancelAfterBagsClosed))
  end

  M.PanelChanged()

  -- Do TSM's groups and ours match? Asked once the sidebar has docked, and it draws again when they didn't
  if win then
    Core.Sync.Check("bags")
  end
end

--- Open the sidebar or shut it (the bags' Groups button)
function M.TogglePanel()
  if not M.dockTarget then
    return
  end
  M.db.global.panelCollapsed = not M.IsPanelCollapsed()
  M.PanelChanged()
end

--- Start the sidebar beside the bags (M:OnEnable calls this)
function M.EnableUI()
  -- isOpen is the player's saved choice, so it's right even while the bags are still opening
  UI.SetGroupPanel({
    toggle = M.TogglePanel,
    isOpen = function() return not M.IsPanelCollapsed() end,
    isOnLeft = OpensOnLeft,
    minHeight = PANEL_MIN_HEIGHT,
    module = M,
  })
  UI.OnDockWindow(DOCK_NAME, Core.Guard(M, "docking the groups sidebar on your bags", OnBagsWindow))

  -- No click hook on bag items: a click in the bags is the game's, with Alt or not
  M.EnableLocate()
end
