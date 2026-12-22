-- RT Tooltip: options page (a child of the Suite's page).
-- Your lines (in tooltip order) with their label, format and color; under them every other TSM source.
-- New Header and New Divider add a line of their own kind (Sections.lua).
-- - and + move a row between the two lists; drag a row by the row itself (its name or any spot that isn't a box,
-- button or swatch) to reorder it, or drag it between the lists (the drag: Drag.lua). Every edit saves right away
-- (the working copy, `draft`, on each change). The page's top, to Heading,
-- is ShowKeys.lua. Heading and Your lines stay put: only the add list scrolls, in a box of its own that fills the
-- room the page has left, under its search box.
-- Two words used throughout: a "line" is one line of the tooltip block ({ source, label, format, on, hideZero,
-- color }, see RTTooltip.lua); a "source" is a TSM price source you could add ({ key, label, custom,
-- format }, from M.AllSources).

local _, ns = ...
local Core, M, S = ns.Core, ns.RTTooltip, ns.Suite
local Options, UI, Theme = Core.Options, Core.UI, Core.Theme

local FORMAT_NAMES = { gold = "Gold", trend = "Gold + trend", percent = "Percent", number = "Count", flag = "Flag",
  text = "Text", [M.BLOCK_FORMAT] = "Block", header = "Header", line = "Thin line", blank = "Blank line" }
local LAYOUT = M.EDITOR_LAYOUT -- (Drag.lua)
local ROW_WIDTH, LINES_TOP, LINE_ROW_HEIGHT = LAYOUT.rowWidth, LAYOUT.linesTop, LAYOUT.lineRowHeight
local SOURCE_ROW_HEIGHT = 22 -- a row of the sources to add
local EDITOR_WIDTH, EDITOR_START_HEIGHT = 610, 100 -- (Refresh sets its real height; the page fits it)
local ACTION_SIZE = 18 -- a row's + / - button
local SECTION_BUTTON_WIDTH = 96 -- New Header, New Divider
local TSM_SHOWS_IT = "TSM is showing it" -- a block's row while TSM shows its own (ours stays hidden)
local EMPTY_NOTE_HEIGHT = 22 -- the "nothing here" line of an empty list
local ADD_HEADER_GAP, ADD_HEADER_HEIGHT = 18, 26 -- above the "Add sources" header; its row (the search box sits in it)
local ADD_LIST_MIN_ROWS = 6 -- the add list keeps room for this many rows even when the window is short
-- The add list's box: its edge to the list, and the room on the list's right for its scrollbar
local ADD_BOX_PAD, ADD_BOX_GUTTER = Theme.SIZE.pad, Theme.SIZE.gutter

local page, editor
local draft -- { heading, headingColor, show, lines }: the editor's working copy, saved on every change
local editorRow -- the editor's page row (Load / IsDirty / Commit)
local sources = {} -- M.AllSources(), fetched when the page opens
local sourceExists = {} -- source name (lowercase) -> whether TSM has it, checked once per page open
local filter = "" -- the search text, lowercase
local lineRows, sourceRows = {}, {} -- the row frames of the two lists, reused
M.lineRows, M.sourceRows = lineRows, sourceRows -- (the rows, for anything outside this file that looks at them)
local Refresh

-- The editor's working copy (nil until the page opens)
function M.Draft() return draft end

-- Something in the editor changed: save it now
local function Changed()
  if draft and editorRow and editorRow.IsDirty() then
    Core.SafeCall(M, "saving the tooltip lines", editorRow.Commit)
    -- (a header with no color of its own follows the heading's)
    for _, row in ipairs(lineRows) do
      if row:IsShown() and row.line and row.line.format == "header" then row.color.Refresh() end
    end
  end
end

local function SourceExists(sourceName)
  local key = sourceName:lower()
  if sourceExists[key] == nil then sourceExists[key] = M.SourceExists(sourceName) end
  return sourceExists[key]
end

-- The line a source had when the page opened, or nil (every edit saves right away, so the live saved list
-- would count a line you only just added as "remembered")
local linesAtOpen = {}
local function LineAtOpen(sourceName)
  for _, line in ipairs(linesAtOpen) do
    if (line.source or ""):lower() == sourceName:lower() then return line end
  end
end

-- ============================================================================
-- Draft edits
-- ============================================================================

-- The draft's lines that are on, in tooltip order
local function ShownLines()
  local shown = {}
  for _, line in ipairs(draft.lines) do if line.on then shown[#shown + 1] = line end end
  return shown
end

-- Puts a line at `slot` in your lines (before the slot-th one; past the end = the bottom)
local function PlaceAt(line, slot)
  local lineAtSlot = ShownLines()[slot]
  if lineAtSlot == line then return end
  for index, existing in ipairs(draft.lines) do
    if existing == line then
      table.remove(draft.lines, index)
      break
    end
  end
  line.on = true
  if lineAtSlot then
    for index, existing in ipairs(draft.lines) do
      if existing == lineAtSlot then
        table.insert(draft.lines, index, line)
        return
      end
    end
  end
  -- past the end: right after the last line that's on (the off ones stay behind it)
  local lastShownIndex = 0
  for index, existing in ipairs(draft.lines) do if existing.on then lastShownIndex = index end end
  table.insert(draft.lines, lastShownIndex + 1, line)
end

-- Adds a source to your lines at slot (default the bottom): its remembered line, or a new one
local function AddSource(source, slot)
  local remembered
  for _, line in ipairs(draft.lines) do
    if (line.source or ""):lower() == source.key then remembered = line end
  end
  PlaceAt(remembered or M.NewLine(source), slot or (#ShownLines() + 1))
end

-- Takes a line out of your lines: remembered (label, format, color) if it was saved, dropped if brand new (a header or
-- divider always is: there can be many, and none is a source to add again)
local function RemoveLine(line)
  line.on = false
  if LineAtOpen(line.source or "") and not M.SectionOf(line.source) then return end
  for index, existing in ipairs(draft.lines) do
    if existing == line then
      table.remove(draft.lines, index)
      return
    end
  end
end

-- The row a line shows on, or nil
local function RowOf(line)
  for _, row in ipairs(lineRows) do
    if row:IsShown() and row.line == line then return row end
  end
end

-- Adds a header or a divider at the bottom of your lines, in view; a header is ready to be named
local function AddSection(source)
  local line = M.NewSection(source)
  PlaceAt(line, #ShownLines() + 1)
  Refresh()
  local row = RowOf(line)
  if not row then return end
  if row.label:IsShown() then
    row.label:SetFocus()
    row.label:HighlightText()
  end
  page:ScrollToRow(row)
end

-- Drops what was dragged ({ line } or { source }) `down` from the editor's top (Drag.lua lets go of it here)
function M.Drop(item, down)
  if type(down) ~= "number" then return end
  local target = M.DropTarget(down)
  local row = item.line and RowOf(item.line)
  local isNaming = row and row.label:HasFocus()
  if target == "add" then
    if item.line then RemoveLine(item.line) end
  elseif item.line then
    PlaceAt(item.line, target)
  else
    AddSource(item.source, target)
  end
  Refresh()
  row = isNaming and RowOf(item.line)
  if row then row.label:SetFocus() end -- (still being named: the box goes where its line went)
end

-- ============================================================================
-- Rows (each drags by the row itself: Drag.lua)
-- ============================================================================

-- The source shown on a row, for its hover: its key, TSM's description and whether it's one of your custom
-- sources (from the page's source list; a line whose source TSM doesn't list has only its key)
local function SourceInfo(key)
  key = strtrim(key or ""):lower()
  for _, source in ipairs(sources) do
    if source.key == key then return key, source.label, source.custom end
  end
  return key, nil, false, not SourceExists(key) -- (a source TSM doesn't have says only "not in TSM")
end

-- The formats a line's dropdown offers: an info line and a block have one of their own; else Gold + trend for price
-- lines (Gold now) and TSM's own trend sources, not for %, counts or flags
local function FormatEntries(line)
  local only = line and (M.INFO_SOURCES[(line.source or ""):lower()] and "text" or M.BlockOf(line.source)
    and M.BLOCK_FORMAT)
  if only then return { { text = FORMAT_NAMES[only], value = only } } end
  local section = line and M.SectionOf(line.source)
  if section then
    local looks = {}
    for index, format in ipairs(section.formats) do looks[index] = { text = FORMAT_NAMES[format], value = format } end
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

-- One of your lines: [-] [label box] source [format] [color]. row.line = the line it shows. A header has no format to
-- pick; a divider has only its look, and its name where the label box would be.
local function LineRow(index)
  if lineRows[index] then return lineRows[index] end
  local row = CreateFrame("Frame", nil, editor)
  row:SetSize(ROW_WIDTH, LINE_ROW_HEIGHT)
  UI.AddDevInfo(row, "tooltip line row", M, function(self)
    local line = self.line
    if not line then return {} end
    return {
      { "Source", tostring(line.source) },
      { "Label", line.label ~= "" and tostring(line.label) or "(none)" },
      { "Format", tostring(line.format) },
      { "On", tostring(line.on) },
      { "Own color", tostring(line.color ~= nil) },
    }
  end, function(self) return self.line and (self.line.label ~= "" and self.line.label or self.line.source) end)
  M.DragByRow(row, function()
    local section = M.SectionOf(row.line.source)
    return { line = row.line }, row.line.label ~= "" and row.line.label or section and section.name or row.line.source
  end)
  local action = UI.GlyphButton(row, ACTION_SIZE, function()
    return row.line and M.SectionOf(row.line.source) and "Remove" or "Hide from tooltip"
  end, M)
  action.glyph:SetText("-")
  action:SetPoint("LEFT", 0, 0)
  action:SetScript("OnClick", Core.Guard(M, "taking a line off the tooltip", function()
    RemoveLine(row.line)
    Refresh()
  end))
  row.action = action

  local label = UI.TextBox(row, 170, 20, M)
  UI.SetDevName(label, "Line label")
  label:SetPoint("LEFT", action, "RIGHT", 10, 0)
  label:SetScript("OnTextChanged", Core.Guard(M, "renaming a tooltip line", function(box, typedByPlayer)
    if not typedByPlayer then return end
    row.line.label = strtrim(box:GetText() or "")
    Changed()
  end))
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
  M.AddOriginTip(sourceText, function() return SourceInfo(row.line and row.line.source) end)
  M.DragFromText(row, sourceText)
  row.sourceText = sourceText

  -- The format dropdown shows each format's name on screen ("Gold + trend") and hands back its key ("trend")
  row.PickFormat = Core.Guard(M, "changing a tooltip line's format", function(format)
    if not FORMAT_NAMES[format] then return end
    row.line.format = format
    row.refreshFormat()
    row.color.Refresh() -- flags default to green
    Changed()
  end)
  row.FormatList = function() return FormatEntries(row.line) end
  local formatDropdown, refreshFormat = Options.Dropdown(row, 110, "", row.FormatList,
    function(format) return row.line ~= nil and row.line.format == format end,
    row.PickFormat)
  formatDropdown:SetPoint("LEFT", sourceText, "RIGHT", 6, 0)
  row.format, row.refreshFormat = formatDropdown, refreshFormat

  local colorSwatch = Options.ColorSwatch(row, M,
    function() return M.LineColor(row.line), row.line.color == nil end,
    function(color)
      row.line.color = color
      Changed()
    end)
  colorSwatch:SetPoint("LEFT", formatDropdown, "RIGHT", 10, 0)
  row.color = colorSwatch

  lineRows[index] = row
  return row
end

local function FillLineRow(row, line)
  if row.line ~= line then -- (a color picker left open, or a label being typed, was for the row's old line)
    row.color.Detach()
    row.label:ClearFocus()
  end
  row.line = line
  row.label:SetText(line.label or "")
  row.label:SetCursorPosition(0)
  local sourceName, block, section = line.source or "", M.BlockOf(line.source), M.SectionOf(line.source)
  local isDivider, isHeader = section ~= nil and section.kind == "divider", section ~= nil and section.kind == "header"
  row.label:SetShown(not isDivider)
  row.dividerName:SetShown(isDivider)
  row.format:SetShown(not isHeader)
  row.color:SetShown(not isDivider)
  if section then
    row.sourceText:SetText(isHeader and section.name or "")
  elseif block then
    row.sourceText:SetText(M.TSMShowsBlock(block) and (Options.Code("warn") .. TSM_SHOWS_IT .. "|r") or block.name)
  else
    row.sourceText:SetText(SourceExists(sourceName) and sourceName
      or (Options.Code("bad") .. sourceName .. " (not in TSM)|r"))
  end
  row.refreshFormat()
  row.color.Refresh()
end

-- What the dev tooltip lists for a source row ({ key, label, custom }): its key and TSM's description, if any
function M.SourceDevFields(source)
  if not source then return {} end
  local description = source.label or (source.custom and "none (a custom source)") or "none"
  return { { "Source", tostring(source.key) }, { "TSM's description", tostring(description) } }
end

-- One source you can add: [+] name  TSM's description. row.source = the source it shows. (On the add list's
-- scrolling child, editor.addList.)
local function SourceRow(index)
  if sourceRows[index] then return sourceRows[index] end
  local row = CreateFrame("Frame", nil, editor.addList)
  row:SetSize(ROW_WIDTH, SOURCE_ROW_HEIGHT)
  UI.AddDevInfo(row, "tooltip source row", M, function(self) return M.SourceDevFields(self.source) end,
    function(self) return self.source and self.source.key end)
  M.DragByRow(row, function() return { source = row.source }, row.source.key end)
  local action = UI.GlyphButton(row, ACTION_SIZE, function() return "Show in tooltip" end, M)
  action.glyph:SetText("+")
  action:SetPoint("LEFT", 0, 0)
  action:SetScript("OnClick", Core.Guard(M, "adding a line to the tooltip", function()
    AddSource(row.source)
    Refresh()
  end))
  row.action = action
  local name = Theme.Text(row:CreateFontString(nil, "ARTWORK"), "text")
  name:SetPoint("LEFT", action, "RIGHT", 10, 0)
  M.AddOriginTip(name, function()
    local source = row.source
    if source then return source.key, source.label, source.custom end
  end)
  M.DragFromText(row, name)
  row.name = name
  local description = Theme.Text(row:CreateFontString(nil, "ARTWORK"), "dim")
  description:SetPoint("LEFT", name, "RIGHT", 10, 0)
  description:SetWidth(340)
  description:SetJustifyH("LEFT")
  description:SetWordWrap(false)
  UI.AddTip(description, { kind = "reveal", module = M, context = "showing a source's full description" })
  M.DragFromText(row, description)
  row.description = description
  sourceRows[index] = row
  return row
end

-- Sources not in your lines that match the search: { { source, description }, ... }. The description is
-- TSM's own, with the label you gave the source before in front if it has one.
local function AddableSources()
  local alreadyShown = {} -- source name (lowercase) -> true for the lines that are on
  for _, line in ipairs(draft.lines) do
    if line.on then alreadyShown[(line.source or ""):lower()] = true end
  end
  local addable = {}
  for _, source in ipairs(sources) do
    if not alreadyShown[source.key] then
      local rememberedLabel
      for _, line in ipairs(draft.lines) do
        if (line.source or ""):lower() == source.key then rememberedLabel = line.label end
      end
      -- (one TSM has no description for, a custom source, says what its From: hover says: never blank)
      local description = source.label or rememberedLabel or select(2, M.SourceOrigin(source.key, nil, source.custom))
      if rememberedLabel and source.label then description = rememberedLabel .. "  -  " .. source.label end
      if filter == "" or source.key:find(filter, 1, true) or description:lower():find(filter, 1, true) then
        addable[#addable + 1] = { source = source, description = description }
      end
    end
  end
  return addable
end

-- ============================================================================
-- Layout: your lines (the page grows to fit them), then the sources to add (a list that scrolls on its own)
-- ============================================================================

-- Sizes the add list to the room the page has left under it (never under ADD_LIST_MIN_ROWS, never taller than
-- its rows), so the page doesn't scroll and Heading and Your lines stay in view; then its box and the editor to end
-- with it. Before the page is laid out, the whole list. The page runs it each time it re-fits (page.beforeFit).
local function FitAddList()
  if not editor.listTop then return end
  local scroll = editor.addScroll
  local listHeight = scroll.contentHeight or 0
  local room = page:RoomBelow(scroll)
  -- (the box's padding under the list comes out of the room too)
  local height = room and math.min(listHeight, math.max(room - ADD_BOX_PAD, ADD_LIST_MIN_ROWS * SOURCE_ROW_HEIGHT))
    or listHeight
  scroll:SetHeight(math.max(height, 1))
  scroll:EnableMouseWheel(listHeight > height + 1) -- (a list with nothing to scroll leaves the wheel to the page)
  local boxHeight = (listHeight > 0 and height or EMPTY_NOTE_HEIGHT) + ADD_BOX_PAD * 2
  editor.addBox:SetHeight(boxHeight)
  editor:SetHeight(editor.listTop + boxHeight)
end

function Refresh()
  local y = -LINES_TOP -- where the next thing goes, counted down from the editor's top (so it's negative)
  local shownCount = 0
  for _, line in ipairs(draft.lines) do
    if line.on then
      shownCount = shownCount + 1
      local row = LineRow(shownCount)
      row:ClearAllPoints()
      row:SetPoint("TOPLEFT", editor, "TOPLEFT", 0, y)
      FillLineRow(row, line)
      row:Show()
      y = y - LINE_ROW_HEIGHT
    end
  end
  for index = shownCount + 1, #lineRows do lineRows[index]:Hide() end
  editor.count = shownCount
  editor.empty:SetShown(shownCount == 0)
  if shownCount == 0 then
    editor.empty:ClearAllPoints()
    editor.empty:SetPoint("TOPLEFT", editor, "TOPLEFT", 4, y - 4)
    y = y - EMPTY_NOTE_HEIGHT
  end

  -- (Options.SECTION_SPACE: room for the boxes' edges, since Add sources is a section of its own)
  y = y - ADD_HEADER_GAP - Options.SECTION_SPACE
  editor.addTop = -y
  editor.addHeader:ClearAllPoints()
  editor.addHeader:SetPoint("TOPLEFT", editor, "TOPLEFT", 0, y)
  y = y - ADD_HEADER_HEIGHT
  editor.listTop = -y
  editor.addBox:ClearAllPoints()
  editor.addBox:SetPoint("TOPLEFT", editor, "TOPLEFT", 0, y)
  local addable = AddableSources()
  for index, item in ipairs(addable) do
    local row = SourceRow(index)
    row.source = item.source
    row.name:SetText(item.source.name or item.source.key)
    row.description:SetText(item.description)
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", editor.addList, "TOPLEFT", 0, -(index - 1) * SOURCE_ROW_HEIGHT)
    row:Show()
  end
  for index = #addable + 1, #sourceRows do sourceRows[index]:Hide() end
  editor.noSources:SetShown(#addable == 0)
  UI.SetListHeight(editor.addScroll, editor.addList, #addable * SOURCE_ROW_HEIGHT)
  FitAddList()
  page:Relayout() -- (the page's height and the section boxes follow the lines; it fits the add list again first)
  Changed()
end

-- ============================================================================
-- The page
-- ============================================================================

-- The line editor, under the Heading section: "Your lines", then "Add sources" with its search box. Refresh
-- makes the rows of both lists as they're needed.
local function CreateEditor(headingLabel)
  editor = CreateFrame("Frame", nil, page.panel)
  editor:SetSize(EDITOR_WIDTH, EDITOR_START_HEIGHT)
  -- (-44: below the heading's box)
  editor:SetPoint("TOPLEFT", headingLabel, "BOTTOMLEFT", 0, -44 - Options.SECTION_SPACE)
  M.editor = editor
  editor.linesHeader = Theme.Text(editor:CreateFontString(nil, "ARTWORK"), "header")
  editor.linesHeader:SetPoint("TOPLEFT", 0, 0)
  editor.linesHeader:SetText("Your lines")
  page:AddSection(editor.linesHeader)
  local previous = editor.linesHeader
  editor.sectionButtons = {}
  for _, source in ipairs(M.SECTION_SOURCES) do
    local button = Options.SmallButton(editor, "New " .. M.SECTIONS[source].name, SECTION_BUTTON_WIDTH)
    button:SetPoint("LEFT", previous, "RIGHT", previous == editor.linesHeader and 16 or 6, 0)
    button:SetScript("OnClick", Core.Guard(M, "adding a header or divider to the tooltip", function()
      if draft then AddSection(source) end
    end))
    editor.sectionButtons[source] = button
    previous = button
  end
  editor.empty = Theme.Text(editor:CreateFontString(nil, "ARTWORK"), "dim")
  editor.empty:SetText("No lines yet: add sources below.")

  editor.addHeader = Theme.Text(editor:CreateFontString(nil, "ARTWORK"), "header")
  editor.addHeader:SetText("Add sources")
  page:AddSection(editor.addHeader)
  -- (the list scrolls on its own in a box of its own under the header row, whose search box stays put; Refresh
  -- places the box, FitAddList sizes it. The box leaves the scrollbar's gutter on the list's right, so the
  -- scrollbar sits inside its edge.)
  editor.addBox = CreateFrame("Frame", nil, editor, UI.BACKDROP_TEMPLATE)
  UI.SectionBox(editor.addBox)
  editor.addBox:SetWidth(ROW_WIDTH + ADD_BOX_PAD * 2 + ADD_BOX_GUTTER)
  editor.addScroll, editor.addList = UI.ScrollList(editor.addBox, ROW_WIDTH, M)
  editor.addScroll:SetPoint("TOPLEFT", editor.addBox, "TOPLEFT", ADD_BOX_PAD, -ADD_BOX_PAD)
  -- (one point anchors it, so it needs its own width: the game clips the rows to the scroll frame, and one with
  -- no width showed none of them)
  editor.addScroll:SetWidth(ROW_WIDTH)
  local searchBox = UI.SearchBox(editor, { hint = "Search", module = M, context = "searching TSM sources",
    onChange = function(text)
      filter = strtrim(text):lower()
      editor.addScroll:SetVerticalScroll(0) -- (a new search starts at the top of what it found)
      if draft then Refresh() end
    end })
  searchBox:SetWidth(200)
  searchBox:SetPoint("LEFT", editor.addHeader, "RIGHT", 16, 0)
  searchBox:SetScript("OnEscapePressed", function(box)
    box:SetSearch("")
    filter = ""
    if draft then Refresh() end
    box:ClearFocus()
  end)
  M.searchBox = searchBox
  editor.noSources = Theme.Text(editor.addBox:CreateFontString(nil, "ARTWORK"), "dim")
  editor.noSources:SetText("No sources found.")
  editor.noSources:SetPoint("TOPLEFT", editor.addBox, "TOPLEFT", ADD_BOX_PAD, -ADD_BOX_PAD)
  M.CreateDrag(page, editor)
  -- The add list fills the room left each time the page re-fits, and the page re-fits when the window resizes
  page.beforeFit = FitAddList
  page.scroll:HookScript("OnSizeChanged", function() page:Relayout() end)
end

-- From M:OnEnable (RTTooltip.lua)
function M.CreateOptions()
  page = Options.NewPage(M, { parent = S.page })
  M.optionsPage = page
  local anchor = page:Text(page.title, Options.ModuleLine(M), nil, -8)
  M.descriptionText = anchor
  -- Visibility Settings, then the Tooltip Settings group: its head and Heading (ShowKeys.lua), then the line
  -- editor's two sections inside the same group. Each saves right away, like everything on the page.
  local draftOf = function() return draft end
  anchor = page:Header(anchor, "Visibility Settings")
  local refreshShowKeys, lastShowRow = M.CreateShowSection(page, anchor, draftOf, Changed)
  local headingLabel = M.CreateSettingsHead(page, M.CreateBlocksNote(page, lastShowRow), draftOf, Changed)
  CreateEditor(headingLabel)
  page:EndGroup(editor)
  -- The editor's page row: Load fills the working copy from the saved settings as the page opens; IsDirty and Commit
  -- compare it with them and save it
  editorRow = {
    Load = function()
      M.EndDrag()
      local look = { heading = M.Heading(), headingColor = M.db.global.headingColor, lines = M.Lines() }
      draft = { heading = look.heading, headingColor = M.CopyColor(look.headingColor),
        lines = M.CopyLines(look.lines), show = M.db.global.show, stackKey = M.db.global.stackKey }
      linesAtOpen = M.CopyLines(M.Lines())
      refreshShowKeys()
      sources, sourceExists = M.AllSources(), {}
      M.headingBox:SetText(draft.heading)
      M.headingBox:SetCursorPosition(0)
      M.headingSwatch.Refresh()
      Refresh()
    end,
    IsDirty = function()
      if not draft then return false end
      return (draft.heading ~= "" and draft.heading or M.HEADING) ~= M.Heading()
        or draft.show ~= M.db.global.show
        or draft.stackKey ~= M.db.global.stackKey
        or not M.SameColor(draft.headingColor, M.db.global.headingColor)
        or not M.SameLines(draft.lines, M.Lines())
    end,
    Commit = function()
      local saved = M.db.global
      if M.KEY_OFFERED[draft.show] then saved.show = draft.show end
      if M.KEY_OFFERED[draft.stackKey] then saved.stackKey = draft.stackKey end
      M.SaveLook(draft.heading, draft.headingColor, draft.lines)
    end,
  }
  page:Add(editor, editorRow)

  page:Register()
end
