-- RoboToolsCore, front end: a group tree's rows (part of UI/GroupTree.lua, split off for room): each row's button, its
-- switch (an eye, or a checkbox on a settings page), its columns, its right-click menu and its dev tooltip lines.
-- Every function here takes the tree it works on; the tree keeps the options it was made with in tree.opts.

local _, ns = ...
local Core = ns.Core
local TSM, Theme = Core.TSM, Core.Theme
local UI, Tooltip = Core.UI, Core.Tooltip
local SIZE = Theme.SIZE

local ROW_HEIGHT = SIZE.tsmRow
local TREE_TOGGLE_GAP = 4 -- the switch column to the tree right of it
local TREE_INDENT, TREE_EXPANDER_WIDTH = 13, 16 -- TSM's GroupTree
local TREE_EDGE = 4 -- a top-level row's caret to the tree's left edge
local TREE_TSM_TAG = "TSM" -- the tag on a TSM group's row in a tree that also shows other folders
local TREE_FILE_ICON = 16 -- a file row's item icon
-- opts.columns: right to left, the sync mark, Items and the Group Type icon (their widths, the icon's size and the gap
-- between), and the heading line. There is no Do Not Sell column: the type icon's hover says it.
local COL_SYNC, COL_ITEMS, COL_KIND, KIND_ICON, COL_GAP = 16, 34, 56, 14, 2
local COLUMNS_WIDTH = COL_SYNC + COL_ITEMS + COL_KIND + 3 * COL_GAP
UI.GROUP_TREE_EDGE = TREE_EDGE -- (UI/GroupTree.lua lines its note up with the rows)
-- The eye's words by state: the row menu's entry, and a switch tip's title by state (a module's titleFor)
UI.SHOW_IN_BAGS, UI.HIDE_IN_BAGS = "Show in bags", "Hide in bags"

-- Puts a column's text (or the sync mark, or the type icon's frame) on a row or the heading line, right to left from
-- its right edge
local function PlaceColumns(frame, count, sync, kind)
  kind:SetWidth(COL_KIND)
  if kind.SetJustifyH then kind:SetJustifyH("CENTER") end
  kind:SetPoint("RIGHT", frame, "RIGHT", -(3 * COL_GAP + COL_SYNC + COL_ITEMS), 0)
  sync:SetPoint("RIGHT", frame, "RIGHT", -COL_GAP, 0)
  count:SetPoint("RIGHT", frame, "RIGHT", -(2 * COL_GAP + COL_SYNC), 0)
  count:SetWidth(COL_ITEMS)
  count:SetJustifyH("RIGHT")
end

-- (the group type icon and the "(RT)" tag are UI/GroupMarks.lua's: RT Bags' box headings show them too)

-- ============================================================================
-- The switch on each row: opts.groupToggle's. A table is the module's own (UI.SetGroupToggle's shape), true is the
-- one a module offers (UI.groupToggle). opts.toggleStyle = "checkbox" draws it as a checkbox instead of the eye.
-- ============================================================================

local function IsCheckbox(tree)
  return tree.opts.toggleStyle == "checkbox"
end

local function ToggleSize(tree)
  return IsCheckbox(tree) and UI.CHECKBOX_SIZE or UI.EYE_SIZE
end

-- The switch the rows show: the tree's own, else the one a module offers, else none
local function GroupToggle(tree)
  local offered = tree.opts.groupToggle
  if type(offered) == "table" then return offered end
  return offered and UI.groupToggle or nil
end

-- The room the switch column takes on the left (none while there's no switch)
local function ToggleRoom(tree)
  return GroupToggle(tree) and (ToggleSize(tree) + TREE_TOGGLE_GAP) or 0
end

-- Where a row's name starts at depth 0 (the heading line's Name sits over it)
local function NameLeft(tree)
  return TREE_EDGE + ToggleRoom(tree) + TREE_EXPANDER_WIDTH + 2
end

-- Whether a group's switch is on (nil while there's no switch)
local function GroupEyeOn(tree, path)
  local toggle = GroupToggle(tree)
  if not toggle then return nil end
  return Core.SafeCall(toggle.module, "checking a group's switch", toggle.isOn, path) and true or false
end

-- Flips a group's switch (it takes the groups under it along when the module offers that: setBranch)
local function FlipGroupEye(tree, path)
  local toggle = GroupToggle(tree)
  if not toggle then return end
  local flip = toggle.setBranch or toggle.set
  Core.SafeCall(toggle.module, toggle.title or "switching a group", flip, path, not GroupEyeOn(tree, path))
  tree:Refresh()
end

-- The switch's tip: its title (the module's titleFor by the switch's state, else its title), and what it does for
-- this group (its tipFor, else its tip); a view row's says what a view is. Gives the title, the lines under it, and
-- the module that offers the switch.
local function ToggleTip(tree, node)
  if node.isView then return UI.ViewTip(node) end
  local toggle = GroupToggle(tree)
  if not toggle then return nil, {}, nil end
  local tip = toggle.tipFor and Core.SafeCall(toggle.module, "explaining a group's switch", toggle.tipFor, node.path)
  if type(tip) ~= "string" or tip == "" then tip = toggle.tip end
  local title = toggle.titleFor and Core.SafeCall(toggle.module, "explaining a group's switch", toggle.titleFor,
    node.path, GroupEyeOn(tree, node.path))
  if type(title) ~= "string" or title == "" then title = toggle.title end
  return title, { tip }, toggle.module
end

local function AddToggleTip(tree, toggleButton)
  UI.AddTip(toggleButton, {
    lines = function(tooltip, self)
      if not self.row.node then return end
      local title, lines = ToggleTip(tree, self.row.node)
      if title and title ~= "" then tooltip:AddLine(title, Theme.Color("accent")) end
      for _, line in ipairs(lines) do Tooltip.AddWrapped(tooltip, line) end
    end,
    module = function(self)
      local node = self.row.node
      if node and node.isView then return select(3, UI.ViewTip(node)) end
      local toggle = GroupToggle(tree)
      return toggle and toggle.module or tree.opts.module
    end,
    context = "explaining a group's switch",
  })
end

-- A click on a row's switch. A checkbox flips its own mark before OnClick: the setting follows the mark, and a mark
-- that already matches it changes nothing. An eye flips the setting.
local function OnToggleClick(tree, button)
  local node = button.row.node
  local isOn
  if node.isView then isOn = UI.ViewRowOn(node) else isOn = GroupEyeOn(tree, node.path) end
  if IsCheckbox(tree) and (button:GetChecked() and true or false) == isOn then return tree:Refresh() end
  if node.isView then
    UI.FlipViewRow(node)
    tree:Refresh()
  else
    FlipGroupEye(tree, node.path)
  end
end

-- Gives a row its switch: an eye (lit while the group is shown, dim while it isn't) or a checkbox; a click flips it
local function AddToggle(tree, row)
  local module, isCheckbox, toggleSize = tree.opts.module, IsCheckbox(tree), ToggleSize(tree)
  if isCheckbox then
    row.toggle = UI.Checkbox(row, toggleSize, module)
  else
    row.toggle = CreateFrame("Button", nil, row)
    row.toggle:SetSize(toggleSize, toggleSize)
    row.toggle.icon = row.toggle:CreateTexture(nil, "ARTWORK")
    row.toggle.icon:SetPoint("CENTER")
  end
  row.toggle:SetPoint("LEFT", row, "LEFT", TREE_EDGE, 0) -- (one column on the far left, at every depth)
  row.toggle.row = row
  local what = isCheckbox and "Checkbox" or "Eye" -- (the dev tooltip's words for the switch)
  UI.AddDevInfo(row.toggle, "group " .. what:lower(), module, function(self)
    local node = self.row.node
    local toggle = GroupToggle(tree)
    local owner = toggle and type(toggle.module) == "table" and toggle.module.title or "none offers one"
    return {
      { "Group path", node and node.path or "none" },
      { what .. " on", node and tostring(GroupEyeOn(tree, node.path)) or "unknown" },
      { what .. " offered by", owner },
    }
  end, "Group " .. what:lower())
  row.toggle:SetScript("OnClick", Core.Guard(module, "switching a group", function(self)
    OnToggleClick(tree, self)
  end))
  AddToggleTip(tree, row.toggle)
end

-- Paints a row's switch on or off
local function PaintToggle(tree, row, isOn)
  if IsCheckbox(tree) then row.toggle:SetChecked(isOn) else UI.PaintEye(row.toggle.icon, isOn) end
end

-- The switch on a row: shown or not, and on or off
local function PaintRowToggle(tree, row, node)
  local toggle = GroupToggle(tree)
  local hasEye = toggle ~= nil and not node.isTopLevel and not node.isFile
  -- (no switch on a box that's always shown, as a view or as its group)
  if hasEye and node.isView then hasEye = not node.fixed end
  if hasEye and not node.isView and toggle.hasEye then
    hasEye = Core.SafeCall(toggle.module, "checking a group's switch", toggle.hasEye, node.path) ~= false
  end
  row.toggle:SetShown(hasEye)
  if hasEye and node.isView then
    PaintToggle(tree, row, UI.ViewRowOn(node))
  elseif hasEye then
    PaintToggle(tree, row, Core.SafeCall(toggle.module, "checking a group's switch", toggle.isOn, node.path) and true
      or false)
  end
end

-- ============================================================================
-- Picking, dropping an item, and the right-click menus
-- ============================================================================

local function Pick(tree, path)
  local opts = tree.opts
  if not opts.onPick then return end -- (a tree that only shows its groups: a click picks nothing)
  Core.SafeCall(opts.module, opts.context or "picking a TSM group", opts.onPick, path)
end

-- An item held on the cursor lands on a group's row: it goes back to its bag slot, and opts.onDrop hears
-- which item and which group. Returns whether there was an item to drop.
local function Drop(tree, path)
  local opts = tree.opts
  local link = opts.onDrop and Core.Item.CursorLink()
  if not link then return false end
  Core.Item.ClearCursor()
  Core.SafeCall(opts.module, "dropping an item on a TSM group", opts.onDrop, path, link)
  return true
end

-- Opens a row's menu; the row stays lit until it shuts
local function OpenMenuOn(tree, row, entries, context)
  if #entries == 0 then return end
  row.menuOpen = true
  UI.SetHover(row, true)
  UI.OpenMenu(row, entries, tree.opts.module, context, function()
    row.menuOpen = nil
    UI.SetHover(row, row.IsMouseOver ~= nil and row:IsMouseOver() == true)
  end)
end

-- A right-click on a group's row: the module's own entries (opts.rowMenu), its switch in words (Hide / Show), and
-- TSM's Groups page (unless opts.tsmEntry is false)
local function OpenRowMenu(tree, row)
  local opts, path = tree.opts, row.node.path
  local isOn = GroupEyeOn(tree, path)
  local toggle = GroupToggle(tree)
  if isOn ~= nil and toggle and toggle.hasEye
      and Core.SafeCall(toggle.module, "checking a group's switch", toggle.hasEye, path) == false then
    isOn = nil -- (a group with no switch: no Hide / Show in bags either)
  end
  local eyeEntry = isOn ~= nil and { label = isOn and UI.HIDE_IN_BAGS or UI.SHOW_IN_BAGS,
    onPick = function() FlipGroupEye(tree, path) end } or nil
  local entries, eyePlaced = {}, false
  local own = opts.rowMenu and Core.SafeCall(opts.module, "building a group's menu", opts.rowMenu, path)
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
  OpenMenuOn(tree, row, entries, "using a group's menu")
end

-- A right-click on a file's row: opts.fileMenu's entries
local function OpenFileMenu(tree, row)
  local opts = tree.opts
  local entries = opts.fileMenu and Core.SafeCall(opts.module, "building an item's menu", opts.fileMenu, row.node)
  OpenMenuOn(tree, row, type(entries) == "table" and entries or {}, "using an item's menu")
end

-- A right-click on the list's empty room: opts.emptyMenu's entries (New group at the top level, ...)
local function OpenEmptyMenu(tree, anchor)
  local opts = tree.opts
  if not opts.emptyMenu then return end
  local entries = Core.SafeCall(opts.module, "building the group list's menu", opts.emptyMenu)
  if type(entries) == "table" and #entries > 0 then
    UI.OpenMenu(anchor, entries, opts.module, "using the group list's menu")
  end
end

-- A click on a row. With an item in hand it drops it here; any other left click picks the group or the file; a
-- right-click opens its menu.
local function OnRowClick(tree, row, mouseButton)
  local opts, node = tree.opts, row.node
  if node.isTopLevel or node.isView then return end -- (the drag's "Top level" row and a view aren't groups)
  if mouseButton == "RightButton" then
    if node.isFile then OpenFileMenu(tree, row) else OpenRowMenu(tree, row) end
  elseif not Drop(tree, node.path) then
    if not node.isFile then
      Pick(tree, node.path)
    elseif opts.onPickFile then
      Core.SafeCall(opts.module, "picking an item in a group", opts.onPickFile, node)
    end
  end
end

-- ============================================================================
-- Making a row
-- ============================================================================

-- The row's dev tooltip lines
local function RowFields(tree, row)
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
  -- (a tree with columns: what the Items column and the sync mark add up, the group alone and its whole branch)
  if node.itemCount then
    fields[#fields + 1] = { "Items", ("%d (%d its own)"):format(node.itemCount, node.ownItemCount or 0) }
    fields[#fields + 1] = { "Synced", ("%s (its own: %s)"):format(tostring(node.synced), tostring(node.ownSynced)) }
  end
  local own = tree.opts.rowFields and not node.isTopLevel and tree.opts.rowFields(node.path)
  if type(own) == "table" then
    for _, field in ipairs(own) do fields[#fields + 1] = field end
  end
  return fields
end

-- A row's columns (opts.columns): Items, the sync mark and the Group Type icon
local function AddColumns(tree, row)
  row.count = Theme.Text(row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "number")
  row.sync = row:CreateTexture(nil, "ARTWORK")
  -- (the type icon sits in a frame of its own for its hover; clicks, drops and the row's hover go on to the row)
  row.kind = CreateFrame("Frame", nil, row)
  row.kind:SetHeight(ROW_HEIGHT)
  row.kind:SetScript("OnReceiveDrag", function()
    local onDrop = row:GetScript("OnReceiveDrag")
    if onDrop then onDrop(row) end
  end)
  row.kind.icon = row.kind:CreateTexture(nil, "ARTWORK")
  row.kind.icon:SetSize(KIND_ICON, KIND_ICON)
  row.kind.icon:SetPoint("CENTER")
  UI.AddGroupTypeTip(row.kind, tree.opts.module)
  UI.PassMouseThrough(row.kind) -- (last: a row made in combat keeps the mouse off its icon until combat ends)
  PlaceColumns(row, row.count, row.sync, row.kind)
end

-- A row's clicks, hover, drops and drags, and its caret's click
local function AddRowScripts(tree, row)
  local module = tree.opts.module
  row:SetScript("OnEnter", function(self) UI.SetHover(self, true) end)
  row:SetScript("OnLeave", function(self) UI.SetHover(self, self.menuOpen or false) end)
  row:SetScript("OnClick", Core.Guard(module, "clicking a group", function(self, mouseButton)
    OnRowClick(tree, self, mouseButton)
  end))
  row:SetScript("OnReceiveDrag", function(self)
    if not (self.node.isTopLevel or self.node.isView) then Drop(tree, self.node.path) end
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
end

-- The tree's index-th row button, made the first time it's needed (tree.rowPool keeps it)
local function CreateRow(tree, index)
  local opts = tree.opts
  local module = opts.module
  local row = CreateFrame("Button", nil, tree.child)
  row:SetSize(tree.listWidth, ROW_HEIGHT)
  row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  UI.HoverFill(row)
  row.expander = CreateFrame("Button", nil, row) -- the caret that opens / closes its subgroups
  row.expander:SetSize(TREE_EXPANDER_WIDTH, ROW_HEIGHT)
  row.expander.row = row
  UI.AddDevInfo(row, "group row", module, function(self) return RowFields(tree, self) end,
    function(self) return self.node and self.node.name end)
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
  if opts.columns then AddColumns(tree, row) end
  -- (a dim "TSM" on a TSM group's row, when other folders are shown too)
  row.tag = Theme.Text(row:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  row.tag:SetPoint("RIGHT", row.check, "LEFT", -2, 0)
  row.tag:SetText(TREE_TSM_TAG)
  row.rtTag = UI.RTTag(row, module) -- (on a default RT group: PaintRow places and shows it)
  row.text = Theme.Text(row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
  row.text:SetJustifyH("LEFT")
  row.text:SetWordWrap(false)
  AddRowScripts(tree, row)
  -- (the name's hover: only a default RT group has one, "Default RT Item Group" and what opts.nameTip says of it,
  -- under its full name when that is cut, since this tip keeps the reveal away; then it sits over the cut name, where
  -- the dots are. On any other row, a name cut to fit shows in full on a pause. Neither while a row
  -- is dragged over it. On the row itself, so the row's drag and clicks stay its own.)
  UI.AddTip(row, {
    title = function(self)
      if not self.isRTDefault then return nil end
      return UI.IsCut(self.text) and self.text:GetText() or UI.RT_TAG_TIP
    end,
    lines = function(tooltip, self)
      if not self.isRTDefault then return end
      if UI.IsCut(self.text) then tooltip:AddLine(UI.RT_TAG_TIP, Theme.Color("text")) end
      local line = opts.nameTip and Core.SafeCall(module, "explaining a default RT group", opts.nameTip, self.node)
      if type(line) == "string" and line ~= "" then Tooltip.AddWrapped(tooltip, line) end -- (a view's too)
    end,
    over = function(self) if self.isRTDefault and UI.IsCut(self.text) then return self.text end end,
    reveals = row.text, when = function() return not tree.dragged end,
    module = module, context = "showing a group's name" })
  if opts.groupToggle then AddToggle(tree, row) end
  tree.rowPool[index] = row
  return row
end

-- ============================================================================
-- Drawing a row
-- ============================================================================

-- A row's columns (opts.columns): the Group Type icon, Items and the sync mark (both for the group's whole
-- branch); none on the "Top level" row. An item's row shows only a kept kind's icon or the X (a ? on every item
-- would only be noise). A view row (a box whose group TSM hasn't got) shows the Group Type its offer gives it and
-- its sync mark, gray: out of sync until a resync makes it; one that never gets a group (No Suggestion) no sync mark
local function PaintColumns(row, node)
  local shown = not (node.isTopLevel or node.isView)
  row.count:SetShown(shown and not node.isFile)
  row.sync:SetShown(shown or (node.isView == true and not node.noGroup))
  if node.isView then UI.SetIcon(row.sync, "sync", "textDim") end
  local groupType = (shown or node.isView) and node.groupType or nil
  if node.isFile and groupType ~= "dns" and not node.kind then groupType = nil end
  row.kind.groupType, row.kind.isDNS = groupType, node.isDNS == true
  row.kind:SetShown(UI.SetGroupTypeIcon(row.kind.icon, groupType))
  if not shown then return end
  row.count:SetText(tostring(node.itemCount or 0))
  UI.SetIcon(row.sync, "sync", node.synced == false and "textDim" or "positive")
end

-- Draws one row: a group's (caret, switch, name, check) or a file's (icon, name). shown = { node, depth, label }
local function PaintRow(tree, row, shown, searching)
  local opts, node = tree.opts, shown.node
  local isTopLevelRow, isFile = node.isTopLevel, node.isFile
  -- (with the switch column on the left, the tree itself starts right of it)
  local indent = TREE_EDGE + (row.toggle and ToggleRoom(tree) or 0) + shown.depth * TREE_INDENT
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
  if row.toggle then PaintRowToggle(tree, row, node) end
  if row.count then PaintColumns(row, node) end
  -- (with other folders shown too, a TSM group: tagged "TSM". A view row has no tag: it's a normal row, gray, its
  -- sync mark gray until TSM has its group)
  local tagged = tree.mixed and node.isTSM and not isTopLevelRow and not node.isView
  row.tag:SetShown(tagged and true or false)
  row.tag:SetText(TREE_TSM_TAG)
  -- (a default RT group, or a view row, which is one TSM hasn't got yet or never gets (No Suggestion): "(RT)" left of
  -- the TSM tag or the check)
  local rightOf = tagged and row.tag or row.check
  row.isRTDefault = node.isView == true
    or (not (isTopLevelRow or isFile) and Core.DNSGroup.IsDefault(node.path))
  row.rtTag:ClearAllPoints()
  row.rtTag:SetPoint("RIGHT", rightOf, "LEFT", -2, 0)
  row.rtTag:SetShown(row.isRTDefault)
  row.text:ClearAllPoints()
  row.text:SetPoint("LEFT", row, "LEFT", indent + TREE_EXPANDER_WIDTH + 2, 0)
  row.text:SetPoint("RIGHT", row.isRTDefault and row.rtTag or rightOf, "LEFT", -4, 0)
  row.text:SetText(row.isRTDefault and UI.TaggedName(shown.label) or shown.label) -- (the tag says "(RT)" once)
  -- The current group and the groups above it in gold (TSM's accent), the rest in its text color; a file in
  -- gold while it's the one picked
  local role = "text"
  if isTopLevelRow or node.isView then
    role = "dim"
  elseif isFile then
    role = opts.isPickedFile and opts.isPickedFile(node) and "header" or "text"
  elseif TSM.IsUnder(tree.current, node.path) then
    role = "header"
  end
  Theme.Text(row.text, role)
  local checked = not isFile and not node.isView and node.path == tree.current
  if opts.isChecked and not isFile then checked = opts.isChecked(node.path) and true or false end
  row.check:SetShown(checked and not isTopLevelRow)
end

-- The heading line over the list (opts.columns): Name, Group Type, Items and the sync mark. The caller places it.
local function CreateHeading(tree, height)
  local module = tree.opts.module
  local header = CreateFrame("Frame", nil, tree)
  header:SetSize(tree.listWidth, height)
  UI.AddDevInfo(header, "group tree heading", module, nil, "Your groups")
  header.name = Theme.Text(header:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  header.name:SetText("Name")
  header.count = Theme.Text(header:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  header.count:SetText("Items")
  header.sync = header:CreateTexture(nil, "ARTWORK")
  UI.SetIcon(header.sync, "sync", "textDim")
  header.kind = Theme.Text(header:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  header.kind:SetText("Group Type")
  PlaceColumns(header, header.count, header.sync, header.kind)
  UI.AddTip(header, { title = "Your groups", module = module,
    text = "Group Type: what the group is for. Point at its icon for the name, and " ..
    "whether it's Do Not Sell. Items: the items in the group and its subgroups. The circle arrow is " ..
    "green while TSM has the group and its subgroups as shown, gray while a change in it waits for Sync." })
  return header
end

-- Gives a UI.GroupTree its rows: tree.RowButton(index), tree.PaintRow(row, shown, searching), tree.Pick(path),
-- tree.NameLeft() (where a row's name starts at depth 0, for the heading line), tree.OpenEmptyMenu(anchor), and with
-- opts.columns its heading line (tree.header, height headerHeight, placed by the caller). Reads tree.opts.
---@param tree Frame a UI.GroupTree, its opts set
---@param headerHeight number
function UI.AddGroupTreeRows(tree, headerHeight)
  local opts = tree.opts
  if opts.columns then tree.header = CreateHeading(tree, headerHeight) end
  function tree.NameLeft() return NameLeft(tree) end
  function tree.Pick(path) Pick(tree, path) end
  function tree.OpenEmptyMenu(anchor) OpenEmptyMenu(tree, anchor) end
  function tree.RowButton(index) return tree.rowPool[index] or CreateRow(tree, index) end
  function tree.PaintRow(row, shown, searching) PaintRow(tree, row, shown, searching) end
  -- (a switch changed somewhere else, like the Group Picker's eye for the RT Bags page: this tree shows it too)
  if opts.groupToggle then
    UI.OnGroupToggleChanged(function()
      if tree:IsShown() and tree.nodes then tree:Refresh() end
    end)
  end
end
