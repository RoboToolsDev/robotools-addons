-- The TSM group tree. Its rows, drags, glow and views are in the UI/GroupTree files beside it

local _, ns = ...
local Core = ns.Core
local Theme = Core.Theme
local UI = Core.UI
local SIZE = Theme.SIZE

local ROW_HEIGHT = SIZE.tsmRow
local TREE_BUTTON_GAP = 4 -- from the search box to the TSM settings button
local TREE_MAX_ROWS = 14 -- as TSM's GroupTree
local TREE_GAP = 6 -- under the search box
local TREE_NOTE_ROOM, TREE_NOTE_GAP = 16, 4 -- opts.note's line, and the gap above it
local TREE_SCROLLBAR_ROOM = 10 -- for the thin bar
local TREE_MIN_ROWS = 3 -- however small a drag makes it
local TREE_TOP_LEVEL_ROW = { path = "", name = "Top level", children = {}, isTopLevel = true } -- for a drag
local HEADER_ROOM = 16
local TREE_ROWS_BEYOND = 2 -- past the last one in view, so a scroll never shows a gap

--- Get the tree's own views, else the ones offered through the core
local function ViewOffer(tree)
  local own = tree.opts.viewRows
  if type(own) == "table" then
    return own
  end
  return UI.viewRows
end

--- Get the tree's own folds, else the ones offered through the core
local function FoldOffer(tree)
  local own = tree.opts.folds
  if type(own) == "table" then
    return own
  end
  return own and UI.folds or nil
end

--- Fold or open every group the module has an answer for. The rest stay as they are
local function ApplyFolds(tree)
  local offer = FoldOffer(tree)
  if not (offer and offer.isFolded) then
    return
  end

  local collapsed = tree.collapsed
  local function Take(path)
    local folded = Core.SafeCall(offer.module, "reading a group's fold", offer.isFolded, path)
    if folded ~= nil then
      collapsed[path] = folded and true or nil
    end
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
  local opts = tree.opts
  tree.nodes = opts.nodes and Core.SafeCall(opts.module, "reading your groups", opts.nodes) or tree.model.Nodes()
  tree.mixed = HasNonTSMGroup(tree.nodes)
end

--- What a tree can do

local TreeMethods = {}

--- Redraw the tree for its search and its open groups
function TreeMethods:Refresh()
  local opts = self.opts
  local rows = self.model.Rows(self.nodes, self.collapsed, self.filter)
  local searching = strtrim(self.filter or "") ~= ""
  -- A search leaves the views out
  if opts.viewRows and not searching then
    UI.AddViewRows(rows, ViewOffer(self), self.collapsed)
  end

  -- While a row is dragged, "Top level" tops the list, to drop it out of its group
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
  local listHeight = opts.fill and self.maxListHeight or math.min(math.max(#rows, 1) * ROW_HEIGHT, self.maxListHeight)
  self.listHeight = listHeight
  self.scroll:SetHeight(listHeight)
  UI.SetListHeight(self.scroll, self.child, #rows * ROW_HEIGHT)
  self.firstShown = nil -- paint them all again
  self:PaintShown()
  self:PlaceGlow() -- its row can be at another place now

  local height = self.roomAboveList + listHeight
  self:SetHeight(height)
  if opts.onLayout then
    opts.onLayout(height)
  end
end

--[[
  Paint the rows in view with buttons from the pool, so a list of thousands of items costs a screen of buttons.
  A row keeps its button while it's in view, so a tip or an open menu still belongs to its own row.
]]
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
  if not repaint and first == self.firstShown and count == self.countShown then
    return
  end

  self.firstShown, self.countShown, self.poolSize = first, count, poolSize
  -- Made in order, so the pool has no holes
  for slot = 1, math.min(poolSize, #rows) do self.RowButton(slot) end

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

--- Get the button showing tree.rows[index], or nil when it's out of view
---@param index integer a place in tree.rows
---@return Button|nil row
function TreeMethods:ShownRow(index)
  local first = self.firstShown or 1
  if not self.poolSize or index < first or index >= first + (self.countShown or 0) then
    return nil
  end
  return self.rowPool[(index - 1) % self.poolSize + 1]
end

--- Scroll just enough to bring a row into view
---@param index integer a place in tree.rows
function TreeMethods:ScrollToRow(index)
  if self.opts.fitRows or not self.rows[index] then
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

--- Read the groups again and show them with current's branch open and no search
---@param current string|nil the group to mark as current (nil = none)
function TreeMethods:Open(current)
  local opts = self.opts
  self.current = current
  ReadNodes(self)
  self.collapsed = self.model.Collapsed(self.nodes, current, opts.openLevels)
  -- When every group starts shut, a view with parts does too
  if opts.viewRows and (opts.openLevels or 0) < 1 then
    UI.ShutViewRows(self.collapsed, ViewOffer(self))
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

--- Fold or open a row, and with opts.folds in every other place too. The caller redraws
---@param path string a group's path, or a view row's
---@param folded boolean
function TreeMethods:SetFolded(path, folded)
  self.collapsed[path] = folded and true or nil
  local offer = FoldOffer(self)
  if not (offer and offer.setFolded) then
    return
  end

  self.foldingNow = true -- the change comes back to this tree as news
  Core.SafeCall(offer.module, "folding a group everywhere", offer.setFolded, path, folded and true or false)
  self.foldingNow = nil
end

--- Mark another group as the current one
---@param current string|nil the group to mark as current (nil = none)
function TreeMethods:SetCurrent(current)
  self.current = current
  self:Refresh()
end

--- Set a new width, and the most height it grows to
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

  for _, shown in ipairs(tree.rows) do
    if not shown.node.isFile then
      tree.Pick(shown.node.path)
      return
    end
  end
end

--- Add the search box, and beside it the button to TSM's own Groups page
local function AddSearchRow(tree)
  local opts = tree.opts
  local module = opts.module
  local search = UI.SearchBox(tree, {
    hint = "Search groups",
    module = module,
    context = "searching your groups",
    onChange = function(text)
      tree.filter = text
      tree:Refresh()
    end,
  })
  tree.search = search

  local tsmGroups = UI.SettingsButton(tree, "tsm", {
    height = ROW_HEIGHT,
    module = module,
    context = "opening TSM's Groups page",
    opens = "TSM Groups",
    onClick = function()
      if opts.onOpenTSMGroups then
        opts.onOpenTSMGroups()
      end
      UI.OpenTSMGroups()
    end,
  })

  tsmGroups:SetPoint("TOPRIGHT", tree, "TOPRIGHT", 0, 0)
  tree.tsmGroups = tsmGroups
  search:SetPoint("TOPLEFT", tree, "TOPLEFT", 0, 0)
  search:SetPoint("TOPRIGHT", tsmGroups, "TOPLEFT", -TREE_BUTTON_GAP, 0)

  search:SetScript("OnEscapePressed", function(box)
    OnSearchEscape(tree, box)
  end)

  search:SetScript("OnEnterPressed", function(box) OnSearchEnter(tree, box) end)
  return search
end

--[[
  Make a tree of the player's TSM groups, with a search box. tree:Open(current) fills it
  opts.width, opts.maxRows: its width, and the rows it shows before it scrolls (14 unless given)
  opts.module, opts.context: for error messages. context is what a pick does
  opts.model: where the groups come from, Core.FileSystem.TreeModel() unless given
  opts.nodes(): the groups to show, in Core.FileSystem.Tree's shape, or nil for all of the model's
  opts.openLevels: how many levels start open, 0 unless given
  opts.onPick(path), opts.isChecked(path): a click on a group, and whether it has the check (else the current one)
  opts.onPickFile(node), opts.isPickedFile(node): a click on an item, and whether it's the gold one
  opts.onDrop(path, link): a bag item dropped on a group, or nil to take none
  opts.onMoveGroup, opts.onPlaceGroup, opts.onMoveFile: drag its rows (UI.AddGroupTreeDrag)
  opts.rowMenu(path), opts.fileMenu(node), opts.emptyMenu(): right-click entries for a group, an item and the empty room
    entries as UI.OpenMenu takes them. rowMenu's { eye = true } is where Hide / Show in bags goes, else after them
  opts.tsmEntry: false to leave Open in TSM Groups off a group's menu
  opts.groupToggle, opts.viewRows, opts.folds: true for what a module offers (UI/Offers.lua), or a table of its own
  opts.toggleStyle: "checkbox" for a checkbox in place of the eye
  opts.columns: true for a heading line, and the Type and sync marks on each row
  opts.nameTip(node): a line for the hover on a default RT group's or a view's name
  opts.note: true for a line under the search box, tree.note, which the caller words
  opts.noSearch: true for no search row
  opts.fitRows: true to be as tall as its rows, and leave the wheel to the page it's on
  opts.fill: true to always take all its room, so the empty part is the list's own
  opts.onLayout(height): runs after every redraw
  opts.onOpenTSMGroups(): runs before the TSM settings button opens TSM's page
  opts.listName: the list's name in the dev tooltip
  opts.rowFields(path): a group's own lines there, as { { name, value }, ... }
]]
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
  tree.maxListHeight = maxRows * ROW_HEIGHT -- tree:Resize changes it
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

  UI.AddGroupTreeRows(tree, HEADER_ROOM)
  UI.AddGroupTreeLocate(tree)
  -- A group folded anywhere else folds here too
  if opts.folds then
    UI.OnFoldsChanged(function()
      if tree.foldingNow or not tree.nodes then
        return
      end

      ApplyFolds(tree)
      if tree:IsShown() then
        tree:Refresh()
      end
    end)
  end

  -- What the note, the heading line and the list sit under: the search row, or the tree's top without one
  local top, topPoint, topGap, noteGap, listTop = tree, "TOPLEFT", 0, 0, 0
  if not opts.noSearch then
    top, topPoint, topGap, noteGap = AddSearchRow(tree), "BOTTOMLEFT", TREE_GAP, TREE_NOTE_GAP
    listTop = ROW_HEIGHT + TREE_GAP -- the search row and the gap under it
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

  -- UI.AddGroupTreeRows made the heading line
  local headerRoom = opts.columns and HEADER_ROOM or 0
  if tree.header then
    tree.header:SetPoint("TOPLEFT", top, topPoint, 0, -(topGap + noteRoom))
  end

  tree.roomAboveList = listTop + noteRoom + headerRoom
  tree.scroll, tree.child = UI.ScrollList(tree, tree.listWidth)
  tree.scroll:SetPoint("TOPLEFT", top, topPoint, 0, -(topGap + noteRoom + headerRoom))
  tree.scroll:SetWidth(tree.listWidth)
  UI.SetDevName(tree.scroll, opts.listName or "Groups")
  UI.SetDevOwner(tree.scroll, module)
  -- The wheel then scrolls what the tree sits in, like a settings page
  if opts.fitRows then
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
  -- Not while a spell waits for its target. In combat that click can't go on to the world, and would open the menu
  if opts.emptyMenu then
    tree.scroll:SetScript(
      "OnMouseUp",
      Core.Guard(module, "opening the group list's menu", function(self, mouseButton)
        if mouseButton == "RightButton" and not UI.SpellWaits() then
          tree.OpenEmptyMenu(self)
        end
      end)
    )
    UI.AddWindowMouse(tree.scroll, module) -- after the script above, since it hooks the same one
  end

  tree.empty = Theme.Text(tree.child:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  tree.empty:SetPoint("TOPLEFT", tree.child, "TOPLEFT", 4, -6)
  tree.empty:SetWidth(tree.listWidth - 10)
  tree.empty:SetJustifyH("LEFT")

  if opts.onMoveGroup or opts.onPlaceGroup or opts.onMoveFile then
    UI.AddGroupTreeDrag(tree)
  end

  return tree
end
