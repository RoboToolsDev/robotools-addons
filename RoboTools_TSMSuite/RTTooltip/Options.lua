--[[
  RT Tooltip: options page (a child of the Suite's page). ShowKeys.lua makes its top.
  Your lines are in tooltip order, each with its label, format and color, and read like the tooltip: a header is a
  title, a name box and a color, with its lines indented under it. The first is the block's own heading, "Pricing
  Info". It stays on top, and off the tooltip it waits in Add sources like any line you hide.
  In the saved list headers and dividers are lines like any other (Sections.lua). Only this page and the tooltip draw
  them as groups.
  Under your lines is every other TSM source (AddList.lua). - and + move a row between the two lists. A row dragged by
  any spot that isn't a box, button or swatch is reordered, or moves between them (Drag.lua).
  Every edit saves right away, from the working copy, draft.

  A "line" is one line of the tooltip block: { source, label, format, on, hideZero, color } (RTTooltip.lua).
  A "source" is a TSM price source you could add: { key, label, custom, format } (M.AllSources).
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
local LABEL_WIDTH = 170 -- a line's label box. A header's is wider by the indent, so both end at the same place
local FORMAT_WIDTH = 130 -- the format dropdown: "Gold + trend" fits
local EDITOR_WIDTH, EDITOR_START_HEIGHT = 610, 100 -- Refresh sets its real height, and the page fits it
local ACTION_SIZE = 18 -- a line's minus button
local SECTION_BUTTON_WIDTH = 96 -- New Header, New Divider
local EMPTY_NOTE_HEIGHT = 22 -- the "nothing here" line of an empty list

local page, editor

--[[
  The editor's working copy, saved on every change: { top, lines, show, stackKey }.
  top is the first header as a line (M.TopHeader), and its label is the block's heading.
]]
local draft

local editorRow -- the editor's page row (Load, IsDirty, Commit)
local sources = {} -- M.AllSources(), read when the page opens
local sourceExists = {} -- [source name, lowercase] = what M.SourceExists said, asked once per page open
local topRow -- the first header's row

-- The row frames of your lines under it, reused (M.lineRows is for anything outside this file)
local lineRows = {}
M.lineRows = lineRows

local Refresh

--- Get the editor's working copy, nil until the page opens
function M.Draft()
  return draft
end

--- Save the editor right away after a change
local function Changed()
  if draft and editorRow and editorRow.IsDirty() then
    Core.SafeCall(M, "saving the tooltip lines", editorRow.Commit)

    -- A header's or a table's title with no color of its own follows the first header's
    for _, row in ipairs(lineRows) do
      local follows = row.line and (M.IsHeader(row.line) or M.BlockOf(row.line.source))
      if row:IsShown() and follows then
        row.color.Refresh()
      end
    end
  end
end

local function SourceExists(sourceName)
  local key = sourceName:lower()
  if sourceExists[key] == nil then
    sourceExists[key] = M.SourceExists(sourceName)
  end
  return sourceExists[key]
end

-- Your lines as they were saved when the page opened
local linesAtOpen = {}

--[[
  Find the line a source had when the page opened, or nil. Every edit saves right away, so the saved list would count a
  line you only just added as remembered.
]]
local function LineAtOpen(sourceName)
  for _, line in ipairs(linesAtOpen) do
    if (line.source or ""):lower() == sourceName:lower() then
      return line
    end
  end
end

--- Edits to the working copy

--- Take a line out of the working copy's list
local function RemoveFromDraft(line)
  for index, existing in ipairs(draft.lines) do
    if existing == line then
      table.remove(draft.lines, index)
      return
    end
  end
end

--- Put a line before the slot-th of your lines, or at the bottom when slot is past the end. A header brings its lines
local function PlaceAt(line, slot)
  local shown = M.ShownLines(draft.lines)
  local moving, lineAtSlot = M.MovesWith(shown, line), shown[slot]

  -- One that isn't on yet
  if #moving == 0 then
    moving = { line }
  end

  for _, moved in ipairs(moving) do
    -- Dropped on itself
    if moved == lineAtSlot then
      return
    end
  end

  for _, moved in ipairs(moving) do RemoveFromDraft(moved) end
  line.on = true

  -- Past the end means right after the last line that's on. The off ones stay behind it
  local index = 1
  for position, existing in ipairs(draft.lines) do
    if existing == lineAtSlot then
      index = position
      break
    end

    if not lineAtSlot and existing.on then
      index = position + 1
    end
  end

  for offset, moved in ipairs(moving) do
    table.insert(draft.lines, index + offset - 1, moved)
  end
end

--[[
  Add a source to your lines at slot, or at the bottom: its remembered line, or a new one.
  The block's own heading goes back on top, wherever it's dropped.
]]
local function AddSource(source, slot)
  if source.key == M.HEADING_SOURCE then
    draft.top.on = true
    return
  end

  local remembered
  for _, line in ipairs(draft.lines) do
    if (line.source or ""):lower() == source.key then
      remembered = line
    end
  end

  PlaceAt(remembered or M.NewLine(source), slot or (#M.ShownLines(draft.lines) + 1))
end

--[[
  Take a line out of your lines. One that was saved is remembered, with its label, format and color, and a new one is
  dropped. A header or divider is always dropped: there can be many, and none is a source to add again.
  A header's lines stay, under the header above it.
]]
local function RemoveLine(line)
  line.on = false
  if LineAtOpen(line.source or "") and not M.SectionOf(line.source) then
    return
  end
  RemoveFromDraft(line)
end

--- Find the row a line shows on, or nil
local function RowOf(line)
  for _, row in ipairs(lineRows) do
    if row:IsShown() and row.line == line then
      return row
    end
  end
end

--- Add a header or a divider at the bottom of your lines, in view, a header ready to be named
local function AddSection(source)
  local line = M.NewSection(source)
  PlaceAt(line, #M.ShownLines(draft.lines) + 1)
  Refresh()
  local row = RowOf(line)
  if not row then
    return
  end

  if row.label:IsShown() then
    row.label:SetFocus()
    row.label:HighlightText()
  end

  page:ScrollToRow(row)
end

--- Drop what was dragged, { line } or { source }, this far down from the editor's top (Drag.lua lets go of it here)
function M.Drop(item, down)
  if type(down) ~= "number" then
    return
  end

  local target = M.DropTarget(down, item.line)
  local row = item.line and RowOf(item.line)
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

  -- A line that was being named still is: its label box gets the focus back, on the row it's on now
  row = isNaming and RowOf(item.line)
  if row then
    row.label:SetFocus()
  end
end

--- Rows (each drags by the row itself: Drag.lua)

--[[
  Find what a row's hover says about its source: its key, TSM's description, whether it's one of your custom sources,
  and whether TSM doesn't have it. A source TSM doesn't list has only its key.
]]
local function SourceInfo(key)
  key = strtrim(key or ""):lower()
  for _, source in ipairs(sources) do
    if source.key == key then
      return key, source.label, source.custom
    end
  end

  -- A source TSM doesn't have says only "not in TSM"
  return key, nil, false, not SourceExists(key)
end

--[[
  List the formats a line's dropdown offers. An info line, the Suggest and a block have one of their own, and a header
  or divider has its looks. Gold + trend is only for price lines (Gold now) and TSM's own trend sources, not for %,
  counts or flags.
]]
local function FormatEntries(line)
  local only = line
    and (
      M.INFO_SOURCES[(line.source or ""):lower()] and "text"
      or M.IsSuggest(line.source) and M.SUGGEST_FORMAT
      or M.BlockOf(line.source) and M.BLOCK_FORMAT
    )
  if only then
    return { { text = FORMAT_NAMES[only], value = only } }
  end

  local section = line and M.SectionOf(line.source)
  if section then
    local looks = {}
    for index, format in ipairs(section.formats) do
      looks[index] = { text = FORMAT_NAMES[format], value = format }
    end

    return looks
  end

  local canTrend = line and (line.format == "gold" or line.format == "trend" or M.TSMHasTrend(line.source))
  local entries = {}
  for _, format in ipairs(M.FORMATS) do
    if format ~= "trend" or canTrend then
      entries[#entries + 1] = { text = FORMAT_NAMES[format], value = format }
    end
  end

  return entries
end

--[[
  Make a row for one of your lines: [-] [label box] variable name [format] [color]. row.line is the line it shows.
  A header has only its name box and its color. A divider has only its look, and its name where the label box would be.
  isTop is the first header's row. It stays on top, so it doesn't drag. Its - hides it, and Add sources has it then.
]]
local function CreateLineRow(isTop)
  local row = CreateFrame("Frame", nil, editor)
  row:SetSize(ROW_WIDTH, LINE_ROW_HEIGHT)
  UI.AddDevInfo(row, "tooltip line row", M, function(self)
    local line = self.line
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
  end, function(self)
    return self.line and (self.line.label ~= "" and self.line.label or self.line.source)
  end)

  if not isTop then
    M.DragByRow(row, function()
      local section = M.SectionOf(row.line.source)
      return { line = row.line }, row.line.label ~= "" and row.line.label or section and section.name or row.line.source
    end)
  end

  local action = UI.GlyphButton(row, ACTION_SIZE, function()
    return not isTop and row.line and M.SectionOf(row.line.source) and "Remove" or "Hide from tooltip"
  end, M)

  action.glyph:SetText("-")
  action:SetPoint("LEFT", 0, 0)
  action:SetScript(
    "OnClick",
    Core.Guard(M, "taking a line off the tooltip", function()
      RemoveLine(row.line)
      Refresh()
    end)
  )
  row.action = action

  local label = UI.TextBox(row, LABEL_WIDTH, 20, M)
  UI.SetDevName(label, isTop and "Tooltip heading" or "Line label")
  label:SetPoint("LEFT", action, "RIGHT", 10, 0)
  label:SetScript(
    "OnTextChanged",
    Core.Guard(M, "renaming a tooltip line", function(box, typedByPlayer)
      if not typedByPlayer then
        return
      end
      row.line.label = strtrim(box:GetText() or "")
      Changed()
    end)
  )
  label:SetScript("OnEnterPressed", function(box) box:ClearFocus() end)
  label:SetScript("OnEscapePressed", function(box) box:ClearFocus() end)
  row.label = label

  local dividerName = Theme.Text(row:CreateFontString(nil, "ARTWORK"), "text")
  dividerName:SetPoint("LEFT", action, "RIGHT", 10, 0)
  dividerName:SetText(M.SECTIONS["rt:divider"].name)
  row.dividerName = dividerName

  local sourceText = Theme.Text(row:CreateFontString(nil, "ARTWORK"), "dim")
  sourceText:SetPoint("LEFT", label, "RIGHT", 10, 0)
  sourceText:SetWidth(130)
  sourceText:SetJustifyH("LEFT")
  sourceText:SetWordWrap(false)
  M.AddOriginTip(sourceText, function()
    return SourceInfo(row.line and row.line.source)
  end)

  if not isTop then
    M.DragFromText(row, sourceText)
  end

  row.sourceText = sourceText

  -- The dropdown shows each format's name ("Gold + trend") and hands back its key ("trend")
  row.PickFormat = Core.Guard(M, "changing a tooltip line's format", function(format)
    if not FORMAT_NAMES[format] then
      return
    end

    row.line.format = format
    row.refreshFormat()

    -- The color it has without one of its own goes by the format: a flag is green
    row.color.Refresh()
    Changed()
  end)

  row.FormatList = function() return FormatEntries(row.line) end
  local formatDropdown, refreshFormat = Options.Dropdown(row, FORMAT_WIDTH, "", row.FormatList, function(format)
    return row.line ~= nil and row.line.format == format
  end, row.PickFormat)

  formatDropdown:SetPoint("LEFT", sourceText, "RIGHT", 6, 0)
  row.format, row.refreshFormat = formatDropdown, refreshFormat

  local colorSwatch = Options.ColorSwatch(row, M, function()
    return M.LineColor(row.line), row.line.color == nil
  end, function(color)
    row.line.color = color
    Changed()
  end)

  colorSwatch:SetPoint("LEFT", formatDropdown, "RIGHT", 10, 0)
  row.color = colorSwatch
  return row
end

local function LineRow(index)
  lineRows[index] = lineRows[index] or CreateLineRow(false)
  return lineRows[index]
end

--- Show a line on a row, y down from the editor's top (negative): a header at the left edge, other lines indented
local function FillLineRow(row, line, y)
  if row.line ~= line then
    -- An open color picker, or a label being typed, was for the row's old line
    row.color.Detach()
    row.label:ClearFocus()
  end

  row.line = line
  row.label:SetText(line.label or "")
  row.label:SetCursorPosition(0)

  local sourceName, block, section = line.source or "", M.BlockOf(line.source), M.SectionOf(line.source)
  local isDivider, isHeader = section ~= nil and section.kind == "divider", M.IsHeader(line)
  local indent = isHeader and 0 or LINE_INDENT

  row:ClearAllPoints()
  row:SetPoint("TOPLEFT", editor, "TOPLEFT", indent, y)
  row:SetWidth(ROW_WIDTH - indent)
  row.label:SetWidth(LABEL_WIDTH + LINE_INDENT - indent)

  local font = Theme.Font(isHeader and "header" or "text")
  if font then
    row.label:SetFontObject(font)
  end

  UI.SetTextRole(row.label, isHeader and "accent" or nil)
  row.label:SetShown(not isDivider)
  row.dividerName:SetShown(isDivider)
  row.format:SetShown(not isHeader)
  row.color:SetShown(not isDivider)
  if section then
    row.sourceText:SetText("")
  elseif block then
    -- Amber while TSM shows its own, so ours stays hidden. The hover says so
    row.sourceText:SetText(
      M.TSMShowsBlock(block) and (Options.Code("warn") .. block.variable .. "|r") or block.variable
    )
  else
    row.sourceText:SetText(
      SourceExists(sourceName) and M.VariableName(sourceName)
        or (Options.Code("bad") .. sourceName .. " (not in TSM)|r")
    )
  end

  row.refreshFormat()
  row.color.Refresh()
  row:Show()
end

--- Lay out the first header, your lines, then the sources to add (AddList.lua), and save
function Refresh()
  FillLineRow(topRow, draft.top, -LAYOUT.headingTop)
  topRow:SetShown(draft.top.on)

  -- Where the next thing goes, counted down from the editor's top, so it's negative
  local y = -M.LinesTop()
  local shownCount = 0
  for _, line in ipairs(draft.lines) do
    if line.on then
      shownCount = shownCount + 1
      FillLineRow(LineRow(shownCount), line, y)
      y = y - LINE_ROW_HEIGHT
    end
  end

  for index = shownCount + 1, #lineRows do lineRows[index]:Hide() end
  editor.count = shownCount

  editor.empty:SetShown(shownCount == 0)
  if shownCount == 0 then
    editor.empty:ClearAllPoints()
    editor.empty:SetPoint("TOPLEFT", editor, "TOPLEFT", LINE_INDENT, y - 4)
    y = y - EMPTY_NOTE_HEIGHT
  end

  local addable = sources
  if not draft.top.on then
    addable = { M.HeadingSource(draft.top.label ~= "" and draft.top.label or M.HEADING), unpack(sources) }
  end

  M.FillAddList(y, draft.lines, addable)

  -- The page's height and the section boxes follow the lines, and it fits the add list again first
  page:Relayout()
  Changed()
end

--- The page

--[[
  Make the line editor, the first thing in the Tooltip Settings group (groupTitle): "Your lines", then "Add sources"
  (AddList.lua) with the New Header and New Divider buttons beside its search box.
  Refresh makes the rows of both lists as they're needed.
]]
local function CreateEditor(groupTitle)
  local linesHeader = page:Header(groupTitle, "Your lines")
  editor = CreateFrame("Frame", nil, page.panel)
  editor:SetSize(EDITOR_WIDTH, EDITOR_START_HEIGHT)
  editor:SetPoint("TOPLEFT", linesHeader, "TOPLEFT", 0, 0)
  M.editor = editor
  editor.linesHeader = linesHeader

  editor.empty = Theme.Text(editor:CreateFontString(nil, "ARTWORK"), "dim")
  editor.empty:SetText("No lines yet: add sources below.")

  topRow = CreateLineRow(true)
  editor.topRow = topRow
  M.headingBox, M.headingSwatch = topRow.label, topRow.color

  M.CreateAddList(page, editor, function(source)
    AddSource(source)
    Refresh()
  end, function()
    if draft then
      Refresh()
    end
  end)

  -- New Header and New Divider go beside the search box, so everything you can add is in one place
  local previous = M.searchBox
  editor.sectionButtons = {}
  for _, source in ipairs(M.SECTION_SOURCES) do
    local button = Options.SmallButton(editor, "New " .. M.SECTIONS[source].name, SECTION_BUTTON_WIDTH)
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

  M.CreateDrag(page, editor)
end

--- Build the settings page (M:OnEnable calls this)
function M.CreateOptions()
  page = Options.NewPage(M, { parent = S.page })
  M.optionsPage = page

  local anchor = page:Text(page.title, Options.ModuleLine(M), nil, -8)
  M.descriptionText = anchor

  -- Visibility Settings, then the top of the Tooltip Settings group (both ShowKeys.lua), with the line editor inside it
  local draftOf = function() return draft end
  anchor = page:Header(anchor, "Visibility Settings")
  local refreshShowKeys, lastShowRow = M.CreateShowSection(page, anchor, draftOf, Changed)
  CreateEditor(M.CreateSettingsHead(page, M.CreateBlocksNote(page, lastShowRow)))
  page:EndGroup(editor)

  -- Load fills the working copy from the saved settings as the page opens, IsDirty compares them, Commit saves it
  editorRow = {
    Load = function()
      M.EndDrag()
      draft = {
        top = M.TopHeader(M.Heading(), M.CopyColor(M.db.global.headingColor), M.IsHeadingOn()),
        lines = M.CopyLines(M.Lines()),
        show = M.db.global.show,
        stackKey = M.db.global.stackKey,
      }
      linesAtOpen = M.CopyLines(M.Lines())
      refreshShowKeys()
      sources, sourceExists = M.AllSources(), {}
      Refresh()
    end,
    IsDirty = function()
      if not draft then
        return false
      end

      return (draft.top.label ~= "" and draft.top.label or M.HEADING) ~= M.Heading()
        or draft.top.on ~= M.IsHeadingOn()
        or draft.show ~= M.db.global.show
        or draft.stackKey ~= M.db.global.stackKey
        or not M.SameColor(draft.top.color, M.db.global.headingColor)
        or not M.SameLines(draft.lines, M.Lines())
    end,
    Commit = function()
      local saved = M.db.global
      if M.KEY_OFFERED[draft.show] then
        saved.show = draft.show
      end

      if M.KEY_OFFERED[draft.stackKey] then
        saved.stackKey = draft.stackKey
      end

      M.SaveLook(draft.top, draft.lines)
    end,
  }
  page:Add(editor, editorRow)

  --[[
    New lines came from another account. An open page loads itself again, and a shut one lets go of its old copy here,
    so no late edit of it writes the old lines back.
  ]]
  Core.AccountSync.OnArrived(function()
    if draft and not page.outer:IsShown() then
      editorRow.Load()
    end
  end)

  page:Register()
end
