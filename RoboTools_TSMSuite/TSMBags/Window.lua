-- TSM Bags: the window. Search + Sort on top, the sections (a header over a grid of Blizzard item buttons,
-- packed left to right), and "N free" + your gold at the bottom. TSM look (Core.Theme).
-- The window's size is set when it opens and stays put while it's open; if more items show up than fit,
-- the sections scroll. It takes over B / the bag buttons / the bags opening at a vendor, mailbox or bank,
-- unless another bag addon is on.

local _, ns = ...
local Core, M = ns.Core, ns.TSMBags
local UI, Theme, TSM = Core.UI, Core.Theme, Core.TSM

local BUTTON, GAP = 37, 4
local CELL = BUTTON + GAP
local COLS = 12
local GRID_W = COLS * CELL - GAP
local PAD, TOP_H, BOTTOM_H, HEADER_H, SECTION_GAP = 10, 40, 30, 16, 12
local W = GRID_W + PAD * 2 + 10 -- room on the right for the scrollbar
local MIN_H, MAX_SHARE = 160, 0.8

local win
local buttons = {} -- "bag:slot" -> item button
local holders = {} -- bag -> the frame whose ID is the bag (Blizzard's buttons read their bag from it)
local headers = {}
M.buttons, M.headers = buttons, headers

local function Call(obj, method, ...)
  local fn = obj and obj[method]
  if type(fn) == "function" then return fn(obj, ...) end
end

local function Global(name, ...)
  local fn = _G[name]
  if type(fn) == "function" then return fn(...) end
end

-- ============================================================================
-- Item buttons
-- ============================================================================

local function Holder(bag)
  local h = holders[bag]
  if not h then
    h = CreateFrame("Frame", nil, win.child)
    h:SetID(bag)
    h:SetAllPoints(win.child)
    holders[bag] = h
  end
  return h
end

local function Button(bag, slot)
  local key = bag .. ":" .. slot
  local b = buttons[key]
  if b then return b end
  b = CreateFrame("ItemButton", nil, Holder(bag), "ContainerFrameItemButtonTemplate")
  b:SetID(slot)
  b:SetSize(BUTTON, BUTTON)
  b.bag, b.slot, b.key = bag, slot, key
  -- A thin outline in TSM's accent color, shown on search matches
  local outline = CreateFrame("Frame", nil, b, UI.BACKDROP_TEMPLATE)
  outline:SetPoint("TOPLEFT", -2, 2)
  outline:SetPoint("BOTTOMRIGHT", 2, -2)
  if outline.SetBackdrop then
    outline:SetBackdrop({ edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
  end
  outline:Hide()
  b.rtOutline = outline
  buttons[key] = b
  return b
end

-- Fills a button from the bag slot, the way the default bags do
local function UpdateButton(b)
  local info = C_Container.GetContainerItemInfo(b.bag, b.slot)
  if not info then
    b:Hide()
    return
  end
  Global("ClearItemButtonOverlay", b)
  Call(b, "SetHasItem", info.iconFileID)
  if b.icon then b.icon:SetTexture(info.iconFileID) end
  Global("SetItemButtonCount", b, info.stackCount, (info.stackCount or 0) > 9999)
  Global("SetItemButtonDesaturated", b, info.isLocked)
  if b.SetItemButtonQuality then
    b:SetItemButtonQuality(info.quality, info.hyperlink, false, info.isBound)
  else
    Global("SetItemButtonQuality", b, info.quality, info.hyperlink)
  end
  Call(b, "UpdateJunkItem", info.quality, info.hasNoValue)
  Call(b, "SetReadable", info.isReadable)
  if C_Container.GetContainerItemQuestInfo then
    local q = C_Container.GetContainerItemQuestInfo(b.bag, b.slot)
    if q then Call(b, "UpdateQuestItem", q.isQuestItem, q.questID, q.isActive) end
  end
  if b.Cooldown and C_Container.GetContainerItemCooldown then
    local start, duration, enable = C_Container.GetContainerItemCooldown(b.bag, b.slot)
    if enable and enable ~= 0 and (start or 0) > 0 and (duration or 0) > 0 then
      b.Cooldown:SetCooldown(start, duration)
      b.Cooldown:Show()
    else
      b.Cooldown:Hide()
    end
  end
  Call(b, "UpdateItemContextMatching")
end

-- Search: matches look normal with the accent outline, the rest go dark. Nothing moves.
local function ApplySearch(b, item)
  local text = win.searchText or ""
  local match = M.MatchesSearch(item, text)
  if b.SetMatchesSearch then b:SetMatchesSearch(match) else b:SetAlpha(match and 1 or 0.3) end
  local outline = b.rtOutline
  if text ~= "" and match then
    if outline.SetBackdropBorderColor then outline:SetBackdropBorderColor(Theme.Color("accent")) end
    outline:Show()
  else
    outline:Hide()
  end
  b.rtMatch = match
end

-- ============================================================================
-- Layout: sections packed left to right, each a header over a grid; a section wider than what's left on
-- the line starts a new line. Returns the content height.
-- ============================================================================

local function Header(i)
  local h = headers[i]
  if not h then
    h = Theme.Text(win.child:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall"), "header")
    h:SetJustifyH("LEFT")
    h:SetWordWrap(false)
    headers[i] = h
  end
  return h
end

local function Layout(scan, order)
  local sections = M.Sections()
  local x, y, lineH, used = 0, 0, 0, {}
  local headerN = 0
  for i, keys in ipairs(order) do
    if #keys > 0 then
      local cols = math.min(#keys, COLS)
      local blockW = cols * CELL - GAP
      if x > 0 and x + blockW > GRID_W then
        x, y, lineH = 0, y - lineH - SECTION_GAP, 0
      end
      headerN = headerN + 1
      local h = Header(headerN)
      h:ClearAllPoints()
      h:SetPoint("TOPLEFT", win.child, "TOPLEFT", x, y)
      h:SetWidth(math.max(blockW, CELL - GAP))
      h:SetText(sections[i].label)
      h:Show()
      for n, key in ipairs(keys) do
        local item = scan.byKey[key]
        local b = Button(item.bag, item.slot)
        local col, row = (n - 1) % cols, math.floor((n - 1) / cols)
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", win.child, "TOPLEFT", x + col * CELL, y - HEADER_H - row * CELL)
        UpdateButton(b)
        ApplySearch(b, item)
        b:Show()
        used[key] = true
      end
      local rows = math.ceil(#keys / cols)
      lineH = math.max(lineH, HEADER_H + rows * CELL - GAP)
      x = x + blockW + SECTION_GAP
      if cols == COLS then x = GRID_W end -- a full-width section ends its line
    end
  end
  for i = headerN + 1, #headers do headers[i]:Hide() end
  for key, b in pairs(buttons) do
    if not used[key] then b:Hide() end
  end
  return -y + lineH
end

-- ============================================================================
-- Refresh
-- ============================================================================

local function FooterText(scan)
  local free = ("%d free"):format(scan.free)
  if scan.reagentFree > 0 then free = free .. ("  |cff999999+%d reagent|r"):format(scan.reagentFree) end
  return free
end

local function Money()
  local copper = GetMoney and GetMoney() or 0
  if GetMoneyString then return GetMoneyString(copper, true) end
  return TSM.Money(copper)
end

-- Redraws from the bags. sort = re-sort (else items keep their spots). fit = size the window to the content
-- (only when it opens, so it never jumps while open).
function M.Refresh(sort, fit)
  if not (win and win:IsShown()) then
    M.dirty = true
    return
  end
  M.dirty = false
  if sort then M.ClearCache() end
  local scan = M.Scan()
  M.scan = scan
  local order = M.Arrange(scan, sort)
  local contentH = Layout(scan, order)
  UI.SetListHeight(win.scroll, win.child, contentH)
  if fit then
    local maxH = (UIParent and UIParent.GetHeight and UIParent:GetHeight() or 768) * MAX_SHARE
    if type(maxH) ~= "number" then maxH = 600 end
    win:SetHeight(math.min(math.max(TOP_H + contentH + BOTTOM_H + PAD * 2, MIN_H), maxH))
  end
  win.free:SetText(FooterText(scan))
  win.money:SetText(Money())
  local missing = M.MissingSources()
  win.note:SetText(#missing > 0 and ("|cffff6060No TSM source %s. Quick Setup adds it.|r"):format(missing[1]) or "")
end

-- Re-checks the search on every shown item (no layout change)
function M.ApplySearch()
  if not (win and M.scan) then return end
  for key, b in pairs(buttons) do
    local item = M.scan.byKey[key]
    if item and b:IsShown() then ApplySearch(b, item) end
  end
end

-- ============================================================================
-- The free-slots tile: drop an item on it to put it in the first free slot
-- ============================================================================

local function FirstFreeSlot()
  local fallback
  for _, bag in ipairs(M.BagIDs()) do
    if not M.IsKeyring(bag) then
      for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
        if not C_Container.GetContainerItemInfo(bag, slot) then
          if not M.IsReagentBag(bag) then return bag, slot end
          fallback = fallback or { bag, slot }
        end
      end
    end
  end
  if fallback then return fallback[1], fallback[2] end
end

local function DropOnFree()
  if not (CursorHasItem and CursorHasItem()) then return end
  local bag, slot = FirstFreeSlot()
  if bag then C_Container.PickupContainerItem(bag, slot) end
end

-- ============================================================================
-- The window
-- ============================================================================

local function CreateSearch()
  local search = CreateFrame("EditBox", nil, win, UI.BACKDROP_TEMPLATE)
  win.search = search
  search:SetHeight(24)
  search:SetPoint("TOPLEFT", win, "TOPLEFT", PAD, -PAD)
  search:SetPoint("TOPRIGHT", win, "TOPRIGHT", -PAD - 64 - 30, -PAD)
  search:SetAutoFocus(false)
  UI.Box(search, 1, "box", "border", 4)
  local font = Theme.Font("text")
  if font then search:SetFontObject(font) end
  search:SetTextColor(Theme.Color("text"))
  search:SetTextInsets(24, 24, 0, 0)
  search.icon = search:CreateTexture(nil, "ARTWORK")
  search.icon:SetPoint("LEFT", search, "LEFT", 6, 0)
  UI.SetIcon(search.icon, "search", "textDim")
  search.hint = Theme.Text(search:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  search.hint:SetPoint("LEFT", search, "LEFT", 24, 0)
  search.hint:SetText("Search")
  local clear = CreateFrame("Button", nil, search)
  clear:SetSize(16, 16)
  clear:SetPoint("RIGHT", search, "RIGHT", -6, 0)
  clear.tex = clear:CreateTexture(nil, "ARTWORK")
  clear.tex:SetPoint("CENTER")
  UI.SetIcon(clear.tex, "close", "textDim")
  clear:Hide()
  search.clear = clear
  local function Changed(self)
    local text = strtrim(self:GetText() or ""):lower()
    self.hint:SetShown(text == "")
    clear:SetShown(text ~= "")
    win.searchText = text
    M.ApplySearch()
  end
  search:SetScript("OnTextChanged", Core.Guard(M, "searching your bags", Changed))
  search:SetScript("OnEscapePressed", function(self)
    self:SetText("")
    Changed(self)
    self:ClearFocus()
  end)
  search:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
  clear:SetScript("OnClick", Core.Guard(M, "clearing the bag search", function()
    search:SetText("")
    Changed(search)
  end))
end

local function CreateWindow()
  win = CreateFrame("Frame", "RoboToolsTSMBags", UIParent, UI.BACKDROP_TEMPLATE)
  M.win = win
  win:SetSize(W, 400)
  win:SetFrameStrata("MEDIUM")
  win:SetToplevel(true)
  win:SetClampedToScreen(true)
  win:EnableMouse(true)
  win:SetMovable(true)
  win:RegisterForDrag("LeftButton")
  win:SetScript("OnDragStart", win.StartMoving)
  win:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local point, _, _, x, y = self:GetPoint()
    M.db.global.point = { point, x, y }
  end)
  win:Hide()
  if UISpecialFrames then table.insert(UISpecialFrames, "RoboToolsTSMBags") end -- Esc closes it

  CreateSearch()
  local close = CreateFrame("Button", nil, win, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", win, "TOPRIGHT", -2, -4)
  close:SetScript("OnClick", function() M.Close() end)
  win.sort = UI.Button(win, 64, 24)
  win.sort:SetText("Sort")
  win.sort:SetPoint("RIGHT", close, "LEFT", -4, 0)
  win.sort:SetScript("OnClick", Core.Guard(M, "sorting your bags", function() M.Refresh(true) end))
  win.sort:HookScript("OnEnter", function(self)
    Core.Tooltip.Show(self, function(tt)
      tt:AddLine("Sort")
      tt:AddLine("Orders each section by item type. Items don't move in your real bags.", 1, 1, 1, true)
    end, { module = M, context = "explaining Sort" })
  end)
  win.sort:HookScript("OnLeave", function() Core.Tooltip.Hide() end)

  win.note = win:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
  win.note:SetPoint("TOPLEFT", win.search, "BOTTOMLEFT", 2, -2)

  win.scroll, win.child = UI.ScrollList(win, GRID_W)
  win.scroll:SetPoint("TOPLEFT", win, "TOPLEFT", PAD, -TOP_H - PAD)
  win.scroll:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", -PAD - 10, BOTTOM_H)

  -- Bottom: the free-slots tile (drop an item on it) and your gold
  local free = CreateFrame("Button", nil, win)
  free:SetSize(160, 20)
  free:SetPoint("BOTTOMLEFT", win, "BOTTOMLEFT", PAD, 8)
  win.free = Theme.Text(free:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
  win.free:SetPoint("LEFT", free, "LEFT", 0, 0)
  win.freeTile = free
  free:SetScript("OnReceiveDrag", Core.Guard(M, "putting an item in a free slot", DropOnFree))
  free:SetScript("OnClick", Core.Guard(M, "putting an item in a free slot", DropOnFree))
  free:SetScript("OnEnter", function(self)
    Core.Tooltip.Show(self, function(tt)
      tt:AddLine("Free slots")
      tt:AddLine("Drop an item here to put it in a free slot.", 1, 1, 1, true)
    end, { module = M, context = "explaining free slots" })
  end)
  free:SetScript("OnLeave", function() Core.Tooltip.Hide() end)
  win.money = Theme.Text(win:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
  win.money:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", -PAD, 12)
end

local function Place()
  win:ClearAllPoints()
  local p = M.db.global.point
  if type(p) == "table" and type(p[1]) == "string" then
    win:SetPoint(p[1], UIParent, p[1], tonumber(p[2]) or 0, tonumber(p[3]) or 0)
  else
    win:SetPoint("BOTTOMRIGHT", UIParent, "BOTTOMRIGHT", -60, 120)
  end
end

function M.IsOpen()
  return win ~= nil and win:IsShown()
end

function M.Open()
  if not win then CreateWindow() end
  if win:IsShown() then return end
  Theme.Refresh()
  UI.Box(win, UI.Opacity(), "bg", false, 6)
  Place()
  win:Show()
  M.Refresh(M.db.global.autoSort == "open" or M.order == nil, true)
end

function M.Close()
  if win then win:Hide() end
end

function M.Toggle()
  if M.IsOpen() then M.Close() else M.Open() end
end

-- ============================================================================
-- Taking over the bags (B, the bag buttons, vendor / mailbox / bank opening them)
-- ============================================================================

local function HideDefaultBags()
  local hidden = CreateFrame("Frame")
  hidden:Hide()
  for i = 1, 6 do
    local f = _G["ContainerFrame" .. i]
    if f and f.SetParent then f:SetParent(hidden) end
  end
  if ContainerFrameCombinedBags and ContainerFrameCombinedBags.SetParent then
    ContainerFrameCombinedBags:SetParent(hidden)
  end
end

-- Several of Blizzard's bag functions call each other; one key press toggles once
local lastToggle
local function ToggleOnce()
  local now = GetTime and GetTime() or 0
  if lastToggle == now then return end
  lastToggle = now
  M.Toggle()
end

-- Opening / closing from inside Open/CloseAllBags is handled by those hooks
local function FromAllBags()
  local stack = debugstack and debugstack() or ""
  return stack:find("OpenAllBags", 1, true) or stack:find("CloseAllBags", 1, true)
end

function M.EnableBags()
  M.otherAddon = M.OtherBagAddon()
  if M.otherAddon then return end -- another bag addon owns the bags
  HideDefaultBags()
  ToggleAllBags = Core.Guard(M, "opening your bags", ToggleOnce)
  local function Hook(name, fn)
    if type(_G[name]) == "function" and hooksecurefunc then hooksecurefunc(name, Core.Guard(M, "opening your bags", fn)) end
  end
  Hook("ToggleBackpack", function() if not FromAllBags() then ToggleOnce() end end)
  Hook("ToggleBag", function() if not FromAllBags() then ToggleOnce() end end)
  Hook("OpenAllBags", function() M.Open() end)
  Hook("CloseAllBags", function() M.Close() end)
  Hook("OpenBackpack", function() if not FromAllBags() then M.Open() end end)

  M:RegisterEvent("BAG_UPDATE_DELAYED", function()
    if M.IsOpen() then M.Refresh(M.db.global.autoSort == "live") else M.dirty = true end
  end, "updating your bags")
  M:RegisterEvent("ITEM_LOCK_CHANGED", function(_, bag, slot)
    local b = bag and slot and buttons[bag .. ":" .. slot]
    if b and b:IsShown() then UpdateButton(b) end
  end, "updating a bag slot")
  M:RegisterEvent("BAG_UPDATE_COOLDOWN", function()
    if not M.IsOpen() then return end
    for _, b in pairs(buttons) do
      if b:IsShown() then UpdateButton(b) end
    end
  end, "updating item cooldowns")
  M:RegisterEvent("PLAYER_MONEY", function()
    if M.IsOpen() then win.money:SetText(Money()) end
  end, "updating your gold")
end
