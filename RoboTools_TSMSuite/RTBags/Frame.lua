-- RT Bags: the windows, part 3 (Window.lua is the first): refreshing, sorting, searching, the top row, making the
-- window, opening and closing it.

local _, ns = ...
local Core, M = ns.Core, ns.RTBags
local UI, Theme = Core.UI, Core.Theme
local Parts = M.windowParts
local View, PaintSlot, AddSlotSquare, AddHintIcon, SetNewGlow, GoldTooltip =
  Parts.View, Parts.PaintSlot, Parts.AddSlotSquare, Parts.AddHintIcon, Parts.SetNewGlow, Parts.GoldTooltip
local MoneyText, Money = M.MoneyText, M.Money
local SLOT_SIZE, CELL, SMALL_SCALE, PAD, ROW_HEIGHT = Parts.slotSize, Parts.cell, Parts.smallScale, Parts.pad,
  Parts.rowHeight
local BOTTOM_EDGE, SEARCH_TOP, TOP_BAND, BOTTOM_BAND = Parts.bottomEdge, Parts.searchTop, Parts.topBand,
  Parts.bottomBand
local BUY_WIDTH, SORT_WIDTH, GROUPS_WIDTH, GROUPS_ARROW_EDGE, GROUPS_LABEL_LIFT =
  Parts.buyWidth, Parts.sortWidth, Parts.groupsWidth, Parts.groupsArrowEdge, Parts.groupsLabelLift
local DOCK_NAME, START_HEIGHT, MIN_HEIGHT = Parts.dockName, Parts.startHeight, Parts.minHeight
local MAX_SCREEN_SHARE, FALLBACK_SCREEN_HEIGHT, FALLBACK_MAX_HEIGHT =
  Parts.maxScreenShare, Parts.fallbackScreenHeight, Parts.fallbackMaxHeight
local SORTING_ALPHA, RESIZE_MIN_COLUMNS, WIDTH_BASE = Parts.sortingAlpha, Parts.resizeMinColumns, Parts.widthBase

-- ============================================================================
-- Refresh
-- ============================================================================

-- The bottom left: "12 free", plus the reagent bag's free slots, dim
local function FreeSlotsText(scan)
  local text = ("%d free"):format(scan.free)
  if scan.reagentFree > 0 then
    text = text .. ("  %s+%d reagent|r"):format(Theme.Code("textDim"), scan.reagentFree)
  end
  return text
end

-- The bank's Buy tab button: shown while there's a tab left to buy; the search box ends left of the first
-- button on the row
function View:RefreshTopRow()
  local win = self.win
  local buyButton = win.buy
  local canBuy = buyButton ~= nil and M.CanBuyBankTab()
  if buyButton then buyButton:SetShown(canBuy) end
  -- (the Groups button is there while something offers a groups sidebar; the search box starts right of it)
  local hasGroupPanel = win.groups ~= nil and UI.groupPanel ~= nil
  if win.groups then win.groups:SetShown(hasGroupPanel) end
  win.search:ClearAllPoints()
  if hasGroupPanel then
    win.search:SetPoint("TOPLEFT", win.groups, "TOPRIGHT", 6, 0)
  else
    win.search:SetPoint("TOPLEFT", win, "TOPLEFT", PAD, -SEARCH_TOP)
  end
  win.search:SetPoint("RIGHT", canBuy and buyButton or win.sort, "LEFT", -6, 0)
end

-- The tallest a window that sizes itself gets: MAX_SCREEN_SHARE of the screen's height (past that its sections
-- scroll)
local function MaxHeight()
  local screenHeight = UIParent and UIParent.GetHeight and UIParent:GetHeight() or FALLBACK_SCREEN_HEIGHT
  return type(screenHeight) == "number" and screenHeight * MAX_SCREEN_SHARE or FALLBACK_MAX_HEIGHT
end

-- The least height this window has now: MIN_HEIGHT, or while the groups sidebar is open the height the sidebar
-- needs (on shorter bags it would hang lower than the window), never past what the screen allows
function View:LeastHeight()
  local groupPanel = UI.groupPanel
  if self.spec.bank or not (groupPanel and groupPanel.minHeight and groupPanel.isOpen and groupPanel.isOpen()) then
    return MIN_HEIGHT
  end
  return math.max(math.min(groupPanel.minHeight, MaxHeight()), MIN_HEIGHT)
end

-- Makes the open window at least that tall (the sidebar just opened, or the window just opened with it open)
function View:GrowForSidebar()
  local win = self.win
  local least = self:LeastHeight()
  if win and win:IsShown() and (tonumber(win:GetHeight()) or 0) < least then win:SetHeight(least) end
end

-- The size this window was left at with its corner grip ({ width, height }), or nil while it sizes itself
function View:SavedSize()
  local saved = M.db.global.sizes[self.spec.frameName]
  if type(saved) == "table" and tonumber(saved.width) and tonumber(saved.height) then return saved end
end

-- Sets the window's width to `columns` (and what's inside it to match)
function View:SetWindowColumns(columns)
  self:SetColumns(columns)
  self.win:SetWidth(self.width)
  self.win.child:SetWidth(self.contentWidth)
end

-- Sets the window's height to what's showing (the blocks as folded or open now): as tall as the content, at least
-- the least height, at most 80% of the screen (past that the sections scroll). Width and the top edge stay put.
function View:FitHeight(blocks)
  local maxHeight = MaxHeight()
  local least = self:LeastHeight()
  local shownHeight = TOP_BAND + self:PlanLayout(blocks).height + BOTTOM_BAND
  self.win:SetHeight(math.min(math.max(shownHeight, least), math.max(maxHeight, least)))
end

-- Redraws from the bags (or bank). sort = re-sort (else items keep their spots). fit = size the window (only
-- when it opens, so it never jumps while open): the size it was left at with its grip, or else to its slots
-- and content (about 3:4, as tall as what's showing).
function View:Refresh(sort, fit)
  local win = self.win
  if not (win and win:IsShown()) then
    self.dirty = true
    return
  end
  self.dirty = false
  self.labelWidths = nil -- (header text widths are measured again: the theme may have changed since)
  if sort then M.ClearCache() end
  -- (opening or sorting: a group made, renamed or moved in TSM since shows up now)
  if sort or fit then M.GroupsChanged() end
  local scan = M.Scan(self.spec.bank)
  self.scan = scan
  local savedSize = fit and self:SavedSize()
  if savedSize then self:SetWindowColumns(M.ColumnsFor(savedSize.width)) end
  local order = M.Arrange(self, scan, sort)
  local blocks = self:Blocks(order)
  -- Default size: about 3:4, taller than wide. The width is picked for Full Inventory's squares
  -- first (the fewest blank filler squares in its last row, in a shape near 3:4), then the height is what is
  -- showing: every section as it is folded or open right now, up to the screen's limit. Nothing is left empty under
  -- the last row. A shape that would scroll loses to a wider one that fits.
  if fit and not savedSize then
    local view = self
    -- (worked out, not drawn: only the width picked is laid out on screen, below; 14 full layouts a time made
    -- opening the bags hitch for about 200 ms)
    local function HeightOf(planned)
      return function(columns)
        view:SetColumns(columns)
        return TOP_BAND + view:PlanLayout(planned).height + BOTTOM_BAND
      end
    end
    self:SetWindowColumns(M.PickColumns(#scan.all, HeightOf(blocks), MaxHeight()))
  end
  local contentHeight = self:Layout(scan, blocks)
  UI.SetListHeight(win.scroll, win.child, contentHeight)
  if fit then -- its top edge staying where it is
    self:KeepTop()
    local least = self:LeastHeight() -- (MIN_HEIGHT, or the open sidebar's own least)
    if savedSize then
      win:SetHeight(math.max(savedSize.height, least))
    else -- as tall as what's showing, up to 80% of the screen (past that the sections scroll)
      self:FitHeight(blocks)
    end
  end
  self:RefreshTopRow()
  self:LayoutBagStrip()
  win.free:SetText(FreeSlotsText(scan))
  win.money:SetText(Money())
  local missingSources = M.MissingSources()
  win.note:SetText(#missingSources > 0 and ("%sNo TSM source %s. RT Setup adds it.|r"):format(
    Theme.Code("negative"), missingSources[1]) or "")
end

-- While a Sort moves items in the real bags, the squares would show what was in each slot a moment ago: they
-- dim, a cover takes the clicks, and the button says so
function View:ShowSorting(sorting)
  local win = self.win
  win.sort:SetText(sorting and "Sorting" or "Sort")
  if sorting then win.sort:Disable() else win.sort:Enable() end
  win.scroll:SetAlpha(sorting and SORTING_ALPHA or 1)
  win.busy:SetShown(sorting)
end

-- Why a Sort didn't start ("holding"), or stopped before the bags were tidy (the result's `stopped`)
local SORT_SAID = {
  holding = "Put down what you're holding, then sort.",
  locked = "Sort stopped: an item stayed locked. Press Sort again.",
  cursor = "Sort stopped: you picked something up. Press Sort again.",
  passes = "Sort stopped early. Press Sort again to finish.",
}

-- One tidy runs at a time. A window whose sort was asked for while the other window's tidy was going
-- (view.sortWaiting = { opening }) gets its turn when that one ends.
local function StartWaitingSorts()
  for _, view in pairs(M.views) do
    local waiting = view.sortWaiting
    view.sortWaiting = nil
    if waiting and view:IsOpen() and not M.IsTidying() then view:Sort(waiting.opening) end
  end
end

-- A sort: the Sort button, or the window opening when it sorts itself then (opening = true). Its bags (the
-- bank's, for the bank window) are tidied for real first (stacks combine, special bags fill, then one bag at
-- a time: Tidy.lua), then everything shown is ordered.
-- Opening is quiet: holding an item (to drop it in a bag) just skips the tidy, and bags that were tidy
-- already aren't drawn a second time (opening has just ordered them).
function View:Sort(opening)
  local view = self
  if not M.TidyOn() then
    if not opening then self:Refresh(true) end
    return
  end
  local started, why = M.StartTidy(self.key, function(result)
    if view:IsOpen() then
      view:ShowSorting(false)
      if result.moved > 0 or view.dirty or not opening then view:Refresh(true) end
      if result.stopped then M:Print(SORT_SAID[result.stopped]) end
    end
    StartWaitingSorts()
  end)
  if started then
    if M.IsTidying(self.key) then self:ShowSorting(true) end
  elseif why == "busy" then
    if not M.IsTidying(self.key) then self.sortWaiting = { opening = opening } end
  elseif not opening then
    M:Print(SORT_SAID[why])
  end
end

-- Re-checks the search on every shown slot (no layout change)
function View:ApplySearch()
  if not (self.win and self.scan) then return end
  for _, button in pairs(self.buttons) do
    if button:IsShown() then self:Look(button, self.scan.byKey[button.slotKey]) end
  end
end

-- typed = the text came from the search box itself (typing or its x), so the box is left as it is
function View:SetSearch(text, typed)
  if not typed then self.win.search:SetSearch(text) end
  self.win.searchText = strtrim(text or ""):lower()
  self:ApplySearch()
end

-- ============================================================================
-- The window
-- ============================================================================

-- Buying more bank space. Blizzard's own secure purchase script (this template) does the confirm and the buy.
local PURCHASE_TEMPLATE = "BankPanelPurchaseButtonScriptTemplate"

-- A buy button's tooltip: what it buys, what it costs (red when you can't afford it), and a note
local function ShowBuyTooltip(owner, title, note)
  Core.Tooltip.Show(owner, function(tooltip)
    tooltip:AddLine(title, Theme.Color("accent"))
    local cost = M.BankTabCost()
    if cost then
      if (GetMoney and GetMoney() or 0) >= cost then
        tooltip:AddLine("Cost: " .. MoneyText(cost), Theme.RGB("text"))
      else
        tooltip:AddLine("Cost: " .. MoneyText(cost) .. " (not enough gold)", Theme.RGB("negative"))
      end
    end
    Core.Tooltip.AddWrapped(tooltip, note, "textDim")
  end, { module = M, context = "showing what more bank space costs" })
end

-- Where bank tabs are real tabs: a Buy tab button on the top row
function View:CreateBuyButton()
  local bankType = M.BankType()
  if not bankType or M.BankTabsAreBags() then return end
  -- (pcall: a client without Blizzard's purchase template just gets no button)
  local ok, buyButton = pcall(UI.Button, self.win, BUY_WIDTH, ROW_HEIGHT, PURCHASE_TEMPLATE)
  if not ok or not buyButton then return end
  buyButton:SetAttribute("overrideBankType", bankType) -- (tells Blizzard's script which bank to buy for)
  buyButton:SetText("Buy tab")
  buyButton:HookScript("OnEnter", function(hovered)
    ShowBuyTooltip(hovered, "Buy a bank tab", "Asks first. More bank slots, right away.")
  end)
  buyButton:HookScript("OnLeave", function() Core.Tooltip.Hide() end)
  buyButton:HookScript("OnClick", function() Core.Tooltip.Hide() end)
  self.win.buy = buyButton
  buyButton:SetPoint("RIGHT", self.win.sort, "LEFT", -4, 0)
end

-- Where bank tabs are bag slots (WoW Forever): a square at the end of the bag slot strip that looks like
-- the next slot, a greyed bag with a + on it. Click it to buy that slot. View:LayoutBagStrip places it.
function View:CreateBuySlot()
  local bankType, strip = M.BankType(), self.win.bagStrip
  if not (bankType and strip and M.BankTabsAreBags()) then return end
  local ok, buySlot = pcall(CreateFrame, "Button", nil, strip, PURCHASE_TEMPLATE)
  if not ok or not buySlot then return end
  buySlot:SetAttribute("overrideBankType", bankType)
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
  buySlot:HookScript("OnEnter", function(hovered)
    hovered.plus:SetTextColor(Theme.Color("text"))
    ShowBuyTooltip(hovered, "Buy a bank bag slot", "Asks first. Then drop a bag on the new slot.")
  end)
  buySlot:HookScript("OnLeave", function(hovered)
    Theme.Text(hovered.plus, "action")
    Core.Tooltip.Hide()
  end)
  buySlot:HookScript("OnClick", function() Core.Tooltip.Hide() end)
  buySlot:Hide()
  self.win.buySlot = buySlot
end

-- Points the Groups button's arrow (button.arrow, beside button.name), so it reads as open / shut: shut, it points
-- out to the side the sidebar opens on ("◀ Groups" when that's the left); open, it points back at the bags
-- ("Groups ▶").
local function PlaceGroupsArrow(button)
  local groupPanel = UI.groupPanel
  local isOpen = groupPanel and groupPanel.isOpen and groupPanel.isOpen() and true or false
  local opensLeft = true -- (where the screen has room: the bags sit on the right unless they were moved)
  if groupPanel and groupPanel.isOnLeft then opensLeft = groupPanel.isOnLeft() and true or false end
  local pointsLeft = opensLeft ~= isOpen
  UI.SetIcon(button.arrow, pointsLeft and "caretLeft" or "caretRight", "text")
  -- The name is never moved here (it keeps the middle of the button, set once when the button was made);
  -- only the arrow jumps, to the button's left or right edge, so nothing about it can nudge the name.
  -- It's anchored to the name's own middle, not the button's, so its height is the name's whichever side
  -- it's on (anchored to the button's middle, it sat level when open and too low when shut)
  local edgeOffset = GROUPS_WIDTH / 2 - GROUPS_ARROW_EDGE - Theme.SIZE.icon / 2
  button.arrow:ClearAllPoints()
  button.arrow:SetPoint("CENTER", button.name, "CENTER", pointsLeft and -edgeOffset or edgeOffset, 0)
end

-- Groups (the bags window only), at the left end of the top row, on the side its sidebar opens: the sidebar
-- another part of the Suite offers for your TSM groups (RT Group Picker's: move items between groups, pick what
-- shows here). Not there while nothing offers one (View:RefreshTopRow).
function View:CreateGroupsButton()
  local win, view = self.win, self
  local button = UI.Button(win, GROUPS_WIDTH, ROW_HEIGHT)
  win.groups = button
  UI.AddDevInfo(button, "button", M, function()
    local groupPanel = UI.groupPanel
    local isOpen = groupPanel and groupPanel.isOpen and groupPanel.isOpen()
    return { { "Sidebar open", tostring(isOpen and true or false) } }
  end, "Groups")
  button:SetPoint("TOPLEFT", win, "TOPLEFT", PAD, -SEARCH_TOP)
  -- (the name is a text of its own, not the button's: a button puts its own text back in the middle when its
  -- state changes, which undid the lift. The button's text stays empty; its spot is set once, here)
  local groupsName = button:CreateFontString(nil, "OVERLAY")
  Theme.Text(groupsName, "title")
  groupsName:SetPoint("CENTER", button, "CENTER", 0, GROUPS_LABEL_LIFT)
  groupsName:SetText("Groups")
  groupsName:SetTextColor(Theme.Color("text"))
  Theme.OnRefresh(function() groupsName:SetTextColor(Theme.Color("text")) end)
  button.name = groupsName
  button.arrow = button:CreateTexture(nil, "OVERLAY") -- (a filled arrow; its height is always the name's)
  PlaceGroupsArrow(button)
  button:HookScript("OnShow", Core.Guard(M, "naming the Groups button", PlaceGroupsArrow))
  button:SetScript("OnClick", Core.Guard(M, "opening the groups sidebar", function(clicked)
    local groupPanel = UI.groupPanel
    if groupPanel then Core.SafeCall(groupPanel.module, "opening the groups sidebar", groupPanel.toggle) end
    PlaceGroupsArrow(clicked)
    view:GrowForSidebar() -- (open: at least as tall as the sidebar, so their bottom edges line up)
  end))
  UI.AddTip(button, "Groups", "Opens or closes your TSM groups beside the bags. Drag an item onto a group " ..
    "to put it there, and click a group's eye to show it as a section here.", M)
end

function View:CreateTopRow()
  local win, view = self.win, self
  -- The open strip on top: just the window's name, centered (grab anywhere on it to drag the window)
  win.title = Theme.Text(win:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "windowName")
  UI.PlaceWindowTitle(win.title, win, PAD, PAD)
  win.title:SetText(self.spec.title)
  -- One row, right to left: close, settings, Sort, (bank: Buy tab); the search box takes the rest
  win.close = UI.CloseButton(win, function() view:Close() end, M, "closing your bags", ROW_HEIGHT) -- as tall as the row
  win.close:SetPoint("TOPRIGHT", win, "TOPRIGHT", -PAD, -SEARCH_TOP)
  win.settings = UI.SettingsButton(win, "roboTools", { height = ROW_HEIGHT, module = M, page = "RT Bags' page",
    context = "opening RT Bags' settings", onClick = function() M.OpenOptions() end })
  win.settings:SetPoint("RIGHT", win.close, "LEFT", -4, 0)
  if not self.spec.bank then self:CreateGroupsButton() end
  win.sort = UI.Button(win, SORT_WIDTH, ROW_HEIGHT)
  win.sort:SetText("Sort")
  win.sort:SetPoint("RIGHT", win.settings, "LEFT", -4, 0)
  win.sort:SetScript("OnClick", Core.Guard(M, "sorting your bags", function() view:Sort() end))
  UI.AddTip(win.sort, "Sort", function()
    local whichBags = view.spec.bank and "bank" or "bags"
    if M.TidyOn() then
      return ("Tidies your real %s: stacks of the same item combine, the reagent bag and other special bags " ..
        "fill first, then one bag at a time. Then orders each section and Full Inventory by item type.")
        :format(whichBags)
    end
    return ("Orders each section and Full Inventory by item type. Items don't move in your real %s.")
      :format(whichBags)
  end, M, "explaining Sort")
  if self.spec.bank then self:CreateBuyButton() end

  -- Search (the core's TSM-style search box); Esc clears it
  local search = UI.SearchBox(win, { hint = "Search", module = M, context = "searching your bags",
    onChange = function(text) view:SetSearch(text, true) end })
  win.search = search
  search:SetScript("OnEscapePressed", Core.Guard(M, "clearing the bag search", function(box)
    view:SetSearch("")
    box:ClearFocus()
  end))
  self:RefreshTopRow()
end

-- The corner grip: whole columns wide, any height (the sections scroll). Not in combat: the item squares
-- are the game's own buttons, and the window can't change size around them then.
function View:CreateGrip()
  local view, win, name = self, self.win, self.spec.frameName
  local function CanResize() return not (InCombatLockdown and InCombatLockdown()) end
  win.grip = UI.ResizeGrip(win, { module = M, context = "resizing your bags",
    tip = "Drag to resize (whole columns)",
    minWidth = WIDTH_BASE + RESIZE_MIN_COLUMNS * CELL, minHeight = MIN_HEIGHT,
    widthStep = CELL, widthBase = WIDTH_BASE, canResize = CanResize,
    apply = function(width, height)
      if not CanResize() then return end -- (combat started mid-drag: it stays as it is)
      local columns = M.ColumnsFor(width)
      if columns ~= view.columns then
        view:SetWindowColumns(columns)
        view:Refresh(false, false) -- (the squares flow into the new columns; nothing re-sorts)
      end
      win:SetHeight(math.max(height, view:LeastHeight()))
    end,
    save = function(width, height)
      M.db.global.sizes[name] = { width = width, height = height }
      view:SavePoint() -- (the grip pinned it by its top-left corner)
    end,
    reset = function()
      M.db.global.sizes[name] = nil
      view:Refresh(false, true)
    end,
  })
end

-- The bank's bag slot strip sits on the window's top-left corner (View:LayoutBagStrip fills and shows it)
function View:CreateBagStrip()
  local win = self.win
  local strip = CreateFrame("Frame", nil, win, UI.BACKDROP_TEMPLATE)
  strip:SetPoint("BOTTOMLEFT", win, "TOPLEFT", 0, 0)
  UI.AddWindowMouse(strip, M) -- don't click through to the world between the squares
  strip:Hide()
  win.bagStrip = strip
  self:CreateBuySlot()
end

-- The middle of the window, which scrolls (the boxes and their squares), and the cover over it while a Sort runs
function View:CreateScroll()
  local win = self.win
  win.scroll, win.child = UI.ScrollList(win, self.contentWidth)
  win.scroll:SetPoint("TOPLEFT", win, "TOPLEFT", PAD, -TOP_BAND)
  win.scroll:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", -PAD, BOTTOM_BAND)
  -- Over the squares while a Sort runs, so a click can't land on a slot whose item just moved
  win.busy = CreateFrame("Frame", nil, win)
  win.busy:SetAllPoints(win.scroll)
  win.busy:SetFrameStrata("HIGH") -- (the window and its squares are MEDIUM)
  win.busy:EnableMouse(true)
  win.busy:Hide()
end

-- Bottom row (mirrors the top row): free slots, a warning when a TSM flag source is missing, and your
-- gold (hover: every character's on this realm + faction)
function View:CreateBottomRow()
  local win = self.win
  local foot = CreateFrame("Frame", nil, win)
  foot:SetPoint("BOTTOMLEFT", win, "BOTTOMLEFT", PAD, BOTTOM_EDGE)
  foot:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", -PAD, BOTTOM_EDGE)
  foot:SetHeight(ROW_HEIGHT)
  win.foot = foot
  win.free = Theme.Text(foot:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
  win.free:SetPoint("LEFT", foot, "LEFT", 0, 0)
  win.note = Theme.Text(foot:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
  win.note:SetPoint("CENTER", foot, "CENTER", 0, 0)
  if not self.spec.bank then self:CreateSyncNow() end
  win.money = Theme.Text(foot:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
  win.money:SetPoint("RIGHT", foot, "RIGHT", 0, 0)
  -- (the hover area is the gold's own text, the row's height: a fixed width from the right edge lay over Cancel in
  -- the middle of the row)
  local goldArea = CreateFrame("Frame", nil, foot)
  goldArea:SetPoint("TOPRIGHT", foot, "TOPRIGHT", 0, 0)
  goldArea:SetPoint("BOTTOMLEFT", win.money, "LEFT", 0, -ROW_HEIGHT / 2)
  goldArea:SetScript("OnEnter", function(hovered)
    Core.Tooltip.Show(hovered, GoldTooltip, { module = M, context = "showing your gold" })
  end)
  goldArea:SetScript("OnLeave", function() Core.Tooltip.Hide() end)
  UI.AddWindowMouse(goldArea, M) -- (part of the window's empty bottom row, with a hover tip of its own)
  win.goldTile = goldArea
end

function View:CreateWindow()
  local view, name = self, self.spec.frameName
  local win = CreateFrame("Frame", name, UIParent, UI.BACKDROP_TEMPLATE)
  self.win = win
  win:SetSize(self.width, START_HEIGHT)
  win:SetFrameStrata("MEDIUM")
  win:SetToplevel(true)
  win:SetClampedToScreen(true)
  UI.AddWindowMouse(win, M)
  win:SetMovable(true)
  win:RegisterForDrag("LeftButton")
  win:SetScript("OnDragStart", win.StartMoving)
  win:SetScript("OnDragStop", Core.Guard(M, "saving where your bags window sits", function(dragged)
    dragged:StopMovingOrSizing()
    view:SavePoint()
  end))
  win:Hide()
  UI.CloseOnEscape(name)
  self:CreateGrip()
  self:CreateTopRow()
  if self.spec.bank then self:CreateBagStrip() end
  self:CreateScroll()
  self:CreateBottomRow()
  -- Closing (X, Esc, walking away): the search clears and new items' glow goes
  win:SetScript("OnHide", Core.Guard(M, "closing your bags", function() view:OnClosed() end))
  Theme.OnRefresh(function()
    for _, button in pairs(view.buttons) do PaintSlot(button) end
    if win.buySlot then PaintSlot(win.buySlot) end
  end)
  if self.key == "bags" then M.win = win end
end

-- Saves where the window sits, as { point, x, y, screenPoint }: its own corner, the offset, and the corner of
-- the screen it's from
function View:SavePoint()
  local point, _, screenPoint, x, y = self.win:GetPoint()
  M.db.global[self.spec.pointKey] = { point, x, y, screenPoint }
end

-- Pins the window by its top-left corner where it is now, so a height change only moves its bottom edge
function View:KeepTop()
  local win = self.win
  local left, top = win:GetLeft(), win:GetTop()
  if type(left) ~= "number" or type(top) ~= "number" then return end -- not on screen yet
  win:ClearAllPoints()
  win:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top)
end

-- Puts the window where it was dragged to (saved as { point, x, y, screenPoint }; older saves have no
-- screenPoint and use the same corner for both), or at its default spot ({ point, x, y })
function View:Place()
  local win = self.win
  win:ClearAllPoints()
  local savedSpot = M.db.global[self.spec.pointKey]
  if type(savedSpot) == "table" and type(savedSpot[1]) == "string" then
    local point, x, y, screenPoint = savedSpot[1], savedSpot[2], savedSpot[3], savedSpot[4]
    if type(screenPoint) ~= "string" then screenPoint = point end
    win:SetPoint(point, UIParent, screenPoint, tonumber(x) or 0, tonumber(y) or 0)
  else
    local point, x, y = unpack(self.spec.defaultPoint)
    win:SetPoint(point, UIParent, point, x, y)
  end
end

function View:IsOpen()
  return self.win ~= nil and self.win:IsShown()
end

function View:Open()
  if not self.win then self:CreateWindow() end
  if self.win:IsShown() then return end
  Theme.Refresh()
  UI.WindowBox(self.win)
  self:Place()
  self.win:Show()
  UI.BringToFront(self.win) -- (in front of the mail panel and the rest, wholly: they never draw through each other)
  self:Refresh(M.SortMode() == "open" or self.order == nil, true)
  -- Its saved spot again, now that it has its real height: sizing pinned the top edge of a window that was
  -- still the height it had last time (or never had one yet), which put it somewhere else on the first open
  self:Place()
  -- Sorting when the bags open tidies the real bags too, when something in them changed since the last time
  if M.SortMode() == "open" and M.NeedsTidy(self.key) then self:Sort(true) end
  -- (the bags window is open: another module's side panel can dock on it)
  if self.key == "bags" then UI.SetDockWindow(DOCK_NAME, self.win) end
end

-- Closed: the search clears, and new items count as seen (like Blizzard's bags)
function View:OnClosed()
  if self.closing then return end
  self.closing = true
  if self.key == "bags" then UI.SetDockWindow(DOCK_NAME, nil) end -- (a side panel docked on it goes with it)
  self.sortWaiting = nil
  if M.IsTidying(self.key) then -- a Sort in progress stops with its window (the other window's can go then)
    M.StopTidy(self.key)
    self:ShowSorting(false)
    StartWaitingSorts()
  end
  self:SetSearch("")
  if C_NewItems and C_NewItems.ClearAll then C_NewItems.ClearAll() end
  for _, button in pairs(self.buttons) do
    if button.rtNewGlow then SetNewGlow(button, false) end
  end
  if self.spec.onClose then self.spec.onClose(self) end
  self.closing = false
end

function View:Close()
  if not self.win then return end
  self.win:Hide()
  self:OnClosed() -- (OnHide does this too, for Esc)
end

function View:Toggle()
  if self:IsOpen() then self:Close() else self:Open() end
end

