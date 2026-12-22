-- RoboToolsCore, front end: the TSM group tree (UI widget, part of UI.lua). Its rows are UI/GroupTreeRows.lua;
-- dragging them is UI/GroupTreeDrag.lua; the row that glows for an item, UI/GroupTreeLocate.lua; the switches
-- other modules offer it, UI/Offers.lua.

local _, ns = ...
local Core = ns.Core
local Theme = Core.Theme
local UI = Core.UI
local SIZE = Theme.SIZE

-- ============================================================================
-- TSM group tree: a search box over your TSM groups, drawn like TSM's own tree (24px rows, 13px indents, its
-- carets and checkmark). Click a group to pick it; its caret opens and closes its subgroups; typing searches
-- every group by name (a flat list with full paths); Enter picks the first match of what's typed.
-- UI.GroupTree(parent, opts): opts = { width, maxRows (14: more scroll), module = M, context = what picking
--   does ("moving an item to a TSM group"), onPick = fn(path) (Esc in the search box empties it and leaves
--   the box, like the bags' search),
--   isChecked = fn(path) -> true for a row that gets the checkmark (default: the current group),
--   onLayout = fn(height) after every redraw (the tree is as tall as what it shows),
--   openLevels = how many levels start open (2 = the top-level groups and their subgroups; default 0),
--   groupToggle = true: each row gets the eye switch a module offers through UI.SetGroupToggle, when one does; a
--     table in that shape is the module's own switch (its own settings page's tree),
--   toggleStyle = "checkbox": the switch is a checkbox, like the rest of a settings page (default: the eye),
--   noSearch = true: no search row and no TSM settings button; the list starts at the tree's top,
--   listName = what the dev tooltip calls the list (default "Groups"; its Owner line is opts.module),
--   fitRows = true: the list is as tall as its rows, never scrolls, and leaves the mouse wheel to what it sits in,
--   onOpenTSMGroups = fn() before the TSM settings button (right of the search box) opens TSM's Groups page,
--   note = true: a one-line note under the search box (tree.note, dim; the caller sets its text), so the search
--     row can sit right under a title strip and still line up with a toolbar row beside it,
--   onDrop = fn(path, link): an item held on the cursor (picked up from a bag) was dropped on a group's row, by
--     letting go of the drag over it or by clicking it. The item goes back to its bag slot first. Without it,
--     rows take no drops.
--   onMoveGroup, canMoveGroup, onPlaceGroup, canPlaceGroup, onMoveFile: dragging rows (UI.AddGroupTreeDrag,
--     UI/GroupTreeDrag.lua; onPlaceGroup alone only moves a group among the ones beside it),
--   rowFields = fn(path) -> { { name, value }, ... }: the module's own lines for a group's row in the dev tooltip,
--   model = where the groups come from (Core.FileSystem.TreeModel, the one used when it's left out): the default
--     tree, its rows, what starts shut and how paths nest; the tree asks nothing else about groups,
--   nodes = fn() -> the tree to show, in the model's shape (Core.FileSystem.Tree); left out, the model's own.
--     A node with isFile is an item in a group (Core.FileSystem.Tree(true)): its row has the item's icon,
--   rowMenu = fn(path) -> { { label, onPick }, ... }: the module's own entries on a group's right-click menu. An
--     entry { eye = true } is where the eye's Hide / Show in bags goes (else it goes last); Open in TSM Groups
--     follows unless tsmEntry = false,
--   emptyMenu = fn() -> entries: a right-click on the list's empty room opens these (New group, ...), except
--     while a spell waits for its target (UI.SpellWaits),
--   fill = true: the list always takes all the room it's given (so that empty room is the list's own),
--   columns = true: a heading line over the list (Name, Type, the sync mark), and on each row (from its node) the
--     Type mark (Sell, or Do Not Sell when isDNS; its hover says which) and the sync mark (its hover too; green
--     while synced, gray while a change waits in it or in a group under it),
--   onPickFile = fn(node) a click on a file's row, fileMenu = fn(node) -> entries its right-click menu,
--   isPickedFile = fn(node) -> true for the file in gold (the one last clicked),
--   nameTip = fn(node) -> a line under "Default RT Item Group" when the name of a default RT group (or a view) is
--     hovered and not cut. Only those rows have a name hover, and each wears the "(RT)" tag (UI.RTTag),
--   viewRows = true: the views a module offers (UI.SetViewRows) sit among the top-level groups, or under the
--     group a view names (UI/GroupTreeViews.lua); a table in that shape is the module's own,
--   folds = true: the groups fold as a module's folds say (UI.SetFolds), and a caret's click folds them there too, so
--     every place folds the same groups; a table in that shape is the module's own. }
-- A row keeps its lit look while its menu is open.
-- tree:Open(current) reads TSM's groups again and shows them with current's branch open, in gold (and the top
-- openLevels levels open); tree:Reload() reads them again and keeps the search and the open groups;
-- tree:SetCurrent(path) moves the current group (gold + checkmark) and leaves the search and open groups as they
-- are; tree:SetFolded(path, folded) folds or opens one row (and with opts.folds, everywhere); tree:Refresh() redraws;
-- tree:Resize(width, maxHeight) gives it a new width and the most it grows to
-- (search box included; a resize grip's drag); tree:Locate(where), tree:LetGo(), tree:LetGoSoon() and
-- tree:StopLocating() make the row an item is in glow (UI/GroupTreeLocate.lua).
-- Its parts: tree.search, tree.header, tree.scroll, tree.child, tree.empty. tree.opts = the options it was made
-- with. tree.rows = what's shown ({ node, depth, label }), tree.rowPool = the row buttons (row.node, row.check,
-- row.expander, row.icon, row.sellMark (the Type mark), row.syncMark and its icon row.sync), tree.collapsed =
-- { [path] = true },
-- tree.filter = the search text.
-- ============================================================================

local ROW_HEIGHT = SIZE.tsmRow
local TREE_BUTTON_GAP = 4 -- the search box to the TSM settings button on its right
local TREE_MAX_ROWS = 14 -- TSM's GroupTree
local TREE_GAP = 6 -- between the search box and the tree
local TREE_NOTE_ROOM, TREE_NOTE_GAP = 16, 4 -- opts.note's line under the search box (its room, its gap above)
local TREE_SCROLLBAR_ROOM = 10 -- room on the tree's right for the thin scrollbar
local TREE_MIN_ROWS = 3 -- however small a drag makes it, the list shows this many rows
local TREE_TOP_LEVEL_ROW = { path = "", name = "Top level", children = {}, isTopLevel = true } -- (GroupTreeDrag)
local HEADER_ROOM = 16
local TREE_ROWS_BEYOND = 2 -- rows painted past the last one in view, so a scroll never shows a gap

-- The views a module offers (opts.viewRows): the tree's own, else the one offered through the core
local function ViewOffer(tree)
  local own = tree.opts.viewRows
  if type(own) == "table" then return own end
  return UI.viewRows
end

-- The folds a module offers (opts.folds): the tree's own table, else the one offered through the core
local function FoldOffer(tree)
  local own = tree.opts.folds
  if type(own) == "table" then return own end
  return own and UI.folds or nil
end

-- Puts the offered folds over what the tree has shut now: every group (and every view with parts) the module has an
-- answer for is folded or open as it says; the rest keep the tree's own state (a group the module doesn't show)
local function ApplyFolds(tree)
  local offer = FoldOffer(tree)
  if not (offer and offer.isFolded) then return end
  local collapsed = tree.collapsed
  local function Take(path)
    local folded = Core.SafeCall(offer.module, "reading a group's fold", offer.isFolded, path)
    if folded ~= nil then collapsed[path] = folded and true or nil end
  end
  local function Walk(nodes)
    for _, node in ipairs(nodes) do
      if not node.isFile then
        Take(node.path)
        Walk(node.children)
      end
    end
  end
  Walk(tree.nodes)
  if tree.opts.viewRows then
    for _, path in ipairs(UI.ViewRowPaths(ViewOffer(tree))) do Take(path) end
  end
end

-- Whether any of these groups, or a group in one, isn't a TSM one (then the TSM ones get their tag)
local function HasNonTSMGroup(nodes)
  for _, node in ipairs(nodes) do
    if node.isTSM == false or HasNonTSMGroup(node.children) then return true end
  end
  return false
end

-- Reads the tree to show again (opts.nodes, else the model's groups)
local function ReadNodes(tree)
  local opts = tree.opts
  tree.nodes = opts.nodes and Core.SafeCall(opts.module, "reading your groups", opts.nodes) or tree.model.Nodes()
  tree.mixed = HasNonTSMGroup(tree.nodes)
end

-- ============================================================================
-- What a group tree can do: UI.GroupTree gives these to each tree it makes (UI.AddMethods)
-- ============================================================================

local TreeMethods = {}

-- Redraws the tree for the current search and open / closed groups
function TreeMethods:Refresh()
  local opts = self.opts
  local rows = self.model.Rows(self.nodes, self.collapsed, self.filter)
  local searching = strtrim(self.filter or "") ~= ""
  -- (while searching: groups only)
  if opts.viewRows and not searching then UI.AddViewRows(rows, ViewOffer(self), self.collapsed) end
  -- (while a row is dragged, "Top level" tops the list: the place to drop it to take it out)
  if self.showTopLevelRow then
    table.insert(rows, 1, { node = TREE_TOP_LEVEL_ROW, depth = 0, label = TREE_TOP_LEVEL_ROW.name })
  end
  self.rows, self.searching = rows, searching
  if self.header then
    self.header.name:ClearAllPoints()
    self.header.name:SetPoint("LEFT", self.header, "LEFT", self.NameLeft(), 0)
  end
  local emptyText = ""
  if #rows == 0 then
    emptyText = #self.nodes == 0 and "No TSM groups yet." or "No groups match."
  end
  self.empty:SetText(emptyText)
  local listHeight = opts.fill and self.maxListHeight
    or math.min(math.max(#rows, 1) * ROW_HEIGHT, self.maxListHeight)
  self.listHeight = listHeight
  self.scroll:SetHeight(listHeight)
  UI.SetListHeight(self.scroll, self.child, #rows * ROW_HEIGHT)
  self.firstShown = nil -- (paint them all again)
  self:PaintShown()
  self:PlaceGlow() -- (the glowing row may be at another place now, or another row: a group folded or opened)
  local height = self.roomAboveList + listHeight
  self:SetHeight(height)
  if opts.onLayout then opts.onLayout(height) end
end

-- The rows in view get a button from the pool, at their own place on the list; the rest have none, so a list of
-- thousands of items costs a screen of buttons. A tree as tall as its rows (opts.fitRows) shows them all.
-- A row keeps its button for as long as it is in view (slot = its place modulo the pool's size), so a scroll only
-- paints the rows coming into view, and a button under the cursor (its tip, its open menu) still shows its own row.
-- tree.firstShown / countShown = the rows in view; tree:ShownRow(index) = the button that shows tree.rows[index],
-- or nil when it's out of view. Runs again as the list scrolls; tree:Refresh paints them all again.
function TreeMethods:PaintShown()
  local rows = self.rows
  local first, count, poolSize = 1, #rows, math.max(#rows, 1)
  local offset = self.scroll.GetVerticalScroll and self.scroll:GetVerticalScroll()
  if not self.opts.fitRows and type(offset) == "number" then
    poolSize = math.ceil(self.listHeight / ROW_HEIGHT) + TREE_ROWS_BEYOND
    first = math.max(1, math.floor(offset / ROW_HEIGHT) + 1)
    count = math.max(math.min(#rows - first + 1, poolSize), 0)
  end
  local repaint = self.firstShown == nil or poolSize ~= self.poolSize
  if not repaint and first == self.firstShown and count == self.countShown then return end
  self.firstShown, self.countShown, self.poolSize = first, count, poolSize
  for slot = 1, math.min(poolSize, #rows) do self.RowButton(slot) end -- (made in order: the pool has no holes)
  local used = {}
  for index = first, first + count - 1 do
    local slot = (index - 1) % poolSize + 1
    local row = self.rowPool[slot]
    used[slot] = true
    if repaint or row.rowIndex ~= index or not row:IsShown() then
      local shown = rows[index] -- { node, depth, label }
      row.node, row.rowIndex = shown.node, index
      self.PaintRow(row, shown, self.searching)
      row:ClearAllPoints()
      row:SetPoint("TOPLEFT", self.child, "TOPLEFT", 0, -(index - 1) * ROW_HEIGHT)
      row:Show()
    end
  end
  for slot, row in ipairs(self.rowPool) do
    if not used[slot] then
      row.node, row.rowIndex = nil, nil
      row:Hide()
    end
  end
end

---@param index integer a place in tree.rows
---@return Button|nil row
function TreeMethods:ShownRow(index)
  local first = self.firstShown or 1
  if not self.poolSize or index < first or index >= first + (self.countShown or 0) then return nil end
  return self.rowPool[(index - 1) % self.poolSize + 1]
end

-- Scrolls the list as little as it takes for tree.rows[index] to be in view (nothing moves when it is already)
---@param index integer a place in tree.rows
function TreeMethods:ScrollToRow(index)
  if self.opts.fitRows or not self.rows[index] then return end
  local offset = self.scroll:GetVerticalScroll() or 0
  local top, bottom = (index - 1) * ROW_HEIGHT, index * ROW_HEIGHT
  local listHeight = self.listHeight or 0
  if top >= offset and bottom <= offset + listHeight then return end
  if top > offset then top = math.max(bottom - listHeight, 0) end -- (below: it comes in at the bottom)
  -- (the list first, then its bar's thumb, which keeps the offset within the list's range)
  self.scroll:SetVerticalScroll(top)
  if self.scroll.ScrollBar then self.scroll.ScrollBar:SetValue(top) end
  self:PaintShown()
end

-- Reads the groups again and shows them with `current`'s branch open, the search emptied
---@param current string|nil the group to mark as current (nil = none)
function TreeMethods:Open(current)
  local opts = self.opts
  self.current = current
  ReadNodes(self)
  self.collapsed = self.model.Collapsed(self.nodes, current, opts.openLevels)
  -- (a view with parts, Suggest's: shut like a group when the tree starts with every group shut)
  if opts.viewRows and (opts.openLevels or 0) < 1 then UI.ShutViewRows(self.collapsed, ViewOffer(self)) end
  ApplyFolds(self) -- (the folds a module offers win: the same groups are folded in every place)
  self.filter = ""
  if self.search then self.search:SetSearch("") end
  self:Refresh()
end

-- The groups (and files) read again after a change, with the search and the open and shut groups kept
function TreeMethods:Reload()
  ReadNodes(self)
  self:Refresh()
end

-- Folds or opens one row (a group, or a view with parts), and with opts.folds says so to the module that keeps the
-- folds, so every other place folds it too. Redraws nothing: the caller does.
---@param path string a group's path, or a view row's
---@param folded boolean
function TreeMethods:SetFolded(path, folded)
  self.collapsed[path] = folded and true or nil
  local offer = FoldOffer(self)
  if not (offer and offer.setFolded) then return end
  self.foldingNow = true -- (the change comes back to this tree as news: it has it already)
  Core.SafeCall(offer.module, "folding a group everywhere", offer.setFolded, path, folded and true or false)
  self.foldingNow = nil
end

---@param current string|nil the group to mark as current (nil = none)
function TreeMethods:SetCurrent(current)
  self.current = current
  self:Refresh()
end

---@param width number
---@param maxHeight number the whole tree's, search box included
function TreeMethods:Resize(width, maxHeight)
  local listWidth = width - TREE_SCROLLBAR_ROOM
  self.listWidth = listWidth
  if not self.opts.fitRows then
    self.maxListHeight = math.max(maxHeight - self.roomAboveList, TREE_MIN_ROWS * ROW_HEIGHT)
  end
  self:SetWidth(width)
  self.scroll:SetWidth(listWidth)
  self.child:SetWidth(listWidth)
  self.empty:SetWidth(listWidth - 10)
  if self.header then self.header:SetWidth(listWidth) end
  for _, row in ipairs(self.rowPool) do row:SetWidth(listWidth) end
  self:Refresh()
end

-- ============================================================================
-- Building one
-- ============================================================================

-- Esc in the search box, like the bags' search: it empties the search and leaves the box (the tree shows every
-- group again)
local function OnSearchEscape(tree, box)
  box:SetSearch("")
  tree.filter = ""
  tree:Refresh()
  box:ClearFocus()
end

-- Enter in the search box picks the first match of what's typed. With nothing typed the first row is just the top
-- of the whole tree, so Enter picks nothing then.
local function OnSearchEnter(tree, box)
  if strtrim(tree.filter or "") == "" then
    box:ClearFocus()
    return
  end
  for _, shown in ipairs(tree.rows) do
    if not shown.node.isFile then
      tree.Pick(shown.node.path)
      return
    end
  end
end

-- The search row on the tree's top: the search box (tree.search), and right of it the TSM settings button
-- (tree.tsmGroups): TSM's own Groups page, where groups are made, renamed and moved. Returns the search box.
local function AddSearchRow(tree)
  local opts = tree.opts
  local module = opts.module
  local search = UI.SearchBox(tree, { hint = "Search groups", module = module, context = "searching your groups",
    onChange = function(text)
      tree.filter = text
      tree:Refresh()
    end })
  tree.search = search
  local tsmGroups = UI.SettingsButton(tree, "tsm", { height = ROW_HEIGHT, module = module,
    context = "opening TSM's Groups page", opens = "TSM Groups",
    onClick = function()
      if opts.onOpenTSMGroups then opts.onOpenTSMGroups() end
      UI.OpenTSMGroups()
    end })
  tsmGroups:SetPoint("TOPRIGHT", tree, "TOPRIGHT", 0, 0)
  tree.tsmGroups = tsmGroups
  search:SetPoint("TOPLEFT", tree, "TOPLEFT", 0, 0)
  search:SetPoint("TOPRIGHT", tsmGroups, "TOPLEFT", -TREE_BUTTON_GAP, 0)
  search:SetScript("OnEscapePressed", function(box) OnSearchEscape(tree, box) end)
  search:SetScript("OnEnterPressed", function(box) OnSearchEnter(tree, box) end)
  return search
end

---@param parent Frame
---@param opts table
---@return Frame tree
function UI.GroupTree(parent, opts)
  local module = opts.module
  local maxRows = opts.fitRows and math.huge or (opts.maxRows or TREE_MAX_ROWS)
  local tree = CreateFrame("Frame", nil, parent)
  tree:SetWidth(opts.width)
  tree.opts = opts
  tree.model = opts.model or Core.FileSystem.TreeModel()
  tree.listWidth = opts.width - TREE_SCROLLBAR_ROOM
  tree.maxListHeight = maxRows * ROW_HEIGHT -- (the most the list grows to: tree:Resize changes it)
  tree.rowPool, tree.rows, tree.collapsed, tree.nodes, tree.filter = {}, {}, {}, {}, ""
  UI.AddMethods(tree, TreeMethods)
  UI.AddDevInfo(tree, "group tree", module, function(self)
    local closed = 0
    for _ in pairs(self.collapsed) do closed = closed + 1 end
    return {
      { "Current group", self.current and self.current ~= "" and self.current or "none" },
      { "Search", self.filter ~= "" and self.filter or "(empty)" },
      { "Rows shown", tostring(#self.rows) },
      { "Closed groups", tostring(closed) },
    }
  end, "Group tree")
  -- (the rows, their switch, menus and the heading line: UI/GroupTreeRows.lua)
  UI.AddGroupTreeRows(tree, HEADER_ROOM)
  UI.AddGroupTreeLocate(tree)
  -- (a group folded somewhere else, in the bags or another tree: this one folds it too)
  if opts.folds then
    UI.OnFoldsChanged(function()
      if tree.foldingNow or not tree.nodes then return end
      ApplyFolds(tree)
      if tree:IsShown() then tree:Refresh() end
    end)
  end

  -- What the note, the heading line and the list sit under: the search row, or the tree's top without one
  local top, topPoint, topGap, noteGap, listTop = tree, "TOPLEFT", 0, 0, 0
  if not opts.noSearch then
    top, topPoint, topGap, noteGap = AddSearchRow(tree), "BOTTOMLEFT", TREE_GAP, TREE_NOTE_GAP
    listTop = ROW_HEIGHT + TREE_GAP -- (the search row and the gap under it)
  end
  local noteRoom = opts.note and TREE_NOTE_ROOM or 0
  if opts.note then
    tree.note = Theme.Text(tree:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
    tree.note:SetPoint("TOPLEFT", top, topPoint, UI.GROUP_TREE_EDGE, -noteGap)
    tree.note:SetPoint("RIGHT", tree, "RIGHT", 0, 0)
    tree.note:SetJustifyH("LEFT")
    tree.note:SetWordWrap(false)
    UI.AddTip(tree.note, { kind = "reveal", module = opts.module, context = "showing a group list's full note" })
  end
  -- The heading line over the list (opts.columns, made with the rows): Name, Type and the sync mark
  local headerRoom = opts.columns and HEADER_ROOM or 0
  if tree.header then tree.header:SetPoint("TOPLEFT", top, topPoint, 0, -(topGap + noteRoom)) end
  -- (what sits above the list: the search row and the gap under it, the note, the heading line)
  tree.roomAboveList = listTop + noteRoom + headerRoom
  tree.scroll, tree.child = UI.ScrollList(tree, tree.listWidth)
  tree.scroll:SetPoint("TOPLEFT", top, topPoint, 0, -(topGap + noteRoom + headerRoom))
  tree.scroll:SetWidth(tree.listWidth)
  UI.SetDevName(tree.scroll, opts.listName or "Groups")
  UI.SetDevOwner(tree.scroll, module)
  -- (a list as tall as its rows never scrolls: the wheel scrolls what it sits in, like a settings page)
  if opts.fitRows then tree.scroll:EnableMouseWheel(false) end
  -- (only the rows in view have buttons: a scroll paints the ones coming into view)
  tree.scroll:HookScript("OnVerticalScroll", Core.Guard(module, "scrolling a group list", function()
    if tree.listHeight then tree:PaintShown() end
  end))
  -- (a right-click on the list where there's no row: the list's own menu, opts.emptyMenu. Not while a spell waits
  -- for its target: that right-click is meant for the spell. Out of combat it goes through to the world and never
  -- lands here; in combat it can't, and the menu would open with Disenchant still on the cursor)
  if opts.emptyMenu then
    tree.scroll:SetScript("OnMouseUp", Core.Guard(module, "opening the group list's menu", function(self, mouseButton)
      if mouseButton == "RightButton" and not UI.SpellWaits() then tree.OpenEmptyMenu(self) end
    end))
    UI.AddWindowMouse(tree.scroll, module) -- (after the script above: it hooks the same one)
  end
  tree.empty = Theme.Text(tree.child:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  tree.empty:SetPoint("TOPLEFT", tree.child, "TOPLEFT", 4, -6)
  tree.empty:SetWidth(tree.listWidth - 10)
  tree.empty:SetJustifyH("LEFT")

  if opts.onMoveGroup or opts.onPlaceGroup or opts.onMoveFile then UI.AddGroupTreeDrag(tree) end
  return tree
end
