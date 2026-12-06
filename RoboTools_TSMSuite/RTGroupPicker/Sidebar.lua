-- RT Group Picker: what you see, part 2 (Picker.lua has the waiting-moves bar and the picker popup): the sidebar.

local _, ns = ...
local Core, M = ns.Core, ns.RTGroupPicker
local UI, Theme = Core.UI, Core.Theme
local SIZE = Theme.SIZE
local Parts = M.pickerParts
local AddWaitingControls, WaitingText, RefreshBar = Parts.AddWaitingControls, Parts.WaitingText, Parts.RefreshBar
local PanelIsOpen, OpensOnLeft = Parts.PanelIsOpen, Parts.OpensOnLeft
local BAR_HEIGHT, OPEN_LEVELS = Parts.barHeight, Parts.openLevels
local panel -- the sidebar beside the bags (a UI.SidePanel, made in CreatePanel; also M.panel, for Picker.lua)

-- ============================================================================
-- The sidebar: your TSM groups beside your bags. A side panel (the core's, like RT Mail's and RT Mat Link's)
-- docked on RT Bags' window while that's open. The bags offer their window through the core
-- (UI.OnDockWindow), so the two modules never call each other. It sits flush against the bags, and only shows
-- once the bags' Groups button opens it (that button, or its own arrow, shuts it again).
-- Open: your folders like a file browser (the core's file system: RT folders and TSM groups in one tree), each with
-- its eye (which folders show as sections in the bags). Drag an item from the bags onto a folder to move it there
-- (or drop it on the item line, then click a folder); drag a folder onto another to move it inside; right-click a
-- folder for New folder, Rename, Delete and Do Not Sell, or the empty room under the folders for a new one at the
-- top. A right-click in the bags only ever uses the item: nothing of ours is on it. Ungroup, under the tree, takes
-- an item out of its folder. TSM changes wait in its foot for Confirm & Reload.
-- Under the groups: the parts of the bags that aren't groups (the RoboTools flags, then Equipment sets, Quest,
-- Keys), as rows another module offers through the core (UI.sectionList: RT Bags'). Each has the same eye, a
-- click on its name renames it, and a right-click opens its menu (Hide / Show, Rename, Open in Flag Editor), so
-- everything the bags show is named and switched in this one place.
-- Where there's no bags window to dock on (another bag addon, RT Bags off), the picker above is used.
-- While it's docked the panel also carries the item it's working on: panel.itemString, panel.link and
-- panel.current (that item's group path now, nil = none).
-- ============================================================================

local DOCK_NAME = "bags" -- the window it docks on, as RT Bags names it for the core
local PANEL_WIDTH = SIZE.panel
local PANEL_EDGE = 10 -- the sidebar's edge to what's in it
local PANEL_ICON_SIZE, PANEL_ICON_GAP = 18, 6 -- the picked item's icon, left in the title strip, and its gap
-- The tree's top: right under the title strip, so its search row is level with the bags' search row
local PANEL_TREE_TOP = SIZE.windowTitle
-- The least the tree keeps: its search box, the note under it and a few rows
local PANEL_TREE_LEAST = UI.GROUP_TREE_MIN_HEIGHT + UI.GROUP_TREE_NOTE_ROOM
-- One button row's room under the tree: + New group, then Ungroup with Add to DNS (and the Undo button's row)
local PANEL_UNGROUP_ROOM = 32
local PANEL_START_HEIGHT = 400 -- its height until the window it's docked on says its own
local PANEL_TITLE, PANEL_HINT = "Group Picker", "Drag an item onto a group."
local PANEL_FLASH_ALPHA, PANEL_FLASH_SECONDS = 0.5, 0.8 -- the flash behind the title strip when a new item lands
local LIST_TITLE_HEIGHT, LIST_GAP = 18, 10 -- the section list's heading, and the room above it (the draggable strip)
-- the popup that asks for a name (Esc closes windows by name)
local TEXT_POPUP_NAME = "RoboTools_RTGroupPickerTextPopup"
local DELETE_CONFIRM_NAME = "ROBOTOOLS_RTGROUPPICKER_DELETE_FOLDER" -- the popup that asks before a folder is deleted
-- The least height the sidebar needs: its title strip, a few groups, the section list, the buttons and the
-- waiting moves. On bags shorter than that (a new character's) it keeps this height instead of the bags'.
local PANEL_MIN_HEIGHT = 502

-- Shut until the player opens it with the Groups button (saved: false = open)
function M.IsPanelCollapsed()
  return M.db.global.panelCollapsed ~= false
end

-- Asks for one line of text (a section's new name, a new group's name) in the core's own small popup, made the
-- first time it's needed. onAccept(text) gets what was typed.
local function AskText(title, text, onAccept)
  if not M.textPopup then
    M.textPopup = UI.TextPopup(TEXT_POPUP_NAME, { module = M, context = "taking a name typed in the sidebar",
      window = function() return panel and panel.win end })
  end
  M.textPopup:Ask(title, text, onAccept)
end

-- Renaming a row of the section list (an empty name puts the row's own name back)
local function AskSectionName(key, label)
  AskText(("Name for %s in your bags"):format(label), label, function(name)
    local sectionList = UI.sectionList
    if not sectionList then return end
    Core.SafeCall(sectionList.module, "renaming a section of your bags", sectionList.rename, key, name)
    if panel and panel.RefreshSectionList then panel.RefreshSectionList() end
  end)
end

-- The group "+ New group" makes its group inside: the item's group while the sidebar is on an item, else the
-- group picked in the tree with a click, else none ("", the top level: an item in no group, or in an equipment
-- set only, has no group to go inside)
local function NewGroupParent()
  local picked = panel and ((panel.itemString and panel.current) or panel.selected)
  return (picked and Core.FileSystem.Exists(picked)) and picked or ""
end

-- Asks for a new folder's name and makes it inside `parent` ("" = the top level): an RT folder, or a TSM group when
-- inTSM. Says where it goes.
local function AskNewFolder(parent, inTSM)
  local kind = inTSM and "TSM group" or "folder"
  local title = parent == "" and ("New %s at the top level"):format(kind)
    or ("New %s inside %s"):format(kind, M.FormatPath(parent))
  AskText(title, "", function(name) M.CreateNewGroup(name, parent, inTSM) end)
end

-- The "new" entries for a place ("" = the top level): a folder always, a TSM group where one can go (the top
-- level, or inside a TSM group)
local function NewEntries(parent)
  local entries = { { label = "New folder", onPick = function() AskNewFolder(parent, false) end } }
  if parent == "" or Core.FileSystem.IsTSMFolder(parent) then
    entries[#entries + 1] = { label = "New TSM group", onPick = function() AskNewFolder(parent, true) end }
  end
  return entries
end

-- "+ New folder": the same choice as the right-click menu, for the folder picked (or the item's)
local function AskNewGroupName()
  UI.OpenMenu(panel.newGroup, NewEntries(NewGroupParent()), M, "making a new folder")
end

-- The title strip (the item it's working on, with its icon, or the sidebar's name) and the note under the search
-- box (that item's group, or what the sidebar is for)
local function RefreshPanelItem()
  local hasItem = panel.itemString ~= nil
  panel.current = hasItem and M.CurrentGroup(panel.itemString) or nil
  if hasItem then panel.selected = nil end -- (an item picked: its own group is what a new group goes in)
  panel.icon:SetShown(hasItem)
  if hasItem then panel.icon:SetTexture(Core.Item.Icon(panel.itemString)) end
  -- (centered like the bags' name; with the icon on the left, the same room is kept on the right)
  local edgeRoom = PANEL_EDGE + (hasItem and (PANEL_ICON_SIZE + PANEL_ICON_GAP) or 0)
  UI.PlaceWindowTitle(panel.title, panel.body, edgeRoom, edgeRoom)
  panel.title:SetText(hasItem and panel.link or PANEL_TITLE)
  panel.note:SetText(hasItem and M.GroupLine(panel.itemString, panel.current) or PANEL_HINT)
  if panel.RefreshDNSButton then panel.RefreshDNSButton() end
end

-- The room the group tree and the section list share (the line between them is LIST_GAP of it), and the least
-- each keeps while that line is dragged: the tree its search box and a few rows, the list its heading and two rows
local splitSpace = 0
local function ListLeast() return LIST_TITLE_HEIGHT + UI.SPLIT_MIN_ROWS * SIZE.tsmRow end

-- How tall the section list is: all of it (its heading and every row) until the player drags the line, then
-- wherever they put it (empty room under the rows is fine, like the mail boxes); never so tall the tree is under
-- its least
local function ListHeight()
  local list = panel.sectionList
  if not list:IsShown() then return 0 end
  local wanted = list.height
  local share = M.db.global.panelSplit
  local height = share and (splitSpace - UI.SplitTop(share, splitSpace, PANEL_TREE_LEAST, ListLeast()))
    or wanted
  return math.max(math.min(height, splitSpace - PANEL_TREE_LEAST), math.min(ListLeast(), wanted))
end

-- Fits the tree between the lines on top and what's under it: the section list (scrolling when the player gave
-- it less room than its rows need), the Ungroup row and, while it shows, the waiting moves' foot
local function LayoutPanel()
  local height = tonumber(panel.win.GetHeight and panel.win:GetHeight()) or 0
  if height <= 0 then height = PANEL_START_HEIGHT end
  local footRoom = panel.foot:IsShown() and BAR_HEIGHT or 0
  local undoRoom = panel.undo:IsShown() and PANEL_UNGROUP_ROOM or 0 -- (its row sits right above the foot)
  panel.undo:ClearAllPoints()
  panel.undo:SetPoint("BOTTOMLEFT", panel.body, "BOTTOMLEFT", PANEL_EDGE, PANEL_EDGE + footRoom)
  panel.ungroup:ClearAllPoints()
  panel.ungroup:SetPoint("BOTTOMLEFT", panel.body, "BOTTOMLEFT", PANEL_EDGE, PANEL_EDGE + footRoom + undoRoom)
  panel.newGroup:ClearAllPoints() -- (its own row, right above Ungroup and the DNS button)
  panel.newGroup:SetPoint("BOTTOMLEFT", panel.ungroup, "TOPLEFT", 0, PANEL_EDGE)
  local room = height - PANEL_TREE_TOP - 2 * PANEL_UNGROUP_ROOM - undoRoom - footRoom - PANEL_EDGE
  splitSpace = room - LIST_GAP
  local listHeight = ListHeight()
  panel.sectionList.givenHeight = listHeight
  panel.sectionList:ClearAllPoints()
  panel.sectionList:SetPoint("BOTTOMLEFT", panel.newGroup, "TOPLEFT", 0, LIST_GAP)
  panel.sectionList:SetHeight(math.max(listHeight, 1))
  local scroll = panel.sectionList.scroll
  UI.SetListHeight(scroll, panel.sectionList.child, scroll.contentHeight or 0) -- (the scrollbar, for the new room)
  -- (the line sits in the gap right above the list)
  if panel.split then
    panel.split:ClearAllPoints()
    panel.split:SetPoint("BOTTOMLEFT", panel.sectionList, "TOPLEFT", 0, 0)
    panel.split:SetWidth(PANEL_WIDTH - 2 * PANEL_EDGE)
    panel.split:SetHeight(LIST_GAP)
    panel.split:SetShown(panel.sectionList:IsShown())
  end
  panel.tree:Resize(PANEL_WIDTH - 2 * PANEL_EDGE, room - (listHeight > 0 and (listHeight + LIST_GAP) or 0))
end

-- A short flash behind the two top lines: the sidebar is on another item now (it fades out on its own, and
-- nothing keeps running once it's gone)
local function FlashPanelItem()
  local flash = panel.flash
  flash.secondsLeft = PANEL_FLASH_SECONDS
  flash.fill:SetAlpha(PANEL_FLASH_ALPHA)
  flash.fill:Show()
  flash:Show() -- (its OnUpdate, which fades the fill, only runs while it's shown)
end

-- Moves an item to path (nil = out of its group) from the sidebar, which then shows that item and its new group
local function PanelAssign(itemString, link, path)
  if not itemString then return end
  local isNewItem = itemString ~= panel.itemString
  if path == nil and M.CurrentGroup(itemString) == nil then -- (Ungroup on an item in no group: say so)
    M:Print(("%s is in no group already."):format(link or itemString))
  end
  M.Assign(itemString, path, link)
  panel.itemString, panel.link = itemString, link
  UI.SetPickedItem(link) -- (anything that follows the picked item, like the Flag Editor's test item)
  RefreshPanelItem()
  panel.tree:SetCurrent(panel.current)
  if isNewItem then FlashPanelItem() end
end

-- Sets a hand-set flag ("dns" or "equipment", M.LIST_FLAGS) on an item from the sidebar (dropped on the flag's row;
-- toggle = the row's menu or the button: add or remove, whichever the item needs), which then shows that item
local function PanelListFlag(listFlag, link, toggle)
  local itemString = M.ItemString(link)
  local flag = M.LIST_FLAGS[listFlag]
  if not (itemString and flag) then return end
  if toggle then flag.toggle(itemString, link) else flag.add(itemString, link) end
  local isNewItem = itemString ~= panel.itemString
  panel.itemString, panel.link = itemString, link
  UI.SetPickedItem(link)
  RefreshPanelItem()
  panel.tree:SetCurrent(panel.current)
  if isNewItem then FlashPanelItem() end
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
  -- Which groups the tree has shut: the same ones are shut after it (the moved branch's keep theirs)
  local shut = {}
  for path, isShut in pairs(panel.tree.collapsed) do shut[path] = isShut end
  local newPath = M.MoveFolder(from, toParent) -- (says why in chat when it can't)
  if not newPath then return end
  for path, wasOn in pairs(eyes) do
    local movedPath = M.MovedGroupPath(path, from, newPath)
    Core.SafeCall(toggle.module, "keeping a moved group's switch", function()
      if (toggle.isOn(movedPath) and true or false) ~= wasOn then toggle.set(movedPath, wasOn) end
    end)
  end
  if panel.selected then panel.selected = M.MovedGroupPath(panel.selected, from, newPath) end
  RefreshPanelItem()
  panel.tree:Open(newPath) -- (your groups again)
  local collapsed = {}
  for path, isShut in pairs(shut) do collapsed[M.MovedGroupPath(path, from, newPath)] = isShut end
  -- (the groups it landed in are open, so it's there to see)
  for _, parent in ipairs(M.GroupsAbove(newPath)) do collapsed[parent] = nil end
  panel.tree.collapsed = collapsed
  panel.tree:SetCurrent(panel.current or panel.selected)
  LayoutPanel()
end

-- The sidebar was just opened: your groups as they are now (the item's branch open), and the section list
local function OpenPanelTree()
  RefreshPanelItem()
  panel.RefreshFoot(M.WaitingCount())
  panel.sectionList.Refresh()
  panel.tree:Open(panel.current or panel.selected)
  LayoutPanel()
end

function M.RefreshOpenPanel()
  if panel and PanelIsOpen() then OpenPanelTree() end
end

-- "+ New group": makes a group inside `parent` (the top level when left out; it waits for the reload, like a move) and,
-- when the sidebar is on an item, puts that item in it. Its eye is on, so it shows in the bags wherever it is.
-- Says why in chat when the name won't do. Returns the new group's path, or nil.
function M.CreateNewGroup(name, parent, inTSM)
  local path = M.NewFolder(name, parent, inTSM) -- (says why in chat when it can't)
  if not path then return nil end
  local toggle = UI.groupToggle
  if toggle then
    Core.SafeCall(toggle.module, "showing a new group in your bags", function()
      if not toggle.isOn(path) then toggle.set(path, true) end
    end)
  end
  if panel and PanelIsOpen() then
    panel.tree:Open(path) -- (your groups again, the new one's branch open)
    if panel.itemString then
      PanelAssign(panel.itemString, panel.link, path)
    else
      panel.tree:SetCurrent(nil)
    end
    LayoutPanel()
  end
  return path
end

-- Shows the folders again after a change, keeping the ones the player opened or shut as they were (a renamed or
-- moved folder's under its new path), with `focus`'s branch open
local function ReopenTree(focus, from, to)
  local shut = {}
  for path, isShut in pairs(panel.tree.collapsed) do
    shut[(from and to) and M.MovedGroupPath(path, from, to) or path] = isShut
  end
  panel.tree:Open(focus)
  for path, isShut in pairs(shut) do panel.tree.collapsed[path] = isShut end
  if focus then
    for _, parent in ipairs(M.GroupsAbove(focus)) do panel.tree.collapsed[parent] = nil end
  end
  panel.tree:SetCurrent(panel.current or panel.selected)
  LayoutPanel()
end

-- Renames a folder from its menu (the sidebar keeps the item's and the picked folder's place in it)
local function AskRename(path)
  AskText(("Rename %s"):format(M.FormatPath(path)), Core.FileSystem.Name(path), function(name)
    local newPath = M.RenameFolder(path, name)
    if not newPath then return end
    if panel.selected then panel.selected = M.MovedGroupPath(panel.selected, path, newPath) end
    RefreshPanelItem()
    ReopenTree(newPath, path, newPath)
  end)
end

-- A folder's right-click menu: new folders inside it, Rename, Delete (an RT folder), Do Not Sell on or off (the
-- tree adds Show / Hide in bags and Open in TSM Groups)
local function FolderMenu(path)
  local entries = {}
  for _, entry in ipairs(NewEntries(path)) do
    entries[#entries + 1] = { label = entry.label .. " inside", onPick = entry.onPick }
  end
  entries[#entries + 1] = { label = "Rename", onPick = function() AskRename(path) end }
  local isRTOnly = Core.FileSystem.IsRTFolder(path) and not Core.FileSystem.IsTSMFolder(path)
  if isRTOnly then
    entries[#entries + 1] = { label = "Delete", onPick = function()
      UI.ShowConfirm(DELETE_CONFIRM_NAME, M.FormatPath(path), nil, path)
    end }
  end
  local isDNS = M.IsFolderDNS(path)
  entries[#entries + 1] = { label = isDNS and "Remove Do Not Sell" or "Do Not Sell", onPick = function()
    if M.SetFolderDNS(path, not isDNS) then
      RefreshPanelItem()
      panel.tree:Refresh()
    end
  end }
  return entries
end

local function CreatePanel()
  -- (no arrow tab or gear of its own: the bags' Groups button opens and shuts it, and shut it isn't shown)
  panel = UI.SidePanel({ name = "Groups", module = M, width = PANEL_WIDTH, flush = true, hideToggle = true,
    minHeight = PANEL_MIN_HEIGHT,
    collapsed = M.IsPanelCollapsed,
    setCollapsed = function(collapsed) M.db.global.panelCollapsed = collapsed and true or false end,
    onToggle = function() M.PanelChanged() end })
  M.panel = panel
  local body = panel.body
  -- (behind the title strip: flashes when the sidebar lands on another item)
  -- (the fill is the body's own, so it sits behind the text; the small frame only times its fade)
  panel.flash = CreateFrame("Frame", nil, body)
  panel.flash:SetSize(1, 1)
  panel.flash:SetPoint("TOPLEFT", body, "TOPLEFT", 0, 0)
  panel.flash.fill = body:CreateTexture(nil, "BACKGROUND")
  panel.flash.fill:SetPoint("TOPLEFT", body, "TOPLEFT", 4, -4)
  panel.flash.fill:SetPoint("BOTTOMRIGHT", body, "TOPRIGHT", -4, -(PANEL_TREE_TOP - 4))
  local function PaintFlash() panel.flash.fill:SetColorTexture(Theme.Color("accent")) end
  PaintFlash()
  Theme.OnRefresh(PaintFlash)
  panel.flash:SetScript("OnUpdate", Core.Guard(M, "fading the sidebar's flash", function(self, sinceLastFrame)
    self.secondsLeft = (self.secondsLeft or 0) - (tonumber(sinceLastFrame) or PANEL_FLASH_SECONDS)
    if self.secondsLeft <= 0 then
      self.fill:Hide()
      self:Hide()
    else
      self.fill:SetAlpha(PANEL_FLASH_ALPHA * self.secondsLeft / PANEL_FLASH_SECONDS)
    end
  end))
  panel.flash.fill:Hide()
  panel.flash:Hide()
  panel.sectionList = M.sectionListParts.Create(body, { width = PANEL_WIDTH - 2 * PANEL_EDGE,
    titleHeight = LIST_TITLE_HEIGHT, askName = AskSectionName, onListFlag = PanelListFlag,
    pickedItem = function() return panel.itemString, panel.link end })
  panel.RefreshSectionList = panel.sectionList.Refresh
  -- The line between the groups and the rows under them: drag it to give one more room (the rows scroll when
  -- they get less than they need), right-click for all the rows showing again
  panel.split = UI.SplitHandle(body, { module = M, context = "resizing the groups and the rows under them",
    share = function() return splitSpace > 0 and (splitSpace - ListHeight()) / splitSpace or 0.5 end,
    space = function() return splitSpace end,
    minTop = PANEL_TREE_LEAST, minBottom = ListLeast,
    save = function(share) M.db.global.panelSplit = share end,
    apply = LayoutPanel })
  panel.icon = body:CreateTexture(nil, "ARTWORK")
  panel.icon:SetSize(PANEL_ICON_SIZE, PANEL_ICON_SIZE)
  panel.icon:SetPoint("LEFT", body, "TOPLEFT", PANEL_EDGE, -UI.WINDOW_TITLE_MIDDLE)
  -- (the same name style and spot as the bags' own, so the two windows' names sit on one line)
  panel.title = Theme.Text(body:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "windowName")

  panel.tree = UI.GroupTree(body, { width = PANEL_WIDTH - 2 * PANEL_EDGE, module = M,
    context = "moving an item to a folder", openLevels = OPEN_LEVELS, groupToggle = true, note = true,
    rowFields = M.GroupDevFields,
    nodes = M.FolderTree, -- (RT folders and TSM groups together: the core's file system)
    rowMenu = FolderMenu,
    emptyMenu = function() return NewEntries("") end,
    -- A click on a group moves the item the sidebar is working on (a click on the group it's in takes it
    -- out of it). With no item, it picks the group + New group goes inside (gold; a second click lets go of it).
    onPick = function(path)
      if not panel.itemString then
        panel.selected = panel.selected ~= path and path or nil
        panel.tree:SetCurrent(panel.selected)
        return
      end
      if path == panel.current then path = nil end
      PanelAssign(panel.itemString, panel.link, path)
    end,
    -- (the checkmark is only for the group the item is in; a group picked for + New group is just gold)
    isChecked = function(path) return panel.current ~= nil and path == panel.current end,
    -- A group dragged onto another (or onto the search box: the top level) goes inside it, and waits for the reload
    onMoveGroup = PanelMoveGroup,
    canMoveGroup = function(from, toParent) return M.CheckMoveFolder(from, toParent) ~= nil end,
    onDrop = function(path, link) PanelAssign(M.ItemString(link), link, path) end })
  panel.tree:SetPoint("TOPLEFT", body, "TOPLEFT", PANEL_EDGE, -PANEL_TREE_TOP)
  panel.note = panel.tree.note -- (the item's group, or the hint: under the search box, out of the title strip)

  -- Under the tree: + New group on a row of its own, then Ungroup and Add to DNS / Remove from DNS side by side
  local halfWidth = (PANEL_WIDTH - 3 * PANEL_EDGE) / 2
  panel.newGroup = UI.Button(body, PANEL_WIDTH - 2 * PANEL_EDGE)
  panel.newGroup:SetText("+ New folder")
  panel.newGroup:SetScript("OnClick", Core.Guard(M, "choosing a new folder", AskNewGroupName))
  UI.AddTip(panel.newGroup, "+ New folder", "Makes a folder inside the one you clicked in the list (or the item's " ..
    "own), else at the top level: an RT folder (RoboTools only, saved at once) or a TSM group (TSM gets it at the " ..
    "next Confirm & Reload). Type Food > Fish for a folder inside a folder. With an item picked, it goes in. " ..
    "Right-click a folder, or the empty room under them, for the same.", M)
  -- (asked before an RT folder is deleted from its menu: its items go up a level)
  UI.Confirm(DELETE_CONFIRM_NAME, "Delete the folder %s? The folders in it go too; their items move up a level.",
    function(_, path)
      if M.DeleteFolder(path) then
        if panel.selected and Core.FileSystem.IsUnder(panel.selected, path) then panel.selected = nil end
        RefreshPanelItem()
        ReopenTree(Core.FileSystem.Parent(path) ~= "" and Core.FileSystem.Parent(path) or nil)
      end
    end, { accept = "Delete", module = M, context = "deleting a folder",
      window = function() return panel and panel.win end })
  -- Ungroup: takes the item in hand (dropped or clicked onto it) out of its group, else the item it's working on
  panel.ungroup = UI.Button(body, halfWidth)
  panel.ungroup:SetText("Ungroup")
  local ungroup = Core.Guard(M, "taking an item out of its TSM group", function()
    local link = Core.Item.CursorLink()
    if link then
      Core.Item.ClearCursor()
      PanelAssign(M.ItemString(link), link, nil)
    elseif panel.itemString then
      PanelAssign(panel.itemString, panel.link, nil)
    end
  end)
  panel.ungroup:SetScript("OnClick", ungroup)
  panel.ungroup:SetScript("OnReceiveDrag", ungroup)
  UI.AddTip(panel.ungroup, "Ungroup", "Drop an item here to take it out of its TSM group.", M)
  -- Add to DNS / Remove from DNS: the DNS flag for the item in hand (dropped or clicked onto it, added), else the
  -- item the sidebar is working on (whichever it needs)
  panel.dns = UI.Button(body, halfWidth)
  panel.dns:SetPoint("LEFT", panel.ungroup, "RIGHT", PANEL_EDGE, 0)
  local function DNSButton()
    local link = Core.Item.CursorLink()
    if link then
      Core.Item.ClearCursor()
      PanelListFlag("dns", link)
    elseif panel.itemString then
      PanelListFlag("dns", panel.link, true)
    end
  end
  panel.dns:SetScript("OnClick", Core.Guard(M, "flagging an item DNS", DNSButton))
  panel.dns:SetScript("OnReceiveDrag", Core.Guard(M, "flagging a dropped item DNS", DNSButton))
  UI.AddTip(panel.dns, ("DNS (%s)"):format(Core.Config.DNS_TIP), "A DNS item is kept: never mailed, never " ..
    "suggested for the AH, the vendor or disenchanting, and shown in the DNS box of your bags. Drop an item here, " ..
    "or click it first. Click again to take it off.", M)
  function panel.RefreshDNSButton()
    panel.dns:SetText(Core.DoNotSell.IsDNS(panel.itemString) and "Remove from DNS" or "Add to DNS")
    panel.sectionList.RefreshChecks() -- (and the check mark on the DNS row)
  end
  panel.RefreshDNSButton()
  -- (the list changes on its own too: the login sync, the bags' menu, the picker popup)
  Core.DoNotSell.OnChanged(function() if panel then panel.RefreshDNSButton() end end)
  -- Undo last group moves: shows only after a reload moved groups, and while no group move is waiting
  panel.undo = UI.Button(body, PANEL_WIDTH - 2 * PANEL_EDGE)
  panel.undo:SetText("Undo last group moves")
  panel.undo:SetScript("OnClick", Core.Guard(M, "undoing the last group moves", function()
    local count, why = M.UndoLastMoves()
    if why then M:Print(why) end
    if count then
      panel.tree:Open(panel.current or panel.selected)
      LayoutPanel()
    end
  end))
  UI.AddTip(panel.undo, "Undo last group moves", "Puts the groups the last reload moved back where they were. " ..
    "TSM gets that at the next reload, like any other move.", M)
  panel.undo:Hide()

  -- The waiting moves, at the very bottom while there are any
  panel.foot = CreateFrame("Frame", nil, body)
  panel.foot:SetPoint("BOTTOMLEFT", body, "BOTTOMLEFT", 0, 0)
  panel.foot:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", 0, 0)
  panel.foot:SetHeight(BAR_HEIGHT)
  panel.foot:Hide()
  AddWaitingControls(panel.foot, nil)
  function panel.RefreshFoot(count)
    panel.foot.label:SetText(WaitingText(count))
    local shouldShow = count > 0
    local shouldShowUndo = M.CanUndoMoves() and M.GroupMoveCount() == 0
    local changed = shouldShow ~= (panel.foot:IsShown() and true or false)
      or shouldShowUndo ~= (panel.undo:IsShown() and true or false)
    panel.foot:SetShown(shouldShow)
    panel.undo:SetShown(shouldShowUndo)
    if changed then LayoutPanel() end
  end
  -- (it follows the height of the window it's docked on)
  panel.win:SetScript("OnSizeChanged", Core.Guard(M, "fitting the groups sidebar", function()
    if panel.target and not M.IsPanelCollapsed() then LayoutPanel() end
  end))
end

-- Shows the sidebar or puts it away, after the bags opened or closed or the player opened or shut it. It's
-- there only while the bags are open and the player has it open; shut, nothing of it shows (the bags' Groups
-- button brings it back). It goes flush on the bags' left where the screen has room for it (the bags sit on
-- the right of the screen unless they were moved), else on their right.
function M.PanelChanged()
  if PanelIsOpen() then
    if not panel then CreatePanel() end
    panel:Dock(M.dockTarget, OpensOnLeft())
    OpenPanelTree()
  elseif panel then
    panel:Dock(nil)
  end
  RefreshBar() -- (the waiting moves change places with it)
end

-- RT Bags' window opened (win) or closed (nil). Closing the bags (Esc too) with changes still waiting
-- cancels them, one chat line saying so: no floating confirm box is left in the middle of the screen (bundle 1c).
-- Except the DNS moves (a DNS item on its way into TSM's DNS group): those stay, with the waiting-moves bar up and
-- one line saying so, because cancelling them would leave TSM free to post a DNS item (the bags close when the
-- auction house opens).
local function OnBagsWindow(win)
  local wasClosed = win == nil and M.dockTarget ~= nil
  if win then M.isReloading = false end -- (a reload the game refused doesn't keep the moves safe for ever)
  M.dockTarget = win
  if not win and panel then panel.itemString, panel.link, panel.selected = nil, nil, nil end
  if wasClosed and not M.isReloading and M.WaitingCount() > 0 then
    local waiting = WaitingText(M.WaitingCount()) -- ("2 TSM group changes waiting", said before they're gone)
    local dnsWaiting = M.DNSWaiting()
    M.CancelPending(true)
    if M.WaitingCount() == 0 then
      M:Print(("Bags closed: %s cancelled."):format((waiting:gsub(" waiting$", ""))))
    elseif dnsWaiting > 0 then
      M:Print(("Bags closed. %d %s item%s still waiting to reach TSM's %s group (kept, not cancelled): Confirm & " ..
        "Reload puts %s there."):format(dnsWaiting, Core.Config.DNS_NAME, dnsWaiting == 1 and "" or "s",
        Core.Config.DNS_GROUP, dnsWaiting == 1 and "it" or "them"))
    end
  end
  M.PanelChanged()
end

-- Opens the sidebar, or shuts it (the Groups button on the bags)
function M.TogglePanel()
  if not M.dockTarget then return end
  M.db.global.panelCollapsed = not M.IsPanelCollapsed()
  M.PanelChanged()
end

-- Opens the sidebar on an item while the bags are open (the picker popup and /rts commands use it). Returns false
-- where there's no bags window for it.
function M.ShowInPanel(link)
  if not M.dockTarget then return false end
  local itemString = M.ItemString(link)
  if not itemString then return false end
  local items, why = M.ItemsTable()
  if not items then
    M.Warn(why)
    return true
  end
  M.db.global.panelCollapsed = false
  if not panel then CreatePanel() end
  local isNewItem = itemString ~= panel.itemString
  panel.itemString, panel.link = itemString, link
  UI.SetPickedItem(link)
  M.PanelChanged()
  if isNewItem then FlashPanelItem() end
  return true
end

-- ============================================================================
-- Start up (from M:OnEnable in RTGroupPicker.lua)
-- ============================================================================

function M.EnableUI()
  Parts.CreateBar()
  -- The sidebar beside the bags: the bags' Groups button opens it, and it docks whenever their window opens
  -- (isOpen: the player's open / shut, saved, so it's right even while the bags are still opening)
  UI.SetGroupPanel({ toggle = M.TogglePanel, isOpen = function() return not M.IsPanelCollapsed() end,
    isOnLeft = OpensOnLeft, minHeight = PANEL_MIN_HEIGHT, module = M })
  UI.OnDockWindow(DOCK_NAME, Core.Guard(M, "docking the groups sidebar on your bags", OnBagsWindow))
  -- (no click hook on bag items: a right-click in the bags only ever uses the item, Robot 2026-12-06; items come in
  -- by dragging them onto a folder)
end

