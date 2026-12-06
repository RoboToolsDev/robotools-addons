-- RoboToolsCore, front end: the TSM group tree (UI widget, part of UI.lua). The popup that holds one is
-- UI/GroupPopup.lua.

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
--     row can sit right under a title strip and still line up with a toolbar row beside it,
--   onDrop = fn(path, link): an item held on the cursor (picked up from a bag) was dropped on a group's row, by
--     letting go of the drag over it or by clicking it. The item goes back to its bag slot first. Without it,
--     rows take no drops.
--   onMoveGroup = fn(from, toParent): a group's row was dragged onto another group's row (toParent = that group)
--     or onto the "Top level" row that tops the list while it's dragged (toParent = "", the top level). Without
--     it, rows can't be dragged.
--   canMoveGroup = fn(from, toParent) -> whether the group can go there (a place that can't isn't lit),
--   rowFields = fn(path) -> { { name, value }, ... }: the module's own lines for a group's row in the dev tooltip,
--   nodes = fn() -> the tree to show, in TSM.GroupTree's shape (the Suite's folders: Core.FileSystem.Tree); left out,
--     TSM's groups. A node with isTSM is a TSM group (it gets a small TSM tag when some nodes aren't),
--   rowMenu = fn(path) -> { { label, onPick }, ... }: the module's own entries on a row's right-click menu, on top of
--     the eye's Hide / Show and Open in TSM Groups,
--   emptyMenu = fn() -> entries: a right-click on the list's empty room opens these (New folder, ...). }
-- tree:Open(current) reads TSM's groups again and shows them with current's branch open, in gold (and the top
-- openLevels levels open);
-- tree:SetCurrent(path) moves the current group (gold + checkmark) and leaves the search and open groups as they
-- are; tree:Refresh() redraws; tree:Resize(width, maxHeight) gives it a new width and the most it grows to
-- (search box included; a resize grip's drag).
-- Its parts: tree.search, tree.scroll, tree.child, tree.empty. tree.rows = what's
-- shown ({ node, depth, label }), tree.rowPool = the row buttons (row.node, row.check, row.expander),
-- tree.collapsed = { [path] = true }, tree.filter = the search text.
-- UI.GroupPopup(name, opts) is a popup that asks for a group: a title, the close X and the tree.
-- ============================================================================

-- A switch for each group that one module offers every group tree that asks for it (RT Bags: show the
-- group as a section in your bags), so another module's tree can show it without the two calling each other.
-- UI.SetGroupToggle({ isOn = fn(path) -> bool, set = fn(path, on), title = its tooltip's title, tip = what it
-- does, module = M }). One at a time; nil = none.
UI.groupToggle = nil
---@param toggle table|nil
function UI.SetGroupToggle(toggle)
  UI.groupToggle = toggle
end
-- A sidebar for your TSM groups that one module offers (RT Group Picker's, beside the bags), so another module's
-- window can have a button for it without the two calling each other.
-- UI.SetGroupPanel({ toggle = fn() opens or folds it, isOpen = fn() -> whether it's open now,
-- isOnLeft = fn() -> whether it opens on the window's left, minHeight = the least height it needs (the window
-- is at least that tall while it's open, so the two bottom edges line up), module = M }). One at a time; nil = none.
UI.groupPanel = nil
---@param groupPanel table|nil
function UI.SetGroupPanel(groupPanel)
  UI.groupPanel = groupPanel
end
-- The parts of a window that aren't TSM groups, as rows one module offers for that sidebar (RT Bags: the
-- RoboTools flags, then Equipment sets, Quest, Keys), each with the same eye as a group and a name the player can
-- change.
-- UI.SetSectionList({ rows = fn() -> { { key, label, isOn, flagKey (a row that is one of the RoboTools flags:
--   its key in Config.SOURCES) } or { heading = text } (a label that starts the next list), ... },
--   set = fn(key, on), rename = fn(key, label) ("" = its own name back), title = the list's heading,
--   module = M }).
-- One at a time; nil = none.
UI.sectionList = nil
---@param sectionList table|nil
function UI.SetSectionList(sectionList)
  UI.sectionList = sectionList
end

-- A window that shows the logic behind a RoboTools flag, as one module offers it (the Flag Editor), so
-- another module can have a button for it without the two calling each other.
-- UI.SetLogicEditor({ open = fn(flagKey) opens it on that flag, module = M }). One at a time; nil = none.
UI.logicEditor = nil
---@param logicEditor table|nil
function UI.SetLogicEditor(logicEditor)
  UI.logicEditor = logicEditor
end

-- The item a module is working on right now (RT Group Picker's sidebar: the item it's showing), for any other module
-- that wants to follow along (the Flag Editor's test item). UI.SetPickedItem(link) says it; UI.OnPickedItem(fn)
-- hears it: fn(link) each time a new item is picked.
local pickedItemListeners = {}
---@param link string an item link
function UI.SetPickedItem(link)
  if type(link) ~= "string" then return end
  for _, listener in ipairs(pickedItemListeners) do listener(link) end
end
---@param fn fun(link: string)
function UI.OnPickedItem(fn)
  pickedItemListeners[#pickedItemListeners + 1] = fn
end

local TREE_TOGGLE_OFF_ALPHA = 0.45 -- the eye of something that isn't shown: there, but quiet

-- Paints an eye switch's icon: lit (the accent color) while what it stands for is shown, dim while it isn't
---@param icon Texture
---@param isOn boolean
function UI.PaintEye(icon, isOn)
  UI.SetIcon(icon, "visible", isOn and "accent" or "textDim")
  icon:SetAlpha(isOn and 1 or TREE_TOGGLE_OFF_ALPHA)
end
local TREE_TOGGLE_SIZE = 16 -- the eye switch's click area (the icon itself is TSM's 14px one)
UI.EYE_SIZE = TREE_TOGGLE_SIZE
local TREE_BUTTON_GAP = 4 -- the search box to the TSM settings button on its right
local TREE_TOGGLE_GAP = 4 -- the eye column to the tree right of it

local TREE_INDENT, TREE_EXPANDER_WIDTH, TREE_MAX_ROWS = 13, 16, 14 -- TSM's GroupTree
local TREE_EDGE = 4 -- a top-level row's caret to the tree's left edge
local TREE_GAP = 6 -- between the search box and the tree
local TREE_NOTE_ROOM, TREE_NOTE_GAP = 16, 4 -- opts.note's line under the search box (its room, its gap above)
local TREE_SCROLLBAR_ROOM = 10 -- room on the tree's right for the thin scrollbar
local TREE_MIN_ROWS = 3 -- however small a drag makes it, the list shows this many rows

-- What follows the cursor while something is dragged in one of our own windows: a small box with a name in it
-- (ghost.text), over everything. Hidden until the drag starts; the caller moves it. (The settings pages keep their
-- own, Options.DragGhost, in their own look.)
---@param width number
---@param height number|nil
---@return Frame ghost
function UI.DragGhost(width, height)
  local ghost = CreateFrame("Frame", nil, UIParent, UI.BACKDROP_TEMPLATE)
  ghost:SetSize(width, height or SIZE.button)
  ghost:SetFrameStrata("TOOLTIP")
  UI.PopupBox(ghost)
  ghost.text = Theme.Text(ghost:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "text")
  ghost.text:SetPoint("LEFT", ghost, "LEFT", 8, 0)
  ghost.text:SetPoint("RIGHT", ghost, "RIGHT", -8, 0)
  ghost.text:SetJustifyH("LEFT")
  ghost.text:SetWordWrap(false)
  ghost:Hide()
  return ghost
end

local TREE_GHOST_MARGIN = 40 -- how much narrower the dragged group's ghost is than the tree
local TREE_GHOST_CURSOR_GAP = 16 -- the ghost, right of the cursor
local TREE_DROP_ALPHA = 0.3 -- the group a dragged group would land in, lit
local TREE_DROP_LEVELS_ABOVE = 5 -- frame levels above the tree's list, so the lit target is over the rows
local TREE_TSM_TAG = "TSM" -- the tag on a TSM group's row in a tree that also shows RT folders
local TREE_TOP_LEVEL_ROW = { path = "", name = "Top level", children = {}, isTopLevel = true } -- (see StartGroupDrag)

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
    local firstMatch = tree.rows[1]
    if firstMatch then Pick(firstMatch.node.path) end
  end)

  local noteRoom = opts.note and TREE_NOTE_ROOM or 0
  if opts.note then
    tree.note = Theme.Text(tree:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
    tree.note:SetPoint("TOPLEFT", search, "BOTTOMLEFT", TREE_EDGE, -TREE_NOTE_GAP)
    tree.note:SetPoint("RIGHT", tree, "RIGHT", 0, 0)
    tree.note:SetJustifyH("LEFT")
    tree.note:SetWordWrap(false)
  end
  tree.scroll, tree.child = UI.ScrollList(tree, listWidth)
  tree.scroll:SetPoint("TOPLEFT", search, "BOTTOMLEFT", 0, -(TREE_GAP + noteRoom))
  tree.scroll:SetWidth(listWidth)
  -- (a right-click below the rows: the list's own menu, opts.emptyMenu)
  if opts.emptyMenu then
    tree.child:EnableMouse(true)
    tree.child:SetScript("OnMouseUp", Core.Guard(module, "opening the folder list's menu", function(self, mouseButton)
      if mouseButton == "RightButton" and tree.OpenEmptyMenu then tree.OpenEmptyMenu(self) end
    end))
  end
  tree.empty = Theme.Text(tree.child:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  tree.empty:SetPoint("TOPLEFT", tree.child, "TOPLEFT", 4, -6)
  tree.empty:SetWidth(listWidth - 10)
  tree.empty:SetJustifyH("LEFT")

  -- Dragging a group onto another, when opts.onMoveGroup(from, toParent) is given ("" = the top level):
  -- a ghost with the group's name follows the cursor, the group it would go inside is lit, and the "Top level"
  -- row that tops the tree for as long as the drag lasts (not for a group that's top level already) sends it to
  -- the top level. opts.canMoveGroup(from, toParent) says whether a place will do; a group never goes inside
  -- itself or where it already is.
  local dragFrom -- the path of the group being dragged, nil when none is
  if opts.onMoveGroup then
    local ghost = UI.DragGhost(opts.width - TREE_GHOST_MARGIN)
    -- The lit target is its own frame, above the rows: the rows are frames of their own (their hover fill
    -- included) and always draw over anything on tree.child itself (bundle 1 step 35)
    local highlightFrame = CreateFrame("Frame", nil, tree.child)
    highlightFrame:SetAllPoints(tree.child)
    highlightFrame:SetFrameLevel(tree.child:GetFrameLevel() + TREE_DROP_LEVELS_ABOVE)
    highlightFrame:EnableMouse(false)
    local highlight = highlightFrame:CreateTexture(nil, "OVERLAY")
    local function PaintHighlight()
      local r, g, b = Theme.Color("accent")
      highlight:SetColorTexture(r, g, b, TREE_DROP_ALPHA)
    end
    PaintHighlight()
    Theme.OnRefresh(PaintHighlight)
    highlight:Hide()
    tree.ghost, tree.dropHighlight, tree.dropHighlightFrame = ghost, highlight, highlightFrame

    local function CanMove(from, toParent)
      if toParent == from or toParent:sub(1, #from + 1) == from .. TSM.GROUP_SEPARATOR then return false end
      if toParent == TSM.ParentGroup(from) then return false end
      if not opts.canMoveGroup then return true end
      return Core.SafeCall(module, "checking where a group can go", opts.canMoveGroup, from, toParent) and true or false
    end

    -- The place under the cursor a group can be dropped: a group's path over its row (and which row), "" over
    -- the "Top level" row, nil anywhere else
    local function DropTargetAtCursor()
      local top, scale = tree.child:GetTop(), tree.child:GetEffectiveScale()
      if not (GetCursorPosition and type(top) == "number" and type(scale) == "number" and scale > 0) then
        return nil
      end
      local _, cursorY = GetCursorPosition()
      if type(cursorY) ~= "number" or not tree.scroll:IsMouseOver() then return nil end
      local index = math.floor((top - cursorY / scale) / rowHeight) + 1
      local shown = tree.rows[index]
      return shown and shown.node.path or nil, index
    end

    local updater = CreateFrame("Frame", nil, tree)
    tree.dragUpdater = updater
    updater:Hide()
    updater:SetScript("OnUpdate", Core.Guard(module, "dragging a group", function()
      if not (dragFrom and GetCursorPosition) then return end
      local cursorX, cursorY = GetCursorPosition()
      local scale = UIParent:GetEffectiveScale()
      ghost:ClearAllPoints()
      ghost:SetPoint("LEFT", UIParent, "BOTTOMLEFT", cursorX / scale + TREE_GHOST_CURSOR_GAP, cursorY / scale)
      local target, index = DropTargetAtCursor()
      if target and index and CanMove(dragFrom, target) and tree.rowPool[index] then
        highlight:ClearAllPoints()
        highlight:SetAllPoints(tree.rowPool[index])
        highlight:Show()
      else
        highlight:Hide()
      end
    end))

    local function EndGroupDrag()
      local hadTopLevelRow = tree.showTopLevelRow
      dragFrom, tree.showTopLevelRow = nil, nil
      ghost:Hide()
      highlight:Hide()
      updater:Hide()
      if hadTopLevelRow then tree:Refresh() end -- (the "Top level" row goes)
    end
    tree:HookScript("OnHide", EndGroupDrag)

    ---@param row Button the group's row
    function tree.StartGroupDrag(row)
      -- (the "Top level" row isn't a group, and an item in hand isn't one either)
      if dragFrom or not row.node or row.node.isTopLevel or Core.Item.CursorLink() then return end
      dragFrom = row.node.path
      ghost.text:SetText(TSM.FormatGroup(dragFrom))
      ghost:Show()
      updater:Show()
      -- (a top-level group has nowhere higher to go)
      if TSM.ParentGroup(dragFrom) ~= "" then
        tree.showTopLevelRow = true
        tree:Refresh()
      end
    end

    function tree.FinishGroupDrag()
      local from = dragFrom
      local target = from and DropTargetAtCursor()
      EndGroupDrag()
      if from and target and CanMove(from, target) then
        Core.SafeCall(module, opts.context or "moving a TSM group", opts.onMoveGroup, from, target)
      end
    end
  end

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

  -- A right-click on a group's row: the module's own entries (opts.rowMenu), its eye in words (Hide / Show), and
  -- TSM's Groups page (for a TSM group)
  local function OpenRowMenu(row)
    local path = row.node.path
    local entries = {}
    if opts.rowMenu then
      local own = Core.SafeCall(module, "building a folder's menu", opts.rowMenu, path)
      for _, entry in ipairs(type(own) == "table" and own or {}) do entries[#entries + 1] = entry end
    end
    local isOn = GroupEyeOn(path)
    if isOn ~= nil then
      entries[#entries + 1] = { label = isOn and "Hide in bags" or "Show in bags",
        onPick = function() FlipGroupEye(path) end }
    end
    if row.node.isTSM ~= false then
      entries[#entries + 1] = { label = "Open in TSM Groups", onPick = function() UI.OpenTSMGroups() end }
    end
    UI.OpenMenu(row, entries, module, "using a group's menu")
  end

  -- A right-click on the list's empty room: opts.emptyMenu's entries (New folder at the top level, ...)
  local function OpenEmptyMenu(anchor)
    if not opts.emptyMenu then return end
    local entries = Core.SafeCall(module, "building the folder list's menu", opts.emptyMenu)
    if type(entries) == "table" and #entries > 0 then
      UI.OpenMenu(anchor, entries, module, "using the folder list's menu")
    end
  end
  tree.OpenEmptyMenu = OpenEmptyMenu -- (the list's own right-click, made above, reaches it here)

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
    UI.AddDevInfo(row, "group row", module, function(self)
      local node = self.node
      if not node then return {} end
      local fields = {
        { "Group path", node.path ~= "" and node.path or "(top level)" },
        { "Subgroups", tostring(#node.children) },
        { "Open", tostring(not tree.collapsed[node.path]) },
        { "Marked as current", tostring(self.check:IsShown() and true or false) },
      }
      local own = opts.rowFields and not node.isTopLevel and opts.rowFields(node.path)
      if type(own) == "table" then
        for _, field in ipairs(own) do fields[#fields + 1] = field end
      end
      return fields
    end, function(self) return self.node and self.node.name end)
    UI.AddDevInfo(row.expander, "group caret", module, function(self)
      local node = self.row.node
      return node and { { "Group path", node.path }, { "Open", tostring(not tree.collapsed[node.path]) } } or {}
    end, "Open or close the subgroups")
    row.expander.texture = row.expander:CreateTexture(nil, "ARTWORK")
    row.expander.texture:SetPoint("CENTER")
    row.check = row:CreateTexture(nil, "ARTWORK")
    row.check:SetPoint("RIGHT", row, "RIGHT", -6, 0)
    UI.SetIcon(row.check, "check", "accent")
    -- (a dim "TSM" on a TSM group's row, when RT folders are shown too)
    row.tag = Theme.Text(row:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
    row.tag:SetPoint("RIGHT", row.check, "LEFT", -2, 0)
    row.tag:SetText(TREE_TSM_TAG)
    row.text = Theme.Text(row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
    row.text:SetJustifyH("LEFT")
    row.text:SetWordWrap(false)
    row:SetScript("OnEnter", function(self) UI.SetHover(self, true) end)
    row:SetScript("OnLeave", function(self) UI.SetHover(self, false) end)
    -- (a click with an item in hand drops it here; any other left click picks the group; a right-click opens
    -- its menu)
    row:SetScript("OnClick", Core.Guard(module, "clicking a group", function(self, mouseButton)
      if self.node.isTopLevel then return end -- (the drag's "Top level" row isn't a group)
      if mouseButton == "RightButton" then
        OpenRowMenu(self)
      elseif not Drop(self.node.path) then
        Pick(self.node.path)
      end
    end))
    row:SetScript("OnReceiveDrag", function(self)
      if not self.node.isTopLevel then Drop(self.node.path) end
    end)
    if opts.onMoveGroup then -- (a drag from the row itself moves the group)
      row:RegisterForDrag("LeftButton")
      row:SetScript("OnDragStart", Core.Guard(module, "dragging a group", function(self) tree.StartGroupDrag(self) end))
      row:SetScript("OnDragStop", Core.Guard(module, "dropping a group", function() tree.FinishGroupDrag() end))
    end
    row.expander:SetScript("OnClick", Core.Guard(module, "opening a group in the list", function(self)
      local path = self.row.node.path
      tree.collapsed[path] = not tree.collapsed[path] or nil
      tree:Refresh()
    end))
    if opts.groupToggle then
      -- The eye: lit (accent) while the group is shown, dim while it isn't; a click flips it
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
        FlipGroupEye(self.row.node.path)
      end)
      row.toggle:SetScript("OnEnter", function(self)
        local toggle = UI.groupToggle
        if not toggle then return end
        Tooltip.Show(self, function(tooltip)
          tooltip:AddLine(toggle.title or "", Theme.Color("accent"))
          if toggle.tip then Tooltip.AddWrapped(tooltip, toggle.tip) end
        end, { module = toggle.module })
      end)
      row.toggle:SetScript("OnLeave", function() Tooltip.Hide() end)
    end
    tree.rowPool[index] = row
    return row
  end

  -- Redraws the tree for the current search and open / closed groups
  function tree:Refresh()
    local rows = TSM.GroupRows(self.nodes, self.collapsed, self.filter)
    -- (while a nested group is dragged, "Top level" tops the list: the place to drop it to take it out)
    if self.showTopLevelRow then
      table.insert(rows, 1, { node = TREE_TOP_LEVEL_ROW, depth = 0, label = TREE_TOP_LEVEL_ROW.name })
    end
    self.rows = rows
    local searching = strtrim(self.filter or "") ~= ""
    for index, shown in ipairs(rows) do -- shown = { node, depth, label }
      local node = shown.node
      local row = RowButton(index)
      row.node = node
      -- (with the eye column on the left, the tree itself starts right of it)
      local eyeRoom = (row.toggle and UI.groupToggle) and (TREE_TOGGLE_SIZE + TREE_TOGGLE_GAP) or 0
      local indent = TREE_EDGE + eyeRoom + shown.depth * TREE_INDENT
      local isTopLevelRow = node.isTopLevel
      local hasSubgroups = #node.children > 0 and not searching
      row.expander:ClearAllPoints()
      row.expander:SetPoint("LEFT", row, "LEFT", indent, 0)
      row.expander:SetShown(hasSubgroups)
      if hasSubgroups then
        UI.SetIcon(row.expander.texture, self.collapsed[node.path] and "caretRight" or "caretDown", "textDim")
      end
      local toggle = row.toggle and UI.groupToggle
      if row.toggle then
        row.toggle:SetShown(toggle ~= nil and not isTopLevelRow)
        if toggle and not isTopLevelRow then
          local isOn = Core.SafeCall(toggle.module, "checking a group's switch", toggle.isOn, node.path)
          UI.PaintEye(row.toggle.icon, isOn and true or false)
        end
      end
      local tagged = self.mixed and node.isTSM and not isTopLevelRow -- (RT folders shown too: TSM ones tagged)
      row.tag:SetShown(tagged and true or false)
      row.text:ClearAllPoints()
      row.text:SetPoint("LEFT", row, "LEFT", indent + TREE_EXPANDER_WIDTH + 2, 0)
      row.text:SetPoint("RIGHT", tagged and row.tag or row.check, "LEFT", -4, 0)
      row.text:SetText(shown.label)
      -- The current group and the groups above it in gold (TSM's accent), the rest in its text color
      Theme.Text(row.text, isTopLevelRow and "dim"
        or TSM.GroupContains(node, self.current) and "header" or "text")
      local checked = node.path == self.current
      if opts.isChecked then checked = opts.isChecked(node.path) and true or false end
      row.check:SetShown(checked and not isTopLevelRow)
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
    local listHeight = math.min(math.max(#rows, 1) * rowHeight, maxListHeight)
    self.scroll:SetHeight(listHeight)
    UI.SetListHeight(self.scroll, self.child, #rows * rowHeight)
    local height = rowHeight + noteRoom + TREE_GAP + listHeight -- the search box, its note, the gap, the list
    self:SetHeight(height)
    if opts.onLayout then opts.onLayout(height) end
  end

  function tree:Open(current)
    self.current = current
    self.nodes = opts.nodes and Core.SafeCall(module, "reading your folders", opts.nodes) or TSM.GroupTree()
    local function AnyRT(list) -- (whether any shown node isn't a TSM group: then the TSM ones get their tag)
      for _, node in ipairs(list) do
        if node.isTSM == false or AnyRT(node.children) then return true end
      end
      return false
    end
    self.mixed = AnyRT(self.nodes)
    self.collapsed = TSM.CollapsedGroups(self.nodes, current, opts.openLevels)
    self.filter = ""
    search:SetSearch("")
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
    maxListHeight = math.max(maxHeight - rowHeight - noteRoom - TREE_GAP, TREE_MIN_ROWS * rowHeight)
    self:SetWidth(width)
    self.scroll:SetWidth(listWidth)
    self.child:SetWidth(listWidth)
    self.empty:SetWidth(listWidth - 10)
    for _, row in ipairs(self.rowPool) do row:SetWidth(listWidth) end
    self:Refresh()
  end
  return tree
end

-- The tallest a group tree gets by default (its search box and TREE_MAX_ROWS rows)
UI.GROUP_TREE_HEIGHT = SIZE.tsmRow + TREE_GAP + TREE_MAX_ROWS * SIZE.tsmRow
UI.GROUP_TREE_MIN_HEIGHT = SIZE.tsmRow + TREE_GAP + TREE_MIN_ROWS * SIZE.tsmRow
UI.GROUP_TREE_NOTE_ROOM = TREE_NOTE_ROOM -- what opts.note adds to those

