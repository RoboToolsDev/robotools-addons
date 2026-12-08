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
-- The sidebar: your TSM groups beside your bags, like a file browser. A side panel (the core's, like RT Mail's and
-- RT Mat Link's) docked on RT Bags' window while that's open. The bags offer their window through the core
-- (UI.OnDockWindow), so the two modules never call each other. It sits flush against the bags, and only shows
-- once the bags' Groups button opens it (that button shuts it again).
-- Open: your groups, columns Name, DNS, Items and the sync mark, each group with its eye (shown as a section in the
-- bags) and, inside it, the items you own that are in it (one row per item). Drag an item from the bags onto a group
-- to move it there (it then shows in the tree); drag an item's row or a group's row onto another group to move it
-- (onto the "Top level" row: an item leaves every group). Right-click a group for New subgroup, Rename, Delete, Do
-- Not Sell, Show / Hide in bags and Properties; an item for Do Not Sell, Equipment, Take out of group and
-- Properties; the empty room under the rows for a new group at the top. A click on an item's row picks it (its name
-- tops the sidebar). A right-click in the bags only ever uses the item: nothing of ours is on it. TSM changes wait in
-- its foot for Confirm & Reload.
-- Where there's no bags window to dock on (another bag addon, RT Bags off), the picker above is used.
-- While it's docked the panel also carries the item it's working on: panel.itemString, panel.link and
-- panel.current (that item's group path now, nil = none).
-- ============================================================================

local DOCK_NAME = "bags" -- the window it docks on, as RT Bags names it for the core
local PANEL_WIDTH = SIZE.panel
local PANEL_EDGE = 10 -- the sidebar's edge to what's in it
local PANEL_ICON_SIZE, PANEL_NOTE_ROOM = 18, 22 -- the picked item's line: icon, room (UAT 1zb r9 N10)
-- The tree's top: right under the title strip, so its search row is level with the bags' search row
local PANEL_TREE_TOP = SIZE.windowTitle
local PANEL_RESYNC_ROOM = 64 -- the out-of-sync row under the tree (after a "Not now"), while it shows
local PANEL_RESYNC_GAP = 6 -- between that row's line and its button
local PANEL_START_HEIGHT = 400 -- its height until the window it's docked on says its own
local PANEL_TITLE, PANEL_HINT = "Group Picker", "Drag an item onto a group."
local PANEL_FLASH_ALPHA, PANEL_FLASH_SECONDS = 0.5, 0.8 -- the flash behind the item's line when a new item lands
-- the popup that asks for a name (Esc closes windows by name)
local TEXT_POPUP_NAME = "RoboTools_RTGroupPickerTextPopup"
local DELETE_CONFIRM_NAME = "ROBOTOOLS_RTGROUPPICKER_DELETE_FOLDER" -- the popup that asks before a group is deleted
local PROPERTIES_NAME = "RoboTools_RTGroupPickerProperties" -- the Properties window
local PROPERTIES_WIDTH, PROPERTIES_HEIGHT = 340, 230
-- The least height the sidebar needs: its title strip, a few groups and the waiting moves. On bags shorter than
-- that (a new character's) it keeps this height instead of the bags'.
local PANEL_MIN_HEIGHT = 502

-- Shut until the player opens it with the Groups button (saved: false = open)
function M.IsPanelCollapsed()
  return M.db.global.panelCollapsed ~= false
end

-- Asks for one line of text (a new group's name, a new name) in the core's own small popup, made the first time
-- it's needed. onAccept(text) gets what was typed.
local function AskText(title, text, onAccept)
  if not M.textPopup then
    M.textPopup = UI.TextPopup(TEXT_POPUP_NAME, { module = M, context = "taking a name typed in the sidebar",
      window = function() return panel and panel.win end })
  end
  M.textPopup:Ask(title, text, onAccept)
end

-- Asks for a new group's name and makes it inside `parent` ("" = the top level). Says where it goes.
local function AskNewFolder(parent)
  local title = parent == "" and "New group at the top level" or ("New group inside %s"):format(M.FormatPath(parent))
  AskText(title, M.NewGroupName(parent), function(name) M.CreateNewGroup(name, parent) end)
end

-- Shows a Properties window: title, then one "Name: value" line each (read only, copyable)
local function ShowProperties(title, text)
  if not M.properties then
    M.properties = UI.TextWindow(PROPERTIES_NAME, { module = M, readOnly = true, width = PROPERTIES_WIDTH,
      height = PROPERTIES_HEIGHT, hint = "What RoboTools knows about it" })
  end
  local win = M.properties
  win.text = text
  win.title:SetText(title)
  win.box:SetText(text)
  win:Show()
  win:Raise()
end

-- The title strip (always the sidebar's name) and the line under the search box: the item it's working on (its
-- icon, its link, then its group), or what the sidebar is for. Robot (UAT 1zb r8 N8): the search box goes at
-- the very top and the item under it; a right-click on the item's line lets go of it.
local function RefreshPanelItem()
  local hasItem = panel.itemString ~= nil
  panel.current = hasItem and M.CurrentGroup(panel.itemString) or nil
  if hasItem then panel.selected = nil end -- (an item picked: its own group is what's marked)
  panel.title:SetText(PANEL_TITLE)
  Theme.Text(panel.note, hasItem and "title" or "dim") -- (the item a size up; the hint stays small)
  if hasItem then
    local icon = Core.Item.Icon(panel.itemString)
    local iconText = icon and ("|T%s:%d|t "):format(tostring(icon), PANEL_ICON_SIZE) or ""
    panel.note:SetText(("%s%s  %s"):format(iconText, tostring(panel.link or panel.itemString),
      M.GroupLine(panel.itemString, panel.current)))
  else
    panel.note:SetText(PANEL_HINT)
  end
  panel.noteHit:SetShown(hasItem)
end


-- Fits the tree between the title strip and what's under it: the out-of-sync row and, while it shows, the waiting
-- moves' foot. The tree's list takes all of that room, so the empty room under the rows is the list's own.
local function LayoutPanel()
  local height = tonumber(panel.win.GetHeight and panel.win:GetHeight()) or 0
  if height <= 0 then height = PANEL_START_HEIGHT end
  local footRoom = panel.foot:IsShown() and BAR_HEIGHT or 0
  local resyncRoom = panel.resync:IsShown() and PANEL_RESYNC_ROOM or 0 -- (its row sits right above the foot)
  panel.resync:ClearAllPoints()
  panel.resync:SetPoint("BOTTOMLEFT", panel.body, "BOTTOMLEFT", PANEL_EDGE, PANEL_EDGE + footRoom)
  panel.tree:Resize(PANEL_WIDTH - 2 * PANEL_EDGE, height - PANEL_TREE_TOP - resyncRoom - footRoom - 2 * PANEL_EDGE)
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

-- The groups and their items read again (a move, a new item, Do Not Sell), with `path`'s branch open so what
-- changed there is in view, and the item's group marked
local function ReloadTree(path)
  if path and path ~= "" then
    for _, parent in ipairs(M.GroupsAbove(path)) do panel.tree.collapsed[parent] = nil end
    panel.tree.collapsed[path] = nil
  end
  panel.tree.current = panel.current or panel.selected
  panel.tree:Reload()
end

-- Lets go of the item the sidebar is working on (a right-click on its line): the hint comes back, and the item's
-- row goes from the tree unless its move waits
local function ClearPanelItem()
  panel.itemString, panel.link, panel.current = nil, nil, nil
  RefreshPanelItem()
  ReloadTree()
end

-- The sidebar works on another item now (or the same one again): its line under the search box, a flash when it's a
-- new one
local function PickPanelItem(itemString, link)
  local isNewItem = itemString ~= panel.itemString
  panel.itemString, panel.link = itemString, link
  UI.SetPickedItem(link) -- (anything that follows the picked item, like the Flag Editor's test item)
  RefreshPanelItem()
  if isNewItem then FlashPanelItem() end
end

-- Moves an item to path (nil = out of its group) from the sidebar, which then shows that item and its new group
local function PanelAssign(itemString, link, path)
  if not itemString then return end
  if path == nil and M.CurrentGroup(itemString) == nil then -- (out of a group it isn't in: say so)
    M:Print(("%s is in no group already."):format(link or itemString))
  end
  local _, refused = M.Assign(itemString, path, link)
  if refused then
    -- (refused: not shown under that group, and its line goes if the sidebar is on it. Robot, UAT 1zb r9 N8)
    if panel.itemString == itemString then ClearPanelItem() end
    return
  end
  PickPanelItem(itemString, link)
  ReloadTree(panel.current)
end

-- The link a file row's item goes by (its own, else the item string: the game may not have loaded it yet)
local function FileLink(node)
  return node.link or node.itemString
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

-- A group dropped right above or below one beside it: the groups that took a new number keep what the tree knew by
-- their old names (shut or open, picked); the eyes follow on their own (they key on the plain name)
local function PanelPlaceGroup(from, beside, below)
  local renames = M.PlaceFolder(from, beside, below)
  if #renames == 0 then return end
  local function Renamed(path)
    for _, rename in ipairs(renames) do path = M.MovedGroupPath(path, rename.from, rename.to) end
    return path
  end
  local collapsed = {}
  for path, isShut in pairs(panel.tree.collapsed) do collapsed[Renamed(path)] = isShut end
  panel.tree.collapsed = collapsed
  if panel.selected then panel.selected = Renamed(panel.selected) end
  RefreshPanelItem()
  panel.tree:Reload()
  panel.tree:SetCurrent(panel.current or panel.selected)
  LayoutPanel()
end

-- The sidebar was just opened: your groups as they are now (the item's branch open)
local function OpenPanelTree()
  RefreshPanelItem()
  panel.RefreshFoot(M.WaitingCount(), true)
  panel.tree:Open(panel.current or panel.selected)
  LayoutPanel()
end

function M.RefreshOpenPanel()
  if panel and PanelIsOpen() then OpenPanelTree() end
end

-- Makes a group inside `parent` (the top level when left out; it waits for the reload, like a move). Its eye is on,
-- so it shows in the bags wherever it is. Says why in chat when the name won't do. Returns the new group's path,
-- or nil.
function M.CreateNewGroup(name, parent)
  local path = M.NewFolder(name, parent) -- (says why in chat when it can't)
  if not path then return nil end
  local toggle = UI.groupToggle
  if toggle then
    Core.SafeCall(toggle.module, "showing a new group in your bags", function()
      if not toggle.isOn(path) then toggle.set(path, true) end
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

-- Renames a group from its menu (the sidebar keeps the item's and the picked group's place in it)
local function AskRename(path)
  AskText(("Rename %s"):format(M.FormatPath(path)), Core.FileSystem.Name(path), function(name)
    local newPath = M.RenameFolder(path, name)
    if not newPath then return end
    if panel.selected then panel.selected = M.MovedGroupPath(panel.selected, path, newPath) end
    RefreshPanelItem()
    ReopenTree(newPath, path, newPath)
  end)
end

-- The bags' switch for a group, in words, for Properties (nil while no module offers one)
local function InBagsWords(path)
  local toggle = UI.groupToggle
  if not toggle then return nil end
  local isOn = Core.SafeCall(toggle.module, "checking a group's switch", toggle.isOn, path)
  return isOn and "Shown" or "Hidden"
end

-- A group's right-click menu: New subgroup, Rename, Delete, Do Not Sell on or off, Show / Hide in bags (the tree
-- puts the eye's entry where { eye = true } is) and Properties
local function FolderMenu(path)
  local isDNS = M.IsFolderDNS(path)
  return {
    { label = "New subgroup", onPick = function() AskNewFolder(path) end },
    { label = "Rename", onPick = function() AskRename(path) end },
    { label = "Delete", onPick = function() UI.ShowConfirm(DELETE_CONFIRM_NAME, M.FormatPath(path), nil, path) end },
    { label = isDNS and "Remove Do Not Sell" or "Do Not Sell", onPick = function()
      if M.SetFolderDNS(path, not isDNS) then
        RefreshPanelItem()
        ReloadTree()
      end
    end },
    { eye = true },
    { label = "Properties", onPick = function()
      ShowProperties(("Properties: %s"):format(Core.FileSystem.Name(path)), M.GroupProperties(path, InBagsWords(path)))
    end },
  }
end

-- An item's right-click menu: Equipment (M.LIST_FLAGS; not while it's in Equipment already, UAT 1zb r9 N9), Take out
-- of group, Properties. No Do Not Sell: an item gets it from Blizzard or its group (ADR 0014).
local function FileMenu(node)
  local itemString, link = node.itemString, FileLink(node)
  local entries = {}
  for _, key in ipairs({ "equipment" }) do
    local flag = M.LIST_FLAGS[key]
    local name = flag.name
    if not (flag.inGroup and flag.inGroup(itemString)) then
      entries[#entries + 1] = { label = flag.has(itemString) and ("Remove " .. name) or name, onPick = function()
        flag.toggle(itemString, link)
        PickPanelItem(itemString, link)
        ReloadTree(panel.current)
      end }
    end
  end
  entries[#entries + 1] = { label = "Take out of group", onPick = function() PanelAssign(itemString, link, nil) end }
  entries[#entries + 1] = { label = "Properties", onPick = function()
    ShowProperties(("Properties: %s"):format(node.name), M.ItemProperties(itemString))
  end }
  return entries
end

-- The flash behind the item's line under the search box (the fill is the body's own, so it sits behind the text;
-- the small frame only times its fade)
local function CreateFlash(body)
  panel.flash = CreateFrame("Frame", nil, body)
  panel.flash:SetSize(1, 1)
  panel.flash:SetPoint("TOPLEFT", body, "TOPLEFT", 0, 0)
  panel.flash.fill = body:CreateTexture(nil, "BACKGROUND")
  panel.flash.fill:SetPoint("TOPLEFT", panel.note, "TOPLEFT", -4, 3)
  panel.flash.fill:SetPoint("BOTTOMRIGHT", panel.note, "BOTTOMRIGHT", 4, -3)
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
end

-- The tree: your groups and the items in them (the core's file system)
local function CreateTree(body)
  panel.tree = UI.GroupTree(body, { width = PANEL_WIDTH - 2 * PANEL_EDGE, module = M,
    context = "moving an item to a group", openLevels = OPEN_LEVELS, groupToggle = true, note = true,
    noteRoom = PANEL_NOTE_ROOM,
    columns = true, fill = true, tsmEntry = false,
    viewRows = true, -- (the bags' boxes that are no group, Suggest to Full Inventory, in the bags' order: ADR 0020)
    rowFields = M.GroupDevFields,
    nodes = function() return M.FileTree(panel and panel.itemString) end, -- (the picked item stays in its group)
    rowMenu = FolderMenu,
    fileMenu = FileMenu,
    emptyMenu = function()
      return { { label = "New group", onPick = function() AskNewFolder("") end } }
    end,
    -- A click on a group moves the item the sidebar is working on (a click on the group it's in takes it
    -- out of it). With no item, it marks the group (gold; a second click lets go of it).
    onPick = function(path)
      if not panel.itemString then
        panel.selected = panel.selected ~= path and path or nil
        panel.tree:SetCurrent(panel.selected)
        return
      end
      if path == panel.current then path = nil end
      PanelAssign(panel.itemString, panel.link, path)
    end,
    -- A click on an item's row: the sidebar works on that item
    onPickFile = function(node)
      PickPanelItem(node.itemString, FileLink(node))
      panel.tree:SetCurrent(panel.current)
    end,
    isPickedFile = function(node) return node.itemString == panel.itemString end,
    -- (the checkmark is only for the group the item is in; a group marked with a click is just gold)
    isChecked = function(path) return panel.current ~= nil and path == panel.current end,
    -- A group dragged onto another (or onto "Top level") goes inside it, and waits for the reload
    onMoveGroup = PanelMoveGroup,
    canMoveGroup = function(from, toParent) return M.CheckMoveFolder(from, toParent) ~= nil end,
    -- A group dropped on the edge of a group beside it goes right above or below it (its number in TSM, ADR 0020)
    onPlaceGroup = PanelPlaceGroup,
    canPlaceGroup = function(from, beside, below) return M.CanPlaceFolder(from, beside, below) end,
    -- An item's row dragged onto a group moves it there ("Top level": out of every group)
    onMoveFile = function(node, toPath)
      PanelAssign(node.itemString, FileLink(node), toPath ~= "" and toPath or nil)
    end,
    onDrop = function(path, link) PanelAssign(M.ItemString(link), link, path) end })
  panel.tree:SetPoint("TOPLEFT", body, "TOPLEFT", PANEL_EDGE, -PANEL_TREE_TOP)
  panel.note = panel.tree.note -- (the picked item and its group, or the hint: under the search box)
  -- (a right-click on the item's line lets go of it)
  panel.noteHit = CreateFrame("Button", nil, panel.tree)
  panel.noteHit:SetAllPoints(panel.note)
  panel.noteHit:RegisterForClicks("RightButtonUp")
  panel.noteHit:SetScript("OnClick", Core.Guard(M, "letting go of the picked item", function() ClearPanelItem() end))
  UI.AddTip(panel.noteHit, "Picked item", "Right-click to put it down. It stays in its group: to take it out, " ..
    "right-click its row and pick Take out of group.", M)
  panel.noteHit:Hide()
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
  -- (the same name style and spot as the bags' own, so the two windows' names sit on one line)
  panel.title = Theme.Text(body:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "windowName")
  UI.PlaceWindowTitle(panel.title, body, PANEL_EDGE, PANEL_EDGE)
  CreateTree(body)
  CreateFlash(body)

  -- (asked before a group is deleted from its menu: its items go up a level)
  UI.Confirm(DELETE_CONFIRM_NAME, "Delete the group %s? The groups in it go too; their items move up a level. " ..
    "TSM gets it at Resync and reload.",
    function(_, path)
      if M.DeleteFolder(path) then
        if panel.selected and Core.FileSystem.IsUnder(panel.selected, path) then panel.selected = nil end
        RefreshPanelItem()
        ReopenTree(Core.FileSystem.Parent(path) ~= "" and Core.FileSystem.Parent(path) or nil)
      end
    end, { accept = "Delete", module = M, context = "deleting a group",
      window = function() return panel and panel.win end })
  -- (the file system changes from elsewhere too: the login upgrade, the picker popup)
  Core.FileSystem.OnChanged(function()
    if panel and PanelIsOpen() then
      RefreshPanelItem()
      ReloadTree()
    end
  end)
  -- Out of sync after a "Not now" (ADR 0018 amended): the popup's title, count list and "Sync Now" wait here until the
  -- sides match (Core.Sync.FooterLine; shut, the bags' bottom row has it). Replaced Undo last group moves.
  local resyncWidth = PANEL_WIDTH - 2 * PANEL_EDGE
  panel.resync = CreateFrame("Frame", nil, body)
  panel.resync:SetSize(resyncWidth, PANEL_RESYNC_ROOM - PANEL_EDGE)
  panel.resync.label = Theme.Text(panel.resync:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "dim")
  panel.resync.label:SetPoint("TOPLEFT", panel.resync, "TOPLEFT", 0, 0)
  panel.resync.label:SetWidth(resyncWidth)
  panel.resync.label:SetJustifyH("LEFT")
  panel.resync.button = UI.Button(panel.resync, resyncWidth)
  panel.resync.button:SetText("Sync Now")
  panel.resync.button:SetPoint("BOTTOMLEFT", panel.resync, "BOTTOMLEFT", 0, 0)
  panel.resync.button:SetScript("OnClick", Core.Guard(M, "resyncing TSM and RoboTools", function()
    Core.Sync.Resync()
  end))
  UI.AddTip(panel.resync.button, "Sync Now", "Makes TSM and RoboTools match again, then reloads your UI.", M)
  panel.resync:Hide()
  local function RefreshResync()
    local line = Core.Sync.FooterLine()
    if line then
      panel.resync.label:SetText(line) -- (the popup's title and count list, Core.Sync.ResyncLine)
      local labelHeight = tonumber(panel.resync.label:GetStringHeight()) or 0
      panel.resync:SetHeight(math.max(labelHeight + PANEL_RESYNC_GAP + SIZE.button, PANEL_RESYNC_ROOM - PANEL_EDGE))
    end
    local changed = (line ~= nil) ~= (panel.resync:IsShown() and true or false)
    panel.resync:SetShown(line ~= nil)
    return changed
  end
  Core.Sync.OnDeclinedChanged(function()
    if RefreshResync() then LayoutPanel() end
  end)

  -- The waiting moves, at the very bottom while there are any
  panel.foot = CreateFrame("Frame", nil, body)
  panel.foot:SetPoint("BOTTOMLEFT", body, "BOTTOMLEFT", 0, 0)
  panel.foot:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", 0, 0)
  panel.foot:SetHeight(BAR_HEIGHT)
  panel.foot:Hide()
  AddWaitingControls(panel.foot, nil)
  -- (every change to what's waiting: the foot, the out-of-sync row, and the tree's sync marks and items; opening = the
  -- sidebar opens its tree itself right after)
  function panel.RefreshFoot(count, opening)
    panel.foot.label:SetText(WaitingText(count))
    local shouldShow = count > 0
    local changed = shouldShow ~= (panel.foot:IsShown() and true or false)
    panel.foot:SetShown(shouldShow)
    if RefreshResync() then changed = true end
    if not opening and PanelIsOpen() and panel.target then ReloadTree() end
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
  UI.GroupPanelChanged() -- (and the out-of-sync row: shut, the bags show its Sync Now)
end

-- RT Bags' window opened (win) or closed (nil). Closing the bags (Esc too) with changes still waiting
-- cancels them, one chat line saying so: no floating confirm box is left in the middle of the screen (bundle 1c).
-- Except the DNS moves (an item on its way into a Do Not Sell group): those stay, with the waiting-moves bar up and
-- one line saying so, because cancelling them would leave TSM free to post a DNS item (the bags close when the
-- auction house opens).
local function OnBagsWindow(win)
  local wasClosed = win == nil and M.dockTarget ~= nil
  if win then
    M.isReloading = false -- (a reload the game refused doesn't keep the moves safe for ever)
  end
  M.dockTarget = win
  if not win and panel then panel.itemString, panel.link, panel.selected = nil, nil, nil end
  if wasClosed and not M.isReloading and M.WaitingCount() > 0 then
    local waiting = WaitingText(M.WaitingCount()) -- ("2 TSM group changes waiting", said before they're gone)
    local dnsWaiting = M.DNSWaiting()
    M.CancelPending(true)
    if M.WaitingCount() == 0 then
      M:Print(("Bags closed: %s cancelled."):format((waiting:gsub(" waiting$", ""))))
    elseif dnsWaiting > 0 then
      M:Print(("Bags closed. %d %s item%s still waiting to reach %s group (kept, not cancelled): Confirm & " ..
        "Reload puts %s there."):format(dnsWaiting, Core.Config.DNS_NAME, dnsWaiting == 1 and "" or "s",
        dnsWaiting == 1 and "its" or "their", dnsWaiting == 1 and "it" or "them"))
    end
  end
  M.PanelChanged()
  -- (the bags are open: do TSM's groups and ours match? Suite/Sync.lua asks if not. Asked once the sidebar has docked,
  -- so the popup dims it with the bags and centers over both; UAT 1zb r8 step 16a)
  if win then Core.Sync.Check("bags") end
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
  -- by dragging them onto a group)
end
