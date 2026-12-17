-- RoboToolsCore, front end: dragging rows in a group tree (part of UI/GroupTree.lua, split off for room), and the
-- ghost that follows the cursor while something is dragged in one of our own windows.
-- Every function here takes the tree it works on; the tree keeps the options it was made with in tree.opts.

local _, ns = ...
local Core = ns.Core
local TSM, Theme = Core.TSM, Core.Theme
local UI = Core.UI
local SIZE = Theme.SIZE

-- What follows the cursor while something is dragged in one of our own windows: a small box with a name in it
-- (ghost.text), over everything, a long name cut at its edge. Hidden until the drag starts; the caller moves it. The
-- one ghost: the settings pages' reorder list and RT Tooltip's line editor use it too, a settings button high.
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

local ROW_HEIGHT = SIZE.tsmRow
local GHOST_MARGIN = 40 -- how much narrower the dragged row's ghost is than the tree
local GHOST_CURSOR_GAP = 16 -- the ghost, right of the cursor
local DROP_ALPHA = 0.3 -- the group a dragged row would land in, lit
local DROP_LEVELS_ABOVE = 5 -- frame levels above the tree's list, so the lit target is over the rows
local PLACE_EDGE = 0.25 -- the top or bottom part of a row (of its height) where a dropped group goes beside it
local PLACE_LINE = 2 -- the line that shows a group would land right above or below a row

-- ============================================================================
-- Where a dragged row may go
-- ============================================================================

-- Whether a dragged group or file may be dropped into the group at `target` ("" = the top level)
local function CanDrop(tree, node, target)
  local opts = tree.opts
  if node.isFile then return opts.onMoveFile ~= nil and target ~= node.path end
  if not opts.onMoveGroup then return false end -- (a tree that only places groups beside each other)
  local from = node.path
  if TSM.IsUnder(target, from) or target == TSM.ParentGroup(from) then return false end
  if not opts.canMoveGroup then return true end
  return Core.SafeCall(opts.module, "checking where a group can go", opts.canMoveGroup, from, target) and true or false
end

-- The row under the cursor: its place in tree.rows and how far down it the cursor is (0 to 1), or nil
local function RowAtCursor(tree)
  local top, scale = tree.child:GetTop(), tree.child:GetEffectiveScale()
  if not (GetCursorPosition and type(top) == "number" and type(scale) == "number" and scale > 0) then
    return nil
  end
  local _, cursorY = GetCursorPosition()
  if type(cursorY) ~= "number" or not tree.scroll:IsMouseOver() then return nil end
  local rowsDown = (top - cursorY / scale) / ROW_HEIGHT
  local index = math.floor(rowsDown) + 1
  if not tree.rows[index] then return nil end
  return index, rowsDown - (index - 1)
end

-- Whether the cursor is in the tree's empty room, under its last row
local function OverEmptyRoom(tree)
  local top, scale = tree.child:GetTop(), tree.child:GetEffectiveScale()
  if not (GetCursorPosition and type(top) == "number" and type(scale) == "number" and scale > 0) then return false end
  local _, cursorY = GetCursorPosition()
  if type(cursorY) ~= "number" or not tree.scroll:IsMouseOver() then return false end
  return (top - cursorY / scale) / ROW_HEIGHT >= #tree.rows
end

-- The place under the cursor a row can be dropped: a group's path over its row (and which row, and how far down it
-- the cursor is, 0 to 1), "" over the "Top level" row, nil anywhere else (a file's or a view's row included). A
-- dragged file over the empty room under the rows counts as the "Top level" row (out of every group), and
-- that row is the one lit.
local function DropTargetAtCursor(tree)
  local index, along = RowAtCursor(tree)
  local shown = index and tree.rows[index]
  if not shown and tree.dragged and tree.dragged.isFile and tree.showTopLevelRow and OverEmptyRoom(tree) then
    return "", 1, 0.5
  end
  if not shown or shown.node.isFile or shown.node.isView then return nil end
  return shown.node.path, index, along
end

-- Where a dragged view row would go: the top-level row under the cursor (beside = { view = key } or { path }) and
-- below (its nearer edge), and that row's place in tree.rows; nil off the top-level rows, and below a group whose
-- subgroups are open (the line would sit over its first subgroup)
local function ViewPlaceAt(tree, node)
  local index, along = RowAtCursor(tree)
  local shown = index and tree.rows[index]
  if not shown or shown.depth ~= 0 or shown.node == node then return nil end
  if shown.node.isFile or shown.node.isTopLevel then return nil end
  local below = along >= 0.5
  local nextRow = tree.rows[index + 1]
  if below and nextRow and nextRow.depth > 0 then return nil end
  local beside = shown.node.isView and { view = shown.node.viewKey } or { path = shown.node.path }
  return beside, below, index
end

-- Whether a dragged group dropped at this spot of a row goes beside it: the row's path and below (true = right below
-- it), nil when the drop means "inside it", or false on an edge where it may not go (opts.canPlaceGroup)
local function PlaceAt(tree, node, target, index, along)
  local opts = tree.opts
  if node.isFile or not opts.onPlaceGroup or not target or target == "" or not along then return nil end
  if target == node.path or TSM.ParentGroup(target) ~= TSM.ParentGroup(node.path) then return nil end
  local below
  if along < PLACE_EDGE then
    below = false
  elseif along > 1 - PLACE_EDGE then
    -- (the next row is one of its subgroups, or a view under it: an item of its own has the group's own path, and
    -- doesn't count)
    local nextRow = tree.rows[index + 1]
    local nextPath = nextRow and nextRow.node and nextRow.node.path
    if nextPath ~= target and TSM.IsUnder(nextPath, target) then return nil end
    if nextRow and nextRow.node and nextRow.node.underGroup == target then return nil end
    below = true
  else
    return nil
  end
  if opts.canPlaceGroup and not Core.SafeCall(opts.module, "checking where a group can go", opts.canPlaceGroup,
    node.path, target, below) then
    return false -- (an edge that won't do: no line, and no "inside it" either)
  end
  return target, below
end

-- ============================================================================
-- While a row is dragged
-- ============================================================================

-- Puts the line on a row's top or bottom edge
local function PlaceLineOn(tree, row, below)
  local placeLine = tree.placeLine
  placeLine:ClearAllPoints()
  placeLine:SetPoint("LEFT", row, below and "BOTTOMLEFT" or "TOPLEFT", 0, 0)
  placeLine:SetPoint("RIGHT", row, below and "BOTTOMRIGHT" or "TOPRIGHT", 0, 0)
end

-- A dragged view: only a line, above or below the top-level row under the cursor
local function MarkViewPlace(tree)
  local beside, below, index = ViewPlaceAt(tree, tree.dragged)
  local row = beside and tree:ShownRow(index)
  tree.dropHighlight:Hide()
  tree.placeLine:SetShown(row and true or false)
  if row then PlaceLineOn(tree, row, below) end
end

-- A dragged group or file: the line beside the row under the cursor, or that row lit (the group it would go into),
-- or neither where it can't go
local function MarkDropTarget(tree)
  local highlight, placeLine = tree.dropHighlight, tree.placeLine
  local target, index, along = DropTargetAtCursor(tree)
  local beside, below = PlaceAt(tree, tree.dragged, target, index, along)
  if beside and tree:ShownRow(index) then
    PlaceLineOn(tree, tree:ShownRow(index), below)
    placeLine:Show()
    highlight:Hide()
  elseif beside == nil and target and index and CanDrop(tree, tree.dragged, target) and tree:ShownRow(index) then
    placeLine:Hide()
    highlight:ClearAllPoints()
    highlight:SetAllPoints(tree:ShownRow(index))
    highlight:Show()
  else
    highlight:Hide()
    placeLine:Hide()
  end
end

-- Every frame of a drag: the ghost follows the cursor, and the place the row would land is marked
local function FollowCursor(tree)
  if not (tree.dragged and GetCursorPosition) then return end
  local cursorX, cursorY = GetCursorPosition()
  local scale = UIParent:GetEffectiveScale()
  tree.ghost:ClearAllPoints()
  tree.ghost:SetPoint("LEFT", UIParent, "BOTTOMLEFT", cursorX / scale + GHOST_CURSOR_GAP, cursorY / scale)
  if tree.dragged.isView then MarkViewPlace(tree) else MarkDropTarget(tree) end
end

local function EndDrag(tree)
  local hadTopLevelRow = tree.showTopLevelRow
  tree.dragged, tree.showTopLevelRow = nil, nil
  tree.ghost:Hide()
  tree.dropHighlight:Hide()
  tree.placeLine:Hide()
  tree.dragUpdater:Hide()
  if hadTopLevelRow then tree:Refresh() end -- (the "Top level" row goes)
end

-- A drag starts on a row
local function StartRowDrag(tree, row)
  local opts, node = tree.opts, row.node
  -- (the "Top level" row is no group, and an item in hand is dropped, not dragged)
  if tree.dragged or not node or node.isTopLevel or Core.Item.CursorLink() then return end
  -- (a tree whose rows stay put for now: opts.canDrag)
  if opts.canDrag and not Core.SafeCall(opts.module, "checking whether rows can move now", opts.canDrag) then return end
  if node.isView then -- (a view moves through the module that offers it; its parts stay under it)
    if not UI.CanDragViewRow(node) then return end
    tree.dragged = node
    tree.ghost.text:SetText(node.name)
    tree.ghost:Show()
    tree.dragUpdater:Show()
    return
  end
  if not (node.isFile and opts.onMoveFile or not node.isFile and (opts.onMoveGroup or opts.onPlaceGroup)) then
    return
  end
  tree.dragged = node
  tree.ghost.text:SetText(node.isFile and node.name or TSM.FormatGroup(node.path))
  tree.ghost:Show()
  tree.dragUpdater:Show()
  -- (a top-level group has nowhere higher to go; a file can always leave its group; a tree that only places
  -- groups beside each other has no "Top level" to drop on)
  if node.isFile or (opts.onMoveGroup and TSM.ParentGroup(node.path) ~= "") then
    tree.showTopLevelRow = true
    tree:Refresh()
  end
end

-- The dragged row is let go: it moves to where the cursor is, if it may go there
local function FinishRowDrag(tree)
  local opts, node = tree.opts, tree.dragged
  if node and node.isView then
    local beside, below = ViewPlaceAt(tree, node)
    EndDrag(tree)
    if beside then UI.PlaceViewRow(node, beside, below) end
    return
  end
  local target, index, along
  if node then target, index, along = DropTargetAtCursor(tree) end
  local beside, below = PlaceAt(tree, node or {}, target, index, along)
  EndDrag(tree)
  if beside then
    Core.SafeCall(opts.module, "moving a TSM group among the ones beside it", opts.onPlaceGroup, node.path, beside,
      below)
    return
  end
  if beside == false or not (node and target and CanDrop(tree, node, target)) then return end
  if node.isFile then
    Core.SafeCall(opts.module, "moving an item to a group", opts.onMoveFile, node, target)
  else
    Core.SafeCall(opts.module, opts.context or "moving a TSM group", opts.onMoveGroup, node.path, target)
  end
end

-- ============================================================================
-- Giving a tree its drag
-- ============================================================================

-- A texture in the accent color at `alpha` (`height` px tall when given), hidden, that follows the theme
local function CreateAccentMark(frame, alpha, height)
  local mark = frame:CreateTexture(nil, "OVERLAY")
  if height then mark:SetHeight(height) end
  local function Paint()
    local r, g, b = Theme.Color("accent")
    mark:SetColorTexture(r, g, b, alpha)
  end
  Paint()
  Theme.OnRefresh(Paint)
  mark:Hide()
  return mark
end

-- Lets a UI.GroupTree's rows be dragged: a group's row when opts.onMoveGroup(from, toParent) is given, a file's row
-- (an item in a group) when opts.onMoveFile(node, toPath) is. A ghost with the name follows the cursor, the group it
-- would land in is lit, and a "Top level" row tops the list for as long as the drag lasts (not for a group that's
-- top level already): a group dropped there goes to the top level, a file out of every group (toParent / toPath
-- = ""); a file dropped in the empty room under the rows goes out of every group too. opts.canMoveGroup(from,
-- toParent) says whether a place will do; a group never goes inside itself or where it already is, a file never
-- where it already is. opts.canDrag() = whether any row can be dragged right now (left out: always; RT Bags' Item
-- Groups says no while the setup tour runs). Gives the tree StartRowDrag(row), FinishRowDrag(), ghost,
-- dropHighlight, dropHighlightFrame, placeLine and dragUpdater; tree.dragged is the node being dragged (nil when none
-- is), and tree.showTopLevelRow is set while the "Top level" row is wanted.
-- With opts.onPlaceGroup(from, beside, below), a group dropped on the top or bottom edge of a row beside it (same
-- parent) goes right above it (below = false) or right below it, and a line shows where; opts.canPlaceGroup(from,
-- beside, below) says whether that will do. The middle of a row is still "inside it". Below a row whose subgroups are
-- open there's no "right below" (the line would sit over its first subgroup): that edge means inside.
-- A view row (UI/GroupTreeViews.lua) drags too, only among the top-level rows: it goes right above or below the row
-- it's dropped on (the nearer edge), and nothing drops into it. A tree with onPlaceGroup and no onMoveGroup only moves
-- a group among the ones beside it (a settings page's list): nothing goes inside another group there.
-- Reads tree.opts.
---@param tree Frame a UI.GroupTree, its opts set
function UI.AddGroupTreeDrag(tree)
  local opts = tree.opts
  local ghost = UI.DragGhost(opts.width - GHOST_MARGIN)
  -- The lit target is its own frame, above the rows: the rows are frames of their own (their hover fill
  -- included) and always draw over anything on tree.child itself
  local highlightFrame = CreateFrame("Frame", nil, tree.child)
  highlightFrame:SetAllPoints(tree.child)
  highlightFrame:SetFrameLevel(tree.child:GetFrameLevel() + DROP_LEVELS_ABOVE)
  highlightFrame:EnableMouse(false)
  local highlight = CreateAccentMark(highlightFrame, DROP_ALPHA)
  local placeLine = CreateAccentMark(highlightFrame, 1, PLACE_LINE)
  tree.ghost, tree.dropHighlight, tree.dropHighlightFrame, tree.placeLine = ghost, highlight, highlightFrame, placeLine

  local updater = CreateFrame("Frame", nil, tree)
  tree.dragUpdater = updater
  updater:Hide()
  updater:SetScript("OnUpdate", Core.Guard(opts.module, "dragging a row", function() FollowCursor(tree) end))
  tree:HookScript("OnHide", EndDrag) -- (the tree's own script: EndDrag gets the tree as its first argument)
  function tree.StartRowDrag(row) StartRowDrag(tree, row) end
  function tree.FinishRowDrag() FinishRowDrag(tree) end
end
