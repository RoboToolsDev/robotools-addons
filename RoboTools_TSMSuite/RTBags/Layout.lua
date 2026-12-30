-- RT Bags: the layout of the boxes and their squares

local _, ns = ...
local Core, M = ns.Core, ns.RTBags
local UI, Theme = Core.UI, Core.Theme
local windowParts = M.windowParts
local View, PaintSlot, AddSlotSquare, RefreshButton =
  windowParts.View, windowParts.PaintSlot, windowParts.AddSlotSquare, windowParts.RefreshButton
local SLOT_SIZE, SLOT_GAP, CELL, SMALL_SCALE =
  windowParts.slotSize, windowParts.slotGap, windowParts.cell, windowParts.smallScale
local HEADER_HEIGHT, SECTION_GAP, UNIT_PAD, UNIT_GAP =
  windowParts.headerHeight, windowParts.sectionGap, windowParts.unitPad, windowParts.unitGap
local HEADER_INDENT, HEADING_GAP = windowParts.headerIndent, windowParts.headingGap
local DARK_ALPHA, BAG_SLOT_AREA = windowParts.darkAlpha, windowParts.bagSlotArea
local SplitSlotKey = M.SplitSlotKey

local LABEL_CHAR_WIDTH = 6.5 -- for each letter, when the game can't measure the text
local LABEL_ROOM = 16 -- the fold arrow and a little air
local RT_TAG_ROOM = 32 -- the "(RT)" tag and the air before it
local RT_TAG_GAP = 3 -- between a name and its "(RT)" tag

--- The layout: every square sits on one shared column grid, and every box on lines of its own

--- Fold or open what a clicked header stands for
function View:OnHeaderClicked(header)
  if not header.foldKey then
    return
  end

  M.ToggleCollapsed(header.foldKey, self.key)
  -- Folding a box sizes the window to what's showing, but not in combat, nor over a size the player dragged it to
  local shouldFit = not header.inBox and not (InCombatLockdown and InCombatLockdown()) and not self:GetSavedSize()
  self:Refresh(false, shouldFit)

  -- The bags window's folds are every group tree's too
  if self.key == "bags" then
    UI.TellFoldsChanged()
  end
end

--- Make a section's header: an arrow and the name, and a click folds it
function View:CreateHeader()
  local header = CreateFrame("Button", nil, self.window.child)
  header:SetHeight(HEADER_HEIGHT - 2)

  header.caret = header:CreateTexture(nil, "ARTWORK") -- the fold arrow
  header.caret:SetPoint("LEFT", header, "LEFT", -2, 0)

  header.text = Theme.StyleText(header:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall"), "header")
  header.text:SetPoint("LEFT", header, "LEFT", HEADER_INDENT, 0)
  header.text:SetPoint("RIGHT", header, "RIGHT", -2, 0)
  header.text:SetJustifyH("LEFT")
  header.text:SetWordWrap(false)

  local view = self
  header:SetScript(
    "OnClick",
    Core.Guard(M, "folding a bag section", function(clickedHeader)
      view:OnHeaderClicked(clickedHeader)
    end)
  )

  header:HookScript("OnEnter", function(hoveredHeader)
    hoveredHeader.caret:SetVertexColor(Theme.GetColor("text"))
  end)

  header:HookScript("OnLeave", function(hoveredHeader)
    hoveredHeader.caret:SetVertexColor(Theme.GetColor("textDim"))
  end)

  -- The text gets a hover frame of its own, so a plain label, which takes no mouse, shows its cut name too
  UI.AddTip(header.text, { kind = "reveal", module = M, context = "showing a bag section's full name" })

  -- Shown and placed by View:LayoutBlocks
  header.rtTag = UI.CreateRTTag(header, M)
  header.rtTag:Hide()
  return header
end

--- Get a section's header, made the first time it's needed
function View:GetHeader(index)
  local header = self.headers[index]
  if header then
    return header
  end

  header = self:CreateHeader()
  self.headers[index] = header
  return header
end

--- Get a placeholder square, which looks like an empty slot and holds the spot of an item that left
function View:GetHole(index)
  local hole = self.holes[index]
  if not hole then
    hole = CreateFrame("Frame", nil, self.window.child)
    hole:SetSize(SLOT_SIZE, SLOT_SIZE)
    AddSlotSquare(hole)
    self.holes[index] = hole
  end

  PaintSlot(hole)
  return hole
end

--- Get a box's frame, behind its header and squares
function View:GetUnitBox(index)
  local box = self.unitBoxes[index]
  if not box then
    box = CreateFrame("Frame", nil, self.window.child, UI.BACKDROP_TEMPLATE)
    box:SetFrameLevel(math.max(self.window.child:GetFrameLevel() or 1, 1))
    box:EnableMouse(false)
    self.unitBoxes[index] = box
  end

  UI.AddSectionBox(box) -- the same look as RT Mail's lists
  return box
end

--- List the squares of Full Inventory: every slot, but no grey items while Junk is off
function View:GetAllKeys()
  local junk = M.sectionByKey.junk
  if not (junk and junk.off) then
    return self.allOrder
  end

  local keys = {}
  for _, key in ipairs(self.allOrder) do
    local item = self.scan.byKey[key]
    if not (item and item.section == "junk") then
      keys[#keys + 1] = key
    end
  end

  return keys
end

--- Let go of the room still held by subgroups folded since the last sort or opening
function View:ReleaseFolds()
  self.heldFolds, self.openSizes = {}, {}
end

--- Hold on to the room a folded section had when last drawn open, and return it so nothing below jumps
function View:HoldRoom(key)
  self.heldFolds = self.heldFolds or {}
  local heldRoom = self.heldFolds[key] or (self.openSizes and self.openSizes[key])
  self.heldFolds[key] = heldRoom
  return heldRoom
end

--- Get a name as its header shows it: a tagged one drops its own "(RT)", since the tag says it
local function GetShownLabel(label, isTagged)
  if isTagged then
    return UI.GetNameWithoutTag(label)
  end

  return label
end

--- Count a box's squares, the ones kept for items that left too
local function CountSquares(unit, order)
  local squareCount = 0
  for _, sectionKey in ipairs(unit.parts) do
    squareCount = squareCount + #order[sectionKey]
  end

  return squareCount
end

--- List the sections an open box draws
function View:GetShownSections(unit, order)
  -- A folded subgroup with no items of its own keeps its label while it hides one that has some
  local shownSections, hidingKeys = {}, {}
  for _, sectionKey in ipairs(unit.parts) do
    local path = #order[sectionKey] > 0 and M.sectionByKey[sectionKey].path
    local foldedKey = path and M.FindFoldedGroupAbove(path, self.key)
    if foldedKey then
      hidingKeys[foldedKey] = true
    end
  end

  for _, sectionKey in ipairs(unit.parts) do
    if #order[sectionKey] > 0 or hidingKeys[sectionKey] then
      shownSections[#shownSections + 1] = M.sectionByKey[sectionKey]
    end
  end

  return shownSections
end

--- Add the room a section inside a folded subgroup still holds. Nothing shows there
function View:AddSpacerBlock(blocks, unit, section)
  local heldRoom = self:HoldRoom(section.key)
  if heldRoom then
    blocks[#blocks + 1] = { keys = {}, area = "top", unit = unit, spacer = true, held = heldRoom }
  end
end

--- Add a subgroup or Suggest part folded inside its box: its label, over the room it had
function View:AddFoldedPartBlock(blocks, unit, section, foldKey)
  blocks[#blocks + 1] = {
    label = section.label,
    keys = {},
    area = "top",
    unit = unit,
    plain = true,
    folded = true,
    foldKey = foldKey,
    inBox = true,
    held = self:HoldRoom(section.key),
  }
end

--- Add a section of an open box with its squares, and its label unless the box's header says it already
function View:AddSectionBlock(blocks, unit, order, section, index, foldKey, isDrawnAsBox, isDefault)
  -- It's drawn open, so it lets go of the room it held while folded
  if isDrawnAsBox and foldKey and self.heldFolds then
    self.heldFolds[section.key] = nil
  end

  -- Right under the box's header, which says this name already. Further down it needs its label
  local isBare, label
  local isTagged = isDefault and not isDrawnAsBox
  if isDrawnAsBox and index == 1 and not foldKey and section.label:lower() == unit.label:lower() then
    isBare = true
  else
    label = GetShownLabel(section.label, isTagged)
  end

  blocks[#blocks + 1] = {
    label = label,
    keys = order[section.key],
    area = "top",
    unit = unit,
    small = section.small,
    plain = isDrawnAsBox,
    bare = isBare,
    rtDefault = isTagged,
    foldKey = foldKey,
    inBox = isDrawnAsBox or nil,
  }
end

--- Add the blocks of an open box: its own header where it needs one, then its sections
function View:AddOpenBoxBlocks(blocks, unit, order, isDefault)
  local shownSections = self:GetShownSections(unit, order)

  -- A box showing just one section of the same name is drawn as that section, not the name twice
  local isDrawnAsBox = unit.container
    and not (#shownSections == 1 and shownSections[1].label:lower() == unit.label:lower())
  if isDrawnAsBox then
    blocks[#blocks + 1] = {
      label = GetShownLabel(unit.label, isDefault),
      keys = {},
      unit = unit,
      heading = true,
      rtDefault = isDefault,
      foldKey = unit.key,
    }
  end

  for index, section in ipairs(shownSections) do
    -- A subgroup or a Suggest part folds on its own, and the box's own items fold with the box
    local foldKey
    if not isDrawnAsBox then
      foldKey = unit.key
    elseif section.depth ~= 1 and section.key ~= unit.key then
      foldKey = section.key
    end

    if isDrawnAsBox and section.path and M.FindFoldedGroupAbove(section.path, self.key) then
      self:AddSpacerBlock(blocks, unit, section)
    elseif isDrawnAsBox and foldKey and M.IsCollapsed(foldKey, self.key) then
      self:AddFoldedPartBlock(blocks, unit, section, foldKey)
    else
      self:AddSectionBlock(blocks, unit, order, section, index, foldKey, isDrawnAsBox, isDefault)
    end
  end
end

--- Add the block of Full Inventory, or of a folded box: a header, with squares only for an open Full Inventory
function View:AddWholeBoxBlock(blocks, unit, isFolded, isDefault)
  local keys
  if unit.all and not isFolded then
    keys = self:GetAllKeys()
  else
    keys = {}
  end

  blocks[#blocks + 1] = {
    label = GetShownLabel(unit.label, isDefault),
    keys = keys,
    area = unit.all and "all" or nil,
    unit = unit,
    folded = isFolded,
    rtDefault = isDefault,
    foldKey = unit.key,
  }
end

--[[
  List what's shown, in order, as blocks: a header with its squares under it.
  heading: a box's own header, on its own line. plain: a section's smaller label inside a box. bare: no label.
  held: the room a folded subgroup keeps. spacer: that room with nothing drawn in it.
]]
function View:BuildBlocks(order)
  local blocks = {}

  for _, unit in ipairs(M.GetUnits()) do
    local isFolded = M.IsCollapsed(unit.key, self.key)
    local isDefault = M.IsDefaultBox(unit.key)
    if unit.all then
      self:AddWholeBoxBlock(blocks, unit, isFolded, isDefault)
    elseif CountSquares(unit, order) > 0 then
      if isFolded then
        self:AddWholeBoxBlock(blocks, unit, isFolded, isDefault)
      else
        self:AddOpenBoxBlocks(blocks, unit, order, isDefault)
      end
    end
  end

  return blocks
end

--- Measure a block's header text, on a hidden text of its own and once per refresh
function View:MeasureLabel(block)
  -- Held room has no header
  if not block.label then
    return 0
  end

  local role = block.plain and "subheader" or "header" -- as View:LayoutBlocks styles it
  local labelWidths = self.labelWidths
  if not labelWidths then
    labelWidths = {}
    self.labelWidths = labelWidths
  end

  local labelKey = role .. "\001" .. block.label
  local width = labelWidths[labelKey]
  if not width then
    local measure = self.measureText
    if not measure then
      measure = self.window.child:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
      measure:Hide()
      self.measureText = measure
    end

    Theme.StyleText(measure, role)
    measure:SetText(block.label)
    width = measure.GetStringWidth and measure:GetStringWidth()
    if type(width) ~= "number" or width <= 0 then
      width = #block.label * LABEL_CHAR_WIDTH
    end

    labelWidths[labelKey] = width
  end

  return width
end

--[[
  The layout's pen: the next free column, its line's top (down is negative), the tallest block on that line,
  and the unit being laid out with where its box starts
]]

--- Move the pen to a new line, unless it's at the start of one
local function StartNewLine(pen)
  if pen.column > 0 then
    pen.column, pen.y, pen.lineHeight = 0, pen.y - pen.lineHeight - SECTION_GAP, 0
  end
end

--- Close the box around the unit that just ended, and move the pen below it
local function CloseUnitBox(pen, boxes)
  if not pen.unit then
    return
  end

  local unitBottom = pen.y - pen.lineHeight - UNIT_PAD
  boxes[#boxes + 1] = { unit = pen.unit, top = pen.unitTop, bottom = unitBottom }
  pen.column, pen.y, pen.lineHeight = 0, unitBottom - UNIT_GAP, 0
end

--- Check whether a block takes its lines to itself
local function HasOwnLine(block)
  return block.small or block.bare or block.area == "all"
end

--- Start a new line if the block needs one, and return its squares in a row and the columns it takes
function View:FitBlockOnLine(pen, block, scale)
  local columns = self.columns
  -- Room for the whole header, so a short section never cuts its name off
  local labelWidth = self:MeasureLabel(block) + LABEL_ROOM + (block.rtDefault and RT_TAG_ROOM or 0) + SLOT_GAP
  local labelColumns = math.min(columns, math.max(1, math.ceil(labelWidth / CELL)))

  local perRow, span
  if block.heading then -- a line to itself
    StartNewLine(pen)
    perRow, span = columns, columns
  elseif block.held then -- the room it had, so nothing after it moves
    perRow, span = labelColumns, math.min(block.held.span, columns)
    if block.held.ownLine or pen.column + span > columns then
      StartNewLine(pen)
    end
  elseif HasOwnLine(block) then
    StartNewLine(pen)
    span = columns
    perRow = columns
    if block.small then
      perRow = math.max(1, math.floor((self.gridWidth + SLOT_GAP * scale) / (CELL * scale)))
    end
  else
    if block.folded then -- just the header
      perRow, span = labelColumns, labelColumns
    else
      perRow = math.min(#block.keys, columns)
      span = math.max(perRow, labelColumns)
    end

    if pen.column + span > columns then
      StartNewLine(pen)
    end
  end

  return perRow, span
end

--- Move the pen past a block, noting the height it takes in its place
local function MovePenPast(pen, block, place, columns)
  if block.heading then -- its sections start right under it
    pen.column, pen.y, pen.lineHeight = 0, pen.y - HEADER_HEIGHT - HEADING_GAP, 0
    return
  end

  local rows = math.ceil(#block.keys / place.perRow)
  local headerRoom = block.bare and 0 or HEADER_HEIGHT
  local blockHeight = rows > 0 and (headerRoom + rows * place.cell - SLOT_GAP * place.scale) or headerRoom
  if block.held then
    blockHeight = block.held.height
  end

  place.height = blockHeight
  pen.lineHeight = math.max(pen.lineHeight, blockHeight)
  local isOnOwnLine = HasOwnLine(block) or (block.held and block.held.ownLine)
  pen.column = isOnOwnLine and columns or (pen.column + place.span)
end

--- Work out where everything goes at self.columns. Draws nothing, so every window width can be tried
function View:PlanLayout(blocks)
  local pen = { column = 0, y = 0, lineHeight = 0, unit = nil, unitTop = 0 }
  local blockPlaces, boxes = {}, {} -- a place for each block, and { unit, top, bottom } for each unit
  for blockIndex, block in ipairs(blocks) do
    if block.unit ~= pen.unit then
      CloseUnitBox(pen, boxes)
      pen.unit, pen.unitTop = block.unit, pen.y
      pen.y = pen.y - UNIT_PAD
    end

    local scale = block.small and SMALL_SCALE or 1
    local perRow, span = self:FitBlockOnLine(pen, block, scale)
    local place = {
      left = UNIT_PAD + pen.column * CELL,
      top = pen.y,
      perRow = perRow,
      span = span,
      scale = scale,
      cell = CELL * scale, -- this block's grid step
    }
    blockPlaces[blockIndex] = place
    MovePenPast(pen, block, place, self.columns)
  end

  CloseUnitBox(pen, boxes)
  return { blocks = blockPlaces, boxes = boxes, height = #boxes > 0 and -(pen.y + UNIT_GAP) or 0 }
end

--- Draw the box behind each unit
function View:LayoutUnitBoxes(plannedBoxes)
  local child = self.window.child
  for boxIndex, plannedBox in ipairs(plannedBoxes) do
    local box = self:GetUnitBox(boxIndex)
    box:ClearAllPoints()
    box:SetPoint("TOPLEFT", child, "TOPLEFT", 0, plannedBox.top)
    box:SetSize(self.contentWidth, plannedBox.top - plannedBox.bottom)
    box.unitKey = plannedBox.unit.key
    box:Show()
  end
end

--- Put "(RT)" right after a default box's name, which is cut first to leave room
function View:LayoutRTTag(header, block, headerWidth)
  local textLeft = block.foldKey and HEADER_INDENT or 0
  header.text:SetPoint("RIGHT", header, "RIGHT", block.rtDefault and -RT_TAG_ROOM or -2, 0)
  header.rtTag:ClearAllPoints()
  if block.rtDefault then
    local nameWidth = math.min(self:MeasureLabel(block), math.max(0, headerWidth - textLeft - RT_TAG_ROOM))
    header.rtTag:SetPoint("LEFT", header, "LEFT", textLeft + nameWidth + RT_TAG_GAP, 0)
  end

  header.rtTag:SetShown(block.rtDefault == true)
end

--- Write and place a block's header
function View:LayoutHeader(header, block, place)
  header.text:SetText(block.label or "")
  header.foldKey, header.inBox = block.foldKey, block.inBox
  header:EnableMouse(block.foldKey ~= nil)
  header.caret:SetShown(block.foldKey ~= nil)
  header.text:SetPoint("LEFT", header, "LEFT", block.foldKey and HEADER_INDENT or 0, 0)
  Theme.StyleText(header.text, block.plain and "subheader" or "header")

  header:ClearAllPoints()
  header:SetPoint("TOPLEFT", self.window.child, "TOPLEFT", place.left, place.top)
  local headerWidth = (block.small or block.heading) and self.gridWidth or (place.span * CELL - SLOT_GAP)
  header:SetWidth(headerWidth)
  self:LayoutRTTag(header, block, headerWidth)
  UI.SetIcon(header.caret, block.folded and "caretRight" or "caretDown", "textDim")
  header:SetShown(block.label ~= nil) -- held room and bare blocks have none
end

--- Put a square on the grid. A scaled frame's offsets are in its own scale
local function PlaceOnGrid(square, child, scale, left, top)
  square:SetScale(scale)
  square:ClearAllPoints()
  square:SetPoint("TOPLEFT", child, "TOPLEFT", left, top)
end

--- Draw a block's squares, noting the buttons placed. Returns how many placeholders are in use now
function View:LayoutSquares(scan, block, place, holeCount, shownButtons)
  local child = self.window.child
  local scale, cell, perRow = place.scale, place.cell, place.perRow
  local headerRoom = block.bare and 0 or HEADER_HEIGHT

  for squareIndex, key in ipairs(block.keys) do
    local squareColumn, squareRow = (squareIndex - 1) % perRow, math.floor((squareIndex - 1) / perRow)
    local squareLeft = (place.left + squareColumn * cell) / scale
    local squareTop = (place.top - headerRoom - squareRow * cell) / scale

    if M.IsHole(key) then -- a spot kept for an item that left
      holeCount = holeCount + 1
      local hole = self:GetHole(holeCount)
      PlaceOnGrid(hole, child, scale, squareLeft, squareTop)
      hole:SetAlpha((self.window.searchText or "") ~= "" and DARK_ALPHA or 1)
      hole:Show()
    else
      local item = scan.byKey[key]
      local button = self:GetButton(block.area, SplitSlotKey(key))
      button.rtShownAbove = block.area == "all" and M.IsDimShownAboveOn() and M.IsShownAbove(item, self.key) or false
      PlaceOnGrid(button, child, scale, squareLeft, squareTop)
      RefreshButton(button)
      self:ShowLitOrDark(button, item)
      button:Show()
      shownButtons[button.key] = true
    end
  end

  return holeCount
end

--- Hide what an earlier draw used and this one didn't
function View:HideLeftovers(boxCount, holeCount, blockCount, shownButtons)
  for index = holeCount + 1, #self.holes do self.holes[index]:Hide() end
  for index = boxCount + 1, #self.unitBoxes do self.unitBoxes[index]:Hide() end
  for index = blockCount + 1, #self.headers do self.headers[index]:Hide() end
  for key, button in pairs(self.buttons) do
    -- The bag row places its own
    if not shownButtons[key] and button.area ~= BAG_SLOT_AREA then
      button:Hide()
    end
  end
end

--- Draw the blocks where View:PlanLayout puts them, and return the content's height
function View:LayoutBlocks(scan, blocks)
  local plan = self:PlanLayout(blocks)
  local shownButtons, holeCount = {}, 0 -- [button key] = true for every button placed
  self:LayoutUnitBoxes(plan.boxes)

  -- What each open section inside a box takes up, for View:HoldRoom if it folds
  local openSizes = {}
  self.openSizes = openSizes
  for blockIndex, block in ipairs(blocks) do
    local place = plan.blocks[blockIndex]
    local header = self:GetHeader(blockIndex)
    if block.inBox and not block.folded and block.foldKey then
      openSizes[block.foldKey] = { span = place.span, height = place.height, ownLine = block.small or nil }
    end

    self:LayoutHeader(header, block, place)
    holeCount = self:LayoutSquares(scan, block, place, holeCount, shownButtons)
  end

  self:HideLeftovers(#plan.boxes, holeCount, #blocks, shownButtons)
  return plan.height
end
