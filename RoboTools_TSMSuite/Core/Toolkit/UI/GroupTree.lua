-- The TSM group tree. Its rows, drags, glow and views are in the UI/GroupTree files beside it

local _, ns = ...
local Core = ns.Core
local Theme = Core.Theme
local UI = Core.UI
local SIZE = Theme.SIZE

--- Settings

local ROW_HEIGHT = SIZE.tsmRow
local TREE_BUTTON_GAP = 4 -- from the search box to the TSM settings button
local TREE_MAX_ROWS = 14 -- as TSM's GroupTree
local TREE_GAP = 6 -- under the search box
local TREE_NOTE_ROOM, TREE_NOTE_GAP = 16, 4 -- options.note's line, and the gap above it
local TREE_SCROLLBAR_ROOM = 10 -- for the thin bar
local TREE_MIN_ROWS = 3 -- however small a drag makes it
local TOP_LEVEL_NODE = { path = "", name = "Top level", children = {}, isTopLevel = true } -- for a drag
local HEADER_ROOM = 16
local TREE_ROWS_BEYOND = 2 -- past the last one in view, so a scroll never shows a gap

--- Reading the tree

--- Get the tree's own views, else the ones offered through the core
local function GetViewOffer(tree)
  local ownViewRows = tree.options.viewRows
  if type(ownViewRows) == "table" then
    return ownViewRows
  end
  return UI.viewRows
end

--- Get the tree's own folds, else the ones offered through the core
local function GetFoldOffer(tree)
  local ownFolds = tree.options.folds
  if type(ownFolds) == "table" then
    return ownFolds
  end

  if ownFolds then
    return UI.folds
  end
end

--- Fold or open one group, if the module has an answer for it
local function ApplyFold(offer, collapsedPaths, path)
  local isFolded = Core.RunSafely(offer.module, "reading a group's fold", offer.isFolded, path)
  if isFolded ~= nil then
    collapsedPaths[path] = isFolded and true or nil
  end
end

--- Fold or open these groups and the ones under them
local function ApplyNodeFolds(offer, collapsedPaths, nodes)
  for _, node in ipairs(nodes) do
    if not node.isFile then
      ApplyFold(offer, collapsedPaths, node.path)
      ApplyNodeFolds(offer, collapsedPaths, node.children)
    end
  end
end

--- Fold or open every group the module has an answer for. The rest stay as they are
local function ApplyFolds(tree)
  local offer = GetFoldOffer(tree)
  if not (offer and offer.isFolded) then
    return
  end

  ApplyNodeFolds(offer, tree.collapsed, tree.nodes)
  if tree.options.viewRows then
    for _, path in ipairs(UI.GetViewRowPaths(GetViewOffer(tree))) do
      ApplyFold(offer, tree.collapsed, path)
    end
  end
end

--- Check if any of these isn't a TSM group, so the TSM ones get their tag
local function HasNonTSMGroup(nodes)
  for _, node in ipairs(nodes) do
    if node.isTSM == false or HasNonTSMGroup(node.children) then
      return true
    end
  end

  return false
end

--- Read the tree to show again
local function ReadNodes(tree)
  local options = tree.options
  local nodes
  if options.nodes then
    nodes = Core.RunSafely(options.module, "reading your groups", options.nodes)
  end

  tree.nodes = nodes or tree.model.GetNodes()
  tree.hasNonTSMGroup = HasNonTSMGroup(tree.nodes)
end

--- Build the rows to show, for the search and the open groups. Returns them, and whether it's a search
local function BuildShownRows(tree)
  local rows = tree.model.GetRows(tree.nodes, tree.collapsed, tree.filter)
  local isSearching = strtrim(tree.filter or "") ~= ""
  -- A search leaves the views out
  if tree.options.viewRows and not isSearching then
    UI.AddViewRows(rows, GetViewOffer(tree), tree.collapsed)
  end

  -- While a row is dragged, "Top level" tops the list, to drop it out of its group
  if tree.isTopLevelRowShown then
    table.insert(rows, 1, { node = TOP_LEVEL_NODE, depth = 0, label = TOP_LEVEL_NODE.name })
  end

  return rows, isSearching
end

--- Say in the empty list why it has no rows
local function ShowEmptyText(tree)
  local emptyText = ""
  if #tree.rows == 0 then
    if #tree.nodes == 0 then
      emptyText = "No TSM groups yet."
    else
      emptyText = "No groups match."
    end
  end

  tree.empty:SetText(emptyText)
end

--- Get the list's height: all its room with options.fill, else its rows' up to that
local function CalculateListHeight(tree)
  if tree.options.fill then
    return tree.maxListHeight
  end
  return math.min(math.max(#tree.rows, 1) * ROW_HEIGHT, tree.maxListHeight)
end

--- What a tree can do

local TreeMethods = {}

--- Redraw the tree for its search and its open groups
function TreeMethods:Refresh()
  self.rows, self.isSearching = BuildShownRows(self)
  if self.header then
    self.header.name:ClearAllPoints()
    self.header.name:SetPoint("LEFT", self.header, "LEFT", self.GetNameLeft(), 0)
  end

  ShowEmptyText(self)

  local listHeight = CalculateListHeight(self)
  self.listHeight = listHeight
  self.scroll:SetHeight(listHeight)
  UI.SetListHeight(self.scroll, self.child, #self.rows * ROW_HEIGHT)
  self.firstShown = nil -- paint them all again
  self:PaintShown()
  self:PlaceGlow() -- its row can be at another place now

  local height = self.roomAboveList + listHeight
  self:SetHeight(height)
  if self.options.onLayout then
    self.options.onLayout(height)
  end
end

--- Get the rows in view: the first one's place, how many, and how many buttons they need
local function GetRowsInView(tree)
  local rows = tree.rows
  local offset = tree.scroll.GetVerticalScroll and tree.scroll:GetVerticalScroll()
  if tree.options.fitRows or type(offset) ~= "number" then
    return 1, #rows, math.max(#rows, 1)
  end

  local poolSize = math.ceil(tree.listHeight / ROW_HEIGHT) + TREE_ROWS_BEYOND
  local first = math.max(1, math.floor(offset / ROW_HEIGHT) + 1)
  local count = math.max(math.min(#rows - first + 1, poolSize), 0)
  return first, count, poolSize
end

--- Fill a button with tree.rows[index] and put it in that row's place
local function ShowRowAt(tree, row, index)
  local shownRow = tree.rows[index] -- { node, depth, label }
  row.node, row.rowIndex = shownRow.node, index
  tree.PaintRow(row, shownRow, tree.isSearching)
  row:ClearAllPoints()
  row:SetPoint("TOPLEFT", tree.child, "TOPLEFT", 0, -(index - 1) * ROW_HEIGHT)
  row:Show()
end

--[[
  Paint the rows in view with buttons from the pool, so a list of thousands of items costs a screen of buttons.
  A row keeps its button while it's in view, so a tip or an open menu still belongs to its own row.
]]
function TreeMethods:PaintShown()
  local first, count, poolSize = GetRowsInView(self)
  local shouldRepaint = self.firstShown == nil or poolSize ~= self.poolSize
  if not shouldRepaint and first == self.firstShown and count == self.countShown then
    return
  end

  self.firstShown, self.countShown, self.poolSize = first, count, poolSize
  -- Made in order, so the pool has no holes
  for slot = 1, math.min(poolSize, #self.rows) do self.GetRowButton(slot) end

  local usedSlots = {}
  for index = first, first + count - 1 do
    local slot = (index - 1) % poolSize + 1
    local row = self.rowPool[slot]
    usedSlots[slot] = true

    if shouldRepaint or row.rowIndex ~= index or not row:IsShown() then
      ShowRowAt(self, row, index)
    end
  end

  for slot, row in ipairs(self.rowPool) do
    if not usedSlots[slot] then
      row.node, row.rowIndex = nil, nil
      row:Hide()
    end
  end
end

--- Get the button showing tree.rows[index], or nil when it's out of view
---@param index integer a place in tree.rows
---@return Button|nil row
function TreeMethods:GetShownRow(index)
  local first = self.firstShown or 1
  if not self.poolSize or index < first or index >= first + (self.countShown or 0) then
    return nil
  end
  return self.rowPool[(index - 1) % self.poolSize + 1]
end

--- Scroll just enough to bring a row into view
---@param index integer a place in tree.rows
function TreeMethods:ScrollToRow(index)
  if self.options.fitRows or not self.rows[index] then
    return
  end

  local offset = self.scroll:GetVerticalScroll() or 0
  local top, bottom = (index - 1) * ROW_HEIGHT, index * ROW_HEIGHT
  local listHeight = self.listHeight or 0
  if top >= offset and bottom <= offset + listHeight then
    return
  end

  -- A row from below comes in at the bottom
  if top > offset then
    top = math.max(bottom - listHeight, 0)
  end

  -- The list before its thumb, which keeps the offset within the list's range
  self.scroll:SetVerticalScroll(top)
  if self.scroll.ScrollBar then
    self.scroll.ScrollBar:SetValue(top)
  end

  self:PaintShown()
end

--- Read the groups again and show them with currentPath's branch open and no search
---@param currentPath string|nil the group to mark as current (nil = none)
function TreeMethods:Open(currentPath)
  local options = self.options
  self.current = currentPath
  ReadNodes(self)
  self.collapsed = self.model.GetCollapsed(self.nodes, currentPath, options.openLevels)

  -- When every group starts shut, a view with parts does too
  if options.viewRows and (options.openLevels or 0) < 1 then
    UI.ShutViewRows(self.collapsed, GetViewOffer(self))
  end

  ApplyFolds(self) -- last, so the offered folds win
  self.filter = ""
  if self.search then
    self.search:SetSearch("")
  end

  self:Refresh()
end

--- Read the groups again, and keep the search and the open groups
function TreeMethods:Reload()
  ReadNodes(self)
  self:Refresh()
end

--- Fold or open a row, and with options.folds in every other place too. The caller redraws
---@param path string a group's path, or a view row's
---@param isFolded boolean
function TreeMethods:SetFolded(path, isFolded)
  self.collapsed[path] = isFolded and true or nil
  local offer = GetFoldOffer(self)
  if not (offer and offer.setFolded) then
    return
  end

  self.isFolding = true -- the change comes back to this tree as news
  Core.RunSafely(offer.module, "folding a group everywhere", offer.setFolded, path, isFolded and true or false)
  self.isFolding = nil
end

--- Mark another group as the current one
---@param currentPath string|nil the group to mark as current (nil = none)
function TreeMethods:SetCurrent(currentPath)
  self.current = currentPath
  self:Refresh()
end

--- Set a new width, and the most height it grows to
---@param width number
---@param maxHeight number the whole tree's, search box included
function TreeMethods:ResizeTree(width, maxHeight)
  local listWidth = width - TREE_SCROLLBAR_ROOM
  self.listWidth = listWidth
  if not self.options.fitRows then
    self.maxListHeight = math.max(maxHeight - self.roomAboveList, TREE_MIN_ROWS * ROW_HEIGHT)
  end

  self:SetWidth(width)
  self.scroll:SetWidth(listWidth)
  self.child:SetWidth(listWidth)
  self.empty:SetWidth(listWidth - 10)
  if self.header then
    self.header:SetWidth(listWidth)
  end

  for _, row in ipairs(self.rowPool) do row:SetWidth(listWidth) end
  self:Refresh()
end

--- Making a tree

--- Empty the search and leave the box
local function OnSearchEscape(tree, box)
  box:SetSearch("")
  tree.filter = ""
  tree:Refresh()
  box:ClearFocus()
end

--- Pick the first group that matches. With nothing typed, that would only be the first one of the whole tree
local function OnSearchEnter(tree, box)
  if strtrim(tree.filter or "") == "" then
    box:ClearFocus()
    return
  end

  for _, shownRow in ipairs(tree.rows) do
    if not shownRow.node.isFile then
      tree.PickGroup(shownRow.node.path)
      return
    end
  end
end

--- Add the search box, and beside it the button to TSM's own Groups page
local function AddSearchRow(tree)
  local options = tree.options
  local module = options.module
  local search = UI.CreateSearchBox(tree, {
    hint = "Search groups",
    module = module,
    context = "searching your groups",
    onChange = function(text)
      tree.filter = text
      tree:Refresh()
    end,
  })
  tree.search = search

  local tsmGroupsButton = UI.CreateSettingsButton(tree, "tsm", {
    height = ROW_HEIGHT,
    module = module,
    context = "opening TSM's Groups page",
    opens = "TSM Groups",
    onClick = function()
      if options.onOpenTSMGroups then
        options.onOpenTSMGroups()
      end
      UI.OpenTSMGroups()
    end,
  })

  tsmGroupsButton:SetPoint("TOPRIGHT", tree, "TOPRIGHT", 0, 0)
  tree.tsmGroupsButton = tsmGroupsButton
  search:SetPoint("TOPLEFT", tree, "TOPLEFT", 0, 0)
  search:SetPoint("TOPRIGHT", tsmGroupsButton, "TOPLEFT", -TREE_BUTTON_GAP, 0)

  search:SetScript("OnEscapePressed", function(box)
    OnSearchEscape(tree, box)
  end)

  search:SetScript("OnEnterPressed", function(box) OnSearchEnter(tree, box) end)
  return search
end

--- Get the tree's dev tooltip lines
local function GetTreeDevFields(tree)
  local closedCount = 0
  for _ in pairs(tree.collapsed) do closedCount = closedCount + 1 end

  local currentGroup = tree.current
  if not currentGroup or currentGroup == "" then
    currentGroup = "none"
  end

  return {
    { "Current group", currentGroup },
    { "Search", tree.filter ~= "" and tree.filter or "(empty)" },
    { "Rows shown", tostring(#tree.rows) },
    { "Closed groups", tostring(closedCount) },
  }
end

--- Make the tree's frame, with its sizes and what it keeps
local function CreateTreeFrame(parent, options)
  local maxRows = options.maxRows or TREE_MAX_ROWS
  if options.fitRows then
    maxRows = math.huge
  end

  local tree = CreateFrame("Frame", nil, parent)
  tree:SetWidth(options.width)
  tree.options = options
  tree.model = options.model or Core.FileSystem.GetTreeModel()
  tree.listWidth = options.width - TREE_SCROLLBAR_ROOM
  tree.maxListHeight = maxRows * ROW_HEIGHT -- tree:ResizeTree changes it
  tree.rowPool, tree.rows, tree.collapsed, tree.nodes, tree.filter = {}, {}, {}, {}, ""
  UI.AddMethods(tree, TreeMethods)
  UI.AddDevInfo(tree, "group tree", options.module, GetTreeDevFields, "Group tree")
  return tree
end

--- Fold a group here too when it's folded anywhere else
local function FollowFoldChanges(tree)
  UI.OnFoldsChanged(function()
    if tree.isFolding or not tree.nodes then
      return
    end

    ApplyFolds(tree)
    if tree:IsShown() then
      tree:Refresh()
    end
  end)
end

--- Add the line under the search box, which the caller words
local function AddNote(tree, top, topPoint, gap)
  local module = tree.options.module
  tree.note = Theme.StyleText(tree:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  tree.note:SetPoint("TOPLEFT", top, topPoint, UI.GROUP_TREE_EDGE, -gap)
  tree.note:SetPoint("RIGHT", tree, "RIGHT", 0, 0)
  tree.note:SetJustifyH("LEFT")
  tree.note:SetWordWrap(false)
  UI.AddTip(tree.note, { kind = "reveal", module = module, context = "showing a group list's full note" })
end

--[[
  Add the search row and the note, and place the heading line under them.
  Returns what the list sits under, at which of its points, and how far down from there
]]
local function AddPartsAboveList(tree)
  local options = tree.options
  local top, topPoint = tree, "TOPLEFT"
  local topGap, noteGap, listTop = 0, 0, 0
  if not options.noSearch then
    top, topPoint = AddSearchRow(tree), "BOTTOMLEFT"
    topGap, noteGap = TREE_GAP, TREE_NOTE_GAP
    listTop = ROW_HEIGHT + TREE_GAP -- the search row and the gap under it
  end

  local noteRoom = 0
  if options.note then
    noteRoom = TREE_NOTE_ROOM
    AddNote(tree, top, topPoint, noteGap)
  end

  -- UI.AddGroupTreeRows made the heading line
  local headerRoom = options.columns and HEADER_ROOM or 0
  if tree.header then
    tree.header:SetPoint("TOPLEFT", top, topPoint, 0, -(topGap + noteRoom))
  end

  tree.roomAboveList = listTop + noteRoom + headerRoom
  return top, topPoint, topGap + noteRoom + headerRoom
end

--- Open the empty room's menu on a right-click there
local function AddEmptyMenu(tree)
  local module = tree.options.module
  tree.scroll:SetScript(
    "OnMouseUp",
    Core.Guard(module, "opening the group list's menu", function(self, mouseButton)
      -- Not while a spell waits for its target. In combat that click can't go on to the world, and would open the menu
      if mouseButton == "RightButton" and not UI.IsSpellWaiting() then
        tree.OpenEmptyMenu(self)
      end
    end)
  )
  UI.AddWindowMouse(tree.scroll, module) -- after the script above, since it hooks the same one
end

--- Add the scrolling list the rows go in, with its wheel, its menu and its "no groups" line
local function AddList(tree, top, topPoint, offset)
  local options = tree.options
  local module = options.module
  tree.scroll, tree.child = UI.CreateScrollList(tree, tree.listWidth)
  tree.scroll:SetPoint("TOPLEFT", top, topPoint, 0, -offset)
  tree.scroll:SetWidth(tree.listWidth)
  UI.SetDevName(tree.scroll, options.listName or "Groups")
  UI.SetDevOwner(tree.scroll, module)
  -- The wheel then scrolls what the tree sits in, like a settings page
  if options.fitRows then
    tree.scroll:EnableMouseWheel(false)
  end

  tree.scroll:HookScript(
    "OnVerticalScroll",
    Core.Guard(module, "scrolling a group list", function()
      if tree.listHeight then
        tree:PaintShown()
      end
    end)
  )

  if options.emptyMenu then
    AddEmptyMenu(tree)
  end

  tree.empty = Theme.StyleText(tree.child:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  tree.empty:SetPoint("TOPLEFT", tree.child, "TOPLEFT", 4, -6)
  tree.empty:SetWidth(tree.listWidth - 10)
  tree.empty:SetJustifyH("LEFT")
end

--[[
  Make a tree of the player's TSM groups, with a search box. tree:Open(current) fills it
  options.width, options.maxRows: its width, and the rows it shows before it scrolls (14 unless given)
  options.module, options.context: for error messages. context is what a pick does
  options.model: where the groups come from, Core.FileSystem.GetTreeModel() unless given
  options.nodes(): the groups to show, in Core.FileSystem.BuildTree's shape, or nil for all of the model's
  options.openLevels: how many levels start open, 0 unless given
  options.onPick(path), options.isChecked(path): a click on a group, and whether it has the check (else the current one)
  options.onPickFile(node), options.isPickedFile(node): a click on an item, and whether it's the gold one
  options.onDrop(path, link): a bag item dropped on a group, or nil to take none
  options.onMoveGroup, options.onPlaceGroup, options.onMoveFile: drag its rows (UI.AddGroupTreeDrag)
  options.rowMenu(path), options.fileMenu(node), options.emptyMenu(): right-click entries for a group, an item and the
    empty room, as UI.OpenMenu takes them. In rowMenu's, { eye = true } marks where Hide / Show in bags goes, else it
    goes after them
  options.tsmEntry: false to leave Open in TSM Groups off a group's menu
  options.groupToggle, options.viewRows, options.folds: true for what a module offers (UI/Offers.lua), or a table of its
    own
  options.toggleStyle: "checkbox" for a checkbox in place of the eye
  options.columns: true for a heading line, and the Type and sync marks on each row
  options.nameTip(node): a line for the hover on a default RT group's or a view's name
  options.note: true for a line under the search box, tree.note, which the caller words
  options.noSearch: true for no search row
  options.fitRows: true to be as tall as its rows, and leave the wheel to the page it's on
  options.fill: true to always take all its room, so the empty part is the list's own
  options.onLayout(height): runs after every redraw
  options.onOpenTSMGroups(): runs before the TSM settings button opens TSM's page
  options.listName: the list's name in the dev tooltip
  options.rowFields(path): a group's own lines there, as { { name, value }, ... }
]]
---@param parent Frame
---@param options table
---@return Frame tree
function UI.CreateGroupTree(parent, options)
  local tree = CreateTreeFrame(parent, options)
  UI.AddGroupTreeRows(tree, HEADER_ROOM)
  UI.AddGroupTreeLocate(tree)
  if options.folds then
    FollowFoldChanges(tree)
  end

  local top, topPoint, offset = AddPartsAboveList(tree)
  AddList(tree, top, topPoint, offset)

  if options.onMoveGroup or options.onPlaceGroup or options.onMoveFile then
    UI.AddGroupTreeDrag(tree)
  end

  return tree
end
