-- Flag Editor: the window, what it shows and what a click does. Left: search, the RoboTools defaults (read-only)
-- and your own sources, + New. Right: the picked source as a notebook cell (Python): Run, Copy to my own, Copy as
-- TSM, a test item, and Run's output (the value, what it saves, variable changes, each line's value), then Save &
-- Reload, Delete and Undo last save along the bottom (each asks first in a popup on this window). Frame.lua builds
-- the window once; the rows of the list and of Run's lines are made here, as they are needed. Every question
-- about TSM goes to the module's logic (RTItemFlags.lua, Edit.lua).

local _, ns = ...
local Core, M = ns.Core, ns.RTItemFlags
local UI, Theme, Item = Core.UI, Core.Theme, Core.Item

local LIST_ROW_HEIGHT, CODE_ROW_HEIGHT, CODE_INDENT = 20, 17, 14
local VALUE_WIDTH = 220 -- the room each line's value gets on the right
local DIMMED_ALPHA = 0.4 -- a branch TSM didn't take
local ANYTHING = "%S" -- a cell with anything but spaces in it

local win -- the window: M.win, which Frame.lua's M.CreateWindow makes the first time it opens (M.Open)
local selected -- the source on screen (its name), or nil

-- The source on screen (its name, or nil), for the window's buttons and keys
function M.SelectedSource()
  return selected
end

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
  row:HookScript("OnEnter", function(self) if self.key then UI.SetHover(self, true) end end)
  row:HookScript("OnLeave", function(self) UI.SetHover(self, self.key == selected) end)
  UI.AddTip(row, { kind = "reveal", reveals = row.text, module = M, context = "showing a source's full name" })
  row:SetScript("OnClick", Core.Guard(M, "picking a source", function(self)
    if self.key then M.Select(self.key) end
  end))
  listRows[index] = row
  return row
end

-- Draws the list again: the two groups, with only the names the search box's text is in. listing = M.Listing()'s
-- answer when the caller has just asked for it (left out, it is asked for here)
function M.RefreshList(listing)
  local filter = (win.search:GetText() or ""):lower()
  listing = listing or M.Listing()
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
  UI.AddTip(row.code, { kind = "reveal", module = M, context = "showing a line of the source in full" })
  UI.AddTip(row.value, { kind = "reveal", module = M, context = "showing a line's full value" })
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
  win.run = nil
  if not cell:find(ANYTHING) then -- a new source, nothing written yet
    win.output:SetText(Dim() .. "Write the formula on the last line (name = value lines above it become " ..
      "variables), then Run.|r")
    ShowLines({})
    M.RefreshButtons()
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
  M.RefreshButtons()
end

-- The player typed in the cell (or pressed Tab there): a default is read-only, so typing puts it back; anything
-- else is kept for the session and waits for a Run
function M.OnCellEdited()
  if M.IsDefault(selected) then
    win.cell:SetText(M.Cell(selected))
    return
  end
  M.SetCell(selected, win.cell:GetText())
  win.output:SetText(Dim() .. "Edited: Run to see the result.|r")
  win.save:SetEnabled(true) -- (Save runs it first, and says why when TSM won't take it)
end

local function RefreshSource(name)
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

local SAVE_POPUP, DELETE_POPUP = "ROBOTOOLS_RTITEMFLAGS_SAVE", "ROBOTOOLS_RTITEMFLAGS_DELETE"
local UNDO_POPUP = "ROBOTOOLS_RTITEMFLAGS_UNDO"
local KEPT_LINE = "A backup is kept: Undo last save puts it back.\n\nYour UI will reload."

-- Runs write(data); reloads when it worked, else says why. The reload comes straight away: this runs inside the
-- confirm popup's Accept (see UI.Reload).
local function WriteThen(write)
  return function(_, data)
    local ok, why = write(data)
    if ok then UI.Reload() else M:Print(why) end
  end
end

-- The hover over the Save and Delete asks' text: each source the ask is about, by name, and its formula laid out the
-- way the editor shows it (a line a step, indented by depth), where the ask can only fit it on one line
local TIP_INDENT = "    "
local function AddFormulaLines(out, name, text)
  out[#out + 1] = Gold() .. name .. "|r"
  local lines = M.View(text, nil, nil, M.Rename)
  if type(lines) ~= "table" then
    out[#out + 1] = TIP_INDENT .. tostring(text)
    return
  end
  for _, line in ipairs(lines) do out[#out + 1] = TIP_INDENT:rep((line.depth or 0) + 1) .. Paint(line.text) end
end
local function SaveTip(data)
  local writes = data and M.SavePlan(data.name, data.run)
  if not writes then return nil end
  local out = {}
  for _, write in ipairs(writes) do AddFormulaLines(out, write.name, write.text) end
  return out
end
local function DeleteTip(data)
  local text = data and M.Sources()[data.name]
  if not text then return nil end
  local out = {}
  AddFormulaLines(out, data.name, text)
  return out
end

-- (registering a popup makes no frame: the core makes one when a popup is first shown)
local function RegisterPopups()
  local window = function() return win end
  UI.Confirm(SAVE_POPUP, "Save to TSM?\n\n%s\n\n" .. KEPT_LINE,
    WriteThen(function(data) return M.Save(data.name, data.run) end),
    { accept = "Save & Reload", module = M, context = "saving a source to TSM", window = window, bodyTip = SaveTip })
  UI.Confirm(DELETE_POPUP, "Delete %s from TSM?\n\n" .. KEPT_LINE,
    WriteThen(function(data) return M.Delete(data.name) end),
    { accept = DELETE or "Delete", module = M, context = "deleting a source from TSM", window = window,
      bodyTip = DeleteTip })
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

-- Undo last save: asks with what it puts back, or says why it can't
function M.AskUndo()
  local ok, why = M.CanUndo()
  if not ok then
    M:Print(why)
    return
  end
  UI.ShowConfirm(UNDO_POPUP, M.UndoText())
end

-- Which of the bottom row's buttons can do something now (after a Run: Save needs one TSM takes)
function M.RefreshButtons()
  win.save:SetEnabled(selected ~= nil and M.SavePlan(selected, win.run) ~= nil)
  win.delete:SetEnabled(selected ~= nil and M.CanDelete(selected) == true)
  win.undo:SetEnabled(M.LastBackup() ~= nil)
end

-- ============================================================================
-- Opening the window, picking a source, drawing it again
-- ============================================================================

-- Draws the window again for what's picked (the list, then the cell and its run)
function M.Refresh()
  if not (win and win:IsShown()) then return end
  local listing = M.Listing()
  local known = false
  for _, names in ipairs({ listing.defaults, listing.yours }) do
    for _, name in ipairs(names) do
      if name == selected then known = true end
    end
  end
  if not known then selected = nil end
  M.RefreshList(listing)
  if selected then
    RefreshSource(selected)
  else
    win.pane:Hide()
    win.empty:Show()
  end
end

function M.IsOpen()
  return win ~= nil and win:IsShown()
end

-- Through the core, so no other module calls this one: the item picked in RT Group Picker's sidebar becomes the
-- test item
local offered = false
function M.OfferToOthers()
  if offered then return end -- (one listener a session)
  offered = true
  UI.OnPickedItem(Core.Guard(M, "following the item picked in the sidebar", function(link) M.SetTestItem(link) end))
end

-- Opens the window, on a source when name is one TSM has (or a new one of yours)
function M.Open(name)
  if not M.win then
    M.CreateWindow()
    RegisterPopups()
  end
  win = M.win
  Theme.Refresh()
  if name and name ~= "" and (M.Sources()[name] or M.drafts[name]) then selected = name end
  if not selected then -- nothing asked for: the first default flag, else your first source
    local listing = M.Listing()
    selected = listing.defaults[1] or listing.yours[1]
  end
  win:Show()
  M.Refresh()
end

-- Picks a source (nil = none) and refreshes the window
function M.Select(name)
  selected = name
  if win then win.cellFor = nil end
  M.Refresh()
end
