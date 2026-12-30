--- The Flag Editor: builds the window once. Window.lua says what it shows

local _, ns = ...
local Core, M = ns.Core, ns.RTItemFlags
local UI, Theme, Item = Core.UI, Core.Theme, Core.Item
local SIZE = Theme.SIZE

local WINDOW_NAME = "RoboTools_RTItemFlagsWindow"
local WINDOW = SIZE.windows.flagEditor
local WINDOW_WIDTH, WINDOW_HEIGHT = WINDOW.width, WINDOW.height
local WINDOW_MIN_WIDTH, WINDOW_MIN_HEIGHT = WINDOW.minWidth, WINDOW.minHeight
local EDGE = SIZE.edge -- the window's edge to what's in it
local LIST_WIDTH = 200
local BOX_PAD = SIZE.pad -- a box's outline to what's in it
local BOX_GAP = SIZE.pad -- between the list's box and the pane's box
local BODY_TOP = UI.WINDOW_BODY_TOP -- the window's top edge to the boxes
local LIST_BOX_WIDTH = LIST_WIDTH + 2 * BOX_PAD
local PANE_LEFT = EDGE + LIST_BOX_WIDTH + BOX_GAP + BOX_PAD -- the window's left edge to the pane
local CELL_HEIGHT = 190
local TEST_SLOT_SIZE = 26

local function CreateSmallButton(parent, text, width)
  local button = UI.CreateButton(parent, width)
  button:SetText(text)
  return button
end

--- Add the boxes for the list and the picked source, before what goes in them, so they sit behind it
local function AddBoxes(window)
  window.listBox = CreateFrame("Frame", nil, window, UI.BACKDROP_TEMPLATE)
  window.listBox:SetPoint("TOPLEFT", window, "TOPLEFT", EDGE, -BODY_TOP)
  window.listBox:SetPoint("BOTTOMLEFT", window, "BOTTOMLEFT", EDGE, EDGE)
  window.listBox:SetWidth(LIST_BOX_WIDTH)
  UI.AddSectionBox(window.listBox)

  window.paneBox = CreateFrame("Frame", nil, window, UI.BACKDROP_TEMPLATE)
  window.paneBox:SetPoint("TOPLEFT", window.listBox, "TOPRIGHT", BOX_GAP, 0)
  window.paneBox:SetPoint("BOTTOMRIGHT", window, "BOTTOMRIGHT", -EDGE, EDGE)
  UI.AddSectionBox(window.paneBox)
end

--- Add the left side: search, the list, + New source
local function AddList(window)
  window.search = UI.CreateSearchBox(window, {
    hint = "Search sources",
    module = M,
    context = "searching sources",
    onChange = function() M.RefreshList() end,
  })
  window.search:SetPoint("TOPLEFT", window.listBox, "TOPLEFT", BOX_PAD, -BOX_PAD)
  window.search:SetWidth(LIST_WIDTH)
  window.search:SetScript("OnEscapePressed", function(self)
    self:SetSearch("")
    self:ClearFocus()
    M.RefreshList()
  end)

  window.new = CreateSmallButton(window, "+ New source", LIST_WIDTH)
  window.new:SetPoint("BOTTOMLEFT", window.listBox, "BOTTOMLEFT", BOX_PAD, BOX_PAD)
  window.newPopup = UI.CreateTextPopup("RoboTools_RTItemFlagsNewPopup", {
    module = M,
    context = "starting a new source",
    window = function() return window end,
  })

  window.new:SetScript(
    "OnClick",
    Core.Guard(M, "starting a new source", function()
      window.newPopup:Ask("New source: a name, letters only", "", function(text)
        local name, reason = M.NewSource(text)
        if not name then
          M:Print(reason)
          return
        end

        M.Select(name)
      end)
    end)
  )

  window.listScroll, window.listChild = UI.CreateScrollList(window, UI.GetListWidth(LIST_WIDTH))
  window.listScroll:SetPoint("TOPLEFT", window.search, "BOTTOMLEFT", 0, -6)
  window.listScroll:SetPoint("BOTTOMRIGHT", window.new, "TOPRIGHT", -SIZE.gutter, 6)
end

--- Add the buttons that copy the picked source, from the pane's right edge
local function AddCopyButtons(window)
  local pane = window.pane

  window.copyTSM = CreateSmallButton(pane, "Copy as TSM", 100)
  window.copyTSM:SetPoint("TOPRIGHT", pane, "TOPRIGHT", 0, 0)
  window.copyTSM:SetScript(
    "OnClick",
    Core.Guard(M, "copying a source", function()
      local selectedName = M.GetSelectedSource()
      local text = window.run and window.run.text
      if not text then
        text = M.GetSources()[selectedName] or ""
      end
      UI.OpenCopyWindow(selectedName, text)
    end)
  )
  UI.AddTip(window.copyTSM, { text = "The source as TSM's own one-line text, to paste into TSM.", module = M })

  window.copyOwn = CreateSmallButton(pane, "Copy to my own", 120)
  window.copyOwn:SetPoint("RIGHT", window.copyTSM, "LEFT", -6, 0)
  window.copyOwn:SetScript(
    "OnClick",
    Core.Guard(M, "copying a source to your own", function()
      local name, reason = M.Copy(M.GetSelectedSource())
      if not name then
        M:Print(reason)
        return
      end

      M.Select(name)
    end)
  )
  UI.AddTip(window.copyOwn, {
    text = "Makes a source of yours with the same logic. Defaults never change: change your copy instead.",
    module = M,
  })
end

--- Add Run and Revert, left of the copy buttons
local function AddRunButtons(window)
  local pane = window.pane

  window.runButton = CreateSmallButton(pane, "Run", 64)
  window.runButton:SetPoint("RIGHT", window.copyOwn, "LEFT", -6, 0)
  window.runButton:SetScript(
    "OnClick",
    Core.Guard(M, "running a cell", function() M.RunCell() end)
  )

  window.revert = CreateSmallButton(pane, "Revert", 64)
  window.revert:SetPoint("RIGHT", window.runButton, "LEFT", -6, 0)
  window.revert:SetScript(
    "OnClick",
    Core.Guard(M, "reverting a cell", function()
      M.RevertCell(M.GetSelectedSource())
      window.cellFor = nil
      M.Refresh()
    end)
  )
  UI.AddTip(window.revert, {
    text = "Puts the cell back to what TSM has (a new source goes back to empty, a copy "
      .. "to what it was copied from).",
    module = M,
  })
end

--- Add the pane for the picked source, with its name and buttons
local function AddPane(window)
  window.empty = Theme.StyleText(window.paneBox:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "dim")
  window.empty:SetPoint("TOPLEFT", window.paneBox, "TOPLEFT", BOX_PAD + 4, -(BOX_PAD + 8))
  window.empty:SetText("Pick a source on the left.")

  local pane = CreateFrame("Frame", nil, window)
  window.pane = pane
  pane:SetPoint("TOPLEFT", window.paneBox, "TOPLEFT", BOX_PAD, -BOX_PAD)
  pane:SetPoint("BOTTOMRIGHT", window.paneBox, "BOTTOMRIGHT", -BOX_PAD, BOX_PAD)

  window.sourceName = Theme.StyleText(pane:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "header")
  window.sourceName:SetPoint("TOPLEFT", pane, "TOPLEFT", 0, -4)

  AddCopyButtons(window)
  AddRunButtons(window)
end

--- Keep the cell as wide as its scroll frame, and the scroll bar as long as its text
local function AddCellSizing(cell, cellScroll)
  cell:SetWidth(WINDOW_WIDTH - PANE_LEFT - EDGE - BOX_PAD - SIZE.gutter - SIZE.pad)
  cellScroll:SetScrollChild(cell)
  cellScroll:HookScript("OnSizeChanged", function(_, width)
    if type(width) == "number" and width > 0 then
      cell:SetWidth(width)
    end
  end)

  cell:SetScript("OnSizeChanged", function(self)
    cellScroll.contentHeight = self:GetHeight() or 0
    UI.FitScrollBar(cellScroll)
  end)
end

--- Add what the keys do in the cell: Esc, typing and Tab
local function AddCellScripts(cell)
  cell:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  cell:SetScript(
    "OnTextChanged",
    Core.Guard(M, "editing a cell", function(_, isTypedByPlayer)
      if isTypedByPlayer and M.GetSelectedSource() then
        M.OnCellEdited()
      end
    end)
  )

  -- Tab indents four spaces instead of leaving the box
  cell:SetScript(
    "OnTabPressed",
    Core.Guard(M, "indenting a cell", function(self)
      local selectedName = M.GetSelectedSource()
      if selectedName and not M.IsDefault(selectedName) then
        self:Insert("    ")
        M.OnCellEdited()
      end
    end)
  )
end

--- Add the cell. A multi-line box only draws and grows with its text as the scroll frame's own child
local function AddCell(window)
  local pane = window.pane
  local cellFrame = CreateFrame("Frame", nil, pane, UI.BACKDROP_TEMPLATE)
  cellFrame:SetPoint("TOPLEFT", pane, "TOPLEFT", 0, -30)
  cellFrame:SetPoint("TOPRIGHT", pane, "TOPRIGHT", 0, -30)
  cellFrame:SetHeight(CELL_HEIGHT)
  UI.AddInputBox(cellFrame)

  local cellScroll = UI.CreateScrollList(cellFrame, 1)
  cellScroll:SetPoint("TOPLEFT", cellFrame, "TOPLEFT", SIZE.pad, -6)
  cellScroll:SetPoint("BOTTOMRIGHT", cellFrame, "BOTTOMRIGHT", -SIZE.gutter, 6)

  local cell = CreateFrame("EditBox", nil, cellScroll)
  cell:SetMultiLine(true)
  cell:SetAutoFocus(false)
  cell:SetMaxLetters(0)
  cell:SetFontObject(Theme.GetFont("text"))

  local function PaintCell() cell:SetTextColor(Theme.GetColor("text")) end
  Theme.OnRefresh(PaintCell)
  PaintCell()

  AddCellSizing(cell, cellScroll)
  AddCellScripts(cell)

  cellFrame:EnableMouse(true)
  cellFrame:SetScript("OnMouseDown", function() cell:SetFocus() end)
  window.cell, window.cellFrame = cell, cellFrame
end

--- Add the test item: shift-click one, drop one on the slot, or clear it
local function AddTestItem(window)
  local pane = window.pane
  local slot = CreateFrame("Button", nil, pane, UI.BACKDROP_TEMPLATE)
  window.testSlot = slot
  slot:SetSize(TEST_SLOT_SIZE, TEST_SLOT_SIZE)
  slot:SetPoint("TOPLEFT", window.cellFrame, "BOTTOMLEFT", 0, -10)
  UI.AddInputBox(slot)

  window.testIcon = slot:CreateTexture(nil, "ARTWORK")
  window.testIcon:SetPoint("TOPLEFT", 3, -3)
  window.testIcon:SetPoint("BOTTOMRIGHT", -3, 3)

  local function PickDroppedItem()
    local link = Item.GetCursorLink()
    if link then
      M.SetTestItem(link)
      Item.ClearCursor()
    end
  end

  slot:SetScript("OnReceiveDrag", Core.Guard(M, "picking a test item", PickDroppedItem))
  slot:SetScript("OnClick", Core.Guard(M, "picking a test item", PickDroppedItem))

  window.testText = Theme.StyleText(pane:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
  window.testText:SetPoint("LEFT", slot, "RIGHT", 8, 0)

  window.clearTest = CreateSmallButton(pane, "Clear", 60)
  window.clearTest:SetPoint("LEFT", window.testText, "RIGHT", 10, 0)
  window.clearTest:SetScript(
    "OnClick",
    Core.Guard(M, "clearing the test item", function() M.SetTestItem(nil) end)
  )
end

--- Add the bottom row, which writes into TSM
local function AddBottomRow(window)
  local pane = window.pane
  window.save = CreateSmallButton(pane, "Save & Reload", 110)
  window.save:SetPoint("BOTTOMLEFT", pane, "BOTTOMLEFT", 0, 0)
  window.save:SetScript(
    "OnClick",
    Core.Guard(M, "saving a source", function() M.AskSave() end)
  )
  UI.AddTip(window.save, {
    text = "Writes this source (and any variable it adds or changes) into TSM, then "
      .. "reloads. It asks first, and Undo last save puts it back.",
    module = M,
  })

  window.delete = CreateSmallButton(pane, "Delete", 70)
  window.delete:SetPoint("LEFT", window.save, "RIGHT", 6, 0)
  window.delete:SetScript(
    "OnClick",
    Core.Guard(M, "deleting a source", function() M.AskDelete() end)
  )
  UI.AddTip(window.delete, {
    text = "Takes this source out of TSM (a new one that was never saved is just dropped). "
      .. "Not for a default, or a source others read.",
    module = M,
  })

  window.undo = CreateSmallButton(pane, "Undo last save", 120)
  window.undo:SetPoint("BOTTOMRIGHT", pane, "BOTTOMRIGHT", 0, 0)
  window.undo:SetScript(
    "OnClick",
    Core.Guard(M, "undoing the last save", function() M.AskUndo() end)
  )
  UI.AddTip(window.undo, {
    text = "Puts back what the last Save or Delete changed in TSM, then reloads. Again goes one further back.",
    module = M,
  })
end

--- Add Run's output, then each line's value
local function AddOutput(window)
  local pane = window.pane
  window.output = Theme.StyleText(pane:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
  window.output:SetPoint("TOPLEFT", window.testSlot, "BOTTOMLEFT", 0, -10)
  window.output:SetPoint("RIGHT", pane, "RIGHT", 0, 0)
  window.output:SetJustifyH("LEFT")
  window.output:SetWordWrap(true)

  window.codeScroll, window.codeChild = UI.CreateScrollList(pane, 1)
  window.codeScroll:SetPoint("TOPLEFT", window.output, "BOTTOMLEFT", 0, -8)
  window.codeScroll:SetPoint("BOTTOMRIGHT", window.undo, "TOPRIGHT", -SIZE.gutter, 8)
  window.codeScroll:HookScript("OnSizeChanged", function(_, width)
    if type(width) == "number" and width > 0 then
      window.codeChild:SetWidth(width)
    end
  end)
end

--- Add what's in the window. The parts go in this order: each anchors to an earlier one, and later ones draw on top
local function AddParts(window)
  AddBoxes(window)
  AddList(window)
  AddPane(window)
  AddCell(window)
  AddTestItem(window)
  AddBottomRow(window)
  AddOutput(window)
end

--- Make the window, hidden
function M.CreateWindow()
  UI.CreateWindow(WINDOW_NAME, {
    width = WINDOW_WIDTH,
    height = WINDOW_HEIGHT,
    strata = "DIALOG",
    module = M,
    onCreate = function(window) M.window = window end,
    chrome = { title = "Flag Editor", module = M, context = "closing the Flag Editor" },
    build = AddParts,
    grip = {
      module = M,
      context = "resizing the Flag Editor",
      sizes = function() return M.db.global.sizes end,
      minWidth = WINDOW_MIN_WIDTH,
      minHeight = WINDOW_MIN_HEIGHT,
      defaultWidth = WINDOW_WIDTH,
      defaultHeight = WINDOW_HEIGHT,
    },
  })
  M.window:SetSize(M.window.grip:GetSavedSize())
end
