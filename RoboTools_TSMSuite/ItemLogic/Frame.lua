-- Flag Editor: the window's frames. Window.lua says what the window shows and what a click does; this file builds
-- the window once, lays it out and hands each click or key to the module (M.RunCell, M.AskSave, M.OnCellEdited...).
-- (The rows of the list and of Run's lines are made in Window.lua, as they are needed.)
-- Left: search, the list, + New source. Right: the picked source's name and buttons, its cell, the test item,
-- Run's output with each line's value, and the bottom row that writes into TSM.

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
local PANE_LEFT = EDGE + LIST_BOX_WIDTH + BOX_GAP + BOX_PAD -- where the pane starts, at the default width
local CELL_HEIGHT = 190
local TEST_SLOT_SIZE = 26

local function SmallButton(parent, text, width)
  local button = UI.Button(parent, width)
  button:SetText(text)
  return button
end

-- The window itself: a box you can drag, with its close X and title
local function CreateWindowFrame()
  local win = CreateFrame("Frame", WINDOW_NAME, UIParent, UI.BACKDROP_TEMPLATE)
  M.win = win
  win:SetSize(WINDOW_WIDTH, WINDOW_HEIGHT)
  win:SetPoint("CENTER")
  win:SetFrameStrata("DIALOG")
  win:SetClampedToScreen(true)
  UI.AddWindowMouse(win, M)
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
  return win
end

-- Two boxes with the theme's outline hold the two halves, like the settings window's: the list down the left,
-- the picked source on the right. (Made before what goes in them, so they sit behind it.)
local function AddBoxes(win)
  win.listBox = CreateFrame("Frame", nil, win, UI.BACKDROP_TEMPLATE)
  win.listBox:SetPoint("TOPLEFT", win, "TOPLEFT", EDGE, -BODY_TOP)
  win.listBox:SetPoint("BOTTOMLEFT", win, "BOTTOMLEFT", EDGE, EDGE)
  win.listBox:SetWidth(LIST_BOX_WIDTH)
  UI.SectionBox(win.listBox)
  win.paneBox = CreateFrame("Frame", nil, win, UI.BACKDROP_TEMPLATE)
  win.paneBox:SetPoint("TOPLEFT", win.listBox, "TOPRIGHT", BOX_GAP, 0)
  win.paneBox:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", -EDGE, EDGE)
  UI.SectionBox(win.paneBox)
end

-- Left: search, the list, + New
local function AddList(win)
  win.search = UI.SearchBox(win, { hint = "Search sources", module = M, context = "searching sources",
    onChange = function() M.RefreshList() end })
  win.search:SetPoint("TOPLEFT", win.listBox, "TOPLEFT", BOX_PAD, -BOX_PAD)
  win.search:SetWidth(LIST_WIDTH)
  win.search:SetScript("OnEscapePressed", function(self)
    self:SetSearch("")
    self:ClearFocus()
    M.RefreshList()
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
end

-- Right: the line shown while nothing is picked, then the pane (the frame everything about the picked source sits
-- on) with the source's name and its buttons
local function AddPane(win)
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
    local selected = M.SelectedSource()
    local text = win.run and win.run.text or M.Sources()[selected] or ""
    UI.OpenCopyWindow(selected, text)
  end))
  UI.AddTip(win.copyTSM, { text = "The source as TSM's own one-line text, to paste into TSM.", module = M })
  win.copyOwn = SmallButton(pane, "Copy to my own", 120)
  win.copyOwn:SetPoint("RIGHT", win.copyTSM, "LEFT", -6, 0)
  win.copyOwn:SetScript("OnClick", Core.Guard(M, "copying a source to your own", function()
    local name, why = M.Copy(M.SelectedSource())
    if not name then
      M:Print(why)
      return
    end
    M.Select(name)
  end))
  UI.AddTip(win.copyOwn, { text = "Makes a source of yours with the same logic. Defaults never change: " ..
    "change your copy instead.", module = M })
  win.runButton = SmallButton(pane, "Run", 64)
  win.runButton:SetPoint("RIGHT", win.copyOwn, "LEFT", -6, 0)
  win.runButton:SetScript("OnClick", Core.Guard(M, "running a cell", function() M.RunCell() end))
  win.revert = SmallButton(pane, "Revert", 64)
  win.revert:SetPoint("RIGHT", win.runButton, "LEFT", -6, 0)
  win.revert:SetScript("OnClick", Core.Guard(M, "reverting a cell", function()
    M.Revert(M.SelectedSource())
    win.cellFor = nil
    M.Refresh()
  end))
  UI.AddTip(win.revert, { text = "Puts the cell back to what TSM has (a new source goes back to empty, a copy " ..
    "to what it was copied from).", module = M })
end

-- The cell: a multi-line Python box. The box itself is what scrolls (a multi-line box only draws and grows
-- with its text as the scroll frame's own child).
local function AddCell(win)
  local pane = win.pane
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
  cell:SetWidth(WINDOW_WIDTH - PANE_LEFT - EDGE - BOX_PAD - SIZE.gutter - SIZE.pad)
  cellScroll:SetScrollChild(cell)
  cellScroll:HookScript("OnSizeChanged", function(_, width)
    if type(width) == "number" and width > 0 then cell:SetWidth(width) end
  end)
  cell:SetScript("OnSizeChanged", function(self)
    cellScroll.contentHeight = self:GetHeight() or 0
    UI.FitScrollBar(cellScroll)
  end)
  cell:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  cell:SetScript("OnTextChanged", Core.Guard(M, "editing a cell", function(_, typedByPlayer)
    if typedByPlayer and M.SelectedSource() then M.OnCellEdited() end
  end))
  -- Tab indents 4 spaces, like a Python editor (instead of leaving the box)
  cell:SetScript("OnTabPressed", Core.Guard(M, "indenting a cell", function(self)
    local selected = M.SelectedSource()
    if selected and not M.IsDefault(selected) then
      self:Insert("    ")
      M.OnCellEdited()
    end
  end))
  cellFrame:EnableMouse(true)
  cellFrame:SetScript("OnMouseDown", function() cell:SetFocus() end)
  win.cell, win.cellFrame = cell, cellFrame
end

-- Test item: shift-click one, drop one on the slot, or clear it
local function AddTestItem(win)
  local pane = win.pane
  local slot = CreateFrame("Button", nil, pane, UI.BACKDROP_TEMPLATE)
  win.testSlot = slot
  slot:SetSize(TEST_SLOT_SIZE, TEST_SLOT_SIZE)
  slot:SetPoint("TOPLEFT", win.cellFrame, "BOTTOMLEFT", 0, -10)
  UI.InputBox(slot)
  win.testIcon = slot:CreateTexture(nil, "ARTWORK")
  win.testIcon:SetPoint("TOPLEFT", 3, -3)
  win.testIcon:SetPoint("BOTTOMRIGHT", -3, 3)
  local function Drop()
    local link = Item.CursorLink()
    if link then
      M.SetTestItem(link)
      Item.ClearCursor()
    end
  end
  slot:SetScript("OnReceiveDrag", Core.Guard(M, "picking a test item", Drop))
  slot:SetScript("OnClick", Core.Guard(M, "picking a test item", Drop))
  win.testText = Theme.Text(pane:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
  win.testText:SetPoint("LEFT", slot, "RIGHT", 8, 0)
  win.clearTest = SmallButton(pane, "Clear", 60)
  win.clearTest:SetPoint("LEFT", win.testText, "RIGHT", 10, 0)
  win.clearTest:SetScript("OnClick", Core.Guard(M, "clearing the test item", function() M.SetTestItem(nil) end))
end

-- The bottom row: what writes into TSM. Each asks first, saying what changes, and keeps a backup.
local function AddBottomRow(win)
  local pane = win.pane
  win.save = SmallButton(pane, "Save & Reload", 110)
  win.save:SetPoint("BOTTOMLEFT", pane, "BOTTOMLEFT", 0, 0)
  win.save:SetScript("OnClick", Core.Guard(M, "saving a source", function() M.AskSave() end))
  UI.AddTip(win.save, { text = "Writes this source (and any variable it adds or changes) into TSM, then " ..
    "reloads. It asks first, and Undo last save puts it back.", module = M })
  win.delete = SmallButton(pane, "Delete", 70)
  win.delete:SetPoint("LEFT", win.save, "RIGHT", 6, 0)
  win.delete:SetScript("OnClick", Core.Guard(M, "deleting a source", function() M.AskDelete() end))
  UI.AddTip(win.delete, { text = "Takes this source out of TSM (a new one that was never saved is just dropped). " ..
    "Not for a default, or a source others read.", module = M })
  win.undo = SmallButton(pane, "Undo last save", 120)
  win.undo:SetPoint("BOTTOMRIGHT", pane, "BOTTOMRIGHT", 0, 0)
  win.undo:SetScript("OnClick", Core.Guard(M, "undoing the last save", function() M.AskUndo() end))
  UI.AddTip(win.undo, { text = "Puts back what the last Save or Delete changed in TSM, then reloads. " ..
    "Again goes one further back.", module = M })
end

-- Run's output, then each line's value (between the test item and the bottom row)
local function AddOutput(win)
  local pane = win.pane
  win.output = Theme.Text(pane:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
  win.output:SetPoint("TOPLEFT", win.testSlot, "BOTTOMLEFT", 0, -10)
  win.output:SetPoint("RIGHT", pane, "RIGHT", 0, 0)
  win.output:SetJustifyH("LEFT")
  win.output:SetWordWrap(true)
  win.codeScroll, win.codeChild = UI.ScrollList(pane, 1)
  win.codeScroll:SetPoint("TOPLEFT", win.output, "BOTTOMLEFT", 0, -8)
  win.codeScroll:SetPoint("BOTTOMRIGHT", win.undo, "TOPRIGHT", -SIZE.gutter, 8)
  win.codeScroll:HookScript("OnSizeChanged", function(_, width)
    if type(width) == "number" and width > 0 then win.codeChild:SetWidth(width) end
  end)
end

-- Makes the window, hidden (M.Open asks once, then shows it). It is M.win from its first frame on.
-- The order matters twice. A part anchors to what an earlier part made: the list to the boxes, the cell to the
-- pane, the test item to the cell's box, Run's output to the test slot and the Undo button. And among frames on
-- the same level the game draws the one made later on top: the boxes come before what sits in them.
function M.CreateWindow()
  local win = CreateWindowFrame()
  AddBoxes(win)
  AddList(win)
  AddPane(win)
  AddCell(win)
  AddTestItem(win)
  AddBottomRow(win)
  AddOutput(win)
  win.grip = UI.SavedSizeGrip(win, WINDOW_NAME, { module = M, context = "resizing the Flag Editor",
    sizes = function() return M.db.global.sizes end, minWidth = WINDOW_MIN_WIDTH, minHeight = WINDOW_MIN_HEIGHT,
    defaultWidth = WINDOW_WIDTH, defaultHeight = WINDOW_HEIGHT })
end
