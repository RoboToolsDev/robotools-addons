-- RoboTools Bags: the windows. The bags and the bank are two views made the same way (M.NewView), so they look and
-- work exactly alike. Top row: search, (bank: Buy tab), Sort, settings, close (one line, TSM look). Then the
-- sections (a header over a grid of Blizzard item buttons; click a header to fold it), All items (every slot,
-- sorted, each square keeping its spot between sorts), Keys, and free slots + gold at the bottom.
-- A window's size is set when it opens and stays put while it's open; if more shows up than fits, the
-- sections scroll. It sizes itself a little wider than tall (M.PickColumns). Its corner grip makes it wider in
-- whole columns and taller or shorter; once dragged, it keeps that size (a right-click on the grip goes back
-- to sizing itself).
-- The bags take over B / the bag buttons / a vendor, mailbox or bank opening them; the bank takes over the
-- banker's window. Neither does anything while another bag addon is on.

local _, ns = ...
local Core, M = ns.Core, ns.TSMBags
local UI, Theme = Core.UI, Core.Theme

local SLOT_SIZE, SLOT_GAP = 37, 4 -- an item square, and the space between two of them
local CELL = SLOT_SIZE + SLOT_GAP -- one step of the grid: from one square's left edge to the next one's
local SMALL_SCALE = 0.7 -- size of buttons in a small section (Keys), so the window stays compact
-- PAD = the window's edge to its content; ROW_HEIGHT = the top and bottom rows; HEADER_HEIGHT = a section's
-- header line; SECTION_GAP = between two lines of sections inside one box
local PAD, ROW_HEIGHT, HEADER_HEIGHT, SECTION_GAP = 10, Theme.SIZE.tsmRow, 16, 12
-- Top: an open strip with the window's name (grab it to drag the window), then one row with search, Buy tab
-- (bank), Sort, settings and close, then the boxes. Bottom: a row with free slots, a warning and gold, 12px
-- off the edge. Rows are 24px, 8px from the boxes.
local BOTTOM_EDGE, ROW_GAP = 12, 8
local TITLE_HEIGHT = Theme.SIZE.windowTitle -- the open strip at the top (the groups sidebar's is the same)
local SEARCH_TOP = TITLE_HEIGHT -- the row's distance from the top edge
local TOP_BAND = SEARCH_TOP + ROW_HEIGHT + ROW_GAP -- where the sections start
local BOTTOM_BAND = BOTTOM_EDGE + ROW_HEIGHT + ROW_GAP -- the bottom band: where the sections end
local UNIT_PAD, UNIT_GAP = 6, 8 -- inside each unit's box, and between boxes
local HEADER_INDENT = 12 -- a header's name starts right of its fold arrow
local HEADING_GAP = 4 -- under a container's own header, before its sections' labels
local BUY_WIDTH = 90 -- the bank's Buy tab button (clients where bank tabs are real tabs)
local SORT_WIDTH = 64 -- the Sort button
local GROUPS_WIDTH = 92 -- the Groups button (the bags window): its name in the middle, the arrow at one edge
local GROUPS_ARROW_EDGE = 6 -- between the arrow and the Groups button's edge on its side
local GROUPS_LABEL_LIFT = 1 -- the Groups name sits this much above its button's middle (0 read low, 2 high)
local DOCK_NAME = "bags" -- the bags window's name for other modules' side panels (UI.SetDockWindow)
local GOLD_WIDTH = 220 -- the hover area around your gold, bottom right
local STRIP_PAD = 6 -- inside the bank's bag slot strip, around its squares
-- An equipment set item's corner mark: a grey shield with a thin dark edge. The game's item icons have a
-- border drawn in; SET_MARK_CROP cuts it off.
local SET_MARK_SIZE, SET_MARK_EDGE, SET_MARK_ALPHA, SET_MARK_CROP = 13, 1, 0.65, 0.08
M.GRID_LEFT = UNIT_PAD -- where the first column starts, from a unit box's left edge
local START_COLUMNS = 13 -- until a window first opens and counts its slots
local START_HEIGHT = 400 -- a window's height until it first opens and fits itself to what it shows
-- A window is at least MIN_HEIGHT tall and at most MAX_SCREEN_SHARE of the screen's height (the sections
-- scroll past that); FALLBACK_SCREEN_HEIGHT / FALLBACK_MAX_HEIGHT when the game can't say how tall the screen is
local MIN_HEIGHT, MAX_SCREEN_SHARE = 160, 0.8
local FALLBACK_SCREEN_HEIGHT, FALLBACK_MAX_HEIGHT = 768, 600
local SORTING_ALPHA = 0.5 -- the squares while a Sort is moving items in the real bags (they can't be clicked then)
local DARK_ALPHA = 0.3 -- a darkened square (a search miss, or an item on show in a section above)
local MAX_SHOWN_COUNT = 9999 -- a stack bigger than this shows "*" for its count, like the game's own bags

-- A window's width, when nobody dragged one, from AUTO_MIN_COLUMNS to AUTO_MAX_COLUMNS, worked out on the whole
-- window (top and bottom rows, every section, not just the slots). In order: it fits the screen (no scrolling);
-- its shape (width : height) is in ASPECT_MIN to ASPECT_MAX, a little wider than tall; of those, Full
-- Inventory's last row is the fullest (fewest open spots: rows that pack tight); then the shape closest to
-- TARGET_ASPECT. With no width in that range, the shape closest to TARGET_ASPECT. Set when the window opens.
local AUTO_MIN_COLUMNS, AUTO_MAX_COLUMNS = 8, 20
local ASPECT_MIN, ASPECT_MAX, TARGET_ASPECT = 1.0, 1.4, 1.15
-- Dragged with its corner grip, a window is at least RESIZE_MIN_COLUMNS wide and as big as the player wants
-- past that (Robot 2026-12-03: bigger than what's in it is fine; the screen is the only limit). Its width is
-- WIDTH_BASE + columns x CELL (its padding and the unit box's, less the gap after the last square).
local RESIZE_MIN_COLUMNS = 8
local WIDTH_BASE = 2 * PAD + 2 * UNIT_PAD - SLOT_GAP

-- The column count for a window `width` wide (nearest whole column, at least the grip's least)
function M.ColumnsFor(width)
  local columns = math.floor((width - WIDTH_BASE) / CELL + 0.5)
  return math.max(columns, RESIZE_MIN_COLUMNS)
end

-- How far a window's shape is from the target, the same either way (twice too wide = twice too tall)
local function ShapeMiss(width, height)
  return math.abs(math.log(width / height / TARGET_ASPECT))
end

-- The column count a window opens at. slotCount = Full Inventory's squares; heightFor(columns) = how tall the
-- whole window would be at that width with everything shown (laid out for real: sections wrap differently at
-- every width); maxHeight = the most the screen allows.
---@param slotCount number
---@param heightFor fun(columns: number): number
---@param maxHeight number
---@return number columns
function M.PickColumns(slotCount, heightFor, maxHeight)
  local best -- { columns, fits, inRange, miss, height, openSpots }
  for columns = AUTO_MIN_COLUMNS, AUTO_MAX_COLUMNS do
    local height = heightFor(columns)
    local width, shownHeight = WIDTH_BASE + columns * CELL, math.min(height, maxHeight)
    local aspect = width / shownHeight
    local candidate = { columns = columns, fits = height <= maxHeight, height = height,
      inRange = aspect >= ASPECT_MIN and aspect <= ASPECT_MAX, miss = ShapeMiss(width, shownHeight),
      openSpots = (columns - slotCount % columns) % columns } -- (empty squares left in the last row)
    local better
    if not best then
      better = true
    elseif candidate.fits ~= best.fits then
      better = candidate.fits
    elseif not candidate.fits then -- (neither fits: the one that scrolls least)
      better = candidate.height < best.height
    elseif candidate.inRange ~= best.inRange then
      better = candidate.inRange
    elseif candidate.inRange and candidate.openSpots ~= best.openSpots then
      better = candidate.openSpots < best.openSpots
    else
      better = candidate.miss < best.miss
    end
    if better then best = candidate end
  end
  return best.columns
end

-- Blizzard's item buttons differ between clients: these call a method / a global function only where the
-- client has it
local function CallMethod(object, method, ...)
  local fn = object and object[method]
  if type(fn) == "function" then return fn(object, ...) end
end

local function CallGlobal(name, ...)
  local fn = _G[name]
  if type(fn) == "function" then return fn(...) end
end

local SlotKey, BagAndSlot = M.SlotKey, M.BagAndSlot -- "bag:slot" for a bag slot, and back

-- ============================================================================
-- Item buttons: shared look and fill (empty slots too: drop an item on one to put it there)
-- An item button below is one of Blizzard's (ContainerFrameItemButtonTemplate). What we keep on it starts
-- with "rt", so it can't collide with the game's own fields; button.bag / .slot say which bag slot it's for.
-- ============================================================================

-- The slot's square: the theme's outline color with the box color 1px inside, behind the item
local function PaintSlot(square)
  square.rtEdge:SetColorTexture(Theme.Color("border"))
  square.rtFill:SetColorTexture(Theme.Color("box"))
end

-- Gives a frame the slot square (frame.rtEdge / frame.rtFill), painted in the theme
local function AddSlotSquare(frame)
  frame.rtEdge = frame:CreateTexture(nil, "BACKGROUND", nil, -8)
  frame.rtEdge:SetAllPoints()
  frame.rtFill = frame:CreateTexture(nil, "BACKGROUND", nil, -7)
  frame.rtFill:SetPoint("TOPLEFT", 1, -1)
  frame.rtFill:SetPoint("BOTTOMRIGHT", -1, 1)
  PaintSlot(frame)
end

-- A faint grey icon inside a square, for squares that hint at what goes there (an empty slot of a special
-- bag, an open bank bag slot, the buy-a-bag-slot square). Hidden until shown.
local HINT_INSET, HINT_ALPHA = 5, 0.35
local function AddHintIcon(frame)
  local icon = frame:CreateTexture(nil, "BACKGROUND", nil, -6)
  icon:SetPoint("TOPLEFT", HINT_INSET, -HINT_INSET)
  icon:SetPoint("BOTTOMRIGHT", -HINT_INSET, HINT_INSET)
  icon:SetDesaturated(true)
  icon:SetAlpha(HINT_ALPHA)
  icon:Hide()
  return icon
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
local DEFAULT_GLOW_ATLAS = "bags-glow-white" -- the game's new-item glow for an item with no quality color
local function SetNewGlow(button, show, quality)
  button.rtNewGlow = show and true or false
  if quality ~= nil then button.rtQuality = quality end
  quality = button.rtQuality
  -- (a darkened square shows no glow; it comes back when it lights up)
  show = show and button.rtMatch ~= false
  local glow = button.NewItemTexture
  if type(glow) == "table" then
    if show then
      local atlas = NEW_ITEM_ATLAS_BY_QUALITY and quality and NEW_ITEM_ATLAS_BY_QUALITY[quality]
        or DEFAULT_GLOW_ATLAS
      if glow.SetAtlas then glow:SetAtlas(atlas) end
      glow:Show()
    else
      glow:Hide()
    end
  end
  if type(button.BattlepayItemTexture) == "table" then button.BattlepayItemTexture:Hide() end
  for _, animation in ipairs({ button.newitemglowAnim, button.flashAnim }) do
    if type(animation) == "table" then
      if show then
        if not animation:IsPlaying() then animation:Play() end
      else
        animation:Stop()
      end
    end
  end
end

-- An item you can't use, in TSM's red: how strong the glow around its square and the layer over its icon are
local UNUSABLE_GLOW_ALPHA, UNUSABLE_TINT_ALPHA = 0.9, 0.3

-- Fills a button from its bag slot, the way the default bags do (an empty slot shows just its square; an
-- empty slot in a special bag (reagent, soul, quiver...) shows that bag's icon, faint)
local function RefreshButton(button)
  local info = C_Container.GetContainerItemInfo(button.bag, button.slot) -- nil for an empty slot
  local isSpecialEmpty = not info and not button.rtBank and M.specialBags[button.bag]
  -- an open bank bag slot: a faint bag ("one goes here")
  local isOpenBagSlot = not info and button.area == BAG_SLOT_AREA
  if isSpecialEmpty then
    button.rtBagIcon:SetTexture(M.BagIcon(button.bag))
  elseif isOpenBagSlot then
    button.rtBagIcon:SetTexture(M.BAG_ICON)
  end
  button.rtBagIcon:SetShown((isSpecialEmpty or isOpenBagSlot) and true or false)
  button.rtSpecialEmpty = isSpecialEmpty and true or false
  CallGlobal("ClearItemButtonOverlay", button)
  SetNewGlow(button, info ~= nil and M.IsNewItem(button.bag, button.slot), info and info.quality)
  local isUnusable = info ~= nil and M.IsUnusable(button.bag, button.slot, info.hyperlink)
  if isUnusable then
    local r, g, b = Theme.RGB("negative")
    local marks = button.rtUnusable
    if marks.SetBackdropBorderColor then marks:SetBackdropBorderColor(r, g, b) end
    marks.glow:SetVertexColor(r, g, b, UNUSABLE_GLOW_ALPHA)
    marks.tint:SetColorTexture(r, g, b, UNUSABLE_TINT_ALPHA)
  end
  button.rtUnusable:SetShown(isUnusable and button.rtMatch ~= false)
  button.rtIsUnusable = isUnusable
  if not info then
    CallMethod(button, "SetHasItem", nil)
    if button.icon then button.icon:SetTexture(nil) end
    CallGlobal("SetItemButtonCount", button, 0)
    CallGlobal("SetItemButtonDesaturated", button, false)
    if button.SetItemButtonQuality then
      button:SetItemButtonQuality(nil)
    else
      CallGlobal("SetItemButtonQuality", button, nil)
    end
    CallMethod(button, "UpdateQuestItem", false, nil, nil)
    -- (the junk coin stays on a sold item's square unless it's taken off: Blizzard's own bags clear it here too)
    CallMethod(button, "UpdateJunkItem", nil, nil)
    if type(button.JunkIcon) == "table" then button.JunkIcon:Hide() end
    if type(button.Cooldown) == "table" then button.Cooldown:Hide() end
    button.rtEmpty = true
    return
  end
  button.rtEmpty = false
  CallMethod(button, "SetHasItem", info.iconFileID)
  if button.icon then button.icon:SetTexture(info.iconFileID) end
  CallGlobal("SetItemButtonCount", button, info.stackCount, (info.stackCount or 0) > MAX_SHOWN_COUNT)
  CallGlobal("SetItemButtonDesaturated", button, info.isLocked)
  if button.SetItemButtonQuality then
    button:SetItemButtonQuality(info.quality, info.hyperlink, false, info.isBound)
  else
    CallGlobal("SetItemButtonQuality", button, info.quality, info.hyperlink)
  end
  CallMethod(button, "UpdateJunkItem", info.quality, info.hasNoValue)
  CallMethod(button, "SetReadable", info.isReadable)
  if C_Container.GetContainerItemQuestInfo then
    local questInfo = C_Container.GetContainerItemQuestInfo(button.bag, button.slot)
    if questInfo then
      CallMethod(button, "UpdateQuestItem", questInfo.isQuestItem, questInfo.questID, questInfo.isActive)
    end
  end
  if type(button.Cooldown) == "table" and C_Container.GetContainerItemCooldown then
    local start, duration, enable = C_Container.GetContainerItemCooldown(button.bag, button.slot)
    if enable and enable ~= 0 and (start or 0) > 0 and (duration or 0) > 0 then
      button.Cooldown:SetCooldown(start, duration)
      button.Cooldown:Show()
    else
      button.Cooldown:Hide()
    end
  end
  CallMethod(button, "UpdateItemContextMatching")
  if type(button.IconBorder) == "table" and button.IconBorder.SetAlpha then
    button.IconBorder:SetAlpha(button.rtMatch == false and 0 or 1)
  end
end

-- A darkened square (shown in a section above, or a search miss) is just the dark item: no new-item glow,
-- no red can't-use marks, no quality border. They come back when it lights up again.
local function ShowMarks(button)
  local isLit = button.rtMatch ~= false
  SetNewGlow(button, button.rtNewGlow)
  button.rtUnusable:SetShown((button.rtIsUnusable and isLit) and true or false)
  if button.rtSetMark then
    button.rtSetMark.chip:SetColorTexture(Theme.Color("background"))
    button.rtSetMark:SetShown((button.rtInSet and isLit) and true or false)
  end
  if type(button.IconBorder) == "table" and button.IconBorder.SetAlpha then
    button.IconBorder:SetAlpha(isLit and 1 or 0)
  end
end

-- ============================================================================
-- Gold (the bottom right of both windows)
-- ============================================================================

local MoneyText, Money = M.MoneyText, M.Money

-- Every character's gold on this realm + faction: names in the text color (yours in gold), then the total
local function GoldTooltip(tooltip)
  local realmFaction, characters, total = M.Gold()
  local goldR, goldG, goldB = Theme.Color("accent")
  local textR, textG, textB = Theme.Color("text")
  tooltip:AddLine("Gold on " .. realmFaction, goldR, goldG, goldB)
  for _, character in ipairs(characters) do
    local amount = MoneyText(character.copper)
    if character.isPlayer then
      tooltip:AddDoubleLine(character.name, amount, goldR, goldG, goldB, textR, textG, textB)
    else
      tooltip:AddDoubleLine(character.name, amount, textR, textG, textB, textR, textG, textB)
    end
  end
  tooltip:AddDoubleLine("Total", MoneyText(total), goldR, goldG, goldB, textR, textG, textB)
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
  local view = setmetatable({ key = spec.key, spec = spec, buttons = {}, holders = {}, headers = {},
    unitBoxes = {}, holes = {} }, View)
  view:SetColumns(START_COLUMNS)
  M.views[spec.key] = view
  return view
end

-- Sets how many squares wide the window is, and the widths that follow from it
function View:SetColumns(columns)
  self.columns = columns
  self.gridWidth = columns * CELL - SLOT_GAP -- the squares of one full row
  self.contentWidth = self.gridWidth + UNIT_PAD * 2 -- a unit's box around them
  -- (the window: same padding both sides; the thin scrollbar sits inside the right padding)
  self.width = self.contentWidth + PAD * 2
end

-- The frame a bag's item buttons sit in. Blizzard's item buttons read their bag from their parent's ID, so
-- every bag gets a holder with its ID.
function View:Holder(bag)
  local holder = self.holders[bag]
  if not holder then
    -- (the bank's bag slots sit in the strip above the window; every other square in the scrolling sections)
    local parent = bag == M.BankBagContainer() and self.win.bagStrip or self.win.child
    holder = CreateFrame("Frame", nil, parent)
    holder:SetID(bag)
    holder:SetAllPoints(parent)
    self.holders[bag] = holder
  end
  return holder
end

local WHITE_TEXTURE = "Interface\\Buttons\\WHITE8x8" -- the game's plain white square, for thin outlines
local UNUSABLE_GLOW_SCALE = 1.8 -- the glow around an unusable item, as a multiple of its square

-- The item button for a bag slot in one area of the window ("top", "all" or the bank's bag strip), made the
-- first time it's needed
function View:Button(area, bag, slot)
  local slotKey = SlotKey(bag, slot)
  local key = ButtonKey(area, slotKey)
  local button = self.buttons[key]
  if button then return button end
  button = CreateFrame("ItemButton", nil, self:Holder(bag), "ContainerFrameItemButtonTemplate")
  button:SetID(slot)
  button:SetSize(SLOT_SIZE, SLOT_SIZE)
  button.bag, button.slot, button.key, button.slotKey, button.area = bag, slot, key, slotKey, area
  button.rtBank = self.spec.bank or false
  AddSlotSquare(button)
  -- An empty slot in a special bag: that bag's icon, faint and grey, so you can tell which bag it is
  button.rtBagIcon = AddHintIcon(button)
  -- A thin outline in TSM's accent color, shown on search matches
  local outline = CreateFrame("Frame", nil, button, UI.BACKDROP_TEMPLATE)
  outline:SetPoint("TOPLEFT", -2, 2)
  outline:SetPoint("BOTTOMRIGHT", 2, -2)
  if outline.SetBackdrop then
    outline:SetBackdrop({ edgeFile = WHITE_TEXTURE, edgeSize = 1 })
  end
  outline:Hide()
  button.rtOutline = outline
  -- Items you can't use, in TSM's red: an outline, a soft glow around the square (the game's button glow,
  -- tinted) and a see-through layer over the icon. One frame above the item, so it all shows / hides together.
  local unusable = CreateFrame("Frame", nil, button, UI.BACKDROP_TEMPLATE)
  unusable:SetAllPoints()
  if unusable.SetBackdrop then
    unusable:SetBackdrop({ edgeFile = WHITE_TEXTURE, edgeSize = 2 })
  end
  unusable.glow = unusable:CreateTexture(nil, "BACKGROUND")
  unusable.glow:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
  unusable.glow:SetBlendMode("ADD")
  unusable.glow:SetPoint("CENTER", button, "CENTER", 0, 0)
  unusable.glow:SetSize(SLOT_SIZE * UNUSABLE_GLOW_SCALE, SLOT_SIZE * UNUSABLE_GLOW_SCALE)
  unusable.tint = unusable:CreateTexture(nil, "ARTWORK")
  unusable.tint:SetPoint("TOPLEFT", 2, -2)
  unusable.tint:SetPoint("BOTTOMRIGHT", -2, 2)
  unusable:Hide()
  button.rtUnusable = unusable
  -- An item from one of your equipment sets: a small grey shield (greyed like the bag icon on a special
  -- bag's empty slot) in the bottom-right corner, on a thin edge in the theme's background so it stands off
  -- the item. (That's where a stack's count goes, but set items are gear: they don't stack.)
  local setMark = CreateFrame("Frame", nil, button)
  setMark:SetSize(SET_MARK_SIZE, SET_MARK_SIZE)
  setMark:SetPoint("BOTTOMRIGHT", -1, 1)
  setMark.chip = setMark:CreateTexture(nil, "BACKGROUND") -- (the thin edge behind the shield)
  setMark.chip:SetAllPoints()
  setMark.icon = setMark:CreateTexture(nil, "ARTWORK")
  setMark.icon:SetPoint("TOPLEFT", SET_MARK_EDGE, -SET_MARK_EDGE)
  setMark.icon:SetPoint("BOTTOMRIGHT", -SET_MARK_EDGE, SET_MARK_EDGE)
  setMark.icon:SetTexture(M.SET_ICON)
  setMark.icon:SetTexCoord(SET_MARK_CROP, 1 - SET_MARK_CROP, SET_MARK_CROP, 1 - SET_MARK_CROP)
  setMark.icon:SetDesaturated(true)
  setMark:SetAlpha(SET_MARK_ALPHA) -- (the whole mark, edge included, so the item shows through it)
  setMark:Hide()
  button.rtSetMark = setMark
  -- Hovering a new item: it's seen, the glow goes (from both of the slot's buttons)
  local view = self
  button:HookScript("OnEnter", Core.Guard(M, "clearing a new item's glow", function(hovered)
    if not hovered.rtNewGlow then return end
    if C_NewItems and C_NewItems.RemoveNewItem then C_NewItems.RemoveNewItem(hovered.bag, hovered.slot) end
    for _, twinArea in ipairs({ "top", "all" }) do
      local twin = view.buttons[ButtonKey(twinArea, hovered.slotKey)]
      if twin then SetNewGlow(twin, false) end
    end
  end))
  -- An open bank bag slot says what it's for (with a bag in it, the game shows the bag's own tooltip).
  -- The tooltip hangs off a little frame of its own, not the item button: while an item button owns the
  -- tooltip, the game re-runs the button's own tooltip code every 0.2s, which hides it again on an empty slot.
  if area == BAG_SLOT_AREA then
    local tipOwner = CreateFrame("Frame", nil, button)
    tipOwner:SetAllPoints()
    button.rtTipOwner = tipOwner
    button:HookScript("OnEnter", function(hovered)
      if not hovered.rtEmpty then return end
      Core.Tooltip.Show(tipOwner, function(tooltip)
        tooltip:AddLine("Bank bag slot", Theme.Color("accent"))
        Core.Tooltip.AddWrapped(tooltip, "Drop a bag here to add its slots to your bank.")
      end, { module = M, context = "explaining a bank bag slot" })
    end)
    button:HookScript("OnLeave", function() Core.Tooltip.Hide() end)
  end
  self.buttons[key] = button
  return button
end

-- Every slot's item buttons (the sections' and Full Inventory's), made ahead while out of combat. An item
-- button made during combat can't use items for the rest of the session: the game blocks it ("blocked from an
-- action only available to the Blizzard UI"), so right-clicking a potion or scroll did nothing. Bags can't
-- change size in combat, so making them all up front covers every slot (Baganator does the same). Returns
-- false in combat: the caller tries again once it ends.
local BUTTON_AREAS = { "top", "all" }
function View:CreateAllButtons()
  if InCombatLockdown and InCombatLockdown() then return false end
  if not self.win then self:CreateWindow() end
  for _, bag in ipairs(self.spec.bank and M.BankIDs() or M.BagIDs()) do
    for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
      for _, area in ipairs(BUTTON_AREAS) do
        local isNew = self.buttons[ButtonKey(area, SlotKey(bag, slot))] == nil
        local button = self:Button(area, bag, slot)
        if isNew then button:Hide() end -- (shown when the window lays it out)
      end
    end
  end
  return true
end

-- How a square looks. Searching: matches normal with the accent outline, the rest dark (empty slots too).
-- Not searching: normal, except an All items square whose item is on show in an open section above
-- (button.rtShownAbove) is dark, like a search miss. Nothing moves either way.
-- button.rtMatch = whether the square is lit (true) or dark (false).
function View:Look(button, item)
  local searchText = self.win.searchText or ""
  local isLit
  if searchText ~= "" then
    isLit = item ~= nil and M.MatchesSearch(item, searchText)
  else
    isLit = not button.rtShownAbove
  end
  if button.SetMatchesSearch then
    button:SetMatchesSearch(isLit)
  else
    button:SetAlpha(isLit and 1 or DARK_ALPHA)
  end
  local outline = button.rtOutline
  if searchText ~= "" and isLit then
    if outline.SetBackdropBorderColor then outline:SetBackdropBorderColor(Theme.Color("accent")) end
    outline:Show()
  else
    outline:Hide()
  end
  button.rtMatch = isLit
  button.rtInSet = item ~= nil and item.inSet or false
  ShowMarks(button)
end

-- ============================================================================
-- Layout: every square sits on one shared column grid, so they're all the same distance apart. Each unit
-- sits in its own light box on its own line(s), in the player's order: a header over its squares. A
-- container (AH / Disenchant / Vendor, or one the player made) has one header for the whole box and its
-- sections side by side under it. A folded unit is just its header with a count. A small section (Keys)
-- gets smaller squares. Returns the content height.
-- ============================================================================

-- A section header: TSM's arrow + the label; click folds / unfolds its unit
function View:Header(index)
  local header = self.headers[index]
  if not header then
    header = CreateFrame("Button", nil, self.win.child)
    header:SetHeight(HEADER_HEIGHT - 2)
    header.caret = header:CreateTexture(nil, "ARTWORK") -- (the fold arrow)
    header.caret:SetPoint("LEFT", header, "LEFT", -2, 0)
    header.text = Theme.Text(header:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall"), "header")
    header.text:SetPoint("LEFT", header, "LEFT", HEADER_INDENT, 0)
    header.text:SetPoint("RIGHT", header, "RIGHT", 0, 0)
    header.text:SetJustifyH("LEFT")
    header.text:SetWordWrap(false)
    local view = self
    header:SetScript("OnClick", Core.Guard(M, "folding a bag section", function(clicked)
      if not clicked.unitKey then return end
      M.ToggleCollapsed(clicked.unitKey, view.key)
      view:Refresh(false, true) -- the window grows / shrinks to fit (its top stays put)
    end))
    header:SetScript("OnEnter", function(hovered)
      hovered.caret:SetVertexColor(Theme.Color("text"))
      if not hovered.tip then return end -- (only a unit that explains itself, like Full Inventory)
      Core.Tooltip.Show(hovered, function(tooltip)
        tooltip:AddLine(hovered.tipTitle, Theme.Color("accent"))
        Core.Tooltip.AddWrapped(tooltip, hovered.tip)
      end, { module = M, context = "explaining a bag section" })
    end)
    header:SetScript("OnLeave", function(hovered)
      hovered.caret:SetVertexColor(Theme.Color("textDim"))
      if hovered.tip then Core.Tooltip.Hide() end
    end)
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
  UI.SectionBox(box) -- (the same box look Group Mail Fix's lists have)
  return box
end

-- What's shown, in order. A block is one header with the squares under it:
-- { label, keys = its squares' keys, area = "top" / "all", unit, small, folded, heading, plain }.
-- A section on its own is one block: its header (arrow + name; a click folds it) over its squares.
-- A container is its own header first (heading: arrow + the container's name, a line to itself; a click folds
-- the whole box), then its sections side by side, each under a plain label (plain: no arrow, no click).
-- Folded, either one is just a header with its item count.
function View:Blocks(order)
  local blocks = {}
  for _, unit in ipairs(M.Units()) do
    local folded = M.IsCollapsed(unit.key, self.key)
    if unit.all then
      blocks[#blocks + 1] = { label = unit.label, keys = folded and {} or self.allOrder, area = "all", unit = unit,
        folded = folded }
    else
      local squareCount, itemCount = 0, 0 -- (squares include the open ones kept for items that left)
      for _, sectionKey in ipairs(unit.parts) do
        squareCount = squareCount + #order[sectionKey]
        itemCount = itemCount + M.CountItems(self.scan, order[sectionKey])
      end
      if squareCount > 0 then
        if folded then
          blocks[#blocks + 1] = { label = ("%s (%d)"):format(unit.label, itemCount), keys = {}, unit = unit,
            folded = true }
        else
          -- The sections with something to show. A box showing just one, under the box's own name (DNS's box
          -- with only DNS's own items), is drawn as that one section: one header, not the same name twice.
          local shownSections = {}
          for _, sectionKey in ipairs(unit.parts) do
            if #order[sectionKey] > 0 then shownSections[#shownSections + 1] = M.sectionByKey[sectionKey] end
          end
          local asBox = unit.container
            and not (#shownSections == 1 and shownSections[1].label:lower() == unit.label:lower())
          if asBox then
            blocks[#blocks + 1] = { label = unit.label, keys = {}, unit = unit, heading = true }
          end
          for _, section in ipairs(shownSections) do
            blocks[#blocks + 1] = { label = section.label, keys = order[section.key], area = "top", unit = unit,
              small = section.small, plain = asBox }
          end
        end
      end
    end
  end
  return blocks
end

local LABEL_CHAR_WIDTH = 6.5 -- a header's width per letter, when the game can't measure the text
local LABEL_ROOM = 16 -- added to a header's text: its fold arrow and a little air

-- How wide a block's header text is. Measured on one hidden font string and kept for the refresh (View:Refresh
-- empties the keep), never on the live headers: trying a window width is arithmetic, not drawing.
function View:LabelWidth(block)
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
      math.max(1, math.ceil((self:LabelWidth(block) + LABEL_ROOM + SLOT_GAP) / CELL)))
    -- perRow: squares per row; span: columns the block takes on its line (at least its name)
    local perRow, span
    if block.heading then -- a container's own header: a line to itself
      NewLine()
      perRow, span = columns, columns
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
    -- (a short last row in All items just leaves the rest of that row open)
    local rows = math.ceil(#keys / perRow)
    if block.heading then -- its sections start right under it
      column, y, lineHeight = 0, y - HEADER_HEIGHT - HEADING_GAP, 0
    else
      local blockHeight = rows > 0 and (HEADER_HEIGHT + rows * cell - SLOT_GAP * scale) or HEADER_HEIGHT
      lineHeight = math.max(lineHeight, blockHeight)
      column = (block.small or block.area == "all") and columns or (column + span)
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
  for blockIndex, block in ipairs(blocks) do
    local place = plan.blocks[blockIndex]
    local keys, scale, cell, perRow = block.keys, place.scale, place.cell, place.perRow
    local blockLeft, blockTop = place.left, place.top
    local header = self:Header(blockIndex)
    header.text:SetText(block.label)
    header.tip, header.tipTitle = block.unit.tip, block.unit.label
    -- (a plain label, a section's name inside its container, has no arrow and doesn't fold anything)
    header.unitKey = not block.plain and block.unit.key or nil
    header:EnableMouse(not block.plain)
    header.caret:SetShown(not block.plain)
    header.text:SetPoint("LEFT", header, "LEFT", block.plain and 0 or HEADER_INDENT, 0)
    Theme.Text(header.text, block.plain and "subheader" or "header")
    header:ClearAllPoints()
    header:SetPoint("TOPLEFT", child, "TOPLEFT", blockLeft, blockTop)
    header:SetWidth((block.small or block.heading) and gridWidth or (place.span * CELL - SLOT_GAP))
    UI.SetIcon(header.caret, block.folded and "caretRight" or "caretDown", "textDim")
    header:Show()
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
        button.rtShownAbove = block.area == "all" and M.ShownAbove(item, self.key) or false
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

-- The least height this window has now: MIN_HEIGHT, or while the groups sidebar is open the height the sidebar
-- needs (bundle 1e: on shorter bags it hung lower than the window), never past what the screen allows
function View:LeastHeight()
  local groupPanel = UI.groupPanel
  if self.spec.bank or not (groupPanel and groupPanel.minHeight and groupPanel.isOpen and groupPanel.isOpen()) then
    return MIN_HEIGHT
  end
  local screenHeight = UIParent and UIParent.GetHeight and UIParent:GetHeight() or FALLBACK_SCREEN_HEIGHT
  local maxHeight = type(screenHeight) == "number" and screenHeight * MAX_SCREEN_SHARE or FALLBACK_MAX_HEIGHT
  return math.max(math.min(groupPanel.minHeight, maxHeight), MIN_HEIGHT)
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

-- Redraws from the bags (or bank). sort = re-sort (else items keep their spots). fit = size the window (only
-- when it opens, so it never jumps while open): the size it was left at with its grip, or else to its slots
-- and content.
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
  -- (as tall as the screen lets a window that sizes itself be: 80% of it)
  local screenHeight = UIParent and UIParent.GetHeight and UIParent:GetHeight() or FALLBACK_SCREEN_HEIGHT
  local maxHeight = screenHeight * MAX_SCREEN_SHARE
  if type(maxHeight) ~= "number" then maxHeight = FALLBACK_MAX_HEIGHT end
  local blocks = self:Blocks(order)
  if fit and not savedSize then -- its width from its shape: worked out at each width it could have, then picked
    local view = self
    -- (worked out, not drawn: only the width picked is laid out on screen, below; 14 full layouts a time made
    -- opening the bags hitch for about 200 ms)
    self:SetWindowColumns(M.PickColumns(#scan.all, function(columns)
      view:SetColumns(columns)
      return TOP_BAND + view:PlanLayout(blocks).height + BOTTOM_BAND
    end, maxHeight))
  end
  local contentHeight = self:Layout(scan, blocks)
  UI.SetListHeight(win.scroll, win.child, contentHeight)
  if fit then -- its top edge staying where it is
    self:KeepTop()
    local least = self:LeastHeight() -- (MIN_HEIGHT, or the open sidebar's own least)
    if savedSize then
      win:SetHeight(math.max(savedSize.height, least))
    else -- as tall as what's shown, up to 80% of the screen
      win:SetHeight(math.min(math.max(TOP_BAND + contentHeight + BOTTOM_BAND, least), math.max(maxHeight, least)))
    end
  end
  self:RefreshTopRow()
  self:LayoutBagStrip()
  win.free:SetText(FreeSlotsText(scan))
  win.money:SetText(Money())
  local missingSources = M.MissingSources()
  win.note:SetText(#missingSources > 0 and ("%sNo TSM source %s. Quick Setup adds it.|r"):format(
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

function View:CreateTopRow()
  local win, view = self.win, self
  -- The open strip on top: just the window's name, centered (grab anywhere on it to drag the window)
  win.title = Theme.Text(win:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "windowName")
  UI.PlaceWindowTitle(win.title, win, PAD, PAD)
  win.title:SetText(self.spec.title)
  -- One row, right to left: close, settings, Sort, (bank: Buy tab); the search box takes the rest
  win.close = UI.CloseButton(win, function() view:Close() end, M, "closing your bags", ROW_HEIGHT) -- as tall as the row
  win.close:SetPoint("TOPRIGHT", win, "TOPRIGHT", -PAD, -SEARCH_TOP)
  win.settings = UI.IconButton(win, ROW_HEIGHT, "configure", "Settings", "Open RoboTools Bags' settings.", M)
  win.settings:SetPoint("RIGHT", win.close, "LEFT", -4, 0)
  win.settings:SetScript("OnClick", Core.Guard(M, "opening RoboTools Bags' settings", function() M.OpenOptions() end))
  -- Groups (the bags window only), at the left end of the row, on the side its sidebar opens: the sidebar
  -- another part of the Suite offers for your TSM groups (Group Picker's: move items between groups, pick what
  -- shows here). Not there while nothing offers one.
  if not self.spec.bank then
    win.groups = UI.Button(win, GROUPS_WIDTH, ROW_HEIGHT)
    win.groups:SetPoint("TOPLEFT", win, "TOPLEFT", PAD, -SEARCH_TOP)
    -- (the name is a text of its own, not the button's: a button puts its own text back in the middle when its
    -- state changes, which undid the lift. The button's text stays empty; its spot is set once, here)
    local groupsName = win.groups:CreateFontString(nil, "OVERLAY")
    Theme.Text(groupsName, "title")
    groupsName:SetPoint("CENTER", win.groups, "CENTER", 0, GROUPS_LABEL_LIFT)
    groupsName:SetText("Groups")
    groupsName:SetTextColor(Theme.Color("text"))
    Theme.OnRefresh(function() groupsName:SetTextColor(Theme.Color("text")) end)
    win.groups.name = groupsName
    -- A filled arrow beside the name, so it reads as open / shut: shut, it points out to the side the sidebar
    -- opens on ("◀ Groups" when that's the left); open, it points back at the bags ("Groups ▶"). Its height is
    -- always the name's (see NameGroupsButton)
    local arrow = win.groups:CreateTexture(nil, "OVERLAY")
    win.groups.arrow = arrow
    local function NameGroupsButton()
      local groupPanel = UI.groupPanel
      local isOpen = groupPanel and groupPanel.isOpen and groupPanel.isOpen() and true or false
      local opensLeft = true -- (where the screen has room: the bags sit on the right unless they were moved)
      if groupPanel and groupPanel.isOnLeft then opensLeft = groupPanel.isOnLeft() and true or false end
      local pointsLeft = opensLeft ~= isOpen
      UI.SetIcon(arrow, pointsLeft and "caretLeft" or "caretRight", "text")
      -- The name is never moved here (it keeps the middle of the button, set once when the button was made);
      -- only the arrow jumps, to the button's left or right edge, so nothing about it can nudge the name.
      -- It's anchored to the name's own middle, not the button's, so its height is the name's whichever side
      -- it's on (bundle 1g step 5: level when open, too low when shut, with both tied to the button)
      local edgeOffset = GROUPS_WIDTH / 2 - GROUPS_ARROW_EDGE - Theme.SIZE.icon / 2
      arrow:ClearAllPoints()
      arrow:SetPoint("CENTER", groupsName, "CENTER", pointsLeft and -edgeOffset or edgeOffset, 0)
    end
    NameGroupsButton()
    win.groups:HookScript("OnShow", Core.Guard(M, "naming the Groups button", NameGroupsButton))
    win.groups:SetScript("OnClick", Core.Guard(M, "opening the groups sidebar", function()
      local groupPanel = UI.groupPanel
      if groupPanel then Core.SafeCall(groupPanel.module, "opening the groups sidebar", groupPanel.toggle) end
      NameGroupsButton()
      self:GrowForSidebar() -- (open: at least as tall as the sidebar, so their bottom edges line up)
    end))
    UI.AddTip(win.groups, "Groups", "Opens or closes your TSM groups beside the bags. Drag an item onto a group " ..
      "to put it there, and click a group's eye to show it as a section here.", M)
  end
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

function View:CreateWindow()
  local view, name = self, self.spec.frameName
  local win = CreateFrame("Frame", name, UIParent, UI.BACKDROP_TEMPLATE)
  self.win = win
  win:SetSize(self.width, START_HEIGHT)
  win:SetFrameStrata("MEDIUM")
  win:SetToplevel(true)
  win:SetClampedToScreen(true)
  win:EnableMouse(true)
  win:SetMovable(true)
  win:RegisterForDrag("LeftButton")
  win:SetScript("OnDragStart", win.StartMoving)
  win:SetScript("OnDragStop", Core.Guard(M, "saving where your bags window sits", function(dragged)
    dragged:StopMovingOrSizing()
    view:SavePoint()
  end))
  win:Hide()
  UI.CloseOnEscape(name)

  -- The corner grip: whole columns wide, any height (the sections scroll). Not in combat: the item squares
  -- are the game's own buttons, and the window can't change size around them then.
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

  win.scroll, win.child = UI.ScrollList(win, self.contentWidth)
  win.scroll:SetPoint("TOPLEFT", win, "TOPLEFT", PAD, -TOP_BAND)
  win.scroll:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", -PAD, BOTTOM_BAND)
  -- Over the squares while a Sort runs, so a click can't land on a slot whose item just moved
  win.busy = CreateFrame("Frame", nil, win)
  win.busy:SetAllPoints(win.scroll)
  win.busy:SetFrameStrata("HIGH") -- (the window and its squares are MEDIUM)
  win.busy:EnableMouse(true)
  win.busy:Hide()

  -- Bottom row (mirrors the top row): free slots, a warning when a TSM flag source is missing, and your
  -- gold (hover: every character's on this realm + faction)
  local foot = CreateFrame("Frame", nil, win)
  foot:SetPoint("BOTTOMLEFT", win, "BOTTOMLEFT", PAD, BOTTOM_EDGE)
  foot:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", -PAD, BOTTOM_EDGE)
  foot:SetHeight(ROW_HEIGHT)
  win.foot = foot
  win.free = Theme.Text(foot:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
  win.free:SetPoint("LEFT", foot, "LEFT", 0, 0)
  win.note = Theme.Text(foot:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
  win.note:SetPoint("CENTER", foot, "CENTER", 0, 0)
  local goldArea = CreateFrame("Frame", nil, foot)
  goldArea:SetSize(GOLD_WIDTH, ROW_HEIGHT)
  goldArea:SetPoint("RIGHT", foot, "RIGHT", 0, 0)
  goldArea:EnableMouse(true)
  win.money = Theme.Text(goldArea:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
  win.money:SetPoint("RIGHT", goldArea, "RIGHT", 0, 0)
  goldArea:SetScript("OnEnter", function(hovered)
    Core.Tooltip.Show(hovered, GoldTooltip, { module = M, context = "showing your gold" })
  end)
  goldArea:SetScript("OnLeave", function() Core.Tooltip.Hide() end)
  win.goldTile = goldArea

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
  for _, view in pairs(M.views) do
    if view:IsOpen() then view:Refresh(sort) end
  end
end

-- ============================================================================
-- Taking over the bags (B, the bag buttons, vendor / mailbox / bank opening them) and the bank
-- ============================================================================

-- A frame that's never shown: Blizzard's own bag and bank windows are parented to it, so they can't show
local hiddenParent

local function HiddenParent()
  if not hiddenParent then
    hiddenParent = CreateFrame("Frame")
    hiddenParent:Hide()
  end
  return hiddenParent
end

local BLIZZARD_BAG_FRAMES = 6 -- the game's own bag windows are ContainerFrame1 .. ContainerFrame6

local function HideDefaultBags()
  for index = 1, BLIZZARD_BAG_FRAMES do
    local bagFrame = _G["ContainerFrame" .. index]
    if bagFrame and bagFrame.SetParent then bagFrame:SetParent(HiddenParent()) end
  end
  if ContainerFrameCombinedBags and ContainerFrameCombinedBags.SetParent then
    ContainerFrameCombinedBags:SetParent(HiddenParent())
  end
end

-- Blizzard's bank window: see-through until the first visit has set it up, then put away for good (its
-- own scripts off, so it never opens over ours)
local bankHidden = false
-- The first visit to a banker: Blizzard's bank window is still alive, from the banker opening until it's put
-- away a frame later, and it runs the game's own bag functions as it shows and hides. While this is set,
-- none of those can close the bags the banker just opened (see RequestBags).
local bankSettling = false
local function HideDefaultBank()
  if bankHidden or not BankFrame then return end
  bankHidden = true
  for _, script in ipairs({ "OnHide", "OnEvent", "OnShow" }) do BankFrame:SetScript(script, nil) end
  BankFrame:Hide()
  BankFrame:SetParent(HiddenParent())
end

-- One key press (one frame) decides once. Several of Blizzard's bag functions call each other on a single
-- press, in an order we don't control (and Blizzard's idea of whether its own bags are open can be stale),
-- so every call in a press works from whether our bags were open when the press began: any toggle in it
-- means "the opposite of that", and an open / shut (vendor, mailbox, Esc) only counts when nothing toggled.
-- request = "toggle" / "open" / "shut".
local press -- { at = GetTime(), wasOpen, toggled }
local function RequestBags(request)
  if bankSettling then return end -- (the banker just opened them: Blizzard's bank window doesn't get a say)
  local now = Core.Now()
  if not press or press.at ~= now then press = { at = now, wasOpen = M.bags:IsOpen() } end
  local shouldOpen
  if request == "toggle" then
    press.toggled = true
    shouldOpen = not press.wasOpen
  elseif press.toggled then
    return
  else
    shouldOpen = request == "open"
  end
  if shouldOpen then M.Open() else M.Close() end
end
local function ToggleOnce() RequestBags("toggle") end

-- Opening / closing from inside Open/CloseAllBags is handled by those hooks
local function FromAllBags()
  local stack = debugstack and debugstack() or ""
  return stack:find("OpenAllBags", 1, true) or stack:find("CloseAllBags", 1, true)
end

-- Runs fn(button) on every shown button for a bag slot (it can have one in the sections and one in All items,
-- in either window)
local function EachButton(bag, slot, fn)
  for _, view in pairs(M.views) do
    for _, area in ipairs({ "top", "all" }) do
      local button = view.buttons[ButtonKey(area, SlotKey(bag, slot))]
      if button and button:IsShown() then fn(button) end
    end
  end
end

-- Added at load time, so a turned-off module's command can still say it's off
ns.Suite.AddDevCommand("bags", M,
  "RoboTools Bags: every bag as the game describes it, to copy into a bug report (reset = forget bags that " ..
  "refused an item)", function(rest)
    if strtrim(rest or ""):lower() == "reset" then
      M.ForgetRefusingBags()
      M:Print("Sort will use every bag again.")
      return
    end
    UI.OpenCopyWindow("RoboTools Bags: bag report", M.BagReport())
  end)

function M.EnableBags()
  M.otherAddon = M.OtherBagAddon()
  if M.otherAddon then -- another bag addon owns the bags and the bank: say so once, so B doing nothing makes sense
    M:Print(M.OtherBagAddonNote() .. " Its settings page has a button for that: /robotools opt.")
    return
  end
  -- The sections changed somewhere other than the settings page (a group tree's eye): the open windows catch up
  function M.SectionsChanged()
    M.RefreshAll(true)
  end
  -- Group trees that ask for it (Group Picker's) get the eye that shows a group as a section here
  UI.SetGroupToggle(M.GROUP_TOGGLE)
  -- ...and the rows for what isn't a group (Suggest and its flags, Quest, Keys, Other), under the groups
  UI.SetSectionList(M.SECTION_LIST)
  HideDefaultBags()
  if BankFrame and BankFrame.SetAlpha then BankFrame:SetAlpha(0) end
  ToggleAllBags = Core.Guard(M, "opening your bags", ToggleOnce)
  local function Hook(name, fn)
    if type(_G[name]) ~= "function" or not hooksecurefunc then return end
    hooksecurefunc(name, Core.Guard(M, "opening your bags", fn))
  end
  Hook("ToggleBackpack", function() if not FromAllBags() then ToggleOnce() end end)
  Hook("ToggleBag", function() if not FromAllBags() then ToggleOnce() end end)
  Hook("OpenAllBags", function() RequestBags("open") end)
  Hook("CloseAllBags", function() RequestBags("shut") end) -- (Esc runs this too, so one Esc closes the bags)
  Hook("OpenBackpack", function() if not FromAllBags() then RequestBags("open") end end)

  -- Every bag slot's buttons, made out of combat (View:CreateAllButtons): at login, whenever the bags change
  -- (a new bag), and when combat ends if it couldn't then
  local function CreateBagButtons() M.bags:CreateAllButtons() end
  M:RegisterEvent("PLAYER_ENTERING_WORLD", CreateBagButtons, "getting your bag slots ready")
  M:RegisterEvent("PLAYER_REGEN_ENABLED", CreateBagButtons, "getting your bag slots ready after combat")

  -- The banker: our bank window and the bags open together, and close together
  M:RegisterEvent("BANKFRAME_OPENED", function()
    M.atBank = true
    if C_Timer then
      -- (the first visit only; over as soon as Blizzard's window is put away, even if that goes wrong)
      bankSettling = not bankHidden
      C_Timer.After(0, function()
        Core.SafeCall(M, "putting away Blizzard's bank window", HideDefaultBank)
        bankSettling = false
      end)
    end
    M.bank:CreateAllButtons()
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
    CreateBagButtons() -- (a new bag's slots get theirs before they're ever shown; does nothing in combat)
    -- (view.dirty = it has to redraw when it next can: when it opens, or when its Sort is done)
    for _, view in pairs(M.views) do
      if M.IsTidying(view.key) then
        view.dirty = true -- (a window waits for its Sort to finish: it redraws once, at the end)
      elseif view:IsOpen() then
        view:Refresh(false) -- (never sorts while open: nothing shifts)
      else
        view.dirty = true
      end
    end
    M.BagsChanged()
    M.TidyCheck()
  end, "updating your bags")
  M:RegisterEvent("ITEM_LOCK_CHANGED", function(_, bag, slot)
    if bag and slot then EachButton(bag, slot, RefreshButton) end
    M.TidyCheck() -- (a Sort's moves are done the moment their items unlock)
  end, "updating a bag slot")
  M:RegisterEvent("UI_ERROR_MESSAGE", function() M.OnGameError() end, "sorting your bags after the game refused a move")
  M:RegisterEvent("BAG_UPDATE_COOLDOWN", function()
    for _, view in pairs(M.views) do
      if view:IsOpen() then
        for _, button in pairs(view.buttons) do
          if button:IsShown() then RefreshButton(button) end
        end
      end
    end
  end, "updating item cooldowns")
  M:RegisterEvent("EQUIPMENT_SETS_CHANGED", function()
    for _, view in pairs(M.views) do
      if view:IsOpen() then view:Refresh(true) else view.dirty = true end
    end
  end, "updating your equipment sets")
  M:RegisterEvent("SPELLS_CHANGED", function()
    -- learned (or dropped) Enchanting: soulbound DE items move between Disenchant and Vendor
    if M.CanDisenchant() == M.couldDisenchant then return end
    for _, view in pairs(M.views) do
      if view:IsOpen() then view:Refresh(false) end
    end
  end, "checking whether you can disenchant")
  M:RegisterEvent("PLAYER_LEVEL_UP", function()
    M.ForgetUnusable() -- items that needed a higher level may be usable now
    for _, view in pairs(M.views) do
      if view:IsOpen() then view:Refresh(false) end
    end
  end, "checking which gear you can use")
  M:RegisterEvent("PLAYER_MONEY", function()
    for _, view in pairs(M.views) do
      if view:IsOpen() then
        view.win.money:SetText(Money())
        view:RefreshTopRow()
      end
    end
  end, "updating your gold")
end
