-- RT Group Picker: what you see, part 2 (Picker.lua has the footer's controls): the sidebar.

local _, ns = ...
local Core, M = ns.Core, ns.RTGroupPicker
local UI, Theme = Core.UI, Core.Theme
local SIZE = Theme.SIZE
local Parts = M.pickerParts
local AddWaitingControls, WaitingText = Parts.AddWaitingControls, Parts.WaitingText
local RefreshWaiting = Parts.RefreshWaiting
local PanelIsOpen, OpensOnLeft = Parts.PanelIsOpen, Parts.OpensOnLeft
local FOOT_HEIGHT = Parts.footHeight
local panel -- the sidebar beside the bags (a UI.SidePanel, made in CreatePanel; also M.panel, for Picker.lua)

-- ============================================================================
-- The sidebar: your TSM groups beside your bags, like a file browser. A side panel (the core's, like RT Mail's and
-- RT Mat Link's) docked on RT Bags' window while that's open. The bags offer their window through the core
-- (UI.OnDockWindow), so the two modules never call each other. It sits flush against the bags, and only shows
-- once the bags' Groups button opens it (that button shuts it again).
-- Open: your groups, columns Name, Type (Sell or Do Not Sell) and the sync mark, each group with its eye (shown as a
-- section in the bags) and, inside it, its items that are in your bags (one row per item).
-- Drag an item from the bags onto a group to move it there (it then shows in the tree); drag an item's row or a
-- group's row onto another group to move it (onto the "Top level" row: an item leaves every group). Right-click a
-- group for New subgroup, Rename, Delete, Do Not Sell, Show / Hide in bags and Properties; an item for Equipment,
-- Take out of group and Properties (Properties.lua); the empty room under the rows for a new group at the top. A click
-- on a row marks it in gold, nothing more. Resting the mouse on an item in the bags makes its row here glow
-- (Locate.lua), and so does moving one. The bags' own clicks stay the game's: nothing of ours is on them. TSM changes
-- wait in its foot for Sync.
-- panel.selected = the group marked, panel.selectedItem = the item marked (its item string): one of the two at most.
-- ============================================================================

local DOCK_NAME = "bags" -- the window it docks on, as RT Bags names it for the core
local PANEL_WIDTH = SIZE.windows.groupsSidebar.width
local PANEL_EDGE = SIZE.pad -- the sidebar's edge to what's in it (a docked panel's)
local OPEN_LEVELS = 0 -- the tree opens with every group shut: only the top-level groups show
-- The tree's top: right under the title strip, so its search row is level with the bags' search row
local PANEL_TREE_TOP = SIZE.windowTitle
-- its height until the window it's docked on says its own
local PANEL_START_HEIGHT = SIZE.windows.groupsSidebar.height
local PANEL_TITLE, PANEL_HINT = "Group Picker", "Drag an item onto a group."
-- The chat line when the bags close on Do Not Sell moves, which stay waiting (the rest are cancelled)
local BAGS_CLOSED_SYNC_WAITS = "Bags closed. A Sync is still waiting: open your bags and click Sync."
-- the popup that asks for a name (Esc closes windows by name)
local TEXT_POPUP_NAME = "RoboTools_RTGroupPickerTextPopup"
local DELETE_CONFIRM_NAME = "ROBOTOOLS_RTGROUPPICKER_DELETE_FOLDER" -- the popup that asks before a group is deleted
-- The least height the sidebar needs: its title strip, a few groups and the waiting moves. On bags shorter than
-- that (a new character's) it keeps this height instead of the bags'.
local PANEL_MIN_HEIGHT = SIZE.windows.groupsSidebar.minHeight

--- Shut until the player opens it with the Groups button (saved: false = open)
function M.IsPanelCollapsed()
  return M.db.global.panelCollapsed ~= false
end

-- Asks for one line of text (a new group's name, a new name) in the core's own small popup, made the first time
-- it's needed. onAccept(text) gets what was typed.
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

--- Asks for a new group's name and makes it inside `parent` ("" = the top level). Says where it goes.
local function AskNewFolder(parent)
  local title = parent == "" and "New group at the top level" or ("New group inside %s"):format(M.FormatPath(parent))
  AskText(title, M.NewGroupName(parent), function(name)
    M.CreateNewGroup(name, parent)
  end)
end

-- Fits the tree between the title strip and, while it shows, the footer (Sync and Cancel). The tree's list takes
-- all of that room, so the empty room under the rows is the list's own.
local function LayoutPanel()
  local height = tonumber(panel.win.GetHeight and panel.win:GetHeight()) or 0
  if height <= 0 then
    height = PANEL_START_HEIGHT
  end

  local footRoom = panel.foot:IsShown() and (tonumber(panel.foot:GetHeight()) or FOOT_HEIGHT) or 0
  panel.tree:Resize(PANEL_WIDTH - 2 * PANEL_EDGE, height - PANEL_TREE_TOP - footRoom - 2 * PANEL_EDGE)
end

-- Opens `path`'s branch (the groups it's in), and with `andPath` the group itself: here, and in the bags and on their
-- page too (one fold everywhere, kitchen T62, N29)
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

-- Each group in a branch keeps its fold through a move or a rename, like its eye: read before the move (FoldsOf),
-- put on the new paths after it (CarryFolds). The folds are the bags' (UI.folds), keyed on the plain name.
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

-- The groups and their items read again (a move, a new item, Do Not Sell), with `path`'s branch open so what
-- changed there is in view
local function ReloadTree(path)
  OpenBranch(path, true)
  panel.tree.current = panel.selected
  panel.tree:Reload()
end

--- Marks an item's row in gold (and no group)
local function SelectItem(itemString, link)
  panel.selected, panel.selectedItem = nil, itemString
  UI.SetPickedItem(link) -- (anything that follows the picked item, like the Flag Editor's test item)
end

-- Moves an item to path (nil = out of its group) from the sidebar, which then shows where it landed: its group open,
-- its row marked and glowing for a while
local function PanelAssign(itemString, link, path)
  if not itemString then
    return
  end

  if path == nil and M.CurrentGroup(itemString) == nil then -- (out of a group it isn't in: say so)
    M:Print(M.NO_GROUP_LINE:format(link or itemString))
  end

  local _, refused = M.Assign(itemString, path, link)
  if refused then
    return
  end -- (it stays where it was, and chat said why)

  SelectItem(itemString, link)
  ReloadTree(M.CurrentGroup(itemString))
  M.LocateMoved(itemString)
end

--- The link a file row's item goes by (its own, else the item string: the game may not have loaded it yet)
local function FileLink(node)
  return node.link or node.itemString
end

--- Groups took new paths (a rename, a move): the marked group and the open Properties go with theirs
local function FollowGroups(newPathOf)
  if panel.selected then
    panel.selected = newPathOf(panel.selected)
  end
  M.MovePropertiesGroup(newPathOf)
end

-- A group dragged onto another group, or onto the top level (toParent = ""): it waits for the reload like a move
-- (its groups keep their eyes), and the sidebar shows where it went.
local function PanelMoveGroup(from, toParent)
  -- Every group in it keeps its eye (the bags' switch for it, when RT Bags offers one): read before the
  -- move, put on the new paths after it
  local toggle = UI.groupToggle
  local eyes = {}
  if toggle then
    for _, path in ipairs(M.GroupsUnder(from)) do
      eyes[path] = Core.SafeCall(toggle.module, "checking a group's switch", toggle.isOn, path) and true or false
    end
  end

  -- Which groups the tree has shut: the same ones are shut after it (the moved branch's keep theirs, in the bags too)
  local shut = {}
  for path, isShut in pairs(panel.tree.collapsed) do shut[path] = isShut end
  local folds = FoldsOf(from)
  local newPath = M.MoveFolder(from, toParent) -- (says why in chat when it can't)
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
  panel.tree:Open(newPath) -- (your groups again)
  local collapsed = {}
  for path, isShut in pairs(shut) do
    collapsed[M.MovedGroupPath(path, from, newPath)] = isShut
  end

  panel.tree.collapsed = collapsed
  OpenBranch(newPath) -- (the groups it landed in are open, so it's there to see)
  panel.tree:SetCurrent(panel.selected)
  LayoutPanel()
end

-- A group dropped right above or below one beside it: the groups that took a new number keep what the tree knew by
-- their old names (shut or open, picked); the eyes follow on their own (they key on the plain name)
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

--- The sidebar was just opened: your groups as they are now (the marked group's or item's branch open, its row in view)
local function OpenPanelTree()
  local item = panel.selectedItem
  panel.foot.Draw() -- (from the state the last redraw worked out: opening asks for nothing new)
  panel.tree:Open(panel.selected or item and M.CurrentGroup(item) or nil)
  panel.tree:SetCurrent(panel.selected) -- (an item marked: its group isn't)
  LayoutPanel()
  if not item then
    return
  end

  for index, shown in ipairs(panel.tree.rows) do -- (a group lists all it holds, so the row can be far down)
    if shown.node.isFile and shown.node.itemString == item then
      panel.tree:ScrollToRow(index)
      break
    end
  end
end

function M.RefreshOpenPanel()
  if panel and PanelIsOpen() then
    OpenPanelTree()
  end
end

-- Makes a group inside `parent` (the top level when left out; it waits for the reload, like a move). Its eye is on,
-- so it shows in the bags wherever it is. Says why in chat when the name won't do. Returns the new group's path,
-- or nil.
function M.CreateNewGroup(name, parent)
  local path = M.NewFolder(name, parent) -- (says why in chat when it can't)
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
    ReloadTree(path) -- (the new one's branch open)
    LayoutPanel()
  end

  return path
end

-- Shows the groups again after a change, keeping the ones the player opened or shut as they were (a renamed or
-- moved group's under its new path), with `focus`'s branch open
local function ReopenTree(focus, from, to)
  local function Moved(path)
    return (from and to) and M.MovedGroupPath(path, from, to) or path
  end

  local shut, opened = {}, {}
  for path, isShut in pairs(panel.tree.collapsed) do
    shut[Moved(path)] = isShut
  end

  -- (the groups the player has open stay open too: a group that lists items would start shut again)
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

--- Renames a group from its menu (a marked group stays marked under its new name)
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

-- A group's right-click menu: New subgroup, Rename, Delete, Do Not Sell on or off, Show / Hide in bags (the tree
-- puts the eye's entry where { eye = true } is) and Properties. Remove Do Not Sell is grayed, with why on its hover,
-- where no group above has a TSM operation to give.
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

-- An item's right-click menu: Equipment (M.LIST_FLAGS; not while it's in Equipment already), Take out of group,
-- Properties. No Do Not Sell: an item gets it from Blizzard or its group.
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

--- The tree: your groups and the items in them (the core's file system)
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
    viewRows = true, -- (the bags' boxes that are no group, Suggest to Full Inventory, in the bags' order)
    folds = true, -- (the bags' folds: a group folds here, in the bags and on their page alike, kitchen T62, N29)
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
    -- A click on a row marks it (gold; a second click on a group lets go of it). It never moves anything: a drag, a
    -- drop and the menus do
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
    isChecked = function()
      return false
    end, -- (a marked group is just gold)

    -- A group dragged onto another (or onto "Top level") goes inside it, and waits for the reload
    onMoveGroup = PanelMoveGroup,
    canMoveGroup = function(from, toParent)
      return M.CheckMoveFolder(from, toParent) ~= nil
    end,
    -- A group dropped on the edge of a group beside it goes right above or below it (its number in TSM)
    onPlaceGroup = PanelPlaceGroup,
    canPlaceGroup = function(from, beside, below)
      return M.CanPlaceFolder(from, beside, below)
    end,
    --- An item's row dragged onto a group moves it there ("Top level": out of every group)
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

local function CreatePanel()
  -- (no arrow tab or gear of its own: the bags' Groups button opens and shuts it, and shut it isn't shown)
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
  local body = panel.body
  -- (the same name style and spot as the bags' own, so the two windows' names sit on one line)
  panel.title = Theme.Text(body:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "windowName")
  UI.PlaceWindowTitle(panel.title, body, PANEL_EDGE, PANEL_EDGE)
  panel.title:SetText(PANEL_TITLE)
  CreateTree(body)

  -- (asked before a group is deleted from its menu: its items go up a level)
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
  -- (the file system changes from elsewhere too: the login upgrade, RT Setup's shape build)
  Core.FileSystem.OnChanged(function()
    if panel and PanelIsOpen() then
      ReloadTree()
      M.RefreshProperties()
    end
  end)

  -- (what is in the bags changed: the tree lists what is there)
  Core.Bags.OnChanged(function()
    if PanelIsOpen() and M.CarriedChanged() then
      panel.RefreshTree()
    end
  end)

  -- (a row whose item the game was still loading gets its name: once a frame, however many came)
  local reloadWaits = false
  M:RegisterEvent("GET_ITEM_INFO_RECEIVED", function(_, itemID, isFound)
    -- (only an item of ours, and only a real answer: asking again for one the game can't find would go round and round)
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

  -- The footer: "Changes wait for Sync.", a count per kind, Sync and Cancel, at the very bottom while RoboTools'
  -- own edits wait or one of its groups needs repairing (the core's UI.SyncFooter, placed here; it redraws itself.
  -- Shut, RT Bags' bottom row has it)
  panel.foot = CreateFrame("Frame", nil, body)
  panel.foot:SetPoint("BOTTOMLEFT", body, "BOTTOMLEFT", 0, 0)
  panel.foot:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", 0, 0)
  panel.foot:SetHeight(FOOT_HEIGHT)
  panel.foot:Hide()
  AddWaitingControls(panel.foot, function() LayoutPanel() end)
  -- (every change to what's waiting: the tree's sync marks and items, while the sidebar is open)
  function panel.RefreshTree()
    if not (PanelIsOpen() and panel.target) then
      return
    end
    ReloadTree()
    M.RefreshProperties()
  end

  Core.AccountSync.OnArrived(panel.RefreshTree) -- (a mark or a lever changed on another of the player's accounts)
  -- (it follows the height of the window it's docked on)
  panel.win:SetScript(
    "OnSizeChanged",
    Core.Guard(M, "fitting the groups sidebar", function()
      if panel.target and not M.IsPanelCollapsed() then
        LayoutPanel()
      end
    end)
  )
end

-- Shows the sidebar or puts it away, after the bags opened or closed or the player opened or shut it. It's
-- there only while the bags are open and the player has it open; shut, nothing of it shows (the bags' Groups
-- button brings it back). It goes flush on the bags' left where the screen has room for it (the bags sit on
-- the right of the screen unless they were moved), else on their right.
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
    M.HideProperties() -- (what it sets waits in the sidebar's foot)
  end

  RefreshWaiting() -- (the waiting moves change places with it)
  UI.GroupPanelChanged() -- (and the footer: shut, the bags show its Sync and Cancel)
end

-- RT Bags' window opened (win) or closed (nil). Closing the bags (Esc too) with changes still waiting
-- cancels them, one chat line saying so: no floating confirm box is left in the middle of the screen.
-- Except the DNS moves (an item on its way into a Do Not Sell group): those stay waiting, with one line saying so,
-- because cancelling them would leave TSM free to post a DNS item (the bags close when the auction house opens).
-- The cancel waits one frame: a reload or logout hides the bags on its way out too, and no frame runs after that, so
-- its own exit hook cancels them instead and the next login says how many.
local function CancelAfterBagsClosed()
  if M.dockTarget ~= nil or Core.Sync.IsReloading() or M.WaitingCount() == 0 then
    return
  end

  local waiting = WaitingText(M.WaitingCount()) -- ("2 TSM group changes waiting", said before they're gone)
  local dnsWaiting = M.DNSWaiting()
  M.CancelPending(true)
  if M.WaitingCount() == 0 then
    M:Print(("Bags closed: %s cancelled."):format((waiting:gsub(" waiting$", ""))))
  elseif dnsWaiting > 0 then
    M:Print(BAGS_CLOSED_SYNC_WAITS) -- (the Do Not Sell moves kept: kitchen T62, N47)
  end
end

local function OnBagsWindow(win)
  local wasClosed = win == nil and M.dockTarget ~= nil
  if win then
    Core.Sync.SetReloading(false) -- (a reload the game refused doesn't keep the moves safe for ever)
  end

  M.dockTarget = win
  if not win and panel then
    panel.selected, panel.selectedItem = nil, nil
  end

  if wasClosed and not Core.Sync.IsReloading() and M.WaitingCount() > 0 then
    C_Timer.After(0, Core.Guard(M, "cancelling the group changes your bags closed on", CancelAfterBagsClosed))
  end

  M.PanelChanged()
  -- (the bags are open: do TSM's groups and ours match? Suite/Sync.lua asks if not. Asked once the sidebar has docked,
  -- so the popup dims it with the bags and centers over both)
  if win then
    Core.Sync.Check("bags")
  end
end

--- Opens the sidebar, or shuts it (the Groups button on the bags)
function M.TogglePanel()
  if not M.dockTarget then
    return
  end
  M.db.global.panelCollapsed = not M.IsPanelCollapsed()
  M.PanelChanged()
end

--- Start up (from M:OnEnable in RTGroupPicker.lua)

function M.EnableUI()
  -- The sidebar beside the bags: the bags' Groups button opens it, and it docks whenever their window opens
  -- (isOpen: the player's open / shut, saved, so it's right even while the bags are still opening)
  UI.SetGroupPanel({
    toggle = M.TogglePanel,
    isOpen = function() return not M.IsPanelCollapsed() end,
    isOnLeft = OpensOnLeft,
    minHeight = PANEL_MIN_HEIGHT,
    module = M,
  })
  UI.OnDockWindow(DOCK_NAME, Core.Guard(M, "docking the groups sidebar on your bags", OnBagsWindow))
  -- (no click hook on bag items: a click in the bags is the game's, Alt or not; items come in by dragging them onto a
  -- group, and resting the mouse on one makes its row glow)
  M.EnableLocate()
end
