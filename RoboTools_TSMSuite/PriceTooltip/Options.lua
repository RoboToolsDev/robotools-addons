-- Price Tooltip: options page (a child of the Suite's page).
-- Your lines (in tooltip order) with their label, format and color; under them every other TSM source.
-- - and + move a row between the two lists (like Group Mail Fix); drag a row by its grip (far right) to
-- reorder it, or drag it between the lists. Every edit saves right away (the editor's working copy, `draft`,
-- is stored on each change).

local _, ns = ...
local Core, M, S = ns.Core, ns.PriceTooltip, ns.Suite
local Options, UI, TSM = Core.Options, Core.UI, Core.TSM

local FORMAT_NAMES = { gold = "Gold", trend = "Gold + trend", percent = "Percent", number = "Count", flag = "Flag" }
local ROW_H, SOURCE_H = 26, 22
local LINES_TOP = 24 -- first line row, below "Your lines"
local EDITOR_TOP = 300 -- roughly where the line editor starts on the page, for the page's height

local page, editor
local draft -- { heading, headingColor, show, lines }: the editor's working copy, saved on every change
local editorRow -- the editor's page row (Load / IsDirty / Commit)
local sources = {} -- M.AllSources(), fetched when the page opens
local valid = {} -- source -> in TSM, checked once per page open
local filter = ""
local lineRows, sourceRows = {}, {}
M.lineRows, M.sourceRows = lineRows, sourceRows -- for the tests
local Redraw

-- Something in the editor changed: save it now
local function Changed()
  if draft and editorRow and editorRow.IsDirty() then
    Core.SafeCall(M, "saving the tooltip lines", editorRow.Commit)
  end
end

StaticPopupDialogs.ROBOTOOLS_PT_RESET = {
  text = "Put the tooltip lines and heading back to the defaults?", button1 = ACCEPT, button2 = CANCEL,
  timeout = 0, whileDead = true, hideOnEscape = true,
  OnAccept = function() Core.SafeCall(M, "resetting the tooltip lines", function() M.ResetEditor() end) end,
}

local function IsValid(source)
  local key = source:lower()
  if valid[key] == nil then valid[key] = TSM.IsPriceValid(source) and true or false end
  return valid[key]
end

-- The line a source had when the page opened, or nil (every edit saves right away, so the live saved list
-- would count a line you only just added as "remembered")
local openedLines = {}
local function SavedLine(source)
  for _, l in ipairs(openedLines) do
    if (l.source or ""):lower() == source:lower() then return l end
  end
end

-- ============================================================================
-- Draft edits
-- ============================================================================

local function OnLines()
  local on = {}
  for _, l in ipairs(draft.lines) do if l.on then on[#on + 1] = l end end
  return on
end

-- Puts a line at slot in your lines (before the slot-th one; past the end = the bottom)
local function PlaceAt(entry, slot)
  local target = OnLines()[slot]
  if target == entry then return end
  for i, l in ipairs(draft.lines) do
    if l == entry then
      table.remove(draft.lines, i)
      break
    end
  end
  entry.on = true
  if target then
    for i, l in ipairs(draft.lines) do
      if l == target then
        table.insert(draft.lines, i, entry)
        return
      end
    end
  end
  local last = 0
  for i, l in ipairs(draft.lines) do if l.on then last = i end end
  table.insert(draft.lines, last + 1, entry)
end

-- Adds a source to your lines at slot (default the bottom): its remembered line, or a new one
local function AddSource(src, slot)
  local entry
  for _, l in ipairs(draft.lines) do
    if (l.source or ""):lower() == src.key then entry = l end
  end
  PlaceAt(entry or M.NewLine(src), slot or (#OnLines() + 1))
end

-- Takes a line out of your lines: remembered (label, format, color) if it was saved, dropped if brand new
local function RemoveLine(entry)
  entry.on = false
  if SavedLine(entry.source or "") then return end
  for i, l in ipairs(draft.lines) do
    if l == entry then
      table.remove(draft.lines, i)
      return
    end
  end
end

-- ============================================================================
-- Drag and drop. dy = distance below the editor's top.
-- ============================================================================

local drag -- { entry = line } or { src = source } while a row is being dragged
local dragFrame, ghost, marker

-- Where a drop at dy lands: a slot in your lines (1 = top, count + 1 = bottom), or "add" (the add list)
local function DropTarget(dy)
  if dy >= editor.addTop - 9 then return "add" end
  local slot = math.floor((dy - LINES_TOP) / ROW_H + 0.5) + 1
  return math.max(1, math.min(slot, editor.count + 1))
end

-- Drops item ({ entry } or { src }) at dy
function M.Drop(item, dy)
  if type(dy) ~= "number" then return end
  local target = DropTarget(dy)
  if target == "add" then
    if item.entry then RemoveLine(item.entry) end
  elseif item.entry then
    PlaceAt(item.entry, target)
  else
    AddSource(item.src, target)
  end
  Redraw()
end

-- The cursor: x, y in UIParent units, and dy for the editor (nil when the frames aren't laid out)
local function Cursor()
  if not GetCursorPosition then return end
  local x, y = GetCursorPosition()
  local scale = UIParent:GetEffectiveScale()
  if type(x) ~= "number" or type(scale) ~= "number" then return end
  x, y = x / scale, y / scale
  local top, editorScale = editor:GetTop(), editor:GetEffectiveScale()
  if type(top) ~= "number" or type(editorScale) ~= "number" then return x, y end
  return x, y, top - y * scale / editorScale
end

local function EndDrag()
  drag = nil
  if dragFrame then
    ghost:Hide()
    marker:Hide()
    dragFrame:Hide()
    editor.addHeader:SetTextColor(1, 0.82, 0)
  end
  if ResetCursor then ResetCursor() end
end

-- Follows the cursor: the ghost row, the gold drop line, and scrolling near the page's top / bottom edge
local function DragUpdate()
  if not drag then return end
  local x, y, dy = Cursor()
  if not x then return end
  ghost:ClearAllPoints()
  ghost:SetPoint("LEFT", UIParent, "BOTTOMLEFT", x + 16, y)
  local target = dy and DropTarget(dy)
  if type(target) == "number" then
    marker:ClearAllPoints()
    marker:SetPoint("TOPLEFT", editor, "TOPLEFT", 0, -(LINES_TOP + (target - 1) * ROW_H) + 1)
    marker:Show()
  else
    marker:Hide()
  end
  if target == "add" and drag.entry then
    editor.addHeader:SetTextColor(1, 1, 1)
  else
    editor.addHeader:SetTextColor(1, 0.82, 0)
  end
  local sf = page.scroll
  local top, bottom, sfScale = sf:GetTop(), sf:GetBottom(), sf:GetEffectiveScale()
  if type(top) ~= "number" or type(bottom) ~= "number" or type(sfScale) ~= "number" then return end
  local sy = y * UIParent:GetEffectiveScale() / sfScale -- the cursor in the scroll frame's units
  local cur, range = sf:GetVerticalScroll(), sf:GetVerticalScrollRange()
  if sy > top - 30 then
    sf:SetVerticalScroll(math.max(0, cur - 12))
  elseif sy < bottom + 30 then
    sf:SetVerticalScroll(math.min(range, cur + 12))
  end
end

local function CreateDragFrames()
  dragFrame = CreateFrame("Frame", nil, page.outer)
  dragFrame:Hide()
  dragFrame:SetScript("OnUpdate", Core.Guard(M, "dragging a tooltip line", DragUpdate))
  ghost = CreateFrame("Frame", nil, UIParent, UI.BACKDROP_TEMPLATE)
  ghost:SetSize(220, 22)
  ghost:SetFrameStrata("TOOLTIP")
  UI.Box(ghost, 0.9)
  ghost.text = ghost:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
  ghost.text:SetPoint("LEFT", 8, 0)
  ghost:Hide()
  marker = editor:CreateTexture(nil, "OVERLAY")
  marker:SetColorTexture(1, 0.82, 0)
  marker:SetSize(560, 2)
  marker:Hide()
  page.outer:HookScript("OnHide", Core.Guard(M, "closing its options page", EndDrag))
end

local function StartDrag(item, text)
  drag = item
  ghost.text:SetText(text)
  ghost:Show()
  dragFrame:Show()
  if SetCursor then SetCursor("UI_MOVE_CURSOR") end
end

local function StopDrag()
  local item = drag
  EndDrag()
  if item then
    local _, _, dy = Cursor()
    M.Drop(item, dy)
  end
end

-- ============================================================================
-- Rows
-- ============================================================================

-- The drag handle on a row's far right: three grey bars, white while hovered. start() begins the drag.
local function Grip(row, start)
  local g = CreateFrame("Frame", nil, row)
  g:SetSize(22, 22)
  g:SetPoint("RIGHT", row, "RIGHT", -4, 0)
  local bars = {}
  for i = -1, 1 do
    local t = g:CreateTexture(nil, "ARTWORK")
    t:SetColorTexture(0.6, 0.6, 0.6)
    t:SetSize(12, 2)
    t:SetPoint("CENTER", 0, i * 5)
    bars[#bars + 1] = t
  end
  local function Tint(v)
    for _, t in ipairs(bars) do t:SetColorTexture(v, v, v) end
  end
  g:EnableMouse(true)
  g:RegisterForDrag("LeftButton")
  g:SetScript("OnEnter", function() Tint(1) end)
  g:SetScript("OnLeave", function() Tint(0.6) end)
  g:SetScript("OnDragStart", Core.Guard(M, "dragging a tooltip line", start))
  g:SetScript("OnDragStop", Core.Guard(M, "dropping a tooltip line", StopDrag))
  row.grip = g
  return g
end

-- One of your lines: [-] [label box] source [format] [color] ... grip
local function LineRow(i)
  if lineRows[i] then return lineRows[i] end
  local row = CreateFrame("Frame", nil, editor)
  row:SetSize(560, ROW_H)
  Grip(row, function()
    StartDrag({ entry = row.entry }, row.entry.label ~= "" and row.entry.label or row.entry.source)
  end)

  local action = UI.GlyphButton(row, 18, function() return "Take off the tooltip" end, M)
  action.glyph:SetText("-")
  action:SetPoint("LEFT", 0, 0)
  action:SetScript("OnClick", Core.Guard(M, "taking a line off the tooltip", function()
    RemoveLine(row.entry)
    Redraw()
  end))
  row.action = action

  local label = CreateFrame("EditBox", nil, row, "InputBoxTemplate")
  label:SetSize(170, 20)
  label:SetPoint("LEFT", action, "RIGHT", 10, 0)
  label:SetAutoFocus(false)
  label:SetScript("OnTextChanged", Core.Guard(M, "renaming a tooltip line", function(box, userInput)
    if not userInput then return end
    row.entry.label = strtrim(box:GetText() or "")
    Changed()
  end))
  label:SetScript("OnEnterPressed", function(box) box:ClearFocus() end)
  label:SetScript("OnEscapePressed", function(box) box:ClearFocus() end)
  row.label = label

  local source = row:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  source:SetPoint("LEFT", label, "RIGHT", 10, 0)
  source:SetWidth(130)
  source:SetJustifyH("LEFT")
  source:SetWordWrap(false)
  row.source = source

  row.pickFormat = Core.Guard(M, "changing a tooltip line's format", function(name)
    for f, text in pairs(FORMAT_NAMES) do
      if text == name then row.entry.format = f end
    end
    row.formatUpdate()
    row.color.Update() -- flags default to green
    Changed()
  end)
  -- Gold + trend for price lines (Gold now) and TSM's own trend sources; not for %, counts or flags
  row.formatList = function()
    local entry = row.entry
    local trendOK = entry and (entry.format == "gold" or entry.format == "trend" or M.TSMHasTrend(entry.source))
    local list = {}
    for _, f in ipairs(M.FORMATS) do
      if f ~= "trend" or trendOK then list[#list + 1] = FORMAT_NAMES[f] end
    end
    return list
  end
  local formatDD, formatUpdate, ddX = Options.ProfileDropdown(row, 110, "", row.formatList,
    function(name) return row.entry and FORMAT_NAMES[row.entry.format] == name end,
    row.pickFormat)
  formatDD:SetPoint("LEFT", source, "RIGHT", 6 + ddX, 0)
  row.format, row.formatUpdate = formatDD, formatUpdate

  local color = Options.ColorSwatch(row, M,
    function() return M.LineColor(row.entry) end,
    function(c)
      row.entry.color = c
      Changed()
    end)
  color:SetPoint("LEFT", formatDD, "RIGHT", 10, 0)
  row.color = color

  lineRows[i] = row
  return row
end

local function FillLineRow(row, entry)
  row.entry = entry
  row.label:SetText(entry.label or "")
  row.label:SetCursorPosition(0)
  local src = entry.source or ""
  row.source:SetText(IsValid(src) and src or ("|cffff5555" .. src .. " (not in TSM)|r"))
  row.formatUpdate()
  row.color.Update()
end

-- One source you can add: [+] name  TSM's description ... grip
local function SourceRow(i)
  if sourceRows[i] then return sourceRows[i] end
  local row = CreateFrame("Frame", nil, editor)
  row:SetSize(560, SOURCE_H)
  Grip(row, function() StartDrag({ src = row.src }, row.src.key) end)
  local action = UI.GlyphButton(row, 18, function() return "Add to the tooltip" end, M)
  action.glyph:SetText("+")
  action:SetPoint("LEFT", 0, 0)
  action:SetScript("OnClick", Core.Guard(M, "adding a line to the tooltip", function()
    AddSource(row.src)
    Redraw()
  end))
  row.action = action
  local name = row:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
  name:SetPoint("LEFT", action, "RIGHT", 10, 0)
  row.name = name
  local desc = row:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  desc:SetPoint("LEFT", name, "RIGHT", 10, 0)
  desc:SetWidth(340)
  desc:SetJustifyH("LEFT")
  desc:SetWordWrap(false)
  row.desc = desc
  sourceRows[i] = row
  return row
end

-- Sources not in your lines that match the search: { src, desc }
local function AddableSources()
  local on = {}
  for _, l in ipairs(draft.lines) do
    if l.on then on[(l.source or ""):lower()] = true end
  end
  local out = {}
  for _, src in ipairs(sources) do
    if not on[src.key] then
      local remembered
      for _, l in ipairs(draft.lines) do
        if (l.source or ""):lower() == src.key then remembered = l.label end
      end
      local desc = src.label or remembered or ""
      if remembered and src.label then desc = remembered .. "  -  " .. src.label end
      if filter == "" or src.key:find(filter, 1, true) or desc:lower():find(filter, 1, true) then
        out[#out + 1] = { src = src, desc = desc }
      end
    end
  end
  return out
end

-- ============================================================================
-- Layout: your lines, then the sources to add (the page grows to fit)
-- ============================================================================

function Redraw()
  local y = -LINES_TOP
  local n = 0
  for _, entry in ipairs(draft.lines) do
    if entry.on then
      n = n + 1
      local row = LineRow(n)
      row:ClearAllPoints()
      row:SetPoint("TOPLEFT", editor, "TOPLEFT", 0, y)
      FillLineRow(row, entry)
      row:Show()
      y = y - ROW_H
    end
  end
  for i = n + 1, #lineRows do lineRows[i]:Hide() end
  editor.count = n
  editor.empty:SetShown(n == 0)
  if n == 0 then
    editor.empty:ClearAllPoints()
    editor.empty:SetPoint("TOPLEFT", editor, "TOPLEFT", 4, y - 4)
    y = y - 22
  end

  y = y - 18
  editor.addTop = -y
  editor.addHeader:ClearAllPoints()
  editor.addHeader:SetPoint("TOPLEFT", editor, "TOPLEFT", 0, y)
  y = y - 26
  local list = AddableSources()
  for i, item in ipairs(list) do
    local row = SourceRow(i)
    row.src = item.src
    row.name:SetText(item.src.key)
    row.desc:SetText(item.desc)
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", editor, "TOPLEFT", 0, y)
    row:Show()
    y = y - SOURCE_H
  end
  for i = #list + 1, #sourceRows do sourceRows[i]:Hide() end
  editor.noSources:SetShown(#list == 0)
  if #list == 0 then
    editor.noSources:ClearAllPoints()
    editor.noSources:SetPoint("TOPLEFT", editor, "TOPLEFT", 4, y - 4)
    y = y - 22
  end

  editor:SetHeight(-y)
  page.panel:SetHeight(EDITOR_TOP - y + 30)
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
  page:TipOver(anchor, "Price Tooltip", "Account-wide. Turn off the custom source lines in TSM's own tooltip " ..
    "settings (/tsm > Settings > Tooltip Settings > Custom Sources) so they don't show twice.")

  -- Show (saves right away, like everything on the page)
  anchor = page:Header(anchor, "Show")
  local showDD, showUpdate, ddX
  local function PickShow(name)
    Core.SafeCall(M, "picking when the tooltip shows", function()
      for key, text in pairs(M.SHOW) do
        if text == name and draft then draft.show = key end
      end
      showUpdate()
      Changed()
    end)
  end
  showDD, showUpdate, ddX = Options.ProfileDropdown(panel, 260, "",
    function()
      local list = {}
      for _, key in ipairs(M.SHOW_ORDER) do list[#list + 1] = M.SHOW[key] end
      return list
    end,
    function(name) return M.SHOW[draft and draft.show or M.db.global.show] == name end,
    PickShow)
  showDD:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", ddX, -8)
  M.showDropdown, M.PickShow = showDD, PickShow

  -- Heading: text + color
  local headingLabel = page:Header(anchor, "Heading", -62)
  local headingBox = CreateFrame("EditBox", nil, panel, "InputBoxTemplate")
  headingBox:SetSize(200, 20)
  headingBox:SetPoint("TOPLEFT", headingLabel, "BOTTOMLEFT", 6, -8)
  headingBox:SetAutoFocus(false)
  headingBox:SetScript("OnTextChanged", Core.Guard(M, "renaming the tooltip heading", function(box, userInput)
    if not userInput then return end
    draft.heading = strtrim(box:GetText() or "")
    Changed()
  end))
  headingBox:SetScript("OnEnterPressed", function(box) box:ClearFocus() end)
  headingBox:SetScript("OnEscapePressed", function(box) box:ClearFocus() end)
  M.headingBox = headingBox
  local headingColor = Options.ColorSwatch(panel, M,
    function() return draft.headingColor or M.DefaultHeadingColor() end,
    function(c)
      draft.headingColor = c
      Changed()
    end)
  headingColor:SetPoint("LEFT", headingBox, "RIGHT", 10, 0)
  M.headingSwatch = headingColor

  -- The line editor
  editor = CreateFrame("Frame", nil, panel)
  editor:SetSize(620, 100)
  editor:SetPoint("TOPLEFT", headingLabel, "BOTTOMLEFT", 0, -44)
  M.editor = editor
  local linesHeader = editor:CreateFontString(nil, "ARTWORK", "GameFontNormal")
  linesHeader:SetPoint("TOPLEFT", 0, 0)
  linesHeader:SetText("Your lines")
  local resetBtn = Options.SmallButton(editor, "Reset to defaults", 150)
  resetBtn:SetPoint("LEFT", linesHeader, "RIGHT", 16, 0)
  resetBtn:SetScript("OnClick", function() StaticPopup_Show("ROBOTOOLS_PT_RESET") end)
  -- (asks first: it saves right away)
  function M.ResetEditor()
    draft.lines = M.CopyLines(M.DEFAULT_LINES)
    draft.heading, draft.headingColor = M.HEADING, nil
    headingBox:SetText(M.HEADING)
    headingColor.Update()
    Redraw()
    Changed()
  end
  M.resetButton = resetBtn
  editor.empty = editor:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  editor.empty:SetText("No lines yet: add sources below.")

  editor.addHeader = editor:CreateFontString(nil, "ARTWORK", "GameFontNormal")
  editor.addHeader:SetText("Add sources")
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
      openedLines = M.CopyLines(M.Lines())
      showUpdate()
      sources, valid = M.AllSources(), {}
      headingBox:SetText(draft.heading)
      headingBox:SetCursorPosition(0)
      headingColor.Update()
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
      local g = M.db.global
      g.heading = (draft.heading ~= "" and draft.heading ~= M.HEADING) and draft.heading or nil
      g.headingColor = M.CopyColor(draft.headingColor)
      if M.SHOW[draft.show] then g.show = draft.show end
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
