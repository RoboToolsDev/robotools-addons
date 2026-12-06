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

-- Lets a UI.GroupTree's rows be dragged: a group's row when opts.onMoveGroup(from, toParent) is given, a file's row
-- (an item in a group) when opts.onMoveFile(node, toPath) is. A ghost with the name follows the cursor, the group it
-- would land in is lit, and a "Top level" row tops the list for as long as the drag lasts (not for a group that's
-- top level already): a group dropped there goes to the top level, a file out of every group (toParent / toPath
-- = ""). opts.canMoveGroup(from, toParent) says whether a place will do; a group never goes inside itself or where it
-- already is, a file never where it already is. Gives the tree StartRowDrag(row), FinishRowDrag(), ghost,
-- dropHighlight, dropHighlightFrame and dragUpdater; tree.showTopLevelRow is set while the "Top level" row is wanted.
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
  tree.ghost, tree.dropHighlight, tree.dropHighlightFrame = ghost, highlight, highlightFrame

  local function CanDrop(node, target)
    if node.isFile then return opts.onMoveFile ~= nil and target ~= node.path end
    local from = node.path
    if target == from or target:sub(1, #from + 1) == from .. TSM.GROUP_SEPARATOR then return false end
    if target == TSM.ParentGroup(from) then return false end
    if not opts.canMoveGroup then return true end
    return Core.SafeCall(module, "checking where a group can go", opts.canMoveGroup, from, target) and true or false
  end

  -- The place under the cursor a row can be dropped: a group's path over its row (and which row), "" over the
  -- "Top level" row, nil anywhere else (a file's row included)
  local function DropTargetAtCursor()
    local top, scale = tree.child:GetTop(), tree.child:GetEffectiveScale()
    if not (GetCursorPosition and type(top) == "number" and type(scale) == "number" and scale > 0) then
      return nil
    end
    local _, cursorY = GetCursorPosition()
    if type(cursorY) ~= "number" or not tree.scroll:IsMouseOver() then return nil end
    local index = math.floor((top - cursorY / scale) / rowHeight) + 1
    local shown = tree.rows[index]
    if not shown or shown.node.isFile then return nil end
    return shown.node.path, index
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
    local target, index = DropTargetAtCursor()
    if target and index and CanDrop(dragged, target) and tree.rowPool[index] then
      highlight:ClearAllPoints()
      highlight:SetAllPoints(tree.rowPool[index])
      highlight:Show()
    else
      highlight:Hide()
    end
  end))

  local function EndDrag()
    local hadTopLevelRow = tree.showTopLevelRow
    dragged, tree.showTopLevelRow = nil, nil
    ghost:Hide()
    highlight:Hide()
    updater:Hide()
    if hadTopLevelRow then tree:Refresh() end -- (the "Top level" row goes)
  end
  tree:HookScript("OnHide", EndDrag)

  ---@param row Button the dragged row
  function tree.StartRowDrag(row)
    local node = row.node
    -- (the "Top level" row is no group, and an item in hand is dropped, not dragged)
    if dragged or not node or node.isTopLevel or Core.Item.CursorLink() then return end
    if not (node.isFile and opts.onMoveFile or not node.isFile and opts.onMoveGroup) then return end
    dragged = node
    ghost.text:SetText(node.isFile and node.name or TSM.FormatGroup(node.path))
    ghost:Show()
    updater:Show()
    -- (a top-level group has nowhere higher to go; a file can always leave its group)
    if node.isFile or TSM.ParentGroup(node.path) ~= "" then
      tree.showTopLevelRow = true
      tree:Refresh()
    end
  end

  function tree.FinishRowDrag()
    local node = dragged
    local target = node and DropTargetAtCursor()
    EndDrag()
    if not (node and target and CanDrop(node, target)) then return end
    if node.isFile then
      Core.SafeCall(module, "moving an item to a group", opts.onMoveFile, node, target)
    else
      Core.SafeCall(module, opts.context or "moving a TSM group", opts.onMoveGroup, node.path, target)
    end
  end
end
