-- RT Bags: the windows, part 2 (Window.lua is the first): the layout of sections and squares.

local _, ns = ...
local Core, M = ns.Core, ns.RTBags
local UI, Theme = Core.UI, Core.Theme
local Parts = M.windowParts
local View, PaintSlot, AddSlotSquare, RefreshButton =
  Parts.View, Parts.PaintSlot, Parts.AddSlotSquare, Parts.RefreshButton
local SLOT_SIZE, SLOT_GAP, CELL, SMALL_SCALE = Parts.slotSize, Parts.slotGap, Parts.cell, Parts.smallScale
local HEADER_HEIGHT, SECTION_GAP, UNIT_PAD, UNIT_GAP =
  Parts.headerHeight, Parts.sectionGap, Parts.unitPad, Parts.unitGap
local HEADER_INDENT, HEADING_GAP, STRIP_PAD = Parts.headerIndent, Parts.headingGap, Parts.stripPad
local DARK_ALPHA, BAG_SLOT_AREA = Parts.darkAlpha, Parts.bagSlotArea
local BagAndSlot = M.BagAndSlot

-- ============================================================================
-- Layout: every square sits on one shared column grid, so they're all the same distance apart. Each unit
-- sits in its own light box on its own line(s), in the boxes' order: a header over its squares. A
-- container (Suggest, or a top-level TSM group's box) has one header for the whole box and its
-- sections side by side under it. A folded unit is just its header. A small section (Keys)
-- gets smaller squares.
-- ============================================================================

-- A section header: TSM's arrow + the label; click folds / unfolds its unit
function View:Header(index)
  local header = self.headers[index]
  if not header then
    header = CreateFrame("Button", nil, self.win.child)
    header:SetHeight(HEADER_HEIGHT - 2)
    header.caret = header:CreateTexture(nil, "ARTWORK") -- (the fold arrow)
    header.caret:SetPoint("LEFT", header, "LEFT", -2, 0)
    -- (no group type icon on a heading: those are the Group Picker's)
    header.text = Theme.Text(header:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall"), "header")
    header.text:SetPoint("LEFT", header, "LEFT", HEADER_INDENT, 0)
    header.text:SetPoint("RIGHT", header, "RIGHT", -2, 0)
    header.text:SetJustifyH("LEFT")
    header.text:SetWordWrap(false)
    local view = self
    header:SetScript("OnClick", Core.Guard(M, "folding a bag section", function(clicked)
      if not clicked.foldKey then return end
      M.ToggleCollapsed(clicked.foldKey, view.key)
      -- (folding or unfolding a box sizes the window again to what's showing, about 3:4, top-left corner fixed: not
      -- in combat, and never past a size the player dragged it to, which stays until they reset it. A section inside
      -- a box folds in place instead: nothing moves until the next sort or reopen, kitchen T62, N31)
      local sizesItself = not clicked.inBox and not (InCombatLockdown and InCombatLockdown()) and not view:SavedSize()
      view:Refresh(false, sizesItself)
      -- (the bags window's folds are every group tree's too: they fold the same group, kitchen T62, N29)
      if view.key == "bags" then UI.FoldsChanged() end
    end))
    header:HookScript("OnEnter", function(hovered) hovered.caret:SetVertexColor(Theme.Color("text")) end)
    header:HookScript("OnLeave", function(hovered) hovered.caret:SetVertexColor(Theme.Color("textDim")) end)
    -- (no section has a hover of its own, Full Inventory included: kitchen T62, N19 / N20)
    -- (the label's own hover frame, so a plain label, which takes no mouse, shows its cut name too; the clicks go
    -- on to the header)
    UI.AddTip(header.text, { kind = "reveal", module = M, context = "showing a bag section's full name" })
    -- (the "(RT)" tag after the name of a box that's a default RT group; View:Layout shows it and places it)
    header.rtTag = UI.RTTag(header, M)
    header.rtTag:Hide()
    self.headers[index] = header
  end
  return header
end

-- A placeholder square: looks like an empty slot (it holds the spot of an item that left until the next sort);
-- it isn't a bag slot, so there's nothing to click or drop on
function View:Hole(index)
  local hole = self.holes[index]
  if not hole then
    hole = CreateFrame("Frame", nil, self.win.child)
    hole:SetSize(SLOT_SIZE, SLOT_SIZE)
    AddSlotSquare(hole)
    self.holes[index] = hole
  end
  PaintSlot(hole)
  return hole
end

-- A unit's box: a light rounded box with the theme's outline, behind its header and squares
function View:UnitBox(index)
  local box = self.unitBoxes[index]
  if not box then
    box = CreateFrame("Frame", nil, self.win.child, UI.BACKDROP_TEMPLATE)
    box:SetFrameLevel(math.max(self.win.child:GetFrameLevel() or 1, 1))
    box:EnableMouse(false)
    self.unitBoxes[index] = box
  end
  UI.SectionBox(box) -- (the same box look RT Mail's lists have)
  return box
end

-- The squares of Full Inventory: every slot, except the grey items while Junk is off (they show nowhere)
function View:AllKeys()
  local junk = M.sectionByKey.junk
  if not (junk and junk.off) then return self.allOrder end
  local keys = {}
  for _, key in ipairs(self.allOrder) do
    local item = self.scan.byKey[key]
    if not (item and item.section == "junk") then keys[#keys + 1] = key end
  end
  return keys
end

-- A subgroup folded while the window is open keeps its spot (kitchen T62, N31): its block keeps the room it had when
-- last drawn open (self.openSizes, from View:Layout) in self.heldFolds, and so do the subgroups under it, as room
-- with nothing drawn. A sort or the window opening lets go of them all (View:ReleaseFolds).
function View:ReleaseFolds()
  self.heldFolds, self.openSizes = {}, {}
end

-- The room a section held when last drawn open, kept while it stays folded (or under a folded one); nil = none
function View:HeldRoom(key)
  self.heldFolds = self.heldFolds or {}
  local held = self.heldFolds[key] or (self.openSizes and self.openSizes[key])
  self.heldFolds[key] = held
  return held
end

-- What's shown, in order. A block is one header with the squares under it:
-- { label, keys = its squares' keys, area = "top" / "all", unit, small, folded, heading, plain, foldKey, inBox,
-- held, spacer }.
-- A section on its own is one block: its header (arrow + name; a click folds it) over its squares.
-- A container is its own header first (heading: arrow + the container's name, a line to itself; a click folds
-- the whole box), then its sections side by side, each under a plain label (plain: smaller, no box of its own).
-- A plain label of a subgroup or a Suggest part has an arrow too (foldKey, inBox: kitchen T62, N30): folded, it's
-- just its label, and the subgroups under it don't show. The box's own group's items have no arrow: the box's header
-- folds them. Folded, any of them is just its header. A box's own header (not a plain label) carries rtDefault
-- when the box is a default RT group (M.IsDefaultBox): its "(RT)" tag.
function View:Blocks(order)
  local blocks = {}
  for _, unit in ipairs(M.Units()) do
    local folded = M.IsCollapsed(unit.key, self.key)
    local rtDefault = M.IsDefaultBox(unit.key)
    -- (beside the tag, a name's trailing " (RT)" is left off: "(RT)" shows once)
    local unitLabel = rtDefault and UI.TaggedName(unit.label) or unit.label
    if unit.all then
      blocks[#blocks + 1] = { label = unitLabel, keys = folded and {} or self:AllKeys(), area = "all", unit = unit,
        folded = folded, rtDefault = rtDefault, foldKey = unit.key }
    else
      local squareCount = 0 -- (squares include the open ones kept for items that left)
      for _, sectionKey in ipairs(unit.parts) do
        squareCount = squareCount + #order[sectionKey]
      end
      if squareCount > 0 then
        if folded then -- (just its name: no item count, kitchen T62, N40)
          blocks[#blocks + 1] = { label = unitLabel, keys = {}, unit = unit, folded = true, rtDefault = rtDefault,
            foldKey = unit.key }
        else
          -- The sections with something to show. A box showing just one, under the box's own name (a group's box
          -- with only that group's own items), is drawn as that one section: one header, not the same name twice.
          local shownSections = {}
          for _, sectionKey in ipairs(unit.parts) do
            if #order[sectionKey] > 0 then shownSections[#shownSections + 1] = M.sectionByKey[sectionKey] end
          end
          local asBox = unit.container
            and not (#shownSections == 1 and shownSections[1].label:lower() == unit.label:lower())
          if asBox then
            blocks[#blocks + 1] = { label = unitLabel, keys = {}, unit = unit, heading = true, rtDefault = rtDefault,
              foldKey = unit.key }
          end
          for _, section in ipairs(shownSections) do
            local tagged = rtDefault and not asBox
            local label = tagged and UI.TaggedName(section.label) or section.label
            -- (a subgroup or a Suggest part folds on its own; the box's own group's items fold with the box)
            local foldKey = (not asBox and unit.key) or (section.depth ~= 1 and section.key) or nil
            if asBox and section.path and M.UnderFoldedGroup(section.path, self.key) then
              -- (inside a folded subgroup: not shown; while its spot is held, its room stays, empty)
              local held = self:HeldRoom(section.key)
              if held then
                blocks[#blocks + 1] = { keys = {}, area = "top", unit = unit, spacer = true, held = held }
              end
            elseif asBox and foldKey and M.IsCollapsed(foldKey, self.key) then
              blocks[#blocks + 1] = { label = label, keys = {}, area = "top", unit = unit, plain = true, folded = true,
                foldKey = foldKey, inBox = true, held = self:HeldRoom(section.key) }
            else
              if asBox and foldKey and self.heldFolds then self.heldFolds[section.key] = nil end -- (open again)
              blocks[#blocks + 1] = { label = label, keys = order[section.key], area = "top", unit = unit,
                small = section.small, plain = asBox, rtDefault = tagged, foldKey = foldKey, inBox = asBox or nil }
            end
          end
        end
      end
    end
  end
  return blocks
end

local LABEL_CHAR_WIDTH = 6.5 -- a header's width per letter, when the game can't measure the text
local LABEL_ROOM = 16 -- added to a header's text: its fold arrow and a little air
local RT_TAG_ROOM = 32 -- added to a header's text when it wears the "(RT)" tag: the tag and the air before it
local RT_TAG_GAP = 3 -- between a header's name and its "(RT)" tag

-- How wide a block's header text is. Measured on one hidden font string and kept for the refresh (View:Refresh
-- empties the keep), never on the live headers: trying a window width is arithmetic, not drawing.
function View:LabelWidth(block)
  if not block.label then return 0 end -- (a spacer: held room, no header)
  local role = block.plain and "subheader" or "header" -- (the same roles View:Layout styles the headers with)
  local kept = self.labelWidths
  if not kept then
    kept = {}
    self.labelWidths = kept
  end
  local keptKey = role .. "\001" .. block.label
  local width = kept[keptKey]
  if not width then
    local measure = self.measureText
    if not measure then
      measure = self.win.child:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
      measure:Hide()
      self.measureText = measure
    end
    Theme.Text(measure, role)
    measure:SetText(block.label)
    width = measure.GetStringWidth and measure:GetStringWidth()
    if type(width) ~= "number" or width <= 0 then width = #block.label * LABEL_CHAR_WIDTH end
    kept[keptKey] = width
  end
  return width
end

-- Works out where everything goes at this.columns, touching no frame: for each block its left, top, squares
-- per row, columns spanned and scale; for each unit its box's top and bottom; and the content's height. The
-- window width is tried at every column count with this (View:Layout then draws the one that was picked).
function View:PlanLayout(blocks)
  local columns, gridWidth = self.columns, self.gridWidth
  -- The pen: column = the next free column on the current line, y = that line's top (0 at the top, going
  -- down = more negative), lineHeight = the tallest block on the line so far
  local column, y, lineHeight = 0, 0, 0
  local unit, unitTop = nil, 0 -- the unit being laid out, where its box starts
  local placed, boxes = {}, {} -- block index -> its place; one { unit, top, bottom } per unit
  local function NewLine()
    if column > 0 then column, y, lineHeight = 0, y - lineHeight - SECTION_GAP, 0 end
  end
  -- Closes the box around the unit that just ended, and moves the pen below it
  local function FinishUnit()
    if not unit then return end
    local unitBottom = y - lineHeight - UNIT_PAD
    boxes[#boxes + 1] = { unit = unit, top = unitTop, bottom = unitBottom }
    column, y, lineHeight = 0, unitBottom - UNIT_GAP, 0
  end
  for blockIndex, block in ipairs(blocks) do
    if block.unit ~= unit then
      FinishUnit()
      unit, unitTop = block.unit, y
      y = y - UNIT_PAD
    end
    local keys = block.keys
    local scale = block.small and SMALL_SCALE or 1
    local cell = CELL * scale -- this block's grid step (smaller squares in a small section)
    -- Columns the full header needs (arrow + name), so a short section never cuts its name off
    local labelColumns = math.min(columns,
      math.max(1, math.ceil((self:LabelWidth(block) + LABEL_ROOM + (block.rtDefault and RT_TAG_ROOM or 0) + SLOT_GAP)
        / CELL)))
    -- perRow: squares per row; span: columns the block takes on its line (at least its name)
    local perRow, span
    if block.heading then -- a container's own header: a line to itself
      NewLine()
      perRow, span = columns, columns
    elseif block.held then -- (a subgroup folded while open: the room it had, so nothing after it moves)
      perRow, span = labelColumns, math.min(block.held.span, columns)
      if block.held.ownLine then NewLine() elseif column + span > columns then NewLine() end
    elseif block.small or block.area == "all" then -- their own line(s)
      NewLine()
      perRow = block.small and math.max(1, math.floor((gridWidth + SLOT_GAP * scale) / cell)) or columns
      span = columns
    elseif block.folded then -- just the header
      perRow = labelColumns
      span = labelColumns
      if column + span > columns then NewLine() end
    else
      perRow = math.min(#keys, columns)
      span = math.max(perRow, labelColumns)
      if column + span > columns then NewLine() end
    end
    placed[blockIndex] = { left = UNIT_PAD + column * CELL, top = y, perRow = perRow, span = span, scale = scale,
      cell = cell }
    -- (a short last row in Full Inventory just leaves the rest of that row open)
    local rows = math.ceil(#keys / perRow)
    if block.heading then -- its sections start right under it
      column, y, lineHeight = 0, y - HEADER_HEIGHT - HEADING_GAP, 0
    else
      local blockHeight = rows > 0 and (HEADER_HEIGHT + rows * cell - SLOT_GAP * scale) or HEADER_HEIGHT
      if block.held then blockHeight = block.held.height end
      placed[blockIndex].height = blockHeight
      lineHeight = math.max(lineHeight, blockHeight)
      local ownLine = block.small or block.area == "all" or (block.held and block.held.ownLine)
      column = ownLine and columns or (column + span)
    end
  end
  FinishUnit()
  return { blocks = placed, boxes = boxes, height = #boxes > 0 and -(y + UNIT_GAP) or 0 }
end

-- Draws the blocks (View:Blocks) as View:PlanLayout places them at this.columns. Returns the content height.
function View:Layout(scan, blocks)
  local child, gridWidth = self.win.child, self.gridWidth
  local plan = self:PlanLayout(blocks)
  local shownButtons, holeCount = {}, 0 -- button key -> true for every button placed; placeholders used
  for boxIndex, planned in ipairs(plan.boxes) do
    local box = self:UnitBox(boxIndex)
    box:ClearAllPoints()
    box:SetPoint("TOPLEFT", child, "TOPLEFT", 0, planned.top)
    box:SetSize(self.contentWidth, planned.top - planned.bottom)
    box.unitKey = planned.unit.key
    box:Show()
  end
  local boxCount = #plan.boxes
  -- (each section inside a box drawn open: its room, held if it folds before the next sort or reopen)
  local openSizes = {}
  self.openSizes = openSizes
  for blockIndex, block in ipairs(blocks) do
    local place = plan.blocks[blockIndex]
    local keys, scale, cell, perRow = block.keys, place.scale, place.cell, place.perRow
    local blockLeft, blockTop = place.left, place.top
    local header = self:Header(blockIndex)
    if block.inBox and not block.folded and block.foldKey then
      openSizes[block.foldKey] = { span = place.span, height = place.height, ownLine = block.small or nil }
    end
    header.text:SetText(block.label or "")
    -- (an arrow and a click on what folds: a box, a section on its own, a subgroup or Suggest part inside a box;
    -- the box's own group's label folds nothing)
    header.foldKey, header.inBox = block.foldKey, block.inBox
    header:EnableMouse(block.foldKey ~= nil)
    header.caret:SetShown(block.foldKey ~= nil)
    header.text:SetPoint("LEFT", header, "LEFT", block.foldKey and HEADER_INDENT or 0, 0)
    Theme.Text(header.text, block.plain and "subheader" or "header")
    header:ClearAllPoints()
    header:SetPoint("TOPLEFT", child, "TOPLEFT", blockLeft, blockTop)
    local headerWidth = (block.small or block.heading) and gridWidth or (place.span * CELL - SLOT_GAP)
    header:SetWidth(headerWidth)
    -- (a default RT group's box: "(RT)" right after its name, which leaves the tag room and is cut first)
    local textLeft = block.foldKey and HEADER_INDENT or 0
    header.text:SetPoint("RIGHT", header, "RIGHT", block.rtDefault and -RT_TAG_ROOM or -2, 0)
    header.rtTag:ClearAllPoints()
    if block.rtDefault then
      local nameWidth = math.min(self:LabelWidth(block), math.max(0, headerWidth - textLeft - RT_TAG_ROOM))
      header.rtTag:SetPoint("LEFT", header, "LEFT", textLeft + nameWidth + RT_TAG_GAP, 0)
    end
    header.rtTag:SetShown(block.rtDefault == true)
    UI.SetIcon(header.caret, block.folded and "caretRight" or "caretDown", "textDim")
    header:SetShown(not block.spacer) -- (a spacer is held room only: nothing drawn)
    for squareIndex, key in ipairs(keys) do
      local squareColumn, squareRow = (squareIndex - 1) % perRow, math.floor((squareIndex - 1) / perRow)
      -- (a scaled frame's offsets are in its own scale)
      local squareLeft = (blockLeft + squareColumn * cell) / scale
      local squareTop = (blockTop - HEADER_HEIGHT - squareRow * cell) / scale
      if M.IsHole(key) then -- a spot kept for an item that left: looks like an empty slot
        holeCount = holeCount + 1
        local hole = self:Hole(holeCount)
        hole:SetScale(scale)
        hole:ClearAllPoints()
        hole:SetPoint("TOPLEFT", child, "TOPLEFT", squareLeft, squareTop)
        hole:SetAlpha((self.win.searchText or "") ~= "" and DARK_ALPHA or 1)
        hole:Show()
      else
        local item = scan.byKey[key]
        local button = self:Button(block.area, BagAndSlot(key))
        button.rtShownAbove = block.area == "all" and M.DimShownAboveOn() and M.ShownAbove(item, self.key) or false
        button:SetScale(scale)
        button:ClearAllPoints()
        button:SetPoint("TOPLEFT", child, "TOPLEFT", squareLeft, squareTop)
        RefreshButton(button)
        self:Look(button, item)
        button:Show()
        shownButtons[button.key] = true
      end
    end
  end
  for index = holeCount + 1, #self.holes do self.holes[index]:Hide() end
  for index = boxCount + 1, #self.unitBoxes do self.unitBoxes[index]:Hide() end
  for index = #blocks + 1, #self.headers do self.headers[index]:Hide() end
  for key, button in pairs(self.buttons) do
    -- (the bag strip places its own)
    if not shownButtons[key] and button.area ~= BAG_SLOT_AREA then button:Hide() end
  end
  return plan.height
end

-- ============================================================================
-- Bank bag slots (WoW Forever): a small strip joined to the top-left corner of the bank window, like a tab,
-- with one small square per bag slot you've bought (drop a bag on an open one), then a + square that buys
-- the next one. Hidden where the bank has no bag slots.
-- ============================================================================

local STRIP_JOIN_WIN, STRIP_JOIN_STRIP = { TOPLEFT = true }, { BOTTOMLEFT = true, BOTTOMRIGHT = true }

function View:LayoutBagStrip()
  local win = self.win
  local strip = win.bagStrip
  if not strip then return end
  local slotKeys, shownButtons = M.BankBagSlots(), {}
  local cell = CELL * SMALL_SCALE
  -- Where the index-th square of the strip goes (a scaled frame's offsets are in its own scale)
  local function PlaceSquare(square, index)
    square:ClearAllPoints()
    square:SetPoint("TOPLEFT", strip, "TOPLEFT", (STRIP_PAD + (index - 1) * cell) / SMALL_SCALE,
      -STRIP_PAD / SMALL_SCALE)
  end
  for index, slotKey in ipairs(slotKeys) do
    local button = self:Button(BAG_SLOT_AREA, BagAndSlot(slotKey))
    button:SetScale(SMALL_SCALE)
    PlaceSquare(button, index)
    RefreshButton(button)
    button:Show()
    shownButtons[button.key] = true
  end
  for key, button in pairs(self.buttons) do
    if button.area == BAG_SLOT_AREA and not shownButtons[key] then button:Hide() end
  end
  -- Then the buy square, where the next slot would be, while there's one left to buy
  local squareCount = #slotKeys
  local buySlot = win.buySlot
  if buySlot then
    local canBuy = M.CanBuyBankTab()
    buySlot:SetShown(canBuy)
    if canBuy then
      squareCount = squareCount + 1
      PlaceSquare(buySlot, squareCount)
    end
  end
  local hasSquares = squareCount > 0
  local stripHeight = STRIP_PAD * 2 + SLOT_SIZE * SMALL_SCALE
  strip:SetShown(hasSquares)
  if hasSquares then
    strip:SetSize(STRIP_PAD * 2 + squareCount * cell - SLOT_GAP * SMALL_SCALE, stripHeight)
  end
  -- One shape with the window: square corners where the strip sits on it
  UI.WindowBox(win, hasSquares and STRIP_JOIN_WIN or nil)
  UI.WindowBox(strip, STRIP_JOIN_STRIP)
  -- (the strip stays on screen with the window)
  win:SetClampRectInsets(0, 0, hasSquares and stripHeight or 0, 0)
end

