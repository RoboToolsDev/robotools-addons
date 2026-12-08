-- RoboToolsCore, front end: dragging rows in a group tree (part of UI/GroupTree.lua, split off for room), and the
-- ghost that follows the cursor while something is dragged in one of our own windows.

local _, ns = ...
local Core = ns.Core
local TSM, Theme = Core.TSM, Core.Theme
local UI = Core.UI
local SIZE = Theme.SIZE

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

local GHOST_MARGIN = 40 -- how much narrower the dragged row's ghost is than the tree
local GHOST_CURSOR_GAP = 16 -- the ghost, right of the cursor
local DROP_ALPHA = 0.3 -- the group a dragged row would land in, lit
local DROP_LEVELS_ABOVE = 5 -- frame levels above the tree's list, so the lit target is over the rows
local PLACE_EDGE = 0.25 -- the top or bottom part of a row (of its height) where a dropped group goes beside it
local PLACE_LINE = 2 -- the line that shows a group would land right above or below a row

-- Lets a UI.GroupTree's rows be dragged: a group's row when opts.onMoveGroup(from, toParent) is given, a file's row
-- (an item in a group) when opts.onMoveFile(node, toPath) is. A ghost with the name follows the cursor, the group it
-- would land in is lit, and a "Top level" row tops the list for as long as the drag lasts (not for a group that's
-- top level already): a group dropped there goes to the top level, a file out of every group (toParent / toPath
-- = ""). opts.canMoveGroup(from, toParent) says whether a place will do; a group never goes inside itself or where it
-- already is, a file never where it already is. Gives the tree StartRowDrag(row), FinishRowDrag(), ghost,
-- dropHighlight, dropHighlightFrame and dragUpdater; tree.showTopLevelRow is set while the "Top level" row is wanted.
-- With opts.onPlaceGroup(from, beside, below), a group dropped on the top or bottom edge of a row beside it (same
-- parent) goes right above it (below = false) or right below it, and a line shows where; opts.canPlaceGroup(from,
-- beside, below) says whether that will do. The middle of a row is still "inside it". Below a row whose subgroups are
-- open there's no "right below" (the line would sit over its first subgroup): that edge means inside.
-- A view row (UI/GroupTreeViews.lua) drags too, only among the top-level rows: it goes right above or below the row
-- it's dropped on (the nearer edge), and nothing drops into it. A tree with onPlaceGroup and no onMoveGroup only moves
-- a group among the ones beside it (a settings page's list): nothing goes inside another group there.
---@param tree Frame
---@param opts table the tree's own
function UI.AddGroupTreeDrag(tree, opts)
  local module, rowHeight = opts.module, SIZE.tsmRow
  local dragged -- the node being dragged, nil when none is
  local ghost = UI.DragGhost(opts.width - GHOST_MARGIN)
  -- The lit target is its own frame, above the rows: the rows are frames of their own (their hover fill
  -- included) and always draw over anything on tree.child itself (bundle 1 step 35)
  local highlightFrame = CreateFrame("Frame", nil, tree.child)
  highlightFrame:SetAllPoints(tree.child)
  highlightFrame:SetFrameLevel(tree.child:GetFrameLevel() + DROP_LEVELS_ABOVE)
  highlightFrame:EnableMouse(false)
  local highlight = highlightFrame:CreateTexture(nil, "OVERLAY")
  local function PaintHighlight()
    local r, g, b = Theme.Color("accent")
    highlight:SetColorTexture(r, g, b, DROP_ALPHA)
  end
  PaintHighlight()
  Theme.OnRefresh(PaintHighlight)
  highlight:Hide()
  local placeLine = highlightFrame:CreateTexture(nil, "OVERLAY")
  placeLine:SetHeight(PLACE_LINE)
  local function PaintPlaceLine()
    local r, g, b = Theme.Color("accent")
    placeLine:SetColorTexture(r, g, b, 1)
  end
  PaintPlaceLine()
  Theme.OnRefresh(PaintPlaceLine)
  placeLine:Hide()
  tree.ghost, tree.dropHighlight, tree.dropHighlightFrame, tree.placeLine = ghost, highlight, highlightFrame, placeLine

  local function CanDrop(node, target)
    if node.isFile then return opts.onMoveFile ~= nil and target ~= node.path end
    if not opts.onMoveGroup then return false end -- (a tree that only places groups beside each other)
    local from = node.path
    if target == from or target:sub(1, #from + 1) == from .. TSM.GROUP_SEPARATOR then return false end
    if target == TSM.ParentGroup(from) then return false end
    if not opts.canMoveGroup then return true end
    return Core.SafeCall(module, "checking where a group can go", opts.canMoveGroup, from, target) and true or false
  end

  -- The row under the cursor: its place in tree.rows and how far down it the cursor is (0 to 1), or nil
  local function RowAtCursor()
    local top, scale = tree.child:GetTop(), tree.child:GetEffectiveScale()
    if not (GetCursorPosition and type(top) == "number" and type(scale) == "number" and scale > 0) then
      return nil
    end
    local _, cursorY = GetCursorPosition()
    if type(cursorY) ~= "number" or not tree.scroll:IsMouseOver() then return nil end
    local rowsDown = (top - cursorY / scale) / rowHeight
    local index = math.floor(rowsDown) + 1
    if not tree.rows[index] then return nil end
    return index, rowsDown - (index - 1)
  end

  -- The place under the cursor a row can be dropped: a group's path over its row (and which row, and how far down it
  -- the cursor is, 0 to 1), "" over the "Top level" row, nil anywhere else (a file's or a view's row included)
  local function DropTargetAtCursor()
    local index, along = RowAtCursor()
    local shown = index and tree.rows[index]
    if not shown or shown.node.isFile or shown.node.isView then return nil end
    return shown.node.path, index, along
  end

  -- Where a dragged view row would go: the top-level row under the cursor (beside = { view = key } or { path }) and
  -- below (its nearer edge), and that row's place in tree.rows; nil off the top-level rows, and below a group whose
  -- subgroups are open (the line would sit over its first subgroup)
  local function ViewPlaceAt(node)
    local index, along = RowAtCursor()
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
  -- it), or nil when the drop means "inside it"
  local function PlaceAt(node, target, index, along)
    if node.isFile or not opts.onPlaceGroup or not target or target == "" or not along then return nil end
    if target == node.path or TSM.ParentGroup(target) ~= TSM.ParentGroup(node.path) then return nil end
    local below
    if along < PLACE_EDGE then
      below = false
    elseif along > 1 - PLACE_EDGE then
      local nextRow = tree.rows[index + 1]
      local nextPath = nextRow and nextRow.node and nextRow.node.path
      local inside = target .. TSM.GROUP_SEPARATOR
      if type(nextPath) == "string" and nextPath:sub(1, #inside) == inside then return nil end
      below = true
    else
      return nil
    end
    if opts.canPlaceGroup and not Core.SafeCall(module, "checking where a group can go", opts.canPlaceGroup,
      node.path, target, below) then
      return false -- (an edge that won't do: no line, and no "inside it" either)
    end
    return target, below
  end

  local updater = CreateFrame("Frame", nil, tree)
  tree.dragUpdater = updater
  updater:Hide()
  updater:SetScript("OnUpdate", Core.Guard(module, "dragging a row", function()
    if not (dragged and GetCursorPosition) then return end
    local cursorX, cursorY = GetCursorPosition()
    local scale = UIParent:GetEffectiveScale()
    ghost:ClearAllPoints()
    ghost:SetPoint("LEFT", UIParent, "BOTTOMLEFT", cursorX / scale + GHOST_CURSOR_GAP, cursorY / scale)
    if dragged.isView then -- (a view: only a line, above or below a top-level row)
      local beside, viewBelow, viewIndex = ViewPlaceAt(dragged)
      local row = beside and tree.rowPool[viewIndex]
      highlight:Hide()
      placeLine:SetShown(row and true or false)
      if row then
        placeLine:ClearAllPoints()
        placeLine:SetPoint("LEFT", row, viewBelow and "BOTTOMLEFT" or "TOPLEFT", 0, 0)
        placeLine:SetPoint("RIGHT", row, viewBelow and "BOTTOMRIGHT" or "TOPRIGHT", 0, 0)
      end
      return
    end
    local target, index, along = DropTargetAtCursor()
    local beside, below = PlaceAt(dragged, target, index, along)
    if beside and tree.rowPool[index] then
      local row = tree.rowPool[index]
      placeLine:ClearAllPoints()
      placeLine:SetPoint("LEFT", row, below and "BOTTOMLEFT" or "TOPLEFT", 0, 0)
      placeLine:SetPoint("RIGHT", row, below and "BOTTOMRIGHT" or "TOPRIGHT", 0, 0)
      placeLine:Show()
      highlight:Hide()
    elseif beside == nil and target and index and CanDrop(dragged, target) and tree.rowPool[index] then
      placeLine:Hide()
      highlight:ClearAllPoints()
      highlight:SetAllPoints(tree.rowPool[index])
      highlight:Show()
    else
      highlight:Hide()
      placeLine:Hide()
    end
  end))

  local function EndDrag()
    local hadTopLevelRow = tree.showTopLevelRow
    dragged, tree.showTopLevelRow = nil, nil
    ghost:Hide()
    highlight:Hide()
    placeLine:Hide()
    updater:Hide()
    if hadTopLevelRow then tree:Refresh() end -- (the "Top level" row goes)
  end
  tree:HookScript("OnHide", EndDrag)

  ---@param row Button the dragged row
  function tree.StartRowDrag(row)
    local node = row.node
    -- (the "Top level" row is no group, and an item in hand is dropped, not dragged)
    if dragged or not node or node.isTopLevel or Core.Item.CursorLink() then return end
    if node.isView then -- (a view moves through the module that offers it; its parts stay under it)
      if not UI.CanDragViewRow(node) then return end
      dragged = node
      ghost.text:SetText(node.name)
      ghost:Show()
      updater:Show()
      return
    end
    if not (node.isFile and opts.onMoveFile or not node.isFile and (opts.onMoveGroup or opts.onPlaceGroup)) then
      return
    end
    dragged = node
    ghost.text:SetText(node.isFile and node.name or TSM.FormatGroup(node.path))
    ghost:Show()
    updater:Show()
    -- (a top-level group has nowhere higher to go; a file can always leave its group; a tree that only places
    -- groups beside each other has no "Top level" to drop on)
    if node.isFile or (opts.onMoveGroup and TSM.ParentGroup(node.path) ~= "") then
      tree.showTopLevelRow = true
      tree:Refresh()
    end
  end

  function tree.FinishRowDrag()
    local node = dragged
    if node and node.isView then
      local beside, below = ViewPlaceAt(node)
      EndDrag()
      if beside then UI.PlaceViewRow(node, beside, below) end
      return
    end
    local target, index, along
    if node then target, index, along = DropTargetAtCursor() end
    local beside, below = PlaceAt(node or {}, target, index, along)
    EndDrag()
    if beside then
      Core.SafeCall(module, "moving a TSM group among the ones beside it", opts.onPlaceGroup, node.path, beside, below)
      return
    end
    if beside == false or not (node and target and CanDrop(node, target)) then return end
    if node.isFile then
      Core.SafeCall(module, "moving an item to a group", opts.onMoveFile, node, target)
    else
      Core.SafeCall(module, opts.context or "moving a TSM group", opts.onMoveGroup, node.path, target)
    end
  end
end
