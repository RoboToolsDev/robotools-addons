-- Source Editor: the window. Left: Variables (the uvar panel) and every custom source, with a search box.
-- Right: the uvar panel, or the picked source in Python with each line's value for the test item.
-- TSM look (Core.Theme). Esc or the X closes it; drag the title to move it.

local _, ns = ...
local Core, M = ns.Core, ns.SourceEditor
local UI, Theme, TSM = Core.UI, Core.Theme, Core.TSM

local W, H = 900, 560
local LIST_W, ROW_H, CODE_ROW_H, UVAR_ROW_H, INDENT = 200, 20, 17, 26, 14
local VALUE_W = 220
local GOLD, DIM, ERR = "|cffffd100", "|cff999999", "|cffff6060"
local VARIABLES = "\001variables" -- the list entry for the uvar panel

local win
local selected = VARIABLES
M.VARIABLES = VARIABLES

-- Light syntax colors for the Python view: keywords gold, numbers / money soft blue
local function Color(text)
  text = text:gsub("^(if )", GOLD .. "%1|r"):gsub("^(else)", GOLD .. "%1|r"):gsub("( if )", GOLD .. "%1|r")
    :gsub("( else )", GOLD .. "%1|r"):gsub("None", GOLD .. "None|r")
  return text
end

local function EditBox(parent, width)
  local box = CreateFrame("EditBox", nil, parent, UI.BACKDROP_TEMPLATE)
  box:SetSize(width, 22)
  box:SetAutoFocus(false)
  UI.Box(box, 1, "box", "border", 4)
  local font = Theme.Font("text")
  if font then box:SetFontObject(font) end
  box:SetTextColor(Theme.Color("text"))
  box:SetTextInsets(6, 6, 0, 0)
  return box
end

-- ============================================================================
-- Left: the list
-- ============================================================================

local listRows = {}
M.listRows = listRows

local function ListRow(i)
  if listRows[i] then return listRows[i] end
  local row = CreateFrame("Button", nil, win.listChild)
  row:SetSize(LIST_W - 12, ROW_H)
  row.hl = row:CreateTexture(nil, "BACKGROUND")
  row.hl:SetAllPoints()
  row.hl:Hide()
  row.text = Theme.Text(row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
  row.text:SetPoint("LEFT", 6, 0)
  row.text:SetPoint("RIGHT", -4, 0)
  row.text:SetJustifyH("LEFT")
  row.text:SetWordWrap(false)
  row:SetScript("OnEnter", function(self)
    if self.key then
      self.hl:SetColorTexture(Theme.Color("boxHigh"))
      self.hl:Show()
    end
  end)
  row:SetScript("OnLeave", function(self) if self.key ~= selected then self.hl:Hide() end end)
  row:SetScript("OnClick", Core.Guard(M, "picking a source", function(self)
    if self.key then
      selected = self.key
      M.Redraw()
    end
  end))
  listRows[i] = row
  return row
end

local function DrawList()
  local filter = (win.search:GetText() or ""):lower()
  local names = M.Names()
  local entries = { { header = true, text = "Variables" }, { key = VARIABLES, text = ("uvars (%d)"):format(#names.uvars) },
    { header = true, text = "Custom sources" } }
  for _, list in ipairs({ names.uvars, names.others }) do
    for _, name in ipairs(list) do
      if filter == "" or name:find(filter, 1, true) then entries[#entries + 1] = { key = name, text = name } end
    end
  end
  for i, e in ipairs(entries) do
    local row = ListRow(i)
    row.key = e.key
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", win.listChild, "TOPLEFT", 0, -(i - 1) * ROW_H)
    Theme.Text(row.text, e.header and "header" or "text")
    row.text:SetText(e.text)
    if e.key and e.key == selected then
      row.hl:SetColorTexture(Theme.Color("boxHigh"))
      row.hl:Show()
    else
      row.hl:Hide()
    end
    row:Show()
  end
  for i = #entries + 1, #listRows do listRows[i]:Hide() end
  UI.SetListHeight(win.listScroll, win.listChild, #entries * ROW_H)
  win.listEntries = entries
end

-- ============================================================================
-- Right: a source's lines
-- ============================================================================

local codeRows = {}
M.codeRows = codeRows

local function CodeRow(i)
  if codeRows[i] then return codeRows[i] end
  local row = CreateFrame("Frame", nil, win.codeChild)
  row:SetSize(W - LIST_W - 50, CODE_ROW_H)
  row.code = Theme.Text(row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
  row.code:SetJustifyH("LEFT")
  row.code:SetWordWrap(false)
  row.value = Theme.Text(row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "number")
  row.value:SetPoint("RIGHT", row, "RIGHT", -4, 0)
  row.value:SetWidth(VALUE_W)
  row.value:SetJustifyH("RIGHT")
  row.value:SetWordWrap(false)
  codeRows[i] = row
  return row
end

local function DrawSource(name)
  local text = M.Sources()[name]
  win.uvarPane:Hide()
  win.sourcePane:Show()
  win.title2:SetText(name)
  win.raw:SetText(DIM .. (text or "") .. "|r")
  local link, itemString = M.TestItem()
  win.testIcon:SetTexture(itemString and Core.Item.Icon(itemString) or nil)
  win.testText:SetText(link and ("Test item: " .. link) or (DIM .. "Shift-click an item, or drop one here, to see values.|r"))
  win.clearTest:SetShown(link ~= nil)
  local lines, err, pos = M.View(text or "", itemString)
  if not lines then
    for _, row in ipairs(codeRows) do row:Hide() end
    win.codeError:SetText(ERR .. ("TSM won't read this source: %s (at character %d)."):format(tostring(err), pos or 0) .. "|r")
    UI.SetListHeight(win.codeScroll, win.codeChild, 40)
    win.lines = nil
    return
  end
  win.codeError:SetText("")
  for i, line in ipairs(lines) do
    local row = CodeRow(i)
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", win.codeChild, "TOPLEFT", 0, -(i - 1) * CODE_ROW_H)
    row.code:ClearAllPoints()
    row.code:SetPoint("LEFT", row, "LEFT", 4 + line.depth * INDENT, 0)
    row.code:SetPoint("RIGHT", row.value, "LEFT", -8, 0)
    row.code:SetText(Color(line.text))
    row.value:SetText(line.value or "")
    row:SetAlpha(line.dim and 0.4 or 1)
    row:Show()
  end
  for i = #lines + 1, #codeRows do codeRows[i]:Hide() end
  UI.SetListHeight(win.codeScroll, win.codeChild, #lines * CODE_ROW_H)
  win.lines = lines
end

-- ============================================================================
-- Right: the uvar panel
-- ============================================================================

local uvarRows = {}
M.uvarRows = uvarRows

local function UvarRow(i)
  if uvarRows[i] then return uvarRows[i] end
  local row = CreateFrame("Frame", nil, win.uvarChild)
  row:SetSize(W - LIST_W - 50, UVAR_ROW_H)
  row.name = Theme.Text(row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
  row.name:SetPoint("LEFT", 4, 0)
  row.name:SetWidth(170)
  row.name:SetJustifyH("LEFT")
  row.box = EditBox(row, 120)
  row.box:SetPoint("LEFT", row, "LEFT", 180, 0)
  row.box:SetScript("OnTextChanged", Core.Guard(M, "editing a uvar", function(self, user)
    if not user or not row.uvar then return end
    M.SetEdit(row.uvar, self:GetText())
    M.RefreshUvarState()
  end))
  row.box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
  row.box:SetScript("OnEscapePressed", function(self)
    if row.uvar then
      M.SetEdit(row.uvar, nil)
      M.Redraw()
    end
    self:ClearFocus()
  end)
  row.info = Theme.Text(row:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  row.info:SetPoint("LEFT", row.box, "RIGHT", 10, 0)
  row.info:SetPoint("RIGHT", row, "RIGHT", -4, 0)
  row.info:SetJustifyH("LEFT")
  row.info:SetWordWrap(false)
  uvarRows[i] = row
  return row
end

-- Status text per row and the buttons, without rebuilding the boxes (keeps typing focus)
function M.RefreshUvarState()
  if not win then return end
  local uvars = M.Uvars()
  local allOk = true
  for i, u in ipairs(uvars) do
    local row = uvarRows[i]
    if row then
      if u.edit and not u.ok then
        allOk = false
        row.info:SetText(ERR .. tostring(u.why) .. "|r")
      elseif u.edit then
        row.info:SetText(GOLD .. "was " .. tostring(u.saved) .. "|r  " .. DIM .. "used by " ..
          (#u.usedBy > 0 and table.concat(u.usedBy, ", ") or "nothing") .. "|r")
      else
        row.info:SetText(DIM .. "used by " .. (#u.usedBy > 0 and table.concat(u.usedBy, ", ") or "nothing") .. "|r")
      end
    end
  end
  local writable = TSM.WritableSources() ~= nil
  win.save:SetEnabled(writable and M.HasEdits() and allOk)
  win.undo:SetEnabled(writable and type(M.db.global.lastSave) == "table" and next(M.db.global.lastSave) ~= nil)
  win.uvarNote:SetText(writable and (DIM .. "Unsaved values already show in the source view. Esc in a box puts it back.|r")
    or (ERR .. select(2, TSM.WritableSources()) .. "|r"))
end

local function DrawUvars()
  win.sourcePane:Hide()
  win.uvarPane:Show()
  local uvars = M.Uvars()
  for i, u in ipairs(uvars) do
    local row = UvarRow(i)
    row.uvar = u.name
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", win.uvarChild, "TOPLEFT", 0, -(i - 1) * UVAR_ROW_H)
    row.name:SetText(u.name)
    if row.box:HasFocus() ~= true then row.box:SetText(u.edit or u.saved or "") end
    row:Show()
  end
  for i = #uvars + 1, #uvarRows do uvarRows[i]:Hide() end
  UI.SetListHeight(win.uvarScroll, win.uvarChild, #uvars * UVAR_ROW_H)
  win.uvarEmpty:SetText(#uvars == 0 and (DIM .. "No uvar custom sources yet. Name a source uvar... in TSM to tune it here.|r") or "")
  M.RefreshUvarState()
end

-- ============================================================================
-- The window
-- ============================================================================

local function CreateWindow()
  win = CreateFrame("Frame", "RoboToolsSourceEditor", UIParent, UI.BACKDROP_TEMPLATE)
  M.win = win
  win:SetSize(W, H)
  win:SetPoint("CENTER")
  win:SetFrameStrata("DIALOG")
  win:SetClampedToScreen(true)
  win:EnableMouse(true)
  win:SetMovable(true)
  win:RegisterForDrag("LeftButton")
  win:SetScript("OnDragStart", win.StartMoving)
  win:SetScript("OnDragStop", win.StopMovingOrSizing)
  win:Hide()
  UI.Box(win, 0.97, "bg", "border", 6)
  if UISpecialFrames then table.insert(UISpecialFrames, "RoboToolsSourceEditor") end -- Esc closes it

  win.title = Theme.Text(win:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "title")
  win.title:SetPoint("TOPLEFT", 12, -10)
  win.title:SetText("Source Editor")
  local close = CreateFrame("Button", nil, win, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", 0, 0)

  -- Left: search + list
  win.search = EditBox(win, LIST_W - 4)
  win.search:SetPoint("TOPLEFT", 10, -34)
  win.search:SetScript("OnTextChanged", Core.Guard(M, "searching sources", function() DrawList() end))
  win.search:SetScript("OnEscapePressed", function(self) self:SetText("") self:ClearFocus() end)
  win.listScroll, win.listChild = UI.ScrollList(win, LIST_W - 12)
  win.listScroll:SetPoint("TOPLEFT", win.search, "BOTTOMLEFT", 0, -6)
  win.listScroll:SetPoint("BOTTOMLEFT", win, "BOTTOMLEFT", 10, 12)
  win.listScroll:SetWidth(LIST_W - 12)

  local right = LIST_W + 24

  -- Right: a source
  local pane = CreateFrame("Frame", nil, win)
  win.sourcePane = pane
  pane:SetPoint("TOPLEFT", win, "TOPLEFT", right, -32)
  pane:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", -14, 12)
  win.title2 = Theme.Text(pane:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "header")
  win.title2:SetPoint("TOPLEFT", 0, 0)
  win.copy = UI.Button(pane, 120, 20)
  win.copy:SetText("Copy as TSM")
  win.copy:SetPoint("TOPRIGHT", pane, "TOPRIGHT", 0, 2)
  win.copy:SetScript("OnClick", Core.Guard(M, "copying a source", function()
    if selected ~= VARIABLES then UI.ShowCopyWindow(selected, M.Sources()[selected] or "") end
  end))
  win.raw = pane:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  win.raw:SetPoint("TOPLEFT", win.title2, "BOTTOMLEFT", 0, -6)
  win.raw:SetPoint("RIGHT", pane, "RIGHT", 0, 0)
  win.raw:SetJustifyH("LEFT")
  win.raw:SetWordWrap(true)
  if win.raw.SetMaxLines then win.raw:SetMaxLines(2) end

  local slot = CreateFrame("Button", nil, pane, UI.BACKDROP_TEMPLATE)
  win.testSlot = slot
  slot:SetSize(26, 26)
  slot:SetPoint("TOPLEFT", win.raw, "BOTTOMLEFT", 0, -10)
  UI.Box(slot, 1, "box", "border", 4)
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
  win.clearTest = UI.Button(pane, 60, 20)
  win.clearTest:SetText("Clear")
  win.clearTest:SetPoint("LEFT", win.testText, "RIGHT", 10, 0)
  win.clearTest:SetScript("OnClick", Core.Guard(M, "clearing the test item", function() M.SetTestItem(nil) end))

  win.codeScroll, win.codeChild = UI.ScrollList(pane, W - LIST_W - 50)
  win.codeScroll:SetPoint("TOPLEFT", slot, "BOTTOMLEFT", 0, -10)
  win.codeScroll:SetPoint("BOTTOMLEFT", pane, "BOTTOMLEFT", 0, 0)
  win.codeScroll:SetWidth(W - LIST_W - 50)
  win.codeError = pane:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  win.codeError:SetPoint("TOPLEFT", win.codeScroll, "TOPLEFT", 4, -4)
  win.codeError:SetPoint("RIGHT", pane, "RIGHT", 0, 0)
  win.codeError:SetJustifyH("LEFT")

  -- Right: the uvar panel
  local up = CreateFrame("Frame", nil, win)
  win.uvarPane = up
  up:SetPoint("TOPLEFT", win, "TOPLEFT", right, -32)
  up:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", -14, 12)
  local uh = Theme.Text(up:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "header")
  uh:SetPoint("TOPLEFT", 0, 0)
  uh:SetText("uvars")
  win.uvarNote = up:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  win.uvarNote:SetPoint("TOPLEFT", uh, "BOTTOMLEFT", 0, -6)
  win.uvarNote:SetPoint("RIGHT", up, "RIGHT", 0, 0)
  win.uvarNote:SetJustifyH("LEFT")
  win.save = UI.Button(up, 150, 24)
  win.save:SetText("Save & Reload")
  win.save:SetPoint("BOTTOMLEFT", up, "BOTTOMLEFT", 0, 0)
  win.save:SetScript("OnClick", Core.Guard(M, "saving uvars", function()
    local ok, why = M.SaveEdits()
    if ok then ReloadUI() else M:Print(why) end
  end))
  win.undo = UI.Button(up, 150, 24)
  win.undo:SetText("Undo last save")
  win.undo:SetPoint("LEFT", win.save, "RIGHT", 8, 0)
  win.undo:SetScript("OnClick", Core.Guard(M, "undoing the last uvar save", function()
    local ok, why = M.UndoLastSave()
    if ok then ReloadUI() else M:Print(why) end
  end))
  win.uvarScroll, win.uvarChild = UI.ScrollList(up, W - LIST_W - 50)
  win.uvarScroll:SetPoint("TOPLEFT", win.uvarNote, "BOTTOMLEFT", 0, -10)
  win.uvarScroll:SetPoint("BOTTOMLEFT", win.save, "TOPLEFT", 0, 10)
  win.uvarScroll:SetWidth(W - LIST_W - 50)
  win.uvarEmpty = up:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  win.uvarEmpty:SetPoint("TOPLEFT", win.uvarScroll, "TOPLEFT", 4, -4)
end

function M.Redraw()
  if not (win and win:IsShown()) then return end
  DrawList()
  if selected == VARIABLES or not M.Sources()[selected] then
    selected = VARIABLES
    DrawUvars()
  else
    DrawSource(selected)
  end
end

function M.IsOpen()
  return win ~= nil and win:IsShown()
end

-- Opens the window (on a source when name is given)
function M.Open(name)
  if not win then CreateWindow() end
  Theme.Refresh()
  if name and M.Sources()[name] then selected = name end
  win:Show()
  M.Redraw()
end

function M.Select(name)
  selected = name or VARIABLES
  M.Redraw()
end
