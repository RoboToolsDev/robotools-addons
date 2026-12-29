-- RT Bags: the windows (Window.lua, Layout.lua, Frame.lua, BagRow.lua, Takeover.lua, in load order; this one: the
-- sizes, the squares and the view class's buttons). The bags and the bank are two views made the same way
-- (M.NewView), so they look and work exactly alike. The title strip: the name, the gear and the X (the core's
-- chrome). Under it one row: (bags: Groups), search, (bank: Buy tab), Sort (TSM look). Then the boxes (a header over a
-- grid of Blizzard item buttons; click a header to fold it), Full Inventory among them (every slot, each square keeping
-- its spot between sorts), and free slots + gold at the bottom (a click on the free slots opens a row with the bags to
-- swap).
-- A window's size is set when it opens and stays put while it's open; if more shows up than fits, the
-- sections scroll. It sizes itself: about 3:4 (taller than wide), as wide as Full Inventory's squares want (the
-- fewest blank filler squares, M.PickColumns), as tall as what's showing (the sections as they are expanded or
-- folded now), up to the screen's limit. Its corner grip makes it wider in whole columns and taller or shorter;
-- once dragged, it keeps that size (a right-click on the grip goes back to sizing itself).
-- The bags take over B / the bag buttons / a vendor, mailbox or bank opening them; the bank takes over the
-- banker's window. Neither does anything while another bag addon is on.

local _, ns = ...
local Core, M = ns.Core, ns.RTBags
local UI, Theme = Core.UI, Core.Theme

local SLOT_SIZE, SLOT_GAP = 37, 4 -- an item square, and the space between two of them
local CELL = SLOT_SIZE + SLOT_GAP -- one step of the grid: from one square's left edge to the next one's
local SMALL_SCALE = 0.7 -- size of buttons in a small section (Keys), so the window stays compact
-- How many slot buttons CreateAllButtons makes in one frame before it puts the rest off to the next: each is a
-- secure item button with two backdrops, and every slot at once ran past the game's time limit for one script
M.BUTTONS_PER_FRAME = 40
-- PAD = the window's edge to its content; ROW_HEIGHT = the top and bottom rows; HEADER_HEIGHT = a section's
-- header line; SECTION_GAP = between two lines of sections inside one box
local PAD, ROW_HEIGHT, HEADER_HEIGHT, SECTION_GAP = Theme.SIZE.edge, Theme.SIZE.tsmRow, 16, 12
-- Top: the title strip with the window's name, the gear and the X (UI.WindowChrome; grab it to drag the window),
-- then one row with Groups, search, Buy tab (bank) and Sort, then the boxes. Bottom: a row with free slots, Sync
-- and Cancel, and gold, SIZE.edge off the edge. Rows are 24px, 8px from the boxes.
local BOTTOM_EDGE, ROW_GAP = Theme.SIZE.edge, Theme.SIZE.pad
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
local SYNC_NOW_WIDTH = 110 -- the bottom row's Sync and Cancel (while the Group Picker is shut and TSM is out of sync)
-- An equipment set item's corner mark: a grey shield with a thin dark edge. The game's item icons have a
-- border drawn in; SET_MARK_CROP cuts it off.
local SET_MARK_SIZE, SET_MARK_EDGE, SET_MARK_ALPHA, SET_MARK_CROP = 13, 1, 0.65, 0.08
M.GRID_LEFT = UNIT_PAD -- where the first column starts, from a unit box's left edge
local START_COLUMNS = 13 -- until a window first opens and counts its slots
-- a window's height until it first opens and fits itself to what it shows
local START_HEIGHT = Theme.SIZE.windows.bags.height
-- A window is at least MIN_HEIGHT tall and at most MAX_SCREEN_SHARE of the screen's height (the sections
-- scroll past that); FALLBACK_SCREEN_HEIGHT / FALLBACK_MAX_HEIGHT when the game can't say how tall the screen is
local MIN_HEIGHT, MAX_SCREEN_SHARE = Theme.SIZE.windows.bags.minHeight, 0.8
local FALLBACK_SCREEN_HEIGHT, FALLBACK_MAX_HEIGHT = 768, 600
local SORTING_ALPHA = 0.5 -- the squares while a Sort is moving items in the real bags (they can't be clicked then)
local DARK_ALPHA = 0.3 -- a darkened square (a search miss, or an item on show in a section above)
local MAX_SHOWN_COUNT = 9999 -- a stack bigger than this shows "*" for its count, like the game's own bags

-- A window's width, when nobody dragged one, from AUTO_MIN_COLUMNS to AUTO_MAX_COLUMNS, worked out on Full
-- Inventory alone (its slots between the top and bottom rows; the sections above it never count, they wrap
-- inside the width and scroll). In order: it fits the screen (no scrolling);
-- its shape (width : height) is in ASPECT_MIN to ASPECT_MAX, taller than wide; of those, Full
-- Inventory's last row is the fullest (fewest open spots: rows that pack tight); then the shape closest to
-- TARGET_ASPECT. With no width in that range, the shape closest to TARGET_ASPECT. Set when the window opens.
local AUTO_MIN_COLUMNS, AUTO_MAX_COLUMNS = 8, 20
-- (about 3:4, taller than wide; earlier builds opened at a wide 4:3. Small bags can't get there:
-- RESIZE_MIN_COLUMNS is the narrowest a window goes, for its top row; they come out squarer)
local ASPECT_MIN, ASPECT_MAX, TARGET_ASPECT = 0.65, 0.85, 3 / 4
-- Dragged with its corner grip, a window is at least RESIZE_MIN_COLUMNS wide and as big as the player wants
-- past that (bigger than what's in it is fine; the screen is the only limit). Its width is
-- WIDTH_BASE + columns x CELL (its padding and the unit box's, less the gap after the last square).
local RESIZE_MIN_COLUMNS = 8
local WIDTH_BASE = 2 * PAD + 2 * UNIT_PAD - SLOT_GAP

--- The column count for a window `width` wide (nearest whole column, at least the grip's least)
function M.ColumnsFor(width)
  local columns = math.floor((width - WIDTH_BASE) / CELL + 0.5)
  return math.max(columns, RESIZE_MIN_COLUMNS)
end

--- How far a window's shape is from the target, the same either way (twice too wide = twice too tall)
local function ShapeMiss(width, height)
  return math.abs(math.log(width / height / TARGET_ASPECT))
end

-- The column count a window opens at. slotCount = Full Inventory's squares; heightFor(columns) = how tall the
-- window would be at that width with Full Inventory alone in it (worked out, not drawn: rows wrap differently at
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
    local candidate = {
      columns = columns,
      fits = height <= maxHeight,
      height = height,
      inRange = aspect >= ASPECT_MIN and aspect <= ASPECT_MAX,
      miss = ShapeMiss(width, shownHeight),
      openSpots = (columns - slotCount % columns) % columns,
    } -- (empty squares left in the last row)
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

    if better then
      best = candidate
    end
  end

  return best.columns
end

-- Blizzard's item buttons differ between clients: these call a method / a global function only where the
-- client has it
local function CallMethod(object, method, ...)
  local fn = object and object[method]
  if type(fn) == "function" then
    return fn(object, ...)
  end
end

local function CallGlobal(name, ...)
  local fn = _G[name]
  if type(fn) == "function" then
    return fn(...)
  end
end

--- An item button's quality border (nil quality = none)
local function ShowQuality(button, quality, item, isBound)
  if button.SetItemButtonQuality then
    button:SetItemButtonQuality(quality, item, false, isBound)
  else
    CallGlobal("SetItemButtonQuality", button, quality, item)
  end
end

local SlotKey = M.SlotKey -- "bag:slot" for a bag slot

-- ============================================================================
-- Item buttons: shared look and fill (empty slots too: drop an item on one to put it there)
-- An item button below is one of Blizzard's (ContainerFrameItemButtonTemplate). What we keep on it starts
-- with "rt", so it can't collide with the game's own fields; button.bag / .slot say which bag slot it's for.
-- ============================================================================

--- The slot's square: the theme's outline color with the box color 1px inside, behind the item
local function PaintSlot(square)
  square.rtEdge:SetColorTexture(Theme.Color("border"))
  square.rtFill:SetColorTexture(Theme.Color("box"))
end

--- Gives a frame the slot square (frame.rtEdge / frame.rtFill), painted in the theme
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

-- A button's key in its window: area "top" (the sections; "bag:slot") or "all" (Full Inventory; "a:bag:slot").
-- The same slot can have one of each. A bank bag slot (area BAG_SLOT_AREA) is keyed like "top": its
-- container isn't a bag you can open, so it can't clash.
local BAG_SLOT_AREA = "bagslot"
local BUTTON_AREAS = { "top", "all" } -- the two areas a bag slot can have a button in
local function ButtonKey(area, slotKey)
  return area == "all" and ("a:" .. slotKey) or slotKey
end

M.ButtonKey = ButtonKey

-- The new-item glow (Blizzard's texture + animations on the button): only on items WoW marks as just
-- looted, never on an empty slot, and not at all when the setting is off
local DEFAULT_GLOW_ATLAS = "bags-glow-white" -- the game's new-item glow for an item with no quality color
local function SetNewGlow(button, show, quality)
  button.rtNewGlow = show and true or false
  if quality ~= nil then
    button.rtQuality = quality
  end

  quality = button.rtQuality
  -- (a darkened square shows no glow; it comes back when it lights up)
  show = show and button.rtMatch ~= false
  local glow = button.NewItemTexture
  if type(glow) == "table" then
    if show then
      local atlas = NEW_ITEM_ATLAS_BY_QUALITY and quality and NEW_ITEM_ATLAS_BY_QUALITY[quality] or DEFAULT_GLOW_ATLAS
      if glow.SetAtlas then
        glow:SetAtlas(atlas)
      end

      glow:Show()
    else
      glow:Hide()
    end
  end

  if type(button.BattlepayItemTexture) == "table" then
    button.BattlepayItemTexture:Hide()
  end

  for _, animation in ipairs({ button.newitemglowAnim, button.flashAnim }) do
    if type(animation) == "table" then
      if show then
        if not animation:IsPlaying() then
          animation:Play()
        end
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
  local info = Core.Bags.SlotAt(button.bag, button.slot) -- nil for an empty slot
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
  local isUnusable = info ~= nil and M.UnusableMarkOn() and M.IsUnusable(button.bag, button.slot, info.link)
  if isUnusable then
    local r, g, b = Theme.RGB("negative")
    local marks = button.rtUnusable
    if marks.SetBackdropBorderColor then
      marks:SetBackdropBorderColor(r, g, b)
    end

    marks.glow:SetVertexColor(r, g, b, UNUSABLE_GLOW_ALPHA)
    marks.tint:SetColorTexture(r, g, b, UNUSABLE_TINT_ALPHA)
  end

  button.rtUnusable:SetShown(isUnusable and button.rtMatch ~= false)
  button.rtIsUnusable = isUnusable
  if not info then
    CallMethod(button, "SetHasItem", nil)
    if button.icon then
      button.icon:SetTexture(nil)
    end

    CallGlobal("SetItemButtonCount", button, 0)
    CallGlobal("SetItemButtonDesaturated", button, false)
    ShowQuality(button, nil)
    CallMethod(button, "UpdateQuestItem", false, nil, nil)
    -- (the junk coin stays on a sold item's square unless it's taken off: Blizzard's own bags clear it here too)
    CallMethod(button, "UpdateJunkItem", nil, nil)
    if type(button.JunkIcon) == "table" then
      button.JunkIcon:Hide()
    end

    if type(button.Cooldown) == "table" then
      button.Cooldown:Hide()
    end

    button.rtEmpty = true
    return
  end

  button.rtEmpty = false
  CallMethod(button, "SetHasItem", info.icon)
  if button.icon then
    button.icon:SetTexture(info.icon)
  end

  CallGlobal("SetItemButtonCount", button, info.count, info.count > MAX_SHOWN_COUNT)
  CallGlobal("SetItemButtonDesaturated", button, info.isLocked)
  ShowQuality(button, info.quality, info.link, info.isBound)
  CallMethod(button, "UpdateJunkItem", info.quality, info.hasNoValue)
  CallMethod(button, "SetReadable", info.isReadable)
  local quest = info.quest
  if quest then
    CallMethod(button, "UpdateQuestItem", quest.isQuestItem, quest.questID, quest.isActive)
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

--- Gold (the bottom right of both windows)

local MoneyColumns, AddColumnLine = Core.Item.MoneyColumns, Core.Tooltip.AddColumnLine

-- Every character's gold on this realm + faction: names on the left in the text color (yours in gold), amounts on
-- the right with every coin in a straight column, then the total
local function GoldTooltip(tooltip)
  local realmFaction, characters, total = M.Gold()
  tooltip:AddLine("Gold on " .. realmFaction, Theme.Color("accent"))
  for _, character in ipairs(characters) do
    AddColumnLine(tooltip, character.name, MoneyColumns(character.copper), character.isPlayer and "accent" or nil)
  end

  AddColumnLine(tooltip, "Total", MoneyColumns(total), "accent")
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
  local view = setmetatable(
    { key = spec.key, spec = spec, buttons = {}, holders = {}, headers = {}, unitBoxes = {}, holes = {} },
    View
  )
  view:SetColumns(START_COLUMNS)
  M.views[spec.key] = view
  return view
end

--- Sets how many squares wide the window is, and the widths that follow from it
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
    -- (the bank's bag slots sit in the bag row at the bottom; every other square in the scrolling sections)
    local parent = bag == Core.Bags.BankBagContainer() and self.win.bagRow or self.win.child
    holder = CreateFrame("Frame", nil, parent)
    holder:SetID(bag)
    holder:SetAllPoints(parent)
    self.holders[bag] = holder
  end

  return holder
end

local WHITE_TEXTURE = "Interface\\Buttons\\WHITE8x8" -- the game's plain white square, for thin outlines
local UNUSABLE_GLOW_SCALE = 1.8 -- the glow around an unusable item, as a multiple of its square

--- A thin outline in TSM's accent color, shown on search matches (button.rtOutline)
local function AddSearchOutline(button)
  local outline = CreateFrame("Frame", nil, button, UI.BACKDROP_TEMPLATE)
  outline:SetPoint("TOPLEFT", -2, 2)
  outline:SetPoint("BOTTOMRIGHT", 2, -2)
  if outline.SetBackdrop then
    outline:SetBackdrop({ edgeFile = WHITE_TEXTURE, edgeSize = 1 })
  end

  outline:Hide()
  button.rtOutline = outline
end

-- Items you can't use, in TSM's red: an outline, a soft glow around the square (the game's button glow,
-- tinted) and a see-through layer over the icon. One frame above the item (button.rtUnusable), so it all shows /
-- hides together.
local function AddUnusableMarks(button)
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
end

-- An item from one of your equipment sets: a small grey shield (greyed like the bag icon on a special
-- bag's empty slot) in the bottom-right corner, on a thin edge in the theme's background so it stands off
-- the item (button.rtSetMark). That's where a stack's count goes, but set items are gear: they don't stack.
local function AddSetMark(button)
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
end

-- An open bank bag slot says what it's for (with a bag in it, the game shows the bag's own tooltip).
-- The tooltip hangs off a little frame of its own, not the item button: while an item button owns the
-- tooltip, the game re-runs the button's own tooltip code every 0.2s, which hides it again on an empty slot.
local function AddBagSlotTip(button)
  local tipOwner = CreateFrame("Frame", nil, button)
  tipOwner:SetAllPoints()
  button.rtTipOwner = tipOwner
  UI.AddTip(button, {
    title = "Bank bag slot",
    text = "Drop a bag here to add its slots to your bank.",
    owner = tipOwner,
    when = function(hovered) return hovered.rtEmpty end,
    module = M,
    context = "explaining a bank bag slot",
  })
end

-- The item button for a bag slot in one area of the window ("top", "all" or the bank's bag row), made the
-- first time it's needed
function View:Button(area, bag, slot)
  local slotKey = SlotKey(bag, slot)
  local key = ButtonKey(area, slotKey)
  local button = self.buttons[key]
  if button then
    return button
  end

  button = CreateFrame("ItemButton", nil, self:Holder(bag), "ContainerFrameItemButtonTemplate")
  button:SetID(slot)
  button:SetSize(SLOT_SIZE, SLOT_SIZE)
  button.bag, button.slot, button.key, button.slotKey, button.area = bag, slot, key, slotKey, area
  button.rtBank = self.spec.bank or false
  AddSlotSquare(button)
  -- An empty slot in a special bag: that bag's icon, faint and grey, so you can tell which bag it is
  button.rtBagIcon = AddHintIcon(button)
  AddSearchOutline(button)
  AddUnusableMarks(button)
  AddSetMark(button)
  -- Hovering a new item: it's seen, the glow goes (from both of the slot's buttons)
  local view = self
  button:HookScript(
    "OnEnter",
    Core.Guard(M, "clearing a new item's glow", function(hovered)
      if not hovered.rtNewGlow then
        return
      end

      if C_NewItems and C_NewItems.RemoveNewItem then
        C_NewItems.RemoveNewItem(hovered.bag, hovered.slot)
      end

      for _, twinArea in ipairs(BUTTON_AREAS) do
        local twin = view.buttons[ButtonKey(twinArea, hovered.slotKey)]
        if twin then
          SetNewGlow(twin, false)
        end
      end
    end)
  )
  -- (the item under the mouse, said through the core: the Group Picker lights the row it belongs to)
  button:HookScript(
    "OnEnter",
    Core.Guard(M, "saying which bag item the mouse is on", function(hovered)
      local item = view.scan and view.scan.byKey[hovered.slotKey]
      UI.SetHoveredItem(item and item.itemString and {
        itemString = item.itemString,
        link = item.link,
        boxPaths = function() return M.TreePathsOf(item) end,
      } or nil)
    end)
  )
  button:HookScript(
    "OnLeave",
    Core.Guard(M, "saying the mouse left a bag item", function()
      UI.SetHoveredItem(nil)
    end)
  )
  if area == BAG_SLOT_AREA then
    AddBagSlotTip(button)
  end

  -- The dev tooltip (Ctrl+Alt over it, with debug mode and /rts dtt on): what the bags know about this slot
  UI.AddDevInfo(button, "bag item", M, function(hovered)
    return M.ItemDevFields(view.scan, hovered)
  end)

  self.buttons[key] = button
  return button
end

-- Every slot's item buttons (the sections' and Full Inventory's), made ahead while out of combat. An item
-- button made during combat can't use items for the rest of the session: the game blocks it ("blocked from an
-- action only available to the Blizzard UI"), so right-clicking a potion or scroll did nothing. Bags can't
-- change size in combat, so making them all up front covers every slot (Baganator does the same). At most
-- M.BUTTONS_PER_FRAME a frame: the rest are made over the next frames, out of combat (a window that opens first
-- makes the ones it lays out on the spot, as ever). Returns false in combat: the caller tries again once it ends.
function View:CreateAllButtons()
  if InCombatLockdown and InCombatLockdown() then
    return false
  end

  if not self.win then
    self:CreateWindow()
  end

  local Bags = Core.Bags
  local made = 0
  for _, bag in ipairs(self.spec.bank and Bags.BankIDs() or Bags.BagIDs()) do
    for slot = 1, Bags.SlotCount(bag) do
      for _, area in ipairs(BUTTON_AREAS) do
        if self.buttons[ButtonKey(area, SlotKey(bag, slot))] == nil then
          if made >= M.BUTTONS_PER_FRAME and C_Timer then
            return self:CreateRestNextFrame()
          end

          self:Button(area, bag, slot):Hide() -- (shown when the window lays it out)
          made = made + 1
        end
      end
    end
  end

  return true
end

--- Puts the next batch of CreateAllButtons off to the next frame (one waiting at a time)
function View:CreateRestNextFrame()
  if self.makingButtons then
    return true
  end

  self.makingButtons = true
  local view = self
  C_Timer.After(
    0,
    Core.Guard(M, "getting your bag slots ready", function()
      view.makingButtons = false
      view:CreateAllButtons()
    end)
  )
  return true
end

-- How a square looks. Searching: matches normal with the accent outline, the rest dark (empty slots too).
-- Not searching: normal, except a Full Inventory square whose item is on show in an open section above
-- (button.rtShownAbove; Look and Feel's dim box can turn that off) is dark, like a search miss. Nothing moves
-- either way.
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
    if outline.SetBackdropBorderColor then
      outline:SetBackdropBorderColor(Theme.Color("accent"))
    end

    outline:Show()
  else
    outline:Hide()
  end

  button.rtMatch = isLit
  button.rtInSet = item ~= nil and item.inSet and M.SetMarkOn() or false
  ShowMarks(button)
end

-- RoboTools' own edits waiting for Sync: the Group Picker's footer has Sync and Cancel; while the Picker is shut, the
-- core's Sync footer (UI.SyncFooter, row layout) sits as a pair in the middle of the bags' bottom row, Sync on the
-- left and Cancel on the right (the free slots and the gold hold the row's two ends; a pair hung off the free slots'
-- text would slide whenever that text changes), and goes back to the Picker when it opens. This only places it.
function View:CreateSyncNow()
  local win = self.win
  local holder = CreateFrame("Frame", nil, win.foot)
  holder:SetPoint("CENTER", win.foot, "CENTER", 0, 0)
  holder:SetSize(2 * (SYNC_NOW_WIDTH + Theme.SIZE.gap), ROW_HEIGHT)
  UI.SyncFooter(holder, {
    module = M,
    layout = "row",
    buttonWidth = SYNC_NOW_WIDTH,
    buttonHeight = ROW_HEIGHT,
    showIf = function()
      local groupPanel = UI.groupPanel
      return not (groupPanel and groupPanel.isOpen and groupPanel.isOpen())
    end,
  })
  win.syncFooter, win.syncNow, win.syncCancel = holder, holder.confirm, holder.cancel
  UI.OnGroupPanelChanged(holder.Draw) -- (the sidebar opened or shut: the row from the kept state, no new ask)
end

-- What the other window files (Layout.lua, Frame.lua, Takeover.lua) share with this one: the view class, the
-- sizes of the grid and of the window's parts, and the helpers that draw a square. Each of them lists what it
-- takes at its top under the names used here.
M.windowParts = {
  View = View,
  PaintSlot = PaintSlot,
  AddSlotSquare = AddSlotSquare,
  AddHintIcon = AddHintIcon,
  SetNewGlow = SetNewGlow,
  RefreshButton = RefreshButton,
  GoldTooltip = GoldTooltip,
  ShowQuality = ShowQuality,
  CallGlobal = CallGlobal,
  slotSize = SLOT_SIZE,
  slotGap = SLOT_GAP,
  cell = CELL,
  smallScale = SMALL_SCALE,
  pad = PAD,
  rowHeight = ROW_HEIGHT,
  headerHeight = HEADER_HEIGHT,
  sectionGap = SECTION_GAP,
  bottomEdge = BOTTOM_EDGE,
  searchTop = SEARCH_TOP,
  topBand = TOP_BAND,
  bottomBand = BOTTOM_BAND,
  unitPad = UNIT_PAD,
  unitGap = UNIT_GAP,
  headerIndent = HEADER_INDENT,
  headingGap = HEADING_GAP,
  buyWidth = BUY_WIDTH,
  sortWidth = SORT_WIDTH,
  groupsWidth = GROUPS_WIDTH,
  groupsArrowEdge = GROUPS_ARROW_EDGE,
  groupsLabelLift = GROUPS_LABEL_LIFT,
  dockName = DOCK_NAME,
  startHeight = START_HEIGHT,
  minHeight = MIN_HEIGHT,
  maxScreenShare = MAX_SCREEN_SHARE,
  fallbackScreenHeight = FALLBACK_SCREEN_HEIGHT,
  fallbackMaxHeight = FALLBACK_MAX_HEIGHT,
  sortingAlpha = SORTING_ALPHA,
  darkAlpha = DARK_ALPHA,
  resizeMinColumns = RESIZE_MIN_COLUMNS,
  widthBase = WIDTH_BASE,
  bagSlotArea = BAG_SLOT_AREA,
  buttonAreas = BUTTON_AREAS,
}
