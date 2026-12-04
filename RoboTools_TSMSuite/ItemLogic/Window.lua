-- Flag Editor: the window. Left: search, the RoboTools defaults (read-only) and your own sources, + New.
-- Right: the picked source as a notebook cell (Python): Run, Copy to my own, Copy as TSM, a test item, and Run's
-- output (the value, what it saves, variable changes, each line's value), then Save & Reload, Delete and Undo last
-- save along the bottom (each asks first in a popup on this window). Built from the core's UI; every
-- question about TSM goes to the module's logic (ItemLogic.lua).

local _, ns = ...
local Core, M = ns.Core, ns.ItemLogic
local UI, Theme, Item = Core.UI, Core.Theme, Core.Item
local SIZE = Theme.SIZE

local WINDOW_NAME = "RoboToolsItemLogic"
local WINDOW_WIDTH, WINDOW_HEIGHT = 900, 600
local WINDOW_MIN_WIDTH, WINDOW_MIN_HEIGHT = 720, 480
local EDGE = 12 -- the window's edge to what's in it
local LIST_WIDTH = 200
local BOX_PAD = 8 -- in from a box's outline to what's in it
local BOX_GAP = 8 -- between the list's box and the pane's box
local BODY_TOP = 36 -- the window's top edge to the boxes (under the title)
local LIST_BOX_WIDTH = LIST_WIDTH + 2 * BOX_PAD
local LIST_ROW_HEIGHT, CODE_ROW_HEIGHT, CODE_INDENT = 20, 17, 14
local CELL_HEIGHT = 190
local VALUE_WIDTH = 220 -- the room each line's value gets on the right
local TEST_SLOT_SIZE = 26
local DIMMED_ALPHA = 0.4 -- a branch TSM didn't take
local ANYTHING = "%S" -- a cell with anything but spaces in it

local win
local selected -- the source on screen (its name), or nil
local runForCell -- the cell text the last Run was for

-- The text colors in Run's output and the list, from the theme
local function Gold() return Theme.Code("accent") end
local function Dim() return Theme.Code("textDim") end
local function Bad() return Theme.Code("negative") end
local function Good() return Theme.Code("positive") end

-- Light syntax colors for the breakdown: Python's if / else in the accent color
local function Paint(text)
  local gold = Gold()
  return (text:gsub("^(if )", gold .. "%1|r"):gsub("^(else)", gold .. "%1|r"):gsub("( if )", gold .. "%1|r")
    :gsub("( else )", gold .. "%1|r"):gsub("None", gold .. "None|r"))
end

-- ============================================================================
-- Left: the list
-- ============================================================================

local listRows = {}
M.listRows = listRows

local function ListRowFor(index)
  if listRows[index] then return listRows[index] end
  local row = CreateFrame("Button", nil, win.listChild)
  row:SetHeight(LIST_ROW_HEIGHT)
  UI.HoverFill(row)
  row.text = Theme.Text(row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
  row.text:SetPoint("LEFT", 6, 0)
  row.text:SetPoint("RIGHT", -4, 0)
  row.text:SetJustifyH("LEFT")
  row.text:SetWordWrap(false)
  row:SetScript("OnEnter", function(self) if self.key then UI.SetHover(self, true) end end)
  row:SetScript("OnLeave", function(self) UI.SetHover(self, self.key == selected) end)
  row:SetScript("OnClick", Core.Guard(M, "picking a source", function(self)
    if self.key then M.Select(self.key) end
  end))
  listRows[index] = row
  return row
end

local function DrawList()
  local filter = (win.search:GetText() or ""):lower()
  local listing = M.Listing()
  local entries = {}
  local function AddGroup(title, names, markNew)
    local shown = {}
    for _, name in ipairs(names) do
      if filter == "" or name:find(filter, 1, true) then shown[#shown + 1] = name end
    end
    if #shown == 0 then return end
    entries[#entries + 1] = { header = true, text = title }
    for _, name in ipairs(shown) do
      entries[#entries + 1] = { key = name, text = name .. (markNew and M.drafts[name] and (Dim() .. "  new|r") or "") }
    end
  end
  AddGroup("RoboTools defaults", listing.defaults, false)
  AddGroup("Your sources", listing.yours, true)
  for index, entry in ipairs(entries) do
    local row = ListRowFor(index)
    row.key = entry.key
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", win.listChild, "TOPLEFT", 0, -(index - 1) * LIST_ROW_HEIGHT)
    row:SetPoint("TOPRIGHT", win.listChild, "TOPRIGHT", 0, -(index - 1) * LIST_ROW_HEIGHT)
    Theme.Text(row.text, entry.header and "header" or "text")
    row.text:SetText(entry.text)
    UI.SetHover(row, entry.key ~= nil and entry.key == selected)
    row:Show()
  end
  for index = #entries + 1, #listRows do listRows[index]:Hide() end
  UI.SetListHeight(win.listScroll, win.listChild, #entries * LIST_ROW_HEIGHT)
  win.listEntries = entries
end

-- ============================================================================
-- Right: the notebook cell and Run's output
-- ============================================================================

local codeRows = {}
M.codeRows = codeRows

local function CodeRowFor(index)
  if codeRows[index] then return codeRows[index] end
  local row = CreateFrame("Frame", nil, win.codeChild)
  row:SetHeight(CODE_ROW_HEIGHT)
  row.code = Theme.Text(row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
  row.code:SetJustifyH("LEFT")
  row.code:SetWordWrap(false)
  row.value = Theme.Text(row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "number")
  row.value:SetPoint("RIGHT", row, "RIGHT", -4, 0)
  row.value:SetWidth(VALUE_WIDTH)
  row.value:SetJustifyH("RIGHT")
  row.value:SetWordWrap(false)
  codeRows[index] = row
  return row
end

-- What a line's value column says, colored: a value (dim when TSM has none), or a comparison with its answer
local VERDICT_TEXT = { yes = function() return Good() .. "yes|r" end, no = function() return Bad() .. "no|r" end,
  none = function() return Dim() .. "no value|r" end }
local function ValueText(line)
  if not line.value then return "" end
  if line.verdict then return ("%s: %s"):format(line.value, VERDICT_TEXT[line.verdict]()) end
  if line.empty then return Dim() .. line.value .. "|r" end
  return line.value
end

local function ShowLines(lines)
  lines = lines or {}
  for index, line in ipairs(lines) do
    local row = CodeRowFor(index)
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", win.codeChild, "TOPLEFT", 0, -(index - 1) * CODE_ROW_HEIGHT)
    row:SetPoint("TOPRIGHT", win.codeChild, "TOPRIGHT", 0, -(index - 1) * CODE_ROW_HEIGHT)
    row.code:ClearAllPoints()
    row.code:SetPoint("LEFT", row, "LEFT", 4 + line.depth * CODE_INDENT, 0)
    row.code:SetPoint("RIGHT", row.value, "LEFT", -8, 0)
    row.code:SetText(Paint(line.text))
    row.value:SetText(ValueText(line))
    row:SetAlpha(line.dim and DIMMED_ALPHA or 1)
    row:Show()
  end
  for index = #lines + 1, #codeRows do codeRows[index]:Hide() end
  UI.SetListHeight(win.codeScroll, win.codeChild, #lines * CODE_ROW_HEIGHT)
  win.lines = lines
end

-- The output text for a run: the value, what it saves, each variable it adds or changes, and anything wrong
local function RunText(run)
  local formats = M.Formats()
  local out = {}
  local _, itemString = M.TestItem()
  if itemString then
    out[#out + 1] = Gold() .. "Value:|r " .. M.Format(run.value, run.format or M.Kind(run.result, formats))
  end
  out[#out + 1] = Gold() .. "Saves as:|r " .. Dim() .. run.text .. "|r"
  for _, uvar in ipairs(run.uvars) do
    local status
    if uvar.status == "new" then
      status = Good() .. "new|r"
    elseif uvar.status == "changed" then
      status = Gold() .. "was " .. tostring(uvar.old) .. "|r"
    else
      status = Dim() .. "unchanged|r"
    end
    local shared = (#uvar.usedBy > 0 and uvar.status ~= "same")
      and (Bad() .. "  also changes " .. table.concat(uvar.usedBy, ", ") .. "|r") or ""
    local value = itemString and ("  = " .. M.Format(uvar.value, uvar.format or M.Kind(uvar.tree, formats))) or ""
    out[#out + 1] = ("%s = %s  %s%s%s"):format(uvar.name, uvar.text, status, value, shared)
  end
  if not run.valid then out[#out + 1] = Bad() .. "TSM won't take it: " .. tostring(run.why) .. "|r" end
  if run.whyNot then out[#out + 1] = Gold() .. run.whyNot .. "|r" end
  return table.concat(out, "\n")
end

-- Runs the cell on screen and shows the output
function M.RunCell()
  if not (win and selected) then return end
  local cell = win.cell:GetText() or ""
  M.SetCell(selected, cell)
  runForCell = cell
  win.run = nil
  if not cell:find(ANYTHING) then -- a new source, nothing written yet
    win.output:SetText(Dim() .. "Write the formula on the last line (name = value lines above it become " ..
      "variables), then Run.|r")
    ShowLines({})
    M.FitButtons()
    return
  end
  local _, itemString = M.TestItem()
  local run, err, line = M.Run(selected, cell, itemString)
  win.run = run
  if not run then
    win.output:SetText(Bad() .. ("Line %s: %s"):format(tostring(line or "?"), tostring(err)) .. "|r")
    ShowLines({})
  else
    win.output:SetText(RunText(run))
    ShowLines(run.lines)
  end
  M.FitButtons()
end

local function DrawSource(name)
  win.empty:Hide()
  win.pane:Show()
  local badge = M.IsDefault(name) and (Dim() .. "  default, read-only|r")
    or (M.drafts[name] and (Dim() .. "  new, not saved yet|r") or "")
  win.sourceName:SetText(name .. badge)
  local link, itemString = M.TestItem()
  win.testIcon:SetTexture(itemString and Item.Icon(itemString) or nil)
  win.testText:SetText(link and ("Test item: " .. link)
    or (Dim() .. "Shift-click an item, or drop one here, to see values.|r"))
  win.clearTest:SetShown(link ~= nil)
  if win.cellFor ~= name or win.cell:HasFocus() ~= true then
    win.cell:SetText(M.Cell(name))
    win.cellFor = name
  end
  M.RunCell()
end

-- ============================================================================
-- Save, Delete, Undo: each asks in a popup on the window, saying what will change; yes writes and reloads
-- ============================================================================

local SAVE_POPUP, DELETE_POPUP, UNDO_POPUP = "ROBOTOOLS_LOGIC_SAVE", "ROBOTOOLS_LOGIC_DELETE", "ROBOTOOLS_LOGIC_UNDO"
local KEPT_LINE = "A backup is kept: Undo last save puts it back.\n\nYour UI will reload."

-- Runs write(data); reloads when it worked, else says why. The reload comes straight away: this runs inside the
-- confirm popup's Accept (see UI.Reload).
local function WriteThen(write)
  return function(_, data)
    local ok, why = write(data)
    if ok then UI.Reload() else M:Print(why) end
  end
end

local function CreatePopups()
  local window = function() return win end
  UI.Confirm(SAVE_POPUP, "Save to TSM?\n\n%s\n\n" .. KEPT_LINE,
    WriteThen(function(data) return M.Save(data.name, data.run) end),
    { accept = "Save & Reload", module = M, context = "saving a source to TSM", window = window })
  UI.Confirm(DELETE_POPUP, "Delete %s from TSM?\n\n" .. KEPT_LINE,
    WriteThen(function(data) return M.Delete(data.name) end),
    { accept = DELETE or "Delete", module = M, context = "deleting a source from TSM", window = window })
  UI.Confirm(UNDO_POPUP, "%s\n\nYour UI will reload.", WriteThen(function() return M.Undo() end),
    { accept = "Undo & Reload", module = M, context = "undoing the last save", window = window })
end

-- Save & Reload: asks with the list of what it writes, or says why it can't
function M.AskSave()
  if not selected then return end
  M.RunCell() -- (what's in the cell now is what gets saved)
  local writes, why = M.SavePlan(selected, win.run)
  if not writes then
    M:Print(why)
    return
  end
  UI.ShowConfirm(SAVE_POPUP, M.PlanText(writes), nil, { name = selected, run = win.run })
end

-- Delete: a new one is just dropped; a saved one asks first
function M.AskDelete()
  if not selected then return end
  local ok, why = M.CanDelete(selected)
  if not ok then
    M:Print(why)
    return
  end
  if not M.IsSaved(selected) then
    M.Delete(selected)
    M.Select(nil)
    return
  end
  UI.ShowConfirm(DELETE_POPUP, selected, nil, { name = selected })
end

-- Undo last save: asks with what it puts back
function M.AskUndo()
  local text = M.UndoText()
  if not text then
    M:Print("There's nothing to undo.")
    return
  end
  UI.ShowConfirm(UNDO_POPUP, text)
end

-- Which of the bottom row's buttons can do something now (after a Run: Save needs one TSM takes)
function M.FitButtons()
  win.save:SetEnabled(selected ~= nil and M.SavePlan(selected, win.run) ~= nil)
  win.delete:SetEnabled(selected ~= nil and M.CanDelete(selected) == true)
  win.undo:SetEnabled(M.LastBackup() ~= nil)
end

-- ============================================================================
-- The window
-- ============================================================================

local function SmallButton(parent, text, width)
  local button = UI.Button(parent, width)
  button:SetText(text)
  return button
end

local function CreateWindow()
  win = CreateFrame("Frame", WINDOW_NAME, UIParent, UI.BACKDROP_TEMPLATE)
  M.win = win
  win:SetSize(WINDOW_WIDTH, WINDOW_HEIGHT)
  win:SetPoint("CENTER")
  win:SetFrameStrata("DIALOG")
  win:SetClampedToScreen(true)
  win:EnableMouse(true)
  win:SetMovable(true)
  win:RegisterForDrag("LeftButton")
  win:SetScript("OnDragStart", win.StartMoving)
  win:SetScript("OnDragStop", win.StopMovingOrSizing)
  win:Hide()
  UI.WindowBox(win)
  UI.CloseOnEscape(WINDOW_NAME)

  win.close = UI.CloseButton(win, function() win:Hide() end, M, "closing the Flag Editor")
  win.close:SetPoint("TOPRIGHT", win, "TOPRIGHT", -SIZE.pad, -SIZE.pad)
  win.title = Theme.Text(win:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "title")
  win.title:SetPoint("TOPLEFT", win, "TOPLEFT", EDGE, -EDGE)
  win.title:SetText("Flag Editor")

  -- Two boxes with the theme's outline hold the two halves, like the settings window's: the list down the left,
  -- the picked source on the right. (Made before what goes in them, so they sit behind it.)
  win.listBox = CreateFrame("Frame", nil, win, UI.BACKDROP_TEMPLATE)
  win.listBox:SetPoint("TOPLEFT", win, "TOPLEFT", EDGE, -BODY_TOP)
  win.listBox:SetPoint("BOTTOMLEFT", win, "BOTTOMLEFT", EDGE, EDGE)
  win.listBox:SetWidth(LIST_BOX_WIDTH)
  UI.SectionBox(win.listBox)
  win.paneBox = CreateFrame("Frame", nil, win, UI.BACKDROP_TEMPLATE)
  win.paneBox:SetPoint("TOPLEFT", win.listBox, "TOPRIGHT", BOX_GAP, 0)
  win.paneBox:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", -EDGE, EDGE)
  UI.SectionBox(win.paneBox)

  -- Left: search, the list, + New
  win.search = UI.SearchBox(win, { hint = "Search sources", module = M, context = "searching sources",
    onChange = function() DrawList() end })
  win.search:SetPoint("TOPLEFT", win.listBox, "TOPLEFT", BOX_PAD, -BOX_PAD)
  win.search:SetWidth(LIST_WIDTH)
  win.search:SetScript("OnEscapePressed", function(self)
    self:SetSearch("")
    self:ClearFocus()
    DrawList()
  end)
  win.new = SmallButton(win, "+ New source", LIST_WIDTH)
  win.new:SetPoint("BOTTOMLEFT", win.listBox, "BOTTOMLEFT", BOX_PAD, BOX_PAD)
  win.newPopup = UI.TextPopup("RoboToolsItemLogicNew", { module = M, context = "starting a new source",
    window = function() return win end })
  win.new:SetScript("OnClick", Core.Guard(M, "starting a new source", function()
    win.newPopup:Ask("New source: a name, letters only", "", function(text)
      local name, why = M.NewSource(text)
      if not name then
        M:Print(why)
        return
      end
      M.Select(name)
    end)
  end))
  win.listScroll, win.listChild = UI.ScrollList(win, UI.ListWidth(LIST_WIDTH))
  win.listScroll:SetPoint("TOPLEFT", win.search, "BOTTOMLEFT", 0, -6)
  win.listScroll:SetPoint("BOTTOMRIGHT", win.new, "TOPRIGHT", -SIZE.gutter, 6)

  -- Right: nothing picked, or the notebook
  local paneLeft = EDGE + LIST_BOX_WIDTH + BOX_GAP + BOX_PAD -- (where the pane starts, at the default width)
  win.empty = Theme.Text(win.paneBox:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "dim")
  win.empty:SetPoint("TOPLEFT", win.paneBox, "TOPLEFT", BOX_PAD + 4, -(BOX_PAD + 8))
  win.empty:SetText("Pick a source on the left.")
  local pane = CreateFrame("Frame", nil, win)
  win.pane = pane
  pane:SetPoint("TOPLEFT", win.paneBox, "TOPLEFT", BOX_PAD, -BOX_PAD)
  pane:SetPoint("BOTTOMRIGHT", win.paneBox, "BOTTOMRIGHT", -BOX_PAD, BOX_PAD)
  win.sourceName = Theme.Text(pane:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "header")
  win.sourceName:SetPoint("TOPLEFT", pane, "TOPLEFT", 0, -4)
  win.copyTSM = SmallButton(pane, "Copy as TSM", 100)
  win.copyTSM:SetPoint("TOPRIGHT", pane, "TOPRIGHT", 0, 0)
  win.copyTSM:SetScript("OnClick", Core.Guard(M, "copying a source", function()
    local text = win.run and win.run.text or M.Sources()[selected] or ""
    UI.OpenCopyWindow(selected, text)
  end))
  UI.AddTip(win.copyTSM, "Copy as TSM", "The source as TSM's own one-line text, to paste into TSM.", M)
  win.copyOwn = SmallButton(pane, "Copy to my own", 120)
  win.copyOwn:SetPoint("RIGHT", win.copyTSM, "LEFT", -6, 0)
  win.copyOwn:SetScript("OnClick", Core.Guard(M, "copying a source to your own", function()
    local name, why = M.Copy(selected)
    if not name then
      M:Print(why)
      return
    end
    M.Select(name)
  end))
  UI.AddTip(win.copyOwn, "Copy to my own", "Makes a source of yours with the same logic. Defaults never change: " ..
    "change your copy instead.", M)
  win.runButton = SmallButton(pane, "Run", 64)
  win.runButton:SetPoint("RIGHT", win.copyOwn, "LEFT", -6, 0)
  win.runButton:SetScript("OnClick", Core.Guard(M, "running a cell", function() M.RunCell() end))
  win.revert = SmallButton(pane, "Revert", 64)
  win.revert:SetPoint("RIGHT", win.runButton, "LEFT", -6, 0)
  win.revert:SetScript("OnClick", Core.Guard(M, "reverting a cell", function()
    M.Revert(selected)
    win.cellFor = nil
    M.Redraw()
  end))
  UI.AddTip(win.revert, "Revert", "Puts the cell back to what TSM has (a new source goes back to empty, a copy " ..
    "to what it was copied from).", M)

  -- The cell: a multi-line Python box. The box itself is what scrolls (a multi-line box only draws and grows
  -- with its text as the scroll frame's own child).
  local cellFrame = CreateFrame("Frame", nil, pane, UI.BACKDROP_TEMPLATE)
  cellFrame:SetPoint("TOPLEFT", pane, "TOPLEFT", 0, -30)
  cellFrame:SetPoint("TOPRIGHT", pane, "TOPRIGHT", 0, -30)
  cellFrame:SetHeight(CELL_HEIGHT)
  UI.InputBox(cellFrame)
  local cellScroll = UI.ScrollList(cellFrame, 1)
  cellScroll:SetPoint("TOPLEFT", cellFrame, "TOPLEFT", SIZE.pad, -6)
  cellScroll:SetPoint("BOTTOMRIGHT", cellFrame, "BOTTOMRIGHT", -SIZE.gutter, 6)
  local cell = CreateFrame("EditBox", nil, cellScroll)
  cell:SetMultiLine(true)
  cell:SetAutoFocus(false)
  cell:SetMaxLetters(0)
  cell:SetFontObject(Theme.Font("text"))
  local function PaintCell() cell:SetTextColor(Theme.Color("text")) end
  Theme.OnRefresh(PaintCell)
  PaintCell()
  cell:SetWidth(WINDOW_WIDTH - paneLeft - EDGE - BOX_PAD - SIZE.gutter - SIZE.pad)
  cellScroll:SetScrollChild(cell)
  cellScroll:HookScript("OnSizeChanged", function(_, width)
    if type(width) == "number" and width > 0 then cell:SetWidth(width) end
  end)
  cell:SetScript("OnSizeChanged", function(self)
    cellScroll.contentHeight = self:GetHeight() or 0
    UI.FitScrollBar(cellScroll)
  end)
  cell:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  local function Edited(self)
    if M.IsDefault(selected) then -- a default is read-only: typing puts it back
      self:SetText(M.Cell(selected))
      return
    end
    M.SetCell(selected, self:GetText())
    win.output:SetText(Dim() .. "Edited: Run to see the result.|r")
    win.save:SetEnabled(true) -- (Save runs it first, and says why when TSM won't take it)
  end
  cell:SetScript("OnTextChanged", Core.Guard(M, "editing a cell", function(self, typedByPlayer)
    if typedByPlayer and selected then Edited(self) end
  end))
  -- Tab indents 4 spaces, like a Python editor (instead of leaving the box)
  cell:SetScript("OnTabPressed", Core.Guard(M, "indenting a cell", function(self)
    if selected and not M.IsDefault(selected) then
      self:Insert("    ")
      Edited(self)
    end
  end))
  cellFrame:EnableMouse(true)
  cellFrame:SetScript("OnMouseDown", function() cell:SetFocus() end)
  win.cell, win.cellFrame = cell, cellFrame

  -- Test item: shift-click one, drop one on the slot, or clear it
  local slot = CreateFrame("Button", nil, pane, UI.BACKDROP_TEMPLATE)
  win.testSlot = slot
  slot:SetSize(TEST_SLOT_SIZE, TEST_SLOT_SIZE)
  slot:SetPoint("TOPLEFT", cellFrame, "BOTTOMLEFT", 0, -10)
  UI.InputBox(slot)
  win.testIcon = slot:CreateTexture(nil, "ARTWORK")
  win.testIcon:SetPoint("TOPLEFT", 3, -3)
  win.testIcon:SetPoint("BOTTOMRIGHT", -3, 3)
  local function Drop()
    if not GetCursorInfo then return end
    local kind, _, link = GetCursorInfo()
    if kind == "item" and link then
      M.SetTestItem(link)
      if ClearCursor then ClearCursor() end
    end
  end
  slot:SetScript("OnReceiveDrag", Core.Guard(M, "picking a test item", Drop))
  slot:SetScript("OnClick", Core.Guard(M, "picking a test item", Drop))
  win.testText = Theme.Text(pane:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
  win.testText:SetPoint("LEFT", slot, "RIGHT", 8, 0)
  win.clearTest = SmallButton(pane, "Clear", 60)
  win.clearTest:SetPoint("LEFT", win.testText, "RIGHT", 10, 0)
  win.clearTest:SetScript("OnClick", Core.Guard(M, "clearing the test item", function() M.SetTestItem(nil) end))

  -- The bottom row: what writes into TSM. Each asks first, saying what changes, and keeps a backup.
  win.save = SmallButton(pane, "Save & Reload", 110)
  win.save:SetPoint("BOTTOMLEFT", pane, "BOTTOMLEFT", 0, 0)
  win.save:SetScript("OnClick", Core.Guard(M, "saving a source", function() M.AskSave() end))
  UI.AddTip(win.save, "Save & Reload", "Writes this source (and any variable it adds or changes) into TSM, then " ..
    "reloads. It asks first, and Undo last save puts it back.", M)
  win.delete = SmallButton(pane, "Delete", 70)
  win.delete:SetPoint("LEFT", win.save, "RIGHT", 6, 0)
  win.delete:SetScript("OnClick", Core.Guard(M, "deleting a source", function() M.AskDelete() end))
  UI.AddTip(win.delete, "Delete", "Takes this source out of TSM (a new one that was never saved is just dropped). " ..
    "Not for a default, or a source others read.", M)
  win.undo = SmallButton(pane, "Undo last save", 120)
  win.undo:SetPoint("BOTTOMRIGHT", pane, "BOTTOMRIGHT", 0, 0)
  win.undo:SetScript("OnClick", Core.Guard(M, "undoing the last save", function() M.AskUndo() end))
  UI.AddTip(win.undo, "Undo last save", "Puts back what the last Save or Delete changed in TSM, then reloads. " ..
    "Again goes one further back.", M)

  -- Run's output, then each line's value
  win.output = Theme.Text(pane:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
  win.output:SetPoint("TOPLEFT", slot, "BOTTOMLEFT", 0, -10)
  win.output:SetPoint("RIGHT", pane, "RIGHT", 0, 0)
  win.output:SetJustifyH("LEFT")
  win.output:SetWordWrap(true)
  win.codeScroll, win.codeChild = UI.ScrollList(pane, 1)
  win.codeScroll:SetPoint("TOPLEFT", win.output, "BOTTOMLEFT", 0, -8)
  win.codeScroll:SetPoint("BOTTOMRIGHT", win.undo, "TOPRIGHT", -SIZE.gutter, 8)
  win.codeScroll:HookScript("OnSizeChanged", function(_, width)
    if type(width) == "number" and width > 0 then win.codeChild:SetWidth(width) end
  end)

  CreatePopups()
  win.grip = UI.SavedSizeGrip(win, WINDOW_NAME, { module = M, context = "resizing the Flag Editor",
    sizes = function() return M.db.global.sizes end, minWidth = WINDOW_MIN_WIDTH, minHeight = WINDOW_MIN_HEIGHT,
    defaultWidth = WINDOW_WIDTH, defaultHeight = WINDOW_HEIGHT })
end

-- Draws the window again for what's picked (the list, then the cell and its run)
function M.Redraw()
  if not (win and win:IsShown()) then return end
  local listing = M.Listing()
  local known = false
  for _, names in ipairs({ listing.defaults, listing.yours }) do
    for _, name in ipairs(names) do
      if name == selected then known = true end
    end
  end
  if not known then selected = nil end
  DrawList()
  if selected then
    DrawSource(selected)
  else
    win.pane:Hide()
    win.empty:Show()
  end
end

function M.IsOpen()
  return win ~= nil and win:IsShown()
end

-- Through the core, so no other module calls this one: another module's button (the sidebar's Logic, on a flag's
-- row) opens the window on that flag, and the item picked in the sidebar becomes the test item
local offered = false
function M.OfferToOthers()
  UI.SetLogicEditor({ module = M, open = function(flagKey) M.Open(M.FlagSource(flagKey)) end })
  if offered then return end -- (one listener a session)
  offered = true
  UI.OnPickedItem(Core.Guard(M, "following the item picked in the sidebar", function(link) M.SetTestItem(link) end))
end

-- Opens the window, on a source when name is one TSM has (or a new one of yours)
function M.Open(name)
  if not win then CreateWindow() end
  Theme.Refresh()
  if name and name ~= "" and (M.Sources()[name] or M.drafts[name]) then selected = name end
  if not selected then -- nothing asked for: the first default flag, else your first source
    local listing = M.Listing()
    selected = listing.defaults[1] or listing.yours[1]
  end
  win:Show()
  M.Redraw()
end

-- Picks a source (nil = none) and redraws
function M.Select(name)
  selected = name
  if win then win.cellFor = nil end
  M.Redraw()
end
