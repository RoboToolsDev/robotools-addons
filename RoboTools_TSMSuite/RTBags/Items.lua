-- RT Bags: matching items to sections, their order, the bag IDs and the scan, arranging squares and search
-- (RTBags.lua is the module; this is part of it).

local _, ns = ...
local Core, M = ns.Core, ns.RTBags
local TSM, Item = Core.TSM, Core.Item

-- ============================================================================
-- Matching
-- ============================================================================

-- Each time the bags are sorted the flags are read from TSM again (the core keeps them in between), so a
-- source the player retuned in TSM shows at the next sort
function M.ClearCache()
  Core.Suggest.Clear()
end

-- Whether any level of a group path is one of these group names (any letter case)
local function InGroups(path, groupNames)
  if not path then return false end
  for _, level in ipairs(TSM.PlainLevels(path)) do
    for _, groupName in ipairs(groupNames) do
      if level:lower() == groupName:lower() then return true end
    end
  end
  return false
end

-- Whether a group path is `path` itself or one of its subgroups (TSM puts ` between levels). Any letter case.
local function InPath(group, path)
  if not group then return false end
  group, path = group:lower(), path:lower()
  return group == path or group:sub(1, #path + 1) == path .. TSM.GROUP_SEPARATOR
end

-- Blizzard's item class IDs (Enum.ItemClass) this module names
local CLASS_CONTAINER, CLASS_WEAPON, CLASS_ARMOR, CLASS_QUIVER, CLASS_QUEST, CLASS_KEY = 1, 2, 4, 11, 12, 13
local PLAIN_BAG_SUBCLASS = 0 -- a Container that takes anything; its other subclasses are soul, herb, ... bags

-- Whether this character can disenchant (the core's check). Read each time the bags are arranged and kept in
-- M.couldDisenchant (what it said at the last arrange), so learning Enchanting shows up right away.
M.CanDisenchant = Core.Item.CanDisenchant
M.couldDisenchant = true

-- The core's Suggest for an item (Core.Suggest), asked once per item per arrange (item.Suggest): what the flags
-- say after the core's rule (a DE flag on something that can't be disenchanted goes to AH, or Vendor when
-- soulbound; a soulbound DE item on a character without Enchanting to Vendor; a grey item to Vendor), and whether
-- it's something you keep (the DNS flag, an equipment set). A kept item never shows under a flag, even while its
-- own section is turned off.
local function SuggestOf(item)
  if not item.suggest then
    item.suggest = Core.Suggest.For({ itemString = item.itemString, itemID = item.itemID, isBound = item.isBound,
      inSet = item.inSet, isQuest = item.isQuest, isKey = item.isKey, quality = item.quality })
  end
  return item.suggest
end

local function Matches(section, item)
  if section.dnsFlag then return Core.FileSystem.IsDNS(item.itemString, item.isBound) end
  if section.junk then return SuggestOf(item).isJunk == true end
  if section.keyItems and item.isKey then return true end
  if section.quest and item.isQuest then return true end
  if section.sets and item.inSet then return true end
  if section.path and InPath(item.group, section.path) then return true end
  if section.groups and InGroups(item.group, section.groups) then return true end
  if section.grouped and item.group then return true end
  if section.flag then
    local suggest = SuggestOf(item)
    return not suggest.isKept and suggest.says[section.flag] == true
  end
  return false
end

-- The key of the section an item goes in, or nil (only in All items)
function M.SectionOf(item)
  for _, section in ipairs(M.CheckOrder()) do
    if Matches(section, item) then return section.key end
  end
end

-- The fields the dev tooltip shows for a bag item button (the core's box asks, the UI file only registers this):
-- { { name, value }, ... } for the item in that slot in `scan`, or just where an empty slot is. Reads the item the
-- bags already scanned and what the core answers (group, Suggest, waiting move); decides nothing.
---@param scan table|nil the window's last scan (M.Scan)
---@param button table the item button (bag, slot, slotKey, area)
---@return table fields
function M.ItemDevFields(scan, button)
  local fields = {}
  local function Add(name, value) fields[#fields + 1] = { name, tostring(value) } end
  Add("Bag / slot", ("%s / %s"):format(tostring(button.bag), tostring(button.slot)))
  Add("Area", button.area)
  local item = scan and scan.byKey and scan.byKey[button.slotKey]
  if not item then
    Add("Slot", "empty")
    return fields
  end
  Add("Item ID", item.itemID)
  Add("Item string", item.itemString or "none")
  Add("Link", item.link)
  Add("Count / quality", ("%s / %s"):format(tostring(item.count), tostring(item.quality)))
  Add("Soulbound / quest / key / set",
    ("%s / %s / %s / %s"):format(tostring(item.isBound), tostring(item.isQuest), tostring(item.isKey),
      tostring(item.inSet and true or false)))
  Add("TSM group", item.group and TSM.FormatGroup(item.group) or "Ungrouped")
  Add("Section", M.SectionOf(item) or "none")
  local suggest = SuggestOf(item)
  Add("Suggest", ("%s (%s)"):format(tostring(suggest.kind or "nothing to suggest"), tostring(suggest.why or "-")))
  local says = {}
  for _, flagKey in ipairs({ "ah", "de", "vendor" }) do
    if suggest.says[flagKey] then says[#says + 1] = flagKey end
  end
  Add("Flags say", #says > 0 and table.concat(says, ", ") or "none")
  Add("DNS", suggest.isDNS)
  local waiting = item.itemString and TSM.WaitingGroup(item.itemString)
  Add("Waiting move", waiting ~= nil and (waiting and TSM.FormatGroup(waiting) or "out of its group") or "none")
  return fields
end

-- The eye on each group in a group tree (RT Group Picker's): on = that group is a section in your bags. Off:
-- its items fold into the nearest group above it that's on (the deepest one wins).
M.GROUP_TOGGLE = {
  module = M,
  title = "Show in your bags",
  tip = "On: this group gets its own section in RT Bags.\n" ..
    "Off: its items go to the nearest group above it that's on, or where the other sections put them.\n" ..
    "It turns the groups under it the same way; each can still be switched on its own after.",
  isOn = function(path) return M.IsGroupShown(path) end,
  -- (a group with a job, Suggest's or Equipment's: what its box holds, like its checkbox's tip on the RT Bags page)
  tipFor = function(path)
    local key = M.RoleSection(path)
    if key == "actions" then key = "suggest" end
    return key and M.SectionTip(key) or nil
  end,
  -- (every group has its eye, Full Inventory too: one click does the same on every row; Robot after UAT 1zb r8 N4)
  hasEye = function() return true end,
  set = function(path, on)
    M.SetGroupShown(path, on)
    M.SectionsChanged()
  end,
  setBranch = function(path, on)
    M.SetGroupBranchShown(path, on)
    M.SectionsChanged()
  end,
}

-- After the sections changed (a group tree's eye, a checkbox on the settings page): redraw what shows them, the page's
-- checkboxes and every tree's eyes included, which are one setting (Takeover.lua sets this)
function M.SectionsChanged() end

-- The flag sources a section needs that TSM doesn't have: { "rtauction", ... }
function M.MissingSources()
  local missing = {}
  for _, section in ipairs(M.AllSections()) do
    if section.flag and not section.off then -- (a section turned off needs no source)
      local source = TSM.FlagSource(section.flag)
      if not TSM.IsPriceValid(source) then missing[#missing + 1] = source end
    end
  end
  return missing
end

-- Bag slots holding an item from one of your equipment sets: { ["bag:slot"] = true } (the core works them out:
-- Item.EquipmentSetSlots, the same answer every module gets)
function M.SetSlots()
  local setSlots = {}
  for bag, slots in pairs(Item.EquipmentSetSlots()) do
    for slot in pairs(slots) do setSlots[M.SlotKey(bag, slot)] = true end
  end
  return setSlots
end

-- ============================================================================
-- Item types: the order inside a section
-- ============================================================================

-- Blizzard item class IDs (Enum.ItemClass) in the order they're shown
local CLASS_ORDER = {
  [CLASS_WEAPON] = 1,
  [CLASS_ARMOR] = 2,
  [0] = 3, -- Consumable (food, potions, flasks...)
  [3] = 4, -- Gem
  [8] = 5, -- Item Enhancement
  [7] = 6, -- Trade Goods
  [5] = 7, -- Reagent
  [19] = 7, -- Profession
  [9] = 8, -- Recipe
  [16] = 9, -- Glyph
  [1] = 10, -- Container
  [6] = 11, -- Projectile
  [11] = 11, -- Quiver
  [CLASS_QUEST] = 12,
  [CLASS_KEY] = 13,
  [15] = 14, -- Miscellaneous
  [17] = 15, -- Battle Pet
}
M.CLASS_ORDER = CLASS_ORDER

-- Whether item a goes before item b inside a section: by item type (rank), then subtype, the better quality
-- first, name, and the bigger stack first
function M.Before(a, b)
  if a.inSet ~= b.inSet then return a.inSet end -- equipment set items first
  if a.rank ~= b.rank then return a.rank < b.rank end
  if a.subclassID ~= b.subclassID then return a.subclassID < b.subclassID end
  if a.quality ~= b.quality then return a.quality > b.quality end
  if a.name ~= b.name then return a.name < b.name end
  if a.itemID ~= b.itemID then return a.itemID < b.itemID end
  if a.count ~= b.count then return a.count > b.count end
  return a.order < b.order
end

-- ============================================================================
-- Reading the bags
-- ============================================================================

-- Every bag the window shows: backpack, bags, reagent bag, keyring (where the client has them)
function M.BagIDs()
  local ids = {}
  for bag = 0, Item.LastBag() do ids[#ids + 1] = bag end
  if Enum and Enum.BagIndex and Enum.BagIndex.Keyring then ids[#ids + 1] = Enum.BagIndex.Keyring end
  return ids
end

-- The reagent bag sits after the normal bags (the last bag ID, where the client has one)
function M.IsReagentBag(bag)
  local lastBag = Item.LastBag()
  return bag <= lastBag and bag > lastBag - Item.ReagentBagCount()
end

function M.IsKeyring(bag)
  return Enum and Enum.BagIndex and bag == Enum.BagIndex.Keyring or false
end

-- Every bank container: WoW Forever's bank tabs (CharacterBankTab_1..9, retail style; no warband bank),
-- or the old bank + bank bags where a client doesn't have tabs
local MAX_BANK_TABS = 9 -- the game's bank tab containers are CharacterBankTab_1 .. _9
-- Old clients, where the game's own constants aren't there: the bank's container ID, its bag slots, and the
-- bags you carry
local OLD_BANK_CONTAINER, OLD_BANK_BAG_SLOTS, OLD_BAG_SLOTS = -1, 7, 4

function M.BankIDs()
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

-- One item in a bag slot, with everything the sections and the sort need. info = the game's info for that
-- slot; order = where it comes in the scan (the last tie-breaker when sorting).
local function ItemFromSlot(bag, slot, info, order)
  local link = info.hyperlink
  local itemID = info.itemID or tonumber(link:match("item:(%d+)")) or 0
  local classID, subclassID
  if C_Item and C_Item.GetItemInfoInstant then
    -- (its 6th and 7th returns are the item's class and subclass IDs)
    local _, _, _, _, _, itsClassID, itsSubclassID = C_Item.GetItemInfoInstant(link)
    classID, subclassID = itsClassID, itsSubclassID
  end
  local itemString = TSM.ItemString(link)
  local isQuest = Item.IsQuestItem(bag, slot, classID)
  return {
    bag = bag, slot = slot, key = M.SlotKey(bag, slot), link = link, itemID = itemID, itemString = itemString,
    count = info.stackCount or 1, quality = info.quality or -1,
    name = (link:match("%[(.-)%]") or ""):lower(),
    classID = classID, rank = CLASS_ORDER[classID or -1] or 99, subclassID = subclassID or 0,
    isBound = info.isBound and true or false, isQuest = isQuest,
    isKey = Item.IsKey(bag, classID),
    -- (its folder: an RT folder or its TSM group, a waiting move counted already; the core's file system knows)
    group = itemString and Core.FileSystem.FolderOf(itemString) or nil,
    order = order,
  }
end

-- The item ID of the bag that makes up a container (nil for the backpack, the bank itself, an empty slot).
-- A bag you carry sits in an inventory slot of its own; a bank tab's bag is an item in the bank's bag
-- container, tab N's in slot N.
function M.BagItemID(bag)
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
-- shards, arrows, bullets, herbs, ...), or M.UNKNOWN_FAMILY for a special bag whose family the game won't
-- say (nothing is ever put in that one). The game's free-slots call says it, but not on every client for every
-- bag (a warlock's soul bag read as normal on WoW Forever, robotools-addons#4), so the bag item is asked too.
M.UNKNOWN_FAMILY = -1 -- (shares no bit with any item's family: nothing fits it)
function M.BagFamily(bag)
  if C_Container.GetContainerNumFreeSlots then
    local _, family = C_Container.GetContainerNumFreeSlots(bag)
    if type(family) == "number" and family ~= 0 then return family end
  end
  -- (the bag item's ID, or else its name: both calls below take either)
  local bagItem = M.BagItemID(bag) or (bag > 0 and C_Container.GetBagName and C_Container.GetBagName(bag)) or nil
  if not (bagItem and C_Item) then return 0 end
  -- (an item that is a bag reports the family of what it holds)
  local family = C_Item.GetItemFamily and C_Item.GetItemFamily(bagItem)
  if type(family) == "number" and family ~= 0 then return family end
  if C_Item.GetItemInfoInstant then
    -- (its 6th and 7th returns are the item's class and subclass IDs)
    local _, _, _, _, _, classID, subclassID = C_Item.GetItemInfoInstant(bagItem)
    if classID == CLASS_QUIVER or (classID == CLASS_CONTAINER and subclassID and subclassID ~= PLAIN_BAG_SUBCLASS) then
      return M.UNKNOWN_FAMILY
    end
  end
  return 0
end

-- Bags that only hold some items (reagent bag, soul bag, quiver / ammo pouch, herb / enchanting bags...): a
-- bag family of their own; the reagent bag always counts
M.specialBags = {} -- bag -> true, from the last bags scan (their empty slots show the bag's icon)
function M.IsSpecialBag(bag)
  return M.IsReagentBag(bag) or M.BagFamily(bag) ~= 0
end

-- Every bag you carry as the game describes it, as text for a bug report (/robotools dev bags): its size, the
-- bag item, each way the game says what it holds, and what the tidy makes of it (0 = takes anything,
-- M.UNKNOWN_FAMILY = takes nothing, "reagent" = the reagent bag)
function M.BagReport()
  local lines = { ("RoboTools: TSM Enhancement Suite %s: bag report"):format(Core.Version()) }
  local tidyReads = {}
  for _, tidyBag in ipairs(M.TidyState("bags").bags) do
    tidyReads[tidyBag.id] = tidyBag.reagent and "reagent" or tidyBag.family
  end
  for _, bag in ipairs(M.BagIDs()) do
    local size = C_Container.GetContainerNumSlots(bag) or 0
    local slotsFamily
    if C_Container.GetContainerNumFreeSlots then slotsFamily = select(2, C_Container.GetContainerNumFreeSlots(bag)) end
    local bagItemID = M.BagItemID(bag)
    local bagName = bag > 0 and C_Container.GetBagName and C_Container.GetBagName(bag) or nil
    local itemFamily, classID, subclassID
    if bagItemID and C_Item then
      itemFamily = C_Item.GetItemFamily and C_Item.GetItemFamily(bagItemID)
      if C_Item.GetItemInfoInstant then
        -- (its 6th and 7th returns are the item's class and subclass IDs)
        classID, subclassID = select(6, C_Item.GetItemInfoInstant(bagItemID))
      end
    end
    lines[#lines + 1] = ("bag %d: %d slots | item %s (%s) | free-slots family %s | item family %s | class %s/%s | " ..
      "tidy reads %s"):format(bag, size, tostring(bagItemID), tostring(bagName), tostring(slotsFamily),
      tostring(itemFamily), tostring(classID), tostring(subclassID), tostring(tidyReads[bag]))
  end
  return table.concat(lines, "\n")
end

-- What's in the bags (or the bank: bank = true) now: { items, byKey = { ["bag:slot"] = item }, all =
-- { "bag:slot", ... } (every slot in bag order, empty ones too, the keyring left out), free, reagentFree, slots,
-- special = { [bag] = true } }
function M.Scan(bank)
  local scan = { items = {}, byKey = {}, all = {}, free = 0, reagentFree = 0, slots = 0, special = {} }
  local inSet = M.SetSlots()
  for _, bag in ipairs(bank and M.BankIDs() or M.BagIDs()) do
    local keyring = not bank and M.IsKeyring(bag)
    local reagent = not bank and M.IsReagentBag(bag)
    if not bank and not keyring and M.IsSpecialBag(bag) then scan.special[bag] = true end
    for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
      scan.slots = scan.slots + 1
      local key = M.SlotKey(bag, slot)
      if not keyring then scan.all[#scan.all + 1] = key end
      local info = C_Container.GetContainerItemInfo(bag, slot)
      if info and info.hyperlink then
        local item = ItemFromSlot(bag, slot, info, #scan.items + 1)
        -- (equipment: in one of the character's sets, or marked Equipment by hand: Core.EquipmentList)
        -- (...or sitting in DNS > Equipment, and a quest item or key that sits in DNS > Quest / Keys: ADR 0017)
        local role = Core.DNSGroup.ItemRole(item.itemString)
        item.inSet = inSet[key] or Core.EquipmentList.Has(item.itemString) or role == "equipment"
        item.isQuest = item.isQuest or role == "quest"
        item.isKey = item.isKey or role == "key"
        scan.items[#scan.items + 1] = item
        scan.byKey[key] = item
      elseif reagent then
        scan.reagentFree = scan.reagentFree + 1
      elseif not keyring then
        scan.free = scan.free + 1
      end
    end
  end
  if not bank then M.specialBags = scan.special end
  return scan
end

-- ============================================================================
-- The order inside each section: { [section key] = { "bag:slot", ... } }. Sorting rebuilds it; otherwise
-- items keep their spots, items that left are dropped and new ones go at the end of their section (nothing
-- moves under the cursor).
-- All items (state.allOrder = { "bag:slot", ... }, every slot): sorting puts the items first in the same
-- order as the sections use, then the empty slots. Between sorts every square keeps its spot: a sold item
-- leaves an empty square where it was, and loot shows up in its slot's square.
-- `state` is the window's own (bags and bank each keep theirs): { order, allOrder }.
-- ============================================================================

-- The bag a slot key is in
local function BagOfKey(slotKey)
  return (M.BagAndSlot(slotKey))
end

local function ArrangeAll(state, scan, sort)
  local slotExists = {}
  for _, slotKey in ipairs(scan.all) do slotExists[slotKey] = true end
  if sort or not state.allOrder then
    local items = {}
    for _, item in ipairs(scan.items) do
      if slotExists[item.key] then items[#items + 1] = item end -- (not the keyring)
    end
    table.sort(items, M.Before)
    local allOrder = {}
    for _, item in ipairs(items) do allOrder[#allOrder + 1] = item.key end
    -- then the empty slots: normal bags first, then each special bag's (reagent, soul, quiver...) together
    local isSpecialBag = scan.special or {}
    for _, slotKey in ipairs(scan.all) do
      if not scan.byKey[slotKey] and not isSpecialBag[BagOfKey(slotKey)] then allOrder[#allOrder + 1] = slotKey end
    end
    for _, slotKey in ipairs(scan.all) do
      if not scan.byKey[slotKey] and isSpecialBag[BagOfKey(slotKey)] then allOrder[#allOrder + 1] = slotKey end
    end
    state.allOrder = allOrder
    return
  end
  -- Not sorting: every slot keeps its spot; slots that are gone drop out, new ones go at the end
  local kept, allOrder = {}, {}
  for _, slotKey in ipairs(state.allOrder) do
    if slotExists[slotKey] then
      allOrder[#allOrder + 1] = slotKey
      kept[slotKey] = true
    end
  end
  for _, slotKey in ipairs(scan.all) do -- a new bag's (or bank tab's) slots
    if not kept[slotKey] then allOrder[#allOrder + 1] = slotKey end
  end
  state.allOrder = allOrder
end

local HOLE_PREFIX = "x:" -- a placeholder square's key is "x:<number>" (never a real "bag:slot")

function M.Arrange(state, scan, sort)
  M.couldDisenchant = M.CanDisenchant()
  ArrangeAll(state, scan, sort)
  for _, item in ipairs(scan.items) do item.section = M.SectionOf(item) end
  local order = {} -- [section key] = the keys of its squares, in order
  for _, section in ipairs(M.AllSections()) do order[section.key] = {} end
  if sort or not state.order then
    local itemsBySection = {}
    for _, section in ipairs(M.AllSections()) do itemsBySection[section.key] = {} end
    for _, item in ipairs(scan.items) do
      if item.section then table.insert(itemsBySection[item.section], item) end
    end
    for sectionKey, items in pairs(itemsBySection) do
      table.sort(items, M.Before)
      for _, item in ipairs(items) do table.insert(order[sectionKey], item.key) end
    end
  else
    -- Between sorts every square keeps its spot: a sold / moved item leaves its (now empty) slot's square;
    -- if another section's item lands in that slot, a placeholder square ("x:N") holds the spot instead
    local slotExists, placed = {}, {} -- placed: slot key -> true once it has a square in some section
    for _, slotKey in ipairs(scan.all) do slotExists[slotKey] = true end
    state.holeCount = state.holeCount or 0
    local function NewHole()
      state.holeCount = state.holeCount + 1
      return HOLE_PREFIX .. state.holeCount
    end
    for sectionKey, oldSquares in pairs(state.order) do
      local squares = order[sectionKey]
      if squares then
        for _, key in ipairs(oldSquares) do
          local item = scan.byKey[key]
          if M.IsHole(key) then
            squares[#squares + 1] = key
          elseif item and item.section == sectionKey and not placed[key] then
            squares[#squares + 1] = key
            placed[key] = true
          elseif not item and slotExists[key] and not placed[key] then
            squares[#squares + 1] = key -- emptied: its square stays (drop something back on it)
            placed[key] = true
          else
            squares[#squares + 1] = NewHole()
          end
        end
      end
    end
    -- New items take the first open square (placeholder or empty slot) in their section, else go at the end
    for _, item in ipairs(scan.items) do
      if item.section and not placed[item.key] then
        local squares, tookOpenSquare = order[item.section], false
        for index, key in ipairs(squares) do
          if M.IsHole(key) or not scan.byKey[key] then
            squares[index] = item.key
            tookOpenSquare = true
            break
          end
        end
        if not tookOpenSquare then squares[#squares + 1] = item.key end
        placed[item.key] = true
      end
    end
  end
  state.order = order
  return order
end

-- A placeholder square (a spot kept for an item that left; not a bag slot)
function M.IsHole(key)
  return type(key) == "string" and key:sub(1, #HOLE_PREFIX) == HOLE_PREFIX
end

-- How many items a section's order holds (not its open squares)
function M.CountItems(scan, keys)
  local count = 0
  for _, key in ipairs(keys) do
    if scan.byKey[key] then count = count + 1 end
  end
  return count
end

-- Whether an item matches a search (lowercase, trimmed): its name or its TSM group
function M.MatchesSearch(item, text)
  if not text or text == "" then return true end
  if item.name:find(text, 1, true) then return true end
  return item.group ~= nil and TSM.FormatGroup(item.group):lower():find(text, 1, true) ~= nil
end

