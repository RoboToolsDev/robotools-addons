-- RT Group Picker: what you see, part 2 (Picker.lua has the waiting-moves bar and the picker popup): the sidebar.

local _, ns = ...
local Core, M = ns.Core, ns.RTGroupPicker
local UI, Theme = Core.UI, Core.Theme
local SIZE = Theme.SIZE
local Parts = M.pickerParts
local AddWaitingControls, WaitingText, RefreshBar = Parts.AddWaitingControls, Parts.WaitingText, Parts.RefreshBar
local PanelIsOpen, OpensOnLeft, MouseFocus = Parts.PanelIsOpen, Parts.OpensOnLeft, Parts.MouseFocus
local BAR_HEIGHT, OPEN_LEVELS = Parts.barHeight, Parts.openLevels
local panel -- the sidebar beside the bags (a UI.SidePanel, made in CreatePanel; also M.panel, for Picker.lua)

-- ============================================================================
-- The sidebar: your TSM groups beside your bags. A side panel (the core's, like RT Mail's and RT Mat Link's)
-- docked on RT Bags' window while that's open. The bags offer their window through the core
-- (UI.OnDockWindow), so the two modules never call each other. It sits flush against the bags, and only shows
-- once the bags' Groups button opens it (that button, or its own arrow, shuts it again).
-- Open: the core's group tree with each group's eye (which groups show as sections in the bags). Items get
-- their group here: drag one from the bags onto a group (or click the item, then the group), or
-- Alt+click it and click a group. Ungroup, under the tree, takes an item out of its group the same
-- ways. The waiting moves sit in its foot.
-- Under the groups: the parts of the bags that aren't groups (Suggest and its flags, Quest, Keys, Other), as
-- rows another module offers through the core (UI.sectionList: RT Bags'). Each has the same eye, and a
-- right-click renames it, so everything the bags show is named and switched in this one place.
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
local PANEL_UNGROUP_ROOM = 32 -- the Ungroup button's row, under the tree (and the Undo button's, while it shows)
local PANEL_START_HEIGHT = 400 -- its height until the window it's docked on says its own
local PANEL_TITLE, PANEL_HINT = "Group Picker", "Drag an item onto a group."
local PANEL_FLASH_ALPHA, PANEL_FLASH_SECONDS = 0.5, 0.8 -- the flash behind the title strip when a new item lands
local LIST_TITLE_HEIGHT, LIST_GAP = 18, 10 -- the section list's heading, and the room above it (the draggable strip)
local LIST_INDENT = 13 -- a row under another (a flag under Suggest), like a subgroup in the tree
-- the popup that asks for a name (Esc closes windows by name)
local TEXT_POPUP_NAME = "RoboTools_RTGroupPickerTextPopup"
-- The least height the sidebar needs: its title strip, a few groups, the section list, the buttons and the
-- waiting moves. On bags shorter than that (a new character's) it keeps this height instead of the bags'.
local PANEL_MIN_HEIGHT = 470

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
  return M.NewGroupParent(picked)
end

-- "+ New group": asks for its name the same way, saying where it goes
local function AskNewGroupName()
  local parent = NewGroupParent()
  local title = parent == "" and "New group at the top level" or ("New group inside %s"):format(M.FormatPath(parent))
  AskText(title, "", function(name) M.CreateNewGroup(name, parent) end)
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
  local room = height - PANEL_TREE_TOP - PANEL_UNGROUP_ROOM - undoRoom - footRoom - PANEL_EDGE
  splitSpace = room - LIST_GAP
  local listHeight = ListHeight()
  panel.sectionList.givenHeight = listHeight
  panel.sectionList:ClearAllPoints()
  panel.sectionList:SetPoint("BOTTOMLEFT", panel.ungroup, "TOPLEFT", 0, LIST_GAP)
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
  M.Assign(itemString, path, link)
  panel.itemString, panel.link = itemString, link
  UI.SetPickedItem(link) -- (anything that follows the picked item, like the Flag Editor's test item)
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
  local newPath, why = M.MoveGroup(from, toParent)
  if not newPath then
    M:Print(why)
    return
  end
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
function M.CreateNewGroup(name, parent)
  local path, why = M.NewGroup(name, parent)
  if not path then
    M:Print(why)
    return nil
  end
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

-- The section list: a heading, then one row per part of the bags that isn't a group (as UI.sectionList gives
-- them), each with the group tree's eye and its name. A right-click on a row renames it.
local LIST_SCROLLBAR_ROOM = 10 -- the list's right edge, for the thin scrollbar (like the group tree's)
local ROW_TIP_GAP = 4 -- between the sidebar's edge and a row's tooltip

-- Where a row's tooltip goes: off the sidebar, on the side away from the bags, level with the row, so it never
-- covers the rows or their thin scrollbar (a tooltip at the cursor did)
local function PlaceBesidePanel(tooltip, row)
  tooltip:ClearAllPoints()
  tooltip:SetPoint("TOPLEFT", row, "TOPRIGHT", ROW_TIP_GAP, 0)
  local win = panel and panel.win
  if not win then return end
  local rowLeft, rowRight = tonumber(row:GetLeft()), tonumber(row:GetRight())
  local winLeft, winRight = tonumber(win:GetLeft()), tonumber(win:GetRight())
  if not (rowLeft and rowRight and winLeft and winRight) then return end
  tooltip:ClearAllPoints()
  if panel.onLeft then -- (the sidebar is on the bags' left: the tooltip goes further left)
    tooltip:SetPoint("TOPRIGHT", row, "TOPLEFT", -(rowLeft - winLeft) - ROW_TIP_GAP, 0)
  else
    tooltip:SetPoint("TOPLEFT", row, "TOPRIGHT", (winRight - rowRight) + ROW_TIP_GAP, 0)
  end
end

local function CreateSectionList(body)
  local list = CreateFrame("Frame", nil, body)
  local rowHeight, listWidth = SIZE.tsmRow, PANEL_WIDTH - 2 * PANEL_EDGE
  local width = listWidth - LIST_SCROLLBAR_ROOM -- (a row)
  list:SetWidth(listWidth)
  -- list.height = what the heading and every row need; list:SetHeight is what it's given (the player can drag
  -- the line above it: less room, and the rows scroll)
  list.rowPool, list.height = {}, 0
  list.title = Theme.Text(list:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  list.title:SetPoint("TOPLEFT", list, "TOPLEFT", 0, 0)
  list.scroll, list.child = UI.ScrollList(list, width)
  list.scroll:SetPoint("TOPLEFT", list, "TOPLEFT", 0, -LIST_TITLE_HEIGHT)
  list.scroll:SetPoint("BOTTOMRIGHT", list, "BOTTOMRIGHT", -LIST_SCROLLBAR_ROOM, 0)
  local function RowButton(index)
    local row = list.rowPool[index]
    if row then return row end
    row = CreateFrame("Button", nil, list.child)
    row:SetSize(width, rowHeight)
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp") -- (either button renames it; the eye is its own button)
    UI.HoverFill(row)
    row.toggle = CreateFrame("Button", nil, row)
    row.toggle:SetSize(UI.EYE_SIZE, UI.EYE_SIZE)
    row.toggle.row = row
    row.toggle.icon = row.toggle:CreateTexture(nil, "ARTWORK")
    row.toggle.icon:SetPoint("CENTER")
    -- A flag's row (AH, Disenchant, Vendor) also has a flag icon that opens the logic behind it, where something
    -- offers that (the Flag Editor, through the core). A click opens the editor on this flag; a right-click
    -- shows a menu with the same choice.
    row.flagButton = UI.IconButton(row, rowHeight - 4, "flag")
    row.flagButton:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    row.flagButton:SetPoint("RIGHT", row, "RIGHT", -2, 0)
    row.flagButton.row = row
    local function OpenFlagEditor(flagRow)
      local editor = UI.logicEditor
      if not (editor and flagRow.flagKey) then return end
      Core.SafeCall(editor.module, "opening a flag in the Flag Editor", editor.open, flagRow.flagKey)
    end
    row.flagButton:SetScript("OnClick", Core.Guard(M, "using a flag's icon", function(self, mouseButton)
      if mouseButton == "RightButton" then
        local flagRow = self.row
        UI.OpenMenu(self, { { label = "Open in Flag Editor", onPick = function() OpenFlagEditor(flagRow) end } },
          M, "opening a flag in the Flag Editor")
      else
        OpenFlagEditor(self.row)
      end
    end))
    UI.AddTip(row.flagButton, "RT Item Flags", "Click: opens this flag in the Flag Editor, with the values for " ..
      "the item you picked here.\nRight-click: more.", M, nil, PlaceBesidePanel)
    row.text = Theme.Text(row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
    row.text:SetPoint("LEFT", row.toggle, "RIGHT", 6, 0)
    row.text:SetPoint("RIGHT", row.flagButton, "LEFT", -4, 0)
    row.text:SetJustifyH("LEFT")
    row.text:SetWordWrap(false)
    row:SetScript("OnEnter", function(self) UI.SetHover(self, true) end)
    row:SetScript("OnLeave", function(self) UI.SetHover(self, false) end)
    row:SetScript("OnClick", Core.Guard(M, "asking for a section's name", function(self)
      AskSectionName(self.key, self.label)
    end))
    row.toggle:SetScript("OnClick", Core.Guard(M, "showing or hiding a section of your bags", function(self)
      local sectionList = UI.sectionList
      if not sectionList then return end
      Core.SafeCall(sectionList.module, "showing or hiding a section of your bags", sectionList.set,
        self.row.key, not self.row.isOn)
      list.Refresh()
    end))
    UI.AddTip(row, "Show in your bags", "The eye turns this on or off in RT Bags.\nClick its name to " ..
      "rename it.", M, nil, PlaceBesidePanel)
    list.rowPool[index] = row
    return row
  end
  function list.Refresh()
    local sectionList = UI.sectionList
    local rows = sectionList and Core.SafeCall(sectionList.module, "listing your bags' sections", sectionList.rows)
      or {}
    list.title:SetText(sectionList and sectionList.title or "")
    for index, shown in ipairs(rows) do -- shown = { key, label, depth, isOn }
      local row = RowButton(index)
      row.key, row.label, row.isOn = shown.key, shown.label, shown.isOn and true or false
      row.flagKey = shown.flagKey
      row.flagButton:SetShown(shown.flagKey ~= nil and UI.logicEditor ~= nil)
      row.toggle:ClearAllPoints()
      row.toggle:SetPoint("LEFT", row, "LEFT", 4 + (shown.depth or 0) * LIST_INDENT, 0)
      UI.PaintEye(row.toggle.icon, row.isOn)
      row.text:SetText(shown.label)
      row:ClearAllPoints()
      row:SetPoint("TOPLEFT", list.child, "TOPLEFT", 0, -(index - 1) * rowHeight)
      row:Show()
    end
    for index = #rows + 1, #list.rowPool do list.rowPool[index]:Hide() end
    list.height = #rows > 0 and (LIST_TITLE_HEIGHT + #rows * rowHeight) or 0
    UI.SetListHeight(list.scroll, list.child, #rows * rowHeight)
    list:SetHeight(math.max(list.givenHeight or list.height, 1))
    list:SetShown(#rows > 0)
  end
  return list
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
  panel.sectionList = CreateSectionList(body)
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
    context = "moving an item to a TSM group", openLevels = OPEN_LEVELS, groupToggle = true, note = true,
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
    canMoveGroup = function(from, toParent) return M.CheckGroupMove(from, toParent) ~= nil end,
    onDrop = function(path, link) PanelAssign(M.ItemString(link), link, path) end })
  panel.tree:SetPoint("TOPLEFT", body, "TOPLEFT", PANEL_EDGE, -PANEL_TREE_TOP)
  panel.note = panel.tree.note -- (the item's group, or the hint: under the search box, out of the title strip)

  -- Under the tree, side by side: Ungroup and + New group
  local halfWidth = (PANEL_WIDTH - 3 * PANEL_EDGE) / 2
  panel.newGroup = UI.Button(body, halfWidth)
  panel.newGroup:SetText("+ New group")
  panel.newGroup:SetScript("OnClick", Core.Guard(M, "asking for a new group's name", AskNewGroupName))
  UI.AddTip(panel.newGroup, "+ New group", ("Makes a new TSM group inside the one you clicked in the list (or the " ..
    "item's own group), else inside %s. Type Food > Fish for a group inside a group. With an item picked, the " ..
    "item goes into it. TSM gets the group at the next reload, like a move."):format(Core.Config.DNS_GROUP), M)
  -- Ungroup: takes the item in hand (dropped or clicked onto it) out of its group, else the item it's working on
  panel.ungroup = UI.Button(body, halfWidth)
  panel.newGroup:SetPoint("LEFT", panel.ungroup, "RIGHT", PANEL_EDGE, 0)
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
local function OnBagsWindow(win)
  local wasClosed = win == nil and M.dockTarget ~= nil
  if win then M.isReloading = false end -- (a reload the game refused doesn't keep the moves safe for ever)
  M.dockTarget = win
  if not win and panel then panel.itemString, panel.link, panel.selected = nil, nil, nil end
  if wasClosed and not M.isReloading and M.WaitingCount() > 0 then
    local waiting = WaitingText(M.WaitingCount()) -- ("2 TSM group changes waiting", said before they're gone)
    M.CancelPending()
    M:Print(("Bags closed: %s cancelled."):format((waiting:gsub(" waiting$", ""))))
  end
  M.PanelChanged()
end

-- Opens the sidebar, or shuts it (the Groups button on the bags)
function M.TogglePanel()
  if not M.dockTarget then return end
  M.db.global.panelCollapsed = not M.IsPanelCollapsed()
  M.PanelChanged()
end

-- The click keys + a click on an item while the bags are open: the sidebar opens on that item. Returns false
-- where there's no bags window for it (the picker opens then).
function M.ShowInPanel(link)
  if not M.dockTarget then return false end
  local itemString = M.ItemString(link)
  if not itemString then return false end
  local items, why = M.ItemsTable()
  if not items then
    M.Warn(why)
    return true
  end
  M.HideFocus()
  M.db.global.panelCollapsed = false
  if not panel then CreatePanel() end
  local isNewItem = itemString ~= panel.itemString
  panel.itemString, panel.link = itemString, link
  UI.SetPickedItem(link)
  M.PanelChanged()
  if isNewItem then FlashPanelItem() end
  return true
end

-- The RT Group Picker's two sets of keys, each named for what it does (M.CLICK_KEYS_TEXT, M.FOCUS_KEYS_TEXT say
-- them to players). The one place that says which keys they are. Shift never counts: Shift-click splits stacks.
-- The click keys: Alt held (Ctrl may be too), which opens the menu on an item, with either mouse button.
local function ClickKeysHeld()
  local keys = Core.Keybinds
  return keys.ModifierHeld("alt") and not keys.ModifierHeld("shift")
end

-- The focus keys: Ctrl and Alt held over an item, which shows only its group in the tooltip (Focus.lua)
local function FocusKeysHeld()
  local keys = Core.Keybinds
  return keys.ModifierHeld("ctrl") and keys.ModifierHeld("alt") and not keys.ModifierHeld("shift")
end

-- The click keys + a left or right click only; plain clicks and other modifiers are left alone
local function OnModifiedClick(link)
  if type(link) ~= "string" or not link:match("item:%d+") then return end
  if not ClickKeysHeld() then return end
  local mouseButton = GetMouseButtonClicked and GetMouseButtonClicked()
  if mouseButton ~= "LeftButton" and mouseButton ~= "RightButton" then return end
  M.OpenPicker(link, MouseFocus())
end
M.OnModifiedClick = OnModifiedClick

-- What Focus.lua takes from this file (it lists what it uses at its top, under these names)
M.sidebarParts = {
  FocusKeysHeld = FocusKeysHeld, OnBagsWindow = OnBagsWindow, dockName = DOCK_NAME,
  panelMinHeight = PANEL_MIN_HEIGHT,
}

