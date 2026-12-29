-- Dragging rows in a group tree: where a row may go, and the marks that show it. UI.CursorDrag does the drag itself

local _, ns = ...
local Core = ns.Core
local Theme = Core.Theme
local UI = Core.UI
local SIZE = Theme.SIZE

local ROW_HEIGHT = SIZE.tsmRow
local GHOST_MARGIN = 40 -- how much narrower the ghost is than the tree
local DROP_ALPHA = 0.3 -- the lit row
local DROP_LEVELS_ABOVE = 5 -- above the tree's list, so the lit row's fill is over the rows
local PLACE_EDGE = 0.25 -- the share of a row's height at its top and bottom where a group goes beside it
local PLACE_LINE = 2 -- the line where it would land

--- Where a dragged row may go

--- Check if a dragged group or item may go into the group at target ("" is the top level)
local function CanDrop(tree, node, target)
  local opts = tree.opts
  if node.isFile then
    return opts.onMoveFile ~= nil and target ~= node.path
  end

  -- A tree that only places groups beside each other
  if not opts.onMoveGroup then
    return false
  end

  local from = node.path
  local model = tree.model
  if model.IsUnder(target, from) or target == model.Parent(from) then
    return false
  end

  if not opts.canMoveGroup then
    return true
  end

  return Core.SafeCall(opts.module, "checking where a group can go", opts.canMoveGroup, from, target) and true or false
end

--- Get the row under the cursor: its place in tree.rows, and how far down it the cursor is (0 to 1)
local function RowAtCursor(tree)
  local below = UI.CursorBelowTop(tree.child)
  if not below or not tree.scroll:IsMouseOver() then
    return nil
  end

  local rowsDown = below / ROW_HEIGHT
  local index = math.floor(rowsDown) + 1
  if not tree.rows[index] then
    return nil
  end

  return index, rowsDown - (index - 1)
end

--- Check if the cursor is in the empty room under the last row
local function OverEmptyRoom(tree)
  local below = UI.CursorBelowTop(tree.child)
  if not below or not tree.scroll:IsMouseOver() then
    return false
  end
  return below / ROW_HEIGHT >= #tree.rows
end

--- Get the group to drop into, its row, and how far down it the cursor is. An item in the empty room gets "Top level"
local function DropTargetAtCursor(tree)
  local index, along = RowAtCursor(tree)
  local shown = index and tree.rows[index]
  if not shown and tree.dragged and tree.dragged.isFile and tree.showTopLevelRow and OverEmptyRoom(tree) then
    return "", 1, 0.5
  end

  if not shown or shown.node.isFile or shown.node.isView then
    return nil
  end

  return shown.node.path, index, along
end

--- Get where a dragged view would go: the top-level row to sit beside, whether below it, and that row's place
local function ViewPlaceAt(tree, node)
  local index, along = RowAtCursor(tree)
  local shown = index and tree.rows[index]
  if not shown or shown.depth ~= 0 or shown.node == node then
    return nil
  end

  if shown.node.isFile or shown.node.isTopLevel then
    return nil
  end

  local below = along >= 0.5
  local nextRow = tree.rows[index + 1]
  -- Not below a group whose subgroups are open: the line would sit over its first subgroup
  if below and nextRow and nextRow.depth > 0 then
    return nil
  end

  local beside = shown.node.isView and { view = shown.node.viewKey } or { path = shown.node.path }
  return beside, below, index
end

--- Get the row a dropped group goes beside, and whether below it. nil means inside it, false an edge it can't go on
local function PlaceAt(tree, node, target, index, along)
  local opts = tree.opts
  if node.isFile or not opts.onPlaceGroup or not target or target == "" or not along then
    return nil
  end

  if target == node.path or tree.model.Parent(target) ~= tree.model.Parent(node.path) then
    return nil
  end

  local below
  if along < PLACE_EDGE then
    below = false
  elseif along > 1 - PLACE_EDGE then
    -- Below an open group means inside it. An item of its own has the group's own path, and doesn't count
    local nextRow = tree.rows[index + 1]
    local nextPath = nextRow and nextRow.node and nextRow.node.path
    if nextPath ~= target and tree.model.IsUnder(nextPath, target) then
      return nil
    end

    if nextRow and nextRow.node and nextRow.node.underGroup == target then
      return nil
    end

    below = true
  else
    return nil
  end

  if
    opts.canPlaceGroup
    and not Core.SafeCall(opts.module, "checking where a group can go", opts.canPlaceGroup, node.path, target, below)
  then
    return false -- no line, and no "inside it" either
  end

  return target, below
end

--- While a row is dragged

--- Put the line on a row's top or bottom edge
local function PlaceLineOn(tree, row, below)
  local placeLine = tree.placeLine
  placeLine:ClearAllPoints()
  placeLine:SetPoint("LEFT", row, below and "BOTTOMLEFT" or "TOPLEFT", 0, 0)
  placeLine:SetPoint("RIGHT", row, below and "BOTTOMRIGHT" or "TOPRIGHT", 0, 0)
end

--- Mark where a dragged view would go, with a line beside a top-level row
local function MarkViewPlace(tree)
  local beside, below, index = ViewPlaceAt(tree, tree.dragged)
  local row = beside and tree:ShownRow(index)
  tree.dropHighlight:Hide()
  tree.placeLine:SetShown(row and true or false)
  if row then
    PlaceLineOn(tree, row, below)
  end
end

--- Mark where a dragged group or item would go: a line beside the row, or the row lit when it goes inside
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

--- Mark where the row would land, on every frame of the drag
local function MarkLanding(tree)
  if not tree.dragged then
    return
  end

  if tree.dragged.isView then
    MarkViewPlace(tree)
  else
    MarkDropTarget(tree)
  end
end

--- Hide the marks and the "Top level" row, when a drag ends or the tree hides
local function ClearMarks(tree)
  local hadTopLevelRow = tree.showTopLevelRow
  tree.dragged, tree.showTopLevelRow = nil, nil
  tree.dropHighlight:Hide()
  tree.placeLine:Hide()
  if hadTopLevelRow then
    tree:Refresh()
  end
end

--- End the drag and get the dragged node, or nil when nothing drops, like when Esc closed the window mid-drag
local function EndDrag(tree)
  return tree.drag:Stop()
end

--- Start dragging a row
local function StartRowDrag(tree, row)
  local opts, node = tree.opts, row.node
  -- "Top level" is no group, and an item on the cursor is dropped, not dragged
  if tree.dragged or not node or node.isTopLevel or Core.Item.CursorLink() then
    return
  end

  -- A view moves through the module that offers it, and its parts stay under it
  if node.isView then
    if not UI.CanDragViewRow(node) then
      return
    end

    tree.dragged = node
    tree.drag:Start(node, node.name)
    return
  end

  if not (node.isFile and opts.onMoveFile or not node.isFile and (opts.onMoveGroup or opts.onPlaceGroup)) then
    return
  end

  tree.dragged = node
  tree.drag:Start(node, node.isFile and node.name or tree.model.Format(node.path))
  -- "Top level" only shows when it's somewhere to go: a top-level group is there, but an item can always leave
  if node.isFile or (opts.onMoveGroup and tree.model.Parent(node.path) ~= "") then
    tree.showTopLevelRow = true
    tree:Refresh()
  end
end

--- Let go of the dragged row, and move it to where the cursor is if it may go there
local function FinishRowDrag(tree)
  local opts, node = tree.opts, tree.dragged
  if node and node.isView then
    local beside, below = ViewPlaceAt(tree, node)
    if EndDrag(tree) and beside then
      UI.PlaceViewRow(node, beside, below)
    end

    return
  end

  local target, index, along
  if node then
    target, index, along = DropTargetAtCursor(tree)
  end

  local beside, below = PlaceAt(tree, node or {}, target, index, along)
  if not EndDrag(tree) then
    return
  end

  if beside then
    Core.SafeCall(
      opts.module,
      "moving a TSM group among the ones beside it",
      opts.onPlaceGroup,
      node.path,
      beside,
      below
    )
    return
  end

  if beside == false or not (node and target and CanDrop(tree, node, target)) then
    return
  end

  if node.isFile then
    Core.SafeCall(opts.module, "moving an item to a group", opts.onMoveFile, node, target)
  else
    Core.SafeCall(opts.module, opts.context or "moving a TSM group", opts.onMoveGroup, node.path, target)
  end
end

--- Giving a tree its drag

--- Make a hidden mark in the accent color that follows theme changes
local function CreateAccentMark(frame, alpha, height)
  local mark = frame:CreateTexture(nil, "OVERLAY")
  if height then
    mark:SetHeight(height)
  end

  local function Paint()
    local r, g, b = Theme.Color("accent")
    mark:SetColorTexture(r, g, b, alpha)
  end

  Paint()
  Theme.OnRefresh(Paint)
  mark:Hide()
  return mark
end

--[[
  Let a group tree's rows be dragged. A "Top level" row tops the list meanwhile, for the path ""
  opts.onMoveGroup(from, to), opts.canMoveGroup(from, to): a group dropped inside another
  opts.onPlaceGroup(from, beside, below), opts.canPlaceGroup(from, beside, below): a group dropped on the edge of one
    with the same parent, to go right above or below it
  opts.onMoveFile(node, to): an item dropped on another group
  A view row goes beside a top-level row, and nothing drops into it
]]
---@param tree Frame a UI.GroupTree, its opts set
function UI.AddGroupTreeDrag(tree)
  local opts = tree.opts
  local ghost = UI.DragGhost(opts.width - GHOST_MARGIN)
  -- A frame of its own, since the rows would draw over anything on tree.child itself
  local highlightFrame = CreateFrame("Frame", nil, tree.child)
  highlightFrame:SetAllPoints(tree.child)
  highlightFrame:SetFrameLevel(tree.child:GetFrameLevel() + DROP_LEVELS_ABOVE)
  highlightFrame:EnableMouse(false)
  local highlight = CreateAccentMark(highlightFrame, DROP_ALPHA)
  local placeLine = CreateAccentMark(highlightFrame, 1, PLACE_LINE)
  tree.ghost, tree.dropHighlight, tree.dropHighlightFrame, tree.placeLine = ghost, highlight, highlightFrame, placeLine

  tree.drag = UI.CursorDrag({
    owner = tree,
    module = opts.module,
    context = "dragging a row",
    ghost = ghost,
    onMove = function() MarkLanding(tree) end,
    onEnd = function() ClearMarks(tree) end,
  })
  tree.dragUpdater = tree.drag.driver
  function tree.StartRowDrag(row) StartRowDrag(tree, row) end
  function tree.FinishRowDrag() FinishRowDrag(tree) end
end
