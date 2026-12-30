-- The settings pages: the list you reorder by dragging (Options.CreateReorderList)

local _, ns = ...
local Core = ns.Core
local UI, Options = Core.UI, Core.Options
local BUTTON_HEIGHT = Options.BUTTON_HEIGHT

local LIST_WIDTH = 300 -- unless options.width says otherwise
local LIST_ROW_HEIGHT = 24
local LIST_NAME_WIDTH = 150 -- a row's name box
local LIST_NAME_HEIGHT = 20 -- a row's name box
local LIST_INDENT = 22 -- how far in a row inside another sits (nested lists)
local LIST_HOLDER_ALPHA = 0.1 -- the faint band behind a row that holds others
local LIST_ADD_GAP, LIST_TITLE_HEIGHT = 8, 18 -- above the rows you can add; their label's line
local LIST_BUTTON_SIZE = 20 -- a row's + or - button
local LIST_BUTTON_ROOM = 24 -- that button plus the gap to what's next to it
local LIST_GRIP_ROOM = 28 -- the grip plus its gap, on a row's right
local LIST_GHOST_MARGIN = 40 -- how much narrower the dragged row's ghost is than the list
local GRIP_SIZE = 22 -- a row's drag handle
-- What hovering - or + says when the row (removeTip) or the list (options.addTip) has no words of its own
local LIST_REMOVE_TIP, LIST_ADD_TIP = "Takes this row out of the list.", "Adds this row back to the list."
local GRIP_BAR_WIDTH, GRIP_BAR_HEIGHT, GRIP_BAR_SPACING = 12, 2, 5 -- the drag handle's three bars

--- Make a row's drag handle. Pass onStart and onStop guarded, since errors in them aren't caught here
---@param parent Frame
---@param onStart fun()
---@param onStop fun()
---@return Frame grip
function Options.CreateGrip(parent, onStart, onStop)
  local grip = CreateFrame("Frame", nil, parent)
  grip:SetSize(GRIP_SIZE, GRIP_SIZE)
  local bars = {}
  for position = -1, 1 do -- below, at and above the middle
    local bar = grip:CreateTexture(nil, "ARTWORK")
    bar:SetSize(GRIP_BAR_WIDTH, GRIP_BAR_HEIGHT)
    bar:SetPoint("CENTER", 0, position * GRIP_BAR_SPACING)
    bars[#bars + 1] = bar
  end

  local function PaintBars(role)
    for _, bar in ipairs(bars) do bar:SetColorTexture(Options.GetRGB(role)) end
  end

  PaintBars("dim")
  grip:EnableMouse(true)
  grip:RegisterForDrag("LeftButton")
  grip:SetScript("OnEnter", function() PaintBars("value") end)
  grip:SetScript("OnLeave", function() PaintBars("dim") end)
  grip:SetScript("OnDragStart", onStart)
  grip:SetScript("OnDragStop", onStop)
  return grip
end

--- Make the line that shows where a dragged row lands, hidden until a drag starts
---@param parent Frame
---@param width number
---@return Texture marker
function Options.CreateDropMarker(parent, width)
  local marker = parent:CreateTexture(nil, "OVERLAY")
  marker:SetColorTexture(Options.GetRGB("key"))
  marker:SetSize(width, 2)
  marker:Hide()
  return marker
end

--- After a change

--- Redraw the list after a change it made, then let the page redraw what else shows it
local function OnListChanged(list)
  list.Refresh()
  if list.options.onChange then
    Core.RunSafely(list.module, list.context, list.options.onChange)
  end
end

--- Run one of the list's callbacks, then redraw
local function RunChange(list, change, ...)
  Core.RunSafely(list.module, list.context, change, ...)
  OnListChanged(list)
end

--- Dragging

--- Get how many rows below the list's top the cursor is (1.5 is halfway down the second row)
local function GetCursorRowsDown(list)
  local distanceDown = UI.GetCursorBelowTop(list)
  return distanceDown and distanceDown / list.rowHeight
end

--- Get the index the cursor points at: 1 is the top, #items + 1 is after the last
local function GetTargetIndex(list)
  local rowsDown = GetCursorRowsDown(list)
  if not rowsDown then
    return nil
  end
  return math.max(1, math.min(#list.options.items() + 1, math.floor(rowsDown + 0.5) + 1))
end

--- Get how deep a row of a nested list sits: 0, or 1 inside a holder. 0 past either end
local function GetDepth(items, index)
  return items[index] and items[index].depth or 0
end

--- Find the key of the holder this row is in, or is
local function FindHolderKey(items, index)
  while index > 1 and GetDepth(items, index) > 0 do index = index - 1 end
  return items[index].holds and items[index].key or nil
end

--- Find the index of the last row that moves with the dragged one: the rows inside it when it's a holder
local function FindLastMovingIndex(items, draggedIndex)
  local lastMovingIndex = draggedIndex
  while items[draggedIndex].holds and items[lastMovingIndex + 1] and GetDepth(items, lastMovingIndex + 1) > 0 do
    lastMovingIndex = lastMovingIndex + 1
  end
  return lastMovingIndex
end

--- Find the nearer edge of the block under the cursor (a depth-0 row and the rows inside it), as a row number
local function FindBlockLanding(items, rowsDown)
  local blockFirst = math.max(1, math.min(#items, math.floor(rowsDown) + 1))
  while blockFirst > 1 and GetDepth(items, blockFirst) > 0 do
    blockFirst = blockFirst - 1
  end

  local blockLast = blockFirst
  while items[blockLast + 1] and GetDepth(items, blockLast + 1) > 0 do
    blockLast = blockLast + 1
  end

  local blockMiddle = (blockFirst - 1 + blockLast) / 2
  if rowsDown < blockMiddle then
    return blockFirst - 1
  end
  return blockLast
end

--- Find the row number the gold line goes under, and the holder it lands in (nil for none)
local function FindRowLanding(items, rowsDown)
  local rowAboveLine = math.max(0, math.min(#items, math.floor(rowsDown + 0.5)))
  local itemAbove = items[rowAboveLine]

  -- Between two rows inside a holder, or right under a holder that has rows: inside it, at that spot
  if items[rowAboveLine + 1] and GetDepth(items, rowAboveLine + 1) > 0 then
    return rowAboveLine, FindHolderKey(items, rowAboveLine + 1)
  end

  -- On the lower half of a holder's last row, or of an empty holder: inside it, at the end
  if itemAbove and (GetDepth(items, rowAboveLine) > 0 or itemAbove.holds) and rowsDown < rowAboveLine then
    return rowAboveLine, FindHolderKey(items, rowAboveLine)
  end

  return rowAboveLine, nil
end

--- Find the first row after the line, at the level it lands on, that isn't moving itself
local function FindKeyBelowLine(items, rowAboveLine, intoHolder, draggedIndex)
  local lastMovingIndex = FindLastMovingIndex(items, draggedIndex)
  for index = rowAboveLine + 1, #items do
    local isMoving = index >= draggedIndex and index <= lastMovingIndex
    -- Past the end of that holder, so it lands at its end
    if intoHolder and GetDepth(items, index) == 0 then
      return nil
    end

    if not isMoving and (intoHolder or GetDepth(items, index) == 0) then
      return items[index].key
    end
  end

  return nil
end

--- Find the index of the item with this key
local function FindItemIndex(items, key)
  for index, item in ipairs(items) do
    if item.key == key then
      return index
    end
  end
end

--- Find where a dragged row lands in a nested list, for a cursor this many rows below the list's top
local function FindDropSlot(list, key, rowsDown)
  local items = list.options.items()
  local draggedIndex = FindItemIndex(items, key)
  if not draggedIndex then
    return nil
  end

  local dragged = items[draggedIndex]
  rowsDown = math.max(0, math.min(#items, rowsDown))
  local rowAboveLine, intoHolder
  if dragged.holds or dragged.top then
    rowAboveLine = FindBlockLanding(items, rowsDown) -- it only lands between whole blocks
  else
    rowAboveLine, intoHolder = FindRowLanding(items, rowsDown)
  end

  local beforeKey = FindKeyBelowLine(items, rowAboveLine, intoHolder, draggedIndex)
  return { before = beforeKey, into = intoHolder, rowAboveLine = rowAboveLine }
end

--- Move the gold line to where the dragged row would land, every frame of a drag
local function MarkLanding(list, key)
  local rowAboveLine, inset -- inset: how far in from the left the line starts
  if list.options.nested then
    local rowsDown = GetCursorRowsDown(list)
    local slot = rowsDown and list.FindDropSlot(key, rowsDown)
    if slot then
      rowAboveLine, inset = slot.rowAboveLine, slot.into and LIST_INDENT or 0
    end
  else
    local target = GetTargetIndex(list)
    if target then
      rowAboveLine, inset = target - 1, 0
    end
  end

  if rowAboveLine then
    list.marker:ClearAllPoints()
    list.marker:SetPoint("TOPLEFT", list, "TOPLEFT", inset, -rowAboveLine * list.rowHeight + 1)
    list.marker:SetWidth(list.rowWidth - inset)
    list.marker:Show()
  end
end

--- Start a drag when a row's grip is grabbed
local function OnDragStart(list, row)
  list.drag:Start(row.key, row.label)
end

--- Move a dropped row of a plain list to the gold line's spot
local function DropInPlainList(list, key, target)
  local fromIndex = FindItemIndex(list.options.items(), key)
  -- The gold line sits between rows, so a drop below itself lands one higher
  if fromIndex and target > fromIndex then
    target = target - 1
  end

  list.MoveTo(key, target)
end

--- Move a dropped row to where the gold line was
local function OnDrop(list)
  local isNested = list.options.nested
  local rowsDown = isNested and GetCursorRowsDown(list)
  local target = not isNested and GetTargetIndex(list)
  local key = list.drag:Stop()

  if key and rowsDown then
    local slot = list.FindDropSlot(key, rowsDown)
    if slot then
      list.Place(key, slot.before, slot.into)
    end
  elseif key and target then
    DropInPlainList(list, key, target)
  end
end

--- Make what a drag needs: the ghost, the gold line, and the drag that moves both
local function CreateDragParts(list, page)
  list.ghost = UI.CreateDragGhost(list.rowWidth - LIST_GHOST_MARGIN, BUTTON_HEIGHT)
  list.marker = Options.CreateDropMarker(list, list.rowWidth)

  list.drag = UI.CreateCursorDrag({
    owner = page.outer,
    parent = list,
    module = list.module,
    context = list.context,
    ghost = list.ghost,
    onMove = function(key) MarkLanding(list, key) end,
    onEnd = function() list.marker:Hide() end,
  })
  list.dragDriver = list.drag.driver
end

--- A row's parts

--- Make a row's name a box to type in. Enter or a click away saves, Esc puts the saved name back
local function AddNameBox(list, row)
  local box = UI.CreateTextBox(row, list.nameWidth, LIST_NAME_HEIGHT)
  box:SetPoint("LEFT", row, "LEFT", list.nameLeft, 0)
  local function SaveLabel()
    local text = strtrim(box:GetText() or "")
    if text ~= (row.label or "") then
      list.Rename(row.key, text)
    end
  end

  box:SetScript("OnEnterPressed", function(self)
    SaveLabel()
    self:ClearFocus()
  end)

  box:SetScript("OnEscapePressed", function(self)
    self:SetText(row.label or "")
    self:ClearFocus()
  end)

  box:SetScript("OnEditFocusLost", SaveLabel)
  row.edit = box
end

--- Add the faint band behind a row that holds others
local function AddHolderBand(row)
  row.band = row:CreateTexture(nil, "BACKGROUND")
  row.band:SetAllPoints(row)
  row.band:SetColorTexture(Options.GetRGB("key"))
  row.band:SetAlpha(LIST_HOLDER_ALPHA)
end

--- Add a row's minus button, on its left or by the grip
local function AddMinusButton(list, row)
  row.minus = Options.CreateSmallButton(row, "-", LIST_BUTTON_SIZE)
  if list.isMinusOnRight then
    row.minus:SetPoint("RIGHT", row, "RIGHT", -LIST_GRIP_ROOM, 0)
  else
    row.minus:SetPoint("LEFT", row, "LEFT", 0, 0)
  end

  row.minus:SetScript("OnClick", function() list.Remove(row.key) end)
  Options.AddTip(row.minus, "Remove", function()
    return row.removeTip or LIST_REMOVE_TIP
  end, list.module)
end

--- Add a row's checkbox, which turns its thing on or off in place
local function AddSwitch(list, row)
  local switch, M = list.options.switch, list.module
  row.check = UI.CreateCheckbox(row, nil, M)
  row.check:SetPoint("LEFT", row, "LEFT", list.switchLeft, 0)
  row.check:SetScript("OnClick", function(self)
    list.Switch(row.key, self:GetChecked() and true or false)
  end)

  local function GetTitle()
    if not switch.title then
      return nil
    end
    return Core.RunSafely(M, list.context, switch.title, row.key, switch.isOn(row.key) and true or false)
  end

  local function GetTipText()
    if type(switch.tip) == "function" then
      return Core.RunSafely(M, list.context, switch.tip, row.key)
    end
    return switch.tip
  end

  Options.AddTip(row.check, GetTitle, GetTipText, M)
end

--- Add the text after a row's name box
local function AddRowNote(list, row)
  row.note = Core.Theme.StyleText(row:CreateFontString(nil, "ARTWORK"), "dim")
  row.note:SetPoint("LEFT", row, "LEFT", list.nameLeft + list.nameWidth + 12, 0)
  row.note:SetPoint("RIGHT", row, "RIGHT", -list.rightRoom, 0) -- a long note stops short of the controls
  row.note:SetJustifyH("LEFT")
  row.note:SetWordWrap(false)
  UI.AddTip(row.note, { kind = "reveal", module = list.module, context = "showing a row's full note" })
end

--- Add the grip a row is dragged by, at its right end
local function AddRowGrip(list, row)
  local M = list.module
  row.grip = Options.CreateGrip(
    row,
    Core.Guard(M, list.context, function() OnDragStart(list, row) end),
    Core.Guard(M, list.context, function() OnDrop(list) end)
  )
  row.grip:SetPoint("RIGHT", row, "RIGHT", -2, 0)
end

--- Get a row of the list, made the first time it's needed
local function GetListRow(list, index)
  local row = list.rows[index]
  if row then
    return row
  end

  local options = list.options
  row = CreateFrame("Frame", nil, list)
  row:SetSize(list.rowWidth, list.rowHeight)
  row:SetPoint("TOPLEFT", list, "TOPLEFT", 0, -(index - 1) * list.rowHeight)

  row.text = Core.Theme.StyleText(row:CreateFontString(nil, "ARTWORK"), "text")
  row.text:SetPoint("LEFT", row, "LEFT", list.nameLeft, 0)

  if options.nested then
    AddHolderBand(row)
  end

  if options.remove then
    AddMinusButton(list, row)
  end

  if options.switch then
    AddSwitch(list, row)
  end

  if options.rename then
    AddNameBox(list, row)
    AddRowNote(list, row)
  end

  if options.move then
    AddRowGrip(list, row)
  end

  list.rows[index] = row
  return row
end

--- Get a row of the ones you can add, made the first time it's needed
local function GetAvailableRow(list, index)
  local row = list.addRows[index]
  if row then
    return row
  end

  row = CreateFrame("Frame", nil, list)
  row:SetSize(list.rowWidth, list.rowHeight)
  row.plus = Options.CreateSmallButton(row, "+", LIST_BUTTON_SIZE)
  row.plus:SetPoint("LEFT", row, "LEFT", 0, 0)
  row.plus:SetScript("OnClick", function() list.Add(row.key) end)
  Options.AddTip(row.plus, "Put back", function()
    return list.options.addTip or LIST_ADD_TIP
  end, list.module)

  row.text = Core.Theme.StyleText(row:CreateFontString(nil, "ARTWORK"), "text")
  row.text:SetPoint("LEFT", row, "LEFT", LIST_BUTTON_ROOM, 0)
  list.addRows[index] = row
  return row
end

--- Showing the list

--- Show a row's name in its box, or as plain text for a row that keeps its name
local function RefreshNameBox(row, item, isPlain)
  row.edit:SetShown(not isPlain)
  row.text:SetShown(isPlain)
  -- Leave a name alone while it's being typed
  if not (row.edit.HasFocus and row.edit:HasFocus()) then
    row.edit:SetText(item.label)
    row.edit:SetCursorPosition(0)
  end
end

--[[
  Place a row of a nested list, and show the band behind it when it's a holder.
  A row inside a holder starts further in and is narrower, so its grip stays at the list's right edge
]]
local function PlaceNestedRow(list, row, index, item)
  local indent = (item.depth or 0) * LIST_INDENT
  row:ClearAllPoints()
  row:SetPoint("TOPLEFT", list, "TOPLEFT", indent, -(index - 1) * list.rowHeight)
  row:SetWidth(list.rowWidth - indent)
  row.band:SetShown(item.holds and true or false)
end

--- Show an item on one of the list's rows
local function RefreshRow(list, index, item)
  local row = GetListRow(list, index)
  row.key, row.label, row.removeTip = item.key, item.label, item.removeTip
  row.text:SetText(item.label)
  local isFixed = item.fixed and true or false
  local isPlain = isFixed or (item.plain and true or false)

  if row.minus then
    row.minus:SetShown(not isFixed and not item.keep)
  end

  if row.check then
    row.check:SetChecked(
      Core.RunSafely(list.module, list.context, list.options.switch.isOn, item.key) and true or false
    )
  end

  if row.edit then
    RefreshNameBox(row, item, isPlain)
  end

  if list.options.nested then
    PlaceNestedRow(list, row, index, item)
  end

  if row.note then
    row.note:SetText(item.note or "")
    row.note:SetTextColor(Options.GetRGB(item.bad and "bad" or "dim"))
  end

  row:Show()
end

--- Show the rows you can add, from addTop down. Returns how far down they end, or nil with none
local function RefreshAvailableRows(list, addTop)
  local availableEntries = list.options.available and list.options.available() or {}
  if list.addTitle then
    list.addTitle:ClearAllPoints()
    list.addTitle:SetPoint("TOPLEFT", list, "TOPLEFT", 2, -addTop)
    list.addTitle:SetShown(#availableEntries > 0)
    addTop = addTop + LIST_TITLE_HEIGHT
  end

  for index, item in ipairs(availableEntries) do
    local row = GetAvailableRow(list, index)
    row.key = item.key
    row.text:SetText(item.label)
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", list, "TOPLEFT", 0, -(addTop + (index - 1) * list.rowHeight))
    row:Show()
  end

  for index = #availableEntries + 1, #list.addRows do
    list.addRows[index]:Hide()
  end

  if #availableEntries == 0 then
    return nil
  end
  return addTop + #availableEntries * list.rowHeight
end

--- Redraw the list and the rows you can add, and size the frame to them
local function RefreshList(list)
  local items = list.options.items()
  for index, item in ipairs(items) do RefreshRow(list, index, item) end
  for index = #items + 1, #list.rows do list.rows[index]:Hide() end

  local height = #items * list.rowHeight
  height = RefreshAvailableRows(list, height + LIST_ADD_GAP) or height

  list:SetHeight(math.max(height, 1))
end

--- Making the list

--- Give the list what its page and its own rows can ask of it
local function AddListActions(list)
  local options = list.options
  function list.FindDropSlot(key, rowsDown)
    return FindDropSlot(list, key, rowsDown)
  end
  function list.MoveTo(key, index) RunChange(list, options.move, key, index) end
  function list.Remove(key) RunChange(list, options.remove, key) end
  function list.Rename(key, text) RunChange(list, options.rename, key, text) end
  function list.Place(key, beforeKey, intoHolder)
    RunChange(list, options.move, key, beforeKey, intoHolder)
  end

  function list.Add(key) RunChange(list, options.add, key) end
  function list.Switch(key, isOn)
    RunChange(list, options.switch.set, key, isOn)
  end
  function list.Refresh() RefreshList(list) end
end

--- Work out where a row's controls and name sit across it
local function SetColumns(list)
  local options = list.options
  -- A nested list has its minus on the right, so the left edge only shows what's inside what
  list.isMinusOnRight = options.nested and options.remove and true or false
  list.nameLeft = (options.remove and not list.isMinusOnRight) and LIST_BUTTON_ROOM or 2

  -- A switch sits where the name would start, and the name moves right of it
  list.switchLeft = list.nameLeft
  if options.switch then
    list.nameLeft = list.switchLeft + UI.CHECKBOX_SIZE + 6
  end

  -- Room on a row's right for the grip and a nested list's minus
  list.rightRoom = (options.move and LIST_GRIP_ROOM or 4) + (list.isMinusOnRight and LIST_BUTTON_ROOM or 0)
  list.nameWidth = options.nameWidth or LIST_NAME_WIDTH
end

--[[
  Make a list whose rows are dragged by a grip to reorder them. Every change is saved right away by these callbacks
  options.items(): the rows in order, each { key, label } and the fields below
  options.move(key, toIndex): saves a drop. Without it there's no grip
  options.remove(key), options.rename(key, text): give each row a minus, and a box to type its name in
  options.available(), options.add(key): the rows you can add, each with a plus
  options.availableTitle, options.addTip: the label above those rows, and what hovering a plus says
  options.switch: a checkbox on each row, { isOn(key), set(key, on), title(key, isOn), tip }. tip is a text or tip(key)
  options.onChange(): runs after any change the list made
  options.width, options.rowHeight, options.nameWidth: the sizes. nameWidth goes with rename
  options.parent: the frame it's made in, or nil for the page's panel
  options.module, options.context: for error messages
  options.nested: rows can sit one level deep, and move is move(key, beforeKey, intoKey), nil for the end or no holder

  A row's fields: fixed (no minus, no name box), keep (no minus), plain (no name box), removeTip,
  note (after its name box, red with bad = true), and in a nested list depth (0 or 1), holds (rows can go inside it)
  and top (it only moves between the depth-0 rows)
]]
---@param page RoboTools.Page
---@param anchor RoboTools.Anchor
---@param options table
---@return Frame list
function Options.CreateReorderList(page, anchor, options)
  local list = CreateFrame("Frame", nil, options.parent or page.panel)
  list.options = options
  list.module, list.context = options.module or page.M, options.context or "reordering a list"
  list.rowWidth, list.rowHeight = options.width or LIST_WIDTH, options.rowHeight or LIST_ROW_HEIGHT
  list:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -6)
  list:SetWidth(list.rowWidth)
  list.rows, list.addRows = {}, {}
  CreateDragParts(list, page)

  AddListActions(list)

  if options.availableTitle then
    list.addTitle = Core.Theme.StyleText(list:CreateFontString(nil, "ARTWORK"), "dim")
    list.addTitle:SetText(options.availableTitle)
    list.addTitle:Hide()
  end

  SetColumns(list)
  page:AddLoader(list.Refresh)
  return list
end
