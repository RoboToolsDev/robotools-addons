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

-- The inventory slot a bag you carry is equipped in (nil for the backpack and anything that isn't one)
function M.BagInventorySlot(bag)
  if bag < 1 or not C_Container.ContainerIDToInventoryID then return nil end
  local ok, inventorySlot = pcall(C_Container.ContainerIDToInventoryID, bag) -- (it throws on a bag it doesn't know)
  return ok and inventorySlot or nil
end

-- A bag's own icon (for its empty slots), or a plain bag icon
M.BAG_ICON = "Interface\\Icons\\INV_Misc_Bag_08"
function M.BagIcon(bag)
  -- (a bag you carry is equipped in an inventory slot of its own: its icon is that slot's item texture)
  local inventorySlot = M.BagInventorySlot(bag)
  local icon = inventorySlot and GetInventoryItemTexture and GetInventoryItemTexture("player", inventorySlot)
  return icon or M.BAG_ICON
end

-- The mark on an equipment set item: a shield (shown small and grey in the square's corner)
M.SET_ICON = Core.Config.KIND_ICONS.equipment

-- ============================================================================
-- The bags you wear: which there are, what's in each bag slot, swapping one, and how full every bag is
-- ============================================================================

-- The bag slots you wear a bag in, in order, open ones too, the reagent bag's last: { bag, ... } (never the backpack)
function M.EquippedBags()
  local bags = {}
  for _, bag in ipairs(Core.Bags.BagIDs()) do
    if M.BagInventorySlot(bag) then bags[#bags + 1] = bag end
  end
  return bags
end

-- The bag row's squares, left to right as in the game's own bag bar: the reagent bag, the bags from the last slot to
-- the first, then the backpack
M.BACKPACK = 0 -- the backpack's bag number (it sits in no bag slot)
M.BACKPACK_ICON = "Interface\\Buttons\\Button-Backpack-Up" -- the game's own picture of it
function M.BagBarOrder()
  local bags, order = M.EquippedBags(), {}
  for index = #bags, 1, -1 do order[#order + 1] = bags[index] end
  order[#order + 1] = M.BACKPACK
  return order
end

-- The bag in a bag slot: { itemID, icon, quality (nil until the game has loaded the item), isLocked (you're holding
-- it) }, or nil for an open slot
function M.EquippedBag(bag)
  local inventorySlot, itemID = M.BagInventorySlot(bag), Core.Bags.BagItemID(bag)
  if not (inventorySlot and itemID) then return nil end
  local info = Core.Item.Info(itemID)
  return { itemID = itemID, icon = M.BagIcon(bag), quality = info and info.quality,
    isLocked = IsInventoryItemLocked ~= nil and IsInventoryItemLocked(inventorySlot) and true or false }
end

-- What the game's own bag bar does. Dropping puts what you hold in this bag slot: a bag goes on, or swaps with the one
-- there; anything else goes in the bag. It never picks a bag up (a spell let go over it does nothing). The game says
-- why when it won't (a bag that isn't empty, one too small for what's in it). Out of combat only, all three.
function M.DropOnBag(bag)
  if bag == M.BACKPACK then
    if PutItemInBackpack then PutItemInBackpack() end
    return
  end
  local inventorySlot = M.BagInventorySlot(bag)
  if inventorySlot and PutItemInBag then PutItemInBag(inventorySlot) end
end

function M.PickUpBag(bag)
  local inventorySlot = M.BagInventorySlot(bag)
  if inventorySlot and PickupBagFromSlot then PickupBagFromSlot(inventorySlot) end
end

-- A click: drops what's on the cursor (a vendor's bag counts, though CursorHasItem doesn't), or with an empty one picks
-- the bag up
function M.ClickBag(bag)
  if GetCursorInfo and GetCursorInfo() then M.DropOnBag(bag) else M.PickUpBag(bag) end
end

-- What a bag is called in the free-slots hover
local function BagName(bag, index, isBank)
  if index == 1 then return isBank and "Bank" or "Backpack" end
  local itemID = Core.Bags.BagItemID(bag)
  local info = itemID and Core.Item.Info(itemID)
  if info and info.name then return info.name end
  return isBank and "Bank bag" or "Bag"
end

-- Every bag's slots ("bags": the ones you carry, no keyring; "bank"): { { name, free, size }, ... } in bag order, an
-- open bag slot left out, then how many are free and how many there are in all
function M.SlotCounts(where)
  local read = Core.Bags.Read(where)
  local filled = {} -- bag -> its slots with an item in them
  for _, entry in ipairs(read.entries) do filled[entry.bag] = (filled[entry.bag] or 0) + 1 end
  local rows, totalFree, totalSize = {}, 0, 0
  for index, bagInfo in ipairs(read.bags) do
    if bagInfo.size > 0 and not bagInfo.isKeyring then
      local free = bagInfo.size - (filled[bagInfo.id] or 0)
      rows[#rows + 1] = { name = BagName(bagInfo.id, index, where == "bank"), free = free, size = bagInfo.size }
      totalFree, totalSize = totalFree + free, totalSize + bagInfo.size
    end
  end
  return rows, totalFree, totalSize
end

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

