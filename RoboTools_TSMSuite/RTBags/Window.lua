--[[
  RT Bags: the windows' sizes, the item squares, and the view the bags and the bank are both made from. Layout.lua,
  Frame.lua, BagRow.lua and Takeover.lua add the rest.
]]

local _, ns = ...
local Core, M = ns.Core, ns.RTBags
local UI, Theme = Core.UI, Core.Theme

local SLOT_SIZE, SLOT_GAP = 37, 4 -- an item square, and the space between two of them
local CELL = SLOT_SIZE + SLOT_GAP -- from one square's left edge to the next one's
local SMALL_SCALE = 0.7 -- the squares of a small section (Keys)
-- Slot buttons made in one frame. All of them at once ran past the game's time limit for one script
M.BUTTONS_PER_FRAME = 40

-- The window's edge to its content, its top and bottom rows, a section's header, and between lines of sections
local PAD, ROW_HEIGHT, HEADER_HEIGHT, SECTION_GAP = Theme.SIZE.edge, Theme.SIZE.tsmRow, 16, 12
local BOTTOM_EDGE, ROW_GAP = Theme.SIZE.edge, Theme.SIZE.pad
local TITLE_HEIGHT = Theme.SIZE.windowTitle -- the strip at the top, as tall as the groups sidebar's
local SEARCH_TOP = TITLE_HEIGHT -- the top row, from the window's top edge
local TOP_BAND = SEARCH_TOP + ROW_HEIGHT + ROW_GAP -- where the boxes start
local BOTTOM_BAND = BOTTOM_EDGE + ROW_HEIGHT + ROW_GAP -- where the boxes end
local UNIT_PAD, UNIT_GAP = 6, 8 -- inside each box, and between boxes
local HEADER_INDENT = 12 -- a header's name starts right of its fold arrow
local HEADING_GAP = 4 -- under a box's own header, before its sections' labels
local BUY_WIDTH = 90 -- where bank tabs are real tabs
local SORT_WIDTH = 64
local GROUPS_WIDTH = 92 -- its name in the middle, the arrow at one edge
local GROUPS_ARROW_EDGE = 6 -- from the arrow to the button's edge
local GROUPS_LABEL_LIFT = 1 -- the Groups name's height above its button's middle (0 read low, 2 high)
local DOCK_NAME = "bags" -- what other modules' side panels call the bags window (UI.SetDockWindow)
local SYNC_NOW_WIDTH = 110 -- Sync and Cancel in the bottom row
-- The shield on Equipment items. The game's icons have a border drawn in, which SET_MARK_CROP cuts off
local SET_MARK_SIZE, SET_MARK_EDGE, SET_MARK_ALPHA, SET_MARK_CROP = 13, 1, 0.65, 0.08
M.GRID_LEFT = UNIT_PAD -- where the first column starts, from its box's left edge
local START_COLUMNS = 13 -- until a window first opens
local START_HEIGHT = Theme.SIZE.windows.bags.height -- until a window first opens
-- The fallbacks are for when the game can't say how tall the screen is
local MIN_HEIGHT, MAX_SCREEN_SHARE = Theme.SIZE.windows.bags.minHeight, 0.8
local FALLBACK_SCREEN_HEIGHT, FALLBACK_MAX_HEIGHT = 768, 600
local SORTING_ALPHA = 0.5 -- the squares while a Sort moves real items
local DARK_ALPHA = 0.3 -- a square that's dark: a search miss, or an item already showing above
local MAX_SHOWN_COUNT = 9999 -- a bigger stack shows "*", like in the game's own bags
local HINT_INSET, HINT_ALPHA = 5, 0.35 -- the faint icon in an empty square
-- Keyed like "top", so a lock change finds it too (ForEachButton). Its container is no bag, so no key clashes
local BAG_SLOT_AREA = "bagslot"
local BUTTON_AREAS = { "top", "all" } -- a bag slot can have a button in each
local DEFAULT_GLOW_ATLAS = "bags-glow-white" -- the game's glow for an item with no quality color
-- How strong the red glow and the red layer on an item you can't use are
local UNUSABLE_GLOW_ALPHA, UNUSABLE_TINT_ALPHA = 0.9, 0.3
local UNUSABLE_GLOW_SCALE = 1.8 -- the glow, as a multiple of the square
local WHITE_TEXTURE = "Interface\\Buttons\\WHITE8x8" -- the game's plain white square, for thin outlines

-- How wide and in what shape a window opens while nobody dragged it (M.PickColumns), about 3:4 if it can
local AUTO_MIN_COLUMNS, AUTO_MAX_COLUMNS = 8, 20
local ASPECT_MIN, ASPECT_MAX, TARGET_ASPECT = 0.65, 0.85, 3 / 4
-- The narrowest a window goes, for its top row. Its width is WIDTH_BASE and CELL for each column
local RESIZE_MIN_COLUMNS = 8
local WIDTH_BASE = 2 * PAD + 2 * UNIT_PAD - SLOT_GAP

--- Get the nearest whole column count for a window's width
function M.GetColumns(width)
  local columns = math.floor((width - WIDTH_BASE) / CELL + 0.5)
  return math.max(columns, RESIZE_MIN_COLUMNS)
end

--- Get how far a shape is from the target. Twice too wide is as far as twice too tall
local function CalculateShapeMiss(width, height)
  return math.abs(math.log(width / height / TARGET_ASPECT))
end

--- Describe the window at one column count, for IsBetterShape
local function CreateShape(columns, slotCount, height, maxHeight)
  local width, shownHeight = WIDTH_BASE + columns * CELL, math.min(height, maxHeight)
  local aspect = width / shownHeight
  return {
    columns = columns,
    doesFit = height <= maxHeight,
    height = height,
    isInRange = aspect >= ASPECT_MIN and aspect <= ASPECT_MAX,
    miss = CalculateShapeMiss(width, shownHeight),
    -- Empty squares in the last row
    emptySpots = (columns - slotCount % columns) % columns,
  }
end

--- Check whether a shape beats the best one so far
local function IsBetterShape(shape, bestShape)
  if not bestShape then
    return true
  end

  if shape.doesFit ~= bestShape.doesFit then
    return shape.doesFit
  end

  -- Neither fits, so the one that scrolls least
  if not shape.doesFit then
    return shape.height < bestShape.height
  end

  if shape.isInRange ~= bestShape.isInRange then
    return shape.isInRange
  end

  if shape.isInRange and shape.emptySpots ~= bestShape.emptySpots then
    return shape.emptySpots < bestShape.emptySpots
  end

  return shape.miss < bestShape.miss
end

--- Pick how many columns a window opens with: one that fits, then a good shape, then the fullest last row
---@param slotCount number
---@param getHeight fun(columns: number): number
---@param maxHeight number
---@return number columns
function M.PickColumns(slotCount, getHeight, maxHeight)
  local bestShape
  for columns = AUTO_MIN_COLUMNS, AUTO_MAX_COLUMNS do
    local shape = CreateShape(columns, slotCount, getHeight(columns), maxHeight)
    if IsBetterShape(shape, bestShape) then
      bestShape = shape
    end
  end

  return bestShape.columns
end

--- Call an item button's method, where this client has it
local function CallMethod(object, method, ...)
  local callback = object and object[method]
  if type(callback) == "function" then
    return callback(object, ...)
  end
end

--- Call a global function, where this client has it
local function CallGlobal(name, ...)
  local callback = _G[name]
  if type(callback) == "function" then
    return callback(...)
  end
end

--- Show an item button's quality border. No quality means none
local function ShowQuality(button, quality, item, isBound)
  if button.SetItemButtonQuality then
    button:SetItemButtonQuality(quality, item, false, isBound)
  else
    CallGlobal("SetItemButtonQuality", button, quality, item)
  end
end

local GetSlotKey = M.GetSlotKey -- "bag:slot" for a bag slot

--- Item buttons: Blizzard's own. Our fields start with "rt" to miss the game's, all but bag, slot, key, slotKey, area

--- Paint a slot's square in the theme's colors, the outline 1px around the fill
local function PaintSlot(square)
  square.rtEdge:SetColorTexture(Theme.GetColor("border"))
  square.rtFill:SetColorTexture(Theme.GetColor("box"))
end

--- Give a frame the slot square
local function AddSlotSquare(frame)
  frame.rtEdge = frame:CreateTexture(nil, "BACKGROUND", nil, -8)
  frame.rtEdge:SetAllPoints()
  frame.rtFill = frame:CreateTexture(nil, "BACKGROUND", nil, -7)
  frame.rtFill:SetPoint("TOPLEFT", 1, -1)
  frame.rtFill:SetPoint("BOTTOMRIGHT", -1, 1)
  PaintSlot(frame)
end

--- Add a faint grey icon that hints at what goes in a square, hidden until shown
local function AddHintIcon(frame)
  local icon = frame:CreateTexture(nil, "BACKGROUND", nil, -6)
  icon:SetPoint("TOPLEFT", HINT_INSET, -HINT_INSET)
  icon:SetPoint("BOTTOMRIGHT", -HINT_INSET, HINT_INSET)
  icon:SetDesaturated(true)
  icon:SetAlpha(HINT_ALPHA)
  icon:Hide()
  return icon
end

--- Name a slot's button in its window, a different one in Full Inventory
local function GetButtonKey(area, slotKey)
  return area == "all" and ("a:" .. slotKey) or slotKey
end

M.GetButtonKey = GetButtonKey

local function GetGlowAtlas(quality)
  return NEW_ITEM_ATLAS_BY_QUALITY and quality and NEW_ITEM_ATLAS_BY_QUALITY[quality] or DEFAULT_GLOW_ATLAS
end

--- Show or hide the glow's texture, and always hide the shop's marker on it
local function ShowGlowTexture(button, isShown, quality)
  local glow = button.NewItemTexture
  if type(glow) == "table" then
    if isShown then
      local atlas = GetGlowAtlas(quality)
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
end

--- Start or stop the glow's own animations
local function RunGlowAnimations(button, isShown)
  for _, animation in ipairs({ button.newitemglowAnim, button.flashAnim }) do
    if type(animation) == "table" then
      if not isShown then
        animation:Stop()
      elseif not animation:IsPlaying() then
        animation:Play()
      end
    end
  end
end

--- Show or hide the new-item glow, Blizzard's own on the button
local function SetNewGlow(button, isShown, quality)
  button.rtNewGlow = isShown and true or false
  if quality ~= nil then
    button.rtQuality = quality
  end

  -- A dark square shows no glow until it lights up again
  isShown = isShown and button.rtMatch ~= false
  ShowGlowTexture(button, isShown, button.rtQuality)
  RunGlowAnimations(button, isShown)
end

--- Show the faint bag icon in an empty square of a special bag, or in an empty bank bag slot
local function ShowEmptyHint(button, slotInfo)
  local isSpecialEmpty = not slotInfo and not button.rtBank and M.specialBags[button.bag]
  local isEmptyBagSlot = not slotInfo and button.area == BAG_SLOT_AREA
  if isSpecialEmpty then
    button.rtBagIcon:SetTexture(M.GetBagIcon(button.bag))
  elseif isEmptyBagSlot then
    button.rtBagIcon:SetTexture(M.BAG_ICON)
  end

  button.rtBagIcon:SetShown((isSpecialEmpty or isEmptyBagSlot) and true or false)
  button.rtSpecialEmpty = isSpecialEmpty and true or false
end

--- Put the red marks on an item you can't use, in the theme's color
local function ShowUnusable(button, slotInfo)
  local isUnusable = slotInfo ~= nil and M.IsUnusableMarkOn() and M.IsUnusable(button.bag, button.slot, slotInfo.link)
  if isUnusable then
    local r, g, b = Theme.GetRGB("negative")
    local marks = button.rtUnusable
    if marks.SetBackdropBorderColor then
      marks:SetBackdropBorderColor(r, g, b)
    end

    marks.glow:SetVertexColor(r, g, b, UNUSABLE_GLOW_ALPHA)
    marks.tint:SetColorTexture(r, g, b, UNUSABLE_TINT_ALPHA)
  end

  button.rtUnusable:SetShown(isUnusable and button.rtMatch ~= false)
  button.rtIsUnusable = isUnusable
end

--- Clear everything an item left on the button
local function ShowEmptySlot(button)
  CallMethod(button, "SetHasItem", nil)
  if button.icon then
    button.icon:SetTexture(nil)
  end

  CallGlobal("SetItemButtonCount", button, 0)
  CallGlobal("SetItemButtonDesaturated", button, false)
  ShowQuality(button, nil)
  CallMethod(button, "UpdateQuestItem", false, nil, nil)
  -- Blizzard's own bags clear the junk coin here too, or it stays on a sold item's square
  CallMethod(button, "UpdateJunkItem", nil, nil)
  if type(button.JunkIcon) == "table" then
    button.JunkIcon:Hide()
  end

  if type(button.Cooldown) == "table" then
    button.Cooldown:Hide()
  end

  button.rtEmpty = true
end

--- Run the swipe of an item on cooldown
local function ShowCooldown(button)
  if type(button.Cooldown) ~= "table" or not C_Container.GetContainerItemCooldown then
    return
  end

  local start, duration, enable = C_Container.GetContainerItemCooldown(button.bag, button.slot)
  if enable and enable ~= 0 and (start or 0) > 0 and (duration or 0) > 0 then
    button.Cooldown:SetCooldown(start, duration)
    button.Cooldown:Show()
  else
    button.Cooldown:Hide()
  end
end

--- Put a slot's item on its button
local function ShowItem(button, slotInfo)
  button.rtEmpty = false
  CallMethod(button, "SetHasItem", slotInfo.icon)
  if button.icon then
    button.icon:SetTexture(slotInfo.icon)
  end

  CallGlobal("SetItemButtonCount", button, slotInfo.count, slotInfo.count > MAX_SHOWN_COUNT)
  CallGlobal("SetItemButtonDesaturated", button, slotInfo.isLocked)
  ShowQuality(button, slotInfo.quality, slotInfo.link, slotInfo.isBound)
  CallMethod(button, "UpdateJunkItem", slotInfo.quality, slotInfo.hasNoValue)
  CallMethod(button, "SetReadable", slotInfo.isReadable)
  local quest = slotInfo.quest
  if quest then
    CallMethod(button, "UpdateQuestItem", quest.isQuestItem, quest.questID, quest.isActive)
  end

  ShowCooldown(button)
  CallMethod(button, "UpdateItemContextMatching")
  if type(button.IconBorder) == "table" and button.IconBorder.SetAlpha then
    button.IconBorder:SetAlpha(button.rtMatch == false and 0 or 1)
  end
end

--- Fill a button from its bag slot. An empty slot of a special bag shows that bag's icon, faint
local function RefreshButton(button)
  local slotInfo = Core.Bags.FindSlot(button.bag, button.slot) -- nil for an empty slot
  ShowEmptyHint(button, slotInfo)
  CallGlobal("ClearItemButtonOverlay", button)
  SetNewGlow(button, slotInfo ~= nil and M.IsNewItem(button.bag, button.slot), slotInfo and slotInfo.quality)
  ShowUnusable(button, slotInfo)
  if slotInfo then
    ShowItem(button, slotInfo)
  else
    ShowEmptySlot(button)
  end
end

--- Show a button's marks, or none while its square is dark
local function ShowMarks(button)
  local isLit = button.rtMatch ~= false
  SetNewGlow(button, button.rtNewGlow)
  button.rtUnusable:SetShown((button.rtIsUnusable and isLit) and true or false)
  if button.rtSetMark then
    button.rtSetMark.chip:SetColorTexture(Theme.GetColor("background"))
    button.rtSetMark:SetShown((button.rtInSet and isLit) and true or false)
  end

  if type(button.IconBorder) == "table" and button.IconBorder.SetAlpha then
    button.IconBorder:SetAlpha(isLit and 1 or 0)
  end
end

--- Gold

local GetMoneyColumns, AddColumnLine = Core.Item.GetMoneyColumns, Core.Tooltip.AddColumnLine

--- List every character's gold in the tooltip, yours in gold, then the total
local function FillGoldTooltip(tooltip)
  local realmFaction, characters, total = M.GetAllCharacterGold()
  tooltip:AddLine("Gold on " .. realmFaction, Theme.GetColor("accent"))
  for _, character in ipairs(characters) do
    AddColumnLine(tooltip, character.name, GetMoneyColumns(character.copper), character.isPlayer and "accent" or nil)
  end

  AddColumnLine(tooltip, "Total", GetMoneyColumns(total), "accent")
end

--- A view: one window (bags or bank) with its own buttons, order, folds and size

local View = {}
View.__index = View
M.views = {}

--- Make a window's view. The window itself is made when it's first needed
function M.NewView(spec)
  local view = setmetatable(
    { key = spec.key, spec = spec, buttons = {}, holders = {}, headers = {}, unitBoxes = {}, holes = {} },
    View
  )
  view:SetColumns(START_COLUMNS)
  M.views[spec.key] = view
  return view
end

--- Set how many squares wide the window is, and the widths that follow from it
function View:SetColumns(columns)
  self.columns = columns
  self.gridWidth = columns * CELL - SLOT_GAP -- one full row of squares
  self.contentWidth = self.gridWidth + UNIT_PAD * 2 -- the box around them
  self.width = self.contentWidth + PAD * 2
end

--- Get the frame a bag's buttons sit in. Blizzard's item buttons read their bag from their parent's ID
function View:GetHolder(bag)
  local holder = self.holders[bag]
  if not holder then
    -- The bank's bag slots sit in the bag row, every other square in the part that scrolls
    local parent = self.window.child
    if bag == Core.Bags.FindBankBagContainer() then
      parent = self.window.bagRow
    end

    holder = CreateFrame("Frame", nil, parent)
    holder:SetID(bag)
    holder:SetAllPoints(parent)
    self.holders[bag] = holder
  end

  return holder
end

--- Add the thin accent outline that search matches get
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

--- Add the red marks for an item you can't use, on one frame so they show and hide together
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

--- Add the Equipment mark, a small grey shield, where a stack's count goes. Gear doesn't stack
local function AddSetMark(button)
  local setMark = CreateFrame("Frame", nil, button)
  setMark:SetSize(SET_MARK_SIZE, SET_MARK_SIZE)
  setMark:SetPoint("BOTTOMRIGHT", -1, 1)

  setMark.chip = setMark:CreateTexture(nil, "BACKGROUND") -- the thin edge behind the shield
  setMark.chip:SetAllPoints()
  setMark.icon = setMark:CreateTexture(nil, "ARTWORK")
  setMark.icon:SetPoint("TOPLEFT", SET_MARK_EDGE, -SET_MARK_EDGE)
  setMark.icon:SetPoint("BOTTOMRIGHT", -SET_MARK_EDGE, SET_MARK_EDGE)
  setMark.icon:SetTexture(M.SET_ICON)
  setMark.icon:SetTexCoord(SET_MARK_CROP, 1 - SET_MARK_CROP, SET_MARK_CROP, 1 - SET_MARK_CROP)
  setMark.icon:SetDesaturated(true)
  setMark:SetAlpha(SET_MARK_ALPHA) -- edge included, so the item shows through
  setMark:Hide()
  button.rtSetMark = setMark
end

--- Add the tip of an empty bank bag slot
local function AddBagSlotTip(button)
  -- A frame of its own: every 0.2s the game runs an item button's own tooltip code, which hides ours on an empty slot
  local tipOwner = CreateFrame("Frame", nil, button)
  tipOwner:SetAllPoints()
  button.rtTipOwner = tipOwner
  UI.AddTip(button, {
    title = "Bank bag slot",
    text = "Drop a bag here to add its slots to your bank.",
    owner = tipOwner,
    when = function(hoveredButton) return hoveredButton.rtEmpty end,
    module = M,
    context = "explaining a bank bag slot",
  })
end

--- Hook a new button so hovering its new item takes the glow off both of the slot's buttons
local function HookGlowClearing(view, button)
  button:HookScript(
    "OnEnter",
    Core.Guard(M, "clearing a new item's glow", function(hoveredButton)
      if not hoveredButton.rtNewGlow then
        return
      end

      if C_NewItems and C_NewItems.RemoveNewItem then
        C_NewItems.RemoveNewItem(hoveredButton.bag, hoveredButton.slot)
      end

      for _, twinArea in ipairs(BUTTON_AREAS) do
        local twinButton = view.buttons[GetButtonKey(twinArea, hoveredButton.slotKey)]
        if twinButton then
          SetNewGlow(twinButton, false)
        end
      end
    end)
  )
end

--- Hook a new button to say which item the mouse is on: the Group Picker lights the row it belongs to
local function HookHoveredItem(view, button)
  button:HookScript(
    "OnEnter",
    Core.Guard(M, "saying which bag item the mouse is on", function(hoveredButton)
      local item = view.scan and view.scan.byKey[hoveredButton.slotKey]
      UI.SetHoveredItem(item and item.itemString and {
        itemString = item.itemString,
        link = item.link,
        boxPaths = function() return M.GetTreePaths(item) end,
      } or nil)
    end)
  )

  button:HookScript(
    "OnLeave",
    Core.Guard(M, "saying the mouse left a bag item", function()
      UI.SetHoveredItem(nil)
    end)
  )
end

--- Get the item button for a bag slot in one area of the window, made the first time it's needed
function View:GetButton(area, bag, slot)
  local slotKey = GetSlotKey(bag, slot)
  local key = GetButtonKey(area, slotKey)
  local button = self.buttons[key]
  if button then
    return button
  end

  button = CreateFrame("ItemButton", nil, self:GetHolder(bag), "ContainerFrameItemButtonTemplate")
  button:SetID(slot)
  button:SetSize(SLOT_SIZE, SLOT_SIZE)
  button.bag, button.slot, button.key, button.slotKey, button.area = bag, slot, key, slotKey, area
  button.rtBank = self.spec.bank or false
  button.rtMadeInFight = InCombatLockdown and InCombatLockdown() or false

  AddSlotSquare(button)
  button.rtBagIcon = AddHintIcon(button)
  AddSearchOutline(button)
  AddUnusableMarks(button)
  AddSetMark(button)
  HookGlowClearing(self, button)
  HookHoveredItem(self, button)
  if area == BAG_SLOT_AREA then
    AddBagSlotTip(button)
  end

  -- What the bags know about this slot, for the dev tooltip
  local view = self
  UI.AddDevInfo(button, "bag item", M, function(hoveredButton)
    return M.GetItemDevFields(view.scan, hoveredButton)
  end)

  self.buttons[key] = button
  return button
end

--[[
  Put new buttons in place of the ones made in combat, which the game blocks from using items for the rest of the
  session. Call it once the fight is over.
]]
function View:ReplaceFightButtons()
  local isReplaced = false
  for key, button in pairs(self.buttons) do
    if button.rtMadeInFight then
      button:Hide()
      self.buttons[key], self.holders[button.bag] = nil, nil
      isReplaced = true
    end
  end

  if isReplaced then
    self:Refresh(false)
  end
end

--- Make a slot's missing buttons. Returns how many this frame has made, or nil when its batch is full
function View:CreateSlotButtons(bag, slot, madeCount)
  for _, area in ipairs(BUTTON_AREAS) do
    if self.buttons[GetButtonKey(area, GetSlotKey(bag, slot))] == nil then
      if madeCount >= M.BUTTONS_PER_FRAME and C_Timer then
        return nil
      end

      self:GetButton(area, bag, slot):Hide() -- shown when the window lays it out
      madeCount = madeCount + 1
    end
  end

  return madeCount
end

--- Make every slot's buttons ahead of time, a batch each frame. Returns false in combat
function View:CreateAllButtons()
  if InCombatLockdown and InCombatLockdown() then
    return false
  end

  if not self.window then
    self:CreateWindow()
  end

  local Bags = Core.Bags
  local bagIDs
  if self.spec.bank then
    bagIDs = Bags.GetBankIDs()
  else
    bagIDs = Bags.GetBagIDs()
  end

  local madeCount = 0
  for _, bag in ipairs(bagIDs) do
    for slot = 1, Bags.CountSlots(bag) do
      madeCount = self:CreateSlotButtons(bag, slot, madeCount)
      if not madeCount then
        return self:CreateRestNextFrame()
      end
    end
  end

  return true
end

--- Make the next batch on the next frame, one waiting at a time
function View:CreateRestNextFrame()
  if self.isMakingButtons then
    return true
  end

  self.isMakingButtons = true
  local view = self
  C_Timer.After(
    0,
    Core.Guard(M, "getting your bag slots ready", function()
      view.isMakingButtons = false
      view:CreateAllButtons()
    end)
  )
  return true
end

--- Light a square or darken it: dark for a search miss, or for an item showing above
function View:ShowLitOrDark(button, item)
  local searchText = self.window.searchText or ""
  local isLit
  if searchText ~= "" then
    isLit = item ~= nil and M.DoesMatchSearch(item, searchText)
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
      outline:SetBackdropBorderColor(Theme.GetColor("accent"))
    end

    outline:Show()
  else
    outline:Hide()
  end

  button.rtMatch = isLit
  button.rtInSet = item ~= nil and item.inSet and M.IsSetMarkOn() or false
  ShowMarks(button)
end

--- Put the core's Sync and Cancel in the middle of the bottom row, while the Group Picker is shut
function View:CreateSyncNow()
  local window = self.window
  local holder = CreateFrame("Frame", nil, window.foot)
  holder:SetPoint("CENTER", window.foot, "CENTER", 0, 0)
  holder:SetSize(2 * (SYNC_NOW_WIDTH + Theme.SIZE.gap), ROW_HEIGHT)

  UI.CreateSyncFooter(holder, {
    module = M,
    layout = "row",
    buttonWidth = SYNC_NOW_WIDTH,
    buttonHeight = ROW_HEIGHT,
    showIf = function()
      local groupPanel = UI.groupPanel
      return not (groupPanel and groupPanel.isOpen and groupPanel.isOpen())
    end,
  })
  window.syncFooter, window.syncNow, window.syncCancel = holder, holder.confirm, holder.cancel
  UI.OnGroupPanelChanged(holder.Refresh) -- draws what's known, without asking again
end

-- What the other window files share with this one
M.windowParts = {
  View = View,
  PaintSlot = PaintSlot,
  AddSlotSquare = AddSlotSquare,
  AddHintIcon = AddHintIcon,
  SetNewGlow = SetNewGlow,
  RefreshButton = RefreshButton,
  FillGoldTooltip = FillGoldTooltip,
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
