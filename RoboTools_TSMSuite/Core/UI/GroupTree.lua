-- RoboToolsCore, front end: the TSM group tree (UI widget, part of UI.lua). The popup that holds one is
-- UI/GroupPopup.lua; dragging its rows is UI/GroupTreeDrag.lua; the switches other modules offer it, UI/Offers.lua.

local _, ns = ...
local Core = ns.Core
local TSM, Theme = Core.TSM, Core.Theme
local UI, Tooltip = Core.UI, Core.Tooltip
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
--   groupToggle = true: each row gets the eye switch a module offers through UI.SetGroupToggle, when one does,
--   onOpenTSMGroups = fn() before the TSM settings button (right of the search box) opens TSM's Groups page,
--   note = true: a one-line note under the search box (tree.note, dim; the caller sets its text), so the search
--     row can sit right under a title strip and still line up with a toolbar row beside it; noteRoom = its height
--     when the caller draws it bigger (the Picker's picked item, UAT 1zb r9 N10; default TREE_NOTE_ROOM),
--   onDrop = fn(path, link): an item held on the cursor (picked up from a bag) was dropped on a group's row, by
--     letting go of the drag over it or by clicking it. The item goes back to its bag slot first. Without it,
--     rows take no drops.
--   onMoveGroup, canMoveGroup, onMoveFile: dragging rows (UI.AddGroupTreeDrag, UI/GroupTreeDrag.lua),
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
--     (UI/GroupTreeViews.lua). }
-- A row keeps its lit look while its menu is open.
-- tree:Open(current) reads TSM's groups again and shows them with current's branch open, in gold (and the top
-- openLevels levels open); tree:Reload() reads them again and keeps the search and the open groups;
-- tree:SetCurrent(path) moves the current group (gold + checkmark) and leaves the search and open groups as they
-- are; tree:Refresh() redraws; tree:Resize(width, maxHeight) gives it a new width and the most it grows to
-- (search box included; a resize grip's drag).
-- Its parts: tree.search, tree.header, tree.scroll, tree.child, tree.empty. tree.rows = what's
-- shown ({ node, depth, label }), tree.rowPool = the row buttons (row.node, row.check, row.expander, row.icon,
-- row.dns, row.count, row.sync), tree.collapsed = { [path] = true }, tree.filter = the search text.
-- UI.GroupPopup(name, opts) is a popup that asks for a group: a title, the close X and the tree.
-- ============================================================================

local TREE_TOGGLE_SIZE = UI.EYE_SIZE -- the eye switch's click area
local TREE_BUTTON_GAP = 4 -- the search box to the TSM settings button on its right
local TREE_TOGGLE_GAP = 4 -- the eye column to the tree right of it

local TREE_INDENT, TREE_EXPANDER_WIDTH, TREE_MAX_ROWS = 13, 16, 14 -- TSM's GroupTree
local TREE_EDGE = 4 -- a top-level row's caret to the tree's left edge
local TREE_GAP = 6 -- between the search box and the tree
local TREE_NOTE_ROOM, TREE_NOTE_GAP = 16, 4 -- opts.note's line under the search box (its room, its gap above)
local TREE_SCROLLBAR_ROOM = 10 -- room on the tree's right for the thin scrollbar
local TREE_MIN_ROWS = 3 -- however small a drag makes it, the list shows this many rows
local TREE_TSM_TAG = "TSM" -- the tag on a TSM group's row in a tree that also shows other folders
local TREE_TOP_LEVEL_ROW = { path = "", name = "Top level", children = {}, isTopLevel = true } -- (GroupTreeDrag)
local TREE_FILE_ICON = 16 -- a file row's item icon
-- opts.columns: right to left, the sync mark, Items, DNS and the kind (their widths and the gap between), and the
-- heading line
local COL_SYNC, COL_ITEMS, COL_DNS, COL_KIND, COL_GAP = 16, 34, 28, 14, 2
local COLUMNS_WIDTH = COL_SYNC + COL_ITEMS + COL_DNS + COL_KIND + 4 * COL_GAP
local HEADER_ROOM = 16

-- Puts a column's text (or the sync mark) on a row or the heading line, right to left from its right edge
local function PlaceColumns(frame, dns, count, sync, kind)
  kind:SetSize(COL_KIND, COL_KIND)
  kind:SetPoint("RIGHT", frame, "RIGHT", -(4 * COL_GAP + COL_SYNC + COL_ITEMS + COL_DNS), 0)
  sync:SetPoint("RIGHT", frame, "RIGHT", -COL_GAP, 0)
  count:SetPoint("RIGHT", frame, "RIGHT", -(2 * COL_GAP + COL_SYNC), 0)
  count:SetWidth(COL_ITEMS)
  count:SetJustifyH("RIGHT")
  dns:SetPoint("RIGHT", frame, "RIGHT", -(3 * COL_GAP + COL_SYNC + COL_ITEMS), 0)
  dns:SetWidth(COL_DNS)
  dns:SetJustifyH("CENTER")
end

---@param parent Frame
---@param opts table
---@return Frame tree
function UI.GroupTree(parent, opts)
  local module, rowHeight = opts.module, SIZE.tsmRow
  local listWidth = opts.width - TREE_SCROLLBAR_ROOM
  local maxListHeight = (opts.maxRows or TREE_MAX_ROWS) * rowHeight
  local tree = CreateFrame("Frame", nil, parent)
  tree:SetWidth(opts.width)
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

  local function Pick(path)
    Core.SafeCall(module, opts.context or "picking a TSM group", opts.onPick, path)
  end
  -- An item held on the cursor lands on a group's row: it goes back to its bag slot, and opts.onDrop hears
  -- which item and which group. Returns whether there was an item to drop.
  local function Drop(path)
    local link = opts.onDrop and Core.Item.CursorLink()
    if not link then return false end
    Core.Item.ClearCursor()
    Core.SafeCall(module, "dropping an item on a TSM group", opts.onDrop, path, link)
    return true
  end

  local search = UI.SearchBox(tree, { hint = "Search groups", module = module, context = "searching your groups",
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
        Pick(shown.node.path)
        return
      end
    end
  end)

  local noteRoom = opts.note and math.max(TREE_NOTE_ROOM, tonumber(opts.noteRoom) or 0) or 0
  if opts.note then
    tree.note = Theme.Text(tree:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
    tree.note:SetPoint("TOPLEFT", search, "BOTTOMLEFT", TREE_EDGE, -TREE_NOTE_GAP)
    tree.note:SetPoint("RIGHT", tree, "RIGHT", 0, 0)
    tree.note:SetJustifyH("LEFT")
    tree.note:SetWordWrap(false)
  end
  -- The heading line over the list (opts.columns): Name, DNS, Items and the sync mark, over their columns
  local headerRoom = opts.columns and HEADER_ROOM or 0
  if opts.columns then
    local header = CreateFrame("Frame", nil, tree)
    header:SetPoint("TOPLEFT", search, "BOTTOMLEFT", 0, -(TREE_GAP + noteRoom))
    header:SetSize(listWidth, HEADER_ROOM)
    header.name = Theme.Text(header:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
    header.name:SetText("Name")
    header.dns = Theme.Text(header:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
    header.dns:SetText("DNS")
    header.count = Theme.Text(header:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
    header.count:SetText("Items")
    header.sync = header:CreateTexture(nil, "ARTWORK")
    UI.SetIcon(header.sync, "sync", "textDim")
    header.kind = header:CreateTexture(nil, "ARTWORK") -- (no heading of its own: the icons say what they are)
    PlaceColumns(header, header.dns, header.count, header.sync, header.kind)
    UI.AddTip(header, "Your groups", "The icon: Equipment, Quest or Keys, when the group is one or sits inside one. " ..
      "DNS: Do Not Sell, a group's own or from a group above it. An item is DNS when " ..
      "Blizzard says it can't be sold or moved, else when its group is. Items: the items in the " ..
      "group itself (not its subgroups). The circle arrow is green while TSM has the group as shown, gray while a " ..
      "change waits for Resync and reload.", module)
    tree.header = header
  end
  tree.scroll, tree.child = UI.ScrollList(tree, listWidth)
  tree.scroll:SetPoint("TOPLEFT", search, "BOTTOMLEFT", 0, -(TREE_GAP + noteRoom + headerRoom))
  tree.scroll:SetWidth(listWidth)
  -- (a right-click on the list where there's no row: the list's own menu, opts.emptyMenu)
  if opts.emptyMenu then
    tree.scroll:EnableMouse(true)
    tree.scroll:SetScript("OnMouseUp", Core.Guard(module, "opening the group list's menu", function(self, mouseButton)
      if mouseButton == "RightButton" and tree.OpenEmptyMenu then tree.OpenEmptyMenu(self) end
    end))
  end
  tree.empty = Theme.Text(tree.child:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  tree.empty:SetPoint("TOPLEFT", tree.child, "TOPLEFT", 4, -6)
  tree.empty:SetWidth(listWidth - 10)
  tree.empty:SetJustifyH("LEFT")

  if opts.onMoveGroup or opts.onMoveFile then UI.AddGroupTreeDrag(tree, opts) end

  -- Whether a group's eye is on (nil while no module offers one)
  local function GroupEyeOn(path)
    local toggle = UI.groupToggle
    if not toggle then return nil end
    return Core.SafeCall(toggle.module, "checking a group's switch", toggle.isOn, path) and true or false
  end

  -- Flips a group's eye (the eye takes the groups under it along when the module offers that: setBranch)
  local function FlipGroupEye(path)
    local toggle = UI.groupToggle
    if not toggle then return end
    local flip = toggle.setBranch or toggle.set
    Core.SafeCall(toggle.module, toggle.title or "switching a group", flip, path, not GroupEyeOn(path))
    tree:Refresh()
  end

  -- Opens a row's menu; the row stays lit until it shuts
  local function OpenMenuOn(row, entries, context)
    if #entries == 0 then return end
    row.menuOpen = true
    UI.SetHover(row, true)
    UI.OpenMenu(row, entries, module, context, function()
      row.menuOpen = nil
      UI.SetHover(row, row.IsMouseOver ~= nil and row:IsMouseOver() == true)
    end)
  end

  -- A right-click on a group's row: the module's own entries (opts.rowMenu), its eye in words (Hide / Show), and
  -- TSM's Groups page (unless opts.tsmEntry is false)
  local function OpenRowMenu(row)
    local path = row.node.path
    local isOn = GroupEyeOn(path)
    local toggle = UI.groupToggle
    if isOn ~= nil and toggle and toggle.hasEye
        and Core.SafeCall(toggle.module, "checking a group's switch", toggle.hasEye, path) == false then
      isOn = nil -- (a group with no switch, Full Inventory: no Hide / Show in bags either)
    end
    local eyeEntry = isOn ~= nil and { label = isOn and "Hide in bags" or "Show in bags",
      onPick = function() FlipGroupEye(path) end } or nil
    local entries, eyePlaced = {}, false
    local own = opts.rowMenu and Core.SafeCall(module, "building a group's menu", opts.rowMenu, path)
    for _, entry in ipairs(type(own) == "table" and own or {}) do
      if entry.eye then
        eyePlaced = true
        entries[#entries + 1] = eyeEntry
      else
        entries[#entries + 1] = entry
      end
    end
    if not eyePlaced then entries[#entries + 1] = eyeEntry end
    if opts.tsmEntry ~= false then
      entries[#entries + 1] = { label = "Open in TSM Groups", onPick = function() UI.OpenTSMGroups() end }
    end
    OpenMenuOn(row, entries, "using a group's menu")
  end

  -- A right-click on a file's row: opts.fileMenu's entries
  local function OpenFileMenu(row)
    local entries = opts.fileMenu and Core.SafeCall(module, "building an item's menu", opts.fileMenu, row.node)
    OpenMenuOn(row, type(entries) == "table" and entries or {}, "using an item's menu")
  end

  -- A right-click on the list's empty room: opts.emptyMenu's entries (New group at the top level, ...)
  local function OpenEmptyMenu(anchor)
    if not opts.emptyMenu then return end
    local entries = Core.SafeCall(module, "building the group list's menu", opts.emptyMenu)
    if type(entries) == "table" and #entries > 0 then
      UI.OpenMenu(anchor, entries, module, "using the group list's menu")
    end
  end
  tree.OpenEmptyMenu = OpenEmptyMenu -- (the list's own right-click, made above, reaches it here)

  -- The row's dev tooltip lines
  local function RowFields(row)
    local node = row.node
    if not node then return {} end
    if node.isView then return UI.ViewRowFields(node) end
    if node.isFile then
      return { { "Item", node.itemString }, { "In group", node.path }, { "Synced", tostring(node.synced) } }
    end
    local groups, files = 0, 0
    for _, child in ipairs(node.children) do
      if child.isFile then files = files + 1 else groups = groups + 1 end
    end
    local fields = {
      { "Group path", node.path ~= "" and node.path or "(top level)" },
      { "Subgroups", tostring(groups) },
      { "Items shown", tostring(files) },
      { "Open", tostring(not tree.collapsed[node.path]) },
      { "Marked as current", tostring(row.check:IsShown() and true or false) },
    }
    local own = opts.rowFields and not node.isTopLevel and opts.rowFields(node.path)
    if type(own) == "table" then
      for _, field in ipairs(own) do fields[#fields + 1] = field end
    end
    return fields
  end

  -- The eye: lit (accent) while the group is shown, dim while it isn't; a click flips it
  local function AddEye(row)
    row.toggle = CreateFrame("Button", nil, row)
    row.toggle:SetSize(TREE_TOGGLE_SIZE, TREE_TOGGLE_SIZE)
    row.toggle:SetPoint("LEFT", row, "LEFT", TREE_EDGE, 0) -- (one column on the far left, at every depth)
    row.toggle.row = row
    UI.AddDevInfo(row.toggle, "group eye", module, function(self)
      local node = self.row.node
      local toggle = UI.groupToggle
      local owner = toggle and type(toggle.module) == "table" and toggle.module.title or "none offers one"
      return {
        { "Group path", node and node.path or "none" },
        { "Eye on", node and tostring(GroupEyeOn(node.path)) or "unknown" },
        { "Eye offered by", owner },
      }
    end, "Group eye")
    row.toggle.icon = row.toggle:CreateTexture(nil, "ARTWORK")
    row.toggle.icon:SetPoint("CENTER")
    row.toggle:SetScript("OnClick", function(self)
      local node = self.row.node
      if node.isView then UI.FlipViewRow(node) tree:Refresh() else FlipGroupEye(node.path) end
    end)
    row.toggle:SetScript("OnEnter", function(self)
      local toggle = UI.groupToggle
      if self.row.node.isView then return UI.ShowViewTip(self, self.row.node) end
      if not toggle then return end
      Tooltip.Show(self, function(tooltip)
        tooltip:AddLine(toggle.title or "", Theme.Color("accent"))
        if toggle.tip then Tooltip.AddWrapped(tooltip, toggle.tip) end
      end, { module = toggle.module })
    end)
    row.toggle:SetScript("OnLeave", function() Tooltip.Hide() end)
  end

  -- The index-th row button, made the first time it's needed and reused after
  local function RowButton(index)
    local row = tree.rowPool[index]
    if row then return row end
    row = CreateFrame("Button", nil, tree.child)
    row:SetSize(listWidth, rowHeight)
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    UI.HoverFill(row)
    row.expander = CreateFrame("Button", nil, row) -- the caret that opens / closes its subgroups
    row.expander:SetSize(TREE_EXPANDER_WIDTH, rowHeight)
    row.expander.row = row
    UI.AddDevInfo(row, "group row", module, RowFields, function(self) return self.node and self.node.name end)
    UI.AddDevInfo(row.expander, "group caret", module, function(self)
      local node = self.row.node
      return node and { { "Group path", node.path }, { "Open", tostring(not tree.collapsed[node.path]) } } or {}
    end, "Open or close the subgroups")
    row.expander.texture = row.expander:CreateTexture(nil, "ARTWORK")
    row.expander.texture:SetPoint("CENTER")
    row.icon = row:CreateTexture(nil, "ARTWORK") -- (a file's row: the item's icon where a group's caret is)
    row.icon:SetSize(TREE_FILE_ICON, TREE_FILE_ICON)
    row.check = row:CreateTexture(nil, "ARTWORK")
    row.check:SetPoint("RIGHT", row, "RIGHT", opts.columns and -(COLUMNS_WIDTH + 2) or -6, 0)
    UI.SetIcon(row.check, "check", "accent")
    if opts.columns then
      row.dns = Theme.Text(row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
      row.count = Theme.Text(row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "number")
      row.sync = row:CreateTexture(nil, "ARTWORK")
      row.kind = row:CreateTexture(nil, "ARTWORK")
      PlaceColumns(row, row.dns, row.count, row.sync, row.kind)
    end
    -- (a dim "TSM" on a TSM group's row, when other folders are shown too)
    row.tag = Theme.Text(row:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
    row.tag:SetPoint("RIGHT", row.check, "LEFT", -2, 0)
    row.tag:SetText(TREE_TSM_TAG)
    row.text = Theme.Text(row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
    row.text:SetJustifyH("LEFT")
    row.text:SetWordWrap(false)
    row:SetScript("OnEnter", function(self) UI.SetHover(self, true) end)
    row:SetScript("OnLeave", function(self) UI.SetHover(self, self.menuOpen or false) end)
    -- (a click with an item in hand drops it here; any other left click picks the group or the file; a
    -- right-click opens its menu)
    row:SetScript("OnClick", Core.Guard(module, "clicking a group", function(self, mouseButton)
      local node = self.node
      if node.isTopLevel or node.isView then return end -- (the drag's "Top level" row and a view aren't groups)
      if mouseButton == "RightButton" then
        if node.isFile then OpenFileMenu(self) else OpenRowMenu(self) end
      elseif not Drop(node.path) then
        if not node.isFile then
          Pick(node.path)
        elseif opts.onPickFile then
          Core.SafeCall(module, "picking an item in a group", opts.onPickFile, node)
        end
      end
    end))
    row:SetScript("OnReceiveDrag", function(self)
      if not (self.node.isTopLevel or self.node.isView) then Drop(self.node.path) end
    end)
    if tree.StartRowDrag then -- (a drag from the row itself moves the group or the file)
      row:RegisterForDrag("LeftButton")
      row:SetScript("OnDragStart", Core.Guard(module, "dragging a row", function(self) tree.StartRowDrag(self) end))
      row:SetScript("OnDragStop", Core.Guard(module, "dropping a row", function() tree.FinishRowDrag() end))
    end
    row.expander:SetScript("OnClick", Core.Guard(module, "opening a group in the list", function(self)
      local path = self.row.node.path
      tree.collapsed[path] = not tree.collapsed[path] or nil
      tree:Refresh()
    end))
    if opts.groupToggle then AddEye(row) end
    tree.rowPool[index] = row
    return row
  end

  -- A row's columns (opts.columns): DNS, Items (a group's own) and the sync mark; none on the "Top level" row. A
  -- view row (a box whose group TSM hasn't got) shows only its sync mark, gray: out of sync until a resync makes it
  local function PaintColumns(row, node)
    local shown = not (node.isTopLevel or node.isView)
    row.dns:SetShown(shown)
    row.count:SetShown(shown and not node.isFile)
    row.sync:SetShown(shown or node.isView == true)
    if node.isView then UI.SetIcon(row.sync, "sync", "textDim") end
    local kindIcon = shown and node.kind and Core.Config.KIND_ICONS[node.kind]
    row.kind:SetShown(kindIcon ~= nil)
    if kindIcon then row.kind:SetTexture(kindIcon) end
    if not shown then return end
    row.dns:SetText(node.isDNS and "Yes" or "No")
    Theme.Text(row.dns, node.isDNS and "header" or "dim")
    row.count:SetText(tostring(node.itemCount or 0))
    UI.SetIcon(row.sync, "sync", node.synced == false and "textDim" or "positive")
  end

  -- Draws one row: a group's (caret, eye, name, check) or a file's (icon, name)
  local function PaintRow(row, shown, searching)
    local node = shown.node
    local isTopLevelRow, isFile = node.isTopLevel, node.isFile
    -- (with the eye column on the left, the tree itself starts right of it)
    local eyeRoom = (row.toggle and UI.groupToggle) and (TREE_TOGGLE_SIZE + TREE_TOGGLE_GAP) or 0
    local indent = TREE_EDGE + eyeRoom + shown.depth * TREE_INDENT
    local hasSubgroups = #node.children > 0 and not searching
    row.expander:ClearAllPoints()
    row.expander:SetPoint("LEFT", row, "LEFT", indent, 0)
    row.expander:SetShown(hasSubgroups)
    if hasSubgroups then
      UI.SetIcon(row.expander.texture, tree.collapsed[node.path] and "caretRight" or "caretDown", "textDim")
    end
    row.icon:SetShown(isFile and true or false)
    if isFile then
      row.icon:ClearAllPoints()
      row.icon:SetPoint("LEFT", row, "LEFT", indent, 0)
      row.icon:SetTexture(Core.Item.Icon(node.itemString))
    end
    local toggle = row.toggle and UI.groupToggle
    if row.toggle then
      local hasEye = toggle ~= nil and not isTopLevelRow and not isFile
      -- (no eye on a box that's always shown: Full Inventory, as a view or as its group)
      if hasEye and node.isView then hasEye = not node.fixed end
      if hasEye and not node.isView and toggle.hasEye then
        hasEye = Core.SafeCall(toggle.module, "checking a group's switch", toggle.hasEye, node.path) ~= false
      end
      row.toggle:SetShown(hasEye)
      if hasEye and node.isView then
        UI.PaintEye(row.toggle.icon, UI.ViewRowOn(node))
      elseif hasEye then
        local isOn = Core.SafeCall(toggle.module, "checking a group's switch", toggle.isOn, node.path)
        UI.PaintEye(row.toggle.icon, isOn and true or false)
      end
    end
    if row.dns then PaintColumns(row, node) end
    -- (with other folders shown too, a TSM group: tagged "TSM". A view row has no tag since UAT 1zb r7: it's a normal
    -- row, gray, its sync mark gray until TSM has its group)
    local tagged = tree.mixed and node.isTSM and not isTopLevelRow and not node.isView
    row.tag:SetShown(tagged and true or false)
    row.tag:SetText(TREE_TSM_TAG)
    row.text:ClearAllPoints()
    row.text:SetPoint("LEFT", row, "LEFT", indent + TREE_EXPANDER_WIDTH + 2, 0)
    row.text:SetPoint("RIGHT", tagged and row.tag or row.check, "LEFT", -4, 0)
    row.text:SetText(shown.label)
    -- The current group and the groups above it in gold (TSM's accent), the rest in its text color; a file in
    -- gold while it's the one picked
    local role = "text"
    if isTopLevelRow or node.isView then
      role = "dim"
    elseif isFile then
      role = opts.isPickedFile and opts.isPickedFile(node) and "header" or "text"
    elseif TSM.GroupContains(node, tree.current) then
      role = "header"
    end
    Theme.Text(row.text, role)
    local checked = not isFile and not node.isView and node.path == tree.current
    if opts.isChecked and not isFile then checked = opts.isChecked(node.path) and true or false end
    row.check:SetShown(checked and not isTopLevelRow)
  end

  -- (an eye changed somewhere else, like a checkbox on the RT Bags page: this tree shows it too)
  if opts.groupToggle then
    UI.OnGroupToggleChanged(function()
      if tree:IsShown() and tree.nodes then tree:Refresh() end
    end)
  end

  -- Redraws the tree for the current search and open / closed groups
  function tree:Refresh()
    local rows = TSM.GroupRows(self.nodes, self.collapsed, self.filter)
    local searching = strtrim(self.filter or "") ~= ""
    if opts.viewRows and not searching then UI.AddViewRows(rows) end -- (while searching: groups only)
    -- (while a row is dragged, "Top level" tops the list: the place to drop it to take it out)
    if self.showTopLevelRow then
      table.insert(rows, 1, { node = TREE_TOP_LEVEL_ROW, depth = 0, label = TREE_TOP_LEVEL_ROW.name })
    end
    self.rows = rows
    if self.header then
      local eyeRoom = (opts.groupToggle and UI.groupToggle) and (TREE_TOGGLE_SIZE + TREE_TOGGLE_GAP) or 0
      self.header.name:ClearAllPoints()
      self.header.name:SetPoint("LEFT", self.header, "LEFT", TREE_EDGE + eyeRoom + TREE_EXPANDER_WIDTH + 2, 0)
    end
    for index, shown in ipairs(rows) do -- shown = { node, depth, label }
      local row = RowButton(index)
      row.node = shown.node
      PaintRow(row, shown, searching)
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
    -- (the search box, its note, the gap, the heading line, the list)
    local height = rowHeight + noteRoom + TREE_GAP + headerRoom + listHeight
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
    self.filter = ""
    search:SetSearch("")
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
    listWidth = width - TREE_SCROLLBAR_ROOM
    maxListHeight = math.max(maxHeight - rowHeight - noteRoom - headerRoom - TREE_GAP, TREE_MIN_ROWS * rowHeight)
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
