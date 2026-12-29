-- RoboToolsCore, back end: items, bags, money and chat (game helpers that more than one module needs), as
-- Core.Item. Nothing here calls TSM: that's Core/Engine/TSM.lua. The walk over the bag slots is Core.Bags (Bags.lua).

local _, ns = ...
local Core = ns.Core

local Item = {}
Core.Item = Item

-- (the game's own functions: newer clients keep them under C_Item, older ones as globals)
local GetItemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
local RequestItemLoad = C_Item and C_Item.RequestLoadItemDataByID
local DEFAULT_CHAT_LIMIT = 255 -- a chat message's length where the chat box doesn't say its own limit
local LINK_CHAT_LIMIT = 1000 -- raw bytes a message with links may use, where the chat box doesn't say
local COPPER_PER_SILVER, COPPER_PER_GOLD = 100, 10000
local DEFAULT_BAG_SLOTS = 4 -- bags 1-4 next to the backpack (bag 0), where the client doesn't say

-- The game's item classes (Enum.ItemClass), as Item.ClassID returns them. Typed here only.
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

-- How many reagent bags this client has (WoW Forever: 1; older clients: 0)
---@return number
function Item.ReagentBagCount()
  local inventory = Constants and Constants.InventoryConstants
  return inventory and inventory.NumReagentBagSlots or 0
end

-- The last bag you carry: bags run from 0 (the backpack) to this, the reagent bag included
---@return number
function Item.LastBag()
  return (NUM_BAG_SLOTS or DEFAULT_BAG_SLOTS) + Item.ReagentBagCount()
end

--- The digits of the item ID in an item link ("|Hitem:9292:...", or a bare "item:9292:..."), or nil
local function LinkDigits(link)
  return link:match("|Hitem:(%d+)") or link:match("^item:(%d+)")
end

-- An item's key: the one key the Suite files an item under, its base item string: "i:9292" for the item string
-- "i:9292::1:12750", a link to it or the game's item ID 9292; "p:123" for a pet. Every variant of an item is the same
-- file. nil when it isn't an item. This, Item.ItemID and Item.LinkItemID are the core's only places that take an
-- item string or a link apart.
---@param item string|number|nil an item string, a link or the game's item ID
---@return string|nil
function Item.Key(item)
  if type(item) == "number" then
    return "i:" .. item
  end

  if type(item) ~= "string" then
    return nil
  end

  local base = item:match("^([ip]:%d+)")
  if base then
    return base
  end

  local itemID = LinkDigits(item)
  if itemID then
    return "i:" .. itemID
  end

  local petID = item:match("|Hbattlepet:(%d+)")
  return petID and ("p:" .. petID) or nil
end

-- The game's own ID for an item (a number), which is what most of the game's item functions take. nil for a pet or
-- anything that isn't an item.
---@param item string|number|nil an item string, a link or the ID itself
---@return number|nil
function Item.ItemID(item)
  if type(item) == "number" then
    return item
  end
  local key = Item.Key(item)
  return key and tonumber(key:match("^i:(%d+)")) or nil
end

-- The item ID of an item link, for a caller that takes a link only: nil for an item string, a pet's link, a number or
-- anything else.
---@param link any
---@return number|nil
function Item.LinkItemID(link)
  return type(link) == "string" and tonumber(LinkDigits(link)) or nil
end

-- The item's name as its link says it, or nil (a link the game made before it had loaded the item says "[]")
---@param link string|any
---@return string|nil
function Item.LinkName(link)
  local name = type(link) == "string" and link:match("%[(.-)%]")
  return name ~= "" and name or nil
end

-- A name in the game's color for an item quality ("ff1eff00", the call's 4th answer),
-- as is when the game doesn't say one
---@param name string
---@param quality number|nil
---@return string
function Item.QualityText(name, quality)
  local hex
  if quality and C_Item.GetItemQualityColor then
    hex = select(4, C_Item.GetItemQualityColor(quality))
  end
  return type(hex) == "string" and ("|c%s%s|r"):format(hex, name) or name
end

-- What the game says about an item (its Blizzard attributes, the layer under every flag and group): { name, link,
-- quality, itemLevel, requiredLevel, itemType, itemSubType, stackSize, equipLoc, sellPrice, classID, subclassID,
-- bindType, expansionID, isReagent (the reagent bag takes it) }, or nil when it isn't an item or the game hasn't
-- loaded it yet (the name and the rest come once it has; the class and where it's worn come at once). This is the
-- Suite's one read of the game's item info (test_layout).
---@param item string|number|nil an item string, a link or the game's item ID
---@return table|nil
function Item.Info(item)
  local itemID = Item.ItemID(item)
  if not itemID then
    return nil
  end

  local info = {}
  if GetItemInfo then
    -- stylua: ignore
    local name, link, quality, itemLevel, requiredLevel, itemType, itemSubType, stackSize, equipLoc, _, sellPrice,
      classID, subclassID, bindType, expansionID, _, isReagent = GetItemInfo(itemID)
    info = {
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
      isReagent = isReagent,
    }
  end

  if info.classID == nil and C_Item and C_Item.GetItemInfoInstant then
    -- (the 4th return is where it's worn, the 6th and 7th its class and subclass)
    local _, _, _, equipLoc, _, classID, subclassID = C_Item.GetItemInfoInstant(itemID)
    info.equipLoc, info.classID, info.subclassID = equipLoc, classID, subclassID
  end

  return next(info) and info or nil
end

-- Whether the game binds an item to you the moment you have it (Item.Info's bindType: 1 = bind on pickup, 4 = a
-- quest item), so no copy of it can be mailed or posted
---@param bindType number|nil
---@return boolean
function Item.BindsOnPickup(bindType)
  return bindType == 1 or bindType == 4
end

-- Whether the game binds an item when it's worn, "BoE" (Item.Info's bindType)
local BIND_ON_EQUIP = (Enum and Enum.ItemBind and Enum.ItemBind.OnEquip) or 2
---@param bindType number|nil
---@return boolean
function Item.BindsOnEquip(bindType)
  return bindType == BIND_ON_EQUIP
end

-- An item's bag family: a bit per kind of special bag it fits (soul shards, arrows, herbs, ...), 0 for none. An item
-- that is a bag says the family of what it holds. nil where the client doesn't say.
---@param item number|string the game's item ID, a link or the item's name
---@return number|nil
function Item.Family(item)
  local family = C_Item and C_Item.GetItemFamily and C_Item.GetItemFamily(item)
  return type(family) == "number" and family or nil
end

-- Copper as money text, the one look everywhere (RT Bags' gold, RT Tooltip's prices, the Flag Editor's values): the
-- game's coin text with thousands separators on the gold ("12,345g 6s 7c" with icons), else plain text. A value
-- under zero (a profit source can be) is the same text after a minus: the game's helper only reads amounts above zero
---@param copper number
---@return string
function Item.MoneyText(copper)
  copper = math.floor(copper + 0.5)
  if copper < 0 then
    return "-" .. Item.MoneyText(-copper)
  end

  if GetMoneyString then
    return GetMoneyString(copper, true)
  end

  return Item.PlainMoney(copper)
end

-- The game's coin icons, at the text's own height (the markup the game's money text uses)
local COIN_ICONS = {
  gold = "|TInterface\\MoneyFrame\\UI-GoldIcon:0:0:2:0|t",
  silver = "|TInterface\\MoneyFrame\\UI-SilverIcon:0:0:2:0|t",
  copper = "|TInterface\\MoneyFrame\\UI-CopperIcon:0:0:2:0|t",
}

-- Copper as money text for a column of amounts (RT Bags' gold hover): silver and copper always two digits, so set
-- right-aligned in a font with even digits (Theme's number font) every coin lines up under the one above it
-- (kitchen T62, N23). Gold has thousands separators and shows only when there is some. isShort = start at the first
-- coin there is any of ("51c", "7s 08c"), for a table of small amounts; an amount under zero has a minus.
---@param copper number
---@param isShort boolean|nil
---@return string
function Item.MoneyColumns(copper, isShort)
  copper = math.floor(copper + 0.5)
  if isShort and copper < 0 then
    return "-" .. Item.MoneyColumns(-copper, true)
  end

  copper = math.max(copper, 0)
  local gold = math.floor(copper / COPPER_PER_GOLD)
  local silver = math.floor(copper / COPPER_PER_SILVER) % 100
  local copperLeft = copper % COPPER_PER_SILVER
  local withIcons = GetMoneyString ~= nil -- (where the game draws coins; plain letters where it can't)
  local goldMark = withIcons and COIN_ICONS.gold or "g"
  local silverMark = withIcons and COIN_ICONS.silver or "s"
  local copperMark = withIcons and COIN_ICONS.copper or "c"
  if isShort and gold == 0 then
    if silver == 0 then
      return copperLeft .. copperMark
    end

    return ("%d%s %02d%s"):format(silver, silverMark, copperLeft, copperMark)
  end

  local text = ("%02d%s %02d%s"):format(silver, silverMark, copperLeft, copperMark)
  if gold == 0 then
    return text
  end

  local goldText = BreakUpLargeNumbers and BreakUpLargeNumbers(gold) or tostring(gold)
  return goldText .. goldMark .. " " .. text
end

-- Copper as plain text, "1g 2s 3c": the fallback wherever the game's own money text isn't there
---@param copper number
---@return string
function Item.PlainMoney(copper)
  copper = math.floor(copper + 0.5)
  local gold = math.floor(copper / COPPER_PER_GOLD)
  local silver = math.floor(copper / COPPER_PER_SILVER) % 100
  local copperLeft = copper % COPPER_PER_SILVER
  if gold > 0 then
    return ("%dg %ds %dc"):format(gold, silver, copperLeft)
  end

  if silver > 0 then
    return ("%ds %dc"):format(silver, copperLeft)
  end

  return ("%dc"):format(copperLeft)
end

-- Icon for an item ID, link or "i:123" item string
---@param item number|string
---@return number|string|nil icon a texture the game can show
function Item.Icon(item)
  -- (only an item string becomes its ID: a link goes to the game as it is, which knows that copy's own look)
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

-- The link of the item on the cursor (picked up from a bag, held for a drop), or nil when it holds no item
---@return string|nil
function Item.CursorLink()
  if not GetCursorInfo then
    return nil
  end

  -- (for an item the game gives: "item", its ID, its link)
  local kind, _, link = GetCursorInfo()
  return kind == "item" and type(link) == "string" and link or nil
end

--- Puts what's on the cursor back where it came from (an item goes back to its bag slot)
function Item.ClearCursor()
  if ClearCursor then
    ClearCursor()
  end
end

--- Check if a tooltip's kind (item, spell, unit) can be read: the game can keep a buff's secret in a fight
local function IsKindReadable(tooltip)
  local data = Core.Readable(tooltip:GetPrimaryTooltipData())
  return data ~= nil and Core.Readable(data.type) ~= nil
end

-- The link of the item a tooltip is showing, or nil
---@param tooltip GameTooltip
---@return string|nil
function Item.TooltipLink(tooltip)
  -- (both calls give the item's name first, then its link)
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

-- How the game filled a tooltip: { getterName = the game function that filled it ("GetBagItem" for a bag
-- slot, "GetInboxItem" for mail), getterArgs = what it was called with }, or nil when the client doesn't say
---@param tooltip GameTooltip
---@return { getterName: string|nil, getterArgs: table|nil }|nil
function Item.TooltipSource(tooltip)
  local info = tooltip.processingInfo
  if type(info) ~= "table" and tooltip.GetPrimaryTooltipInfo then
    info = tooltip:GetPrimaryTooltipInfo()
  end
  return type(info) == "table" and info or nil
end

-- Where the copy an item tooltip shows is (the game's ItemLocation, found through the item's GUID: a bag or bank slot,
-- or worn), or nil
local function TooltipLocation(data)
  if type(data) == "table" and data.guid and C_Item and C_Item.GetItemLocation then
    return C_Item.GetItemLocation(data.guid)
  end
end

-- The bag or bank slot an item tooltip's data points at (its ItemLocation), or nil when the item isn't in one
---@param data table|nil what the game hands an item tooltip's hooks
---@return table|nil location
function Item.TooltipBagLocation(data)
  local location = TooltipLocation(data)
  if location and location.IsBagAndSlot and location:IsBagAndSlot() then
    return location
  end
end

-- Whether the copy an item tooltip shows is one you're wearing: your gear, or a bag in a bag slot
---@param data table|nil what the game hands an item tooltip's hooks
---@return boolean
function Item.TooltipIsWorn(data)
  local location = TooltipLocation(data)
  return location and location.IsEquipmentSlot and location:IsEquipmentSlot() and true or false
end

-- Whether the item an item tooltip shows is a soulbound copy in a bag or bank slot, or one you wear; false anywhere
-- else, or when the game can't say
---@param data table|nil what the game hands an item tooltip's hooks
---@return boolean
function Item.TooltipIsBound(data)
  local location = TooltipLocation(data)
  local isInBag = location and location.IsBagAndSlot and location:IsBagAndSlot()
  if not (isInBag or Item.TooltipIsWorn(data)) then
    return false
  end

  if C_Item and C_Item.IsBound then
    return C_Item.IsBound(location) and true or false
  end

  if not (isInBag and location.GetBagAndSlot and C_Container) then
    return false
  end

  local bag, slot = location:GetBagAndSlot()
  local info = C_Container.GetContainerItemInfo(bag, slot)
  return info and info.isBound and true or false
end

--- Read the game's own sell price for the copy an item tooltip shows, or nil when it shows none
---@param data table|nil what the game hands an item tooltip's hooks
---@return number|nil copper
function Item.TooltipSellPrice(data)
  local lineTypes = Enum and Enum.TooltipDataLineType
  if not (lineTypes and type(data) == "table" and type(data.lines) == "table") then
    return nil
  end

  for _, line in ipairs(data.lines) do
    if Core.Readable(line.type) == lineTypes.SellPrice then
      return tonumber((Core.Readable(line.price)))
    end
  end
end

-- Whether this character can disenchant (knows Enchanting's Disenchant spell). Asked each time, so learning
-- Enchanting counts right away. true when the client can't say (then nothing changes because of it).
local DISENCHANT_SPELL = 13262
---@return boolean
function Item.CanDisenchant()
  if IsPlayerSpell then
    return IsPlayerSpell(DISENCHANT_SPELL) and true or false
  end

  if IsSpellKnown then
    return IsSpellKnown(DISENCHANT_SPELL) and true or false
  end

  return true
end

-- Whether a soulbound item that TSM says to disenchant should be vendored here instead: it can't be mailed to a
-- disenchanter, so on a character without Enchanting selling is what's left. One rule for RT Bags (it
-- goes in Vendor), RT Tooltip and RT Group Picker (they say Vendor Item).
---@param isBound boolean
---@return boolean
function Item.VendorInsteadOfDisenchant(isBound)
  return isBound == true and not Item.CanDisenchant()
end

-- Whether an item can be disenchanted at all: weapons and armor, uncommon (green) or better. TSM's "destroy"
-- price counts every way to destroy an item, transforming too, so an enchanting mat that turns into three
-- lesser ones gets a disenchant value and a DE flag it can't use. Unknown (the game hasn't loaded it) counts
-- as yes, so nothing changes until it can tell.
local MIN_DISENCHANT_QUALITY = 2 -- Enum.ItemQuality.Uncommon
local QUALITY_RETURN = 3 -- GetItemInfo's quality return
---@param item string|number an item string ("i:123..."), link or ID
---@return boolean
function Item.CanBeDisenchanted(item)
  local itemID = Item.ItemID(item)
  local classID = itemID and Item.ClassID(itemID)
  if classID == nil then
    return true
  end

  if classID ~= CLASS.weapon and classID ~= CLASS.armor then
    return false
  end

  local quality = C_Item.GetItemQualityByID and C_Item.GetItemQualityByID(itemID)
  if quality == nil and GetItemInfo then
    quality = select(QUALITY_RETURN, GetItemInfo(itemID))
  end

  return quality == nil or quality >= MIN_DISENCHANT_QUALITY
end

-- A real Blizzard item link. TSM_API.GetItemLink hand-builds links ("|Hitem:123|h"),
-- which look fine in UI but the chat server silently drops messages containing them.
-- Returns link, name; or nil, nil, true while the client is still loading the item.
---@param itemString string
---@return string|nil link, string|nil name, boolean|nil loading
function Item.ChatLink(itemString)
  local itemID = Item.ItemID(itemString)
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

-- Text you'd actually see in chat: link codes stripped, "[Black Pearl]x1"
---@param text string
---@return string
function Item.VisibleText(text)
  -- color codes (hex, item-quality and named), then links, color resets and inline icons
  text = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|cnIQ%d:", ""):gsub("|cn[^:|]*:", "")
  text = text:gsub("|H.-|h", ""):gsub("|h", ""):gsub("|r", ""):gsub("|A.-|a", "")
  return text
end

-- Limits from the real chat box, so a message is exactly what you could type yourself.
-- Modern clients cap the *visible* text at 255 and allow more raw bytes for links.
---@return number visible, number raw
function Item.ChatLimits()
  local editBox = (DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.editBox) or ChatFrame1EditBox
  local visible, raw = DEFAULT_CHAT_LIMIT, DEFAULT_CHAT_LIMIT
  if editBox then
    local visibleLimit = editBox.GetVisibleTextByteLimit and editBox:GetVisibleTextByteLimit()
    local maxLetters = editBox.GetMaxLetters and editBox:GetMaxLetters()
    if visibleLimit and visibleLimit > 0 then
      visible = visibleLimit
      local maxBytes = editBox.GetMaxBytes and editBox:GetMaxBytes()
      raw = (maxBytes and maxBytes > 0 and maxBytes - 1)
        or (maxLetters and maxLetters > 0 and maxLetters)
        or LINK_CHAT_LIMIT
    elseif maxLetters and maxLetters > 0 then
      visible, raw = maxLetters, maxLetters
    end
  end

  return visible, raw
end

-- ============================================================================
-- Equipment sets (the character panel's Equipment Manager): an item in one counts as Equipment everywhere in
-- the Suite, whether or not it's in a TSM group (the bags, the RT Group Picker, RT Mail, the Suggest).
-- ============================================================================

-- What a set's item locations hold besides real places (-1 = an empty slot, 0 = a slot the set ignores, 1 =
-- a slot the set leaves alone)
local NOT_AN_ITEM = { [-1] = true, [0] = true, [1] = true }
local setItemIDs -- { [item ID] = true } for every item in a set, worked out once until the sets change

-- The bag slots holding an item from one of your equipment sets (in your bags, not the bank or worn):
-- { [bag] = { [slot] = true } }
---@return table<number, table<number, boolean>>
function Item.EquipmentSetSlots()
  local setSlots = {}
  local equipmentSets = C_EquipmentSet
  if not (equipmentSets and equipmentSets.GetEquipmentSetIDs and equipmentSets.GetItemLocations) then
    return setSlots
  end

  for _, setID in ipairs(equipmentSets.GetEquipmentSetIDs() or {}) do
    for _, location in pairs(equipmentSets.GetItemLocations(setID) or {}) do
      if type(location) == "number" and not NOT_AN_ITEM[location] then
        -- The game packs where the item is into that one number; its own helpers unpack it
        local inBags, slot, bag
        if EquipmentManager_GetLocationData then
          local where = EquipmentManager_GetLocationData(location)
          if type(where) == "table" then
            inBags, slot, bag = where.isBags, where.slot, where.bag
          end
        elseif EquipmentManager_UnpackLocation then
          local _, _, isInBags, _, itsSlot, itsBag = EquipmentManager_UnpackLocation(location)
          inBags, slot, bag = isInBags, itsSlot, itsBag -- (the returns: player, bank, bags, void storage, slot, bag)
        end

        if inBags and bag and slot then
          setSlots[bag] = setSlots[bag] or {}
          setSlots[bag][slot] = true
        end
      end
    end
  end

  return setSlots
end

-- Whether an item (its ID) is in one of your equipment sets. By item, not by bag slot: where only the slot
-- will do (two of the same ring, one in a set), use Item.EquipmentSetSlots.
---@param itemID number|nil
---@return boolean
function Item.IsInEquipmentSet(itemID)
  itemID = tonumber(itemID)
  if not itemID then
    return false
  end

  if not setItemIDs then
    setItemIDs = {}
    local equipmentSets = C_EquipmentSet
    if equipmentSets and equipmentSets.GetEquipmentSetIDs and equipmentSets.GetItemIDs then
      for _, setID in ipairs(equipmentSets.GetEquipmentSetIDs() or {}) do
        for _, id in pairs(equipmentSets.GetItemIDs(setID) or {}) do
          if type(id) == "number" and id > 0 then
            setItemIDs[id] = true
          end
        end
      end
    end
  end

  return setItemIDs[itemID] == true
end

-- The game's item class (one of Item.CLASS) and subclass of an item (nil while the client hasn't loaded it)
---@param item string|number a link, an item ID or an item's name
---@return number|nil classID, number|nil subclassID
function Item.ClassID(item)
  if not (C_Item and C_Item.GetItemInfoInstant) then
    return nil
  end
  local _, _, _, _, _, classID, subclassID = C_Item.GetItemInfoInstant(item) -- (its 6th and 7th returns)
  return classID, subclassID
end

-- Whether an item is a quest item: class Quest, or the game's own container quest flag for that slot (some quest
-- items sit in another class). classID = Item.ClassID(link), passed in so a scan asks the game once per item.
-- questInfo = the slot's quest facts the caller has already read (Core.Bags.SlotAt's `quest`; false = it has none),
-- so the slot isn't asked twice.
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
    return questInfo ~= false and (questInfo.isQuestItem or questInfo.questID) and true or false
  end

  if bag and slot and C_Container and C_Container.GetContainerItemQuestInfo then
    local questInfo = C_Container.GetContainerItemQuestInfo(bag, slot)
    return type(questInfo) == "table" and (questInfo.isQuestItem or questInfo.questID) and true or false
  end

  return false
end

-- Whether an item is a key: class Key, or anything in the keyring
---@param bag number|nil
---@param classID number|nil
---@return boolean
function Item.IsKey(bag, classID)
  if classID == CLASS.key then
    return true
  end
  return Enum ~= nil and Enum.BagIndex ~= nil and Enum.BagIndex.Keyring ~= nil and bag == Enum.BagIndex.Keyring
end

local QUALITY_POOR = 0 -- Enum.ItemQuality.Poor: a grey item
-- The equip slots that mean "can't be worn": the game gives "" or this one for a potion or an herb
local NO_EQUIP_SLOT = { [""] = true, INVTYPE_NON_EQUIP_IGNORE = true }

-- Whether an item can be worn: it has an equip slot (weapon, armor, ring, trinket, a bag...). An item the game hasn't
-- described yet counts as wearable (no refusing on a guess).
---@param itemString string|nil
---@return boolean
function Item.IsWearable(itemString)
  local info = Item.Info(itemString)
  if not info or info.equipLoc == nil then
    return true
  end
  return not NO_EQUIP_SLOT[info.equipLoc]
end

-- Whether an item is junk (the rtjunk flag): quality Poor (grey) only. quality = what the bag slot already says,
-- when the caller has it (a scan; -1 or nil = not known); else the game's item info (nil while the game hasn't
-- loaded it: not junk yet).
---@param itemString string|nil
---@param quality number|nil
---@return boolean
function Item.IsJunk(itemString, quality)
  if quality == nil or quality < 0 then
    local info = Item.Info(itemString)
    quality = info and info.quality
  end
  return quality == QUALITY_POOR
end

-- What the game says about one copy of an item: the `facts` Core.Suggest.For, Core.FileSystem.Stat and
-- Core.MailTargets.For take. The one place the game is asked for them, so every window starts from the same
-- facts: { itemID, classID, subclassID, isBound, inSet (in one of your equipment sets), isWorn (you're wearing
-- this copy, or it's a bag in one of the bank's bag slots), isQuest, isKey, quality (the slot's, nil without one) }.
-- bag, slot = where the copy sits, when the caller knows (a bag scan, a bag item's tooltip). Some facts belong to
-- the slot, not the item: a spare of a ring that's in a set isn't in the set, and the game marks some quest items
-- only on their slot. Without a slot the answer is by the item alone.
-- isBound and setSlots are what the caller's scan has already read, so the game is asked once per scan, not once
-- per item. entry = the core's entry for that slot (Core.Bags.SlotAt; a bag copy is asked only through
-- Core.Bags.FactsOf, which hands it over): the slot's own answers win (game data first), its item ID (a caged pet's
-- slot says Pet Cage, its link names the species), its quality (facts.quality: a grey item the game hasn't loaded yet
-- is junk at once) and its quest facts (read once, with the slot).
---@param link string the copy's link
---@param bag number|nil
---@param slot number|nil
---@param isBound boolean|nil whether this copy is soulbound
---@param setSlots table<number, table<number, boolean>>|nil Item.EquipmentSetSlots(), when the caller has it
---@param entry table|nil Core.Bags.SlotAt's entry for bag, slot
---@param isWorn boolean|nil whether this copy is in use (Item.TooltipIsWorn; Core.Bags.FactsOf for the bank's bags)
---@return table facts
function Item.SlotFacts(link, bag, slot, isBound, setSlots, entry, isWorn)
  local itemID = entry and entry.itemID or Item.ItemID(link)
  local classID, subclassID = Item.ClassID(link)
  local inSet
  if bag and slot then
    setSlots = setSlots or Item.EquipmentSetSlots()
    inSet = setSlots[bag] ~= nil and setSlots[bag][slot] == true
  else
    inSet = Item.IsInEquipmentSet(itemID)
  end

  local questInfo = nil
  if entry then
    questInfo = entry.quest or false
  end

  return {
    itemID = itemID,
    classID = classID,
    subclassID = subclassID,
    isBound = isBound and true or false,
    inSet = inSet,
    isWorn = isWorn and true or false,
    isQuest = Item.IsQuestItem(bag, slot, classID, questInfo),
    isKey = Item.IsKey(bag, classID),
    quality = entry and entry.quality or nil,
  }
end

-- (a set saved, changed or deleted: worked out again the next time it's asked)
Core.RegisterEvent(Item, "EQUIPMENT_SETS_CHANGED", function()
  setItemIDs = nil
end, "noting your equipment sets changed")
