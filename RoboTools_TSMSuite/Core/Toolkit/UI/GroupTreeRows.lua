-- A group tree's rows: each one's button, switch, columns, right-click menu and dev tooltip lines

local _, ns = ...
local Core = ns.Core
local Theme = Core.Theme
local UI, Tooltip = Core.UI, Core.Tooltip
local SIZE = Theme.SIZE

local ROW_HEIGHT = SIZE.tsmRow
local TREE_TOGGLE_GAP = 4 -- from the switch to the tree
local TREE_INDENT, TREE_EXPANDER_WIDTH = 13, 16 -- as TSM's GroupTree
local TREE_EDGE = 4 -- from a top-level row's caret to the tree's left edge
local TREE_TSM_TAG = "TSM" -- on a TSM group's row, in a tree that also shows other folders
local TREE_FILE_ICON = 16 -- an item's icon
-- The columns, right to left, with the Type mark's size and the gap. They're narrow, so the names show
local COL_SYNC, COL_TYPE, TYPE_ICON, COL_GAP = 16, 30, 14, 2
local COLUMNS_WIDTH = COL_SYNC + COL_TYPE + 2 * COL_GAP
local SYNC_MARK_TIP = "Green: synced with TSM. Gray: waiting for Sync."
UI.GROUP_TREE_EDGE = TREE_EDGE -- lines the tree's note up with the rows
-- The eye's words, in a group's menu and a switch tip's title
UI.SHOW_IN_BAGS, UI.HIDE_IN_BAGS = "Show in bags", "Hide in bags"

--- Place the sync and Type columns at the right end of a row or the heading line
local function PlaceColumns(frame, sync, sellMark)
  sellMark:SetWidth(COL_TYPE)
  if sellMark.SetJustifyH then
    sellMark:SetJustifyH("CENTER")
  end

  sellMark:SetPoint("RIGHT", frame, "RIGHT", -(2 * COL_GAP + COL_SYNC), 0)
  sync:SetPoint("RIGHT", frame, "RIGHT", -COL_GAP, 0)
end

--- The switch on each row

local function IsCheckbox(tree)
  return tree.options.toggleStyle == "checkbox"
end

local function GetToggleSize(tree)
  return IsCheckbox(tree) and UI.CHECKBOX_SIZE or UI.EYE_SIZE
end

--- Get the tree's own switch, else the one a module offers
local function GetGroupToggle(tree)
  local offeredToggle = tree.options.groupToggle
  if type(offeredToggle) == "table" then
    return offeredToggle
  end
  return offeredToggle and UI.groupToggle or nil
end

--- Get the room the switch column takes on the left
local function GetToggleRoom(tree)
  return GetGroupToggle(tree) and (GetToggleSize(tree) + TREE_TOGGLE_GAP) or 0
end

--- Get where a top-level row's name starts
local function GetNameLeft(tree)
  return TREE_EDGE + GetToggleRoom(tree) + TREE_EXPANDER_WIDTH + 2
end

--- Check if a group's switch is on, nil when there's no switch
local function IsGroupEyeOn(tree, path)
  local toggle = GetGroupToggle(tree)
  if not toggle then
    return nil
  end
  return Core.RunSafely(toggle.module, "checking a group's switch", toggle.isOn, path) and true or false
end

--- Flip a group's switch, and the ones under it when the module offers setBranch
local function FlipGroupEye(tree, path)
  local toggle = GetGroupToggle(tree)
  if not toggle then
    return
  end

  local flip = toggle.setBranch or toggle.set
  Core.RunSafely(toggle.module, toggle.title or "switching a group", flip, path, not IsGroupEyeOn(tree, path))
  tree:Refresh()
end

--- Get a row's switch tip: its title, its lines and the module it's from
local function GetToggleTip(tree, node)
  if node.isView then
    return UI.GetViewTip(node)
  end

  local toggle = GetGroupToggle(tree)
  if not toggle then
    return nil, {}, nil
  end

  local tip = toggle.tipFor and Core.RunSafely(toggle.module, "explaining a group's switch", toggle.tipFor, node.path)
  if type(tip) ~= "string" or tip == "" then
    tip = toggle.tip
  end

  local title = toggle.titleFor
    and Core.RunSafely(
      toggle.module,
      "explaining a group's switch",
      toggle.titleFor,
      node.path,
      IsGroupEyeOn(tree, node.path)
    )
  if type(title) ~= "string" or title == "" then
    title = toggle.title
  end

  return title, { tip }, toggle.module
end

local function AddToggleTip(tree, toggleButton)
  UI.AddTip(toggleButton, {
    lines = function(tooltip, self)
      if not self.row.node then
        return
      end

      local title, lines = GetToggleTip(tree, self.row.node)
      if title and title ~= "" then
        tooltip:AddLine(title, Theme.GetColor("accent"))
      end

      for _, line in ipairs(lines) do Tooltip.AddWrapped(tooltip, line) end
    end,
    module = function(self)
      local node = self.row.node
      if node and node.isView then
        return select(3, UI.GetViewTip(node))
      end

      local toggle = GetGroupToggle(tree)
      return toggle and toggle.module or tree.options.module
    end,
    context = "explaining a group's switch",
  })
end

--- Handle a click on a switch. A checkbox has flipped its mark already, so the setting follows the mark
local function OnToggleClick(tree, button)
  local node = button.row.node
  local isOn
  if node.isView then
    isOn = UI.IsViewRowOn(node)
  else
    isOn = IsGroupEyeOn(tree, node.path)
  end

  if IsCheckbox(tree) and (button:GetChecked() and true or false) == isOn then
    return tree:Refresh()
  end

  if node.isView then
    UI.FlipViewRow(node)
    tree:Refresh()
  else
    FlipGroupEye(tree, node.path)
  end
end

--- Add a row's switch, an eye or a checkbox
local function AddToggle(tree, row)
  local module, isCheckbox, toggleSize = tree.options.module, IsCheckbox(tree), GetToggleSize(tree)
  if isCheckbox then
    row.toggle = UI.CreateCheckbox(row, toggleSize, module)
  else
    row.toggle = CreateFrame("Button", nil, row)
    row.toggle:SetSize(toggleSize, toggleSize)
    row.toggle.icon = row.toggle:CreateTexture(nil, "ARTWORK")
    row.toggle.icon:SetPoint("CENTER")
  end

  row.toggle:SetPoint("LEFT", row, "LEFT", TREE_EDGE, 0) -- one column on the far left, at every depth
  row.toggle.row = row

  local toggleKind = isCheckbox and "Checkbox" or "Eye" -- for the dev tooltip
  UI.AddDevInfo(row.toggle, "group " .. toggleKind:lower(), module, function(self)
    local node = self.row.node
    local toggle = GetGroupToggle(tree)
    local owner = toggle and type(toggle.module) == "table" and toggle.module.title or "none offers one"
    return {
      { "Group path", node and node.path or "none" },
      { toggleKind .. " on", node and tostring(IsGroupEyeOn(tree, node.path)) or "unknown" },
      { toggleKind .. " offered by", owner },
    }
  end, "Group " .. toggleKind:lower())

  row.toggle:SetScript(
    "OnClick",
    Core.Guard(module, "switching a group", function(self)
      OnToggleClick(tree, self)
    end)
  )
  AddToggleTip(tree, row.toggle)
end

--- Paint a row's switch on or off
local function PaintToggle(tree, row, isOn)
  if IsCheckbox(tree) then
    row.toggle:SetChecked(isOn)
  else
    UI.PaintEye(row.toggle.icon, isOn)
  end
end

--- Show or hide a row's switch, and paint it
local function PaintRowToggle(tree, row, node)
  local toggle = GetGroupToggle(tree)
  local hasEye = toggle ~= nil and not node.isTopLevel and not node.isFile
  -- None on a box that's always shown
  if hasEye and node.isView then
    hasEye = not node.fixed
  end

  if hasEye and not node.isView and toggle.hasEye then
    hasEye = Core.RunSafely(toggle.module, "checking a group's switch", toggle.hasEye, node.path) ~= false
  end

  row.toggle:SetShown(hasEye)
  if hasEye and node.isView then
    PaintToggle(tree, row, UI.IsViewRowOn(node))
  elseif hasEye then
    PaintToggle(
      tree,
      row,
      Core.RunSafely(toggle.module, "checking a group's switch", toggle.isOn, node.path) and true or false
    )
  end
end

--- Picking, dropping an item, and the right-click menus

local function Pick(tree, path)
  local options = tree.options
  -- A tree that only shows its groups
  if not options.onPick then
    return
  end
  Core.RunSafely(options.module, options.context or "picking a TSM group", options.onPick, path)
end

--- Drop the item on the cursor into a group, once it's back in its bag slot. Returns whether there was one
local function Drop(tree, path)
  local options = tree.options
  local link = options.onDrop and Core.Item.GetCursorLink()
  if not link then
    return false
  end

  Core.Item.ClearCursor()
  Core.RunSafely(options.module, "dropping an item on a TSM group", options.onDrop, path, link)
  return true
end

--- Open a row's menu, and keep the row lit until it shuts
local function OpenMenuOn(tree, row, entries, context)
  if #entries == 0 then
    return
  end

  row.menuOpen = true
  UI.SetHover(row, true)
  UI.OpenMenu(row, entries, tree.options.module, context, function()
    row.menuOpen = nil
    UI.SetHover(row, row.IsMouseOver ~= nil and row:IsMouseOver() == true)
  end)
end

--- Open a group's menu: the module's entries, Hide / Show in bags, and TSM's Groups page
local function OpenRowMenu(tree, row)
  local options, path = tree.options, row.node.path
  local isOn = IsGroupEyeOn(tree, path)
  local toggle = GetGroupToggle(tree)
  if
    isOn ~= nil
    and toggle
    and toggle.hasEye
    and Core.RunSafely(toggle.module, "checking a group's switch", toggle.hasEye, path) == false
  then
    isOn = nil -- no switch, so no Hide / Show in bags
  end

  local eyeEntry = isOn ~= nil
      and {
        label = isOn and UI.HIDE_IN_BAGS or UI.SHOW_IN_BAGS,
        onPick = function() FlipGroupEye(tree, path) end,
      }
    or nil

  local entries, eyePlaced = {}, false
  local ownEntries = options.rowMenu
    and Core.RunSafely(options.module, "building a group's menu", options.rowMenu, path)
  for _, entry in ipairs(type(ownEntries) == "table" and ownEntries or {}) do
    if entry.eye then
      eyePlaced = true
      entries[#entries + 1] = eyeEntry
    else
      entries[#entries + 1] = entry
    end
  end

  if not eyePlaced then
    entries[#entries + 1] = eyeEntry
  end

  if options.tsmEntry ~= false then
    entries[#entries + 1] = {
      label = "Open in TSM Groups",
      onPick = function() UI.OpenTSMGroups() end,
    }
  end

  OpenMenuOn(tree, row, entries, "using a group's menu")
end

--- Open an item's menu
local function OpenFileMenu(tree, row)
  local options = tree.options
  local entries = options.fileMenu
    and Core.RunSafely(options.module, "building an item's menu", options.fileMenu, row.node)
  OpenMenuOn(tree, row, type(entries) == "table" and entries or {}, "using an item's menu")
end

--- Open the menu of the list's empty room
local function OpenEmptyMenu(tree, anchor)
  local options = tree.options
  if not options.emptyMenu then
    return
  end

  local entries = Core.RunSafely(options.module, "building the group list's menu", options.emptyMenu)
  if type(entries) == "table" and #entries > 0 then
    UI.OpenMenu(anchor, entries, options.module, "using the group list's menu")
  end
end

--- Handle a click on a row: drop the item on the cursor, else pick the row, or open its menu on a right-click
local function OnRowClick(tree, row, mouseButton)
  local options, node = tree.options, row.node
  -- The player found the glowing row, with a right-click on it or a click on the item itself
  if tree.glowIndex == row.rowIndex and (mouseButton == "RightButton" or node.isFile) then
    tree:StopLocating()
  end

  -- "Top level" and the views aren't groups
  if node.isTopLevel or node.isView then
    return
  end

  if mouseButton == "RightButton" then
    if node.isFile then
      OpenFileMenu(tree, row)
    else
      OpenRowMenu(tree, row)
    end
  elseif not Drop(tree, node.path) then
    if not node.isFile then
      Pick(tree, node.path)
    elseif options.onPickFile then
      Core.RunSafely(options.module, "picking an item in a group", options.onPickFile, node)
    end
  end
end

--- Making a row

--- Get a row's dev tooltip lines
local function GetRowFields(tree, row)
  local node = row.node
  if not node then
    return {}
  end

  if node.isView then
    return UI.GetViewRowFields(node)
  end

  if node.isFile then
    return { { "Item", node.itemString }, { "In group", node.path }, { "Synced", tostring(node.synced) } }
  end

  local groups, files = 0, 0
  for _, child in ipairs(node.children) do
    if child.isFile then
      files = files + 1
    else
      groups = groups + 1
    end
  end

  local fields = {
    { "Group path", node.path ~= "" and node.path or "(top level)" },
    { "Subgroups", tostring(groups) },
    { "Items shown", tostring(files) },
    { "Open", tostring(not tree.collapsed[node.path]) },
    { "Marked as current", tostring(row.check:IsShown() and true or false) },
  }
  -- What the sync mark adds up: the whole branch, and the group alone
  if node.itemCount then
    fields[#fields + 1] = { "Items", ("%d (%d its own)"):format(node.itemCount, node.ownItemCount or 0) }
    fields[#fields + 1] = { "Synced", ("%s (its own: %s)"):format(tostring(node.synced), tostring(node.ownSynced)) }
  end

  local ownFields = tree.options.rowFields and not node.isTopLevel and tree.options.rowFields(node.path)
  if type(ownFields) == "table" then
    for _, field in ipairs(ownFields) do fields[#fields + 1] = field end
  end

  return fields
end

--- Make a mark in a row's column, in a frame of its own for its hover. A drop on it goes on to the row
local function AddMark(row, width)
  local mark = CreateFrame("Frame", nil, row)
  mark:SetSize(width, ROW_HEIGHT)
  mark:SetScript("OnReceiveDrag", function()
    local onDrop = row:GetScript("OnReceiveDrag")
    if onDrop then
      onDrop(row)
    end
  end)

  mark.icon = mark:CreateTexture(nil, "ARTWORK")
  mark.icon:SetPoint("CENTER")
  return mark
end

--- Add a row's Type mark and sync mark
local function AddColumns(tree, row)
  local module = tree.options.module
  row.syncMark = AddMark(row, COL_SYNC)
  row.sync = row.syncMark.icon
  UI.AddTip(row.syncMark, { text = SYNC_MARK_TIP, module = module, context = "explaining the sync mark" })
  row.sellMark = AddMark(row, COL_TYPE)
  row.sellMark.icon:SetSize(TYPE_ICON, TYPE_ICON)
  UI.AddSellTip(row.sellMark, module)
  -- Last, once their scripts are set
  UI.PassMouseThrough(row.syncMark)
  UI.PassMouseThrough(row.sellMark)
  PlaceColumns(row, row.syncMark, row.sellMark)
end

--- Set a row's clicks, hover, drops and drags, and its caret's click
local function AddRowScripts(tree, row)
  local module = tree.options.module
  row:SetScript("OnEnter", function(self) UI.SetHover(self, true) end)
  row:SetScript("OnLeave", function(self)
    UI.SetHover(self, self.menuOpen or false)
  end)

  row:SetScript(
    "OnClick",
    Core.Guard(module, "clicking a group", function(self, mouseButton)
      OnRowClick(tree, self, mouseButton)
    end)
  )
  row:SetScript("OnReceiveDrag", function(self)
    if not (self.node.isTopLevel or self.node.isView) then
      Drop(tree, self.node.path)
    end
  end)

  if tree.StartRowDrag then
    row:RegisterForDrag("LeftButton")
    row:SetScript(
      "OnDragStart",
      Core.Guard(module, "dragging a row", function(self)
        tree.StartRowDrag(self)
      end)
    )

    row:SetScript(
      "OnDragStop",
      Core.Guard(module, "dropping a row", function() tree.FinishRowDrag() end)
    )
  end

  row.expander:SetScript(
    "OnClick",
    Core.Guard(module, "opening a group in the list", function(self)
      local path = self.row.node.path
      tree:SetFolded(path, not tree.collapsed[path]) -- and everywhere else, with options.folds
      tree:Refresh()
    end)
  )
end

--- Make a row's button for the pool
local function CreateRow(tree, index)
  local options = tree.options
  local module = options.module
  local row = CreateFrame("Button", nil, tree.child)
  row:SetSize(tree.listWidth, ROW_HEIGHT)
  row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  UI.AddHoverFill(row)

  row.expander = CreateFrame("Button", nil, row) -- the caret
  row.expander:SetSize(TREE_EXPANDER_WIDTH, ROW_HEIGHT)
  row.expander.row = row
  UI.AddDevInfo(row, "group row", module, function(self)
    return GetRowFields(tree, self)
  end, function(self)
    return self.node and self.node.name
  end)

  UI.AddDevInfo(row.expander, "group caret", module, function(self)
    local node = self.row.node
    return node and { { "Group path", node.path }, { "Open", tostring(not tree.collapsed[node.path]) } } or {}
  end, "Open or close the subgroups")

  row.expander.texture = row.expander:CreateTexture(nil, "ARTWORK")
  row.expander.texture:SetPoint("CENTER")
  row.icon = row:CreateTexture(nil, "ARTWORK") -- an item's icon, where a group's caret is
  row.icon:SetSize(TREE_FILE_ICON, TREE_FILE_ICON)
  row.check = row:CreateTexture(nil, "ARTWORK")
  row.check:SetPoint("RIGHT", row, "RIGHT", options.columns and -(COLUMNS_WIDTH + 2) or -6, 0)
  UI.SetIcon(row.check, "check", "accent")
  if options.columns then
    AddColumns(tree, row)
  end

  -- Shows when the tree has other folders too
  row.tag = Theme.StyleText(row:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  row.tag:SetPoint("RIGHT", row.check, "LEFT", -2, 0)
  row.tag:SetText(TREE_TSM_TAG)
  row.rtTag = UI.CreateRTTag(row, module) -- PaintRow places and shows it
  row.text = Theme.StyleText(row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
  row.text:SetJustifyH("LEFT")
  row.text:SetWordWrap(false)
  AddRowScripts(tree, row)
  --- Only a default RT group whose name fits has a tip here. A cut name shows in full on a pause instead
  local function HasNameTip(self)
    return self.isRTDefault and not UI.IsCut(self.text)
  end

  -- On the row, not its text: a text's tip gets a frame of its own, which would take the drops meant for the row
  UI.AddTip(row, {
    title = function(self)
      if HasNameTip(self) then
        return UI.RT_TAG_TIP
      end
    end,
    lines = function(tooltip, self)
      if not HasNameTip(self) then
        return
      end

      local line = options.nameTip
        and Core.RunSafely(module, "explaining a default RT group", options.nameTip, self.node)
      if type(line) == "string" and line ~= "" then
        Tooltip.AddWrapped(tooltip, line)
      end
    end,
    data = true,
    reveals = row.text,
    when = function() return not tree.dragged end,
    module = module,
    context = "showing a group's name",
  })
  if options.groupToggle then
    AddToggle(tree, row)
  end

  tree.rowPool[index] = row
  return row
end

--- Drawing a row

--- Paint a row's Type and sync marks. An item's Type mark is only ever the X, since a coin on each would be noise
local function PaintColumns(row, node)
  local isGroupOrItem = not (node.isTopLevel or node.isView)
  local hasSync = isGroupOrItem or (node.isView == true and not node.noGroup)
  row.syncMark:SetShown(hasSync)
  row.sync:SetShown(hasSync)
  if hasSync then
    UI.SetIcon(row.sync, "sync", (node.isView or node.synced == false) and "textDim" or "positive")
  end

  local sells
  if isGroupOrItem and node.isFile then
    if node.isDNS then
      sells = false
    end
  elseif isGroupOrItem then
    sells = node.isDNS ~= true
  end

  row.sellMark.sells = sells
  row.sellMark:SetShown(UI.SetSellMark(row.sellMark.icon, sells))
end

--- Paint a row, a group's or an item's
local function PaintRow(tree, row, shownRow, isSearching)
  local options, node = tree.options, shownRow.node
  local isTopLevelRow, isFile = node.isTopLevel, node.isFile
  -- The tree starts right of the switch column
  local indent = TREE_EDGE + (row.toggle and GetToggleRoom(tree) or 0) + shownRow.depth * TREE_INDENT
  local hasSubgroups = #node.children > 0 and not isSearching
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
    row.icon:SetTexture(Core.Item.GetIcon(node.itemString))
  end

  if row.toggle then
    PaintRowToggle(tree, row, node)
  end

  if row.syncMark then
    PaintColumns(row, node)
  end

  -- The "TSM" tag shows when the tree has other folders too
  local isTagged = tree.mixed and node.isTSM and not isTopLevelRow and not node.isView
  row.tag:SetShown(isTagged and true or false)
  row.tag:SetText(TREE_TSM_TAG)
  -- "(RT)" goes left of the TSM tag or the check, on a default RT group or a view
  local rightOf = isTagged and row.tag or row.check
  row.isRTDefault = node.isView == true or (not (isTopLevelRow or isFile) and Core.DNSGroup.IsDefault(node.path))
  row.rtTag:ClearAllPoints()
  row.rtTag:SetPoint("RIGHT", rightOf, "LEFT", -2, 0)
  row.rtTag:SetShown(row.isRTDefault)
  row.text:ClearAllPoints()
  row.text:SetPoint("LEFT", row, "LEFT", indent + TREE_EXPANDER_WIDTH + 2, 0)
  row.text:SetPoint("RIGHT", row.isRTDefault and row.rtTag or rightOf, "LEFT", -4, 0)
  -- The tag says "(RT)" already
  row.text:SetText(row.isRTDefault and UI.GetNameWithoutTag(shownRow.label) or shownRow.label)
  -- Gold for the current group, the ones above it and the picked item
  local role = "text"
  if isTopLevelRow or node.isView then
    role = "dim"
  elseif isFile then
    role = options.isPickedFile and options.isPickedFile(node) and "header" or "text"
  elseif tree.model.IsUnder(tree.current, node.path) then
    role = "header"
  end

  Theme.StyleText(row.text, role)
  local isChecked = not isFile and not node.isView and node.path == tree.current
  if options.isChecked and not isFile then
    isChecked = options.isChecked(node.path) and true or false
  end

  row.check:SetShown(isChecked and not isTopLevelRow)
end

--- Make the heading line over the list. It has no hover, since each row's marks have theirs
local function CreateHeading(tree, height)
  local module = tree.options.module
  local header = CreateFrame("Frame", nil, tree)
  header:SetSize(tree.listWidth, height)
  UI.AddDevInfo(header, "group tree heading", module, nil, "Your groups")

  header.name = Theme.StyleText(header:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  header.name:SetText("Name")
  header.sync = header:CreateTexture(nil, "ARTWORK")
  UI.SetIcon(header.sync, "sync", "textDim")

  header.sellMark = Theme.StyleText(header:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  header.sellMark:SetText("Type")
  PlaceColumns(header, header.sync, header.sellMark)
  return header
end

--- Give a group tree its rows, and with options.columns a heading line for the caller to place
---@param tree Frame a UI.CreateGroupTree, its options set
---@param headerHeight number
function UI.AddGroupTreeRows(tree, headerHeight)
  local options = tree.options
  if options.columns then
    tree.header = CreateHeading(tree, headerHeight)
  end

  function tree.GetNameLeft() return GetNameLeft(tree) end
  function tree.Pick(path) Pick(tree, path) end
  function tree.OpenEmptyMenu(anchor) OpenEmptyMenu(tree, anchor) end
  function tree.GetRowButton(index)
    return tree.rowPool[index] or CreateRow(tree, index)
  end

  function tree.PaintRow(row, shownRow, isSearching)
    PaintRow(tree, row, shownRow, isSearching)
  end

  -- Follow a switch changed somewhere else, like on the RT Bags page
  if options.groupToggle then
    UI.OnGroupToggleChanged(function()
      if tree:IsShown() and tree.nodes then
        tree:Refresh()
      end
    end)
  end
end
