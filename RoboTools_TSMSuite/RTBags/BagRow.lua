-- RT Bags: the windows, part 4 (Window.lua is the first): the free-slots line and the bag row it opens. The line's
-- hover lists every bag's free and total slots; a click opens or shuts a row under it with the bags themselves, to
-- swap: the ones you wear, in the order of the game's own bag bar, the backpack last (the bags window), or the
-- bank's bag slots and the square that buys the next
-- one (the bank window). Both windows work the same way (kitchen T62, N21 / N24 / N25).

local _, ns = ...
local Core, M = ns.Core, ns.RTBags
local UI, Theme = Core.UI, Core.Theme
local Parts = M.windowParts
local View, PaintSlot, AddSlotSquare, AddHintIcon, RefreshButton =
  Parts.View, Parts.PaintSlot, Parts.AddSlotSquare, Parts.AddHintIcon, Parts.RefreshButton
local ShowQuality, CallGlobal = Parts.ShowQuality, Parts.CallGlobal
local SLOT_SIZE, CELL, SMALL_SCALE, PAD, ROW_HEIGHT, BOTTOM_BAND, BOTTOM_EDGE =
  Parts.slotSize, Parts.cell, Parts.smallScale, Parts.pad, Parts.rowHeight, Parts.bottomBand, Parts.bottomEdge
local BAG_SLOT_AREA = Parts.bagSlotArea
local AddColumnLine = Core.Tooltip.AddColumnLine

local SQUARES_HEIGHT = math.ceil(SLOT_SIZE * SMALL_SCALE) -- the row's squares: small, like Keys
local BAG_ROW_ROOM = SQUARES_HEIGHT + Theme.SIZE.pad -- what the open row adds to the window's height
local IN_COMBAT = "Bags can't be swapped in combat."

-- ============================================================================
-- The free-slots line (bottom left)
-- ============================================================================

-- "4 / 16": free, then how many there are
local function SlotsText(free, size)
  return ("%d / %d"):format(free, size)
end

-- Every bag's free and total slots, then the total, laid out like the gold hover. The bags window adds one line for
-- the whole bank while you're at the bank; the bank window lists the bank's own bags.
local function AddSlotLines(tooltip, view)
  tooltip:AddLine("Free slots", Theme.Color("accent"))
  local rows, free, size = M.SlotCounts(view.key)
  for _, row in ipairs(rows) do AddColumnLine(tooltip, row.name, SlotsText(row.free, row.size)) end
  if not view.spec.bank and M.atBank then
    local _, bankFree, bankSize = M.SlotCounts("bank")
    AddColumnLine(tooltip, "Bank", SlotsText(bankFree, bankSize))
    free, size = free + bankFree, size + bankSize
  end
  AddColumnLine(tooltip, "Total", SlotsText(free, size), "accent")
end

-- The line's text sits on a button as wide as it is: hover for the table, click for the bag row
function View:CreateFreeSlots()
  local win, view = self.win, self
  local foot = win.foot
  local tile = CreateFrame("Button", nil, foot)
  win.freeTile = tile
  win.free = Theme.Text(tile:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
  win.free:SetPoint("LEFT", foot, "LEFT", 0, 0)
  tile:SetPoint("TOPLEFT", foot, "TOPLEFT", -Theme.SIZE.gap, 0)
  tile:SetPoint("BOTTOMRIGHT", win.free, "RIGHT", Theme.SIZE.gap, -ROW_HEIGHT / 2)
  UI.AddWindowMouse(tile, M) -- (part of the window's bottom row: a right-click puts a held item back)
  UI.HoverFill(tile)
  tile:HookScript("OnEnter", function(hovered) UI.SetHover(hovered, view:HasBagRow()) end)
  tile:HookScript("OnLeave", function(hovered) UI.SetHover(hovered, false) end)
  tile:SetScript("OnClick", Core.Guard(M, "opening the bag row", function() view:ToggleBagRow() end))
  UI.AddDevInfo(tile, "button", M, function()
    return { { "Bag row open", tostring(view:BagRowRoom() > 0) } }
  end, "Free slots")
  UI.AddTip(tile, { kind = "preview", module = M, context = "showing your free bag slots",
    lines = function(tooltip) AddSlotLines(tooltip, view) end,
    hint = function()
      if not view:HasBagRow() then return nil end
      return ("Click to %s your %s."):format(view.bagRowOpen and "hide" or "show",
        view.spec.bank and "bank bags" or "bags")
    end })
end

-- ============================================================================
-- Opening and shutting the row
-- ============================================================================

-- Whether this window has bags to show in a row (a bank whose tabs are real tabs has none)
function View:HasBagRow()
  if not self.spec.bank then return #M.EquippedBags() > 0 end
  return #M.BankBagSlots() > 0 or (self.win.buySlot ~= nil and M.CanBuyBankTab())
end

-- The height the row takes at the bottom of the window (0 while it's shut)
function View:BagRowRoom()
  return self.bagRowOpen and self:HasBagRow() and BAG_ROW_ROOM or 0
end

-- The free-slots line's click: the window grows down by the row, or shrinks back, so the boxes and the line under the
-- mouse keep their place. It stays as it is through closing the window, until the next login. Not in combat: the
-- window can't change size then, and the game swaps no bags. Low on the screen the game pushes the taller window up;
-- shutting the row puts its top back (topBeforeRow, forgotten when the window is moved or placed again).
function View:ToggleBagRow()
  if not self:HasBagRow() then return end
  if InCombatLockdown and InCombatLockdown() then
    M:Print(IN_COMBAT)
    return
  end
  local win, savedSize = self.win, self:SavedSize()
  local height = (tonumber(win:GetHeight()) or 0) - self:BagRowRoom()
  self.bagRowOpen = not self.bagRowOpen
  if self.bagRowOpen then
    self.topBeforeRow = win:GetTop()
    self:KeepTop()
  else
    -- (a window as tall as the screen had no room to grow by the whole row: back to the height it was left at)
    if savedSize then height = math.max(height, savedSize.height) end
    self:KeepTop(self.topBeforeRow)
    self.topBeforeRow = nil
  end
  win:SetHeight(self:HeightWithRow(height))
  self:LayoutBagRow()
end

-- The row's own frame, at the very bottom, under the free-slots line (View:LayoutBagRow fills and shows it, and
-- lifts the line's row over it)
function View:CreateBagRow()
  local win = self.win
  local row = CreateFrame("Frame", nil, win)
  row:SetPoint("BOTTOMLEFT", win, "BOTTOMLEFT", PAD, BOTTOM_EDGE)
  row:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", -PAD, BOTTOM_EDGE)
  row:SetHeight(SQUARES_HEIGHT)
  row:Hide()
  win.bagRow = row
  self.equippedSquares = {} -- [bag] = its square (the bags window)
  if self.spec.bank then self:CreateBuySlot() end
end

-- Puts a square at the index-th spot of the row (a scaled frame's offsets are in its own scale)
local function PlaceSquare(square, row, index)
  square:ClearAllPoints()
  square:SetPoint("TOPLEFT", row, "TOPLEFT", (index - 1) * CELL, 0)
end

-- Draws the row, or puts it away: the free-slots line's row sits right above it, and the boxes end above that
function View:LayoutBagRow()
  local win = self.win
  local room = self:BagRowRoom()
  win.foot:SetPoint("BOTTOMLEFT", win, "BOTTOMLEFT", PAD, BOTTOM_EDGE + room)
  win.foot:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", -PAD, BOTTOM_EDGE + room)
  win.scroll:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", -PAD, BOTTOM_BAND + room)
  win.bagRow:SetShown(room > 0)
  if room == 0 then return end
  if self.spec.bank then self:LayoutBankBags() else self:LayoutEquippedBags() end
end

-- The row again, when only the bags in it changed (one was picked up, put down or swapped)
function View:RefreshBagRow()
  if self:IsOpen() and self:BagRowRoom() > 0 then self:LayoutBagRow() end
end

-- ============================================================================
-- The bags you wear (the bags window): one square per bag slot, the reagent bag's too, and the backpack
-- ============================================================================

-- Shows what's in a bag slot: the bag with its quality border, grey while you hold it; an open slot has a faint bag
local function RefreshEquippedSquare(square)
  if square.bag == M.BACKPACK then -- (always there, never swapped)
    if square.icon then square.icon:SetTexture(M.BACKPACK_ICON) end
    square.rtBagIcon:Hide()
    return
  end
  local held = M.EquippedBag(square.bag)
  square.rtEmpty = held == nil
  if square.icon then square.icon:SetTexture(held and held.icon or nil) end
  square.rtBagIcon:SetShown(held == nil)
  CallGlobal("SetItemButtonDesaturated", square, held ~= nil and held.isLocked)
  ShowQuality(square, held and held.quality, held and held.itemID)
end

-- A square's handler for a click, a drag off or a drop (moveBag: the module's part of it), refused in combat
local function SwapScript(moveBag)
  return Core.Guard(M, "swapping a bag", function(square)
    if InCombatLockdown and InCombatLockdown() then
      M:Print(IN_COMBAT)
      return
    end
    moveBag(square.bag)
  end)
end

local function SquareTitle(square)
  if square.bag == M.BACKPACK then return "Backpack" end
  if not square.rtEmpty then return nil end
  return Core.Bags.IsReagentBag(square.bag) and "Reagent bag slot" or "Bag slot"
end

local function EmptySlotText(square)
  if not square.rtEmpty then return nil end
  return ("Drop a %s here to add its slots to your bags."):format(
    Core.Bags.IsReagentBag(square.bag) and "reagent bag" or "bag")
end

function View:EquippedSquare(bag)
  local square = self.equippedSquares[bag]
  if square then return square end
  square = CreateFrame("ItemButton", nil, self.win.bagRow)
  square.bag = bag
  square:SetSize(SLOT_SIZE, SLOT_SIZE)
  square:SetScale(SMALL_SCALE)
  if type(square.NormalTexture) == "table" then square.NormalTexture:SetAlpha(0) end -- (our square is its frame)
  AddSlotSquare(square)
  square.rtBagIcon = AddHintIcon(square)
  square.rtBagIcon:SetTexture(M.BAG_ICON)
  square:RegisterForClicks("LeftButtonUp")
  square:RegisterForDrag("LeftButton")
  square:SetScript("OnClick", SwapScript(M.ClickBag))
  square:SetScript("OnDragStart", SwapScript(M.PickUpBag))
  square:SetScript("OnReceiveDrag", SwapScript(M.DropOnBag))
  UI.AddDevInfo(square, "bag slot", M, function(hovered)
    return { { "Bag", hovered.bag }, { "Inventory slot", tostring(M.BagInventorySlot(hovered.bag)) } }
  end)
  -- (a bag shows the game's own item tip; an open slot says what it's for, which is help)
  UI.AddTip(square, { kind = "item", module = M, context = "showing a bag you wear",
    data = function(hovered) return not hovered.rtEmpty end,
    title = SquareTitle, text = EmptySlotText, lines = function(tooltip, hovered)
      local inventorySlot = not hovered.rtEmpty and M.BagInventorySlot(hovered.bag) -- (the backpack has none)
      if inventorySlot then tooltip:SetInventoryItem("player", inventorySlot) end
    end })
  self.equippedSquares[bag] = square
  return square
end

function View:LayoutEquippedBags()
  for index, bag in ipairs(M.BagBarOrder()) do
    local square = self:EquippedSquare(bag)
    PlaceSquare(square, self.win.bagRow, index)
    RefreshEquippedSquare(square)
    square:Show()
  end
end

-- ============================================================================
-- The bank's bag slots (WoW Forever): the game's own item buttons on the bank's bag container, so a drop and a drag off
-- are the game's, then a + square that buys the next slot
-- ============================================================================

function View:LayoutBankBags()
  local row = self.win.bagRow
  local slotKeys, shownButtons = M.BankBagSlots(), {}
  for index, slotKey in ipairs(slotKeys) do
    local button = self:Button(BAG_SLOT_AREA, M.BagAndSlot(slotKey))
    button:SetScale(SMALL_SCALE)
    PlaceSquare(button, row, index)
    RefreshButton(button)
    button:Show()
    shownButtons[button.key] = true
  end
  for key, button in pairs(self.buttons) do
    if button.area == BAG_SLOT_AREA and not shownButtons[key] then button:Hide() end
  end
  -- Then the buy square, where the next slot would be, while there's one left to buy
  local buySlot = self.win.buySlot
  if buySlot then
    buySlot:SetShown(M.CanBuyBankTab())
    PlaceSquare(buySlot, row, #slotKeys + 1)
  end
end

-- The buy square looks like the next slot, a greyed bag with a + on it. Only where bank tabs are bag slots (elsewhere
-- the top row has a Buy tab button, View:CreateBuyButton).
function View:CreateBuySlot()
  local bankType, row = M.BankType(), self.win.bagRow
  if not (bankType and Core.Bags.BankTabsAreBags()) then return end
  -- (pcall: a client without Blizzard's purchase template just gets no square)
  local ok, buySlot = pcall(CreateFrame, "Button", nil, row, Parts.purchaseTemplate)
  if not ok or not buySlot then return end
  buySlot:SetAttribute("overrideBankType", bankType) -- (tells Blizzard's script which bank to buy for)
  buySlot:SetSize(SLOT_SIZE, SLOT_SIZE)
  buySlot:SetScale(SMALL_SCALE)
  AddSlotSquare(buySlot)
  buySlot.icon = AddHintIcon(buySlot)
  buySlot.icon:SetTexture(M.BAG_ICON)
  buySlot.icon:Show()
  buySlot.plus = Theme.Text(buySlot:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge"), "action")
  buySlot.plus:SetPoint("CENTER", 0, 0)
  -- (a full-size +, though the square is small)
  if buySlot.plus.SetTextScale then buySlot.plus:SetTextScale(1 / SMALL_SCALE) end
  buySlot.plus:SetText("+")
  buySlot:HookScript("OnEnter", function(hovered) hovered.plus:SetTextColor(Theme.Color("text")) end)
  buySlot:HookScript("OnLeave", function(hovered) Theme.Text(hovered.plus, "action") end)
  Parts.AddBuyTip(buySlot, "Buy a bank bag slot")
  buySlot:Hide()
  self.win.buySlot = buySlot
end

-- The row's own squares in the theme's colors again (the theme changed)
function View:PaintBagRow()
  for _, square in pairs(self.equippedSquares) do PaintSlot(square) end
  if self.win.buySlot then PaintSlot(self.win.buySlot) end
end
