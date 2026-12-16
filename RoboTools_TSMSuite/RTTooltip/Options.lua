-- RT Tooltip: options page (a child of the Suite's page).
-- Your lines (in tooltip order) with their label, format and color; under them every other TSM source.
-- - and + move a row between the two lists; drag a row by the row itself (its name or any spot that isn't a box,
-- button or swatch) to reorder it, or drag it between the lists. Every edit saves right away (the working copy,
-- `draft`, on each change; while guided, into the setup's draft). The page's top, to Heading, is ShowKeys.lua.
-- Two words used throughout: a "line" is one line of the tooltip block ({ source, label, format, on, hideZero,
-- color }, see RTTooltip.lua); a "source" is a TSM price source you could add ({ key, label, custom,
-- format }, from M.AllSources).

local _, ns = ...
local Core, M, S = ns.Core, ns.RTTooltip, ns.Suite
local Options, UI, Theme = Core.Options, Core.UI, Core.Theme

local FORMAT_NAMES = { gold = "Gold", trend = "Gold + trend", percent = "Percent", number = "Count", flag = "Flag",
  text = "Text" }
local ROW_WIDTH = 560 -- a row in either list
local LINE_ROW_HEIGHT, SOURCE_ROW_HEIGHT = 26, 22 -- a row of your lines; a row of the sources to add
local LINES_TOP = 24 -- first line row, below "Your lines"
local EDITOR_WIDTH, EDITOR_START_HEIGHT = 610, 100 -- (Refresh sets its real height; the page fits it)
local ACTION_SIZE = 18 -- a row's + / - button
local EMPTY_NOTE_HEIGHT = 22 -- the "nothing here" line of an empty list
local ADD_HEADER_GAP, ADD_HEADER_HEIGHT = 18, 26 -- above the "Add sources" header; its row (the search box sits in it)
local ADD_DROP_MARGIN = 9 -- a row dropped this close above the "Add sources" header already counts as on it
local EDGE_SCROLL_ZONE, EDGE_SCROLL_STEP = 30, 12 -- dragging this near the page's top / bottom scrolls it, this fast
local GHOST_WIDTH = 220 -- the box that follows the cursor while a row is dragged

local page, editor
local draft -- { heading, headingColor, show, lines }: the editor's working copy, saved on every change
local editorRow -- the editor's page row (Load / IsDirty / Commit)
local refreshDefaultsBox -- redraws "Use RT Default Tooltip Settings" from the working copy (ShowKeys.lua)
local sources = {} -- M.AllSources(), fetched when the page opens
local sourceExists = {} -- source name (lowercase) -> whether TSM has it, checked once per page open
local filter = "" -- the search text, lowercase
local lineRows, sourceRows = {}, {} -- the row frames of the two lists, reused
M.lineRows, M.sourceRows = lineRows, sourceRows -- (the rows, for anything outside this file that looks at them)
local Refresh

-- The editor's working copy (nil until the page opens)
function M.Draft() return draft end

-- Something in the editor changed: save it now (while guided, into the setup's draft instead: ShowKeys.lua)
local function Changed()
  if draft and S.IsGuided() then
    if M.setupFace then M.setupFace.Take(draft) end
  elseif draft and editorRow and editorRow.IsDirty() then
    Core.SafeCall(M, "saving the tooltip lines", editorRow.Commit)
  end
  if draft and refreshDefaultsBox then refreshDefaultsBox() end
end

UI.Confirm("ROBOTOOLS_RTTOOLTIP_RESET", "Put the tooltip lines and heading back to the defaults?",
  function() M.ResetEditor() end, { module = M, context = "resetting the tooltip lines" })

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

-- Takes a line out of your lines: remembered (label, format, color) if it was saved, dropped if brand new
local function RemoveLine(line)
  line.on = false
  if LineAtOpen(line.source or "") then return end
  for index, existing in ipairs(draft.lines) do
    if existing == line then
      table.remove(draft.lines, index)
      return
    end
  end
end

-- ============================================================================
-- Drag and drop. "down" = how far below the editor's top something is.
-- ============================================================================

local dragged -- { line = a line } or { source = a source } while a row is being dragged
local dragFrame, ghost, marker -- what runs the drag, the box at the cursor, the gold drop line

-- Where a drop `down` from the editor's top lands: a slot in your lines (1 = top, count + 1 = bottom), or
-- "add" (the add list)
local function DropTarget(down)
  if down >= editor.addTop - ADD_DROP_MARGIN then return "add" end
  local slot = math.floor((down - LINES_TOP) / LINE_ROW_HEIGHT + 0.5) + 1
  return math.max(1, math.min(slot, editor.count + 1))
end

-- Drops what was dragged ({ line } or { source }) `down` from the editor's top
function M.Drop(item, down)
  if type(down) ~= "number" then return end
  local target = DropTarget(down)
  if target == "add" then
    if item.line then RemoveLine(item.line) end
  elseif item.line then
    PlaceAt(item.line, target)
  else
    AddSource(item.source, target)
  end
  Refresh()
end

-- The cursor: x, y in UIParent units, and how far down from the editor's top it is (nil when the frames
-- aren't laid out)
local function Cursor()
  if not GetCursorPosition then return end
  local x, y = GetCursorPosition()
  local scale = UIParent:GetEffectiveScale()
  if type(x) ~= "number" or type(scale) ~= "number" then return end
  x, y = x / scale, y / scale
  local editorTop, editorScale = editor:GetTop(), editor:GetEffectiveScale()
  if type(editorTop) ~= "number" or type(editorScale) ~= "number" then return x, y end
  return x, y, editorTop - y * scale / editorScale
end

local function EndDrag()
  dragged = nil
  if dragFrame then
    ghost:Hide()
    marker:Hide()
    dragFrame:Hide()
    editor.addHeader:SetTextColor(Options.RGB("key"))
  end
  if ResetCursor then ResetCursor() end
end

-- Follows the cursor: the ghost row, the gold drop line, and scrolling near the page's top / bottom edge
local function FollowCursor()
  if not dragged then return end
  local x, y, down = Cursor()
  if not x then return end
  ghost:ClearAllPoints()
  ghost:SetPoint("LEFT", UIParent, "BOTTOMLEFT", x + 16, y)
  local target = down and DropTarget(down)
  if type(target) == "number" then
    marker:ClearAllPoints()
    marker:SetPoint("TOPLEFT", editor, "TOPLEFT", 0, -(LINES_TOP + (target - 1) * LINE_ROW_HEIGHT) + 1)
    marker:Show()
  else
    marker:Hide()
  end
  -- (the Add sources header lights up while a line is dragged over it: dropping there takes it off)
  editor.addHeader:SetTextColor(Options.RGB(target == "add" and dragged.line and "value" or "key"))
  local scroll = page.scroll
  local scrollTop, scrollBottom, scrollScale = scroll:GetTop(), scroll:GetBottom(), scroll:GetEffectiveScale()
  if type(scrollTop) ~= "number" or type(scrollBottom) ~= "number" or type(scrollScale) ~= "number" then return end
  local cursorY = y * UIParent:GetEffectiveScale() / scrollScale -- the cursor in the scroll frame's units
  local scrolled, scrollRange = scroll:GetVerticalScroll(), scroll:GetVerticalScrollRange()
  if cursorY > scrollTop - EDGE_SCROLL_ZONE then
    scroll:SetVerticalScroll(math.max(0, scrolled - EDGE_SCROLL_STEP))
  elseif cursorY < scrollBottom + EDGE_SCROLL_ZONE then
    scroll:SetVerticalScroll(math.min(scrollRange, scrolled + EDGE_SCROLL_STEP))
  end
end

local function CreateDragFrames()
  dragFrame = CreateFrame("Frame", nil, page.outer)
  dragFrame:Hide()
  dragFrame:SetScript("OnUpdate", Core.Guard(M, "dragging a tooltip line", FollowCursor))
  ghost = UI.DragGhost(GHOST_WIDTH, Options.BUTTON_HEIGHT)
  marker = Options.DropMarker(editor, ROW_WIDTH)
  page.outer:HookScript("OnHide", Core.Guard(M, "closing its options page", EndDrag))
end

-- item = { line } or { source }; text = what the ghost at the cursor says
local function StartDrag(item, text)
  dragged = item
  ghost.text:SetText(text)
  ghost:Show()
  dragFrame:Show()
  if SetCursor then SetCursor("UI_MOVE_CURSOR") end
end

local function StopDrag()
  local item = dragged
  EndDrag()
  if item then
    local _, _, down = Cursor()
    M.Drop(item, down)
  end
end

-- ============================================================================
-- Rows
-- ============================================================================

-- A row drags by the row itself, like the group lists: no handle. Its boxes, buttons and swatch keep their
-- clicks; a press anywhere else on the row starts the drag (its empty space takes the mouse like a window's, so
-- the side buttons still reach their key bindings). start() begins it.
local function DragByRow(row, start)
  UI.AddWindowMouse(row, M)
  row.dragStart, row.dragStop = Core.Guard(M, "dragging a tooltip line", start),
    Core.Guard(M, "dropping a tooltip line", StopDrag)
  row:RegisterForDrag("LeftButton")
  row:SetScript("OnDragStart", row.dragStart)
  row:SetScript("OnDragStop", row.dragStop)
end

-- A text on the row with a hover of its own (a source's name, a description): its hover frame starts the drag too
local function DragFromText(row, fontString)
  local hover = fontString.rtTipHover
  if not hover then return end
  hover:RegisterForDrag("LeftButton")
  hover:SetScript("OnDragStart", row.dragStart)
  hover:SetScript("OnDragStop", row.dragStop)
end

-- The source shown on a row, for its hover: its key, TSM's description and whether it's one of your custom
-- sources (from the page's source list; a line whose source TSM doesn't list has only its key)
local function SourceInfo(key)
  key = strtrim(key or ""):lower()
  for _, source in ipairs(sources) do
    if source.key == key then return key, source.label, source.custom end
  end
  return key, nil, false, not SourceExists(key) -- (a source TSM doesn't have says only "not in TSM")
end

-- One of your lines: [-] [label box] source [format] [color]. row.line = the line it shows.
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
  DragByRow(row, function()
    StartDrag({ line = row.line }, row.line.label ~= "" and row.line.label or row.line.source)
  end)
  local action = UI.GlyphButton(row, ACTION_SIZE, function() return "Hide from tooltip" end, M)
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

  local sourceText = Theme.Text(row:CreateFontString(nil, "ARTWORK"), "dim")
  sourceText:SetPoint("LEFT", label, "RIGHT", 10, 0)
  sourceText:SetWidth(130)
  sourceText:SetJustifyH("LEFT")
  sourceText:SetWordWrap(false)
  M.AddOriginTip(sourceText, function() return SourceInfo(row.line and row.line.source) end)
  DragFromText(row, sourceText)
  row.sourceText = sourceText

  -- The format dropdown shows each format's name on screen ("Gold + trend") and hands back its key ("trend")
  row.PickFormat = Core.Guard(M, "changing a tooltip line's format", function(format)
    if not FORMAT_NAMES[format] then return end
    row.line.format = format
    row.refreshFormat()
    row.color.Refresh() -- flags default to green
    Changed()
  end)
  -- Gold + trend for price lines (Gold now) and TSM's own trend sources; not for %, counts or flags
  row.FormatList = function()
    local line = row.line
    local canTrend = line and (line.format == "gold" or line.format == "trend" or M.TSMHasTrend(line.source))
    local entries = {}
    if line and M.INFO_SOURCES[(line.source or ""):lower()] then
      return { { text = FORMAT_NAMES.text, value = "text" } }
    end
    for _, format in ipairs(M.FORMATS) do
      if format ~= "trend" or canTrend then
        entries[#entries + 1] = { text = FORMAT_NAMES[format], value = format }
      end
    end
    return entries
  end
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
  if row.line ~= line then row.color.Detach() end -- (a color picker left open was for the row's old line)
  row.line = line
  row.label:SetText(line.label or "")
  row.label:SetCursorPosition(0)
  local sourceName = line.source or ""
  row.sourceText:SetText(SourceExists(sourceName) and sourceName
    or (Options.Code("bad") .. sourceName .. " (not in TSM)|r"))
  row.refreshFormat()
  row.color.Refresh()
end

-- What the dev tooltip lists for a source row ({ key, label, custom }): its key and TSM's description, if any
function M.SourceDevFields(source)
  if not source then return {} end
  local description = source.label or (source.custom and "none (a custom source)") or "none"
  return { { "Source", tostring(source.key) }, { "TSM's description", tostring(description) } }
end

-- One source you can add: [+] name  TSM's description. row.source = the source it shows.
local function SourceRow(index)
  if sourceRows[index] then return sourceRows[index] end
  local row = CreateFrame("Frame", nil, editor)
  row:SetSize(ROW_WIDTH, SOURCE_ROW_HEIGHT)
  UI.AddDevInfo(row, "tooltip source row", M, function(self) return M.SourceDevFields(self.source) end,
    function(self) return self.source and self.source.key end)
  DragByRow(row, function() StartDrag({ source = row.source }, row.source.key) end)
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
  DragFromText(row, name)
  row.name = name
  local description = Theme.Text(row:CreateFontString(nil, "ARTWORK"), "dim")
  description:SetPoint("LEFT", name, "RIGHT", 10, 0)
  description:SetWidth(340)
  description:SetJustifyH("LEFT")
  description:SetWordWrap(false)
  UI.AddTip(description, { kind = "reveal", module = M, context = "showing a source's full description" })
  DragFromText(row, description)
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
      local description = source.label or rememberedLabel or ""
      if rememberedLabel and source.label then description = rememberedLabel .. "  -  " .. source.label end
      if filter == "" or source.key:find(filter, 1, true) or description:lower():find(filter, 1, true) then
        addable[#addable + 1] = { source = source, description = description }
      end
    end
  end
  return addable
end

-- ============================================================================
-- Layout: your lines, then the sources to add (the page grows to fit)
-- ============================================================================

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
  local addable = AddableSources()
  for index, item in ipairs(addable) do
    local row = SourceRow(index)
    row.source = item.source
    row.name:SetText(item.source.key)
    row.description:SetText(item.description)
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", editor, "TOPLEFT", 0, y)
    row:Show()
    y = y - SOURCE_ROW_HEIGHT
  end
  for index = #addable + 1, #sourceRows do sourceRows[index]:Hide() end
  editor.noSources:SetShown(#addable == 0)
  if #addable == 0 then
    editor.noSources:ClearAllPoints()
    editor.noSources:SetPoint("TOPLEFT", editor, "TOPLEFT", 4, y - 4)
    y = y - EMPTY_NOTE_HEIGHT
  end

  editor:SetHeight(-y)
  page:Relayout() -- (the page's height and the section boxes follow the lines)
  Changed()
end

-- ============================================================================
-- The page
-- ============================================================================

-- Puts the lines and the heading back to the defaults (the Reset button's popup asks first: it saves right away)
function M.ResetEditor()
  draft.lines = M.CopyLines(M.DEFAULT_LINES)
  draft.heading, draft.headingColor = M.HEADING, nil
  M.headingBox:SetText(M.HEADING)
  M.headingSwatch.Refresh()
  Refresh()
  Changed()
end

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
  editor.empty = Theme.Text(editor:CreateFontString(nil, "ARTWORK"), "dim")
  editor.empty:SetText("No lines yet: add sources below.")

  editor.addHeader = Theme.Text(editor:CreateFontString(nil, "ARTWORK"), "header")
  editor.addHeader:SetText("Add sources")
  page:AddSection(editor.addHeader)
  local searchBox = UI.SearchBox(editor, { hint = "Search", module = M, context = "searching TSM sources",
    onChange = function(text)
      filter = strtrim(text):lower()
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
  editor.noSources = Theme.Text(editor:CreateFontString(nil, "ARTWORK"), "dim")
  editor.noSources:SetText("No sources found.")
  CreateDragFrames()
  M.dragFrame = dragFrame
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
  local headingLabel
  headingLabel, refreshDefaultsBox = M.CreateSettingsHead(page, lastShowRow, draftOf, Changed,
    function() UI.ShowConfirm("ROBOTOOLS_RTTOOLTIP_RESET") end)
  CreateEditor(headingLabel)
  page:EndGroup(editor)
  -- The editor's page row: Load fills the working copy from the saved settings as the page opens (while guided, the
  -- look from the setup's draft); IsDirty and Commit compare it with them and save it
  editorRow = {
    Load = function()
      EndDrag()
      local look = S.IsGuided() and M.setupFace and M.setupFace.Value()
        or { heading = M.Heading(), headingColor = M.db.global.headingColor, lines = M.Lines() }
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
