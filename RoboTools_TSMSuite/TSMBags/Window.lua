-- RoboTools Bags: the windows. The bags and the bank are two views made the same way (M.NewView), so they look and
-- work exactly alike. Top row: search, (bank: Buy tab), Sort, settings, close (one line, TSM look). Then the
-- sections (a header over a grid of Blizzard item buttons; click a header to fold it), All items (every slot,
-- sorted, each square keeping its spot between sorts), Keys, and free slots + gold at the bottom.
-- A window's size is set when it opens and stays put while it's open; if more shows up than fits, the
-- sections scroll. The bags take over B / the bag buttons / a vendor, mailbox or bank opening them; the bank
-- takes over the banker's window. Neither does anything while another bag addon is on.

local _, ns = ...
local Core, M = ns.Core, ns.TSMBags
local UI, Theme = Core.UI, Core.Theme

local BUTTON, GAP = 37, 4
local CELL = BUTTON + GAP
local SMALL = 0.7 -- size of buttons in a small section (Keys), so the window stays compact
local PAD, ROW_H, HEADER_H, SECTION_GAP = 10, Theme.SIZE.tsmRow, 16, 12
-- Top: an open strip with the window's name (grab it to drag the window), then one row with search, Buy tab
-- (bank), Sort, settings and close, then the boxes. Bottom: a row with free slots, a warning and gold, 12px
-- off the edge. Rows are 24px, 8px from the boxes.
local EDGE, ROW_GAP = 12, 8
local DRAG_H = 26 -- the open strip at the top
local SEARCH_TOP = DRAG_H -- the row's distance from the top edge
local TOP_BAND = SEARCH_TOP + ROW_H + ROW_GAP -- where the sections start
local BAND = EDGE + ROW_H + ROW_GAP -- the bottom band: where the sections end
local UNIT_PAD, UNIT_GAP = 6, 8 -- inside each unit's box, and between boxes
local HEADER_INDENT = 12 -- a header's name starts right of its fold arrow
local HEADING_GAP = 4 -- under a container's own header, before its sections' labels
local UNIT_ALPHA = 0.35 -- how solid a unit's box is over the window
local BUY_W = 90 -- the bank's Buy tab button (clients where bank tabs are real tabs)
local STRIP_PAD = 6 -- inside the bank's bag slot strip, around its squares
-- An equipment set item's corner mark: a grey shield with a thin dark edge. The game's item icons have a
-- border drawn in; SET_MARK_CROP cuts it off.
local SET_MARK, SET_MARK_EDGE, SET_MARK_ALPHA, SET_MARK_CROP = 13, 1, 0.65, 0.08
M.GRID_X0 = UNIT_PAD -- where the first column starts (for the tests)
local MIN_H, MAX_SHARE = 160, 0.8
local SORTING_ALPHA = 0.5 -- the squares while a Sort is moving items in the real bags (they can't be clicked then)

-- A window's width comes from its slot count: the column count (12-16) that fills All items' rows best
-- (fewest open spots in the last row; ties go wider, so it's less tall). Set when the window opens.
local MIN_COLS, MAX_COLS = 12, 16
function M.BestColumns(slots)
  local best, bestLeft
  for cols = MIN_COLS, MAX_COLS do
    local left = (cols - slots % cols) % cols
    if not best or left < bestLeft or (left == bestLeft and cols > best) then best, bestLeft = cols, left end
  end
  return best
end

local function Call(obj, method, ...)
  local fn = obj and obj[method]
  if type(fn) == "function" then return fn(obj, ...) end
end

local function Global(name, ...)
  local fn = _G[name]
  if type(fn) == "function" then return fn(...) end
end

-- ============================================================================
-- Item buttons: shared look and fill (empty slots too: drop an item on one to put it there)
-- ============================================================================

-- The slot's square: the theme's outline color with the box color 1px inside, behind the item
local function PaintSlot(b)
  b.rtEdge:SetColorTexture(Theme.Color("border"))
  b.rtFill:SetColorTexture(Theme.Color("box"))
end

-- Gives a frame the slot square (f.rtEdge / f.rtFill), painted in the theme
local function AddSlotSquare(f)
  f.rtEdge = f:CreateTexture(nil, "BACKGROUND", nil, -8)
  f.rtEdge:SetAllPoints()
  f.rtFill = f:CreateTexture(nil, "BACKGROUND", nil, -7)
  f.rtFill:SetPoint("TOPLEFT", 1, -1)
  f.rtFill:SetPoint("BOTTOMRIGHT", -1, 1)
  PaintSlot(f)
end

-- A faint grey icon inside a square, for squares that hint at what goes there (an empty slot of a special
-- bag, an open bank bag slot, the buy-a-bag-slot square). Hidden until shown.
local HINT_INSET, HINT_ALPHA = 5, 0.35
local function AddHintIcon(f)
  local tex = f:CreateTexture(nil, "BACKGROUND", nil, -6)
  tex:SetPoint("TOPLEFT", HINT_INSET, -HINT_INSET)
  tex:SetPoint("BOTTOMRIGHT", -HINT_INSET, HINT_INSET)
  tex:SetDesaturated(true)
  tex:SetAlpha(HINT_ALPHA)
  tex:Hide()
  return tex
end

-- A button's key in its window: area "top" (the sections; "bag:slot") or "all" (All items; "a:bag:slot").
-- The same slot can have one of each. A bank bag slot (area BAG_SLOT_AREA) is keyed like "top": its
-- container isn't a bag you can open, so it can't clash.
local BAG_SLOT_AREA = "bagslot"
local function ButtonKey(area, slotKey)
  return area == "all" and ("a:" .. slotKey) or slotKey
end
M.ButtonKey = ButtonKey

-- The new-item glow (Blizzard's texture + animations on the button): only on items WoW marks as just
-- looted, never on an empty slot, and not at all when the setting is off
local function SetNewGlow(b, show, quality)
  b.rtNewGlow = show and true or false
  if quality ~= nil then b.rtQuality = quality end
  quality = b.rtQuality
  show = show and b.rtMatch ~= false -- (a darkened square shows no glow; it comes back when it lights up)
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

-- Fills a button from its bag slot, the way the default bags do (an empty slot shows just its square; an
-- empty slot in a special bag (reagent, soul, quiver...) shows that bag's icon, faint)
local function UpdateButton(b)
  local info = C_Container.GetContainerItemInfo(b.bag, b.slot)
  local special = not info and not b.rtBank and M.specialBags[b.bag]
  local openBagSlot = not info and b.area == BAG_SLOT_AREA -- an open bank bag slot: a faint bag ("one goes here")
  if special then
    b.rtBagIcon:SetTexture(M.BagIcon(b.bag))
  elseif openBagSlot then
    b.rtBagIcon:SetTexture(M.BAG_ICON)
  end
  b.rtBagIcon:SetShown((special or openBagSlot) and true or false)
  b.rtSpecialEmpty = special and true or false
  Global("ClearItemButtonOverlay", b)
  SetNewGlow(b, info ~= nil and M.IsNewItem(b.bag, b.slot), info and info.quality)
  local unusable = info ~= nil and M.IsUnusable(b.bag, b.slot, info.hyperlink)
  if unusable then
    local r, g, bl = Theme.RGB("negative")
    local u = b.rtUnusable
    if u.SetBackdropBorderColor then u:SetBackdropBorderColor(r, g, bl) end
    u.glow:SetVertexColor(r, g, bl, 0.9)
    u.tint:SetColorTexture(r, g, bl, 0.3)
  end
  b.rtUnusable:SetShown(unusable and b.rtMatch ~= false)
  b.rtIsUnusable = unusable
  if not info then
    Call(b, "SetHasItem", nil)
    if b.icon then b.icon:SetTexture(nil) end
    Global("SetItemButtonCount", b, 0)
    Global("SetItemButtonDesaturated", b, false)
    if b.SetItemButtonQuality then b:SetItemButtonQuality(nil) else Global("SetItemButtonQuality", b, nil) end
    Call(b, "UpdateQuestItem", false, nil, nil)
    -- (the junk coin stays on a sold item's square unless it's taken off: Blizzard's own bags clear it here too)
    Call(b, "UpdateJunkItem", nil, nil)
    if type(b.JunkIcon) == "table" then b.JunkIcon:Hide() end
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
  if type(b.IconBorder) == "table" and b.IconBorder.SetAlpha then
    b.IconBorder:SetAlpha(b.rtMatch == false and 0 or 1)
  end
end

-- A darkened square (shown in a section above, or a search miss) is just the dark item: no new-item glow,
-- no red can't-use marks, no quality border. They come back when it lights up again.
local function ShowMarks(b)
  local lit = b.rtMatch ~= false
  SetNewGlow(b, b.rtNewGlow)
  b.rtUnusable:SetShown((b.rtIsUnusable and lit) and true or false)
  if b.rtSetMark then
    b.rtSetMark.chip:SetColorTexture(Theme.Color("bg"))
    b.rtSetMark:SetShown((b.rtInSet and lit) and true or false)
  end
  if type(b.IconBorder) == "table" and b.IconBorder.SetAlpha then b.IconBorder:SetAlpha(lit and 1 or 0) end
end

-- ============================================================================
-- Gold (the bottom right of both windows)
-- ============================================================================

local MoneyText, Money = M.MoneyText, M.Money

local function GoldTooltip(tt)
  local rf, list, total = M.Gold()
  local ar, ag, ab = Theme.Color("accent")
  local tr, tg, tb = Theme.Color("text")
  tt:AddLine("Gold on " .. rf, ar, ag, ab)
  for _, c in ipairs(list) do
    if c.me then
      tt:AddDoubleLine(c.name, MoneyText(c.copper), ar, ag, ab, tr, tg, tb)
    else
      tt:AddDoubleLine(c.name, MoneyText(c.copper), tr, tg, tb, tr, tg, tb)
    end
  end
  tt:AddDoubleLine("Total", MoneyText(total), ar, ag, ab, tr, tg, tb)
end

-- ============================================================================
-- A view: one window (bags or bank) with its own buttons, order, folds and size
-- spec = { key = "bags" / "bank", frameName, bank = true for the bank, pointKey, defaultPoint = { point, x, y },
--   onClose = fn (after the window closes) }
-- ============================================================================

local View = {}
View.__index = View
M.views = {}

function M.NewView(spec)
  local v = setmetatable({ key = spec.key, spec = spec, buttons = {}, holders = {}, headers = {}, unitBoxes = {},
    holes = {} }, View)
  v:SetColumns(13)
  M.views[spec.key] = v
  return v
end

function View:SetColumns(n)
  self.cols = n
  self.gridW = n * CELL - GAP
  self.contentW = self.gridW + UNIT_PAD * 2
  self.w = self.contentW + PAD * 2 -- same padding both sides; the thin scrollbar sits inside the right padding
end

function View:Holder(bag)
  local h = self.holders[bag]
  if not h then
    -- (the bank's bag slots sit in the strip above the window; every other square in the scrolling sections)
    local parent = bag == M.BankBagContainer() and self.win.bagStrip or self.win.child
    h = CreateFrame("Frame", nil, parent)
    h:SetID(bag)
    h:SetAllPoints(parent)
    self.holders[bag] = h
  end
  return h
end

function View:Button(area, bag, slot)
  local slotKey = bag .. ":" .. slot
  local key = ButtonKey(area, slotKey)
  local b = self.buttons[key]
  if b then return b end
  b = CreateFrame("ItemButton", nil, self:Holder(bag), "ContainerFrameItemButtonTemplate")
  b:SetID(slot)
  b:SetSize(BUTTON, BUTTON)
  b.bag, b.slot, b.key, b.slotKey, b.area, b.rtBank = bag, slot, key, slotKey, area, self.spec.bank or false
  AddSlotSquare(b)
  -- An empty slot in a special bag: that bag's icon, faint and grey, so you can tell which bag it is
  b.rtBagIcon = AddHintIcon(b)
  -- A thin outline in TSM's accent color, shown on search matches
  local outline = CreateFrame("Frame", nil, b, UI.BACKDROP_TEMPLATE)
  outline:SetPoint("TOPLEFT", -2, 2)
  outline:SetPoint("BOTTOMRIGHT", 2, -2)
  if outline.SetBackdrop then
    outline:SetBackdrop({ edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
  end
  outline:Hide()
  b.rtOutline = outline
  -- Items you can't use, in TSM's red: an outline, a soft glow around the square (the game's button glow,
  -- tinted) and a see-through layer over the icon. One frame above the item, so it all shows / hides together.
  local unusable = CreateFrame("Frame", nil, b, UI.BACKDROP_TEMPLATE)
  unusable:SetAllPoints()
  if unusable.SetBackdrop then
    unusable:SetBackdrop({ edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 2 })
  end
  unusable.glow = unusable:CreateTexture(nil, "BACKGROUND")
  unusable.glow:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
  unusable.glow:SetBlendMode("ADD")
  unusable.glow:SetPoint("CENTER", b, "CENTER", 0, 0)
  unusable.glow:SetSize(BUTTON * 1.8, BUTTON * 1.8)
  unusable.tint = unusable:CreateTexture(nil, "ARTWORK")
  unusable.tint:SetPoint("TOPLEFT", 2, -2)
  unusable.tint:SetPoint("BOTTOMRIGHT", -2, 2)
  unusable:Hide()
  b.rtUnusable = unusable
  -- An item from one of your equipment sets: a small grey shield (greyed like the bag icon on a special
  -- bag's empty slot) in the bottom-right corner, on a thin edge in the theme's background so it stands off
  -- the item. (That's where a stack's count goes, but set items are gear: they don't stack.)
  local setMark = CreateFrame("Frame", nil, b)
  setMark:SetSize(SET_MARK, SET_MARK)
  setMark:SetPoint("BOTTOMRIGHT", -1, 1)
  setMark.chip = setMark:CreateTexture(nil, "BACKGROUND")
  setMark.chip:SetAllPoints()
  setMark.icon = setMark:CreateTexture(nil, "ARTWORK")
  setMark.icon:SetPoint("TOPLEFT", SET_MARK_EDGE, -SET_MARK_EDGE)
  setMark.icon:SetPoint("BOTTOMRIGHT", -SET_MARK_EDGE, SET_MARK_EDGE)
  setMark.icon:SetTexture(M.SET_ICON)
  setMark.icon:SetTexCoord(SET_MARK_CROP, 1 - SET_MARK_CROP, SET_MARK_CROP, 1 - SET_MARK_CROP)
  setMark.icon:SetDesaturated(true)
  setMark:SetAlpha(SET_MARK_ALPHA) -- (the whole mark, edge included, so the item shows through it)
  setMark:Hide()
  b.rtSetMark = setMark
  -- Hovering a new item: it's seen, the glow goes (from both of the slot's buttons)
  local view = self
  b:HookScript("OnEnter", Core.Guard(M, "clearing a new item's glow", function(btn)
    if not btn.rtNewGlow then return end
    if C_NewItems and C_NewItems.RemoveNewItem then C_NewItems.RemoveNewItem(btn.bag, btn.slot) end
    for _, a in ipairs({ "top", "all" }) do
      local twin = view.buttons[ButtonKey(a, btn.slotKey)]
      if twin then SetNewGlow(twin, false) end
    end
  end))
  -- An open bank bag slot says what it's for (with a bag in it, the game shows the bag's own tooltip).
  -- The tooltip hangs off a little frame of its own, not the item button: while an item button owns the
  -- tooltip, the game re-runs the button's own tooltip code every 0.2s, which hides it again on an empty slot.
  if area == BAG_SLOT_AREA then
    local tipOwner = CreateFrame("Frame", nil, b)
    tipOwner:SetAllPoints()
    b.rtTipOwner = tipOwner
    b:HookScript("OnEnter", function(btn)
      if not btn.rtEmpty then return end
      Core.Tooltip.Show(tipOwner, function(tt)
        tt:AddLine("Bank bag slot", Theme.Color("accent"))
        local r, g, bl = Theme.Color("text")
        tt:AddLine("Drop a bag here to add its slots to your bank.", r, g, bl, true)
      end, { module = M, context = "explaining a bank bag slot" })
    end)
    b:HookScript("OnLeave", function() Core.Tooltip.Hide() end)
  end
  self.buttons[key] = b
  return b
end

-- How a square looks. Searching: matches normal with the accent outline, the rest dark (empty slots too).
-- Not searching: normal, except an All items square whose item is on show in an open section above (b.rtDup)
-- is dark, like a search miss. Nothing moves either way.
function View:Look(b, item)
  local text = self.win.searchText or ""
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
  b.rtInSet = item ~= nil and item.inSet or false
  ShowMarks(b)
end

-- ============================================================================
-- Layout: every square sits on one shared column grid, so they're all the same distance apart. Each unit
-- sits in its own light box on its own line(s), in the player's order: a header over its squares. A
-- container (AH / Disenchant / Vendor, or one the player made) has one header for the whole box and its
-- sections side by side under it. A folded unit is just its header with a count. A small section (Keys)
-- gets smaller squares. Returns the content height.
-- ============================================================================

-- A section header: TSM's arrow + the label; click folds / unfolds its unit
function View:Header(i)
  local h = self.headers[i]
  if not h then
    h = CreateFrame("Button", nil, self.win.child)
    h:SetHeight(HEADER_H - 2)
    h.caret = h:CreateTexture(nil, "ARTWORK")
    h.caret:SetPoint("LEFT", h, "LEFT", -2, 0)
    h.text = Theme.Text(h:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall"), "header")
    h.text:SetPoint("LEFT", h, "LEFT", HEADER_INDENT, 0)
    h.text:SetPoint("RIGHT", h, "RIGHT", 0, 0)
    h.text:SetJustifyH("LEFT")
    h.text:SetWordWrap(false)
    local view = self
    h:SetScript("OnClick", Core.Guard(M, "folding a bag section", function(hdr)
      if not hdr.unitKey then return end
      M.ToggleCollapsed(hdr.unitKey, view.key)
      view:Refresh(false, true) -- the window grows / shrinks to fit (its top stays put)
    end))
    h:SetScript("OnEnter", function(hdr) hdr.caret:SetVertexColor(Theme.Color("text")) end)
    h:SetScript("OnLeave", function(hdr) hdr.caret:SetVertexColor(Theme.Color("textDim")) end)
    self.headers[i] = h
  end
  return h
end

-- A placeholder square: looks like an empty slot (it holds the spot of an item that left until the next sort);
-- it isn't a bag slot, so there's nothing to click or drop on
function View:Hole(i)
  local f = self.holes[i]
  if not f then
    f = CreateFrame("Frame", nil, self.win.child)
    f:SetSize(BUTTON, BUTTON)
    AddSlotSquare(f)
    self.holes[i] = f
  end
  PaintSlot(f)
  return f
end

-- A unit's box: a light rounded box with the theme's outline, behind its header and squares
function View:UnitBox(i)
  local f = self.unitBoxes[i]
  if not f then
    f = CreateFrame("Frame", nil, self.win.child, UI.BACKDROP_TEMPLATE)
    f:SetFrameLevel(math.max(self.win.child:GetFrameLevel() or 1, 1))
    f:EnableMouse(false)
    self.unitBoxes[i] = f
  end
  UI.Box(f, UNIT_ALPHA, "box", "border")
  return f
end

-- What's shown, in order: { label, keys, area, unit, small, folded, heading, plain }.
-- A section on its own is one block: its header (arrow + name; a click folds it) over its squares.
-- A container is its own header first (heading: arrow + the container's name, a line to itself; a click folds
-- the whole box), then its sections side by side, each under a plain label (plain: no arrow, no click).
-- Folded, either one is just a header with its item count.
function View:Blocks(order)
  local blocks = {}
  for _, u in ipairs(M.Units()) do
    local folded = M.IsCollapsed(u.key, self.key)
    if u.all then
      blocks[#blocks + 1] = { label = u.label, keys = folded and {} or self.allOrder, area = "all", unit = u,
        folded = folded }
    else
      local total, items = 0, 0
      for _, part in ipairs(u.parts) do
        total = total + #order[part]
        items = items + M.CountItems(self.scan, order[part])
      end
      if total > 0 then
        if folded then
          blocks[#blocks + 1] = { label = ("%s (%d)"):format(u.label, items), keys = {}, unit = u, folded = true }
        else
          if u.container then blocks[#blocks + 1] = { label = u.label, keys = {}, unit = u, heading = true } end
          for _, part in ipairs(u.parts) do
            if #order[part] > 0 then
              local section = M.sectionByKey[part]
              blocks[#blocks + 1] = { label = section.label, keys = order[part], area = "top", unit = u,
                small = section.small, plain = u.container }
            end
          end
        end
      end
    end
  end
  return blocks
end

function View:Layout(scan, order)
  local child, COLS, GRID_W = self.win.child, self.cols, self.gridW
  local blocks = self:Blocks(order)
  local col, y, lineH, used, holeN = 0, 0, 0, {}, 0
  local unit, unitTop, boxN = nil, 0, 0
  local function NewLine()
    if col > 0 then col, y, lineH = 0, y - lineH - SECTION_GAP, 0 end
  end
  local function FinishUnit()
    if not unit then return end
    local bottom = y - lineH - UNIT_PAD
    boxN = boxN + 1
    local box = self:UnitBox(boxN)
    box:ClearAllPoints()
    box:SetPoint("TOPLEFT", child, "TOPLEFT", 0, unitTop)
    box:SetSize(self.contentW, unitTop - bottom)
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
    local h = self:Header(n)
    h.text:SetText(block.label)
    -- Columns the full header needs (arrow + name), so a short section never cuts its name off
    local textW = h.text.GetStringWidth and h.text:GetStringWidth()
    if type(textW) ~= "number" or textW <= 0 then textW = #block.label * 6.5 end
    local labelCols = math.min(COLS, math.max(1, math.ceil((textW + 16 + GAP) / CELL)))
    local cols, span -- cols: squares per row; span: columns the block takes on its line (at least its name)
    if block.heading then -- a container's own header: a line to itself
      NewLine()
      cols, span = COLS, COLS
    elseif block.small or block.area == "all" then -- their own line(s)
      NewLine()
      cols = block.small and math.max(1, math.floor((GRID_W + GAP * scale) / cell)) or COLS
      span = COLS
    elseif block.folded then -- just the header
      cols = labelCols
      span = labelCols
      if col + span > COLS then NewLine() end
    else
      cols = math.min(#keys, COLS)
      span = math.max(cols, labelCols)
      if col + span > COLS then NewLine() end
    end
    local x = UNIT_PAD + col * CELL
    -- (a plain label, a section's name inside its container, has no arrow and doesn't fold anything)
    h.unitKey = not block.plain and block.unit.key or nil
    h:EnableMouse(not block.plain)
    h.caret:SetShown(not block.plain)
    h.text:SetPoint("LEFT", h, "LEFT", block.plain and 0 or HEADER_INDENT, 0)
    Theme.Text(h.text, block.plain and "dim" or "header")
    h:ClearAllPoints()
    h:SetPoint("TOPLEFT", child, "TOPLEFT", x, y)
    h:SetWidth((block.small or block.heading) and GRID_W or (span * CELL - GAP))
    UI.SetIcon(h.caret, block.folded and "caretRight" or "caretDown", "textDim")
    h:Show()
    for k, key in ipairs(keys) do
      local c, r = (k - 1) % cols, math.floor((k - 1) / cols)
      -- (a scaled frame's offsets are in its own scale)
      local px, py = (x + c * cell) / scale, (y - HEADER_H - r * cell) / scale
      if M.IsHole(key) then -- a spot kept for an item that left: looks like an empty slot
        holeN = holeN + 1
        local f = self:Hole(holeN)
        f:SetScale(scale)
        f:ClearAllPoints()
        f:SetPoint("TOPLEFT", child, "TOPLEFT", px, py)
        f:SetAlpha((self.win.searchText or "") ~= "" and 0.3 or 1)
        f:Show()
      else
        local item = scan.byKey[key]
        local bag, slot = key:match("^(-?%d+):(%d+)$")
        local b = self:Button(block.area, tonumber(bag), tonumber(slot))
        b.rtDup = block.area == "all" and M.ShownAbove(item, self.key) or false
        b:SetScale(scale)
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", child, "TOPLEFT", px, py)
        UpdateButton(b)
        self:Look(b, item)
        b:Show()
        used[b.key] = true
      end
    end
    -- (a short last row in All items just leaves the rest of that row open)
    local rows = math.ceil(#keys / cols)
    if block.heading then -- its sections start right under it
      col, y, lineH = 0, y - HEADER_H - HEADING_GAP, 0
    else
      lineH = math.max(lineH, rows > 0 and (HEADER_H + rows * cell - GAP * scale) or HEADER_H)
      col = (block.small or block.area == "all") and COLS or (col + span)
    end
  end
  FinishUnit()
  for i = holeN + 1, #self.holes do self.holes[i]:Hide() end
  for i = boxN + 1, #self.unitBoxes do self.unitBoxes[i]:Hide() end
  for i = #blocks + 1, #self.headers do self.headers[i]:Hide() end
  for key, b in pairs(self.buttons) do
    if not used[key] and b.area ~= BAG_SLOT_AREA then b:Hide() end -- (the bag strip places its own)
  end
  return boxN > 0 and -(y + UNIT_GAP) or 0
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
  local slots, used = M.BankBagSlots(), {}
  local cell = CELL * SMALL
  for i, key in ipairs(slots) do
    local bag, slot = key:match("^(-?%d+):(%d+)$")
    local b = self:Button(BAG_SLOT_AREA, tonumber(bag), tonumber(slot))
    b:SetScale(SMALL)
    b:ClearAllPoints()
    -- (a scaled frame's offsets are in its own scale)
    b:SetPoint("TOPLEFT", strip, "TOPLEFT", (STRIP_PAD + (i - 1) * cell) / SMALL, -STRIP_PAD / SMALL)
    UpdateButton(b)
    b:Show()
    used[b.key] = true
  end
  for key, b in pairs(self.buttons) do
    if b.area == BAG_SLOT_AREA and not used[key] then b:Hide() end
  end
  -- Then the buy square, where the next slot would be, while there's one left to buy
  local squares = #slots
  local buy = win.buySlot
  if buy then
    local canBuy = M.CanBuyBankTab()
    buy:SetShown(canBuy)
    if canBuy then
      buy:ClearAllPoints()
      buy:SetPoint("TOPLEFT", strip, "TOPLEFT", (STRIP_PAD + squares * cell) / SMALL, -STRIP_PAD / SMALL)
      squares = squares + 1
    end
  end
  local shown = squares > 0
  local height = STRIP_PAD * 2 + BUTTON * SMALL
  strip:SetShown(shown)
  if shown then strip:SetSize(STRIP_PAD * 2 + squares * cell - GAP * SMALL, height) end
  -- One shape with the window: square corners where the strip sits on it
  UI.WindowBox(win, shown and STRIP_JOIN_WIN or nil)
  UI.WindowBox(strip, STRIP_JOIN_STRIP)
  win:SetClampRectInsets(0, 0, shown and height or 0, 0) -- the strip stays on screen with the window
end

-- ============================================================================
-- Refresh
-- ============================================================================

local function FooterText(scan)
  local free = ("%d free"):format(scan.free)
  if scan.reagentFree > 0 then free = free .. ("  %s+%d reagent|r"):format(Theme.Code("textDim"), scan.reagentFree) end
  return free
end

-- The bank's Buy tab button: shown while there's a tab left to buy; the search box ends left of the first
-- button on the row
function View:UpdateTopRow()
  local win = self.win
  local buy = win.buy
  local canBuy = buy ~= nil and M.CanBuyBankTab()
  if buy then buy:SetShown(canBuy) end
  win.search:ClearAllPoints()
  win.search:SetPoint("TOPLEFT", win, "TOPLEFT", PAD, -SEARCH_TOP)
  win.search:SetPoint("RIGHT", canBuy and buy or win.sort, "LEFT", -6, 0)
end

-- Redraws from the bags (or bank). sort = re-sort (else items keep their spots). fit = size the window to its
-- slots and content (only when it opens, so it never jumps while open).
function View:Refresh(sort, fit)
  local win = self.win
  if not (win and win:IsShown()) then
    self.dirty = true
    return
  end
  self.dirty = false
  if sort then M.ClearCache() end
  local scan = M.Scan(self.spec.bank)
  self.scan = scan
  if fit then
    self:SetColumns(M.BestColumns(#scan.all))
    win:SetWidth(self.w)
    win.child:SetWidth(self.contentW)
  end
  local order = M.Arrange(self, scan, sort)
  local contentH = self:Layout(scan, order)
  UI.SetListHeight(win.scroll, win.child, contentH)
  if fit then -- as tall as what's shown (up to 80% of the screen), its top edge staying where it is
    local maxH = (UIParent and UIParent.GetHeight and UIParent:GetHeight() or 768) * MAX_SHARE
    if type(maxH) ~= "number" then maxH = 600 end
    self:KeepTop()
    win:SetHeight(math.min(math.max(TOP_BAND + contentH + BAND, MIN_H), maxH))
  end
  self:UpdateTopRow()
  self:LayoutBagStrip()
  win.free:SetText(FooterText(scan))
  win.money:SetText(Money())
  local missing = M.MissingSources()
  win.note:SetText(#missing > 0 and ("%sNo TSM source %s. Quick Setup adds it.|r"):format(Theme.Code("negative"),
    missing[1]) or "")
end

-- While a Sort moves items in the real bags, the squares would show what was in each slot a moment ago: they
-- dim, a cover takes the clicks, and the button says so
function View:ShowSorting(on)
  local win = self.win
  win.sort:SetText(on and "Sorting" or "Sort")
  if on then win.sort:Disable() else win.sort:Enable() end
  win.scroll:SetAlpha(on and SORTING_ALPHA or 1)
  win.busy:SetShown(on)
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
local function SortWaiting()
  for _, v in pairs(M.views) do
    local waiting = v.sortWaiting
    v.sortWaiting = nil
    if waiting and v:IsOpen() and not M.IsTidying() then v:Sort(waiting.opening) end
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
    SortWaiting()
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
  for _, b in pairs(self.buttons) do
    if b:IsShown() then self:Look(b, self.scan.byKey[b.slotKey]) end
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
  Core.Tooltip.Show(owner, function(tt)
    tt:AddLine(title, Theme.Color("accent"))
    local cost = M.BankTabCost()
    if cost then
      if (GetMoney and GetMoney() or 0) >= cost then
        tt:AddLine("Cost: " .. MoneyText(cost), Theme.RGB("text"))
      else
        tt:AddLine("Cost: " .. MoneyText(cost) .. " (not enough gold)", Theme.RGB("negative"))
      end
    end
    local dr, dg, db = Theme.RGB("textDim")
    tt:AddLine(note, dr, dg, db, true)
  end, { module = M, context = "showing what more bank space costs" })
end

-- Where bank tabs are real tabs: a Buy tab button on the top row
function View:CreateBuyButton()
  local bt = M.BankType()
  if not bt or M.BankTabsAreBags() then return end
  local ok, buy = pcall(UI.Button, self.win, BUY_W, ROW_H, PURCHASE_TEMPLATE)
  if not ok or not buy then return end
  buy:SetAttribute("overrideBankType", bt)
  buy:SetText("Buy tab")
  buy:HookScript("OnEnter", function(b)
    ShowBuyTooltip(b, "Buy a bank tab", "Asks first. More bank slots, right away.")
  end)
  buy:HookScript("OnLeave", function() Core.Tooltip.Hide() end)
  buy:HookScript("OnClick", function() Core.Tooltip.Hide() end)
  self.win.buy = buy
  buy:SetPoint("RIGHT", self.win.sort, "LEFT", -4, 0)
end

-- Where bank tabs are bag slots (WoW Forever): a square at the end of the bag slot strip that looks like
-- the next slot, a greyed bag with a + on it. Click it to buy that slot. View:LayoutBagStrip places it.
function View:CreateBuySlot()
  local bt, strip = M.BankType(), self.win.bagStrip
  if not (bt and strip and M.BankTabsAreBags()) then return end
  local ok, buy = pcall(CreateFrame, "Button", nil, strip, PURCHASE_TEMPLATE)
  if not ok or not buy then return end
  buy:SetAttribute("overrideBankType", bt)
  buy:SetSize(BUTTON, BUTTON)
  buy:SetScale(SMALL)
  AddSlotSquare(buy)
  buy.icon = AddHintIcon(buy)
  buy.icon:SetTexture(M.BAG_ICON)
  buy.icon:Show()
  buy.plus = Theme.Text(buy:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge"), "action")
  buy.plus:SetPoint("CENTER", 0, 0)
  if buy.plus.SetTextScale then buy.plus:SetTextScale(1 / SMALL) end -- full-size +, though the square is small
  buy.plus:SetText("+")
  buy:HookScript("OnEnter", function(b)
    b.plus:SetTextColor(Theme.Color("text"))
    ShowBuyTooltip(b, "Buy a bank bag slot", "Asks first. Then drop a bag on the new slot.")
  end)
  buy:HookScript("OnLeave", function(b)
    Theme.Text(b.plus, "action")
    Core.Tooltip.Hide()
  end)
  buy:HookScript("OnClick", function() Core.Tooltip.Hide() end)
  buy:Hide()
  self.win.buySlot = buy
end

function View:CreateTopRow()
  local win, view = self.win, self
  -- The open strip on top: just the window's name (grab anywhere on it to drag the window)
  win.title = Theme.Text(win:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "windowName")
  win.title:SetPoint("LEFT", win, "TOPLEFT", PAD + 2, -(DRAG_H / 2 + 1))
  win.title:SetText(self.spec.title)
  -- One row, right to left: close, settings, Sort, (bank: Buy tab); the search box takes the rest
  win.close = UI.CloseButton(win, function() view:Close() end, M, "closing your bags", ROW_H) -- as tall as the row
  win.close:SetPoint("TOPRIGHT", win, "TOPRIGHT", -PAD, -SEARCH_TOP)
  win.settings = UI.IconButton(win, ROW_H, "configure", "Settings", "Open RoboTools Bags' settings.", M)
  win.settings:SetPoint("RIGHT", win.close, "LEFT", -4, 0)
  win.settings:SetScript("OnClick", Core.Guard(M, "opening RoboTools Bags' settings", function() M.OpenSettings() end))
  win.sort = UI.Button(win, 64, ROW_H)
  win.sort:SetText("Sort")
  win.sort:SetPoint("RIGHT", win.settings, "LEFT", -4, 0)
  win.sort:SetScript("OnClick", Core.Guard(M, "sorting your bags", function() view:Sort() end))
  win.sort:HookScript("OnEnter", function(button)
    Core.Tooltip.Show(button, function(tt)
      tt:AddLine("Sort", Theme.Color("accent"))
      local r, g, b = Theme.RGB("text")
      local what = view.spec.bank and "bank" or "bags"
      if M.TidyOn() then
        tt:AddLine(("Tidies your real %s: stacks of the same item combine, the reagent bag and other special " ..
          "bags fill first, then one bag at a time. Then orders each section and All items by item type."):format(
          what), r, g, b, true)
      else
        tt:AddLine(("Orders each section and All items by item type. Items don't move in your real %s."):format(
          what), r, g, b, true)
      end
    end, { module = M, context = "explaining Sort" })
  end)
  win.sort:HookScript("OnLeave", function() Core.Tooltip.Hide() end)
  if self.spec.bank then self:CreateBuyButton() end

  -- Search (the core's TSM-style search box); Esc clears it
  local search = UI.SearchBox(win, { hint = "Search", module = M, context = "searching your bags",
    onChange = function(text) view:SetSearch(text, true) end })
  win.search = search
  search:SetScript("OnEscapePressed", Core.Guard(M, "clearing the bag search", function(box)
    view:SetSearch("")
    box:ClearFocus()
  end))
  self:UpdateTopRow()
end

function View:CreateWindow()
  local view, name = self, self.spec.frameName
  local win = CreateFrame("Frame", name, UIParent, UI.BACKDROP_TEMPLATE)
  self.win = win
  win:SetSize(self.w, 400)
  win:SetFrameStrata("MEDIUM")
  win:SetToplevel(true)
  win:SetClampedToScreen(true)
  win:EnableMouse(true)
  win:SetMovable(true)
  win:RegisterForDrag("LeftButton")
  win:SetScript("OnDragStart", win.StartMoving)
  win:SetScript("OnDragStop", Core.Guard(M, "saving where your bags window sits", function(w)
    w:StopMovingOrSizing()
    local point, _, relPoint, x, y = w:GetPoint()
    M.db.global[view.spec.pointKey] = { point, x, y, relPoint }
  end))
  win:Hide()
  UI.CloseOnEscape(name)

  self:CreateTopRow()

  -- The bank's bag slot strip sits on the window's top-left corner (View:LayoutBagStrip fills and shows it)
  if self.spec.bank then
    local strip = CreateFrame("Frame", nil, win, UI.BACKDROP_TEMPLATE)
    strip:SetPoint("BOTTOMLEFT", win, "TOPLEFT", 0, 0)
    strip:EnableMouse(true) -- don't click through to the world between the squares
    strip:Hide()
    win.bagStrip = strip
    self:CreateBuySlot()
  end

  win.scroll, win.child = UI.ScrollList(win, self.contentW)
  win.scroll:SetPoint("TOPLEFT", win, "TOPLEFT", PAD, -TOP_BAND)
  win.scroll:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", -PAD, BAND)
  -- Over the squares while a Sort runs, so a click can't land on a slot whose item just moved
  win.busy = CreateFrame("Frame", nil, win)
  win.busy:SetAllPoints(win.scroll)
  win.busy:SetFrameStrata("HIGH") -- (the window and its squares are MEDIUM)
  win.busy:EnableMouse(true)
  win.busy:Hide()

  -- Bottom row (mirrors the top row): free slots, a warning when a TSM flag source is missing, and your
  -- gold (hover: every character's on this realm + faction)
  local foot = CreateFrame("Frame", nil, win)
  foot:SetPoint("BOTTOMLEFT", win, "BOTTOMLEFT", PAD, EDGE)
  foot:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", -PAD, EDGE)
  foot:SetHeight(ROW_H)
  win.foot = foot
  win.free = Theme.Text(foot:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
  win.free:SetPoint("LEFT", foot, "LEFT", 0, 0)
  win.note = Theme.Text(foot:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
  win.note:SetPoint("CENTER", foot, "CENTER", 0, 0)
  local gold = CreateFrame("Frame", nil, foot)
  gold:SetSize(220, ROW_H)
  gold:SetPoint("RIGHT", foot, "RIGHT", 0, 0)
  gold:EnableMouse(true)
  win.money = Theme.Text(gold:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
  win.money:SetPoint("RIGHT", gold, "RIGHT", 0, 0)
  gold:SetScript("OnEnter", function(g)
    Core.Tooltip.Show(g, GoldTooltip, { module = M, context = "showing your gold" })
  end)
  gold:SetScript("OnLeave", function() Core.Tooltip.Hide() end)
  win.goldTile = gold

  -- Closing (X, Esc, walking away): the search clears and new items' glow goes
  win:SetScript("OnHide", Core.Guard(M, "closing your bags", function() view:OnClosed() end))
  Theme.OnRefresh(function()
    for _, b in pairs(view.buttons) do PaintSlot(b) end
    if win.buySlot then PaintSlot(win.buySlot) end
  end)
  if self.key == "bags" then M.win = win end
end

-- Pins the window by its top-left corner where it is now, so a height change only moves its bottom edge
function View:KeepTop()
  local win = self.win
  local left, top = win:GetLeft(), win:GetTop()
  if type(left) ~= "number" or type(top) ~= "number" then return end -- not on screen yet
  win:ClearAllPoints()
  win:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top)
end

function View:Place()
  local win = self.win
  win:ClearAllPoints()
  local p = M.db.global[self.spec.pointKey]
  if type(p) == "table" and type(p[1]) == "string" then
    win:SetPoint(p[1], UIParent, type(p[4]) == "string" and p[4] or p[1], tonumber(p[2]) or 0, tonumber(p[3]) or 0)
  else
    local d = self.spec.defaultPoint
    win:SetPoint(d[1], UIParent, d[1], d[2], d[3])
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
  self:Refresh(M.SortMode() == "open" or self.order == nil, true)
  -- Its saved spot again, now that it has its real height: sizing pinned the top edge of a window that was
  -- still the height it had last time (or never had one yet), which put it somewhere else on the first open
  self:Place()
  -- Sorting when the bags open tidies the real bags too, when something in them changed since the last time
  if M.SortMode() == "open" and M.NeedsTidy(self.key) then self:Sort(true) end
end

-- Closed: the search clears, and new items count as seen (like Blizzard's bags)
function View:OnClosed()
  if self.closing then return end
  self.closing = true
  self.sortWaiting = nil
  if M.IsTidying(self.key) then -- a Sort in progress stops with its window (the other window's can go then)
    M.StopTidy(self.key)
    self:ShowSorting(false)
    SortWaiting()
  end
  self:SetSearch("")
  if C_NewItems and C_NewItems.ClearAll then C_NewItems.ClearAll() end
  for _, b in pairs(self.buttons) do
    if b.rtNewGlow then SetNewGlow(b, false) end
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

-- ============================================================================
-- The two windows
-- ============================================================================

-- Closing the bank window ends the visit to the banker (like Blizzard's bank), unless the visit already ended
local function EndBankVisit()
  if not M.atBank then return end
  M.atBank = false
  if C_Bank and C_Bank.CloseBankFrame then
    C_Bank.CloseBankFrame()
  elseif CloseBankFrame then
    CloseBankFrame()
  end
end

M.bags = M.NewView({
  key = "bags", title = "RoboTools Bags", frameName = "RoboToolsTSMBags",
  pointKey = "point", defaultPoint = { "RIGHT", -70, -18 },
})
M.bank = M.NewView({
  key = "bank", title = "RoboTools Bank", frameName = "RoboToolsTSMBank", bank = true,
  pointKey = "bankPoint", defaultPoint = { "TOPLEFT", 155, -92 }, onClose = EndBankVisit,
})
M.buttons, M.headers, M.unitBoxes = M.bags.buttons, M.bags.headers, M.bags.unitBoxes

-- The bags window, by name (the rest of the module, the options page and the tests use these)
function M.Open() M.bags:Open() end
function M.Close() M.bags:Close() end
function M.Toggle() M.bags:Toggle() end
function M.IsOpen() return M.bags:IsOpen() end
function M.Refresh(sort, fit) M.bags:Refresh(sort, fit) end
function M.SetSearch(text) if M.bags.win then M.bags:SetSearch(text) end end

-- Every open window (after a setting changed)
function M.RefreshAll(sort)
  for _, v in pairs(M.views) do
    if v:IsOpen() then v:Refresh(sort) end
  end
end

-- The settings button: RoboTools Bags' page (in combat the page says it opens after)
function M.OpenSettings()
  if M.optionsPage then M.optionsPage:Open() end
end

-- ============================================================================
-- Taking over the bags (B, the bag buttons, vendor / mailbox / bank opening them) and the bank
-- ============================================================================

local hidden

local function Hidden()
  if not hidden then
    hidden = CreateFrame("Frame")
    hidden:Hide()
  end
  return hidden
end

local function HideDefaultBags()
  for i = 1, 6 do
    local f = _G["ContainerFrame" .. i]
    if f and f.SetParent then f:SetParent(Hidden()) end
  end
  if ContainerFrameCombinedBags and ContainerFrameCombinedBags.SetParent then
    ContainerFrameCombinedBags:SetParent(Hidden())
  end
end

-- Blizzard's bank window: see-through until the first visit has set it up, then put away for good (its
-- own scripts off, so it never opens over ours)
local bankHidden = false
local function HideDefaultBank()
  if bankHidden or not BankFrame then return end
  bankHidden = true
  for _, script in ipairs({ "OnHide", "OnEvent", "OnShow" }) do BankFrame:SetScript(script, nil) end
  BankFrame:Hide()
  BankFrame:SetParent(Hidden())
end

-- One key press (one frame) decides once. Several of Blizzard's bag functions call each other on a single
-- press, in an order we don't control (and Blizzard's idea of whether its own bags are open can be stale),
-- so every call in a press works from whether our bags were open when the press began: any toggle in it
-- means "the opposite of that", and an open / shut (vendor, mailbox, Esc) only counts when nothing toggled.
-- kind = "toggle" / "open" / "shut".
local press -- { at = GetTime(), wasOpen, toggled }
local function Want(kind)
  local now = GetTime and GetTime() or 0
  if not press or press.at ~= now then press = { at = now, wasOpen = M.bags:IsOpen() } end
  local open
  if kind == "toggle" then
    press.toggled = true
    open = not press.wasOpen
  elseif press.toggled then
    return
  else
    open = kind == "open"
  end
  if open then M.Open() else M.Close() end
end
local function ToggleOnce() Want("toggle") end

-- Opening / closing from inside Open/CloseAllBags is handled by those hooks
local function FromAllBags()
  local stack = debugstack and debugstack() or ""
  return stack:find("OpenAllBags", 1, true) or stack:find("CloseAllBags", 1, true)
end

local function EachButton(bag, slot, fn)
  for _, v in pairs(M.views) do
    for _, area in ipairs({ "top", "all" }) do
      local b = v.buttons[ButtonKey(area, bag .. ":" .. slot)]
      if b and b:IsShown() then fn(b) end
    end
  end
end

function M.EnableBags()
  M.otherAddon = M.OtherBagAddon()
  if M.otherAddon then return end -- another bag addon owns the bags and the bank
  HideDefaultBags()
  if BankFrame and BankFrame.SetAlpha then BankFrame:SetAlpha(0) end
  ToggleAllBags = Core.Guard(M, "opening your bags", ToggleOnce)
  local function Hook(name, fn)
    if type(_G[name]) ~= "function" or not hooksecurefunc then return end
    hooksecurefunc(name, Core.Guard(M, "opening your bags", fn))
  end
  Hook("ToggleBackpack", function() if not FromAllBags() then ToggleOnce() end end)
  Hook("ToggleBag", function() if not FromAllBags() then ToggleOnce() end end)
  Hook("OpenAllBags", function() Want("open") end)
  -- (Esc runs this too: with a popup on top, like the group picker, that Esc only closes the popup)
  Hook("CloseAllBags", function() if not UI.EscapeFirstBusy() then Want("shut") end end)
  Hook("OpenBackpack", function() if not FromAllBags() then Want("open") end end)

  -- The banker: our bank window and the bags open together, and close together
  M:RegisterEvent("BANKFRAME_OPENED", function()
    M.atBank = true
    if C_Timer then C_Timer.After(0, Core.Guard(M, "putting away Blizzard's bank window", HideDefaultBank)) end
    M.bank:Open()
    M.bags:Open()
  end, "opening your bank")
  M:RegisterEvent("BANKFRAME_CLOSED", function()
    M.atBank = false
    M.bank:Close()
    M.bags:Close()
  end, "closing your bank")
  local function BankChanged()
    if M.IsTidying("bank") then
      M.bank.dirty = true -- (it redraws once, when its Sort is done)
    elseif M.bank:IsOpen() then
      M.bank:Refresh(false)
    end
  end
  M:RegisterEvent("BANK_TABS_CHANGED", BankChanged, "updating your bank tabs")
  M:RegisterEvent("PLAYERBANKSLOTS_CHANGED", BankChanged, "updating your bank")
  M:RegisterEvent("BAG_CONTAINER_UPDATE", BankChanged, "updating your bank after a bag went in or out")

  M:RegisterEvent("BAG_UPDATE_DELAYED", function()
    for _, v in pairs(M.views) do
      if M.IsTidying(v.key) then
        v.dirty = true -- (a window waits for its Sort to finish: it redraws once, at the end)
      elseif v:IsOpen() then
        v:Refresh(false) -- (never sorts while open: nothing shifts)
      else
        v.dirty = true
      end
    end
    M.BagsChanged()
    M.TidyCheck()
  end, "updating your bags")
  M:RegisterEvent("ITEM_LOCK_CHANGED", function(_, bag, slot)
    if bag and slot then EachButton(bag, slot, UpdateButton) end
    M.TidyCheck() -- (a Sort's moves are done the moment their items unlock)
  end, "updating a bag slot")
  M:RegisterEvent("BAG_UPDATE_COOLDOWN", function()
    for _, v in pairs(M.views) do
      if v:IsOpen() then
        for _, b in pairs(v.buttons) do
          if b:IsShown() then UpdateButton(b) end
        end
      end
    end
  end, "updating item cooldowns")
  M:RegisterEvent("EQUIPMENT_SETS_CHANGED", function()
    for _, v in pairs(M.views) do
      if v:IsOpen() then v:Refresh(true) else v.dirty = true end
    end
  end, "updating your equipment sets")
  M:RegisterEvent("SPELLS_CHANGED", function()
    -- learned (or dropped) Enchanting: soulbound DE items move between Disenchant and Vendor
    if M.CanDisenchant() == M.canDisenchant then return end
    for _, v in pairs(M.views) do
      if v:IsOpen() then v:Refresh(false) end
    end
  end, "checking whether you can disenchant")
  M:RegisterEvent("PLAYER_LEVEL_UP", function()
    M.ForgetUnusable() -- items that needed a higher level may be usable now
    for _, v in pairs(M.views) do
      if v:IsOpen() then v:Refresh(false) end
    end
  end, "checking which gear you can use")
  M:RegisterEvent("PLAYER_MONEY", function()
    for _, v in pairs(M.views) do
      if v:IsOpen() then
        v.win.money:SetText(Money())
        v:UpdateTopRow()
      end
    end
  end, "updating your gold")
end
