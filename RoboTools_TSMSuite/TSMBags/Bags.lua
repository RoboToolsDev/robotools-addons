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
    [2] = function(sv)
      local had = sv.global ~= nil
      sv.global = sv.global or {}
      local g = sv.global
      if type(g.customSections) ~= "table" then g.customSections = {} end
      if type(g.containers) ~= "table" then
        g.containers = { Core.Copy(FLAGS_CONTAINER) }
        if had then g.containers[1].parts = Core.Copy(OLD_FLAGS_ORDER) end
      end
      if had then
        for name, folded in pairs({ collapsed = FOLDED, bankCollapsed = BANK_FOLDED }) do
          if type(g[name]) ~= "table" then g[name] = {} end
          for key in pairs(folded) do
            if g[name][key] == nil then g[name][key] = false end
          end
        end
      end
    end,
  },
  profiles = false,
  defaults = { global = { autoSort = "open", collapsed = FOLDED, bankCollapsed = BANK_FOLDED }, profile = {} },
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
-- first one that matches, so keys and quest items always win, Equipment (items you put in a TSM group named
-- Equipment, and equipment set items) comes next, DNS beats every flag, and Vendor beats DE and AH (like Group
-- Mail Fix). Being soulbound gear doesn't put an item in Equipment: it follows its flags like anything else.
-- On a character without Enchanting, soulbound items flagged for DE go to Vendor (boundDE).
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
M.SECTIONS = {
  { key = "gear", label = "Equipment", sets = true, groups = { Core.Config.EQUIPMENT_GROUP }, check = 3 },
  { key = "dns", label = DNS, groups = { DNS }, check = 4 },
  { key = "ah", label = "AH", source = SOURCES.ah, check = 7 },
  { key = "de", label = "Disenchant", source = SOURCES.de, check = 6 },
  { key = "vendor", label = "Vendor", source = SOURCES.vendor, check = 5, boundDE = true },
  { key = "other", label = "Other", grouped = true, check = 8 },
  { key = "quest", label = "Quest", quest = true, check = 2 },
  { key = "keys", label = "Keys", keyItems = true, check = 1, small = true },
}

-- Every section that's on (the built-in ones the player hasn't turned off, then the player's), by key, and in
-- the order they're checked. Filled by M.Rebuild, which runs at login and after every change to the player's
-- sections or containers.
local sections, sectionByKey, checkOrder = {}, {}, {}
M.sectionByKey = sectionByKey

-- The built-in sections the player turned off: { [key] = true } (saved)
local function Hidden()
  local g = M.db and M.db.global
  if not g then return {} end
  if type(g.hidden) ~= "table" then g.hidden = {} end
  return g.hidden
end

function M.AllSections()
  return sections
end

-- The player's own sections and containers, as saved (the built-in container until the settings are loaded)
function M.CustomSections()
  local g = M.db and M.db.global
  if not g then return {} end
  if type(g.customSections) ~= "table" then g.customSections = {} end
  return g.customSections
end

function M.Containers()
  local g = M.db and M.db.global
  if not g then return { FLAGS_CONTAINER } end
  if type(g.containers) ~= "table" then g.containers = {} end
  return g.containers
end

-- "Sell`Herbs" -> "Herbs": a TSM group's own name, the default label of its section
local function GroupName(path)
  local levels = TSM.GroupLevels(path)
  return levels[#levels] or path
end

local function RebuildSections()
  sections, checkOrder = {}, {}
  for key in pairs(sectionByKey) do sectionByKey[key] = nil end
  local function Add(s)
    s.index = #sections + 1
    sections[s.index] = s
    sectionByKey[s.key] = s
    checkOrder[s.index] = s
  end
  local hidden = Hidden()
  for _, s in ipairs(M.SECTIONS) do
    if not hidden[s.key] then Add(s) end
  end
  for _, c in ipairs(M.CustomSections()) do
    if type(c.key) == "string" and type(c.group) == "string" and not sectionByKey[c.key] then
      Add({ key = c.key, label = c.label or GroupName(c.group), path = c.group, custom = true,
        check = CUSTOM_CHECK, depth = #TSM.GroupLevels(c.group) })
    end
  end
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

local ALL_ITEMS = { key = "all", label = "All items", all = true }
local FIRST_UNITS, LAST_UNITS = { "gear", "dns" }, { "other", "quest", "all", "keys" }

local defaultUnits, unitByKey, unitOfSection = {}, {}, {}
M.unitOfSection = unitOfSection

function M.DefaultUnits()
  return defaultUnits
end

local function RebuildUnits()
  defaultUnits = {}
  for key in pairs(unitByKey) do unitByKey[key] = nil end
  for key in pairs(unitOfSection) do unitOfSection[key] = nil end
  local function Add(u)
    if unitByKey[u.key] then return end
    defaultUnits[#defaultUnits + 1] = u
    unitByKey[u.key] = u
    for _, part in ipairs(u.parts or {}) do unitOfSection[part] = u end
  end
  -- The containers, each with the sections it really holds (a section is only ever in one)
  local held, boxes = {}, {}
  for _, c in ipairs(M.Containers()) do
    if type(c.key) == "string" and not sectionByKey[c.key] and c.key ~= ALL_ITEMS.key then
      local parts = {}
      for _, part in ipairs(type(c.parts) == "table" and c.parts or {}) do
        if sectionByKey[part] and not held[part] then
          parts[#parts + 1] = part
          held[part] = true
        end
      end
      boxes[#boxes + 1] = { key = c.key, label = c.label or "Container", parts = parts, container = true }
    end
  end
  local function Loose(key)
    if key == ALL_ITEMS.key then return ALL_ITEMS end
    local s = sectionByKey[key]
    if s and not held[key] then return { key = s.key, label = s.label, parts = { s.key } } end
  end
  local placed = {}
  for _, key in ipairs(FIRST_UNITS) do placed[key] = true end
  for _, key in ipairs(LAST_UNITS) do placed[key] = true end
  for _, key in ipairs(FIRST_UNITS) do
    local u = Loose(key)
    if u then Add(u) end
  end
  for _, u in ipairs(boxes) do Add(u) end
  for _, s in ipairs(sections) do
    local u = not placed[s.key] and Loose(s.key)
    if u then Add(u) end
  end
  for _, key in ipairs(LAST_UNITS) do
    local u = Loose(key)
    if u then Add(u) end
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
  local saved = M.db and M.db.global.order
  if type(saved) ~= "table" then return defaultUnits end
  local out, seen = {}, {}
  for _, key in ipairs(saved) do
    if unitByKey[key] and not seen[key] then
      out[#out + 1] = unitByKey[key]
      seen[key] = true
    end
  end
  for i, u in ipairs(defaultUnits) do
    if not seen[u.key] then table.insert(out, math.min(i, #out + 1), u) end
  end
  return out
end

-- Moves a unit to right above the unit beforeKey (nil, or one that isn't there = to the end); saved right away
local function OrderUnit(key, beforeKey)
  if not unitByKey[key] then return false end
  local list, at = {}, nil
  for _, u in ipairs(M.Units()) do
    if u.key ~= key then
      if u.key == beforeKey then at = #list + 1 end
      list[#list + 1] = u.key
    end
  end
  table.insert(list, at or #list + 1, key)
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

-- Folds / unfolds a unit (clicking its header). Unfolded is saved as false, not left out: some sections
-- start folded, and one left out would fold again at the next login.
function M.ToggleCollapsed(unitKey, viewKey)
  CollapsedTable(viewKey)[unitKey] = not M.IsCollapsed(unitKey, viewKey)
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

-- Whether a group path is `path` itself or one of its subgroups (TSM puts ` between levels). Any letter case.
local function InPath(group, path)
  if not group then return false end
  group, path = group:lower(), path:lower()
  return group == path or group:sub(1, #path + 1) == path .. TSM.GROUP_SEP
end

-- Blizzard's item class IDs (Enum.ItemClass) this module names
local CLASS_WEAPON, CLASS_ARMOR, CLASS_QUEST, CLASS_KEY = 2, 4, 12, 13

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
  if section.sets and item.inSet then return true end
  if section.path and InPath(item.group, section.path) then return true end
  if section.groups and InGroups(item.group, section.groups) then return true end
  if section.grouped and item.group then return true end
  if section.source and Flagged(section.source, item.itemString) then return true end
  -- Vendor also takes soulbound items flagged for DE on a character without Enchanting: they can't be mailed
  -- to a DE alt, so selling is what's left
  if section.boundDE and item.isBound and not M.canDisenchant and Flagged(SOURCES.de, item.itemString) then
    return true
  end
  return false
end

-- The key of the section an item goes in, or nil (only in All items)
function M.SectionOf(item)
  for _, s in ipairs(checkOrder) do
    if Matches(s, item) then return s.key end
  end
end

-- ============================================================================
-- The player's own sections and containers: what the settings page changes. Each call saves right away and
-- works the sections and units out again (M.Rebuild); the page then redraws the open windows.
-- ============================================================================

local SECTION_PREFIX, CONTAINER_PREFIX = "g", "c"

local function NewKey(prefix)
  local g = M.db.global
  g.nextId = (tonumber(g.nextId) or 0) + 1
  return prefix .. g.nextId
end

local function Trimmed(text)
  return type(text) == "string" and strtrim(text) or ""
end

-- Takes a unit's key out of the saved order and folds (after its section or container is gone)
local function ForgetUnit(key)
  local g = M.db.global
  if type(g.order) == "table" then
    for i = #g.order, 1, -1 do
      if g.order[i] == key then table.remove(g.order, i) end
    end
  end
  for _, name in ipairs({ "collapsed", "bankCollapsed" }) do
    if type(g[name]) == "table" then g[name][key] = nil end
  end
end

local function FindByKey(list, key)
  for i, entry in ipairs(list) do
    if entry.key == key then return entry, i end
  end
end

-- Whether TSM has a group at this path (a section whose group was deleted or renamed in TSM matches nothing;
-- the settings page says so)
function M.GroupExists(path)
  if type(path) ~= "string" then return false end
  for _, p in ipairs(TSM.GroupPaths()) do
    if type(p) == "string" and p:lower() == path:lower() then return true end
  end
  return false
end

-- Whether a TSM group already has a section of the player's (the group list checks those off)
function M.HasSection(path)
  if type(path) ~= "string" then return false end
  for _, c in ipairs(M.CustomSections()) do
    if type(c.group) == "string" and c.group:lower() == path:lower() then return true end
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
  local function Section(key, containerKey)
    local s = sectionByKey[key]
    rows[#rows + 1] = { key = s.key, label = s.label, kind = "section", container = containerKey,
      builtIn = not s.custom, group = s.path and TSM.FormatGroup(s.path) or nil,
      missing = s.custom and not M.GroupExists(s.path) or false }
  end
  for _, u in ipairs(M.Units()) do
    if u.container then
      rows[#rows + 1] = { key = u.key, label = u.label, kind = "container", empty = #u.parts == 0 }
      for _, part in ipairs(u.parts) do Section(part, u.key) end
    elseif u.all then
      rows[#rows + 1] = { key = u.key, label = u.label, kind = "all" }
    else
      Section(u.key, nil)
    end
  end
  return rows
end

-- A new section for a TSM group, named after the group. Returns its key, or nil + why.
function M.AddSection(path)
  path = Trimmed(path)
  if path == "" then return nil, "Pick a TSM group." end
  if M.HasSection(path) then return nil, "That group already has a section." end
  local key = NewKey(SECTION_PREFIX)
  table.insert(M.CustomSections(), { key = key, group = path, label = GroupName(path) })
  M.Rebuild()
  return key
end

-- Renames one of the player's sections (an empty name puts the group's own name back)
function M.RenameSection(key, label)
  local c = FindByKey(M.CustomSections(), key)
  if not c then return false end
  label = Trimmed(label)
  c.label = label ~= "" and label or GroupName(c.group)
  M.Rebuild()
  return true
end

-- The container a section is in (its key), or nil when it stands on its own
function M.ContainerOf(sectionKey)
  for _, c in ipairs(M.Containers()) do
    for _, part in ipairs(type(c.parts) == "table" and c.parts or {}) do
      if part == sectionKey then return c.key end
    end
  end
end

local function TakeOut(sectionKey)
  for _, c in ipairs(M.Containers()) do
    if type(c.parts) == "table" then
      for i = #c.parts, 1, -1 do
        if c.parts[i] == sectionKey then table.remove(c.parts, i) end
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
  local target = containerKey and FindByKey(M.Containers(), containerKey)
  if containerKey and not target then return false end
  local wasLoose = M.ContainerOf(key) == nil
  TakeOut(key)
  if not target then
    M.Rebuild() -- (it's a unit of its own now)
    return OrderUnit(key, beforeKey)
  end
  if type(target.parts) ~= "table" then target.parts = {} end
  local at = #target.parts + 1
  for i, part in ipairs(target.parts) do
    if part == beforeKey then at = i end
  end
  table.insert(target.parts, at, key)
  if wasLoose then ForgetUnit(key) end -- (its own place in the order and its fold are gone)
  M.Rebuild()
  return true
end

-- Removes a section; its items go where the other sections' rules put them. One of the player's is gone for
-- good. A built-in one is only turned off: it waits in M.TurnedOff() and M.PutBack brings it back, into the
-- container it was in (if that's still there).
function M.RemoveSection(key)
  local list = M.CustomSections()
  local c, at = FindByKey(list, key)
  if c then
    table.remove(list, at)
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
  local out, hidden = {}, Hidden()
  for _, s in ipairs(M.SECTIONS) do
    if hidden[s.key] then out[#out + 1] = { key = s.key, label = s.label, kind = "section" } end
  end
  if not FindByKey(M.Containers(), FLAGS_CONTAINER.key) then
    out[#out + 1] = { key = FLAGS_CONTAINER.key, label = FLAGS_CONTAINER.label, kind = "container" }
  end
  return out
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

function M.RenameContainer(key, label)
  local c = FindByKey(M.Containers(), key)
  label = Trimmed(label)
  if not c or label == "" then return false end
  c.label = label
  M.Rebuild()
  return true
end

-- Deletes a container; the sections that were in it stand on their own (nothing else is lost)
function M.RemoveContainer(key)
  local list = M.Containers()
  local c, at = FindByKey(list, key)
  if not c then return false end
  table.remove(list, at)
  ForgetUnit(key)
  M.Rebuild()
  return true
end

-- Sources a section needs that TSM doesn't have: { "zpostaucnow", ... }
function M.MissingSources()
  local out = {}
  for _, s in ipairs(sections) do -- (not the ones turned off)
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
  for _, s in ipairs(sections) do order[s.key] = {} end
  if sort or not state.order then
    local lists = {}
    for _, s in ipairs(sections) do lists[s.key] = {} end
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
