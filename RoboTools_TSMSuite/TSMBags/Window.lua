-- TSM Bags: the window. Top row: search, Sort, settings, close (one line, TSM look). Then the sections (a
-- header over a grid of Blizzard item buttons, packed left to right) with the empty slots last, and your
-- free slots + gold at the bottom.
-- The window's size is set when it opens and stays put while it's open; if more shows up than fits, the
-- sections scroll. It takes over B / the bag buttons / the bags opening at a vendor, mailbox or bank,
-- unless another bag addon is on.

local _, ns = ...
local Core, M = ns.Core, ns.TSMBags
local UI, Theme, TSM = Core.UI, Core.Theme, Core.TSM

local BUTTON, GAP = 37, 4
local CELL = BUTTON + GAP
local COLS = 12
local GRID_W = COLS * CELL - GAP
local PAD, ROW_H, TOP_H, BOTTOM_H, HEADER_H, SECTION_GAP = 10, 24, 34, 30, 16, 12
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
-- Item buttons (empty slots too: drop an item on one to put it there)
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

-- The slot's square: the theme's outline color with the box color 1px inside, behind the item
local function PaintSlot(b)
  b.rtEdge:SetColorTexture(Theme.Color("border"))
  b.rtFill:SetColorTexture(Theme.Color("box"))
end

local function Button(bag, slot)
  local key = bag .. ":" .. slot
  local b = buttons[key]
  if b then return b end
  b = CreateFrame("ItemButton", nil, Holder(bag), "ContainerFrameItemButtonTemplate")
  b:SetID(slot)
  b:SetSize(BUTTON, BUTTON)
  b.bag, b.slot, b.key = bag, slot, key
  b.rtEdge = b:CreateTexture(nil, "BACKGROUND", nil, -8)
  b.rtEdge:SetAllPoints()
  b.rtFill = b:CreateTexture(nil, "BACKGROUND", nil, -7)
  b.rtFill:SetPoint("TOPLEFT", 1, -1)
  b.rtFill:SetPoint("BOTTOMRIGHT", -1, 1)
  PaintSlot(b)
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

-- Fills a button from its bag slot, the way the default bags do (an empty slot shows just its square)
local function UpdateButton(b)
  local info = C_Container.GetContainerItemInfo(b.bag, b.slot)
  Global("ClearItemButtonOverlay", b)
  if not info then
    Call(b, "SetHasItem", nil)
    if b.icon then b.icon:SetTexture(nil) end
    Global("SetItemButtonCount", b, 0)
    Global("SetItemButtonDesaturated", b, false)
    if b.SetItemButtonQuality then b:SetItemButtonQuality(nil) else Global("SetItemButtonQuality", b, nil) end
    Call(b, "UpdateQuestItem", false, nil, nil)
    if type(b.Cooldown) == "table" then b.Cooldown:Hide() end
    b.rtEmpty = true
    return
  end
  b.rtEmpty = false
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
  if type(b.Cooldown) == "table" and C_Container.GetContainerItemCooldown then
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

-- Search: matches look normal with the accent outline, the rest go dark (empty slots too). Nothing moves.
local function ApplySearch(b, item)
  local text = win.searchText or ""
  local match = (item and M.MatchesSearch(item, text)) or (not item and text == "")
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
-- the line starts a new line. The empty slots come last. Returns the content height.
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
  local blocks = {}
  for i, keys in ipairs(order) do
    if #keys > 0 then blocks[#blocks + 1] = { label = sections[i].label, keys = keys } end
  end
  if #scan.empty > 0 then blocks[#blocks + 1] = { label = M.EMPTY_LABEL, keys = scan.empty } end

  local x, y, lineH, used = 0, 0, 0, {}
  for n, block in ipairs(blocks) do
    local keys = block.keys
    local cols = math.min(#keys, COLS)
    local blockW = cols * CELL - GAP
    if x > 0 and x + blockW > GRID_W then
      x, y, lineH = 0, y - lineH - SECTION_GAP, 0
    end
    local h = Header(n)
    h:ClearAllPoints()
    h:SetPoint("TOPLEFT", win.child, "TOPLEFT", x, y)
    h:SetWidth(math.max(blockW, CELL - GAP))
    h:SetText(block.label)
    h:Show()
    for k, key in ipairs(keys) do
      local item = scan.byKey[key]
      local bag, slot = key:match("^(-?%d+):(%d+)$")
      local b = Button(tonumber(bag), tonumber(slot))
      local col, row = (k - 1) % cols, math.floor((k - 1) / cols)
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
  for i = #blocks + 1, #headers do headers[i]:Hide() end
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

-- Re-checks the search on every shown slot (no layout change)
function M.ApplySearch()
  if not (win and M.scan) then return end
  for key, b in pairs(buttons) do
    if b:IsShown() then ApplySearch(b, M.scan.byKey[key]) end
  end
end

-- ============================================================================
-- The window
-- ============================================================================

local function SetSearch(text)
  local search = win.search
  search:SetText(text)
  text = strtrim(text or ""):lower()
  search.hint:SetShown(text == "")
  search.clear:SetShown(text ~= "")
  win.searchText = text
  M.ApplySearch()
end
M.SetSearch = function(text) if win then SetSearch(text) end end

local function CreateTopRow()
  -- Right to left: close, settings, Sort; the search box takes the rest. All one height, one line.
  win.close = UI.IconButton(win, ROW_H, "close", nil, nil, M)
  win.close:SetPoint("TOPRIGHT", win, "TOPRIGHT", -PAD, -PAD)
  win.close:SetScript("OnClick", function() M.Close() end)
  win.settings = UI.IconButton(win, ROW_H, "configure", "Settings", "Open TSM Bags' settings.", M)
  win.settings:SetPoint("RIGHT", win.close, "LEFT", -4, 0)
  win.settings:SetScript("OnClick", Core.Guard(M, "opening TSM Bags' settings", function() M.OpenSettings() end))
  win.sort = UI.Button(win, 64, ROW_H)
  win.sort:SetText("Sort")
  win.sort:SetPoint("RIGHT", win.settings, "LEFT", -4, 0)
  win.sort:SetScript("OnClick", Core.Guard(M, "sorting your bags", function() M.Refresh(true) end))
  win.sort:HookScript("OnEnter", function(self)
    Core.Tooltip.Show(self, function(tt)
      tt:AddLine("Sort")
      tt:AddLine("Orders each section by item type. Items don't move in your real bags.", 1, 1, 1, true)
    end, { module = M, context = "explaining Sort" })
  end)
  win.sort:HookScript("OnLeave", function() Core.Tooltip.Hide() end)

  local search = CreateFrame("EditBox", nil, win, UI.BACKDROP_TEMPLATE)
  win.search = search
  search:SetHeight(ROW_H)
  search:SetPoint("TOPLEFT", win, "TOPLEFT", PAD, -PAD)
  search:SetPoint("RIGHT", win.sort, "LEFT", -6, 0)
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
  search:SetScript("OnTextChanged", Core.Guard(M, "searching your bags", function(self, user)
    if user then SetSearch(self:GetText()) end
  end))
  search:SetScript("OnEscapePressed", function(self)
    SetSearch("")
    self:ClearFocus()
  end)
  search:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
  clear:SetScript("OnClick", Core.Guard(M, "clearing the bag search", function() SetSearch("") end))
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

  CreateTopRow()
  win.note = win:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
  win.note:SetPoint("TOPLEFT", win.search, "BOTTOMLEFT", 2, -1)

  win.scroll, win.child = UI.ScrollList(win, GRID_W)
  win.scroll:SetPoint("TOPLEFT", win, "TOPLEFT", PAD, -TOP_H - PAD)
  win.scroll:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", -PAD - 10, BOTTOM_H)

  -- Bottom: free slots and your gold
  win.free = Theme.Text(win:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
  win.free:SetPoint("BOTTOMLEFT", win, "BOTTOMLEFT", PAD, 12)
  win.money = Theme.Text(win:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
  win.money:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", -PAD, 12)

  -- Closing clears the search, so the bags always open showing everything
  win:SetScript("OnHide", function() SetSearch("") end)
  Theme.OnRefresh(function()
    for _, b in pairs(buttons) do PaintSlot(b) end
  end)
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
  if not win then return end
  win:Hide()
  SetSearch("") -- (OnHide does this too, for Esc)
end

function M.Toggle()
  if M.IsOpen() then M.Close() else M.Open() end
end

-- The settings button: TSM Bags' page (the game's settings can't open in combat)
function M.OpenSettings()
  if InCombatLockdown and InCombatLockdown() then
    M:Print("Settings open after combat.")
    return
  end
  if M.optionsPage then M.optionsPage:Open() end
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
