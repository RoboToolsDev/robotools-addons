-- RoboToolsCore, front end: options pages, part of Options.lua: the reorder list (drag grip, drop marker; its drag
-- ghost is the core's UI.DragGhost).

local _, ns = ...
local Core = ns.Core
local UI, Options = Core.UI, Core.Options
local BUTTON_HEIGHT = Options.BUTTON_HEIGHT

-- ============================================================================
-- Reorder list: rows you drag by their grip (three bars on the right) to reorder; a gold line shows where
-- it lands. Optionally a minus on each row removes it, and a second list of what you can add with a plus
-- (added at the bottom). Saves right away (the callbacks write the setting).
-- opts = { items = fn() -> { { key, label }, ... }, move = fn(key, toIndex) (optional: no grip without it),
--   remove = fn(key) (optional), available = fn() -> { { key, label }, ... } and add = fn(key) (optional),
--   availableTitle (optional): a short label over the rows you can add ("Turned off"),
--   width (300), rowHeight (24), module, context,
--   rename = fn(key, text) (optional): the row's name is a box you can type in (saves on Enter / click-away),
--   nameWidth (150): the name's width when rename is used,
--   changed = fn() (optional): runs after any change the list made (to redraw what else shows it),
--   switch = { isOn = fn(key) -> boolean, set = fn(key, on), title = fn(key, isOn) -> string (optional),
--     tip = string or fn(key) -> string (optional) } (optional): a checkbox at each row's left that turns the row's
--     thing on or off without taking it out of the list (its place in the order stays),
--   parent (optional): the frame the list is made in (default the page's panel: a list inside a frame of the
--     page's own hides with it) }
-- An item may also carry fixed = true (no minus and no name box on that row: it can't be removed or renamed),
-- keep = true (no minus: it can be renamed, not removed),
-- plain = true (no name box, but it can be removed), note = a short line after its controls (bad = true
-- shows it in red), and removeTip = what hovering its minus says. opts.addTip = what hovering a plus says.
-- Returns the list frame (anchor below it); list.Refresh() redraws; list.MoveTo(key, index), list.Remove(key),
-- list.Rename(key, text), list.Add(key) and list.Switch(key, on) do what the row's controls do (a row's checkbox is
-- row.check). list.addRows = the rows you can add
-- (row.key, row.plus), list.addTitle = their label.
--
-- nested = true: rows can sit inside other rows, one level deep (containers and what's in them). The items
-- come in the order shown, each with depth = 0 or 1 (1 = inside the depth-0 row above it); holds = true marks
-- a row others can be dragged into (drawn with a faint band; it moves with what it holds and never goes
-- inside another); top = true a row that only ever moves between the depth-0 rows. The minus sits on the
-- right here, by the grip (on the left, a row's minus would sit right under its holder's). Where a dragged row lands
-- (the gold line shows it, indented when that's inside a holder):
--   * between two rows inside a holder, or right under a holder that has rows: inside it, at that spot;
--   * on the lower half of a holder's last row (or of an empty holder itself): inside it, at the end;
--   * anywhere else: between the depth-0 rows.
-- move is then fn(key, beforeKey, intoKey): beforeKey = the row it lands right above at its level (nil = at
-- the end), intoKey = the holder it lands in (nil = between the depth-0 rows). list.DropSlot(key, rowsDown)
-- works that out for a cursor rowsDown rows below the list's top ({ before, into, after = the row the gold
-- line sits under }); list.Place(key, beforeKey, intoKey) does what the drop does.
--
-- How it is built: Options.ReorderList makes the list frame and keeps what its parts share on it (list.opts,
-- list.module, list.context, list.rowWidth, list.rowHeight, where a row's name sits, and the drag's ghost, marker,
-- dragUpdater and dragKey). The parts are the file-level functions below it; each takes the list.
-- ============================================================================

local LIST_WIDTH = 300 -- unless opts.width says otherwise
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
-- What hovering a row's - or + says, unless the row (item.removeTip) or the list (opts.addTip) says more
local LIST_REMOVE_TIP, LIST_ADD_TIP = "Takes this row out of the list.", "Adds this row back to the list."
local GRIP_BAR_WIDTH, GRIP_BAR_HEIGHT, GRIP_BAR_SPACING = 12, 2, 5 -- its three bars

-- A row's drag handle: three grey bars, white while hovered. onStart / onStop run when a drag starts / ends
-- (pass them guarded). The caller places it.
---@param parent Frame
---@param onStart fun()
---@param onStop fun()
---@return Frame grip
function Options.Grip(parent, onStart, onStop)
  local grip = CreateFrame("Frame", nil, parent)
  grip:SetSize(GRIP_SIZE, GRIP_SIZE)
  local bars = {}
  for position = -1, 1 do -- below, at and above the middle
    local bar = grip:CreateTexture(nil, "ARTWORK")
    bar:SetSize(GRIP_BAR_WIDTH, GRIP_BAR_HEIGHT)
    bar:SetPoint("CENTER", 0, position * GRIP_BAR_SPACING)
    bars[#bars + 1] = bar
  end
  local function Tint(role) for _, bar in ipairs(bars) do bar:SetColorTexture(Options.RGB(role)) end end
  Tint("dim")
  grip:EnableMouse(true)
  grip:RegisterForDrag("LeftButton")
  grip:SetScript("OnEnter", function() Tint("value") end)
  grip:SetScript("OnLeave", function() Tint("dim") end)
  grip:SetScript("OnDragStart", onStart)
  grip:SetScript("OnDragStop", onStop)
  return grip
end

-- The line that shows where a dragged row lands. Hidden until the drag starts.
---@param parent Frame
---@param width number
---@return Texture marker
function Options.DropMarker(parent, width)
  local marker = parent:CreateTexture(nil, "OVERLAY")
  marker:SetColorTexture(Options.RGB("key"))
  marker:SetSize(width, 2)
  marker:Hide()
  return marker
end

-- ============================================================================
-- The reorder list's parts
-- ============================================================================

-- After a change the list made: redraw it, then let the page redraw whatever else shows the same thing
local function Changed(list)
  list.Refresh()
  if list.opts.changed then Core.SafeCall(list.module, list.context, list.opts.changed) end
end

-- Runs one of the list's callbacks (opts.move, remove, rename or add) with what it is given, then Changed
local function RunChange(list, change, ...)
  Core.SafeCall(list.module, list.context, change, ...)
  Changed(list)
end

-- How many rows below the list's top edge the cursor is (1.5 = halfway down the second row)
local function CursorRowsDown(list)
  local listTop = list:GetTop()
  if not (GetCursorPosition and type(listTop) == "number") then return nil end
  local _, cursorY = GetCursorPosition()
  local scale = list:GetEffectiveScale()
  if type(cursorY) ~= "number" or type(scale) ~= "number" or scale == 0 then return nil end
  return (listTop - cursorY / scale) / list.rowHeight
end

-- The index the cursor points at (1 = top, #items + 1 = after the last)
local function TargetIndex(list)
  local rowsDown = CursorRowsDown(list)
  if not rowsDown then return nil end
  return math.max(1, math.min(#list.opts.items() + 1, math.floor(rowsDown + 0.5) + 1))
end

-- Nested lists: where the row `key` lands for a cursor `rowsDown` rows below the list's top (see the notes
-- at the top of this file). Returns { before, into, after }, or nil when the list has no such row.
local function DropSlot(list, key, rowsDown)
  local items = list.opts.items()
  local itemCount = #items
  local function Depth(index) return items[index] and items[index].depth or 0 end
  local draggedIndex
  for index, item in ipairs(items) do
    if item.key == key then draggedIndex = index end
  end
  if not draggedIndex then return nil end
  -- The rows that move: the dragged one, plus (for a holder) the rows inside it, which travel with it
  local dragged, lastMovingIndex = items[draggedIndex], draggedIndex
  while dragged.holds and items[lastMovingIndex + 1] and Depth(lastMovingIndex + 1) > 0 do
    lastMovingIndex = lastMovingIndex + 1
  end
  -- The key of the holder the row at `index` is in (or is), or nil when it's a plain depth-0 row
  local function HolderOf(index)
    while index > 1 and Depth(index) > 0 do index = index - 1 end
    return items[index].holds and items[index].key or nil
  end
  rowsDown = math.max(0, math.min(itemCount, rowsDown))
  local after, into -- the gold line sits under row number `after`; `into` = the holder's key, if it lands in one
  if dragged.holds or dragged.top then
    -- Between whole depth-0 rows: above or below the block under the cursor (a depth-0 row and the rows
    -- inside it), whichever is nearer
    local blockFirst = math.max(1, math.min(itemCount, math.floor(rowsDown) + 1))
    while blockFirst > 1 and Depth(blockFirst) > 0 do blockFirst = blockFirst - 1 end
    local blockLast = blockFirst
    while items[blockLast + 1] and Depth(blockLast + 1) > 0 do blockLast = blockLast + 1 end
    local blockMiddle = (blockFirst - 1 + blockLast) / 2
    after = rowsDown < blockMiddle and blockFirst - 1 or blockLast
  else
    after = math.max(0, math.min(itemCount, math.floor(rowsDown + 0.5)))
    local rowAbove = items[after]
    if items[after + 1] and Depth(after + 1) > 0 then
      into = HolderOf(after + 1)
    elseif rowAbove and (Depth(after) > 0 or rowAbove.holds) and rowsDown < after then
      into = HolderOf(after)
    end
  end
  -- The first row after the line, at the level it lands on, that isn't moving itself
  local before
  for index = after + 1, itemCount do
    local isMoving = index >= draggedIndex and index <= lastMovingIndex
    if into and Depth(index) == 0 then break end -- (past the end of that holder: it lands at its end)
    if not isMoving and (into or Depth(index) == 0) then
      before = items[index].key
      break
    end
  end
  return { before = before, into = into, after = after }
end

-- While a row is dragged: every frame, the ghost follows the cursor and the gold line moves to where it lands
local function FollowCursor(list)
  if not list.dragKey or not GetCursorPosition then return end
  local cursorX, cursorY = GetCursorPosition()
  local scale = UIParent:GetEffectiveScale()
  list.ghost:ClearAllPoints()
  list.ghost:SetPoint("LEFT", UIParent, "BOTTOMLEFT", cursorX / scale + 16, cursorY / scale)
  local after, inset -- the line sits under row number `after`, `inset` from the list's left edge
  if list.opts.nested then
    local rowsDown = CursorRowsDown(list)
    local slot = rowsDown and list.DropSlot(list.dragKey, rowsDown)
    if slot then after, inset = slot.after, slot.into and LIST_INDENT or 0 end
  else
    local target = TargetIndex(list)
    if target then after, inset = target - 1, 0 end
  end
  if after then
    list.marker:ClearAllPoints()
    list.marker:SetPoint("TOPLEFT", list, "TOPLEFT", inset, -after * list.rowHeight + 1)
    list.marker:SetWidth(list.rowWidth - inset)
    list.marker:Show()
  end
end

local function EndDrag(list)
  list.dragKey = nil
  list.ghost:Hide()
  list.marker:Hide()
  list.dragUpdater:Hide()
end

-- A row's grip was grabbed: its ghost shows and starts following the cursor
local function OnDragStart(list, row)
  list.dragKey = row.key
  list.ghost.text:SetText(row.label)
  list.ghost:Show()
  list.dragUpdater:Show()
end

-- The dragged row was dropped: it moves to where the gold line was
local function OnDrop(list)
  local nested = list.opts.nested
  local key = list.dragKey
  local rowsDown = nested and CursorRowsDown(list)
  local target = not nested and TargetIndex(list)
  EndDrag(list)
  if key and rowsDown then
    local slot = list.DropSlot(key, rowsDown)
    if slot then list.Place(key, slot.before, slot.into) end
  elseif key and target then
    local fromIndex
    for itemIndex, item in ipairs(list.opts.items()) do
      if item.key == key then fromIndex = itemIndex end
    end
    -- the gold line sits between rows: dropping below yourself lands one higher
    if fromIndex and target > fromIndex then target = target - 1 end
    list.MoveTo(key, target)
  end
end

-- What a drag needs: the ghost that follows the cursor, the gold line, and the frame that moves both every frame
-- while a row is dragged. A drag ends when the page goes away.
local function CreateDragParts(list, page)
  list.ghost = UI.DragGhost(list.rowWidth - LIST_GHOST_MARGIN, BUTTON_HEIGHT)
  list.marker = Options.DropMarker(list, list.rowWidth)
  list.dragKey = nil -- the key of the row being dragged, nil when none is
  list.dragUpdater = CreateFrame("Frame", nil, list)
  list.dragUpdater:Hide()
  list.dragUpdater:SetScript("OnUpdate", function() FollowCursor(list) end)
  page.outer:HookScript("OnHide", function() EndDrag(list) end)
end

-- A row's name as a box to type in: saves on Enter or a click away, Esc puts the saved name back
local function AddNameBox(list, row)
  local box = UI.TextBox(row, list.nameWidth, LIST_NAME_HEIGHT)
  box:SetPoint("LEFT", row, "LEFT", list.nameLeft, 0)
  local function Commit()
    local text = strtrim(box:GetText() or "")
    if text ~= (row.label or "") then list.Rename(row.key, text) end
  end
  box:SetScript("OnEnterPressed", function(self)
    Commit()
    self:ClearFocus()
  end)
  box:SetScript("OnEscapePressed", function(self)
    self:SetText(row.label or "")
    self:ClearFocus()
  end)
  box:SetScript("OnEditFocusLost", Commit)
  row.edit = box
end

-- The index-th row of the list, made the first time it's needed and reused after
local function ListRow(list, index)
  local row = list.rows[index]
  if row then return row end
  local opts, M = list.opts, list.module
  row = CreateFrame("Frame", nil, list)
  row:SetSize(list.rowWidth, list.rowHeight)
  row:SetPoint("TOPLEFT", list, "TOPLEFT", 0, -(index - 1) * list.rowHeight)
  row.text = Core.Theme.Text(row:CreateFontString(nil, "ARTWORK"), "text")
  row.text:SetPoint("LEFT", row, "LEFT", list.nameLeft, 0)
  if opts.nested then
    row.band = row:CreateTexture(nil, "BACKGROUND")
    row.band:SetAllPoints(row)
    row.band:SetColorTexture(Options.RGB("key"))
    row.band:SetAlpha(LIST_HOLDER_ALPHA)
  end
  if opts.remove then
    row.minus = Options.SmallButton(row, "-", LIST_BUTTON_SIZE)
    if list.minusOnRight then
      row.minus:SetPoint("RIGHT", row, "RIGHT", -LIST_GRIP_ROOM, 0)
    else
      row.minus:SetPoint("LEFT", row, "LEFT", 0, 0)
    end
    row.minus:SetScript("OnClick", function() list.Remove(row.key) end)
    Options.AddTip(row.minus, "Remove", function() return row.removeTip or LIST_REMOVE_TIP end, M)
  end
  if opts.switch then -- (left of the name, right of a minus on the left)
    local switch = opts.switch
    row.check = UI.Checkbox(row, nil, M)
    row.check:SetPoint("LEFT", row, "LEFT", list.switchLeft, 0)
    row.check:SetScript("OnClick", function(self) list.Switch(row.key, self:GetChecked() and true or false) end)
    local function Title()
      if not switch.title then return nil end
      return Core.SafeCall(M, list.context, switch.title, row.key, switch.isOn(row.key) and true or false)
    end
    local function Text()
      if type(switch.tip) == "function" then return Core.SafeCall(M, list.context, switch.tip, row.key) end
      return switch.tip
    end
    Options.AddTip(row.check, Title, Text, M)
  end
  if opts.rename then
    AddNameBox(list, row)
    row.note = Core.Theme.Text(row:CreateFontString(nil, "ARTWORK"), "dim")
    row.note:SetPoint("LEFT", row, "LEFT", list.nameLeft + list.nameWidth + 12, 0)
    row.note:SetPoint("RIGHT", row, "RIGHT", -list.rightRoom, 0) -- (a long note stops short of the controls)
    row.note:SetJustifyH("LEFT")
    row.note:SetWordWrap(false)
    UI.AddTip(row.note, { kind = "reveal", module = M, context = "showing a row's full note" })
  end
  if opts.move then
    row.grip = Options.Grip(row,
      Core.Guard(M, list.context, function() OnDragStart(list, row) end),
      Core.Guard(M, list.context, function() OnDrop(list) end))
    row.grip:SetPoint("RIGHT", row, "RIGHT", -2, 0)
  end
  list.rows[index] = row
  return row
end

-- The index-th row of the "you can add these" list under it
local function AvailableRow(list, index)
  local row = list.addRows[index]
  if row then return row end
  row = CreateFrame("Frame", nil, list)
  row:SetSize(list.rowWidth, list.rowHeight)
  row.plus = Options.SmallButton(row, "+", LIST_BUTTON_SIZE)
  row.plus:SetPoint("LEFT", row, "LEFT", 0, 0)
  row.plus:SetScript("OnClick", function() list.Add(row.key) end)
  Options.AddTip(row.plus, "Put back", function() return list.opts.addTip or LIST_ADD_TIP end, list.module)
  row.text = Core.Theme.Text(row:CreateFontString(nil, "ARTWORK"), "text")
  row.text:SetPoint("LEFT", row, "LEFT", LIST_BUTTON_ROOM, 0)
  list.addRows[index] = row
  return row
end

-- The list's index-th row shows `item`: its name (as text, or in its box), which controls it has, its note
local function RefreshRow(list, index, item)
  local row = ListRow(list, index)
  row.key, row.label, row.removeTip = item.key, item.label, item.removeTip
  row.text:SetText(item.label)
  local fixed = item.fixed and true or false
  local plain = fixed or (item.plain and true or false)
  if row.minus then row.minus:SetShown(not fixed and not item.keep) end
  if row.check then
    row.check:SetChecked(Core.SafeCall(list.module, list.context, list.opts.switch.isOn, item.key) and true or false)
  end
  if row.edit then
    row.edit:SetShown(not plain)
    row.text:SetShown(plain)
    if not (row.edit.HasFocus and row.edit:HasFocus()) then -- (never under what's being typed)
      row.edit:SetText(item.label)
      row.edit:SetCursorPosition(0)
    end
  end
  if list.opts.nested then -- a row inside another sits further in; its grip stays at the list's right edge
    local indent = (item.depth or 0) * LIST_INDENT
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", list, "TOPLEFT", indent, -(index - 1) * list.rowHeight)
    row:SetWidth(list.rowWidth - indent)
    row.band:SetShown(item.holds and true or false)
  end
  if row.note then
    row.note:SetText(item.note or "")
    row.note:SetTextColor(Options.RGB(item.bad and "bad" or "dim"))
  end
  row:Show()
end

-- Redraws the list from opts.items(), then the rows you can add under it (opts.available()), and sizes the frame
local function Refresh(list)
  local opts, rowHeight = list.opts, list.rowHeight
  local items = opts.items()
  for index, item in ipairs(items) do RefreshRow(list, index, item) end
  for index = #items + 1, #list.rows do list.rows[index]:Hide() end
  local height = #items * rowHeight
  local available = opts.available and opts.available() or {}
  local addTop = height + LIST_ADD_GAP -- where the rows you can add start
  if list.addTitle then
    list.addTitle:ClearAllPoints()
    list.addTitle:SetPoint("TOPLEFT", list, "TOPLEFT", 2, -addTop)
    list.addTitle:SetShown(#available > 0)
    addTop = addTop + LIST_TITLE_HEIGHT
  end
  for index, item in ipairs(available) do
    local row = AvailableRow(list, index)
    row.key = item.key
    row.text:SetText(item.label)
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", list, "TOPLEFT", 0, -(addTop + (index - 1) * rowHeight))
    row:Show()
  end
  for index = #available + 1, #list.addRows do list.addRows[index]:Hide() end
  if #available > 0 then height = addTop + #available * rowHeight end
  list:SetHeight(math.max(height, 1))
end

---@param page RoboTools.Page
---@param anchor RoboTools.Anchor
---@param opts table
---@return Frame list
function Options.ReorderList(page, anchor, opts)
  local list = CreateFrame("Frame", nil, opts.parent or page.panel)
  list.opts = opts
  list.module, list.context = opts.module or page.M, opts.context or "reordering a list"
  list.rowWidth, list.rowHeight = opts.width or LIST_WIDTH, opts.rowHeight or LIST_ROW_HEIGHT
  list:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -6)
  list:SetWidth(list.rowWidth)
  list.rows, list.addRows = {}, {}
  CreateDragParts(list, page)

  -- What the list can do, for the page as well as for its own rows (each change redraws the list after)
  function list.DropSlot(key, rowsDown) return DropSlot(list, key, rowsDown) end
  function list.MoveTo(key, index) RunChange(list, opts.move, key, index) end
  function list.Remove(key) RunChange(list, opts.remove, key) end
  function list.Rename(key, text) RunChange(list, opts.rename, key, text) end
  function list.Place(key, before, into) RunChange(list, opts.move, key, before, into) end
  function list.Add(key) RunChange(list, opts.add, key) end
  function list.Switch(key, on) RunChange(list, opts.switch.set, key, on) end
  function list.Refresh() Refresh(list) end

  if opts.availableTitle then
    list.addTitle = Core.Theme.Text(list:CreateFontString(nil, "ARTWORK"), "dim")
    list.addTitle:SetText(opts.availableTitle)
    list.addTitle:Hide()
  end

  -- Where a row's name starts: right of the minus. A nested list has its minus on the right instead, by the
  -- grip, so the left edge only shows what's inside what (and no two minuses sit stacked).
  list.minusOnRight = opts.nested and opts.remove and true or false
  list.nameLeft = (opts.remove and not list.minusOnRight) and LIST_BUTTON_ROOM or 2
  -- (a switch sits where the name would start, and the name moves right of it)
  list.switchLeft = list.nameLeft
  if opts.switch then list.nameLeft = list.switchLeft + UI.CHECKBOX_SIZE + 6 end
  -- (room on a row's right for the grip and, in a nested list, the minus)
  list.rightRoom = (opts.move and LIST_GRIP_ROOM or 4) + (list.minusOnRight and LIST_BUTTON_ROOM or 0)
  list.nameWidth = opts.nameWidth or LIST_NAME_WIDTH

  page:Loader(list.Refresh)
  return list
end
