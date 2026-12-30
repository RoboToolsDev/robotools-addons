-- Dragging rows in a group tree: where a row may go, and the marks that show it. UI.CreateCursorDrag does the drag

local _, ns = ...
local Core = ns.Core
local Theme = Core.Theme
local UI = Core.UI
local SIZE = Theme.SIZE

--- Settings

local ROW_HEIGHT = SIZE.tsmRow
local GHOST_MARGIN = 40 -- how much narrower the ghost is than the tree
local DROP_ALPHA = 0.3 -- the lit row
local DROP_LEVELS_ABOVE = 5 -- above the tree's list, so the lit row's fill is over the rows
local PLACE_EDGE = 0.25 -- the share of a row's height at its top and bottom where a group goes beside it
local PLACE_LINE = 2 -- the line where it would land
local ROW_MIDDLE = 0.5 -- how far down a row its lower half starts

--- Where a dragged row may go

--- Check if a dragged group or item may go into the group at target ("" is the top level)
local function CanDrop(tree, node, target)
  local options = tree.options
  if node.isFile then
    return options.onMoveFile ~= nil and target ~= node.path
  end

  -- A tree that only places groups beside each other
  if not options.onMoveGroup then
    return false
  end

  local from = node.path
  local model = tree.model
  if model.IsUnder(target, from) or target == model.GetParent(from) then
    return false
  end

  if not options.canMoveGroup then
    return true
  end

  return Core.RunSafely(options.module, "checking where a group can go", options.canMoveGroup, from, target) and true
    or false
end

--- Check if a dragged group may go right above or below the group at target
local function CanPlaceBeside(tree, node, target, isBelow)
  local options = tree.options
  if not options.canPlaceGroup then
    return true
  end

  local isAllowed =
    Core.RunSafely(options.module, "checking where a group can go", options.canPlaceGroup, node.path, target, isBelow)
  return isAllowed and true or false
end

--- Get the row under the cursor: its place in tree.rows, and how far down it the cursor is (0 to 1)
local function GetRowAtCursor(tree)
  local distanceDown = UI.GetCursorBelowTop(tree.child)
  if not distanceDown or not tree.scroll:IsMouseOver() then
    return nil
  end

  local rowsDown = distanceDown / ROW_HEIGHT
  local index = math.floor(rowsDown) + 1
  if not tree.rows[index] then
    return nil
  end

  return index, rowsDown - (index - 1)
end

--- Check if the cursor is in the empty room under the last row
local function IsOverEmptyRoom(tree)
  local distanceDown = UI.GetCursorBelowTop(tree.child)
  if not distanceDown or not tree.scroll:IsMouseOver() then
    return false
  end
  return distanceDown / ROW_HEIGHT >= #tree.rows
end

--- Get the group to drop into, its row, and how far down it the cursor is. An item in the empty room gets "Top level"
local function FindDropTarget(tree)
  local index, rowFraction = GetRowAtCursor(tree)
  local shownRow = index and tree.rows[index]
  if not shownRow and tree.dragged and tree.dragged.isFile and tree.isTopLevelRowShown and IsOverEmptyRoom(tree) then
    return "", 1, ROW_MIDDLE
  end

  if not shownRow or shownRow.node.isFile or shownRow.node.isView then
    return nil
  end

  return shownRow.node.path, index, rowFraction
end

--- Get where a dragged view would go: the top-level row to sit beside, whether below it, and that row's place
local function FindViewPlace(tree, node)
  local index, rowFraction = GetRowAtCursor(tree)
  local shownRow = index and tree.rows[index]
  if not shownRow or shownRow.depth ~= 0 or shownRow.node == node then
    return nil
  end

  if shownRow.node.isFile or shownRow.node.isTopLevel then
    return nil
  end

  local isBelow = rowFraction >= ROW_MIDDLE
  local nextRow = tree.rows[index + 1]
  -- Not below a group whose subgroups are open: the line would sit over its first subgroup
  if isBelow and nextRow and nextRow.depth > 0 then
    return nil
  end

  local besidePlace = shownRow.node.isView and { view = shownRow.node.viewKey } or { path = shownRow.node.path }
  return besidePlace, isBelow, index
end

--- Get which edge of a group's row the cursor is on: true below, false above, nil for neither
local function FindEdgeSide(tree, target, index, rowFraction)
  if rowFraction < PLACE_EDGE then
    return false
  end

  if rowFraction <= 1 - PLACE_EDGE then
    return nil
  end

  -- Below an open group means inside it. An item of its own has the group's own path, and doesn't count
  local nextRow = tree.rows[index + 1]
  local nextPath = nextRow and nextRow.node and nextRow.node.path
  if nextPath ~= target and tree.model.IsUnder(nextPath, target) then
    return nil
  end

  if nextRow and nextRow.node and nextRow.node.underGroup == target then
    return nil
  end

  return true
end

--- Get the row a dropped group goes beside, and whether below it. nil means inside it, false an edge it can't go on
local function FindPlace(tree, node, target, index, rowFraction)
  local options = tree.options
  if node.isFile or not options.onPlaceGroup or not target or target == "" or not rowFraction then
    return nil
  end

  if target == node.path or tree.model.GetParent(target) ~= tree.model.GetParent(node.path) then
    return nil
  end

  local isBelow = FindEdgeSide(tree, target, index, rowFraction)
  if isBelow == nil then
    return nil
  end

  if not CanPlaceBeside(tree, node, target, isBelow) then
    return false -- no line, and no "inside it" either
  end

  return target, isBelow
end

--- While a row is dragged

local function HideDropMarks(tree)
  tree.dropHighlight:Hide()
  tree.placeLine:Hide()
end

--- Put the line on a row's top or bottom edge
local function PlaceLineOn(tree, row, isBelow)
  local placeLine = tree.placeLine
  placeLine:ClearAllPoints()
  placeLine:SetPoint("LEFT", row, isBelow and "BOTTOMLEFT" or "TOPLEFT", 0, 0)
  placeLine:SetPoint("RIGHT", row, isBelow and "BOTTOMRIGHT" or "TOPRIGHT", 0, 0)
end

--- Mark where a dragged view would go, with a line beside a top-level row
local function MarkViewPlace(tree)
  local besidePlace, isBelow, index = FindViewPlace(tree, tree.dragged)
  local row = besidePlace and tree:GetShownRow(index)
  tree.dropHighlight:Hide()
  tree.placeLine:SetShown(row and true or false)
  if row then
    PlaceLineOn(tree, row, isBelow)
  end
end

--- Light the whole row, for a drop inside its group
local function ShowRowHighlight(tree, row)
  tree.placeLine:Hide()
  tree.dropHighlight:ClearAllPoints()
  tree.dropHighlight:SetAllPoints(row)
  tree.dropHighlight:Show()
end

--- Mark where a dragged group or item would go: a line beside the row, or the row lit when it goes inside
local function MarkDropTarget(tree)
  local target, index, rowFraction = FindDropTarget(tree)
  local besidePlace, isBelow = FindPlace(tree, tree.dragged, target, index, rowFraction)
  local row = index and tree:GetShownRow(index)

  if besidePlace and row then
    PlaceLineOn(tree, row, isBelow)
    tree.placeLine:Show()
    tree.dropHighlight:Hide()
  elseif besidePlace == nil and target and index and CanDrop(tree, tree.dragged, target) and row then
    ShowRowHighlight(tree, row)
  else
    HideDropMarks(tree)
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
  local hadTopLevelRow = tree.isTopLevelRowShown
  tree.dragged, tree.isTopLevelRowShown = nil, nil
  HideDropMarks(tree)
  if hadTopLevelRow then
    tree:Refresh()
  end
end

--- End the drag and get the dragged node, or nil when nothing drops, like when Esc closed the window mid-drag
local function EndDrag(tree)
  return tree.drag:Stop()
end

--- Check if this row can be dragged at all
local function CanDragNode(tree, node)
  local options = tree.options
  -- A view moves through the module that offers it, and its parts stay under it
  if node.isView then
    return UI.CanDragViewRow(node)
  end

  if node.isFile then
    return options.onMoveFile and true or false
  end

  return (options.onMoveGroup or options.onPlaceGroup) and true or false
end

--- Get the words that follow the cursor
local function GetGhostText(tree, node)
  if node.isView or node.isFile then
    return node.name
  end
  return tree.model.Format(node.path)
end

--- Check if "Top level" is somewhere to go: a top-level group is there already, but an item can always leave
local function CanGoToTopLevel(tree, node)
  if node.isView then
    return false
  end

  if node.isFile then
    return true
  end

  if not tree.options.onMoveGroup then
    return false
  end
  return tree.model.GetParent(node.path) ~= ""
end

--- Start dragging a row
local function StartRowDrag(tree, row)
  local node = row.node
  -- "Top level" is no group, and an item on the cursor is dropped, not dragged
  if tree.dragged or not node or node.isTopLevel or Core.Item.GetCursorLink() then
    return
  end

  if not CanDragNode(tree, node) then
    return
  end

  tree.dragged = node
  tree.drag:Start(node, GetGhostText(tree, node))
  if CanGoToTopLevel(tree, node) then
    tree.isTopLevelRowShown = true
    tree:Refresh()
  end
end

--- Let go of a dragged view, and put it beside the top-level row under the cursor
local function DropViewRow(tree, node)
  local besidePlace, isBelow = FindViewPlace(tree, node)
  if EndDrag(tree) and besidePlace then
    UI.PlaceViewRow(node, besidePlace, isBelow)
  end
end

--- Let go of a dragged group or item, and move it beside or into the group under the cursor
local function DropNode(tree, node)
  local options = tree.options
  local target, index, rowFraction = FindDropTarget(tree)
  local besidePlace, isBelow = FindPlace(tree, node, target, index, rowFraction)
  if not EndDrag(tree) then
    return
  end

  if besidePlace then
    Core.RunSafely(
      options.module,
      "moving a TSM group among the ones beside it",
      options.onPlaceGroup,
      node.path,
      besidePlace,
      isBelow
    )
    return
  end

  if besidePlace == false or not (target and CanDrop(tree, node, target)) then
    return
  end

  if node.isFile then
    Core.RunSafely(options.module, "moving an item to a group", options.onMoveFile, node, target)
  else
    Core.RunSafely(options.module, options.context or "moving a TSM group", options.onMoveGroup, node.path, target)
  end
end

--- Let go of the dragged row, and move it to where the cursor is if it may go there
local function FinishRowDrag(tree)
  local node = tree.dragged
  if not node then
    EndDrag(tree)
  elseif node.isView then
    DropViewRow(tree, node)
  else
    DropNode(tree, node)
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
    local r, g, b = Theme.GetColor("accent")
    mark:SetColorTexture(r, g, b, alpha)
  end

  Paint()
  Theme.OnRefresh(Paint)
  mark:Hide()
  return mark
end

--[[
  Let a group tree's rows be dragged. A "Top level" row tops the list meanwhile, for the path ""
  options.onMoveGroup(from, to), options.canMoveGroup(from, to): a group dropped inside another
  options.onPlaceGroup(from, beside, below), options.canPlaceGroup(from, beside, below): a group dropped on the edge of
    one with the same parent, to go right above or below it
  options.onMoveFile(node, to): an item dropped on another group
  A view row goes beside a top-level row, and nothing drops into it
]]
---@param tree Frame a UI.CreateGroupTree, its options set
function UI.AddGroupTreeDrag(tree)
  local options = tree.options
  local ghost = UI.CreateDragGhost(options.width - GHOST_MARGIN)

  -- A frame of its own, since the rows would draw over anything on tree.child itself
  local highlightFrame = CreateFrame("Frame", nil, tree.child)
  highlightFrame:SetAllPoints(tree.child)
  highlightFrame:SetFrameLevel(tree.child:GetFrameLevel() + DROP_LEVELS_ABOVE)
  highlightFrame:EnableMouse(false)
  local highlight = CreateAccentMark(highlightFrame, DROP_ALPHA)
  local placeLine = CreateAccentMark(highlightFrame, 1, PLACE_LINE)
  tree.ghost, tree.dropHighlight, tree.dropHighlightFrame, tree.placeLine = ghost, highlight, highlightFrame, placeLine

  tree.drag = UI.CreateCursorDrag({
    owner = tree,
    module = options.module,
    context = "dragging a row",
    ghost = ghost,
    onMove = function() MarkLanding(tree) end,
    onEnd = function() ClearMarks(tree) end,
  })
  tree.dragDriver = tree.drag.driver

  function tree.StartRowDrag(row) StartRowDrag(tree, row) end
  function tree.FinishRowDrag() FinishRowDrag(tree) end
end
