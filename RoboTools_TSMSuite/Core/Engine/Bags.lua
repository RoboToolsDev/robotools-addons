--[[
  The bags: which containers there are (bags, keyring, bank), what each one takes, and what sits in each slot, as the
  game says it. This is the one place that walks the bag slots. Every window redraws from one Bags.OnChanged, so a bag
  change is one walk however many windows are open.
]]

local _, ns = ...
local Core = ns.Core
local Item = Core.Item

local Bags = {}
Core.Bags = Bags

local CLASS = Item.CLASS -- the game's item classes
local PLAIN_BAG_SUBCLASS = 0 -- a Container that takes anything. Its other subclasses are soul, herb, ... bags
local MAX_BANK_TABS = 9 -- the game's bank tab containers are CharacterBankTab_1 .. _9
-- For old clients without the game's constants: the bank's container ID, its bag slots, and the bags you carry
local OLD_BANK_CONTAINER, OLD_BANK_BAG_SLOTS, OLD_BAG_SLOTS = -1, 7, 4
-- A special bag whose family the game won't say. Below 0, so RT Bags' Tidy fits nothing in it (bit.band could)
Bags.UNKNOWN_FAMILY = -1
--[[
  What changes an entry's facts without a bag change: a bag put on or off, the equipment sets (a set's saved places move
  when gear is put on or taken off, maybe after the bags' own update), quests. No window is told: they read the new
  facts at their next redraw
]]
local FACT_EVENTS = {
  "BAG_CONTAINER_UPDATE",
  "EQUIPMENT_SETS_CHANGED",
  "PLAYER_EQUIPMENT_CHANGED",
  "PLAYER_ENTERING_WORLD",
  "QUEST_ACCEPTED",
  "QUEST_REMOVED",
  "QUEST_TURNED_IN",
}

--- Which containers

--- Find the keyring's container, nil where the client has none
local function FindKeyringID()
  return Enum and Enum.BagIndex and Enum.BagIndex.Keyring
end

--- List every bag you carry: backpack, bags, reagent bag, and the keyring where the client has one
---@return number[]
function Bags.GetBagIDs()
  local ids = {}
  for bag = 0, Item.GetLastBag() do ids[#ids + 1] = bag end
  local keyringID = FindKeyringID()
  if keyringID then
    ids[#ids + 1] = keyringID
  end

  return ids
end

--- List every bank container: WoW Forever's bank tabs, or the old bank and its bags where a client has no tabs
---@return number[]
function Bags.GetBankIDs()
  local ids, bagIndex = {}, Enum and Enum.BagIndex
  if bagIndex and bagIndex.CharacterBankTab_1 then
    for tab = 1, MAX_BANK_TABS do
      local id = bagIndex["CharacterBankTab_" .. tab]
      if id then
        ids[#ids + 1] = id
      end
    end

    return ids
  end

  ids[1] = BANK_CONTAINER or OLD_BANK_CONTAINER
  for bankBag = 1, NUM_BANKBAGSLOTS or OLD_BANK_BAG_SLOTS do
    ids[#ids + 1] = (NUM_BAG_SLOTS or OLD_BAG_SLOTS) + bankBag
  end

  return ids
end

--- Check whether a bag is the reagent bag, which sits after the normal bags
---@param bag number
---@return boolean
function Bags.IsReagentBag(bag)
  local lastBag = Item.GetLastBag()
  return bag <= lastBag and bag > lastBag - Item.CountReagentBags()
end

---@param bag number
---@return boolean
function Bags.IsKeyring(bag)
  local keyringID = FindKeyringID()
  return keyringID ~= nil and bag == keyringID
end

--- Count a container's slots, 0 for one the game doesn't know or an empty bank tab
---@param bag number
---@return number
function Bags.CountSlots(bag)
  local getSlotCount = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
  return getSlotCount and getSlotCount(bag) or 0
end

--- What a container takes

--- Check whether this client's bank tabs are bag slots: on WoW Forever a tab you buy holds a bag
---@return boolean
function Bags.AreBankTabsBags()
  if not (C_Bank and Enum and Enum.BagIndex and Enum.BagIndex.Characterbanktab) then
    return false
  end

  if C_Bank.ShouldUsePlayerBagsInBank then
    return C_Bank.ShouldUsePlayerBagsInBank() and true or false
  end

  -- WoW Forever 1.60.2 drops the call, and its bank always uses the bag slots
  return Core.IsForever()
end

--- Find the container the bank's bags sit in as items, tab N's bag in its slot N. nil where bank tabs aren't bag slots
---@return number|nil
function Bags.FindBankBagContainer()
  return Bags.AreBankTabsBags() and Enum.BagIndex.Characterbanktab or nil
end

--- Find which bank tab a container is, where the bank's bags sit in it as items
local function FindBankTab(bag)
  local bagIndex = Enum and Enum.BagIndex
  if not (bagIndex and bagIndex.Characterbanktab) then
    return nil
  end

  for tab = 1, MAX_BANK_TABS do
    if bagIndex["CharacterBankTab_" .. tab] == bag then
      return tab
    end
  end

  return nil
end

--- Find the item ID of the bag that makes up a container, or nil for the backpack, the bank itself or an empty slot
---@param bag number
---@return number|nil
function Bags.FindBagItemID(bag)
  local bankTab = FindBankTab(bag)
  if bankTab then
    local slotInfo = C_Container.GetContainerItemInfo(Enum.BagIndex.Characterbanktab, bankTab)
    return slotInfo and slotInfo.itemID or nil
  end

  if bag < 1 or not (C_Container.ContainerIDToInventoryID and GetInventoryItemID) then
    return nil
  end

  local ok, inventorySlot = pcall(C_Container.ContainerIDToInventoryID, bag) -- it throws on a bag it doesn't know
  return ok and inventorySlot and GetInventoryItemID("player", inventorySlot) or nil
end

--- Get what a bag takes: 0 = anything, else its bag family, a bit per kind of special bag, or UNKNOWN_FAMILY
---@param bag number
---@return number
function Bags.GetBagFamily(bag)
  -- A 0 isn't always true (a warlock's soul bag read as normal on WoW Forever), so then the bag item is asked too
  if C_Container.GetContainerNumFreeSlots then
    local _, family = C_Container.GetContainerNumFreeSlots(bag)
    if type(family) == "number" and family ~= 0 then
      return family
    end
  end

  -- The bag item's ID, or else its name: both calls below take either
  local bagItem = Bags.FindBagItemID(bag)
  if not bagItem and bag > 0 and C_Container.GetBagName then
    bagItem = C_Container.GetBagName(bag)
  end

  if not (bagItem and C_Item) then
    return 0
  end

  -- An item that is a bag says the family of what it holds
  local family = Item.GetFamily(bagItem)
  if family and family ~= 0 then
    return family
  end

  local classID, subclassID = Item.GetClassID(bagItem)
  if classID == CLASS.quiver or (classID == CLASS.container and subclassID and subclassID ~= PLAIN_BAG_SUBCLASS) then
    return Bags.UNKNOWN_FAMILY
  end

  return 0
end

--- What sits in the slots

--- Find the game's quest facts for a slot, nil where it has none or can't say
local function FindSlotQuest(bag, slot)
  if C_Container and C_Container.GetContainerItemQuestInfo then
    local questFacts = C_Container.GetContainerItemQuestInfo(bag, slot)
    return type(questFacts) == "table" and questFacts or nil
  end

  if GetContainerItemQuestInfo then
    local isQuestItem, questID, isActive = GetContainerItemQuestInfo(bag, slot)
    return { isQuestItem = isQuestItem, questID = questID, isActive = isActive }
  end

  return nil
end

--- Read one occupied slot as the game says it, or nil for an empty one. No group, price or Suggest: those change alone
---@param bag number
---@param slot number
---@return table|nil
function Bags.FindSlot(bag, slot)
  local link, itemID, count, quality, isBound, isLocked, icon, isReadable, hasNoValue

  if C_Container and C_Container.GetContainerItemInfo then
    local slotInfo = C_Container.GetContainerItemInfo(bag, slot)
    if not slotInfo then
      return nil
    end

    link, itemID, count, quality = slotInfo.hyperlink, slotInfo.itemID, slotInfo.stackCount, slotInfo.quality
    isBound, isLocked = slotInfo.isBound, slotInfo.isLocked
    icon, isReadable, hasNoValue = slotInfo.iconFileID, slotInfo.isReadable, slotInfo.hasNoValue
  elseif GetContainerItemInfo then
    local _
    icon, count, isLocked, quality, isReadable, _, link, _, hasNoValue, itemID, isBound =
      GetContainerItemInfo(bag, slot)
  end

  if not link then
    return nil
  end

  return {
    bag = bag,
    slot = slot,
    link = link,
    itemID = itemID, -- the slot's own, nil where the game doesn't say
    count = count or 1,
    quality = quality, -- nil where the game doesn't say
    isBound = isBound and true or false,
    isLocked = isLocked and true or false,
    isKeyring = Bags.IsKeyring(bag),
    isReagentBag = Bags.IsReagentBag(bag),
    icon = icon,
    isReadable = isReadable,
    hasNoValue = hasNoValue, -- it sells for nothing
    quest = FindSlotQuest(bag, slot),
  }
end

--- Asking about a copy: the one way

--- Get what the game says about the copy in a slot (Core.Item.GetSlotFacts), kept on the entry so it's asked once
---@param entry table Bags.FindSlot's or Bags.ReadSlots's entry
---@param setSlots table<number, table<number, boolean>>|nil
---@return table facts
function Bags.GetFacts(entry, setSlots)
  if not entry.facts then
    entry.facts = Item.GetSlotFacts(
      entry.link,
      entry.bag,
      entry.slot,
      entry.isBound,
      setSlots,
      entry,
      entry.bag == Bags.FindBankBagContainer() -- a bag in one of the bank's bag slots is in use, like one you wear
    )
  end

  return entry.facts
end

--[[
  Ask the Suggest for the copy in a slot. RT Mail doesn't come through here: it hands the same GetFacts to
  Core.FileSystem.GetItemRecord. Never keep the answer on the entry: it changes without a bag change (a group, a price,
  a lever). itemString = TSM's for the entry's link, nil when TSM has none, and then no flag says anything
]]
---@param entry table Bags.FindSlot's or Bags.ReadSlots's entry
---@param itemString string|nil
---@param setSlots table<number, table<number, boolean>>|nil
---@return table answer, table facts
function Bags.GetSuggest(entry, itemString, setSlots)
  local facts = Bags.GetFacts(entry, setSlots)
  return Core.Suggest.GetItemSuggest(itemString, facts), facts
end

--- The snapshot: the bags you carry, walked once per change

--[[
  What the bags you carry held at their last walk: snapshot[bag] = { size, entries, hasUnnamed }. A bag the game says
  changed is dirty and walked again at the next ask, alone. The bank isn't kept: only the bank window reads it
]]
local snapshot, dirtyBags, areAllDirty = {}, {}, true
local wasAnyBagNamed = false -- a BAG_UPDATE in this burst named its bag
local walkCount = 0 -- bag walks this session (/rts debug bags; the tests count them)
local changedListeners = Core.Listeners.NewList(Bags, "redrawing after your bags changed")

--- Have every bag walked again at the next ask, for a change the game doesn't place
local function MarkAllBagsDirty()
  areAllDirty = true
end

--- Read every slot of one bag from the game
local function WalkBag(bag, size)
  walkCount = walkCount + 1
  local entries, hasUnnamed = {}, false
  for slot = 1, size do
    local entry = Bags.FindSlot(bag, slot)
    if entry then
      entries[#entries + 1] = entry
      -- No name yet: the game hadn't loaded the item, as just after login. RT Bags sorts and searches by the name
      if entry.link:find("[]", 1, true) then
        hasUnnamed = true
      end
    end
  end

  return { size = size, entries = entries, hasUnnamed = hasUnnamed }
end

--- Check whether a container is one of the bank's
local function IsBankBag(bag)
  for _, bankBag in ipairs(Bags.GetBankIDs()) do
    if bankBag == bag then
      return true
    end
  end

  return false
end

-- The game names the bag whose slots changed
Core.RegisterEvent(Bags, "BAG_UPDATE", function(_, bag)
  if type(bag) ~= "number" then
    return MarkAllBagsDirty()
  end

  wasAnyBagNamed = true
  if snapshot[bag] then
    dirtyBags[bag] = true
    return
  end

  -- A bank bag is let be: the bank isn't kept. Any other bag we don't hold may be one just put on
  if not IsBankBag(bag) then
    MarkAllBagsDirty()
  end
end, "noting which bag changed")

-- The burst of bag updates is over: every window redraws once
Core.RegisterEvent(Bags, "BAG_UPDATE_DELAYED", function()
  -- Something changed, and the game didn't say where
  if not wasAnyBagNamed then
    MarkAllBagsDirty()
  end

  wasAnyBagNamed = false

  -- Whether every client names the keyring in BAG_UPDATE isn't known, so it's walked again with any change
  local keyringID = FindKeyringID()
  if keyringID then
    dirtyBags[keyringID] = true
  end

  changedListeners.Tell()
end, "updating your bags")

-- An item was picked up, put in a mail or a trade, or let go. No slot means it's one you wear
Core.RegisterEvent(Bags, "ITEM_LOCK_CHANGED", function(_, bag, slot)
  if bag and slot and snapshot[bag] then
    dirtyBags[bag] = true
  end
end, "noting an item locked or unlocked")

for _, event in ipairs(FACT_EVENTS) do
  -- Asked first where the game can say: a client that doesn't have an event refuses it outright
  if not (C_EventUtils and C_EventUtils.IsEventValid) or C_EventUtils.IsEventValid(event) then
    Core.RegisterEvent(Bags, event, MarkAllBagsDirty, "noting your bags need reading again")
  end
end

--- Run callback() once per change to the bags you carry, after the snapshot knows which bags to walk again
---@param callback fun()
function Bags.OnChanged(callback)
  changedListeners.Add(callback)
end

--- Count the bag walks this session, one per bag read from the game and not per ask
---@return number
function Bags.GetWalkCount()
  return walkCount
end

--- Get what a carried bag holds from the snapshot, walking it again first when that may have changed
local function GetCarriedWalk(bag, size, isFresh)
  local walk = snapshot[bag]
  -- A new size means a swapped bag, even if the game didn't say so. One with an unnamed item is read again each time
  if isFresh or areAllDirty or dirtyBags[bag] or not walk or walk.size ~= size or walk.hasUnnamed then
    walk = WalkBag(bag, size)
    snapshot[bag] = walk
  end

  return walk
end

--- Take the bags no longer carried out of the snapshot
local function RemoveUncarriedBags(carriedBags)
  local isCarried = {}
  for _, carriedBag in ipairs(carriedBags) do
    isCarried[carriedBag.id] = true
  end

  for bag in pairs(snapshot) do
    if not isCarried[bag] then
      snapshot[bag] = nil
    end
  end
end

--[[
  Read every slot of the bags you carry ("bags", the reagent bag and the keyring included) or of the bank ("bank"), in
  bag order. The lists are the caller's, but the entries are shared by every window: read them, never change them
  bags = { { id, size, isKeyring, isReagentBag } }, entries = Bags.FindSlot's, slots = how many slots there are
  isFresh = walk every bag now, for what acts on what is there this moment (the bag sort, RT Mail's Send)
]]
---@param place "bags"|"bank"
---@param isFresh boolean|nil
---@return table
function Bags.ReadSlots(place, isFresh)
  local isBank = place == "bank"
  local bagIDs
  if isBank then
    bagIDs = Bags.GetBankIDs()
  else
    bagIDs = Bags.GetBagIDs()
  end

  local result = { bags = {}, entries = {}, slots = 0 }
  for _, bag in ipairs(bagIDs) do
    local size = Bags.CountSlots(bag)
    result.bags[#result.bags + 1] = {
      id = bag,
      size = size,
      isKeyring = not isBank and Bags.IsKeyring(bag),
      isReagentBag = not isBank and Bags.IsReagentBag(bag),
    }
    result.slots = result.slots + size

    local walk
    if isBank then
      walk = WalkBag(bag, size)
    else
      walk = GetCarriedWalk(bag, size, isFresh)
    end

    for _, entry in ipairs(walk.entries) do
      result.entries[#result.entries + 1] = entry
    end
  end

  if not isBank then
    areAllDirty, dirtyBags = false, {}
    RemoveUncarriedBags(result.bags)
  end

  return result
end
