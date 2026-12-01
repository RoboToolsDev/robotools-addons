-- Source Editor: the window. Left: Variables (the uvar panel), every custom source, search, + New.
-- Right: the uvar panel, or the picked source as a notebook cell (Python): Run, Save & Reload, Revert,
-- Delete, Copy as TSM, a test item, and Run's output (the value, what it saves, uvar changes, each line's value).
-- TSM look (Core.Theme). Esc or the X closes it; drag the title to move it.

local _, ns = ...
local Core, M = ns.Core, ns.SourceEditor
local UI, Theme, TSM = Core.UI, Core.Theme, Core.TSM

local W, H = 920, 600
local LIST_W, ROW_H, CODE_ROW_H, UVAR_ROW_H, INDENT = 200, 20, 17, 26, 14
local PANE_W = W - LIST_W - 38
local VALUE_W = 220
local GOLD, DIM, ERR, OK = "|cffffd100", "|cff999999", "|cffff6060", "|cff4ff720"
local VARIABLES = "\001variables" -- the list entry for the uvar panel

local win
local selected = VARIABLES
M.VARIABLES = VARIABLES

-- Light syntax colors for the breakdown: keywords gold
local function Color(text)
  return (text:gsub("^(if )", GOLD .. "%1|r"):gsub("^(else)", GOLD .. "%1|r"):gsub("( if )", GOLD .. "%1|r")
    :gsub("( else )", GOLD .. "%1|r"):gsub("None", GOLD .. "None|r"))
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

-- Light gray example text inside an empty box (gone as soon as it has text)
local function Placeholder(box, text)
  local hint = box:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  hint:SetPoint("LEFT", box, "LEFT", 7, 0)
  hint:SetText(text)
  hint:SetTextColor(0.5, 0.5, 0.5)
  box.placeholder = hint
  box.UpdatePlaceholder = function() hint:SetShown((box:GetText() or "") == "") end
  box:HookScript("OnTextChanged", box.UpdatePlaceholder)
  box.UpdatePlaceholder()
end

-- A small label over a box
local function Label(parent, box, text)
  local label = Theme.Text(parent:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "dim")
  label:SetPoint("BOTTOMLEFT", box, "TOPLEFT", 2, 3)
  label:SetText(text)
  return label
end

local function Button(parent, text, width)
  local b = UI.Button(parent, width, 22)
  b:SetText(text)
  return b
end

-- ============================================================================
-- Popups: new source, delete
-- ============================================================================

StaticPopupDialogs.ROBOTOOLS_SE_NEW = {
  text = "Name for the new custom source (letters only):",
  button1 = ACCEPT, button2 = CANCEL, hasEditBox = true, timeout = 0, whileDead = true, hideOnEscape = true,
  OnAccept = function(self)
    Core.SafeCall(M, "starting a new source", function()
      local box = self and (self.editBox or self.EditBox)
      local name, why = M.NewSource(box and box:GetText() or "")
      if not name then
        M:Print(why)
        return
      end
      M.Select(name)
    end)
  end,
}
StaticPopupDialogs.ROBOTOOLS_SE_DELETE = {
  text = "Delete %s from TSM?%s\n\nYour UI will reload. Undo last save puts it back.",
  button1 = DELETE or "Delete", button2 = CANCEL, timeout = 0, whileDead = true, hideOnEscape = true,
  OnAccept = function(_, name)
    Core.SafeCall(M, "deleting a source", function()
      local ok, why = M.Delete(name)
      if not ok then
        M:Print(why)
      elseif why == "draft" then
        M.Select(nil)
      else
        ReloadUI()
      end
    end)
  end,
}

-- Asks before deleting, naming the sources that use it
function M.AskDelete(name)
  local users = M.UsedBy(name)
  local warn = #users > 0 and ("\n\n" .. ERR .. "Used by: " .. table.concat(users, ", ") .. ". They'll stop working.|r") or ""
  StaticPopup_Show("ROBOTOOLS_SE_DELETE", name, warn, name)
end

-- The tooltip on a delete button: what it deletes and what stops working. name() = the source it's for.
local function DeleteTooltip(button, name)
  button:HookScript("OnEnter", function(self)
    local n = name()
    if not n then return end
    Core.Tooltip.Show(self, function(tt)
      if not M.Sources()[n] then
        tt:AddLine("Remove " .. n)
        tt:AddLine("Not saved yet, so this just drops it.", 1, 1, 1, true)
        return
      end
      tt:AddLine("Delete " .. n .. " from TSM")
      local users = M.UsedBy(n)
      if #users > 0 then
        tt:AddLine("These use it and will stop working:", 1, 0.38, 0.38, true)
        tt:AddLine(table.concat(users, ", "), 1, 1, 1, true)
      else
        tt:AddLine("Nothing uses it.", 1, 1, 1, true)
      end
      tt:AddLine("Asks first, then reloads. Undo last save puts it back.", 0.6, 0.6, 0.6, true)
    end, { module = M, context = "showing what Delete does" })
  end)
  button:HookScript("OnLeave", function() Core.Tooltip.Hide() end)
end

-- Result format buttons: TSM's key and the label
local FORMATS = { { key = "gold", label = "Gold" }, { key = "number", label = "Number" }, { key = "pct", label = "Percent" } }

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
    if self.key then M.Select(self.key) end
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
      if filter == "" or name:find(filter, 1, true) then
        entries[#entries + 1] = { key = name, text = name .. (M.drafts[name] and (DIM .. "  new|r") or "") }
      end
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
-- Right: the notebook cell and Run's output
-- ============================================================================

local codeRows = {}
M.codeRows = codeRows

local function CodeRow(i)
  if codeRows[i] then return codeRows[i] end
  local row = CreateFrame("Frame", nil, win.codeChild)
  row:SetSize(PANE_W - 12, CODE_ROW_H)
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

local function ShowLines(lines)
  lines = lines or {}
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

-- The output text for a run: the value, what it saves, and each uvar it adds or changes
local function RunText(run)
  local formats = TSM.CustomSources()
  local out = {}
  local _, itemString = M.TestItem()
  if itemString then
    out[#out + 1] = GOLD .. "Value:|r " .. M.Format(run.value, run.format or M.Kind(run.result, formats))
  end
  out[#out + 1] = GOLD .. "Saves as:|r " .. DIM .. run.text .. "|r"
  for _, u in ipairs(run.uvars) do
    local status
    if u.status == "new" then
      status = OK .. "new|r"
    elseif u.status == "changed" then
      status = GOLD .. "was " .. tostring(u.old) .. "|r"
    else
      status = DIM .. "unchanged|r"
    end
    local shared = (#u.usedBy > 0 and u.status ~= "same") and (ERR .. "  also changes " .. table.concat(u.usedBy, ", ") .. "|r") or ""
    local value = itemString and ("  = " .. M.Format(u.value, u.format or M.Kind(u.tree, formats))) or ""
    out[#out + 1] = ("%s = %s  %s%s%s"):format(u.name, u.text, status, value, shared)
  end
  if not run.valid then out[#out + 1] = ERR .. "TSM won't take it: " .. tostring(run.why) .. "|r" end
  return table.concat(out, "\n")
end

-- Shows the picked result format in the dropdown
local function DrawFormats(format)
  win.shownFormat = format
  win.formatUpdate()
end

-- Runs the cell on screen and shows the output
function M.RunCell()
  if not win or selected == VARIABLES then return end
  local cell = win.cell:GetText() or ""
  M.SetCell(selected, cell)
  if not cell:find("%S") then -- a new source, nothing written yet
    win.run, win.runCell = nil, cell
    DrawFormats(M.FormatOf(selected))
    win.output:SetText(DIM .. "Write the formula on the last line (name = value lines above it become uvars), then Run.|r")
    ShowLines({})
    win.save:SetEnabled(false)
    return
  end
  local _, itemString = M.TestItem()
  local run, err, line = M.Run(selected, cell, itemString)
  win.run, win.runCell = run, cell
  DrawFormats(run and run.format or M.FormatOf(selected))
  if not run then
    win.output:SetText(ERR .. ("Line %s: %s"):format(tostring(line or "?"), tostring(err)) .. "|r")
    ShowLines({})
  else
    win.output:SetText(RunText(run))
    ShowLines(run.lines)
  end
  win.save:SetEnabled(run ~= nil and run.valid and TSM.WritableSources() ~= nil)
end

local function DrawSource(name)
  win.uvarPane:Hide()
  win.sourcePane:Show()
  win.title2:SetText(name .. (M.drafts[name] and (DIM .. "  new, not saved yet|r") or ""))
  local link, itemString = M.TestItem()
  win.testIcon:SetTexture(itemString and Core.Item.Icon(itemString) or nil)
  win.testText:SetText(link and ("Test item: " .. link) or (DIM .. "Shift-click an item, or drop one here, to see values.|r"))
  win.clearTest:SetShown(link ~= nil)
  if win.cellFor ~= name or win.cell:HasFocus() ~= true then
    win.cell:SetText(M.Cell(name))
    win.cellFor = name
  end
  win.delete:SetEnabled(TSM.WritableSources() ~= nil or M.drafts[name] ~= nil)
  M.RunCell()
end

-- ============================================================================
-- Right: the uvar panel
-- ============================================================================

local uvarRows = {}
M.uvarRows = uvarRows

local function UvarRow(i)
  if uvarRows[i] then return uvarRows[i] end
  local row = CreateFrame("Frame", nil, win.uvarChild)
  row:SetSize(PANE_W - 12, UVAR_ROW_H)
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
      M.SetEdit(row.uvar, M.Sources()[row.uvar] or "")
      M.Redraw()
    end
    self:ClearFocus()
  end)
  row.delete = Button(row, "x", 24)
  row.delete:SetPoint("RIGHT", row, "RIGHT", -2, 0)
  row.delete:SetScript("OnClick", Core.Guard(M, "deleting a uvar", function()
    if not row.uvar then return end
    Core.Tooltip.Hide()
    if not M.Sources()[row.uvar] then -- an unsaved new one: just drop it
      M.edits[row.uvar] = nil
      M.Redraw()
      return
    end
    M.AskDelete(row.uvar)
  end))
  DeleteTooltip(row.delete, function() return row.uvar end)
  row.info = Theme.Text(row:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  row.info:SetPoint("LEFT", row.box, "RIGHT", 10, 0)
  row.info:SetPoint("RIGHT", row.delete, "LEFT", -6, 0)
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
      local used = DIM .. "used by " .. (#u.usedBy > 0 and table.concat(u.usedBy, ", ") or "nothing") .. "|r"
      if u.edit and not u.ok then
        allOk = false
        row.info:SetText(ERR .. tostring(u.why) .. "|r")
      elseif not u.saved then
        row.info:SetText(OK .. "new|r  " .. used)
      elseif u.edit then
        row.info:SetText(GOLD .. "was " .. tostring(u.saved) .. "|r  " .. used)
      else
        row.info:SetText(used)
      end
    end
  end
  local writable = TSM.WritableSources() ~= nil
  win.saveUvars:SetEnabled(writable and M.HasEdits() and allOk)
  win.undo:SetEnabled(writable and type(M.db.global.lastSave) == "table" and next(M.db.global.lastSave) ~= nil)
  win.add:SetEnabled(writable)
  win.uvarNote:SetText(writable and (DIM .. "Unsaved values already show in every source. Esc in a box puts it back.|r")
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
  win.uvarEmpty:SetText(#uvars == 0 and (DIM .. "No uvars yet. Add one below.|r") or "")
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

  -- Left: search, + New, the list
  win.search = EditBox(win, LIST_W - 62)
  win.search:SetPoint("TOPLEFT", 10, -34)
  win.search:SetScript("OnTextChanged", Core.Guard(M, "searching sources", function() DrawList() end))
  win.search:SetScript("OnEscapePressed", function(self) self:SetText("") self:ClearFocus() end)
  win.new = Button(win, "+ New", 54)
  win.new:SetPoint("LEFT", win.search, "RIGHT", 4, 0)
  win.new:SetScript("OnClick", function() StaticPopup_Show("ROBOTOOLS_SE_NEW") end)
  win.listScroll, win.listChild = UI.ScrollList(win, LIST_W - 12)
  win.listScroll:SetPoint("TOPLEFT", win.search, "BOTTOMLEFT", 0, -6)
  win.listScroll:SetPoint("BOTTOMLEFT", win, "BOTTOMLEFT", 10, 12)
  win.listScroll:SetWidth(LIST_W - 12)

  local right = LIST_W + 24

  -- Right: the notebook
  local pane = CreateFrame("Frame", nil, win)
  win.sourcePane = pane
  pane:SetPoint("TOPLEFT", win, "TOPLEFT", right, -32)
  pane:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", -14, 12)
  win.title2 = Theme.Text(pane:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "header")
  win.title2:SetPoint("TOPLEFT", 0, -4)
  win.copy = Button(pane, "Copy as TSM", 100)
  win.copy:SetPoint("TOPRIGHT", pane, "TOPRIGHT", 0, 0)
  win.copy:SetScript("OnClick", Core.Guard(M, "copying a source", function()
    local text = win.run and win.run.text or M.Sources()[selected] or ""
    UI.ShowCopyWindow(selected, text)
  end))
  win.delete = Button(pane, "Delete", 64)
  win.delete:SetPoint("RIGHT", win.copy, "LEFT", -6, 0)
  win.delete:SetScript("OnClick", Core.Guard(M, "deleting a source", function()
    Core.Tooltip.Hide()
    if not M.Sources()[selected] then -- a new one, not saved: nothing in TSM to delete
      M.Delete(selected)
      M.Select(nil)
      return
    end
    M.AskDelete(selected)
  end))
  DeleteTooltip(win.delete, function() return selected ~= VARIABLES and selected or nil end)
  win.revert = Button(pane, "Revert", 64)
  win.revert:SetPoint("RIGHT", win.delete, "LEFT", -6, 0)
  win.revert:SetScript("OnClick", Core.Guard(M, "reverting a cell", function()
    M.Revert(selected)
    win.cellFor = nil
    M.Redraw()
  end))
  win.save = Button(pane, "Save & Reload", 110)
  win.save:SetPoint("RIGHT", win.revert, "LEFT", -6, 0)
  win.save:SetScript("OnClick", Core.Guard(M, "saving a source", function()
    if win.runCell ~= win.cell:GetText() then M.RunCell() end -- save what's on screen
    local ok, why = M.Save(selected, win.run)
    if ok then ReloadUI() else M:Print(why) end
  end))
  win.runBtn = Button(pane, "Run", 64)
  win.runBtn:SetPoint("RIGHT", win.save, "LEFT", -6, 0)
  win.runBtn:SetScript("OnClick", Core.Guard(M, "running a cell", function() M.RunCell() end))

  -- The cell: a multi-line Python box
  local cellScroll = CreateFrame("ScrollFrame", nil, pane, "UIPanelScrollFrameTemplate")
  cellScroll:SetPoint("TOPLEFT", pane, "TOPLEFT", 0, -30)
  cellScroll:SetSize(PANE_W - 24, 200)
  local cellBg = CreateFrame("Frame", nil, pane, UI.BACKDROP_TEMPLATE)
  cellBg:SetPoint("TOPLEFT", cellScroll, "TOPLEFT", -4, 4)
  cellBg:SetPoint("BOTTOMRIGHT", cellScroll, "BOTTOMRIGHT", 4, -4)
  cellBg:SetFrameLevel(math.max((pane:GetFrameLevel() or 1) - 1, 0))
  UI.Box(cellBg, 1, "box", "border", 4)
  local cell = CreateFrame("EditBox", nil, cellScroll)
  cell:SetMultiLine(true)
  cell:SetAutoFocus(false)
  cell:SetMaxLetters(0)
  cell:SetFontObject("ChatFontNormal")
  cell:SetWidth(PANE_W - 34)
  cell:SetTextInsets(4, 4, 4, 4)
  cell:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  local function Edited(self)
    if selected ~= VARIABLES then
      M.SetCell(selected, self:GetText())
      win.output:SetText(DIM .. "Edited: Run to see the result.|r")
    end
  end
  cell:SetScript("OnTextChanged", Core.Guard(M, "editing a cell", function(self, user)
    if user then Edited(self) end
  end))
  -- Tab indents 4 spaces, like a Python editor (instead of leaving the box)
  cell:SetScript("OnTabPressed", Core.Guard(M, "indenting a cell", function(self)
    self:Insert("    ")
    Edited(self)
  end))
  cellScroll:SetScrollChild(cell)
  win.cell = cell

  -- Test item
  local slot = CreateFrame("Button", nil, pane, UI.BACKDROP_TEMPLATE)
  win.testSlot = slot
  slot:SetSize(26, 26)
  slot:SetPoint("TOPLEFT", cellScroll, "BOTTOMLEFT", 0, -12)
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
  win.clearTest = Button(pane, "Clear", 60)
  win.clearTest:SetPoint("LEFT", win.testText, "RIGHT", 10, 0)
  win.clearTest:SetScript("OnClick", Core.Guard(M, "clearing the test item", function() M.SetTestItem(nil) end))

  -- Result format dropdown: how TSM shows the value (saved with Save & Reload; TSM's default is Gold)
  local dd = UI.Dropdown(pane, {
    width = 110, items = FORMATS, module = M, context = "picking a result format",
    get = function() return win.shownFormat or "gold" end,
    set = function(key)
      if selected == VARIABLES then return end
      M.SetFormat(selected, key)
      M.RunCell()
    end,
  })
  win.formatDropdown = dd
  win.formatUpdate = function() dd:Refresh() end
  dd:SetPoint("TOPRIGHT", cellScroll, "BOTTOMRIGHT", 24, -14)
  local formatLabel = Theme.Text(pane:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "dim")
  formatLabel:SetPoint("RIGHT", dd, "LEFT", -8, 0)
  formatLabel:SetText("Result as")

  -- Run's output, then each line's value
  win.output = pane:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  win.output:SetPoint("TOPLEFT", slot, "BOTTOMLEFT", 0, -10)
  win.output:SetPoint("RIGHT", pane, "RIGHT", 0, 0)
  win.output:SetJustifyH("LEFT")
  win.output:SetWordWrap(true)
  win.codeScroll, win.codeChild = UI.ScrollList(pane, PANE_W - 12)
  win.codeScroll:SetPoint("TOPLEFT", win.output, "BOTTOMLEFT", 0, -8)
  win.codeScroll:SetPoint("BOTTOMLEFT", pane, "BOTTOMLEFT", 0, 0)
  win.codeScroll:SetWidth(PANE_W - 12)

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
  win.saveUvars = Button(up, "Save & Reload", 150)
  win.saveUvars:SetPoint("BOTTOMLEFT", up, "BOTTOMLEFT", 0, 0)
  win.saveUvars:SetScript("OnClick", Core.Guard(M, "saving uvars", function()
    local ok, why = M.SaveEdits()
    if ok then ReloadUI() else M:Print(why) end
  end))
  win.undo = Button(up, "Undo last save", 150)
  win.undo:SetPoint("LEFT", win.saveUvars, "RIGHT", 8, 0)
  win.undo:SetScript("OnClick", Core.Guard(M, "undoing the last save", function()
    local ok, why = M.UndoLastSave()
    if ok then ReloadUI() else M:Print(why) end
  end))
  -- Add a uvar: name + value, each labeled, with a gray example inside
  win.addName = EditBox(up, 170)
  win.addName:SetPoint("BOTTOMLEFT", win.saveUvars, "TOPLEFT", 0, 12)
  Placeholder(win.addName, "minprofit")
  win.addNameLabel = Label(up, win.addName, "New uvar name")
  win.addValue = EditBox(up, 120)
  win.addValue:SetPoint("LEFT", win.addName, "RIGHT", 10, 0)
  Placeholder(win.addValue, "10g")
  win.addValueLabel = Label(up, win.addValue, "Value")
  win.add = Button(up, "Add uvar", 90)
  win.add:SetPoint("LEFT", win.addValue, "RIGHT", 10, 0)
  win.addStatus = up:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  win.addStatus:SetPoint("LEFT", win.add, "RIGHT", 10, 0)
  win.addStatus:SetPoint("RIGHT", up, "RIGHT", 0, 0)
  win.addStatus:SetJustifyH("LEFT")
  win.addStatus:SetText(DIM .. "uvar is added to the name for you|r")
  win.add:SetScript("OnClick", Core.Guard(M, "adding a uvar", function()
    local name, why = M.AddUvar(win.addName:GetText(), win.addValue:GetText())
    if not name then
      win.addStatus:SetText(ERR .. tostring(why) .. "|r")
      return
    end
    win.addName:SetText("")
    win.addValue:SetText("")
    win.addName.UpdatePlaceholder()
    win.addValue.UpdatePlaceholder()
    win.addStatus:SetText(OK .. "Added " .. name .. ". Save & Reload to keep it.|r")
    M.Redraw()
  end))
  -- Column headers over the list, lined up with the rows (name, value box, status)
  win.uvarHeaders = {}
  for i, col in ipairs({ { "uvar", 4 }, { "Value", 182 }, { "Status / used by", 310 } }) do
    local h = Theme.Text(up:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "dim")
    h:SetPoint("TOPLEFT", win.uvarNote, "BOTTOMLEFT", col[2], -10)
    h:SetText(col[1])
    win.uvarHeaders[i] = h
  end
  win.uvarScroll, win.uvarChild = UI.ScrollList(up, PANE_W - 12)
  win.uvarScroll:SetPoint("TOPLEFT", win.uvarNote, "BOTTOMLEFT", 0, -26)
  win.uvarScroll:SetPoint("BOTTOMLEFT", win.addNameLabel, "TOPLEFT", -2, 8)
  win.uvarScroll:SetWidth(PANE_W - 12)
  win.uvarEmpty = up:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  win.uvarEmpty:SetPoint("TOPLEFT", win.uvarScroll, "TOPLEFT", 4, -4)
end

function M.Redraw()
  if not (win and win:IsShown()) then return end
  if selected ~= VARIABLES and not (M.Sources()[selected] or M.drafts[selected]) then selected = VARIABLES end
  DrawList()
  if selected == VARIABLES then DrawUvars() else DrawSource(selected) end
end

function M.IsOpen()
  return win ~= nil and win:IsShown()
end

-- Opens the window (on a source when name is given)
function M.Open(name)
  if not win then CreateWindow() end
  Theme.Refresh()
  if name and (M.Sources()[name] or M.drafts[name]) then selected = name end
  win:Show()
  M.Redraw()
end

function M.Select(name)
  selected = name or VARIABLES
  if win then win.cellFor = nil end
  M.Redraw()
end
