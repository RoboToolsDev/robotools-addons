-- RT Bags: facts about a slot, the bags you wear, gold, and bank tabs. Makes no frames

local _, ns = ...
local Core, M = ns.Core, ns.RTBags
local TSM = Core.TSM

-- Red lines that don't stop you using an item, by their global names, so they match in every language
local HARMLESS_RED_GLOBALS = { "ITEM_SCRAPABLE_NOT", "CANNOT_UNEQUIP_COMBAT", "ITEM_DISENCHANT_NOT_DISENCHANTABLE" }
local HARMLESS_RED_LINES = {} -- [the line's text] = true
for _, globalName in ipairs(HARMLESS_RED_GLOBALS) do
  if type(_G[globalName]) == "string" then
    HARMLESS_RED_LINES[_G[globalName]] = true
  end
end
local FIRST_BANK_BAG_TAB = 2 -- tab 1 is the bank itself

M.BAG_ICON = "Interface\\Icons\\INV_Misc_Bag_08"
M.SET_ICON = Core.Config.KIND_ICONS.equipment -- the mark on Equipment items, a shield
M.BACKPACK = 0 -- the backpack's bag number
M.BACKPACK_ICON = "Interface\\Buttons\\Button-Backpack-Up" -- the game's own picture of it

--- New loot, items you can't use, and a bag's icon

local unusableCache = {} -- [item link] = true or false, until you level up

--- Check whether a color is the red the game uses for "you can't use this"
local function IsRed(color)
  return type(color) == "table"
    and type(color.r) == "number"
    and color.r > 0.99
    and (color.g or 1) < 0.2
    and (color.b or 1) < 0.2
end

--- Check whether you can't use an item, by the red lines in its tooltip
function M.IsUnusable(bag, slot, link)
  if type(link) ~= "string" or not (C_TooltipInfo and C_TooltipInfo.GetBagItem) then
    return false
  end

  if unusableCache[link] ~= nil then
    return unusableCache[link]
  end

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

function M.IsNewItem(bag, slot)
  return M.IsNewItemGlowOn() and C_NewItems and C_NewItems.IsNewItem and C_NewItems.IsNewItem(bag, slot) and true
    or false
end

--- Get the inventory slot a bag is worn in, or nil for the backpack and anything else
function M.GetBagInventorySlot(bag)
  if bag < 1 or not C_Container.ContainerIDToInventoryID then
    return nil
  end
  local ok, inventorySlot = pcall(C_Container.ContainerIDToInventoryID, bag) -- it throws on a bag it doesn't know
  if ok then
    return inventorySlot
  end

  return nil
end

--- Get a bag's own icon, or a plain one
function M.GetBagIcon(bag)
  -- The icon of a bag you wear is its inventory slot's texture
  local inventorySlot = M.GetBagInventorySlot(bag)
  local icon = inventorySlot and GetInventoryItemTexture and GetInventoryItemTexture("player", inventorySlot)
  return icon or M.BAG_ICON
end

--- The switches for the marks on the squares. Nothing saved means on

function M.IsNewItemGlowOn()
  return M.db.global.newItemGlow ~= false
end

function M.IsUnusableMarkOn()
  return M.db.global.unusableMark ~= false
end

function M.IsDimShownAboveOn()
  return M.db.global.dimShownAbove ~= false
end

function M.IsSetMarkOn()
  return M.db.global.setMark ~= false
end

--- The bags you wear

--- List the bag slots you wear bags in, empty ones too, the reagent bag's last
function M.GetBagSlotIDs()
  local bags = {}
  for _, bag in ipairs(Core.Bags.GetBagIDs()) do
    if M.GetBagInventorySlot(bag) then
      bags[#bags + 1] = bag
    end
  end

  return bags
end

--- List the bag row's squares in the order of the game's own bag bar, the backpack last
function M.GetBagBarOrder()
  local bags, order = M.GetBagSlotIDs(), {}
  for index = #bags, 1, -1 do order[#order + 1] = bags[index] end
  order[#order + 1] = M.BACKPACK
  return order
end

--- Get the bag in a bag slot, or nil for an empty one
function M.GetEquippedBag(bag)
  local inventorySlot, itemID = M.GetBagInventorySlot(bag), Core.Bags.FindBagItemID(bag)
  if not (inventorySlot and itemID) then
    return nil
  end

  local itemInfo = Core.Item.GetInfo(itemID)
  return {
    itemID = itemID,
    icon = M.GetBagIcon(bag),
    quality = itemInfo and itemInfo.quality, -- nil until the game has loaded the item
    isLocked = IsInventoryItemLocked ~= nil and IsInventoryItemLocked(inventorySlot) and true or false,
  }
end

--- What the game's own bag bar does. Out of combat only

--- Put what you hold in this bag slot: a bag goes on or swaps, anything else goes in the bag
function M.DropOnBag(bag)
  if bag == M.BACKPACK then
    if PutItemInBackpack then
      PutItemInBackpack()
    end

    return
  end

  local inventorySlot = M.GetBagInventorySlot(bag)
  if inventorySlot and PutItemInBag then
    PutItemInBag(inventorySlot)
  end
end

function M.PickUpBag(bag)
  local inventorySlot = M.GetBagInventorySlot(bag)
  if inventorySlot and PickupBagFromSlot then
    PickupBagFromSlot(inventorySlot)
  end
end

--- Drop what you hold on this bag, or pick the bag up when you hold nothing
function M.ClickBag(bag)
  -- Not CursorHasItem: it says no for a vendor's bag
  if GetCursorInfo and GetCursorInfo() then
    M.DropOnBag(bag)
  else
    M.PickUpBag(bag)
  end
end

--- Free slots

--- Name a bag for the free-slots hover
local function GetBagName(bag, index, isBank)
  if index == 1 then
    return isBank and "Bank" or "Backpack"
  end

  local itemID = Core.Bags.FindBagItemID(bag)
  local itemInfo = itemID and Core.Item.GetInfo(itemID)
  if itemInfo and itemInfo.name then
    return itemInfo.name
  end

  return isBank and "Bank bag" or "Bag"
end

--- Count every bag's free and total slots: a row for each bag in order, then both totals
function M.CountSlots(place)
  local read = Core.Bags.ReadSlots(place)
  local filledSlots = {} -- [bag] = its slots with an item in them
  for _, entry in ipairs(read.entries) do
    filledSlots[entry.bag] = (filledSlots[entry.bag] or 0) + 1
  end

  local rows, totalFree, totalSize = {}, 0, 0
  for index, bagInfo in ipairs(read.bags) do
    if bagInfo.size > 0 and not bagInfo.isKeyring then
      local free = bagInfo.size - (filledSlots[bagInfo.id] or 0)
      rows[#rows + 1] = { name = GetBagName(bagInfo.id, index, place == "bank"), free = free, size = bagInfo.size }
      totalFree, totalSize = totalFree + free, totalSize + bagInfo.size
    end
  end

  return rows, totalFree, totalSize
end

--- Gold

-- Copper as text with coin icons
M.GetMoneyText = Core.Item.GetMoneyText

--- Get this character's gold as text
function M.GetOwnMoneyText()
  return M.GetMoneyText(GetMoney and GetMoney() or 0)
end

--- Put the richest first, then by name
local function IsListedBefore(a, b)
  if a.copper ~= b.copper then
    return a.copper > b.copper
  end

  return a.name < b.name
end

--- List the gold of every character on this realm and faction, richest first, and the total
function M.GetAllCharacterGold()
  local realmFaction, myName = Core.GetRealmFaction(), Core.GetPlayerFullName()
  local myCopperNow = GetMoney and GetMoney() or nil
  local characters, isPlayerListed = {}, false
  for _, character in ipairs(TSM.GetCharacterGold(realmFaction)) do
    if character.name == myName then
      isPlayerListed = true
      characters[#characters + 1] = { name = myName, copper = myCopperNow or character.copper, isPlayer = true }
    elseif character.copper > 0 then
      characters[#characters + 1] = { name = character.name, copper = character.copper }
    end
  end

  if not isPlayerListed and myCopperNow then
    characters[#characters + 1] = { name = myName, copper = myCopperNow, isPlayer = true }
  end

  table.sort(characters, IsListedBefore)

  local total = 0
  for _, character in ipairs(characters) do total = total + character.copper end
  return realmFaction, characters, total
end

--- Bank tabs. Blizzard's own secure script does the buying

--- Get the game's ID for this character's own bank, or nil on old clients
function M.GetBankType()
  return Enum and Enum.BankType and Enum.BankType.Character
end

--- Check whether the game will sell this character another bank tab
function M.CanBuyBankTab()
  local bankType = M.GetBankType()
  if not (bankType and C_Bank and C_Bank.CanPurchaseBankTab) then
    return false
  end

  if C_Bank.HasMaxBankTabs and C_Bank.HasMaxBankTabs(bankType) then
    return false
  end

  return C_Bank.CanPurchaseBankTab(bankType) and true or false
end

--- Get what the next bank tab costs in copper, or nil when the client doesn't say
function M.GetBankTabCost()
  local bankType = M.GetBankType()
  if not (bankType and C_Bank) then
    return nil
  end

  if C_Bank.FetchNextPurchasableBankTabData then
    local nextTab = C_Bank.FetchNextPurchasableBankTabData(bankType)
    return type(nextTab) == "table" and nextTab.tabCost or nil
  end

  if C_Bank.FetchNextPurchasableBankTabCost then
    return C_Bank.FetchNextPurchasableBankTabCost(bankType)
  end
end

--- Bank bag slots: on WoW Forever, a bank tab you buy is a slot for a bag. With real tabs, all of this is empty

--- List the bank bag slots you bought, as slot keys. The game keeps tab N's bag in slot N of its own container
function M.GetBankBagSlots()
  local slotKeys = {}
  local bankType, container = M.GetBankType(), Core.Bags.FindBankBagContainer()
  if not (bankType and container and C_Bank.FetchPurchasedBankTabData) then
    return slotKeys
  end

  local boughtTabs = C_Bank.FetchPurchasedBankTabData(bankType)
  for tab = FIRST_BANK_BAG_TAB, type(boughtTabs) == "table" and #boughtTabs or 0 do
    slotKeys[#slotKeys + 1] = M.GetSlotKey(container, tab)
  end

  return slotKeys
end
