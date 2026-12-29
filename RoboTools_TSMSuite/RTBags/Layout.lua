-- RT Bags: the layout of the boxes and their squares

local _, ns = ...
local Core, M = ns.Core, ns.RTBags
local UI, Theme = Core.UI, Core.Theme
local Parts = M.windowParts
local View, PaintSlot, AddSlotSquare, RefreshButton =
  Parts.View, Parts.PaintSlot, Parts.AddSlotSquare, Parts.RefreshButton
local SLOT_SIZE, SLOT_GAP, CELL, SMALL_SCALE = Parts.slotSize, Parts.slotGap, Parts.cell, Parts.smallScale
local HEADER_HEIGHT, SECTION_GAP, UNIT_PAD, UNIT_GAP =
  Parts.headerHeight, Parts.sectionGap, Parts.unitPad, Parts.unitGap
local HEADER_INDENT, HEADING_GAP = Parts.headerIndent, Parts.headingGap
local DARK_ALPHA, BAG_SLOT_AREA = Parts.darkAlpha, Parts.bagSlotArea
local SplitSlotKey = M.SplitSlotKey

--- The layout: every square sits on one shared column grid, and every box on lines of its own

--- Get a section's header, made the first time: an arrow and the name, and a click folds it
function View:GetHeader(index)
  local header = self.headers[index]
  if not header then
    header = CreateFrame("Button", nil, self.window.child)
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
        if not clickedHeader.foldKey then
          return
        end

        M.ToggleCollapsed(clickedHeader.foldKey, view.key)
        -- Folding a box sizes the window to what's showing, but not in combat, nor over a size the player dragged it to
        local sizesItself = not clickedHeader.inBox
          and not (InCombatLockdown and InCombatLockdown())
          and not view:GetSavedSize()
        view:Refresh(false, sizesItself)

        -- The bags window's folds are every group tree's too
        if view.key == "bags" then
          UI.TellFoldsChanged()
        end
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
    self.headers[index] = header
  end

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

--- Get the room a folded section had when last drawn open, and hold on to it so nothing below jumps
function View:GetHeldRoom(key)
  self.heldFolds = self.heldFolds or {}
  local heldRoom = self.heldFolds[key] or (self.openSizes and self.openSizes[key])
  self.heldFolds[key] = heldRoom
  return heldRoom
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
    local rtDefault = M.IsDefaultBox(unit.key)
    -- The tag says "(RT)", so the name drops its own
    local unitLabel = rtDefault and UI.GetTaggedName(unit.label) or unit.label
    if unit.all then
      blocks[#blocks + 1] = {
        label = unitLabel,
        keys = isFolded and {} or self:GetAllKeys(),
        area = "all",
        unit = unit,
        folded = isFolded,
        rtDefault = rtDefault,
        foldKey = unit.key,
      }
    else
      local squareCount = 0 -- counts the squares kept for items that left too
      for _, sectionKey in ipairs(unit.parts) do
        squareCount = squareCount + #order[sectionKey]
      end

      if squareCount > 0 then
        if isFolded then
          blocks[#blocks + 1] = {
            label = unitLabel,
            keys = {},
            unit = unit,
            folded = true,
            rtDefault = rtDefault,
            foldKey = unit.key,
          }
        else
          -- A folded subgroup with no items of its own keeps its label while it hides one that has some
          local shownSections, hides = {}, {}
          for _, sectionKey in ipairs(unit.parts) do
            local path = #order[sectionKey] > 0 and M.sectionByKey[sectionKey].path
            local over = path and M.FindFoldedGroupAbove(path, self.key)
            if over then
              hides[over] = true
            end
          end

          for _, sectionKey in ipairs(unit.parts) do
            if #order[sectionKey] > 0 or hides[sectionKey] then
              shownSections[#shownSections + 1] = M.sectionByKey[sectionKey]
            end
          end

          -- A box showing just one section of the same name is drawn as that section, not the name twice
          local asBox = unit.container
            and not (#shownSections == 1 and shownSections[1].label:lower() == unit.label:lower())
          if asBox then
            blocks[#blocks + 1] = {
              label = unitLabel,
              keys = {},
              unit = unit,
              heading = true,
              rtDefault = rtDefault,
              foldKey = unit.key,
            }
          end

          for index, section in ipairs(shownSections) do
            local isTagged = rtDefault and not asBox
            local label = isTagged and UI.GetTaggedName(section.label) or section.label
            -- A subgroup or a Suggest part folds on its own, and the box's own items fold with the box
            local isOwn = section.depth == 1 or section.key == unit.key
            local foldKey = (not asBox and unit.key) or (not isOwn and section.key) or nil
            if asBox and section.path and M.FindFoldedGroupAbove(section.path, self.key) then
              -- Inside a folded subgroup nothing shows, but its room may still be held
              local heldRoom = self:GetHeldRoom(section.key)
              if heldRoom then
                blocks[#blocks + 1] = { keys = {}, area = "top", unit = unit, spacer = true, held = heldRoom }
              end
            elseif asBox and foldKey and M.IsCollapsed(foldKey, self.key) then
              blocks[#blocks + 1] = {
                label = label,
                keys = {},
                area = "top",
                unit = unit,
                plain = true,
                folded = true,
                foldKey = foldKey,
                inBox = true,
                held = self:GetHeldRoom(section.key),
              }
            else
              if asBox and foldKey and self.heldFolds then
                -- Open again
                self.heldFolds[section.key] = nil
              end

              -- Right under the box's header, which says this name already. Further down it needs its label
              local bare = asBox and index == 1 and not foldKey and section.label:lower() == unit.label:lower() or nil
              blocks[#blocks + 1] = {
                label = not bare and label or nil,
                keys = order[section.key],
                area = "top",
                unit = unit,
                small = section.small,
                plain = asBox,
                bare = bare,
                rtDefault = isTagged,
                foldKey = foldKey,
                inBox = asBox or nil,
              }
            end
          end
        end
      end
    end
  end

  return blocks
end

local LABEL_CHAR_WIDTH = 6.5 -- for each letter, when the game can't measure the text
local LABEL_ROOM = 16 -- the fold arrow and a little air
local RT_TAG_ROOM = 32 -- the "(RT)" tag and the air before it
local RT_TAG_GAP = 3 -- between a name and its "(RT)" tag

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

  local keptKey = role .. "\001" .. block.label
  local width = labelWidths[keptKey]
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

    labelWidths[keptKey] = width
  end

  return width
end

--- Work out where everything goes at self.columns. Draws nothing, so every window width can be tried
function View:PlanLayout(blocks)
  local columns, gridWidth = self.columns, self.gridWidth
  -- The pen: the next free column, its line's top (down is negative), and the tallest block on that line
  local column, y, lineHeight = 0, 0, 0
  local unit, unitTop = nil, 0 -- the unit being laid out, and where its box starts
  local blockPlaces, boxes = {}, {} -- a place for each block, and { unit, top, bottom } for each unit
  local function NewLine()
    if column > 0 then
      column, y, lineHeight = 0, y - lineHeight - SECTION_GAP, 0
    end
  end

  --- Close the box around the unit that just ended, and move the pen below it
  local function FinishUnit()
    if not unit then
      return
    end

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
    local cell = CELL * scale -- this block's grid step
    -- Room for the whole header, so a short section never cuts its name off
    local labelColumns = math.min(
      columns,
      math.max(
        1,
        math.ceil((self:MeasureLabel(block) + LABEL_ROOM + (block.rtDefault and RT_TAG_ROOM or 0) + SLOT_GAP) / CELL)
      )
    )
    -- perRow: squares in a row. span: columns the block takes on its line
    local perRow, span
    if block.heading then -- a line to itself
      NewLine()
      perRow, span = columns, columns
    elseif block.held then -- the room it had, so nothing after it moves
      perRow, span = labelColumns, math.min(block.held.span, columns)
      if block.held.ownLine then
        NewLine()
      elseif column + span > columns then
        NewLine()
      end
    elseif block.small or block.bare or block.area == "all" then -- lines of their own
      NewLine()
      perRow = block.small and math.max(1, math.floor((gridWidth + SLOT_GAP * scale) / cell)) or columns
      span = columns
    elseif block.folded then -- just the header
      perRow = labelColumns
      span = labelColumns
      if column + span > columns then
        NewLine()
      end
    else
      perRow = math.min(#keys, columns)
      span = math.max(perRow, labelColumns)
      if column + span > columns then
        NewLine()
      end
    end

    blockPlaces[blockIndex] =
      { left = UNIT_PAD + column * CELL, top = y, perRow = perRow, span = span, scale = scale, cell = cell }
    local rows = math.ceil(#keys / perRow)
    if block.heading then -- its sections start right under it
      column, y, lineHeight = 0, y - HEADER_HEIGHT - HEADING_GAP, 0
    else
      local headerRoom = block.bare and 0 or HEADER_HEIGHT
      local blockHeight = rows > 0 and (headerRoom + rows * cell - SLOT_GAP * scale) or headerRoom
      if block.held then
        blockHeight = block.held.height
      end

      blockPlaces[blockIndex].height = blockHeight
      lineHeight = math.max(lineHeight, blockHeight)
      local ownLine = block.small or block.bare or block.area == "all" or (block.held and block.held.ownLine)
      column = ownLine and columns or (column + span)
    end
  end

  FinishUnit()
  return { blocks = blockPlaces, boxes = boxes, height = #boxes > 0 and -(y + UNIT_GAP) or 0 }
end

--- Draw the blocks where View:PlanLayout puts them, and return the content's height
function View:LayoutBlocks(scan, blocks)
  local child, gridWidth = self.window.child, self.gridWidth
  local plan = self:PlanLayout(blocks)
  local shownButtons, holeCount = {}, 0 -- [button key] = true for every button placed
  for boxIndex, plannedBox in ipairs(plan.boxes) do
    local box = self:GetUnitBox(boxIndex)
    box:ClearAllPoints()
    box:SetPoint("TOPLEFT", child, "TOPLEFT", 0, plannedBox.top)
    box:SetSize(self.contentWidth, plannedBox.top - plannedBox.bottom)
    box.unitKey = plannedBox.unit.key
    box:Show()
  end

  local boxCount = #plan.boxes
  -- What each open section inside a box takes up, for View:GetHeldRoom if it folds
  local openSizes = {}
  self.openSizes = openSizes
  for blockIndex, block in ipairs(blocks) do
    local place = plan.blocks[blockIndex]
    local keys, scale, cell, perRow = block.keys, place.scale, place.cell, place.perRow
    local blockLeft, blockTop = place.left, place.top
    local header = self:GetHeader(blockIndex)
    if block.inBox and not block.folded and block.foldKey then
      openSizes[block.foldKey] = { span = place.span, height = place.height, ownLine = block.small or nil }
    end

    header.text:SetText(block.label or "")
    header.foldKey, header.inBox = block.foldKey, block.inBox
    header:EnableMouse(block.foldKey ~= nil)
    header.caret:SetShown(block.foldKey ~= nil)
    header.text:SetPoint("LEFT", header, "LEFT", block.foldKey and HEADER_INDENT or 0, 0)
    Theme.StyleText(header.text, block.plain and "subheader" or "header")
    header:ClearAllPoints()
    header:SetPoint("TOPLEFT", child, "TOPLEFT", blockLeft, blockTop)
    local headerWidth = (block.small or block.heading) and gridWidth or (place.span * CELL - SLOT_GAP)
    header:SetWidth(headerWidth)
    -- "(RT)" goes right after the name, which is cut first
    local textLeft = block.foldKey and HEADER_INDENT or 0
    header.text:SetPoint("RIGHT", header, "RIGHT", block.rtDefault and -RT_TAG_ROOM or -2, 0)
    header.rtTag:ClearAllPoints()
    if block.rtDefault then
      local nameWidth = math.min(self:MeasureLabel(block), math.max(0, headerWidth - textLeft - RT_TAG_ROOM))
      header.rtTag:SetPoint("LEFT", header, "LEFT", textLeft + nameWidth + RT_TAG_GAP, 0)
    end

    header.rtTag:SetShown(block.rtDefault == true)
    UI.SetIcon(header.caret, block.folded and "caretRight" or "caretDown", "textDim")
    header:SetShown(block.label ~= nil) -- held room and bare blocks have none
    local headerRoom = block.bare and 0 or HEADER_HEIGHT
    for squareIndex, key in ipairs(keys) do
      local squareColumn, squareRow = (squareIndex - 1) % perRow, math.floor((squareIndex - 1) / perRow)
      -- A scaled frame's offsets are in its own scale
      local squareLeft = (blockLeft + squareColumn * cell) / scale
      local squareTop = (blockTop - headerRoom - squareRow * cell) / scale
      if M.IsHole(key) then -- a spot kept for an item that left
        holeCount = holeCount + 1
        local hole = self:GetHole(holeCount)
        hole:SetScale(scale)
        hole:ClearAllPoints()
        hole:SetPoint("TOPLEFT", child, "TOPLEFT", squareLeft, squareTop)
        hole:SetAlpha((self.window.searchText or "") ~= "" and DARK_ALPHA or 1)
        hole:Show()
      else
        local item = scan.byKey[key]
        local button = self:GetButton(block.area, SplitSlotKey(key))
        button.rtShownAbove = block.area == "all" and M.IsDimShownAboveOn() and M.IsShownAbove(item, self.key) or false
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
    -- The bag row places its own
    if not shownButtons[key] and button.area ~= BAG_SLOT_AREA then
      button:Hide()
    end
  end

  return plan.height
end
