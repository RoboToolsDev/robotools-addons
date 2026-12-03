-- Price Tooltip: options page (a child of the Suite's page).
-- Your lines (in tooltip order) with their label, format and color; under them every other TSM source.
-- - and + move a row between the two lists (like Group Mail Fix); drag a row by its grip (far right) to
-- reorder it, or drag it between the lists. Every edit saves right away (the editor's working copy, `draft`,
-- is stored on each change).
--
-- Two words used throughout: a "line" is one line of the tooltip block ({ source, label, format, on, hideZero,
-- color }, see PriceTooltip.lua); a "source" is a TSM price source you could add ({ key, label, custom,
-- format }, from M.AllSources).

local _, ns = ...
local Core, M, S = ns.Core, ns.PriceTooltip, ns.Suite
local Options, UI = Core.Options, Core.UI

local FORMAT_NAMES = { gold = "Gold", trend = "Gold + trend", percent = "Percent", number = "Count", flag = "Flag" }
local ROW_WIDTH = 560 -- a row in either list
local LINE_ROW_HEIGHT, SOURCE_ROW_HEIGHT = 26, 22 -- a row of your lines; a row of the sources to add
local LINES_TOP = 24 -- first line row, below "Your lines"
local EDITOR_TOP = 300 -- roughly where the line editor starts on the page, for the page's height
local EDITOR_WIDTH, EDITOR_START_HEIGHT = 620, 100 -- (Redraw sets its real height)
local PAGE_BOTTOM_MARGIN = 30 -- under the editor
local ACTION_SIZE = 18 -- a row's + / - button
local EMPTY_NOTE_HEIGHT = 22 -- the "nothing here" line of an empty list
local ADD_HEADER_GAP = 18 -- above the "Add sources" header
local ADD_HEADER_HEIGHT = 26 -- that header's row (the search box sits in it)
local ADD_DROP_MARGIN = 9 -- a row dropped this close above the "Add sources" header already counts as on it
local EDGE_SCROLL_ZONE, EDGE_SCROLL_STEP = 30, 12 -- dragging this near the page's top / bottom scrolls it, this fast
local GHOST_WIDTH = 220 -- the box that follows the cursor while a row is dragged

local page, editor
local draft -- { heading, headingColor, show, lines }: the editor's working copy, saved on every change
local editorRow -- the editor's page row (Load / IsDirty / Commit)
local sources = {} -- M.AllSources(), fetched when the page opens
local sourceExists = {} -- source name (lowercase) -> whether TSM has it, checked once per page open
local filter = "" -- the search text, lowercase
local lineRows, sourceRows = {}, {} -- the row frames of the two lists, reused
M.lineRows, M.sourceRows = lineRows, sourceRows -- (the rows, for anything outside this file that looks at them)
local Redraw

-- Something in the editor changed: save it now
local function Changed()
  if draft and editorRow and editorRow.IsDirty() then
    Core.SafeCall(M, "saving the tooltip lines", editorRow.Commit)
  end
end

UI.Confirm("ROBOTOOLS_PT_RESET", "Put the tooltip lines and heading back to the defaults?",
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
  Redraw()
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
local function DragUpdate()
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
  dragFrame:SetScript("OnUpdate", Core.Guard(M, "dragging a tooltip line", DragUpdate))
  ghost = Options.DragGhost(GHOST_WIDTH)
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

-- The drag handle on a row's far right (the core's, like every reorder list). start() begins the drag.
local function AddGrip(row, start)
  local grip = Options.Grip(row, Core.Guard(M, "dragging a tooltip line", start),
    Core.Guard(M, "dropping a tooltip line", StopDrag))
  grip:SetPoint("RIGHT", row, "RIGHT", -4, 0)
  row.grip = grip
  return grip
end

-- One of your lines: [-] [label box] source [format] [color] ... grip. row.line = the line it shows.
local function LineRow(index)
  if lineRows[index] then return lineRows[index] end
  local row = CreateFrame("Frame", nil, editor)
  row:SetSize(ROW_WIDTH, LINE_ROW_HEIGHT)
  AddGrip(row, function()
    StartDrag({ line = row.line }, row.line.label ~= "" and row.line.label or row.line.source)
  end)

  local action = UI.GlyphButton(row, ACTION_SIZE, function() return "Take off the tooltip" end, M)
  action.glyph:SetText("-")
  action:SetPoint("LEFT", 0, 0)
  action:SetScript("OnClick", Core.Guard(M, "taking a line off the tooltip", function()
    RemoveLine(row.line)
    Redraw()
  end))
  row.action = action

  local label = CreateFrame("EditBox", nil, row, "InputBoxTemplate")
  label:SetSize(170, 20)
  label:SetPoint("LEFT", action, "RIGHT", 10, 0)
  label:SetAutoFocus(false)
  label:SetScript("OnTextChanged", Core.Guard(M, "renaming a tooltip line", function(box, typedByPlayer)
    if not typedByPlayer then return end
    row.line.label = strtrim(box:GetText() or "")
    Changed()
  end))
  label:SetScript("OnEnterPressed", function(box) box:ClearFocus() end)
  label:SetScript("OnEscapePressed", function(box) box:ClearFocus() end)
  row.label = label

  local sourceText = row:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  sourceText:SetPoint("LEFT", label, "RIGHT", 10, 0)
  sourceText:SetWidth(130)
  sourceText:SetJustifyH("LEFT")
  sourceText:SetWordWrap(false)
  row.sourceText = sourceText

  -- The format dropdown lists the formats by their names on screen ("Gold + trend"); picking one saves its key
  row.pickFormat = Core.Guard(M, "changing a tooltip line's format", function(pickedName)
    for format, name in pairs(FORMAT_NAMES) do
      if name == pickedName then row.line.format = format end
    end
    row.formatUpdate()
    row.color.Update() -- flags default to green
    Changed()
  end)
  -- Gold + trend for price lines (Gold now) and TSM's own trend sources; not for %, counts or flags
  row.formatList = function()
    local line = row.line
    local canTrend = line and (line.format == "gold" or line.format == "trend" or M.TSMHasTrend(line.source))
    local names = {}
    for _, format in ipairs(M.FORMATS) do
      if format ~= "trend" or canTrend then names[#names + 1] = FORMAT_NAMES[format] end
    end
    return names
  end
  local formatDropdown, formatUpdate, dropdownOffset = Options.Dropdown(row, 110, "", row.formatList,
    function(name) return row.line and FORMAT_NAMES[row.line.format] == name end,
    row.pickFormat)
  formatDropdown:SetPoint("LEFT", sourceText, "RIGHT", 6 + dropdownOffset, 0)
  row.format, row.formatUpdate = formatDropdown, formatUpdate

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
  row.formatUpdate()
  row.color.Update()
end

-- One source you can add: [+] name  TSM's description ... grip. row.source = the source it shows.
local function SourceRow(index)
  if sourceRows[index] then return sourceRows[index] end
  local row = CreateFrame("Frame", nil, editor)
  row:SetSize(ROW_WIDTH, SOURCE_ROW_HEIGHT)
  AddGrip(row, function() StartDrag({ source = row.source }, row.source.key) end)
  local action = UI.GlyphButton(row, ACTION_SIZE, function() return "Add to the tooltip" end, M)
  action.glyph:SetText("+")
  action:SetPoint("LEFT", 0, 0)
  action:SetScript("OnClick", Core.Guard(M, "adding a line to the tooltip", function()
    AddSource(row.source)
    Redraw()
  end))
  row.action = action
  local name = row:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
  name:SetPoint("LEFT", action, "RIGHT", 10, 0)
  row.name = name
  local description = row:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  description:SetPoint("LEFT", name, "RIGHT", 10, 0)
  description:SetWidth(340)
  description:SetJustifyH("LEFT")
  description:SetWordWrap(false)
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

function Redraw()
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
  page.panel:SetHeight(EDITOR_TOP - y + PAGE_BOTTOM_MARGIN)
  page:Relayout() -- (the section boxes follow the lines)
  Changed()
end

-- ============================================================================
-- The page
-- ============================================================================

local function CreateOptions()
  page = Options.NewPage(M, { parent = S.page })
  M.optionsPage = page
  local panel = page.panel

  local anchor = page:Text(page.title, "Pick which TSM sources show on item tooltips, rename them, and drag " ..
    "them into order.", nil, -8)
  page:TipOver(anchor, "Price Tooltip", "Account-wide.\nTip: turn off the custom source lines in TSM's own " ..
    "tooltip settings (/tsm > Settings > Tooltip Settings > Custom Sources) so they don't show twice.")

  -- Show (saves right away, like everything on the page). The dropdown lists the choices by their names on
  -- screen ("While Shift is held"); picking one saves its key ("shift").
  anchor = page:Header(anchor, "Show")
  local showDropdown, showUpdate, dropdownOffset
  local function PickShow(pickedName)
    Core.SafeCall(M, "picking when the tooltip shows", function()
      for key, name in pairs(M.SHOW) do
        if name == pickedName and draft then draft.show = key end
      end
      showUpdate()
      Changed()
    end)
  end
  showDropdown, showUpdate, dropdownOffset = Options.Dropdown(panel, 260, "",
    function()
      local names = {}
      for _, key in ipairs(M.SHOW_ORDER) do names[#names + 1] = M.SHOW[key] end
      return names
    end,
    function(name) return M.SHOW[draft and draft.show or M.db.global.show] == name end,
    PickShow)
  showDropdown:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", dropdownOffset, -8)
  M.showDropdown, M.PickShow = showDropdown, PickShow

  -- Heading: text + color
  local headingLabel = page:Header(anchor, "Heading", -62) -- (-62: below the Show dropdown)
  local headingBox = CreateFrame("EditBox", nil, panel, "InputBoxTemplate")
  headingBox:SetSize(200, 20)
  headingBox:SetPoint("TOPLEFT", headingLabel, "BOTTOMLEFT", 6, -8)
  headingBox:SetAutoFocus(false)
  headingBox:SetScript("OnTextChanged", Core.Guard(M, "renaming the tooltip heading", function(box, typedByPlayer)
    if not typedByPlayer then return end
    draft.heading = strtrim(box:GetText() or "")
    Changed()
  end))
  headingBox:SetScript("OnEnterPressed", function(box) box:ClearFocus() end)
  headingBox:SetScript("OnEscapePressed", function(box) box:ClearFocus() end)
  M.headingBox = headingBox
  local headingSwatch = Options.ColorSwatch(panel, M,
    function() return draft.headingColor or M.DefaultHeadingColor(), draft.headingColor == nil end,
    function(color)
      draft.headingColor = color
      Changed()
    end)
  headingSwatch:SetPoint("LEFT", headingBox, "RIGHT", 10, 0)
  M.headingSwatch = headingSwatch

  -- The line editor
  editor = CreateFrame("Frame", nil, panel)
  editor:SetSize(EDITOR_WIDTH, EDITOR_START_HEIGHT)
  -- (-44: below the heading's box)
  editor:SetPoint("TOPLEFT", headingLabel, "BOTTOMLEFT", 0, -44 - Options.SECTION_SPACE)
  M.editor = editor
  local linesHeader = editor:CreateFontString(nil, "ARTWORK", "GameFontNormal")
  linesHeader:SetPoint("TOPLEFT", 0, 0)
  linesHeader:SetText("Your lines")
  page:AddSection(linesHeader)
  local resetButton = Options.SmallButton(editor, "Reset to defaults", 150)
  resetButton:SetPoint("LEFT", linesHeader, "RIGHT", 16, 0)
  resetButton:SetScript("OnClick", function() StaticPopup_Show("ROBOTOOLS_PT_RESET") end)
  -- (asks first: it saves right away)
  function M.ResetEditor()
    draft.lines = M.CopyLines(M.DEFAULT_LINES)
    draft.heading, draft.headingColor = M.HEADING, nil
    headingBox:SetText(M.HEADING)
    headingSwatch.Update()
    Redraw()
    Changed()
  end
  M.resetButton = resetButton
  editor.empty = editor:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  editor.empty:SetText("No lines yet: add sources below.")

  editor.addHeader = editor:CreateFontString(nil, "ARTWORK", "GameFontNormal")
  editor.addHeader:SetText("Add sources")
  page:AddSection(editor.addHeader)
  local searchBox = CreateFrame("EditBox", nil, editor, "InputBoxTemplate")
  searchBox:SetSize(200, 20)
  searchBox:SetPoint("LEFT", editor.addHeader, "RIGHT", 16, 0)
  searchBox:SetAutoFocus(false)
  local searchHint = searchBox:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  searchHint:SetPoint("LEFT", 4, 0)
  searchHint:SetText("Search")
  searchBox:SetScript("OnTextChanged", Core.Guard(M, "searching TSM sources", function(box)
    local text = strtrim(box:GetText() or "")
    searchHint:SetShown(text == "")
    filter = text:lower()
    if draft then Redraw() end
  end))
  searchBox:SetScript("OnEnterPressed", function(box) box:ClearFocus() end)
  searchBox:SetScript("OnEscapePressed", function(box)
    box:SetText("")
    box:ClearFocus()
  end)
  M.searchBox = searchBox
  editor.noSources = editor:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  editor.noSources:SetText("No sources found.")
  CreateDragFrames()
  M.dragFrame = dragFrame

  editorRow = {
    Load = function()
      EndDrag()
      draft = { heading = M.Heading(), headingColor = M.CopyColor(M.db.global.headingColor),
        lines = M.CopyLines(M.Lines()), show = M.db.global.show }
      linesAtOpen = M.CopyLines(M.Lines())
      showUpdate()
      sources, sourceExists = M.AllSources(), {}
      headingBox:SetText(draft.heading)
      headingBox:SetCursorPosition(0)
      headingSwatch.Update()
      Redraw()
    end,
    IsDirty = function()
      if not draft then return false end
      return (draft.heading ~= "" and draft.heading or M.HEADING) ~= M.Heading()
        or draft.show ~= M.db.global.show
        or not M.SameColor(draft.headingColor, M.db.global.headingColor)
        or not M.SameLines(draft.lines, M.Lines())
    end,
    Commit = function()
      local saved = M.db.global
      saved.heading = (draft.heading ~= "" and draft.heading ~= M.HEADING) and draft.heading or nil
      saved.headingColor = M.CopyColor(draft.headingColor)
      if M.SHOW[draft.show] then saved.show = draft.show end
      M.SaveLines(draft.lines)
    end,
  }
  page:Add(editor, editorRow)
  M.Draft = function() return draft end

  page:Register()
end

function M:OnEnable()
  CreateOptions()
  M.EnableHook()
end
