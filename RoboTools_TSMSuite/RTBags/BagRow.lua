-- RT Bags: the free-slots line, and the row of bags a click on it opens, to swap them or buy a bank slot

local _, ns = ...
local Core, M = ns.Core, ns.RTBags
local UI, Theme = Core.UI, Core.Theme
local windowParts = M.windowParts
local View, PaintSlot, AddSlotSquare, AddHintIcon, RefreshButton =
  windowParts.View, windowParts.PaintSlot, windowParts.AddSlotSquare, windowParts.AddHintIcon, windowParts.RefreshButton
local ShowQuality, CallGlobal = windowParts.ShowQuality, windowParts.CallGlobal
local SLOT_SIZE, CELL, SMALL_SCALE, PAD, ROW_HEIGHT, BOTTOM_BAND, BOTTOM_EDGE =
  windowParts.slotSize,
  windowParts.cell,
  windowParts.smallScale,
  windowParts.pad,
  windowParts.rowHeight,
  windowParts.bottomBand,
  windowParts.bottomEdge
local BAG_SLOT_AREA = windowParts.bagSlotArea
local AddColumnLine = Core.Tooltip.AddColumnLine

local SQUARES_HEIGHT = math.ceil(SLOT_SIZE * SMALL_SCALE) -- small, like Keys
local BAG_ROW_ROOM = SQUARES_HEIGHT + Theme.SIZE.pad -- what the open row adds to the window's height
local IN_COMBAT = "Bags can't be swapped in combat."

--- The free-slots line (bottom left)

--- Write "4 / 16": the free slots, then all of them
local function GetSlotsText(free, size)
  return ("%d / %d"):format(free, size)
end

--- List every bag's free and total slots. At the bank, the bags window adds one line for the whole bank
local function AddSlotLines(tooltip, view)
  tooltip:AddLine("Free slots", Theme.GetColor("accent"))
  local rows, free, size = M.CountSlots(view.key)
  for _, row in ipairs(rows) do
    AddColumnLine(tooltip, row.name, GetSlotsText(row.free, row.size))
  end

  if not view.spec.bank and M.isAtBank then
    local _, bankFree, bankSize = M.CountSlots("bank")
    AddColumnLine(tooltip, "Bank", GetSlotsText(bankFree, bankSize))
    free, size = free + bankFree, size + bankSize
  end

  AddColumnLine(tooltip, "Total", GetSlotsText(free, size), "accent")
end

--- Give the free-slots line its hover table, and what a click does
local function AddFreeSlotsTip(tile, view)
  UI.AddTip(tile, {
    kind = "preview",
    module = M,
    context = "showing your free bag slots",
    lines = function(tooltip) AddSlotLines(tooltip, view) end,
    hint = function()
      if not view:HasBagRow() then
        return nil
      end

      return ("Click to %s your %s."):format(
        view.isBagRowOpen and "hide" or "show",
        view.spec.bank and "bank bags" or "bags"
      )
    end,
  })
end

--- Make the free-slots line: hover for the table, click for the bag row
function View:CreateFreeSlots()
  local window, view = self.window, self
  local foot = window.foot
  local tile = CreateFrame("Button", nil, foot)
  window.freeTile = tile
  window.free = Theme.StyleText(tile:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
  window.free:SetPoint("LEFT", foot, "LEFT", 0, 0)

  tile:SetPoint("TOPLEFT", foot, "TOPLEFT", -Theme.SIZE.gap, 0)
  tile:SetPoint("BOTTOMRIGHT", window.free, "RIGHT", Theme.SIZE.gap, -ROW_HEIGHT / 2)

  UI.AddWindowMouse(tile, M) -- a right-click puts a held item back
  UI.AddHoverFill(tile)
  tile:HookScript("OnEnter", function(hoveredTile)
    UI.SetHover(hoveredTile, view:HasBagRow())
  end)

  tile:HookScript("OnLeave", function(hoveredTile)
    UI.SetHover(hoveredTile, false)
  end)

  tile:SetScript(
    "OnClick",
    Core.Guard(M, "opening the bag row", function() view:ToggleBagRow() end)
  )

  UI.AddDevInfo(tile, "button", M, function()
    return { { "Bag row open", tostring(view:GetBagRowRoom() > 0) } }
  end, "Free slots")

  AddFreeSlotsTip(tile, view)
end

--- Opening and shutting the row

--- Check whether this window has bags to show in a row. A bank with real tabs has none
function View:HasBagRow()
  if not self.spec.bank then
    return #M.GetBagSlotIDs() > 0
  end
  return #M.GetBankBagSlots() > 0 or (self.window.buySlot ~= nil and M.CanBuyBankTab())
end

--- Get the height the row takes, 0 while it's shut
function View:GetBagRowRoom()
  return self.isBagRowOpen and self:HasBagRow() and BAG_ROW_ROOM or 0
end

--- Open or shut the row. The window grows down by it, so the boxes and the line under the mouse stay put
function View:ToggleBagRow()
  if not self:HasBagRow() then
    return
  end

  -- The window can't change size in combat, and the game swaps no bags then
  if InCombatLockdown and InCombatLockdown() then
    M:Print(IN_COMBAT)
    return
  end

  local window, savedSize = self.window, self:GetSavedSize()
  local height = (tonumber(window:GetHeight()) or 0) - self:GetBagRowRoom()
  self.isBagRowOpen = not self.isBagRowOpen
  if self.isBagRowOpen then
    self.topBeforeRow = window:GetTop()
    self:KeepTop()
  else
    -- A window as tall as the screen couldn't grow by the whole row: back to the height it was left at
    if savedSize then
      height = math.max(height, savedSize.height)
    end

    -- Low on the screen, the game pushed the taller window up, so its top goes back too
    self:KeepTop(self.topBeforeRow)
    self.topBeforeRow = nil
  end

  window:SetHeight(self:CalculateHeightWithBagRow(height))
  self:LayoutBagRow()
end

--- Make the row's own frame, at the very bottom of the window
function View:CreateBagRow()
  local window = self.window
  local row = CreateFrame("Frame", nil, window)
  row:SetPoint("BOTTOMLEFT", window, "BOTTOMLEFT", PAD, BOTTOM_EDGE)
  row:SetPoint("BOTTOMRIGHT", window, "BOTTOMRIGHT", -PAD, BOTTOM_EDGE)
  row:SetHeight(SQUARES_HEIGHT)
  row:Hide()
  window.bagRow = row
  self.equippedSquares = {} -- [bag] = its square, in the bags window
  if self.spec.bank then
    self:CreateBuySlot()
  end
end

--- Put a square at its spot in the row. A scaled frame's offsets are in its own scale
local function PlaceSquare(square, row, index)
  square:ClearAllPoints()
  square:SetPoint("TOPLEFT", row, "TOPLEFT", (index - 1) * CELL, 0)
end

--- Draw the row, or put it away, and end the line and the boxes right above it
function View:LayoutBagRow()
  local window = self.window
  local room = self:GetBagRowRoom()
  window.foot:SetPoint("BOTTOMLEFT", window, "BOTTOMLEFT", PAD, BOTTOM_EDGE + room)
  window.foot:SetPoint("BOTTOMRIGHT", window, "BOTTOMRIGHT", -PAD, BOTTOM_EDGE + room)
  window.scroll:SetPoint("BOTTOMRIGHT", window, "BOTTOMRIGHT", -PAD, BOTTOM_BAND + room)
  window.bagRow:SetShown(room > 0)
  if room == 0 then
    return
  end

  if self.spec.bank then
    self:LayoutBankBags()
  else
    self:LayoutEquippedBags()
  end
end

--- Draw the row again after a bag in it was picked up, put down or swapped
function View:RefreshBagRow()
  if self:IsOpen() and self:GetBagRowRoom() > 0 then
    self:LayoutBagRow()
  end
end

--- The bags you wear

--- Show the bag in a slot: grey while you hold it, a faint bag when it's empty
local function RefreshEquippedSquare(square)
  if square.bag == M.BACKPACK then -- always there, never swapped
    if square.icon then
      square.icon:SetTexture(M.BACKPACK_ICON)
    end

    square.rtBagIcon:Hide()
    return
  end

  local equippedBag = M.GetEquippedBag(square.bag)
  square.rtEmpty = equippedBag == nil
  if square.icon then
    local icon
    if equippedBag then
      icon = equippedBag.icon
    end

    square.icon:SetTexture(icon)
  end

  square.rtBagIcon:SetShown(equippedBag == nil)
  CallGlobal("SetItemButtonDesaturated", square, equippedBag ~= nil and equippedBag.isLocked)
  ShowQuality(square, equippedBag and equippedBag.quality, equippedBag and equippedBag.itemID)
end

--- Make a square's handler for a click, a drag off or a drop, refused in combat
local function CreateSwapScript(moveBag)
  return Core.Guard(M, "swapping a bag", function(square)
    if InCombatLockdown and InCombatLockdown() then
      M:Print(IN_COMBAT)
      return
    end
    moveBag(square.bag)
  end)
end

--- Get the title of an empty slot's tip, or the backpack's. A bag in a slot has the game's own tip
local function GetSquareTitle(square)
  if square.bag == M.BACKPACK then
    return "Backpack"
  end

  if not square.rtEmpty then
    return nil
  end

  return Core.Bags.IsReagentBag(square.bag) and "Reagent bag slot" or "Bag slot"
end

--- Say what an empty slot takes
local function GetEmptySlotText(square)
  if not square.rtEmpty then
    return nil
  end

  return ("Drop a %s here to add its slots to your bags."):format(
    Core.Bags.IsReagentBag(square.bag) and "reagent bag" or "bag"
  )
end

--- Add a square's tip. An empty slot's is help, a bag's is data
local function AddSquareTip(square)
  UI.AddTip(square, {
    kind = "item",
    module = M,
    context = "showing a bag you wear",
    data = function(hoveredSquare) return not hoveredSquare.rtEmpty end,
    title = GetSquareTitle,
    text = GetEmptySlotText,
    lines = function(tooltip, hoveredSquare)
      -- The backpack has no slot
      local inventorySlot = not hoveredSquare.rtEmpty and M.GetBagInventorySlot(hoveredSquare.bag)
      if inventorySlot then
        tooltip:SetInventoryItem("player", inventorySlot)
      end
    end,
  })
end

--- Make the square of a bag slot you wear, which a click or a drag swaps
local function CreateEquippedSquare(parent, bag)
  local square = CreateFrame("ItemButton", nil, parent)
  square.bag = bag
  square:SetSize(SLOT_SIZE, SLOT_SIZE)
  square:SetScale(SMALL_SCALE)
  -- Our square is its frame
  if type(square.NormalTexture) == "table" then
    square.NormalTexture:SetAlpha(0)
  end

  AddSlotSquare(square)
  square.rtBagIcon = AddHintIcon(square)
  square.rtBagIcon:SetTexture(M.BAG_ICON)
  square:RegisterForClicks("LeftButtonUp")
  square:RegisterForDrag("LeftButton")
  square:SetScript("OnClick", CreateSwapScript(M.ClickBag))
  square:SetScript("OnDragStart", CreateSwapScript(M.PickUpBag))
  square:SetScript("OnReceiveDrag", CreateSwapScript(M.DropOnBag))
  UI.AddDevInfo(square, "bag slot", M, function(hoveredSquare)
    return { { "Bag", hoveredSquare.bag }, { "Inventory slot", tostring(M.GetBagInventorySlot(hoveredSquare.bag)) } }
  end)

  AddSquareTip(square)
  return square
end

--- Get a bag slot's square, made the first time it's needed
function View:GetEquippedSquare(bag)
  local square = self.equippedSquares[bag]
  if not square then
    square = CreateEquippedSquare(self.window.bagRow, bag)
    self.equippedSquares[bag] = square
  end

  return square
end

--- Show the bags you wear, in the order of the game's bag bar
function View:LayoutEquippedBags()
  for index, bag in ipairs(M.GetBagBarOrder()) do
    local square = self:GetEquippedSquare(bag)
    PlaceSquare(square, self.window.bagRow, index)
    RefreshEquippedSquare(square)
    square:Show()
  end
end

--- The bank's bag slots: the game's own item buttons, so a drop and a drag off are the game's

--- Show the bank's bag slots you bought, and the square that buys the next
function View:LayoutBankBags()
  local row = self.window.bagRow
  local slotKeys, shownButtons = M.GetBankBagSlots(), {}
  for index, slotKey in ipairs(slotKeys) do
    local button = self:GetButton(BAG_SLOT_AREA, M.SplitSlotKey(slotKey))
    button:SetScale(SMALL_SCALE)
    PlaceSquare(button, row, index)
    RefreshButton(button)
    button:Show()
    shownButtons[button.key] = true
  end

  for key, button in pairs(self.buttons) do
    if button.area == BAG_SLOT_AREA and not shownButtons[key] then
      button:Hide()
    end
  end

  -- Then the buy square, where the next slot would be
  local buySlot = self.window.buySlot
  if buySlot then
    buySlot:SetShown(M.CanBuyBankTab())
    PlaceSquare(buySlot, row, #slotKeys + 1)
  end
end

--- Make the square that buys the next bag slot. Where bank tabs are real tabs, the Buy tab button does it
function View:CreateBuySlot()
  local bankType, row = M.GetBankType(), self.window.bagRow
  if not (bankType and Core.Bags.AreBankTabsBags()) then
    return
  end

  -- pcall: a client without Blizzard's purchase template just gets no square
  local ok, buySlot = pcall(CreateFrame, "Button", nil, row, windowParts.purchaseTemplate)
  if not ok or not buySlot then
    return
  end

  buySlot:SetAttribute("overrideBankType", bankType) -- tells Blizzard's script which bank to buy for
  buySlot:SetSize(SLOT_SIZE, SLOT_SIZE)
  buySlot:SetScale(SMALL_SCALE)

  AddSlotSquare(buySlot)
  buySlot.icon = AddHintIcon(buySlot)
  buySlot.icon:SetTexture(M.BAG_ICON)
  buySlot.icon:Show()

  buySlot.plus = Theme.StyleText(buySlot:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge"), "action")
  buySlot.plus:SetPoint("CENTER", 0, 0)

  -- A full-size +, though the square is small
  if buySlot.plus.SetTextScale then
    buySlot.plus:SetTextScale(1 / SMALL_SCALE)
  end

  buySlot.plus:SetText("+")
  buySlot:HookScript("OnEnter", function(hoveredSquare)
    hoveredSquare.plus:SetTextColor(Theme.GetColor("text"))
  end)

  buySlot:HookScript("OnLeave", function(hoveredSquare)
    Theme.StyleText(hoveredSquare.plus, "action")
  end)

  windowParts.AddBuyTip(buySlot, "Buy a bank bag slot")
  buySlot:Hide()
  self.window.buySlot = buySlot
end

--- Paint the row's own squares again after a theme change
function View:PaintBagRow()
  for _, square in pairs(self.equippedSquares) do PaintSlot(square) end
  if self.window.buySlot then
    PaintSlot(self.window.buySlot)
  end
end
