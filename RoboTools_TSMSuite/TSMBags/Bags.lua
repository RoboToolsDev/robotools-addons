-- RoboTools Bags (RoboTools TSM Suite module; key and folder TSMBags): your bags (and your bank, in the same
-- window design) with quick-access sections on top (Equipment, DNS, the AH / Disenchant / Vendor flags, ...)
-- and an "All items" grid below that always shows every slot in its real bag spot, so nothing shifts when you
-- sell or loot. Items shown in an open section above are dimmed in All items; fold a section (click its
-- header) and its items show normally down there again.
-- It's only a view: items never move in your real bags, so sorting is instant. Blizzard's own item buttons
-- (ContainerFrameItemButtonTemplate) do the clicking, so using, selling, mail attach, splitting and dragging
-- work like the default bags (an item shown twice has two buttons for the same slot; both work).
-- The one thing that does move real items is the Sort button's tidy (Tidy.lua): stacks combine, special bags
-- fill first, then one bag at a time.
-- Files: Bags.lua (settings, sections, order), Tidy.lua (the Sort button's tidy of the real bags), Window.lua
-- (the window, taking over B), Options.lua (its page).

local _, ns = ...
local Core = ns.Core
local TSM, Item = Core.TSM, Core.Item

-- ============================================================================
-- Saved settings: RoboTools_TSMSuiteDB.modules.TSMBags (account-wide)
--   schema = 2 (1: first saved settings; 2: your own sections and containers)
--   global.customSections = { { key = "g1", group = "Sell`Herbs", label = "Herbs" }, ... }: your own sections,
--     one per TSM group you picked (group = its TSM group path; its subgroups count too)
--   global.containers = { { key = "actions", label = "AH / Disenchant / Vendor", parts = { "ah", "de", "vendor" } },
--     ... }: boxes that hold several sections side by side and fold as one. The built-in one is the first.
--   global.nextId = the number the last new section or container got in its key ("g3", "c4")
--   global.hidden = { [built-in section key] = true }: built-in sections the player turned off (missing =
--     none). A turned-off section matches nothing and isn't shown; it keeps its place in a container, so it
--     comes back there.
--   global.labels = { [built-in section key or "all"] = name }: the player's names for built-in rows (missing =
--     the default name)
--   global.autoSort = "open" (sort when the bags open) / "button" (only the Sort button); read it with
--     M.SortMode()
--   global.tidy = false when "Sorting also tidies your real bags" is off (missing = on; Tidy.lua)
--   global.point = { point, x, y }: where the window was dragged (nil = the default spot)
--   global.order = { unit key, ... }: the player's section order (nil = the default; units it doesn't list
--     go in at their default spot)
--   global.collapsed = { [unit key] = true / false }: sections folded (true) or opened (false) by clicking
--     their header (bags); global.bankCollapsed the same for the bank. A new player starts with FOLDED.
--   global.bankPoint = { point, x, y }: where the bank window was dragged
--   global.newItemGlow = false when "Highlight newly looted items" is off (missing = on)
--   global.refusingBags = { [bag item ID] = true }: bags (a Box of Souls, a quiver...) that read as normal bags
--     but refused an item the tidy put in them; the tidy never puts anything in them again (missing = none;
--     Tidy.lua). /robotools dev bags reset empties it.
-- ============================================================================

-- The container every player starts with: the three flag sections side by side. It's saved like any other, so
-- it can be renamed, emptied or deleted.
local FLAGS_CONTAINER = { key = "actions", label = "AH / Disenchant / Vendor", parts = { "vendor", "ah", "de" } }
local OLD_FLAGS_ORDER = { "ah", "de", "vendor" } -- how 1.4.0 drew them (kept for players who had it)

-- What a new player starts with folded: the sections you look in now and then, so the window opens on what
-- you act on (the flag sections, Other and All items). Saved as true = folded, false = opened by the player.
local FOLDED = { gear = true, dns = true, quest = true, keys = true }
local BANK_FOLDED = { quest = true }

local M = Core:NewModule("TSMBags", {
  title = "RoboTools Bags",
  description = "Your bags with TSM-sorted sections on top and every slot in place below.",
  schema = 2,
  migrations = {
    -- 2: sections and containers the player makes. The flag container was built in before; now it's saved,
    -- under the same key, so the saved order and folds still fit.
    -- A player who had Bags before keeps what they saw: the flag sections in their old order, and nothing
    -- newly folded (a new install has no global table yet here, and starts on the defaults below).
    [2] = function(saved)
      local hadBagsBefore = saved.global ~= nil
      saved.global = saved.global or {}
      local global = saved.global
      if type(global.customSections) ~= "table" then global.customSections = {} end
      if type(global.containers) ~= "table" then
        global.containers = { Core.Copy(FLAGS_CONTAINER) }
        if hadBagsBefore then global.containers[1].parts = Core.Copy(OLD_FLAGS_ORDER) end
      end
      if hadBagsBefore then
        -- (what a new install starts folded is saved as "opened" for them, so nothing folds on its own)
        for setting, startsFolded in pairs({ collapsed = FOLDED, bankCollapsed = BANK_FOLDED }) do
          if type(global[setting]) ~= "table" then global[setting] = {} end
          for unitKey in pairs(startsFolded) do
            if global[setting][unitKey] == nil then global[setting][unitKey] = false end
          end
        end
      end
    end,
  },
  profiles = false,
  -- (global.sizes[window name] = { width, height }: a window's size once it's resized with its corner grip)
  defaults = { global = { autoSort = "open", collapsed = FOLDED, bankCollapsed = BANK_FOLDED, sizes = {} },
    profile = {} },
})
ns.TSMBags = M

-- A slot key names one bag slot as text, "bag:slot" ("0:5"): what every list of squares in this module holds
function M.SlotKey(bag, slot)
  return bag .. ":" .. slot
end

-- A slot key's bag and slot, as numbers (a bag ID can be negative: the old bank, the keyring)
function M.BagAndSlot(slotKey)
  local bag, slot = slotKey:match("^(-?%d+):(%d+)$")
  return tonumber(bag), tonumber(slot)
end

M.SORT_MODES = { "open", "button" }
M.SORT_LABELS = { open = "When the bags open", button = "Only with the Sort button" }

-- The auto-sort setting ("open" for anything else, like the "live" mode earlier dev builds had)
function M.SortMode()
  return M.SORT_LABELS[M.db.global.autoSort] and M.db.global.autoSort or "open"
end

-- Other bag addons: RoboTools Bags stays out of the way while one of these is on
M.OTHER_BAG_ADDONS = { "Baganator", "Bagnon", "AdiBags", "ArkInventory", "BetterBags", "Combuctor", "Inventorian",
  "LiteBag", "Sorted", "OneBag3", "ElvUI" }
-- A whole UI that only has bags as one part: it counts only while its bags are on, and it's never offered to be
-- turned off (its own bag setting is)
local ELVUI = "ElvUI"

-- Whether ElvUI's own bags are on (its settings: ElvUI[1].private.bags.enable; on when they can't be read)
local function ElvUIBagsOn()
  local engine = type(ElvUI) == "table" and ElvUI[1]
  local saved = type(engine) == "table" and type(engine.private) == "table" and engine.private.bags
  if type(saved) ~= "table" or saved.enable == nil then return true end
  return saved.enable and true or false
end

-- The name of another bag addon that's on, or nil
function M.OtherBagAddon()
  local isAddOnLoaded = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded
  if not isAddOnLoaded then return nil end
  for _, name in ipairs(M.OTHER_BAG_ADDONS) do
    if isAddOnLoaded(name) and (name ~= ELVUI or ElvUIBagsOn()) then return name end
  end
end

-- Whether that addon can be turned off from here (not ElvUI: its bag setting is the switch)
function M.CanTurnOff(name)
  return name ~= nil and name ~= ELVUI
end

-- What to tell a player whose bags didn't change: which addon has them, and what to do. nil when none does.
function M.OtherBagAddonNote()
  local other = M.otherAddon or M.OtherBagAddon()
  if not other then return nil end
  if not M.CanTurnOff(other) then
    return ("%s's bags are on, so RoboTools Bags stays out of the way. Turn off ElvUI's bags in its settings " ..
      "(/ec > Bags) to use it."):format(other)
  end
  return ("%s is on, so RoboTools Bags stays out of the way. Turn %s off to use it."):format(other, other)
end

M.spec.statusNote = M.OtherBagAddonNote -- (the Suite page's module list adds it to this module's tooltip)

-- Turns that addon off for every character on the account (the game's own switch, as in the AddOns list with
-- "All characters" picked). It takes effect after the reload the caller does. Returns whether it could.
function M.TurnOffOtherBagAddon(name)
  if not M.CanTurnOff(name) then return false end
  local disable = (C_AddOns and C_AddOns.DisableAddOn) or DisableAddOn
  if not disable then return false end
  disable(name) -- (no character given: every character)
  return true
end

-- ============================================================================
-- Sections: the rules an item is matched against. `check` is the order (lowest first): an item goes in the
-- first one that matches, so keys and quest items always win, Equipment (items you put in a TSM group named
-- Equipment, and equipment set items) comes next, DNS beats every flag, and Vendor beats DE and AH (like Group
-- Mail Fix). Being soulbound gear doesn't put an item in Equipment: it follows its flags like anything else.
-- The flag sections follow the core's rule (Core.Item.Suggestions): a DE flag on something that can't be
-- disenchanted (an enchanting mat) goes to AH, or Vendor when soulbound; on a character without Enchanting,
-- soulbound items flagged for DE go to Vendor.
-- An item no section matches is only in All items. Rules: source = a TSM source (> 0 = in), groups = TSM
-- group names (any level of the item's group path), path = one TSM group and its subgroups (your own
-- sections), grouped, quest, keyItems, sets (equipment set items). small = smaller squares (Keys, so the
-- window stays compact).
--
-- M.SECTIONS are the built-in ones; the player can turn any of them off (global.hidden) and put it back
-- later. The player adds their own, one per TSM group they pick; those are checked
-- after DNS and before the flags (a group you picked on purpose beats what the flags say), the deeper group
-- first when two of them overlap (Sell and Sell`Herbs).
-- ============================================================================

local SOURCES, DNS = Core.Config.SOURCES, Core.Config.DNS_GROUP -- the guide's (Core/Config.lua)
local CUSTOM_CHECK = 4.5 -- where the player's own sections are checked: after DNS (4), before Vendor (5)
-- ...except one for a group inside a DNS group (DNS > Resupply > Food and Water): it's more specific than DNS,
-- so it's checked just before DNS (and still after Equipment), or its section would always stay empty
local INSIDE_DNS_CHECK = 3.5

-- Whether a group sits inside a DNS group (a DNS level above its own, at any depth)
local function InsideDNS(path)
  local levels = TSM.GroupLevels(path)
  for index = 1, #levels - 1 do
    if levels[index]:lower() == DNS:lower() then return true end
  end
  return false
end
M.SECTIONS = {
  { key = "gear", label = "Equipment", sets = true, groups = { Core.Config.EQUIPMENT_GROUP }, check = 3 },
  { key = "dns", label = DNS, groups = { DNS }, check = 4 },
  { key = "ah", label = "AH", source = SOURCES.ah, check = 7 },
  { key = "de", label = "Disenchant", source = SOURCES.de, check = 6 },
  { key = "vendor", label = "Vendor", source = SOURCES.vendor, check = 5 },
  { key = "other", label = "Other", grouped = true, check = 8 },
  { key = "quest", label = "Quest", quest = true, check = 2 },
  { key = "keys", label = "Keys", keyItems = true, check = 1, small = true },
}

-- The built-in sections' own names (global.labels[key] renames one on screen; its key never changes)
local DEFAULT_LABELS = {}
for _, section in ipairs(M.SECTIONS) do DEFAULT_LABELS[section.key] = section.label end

-- What each built-in row is tied to, for the settings list (like a section's TSM group path)
M.BUILT_IN_NOTES = {
  gear = "Built-in: equipment sets and TSM group " .. Core.Config.EQUIPMENT_GROUP,
  dns = "Built-in: TSM group " .. DNS,
  ah = "Built-in: TSM flag " .. SOURCES.ah,
  de = "Built-in: TSM flag " .. SOURCES.de,
  vendor = "Built-in: TSM flag " .. SOURCES.vendor,
  other = "Built-in: any other grouped item",
  quest = "Built-in: quest items",
  keys = "Built-in: keys and the keyring",
  all = "Built-in: every slot",
}

-- Every section that's on (the built-in ones the player hasn't turned off, then the player's), by key, and in
-- the order they're checked. Filled by M.Rebuild, which runs at login and after every change to the player's
-- sections or containers.
local sections, sectionByKey, checkOrder = {}, {}, {}
M.sectionByKey = sectionByKey

-- The module's account-wide saved settings, or nil until they're loaded
local function Saved()
  return M.db and M.db.global
end

-- The built-in sections the player turned off: { [key] = true } (saved)
local function Hidden()
  local saved = Saved()
  if not saved then return {} end
  if type(saved.hidden) ~= "table" then saved.hidden = {} end
  return saved.hidden
end

-- The player's names for built-in rows: { [key] = name } (saved; missing = the default name)
local function Labels()
  local saved = Saved()
  if not saved then return {} end
  if type(saved.labels) ~= "table" then saved.labels = {} end
  return saved.labels
end

function M.AllSections()
  return sections
end

-- The player's own sections and containers, as saved (the built-in container until the settings are loaded)
function M.CustomSections()
  local saved = Saved()
  if not saved then return {} end
  if type(saved.customSections) ~= "table" then saved.customSections = {} end
  return saved.customSections
end

function M.Containers()
  local saved = Saved()
  if not saved then return { FLAGS_CONTAINER } end
  if type(saved.containers) ~= "table" then saved.containers = {} end
  return saved.containers
end

-- "Sell`Herbs" -> "Herbs": a TSM group's own name, the default label of its section
local function GroupName(path)
  local levels = TSM.GroupLevels(path)
  return levels[#levels] or path
end

local function RebuildSections()
  sections, checkOrder = {}, {}
  for key in pairs(sectionByKey) do sectionByKey[key] = nil end
  local function Add(section)
    section.index = #sections + 1
    sections[section.index] = section
    sectionByKey[section.key] = section
    checkOrder[section.index] = section
  end
  local hidden, labels = Hidden(), Labels()
  for _, section in ipairs(M.SECTIONS) do
    section.label = type(labels[section.key]) == "string" and labels[section.key] or DEFAULT_LABELS[section.key]
    if not hidden[section.key] then Add(section) end
  end
  for _, custom in ipairs(M.CustomSections()) do -- custom = { key, group, label }, as saved
    if type(custom.key) == "string" and type(custom.group) == "string" and not sectionByKey[custom.key] then
      Add({ key = custom.key, label = custom.label or GroupName(custom.group), path = custom.group, custom = true,
        check = InsideDNS(custom.group) and INSIDE_DNS_CHECK or CUSTOM_CHECK,
        depth = #TSM.GroupLevels(custom.group) })
    end
  end
  -- Lowest check first; of the player's own (same check), the deeper group first; then the order they were added
  table.sort(checkOrder, function(a, b)
    if a.check ~= b.check then return a.check < b.check end
    if (a.depth or 0) ~= (b.depth or 0) then return (a.depth or 0) > (b.depth or 0) end
    return a.index < b.index
  end)
end

-- ============================================================================
-- Units: what's shown, top to bottom (the player can reorder them). A unit is a container (its sections side
-- by side in one box, folding as one), a section that's in no container (a unit of its own, under the
-- section's key), or All items (every slot in its bag spot).
-- Until the player orders them: Equipment and DNS, the containers, any other loose sections (the player's
-- own, or a flag section taken out of its container), then Other, Quest, All items and Keys.
-- ============================================================================

-- (its key stays "all" in saved settings, whatever it's called on screen)
local ALL_ITEMS = { key = "all", label = "Full Inventory", all = true,
  tip = "Every slot, each in its real bag spot, so nothing shifts when you loot or sell. Items already " ..
    "shown in an open section above are dimmed here." }
local FIRST_UNITS, LAST_UNITS = { "gear", "dns" }, { "other", "quest", "all", "keys" }

local defaultUnits, unitByKey, unitOfSection = {}, {}, {}
M.unitOfSection = unitOfSection

function M.DefaultUnits()
  return defaultUnits
end

local ALL_ITEMS_LABEL = ALL_ITEMS.label -- (its default name; the player's, if any, is in global.labels.all)

local function RebuildUnits()
  local savedName = Labels()[ALL_ITEMS.key]
  ALL_ITEMS.label = type(savedName) == "string" and savedName or ALL_ITEMS_LABEL
  defaultUnits = {}
  for key in pairs(unitByKey) do unitByKey[key] = nil end
  for key in pairs(unitOfSection) do unitOfSection[key] = nil end
  -- A unit is { key, label, parts = { the keys of the sections it shows }, container = true for a container }
  -- (All items is { key, label, all = true })
  local function Add(unit)
    if unitByKey[unit.key] then return end
    defaultUnits[#defaultUnits + 1] = unit
    unitByKey[unit.key] = unit
    for _, sectionKey in ipairs(unit.parts or {}) do unitOfSection[sectionKey] = unit end
  end
  -- The containers, each with the sections it really holds (a section is only ever in one)
  local inAContainer, containerUnits = {}, {} -- section key -> true; the containers as units
  for _, container in ipairs(M.Containers()) do -- container = { key, label, parts }, as saved
    if type(container.key) == "string" and not sectionByKey[container.key] and container.key ~= ALL_ITEMS.key then
      local parts = {}
      for _, sectionKey in ipairs(type(container.parts) == "table" and container.parts or {}) do
        if sectionByKey[sectionKey] and not inAContainer[sectionKey] then
          parts[#parts + 1] = sectionKey
          inAContainer[sectionKey] = true
        end
      end
      containerUnits[#containerUnits + 1] = { key = container.key, label = container.label or "Container",
        parts = parts, container = true }
    end
  end
  -- The unit for a key that stands on its own: All items, or a section that's in no container (else nil)
  local function LooseUnit(key)
    if key == ALL_ITEMS.key then return ALL_ITEMS end
    local section = sectionByKey[key]
    if section and not inAContainer[key] then
      return { key = section.key, label = section.label, parts = { section.key } }
    end
  end
  local hasFixedSpot = {} -- the keys FIRST_UNITS and LAST_UNITS place
  for _, key in ipairs(FIRST_UNITS) do hasFixedSpot[key] = true end
  for _, key in ipairs(LAST_UNITS) do hasFixedSpot[key] = true end
  for _, key in ipairs(FIRST_UNITS) do
    local unit = LooseUnit(key)
    if unit then Add(unit) end
  end
  for _, unit in ipairs(containerUnits) do Add(unit) end
  for _, section in ipairs(sections) do
    local unit = not hasFixedSpot[section.key] and LooseUnit(section.key)
    if unit then Add(unit) end
  end
  for _, key in ipairs(LAST_UNITS) do
    local unit = LooseUnit(key)
    if unit then Add(unit) end
  end
end

-- Works the sections and units out again from the saved settings: at login, and after any change to the
-- player's sections or containers. The windows redraw on their own next refresh (the caller asks for it).
function M.Rebuild()
  RebuildSections()
  RebuildUnits()
end
M.Rebuild() -- (the built-in layout, until the saved settings are there)

function M:OnSettingsLoaded()
  M.Rebuild()
end

-- The units in the player's order
function M.Units()
  local savedOrder = M.db and M.db.global.order
  if type(savedOrder) ~= "table" then return defaultUnits end
  local units, listed = {}, {}
  for _, key in ipairs(savedOrder) do
    if unitByKey[key] and not listed[key] then
      units[#units + 1] = unitByKey[key]
      listed[key] = true
    end
  end
  -- a unit the saved order doesn't list (a new section) goes in at its default spot
  for defaultIndex, unit in ipairs(defaultUnits) do
    if not listed[unit.key] then table.insert(units, math.min(defaultIndex, #units + 1), unit) end
  end
  return units
end

-- Moves a unit to right above the unit beforeKey (nil, or one that isn't there = to the end); saved right away
local function OrderUnit(key, beforeKey)
  if not unitByKey[key] then return false end
  local order, insertAt = {}, nil -- the other units' keys in order; where `key` goes among them
  for _, unit in ipairs(M.Units()) do
    if unit.key ~= key then
      if unit.key == beforeKey then insertAt = #order + 1 end
      order[#order + 1] = unit.key
    end
  end
  table.insert(order, insertAt or #order + 1, key)
  M.db.global.order = order
  return true
end

function M.ResetOrder()
  M.db.global.order = nil
end

-- Reset to default: the sections as a new install has them. Your own sections and containers go, every
-- built-in section is back (shown, its own name) in the built-in container and the default order. Folds,
-- sort and look settings stay. (Rebuild runs at the caller's M.Rebuild.)
function M.ResetLayout()
  local saved = M.db.global
  saved.customSections, saved.containers = {}, { Core.Copy(FLAGS_CONTAINER) }
  saved.hidden, saved.labels, saved.order = {}, {}, nil
  M.Rebuild()
end

-- Folded sections are kept per window: viewKey "bags" (default) or "bank"
local function CollapsedTable(viewKey)
  local setting = viewKey == "bank" and "bankCollapsed" or "collapsed"
  if type(M.db.global[setting]) ~= "table" then M.db.global[setting] = {} end
  return M.db.global[setting]
end

function M.IsCollapsed(unitKey, viewKey)
  return CollapsedTable(viewKey)[unitKey] == true
end

-- Folds / unfolds a unit (clicking its header). Unfolded is saved as false, not left out: some sections
-- start folded, and one left out would fold again at the next login.
function M.ToggleCollapsed(unitKey, viewKey)
  CollapsedTable(viewKey)[unitKey] = not M.IsCollapsed(unitKey, viewKey)
end

-- Whether an item is on show in an open section above (so All items dims it)
function M.ShownAbove(item, viewKey)
  local unit = item and item.section and unitOfSection[item.section]
  return unit ~= nil and not M.IsCollapsed(unit.key, viewKey)
end

-- ============================================================================
-- Matching
-- ============================================================================

local flagCache = {} -- source -> itemString -> true / false, cleared each time the bags are sorted

function M.ClearCache()
  flagCache = {}
end

-- Whether a TSM source marks an item (gives it a value above 0)
local function Flagged(source, itemString)
  if not itemString then return false end -- (an item TSM has no item string for: nothing to price)
  local flaggedByItem = flagCache[source]
  if not flaggedByItem then
    flaggedByItem = {}
    flagCache[source] = flaggedByItem
  end
  if flaggedByItem[itemString] == nil then
    local value = TSM.PriceValue(source, itemString)
    flaggedByItem[itemString] = value ~= nil and value > 0
  end
  return flaggedByItem[itemString]
end

-- Whether any level of a group path is one of these group names (any letter case)
local function InGroups(path, groupNames)
  if not path then return false end
  for _, level in ipairs(TSM.GroupLevels(path)) do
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

-- The guide's flag sources, by which suggestion each one is ("ah" / "de" / "vendor")
local FLAG_KEYS = {}
for key, source in pairs(SOURCES) do FLAG_KEYS[source] = key end

-- What the guide's flags mean for an item, after the core's rule (Core.Item.Suggestions): a DE flag on something
-- that can't be disenchanted goes to AH (Vendor when soulbound), a soulbound DE item on a character without
-- Enchanting to Vendor. Worked out once per item per arrange (item.says).
local function Says(item)
  if not item.says then
    local flagged = {}
    for source, key in pairs(FLAG_KEYS) do flagged[key] = Flagged(source, item.itemString) end
    item.says = Core.Item.Suggestions(flagged, item.itemID, item.isBound)
  end
  return item.says
end

local function Matches(section, item)
  if section.keyItems and item.isKey then return true end
  if section.quest and item.isQuest then return true end
  if section.sets and item.inSet then return true end
  if section.path and InPath(item.group, section.path) then return true end
  if section.groups and InGroups(item.group, section.groups) then return true end
  if section.grouped and item.group then return true end
  if section.source then
    local flagKey = FLAG_KEYS[section.source]
    if flagKey then return Says(item)[flagKey] end
    if Flagged(section.source, item.itemString) then return true end
  end
  return false
end

-- The key of the section an item goes in, or nil (only in All items)
function M.SectionOf(item)
  for _, section in ipairs(checkOrder) do
    if Matches(section, item) then return section.key end
  end
end

-- ============================================================================
-- The player's own sections and containers: what the settings page changes. Each call saves right away and
-- works the sections and units out again (M.Rebuild); the page then redraws the open windows.
-- ============================================================================

-- What a new section's / container's saved key starts with ("g3", "c4"). Saved keys: never change these.
local SECTION_PREFIX, CONTAINER_PREFIX = "g", "c"

-- The next unused key: the prefix plus the next number (one counter for sections and containers)
local function NewKey(prefix)
  local saved = M.db.global
  saved.nextId = (tonumber(saved.nextId) or 0) + 1
  return prefix .. saved.nextId
end

local function Trimmed(text)
  return type(text) == "string" and strtrim(text) or ""
end

-- Takes a unit's key out of the saved order and folds (after its section or container is gone)
local function ForgetUnit(key)
  local saved = M.db.global
  if type(saved.order) == "table" then
    for index = #saved.order, 1, -1 do
      if saved.order[index] == key then table.remove(saved.order, index) end
    end
  end
  for _, setting in ipairs({ "collapsed", "bankCollapsed" }) do
    if type(saved[setting]) == "table" then saved[setting][key] = nil end
  end
end

-- The entry of a list with this key, and where it is in the list (nothing when there's none)
local function FindByKey(list, key)
  for index, entry in ipairs(list) do
    if entry.key == key then return entry, index end
  end
end

-- Whether TSM has a group at this path (a section whose group was deleted or renamed in TSM matches nothing;
-- the settings page says so)
function M.GroupExists(path)
  return TSM.GroupExists(path, true)
end

-- Whether a TSM group already has a section of the player's (the group list checks those off)
function M.HasSection(path)
  if type(path) ~= "string" then return false end
  for _, custom in ipairs(M.CustomSections()) do
    if type(custom.group) == "string" and custom.group:lower() == path:lower() then return true end
  end
  return false
end

-- What the settings page lists: the window's layout, top to bottom. A container's row is followed by the
-- sections in it (container = that container's key), in their order; a section on its own and All items are rows
-- between the containers. Each row: key, label, kind ("container", "section" or "all"), and
--   * a container: empty = nothing in it yet;
--   * a section: builtIn (those can't be renamed or removed), and for the player's own the TSM group it
--     shows, as text (group; missing = TSM has no such group anymore).
function M.LayoutRows()
  local rows = {}
  local function AddSectionRow(key, containerKey)
    local section = sectionByKey[key]
    rows[#rows + 1] = { key = section.key, label = section.label, kind = "section", container = containerKey,
      builtIn = not section.custom, group = section.path and TSM.FormatGroup(section.path) or nil,
      missing = section.custom and not M.GroupExists(section.path) or false }
  end
  for _, unit in ipairs(M.Units()) do
    if unit.container then
      rows[#rows + 1] = { key = unit.key, label = unit.label, kind = "container", empty = #unit.parts == 0 }
      for _, sectionKey in ipairs(unit.parts) do AddSectionRow(sectionKey, unit.key) end
    elseif unit.all then
      rows[#rows + 1] = { key = unit.key, label = unit.label, kind = "all" }
    else
      AddSectionRow(unit.key, nil)
    end
  end
  return rows
end

-- Where each TSM group comes in TSM's own tree (a-z at each level, a group right before its subgroups):
-- { [lowercase path] = its place, from 1 }
local function TreePlaces()
  local places = {}
  for place, shown in ipairs(TSM.GroupRows(TSM.GroupTree(), {}, "")) do
    places[shown.node.path:lower()] = place
  end
  return places
end

-- The section a group's items would go to from a parent group: the deepest of the player's sections for a group
-- above it, else a built-in one for a group above it (DNS, Equipment). Its key, or nil.
local function ParentSectionKey(path)
  local levels = TSM.GroupLevels(path)
  local parentPath = table.concat(levels, TSM.GROUP_SEPARATOR, 1, #levels - 1)
  if parentPath == "" then return nil end
  local bestKey, bestDepth = nil, 0
  for _, custom in ipairs(M.CustomSections()) do
    local depth = type(custom.group) == "string" and #TSM.GroupLevels(custom.group) or 0
    if depth > bestDepth and InPath(parentPath, custom.group) then bestKey, bestDepth = custom.key, depth end
  end
  if bestKey then return bestKey end
  for _, section in ipairs(M.SECTIONS) do
    if section.groups and InGroups(parentPath, section.groups) then return section.key end
  end
end

-- A new section for a TSM group, named after the group. It goes in TSM's tree order among the player's other
-- group sections (a parent's right before its subgroups'), in the list and in the bags' saved order; dragging
-- it on the settings page moves it from there. Returns its key, or nil + why.
function M.AddSection(path)
  path = Trimmed(path)
  if path == "" then return nil, "Pick a TSM group." end
  if M.HasSection(path) then return nil, "That group already has a section." end
  local key = NewKey(SECTION_PREFIX)
  local customSections, places = M.CustomSections(), TreePlaces()
  local place = places[path:lower()]
  local insertAt, nextSection = #customSections + 1, nil -- (nextSection: the one it goes right before)
  if place then
    for index, custom in ipairs(customSections) do
      local customPlace = type(custom.group) == "string" and places[custom.group:lower()]
      if customPlace and customPlace > place then
        insertAt, nextSection = index, custom
        break
      end
    end
  end
  table.insert(customSections, insertAt, { key = key, group = path, label = GroupName(path) })
  -- A group whose parent group's section sits in a container goes in that container too, right after it
  -- (DNS in a container: DNS > Restock > Health and Mana lands beside it, not on its own)
  local parentKey = ParentSectionKey(path)
  local container = parentKey and FindByKey(M.Containers(), M.ContainerOf(parentKey))
  if container and type(container.parts) == "table" then
    local afterParent = #container.parts + 1
    for index, heldKey in ipairs(container.parts) do
      if heldKey == parentKey then afterParent = index + 1 end
    end
    table.insert(container.parts, afterParent, key)
    nextSection = nil -- (it isn't a unit of its own, so there's no order spot to give it)
  end
  M.Rebuild()
  -- (with an order of the player's saved, it goes right above that section, when that one stands on its own)
  if nextSection and type(M.db.global.order) == "table" and unitByKey[nextSection.key] then
    OrderUnit(key, nextSection.key)
  end
  return key
end

-- The section showing exactly this TSM group, its key (nil when there's none)
function M.SectionFor(path)
  if type(path) ~= "string" then return nil end
  for _, custom in ipairs(M.CustomSections()) do
    if type(custom.group) == "string" and custom.group:lower() == path:lower() then return custom.key end
  end
end

-- The eye on each group in a group tree (Group Picker's): on = that group is a section in your bags. Off
-- removes the section; its items fold into the nearest parent group that has one (the deepest one wins).
M.GROUP_TOGGLE = {
  module = M,
  title = "Show in your bags",
  tip = "On: this group gets its own section in RoboTools Bags.\n" ..
    "Off: its items go to the nearest parent group that's on, or where the other sections put them.",
  isOn = function(path) return M.HasSection(path) end,
  set = function(path, on)
    if on then M.AddSection(path) else M.RemoveSection(M.SectionFor(path)) end
    M.SectionsChanged()
  end,
}

-- After the sections changed somewhere other than the settings page: redraw what shows them (Window.lua and
-- Options.lua set this)
function M.SectionsChanged() end

-- Renames a section: one of the player's (an empty name puts the group's own name back), or a built-in one or
-- Full Inventory (saved in global.labels; an empty name or the default puts the default back)
function M.RenameSection(key, label)
  label = Trimmed(label)
  local custom = FindByKey(M.CustomSections(), key)
  if custom then
    custom.label = label ~= "" and label or GroupName(custom.group)
  else
    local default = key == ALL_ITEMS.key and ALL_ITEMS_LABEL or DEFAULT_LABELS[key]
    if not default then return false end
    Labels()[key] = (label ~= "" and label ~= default) and label or nil
  end
  M.Rebuild()
  return true
end

-- The container a section is in (its key), or nil when it stands on its own
function M.ContainerOf(sectionKey)
  for _, container in ipairs(M.Containers()) do
    for _, heldKey in ipairs(type(container.parts) == "table" and container.parts or {}) do
      if heldKey == sectionKey then return container.key end
    end
  end
end

-- Takes a section out of whatever container holds it
local function TakeOut(sectionKey)
  for _, container in ipairs(M.Containers()) do
    if type(container.parts) == "table" then
      for index = #container.parts, 1, -1 do
        if container.parts[index] == sectionKey then table.remove(container.parts, index) end
      end
    end
  end
end

-- Puts a row of the settings page's list (M.LayoutRows) somewhere else: what dragging it there does.
--   beforeKey = the row it lands right above, at its level (nil = at the end of that level);
--   containerKey = the container it lands in (nil = on its own, between the containers).
-- A section (built-in or the player's) goes anywhere: into a container at that spot, to another spot in its
-- own, or out of one to stand on its own. A container and All items only move between the others
-- (containerKey doesn't count for them).
function M.Place(key, beforeKey, containerKey)
  if not sectionByKey[key] then return OrderUnit(key, beforeKey) end
  local intoContainer = containerKey and FindByKey(M.Containers(), containerKey)
  if containerKey and not intoContainer then return false end
  local stoodOnItsOwn = M.ContainerOf(key) == nil
  TakeOut(key)
  if not intoContainer then
    M.Rebuild() -- (it's a unit of its own now)
    return OrderUnit(key, beforeKey)
  end
  if type(intoContainer.parts) ~= "table" then intoContainer.parts = {} end
  local insertAt = #intoContainer.parts + 1
  for index, heldKey in ipairs(intoContainer.parts) do
    if heldKey == beforeKey then insertAt = index end
  end
  table.insert(intoContainer.parts, insertAt, key)
  if stoodOnItsOwn then ForgetUnit(key) end -- (its own place in the order and its fold are gone)
  M.Rebuild()
  return true
end

-- Removes a section; its items go where the other sections' rules put them. One of the player's is gone for
-- good. A built-in one is only turned off: it waits in M.TurnedOff() and M.PutBack brings it back, into the
-- container it was in (if that's still there).
function M.RemoveSection(key)
  local customSections = M.CustomSections()
  local custom, index = FindByKey(customSections, key)
  if custom then
    table.remove(customSections, index)
    TakeOut(key)
  elseif FindByKey(M.SECTIONS, key) and not Hidden()[key] then
    Hidden()[key] = true
  else
    return false
  end
  ForgetUnit(key)
  M.Rebuild()
  return true
end

-- What the player turned off and can put back, for the settings page: the built-in sections (kind =
-- "section"), and the built-in container once it's deleted (kind = "container"). { { key, label, kind }, ... }
function M.TurnedOff()
  local turnedOff, hidden = {}, Hidden()
  for _, section in ipairs(M.SECTIONS) do
    if hidden[section.key] then
      turnedOff[#turnedOff + 1] = { key = section.key, label = section.label, kind = "section" }
    end
  end
  if not FindByKey(M.Containers(), FLAGS_CONTAINER.key) then
    turnedOff[#turnedOff + 1] = { key = FLAGS_CONTAINER.key, label = FLAGS_CONTAINER.label, kind = "container" }
  end
  return turnedOff
end

-- Puts back what M.TurnedOff() lists: a built-in section, or the built-in container (it takes its three
-- sections back, except any that another container holds by now)
function M.PutBack(key)
  local hidden = Hidden()
  if hidden[key] then
    hidden[key] = nil
    M.Rebuild()
    return true
  end
  if key ~= FLAGS_CONTAINER.key or FindByKey(M.Containers(), key) then return false end
  local parts = {}
  for _, part in ipairs(FLAGS_CONTAINER.parts) do
    if not M.ContainerOf(part) then
      parts[#parts + 1] = part
      ForgetUnit(part) -- (it stood on its own until now)
    end
  end
  table.insert(M.Containers(), { key = key, label = FLAGS_CONTAINER.label, parts = parts })
  M.Rebuild()
  return true
end

-- Whether a key is one of the containers'
function M.IsContainer(key)
  return FindByKey(M.Containers(), key) ~= nil
end

-- A new, empty container. Returns its key.
function M.AddContainer(label)
  label = Trimmed(label)
  local key = NewKey(CONTAINER_PREFIX)
  table.insert(M.Containers(), { key = key, label = label ~= "" and label or "New container", parts = {} })
  M.Rebuild()
  return key
end

-- Renames a container; an empty name puts its default back (the built-in one's own name, else "Container")
function M.RenameContainer(key, label)
  local container = FindByKey(M.Containers(), key)
  if not container then return false end
  label = Trimmed(label)
  if label == "" then
    label = key == FLAGS_CONTAINER.key and FLAGS_CONTAINER.label or nil -- (nil shows as "Container")
  end
  container.label = label
  M.Rebuild()
  return true
end

-- Deletes a container; the sections that were in it stand on their own (nothing else is lost)
function M.RemoveContainer(key)
  local containers = M.Containers()
  local container, index = FindByKey(containers, key)
  if not container then return false end
  table.remove(containers, index)
  ForgetUnit(key)
  M.Rebuild()
  return true
end

-- Sources a section needs that TSM doesn't have: { "zpostaucnow", ... }
function M.MissingSources()
  local missing = {}
  for _, section in ipairs(sections) do -- (not the ones turned off)
    if section.source and not TSM.IsPriceValid(section.source) then missing[#missing + 1] = section.source end
  end
  return missing
end

-- An equipment set's item locations are numbers; these three mean "no item here" (-1 = missing, 0 = an empty
-- slot the set ignores, 1 = a slot the set leaves alone)
local NOT_AN_ITEM = { [-1] = true, [0] = true, [1] = true }

-- Bag slots holding an item from one of your equipment sets: { ["bag:slot"] = true }
function M.SetSlots()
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
          if type(where) == "table" then inBags, slot, bag = where.isBags, where.slot, where.bag end
        elseif EquipmentManager_UnpackLocation then
          local _, _, isInBags, _, itsSlot, itsBag = EquipmentManager_UnpackLocation(location)
          inBags, slot, bag = isInBags, itsSlot, itsBag -- (the returns: player, bank, bags, void storage, slot, bag)
        end
        if inBags and bag and slot then setSlots[M.SlotKey(bag, slot)] = true end
      end
    end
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
  local isQuest = classID == CLASS_QUEST
  if not isQuest and C_Container.GetContainerItemQuestInfo then
    local questInfo = C_Container.GetContainerItemQuestInfo(bag, slot)
    isQuest = type(questInfo) == "table" and (questInfo.isQuestItem or questInfo.questID) and true or false
  end
  return {
    bag = bag, slot = slot, key = M.SlotKey(bag, slot), link = link, itemID = itemID, itemString = itemString,
    count = info.stackCount or 1, quality = info.quality or -1,
    name = (link:match("%[(.-)%]") or ""):lower(),
    classID = classID, rank = CLASS_ORDER[classID or -1] or 99, subclassID = subclassID or 0,
    isBound = info.isBound and true or false, isQuest = isQuest,
    isKey = classID == CLASS_KEY or M.IsKeyring(bag),
    group = itemString and TSM.GroupPath(itemString) or nil,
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
  local lines = { ("RoboTools TSM Suite %s: bag report"):format(Core.Version()) }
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
  for _, section in ipairs(sections) do order[section.key] = {} end
  if sort or not state.order then
    local itemsBySection = {}
    for _, section in ipairs(sections) do itemsBySection[section.key] = {} end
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
  return item.group ~= nil and item.group:lower():gsub(TSM.GROUP_SEPARATOR, " > "):find(text, 1, true) ~= nil
end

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

function M.IsNewItem(bag, slot)
  return M.db.global.newItemGlow ~= false and C_NewItems and C_NewItems.IsNewItem
    and C_NewItems.IsNewItem(bag, slot) and true or false
end

-- A bag's own icon (for its empty slots), or a plain bag icon
M.BAG_ICON = "Interface\\Icons\\INV_Misc_Bag_08"
function M.BagIcon(bag)
  -- (a bag you carry is equipped in an inventory slot of its own: its icon is that slot's item texture)
  local inventorySlot = C_Container.ContainerIDToInventoryID and C_Container.ContainerIDToInventoryID(bag)
  local icon = inventorySlot and GetInventoryItemTexture and GetInventoryItemTexture("player", inventorySlot)
  return icon or M.BAG_ICON
end

-- The mark on an equipment set item: a shield (shown small and grey in the square's corner)
M.SET_ICON = "Interface\\Icons\\INV_Shield_04"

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
  local slotKeys = {}
  local bankType, container = M.BankType(), M.BankBagContainer()
  if not (bankType and container and C_Bank.FetchPurchasedBankTabData) then return slotKeys end
  local boughtTabs = C_Bank.FetchPurchasedBankTabData(bankType)
  for tab = FIRST_BANK_BAG_TAB, type(boughtTabs) == "table" and #boughtTabs or 0 do
    slotKeys[#slotKeys + 1] = M.SlotKey(container, tab)
  end
  return slotKeys
end

-- ============================================================================
-- Start up
-- ============================================================================

ns.Suite.AddCommand("bags", M, "RoboTools Bags: open or close your bags", function() M.Toggle() end)

function M:OnEnable()
  M.CreateOptions()
  M.EnableBags()
end
