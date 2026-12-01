-- TSM Bags (RoboTools TSM Suite module): your bags in sections by what TSM says to do with each item
-- (AH / Disenchant / Vendor / Other / DNS + Ungrouped), each section ordered by item type, with search and a
-- Sort button. It's only a view: items never move in your real bags, so sorting is instant.
-- Blizzard's own item buttons (ContainerFrameItemButtonTemplate) do the clicking, so using, selling, mail
-- attach, splitting and dragging work like the default bags.
-- Files: Bags.lua (settings, sections, order), Window.lua (the window, taking over B), Options.lua (its page).

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

-- ============================================================================
-- Saved settings: RoboTools_TSMSuiteDB.modules.TSMBags (account-wide)
--   schema = 1 (1: first saved settings)
--   global.autoSort = "open" (sort when the bags open) / "button" (only the Sort button) / "live" (whenever
--     the bags change)
--   global.point = { point, x, y }: where the window was dragged (nil = the default spot)
-- ============================================================================

local M = Core:NewModule("TSMBags", {
  title = "TSM Bags",
  description = "Your bags in sections by what TSM says to do with each item.",
  schema = 1,
  migrations = {},
  profiles = false,
  defaults = { global = { autoSort = "open" }, profile = {} },
})
ns.TSMBags = M

M.SORT_MODES = { "open", "button", "live" }
M.SORT_LABELS = { open = "When the bags open", button = "Only with the Sort button", live = "Whenever the bags change" }

-- Other bag addons: TSM Bags stays out of the way while one of these is on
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
-- Sections, in the order they're shown. `check` is the order they're matched in (lowest first): an item
-- goes in the first one that matches, so keys, quest items and DNS always win, Vendor beats DE and AH (like
-- Group Mail Fix), and soulbound gear never lands in AH. Rules: source = a TSM source (> 0 = in), groups =
-- TSM group names (any level of the item's group path), grouped / ungrouped, quest, keyItems, boundGear.
-- ============================================================================

M.DEFAULT_SECTIONS = {
  { key = "ah", label = "AH", source = "zpostaucnow", check = 7 },
  { key = "de", label = "Disenchant", source = "zdenow", check = 5 },
  { key = "vendor", label = "Vendor", source = "zvendornow", check = 4 },
  { key = "gear", label = "Soulbound gear", boundGear = true, check = 6 },
  { key = "other", label = "Other", grouped = true, check = 8 },
  { key = "quest", label = "Quest", quest = true, check = 2 },
  { key = "keys", label = "Keys", keyItems = true, check = 1 },
  { key = "dns", label = "DNS", groups = { "DNS" }, check = 3 },
  { key = "ungrouped", label = "Ungrouped", ungrouped = true, check = 9 },
}
M.EMPTY_LABEL = "Empty"

function M.Sections()
  return M.DEFAULT_SECTIONS
end

local flagCache = {} -- source -> itemString -> true / false, cleared each time the bags are sorted

function M.ClearCache()
  flagCache = {}
end

local function Flagged(source, itemString)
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

local GEAR = { [2] = true, [4] = true } -- Weapon, Armor

local function Matches(section, item)
  if section.keyItems and item.isKey then return true end
  if section.quest and item.isQuest then return true end
  if section.boundGear and item.isBound and GEAR[item.classID] then return true end
  if section.groups and InGroups(item.group, section.groups) then return true end
  if section.ungrouped and not item.group then return true end
  if section.grouped and item.group then return true end
  if section.source and Flagged(section.source, item.itemString) then return true end
  return false
end

-- Section indexes in the order they're matched
local function CheckOrder(sections)
  local idx = {}
  for i in ipairs(sections) do idx[i] = i end
  table.sort(idx, function(a, b)
    local ca, cb = sections[a].check or a, sections[b].check or b
    if ca ~= cb then return ca < cb end
    return a < b
  end)
  return idx
end

-- The index of the section an item goes in (the last one shown if none match)
function M.SectionOf(item, sections)
  sections = sections or M.Sections()
  for _, i in ipairs(CheckOrder(sections)) do
    if Matches(sections[i], item) then return i end
  end
  return #sections
end

-- Sources a section needs that TSM doesn't have: { "zpostaucnow", ... }
function M.MissingSources(sections)
  local out = {}
  for _, s in ipairs(sections or M.Sections()) do
    if s.source and not TSM.IsPriceValid(s.source) then out[#out + 1] = s.source end
  end
  return out
end

-- ============================================================================
-- Item types: the order inside a section
-- ============================================================================

-- Blizzard item class IDs (Enum.ItemClass) in the order they're shown
local CLASS_ORDER = {
  [2] = 1, -- Weapon
  [4] = 2, -- Armor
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
  [12] = 12, -- Quest
  [13] = 13, -- Key
  [15] = 14, -- Miscellaneous
  [17] = 15, -- Battle Pet
}
M.CLASS_ORDER = CLASS_ORDER

function M.Before(a, b)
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
  local reagent = Constants and Constants.InventoryConstants and Constants.InventoryConstants.NumReagentBagSlots or 0
  for bag = 0, (NUM_BAG_SLOTS or 4) + reagent do ids[#ids + 1] = bag end
  if Enum and Enum.BagIndex and Enum.BagIndex.Keyring then ids[#ids + 1] = Enum.BagIndex.Keyring end
  return ids
end

function M.IsReagentBag(bag)
  local reagent = Constants and Constants.InventoryConstants and Constants.InventoryConstants.NumReagentBagSlots or 0
  return reagent > 0 and bag > (NUM_BAG_SLOTS or 4) and bag <= (NUM_BAG_SLOTS or 4) + reagent
end

function M.IsKeyring(bag)
  return Enum and Enum.BagIndex and bag == Enum.BagIndex.Keyring or false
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
  local isQuest = classID == 12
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
    isKey = classID == 13 or M.IsKeyring(bag),
    group = itemString and TSM.GroupPath(itemString) or nil,
    order = order,
  }
end

-- What's in the bags now: { items = { ... }, byKey = { ["bag:slot"] = item }, empty = { "bag:slot", ... }
-- (bags, then the reagent bag; not the keyring), free, reagentFree, slots }
function M.Scan()
  local scan = { items = {}, byKey = {}, empty = {}, free = 0, reagentFree = 0, slots = 0 }
  local reagentEmpty = {}
  for _, bag in ipairs(M.BagIDs()) do
    local n = C_Container.GetContainerNumSlots(bag) or 0
    for slot = 1, n do
      scan.slots = scan.slots + 1
      local info = C_Container.GetContainerItemInfo(bag, slot)
      if info and info.hyperlink then
        local item = ItemFromSlot(bag, slot, info, #scan.items + 1)
        scan.items[#scan.items + 1] = item
        scan.byKey[item.key] = item
      elseif M.IsReagentBag(bag) then
        scan.reagentFree = scan.reagentFree + 1
        reagentEmpty[#reagentEmpty + 1] = bag .. ":" .. slot
      elseif not M.IsKeyring(bag) then
        scan.free = scan.free + 1
        scan.empty[#scan.empty + 1] = bag .. ":" .. slot
      end
    end
  end
  for _, key in ipairs(reagentEmpty) do scan.empty[#scan.empty + 1] = key end
  return scan
end

-- ============================================================================
-- The order on screen: { [section index] = { "bag:slot", ... } }. Sorting rebuilds it; otherwise items keep
-- their spots, items that left are dropped and new ones go at the end of their section (nothing moves
-- under the cursor).
-- ============================================================================

M.order = nil

function M.Arrange(scan, sort)
  local sections = M.Sections()
  local where = {}
  for _, item in ipairs(scan.items) do
    item.section = M.SectionOf(item, sections)
    where[item.key] = item.section
  end
  local order = {}
  for i = 1, #sections do order[i] = {} end
  if sort or not M.order then
    local lists = {}
    for i = 1, #sections do lists[i] = {} end
    for _, item in ipairs(scan.items) do table.insert(lists[item.section], item) end
    for i, list in ipairs(lists) do
      table.sort(list, M.Before)
      for _, item in ipairs(list) do table.insert(order[i], item.key) end
    end
  else
    local placed = {}
    for i, keys in ipairs(M.order) do
      for _, key in ipairs(keys) do
        if where[key] == i and order[i] then
          table.insert(order[i], key)
          placed[key] = true
        end
      end
    end
    for _, item in ipairs(scan.items) do
      if not placed[item.key] then table.insert(order[item.section], item.key) end
    end
  end
  M.order = order
  return order
end

-- Whether an item matches a search (lowercase, trimmed): its name or its TSM group
function M.MatchesSearch(item, text)
  if not text or text == "" then return true end
  if item.name:find(text, 1, true) then return true end
  return item.group ~= nil and item.group:lower():gsub("`", " > "):find(text, 1, true) ~= nil
end

-- ============================================================================
-- Start up
-- ============================================================================

ns.Suite.AddCommand("bags", M, "TSM Bags: open or close your bags", function() M.Toggle() end)

function M:OnEnable()
  M.CreateOptions()
  M.EnableBags()
end
