-- TSM Bags: the window. Top row: search, Sort, settings, close (one line, TSM look). Then the sections (a
-- header over a grid of Blizzard item buttons, packed left to right; click a header to fold it), All items
-- (every slot in its bag spot), Keys, and your free slots + gold at the bottom.
-- The window's size is set when it opens and stays put while it's open; if more shows up than fits, the
-- sections scroll. It takes over B / the bag buttons / the bags opening at a vendor, mailbox or bank,
-- unless another bag addon is on.

local _, ns = ...
local Core, M = ns.Core, ns.TSMBags
local UI, Theme, TSM = Core.UI, Core.Theme, Core.TSM

local BUTTON, GAP = 37, 4
local CELL = BUTTON + GAP
local SMALL = 0.7 -- size of buttons in a small section (Keys), so the window stays compact
local PAD, ROW_H, TOP_H, BOTTOM_H, HEADER_H, SECTION_GAP = 10, 24, 34, 30, 16, 12
local UNIT_PAD, UNIT_GAP = 6, 8 -- inside each unit's box, and between boxes
M.GRID_X0 = UNIT_PAD -- where the first column starts (for the tests)

-- The window's width comes from your bag space: the column count (12-16) that fills All items' rows best
-- (fewest open spots in the last row; ties go wider, so it's less tall). Set when the bags open.
local MIN_COLS, MAX_COLS = 12, 16
local COLS, GRID_W, CONTENT_W, W
local function SetColumns(n)
  COLS = n
  GRID_W = COLS * CELL - GAP
  CONTENT_W = GRID_W + UNIT_PAD * 2
  W = CONTENT_W + PAD * 2 -- same padding both sides; the thin scrollbar sits inside the right padding
  M.COLS = n
end
SetColumns(13)

function M.BestColumns(slots)
  local best, bestLeft
  for cols = MIN_COLS, MAX_COLS do
    local left = (cols - slots % cols) % cols
    if not best or left < bestLeft or (left == bestLeft and cols > best) then best, bestLeft = cols, left end
  end
  return best
end
local MIN_H, MAX_SHARE = 160, 0.8

local win
local OnClosed -- (defined with M.Close below)
local SetNewGlow -- (defined before UpdateButton)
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

-- The button for a slot in a view: "top" (the sections; key "bag:slot") or "all" (All items; key
-- "a:bag:slot"). The same slot can have one of each.
local function ButtonKey(view, slotKey)
  return view == "all" and ("a:" .. slotKey) or slotKey
end
M.ButtonKey = ButtonKey

local function Button(view, bag, slot)
  local slotKey = bag .. ":" .. slot
  local key = ButtonKey(view, slotKey)
  local b = buttons[key]
  if b then return b end
  b = CreateFrame("ItemButton", nil, Holder(bag), "ContainerFrameItemButtonTemplate")
  b:SetID(slot)
  b:SetSize(BUTTON, BUTTON)
  b.bag, b.slot, b.key, b.slotKey, b.view = bag, slot, key, slotKey, view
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
  -- Hovering a new item: it's seen, the glow goes
  b:HookScript("OnEnter", Core.Guard(M, "clearing a new item's glow", function(self)
    if not self.rtNewGlow then return end
    if C_NewItems and C_NewItems.RemoveNewItem then C_NewItems.RemoveNewItem(self.bag, self.slot) end
    for _, view in ipairs({ "top", "all" }) do -- both of the slot's buttons
      local twin = buttons[ButtonKey(view, self.slotKey)]
      if twin then SetNewGlow(twin, false) end
    end
  end))
  buttons[key] = b
  return b
end

-- The new-item glow (Blizzard's texture + animations on the button): only on items WoW marks as just
-- looted, never on an empty slot, and not at all when the setting is off
SetNewGlow = function(b, show, quality)
  b.rtNewGlow = show and true or false
  local tex = b.NewItemTexture
  if type(tex) == "table" then
    if show then
      local atlas = NEW_ITEM_ATLAS_BY_QUALITY and quality and NEW_ITEM_ATLAS_BY_QUALITY[quality] or "bags-glow-white"
      if tex.SetAtlas then tex:SetAtlas(atlas) end
      tex:Show()
    else
      tex:Hide()
    end
  end
  if type(b.BattlepayItemTexture) == "table" then b.BattlepayItemTexture:Hide() end
  for _, anim in ipairs({ b.newitemglowAnim, b.flashAnim }) do
    if type(anim) == "table" then
      if show then
        if not anim:IsPlaying() then anim:Play() end
      else
        anim:Stop()
      end
    end
  end
end

function M.IsNewItem(bag, slot)
  return M.db.global.newItemGlow ~= false and C_NewItems and C_NewItems.IsNewItem
    and C_NewItems.IsNewItem(bag, slot) and true or false
end

-- Fills a button from its bag slot, the way the default bags do (an empty slot shows just its square)
local function UpdateButton(b)
  local info = C_Container.GetContainerItemInfo(b.bag, b.slot)
  Global("ClearItemButtonOverlay", b)
  SetNewGlow(b, info ~= nil and M.IsNewItem(b.bag, b.slot), info and info.quality)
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

-- How a square looks. Searching: matches normal with the accent outline, the rest dark (empty slots too).
-- Not searching: normal, except an All items square whose item is on show in an open section above (b.rtDup)
-- is dark, like a search miss. Nothing moves either way.
local function ApplySearch(b, item)
  local text = win.searchText or ""
  local match
  if text ~= "" then
    match = item ~= nil and M.MatchesSearch(item, text)
  else
    match = not b.rtDup
  end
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
-- Layout: every square sits on one shared column grid, so they're all the same distance apart. Units are
-- packed left to right in the player's order, each block a header over its squares; a block that doesn't
-- fit in the columns left on the line starts a new line. AH / Disenchant / Vendor show as three blocks
-- that fold together. A folded unit is just its header with a count. All items always shows every slot in
-- its bag spot. A small unit (Keys) gets its own line and smaller squares. Returns the content height.
-- ============================================================================

-- A section header: TSM's arrow + the label; click folds / unfolds its unit
local function Header(i)
  local h = headers[i]
  if not h then
    h = CreateFrame("Button", nil, win.child)
    h:SetHeight(HEADER_H - 2)
    h.caret = h:CreateTexture(nil, "ARTWORK")
    h.caret:SetPoint("LEFT", h, "LEFT", -2, 0)
    h.text = Theme.Text(h:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall"), "header")
    h.text:SetPoint("LEFT", h, "LEFT", 12, 0)
    h.text:SetPoint("RIGHT", h, "RIGHT", 0, 0)
    h.text:SetJustifyH("LEFT")
    h.text:SetWordWrap(false)
    h:SetScript("OnClick", Core.Guard(M, "folding a bag section", function(self)
      if not self.unitKey then return end
      M.ToggleCollapsed(self.unitKey)
      M.Refresh(false)
    end))
    h:SetScript("OnEnter", function(self) self.caret:SetVertexColor(Theme.Color("text")) end)
    h:SetScript("OnLeave", function(self) self.caret:SetVertexColor(Theme.Color("textDim")) end)
    headers[i] = h
  end
  return h
end

-- What's shown, in order: { label, keys, view, unit, small, folded }
local function Blocks(scan, order)
  local blocks = {}
  for _, u in ipairs(M.Units()) do
    if u.all then
      blocks[#blocks + 1] = { label = u.label, keys = M.IsCollapsed(u.key) and {} or M.allOrder, view = "all",
        unit = u, folded = M.IsCollapsed(u.key) }
    else
      local total = 0
      for _, part in ipairs(u.parts) do total = total + #order[part] end
      if total > 0 then
        if M.IsCollapsed(u.key) then
          blocks[#blocks + 1] = { label = ("%s (%d)"):format(u.label, total), keys = {}, unit = u, folded = true }
        else
          for _, part in ipairs(u.parts) do
            if #order[part] > 0 then
              blocks[#blocks + 1] = { label = M.sectionByKey[part].label, keys = order[part], view = "top", unit = u,
                small = u.small }
            end
          end
        end
      end
    end
  end
  return blocks
end

-- A unit's box: a light rounded box with the theme's outline, behind its header and squares
local unitBoxes = {}
M.unitBoxes = unitBoxes
local function UnitBox(i)
  local f = unitBoxes[i]
  if not f then
    f = CreateFrame("Frame", nil, win.child, UI.BACKDROP_TEMPLATE)
    f:SetFrameLevel(math.max(win.child:GetFrameLevel() or 1, 1))
    f:EnableMouse(false)
    unitBoxes[i] = f
  end
  UI.Box(f, 0.35, "box", "border", 4)
  return f
end

local function Layout(scan, order)
  local blocks = Blocks(scan, order)
  local col, y, lineH, used = 0, 0, 0, {}
  local unit, unitTop, boxN = nil, 0, 0
  local function NewLine()
    if col > 0 then col, y, lineH = 0, y - lineH - SECTION_GAP, 0 end
  end
  -- Each unit sits in its own box on its own line(s); only a unit's own blocks share a line
  local function FinishUnit()
    if not unit then return end
    local bottom = y - lineH - UNIT_PAD
    boxN = boxN + 1
    local box = UnitBox(boxN)
    box:ClearAllPoints()
    box:SetPoint("TOPLEFT", win.child, "TOPLEFT", 0, unitTop)
    box:SetSize(CONTENT_W, unitTop - bottom)
    box.unitKey = unit.key
    box:Show()
    col, y, lineH = 0, bottom - UNIT_GAP, 0
  end
  for n, block in ipairs(blocks) do
    if block.unit ~= unit then
      FinishUnit()
      unit, unitTop = block.unit, y
      y = y - UNIT_PAD
    end
    local keys = block.keys
    local scale = block.small and SMALL or 1
    local cell = CELL * scale
    local cols
    if block.small or block.view == "all" then -- their own line(s)
      NewLine()
      cols = block.small and math.max(1, math.floor((GRID_W + GAP * scale) / cell)) or COLS
    elseif block.folded then -- room for the header
      cols = math.min(COLS, math.max(2, math.ceil((#block.label * 6 + 16) / CELL)))
      if col + cols > COLS then NewLine() end
    else
      cols = math.min(#keys, COLS)
      if col + cols > COLS then NewLine() end
    end
    local x = UNIT_PAD + col * CELL
    local h = Header(n)
    h.unitKey = block.unit.key
    h:ClearAllPoints()
    h:SetPoint("TOPLEFT", win.child, "TOPLEFT", x, y)
    h:SetWidth(block.small and GRID_W or (cols * CELL - GAP))
    h.text:SetText(block.label)
    UI.SetIcon(h.caret, block.folded and "caretRight" or "caretDown", "textDim")
    h:Show()
    for k, key in ipairs(keys) do
      local item = scan.byKey[key]
      local bag, slot = key:match("^(-?%d+):(%d+)$")
      local b = Button(block.view, tonumber(bag), tonumber(slot))
      local c, r = (k - 1) % cols, math.floor((k - 1) / cols)
      b.rtDup = block.view == "all" and M.ShownAbove(item) or false
      b:SetScale(scale)
      b:ClearAllPoints()
      -- (a scaled button's offsets are in its own scale)
      b:SetPoint("TOPLEFT", win.child, "TOPLEFT", (x + c * cell) / scale, (y - HEADER_H - r * cell) / scale)
      UpdateButton(b)
      ApplySearch(b, item)
      b:Show()
      used[b.key] = true
    end
    -- (a short last row in All items just leaves the rest of that row open)
    local rows = math.ceil(#keys / cols)
    lineH = math.max(lineH, rows > 0 and (HEADER_H + rows * cell - GAP * scale) or HEADER_H)
    col = (block.small or block.view == "all") and COLS or (col + cols)
  end
  FinishUnit()
  for i = boxN + 1, #unitBoxes do unitBoxes[i]:Hide() end
  for i = #blocks + 1, #headers do headers[i]:Hide() end
  for key, b in pairs(buttons) do
    if not used[key] then b:Hide() end
  end
  return boxN > 0 and -(y + UNIT_GAP) or 0
end

-- ============================================================================
-- Refresh
-- ============================================================================

local function FooterText(scan)
  local free = ("%d free"):format(scan.free)
  if scan.reagentFree > 0 then free = free .. ("  |cff999999+%d reagent|r"):format(scan.reagentFree) end
  return free
end

local function MoneyText(copper)
  if GetMoneyString then return GetMoneyString(copper, true) end
  return TSM.Money(copper)
end

local function Money()
  return MoneyText(GetMoney and GetMoney() or 0)
end

-- Gold on every character of this realm + faction (from TSM's saved data; this character's is live):
-- realmFaction, { { name, copper, me }, ... } richest first (characters with none left out), total
function M.Gold()
  local rf, me = Core.RealmFaction(), Core.PlayerFullName()
  local live = GetMoney and GetMoney() or nil
  local list, found = {}, false
  for _, c in ipairs(TSM.CharacterGold(rf)) do
    if c.name == me then
      found = true
      list[#list + 1] = { name = c.name, copper = live or c.copper, me = true }
    elseif c.copper > 0 then
      list[#list + 1] = { name = c.name, copper = c.copper }
    end
  end
  if not found and live then list[#list + 1] = { name = me, copper = live, me = true } end
  table.sort(list, function(a, b)
    if a.copper ~= b.copper then return a.copper > b.copper end
    return a.name < b.name
  end)
  local total = 0
  for _, c in ipairs(list) do total = total + c.copper end
  return rf, list, total
end

local function GoldTooltip(tt)
  local rf, list, total = M.Gold()
  tt:AddLine("Gold on " .. rf)
  for _, c in ipairs(list) do
    if c.me then
      tt:AddDoubleLine(c.name, MoneyText(c.copper), 1, 0.82, 0, 1, 1, 1)
    else
      tt:AddDoubleLine(c.name, MoneyText(c.copper), 1, 1, 1, 1, 1, 1)
    end
  end
  tt:AddDoubleLine("Total", MoneyText(total), 1, 0.82, 0, 1, 1, 1)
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
  if fit then -- width from your bag space, only when the bags open (it never jumps while open)
    SetColumns(M.BestColumns(#scan.all))
    win:SetWidth(W)
    win.child:SetWidth(CONTENT_W)
  end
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
    if b:IsShown() then ApplySearch(b, M.scan.byKey[b.slotKey]) end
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
      tt:AddLine("Orders each section and All items by item type. Items don't move in your real bags.", 1, 1, 1, true)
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

  win.scroll, win.child = UI.ScrollList(win, CONTENT_W)
  win.scroll:SetPoint("TOPLEFT", win, "TOPLEFT", PAD, -TOP_H - PAD)
  win.scroll:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", -PAD, BOTTOM_H)

  -- Bottom: free slots and your gold
  win.free = Theme.Text(win:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
  win.free:SetPoint("BOTTOMLEFT", win, "BOTTOMLEFT", PAD, 12)
  -- Your gold; hover: every character's on this realm + faction
  local gold = CreateFrame("Frame", nil, win)
  gold:SetSize(220, 20)
  gold:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", -PAD, 8)
  gold:EnableMouse(true)
  win.money = Theme.Text(gold:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
  win.money:SetPoint("RIGHT", gold, "RIGHT", 0, 0)
  gold:SetScript("OnEnter", function(self)
    Core.Tooltip.Show(self, GoldTooltip, { module = M, context = "showing your gold" })
  end)
  gold:SetScript("OnLeave", function() Core.Tooltip.Hide() end)
  win.goldTile = gold

  -- Closing clears the search (the bags always open showing everything) and new items' glow
  win:SetScript("OnHide", Core.Guard(M, "closing your bags", function() OnClosed() end))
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

-- Closing the bags: the search clears, and new items count as seen (like Blizzard's bags)
OnClosed = function()
  SetSearch("")
  if C_NewItems and C_NewItems.ClearAll then C_NewItems.ClearAll() end
  for _, b in pairs(buttons) do
    if b.rtNewGlow then SetNewGlow(b, false) end
  end
end

function M.Close()
  if not win then return end
  win:Hide()
  OnClosed() -- (OnHide does this too, for Esc)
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
    if not (bag and slot) then return end
    for _, view in ipairs({ "top", "all" }) do -- both of the slot's buttons
      local b = buttons[ButtonKey(view, bag .. ":" .. slot)]
      if b and b:IsShown() then UpdateButton(b) end
    end
  end, "updating a bag slot")
  M:RegisterEvent("BAG_UPDATE_COOLDOWN", function()
    if not M.IsOpen() then return end
    for _, b in pairs(buttons) do
      if b:IsShown() then UpdateButton(b) end
    end
  end, "updating item cooldowns")
  M:RegisterEvent("EQUIPMENT_SETS_CHANGED", function()
    if M.IsOpen() then M.Refresh(true) else M.dirty = true end
  end, "updating your equipment sets")
  M:RegisterEvent("PLAYER_MONEY", function()
    if M.IsOpen() then win.money:SetText(Money()) end
  end, "updating your gold")
end
