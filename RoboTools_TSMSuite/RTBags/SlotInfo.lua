-- RT Bags: facts about slots and the bank (new loot, unusable items, a bag's icon, money, bank tabs)
-- (RTBags.lua is the module; this is part of it, logic only).

local _, ns = ...
local Core, M = ns.Core, ns.RTBags
local TSM = Core.TSM

-- ============================================================================
-- Slot facts the windows show (new loot, unusable items, a bag's icon)
-- ============================================================================

-- Items you can't use (gear for another class or armor type, too low level, broken; recipes you can't learn or
-- already know; potions and other items above your level or skill): its tooltip has a red line, the way the
-- game marks it. Not counted: red lines that don't stop you using it (can't scrap / disenchant, can't swap in
-- combat). Remembered per item link; forgotten when you level up.
local unusableCache = {} -- item link -> true / false
-- Whether a tooltip line's color (the game's { r, g, b }) is the red it uses for "you can't use this"
local function IsRed(color)
  return type(color) == "table" and type(color.r) == "number" and color.r > 0.99
    and (color.g or 1) < 0.2 and (color.b or 1) < 0.2
end
-- The game's own texts for the red lines that don't count (looked up by their global names, so they match
-- in every language)
local HARMLESS_RED_LINES = {}
for _, globalName in ipairs({ "ITEM_SCRAPABLE_NOT", "CANNOT_UNEQUIP_COMBAT", "ITEM_DISENCHANT_NOT_DISENCHANTABLE" }) do
  if type(_G[globalName]) == "string" then HARMLESS_RED_LINES[_G[globalName]] = true end
end

function M.IsUnusable(bag, slot, link)
  if type(link) ~= "string" or not (C_TooltipInfo and C_TooltipInfo.GetBagItem) then return false end
  if unusableCache[link] ~= nil then return unusableCache[link] end
  local tooltipData = C_TooltipInfo.GetBagItem(bag, slot)
  if type(tooltipData) ~= "table" or type(tooltipData.lines) ~= "table" then
    return false -- not loaded yet: ask again later
  end
  local hasRedLine = false
  for _, line in ipairs(tooltipData.lines) do
    if (IsRed(line.leftColor) and not HARMLESS_RED_LINES[line.leftText]) or IsRed(line.rightColor) then
      hasRedLine = true
      break
    end
  end
  unusableCache[link] = hasRedLine
  return hasRedLine
end

function M.ForgetUnusable()
  unusableCache = {}
end

-- Look and Feel's boxes for the marks RT Bags paints on the game's squares (Options.lua; nothing saved = on): the
-- new loot glow, the red can't-use marks, Full Inventory dimming an item on show in an open box above, the
-- Equipment shield (set items and items kept as Equipment)
function M.NewItemGlowOn() return M.db.global.newItemGlow ~= false end
function M.UnusableMarkOn() return M.db.global.unusableMark ~= false end
function M.DimShownAboveOn() return M.db.global.dimShownAbove ~= false end
function M.SetMarkOn() return M.db.global.setMark ~= false end

function M.IsNewItem(bag, slot)
  return M.NewItemGlowOn() and C_NewItems and C_NewItems.IsNewItem
    and C_NewItems.IsNewItem(bag, slot) and true or false
end

-- A bag's own icon (for its empty slots), or a plain bag icon
M.BAG_ICON = "Interface\\Icons\\INV_Misc_Bag_08"
function M.BagIcon(bag)
  -- (a bag you carry is equipped in an inventory slot of its own: its icon is that slot's item texture)
  local inventorySlot = C_Container.ContainerIDToInventoryID and C_Container.ContainerIDToInventoryID(bag)
  local icon = inventorySlot and GetInventoryItemTexture and GetInventoryItemTexture("player", inventorySlot)
  return icon or M.BAG_ICON
end

-- The mark on an equipment set item: a shield (shown small and grey in the square's corner)
M.SET_ICON = Core.Config.KIND_ICONS.equipment

-- ============================================================================
-- Gold (the bottom right of both windows)
-- ============================================================================

-- Copper as text with coin icons (the core's one money look)
M.MoneyText = Core.Item.MoneyText

-- This character's gold as text
function M.Money()
  return M.MoneyText(GetMoney and GetMoney() or 0)
end

-- Gold on every character of this realm + faction (from TSM's saved data; this character's is live):
-- realmFaction, { { name, copper, isPlayer = true for this character }, ... } richest first (characters with
-- none left out), total
function M.Gold()
  local realmFaction, myName = Core.RealmFaction(), Core.PlayerFullName()
  local myCopperNow = GetMoney and GetMoney() or nil
  local characters, foundMe = {}, false
  for _, character in ipairs(TSM.CharacterGold(realmFaction)) do
    if character.name == myName then
      foundMe = true
      characters[#characters + 1] = { name = myName, copper = myCopperNow or character.copper, isPlayer = true }
    elseif character.copper > 0 then
      characters[#characters + 1] = { name = character.name, copper = character.copper }
    end
  end
  if not foundMe and myCopperNow then
    characters[#characters + 1] = { name = myName, copper = myCopperNow, isPlayer = true }
  end
  table.sort(characters, function(a, b)
    if a.copper ~= b.copper then return a.copper > b.copper end
    return a.name < b.name
  end)
  local total = 0
  for _, character in ipairs(characters) do total = total + character.copper end
  return realmFaction, characters, total
end

-- ============================================================================
-- Bank tabs: buying the next one (Blizzard's own secure purchase script does the confirm and the buy)
-- ============================================================================

-- The game's ID for this character's own bank (as opposed to an account-wide one), or nil on old clients
function M.BankType()
  return Enum and Enum.BankType and Enum.BankType.Character
end

function M.CanBuyBankTab()
  local bankType = M.BankType()
  if not (bankType and C_Bank and C_Bank.CanPurchaseBankTab) then return false end
  if C_Bank.HasMaxBankTabs and C_Bank.HasMaxBankTabs(bankType) then return false end
  return C_Bank.CanPurchaseBankTab(bankType) and true or false
end

-- What the next bank tab costs, in copper (nil when the client doesn't say)
function M.BankTabCost()
  local bankType = M.BankType()
  if not (bankType and C_Bank) then return nil end
  if C_Bank.FetchNextPurchasableBankTabData then
    local nextTab = C_Bank.FetchNextPurchasableBankTabData(bankType)
    return type(nextTab) == "table" and nextTab.tabCost or nil
  end
  if C_Bank.FetchNextPurchasableBankTabCost then return C_Bank.FetchNextPurchasableBankTabCost(bankType) end
end

-- ============================================================================
-- Bank bag slots (WoW Forever). There, a bank "tab" you buy is a bag slot: tab 1 is the bank itself, and
-- every tab after it only has slots once a bag sits in it. The game keeps those bags as items in their own
-- container (Enum.BagIndex.Characterbanktab), the bag of tab N in its slot N, so a normal item button on
-- that slot takes a dropped bag and gives it back (the game's own drag and drop).
-- On clients where bank tabs are real tabs (retail) there are no bag slots, and all of this is empty.
-- ============================================================================

local FIRST_BANK_BAG_TAB = 2 -- tab 1 is the bank itself

-- Whether this client's bank tabs are bag slots. The game says so while it still has the call; WoW Forever 1.60.2
-- drops it (its own bank code there always uses the bag slots), so a missing call on WoW Forever means yes.
function M.BankTabsAreBags()
  if not (C_Bank and Enum.BagIndex and Enum.BagIndex.Characterbanktab) then return false end
  if C_Bank.ShouldUsePlayerBagsInBank then return C_Bank.ShouldUsePlayerBagsInBank() and true or false end
  return Core.IsForever()
end

-- The container the bank's bags sit in as items (nil where bank tabs aren't bag slots)
function M.BankBagContainer()
  return M.BankTabsAreBags() and Enum.BagIndex.Characterbanktab or nil
end

-- The purchased bank bag slots, as squares the window can show: { "container:slot", ... } (the same
-- "bag:slot" keys every other square uses; empty ones too). {} when the bank has none.
function M.BankBagSlots()
  local slotKeys = {}
  local bankType, container = M.BankType(), M.BankBagContainer()
  if not (bankType and container and C_Bank.FetchPurchasedBankTabData) then return slotKeys end
  local boughtTabs = C_Bank.FetchPurchasedBankTabData(bankType)
  for tab = FIRST_BANK_BAG_TAB, type(boughtTabs) == "table" and #boughtTabs or 0 do
    slotKeys[#slotKeys + 1] = M.SlotKey(container, tab)
  end
  return slotKeys
end

