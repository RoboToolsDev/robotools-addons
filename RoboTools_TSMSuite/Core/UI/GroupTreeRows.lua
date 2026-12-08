-- RoboToolsCore, front end: a group tree's rows (part of UI/GroupTree.lua, split off for room): each row's button, its
-- switch (an eye, or a checkbox on a settings page), its columns, its right-click menu and its dev tooltip lines.

local _, ns = ...
local Core = ns.Core
local TSM, Theme = Core.TSM, Core.Theme
local UI, Tooltip = Core.UI, Core.Tooltip
local SIZE = Theme.SIZE

local TREE_TOGGLE_GAP = 4 -- the switch column to the tree right of it
local TREE_INDENT, TREE_EXPANDER_WIDTH = 13, 16 -- TSM's GroupTree
local TREE_EDGE = 4 -- a top-level row's caret to the tree's left edge
local TREE_TSM_TAG = "TSM" -- the tag on a TSM group's row in a tree that also shows other folders
local TREE_FILE_ICON = 16 -- a file row's item icon
-- opts.columns: right to left, the sync mark, Items, DNS and the kind (their widths and the gap between), and the
-- heading line
local COL_SYNC, COL_ITEMS, COL_DNS, COL_KIND, COL_GAP = 16, 34, 28, 14, 2
local COLUMNS_WIDTH = COL_SYNC + COL_ITEMS + COL_DNS + COL_KIND + 4 * COL_GAP
UI.GROUP_TREE_EDGE = TREE_EDGE -- (UI/GroupTree.lua lines its note up with the rows)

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

-- Gives a UI.GroupTree its rows: tree.RowButton(index), tree.PaintRow(row, shown, searching), tree.Pick(path),
-- tree.NameLeft() (where a row's name starts at depth 0, for the heading line), tree.OpenEmptyMenu(anchor), and with
-- opts.columns its heading line (tree.header, height headerHeight, placed by the caller). The switch on each row is
-- opts.groupToggle's: a table is the module's own (UI.SetGroupToggle's shape), true is the one a module offers
-- (UI.groupToggle). opts.toggleStyle = "checkbox" draws it as a checkbox instead of the eye.
---@param tree Frame
---@param opts table the tree's own
---@param headerHeight number
function UI.AddGroupTreeRows(tree, opts, headerHeight)
  local module, rowHeight = opts.module, SIZE.tsmRow
  local isCheckbox = opts.toggleStyle == "checkbox"
  local toggleSize = isCheckbox and UI.CHECKBOX_SIZE or UI.EYE_SIZE

  -- The switch the rows show: the tree's own, else the one a module offers, else none
  local function Toggle()
    if type(opts.groupToggle) == "table" then return opts.groupToggle end
    return opts.groupToggle and UI.groupToggle or nil
  end
  -- The room the switch column takes on the left (none while there's no switch)
  local function ToggleRoom()
    return Toggle() and (toggleSize + TREE_TOGGLE_GAP) or 0
  end
  function tree.NameLeft()
    return TREE_EDGE + ToggleRoom() + TREE_EXPANDER_WIDTH + 2
  end

  if opts.columns then
    local header = CreateFrame("Frame", nil, tree)
    header:SetSize(tree.listWidth, headerHeight)
    UI.AddDevInfo(header, "group tree heading", module, nil, "Your groups")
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

  function tree.Pick(path)
    if not opts.onPick then return end -- (a tree that only shows its groups: a click picks nothing)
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

  -- Whether a group's switch is on (nil while there's no switch)
  local function GroupEyeOn(path)
    local toggle = Toggle()
    if not toggle then return nil end
    return Core.SafeCall(toggle.module, "checking a group's switch", toggle.isOn, path) and true or false
  end

  -- Flips a group's switch (it takes the groups under it along when the module offers that: setBranch)
  local function FlipGroupEye(path)
    local toggle = Toggle()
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

  -- A right-click on a group's row: the module's own entries (opts.rowMenu), its switch in words (Hide / Show), and
  -- TSM's Groups page (unless opts.tsmEntry is false)
  local function OpenRowMenu(row)
    local path = row.node.path
    local isOn = GroupEyeOn(path)
    local toggle = Toggle()
    if isOn ~= nil and toggle and toggle.hasEye
        and Core.SafeCall(toggle.module, "checking a group's switch", toggle.hasEye, path) == false then
      isOn = nil -- (a group with no switch: no Hide / Show in bags either)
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
  function tree.OpenEmptyMenu(anchor)
    if not opts.emptyMenu then return end
    local entries = Core.SafeCall(module, "building the group list's menu", opts.emptyMenu)
    if type(entries) == "table" and #entries > 0 then
      UI.OpenMenu(anchor, entries, module, "using the group list's menu")
    end
  end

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

  -- The switch's tooltip: its title, and what it does for this group (the module's tipFor, else its tip)
  local function ShowToggleTip(owner, node)
    local toggle = Toggle()
    if node.isView then return UI.ShowViewTip(owner, node) end
    if not toggle then return end
    local tip = toggle.tipFor and Core.SafeCall(toggle.module, "explaining a group's switch", toggle.tipFor, node.path)
    if type(tip) ~= "string" or tip == "" then tip = toggle.tip end
    Tooltip.Show(owner, function(tooltip)
      tooltip:AddLine(toggle.title or "", Theme.Color("accent"))
      if tip then Tooltip.AddWrapped(tooltip, tip) end
    end, { module = toggle.module })
  end

  -- The switch: an eye (lit while the group is shown, dim while it isn't) or a checkbox; a click flips it
  local function AddToggle(row)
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
      local toggle = Toggle()
      local owner = toggle and type(toggle.module) == "table" and toggle.module.title or "none offers one"
      return {
        { "Group path", node and node.path or "none" },
        { what .. " on", node and tostring(GroupEyeOn(node.path)) or "unknown" },
        { what .. " offered by", owner },
      }
    end, "Group " .. what:lower())
    -- (a checkbox flips its own mark before OnClick: the setting follows the mark, and a mark that already matches it
    -- changes nothing; an eye flips the setting)
    row.toggle:SetScript("OnClick", Core.Guard(module, "switching a group", function(self)
      local node = self.row.node
      local isOn
      if node.isView then isOn = UI.ViewRowOn(node) else isOn = GroupEyeOn(node.path) end
      if isCheckbox and (self:GetChecked() and true or false) == isOn then return tree:Refresh() end
      if node.isView then UI.FlipViewRow(node) tree:Refresh() else FlipGroupEye(node.path) end
    end))
    row.toggle:SetScript("OnEnter", function(self) ShowToggleTip(self, self.row.node) end)
    row.toggle:SetScript("OnLeave", function() Tooltip.Hide() end)
  end

  -- Paints the switch on or off
  local function PaintToggle(row, isOn)
    if isCheckbox then row.toggle:SetChecked(isOn) else UI.PaintEye(row.toggle.icon, isOn) end
  end

  -- The index-th row button, made the first time it's needed and reused after
  function tree.RowButton(index)
    local row = tree.rowPool[index]
    if row then return row end
    row = CreateFrame("Button", nil, tree.child)
    row:SetSize(tree.listWidth, rowHeight)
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
          tree.Pick(node.path)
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
    if opts.groupToggle then AddToggle(row) end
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

  -- The switch on a row: shown or not, and on or off
  local function PaintRowToggle(row, node)
    local toggle = Toggle()
    local hasEye = toggle ~= nil and not node.isTopLevel and not node.isFile
    -- (no switch on a box that's always shown, as a view or as its group)
    if hasEye and node.isView then hasEye = not node.fixed end
    if hasEye and not node.isView and toggle.hasEye then
      hasEye = Core.SafeCall(toggle.module, "checking a group's switch", toggle.hasEye, node.path) ~= false
    end
    row.toggle:SetShown(hasEye)
    if hasEye and node.isView then
      PaintToggle(row, UI.ViewRowOn(node))
    elseif hasEye then
      PaintToggle(row, Core.SafeCall(toggle.module, "checking a group's switch", toggle.isOn, node.path) and true
        or false)
    end
  end

  -- Draws one row: a group's (caret, switch, name, check) or a file's (icon, name)
  function tree.PaintRow(row, shown, searching)
    local node = shown.node
    local isTopLevelRow, isFile = node.isTopLevel, node.isFile
    -- (with the switch column on the left, the tree itself starts right of it)
    local indent = TREE_EDGE + (row.toggle and ToggleRoom() or 0) + shown.depth * TREE_INDENT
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
    if row.toggle then PaintRowToggle(row, node) end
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

  -- (a switch changed somewhere else, like the Group Picker's eye for the RT Bags page: this tree shows it too)
  if opts.groupToggle then
    UI.OnGroupToggleChanged(function()
      if tree:IsShown() and tree.nodes then tree:Refresh() end
    end)
  end
end
