-- RoboToolsCore, front end: the TSM group tree (UI widget, part of UI.lua). The popup that holds one is
-- UI/GroupPopup.lua; its rows are UI/GroupTreeRows.lua; dragging them is UI/GroupTreeDrag.lua; the switches other
-- modules offer it, UI/Offers.lua.

local _, ns = ...
local Core = ns.Core
local TSM, Theme = Core.TSM, Core.Theme
local UI = Core.UI
local SIZE = Theme.SIZE

-- ============================================================================
-- TSM group tree: a search box over your TSM groups, drawn like TSM's own tree (24px rows, 13px indents, its
-- carets and checkmark). Click a group to pick it; its caret opens and closes its subgroups; typing searches
-- every group by name (a flat list with full paths); Enter picks the first match of what's typed.
-- UI.GroupTree(parent, opts): opts = { width, maxRows (14: more scroll), module = M, context = what picking
--   does ("moving an item to a TSM group"), onPick = fn(path), onEscape = fn() (Esc in the search box; without it, Esc
--   empties the search and leaves the box, like the bags' search),
--   isChecked = fn(path) -> true for a row that gets the checkmark (default: the current group),
--   onLayout = fn(height) after every redraw (the tree is as tall as what it shows),
--   openLevels = how many levels start open (2 = the top-level groups and their subgroups; default 0),
--   groupToggle = true: each row gets the eye switch a module offers through UI.SetGroupToggle, when one does; a
--     table in that shape is the module's own switch (its own settings page's tree),
--   toggleStyle = "checkbox": the switch is a checkbox, like the rest of a settings page (default: the eye),
--   noSearch = true: no search row and no TSM settings button; the list starts at the tree's top,
--   fitRows = true: the list is as tall as its rows, never scrolls, and leaves the mouse wheel to what it sits in,
--   onOpenTSMGroups = fn() before the TSM settings button (right of the search box) opens TSM's Groups page,
--   note = true: a one-line note under the search box (tree.note, dim; the caller sets its text), so the search
--     row can sit right under a title strip and still line up with a toolbar row beside it; noteRoom = its height
--     when the caller draws it bigger (the Picker's picked item, UAT 1zb r9 N10; default TREE_NOTE_ROOM),
--   onDrop = fn(path, link): an item held on the cursor (picked up from a bag) was dropped on a group's row, by
--     letting go of the drag over it or by clicking it. The item goes back to its bag slot first. Without it,
--     rows take no drops.
--   onMoveGroup, canMoveGroup, onPlaceGroup, canPlaceGroup, onMoveFile: dragging rows (UI.AddGroupTreeDrag,
--     UI/GroupTreeDrag.lua; onPlaceGroup alone only moves a group among the ones beside it),
--   rowFields = fn(path) -> { { name, value }, ... }: the module's own lines for a group's row in the dev tooltip,
--   nodes = fn() -> the tree to show, in TSM.GroupTree's shape (Core.FileSystem.Tree); left out, TSM's groups.
--     A node with isFile is an item in a group (Core.FileSystem.Tree(true)): its row has the item's icon,
--   rowMenu = fn(path) -> { { label, onPick }, ... }: the module's own entries on a group's right-click menu. An
--     entry { eye = true } is where the eye's Hide / Show in bags goes (else it goes last); Open in TSM Groups
--     follows unless tsmEntry = false,
--   emptyMenu = fn() -> entries: a right-click on the list's empty room opens these (New group, ...),
--   fill = true: the list always takes all the room it's given (so that empty room is the list's own),
--   columns = true: a heading line over the list, and on each row (from its node) DNS Yes / No (isDNS), Items
--     (itemCount, a group's own) and the sync mark (green while synced, gray while a change waits),
--   onPickFile = fn(node) a click on a file's row, fileMenu = fn(node) -> entries its right-click menu,
--   isPickedFile = fn(node) -> true for the file in gold (the item a module is working on),
--   viewRows = true: the views a module offers (UI.SetViewRows) sit among the top-level groups
--     (UI/GroupTreeViews.lua); a table in that shape is the module's own. }
-- A row keeps its lit look while its menu is open.
-- tree:Open(current) reads TSM's groups again and shows them with current's branch open, in gold (and the top
-- openLevels levels open); tree:Reload() reads them again and keeps the search and the open groups;
-- tree:SetCurrent(path) moves the current group (gold + checkmark) and leaves the search and open groups as they
-- are; tree:Refresh() redraws; tree:Resize(width, maxHeight) gives it a new width and the most it grows to
-- (search box included; a resize grip's drag).
-- Its parts: tree.search, tree.header, tree.scroll, tree.child, tree.empty. tree.rows = what's
-- shown ({ node, depth, label }), tree.rowPool = the row buttons (row.node, row.check, row.expander, row.icon,
-- row.kind (the Group Type icon), row.count, row.sync), tree.collapsed = { [path] = true }, tree.filter = the search
-- text.
-- UI.GroupPopup(name, opts) is a popup that asks for a group: a title, the close X and the tree.
-- ============================================================================

local TREE_BUTTON_GAP = 4 -- the search box to the TSM settings button on its right
local TREE_MAX_ROWS = 14 -- TSM's GroupTree
local TREE_GAP = 6 -- between the search box and the tree
local TREE_NOTE_ROOM, TREE_NOTE_GAP = 16, 4 -- opts.note's line under the search box (its room, its gap above)
local TREE_SCROLLBAR_ROOM = 10 -- room on the tree's right for the thin scrollbar
local TREE_MIN_ROWS = 3 -- however small a drag makes it, the list shows this many rows
local TREE_TOP_LEVEL_ROW = { path = "", name = "Top level", children = {}, isTopLevel = true } -- (GroupTreeDrag)
local HEADER_ROOM = 16

---@param parent Frame
---@param opts table
---@return Frame tree
function UI.GroupTree(parent, opts)
  local module, rowHeight = opts.module, SIZE.tsmRow
  local maxRows = opts.fitRows and math.huge or (opts.maxRows or TREE_MAX_ROWS)
  local maxListHeight = maxRows * rowHeight
  local tree = CreateFrame("Frame", nil, parent)
  tree:SetWidth(opts.width)
  tree.listWidth = opts.width - TREE_SCROLLBAR_ROOM
  tree.rowPool, tree.rows, tree.collapsed, tree.nodes, tree.filter = {}, {}, {}, {}, ""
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
  UI.AddGroupTreeRows(tree, opts, HEADER_ROOM)
  -- The views a module offers (opts.viewRows): its own, else the one offered through the core
  local function ViewOffer()
    if type(opts.viewRows) == "table" then return opts.viewRows end
    return UI.viewRows
  end

  -- What the note, the heading line and the list sit under: the search row, or the tree's top without one
  local search, top, topPoint, topGap, noteGap = nil, tree, "TOPLEFT", 0, 0
  if not opts.noSearch then
    search = UI.SearchBox(tree, { hint = "Search groups", module = module, context = "searching your groups",
      onChange = function(text)
        tree.filter = text
        tree:Refresh()
      end })
    tree.search = search
    -- The TSM settings button, right of the search box: TSM's own Groups page, where groups are made, renamed and moved
    local tsmGroups = UI.SettingsButton(tree, "tsm", { height = rowHeight, module = module,
      context = "opening TSM's Groups page",
      tipText = "Opens TSM's Groups page: make, rename and move your groups there.",
      onClick = function()
        if opts.onOpenTSMGroups then opts.onOpenTSMGroups() end
        UI.OpenTSMGroups()
      end })
    tsmGroups:SetPoint("TOPRIGHT", tree, "TOPRIGHT", 0, 0)
    tree.tsmGroups = tsmGroups
    search:SetPoint("TOPLEFT", tree, "TOPLEFT", 0, 0)
    search:SetPoint("TOPRIGHT", tsmGroups, "TOPLEFT", -TREE_BUTTON_GAP, 0)
    search:SetScript("OnEscapePressed", function(box)
      if opts.onEscape then
        Core.SafeCall(module, "closing the group list", opts.onEscape)
      else
        -- Like the bags' search: Esc empties the search and leaves the box (the tree shows every group again)
        box:SetSearch("")
        tree.filter = ""
        tree:Refresh()
        box:ClearFocus()
      end
    end)
    -- Enter picks the first match of what's typed. With nothing typed the first row is just the top of the
    -- whole tree, so Enter picks nothing then.
    search:SetScript("OnEnterPressed", function(box)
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
    end)
    top, topPoint, topGap, noteGap = search, "BOTTOMLEFT", TREE_GAP, TREE_NOTE_GAP
  end
  -- (the search row and the gap under it)
  local listTop = opts.noSearch and 0 or rowHeight + TREE_GAP

  local noteRoom = opts.note and math.max(TREE_NOTE_ROOM, tonumber(opts.noteRoom) or 0) or 0
  if opts.note then
    tree.note = Theme.Text(tree:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
    tree.note:SetPoint("TOPLEFT", top, topPoint, UI.GROUP_TREE_EDGE, -noteGap)
    tree.note:SetPoint("RIGHT", tree, "RIGHT", 0, 0)
    tree.note:SetJustifyH("LEFT")
    tree.note:SetWordWrap(false)
  end
  -- The heading line over the list (opts.columns, made with the rows): Name, DNS, Items and the sync mark
  local headerRoom = opts.columns and HEADER_ROOM or 0
  if tree.header then tree.header:SetPoint("TOPLEFT", top, topPoint, 0, -(topGap + noteRoom)) end
  tree.scroll, tree.child = UI.ScrollList(tree, tree.listWidth)
  tree.scroll:SetPoint("TOPLEFT", top, topPoint, 0, -(topGap + noteRoom + headerRoom))
  tree.scroll:SetWidth(tree.listWidth)
  -- (a list as tall as its rows never scrolls: the wheel scrolls what it sits in, like a settings page)
  if opts.fitRows then tree.scroll:EnableMouseWheel(false) end
  -- (a right-click on the list where there's no row: the list's own menu, opts.emptyMenu)
  if opts.emptyMenu then
    tree.scroll:EnableMouse(true)
    tree.scroll:SetScript("OnMouseUp", Core.Guard(module, "opening the group list's menu", function(self, mouseButton)
      if mouseButton == "RightButton" then tree.OpenEmptyMenu(self) end
    end))
  end
  tree.empty = Theme.Text(tree.child:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  tree.empty:SetPoint("TOPLEFT", tree.child, "TOPLEFT", 4, -6)
  tree.empty:SetWidth(tree.listWidth - 10)
  tree.empty:SetJustifyH("LEFT")

  if opts.onMoveGroup or opts.onPlaceGroup or opts.onMoveFile then UI.AddGroupTreeDrag(tree, opts) end

  -- Redraws the tree for the current search and open / closed groups
  function tree:Refresh()
    local rows = TSM.GroupRows(self.nodes, self.collapsed, self.filter)
    local searching = strtrim(self.filter or "") ~= ""
    -- (while searching: groups only)
    if opts.viewRows and not searching then UI.AddViewRows(rows, ViewOffer(), self.collapsed) end
    -- (while a row is dragged, "Top level" tops the list: the place to drop it to take it out)
    if self.showTopLevelRow then
      table.insert(rows, 1, { node = TREE_TOP_LEVEL_ROW, depth = 0, label = TREE_TOP_LEVEL_ROW.name })
    end
    self.rows = rows
    if self.header then
      self.header.name:ClearAllPoints()
      self.header.name:SetPoint("LEFT", self.header, "LEFT", self.NameLeft(), 0)
    end
    for index, shown in ipairs(rows) do -- shown = { node, depth, label }
      local row = self.RowButton(index)
      row.node = shown.node
      self.PaintRow(row, shown, searching)
      row:ClearAllPoints()
      row:SetPoint("TOPLEFT", self.child, "TOPLEFT", 0, -(index - 1) * rowHeight)
      row:Show()
    end
    for index = #rows + 1, #self.rowPool do self.rowPool[index]:Hide() end
    local emptyText = ""
    if #rows == 0 then
      emptyText = #self.nodes == 0 and "No TSM groups yet." or "No groups match."
    end
    self.empty:SetText(emptyText)
    local listHeight = opts.fill and maxListHeight or math.min(math.max(#rows, 1) * rowHeight, maxListHeight)
    self.scroll:SetHeight(listHeight)
    UI.SetListHeight(self.scroll, self.child, #rows * rowHeight)
    -- (the search box and the gap under it, its note, the heading line, the list)
    local height = listTop + noteRoom + headerRoom + listHeight
    self:SetHeight(height)
    if opts.onLayout then opts.onLayout(height) end
  end

  -- Reads the tree to show again (opts.nodes, else TSM's groups)
  local function ReadNodes()
    tree.nodes = opts.nodes and Core.SafeCall(module, "reading your groups", opts.nodes) or TSM.GroupTree()
    local function AnyOther(list) -- (whether any shown group isn't a TSM one: then the TSM ones get their tag)
      for _, node in ipairs(list) do
        if node.isTSM == false or AnyOther(node.children) then return true end
      end
      return false
    end
    tree.mixed = AnyOther(tree.nodes)
  end

  function tree:Open(current)
    self.current = current
    ReadNodes()
    self.collapsed = TSM.CollapsedGroups(self.nodes, current, opts.openLevels)
    -- (a view with parts, Suggest's: shut like a group when the tree starts with every group shut)
    if opts.viewRows and (opts.openLevels or 0) < 1 then UI.ShutViewRows(self.collapsed, ViewOffer()) end
    self.filter = ""
    if search then search:SetSearch("") end
    self:Refresh()
  end

  -- The groups (and files) read again after a change, with the search and the open and shut groups kept
  function tree:Reload()
    ReadNodes()
    self:Refresh()
  end

  ---@param current string|nil the group to mark as current (nil = none)
  function tree:SetCurrent(current)
    self.current = current
    self:Refresh()
  end

  ---@param width number
  ---@param maxHeight number the whole tree's, search box included
  function tree:Resize(width, maxHeight)
    local listWidth = width - TREE_SCROLLBAR_ROOM
    self.listWidth = listWidth
    if not opts.fitRows then
      maxListHeight = math.max(maxHeight - listTop - noteRoom - headerRoom, TREE_MIN_ROWS * rowHeight)
    end
    self:SetWidth(width)
    self.scroll:SetWidth(listWidth)
    self.child:SetWidth(listWidth)
    self.empty:SetWidth(listWidth - 10)
    if self.header then self.header:SetWidth(listWidth) end
    for _, row in ipairs(self.rowPool) do row:SetWidth(listWidth) end
    self:Refresh()
  end
  return tree
end

-- The tallest a group tree gets by default (its search box and TREE_MAX_ROWS rows)
UI.GROUP_TREE_HEIGHT = SIZE.tsmRow + TREE_GAP + TREE_MAX_ROWS * SIZE.tsmRow
UI.GROUP_TREE_MIN_HEIGHT = SIZE.tsmRow + TREE_GAP + TREE_MIN_ROWS * SIZE.tsmRow
