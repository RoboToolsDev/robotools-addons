--[[
  RT Tooltip: the options page's "Add sources" table: every source that isn't on the player's lines, by name, with its
  variable name and where its data comes from. + adds one to the lines, and so does dragging its row there (Drag.lua).
  The table scrolls on its own, in a box under its search box, and fills the room the page has left.
  It's part of the line editor in Options.lua, which owns the working copy and says when to refill the table.
]]

local _, ns = ...
local Core, M = ns.Core, ns.RTTooltip
local Options, UI, Theme = Core.Options, Core.UI, Core.Theme

local LAYOUT = M.EDITOR_LAYOUT -- from Drag.lua
local ROW_HEIGHT = 22
local MIN_ROWS = 6 -- the table keeps room for this many rows even when the window is short
local EMPTY_NOTE_HEIGHT = 22 -- the "No sources found." line
local HEADER_GAP, HEADER_HEIGHT = 18, 52 -- above the "Add sources" title, and the title with the search box under it
local SEARCH_GAP = 8 -- the title to the search box
local COLUMN_NAMES_HEIGHT = 20 -- the line with the columns' names, over the rows

-- The table's box: its edge to the rows, and the room on their right for the scrollbar
local BOX_PAD, BOX_GUTTER = Theme.SIZE.pad, Theme.SIZE.gutter

-- The columns, left to right, right of the + button. field is the key of the column's text on a row and in an entry
local COLUMNS = {
  { field = "name", title = "Name", left = 28, width = 200 },
  { field = "variable", title = "Variable Name", left = 238, width = 150 },
  { field = "dataSource", title = "Data Source", left = 398, width = 160 },
}

local page, editor

-- From Options.lua: onAdd(source) puts a source on the lines, onSearch() refills the page's lists
local onAdd, onSearch

local filter = "" -- the search text, lowercase

-- The row frames, reused (M.sourceRows is for anything outside this file)
local sourceRows = {}
M.sourceRows = sourceRows

--- List what the dev tooltip says about a source row: its key and TSM's description, if any
function M.SourceDevFields(source)
  if not source then
    return {}
  end
  local description = source.label or (source.custom and "none (a custom source)") or "none"
  return { { "Source", tostring(source.key) }, { "TSM's description", tostring(description) } }
end

--- Get the row of a source to add: [+], its name, variable name and data source. row.source is the one it shows
local function SourceRow(index)
  if sourceRows[index] then
    return sourceRows[index]
  end

  local row = CreateFrame("Frame", nil, editor.addList)
  row:SetSize(LAYOUT.rowWidth, ROW_HEIGHT)
  UI.AddDevInfo(row, "tooltip source row", M, function(self)
    return M.SourceDevFields(self.source)
  end, function(self)
    return self.source and self.source.key
  end)

  M.DragByRow(row, function()
    return { source = row.source }, row.name:GetText()
  end)

  local action = UI.GlyphButton(row, Theme.SIZE.button, function()
    return "Show in tooltip"
  end, M)

  action.glyph:SetText("+")
  action:SetPoint("LEFT", 0, 0)
  action:SetScript(
    "OnClick",
    Core.Guard(M, "adding a line to the tooltip", function()
      onAdd(row.source)
    end)
  )
  row.action = action

  for _, column in ipairs(COLUMNS) do
    local cell = Theme.Text(row:CreateFontString(nil, "ARTWORK"), column.field == "name" and "text" or "dim")
    cell:SetPoint("LEFT", row, "LEFT", column.left, 0)
    cell:SetWidth(column.width)
    cell:SetJustifyH("LEFT")
    cell:SetWordWrap(false)
    M.AddOriginTip(cell, function()
      local source = row.source
      if source then
        return source.key, source.label, source.custom
      end
    end)

    M.DragFromText(row, cell)
    row[column.field] = cell
  end

  sourceRows[index] = row
  return row
end

--[[
  Build the table's entries, { { source, name, variable, dataSource }, ... }, by name: the sources that aren't on the
  player's lines and match the search, which looks at what the three columns show.
  A block goes by the page's name for it (M.BLOCKS), not its line's. Any other source that was on the lines keeps the
  name the player gave it, but a label that's only the variable name isn't one: older versions put that on a new line.
  A source with no readable name goes by its variable name.
]]
local function Entries(lines, sources)
  -- Both by source name, lowercase
  local isShown, givenName = {}, {}
  for _, line in ipairs(lines) do
    local key = (line.source or ""):lower()
    if line.on then
      isShown[key] = true
    end

    if line.label and line.label ~= "" and line.label:lower() ~= key then
      givenName[key] = line.label
    end
  end

  local entries = {}
  for _, source in ipairs(sources) do
    if not isShown[source.key:lower()] then
      local entry = {
        source = source,
        name = source.name or givenName[source.key] or M.SourceName(source),
        variable = source.variable or M.VariableName(source.key),
        dataSource = (M.SourceOrigin(source.key, source.label, source.custom)),
      }

      local searched = table.concat({ entry.name, entry.variable, entry.dataSource }, "\n"):lower()
      if filter == "" or searched:find(filter, 1, true) then
        entries[#entries + 1] = entry
      end
    end
  end

  table.sort(entries, function(a, b)
    local nameA, nameB = a.name:lower(), b.name:lower()
    if nameA ~= nameB then
      return nameA < nameB
    end
    return a.variable < b.variable
  end)

  return entries
end

--[[
  Size the table to the room the page has left under it, never under MIN_ROWS and never taller than its rows, so the
  page doesn't scroll and Your lines stays in view. Then size its box and the editor to end with it.
  Before the page is laid out it shows every row. The page runs this each time it re-fits (page.beforeFit).
]]
local function FitAddList()
  if not editor.listTop then
    return
  end

  local scroll = editor.addScroll
  local listHeight = scroll.contentHeight or 0
  local room = page:RoomBelow(scroll)

  -- The box's padding under the rows comes out of the room too
  local height = room and math.min(listHeight, math.max(room - BOX_PAD, MIN_ROWS * ROW_HEIGHT)) or listHeight
  scroll:SetHeight(math.max(height, 1))

  -- With nothing to scroll, the wheel is the page's
  scroll:EnableMouseWheel(listHeight > height + 1)

  local boxHeight = COLUMN_NAMES_HEIGHT + (listHeight > 0 and height or EMPTY_NOTE_HEIGHT) + BOX_PAD * 2
  editor.addBox:SetHeight(boxHeight)
  editor:SetHeight(editor.listTop + boxHeight)
end

--- Refill the table and put it at y, under the player's lines (counted down from the editor's top, so negative)
---@param y number
---@param lines table[] the working copy's lines
---@param sources table[] M.AllSources()
function M.FillAddList(y, lines, sources)
  -- SECTION_SPACE is room for the boxes' edges, since Add sources is a section of its own
  y = y - HEADER_GAP - Options.SECTION_SPACE
  editor.addTop = -y
  editor.addHeader:ClearAllPoints()
  editor.addHeader:SetPoint("TOPLEFT", editor, "TOPLEFT", 0, y)

  y = y - HEADER_HEIGHT
  editor.listTop = -y
  editor.addBox:ClearAllPoints()
  editor.addBox:SetPoint("TOPLEFT", editor, "TOPLEFT", 0, y)

  local entries = Entries(lines, sources)
  for index, entry in ipairs(entries) do
    local row = SourceRow(index)
    row.source = entry.source
    for _, column in ipairs(COLUMNS) do
      row[column.field]:SetText(entry[column.field])
    end

    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", editor.addList, "TOPLEFT", 0, -(index - 1) * ROW_HEIGHT)
    row:Show()
  end

  for index = #entries + 1, #sourceRows do sourceRows[index]:Hide() end
  editor.noSources:SetShown(#entries == 0)
  UI.SetListHeight(editor.addScroll, editor.addList, #entries * ROW_HEIGHT)
  FitAddList()
end

--[[
  Build the section on the line editor: its title, the search box under it, then the box with the columns' names over
  the rows. add(source) puts a source on the player's lines, refresh() refills the page's lists after a search.
]]
---@param editorPage RoboTools.Page
---@param editorFrame Frame
---@param add fun(source: table)
---@param refresh fun()
function M.CreateAddList(editorPage, editorFrame, add, refresh)
  page, editor, onAdd, onSearch = editorPage, editorFrame, add, refresh

  editor.addHeader = Theme.Text(editor:CreateFontString(nil, "ARTWORK"), "header")
  editor.addHeader:SetText("Add sources")
  page:AddSection(editor.addHeader)

  -- The box leaves the scrollbar's gutter on the rows' right, so the scrollbar sits inside its edge
  editor.addBox = CreateFrame("Frame", nil, editor, UI.BACKDROP_TEMPLATE)
  UI.SectionBox(editor.addBox)
  editor.addBox:SetWidth(LAYOUT.rowWidth + BOX_PAD * 2 + BOX_GUTTER)

  editor.columnNames = {}
  for index, column in ipairs(COLUMNS) do
    local title = Theme.Text(editor.addBox:CreateFontString(nil, "ARTWORK"), "subheader")
    title:SetPoint("TOPLEFT", editor.addBox, "TOPLEFT", BOX_PAD + column.left, -BOX_PAD)
    title:SetText(column.title)
    editor.columnNames[index] = title
  end

  editor.addScroll, editor.addList = UI.ScrollList(editor.addBox, LAYOUT.rowWidth, M)
  editor.addScroll:SetPoint("TOPLEFT", editor.addBox, "TOPLEFT", BOX_PAD, -BOX_PAD - COLUMN_NAMES_HEIGHT)

  -- Only one point anchors it, so it needs a width of its own: the game clips the rows to it, and shows none without
  editor.addScroll:SetWidth(LAYOUT.rowWidth)

  local searchBox = UI.SearchBox(editor, {
    hint = "Search",
    module = M,
    context = "searching TSM sources",
    onChange = function(text)
      filter = strtrim(text):lower()
      -- A new search starts at the top of what it found
      editor.addScroll:SetVerticalScroll(0)
      onSearch()
    end,
  })
  searchBox:SetWidth(200)
  searchBox:SetPoint("TOPLEFT", editor.addHeader, "BOTTOMLEFT", 0, -SEARCH_GAP)

  searchBox:SetScript("OnEscapePressed", function(box)
    box:SetSearch("")
    filter = ""
    onSearch()
    box:ClearFocus()
  end)

  M.searchBox = searchBox
  editor.noSources = Theme.Text(editor.addBox:CreateFontString(nil, "ARTWORK"), "dim")
  editor.noSources:SetText("No sources found.")
  editor.noSources:SetPoint("TOPLEFT", editor.addBox, "TOPLEFT", BOX_PAD, -BOX_PAD - COLUMN_NAMES_HEIGHT)

  -- The table fills the room left each time the page re-fits, and the page re-fits when the window resizes
  page.beforeFit = FitAddList
  page.scroll:HookScript("OnSizeChanged", function() page:Relayout() end)
end
