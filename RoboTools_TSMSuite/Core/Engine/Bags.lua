-- RoboToolsCore, back end: the bags, as Core.Bags. The one place that walks the bag slots: which
-- containers there are (bags, keyring, bank), what each one takes, and what sits in each slot, as the game says it.
-- An entry holds game facts only: no group, no price, no Suggest (they change without a bag change). A bag copy's
-- Suggest is asked one way, Bags.SuggestOf, over the entry's facts (Bags.FactsOf). The bags you carry are kept as a
-- snapshot, walked again only where they changed, and every window redraws from one Bags.OnChanged, so a bag change
-- is one walk however many windows are open.

local _, ns = ...
local Core = ns.Core
local Item = Core.Item

local Bags = {}
Core.Bags = Bags

local CLASS = Item.CLASS -- the game's item classes
local PLAIN_BAG_SUBCLASS = 0 -- a Container that takes anything; its other subclasses are soul, herb, ... bags
local MAX_BANK_TABS = 9 -- the game's bank tab containers are CharacterBankTab_1 .. _9
-- Old clients, where the game's own constants aren't there: the bank's container ID, its bag slots, and the
-- bags you carry
local OLD_BANK_CONTAINER, OLD_BANK_BAG_SLOTS, OLD_BAG_SLOTS = -1, 7, 4

-- ============================================================================
-- Which containers
-- ============================================================================

-- Every bag you carry: backpack, bags, reagent bag, keyring (where the client has them)
---@return number[]
function Bags.BagIDs()
  local ids = {}
  for bag = 0, Item.LastBag() do ids[#ids + 1] = bag end
  if Enum and Enum.BagIndex and Enum.BagIndex.Keyring then ids[#ids + 1] = Enum.BagIndex.Keyring end
  return ids
end

-- Every bank container: WoW Forever's bank tabs (CharacterBankTab_1..9, retail style; no warband bank),
-- or the old bank + bank bags where a client doesn't have tabs
---@return number[]
function Bags.BankIDs()
  local ids, bagIndex = {}, Enum and Enum.BagIndex
  if bagIndex and bagIndex.CharacterBankTab_1 then
    for tab = 1, MAX_BANK_TABS do
      local id = bagIndex["CharacterBankTab_" .. tab]
      if id then ids[#ids + 1] = id end
    end
    return ids
  end
  ids[1] = BANK_CONTAINER or OLD_BANK_CONTAINER
  for bankBag = 1, NUM_BANKBAGSLOTS or OLD_BANK_BAG_SLOTS do
    ids[#ids + 1] = (NUM_BAG_SLOTS or OLD_BAG_SLOTS) + bankBag
  end
  return ids
end

-- The reagent bag sits after the normal bags (the last bag ID, where the client has one)
---@param bag number
---@return boolean
function Bags.IsReagentBag(bag)
  local lastBag = Item.LastBag()
  return bag <= lastBag and bag > lastBag - Item.ReagentBagCount()
end

---@param bag number
---@return boolean
function Bags.IsKeyring(bag)
  return Enum and Enum.BagIndex and bag == Enum.BagIndex.Keyring or false
end

-- How many slots a container has (0 for one the game doesn't know, or an empty bank tab)
---@param bag number
---@return number
function Bags.SlotCount(bag)
  local numSlots = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
  return numSlots and numSlots(bag) or 0
end

-- ============================================================================
-- What a container takes
-- ============================================================================

-- Whether this client's bank tabs are bag slots (WoW Forever: a tab you buy holds a bag). The game says so while it
-- still has the call; WoW Forever 1.60.2 drops it (its own bank code there always uses the bag slots), so a missing
-- call on WoW Forever means yes.
---@return boolean
function Bags.BankTabsAreBags()
  if not (C_Bank and Enum and Enum.BagIndex and Enum.BagIndex.Characterbanktab) then return false end
  if C_Bank.ShouldUsePlayerBagsInBank then return C_Bank.ShouldUsePlayerBagsInBank() and true or false end
  return Core.IsForever()
end

-- The container the bank's bags sit in as items, the bag of tab N in its slot N (nil where bank tabs aren't bag slots)
---@return number|nil
function Bags.BankBagContainer()
  return Bags.BankTabsAreBags() and Enum.BagIndex.Characterbanktab or nil
end

-- The item ID of the bag that makes up a container (nil for the backpack, the bank itself, an empty slot).
-- A bag you carry sits in an inventory slot of its own; a bank tab's bag is an item in the bank's bag
-- container, tab N's in slot N.
---@param bag number
---@return number|nil
function Bags.BagItemID(bag)
  local bagIndex = Enum and Enum.BagIndex
  if bagIndex and bagIndex.Characterbanktab then
    for tab = 1, MAX_BANK_TABS do
      if bagIndex["CharacterBankTab_" .. tab] == bag then
        local info = C_Container.GetContainerItemInfo(bagIndex.Characterbanktab, tab)
        return info and info.itemID or nil
      end
    end
  end
  if bag < 1 or not (C_Container.ContainerIDToInventoryID and GetInventoryItemID) then return nil end
  local ok, inventorySlot = pcall(C_Container.ContainerIDToInventoryID, bag) -- (it throws on a bag it doesn't know)
  return ok and inventorySlot and GetInventoryItemID("player", inventorySlot) or nil
end

-- What a bag takes: 0 = anything (a normal bag), else its bag family (a bit per kind of special bag: soul
-- shards, arrows, bullets, herbs, ...), or Bags.UNKNOWN_FAMILY for a special bag whose family the game won't
-- say (nothing is ever put in that one). The game's free-slots call says it, but not on every client for every
-- bag (a warlock's soul bag read as normal on WoW Forever, robotools-addons#4), so the bag item is asked too.
Bags.UNKNOWN_FAMILY = -1 -- (shares no bit with any item's family: nothing fits it)
---@param bag number
---@return number
function Bags.BagFamily(bag)
  if C_Container.GetContainerNumFreeSlots then
    local _, family = C_Container.GetContainerNumFreeSlots(bag)
    if type(family) == "number" and family ~= 0 then return family end
  end
  -- (the bag item's ID, or else its name: both calls below take either)
  local bagItem = Bags.BagItemID(bag) or (bag > 0 and C_Container.GetBagName and C_Container.GetBagName(bag)) or nil
  if not (bagItem and C_Item) then return 0 end
  -- (an item that is a bag reports the family of what it holds)
  local family = Item.Family(bagItem)
  if family and family ~= 0 then return family end
  local classID, subclassID = Item.ClassID(bagItem)
  if classID == CLASS.quiver or (classID == CLASS.container and subclassID and subclassID ~= PLAIN_BAG_SUBCLASS) then
    return Bags.UNKNOWN_FAMILY
  end
  return 0
end

-- ============================================================================
-- What sits in the slots
-- ============================================================================

-- The game's quest facts for a slot ({ isQuestItem, questID, isActive }), nil where it has none or can't say
local function QuestAt(bag, slot)
  if C_Container and C_Container.GetContainerItemQuestInfo then
    local questInfo = C_Container.GetContainerItemQuestInfo(bag, slot)
    return type(questInfo) == "table" and questInfo or nil
  end
  if GetContainerItemQuestInfo then
    local isQuestItem, questID, isActive = GetContainerItemQuestInfo(bag, slot)
    return { isQuestItem = isQuestItem, questID = questID, isActive = isActive }
  end
  return nil
end

-- One occupied slot, as the game says it: { bag, slot, link, itemID (the slot's own, nil where the game doesn't say),
-- count, quality (nil where the game doesn't say), isBound, isLocked, isKeyring, isReagentBag, and for drawing it:
-- icon, isReadable, hasNoValue (sells for nothing), quest (the game's quest facts, nil where it has none) }. nil for
-- an empty slot. Old clients without C_Container read the old globals (their returns, in order).
---@param bag number
---@param slot number
---@return table|nil
function Bags.SlotAt(bag, slot)
  local link, itemID, count, quality, isBound, isLocked, icon, isReadable, hasNoValue
  if C_Container and C_Container.GetContainerItemInfo then
    local info = C_Container.GetContainerItemInfo(bag, slot)
    if not info then return nil end
    link, itemID, count, quality = info.hyperlink, info.itemID, info.stackCount, info.quality
    isBound, isLocked = info.isBound, info.isLocked
    icon, isReadable, hasNoValue = info.iconFileID, info.isReadable, info.hasNoValue
  elseif GetContainerItemInfo then
    local _
    icon, count, isLocked, quality, isReadable, _, link, _, hasNoValue, itemID, isBound =
      GetContainerItemInfo(bag, slot)
  end
  if not link then return nil end
  return { bag = bag, slot = slot, link = link, itemID = itemID, count = count or 1, quality = quality,
    isBound = isBound and true or false, isLocked = isLocked and true or false,
    isKeyring = Bags.IsKeyring(bag), isReagentBag = Bags.IsReagentBag(bag),
    icon = icon, isReadable = isReadable, hasNoValue = hasNoValue, quest = QuestAt(bag, slot) }
end

-- ============================================================================
-- Asking about a copy: the one way
-- ============================================================================

-- What the game says about the copy in a slot, as the Suggest and the file system's record take it (Core.Item.SlotFacts
-- with the slot's own answers: its item ID, quality and quest facts win). Kept on the entry, so the game is asked
-- once per copy however many times a window asks. A bag in one of the bank's bag slots is in use like one you wear, so
-- it counts as worn. setSlots = Item.EquipmentSetSlots(), when the caller has it.
---@param entry table Bags.SlotAt's or Bags.Read's entry
---@param setSlots table<number, table<number, boolean>>|nil
---@return table facts
function Bags.FactsOf(entry, setSlots)
  if not entry.facts then
    entry.facts = Item.SlotFacts(entry.link, entry.bag, entry.slot, entry.isBound, setSlots, entry,
      entry.bag == Bags.BankBagContainer())
  end
  return entry.facts
end

-- The Suggest for the copy in a slot: the one way every window asks it for a bag copy, so the same copy gets the same
-- answer in RT Bags, RT Mail, RT Tooltip and the shape. Never stored on the entry: it changes without a bag change (a
-- group, a price, a lever). itemString = TSM's item string for the entry's link, as the caller made it (nil when TSM
-- has none: no flag says anything). Returns Core.Suggest.For's answer and the facts it was asked with.
---@param entry table Bags.SlotAt's or Bags.Read's entry
---@param itemString string|nil
---@param setSlots table<number, table<number, boolean>>|nil
---@return table answer, table facts
function Bags.SuggestOf(entry, itemString, setSlots)
  local facts = Bags.FactsOf(entry, setSlots)
  return Core.Suggest.For(itemString, facts), facts
end

-- ============================================================================
-- The snapshot: the bags you carry, walked once per change
-- ============================================================================

-- What the bags you carry held at their last walk: snapshot[bag] = { size, entries = { Bags.SlotAt's entry, ... } }.
-- A bag the game says changed is dirty and walked again at the next ask, alone; a change the game doesn't place
-- dirties every bag. The bank isn't kept: only the bank window reads it, so it is walked at each ask.
local snapshot, dirty, allDirty = {}, {}, true
local named = false -- a BAG_UPDATE in this burst named its bag
local walks = 0 -- bag walks this session (/rts debug bags; the tests count them)
local changed = Core.Listeners.New(Bags, "redrawing after your bags changed")

-- Every bag is walked again at the next ask (a change the game doesn't place: a bag put on or taken off, a quest
-- taken or handed in, an equipment set saved, the world loaded)
local function ForgetAll() allDirty = true end

local function WalkBag(bag, size)
  walks = walks + 1
  local entries, unnamed = {}, false
  for slot = 1, size do
    local entry = Bags.SlotAt(bag, slot)
    if entry then
      entries[#entries + 1] = entry
      -- (a link with no name yet: the game hadn't loaded the item, as just after login; RT Bags sorts and searches
      -- by the name)
      if entry.link:find("[]", 1, true) then unnamed = true end
    end
  end
  return { size = size, entries = entries, unnamed = unnamed }
end

-- A bag's slots changed (BAG_UPDATE names it). A bag the snapshot doesn't hold dirties them all (it may be one just
-- put on); a bank bag is let be (the bank isn't kept).
Core.RegisterEvent(Bags, "BAG_UPDATE", function(_, bag)
  if type(bag) ~= "number" then return ForgetAll() end
  named = true
  if snapshot[bag] then dirty[bag] = true return end
  for _, bankBag in ipairs(Bags.BankIDs()) do
    if bankBag == bag then return end
  end
  ForgetAll()
end, "noting which bag changed")
-- The burst is over: every window redraws once (Bags.OnChanged). A burst that named no bag dirties them all
-- (the game said something changed, not where). The keyring is walked again with any change: whether the game names
-- it in BAG_UPDATE on every client isn't known.
Core.RegisterEvent(Bags, "BAG_UPDATE_DELAYED", function()
  if not named then ForgetAll() end
  named = false
  local keyring = Enum and Enum.BagIndex and Enum.BagIndex.Keyring
  if keyring then dirty[keyring] = true end
  changed.Tell()
end, "updating your bags")
-- An item locked or unlocked (picked up, in a mail, in a trade): the entry says isLocked. No slot: an equipped item.
Core.RegisterEvent(Bags, "ITEM_LOCK_CHANGED", function(_, bag, slot)
  if bag and slot and snapshot[bag] then dirty[bag] = true end
end, "noting an item locked or unlocked")
-- What the entry's facts say without a bag change: a bag put on or off, the equipment sets (inSet: a set's saved
-- places move when gear is put on or taken off, maybe after the bags' own update), quests (quest).
-- No window is told: they read the new facts at their next redraw, as before the snapshot.
for _, event in ipairs({ "BAG_CONTAINER_UPDATE", "EQUIPMENT_SETS_CHANGED", "PLAYER_EQUIPMENT_CHANGED",
    "PLAYER_ENTERING_WORLD", "QUEST_ACCEPTED", "QUEST_REMOVED", "QUEST_TURNED_IN" }) do
  -- (a client that doesn't have an event refuses it outright: asked first where the game can say)
  if not (C_EventUtils and C_EventUtils.IsEventValid) or C_EventUtils.IsEventValid(event) then
    Core.RegisterEvent(Bags, event, ForgetAll, "noting your bags need reading again")
  end
end

-- Tell fn once per change to the bags you carry (the game's burst of bag updates is over), after the snapshot knows
-- which bags to walk again. Every window that shows the bags redraws from here, so a change is one walk.
---@param fn fun()
function Bags.OnChanged(fn)
  changed.Add(fn)
end

-- How many bag walks this session (one per bag read from the game, not per ask)
---@return number
function Bags.WalkCount()
  return walks
end

-- Every slot of the bags you carry ("bags": the reagent bag and the keyring included) or of the bank ("bank"), in bag
-- order: { bags = { { id, size, isKeyring, isReagentBag } }, entries = { Bags.SlotAt's entry for each occupied slot },
-- slots = how many slots there are }. The bags come from the snapshot (only the bags that changed are walked again);
-- fresh = true walks every bag now (the bag sort and RT Mail's Send, which act on what is there this moment). A caller
-- filters (the keyring, bound or locked stacks) and never walks the bags itself. The lists are the caller's; the
-- entries are shared by every window: read them, never change them (Bags.FactsOf keeps their facts on them).
---@param where "bags"|"bank"
---@param fresh boolean|nil
---@return table
function Bags.Read(where, fresh)
  local bank = where == "bank"
  local result = { bags = {}, entries = {}, slots = 0 }
  for _, bag in ipairs(bank and Bags.BankIDs() or Bags.BagIDs()) do
    local size = Bags.SlotCount(bag)
    result.bags[#result.bags + 1] = { id = bag, size = size, isKeyring = not bank and Bags.IsKeyring(bag),
      isReagentBag = not bank and Bags.IsReagentBag(bag) }
    result.slots = result.slots + size
    local held = not bank and snapshot[bag]
    -- (a bag whose size changed was swapped, even if the game didn't say so; one holding an item with no name yet is
    -- read again until the game has them all)
    if bank or fresh or allDirty or dirty[bag] or not held or held.size ~= size or held.unnamed then
      held = WalkBag(bag, size)
      if not bank then snapshot[bag] = held end
    end
    for _, entry in ipairs(held.entries) do result.entries[#result.entries + 1] = entry end
  end
  if not bank then
    allDirty, dirty = false, {}
    -- (a bag no longer carried leaves the snapshot)
    local carried = {}
    for _, bagInfo in ipairs(result.bags) do carried[bagInfo.id] = true end
    for bag in pairs(snapshot) do
      if not carried[bag] then snapshot[bag] = nil end
    end
  end
  return result
end
