--[[
  RT Tooltip: options page. ShowKeys.lua makes its top, AddList.lua the Add sources table, and Drag.lua drags the rows.
  A "line" is one line of the tooltip block, a "source" a TSM price source you could add (M.GetAllSources).
]]

local _, ns = ...
local Core, M, S = ns.Core, ns.RTTooltip, ns.Suite
local Options, UI, Theme = Core.Options, Core.UI, Core.Theme

local FORMAT_NAMES = {
  gold = "Gold",
  trend = "Gold + trend",
  percent = "Percent",
  number = "Count",
  flag = "Flag",
  text = "Text",
  [M.SUGGEST_FORMAT] = "Suggest",
  [M.BLOCK_FORMAT] = "Block",
  header = "Header",
  line = "Thin line",
  blank = "Blank line",
}
local LAYOUT = M.EDITOR_LAYOUT -- from Drag.lua
local ROW_WIDTH, LINE_ROW_HEIGHT = LAYOUT.rowWidth, LAYOUT.lineRowHeight
local LINE_INDENT = 16 -- a line's row, in from its header's
local LABEL_WIDTH = 170 -- a header's is wider by the indent, so both end at the same place
local FORMAT_WIDTH = 130 -- "Gold + trend" fits
local SOURCE_TEXT_WIDTH = 130 -- a row's variable name
local LABEL_HEIGHT = 20 -- a row's label box
local EDITOR_WIDTH, EDITOR_START_HEIGHT = 610, 100 -- Refresh sets its real height
local ACTION_SIZE = 18 -- a line's minus button
local SECTION_BUTTON_WIDTH = 96 -- New Header, New Divider
local EMPTY_NOTE_HEIGHT = 22 -- the "nothing here" line of an empty list

local page, editor

-- The editor's working copy, saved on every change. heading is the tooltip's heading as a line (M.BuildHeadingLine)
local draft

local editorRow -- the editor's page row (Load, IsDirty, SaveEditor)
local sources = {} -- M.GetAllSources(), read when the page opens
local sourceExists = {} -- [source name, lowercase] = what M.DoesSourceExist said
local headingRow
local refreshShowKeys -- puts the working copy's keys on the page's two rows (M.CreateShowSection)

-- The rows of your lines, below the heading's, reused
local lineRows = {}
M.lineRows = lineRows

local Refresh

--- Get the editor's working copy, nil until the page opens
function M.GetDraft()
  return draft
end

--- Save the editor right away after a change
local function OnEditorChanged()
  if not (draft and editorRow and editorRow.IsDirty()) then
    return
  end

  Core.RunSafely(M, "saving the tooltip lines", editorRow.SaveEditor)

  -- A header's or a table's title with no color of its own follows the heading's
  for _, row in ipairs(lineRows) do
    local usesHeadingColor = row.line and (M.IsHeader(row.line) or M.GetSourceBlock(row.line.source))
    if row:IsShown() and usesHeadingColor then
      row.color.Refresh()
    end
  end
end

--- Check whether a source has values, asked once per source each time the page opens
local function DoesSourceExist(sourceName)
  local key = sourceName:lower()
  if sourceExists[key] == nil then
    sourceExists[key] = M.DoesSourceExist(sourceName)
  end
  return sourceExists[key]
end

-- Your lines as they were saved when the page opened
local linesAtOpen = {}

--- Find the line a source had when the page opened. Every edit saves right away, so the saved list has new ones too
local function FindLineAtOpen(sourceName)
  for _, line in ipairs(linesAtOpen) do
    if (line.source or ""):lower() == sourceName:lower() then
      return line
    end
  end
end

--- Edits to the working copy

--- Take a line out of the working copy's list
local function RemoveFromDraft(line)
  for index, draftLine in ipairs(draft.lines) do
    if draftLine == line then
      table.remove(draft.lines, index)
      return
    end
  end
end

--- Find where in the list a line goes to land before lineAtSlot, or with none, after the last line that's on
local function FindInsertIndex(lineAtSlot)
  local index = 1
  for position, draftLine in ipairs(draft.lines) do
    if draftLine == lineAtSlot then
      return position
    end

    if not lineAtSlot and draftLine.on then
      index = position + 1
    end
  end

  return index
end

--- Put a line before the slot-th of your lines, or at the bottom. A header brings its lines
local function PlaceAt(line, slot)
  local shownLines = M.GetShownLines(draft.lines)
  local movingLines, lineAtSlot = M.GetLinesToMove(shownLines, line), shownLines[slot]

  -- One that isn't on yet
  if #movingLines == 0 then
    movingLines = { line }
  end

  for _, movedLine in ipairs(movingLines) do
    -- Dropped on itself
    if movedLine == lineAtSlot then
      return
    end
  end

  for _, movedLine in ipairs(movingLines) do RemoveFromDraft(movedLine) end
  line.on = true

  local index = FindInsertIndex(lineAtSlot)
  for offset, movedLine in ipairs(movingLines) do
    table.insert(draft.lines, index + offset - 1, movedLine)
  end
end

--- Add a source to your lines at slot, or at the bottom: its remembered line, or a new one
local function AddSource(source, slot)
  if source.key == M.HEADING_SOURCE then
    draft.heading.on = true
    return
  end

  local rememberedLine
  for _, line in ipairs(draft.lines) do
    if (line.source or ""):lower() == source.key then
      rememberedLine = line
    end
  end

  PlaceAt(rememberedLine or M.NewLine(source), slot or (#M.GetShownLines(draft.lines) + 1))
end

--- Take a line off. One from before the page opened is remembered. A newer one, a header or a divider is dropped
local function RemoveLine(line)
  line.on = false
  if FindLineAtOpen(line.source or "") and not M.GetSourceSection(line.source) then
    return
  end
  RemoveFromDraft(line)
end

--- Find the row a line shows on
local function FindLineRow(line)
  for _, row in ipairs(lineRows) do
    if row:IsShown() and row.line == line then
      return row
    end
  end
end

--- Add a header or a divider at the bottom of your lines, in view
local function AddSection(source)
  local line = M.NewSection(source)
  PlaceAt(line, #M.GetShownLines(draft.lines) + 1)
  Refresh()
  local row = FindLineRow(line)
  if not row then
    return
  end

  if row.label:IsShown() then
    row.label:SetFocus()
    row.label:HighlightText()
  end

  page:ScrollToRow(row)
end

--- Drop what was dragged, { line } or { source }, this far down from the editor's top
function M.DropDraggedItem(item, down)
  if type(down) ~= "number" then
    return
  end

  local target = M.GetDropTarget(down, item.line)
  local row = item.line and FindLineRow(item.line)
  local isNaming = row and row.label:HasFocus()
  if target == "add" then
    if item.line then
      RemoveLine(item.line)
    end
  elseif item.line then
    PlaceAt(item.line, target)
  else
    AddSource(item.source, target)
  end

  Refresh()

  -- A line that was being named still is, so its label box gets the focus back
  row = isNaming and FindLineRow(item.line)
  if row then
    row.label:SetFocus()
  end
end

--- Rows

--- Get what a row's hover says about its source
local function GetSourceInfo(key)
  key = strtrim(key or ""):lower()
  for _, source in ipairs(sources) do
    if source.key == key then
      return key, source.label, source.custom
    end
  end

  return key, nil, false, not DoesSourceExist(key)
end

--- Find the one format a source can have, if it has only one
local function FindOnlyFormat(sourceName)
  if M.INFO_SOURCES[(sourceName or ""):lower()] then
    return "text"
  end

  if M.IsSuggest(sourceName) then
    return M.SUGGEST_FORMAT
  end

  if M.GetSourceBlock(sourceName) then
    return M.BLOCK_FORMAT
  end
end

--- List the formats a line's dropdown offers. Gold + trend is only for price lines and TSM's own trend sources
local function GetFormatEntries(line)
  local onlyFormat = line and FindOnlyFormat(line.source)
  if onlyFormat then
    return { { text = FORMAT_NAMES[onlyFormat], value = onlyFormat } }
  end

  local section = line and M.GetSourceSection(line.source)
  if section then
    local formatEntries = {}
    for index, format in ipairs(section.formats) do
      formatEntries[index] = { text = FORMAT_NAMES[format], value = format }
    end

    return formatEntries
  end

  local canTrend = line and (line.format == "gold" or line.format == "trend" or M.HasTSMTrend(line.source))
  local entries = {}
  for _, format in ipairs(M.FORMATS) do
    if format ~= "trend" or canTrend then
      entries[#entries + 1] = { text = FORMAT_NAMES[format], value = format }
    end
  end

  return entries
end

--- List what the dev tooltip says about a line's row
local function GetRowDevFields(row)
  local line = row.line
  if not line then
    return {}
  end

  return {
    { "Source", tostring(line.source) },
    { "Label", line.label ~= "" and tostring(line.label) or "(none)" },
    { "Format", tostring(line.format) },
    { "On", tostring(line.on) },
    { "Own color", tostring(line.color ~= nil) },
  }
end

local function GetRowDevName(row)
  return row.line and (row.line.label ~= "" and row.line.label or row.line.source)
end

--- Get what a dragged row hands over, and what its ghost says
local function GetRowDragItem(row)
  local line = row.line
  local section = M.GetSourceSection(line.source)
  local text
  if line.label and line.label ~= "" then
    text = line.label
  elseif section then
    text = section.name
  else
    text = line.source
  end

  return { line = line }, text
end

--- Make a row's minus button
local function CreateRemoveButton(row, isHeading)
  local button = UI.CreateGlyphButton(row, ACTION_SIZE, function()
    if not isHeading and row.line and M.GetSourceSection(row.line.source) then
      return "Remove"
    end
    return "Hide from tooltip"
  end, M)

  button.glyph:SetText("-")
  button:SetPoint("LEFT", 0, 0)
  button:SetScript(
    "OnClick",
    Core.Guard(M, "taking a line off the tooltip", function()
      RemoveLine(row.line)
      Refresh()
    end)
  )
  return button
end

--- Make the box that names a row's line
local function CreateLabelBox(row, isHeading)
  local label = UI.CreateTextBox(row, LABEL_WIDTH, LABEL_HEIGHT, M)
  UI.SetDevName(label, isHeading and "Tooltip heading" or "Line label")
  label:SetPoint("LEFT", row.action, "RIGHT", 10, 0)

  label:SetScript(
    "OnTextChanged",
    Core.Guard(M, "renaming a tooltip line", function(box, typedByPlayer)
      if not typedByPlayer then
        return
      end
      row.line.label = strtrim(box:GetText() or "")
      OnEditorChanged()
    end)
  )
  label:SetScript("OnEnterPressed", function(box) box:ClearFocus() end)
  label:SetScript("OnEscapePressed", function(box) box:ClearFocus() end)
  return label
end

--- Make the text for the variable name, with its source's hover
local function CreateSourceText(row, isHeading)
  local sourceText = Theme.StyleText(row:CreateFontString(nil, "ARTWORK"), "dim")
  sourceText:SetPoint("LEFT", row.label, "RIGHT", 10, 0)
  sourceText:SetWidth(SOURCE_TEXT_WIDTH)
  sourceText:SetJustifyH("LEFT")
  sourceText:SetWordWrap(false)
  M.AddOriginTip(sourceText, function()
    return GetSourceInfo(row.line and row.line.source)
  end)

  if not isHeading then
    M.EnableTextDrag(row, sourceText)
  end

  return sourceText
end

--- Give a row its format dropdown, with PickFormat and GetFormats
local function AddFormatDropdown(row)
  row.PickFormat = Core.Guard(M, "changing a tooltip line's format", function(format)
    if not FORMAT_NAMES[format] then
      return
    end

    row.line.format = format
    row.refreshFormat()

    -- The color it has without one of its own goes by the format
    row.color.Refresh()
    OnEditorChanged()
  end)

  row.GetFormats = function() return GetFormatEntries(row.line) end
  local formatDropdown, refreshFormat = Options.CreateDropdown(row, FORMAT_WIDTH, "", row.GetFormats, function(format)
    return row.line ~= nil and row.line.format == format
  end, row.PickFormat)

  formatDropdown:SetPoint("LEFT", row.sourceText, "RIGHT", 6, 0)
  row.format, row.refreshFormat = formatDropdown, refreshFormat
end

--- Make a row's color swatch
local function CreateRowColor(row)
  local colorSwatch = Options.CreateColorSwatch(row, M, function()
    return M.GetLineColor(row.line), row.line.color == nil
  end, function(color)
    row.line.color = color
    OnEditorChanged()
  end)

  colorSwatch:SetPoint("LEFT", row.format, "RIGHT", 10, 0)
  return colorSwatch
end

--- Make a row for one of your lines: [-] [label box] variable name [format] [color]. The heading's stays on top
local function CreateLineRow(isHeading)
  local row = CreateFrame("Frame", nil, editor)
  row:SetSize(ROW_WIDTH, LINE_ROW_HEIGHT)
  UI.AddDevInfo(row, "tooltip line row", M, GetRowDevFields, GetRowDevName)
  if not isHeading then
    M.EnableRowDrag(row, function() return GetRowDragItem(row) end)
  end

  row.action = CreateRemoveButton(row, isHeading)
  row.label = CreateLabelBox(row, isHeading)

  local dividerName = Theme.StyleText(row:CreateFontString(nil, "ARTWORK"), "text")
  dividerName:SetPoint("LEFT", row.action, "RIGHT", 10, 0)
  dividerName:SetText(M.SECTIONS["rt:divider"].name)
  row.dividerName = dividerName

  row.sourceText = CreateSourceText(row, isHeading)
  AddFormatDropdown(row)
  row.color = CreateRowColor(row)
  return row
end

--- Get a row of your lines, made the first time
local function GetRowAt(index)
  lineRows[index] = lineRows[index] or CreateLineRow(false)
  return lineRows[index]
end

--- Build what a row says its line's source is: nothing for a header or divider, red for one TSM doesn't have
local function BuildSourceText(line)
  if M.GetSourceSection(line.source) then
    return ""
  end

  local block = M.GetSourceBlock(line.source)
  if block then
    -- Amber while TSM shows its own, so ours stays hidden
    return M.IsBlockShownByTSM(block) and (Options.GetCode("warn") .. block.variable .. "|r") or block.variable
  end

  local sourceName = line.source or ""
  if DoesSourceExist(sourceName) then
    return M.GetVariableName(sourceName)
  end
  return Options.GetCode("bad") .. sourceName .. " (not in TSM)|r"
end

--- Place a row and give it the shape of its line: a header, a divider, or a line under them
local function LayoutLineRow(row, line, y)
  local section = M.GetSourceSection(line.source)
  local isDivider, isHeader = section ~= nil and section.kind == "divider", M.IsHeader(line)
  local indent = isHeader and 0 or LINE_INDENT

  row:ClearAllPoints()
  row:SetPoint("TOPLEFT", editor, "TOPLEFT", indent, y)
  row:SetWidth(ROW_WIDTH - indent)
  row.label:SetWidth(LABEL_WIDTH + LINE_INDENT - indent)

  local font = Theme.GetFont(isHeader and "header" or "text")
  if font then
    row.label:SetFontObject(font)
  end

  UI.SetTextRole(row.label, isHeader and "accent" or nil)
  row.label:SetShown(not isDivider)
  row.dividerName:SetShown(isDivider)
  row.format:SetShown(not isHeader)
  row.color:SetShown(not isDivider)
end

--- Show a line on a row, y down from the editor's top (negative)
local function FillLineRow(row, line, y)
  if row.line ~= line then
    -- An open color picker, or a label being typed, was for the row's old line
    row.color.Detach()
    row.label:ClearFocus()
  end

  row.line = line
  row.label:SetText(line.label or "")
  row.label:SetCursorPosition(0)

  LayoutLineRow(row, line, y)
  row.sourceText:SetText(BuildSourceText(line))
  row.refreshFormat()
  row.color.Refresh()
  row:Show()
end

--- Put your lines that are on in rows. Returns how many, and where the next thing goes
local function FillShownLines()
  -- Counted down from the editor's top, so it's negative
  local y = -M.GetLinesTop()
  local shownCount = 0
  for _, line in ipairs(draft.lines) do
    if line.on then
      shownCount = shownCount + 1
      FillLineRow(GetRowAt(shownCount), line, y)
      y = y - LINE_ROW_HEIGHT
    end
  end

  for index = shownCount + 1, #lineRows do lineRows[index]:Hide() end
  return shownCount, y
end

--- Get what the add list offers: the sources, and the heading while it's off
local function GetAddableSources()
  if draft.heading.on then
    return sources
  end
  return { M.GetHeadingSource(draft.heading.label ~= "" and draft.heading.label or M.HEADING), unpack(sources) }
end

--- Lay out the heading, your lines, then the sources to add, and save
function Refresh()
  FillLineRow(headingRow, draft.heading, -LAYOUT.headingTop)
  headingRow:SetShown(draft.heading.on)

  local shownCount, y = FillShownLines()
  editor.count = shownCount

  editor.empty:SetShown(shownCount == 0)
  if shownCount == 0 then
    editor.empty:ClearAllPoints()
    editor.empty:SetPoint("TOPLEFT", editor, "TOPLEFT", LINE_INDENT, y - 4)
    y = y - EMPTY_NOTE_HEIGHT
  end

  M.FillAddList(y, draft.lines, GetAddableSources())

  -- The page's height and the section boxes follow the lines
  page:LayoutAgain()
  OnEditorChanged()
end

--- The page

--- Make the New Header and New Divider buttons, beside the search box
local function CreateSectionButtons()
  local previous = M.searchBox
  editor.sectionButtons = {}

  for _, source in ipairs(M.SECTION_SOURCES) do
    local button = Options.CreateSmallButton(editor, "New " .. M.SECTIONS[source].name, SECTION_BUTTON_WIDTH)
    button:SetPoint("LEFT", previous, "RIGHT", previous == M.searchBox and 16 or 6, 0)
    button:SetScript(
      "OnClick",
      Core.Guard(M, "adding a header or divider to the tooltip", function()
        if draft then
          AddSection(source)
        end
      end)
    )
    editor.sectionButtons[source] = button
    previous = button
  end
end

--- Make the line editor, the first thing in the Tooltip Settings group
local function CreateEditor(groupTitle)
  local linesHeader = page:AddHeader(groupTitle, "Your lines")
  editor = CreateFrame("Frame", nil, page.panel)
  editor:SetSize(EDITOR_WIDTH, EDITOR_START_HEIGHT)
  editor:SetPoint("TOPLEFT", linesHeader, "TOPLEFT", 0, 0)
  M.editor = editor
  editor.linesHeader = linesHeader

  editor.empty = Theme.StyleText(editor:CreateFontString(nil, "ARTWORK"), "dim")
  editor.empty:SetText("No lines yet: add sources below.")

  headingRow = CreateLineRow(true)
  editor.headingRow = headingRow
  M.headingBox, M.headingSwatch = headingRow.label, headingRow.color

  M.CreateAddList(page, editor, function(source)
    AddSource(source)
    Refresh()
  end, function()
    if draft then
      Refresh()
    end
  end)

  CreateSectionButtons()
  M.CreateDrag(page, editor)
end

--- Read the saved settings into a fresh working copy, and show it
local function LoadEditor()
  M.CancelDrag()
  draft = {
    heading = M.BuildHeadingLine(M.GetHeading(), M.CopyColor(M.db.global.headingColor), M.IsHeadingOn()),
    lines = M.CopyLines(M.GetLines()),
    show = M.db.global.show,
    stackKey = M.db.global.stackKey,
  }
  linesAtOpen = M.CopyLines(M.GetLines())
  refreshShowKeys()
  sources, sourceExists = M.GetAllSources(), {}
  Refresh()
end

--- Check whether the working copy differs from what's saved
local function IsEditorDirty()
  if not draft then
    return false
  end

  return (draft.heading.label ~= "" and draft.heading.label or M.HEADING) ~= M.GetHeading()
    or draft.heading.on ~= M.IsHeadingOn()
    or draft.show ~= M.db.global.show
    or draft.stackKey ~= M.db.global.stackKey
    or not M.IsSameColor(draft.heading.color, M.db.global.headingColor)
    or not M.HasSameLines(draft.lines, M.GetLines())
end

--- Save the working copy
local function SaveEditor()
  local saved = M.db.global
  if M.KEY_OFFERED[draft.show] then
    saved.show = draft.show
  end

  if M.KEY_OFFERED[draft.stackKey] then
    saved.stackKey = draft.stackKey
  end

  M.SaveLook(draft.heading, draft.lines)
end

--- Build the settings page
function M.CreateOptions()
  page = Options.NewPage(M, { parent = S.page })
  M.optionsPage = page

  local anchor = page:AddText(page.title, Options.GetDescriptionLine(M), nil, -8)
  M.descriptionText = anchor

  anchor = page:AddHeader(anchor, "Visibility Settings")
  local lastShowRow
  refreshShowKeys, lastShowRow = M.CreateShowSection(page, anchor, M.GetDraft, OnEditorChanged)
  CreateEditor(M.CreateSettingsHead(page, M.CreateBlocksNote(page, lastShowRow)))
  page:EndGroup(editor)

  editorRow = { Load = LoadEditor, IsDirty = IsEditorDirty, SaveEditor = SaveEditor }
  page:AddRow(editor, editorRow)

  -- New lines came from another account. A shut page drops its old copy, so no late edit writes it back
  Core.AccountSync.OnSettingsArrived(function()
    if draft and not page.outer:IsShown() then
      editorRow.Load()
    end
  end)

  page:Register()
end
