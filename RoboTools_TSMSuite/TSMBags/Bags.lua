-- RoboTools Bags (RoboTools TSM Suite module; key and folder TSMBags): your bags (and your bank, in the same
-- window design) with quick-access sections on top (Equipment, DNS, the AH / Disenchant / Vendor flags, ...)
-- and an "All items" grid below that always shows every slot in its real bag spot, so nothing shifts when you
-- sell or loot. Items shown in an open section above are dimmed in All items; fold a section (click its
-- header) and its items show normally down there again.
-- It's only a view: items never move in your real bags, so sorting is instant. Blizzard's own item buttons
-- (ContainerFrameItemButtonTemplate) do the clicking, so using, selling, mail attach, splitting and dragging
-- work like the default bags (an item shown twice has two buttons for the same slot; both work).
-- Files: Bags.lua (settings, sections, order), Window.lua (the window, taking over B), Options.lua (its page).

local _, ns = ...
local Core = ns.Core
local TSM, Item = Core.TSM, Core.Item

-- ============================================================================
-- Saved settings: RoboTools_TSMSuiteDB.modules.TSMBags (account-wide)
--   schema = 1 (1: first saved settings)
--   global.autoSort = "open" (sort when the bags open) / "button" (only the Sort button); read it with
--     M.SortMode()
--   global.point = { point, x, y }: where the window was dragged (nil = the default spot)
--   global.order = { unit key, ... }: the player's section order (nil = the default; units it doesn't list
--     go in at their default spot)
--   global.collapsed = { [unit key] = true }: sections folded by clicking their header (bags);
--     global.bankCollapsed the same for the bank
--   global.bankPoint = { point, x, y }: where the bank window was dragged
--   global.newItemGlow = false when "Highlight newly looted items" is off (missing = on)
-- ============================================================================

local M = Core:NewModule("TSMBags", {
  title = "RoboTools Bags",
  description = "Your bags with TSM-sorted sections on top and every slot in place below.",
  schema = 1,
  migrations = {},
  profiles = false,
  defaults = { global = { autoSort = "open", collapsed = {}, bankCollapsed = {} }, profile = {} },
})
ns.TSMBags = M

M.SORT_MODES = { "open", "button" }
M.SORT_LABELS = { open = "When the bags open", button = "Only with the Sort button" }

-- The auto-sort setting ("open" for anything else, like the "live" mode earlier dev builds had)
function M.SortMode()
  return M.SORT_LABELS[M.db.global.autoSort] and M.db.global.autoSort or "open"
end

-- Other bag addons: RoboTools Bags stays out of the way while one of these is on
M.OTHER_BAG_ADDONS = { "Baganator", "Bagnon", "AdiBags", "ArkInventory", "BetterBags", "Combuctor", "Inventorian",
  "LiteBag", "Sorted", "OneBag3", "ElvUI" }

function M.OtherBagAddon()
  local loaded = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded
  if not loaded then return nil end
  for _, name in ipairs(M.OTHER_BAG_ADDONS) do
    if loaded(name) then return name end
  end
end

-- ============================================================================
-- Sections: the rules an item is matched against. `check` is the order (lowest first): an item goes in the
-- first one that matches, so keys and quest items always win, equipment set items and soulbound gear go to
-- Equipment (unless flagged for DE), DNS beats every flag, and Vendor beats DE and AH (like Group Mail Fix).
-- On a character without Enchanting, soulbound items flagged for DE go to Vendor (boundDE).
-- An item no section matches is only in All items. Rules: source = a TSM source (> 0 = in), groups = TSM
-- group names (any level of the item's group path), grouped, quest, keyItems, gear (equipment set items +
-- soulbound weapons / armor not flagged by the "de" section).
-- ============================================================================

local SOURCES, DNS = Core.Config.SOURCES, Core.Config.DNS_GROUP -- the guide's (Core/Config.lua)
M.SECTIONS = {
  { key = "gear", label = "Equipment", gear = true, check = 3 },
  { key = "dns", label = DNS, groups = { DNS }, check = 4 },
  { key = "ah", label = "AH", source = SOURCES.ah, check = 7 },
  { key = "de", label = "Disenchant", source = SOURCES.de, check = 6 },
  { key = "vendor", label = "Vendor", source = SOURCES.vendor, check = 5, boundDE = true },
  { key = "other", label = "Other", grouped = true, check = 8 },
  { key = "quest", label = "Quest", quest = true, check = 2 },
  { key = "keys", label = "Keys", keyItems = true, check = 1 },
}
local sectionByKey = {}
for _, s in ipairs(M.SECTIONS) do sectionByKey[s.key] = s end
M.sectionByKey = sectionByKey

-- ============================================================================
-- Units: what's shown, in the default order (the player can reorder them). A unit is one section, or a
-- container of sections that fold together (AH / Disenchant / Vendor), or All items (every slot in its bag
-- spot). small = smaller squares (Keys, at the bottom so the window stays compact).
-- ============================================================================

M.DEFAULT_UNITS = {
  { key = "gear", label = "Equipment", parts = { "gear" } },
  { key = "dns", label = DNS, parts = { "dns" } },
  { key = "actions", label = "AH / Disenchant / Vendor", parts = { "ah", "de", "vendor" } },
  { key = "other", label = "Other", parts = { "other" } },
  { key = "quest", label = "Quest", parts = { "quest" } },
  { key = "all", label = "All items", all = true },
  { key = "keys", label = "Keys", parts = { "keys" }, small = true },
}
local unitByKey, unitOfSection = {}, {}
for _, u in ipairs(M.DEFAULT_UNITS) do
  unitByKey[u.key] = u
  for _, part in ipairs(u.parts or {}) do unitOfSection[part] = u end
end
M.unitOfSection = unitOfSection

-- The units in the player's order
function M.Units()
  local saved = M.db and M.db.global.order
  if type(saved) ~= "table" then return M.DEFAULT_UNITS end
  local out, seen = {}, {}
  for _, key in ipairs(saved) do
    if unitByKey[key] and not seen[key] then
      out[#out + 1] = unitByKey[key]
      seen[key] = true
    end
  end
  for i, u in ipairs(M.DEFAULT_UNITS) do
    if not seen[u.key] then table.insert(out, math.min(i, #out + 1), u) end
  end
  return out
end

-- Moves a unit to a position (1 = top); saved right away
function M.MoveUnitTo(key, index)
  local list = {}
  for _, u in ipairs(M.Units()) do
    if u.key ~= key then list[#list + 1] = u.key end
  end
  if not unitByKey[key] then return false end
  table.insert(list, math.max(1, math.min(index, #list + 1)), key)
  M.db.global.order = list
  return true
end

function M.ResetOrder()
  M.db.global.order = nil
end

-- Folded sections are kept per window: viewKey "bags" (default) or "bank"
local function CollapsedTable(viewKey)
  local name = viewKey == "bank" and "bankCollapsed" or "collapsed"
  if type(M.db.global[name]) ~= "table" then M.db.global[name] = {} end
  return M.db.global[name]
end

function M.IsCollapsed(unitKey, viewKey)
  return CollapsedTable(viewKey)[unitKey] == true
end

-- Folds / unfolds a unit (clicking its header)
function M.ToggleCollapsed(unitKey, viewKey)
  CollapsedTable(viewKey)[unitKey] = not M.IsCollapsed(unitKey, viewKey) or nil
end

-- Whether an item is on show in an open section above (so All items dims it)
function M.ShownAbove(item, viewKey)
  local u = item and item.section and unitOfSection[item.section]
  return u ~= nil and not M.IsCollapsed(u.key, viewKey)
end

-- ============================================================================
-- Matching
-- ============================================================================

local flagCache = {} -- source -> itemString -> true / false, cleared each time the bags are sorted

function M.ClearCache()
  flagCache = {}
end

local function Flagged(source, itemString)
  if not itemString then return false end -- (an item TSM has no item string for: nothing to price)
  local cache = flagCache[source]
  if not cache then
    cache = {}
    flagCache[source] = cache
  end
  if cache[itemString] == nil then
    local value = TSM.PriceValue(source, itemString)
    cache[itemString] = value ~= nil and value > 0
  end
  return cache[itemString]
end

local function InGroups(path, groups)
  if not path then return false end
  for _, level in ipairs(TSM.GroupLevels(path)) do
    for _, g in ipairs(groups) do
      if level:lower() == g:lower() then return true end
    end
  end
  return false
end

-- Blizzard's item class IDs (Enum.ItemClass) this module names
local CLASS_WEAPON, CLASS_ARMOR, CLASS_QUEST, CLASS_KEY = 2, 4, 12, 13
local GEAR = { [CLASS_WEAPON] = true, [CLASS_ARMOR] = true }

-- Whether this character can disenchant (knows Enchanting's Disenchant spell). Read each time the bags are
-- arranged, so learning Enchanting shows up right away.
local DISENCHANT_SPELL = 13262
function M.CanDisenchant()
  if IsPlayerSpell then return IsPlayerSpell(DISENCHANT_SPELL) and true or false end
  if IsSpellKnown then return IsSpellKnown(DISENCHANT_SPELL) and true or false end
  return true -- can't tell: leave Disenchant as it is
end
M.canDisenchant = true

local function Matches(section, item)
  if section.keyItems and item.isKey then return true end
  if section.quest and item.isQuest then return true end
  if section.gear then
    if item.inSet then return true end
    local de = sectionByKey.de and sectionByKey.de.source
    if item.isBound and GEAR[item.classID] and not (de and Flagged(de, item.itemString)) then return true end
  end
  if section.groups and InGroups(item.group, section.groups) then return true end
  if section.grouped and item.group then return true end
  if section.source and Flagged(section.source, item.itemString) then return true end
  -- Vendor also takes soulbound items flagged for DE on a character without Enchanting: they can't be mailed
  -- to a DE alt, so selling is what's left
  if section.boundDE and item.isBound and not M.canDisenchant then
    local de = sectionByKey.de and sectionByKey.de.source
    if de and Flagged(de, item.itemString) then return true end
  end
  return false
end

local CHECK_ORDER = {}
for _, s in ipairs(M.SECTIONS) do CHECK_ORDER[#CHECK_ORDER + 1] = s end
table.sort(CHECK_ORDER, function(a, b) return a.check < b.check end)

-- The key of the section an item goes in, or nil (only in All items)
function M.SectionOf(item)
  for _, s in ipairs(CHECK_ORDER) do
    if Matches(s, item) then return s.key end
  end
end

-- Sources a section needs that TSM doesn't have: { "zpostaucnow", ... }
function M.MissingSources()
  local out = {}
  for _, s in ipairs(M.SECTIONS) do
    if s.source and not TSM.IsPriceValid(s.source) then out[#out + 1] = s.source end
  end
  return out
end

-- Bag slots holding an item from one of your equipment sets: { ["bag:slot"] = true }
function M.SetSlots()
  local out = {}
  local sets = C_EquipmentSet
  if not (sets and sets.GetEquipmentSetIDs and sets.GetItemLocations) then return out end
  for _, setID in ipairs(sets.GetEquipmentSetIDs() or {}) do
    for _, loc in pairs(sets.GetItemLocations(setID) or {}) do
      if type(loc) == "number" and loc ~= -1 and loc ~= 0 and loc ~= 1 then
        local bags, slot, bag
        if EquipmentManager_GetLocationData then
          local d = EquipmentManager_GetLocationData(loc)
          if type(d) == "table" then bags, slot, bag = d.isBags, d.slot, d.bag end
        elseif EquipmentManager_UnpackLocation then
          local r = { EquipmentManager_UnpackLocation(loc) } -- player, bank, bags, voidStorage, slot, bag
          bags, slot, bag = r[3], r[5], r[6]
        end
        if bags and bag and slot then out[bag .. ":" .. slot] = true end
      end
    end
  end
  return out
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
function M.BankIDs()
  local ids, bi = {}, Enum and Enum.BagIndex
  if bi and bi.CharacterBankTab_1 then
    for i = 1, 9 do
      local id = bi["CharacterBankTab_" .. i]
      if id then ids[#ids + 1] = id end
    end
    return ids
  end
  ids[1] = BANK_CONTAINER or -1
  for i = 1, NUM_BANKBAGSLOTS or 7 do ids[#ids + 1] = (NUM_BAG_SLOTS or 4) + i end
  return ids
end

local function ItemFromSlot(bag, slot, info, order)
  local link = info.hyperlink
  local itemID = info.itemID or tonumber(link:match("item:(%d+)")) or 0
  local classID, subclassID
  if C_Item and C_Item.GetItemInfoInstant then
    local _, _, _, _, _, c, s = C_Item.GetItemInfoInstant(link)
    classID, subclassID = c, s
  end
  local itemString = TSM.ItemString(link)
  local isQuest = classID == CLASS_QUEST
  if not isQuest and C_Container.GetContainerItemQuestInfo then
    local q = C_Container.GetContainerItemQuestInfo(bag, slot)
    isQuest = type(q) == "table" and (q.isQuestItem or q.questID) and true or false
  end
  return {
    bag = bag, slot = slot, key = bag .. ":" .. slot, link = link, itemID = itemID, itemString = itemString,
    count = info.stackCount or 1, quality = info.quality or -1,
    name = (link:match("%[(.-)%]") or ""):lower(),
    classID = classID, rank = CLASS_ORDER[classID or -1] or 99, subclassID = subclassID or 0,
    isBound = info.isBound and true or false, isQuest = isQuest,
    isKey = classID == CLASS_KEY or M.IsKeyring(bag),
    group = itemString and TSM.GroupPath(itemString) or nil,
    order = order,
  }
end

-- Bags that only hold some items (reagent bag, soul bag, quiver / ammo pouch, herb / enchanting bags...): the
-- game gives them a bag family; the reagent bag always counts
M.specialBags = {} -- bag -> true, from the last bags scan (their empty slots show the bag's icon)
function M.IsSpecialBag(bag)
  if M.IsReagentBag(bag) then return true end
  if not C_Container.GetContainerNumFreeSlots then return false end
  local _, family = C_Container.GetContainerNumFreeSlots(bag)
  return type(family) == "number" and family ~= 0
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
      local key = bag .. ":" .. slot
      if not keyring then scan.all[#scan.all + 1] = key end
      local info = C_Container.GetContainerItemInfo(bag, slot)
      if info and info.hyperlink then
        local item = ItemFromSlot(bag, slot, info, #scan.items + 1)
        item.inSet = inSet[key] or false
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

local function ArrangeAll(state, scan, sort)
  local exists = {}
  for _, key in ipairs(scan.all) do exists[key] = true end
  if sort or not state.allOrder then
    local items = {}
    for _, item in ipairs(scan.items) do
      if exists[item.key] then items[#items + 1] = item end -- (not the keyring)
    end
    table.sort(items, M.Before)
    local list = {}
    for _, item in ipairs(items) do list[#list + 1] = item.key end
    -- then the empty slots: normal bags first, then each special bag's (reagent, soul, quiver...) together
    local special = scan.special or {}
    for _, key in ipairs(scan.all) do
      if not scan.byKey[key] and not special[tonumber(key:match("^(-?%d+):"))] then list[#list + 1] = key end
    end
    for _, key in ipairs(scan.all) do
      if not scan.byKey[key] and special[tonumber(key:match("^(-?%d+):"))] then list[#list + 1] = key end
    end
    state.allOrder = list
    return
  end
  local kept, list = {}, {}
  for _, key in ipairs(state.allOrder) do
    if exists[key] then
      list[#list + 1] = key
      kept[key] = true
    end
  end
  for _, key in ipairs(scan.all) do -- a new bag's (or bank tab's) slots
    if not kept[key] then list[#list + 1] = key end
  end
  state.allOrder = list
end

function M.Arrange(state, scan, sort)
  M.canDisenchant = M.CanDisenchant()
  ArrangeAll(state, scan, sort)
  for _, item in ipairs(scan.items) do item.section = M.SectionOf(item) end
  local order = {}
  for _, s in ipairs(M.SECTIONS) do order[s.key] = {} end
  if sort or not state.order then
    local lists = {}
    for _, s in ipairs(M.SECTIONS) do lists[s.key] = {} end
    for _, item in ipairs(scan.items) do
      if item.section then table.insert(lists[item.section], item) end
    end
    for key, list in pairs(lists) do
      table.sort(list, M.Before)
      for _, item in ipairs(list) do table.insert(order[key], item.key) end
    end
  else
    -- Between sorts every square keeps its spot: a sold / moved item leaves its (now empty) slot's square;
    -- if another section's item lands in that slot, a placeholder square ("x:N") holds the spot instead
    local exists, placed = {}, {}
    for _, key in ipairs(scan.all) do exists[key] = true end
    state.holeN = state.holeN or 0
    local function Hole()
      state.holeN = state.holeN + 1
      return "x:" .. state.holeN
    end
    for sectionKey, keys in pairs(state.order) do
      local list = order[sectionKey]
      if list then
        for _, key in ipairs(keys) do
          local item = scan.byKey[key]
          if M.IsHole(key) then
            list[#list + 1] = key
          elseif item and item.section == sectionKey and not placed[key] then
            list[#list + 1] = key
            placed[key] = true
          elseif not item and exists[key] and not placed[key] then
            list[#list + 1] = key -- emptied: its square stays (drop something back on it)
            placed[key] = true
          else
            list[#list + 1] = Hole()
          end
        end
      end
    end
    -- New items take the first open square (placeholder or empty slot) in their section, else go at the end
    for _, item in ipairs(scan.items) do
      if item.section and not placed[item.key] then
        local list, filled = order[item.section], false
        for i, key in ipairs(list) do
          if M.IsHole(key) or not scan.byKey[key] then
            list[i] = item.key
            filled = true
            break
          end
        end
        if not filled then list[#list + 1] = item.key end
        placed[item.key] = true
      end
    end
  end
  state.order = order
  return order
end

-- A placeholder square (a spot kept for an item that left; not a bag slot)
function M.IsHole(key)
  return type(key) == "string" and key:sub(1, 2) == "x:"
end

-- How many items a section's order holds (not its open squares)
function M.CountItems(scan, keys)
  local n = 0
  for _, key in ipairs(keys) do
    if scan.byKey[key] then n = n + 1 end
  end
  return n
end

-- Whether an item matches a search (lowercase, trimmed): its name or its TSM group
function M.MatchesSearch(item, text)
  if not text or text == "" then return true end
  if item.name:find(text, 1, true) then return true end
  return item.group ~= nil and item.group:lower():gsub("`", " > "):find(text, 1, true) ~= nil
end

-- ============================================================================
-- Slot facts the windows show (new loot, unusable items, a bag's icon)
-- ============================================================================

-- Items you can't use (gear for another class or armor type, too low level, broken; recipes you can't learn or
-- already know; potions and other items above your level or skill): its tooltip has a red line, the way the
-- game marks it. Not counted: red lines that don't stop you using it (can't scrap / disenchant, can't swap in
-- combat). Remembered per item link; forgotten when you level up.
local unusableCache = {}
local function IsRed(c)
  return type(c) == "table" and type(c.r) == "number" and c.r > 0.99 and (c.g or 1) < 0.2 and (c.b or 1) < 0.2
end
local HARMLESS = {}
for _, name in ipairs({ "ITEM_SCRAPABLE_NOT", "CANNOT_UNEQUIP_COMBAT", "ITEM_DISENCHANT_NOT_DISENCHANTABLE" }) do
  if type(_G[name]) == "string" then HARMLESS[_G[name]] = true end
end

function M.IsUnusable(bag, slot, link)
  if type(link) ~= "string" or not (C_TooltipInfo and C_TooltipInfo.GetBagItem) then return false end
  if unusableCache[link] ~= nil then return unusableCache[link] end
  local data = C_TooltipInfo.GetBagItem(bag, slot)
  if type(data) ~= "table" or type(data.lines) ~= "table" then return false end -- not loaded yet: ask again later
  local red = false
  for _, row in ipairs(data.lines) do
    if (IsRed(row.leftColor) and not HARMLESS[row.leftText]) or IsRed(row.rightColor) then
      red = true
      break
    end
  end
  unusableCache[link] = red
  return red
end

function M.ForgetUnusable()
  unusableCache = {}
end

function M.IsNewItem(bag, slot)
  return M.db.global.newItemGlow ~= false and C_NewItems and C_NewItems.IsNewItem
    and C_NewItems.IsNewItem(bag, slot) and true or false
end

-- A bag's own icon (for its empty slots), or a plain bag icon
M.BAG_ICON = "Interface\\Icons\\INV_Misc_Bag_08"
function M.BagIcon(bag)
  local inv = C_Container.ContainerIDToInventoryID and C_Container.ContainerIDToInventoryID(bag)
  local tex = inv and GetInventoryItemTexture and GetInventoryItemTexture("player", inv)
  return tex or M.BAG_ICON
end

-- ============================================================================
-- Gold (the bottom right of both windows)
-- ============================================================================

-- Copper as text with coin icons (the game's own helper, else TSM's)
function M.MoneyText(copper)
  if GetMoneyString then return GetMoneyString(copper, true) end
  return TSM.Money(copper)
end

-- This character's gold as text
function M.Money()
  return M.MoneyText(GetMoney and GetMoney() or 0)
end

-- Gold on every character of this realm + faction (from TSM's saved data; this character's is live):
-- realmFaction, { { name, copper, me }, ... } richest first (characters with none left out), total
function M.Gold()
  local rf, me = Core.RealmFaction(), Core.PlayerFullName()
  local live = GetMoney and GetMoney() or nil
  local list, found = {}, false
  for _, c in ipairs(TSM.CharacterGold(rf)) do
    if c.name == me then
      found = true
      list[#list + 1] = { name = c.name, copper = live or c.copper, me = true }
    elseif c.copper > 0 then
      list[#list + 1] = { name = c.name, copper = c.copper }
    end
  end
  if not found and live then list[#list + 1] = { name = me, copper = live, me = true } end
  table.sort(list, function(a, b)
    if a.copper ~= b.copper then return a.copper > b.copper end
    return a.name < b.name
  end)
  local total = 0
  for _, c in ipairs(list) do total = total + c.copper end
  return rf, list, total
end

-- ============================================================================
-- Bank tabs: buying the next one (Blizzard's own secure purchase script does the confirm and the buy)
-- ============================================================================

function M.BankType()
  return Enum and Enum.BankType and Enum.BankType.Character
end

function M.CanBuyBankTab()
  local bt = M.BankType()
  if not (bt and C_Bank and C_Bank.CanPurchaseBankTab) then return false end
  if C_Bank.HasMaxBankTabs and C_Bank.HasMaxBankTabs(bt) then return false end
  return C_Bank.CanPurchaseBankTab(bt) and true or false
end

function M.BankTabCost()
  local bt = M.BankType()
  if not (bt and C_Bank) then return nil end
  if C_Bank.FetchNextPurchasableBankTabData then
    local d = C_Bank.FetchNextPurchasableBankTabData(bt)
    return type(d) == "table" and d.tabCost or nil
  end
  if C_Bank.FetchNextPurchasableBankTabCost then return C_Bank.FetchNextPurchasableBankTabCost(bt) end
end

-- ============================================================================
-- Bank bag slots (WoW Forever). There, a bank "tab" you buy is a bag slot: tab 1 is the bank itself, and
-- every tab after it only has slots once a bag sits in it. The game keeps those bags as items in their own
-- container (Enum.BagIndex.Characterbanktab), the bag of tab N in its slot N, so a normal item button on
-- that slot takes a dropped bag and gives it back (the game's own drag and drop).
-- On clients where bank tabs are real tabs (retail) there are no bag slots, and all of this is empty.
-- ============================================================================

local FIRST_BANK_BAG_TAB = 2 -- tab 1 is the bank itself

-- Whether this client's bank tabs are bag slots
function M.BankTabsAreBags()
  return C_Bank ~= nil and C_Bank.ShouldUsePlayerBagsInBank ~= nil and C_Bank.ShouldUsePlayerBagsInBank()
    and Enum.BagIndex ~= nil and Enum.BagIndex.Characterbanktab ~= nil or false
end

-- The container the bank's bags sit in as items (nil where bank tabs aren't bag slots)
function M.BankBagContainer()
  return M.BankTabsAreBags() and Enum.BagIndex.Characterbanktab or nil
end

-- The purchased bank bag slots, as squares the window can show: { "container:slot", ... } (the same
-- "bag:slot" keys every other square uses; empty ones too). {} when the bank has none.
function M.BankBagSlots()
  local out = {}
  local bt, container = M.BankType(), M.BankBagContainer()
  if not (bt and container and C_Bank.FetchPurchasedBankTabData) then return out end
  local tabs = C_Bank.FetchPurchasedBankTabData(bt)
  for index = FIRST_BANK_BAG_TAB, type(tabs) == "table" and #tabs or 0 do
    out[#out + 1] = container .. ":" .. index
  end
  return out
end

-- ============================================================================
-- Start up
-- ============================================================================

ns.Suite.AddCommand("bags", M, "RoboTools Bags: open or close your bags", function() M.Toggle() end)

function M:OnEnable()
  M.CreateOptions()
  M.EnableBags()
end
