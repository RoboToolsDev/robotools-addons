-- Price Tooltip: options page (a child of the Suite's page).
-- Your lines (ticked, in tooltip order) with their label, format, color and up / down; under them every
-- other TSM source, ready to tick. Line and heading edits stay a draft until Save; Show saves right away.

local _, ns = ...
local Core, M, S = ns.Core, ns.PriceTooltip, ns.Suite
local Options, TSM = Core.Options, Core.TSM

local FORMAT_NAMES = { gold = "Gold", percent = "Percent", number = "Count", flag = "Flag" }
local ROW_H, SOURCE_H = 26, 22
local EDITOR_TOP = 300 -- roughly where the line editor starts on the page, for the page's height

local page, editor
local draft -- { heading, headingColor, lines } being edited; Save stores it
local sources = {} -- M.AllSources(), fetched when the page opens
local valid = {} -- source -> in TSM, checked once per page open
local filter = ""
local lineRows, sourceRows = {}, {}
M.lineRows, M.sourceRows = lineRows, sourceRows -- for the tests
local Redraw

local function Changed()
  page:UpdateSaveState()
end

local function IsValid(source)
  local key = source:lower()
  if valid[key] == nil then valid[key] = TSM.IsPriceValid(source) and true or false end
  return valid[key]
end

-- The saved line for a source, or nil
local function SavedLine(source)
  for _, l in ipairs(M.Lines()) do
    if (l.source or ""):lower() == source:lower() then return l end
  end
end

-- ============================================================================
-- Draft edits
-- ============================================================================

-- Swap a line with the next ticked line above (dir -1) or below (dir 1)
local function Move(entry, dir)
  local list = draft.lines
  local i
  for k, l in ipairs(list) do if l == entry then i = k end end
  if not i then return end
  local j = i + dir
  while list[j] and not list[j].on do j = j + dir end
  if not list[j] then return end
  list[i], list[j] = list[j], list[i]
end

-- Tick a source: its remembered line (or a new one) goes to the bottom of your lines
local function AddSource(src)
  local list = draft.lines
  local entry
  for i, l in ipairs(list) do
    if (l.source or ""):lower() == src.key then
      entry = table.remove(list, i)
      break
    end
  end
  entry = entry or M.NewLine(src)
  entry.on = true
  local last = 0
  for i, l in ipairs(list) do if l.on then last = i end end
  table.insert(list, last + 1, entry)
end

-- Untick a line: it's remembered (label, format, color) if it was saved, dropped if it's brand new
local function RemoveLine(entry)
  entry.on = false
  if SavedLine(entry.source or "") then return end
  for i, l in ipairs(draft.lines) do
    if l == entry then table.remove(draft.lines, i) return end
  end
end

-- ============================================================================
-- Rows
-- ============================================================================

local function ArrowButton(parent, dir)
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(22, 22)
  local base = "Interface\\ChatFrame\\UI-ChatIcon-Scroll" .. (dir < 0 and "Up" or "Down")
  b:SetNormalTexture(base .. "-Up")
  b:SetPushedTexture(base .. "-Down")
  b:SetDisabledTexture(base .. "-Disabled")
  b:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
  return b
end

-- One of your lines: [x] [label box] source [format] [color] [up] [down]
local function LineRow(i)
  if lineRows[i] then return lineRows[i] end
  local row = CreateFrame("Frame", nil, editor)
  row:SetSize(620, ROW_H)

  local check = CreateFrame("CheckButton", nil, row, "UICheckButtonTemplate")
  check:SetSize(24, 24)
  check:SetPoint("LEFT", 0, 0)
  check:SetScript("OnClick", Core.Guard(M, "turning off a tooltip line", function()
    RemoveLine(row.entry)
    Redraw()
  end))
  row.check = check

  local label = CreateFrame("EditBox", nil, row, "InputBoxTemplate")
  label:SetSize(170, 20)
  label:SetPoint("LEFT", check, "RIGHT", 8, 0)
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
  local formatDD, formatUpdate, ddX = Options.ProfileDropdown(row, 110, "",
    function()
      local list = {}
      for _, f in ipairs(M.FORMATS) do list[#list + 1] = FORMAT_NAMES[f] end
      return list
    end,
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

  local up = ArrowButton(row, -1)
  up:SetPoint("LEFT", color, "RIGHT", 10, 0)
  up:SetScript("OnClick", Core.Guard(M, "moving a tooltip line", function()
    Move(row.entry, -1)
    Redraw()
  end))
  local down = ArrowButton(row, 1)
  down:SetPoint("LEFT", up, "RIGHT", 2, 0)
  down:SetScript("OnClick", Core.Guard(M, "moving a tooltip line", function()
    Move(row.entry, 1)
    Redraw()
  end))
  row.up, row.down = up, down

  lineRows[i] = row
  return row
end

local function FillLineRow(row, entry, i, count)
  row.entry = entry
  row.check:SetChecked(true)
  row.label:SetText(entry.label or "")
  row.label:SetCursorPosition(0)
  local src = entry.source or ""
  row.source:SetText(IsValid(src) and src or ("|cffff5555" .. src .. " (not in TSM)|r"))
  row.formatUpdate()
  row.color.Update()
  row.up:SetEnabled(i > 1)
  row.down:SetEnabled(i < count)
end

-- One source you can add: [ ] name  TSM's description
local function SourceRow(i)
  if sourceRows[i] then return sourceRows[i] end
  local row = CreateFrame("Frame", nil, editor)
  row:SetSize(620, SOURCE_H)
  local check = CreateFrame("CheckButton", nil, row, "UICheckButtonTemplate")
  check:SetSize(24, 24)
  check:SetPoint("LEFT", 0, 0)
  check:SetScript("OnClick", Core.Guard(M, "adding a tooltip line", function()
    AddSource(row.src)
    Redraw()
  end))
  row.check = check
  local name = row:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
  name:SetPoint("LEFT", check, "RIGHT", 4, 0)
  row.name = name
  local desc = row:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  desc:SetPoint("LEFT", name, "RIGHT", 10, 0)
  desc:SetWidth(380)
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
  local y = -24 -- under "Your lines"
  local count = 0
  for _, l in ipairs(draft.lines) do if l.on then count = count + 1 end end
  local n = 0
  for _, entry in ipairs(draft.lines) do
    if entry.on then
      n = n + 1
      local row = LineRow(n)
      row:ClearAllPoints()
      row:SetPoint("TOPLEFT", editor, "TOPLEFT", 0, y)
      FillLineRow(row, entry, n, count)
      row:Show()
      y = y - ROW_H
    end
  end
  for i = n + 1, #lineRows do lineRows[i]:Hide() end
  editor.empty:SetShown(n == 0)
  if n == 0 then
    editor.empty:ClearAllPoints()
    editor.empty:SetPoint("TOPLEFT", editor, "TOPLEFT", 4, y - 4)
    y = y - 22
  end

  y = y - 18
  editor.addHeader:ClearAllPoints()
  editor.addHeader:SetPoint("TOPLEFT", editor, "TOPLEFT", 0, y)
  y = y - 26
  local list = AddableSources()
  for i, item in ipairs(list) do
    local row = SourceRow(i)
    row.src = item.src
    row.check:SetChecked(false)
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

  local anchor = page:Text(page.title, "Pick which TSM sources show on item tooltips, rename them, and put " ..
    "them in order. Account-wide.")
  anchor = page:Note(anchor, "Turn off the custom source lines in TSM's own tooltip settings " ..
    "(/tsm > Settings > Tooltip Settings > Custom Sources) so they don't show twice.")

  -- Show (saves right away)
  anchor = page:Header(anchor, "Show")
  local showDD, showUpdate, ddX = Options.ProfileDropdown(panel, 260, "",
    function()
      local list = {}
      for _, key in ipairs(M.SHOW_ORDER) do list[#list + 1] = M.SHOW[key] end
      return list
    end,
    function(name) return M.SHOW[M.db.global.show] == name end,
    function(name)
      Core.SafeCall(M, "saving when the tooltip shows", function()
        for key, text in pairs(M.SHOW) do
          if text == name then M.db.global.show = key end
        end
        showUpdate()
      end)
    end)
  showDD:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", ddX, -8)
  M.showDropdown = showDD
  page:Loader(showUpdate)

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
    function() return draft.headingColor or M.HEADING_COLOR end,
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
  resetBtn:SetScript("OnClick", Core.Guard(M, "resetting the tooltip lines", function()
    draft.lines = M.CopyLines(M.DEFAULT_LINES)
    draft.heading, draft.headingColor = M.HEADING, nil
    headingBox:SetText(M.HEADING)
    headingColor.Update()
    Redraw()
  end))
  M.resetButton = resetBtn
  editor.empty = editor:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  editor.empty:SetText("No lines yet: tick sources below.")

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

  page:Add(editor, {
    Load = function()
      draft = { heading = M.Heading(), headingColor = M.CopyColor(M.db.global.headingColor),
        lines = M.CopyLines(M.Lines()) }
      sources, valid = M.AllSources(), {}
      headingBox:SetText(draft.heading)
      headingBox:SetCursorPosition(0)
      headingColor.Update()
      Redraw()
    end,
    IsDirty = function()
      if not draft then return false end
      return (draft.heading ~= "" and draft.heading or M.HEADING) ~= M.Heading()
        or not M.SameColor(draft.headingColor, M.db.global.headingColor)
        or not M.SameLines(draft.lines, M.Lines())
    end,
    Commit = function()
      local g = M.db.global
      g.heading = (draft.heading ~= "" and draft.heading ~= M.HEADING) and draft.heading or nil
      g.headingColor = M.CopyColor(draft.headingColor)
      M.SaveLines(draft.lines)
    end,
  })
  M.Draft = function() return draft end

  page:Register()
end

function M:OnEnable()
  CreateOptions()
  M.EnableHook()
end
