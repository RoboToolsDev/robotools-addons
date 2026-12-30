-- RT Bags: the scan, which section an item goes in, the order of the squares, and search. Makes no frames

local _, ns = ...
local Core, M = ns.Core, ns.RTBags
local TSM, Item, Bags = Core.TSM, Core.Item, Core.Bags
local CLASS = Item.CLASS -- the game's item classes

-- The game's item classes in the order they're shown. Two with the same number mix
local CLASS_ORDER = {
  [CLASS.weapon] = 1,
  [CLASS.armor] = 2,
  [CLASS.consumable] = 3, -- food, potions, flasks
  [CLASS.gem] = 4,
  [CLASS.itemEnhancement] = 5,
  [CLASS.tradeGoods] = 6,
  [CLASS.reagent] = 7,
  [CLASS.profession] = 7,
  [CLASS.recipe] = 8,
  [CLASS.glyph] = 9,
  [CLASS.container] = 10,
  [CLASS.projectile] = 11,
  [CLASS.quiver] = 11,
  [CLASS.quest] = 12,
  [CLASS.key] = 13,
  [CLASS.miscellaneous] = 14,
  [CLASS.battlePet] = 15,
}
local LAST_RANK = 99 -- a class the game hasn't said yet, or one not listed
local HOLE_PREFIX = "x:" -- a placeholder square's key is "x:5"
-- A bag's line in /rts debug bags
local BAG_REPORT_LINE = "bag %d: %d slots | item %s (%s) | free-slots family %s | item family %s | class %s/%s | "
  .. "tidy reads %s"

--- Matching

--- Forget the Suggests, so a source changed in TSM shows at the next sort
function M.ClearCache()
  Core.Suggest.Clear()
end

--- Check whether a group is this path or inside it, in any letter case, since the eyes' keys are saved lowercase
local function IsInPath(group, path)
  return group ~= nil and Core.FileSystem.IsUnder(group:lower(), path:lower())
end

M.CanDisenchant = Item.CanDisenchant

-- What CanDisenchant said when the sections were last arranged, so learning Enchanting shows up
M.couldDisenchant = true

--- Get the core's Suggest for an item, asked once per scan
local function GetItemSuggest(item)
  if not item.suggest then
    -- Asked by the slot, as RT Mail and the tooltip do, so all three say the same
    item.suggest = Bags.GetSuggest(item.entry, item.itemString)
  end
  return item.suggest
end

M.GetItemSuggest = GetItemSuggest

--- Check whether an item goes in a section
local function DoesSectionMatch(section, item)
  if section.dnsFlag then
    return Core.FileSystem.IsDNS(item.itemString, item.isBound)
  end

  if section.junk then
    return GetItemSuggest(item).isJunk == true
  end

  if section.keyItems and item.isKey then
    return true
  end

  if section.quest and item.isQuest then
    return true
  end

  if section.sets and item.inSet then
    return true
  end

  if section.path and IsInPath(item.group, section.path) then
    return true
  end

  if section.grouped and item.group then
    return true
  end

  if section.flag then
    local suggest = GetItemSuggest(item)
    return not suggest.isKept and suggest.says[section.flag] == true
  end

  return false
end

--- Find the shown subgroup of Equipment, Quest or Keys an item goes in, nearest first
local function FindSubgroupSection(item)
  local path = item.groupRole and item.group or ""
  while path ~= "" and not M.GetPathRoleSection(path) do
    local section = M.sectionByKey[M.GetGroupSectionKey(path)]
    if section then
      return section.key
    end

    path = Core.FileSystem.GetParent(path)
  end
end

--- Get the key of the section an item goes in, or nil when only Full Inventory shows it
function M.GetItemSection(item)
  -- Asked first: a box takes its subgroups' items too, so the item would always match the box's own section
  local subgroup = FindSubgroupSection(item)
  if subgroup then
    return subgroup
  end

  for _, section in ipairs(M.GetCheckOrder()) do
    if DoesSectionMatch(section, item) then
      return section.key
    end
  end
end

--- Add what RoboTools makes of an item: its Suggest, the flags that say yes, and a move still waiting
local function AddSuggestFields(addField, item)
  local suggest = GetItemSuggest(item)
  addField(
    "Suggest",
    ("%s (%s)"):format(tostring(suggest.kind or "nothing to suggest"), tostring(suggest.reason or "-"))
  )
  local flagKeys = {}
  for _, flagKey in ipairs(Core.Flags.GetKeys()) do
    if suggest.says[flagKey] then
      flagKeys[#flagKeys + 1] = flagKey
    end
  end

  addField("Flags say", #flagKeys > 0 and table.concat(flagKeys, ", ") or "none")
  addField("DNS", suggest.isDNS)
  local waitingGroup = item.itemString and TSM.GetItemWaitingGroup(item.itemString)
  local waitingMove = "none"
  if waitingGroup then
    waitingMove = TSM.FormatGroup(waitingGroup)
  elseif waitingGroup == false then
    waitingMove = "out of its group"
  end

  addField("Waiting move", waitingMove)
end

--- List what the dev tooltip shows for an item button
---@param scan table|nil the window's last scan (M.Scan)
---@param button table the item button (bag, slot, slotKey, area)
---@return table fields
function M.GetItemDevFields(scan, button)
  local fields = {}
  local function AddField(name, value)
    fields[#fields + 1] = { name, tostring(value) }
  end

  AddField("Bag / slot", ("%s / %s"):format(tostring(button.bag), tostring(button.slot)))
  AddField("Area", button.area)

  local item = scan and scan.byKey and scan.byKey[button.slotKey]
  if not item then
    AddField("Slot", "empty")
    return fields
  end

  AddField("Item ID", item.itemID)
  AddField("Item string", item.itemString or "none")
  AddField("Link", item.link)
  AddField("Count / quality", ("%s / %s"):format(tostring(item.count), tostring(item.quality)))

  AddField(
    "Soulbound / quest / key / set",
    ("%s / %s / %s / %s"):format(
      tostring(item.isBound),
      tostring(item.isQuest),
      tostring(item.isKey),
      tostring(item.inSet and true or false)
    )
  )
  AddField("TSM group", item.group and TSM.FormatGroup(item.group) or "Ungrouped")
  AddField("Section", M.GetItemSection(item) or "none")
  AddSuggestFields(AddField, item)
  return fields
end

--- The order inside a section

--- Check whether item a goes before item b in its section
function M.IsBefore(a, b)
  -- Equipment set items first
  if a.inSet ~= b.inSet then
    return a.inSet
  end

  if a.rank ~= b.rank then
    return a.rank < b.rank
  end

  if a.subclassID ~= b.subclassID then
    return a.subclassID < b.subclassID
  end

  if a.quality ~= b.quality then
    return a.quality > b.quality
  end

  if a.name ~= b.name then
    return a.name < b.name
  end

  if a.itemID ~= b.itemID then
    return a.itemID < b.itemID
  end

  if a.count ~= b.count then
    return a.count > b.count
  end

  return a.order < b.order
end

--- Reading the bags

--- Make an item from the core's entry for its slot
local function CreateItemFromSlot(entry, order, setSlots)
  local bag, slot, link = entry.bag, entry.slot, entry.link
  local facts = Bags.GetFacts(entry, setSlots)
  local itemString = TSM.GetItemString(link)

  return {
    bag = bag,
    slot = slot,
    key = M.GetSlotKey(bag, slot),
    link = link,
    itemString = itemString,
    entry = entry,
    itemID = facts.itemID or 0,
    count = entry.count,
    quality = entry.quality or -1,
    name = (Item.GetLinkName(link) or ""):lower(),
    classID = facts.classID,
    rank = CLASS_ORDER[facts.classID or -1] or LAST_RANK,
    subclassID = facts.subclassID or 0,
    isBound = facts.isBound,
    inSet = facts.inSet,
    isQuest = facts.isQuest,
    isKey = facts.isKey,
    facts = facts, -- the game's own, before M.Scan adds to inSet, isQuest and isKey
    -- A waiting move counts already
    group = itemString and Core.FileSystem.GetItemGroup(itemString) or nil,
    order = order,
  }
end

-- The bags you carry that only hold some items (a soul bag, a quiver), from the last scan
M.specialBags = {}

--- Check whether a bag only holds some items
function M.IsSpecialBag(bag)
  return Bags.IsReagentBag(bag) or Bags.GetBagFamily(bag) ~= 0
end

--- Write one bag's line of the report
local function DescribeBag(bag, tidyRead)
  local size = Bags.CountSlots(bag)
  local slotsFamily
  if C_Container.GetContainerNumFreeSlots then
    slotsFamily = select(2, C_Container.GetContainerNumFreeSlots(bag))
  end

  local bagItemID = Bags.FindBagItemID(bag)
  local bagName
  if bag > 0 and C_Container.GetBagName then
    bagName = C_Container.GetBagName(bag)
  end

  local itemFamily, classID, subclassID
  if bagItemID and C_Item then
    itemFamily = Item.GetFamily(bagItemID)
    classID, subclassID = Item.GetClassID(bagItemID)
  end

  return BAG_REPORT_LINE:format(
    bag,
    size,
    tostring(bagItemID),
    tostring(bagName),
    tostring(slotsFamily),
    tostring(itemFamily),
    tostring(classID),
    tostring(subclassID),
    tostring(tidyRead)
  )
end

--- Describe every bag you carry, for a bug report (/rts debug bags)
function M.BuildBagReport()
  local lines = {
    ("RoboTools: TSM Enhancement Suite %s: bag report (bag walks this session: %d)"):format(
      Core.GetVersion(),
      Bags.GetWalkCount()
    ),
  }

  -- 0 takes anything, Core.Bags.UNKNOWN_FAMILY nothing
  local tidyReads = {}
  for _, tidyBag in ipairs(M.ReadTidyState("bags").bags) do
    if tidyBag.reagent then
      tidyReads[tidyBag.id] = "reagent"
    else
      tidyReads[tidyBag.id] = tidyBag.family
    end
  end

  for _, bag in ipairs(Bags.GetBagIDs()) do
    lines[#lines + 1] = DescribeBag(bag, tidyReads[bag])
  end

  return table.concat(lines, "\n")
end

--- List the core's entries by where they are: [bag][slot]
local function GroupBySlot(entries)
  local entryAt = {}
  for _, entry in ipairs(entries) do
    entryAt[entry.bag] = entryAt[entry.bag] or {}
    entryAt[entry.bag][entry.slot] = entry
  end

  return entryAt
end

--- Put a slot's item in the scan
local function AddScannedItem(scan, key, entry, setSlots)
  local item = CreateItemFromSlot(entry, #scan.items + 1, setSlots)
  -- An Equipment mark or its group's job counts too. item.facts stays without: the Suggest adds these itself
  local role = Core.DNSGroup.GetItemRole(item.itemString)
  item.groupRole = role
  item.inSet = item.inSet or Core.EquipmentList.Has(item.itemString) or role == "equipment"
  item.isQuest = item.isQuest or role == "quest"
  item.isKey = item.isKey or role == "key"
  scan.items[#scan.items + 1] = item
  scan.byKey[key] = item
end

--- Read what's in the bags or the bank right now
function M.Scan(isBank)
  local scan = { items = {}, byKey = {}, all = {}, free = 0, reagentFree = 0, slots = 0, special = {} }
  local setSlots = Item.GetEquipmentSetSlots()
  local read = Bags.ReadSlots(isBank and "bank" or "bags")
  local entryAt = GroupBySlot(read.entries)
  scan.slots = read.slots
  for _, bagInfo in ipairs(read.bags) do
    local bag, isKeyring, isReagentBag = bagInfo.id, bagInfo.isKeyring, bagInfo.isReagentBag
    if not isBank and not isKeyring and M.IsSpecialBag(bag) then
      scan.special[bag] = true
    end

    for slot = 1, bagInfo.size do
      local key = M.GetSlotKey(bag, slot)
      if not isKeyring then
        scan.all[#scan.all + 1] = key
      end

      local entry = entryAt[bag] and entryAt[bag][slot]
      if entry then
        AddScannedItem(scan, key, entry, setSlots)
      elseif isReagentBag then
        scan.reagentFree = scan.reagentFree + 1
      elseif not isKeyring then
        scan.free = scan.free + 1
      end
    end
  end

  if not isBank then
    M.specialBags = scan.special
  end

  return scan
end

--- The order of the squares

local function GetSlotKeyBag(slotKey)
  return (M.SplitSlotKey(slotKey))
end

--- List the scan's slots as a set
local function BuildSlotSet(slotKeys)
  local slotExists = {}
  for _, slotKey in ipairs(slotKeys) do slotExists[slotKey] = true end
  return slotExists
end

--- Put every item in order, then the empty slots, normal bags first
local function SortFullInventory(scan, slotExists)
  local items = {}
  for _, item in ipairs(scan.items) do
    -- Not the keyring's
    if slotExists[item.key] then
      items[#items + 1] = item
    end
  end

  table.sort(items, M.IsBefore)
  local allOrder = {}
  for _, item in ipairs(items) do allOrder[#allOrder + 1] = item.key end

  local isSpecialBag = scan.special or {}
  for _, slotKey in ipairs(scan.all) do
    if not scan.byKey[slotKey] and not isSpecialBag[GetSlotKeyBag(slotKey)] then
      allOrder[#allOrder + 1] = slotKey
    end
  end

  for _, slotKey in ipairs(scan.all) do
    if not scan.byKey[slotKey] and isSpecialBag[GetSlotKeyBag(slotKey)] then
      allOrder[#allOrder + 1] = slotKey
    end
  end

  return allOrder
end

--- Keep each slot's spot: slots that are gone drop out, new ones go at the end
local function KeepFullInventory(oldOrder, scan, slotExists)
  local keptSlots, allOrder = {}, {}
  for _, slotKey in ipairs(oldOrder) do
    if slotExists[slotKey] then
      allOrder[#allOrder + 1] = slotKey
      keptSlots[slotKey] = true
    end
  end

  for _, slotKey in ipairs(scan.all) do
    if not keptSlots[slotKey] then
      allOrder[#allOrder + 1] = slotKey
    end
  end

  return allOrder
end

--- Put Full Inventory's squares in order: every one when sorting, else each keeps its spot
local function ArrangeAll(state, scan, shouldSort)
  local slotExists = BuildSlotSet(scan.all)
  if shouldSort or not state.allOrder then
    state.allOrder = SortFullInventory(scan, slotExists)
  else
    state.allOrder = KeepFullInventory(state.allOrder, scan, slotExists)
  end
end

--- Check whether a square is a placeholder, kept for an item that left
function M.IsHole(key)
  return type(key) == "string" and key:sub(1, #HOLE_PREFIX) == HOLE_PREFIX
end

--- Fill each section's squares with its items, sorted
local function SortSections(scan, order)
  local itemsBySection = {}
  for _, section in ipairs(M.GetAllSections()) do
    itemsBySection[section.key] = {}
  end

  for _, item in ipairs(scan.items) do
    if item.section then
      table.insert(itemsBySection[item.section], item)
    end
  end

  for sectionKey, items in pairs(itemsBySection) do
    table.sort(items, M.IsBefore)
    for _, item in ipairs(items) do
      table.insert(order[sectionKey], item.key)
    end
  end
end

local function BuildHoleKey(state)
  state.holeCount = state.holeCount + 1
  return HOLE_PREFIX .. state.holeCount
end

--- Check whether an old square's slot still belongs to its section. An emptied one does: its square stays
local function IsStillInSection(scan, slotExists, slotKey, sectionKey)
  local item = scan.byKey[slotKey]
  if item then
    return item.section == sectionKey
  end

  return slotExists[slotKey] == true
end

--- Put one section's old squares back, with a placeholder for each slot that isn't this section's any more
local function KeepSectionSquares(state, scan, slotExists, sectionKey, oldSquares, squares, placedSlots)
  for _, key in ipairs(oldSquares) do
    if M.IsHole(key) then
      squares[#squares + 1] = key
    elseif not placedSlots[key] and IsStillInSection(scan, slotExists, key, sectionKey) then
      squares[#squares + 1] = key
      placedSlots[key] = true
    else
      squares[#squares + 1] = BuildHoleKey(state)
    end
  end
end

--[[
  Put each section's old squares back. A gone item's empty slot keeps its square, and a placeholder holds the spot
  if another section's item landed in it. Notes every slot that has a square now in placedSlots
]]
local function KeepOldSquares(state, scan, order, placedSlots)
  local slotExists = BuildSlotSet(scan.all)
  state.holeCount = state.holeCount or 0

  for sectionKey, oldSquares in pairs(state.order) do
    -- A section that's gone keeps none
    local squares = order[sectionKey]
    if squares then
      KeepSectionSquares(state, scan, slotExists, sectionKey, oldSquares, squares, placedSlots)
    end
  end
end

--- Put a new item in its section's first empty square, else at the end
local function PlaceNewItem(squares, scan, slotKey)
  for index, key in ipairs(squares) do
    if M.IsHole(key) or not scan.byKey[key] then
      squares[index] = slotKey
      return
    end
  end

  squares[#squares + 1] = slotKey
end

--- Put each section's squares in order. Between sorts they keep their spots, so nothing moves under the cursor
function M.ArrangeSections(state, scan, shouldSort)
  M.couldDisenchant = M.CanDisenchant()
  ArrangeAll(state, scan, shouldSort)

  for _, item in ipairs(scan.items) do item.section = M.GetItemSection(item) end

  local order = {} -- [section key] = { slot key, ... }
  for _, section in ipairs(M.GetAllSections()) do order[section.key] = {} end

  if shouldSort or not state.order then
    SortSections(scan, order)
  else
    local placedSlots = {} -- [slot key] = true once it has a square
    KeepOldSquares(state, scan, order, placedSlots)
    for _, item in ipairs(scan.items) do
      if item.section and not placedSlots[item.key] then
        PlaceNewItem(order[item.section], scan, item.key)
        placedSlots[item.key] = true
      end
    end
  end

  state.order = order
  return order
end

--- Check whether an item's name or TSM group has this lowercase text in it
function M.DoesMatchSearch(item, text)
  if not text or text == "" then
    return true
  end

  if item.name:find(text, 1, true) then
    return true
  end

  return item.group ~= nil and TSM.FormatGroup(item.group):lower():find(text, 1, true) ~= nil
end
