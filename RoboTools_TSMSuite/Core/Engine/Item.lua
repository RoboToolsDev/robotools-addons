-- Game helpers for items, bags, money and chat that more than one module needs. Nothing here calls TSM (TSM.lua does)

local _, ns = ...
local Core = ns.Core

local Item = {}
Core.Item = Item

-- Newer clients keep these under C_Item, older ones as globals
local GetItemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
local RequestItemLoad = C_Item and C_Item.RequestLoadItemDataByID
local DEFAULT_CHAT_LIMIT = 255 -- a chat message's length where the chat box doesn't say its own limit
local LINK_CHAT_LIMIT = 1000 -- raw bytes a message with links may use, where the chat box doesn't say
local COPPER_PER_SILVER, COPPER_PER_GOLD = 100, 10000
local SILVER_PER_GOLD = 100
local DEFAULT_BAG_SLOTS = 4 -- bags 1-4 next to the backpack (bag 0), where the client doesn't say
local DISENCHANT_SPELL = 13262 -- Enchanting's Disenchant
local MIN_DISENCHANT_QUALITY = 2 -- Enum.ItemQuality.Uncommon
local QUALITY_RETURN = 3 -- GetItemInfo's quality return
local QUALITY_POOR = 0 -- Enum.ItemQuality.Poor: a grey item
local BIND_ON_EQUIP = (Enum and Enum.ItemBind and Enum.ItemBind.OnEquip) or 2
local BIND_ON_PICKUP = 1
local BIND_QUEST = 4
-- The equip slots that mean "can't be worn": the game gives one of these for a potion or an herb
local NO_EQUIP_SLOT = { [""] = true, INVTYPE_NON_EQUIP_IGNORE = true }
-- What a set holds besides real places: -1 = an empty slot, 0 = a slot the set ignores, 1 = one it leaves alone
local NOT_AN_ITEM = { [-1] = true, [0] = true, [1] = true }
-- The game's coin icons, at the text's own height
local COIN_ICONS = {
  gold = "|TInterface\\MoneyFrame\\UI-GoldIcon:0:0:2:0|t",
  silver = "|TInterface\\MoneyFrame\\UI-SilverIcon:0:0:2:0|t",
  copper = "|TInterface\\MoneyFrame\\UI-CopperIcon:0:0:2:0|t",
}
-- Where the game can't draw coins
local COIN_LETTERS = { gold = "g", silver = "s", copper = "c" }

-- The game's item classes (Enum.ItemClass). Typed here only
Item.CLASS = {
  consumable = 0,
  container = 1,
  weapon = 2,
  gem = 3,
  armor = 4,
  reagent = 5,
  projectile = 6,
  tradeGoods = 7,
  itemEnhancement = 8,
  recipe = 9,
  quiver = 11,
  quest = 12,
  key = 13,
  miscellaneous = 15,
  glyph = 16,
  battlePet = 17,
  profession = 19,
}
local CLASS = Item.CLASS

--- Count this client's reagent bags (1 on WoW Forever, 0 on older clients)
---@return number
function Item.CountReagentBags()
  local inventory = Constants and Constants.InventoryConstants
  return inventory and inventory.NumReagentBagSlots or 0
end

--- Get the last bag you carry, the reagent bag included. Bags run from 0, the backpack
---@return number
function Item.GetLastBag()
  return (NUM_BAG_SLOTS or DEFAULT_BAG_SLOTS) + Item.CountReagentBags()
end

--- Item IDs, names and links

--- Find the digits of the item ID in an item link, or in a bare "item:9292:..."
local function FindLinkDigits(link)
  return link:match("|Hitem:(%d+)") or link:match("^item:(%d+)")
end

--[[
  Get the one key the Suite files an item under, its base item string: "i:9292" for "i:9292::1:12750", a link to it or
  the item ID 9292, "p:123" for a pet, nil for anything else. Only this file takes an item string or a link apart
]]
---@param item string|number|nil an item string, a link or the game's item ID
---@return string|nil
function Item.GetKey(item)
  if type(item) == "number" then
    return "i:" .. item
  end

  if type(item) ~= "string" then
    return nil
  end

  local baseItem = item:match("^([ip]:%d+)")
  if baseItem then
    return baseItem
  end

  local itemID = FindLinkDigits(item)
  if itemID then
    return "i:" .. itemID
  end

  local petID = item:match("|Hbattlepet:(%d+)")
  return petID and ("p:" .. petID) or nil
end

--- Get the game's own ID for an item, which most of its item functions take, or nil for a pet or no item
---@param item string|number|nil an item string, a link or the ID itself
---@return number|nil
function Item.GetItemID(item)
  if type(item) == "number" then
    return item
  end
  local key = Item.GetKey(item)
  return key and tonumber(key:match("^i:(%d+)")) or nil
end

--- Get the item ID of an item link, for a caller that takes a link only: nil for anything else
---@param link any
---@return number|nil
function Item.GetLinkItemID(link)
  return type(link) == "string" and tonumber(FindLinkDigits(link)) or nil
end

--- Get the item's name as its link says it. A link made before the game had loaded the item says "[]": nil
---@param link string|any
---@return string|nil
function Item.GetLinkName(link)
  local name = type(link) == "string" and link:match("%[(.-)%]")
  return name ~= "" and name or nil
end

--- Put a name in the game's color for an item quality, or leave it as it is when the game doesn't say one
---@param name string
---@param quality number|nil
---@return string
function Item.GetQualityText(name, quality)
  local hex
  if quality and C_Item.GetItemQualityColor then
    hex = select(4, C_Item.GetItemQualityColor(quality)) -- its 4th answer, "ff1eff00"
  end
  return type(hex) == "string" and ("|c%s%s|r"):format(hex, name) or name
end

--- Get the icon of an item ID, link or item string
---@param item number|string
---@return number|string|nil icon a texture the game can show
function Item.GetIcon(item)
  -- Only an item string becomes its ID: a link goes to the game as it is, which knows that copy's own look
  local itemID = type(item) == "string" and item:match("^i:(%d+)")
  if itemID then
    item = tonumber(itemID)
  end

  if C_Item and C_Item.GetItemIconByID then
    return C_Item.GetItemIconByID(item)
  end

  if GetItemIcon then
    return GetItemIcon(item)
  end
end

--- What the game says about an item

--- Get what the game says about an item once it has loaded it, an empty table until then
local function GetLoadedDetails(itemID)
  if not GetItemInfo then
    return {}
  end

  -- stylua: ignore
  local name, link, quality, itemLevel, requiredLevel, itemType, itemSubType, stackSize, equipLoc, _, sellPrice,
    classID, subclassID, bindType, expansionID, _, isReagent = GetItemInfo(itemID)
  return {
    name = name,
    link = link,
    quality = quality,
    itemLevel = itemLevel,
    requiredLevel = requiredLevel,
    itemType = itemType,
    itemSubType = itemSubType,
    stackSize = stackSize,
    equipLoc = equipLoc,
    sellPrice = sellPrice,
    classID = classID,
    subclassID = subclassID,
    bindType = bindType,
    expansionID = expansionID,
    isReagent = isReagent, -- the reagent bag takes it
  }
end

--[[
  Get what the game says about an item, or nil when it isn't one. Until the game has loaded it, only the class and where
  it's worn are there. Nothing outside this file reads the game's item info (test_layout)
]]
---@param item string|number|nil an item string, a link or the game's item ID
---@return table|nil
function Item.GetInfo(item)
  local itemID = Item.GetItemID(item)
  if not itemID then
    return nil
  end

  local details = GetLoadedDetails(itemID)
  if details.classID == nil and C_Item and C_Item.GetItemInfoInstant then
    -- The 4th return is where it's worn, the 6th and 7th its class and subclass
    local _, _, _, equipLoc, _, classID, subclassID = C_Item.GetItemInfoInstant(itemID)
    details.equipLoc, details.classID, details.subclassID = equipLoc, classID, subclassID
  end

  return next(details) and details or nil
end

--- Check whether the game binds an item to you the moment you have it, so no copy of it can be mailed or posted
---@param bindType number|nil
---@return boolean
function Item.DoesBindOnPickup(bindType)
  return bindType == BIND_ON_PICKUP or bindType == BIND_QUEST
end

--- Check whether the game binds an item when it's worn ("BoE")
---@param bindType number|nil
---@return boolean
function Item.DoesBindOnEquip(bindType)
  return bindType == BIND_ON_EQUIP
end

--- Get an item's bag family, a bit per kind of special bag it fits, 0 for none. A bag says the family of what it holds
---@param item number|string the game's item ID, a link or the item's name
---@return number|nil
function Item.GetFamily(item)
  local family = C_Item and C_Item.GetItemFamily and C_Item.GetItemFamily(item)
  return type(family) == "number" and family or nil
end

--- Money

--- Write copper as money text, the one look everywhere: the game's coin text, or plain text where it has none
---@param copper number
---@return string
function Item.GetMoneyText(copper)
  copper = math.floor(copper + 0.5)
  -- The game's helper only reads amounts above zero
  if copper < 0 then
    return "-" .. Item.GetMoneyText(-copper)
  end

  if GetMoneyString then
    return GetMoneyString(copper, true)
  end

  return Item.GetPlainMoney(copper)
end

--- Split whole copper into its gold, silver and copper
local function GetCoins(copper)
  local gold = math.floor(copper / COPPER_PER_GOLD)
  local silver = math.floor(copper / COPPER_PER_SILVER) % SILVER_PER_GOLD
  return gold, silver, copper % COPPER_PER_SILVER
end

--[[
  Write copper as money text for a column of amounts. Silver and copper always have two digits, so right-aligned in
  Theme's number font every coin lines up. isShort = start at the first coin there is any of ("51c", "7s 08c")
]]
---@param copper number
---@param isShort boolean|nil
---@return string
function Item.GetMoneyColumns(copper, isShort)
  copper = math.floor(copper + 0.5)
  if isShort and copper < 0 then
    return "-" .. Item.GetMoneyColumns(-copper, true)
  end

  -- Only the short kind shows an amount under zero
  local gold, silver, copperLeft = GetCoins(math.max(copper, 0))
  local marks = COIN_LETTERS
  if GetMoneyString then
    marks = COIN_ICONS
  end

  if isShort and gold == 0 then
    if silver == 0 then
      return copperLeft .. marks.copper
    end

    return ("%d%s %02d%s"):format(silver, marks.silver, copperLeft, marks.copper)
  end

  local text = ("%02d%s %02d%s"):format(silver, marks.silver, copperLeft, marks.copper)
  if gold == 0 then
    return text
  end

  local goldText = BreakUpLargeNumbers and BreakUpLargeNumbers(gold) or tostring(gold)
  return goldText .. marks.gold .. " " .. text
end

--- Write copper as plain text, "1g 2s 3c"
---@param copper number
---@return string
function Item.GetPlainMoney(copper)
  local gold, silver, copperLeft = GetCoins(math.floor(copper + 0.5))
  if gold > 0 then
    return ("%dg %ds %dc"):format(gold, silver, copperLeft)
  end

  if silver > 0 then
    return ("%ds %dc"):format(silver, copperLeft)
  end

  return ("%dc"):format(copperLeft)
end

--- The cursor and tooltips

--- Get the link of the item on the cursor
---@return string|nil
function Item.GetCursorLink()
  if not GetCursorInfo then
    return nil
  end

  -- For an item the game gives "item", its ID and its link
  local kind, _, link = GetCursorInfo()
  return kind == "item" and type(link) == "string" and link or nil
end

--- Put what's on the cursor back where it came from
function Item.ClearCursor()
  if ClearCursor then
    ClearCursor()
  end
end

--- Check whether a tooltip's kind (item, spell, unit) can be read: the game can keep a buff's secret in a fight
local function IsKindReadable(tooltip)
  local tooltipData = Core.GetReadable(tooltip:GetPrimaryTooltipData())
  return tooltipData ~= nil and Core.GetReadable(tooltipData.type) ~= nil
end

--- Get the link of the item a tooltip is showing
---@param tooltip GameTooltip
---@return string|nil
function Item.GetTooltipLink(tooltip)
  -- Both calls give the item's name first, then its link
  if TooltipUtil and TooltipUtil.GetDisplayedItem then
    -- The game compares the kind to find the item, and that errors on a secret one
    if not IsKindReadable(tooltip) then
      return nil
    end

    local _, link = TooltipUtil.GetDisplayedItem(tooltip)
    if link then
      return link
    end
  end

  if tooltip.GetItem then
    local _, link = tooltip:GetItem()
    if type(link) == "string" then
      return link
    end
  end
end

--- Get how the game filled a tooltip: getterName = its function ("GetBagItem"), getterArgs = what it was called with
---@param tooltip GameTooltip
---@return { getterName: string|nil, getterArgs: table|nil }|nil
function Item.GetTooltipSource(tooltip)
  local source = tooltip.processingInfo
  if type(source) ~= "table" and tooltip.GetPrimaryTooltipInfo then
    source = tooltip:GetPrimaryTooltipInfo()
  end
  return type(source) == "table" and source or nil
end

--- Find where the copy an item tooltip shows is: a bag or bank slot, or worn (the game's ItemLocation, by its GUID)
local function FindTooltipLocation(tooltipData)
  if type(tooltipData) == "table" and tooltipData.guid and C_Item and C_Item.GetItemLocation then
    return C_Item.GetItemLocation(tooltipData.guid)
  end
end

--- Check whether a location is a bag or bank slot
local function IsBagLocation(location)
  return location and location.IsBagAndSlot and location:IsBagAndSlot() and true or false
end

--- Get the bag or bank slot of the copy an item tooltip shows, or nil when it isn't in one
---@param tooltipData table|nil what the game hands an item tooltip's hooks
---@return table|nil location
function Item.GetTooltipBagLocation(tooltipData)
  local location = FindTooltipLocation(tooltipData)
  if IsBagLocation(location) then
    return location
  end
end

--- Check whether the copy an item tooltip shows is one you're wearing: your gear, or a bag in a bag slot
---@param tooltipData table|nil what the game hands an item tooltip's hooks
---@return boolean
function Item.IsTooltipWorn(tooltipData)
  local location = FindTooltipLocation(tooltipData)
  if not (location and location.IsEquipmentSlot) then
    return false
  end
  return location:IsEquipmentSlot() and true or false
end

--- Check whether the copy an item tooltip shows, in a bag or bank slot or worn, is soulbound. false when it can't say
---@param tooltipData table|nil what the game hands an item tooltip's hooks
---@return boolean
function Item.IsTooltipBound(tooltipData)
  local location = FindTooltipLocation(tooltipData)
  local isInBag = IsBagLocation(location)
  if not (isInBag or Item.IsTooltipWorn(tooltipData)) then
    return false
  end

  if C_Item and C_Item.IsBound then
    return C_Item.IsBound(location) and true or false
  end

  if not (isInBag and location.GetBagAndSlot and C_Container) then
    return false
  end

  local bag, slot = location:GetBagAndSlot()
  local slotItem = C_Container.GetContainerItemInfo(bag, slot)
  return slotItem and slotItem.isBound and true or false
end

--- Read the game's own sell price for the copy an item tooltip shows, or nil when it shows none
---@param tooltipData table|nil what the game hands an item tooltip's hooks
---@return number|nil copper
function Item.GetTooltipSellPrice(tooltipData)
  local lineTypes = Enum and Enum.TooltipDataLineType
  if not (lineTypes and type(tooltipData) == "table" and type(tooltipData.lines) == "table") then
    return nil
  end

  for _, line in ipairs(tooltipData.lines) do
    if Core.GetReadable(line.type) == lineTypes.SellPrice then
      return tonumber((Core.GetReadable(line.price)))
    end
  end
end

--- Disenchanting

--- Check whether this character can disenchant. Asked each time, so learning Enchanting counts right away
---@return boolean
function Item.CanDisenchant()
  if IsPlayerSpell then
    return IsPlayerSpell(DISENCHANT_SPELL) and true or false
  end

  if IsSpellKnown then
    return IsSpellKnown(DISENCHANT_SPELL) and true or false
  end

  return true -- the client can't say, so nothing changes because of it
end

--- Check whether a soulbound item to disenchant should be vendored here: it can't be mailed to a disenchanter
---@param isBound boolean
---@return boolean
function Item.ShouldVendorInsteadOfDisenchant(isBound)
  return isBound == true and not Item.CanDisenchant()
end

--- Check whether an item can be disenchanted: weapons and armor, green or better. Not loaded yet counts as yes
---@param item string|number an item string ("i:123..."), link or ID
---@return boolean
function Item.CanBeDisenchanted(item)
  local itemID = Item.GetItemID(item)
  local classID = itemID and Item.GetClassID(itemID)
  if classID == nil then
    return true
  end

  -- TSM's "destroy" price counts transforming too, so a mat that turns into lesser ones gets a disenchant value
  if classID ~= CLASS.weapon and classID ~= CLASS.armor then
    return false
  end

  local quality = C_Item.GetItemQualityByID and C_Item.GetItemQualityByID(itemID)
  if quality == nil and GetItemInfo then
    quality = select(QUALITY_RETURN, GetItemInfo(itemID))
  end

  return quality == nil or quality >= MIN_DISENCHANT_QUALITY
end

--- Chat

--- Get a real Blizzard item link. TSM's are built by hand, and the chat server silently drops a message with one
---@param itemString string
---@return string|nil link, string|nil name, boolean|nil loading
function Item.GetChatLink(itemString)
  local itemID = Item.GetItemID(itemString)
  if not itemID then
    return nil
  end

  local name, link = GetItemInfo(itemID)
  if link then
    return link, name
  end

  if RequestItemLoad then
    RequestItemLoad(itemID)
  end

  return nil, nil, true
end

--- Get the text you'd see in chat, with the link codes stripped ("[Black Pearl]x1")
---@param text string
---@return string
function Item.GetVisibleText(text)
  -- Color codes (hex, item quality and named), then links, color resets and inline icons
  text = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|cnIQ%d:", ""):gsub("|cn[^:|]*:", "")
  text = text:gsub("|H.-|h", ""):gsub("|h", ""):gsub("|r", ""):gsub("|A.-|a", "")
  return text
end

--- Get the raw bytes a chat box that limits visible text takes: its own byte or letter limit, where it says one
local function GetRawChatLimit(editBox, maxLetters)
  local maxBytes = editBox.GetMaxBytes and editBox:GetMaxBytes()
  if maxBytes and maxBytes > 0 then
    return maxBytes - 1
  end

  if maxLetters and maxLetters > 0 then
    return maxLetters
  end

  return LINK_CHAT_LIMIT
end

--- Get the chat box's own limits. Newer clients cap the visible text at 255 and allow more raw bytes for links
---@return number visible, number raw
function Item.GetChatLimits()
  local editBox = (DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.editBox) or ChatFrame1EditBox
  if not editBox then
    return DEFAULT_CHAT_LIMIT, DEFAULT_CHAT_LIMIT
  end

  local visibleLimit = editBox.GetVisibleTextByteLimit and editBox:GetVisibleTextByteLimit()
  local maxLetters = editBox.GetMaxLetters and editBox:GetMaxLetters()
  if visibleLimit and visibleLimit > 0 then
    return visibleLimit, GetRawChatLimit(editBox, maxLetters)
  end

  if maxLetters and maxLetters > 0 then
    return maxLetters, maxLetters
  end

  return DEFAULT_CHAT_LIMIT, DEFAULT_CHAT_LIMIT
end

--- Equipment sets: an item in one counts as Equipment everywhere in the Suite, whether or not it's in a TSM group

local setItemIDs -- { [item ID] = true } for every item in a set, worked out once until the sets change

--- Find where a set's item sits. The game packs it into one number, and its own helpers unpack it
local function FindSetPlace(location)
  if EquipmentManager_GetLocationData then
    local place = EquipmentManager_GetLocationData(location)
    if type(place) == "table" then
      return place.isBags, place.slot, place.bag
    end
  elseif EquipmentManager_UnpackLocation then
    -- The returns: player, bank, bags, void storage, slot, bag
    local _, _, isInBags, _, slot, bag = EquipmentManager_UnpackLocation(location)
    return isInBags, slot, bag
  end
end

--- Mark the bag slots one equipment set's items are in
local function AddSetSlots(setSlots, locations)
  for _, location in pairs(locations) do
    if type(location) == "number" and not NOT_AN_ITEM[location] then
      local isInBags, slot, bag = FindSetPlace(location)
      if isInBags and bag and slot then
        setSlots[bag] = setSlots[bag] or {}
        setSlots[bag][slot] = true
      end
    end
  end
end

--- Get the bag slots that hold an item of an equipment set, not the bank or worn: { [bag] = { [slot] = true } }
---@return table<number, table<number, boolean>>
function Item.GetEquipmentSetSlots()
  local setSlots = {}
  local equipmentSets = C_EquipmentSet
  if not (equipmentSets and equipmentSets.GetEquipmentSetIDs and equipmentSets.GetItemLocations) then
    return setSlots
  end

  for _, setID in ipairs(equipmentSets.GetEquipmentSetIDs() or {}) do
    AddSetSlots(setSlots, equipmentSets.GetItemLocations(setID) or {})
  end

  return setSlots
end

--- Put the ID of every item in any equipment set into a list
local function AddSetItemIDs(itemIDs)
  local equipmentSets = C_EquipmentSet
  if not (equipmentSets and equipmentSets.GetEquipmentSetIDs and equipmentSets.GetItemIDs) then
    return
  end

  for _, setID in ipairs(equipmentSets.GetEquipmentSetIDs() or {}) do
    for _, itemID in pairs(equipmentSets.GetItemIDs(setID) or {}) do
      if type(itemID) == "number" and itemID > 0 then
        itemIDs[itemID] = true
      end
    end
  end
end

--- Check whether an item is in one of your equipment sets. For one of two same rings, use Item.GetEquipmentSetSlots
---@param itemID number|nil
---@return boolean
function Item.IsInEquipmentSet(itemID)
  itemID = tonumber(itemID)
  if not itemID then
    return false
  end

  if not setItemIDs then
    setItemIDs = {}
    AddSetItemIDs(setItemIDs)
  end

  return setItemIDs[itemID] == true
end

--- What kind of item it is

--- Get the game's class (Item.CLASS) and subclass of an item, or nil when the client can't say
---@param item string|number a link, an item ID or an item's name
---@return number|nil classID, number|nil subclassID
function Item.GetClassID(item)
  if not (C_Item and C_Item.GetItemInfoInstant) then
    return nil
  end
  local _, _, _, _, _, classID, subclassID = C_Item.GetItemInfoInstant(item) -- its 6th and 7th returns
  return classID, subclassID
end

--- Check whether a slot's quest facts make its item a quest item
local function IsMarkedQuest(questInfo)
  return (questInfo.isQuestItem or questInfo.questID) and true or false
end

--[[
  Check whether an item is a quest item: class Quest, or marked so on its slot (some have another class). questInfo =
  the slot's quest facts when the caller has read them, false when it has none, so the game isn't asked twice
]]
---@param bag number|nil
---@param slot number|nil
---@param classID number|nil
---@param questInfo table|false|nil
---@return boolean
function Item.IsQuestItem(bag, slot, classID, questInfo)
  if classID == CLASS.quest then
    return true
  end

  if questInfo ~= nil then
    return questInfo ~= false and IsMarkedQuest(questInfo)
  end

  if bag and slot and C_Container and C_Container.GetContainerItemQuestInfo then
    local slotQuestInfo = C_Container.GetContainerItemQuestInfo(bag, slot)
    return type(slotQuestInfo) == "table" and IsMarkedQuest(slotQuestInfo)
  end

  return false
end

--- Check whether an item is a key: class Key, or anything in the keyring
---@param bag number|nil
---@param classID number|nil
---@return boolean
function Item.IsKey(bag, classID)
  if classID == CLASS.key then
    return true
  end
  return Enum ~= nil and Enum.BagIndex ~= nil and Enum.BagIndex.Keyring ~= nil and bag == Enum.BagIndex.Keyring
end

--- Check whether an item can be worn, a bag included. One the game hasn't described yet counts as wearable
---@param itemString string|nil
---@return boolean
function Item.IsWearable(itemString)
  local details = Item.GetInfo(itemString)
  if not details or details.equipLoc == nil then
    return true
  end
  return not NO_EQUIP_SLOT[details.equipLoc]
end

--- Check whether an item is junk (grey), by the bag slot's quality, or the item's when that's nil or -1. Not known = no
---@param itemString string|nil
---@param quality number|nil
---@return boolean
function Item.IsJunk(itemString, quality)
  if quality == nil or quality < 0 then
    local details = Item.GetInfo(itemString)
    quality = details and details.quality
  end
  return quality == QUALITY_POOR
end

--- One copy of an item

--- Check whether this copy is in an equipment set: by its slot when the caller knows it, else by the item alone
local function IsCopyInSet(itemID, bag, slot, setSlots)
  if not (bag and slot) then
    return Item.IsInEquipmentSet(itemID)
  end

  setSlots = setSlots or Item.GetEquipmentSetSlots()
  return setSlots[bag] ~= nil and setSlots[bag][slot] == true
end

--[[
  Ask what the game says about one copy of an item, the facts Core.Suggest.GetItemSuggest, Core.FileSystem.GetItemRecord
  and Core.MailTargets.FindRow take. The game is asked for them here only, so every window starts from the same ones. A
  bag copy goes through Core.Bags.GetFacts
  bag, slot: where the copy sits, when the caller knows. A spare of a ring that's in a set isn't in the set, and the
    game marks some quest items only on their slot. Without a slot the answer is by the item alone
  isBound, setSlots, entry: what the caller's scan has already read, so the game is asked once per scan
]]
---@param link string the copy's link
---@param bag number|nil
---@param slot number|nil
---@param isBound boolean|nil whether this copy is soulbound
---@param setSlots table<number, table<number, boolean>>|nil Item.GetEquipmentSetSlots(), when the caller has it
---@param entry table|nil Core.Bags.FindSlot's entry for bag, slot
---@param isWorn boolean|nil whether this copy is in use (Item.IsTooltipWorn; Core.Bags.GetFacts for the bank's bags)
---@return table facts
function Item.GetSlotFacts(link, bag, slot, isBound, setSlots, entry, isWorn)
  -- The slot's own answers win: a caged pet's slot says Pet Cage, its link names the species
  local itemID = entry and entry.itemID or Item.GetItemID(link)
  local classID, subclassID = Item.GetClassID(link)
  local inSet = IsCopyInSet(itemID, bag, slot, setSlots)
  local questInfo = nil
  if entry then
    questInfo = entry.quest or false -- false = read, and it has none
  end

  return {
    itemID = itemID,
    classID = classID,
    subclassID = subclassID,
    isBound = isBound and true or false,
    inSet = inSet, -- in one of your equipment sets
    isWorn = isWorn and true or false, -- you're wearing it, or it's a bag in one of the bank's bag slots
    isQuest = Item.IsQuestItem(bag, slot, classID, questInfo),
    isKey = Item.IsKey(bag, classID),
    quality = entry and entry.quality or nil, -- so a grey item the game hasn't loaded yet is junk at once
  }
end

-- A set was saved, changed or deleted
Core.RegisterEvent(Item, "EQUIPMENT_SETS_CHANGED", function()
  setItemIDs = nil
end, "noting your equipment sets changed")
