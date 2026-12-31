-- RT Bags: the window: its rows, size and spot, redrawing, sorting, searching, opening and closing

local _, ns = ...
local Core, M = ns.Core, ns.RTBags
local UI, Theme = Core.UI, Core.Theme
local windowParts = M.windowParts
local View, PaintSlot, SetNewGlow, FillGoldTooltip =
  windowParts.View, windowParts.PaintSlot, windowParts.SetNewGlow, windowParts.FillGoldTooltip
local GetMoneyText, GetOwnMoneyText = M.GetMoneyText, M.GetOwnMoneyText
local CELL, PAD, ROW_HEIGHT = windowParts.cell, windowParts.pad, windowParts.rowHeight
local BOTTOM_EDGE, SEARCH_TOP, TOP_BAND, BOTTOM_BAND =
  windowParts.bottomEdge, windowParts.searchTop, windowParts.topBand, windowParts.bottomBand
local BUY_WIDTH, SORT_WIDTH, GROUPS_WIDTH, GROUPS_ARROW_EDGE, GROUPS_LABEL_LIFT =
  windowParts.buyWidth,
  windowParts.sortWidth,
  windowParts.groupsWidth,
  windowParts.groupsArrowEdge,
  windowParts.groupsLabelLift
local DOCK_NAME, START_HEIGHT, MIN_HEIGHT = windowParts.dockName, windowParts.startHeight, windowParts.minHeight
local MAX_SCREEN_SHARE, FALLBACK_SCREEN_HEIGHT, FALLBACK_MAX_HEIGHT =
  windowParts.maxScreenShare, windowParts.fallbackScreenHeight, windowParts.fallbackMaxHeight
local SORTING_ALPHA, RESIZE_MIN_COLUMNS, WIDTH_BASE =
  windowParts.sortingAlpha, windowParts.resizeMinColumns, windowParts.widthBase

-- The top row's tips
local GROUPS_OPEN_TIP, GROUPS_CLOSE_TIP = "Open Group Picker", "Close Group Picker"
local SORT_TIP = "Click to sort your %s."
local SORT_TIDY_TIP = "Also tidies your real WoW %s."
-- Why a Sort didn't start, or stopped before the bags were tidy (M.StartTidy)
local SORT_SAID = {
  holding = "Put down what you're holding, then sort.",
  locked = "Sort stopped: an item stayed locked. Press Sort again.",
  cursor = "Sort stopped: you picked something up. Press Sort again.",
  passes = "Sort stopped early. Press Sort again to finish.",
  combat = "Can't sort in combat. Press Sort after the fight.",
  blocked = "Sort stopped: the game blocked it. Press Sort to try again.",
}
-- Blizzard's own secure script, which asks and buys
local PURCHASE_TEMPLATE = "BankPanelPurchaseButtonScriptTemplate"

--- Refresh

--- Write the free slots: "12 free", plus the reagent bag's, dim
local function GetFreeSlotsText(scan)
  local text = ("%d free"):format(scan.free)
  if scan.reagentFree > 0 then
    text = text .. ("  %s+%d reagent|r"):format(Theme.GetCode("textDim"), scan.reagentFree)
  end
  return text
end

--- Show the Buy tab and Groups buttons while there's a use for them, and fit the search box in between
function View:RefreshTopRow()
  local window = self.window
  local buyButton = window.buy
  local canBuy = buyButton ~= nil and M.CanBuyBankTab()
  if buyButton then
    buyButton:SetShown(canBuy)
  end

  local hasGroupPanel = window.groups ~= nil and UI.groupPanel ~= nil
  if window.groups then
    window.groups:SetShown(hasGroupPanel)
  end

  window.search:ClearAllPoints()
  if hasGroupPanel then
    window.search:SetPoint("TOPLEFT", window.groups, "TOPRIGHT", Theme.SIZE.gap, 0)
  else
    window.search:SetPoint("TOPLEFT", window, "TOPLEFT", PAD, -SEARCH_TOP)
  end

  local rightNeighbor = window.sort
  if canBuy then
    rightNeighbor = buyButton
  end

  window.search:SetPoint("RIGHT", rightNeighbor, "LEFT", -Theme.SIZE.gap, 0)
end

--- Get the screen's height, or nil when the game doesn't say
local function GetScreenHeight()
  local screenHeight
  if UIParent and UIParent.GetHeight then
    screenHeight = UIParent:GetHeight()
  end

  screenHeight = screenHeight or FALLBACK_SCREEN_HEIGHT
  if type(screenHeight) == "number" then
    return screenHeight
  end

  return nil
end

--- Get the tallest a window that sizes itself gets. Past that, its boxes scroll
local function GetMaxHeight()
  local screenHeight = GetScreenHeight()
  if screenHeight then
    return screenHeight * MAX_SCREEN_SHARE
  end

  return FALLBACK_MAX_HEIGHT
end

--- Check whether the groups sidebar is open
local function IsGroupPanelOpen()
  local groupPanel = UI.groupPanel
  return groupPanel and groupPanel.isOpen and groupPanel.isOpen() and true or false
end

--- Get the least height the window can have: at least the open groups sidebar's, as far as the screen allows
function View:GetLeastHeight()
  local groupPanel, ownLeast = UI.groupPanel, MIN_HEIGHT + self:GetBagRowRoom()
  if self.spec.bank or not (groupPanel and groupPanel.minHeight and IsGroupPanelOpen()) then
    return ownLeast
  end
  return math.max(math.min(groupPanel.minHeight, GetMaxHeight()), ownLeast)
end

--- Calculate a height with the open bag row in it, but never past the screen or under the least height
function View:CalculateHeightWithBagRow(height)
  local heightWithRow = height + self:GetBagRowRoom()
  return math.max(math.min(heightWithRow, GetScreenHeight() or heightWithRow), self:GetLeastHeight())
end

--- Make the open window at least as tall as the groups sidebar needs
function View:GrowForSidebar()
  local window = self.window
  local leastHeight = self:GetLeastHeight()
  if window and window:IsShown() and (tonumber(window:GetHeight()) or 0) < leastHeight then
    window:SetHeight(leastHeight)
  end
end

--- Get the size the player dragged this window to, without the bag row, or nil while it sizes itself
function View:GetSavedSize()
  local saved = M.db.global.sizes[self.spec.frameName]
  if type(saved) == "table" and tonumber(saved.width) and tonumber(saved.height) then
    return saved
  end
end

--- Set how many columns wide the window is, and what's inside it to match
function View:SetWindowColumns(columns)
  self:SetColumns(columns)
  self.window:SetWidth(self.width)
  self.window.child:SetWidth(self.contentWidth)
end

--- Set the window's height to what's showing, from the least height up to the tallest it gets
function View:FitHeight(blocks)
  local maxHeight = GetMaxHeight()
  local leastHeight = self:GetLeastHeight()
  local shownHeight = TOP_BAND + self:PlanLayout(blocks).height + self:GetBagRowRoom() + BOTTOM_BAND
  self.window:SetHeight(math.min(math.max(shownHeight, leastHeight), math.max(maxHeight, leastHeight)))
end

--- Give the window the columns that suit what's showing best, among those that fit the screen
function View:PickWindowColumns(slotCount, blocks)
  local view = self
  --- Planned, not drawn: drawing every width made the bags hitch for about 200 ms as they opened
  local function CalculateHeight(columns)
    view:SetColumns(columns)
    return TOP_BAND + view:PlanLayout(blocks).height + BOTTOM_BAND
  end

  self:SetWindowColumns(M.PickColumns(slotCount, CalculateHeight, GetMaxHeight() - self:GetBagRowRoom()))
end

--- Give the window the height it was dragged to, or else what's showing
function View:FitWindow(savedSize, blocks)
  -- The top edge stays where it is
  self:KeepTop()
  if savedSize then
    self.window:SetHeight(self:CalculateHeightWithBagRow(savedSize.height))
  else
    self:FitHeight(blocks)
  end
end

--- Redraw from the bags or the bank. shouldSort puts everything in order again, shouldFit sizes the window too
function View:Refresh(shouldSort, shouldFit)
  local window = self.window
  if not (window and window:IsShown()) then
    self.isDirty = true
    return
  end

  self.isDirty = false
  self.labelWidths = nil -- measured again, since the theme may have changed
  if shouldSort then
    M.ClearCache()
    self:ReleaseFolds()
  end

  -- A group made, renamed or moved in TSM shows up now
  if shouldSort or shouldFit then
    M.RebuildGroups()
  end

  local scan = M.Scan(self.spec.bank)
  self.scan = scan
  local savedSize = shouldFit and self:GetSavedSize()
  if savedSize then
    self:SetWindowColumns(M.GetColumns(savedSize.width))
  end

  local order = M.ArrangeSections(self, scan, shouldSort)
  local blocks = self:BuildBlocks(order)
  -- The best shape for Full Inventory's squares (M.PickColumns)
  if shouldFit and not savedSize then
    self:PickWindowColumns(#scan.all, blocks)
  end

  self:LayoutBagRow()
  local contentHeight = self:LayoutBlocks(scan, blocks)
  UI.SetListHeight(window.scroll, window.child, contentHeight)
  if shouldFit then
    self:FitWindow(savedSize, blocks)
  end

  self:RefreshTopRow()
  window.free:SetText(GetFreeSlotsText(scan))
  window.money:SetText(GetOwnMoneyText())
end

--- Dim and cover the squares while a Sort moves real items, since they show what was there a moment ago
function View:ShowSorting(isSorting)
  local window = self.window
  window.sort:SetText(isSorting and "Sorting" or "Sort")
  if isSorting then
    window.sort:Disable()
  else
    window.sort:Enable()
  end

  window.scroll:SetAlpha(isSorting and SORTING_ALPHA or 1)
  window.busy:SetShown(isSorting)
end

--- Start the sorts that waited for the other window's. Only one tidy runs at a time
local function StartWaitingSorts()
  for _, view in pairs(M.views) do
    local waitingSort = view.sortWaiting
    view.sortWaiting = nil
    if waitingSort and view:IsOpen() and not M.IsTidying() then
      view:Sort(waitingSort.isOpening)
    end
  end
end

--- Show what a finished or stopped Sort left, if the window is still open
function View:OnSortDone(result, isOpening)
  if not self:IsOpen() then
    return
  end

  self:ShowSorting(false)
  -- Opening has just put everything in order, so bags that were tidy already aren't drawn again
  if result.moved > 0 or self.isDirty or not isOpening then
    self:Refresh(true)
  end

  if result.stopped then
    M:Print(SORT_SAID[result.stopped])
  end
end

--- Tidy the real bags, then put everything shown in order. As the window opens, one that can't start says nothing
function View:Sort(isOpening)
  local view = self
  if not M.IsTidyOn() then
    if not isOpening then
      self:Refresh(true)
    end

    return
  end

  local isStarted, reason = M.StartTidy(self.key, function(result)
    view:OnSortDone(result, isOpening)
    StartWaitingSorts()
  end)

  if isStarted then
    -- A tidy with nothing to move is over before StartTidy returns, and "Sorting" would stay up
    if M.IsTidying(self.key) then
      self:ShowSorting(true)
    end
  elseif reason == "busy" then
    if not M.IsTidying(self.key) then
      self.sortWaiting = { isOpening = isOpening }
    end
  elseif not isOpening then
    M:Print(SORT_SAID[reason])
  end
end

--- Check every shown square against the search again
function View:ApplySearch()
  if not (self.window and self.scan) then
    return
  end

  for _, button in pairs(self.buttons) do
    if button:IsShown() then
      self:ShowLitOrDark(button, self.scan.byKey[button.slotKey])
    end
  end
end

--- Set the search. isTyped means it came from the search box, which is left as it is
function View:SetSearch(text, isTyped)
  if not isTyped then
    self.window.search:SetSearch(text)
  end
  self.window.searchText = strtrim(text or ""):lower()
  self:ApplySearch()
end

--- The window

--- Add what more bank space costs, red when you can't afford it
local function AddCostLine(tooltip)
  local cost = M.GetBankTabCost()
  if not cost then
    return
  end

  if (GetMoney and GetMoney() or 0) >= cost then
    tooltip:AddLine("Cost: " .. GetMoneyText(cost), Theme.GetRGB("text"))
  else
    tooltip:AddLine("Cost: " .. GetMoneyText(cost) .. " (not enough gold)", Theme.GetRGB("negative"))
  end
end

--- Add a buy button's tip. The cost is data, so it stays when help tooltips are off
local function AddBuyTip(button, title)
  UI.AddTip(
    button,
    { title = title, lines = AddCostLine, data = true, module = M, context = "showing what more bank space costs" }
  )
end

windowParts.AddBuyTip, windowParts.purchaseTemplate = AddBuyTip, PURCHASE_TEMPLATE -- for the bag row's buy square

--- Make the bank's Buy tab button, only where bank tabs are real tabs
function View:CreateBuyButton()
  local bankType = M.GetBankType()
  if not bankType or Core.Bags.AreBankTabsBags() then
    return
  end

  -- pcall: a client without Blizzard's purchase template just gets no button
  local ok, buyButton = pcall(UI.CreateButton, self.window, BUY_WIDTH, ROW_HEIGHT, PURCHASE_TEMPLATE)
  if not ok or not buyButton then
    return
  end

  buyButton:SetAttribute("overrideBankType", bankType) -- tells Blizzard's script which bank to buy for
  buyButton:SetText("Buy tab")
  AddBuyTip(buyButton, "Buy a bank tab")
  self.window.buy = buyButton
  buyButton:SetPoint("RIGHT", self.window.sort, "LEFT", -Theme.SIZE.gap, 0)
end

--- Point the Groups button's arrow at the sidebar's side while it's shut, and back at the bags while it's open
local function PlaceGroupsArrow(button)
  local groupPanel = UI.groupPanel
  local isOpen = IsGroupPanelOpen()
  local doesOpenLeft = true -- the bags sit on the right unless they were moved
  if groupPanel and groupPanel.isOnLeft then
    doesOpenLeft = groupPanel.isOnLeft() and true or false
  end

  local doesPointLeft = doesOpenLeft ~= isOpen
  UI.SetIcon(button.arrow, doesPointLeft and "caretLeft" or "caretRight", "text")
  -- Anchored to the name's middle, not the button's: that left the arrow too low on one side
  local edgeOffset = GROUPS_WIDTH / 2 - GROUPS_ARROW_EDGE - Theme.SIZE.icon / 2
  button.arrow:ClearAllPoints()
  button.arrow:SetPoint("CENTER", button.name, "CENTER", doesPointLeft and -edgeOffset or edgeOffset, 0)
end

--- Give the Groups button its name, a text of its own, and the arrow beside it
local function AddGroupsName(button)
  -- A button puts its own text back in the middle when its state changes
  local groupsName = button:CreateFontString(nil, "OVERLAY")
  Theme.StyleText(groupsName, "title")
  groupsName:SetPoint("CENTER", button, "CENTER", 0, GROUPS_LABEL_LIFT)
  groupsName:SetText("Groups")
  groupsName:SetTextColor(Theme.GetColor("text"))
  Theme.OnRefresh(function()
    groupsName:SetTextColor(Theme.GetColor("text"))
  end)
  button.name = groupsName
  button.arrow = button:CreateTexture(nil, "OVERLAY")
  PlaceGroupsArrow(button)
end

--- Make the Groups button, which opens the groups sidebar another module offers (RT Group Picker)
function View:CreateGroupsButton()
  local window, view = self.window, self
  local button = UI.CreateButton(window, GROUPS_WIDTH, ROW_HEIGHT)
  window.groups = button
  UI.AddDevInfo(button, "button", M, function()
    return { { "Sidebar open", tostring(IsGroupPanelOpen()) } }
  end, "Groups")

  button:SetPoint("TOPLEFT", window, "TOPLEFT", PAD, -SEARCH_TOP)
  AddGroupsName(button)
  button:HookScript("OnShow", Core.Guard(M, "naming the Groups button", PlaceGroupsArrow))
  button:SetScript(
    "OnClick",
    Core.Guard(M, "opening the groups sidebar", function(clickedButton)
      local groupPanel = UI.groupPanel
      if groupPanel then
        Core.RunSafely(groupPanel.module, "opening the groups sidebar", groupPanel.toggle)
      end

      PlaceGroupsArrow(clickedButton)
      view:GrowForSidebar() -- so their bottom edges line up
    end)
  )

  UI.AddTip(button, {
    module = M,
    context = "explaining the Groups button",
    text = function()
      if IsGroupPanelOpen() then
        return GROUPS_CLOSE_TIP
      end

      return GROUPS_OPEN_TIP
    end,
  })
end

--- List what the title strip has: the window's name, the gear and the X
function View:GetChromeSpec()
  local view = self
  return {
    title = self.spec.title,
    module = M,
    context = "closing your bags",
    onClose = function() view:Close() end,
    gear = {
      target = "roboTools",
      opens = "RT Bags",
      context = "opening RT Bags' settings",
      onClick = function() M.OpenOptions() end,
    },
  }
end

--- Make Sort, as wide as the gear and the X above it together, its edges under theirs
function View:CreateSortButton()
  local window, view = self.window, self
  local sortWidth, sortRight = SORT_WIDTH, PAD
  local gear, close = window.settings, window.close
  local gearWidth, closeWidth = gear and tonumber(gear:GetWidth()), close and tonumber(close:GetWidth())
  if gearWidth and closeWidth and gearWidth > 0 and closeWidth > 0 then
    sortWidth, sortRight = gearWidth + Theme.SIZE.gap + closeWidth, Theme.SIZE.pad -- the X's own edge
  end

  window.sort = UI.CreateButton(window, sortWidth, ROW_HEIGHT)
  window.sort:SetText("Sort")
  window.sort:SetPoint("TOPRIGHT", window, "TOPRIGHT", -sortRight, -SEARCH_TOP)

  window.sort:SetScript(
    "OnClick",
    Core.Guard(M, "sorting your bags", function() view:Sort() end)
  )

  UI.AddTip(window.sort, {
    module = M,
    context = "explaining Sort",
    text = function()
      local whichBags = view.spec.bank and "bank" or "bags"
      local tip = SORT_TIP:format(whichBags)
      if M.IsTidyOn() then
        tip = tip .. "\n" .. SORT_TIDY_TIP:format(whichBags)
      end

      return tip
    end,
  })
end

--- Make the search box. Esc clears it
function View:CreateSearch()
  local window, view = self.window, self
  local search = UI.CreateSearchBox(window, {
    hint = "Search",
    module = M,
    context = "searching your bags",
    onChange = function(text) view:SetSearch(text, true) end,
  })
  window.search = search

  search:SetScript(
    "OnEscapePressed",
    Core.Guard(M, "clearing the bag search", function(box)
      view:SetSearch("")
      box:ClearFocus()
    end)
  )
end

--- Make the top row: Groups in the bags, Sort, the bank's Buy tab and the search box
function View:CreateTopRow()
  if not self.spec.bank then
    self:CreateGroupsButton()
  end

  self:CreateSortButton()
  if self.spec.bank then
    self:CreateBuyButton()
  end

  self:CreateSearch()
  self:RefreshTopRow()
end

--- Make the corner grip. The squares are the game's own buttons, so the window can't change size in combat
function View:CreateGrip()
  local view, window, name = self, self.window, self.spec.frameName
  local function CanResize()
    return not (InCombatLockdown and InCombatLockdown())
  end

  window.grip = UI.AddResizeGrip(window, {
    module = M,
    context = "resizing your bags",
    minWidth = WIDTH_BASE + RESIZE_MIN_COLUMNS * CELL,
    minHeight = MIN_HEIGHT,
    widthStep = CELL,
    widthBase = WIDTH_BASE,
    canResize = CanResize,
    apply = function(width, height)
      -- Combat started mid-drag, so it stays as it is
      if not CanResize() then
        return
      end

      local columns = M.GetColumns(width)
      if columns ~= view.columns then
        view:SetWindowColumns(columns)
        view:Refresh(false, false) -- the squares flow into the new columns, nothing re-sorts
      end

      window:SetHeight(math.max(height, view:GetLeastHeight()))
    end,
    save = function(width, height)
      M.db.global.sizes[name] = { width = width, height = height - view:GetBagRowRoom() }
      view:SavePoint() -- the grip pinned it by its top-left corner
    end,
    reset = function()
      M.db.global.sizes[name] = nil
      view:Refresh(false, true)
    end,
  })
end

--- Make the middle that scrolls, and the cover over it while a Sort runs
function View:CreateScroll()
  local window = self.window
  window.scroll, window.child = UI.CreateScrollList(window, self.contentWidth)
  window.scroll:SetPoint("TOPLEFT", window, "TOPLEFT", PAD, -TOP_BAND)
  window.scroll:SetPoint("BOTTOMRIGHT", window, "BOTTOMRIGHT", -PAD, BOTTOM_BAND)

  -- Takes the clicks, so none can land on a slot whose item just moved
  window.busy = CreateFrame("Frame", nil, window)
  window.busy:SetAllPoints(window.scroll)
  window.busy:SetFrameStrata("HIGH") -- the window and its squares are MEDIUM
  window.busy:EnableMouse(true)
  window.busy:Hide()
end

--- Make the bottom row: the free slots, Sync and Cancel, and your gold
function View:CreateBottomRow()
  local window = self.window
  local foot = CreateFrame("Frame", nil, window)
  foot:SetPoint("BOTTOMLEFT", window, "BOTTOMLEFT", PAD, BOTTOM_EDGE)
  foot:SetPoint("BOTTOMRIGHT", window, "BOTTOMRIGHT", -PAD, BOTTOM_EDGE)
  foot:SetHeight(ROW_HEIGHT)
  window.foot = foot

  self:CreateFreeSlots()
  if not self.spec.bank then
    self:CreateSyncNow()
  end

  window.money = Theme.StyleText(foot:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
  window.money:SetPoint("RIGHT", foot, "RIGHT", 0, 0)

  -- As wide as the gold's own text: a fixed width lay over Cancel
  local goldArea = CreateFrame("Frame", nil, foot)
  goldArea:SetPoint("TOPRIGHT", foot, "TOPRIGHT", 0, 0)
  goldArea:SetPoint("BOTTOMLEFT", window.money, "LEFT", 0, -ROW_HEIGHT / 2)

  UI.AddWindowMouse(goldArea, M)
  UI.AddTip(goldArea, { kind = "preview", lines = FillGoldTooltip, module = M, context = "showing your gold" })
  window.goldTile = goldArea
end

--- Make the window, hidden. View:Open places it and gives it its box
function View:CreateWindow()
  local view = self
  UI.CreateWindow(self.spec.frameName, {
    width = self.width,
    height = START_HEIGHT,
    point = false,
    box = false,
    toplevel = true,
    module = M,
    onMoved = function() view:SavePoint() end,
    movedContext = "saving where your bags window sits",
    onCreate = function(window) view.window = window end,
    --- Before the chrome, so the corner's frames keep their order
    behind = function() view:CreateGrip() end,
    chrome = self:GetChromeSpec(),
    build = function(window)
      view:CreateTopRow()
      view:CreateBagRow()
      view:CreateScroll()
      view:CreateBottomRow()
      -- However it closes: the X, Esc or walking away
      window:SetScript(
        "OnHide",
        Core.Guard(M, "closing your bags", function() view:OnClosed() end)
      )
      Theme.OnRefresh(function()
        for _, button in pairs(view.buttons) do PaintSlot(button) end
        view:PaintBagRow()
      end)

      if view.key == "bags" then
        M.window = window
      end
    end,
    grip = function(window) return window.grip end,
  })
end

--- Save where the window sits: its corner, the offset, and the corner of the screen that's from
function View:SavePoint()
  local point, _, screenPoint, x, y = self.window:GetPoint()
  M.db.global[self.spec.pointKey] = { point, x, y, screenPoint }
  self.topBeforeRow = nil
end

--- Pin the window by its top-left corner, so a height change only moves its bottom edge
function View:KeepTop(topEdge)
  local window = self.window
  local left, top = window:GetLeft(), topEdge or window:GetTop()
  -- Not on screen yet
  if type(left) ~= "number" or type(top) ~= "number" then
    return
  end

  window:ClearAllPoints()
  window:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top)
end

--- Put the window where it was dragged to, or at its default spot
function View:Place()
  local window = self.window
  window:ClearAllPoints()
  self.topBeforeRow = nil
  local savedSpot = M.db.global[self.spec.pointKey]
  if type(savedSpot) == "table" and type(savedSpot[1]) == "string" then
    local point, x, y, screenPoint = savedSpot[1], savedSpot[2], savedSpot[3], savedSpot[4]
    -- An older save has no corner of the screen: it was the window's own
    if type(screenPoint) ~= "string" then
      screenPoint = point
    end

    window:SetPoint(point, UIParent, screenPoint, tonumber(x) or 0, tonumber(y) or 0)
  else
    local point, x, y = unpack(self.spec.defaultPoint)
    window:SetPoint(point, UIParent, point, x, y)
  end
end

function View:IsOpen()
  return self.window ~= nil and self.window:IsShown()
end

--- Open the window where it was left, sized and drawn fresh
function View:Open()
  if not self.window then
    self:CreateWindow()
  end

  if self.window:IsShown() then
    return
  end

  Theme.Refresh()
  UI.AddWindowBox(self.window)
  self:Place()
  self.window:Show()
  UI.BringToFront(self.window) -- wholly in front, so windows never draw through each other
  self:ReleaseFolds()
  self:Refresh(M.GetSortMode() == "open" or self.order == nil, true)
  -- Again, now that it has its real height: sizing pinned the top edge from the height it had before
  self:Place()
  -- The real bags too, but only when something in them changed since the last tidy
  if M.GetSortMode() == "open" and M.NeedsTidy(self.key) then
    self:Sort(true)
  end

  -- Another module's side panel can dock on it now
  if self.key == "bags" then
    UI.SetDockWindow(DOCK_NAME, self.window)
  end
end

--- Clean up after closing: the search clears, and new items count as seen, like in Blizzard's bags
function View:OnClosed()
  if self.isClosing then
    return
  end

  self.isClosing = true
  if self.key == "bags" then
    -- A side panel docked on it goes with it
    UI.SetDockWindow(DOCK_NAME, nil)
  end

  self.sortWaiting = nil
  if M.IsTidying(self.key) then
    -- Its Sort stops with it, and the other window's can go then
    M.StopTidy(self.key)
    self:ShowSorting(false)
    StartWaitingSorts()
  end

  self:SetSearch("")
  if C_NewItems and C_NewItems.ClearAll then
    C_NewItems.ClearAll()
  end

  for _, button in pairs(self.buttons) do
    if button.rtNewGlow then
      SetNewGlow(button, false)
    end
  end

  if self.spec.onClose then
    self.spec.onClose(self)
  end

  self.isClosing = false
end

function View:Close()
  -- The game shuts closed bags too (a vendor closing, Esc), and what was looted since must still count as new
  if not self:IsOpen() then
    return
  end
  self.window:Hide()
  self:OnClosed() -- OnHide does this too, for Esc
end

function View:Toggle()
  if self:IsOpen() then
    self:Close()
  else
    self:Open()
  end
end
