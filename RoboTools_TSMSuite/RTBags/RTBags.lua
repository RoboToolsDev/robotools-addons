-- RT Bags (RoboTools: TSM Enhancement Suite module; key and folder RTBags): your bags (and your bank, in the same
-- window design) with quick-access sections on top (your DNS groups, Equipment, the AH / Disenchant / Vendor
-- flags, ...) and an "All items" grid below that always shows every slot in its real bag spot, so nothing
-- shifts when you sell or loot. Items shown in an open section above are dimmed in All items; fold a section
-- (click its header) and its items show normally down there again.
-- It's only a view: items never move in your real bags, so sorting is instant. Blizzard's own item buttons
-- (ContainerFrameItemButtonTemplate) do the clicking, so using, selling, mail attach, splitting and dragging
-- work like the default bags (an item shown twice has two buttons for the same slot; both work).
-- The one thing that does move real items is the Sort button's tidy (Tidy.lua): stacks combine, special bags
-- fill first, then one bag at a time.
-- Files: RTBags.lua (settings, sections, order), Tidy.lua (the Sort button's tidy of the real bags), Window.lua
-- (the window, taking over B), Options.lua (its page).

local _, ns = ...
local Core = ns.Core
local TSM, Item = Core.TSM, Core.Item

-- ============================================================================
-- Saved settings: RoboTools_TSMSuiteDB.modules.RTBags (account-wide; the key was TSMBags until the RT rename, the root
-- migration 2 in Suite.lua moves it)
--   schema = 6 (1: first saved settings; 2: your own sections and containers; 3: the sections follow TSM's
--     group tree and each group's eye, so the saved sections, containers, order and names are gone; 4: a new
--     install starts with Other on; 5: ...off again; 6: global.sizes keys follow the windows' new frame names)
--   global.shown = { [TSM group path, lowercase] = true / false }: the eyes the player flipped (the eye on
--     each group in a group tree: on = that group is a section in your bags). Missing = that group's default:
--     on for a group inside DNS, off for any other.
--   global.hidden = { [built-in section key] = true }: built-in sections that are turned off (missing =
--     none). A turned-off section matches nothing and isn't shown. Equipment's and DNS's are their groups'
--     eyes; the others have a row with an eye under the groups in the sidebar (M.SECTION_LIST).
--   global.names = { [built-in section key, or "actions" for the Suggest box] = name }: the player's names
--     for those rows (missing = its own name)
--   global.layoutBefore = { customSections, containers, order, labels, nextId }: the layout from before
--     schema 3, kept as it was. Nothing reads it.
--   global.autoSort = "open" (sort when the bags open) / "button" (only the Sort button); read it with
--     M.SortMode()
--   global.tidy = false when "Sorting also tidies your real bags" is off (missing = on; Tidy.lua)
--   global.point = { point, x, y }: where the window was dragged (nil = the default spot)
--   global.collapsed = { [unit key] = true / false }: sections folded (true) or opened (false) by clicking
--     their header (bags); global.bankCollapsed the same for the bank. A new player starts with FOLDED.
--   global.bankPoint = { point, x, y }: where the bank window was dragged
--   global.newItemGlow = false when "Highlight newly looted items" is off (missing = on)
--   global.refusingBags = { [bag item ID] = true }: bags (a Box of Souls, a quiver...) that read as normal bags
--     but refused an item the tidy put in them; the tidy never puts anything in them again (missing = none;
--     Tidy.lua). /robotools dev bags reset empties it.
-- ============================================================================

-- What migration 2 worked with (frozen: migrations never change). The flag container was saved then.
local OLD_FLAGS_CONTAINER = { key = "actions", label = "AH / Disenchant / Vendor", parts = { "vendor", "ah", "de" } }
local OLD_FLAGS_ORDER = { "ah", "de", "vendor" } -- how 1.4.0 drew them (kept for players who had it)
local OLD_FOLDED, OLD_BANK_FOLDED = { gear = true, dns = true, quest = true, keys = true }, { quest = true }

-- What a new player starts with folded: the sections you look in now and then, so the window opens on what
-- you act on (your DNS groups, the flag sections and All items). Saved as true = folded, false = opened by
-- the player.
local FOLDED = { quest = true, keys = true }
local BANK_FOLDED = { quest = true }

-- What migration 6 renames (frozen: migrations never change): the windows' old frame names, which keyed global.sizes
local OLD_SIZE_KEYS = { RoboToolsTSMBags = "RoboTools_RTBagsWindow", RoboToolsTSMBank = "RoboTools_RTBagsBankWindow" }

local M = Core:NewModule("RTBags", {
  title = "RT Bags",
  description = "Your bags with TSM-sorted sections on top and every slot in place below.",
  schema = 6,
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
        global.containers = { Core.Copy(OLD_FLAGS_CONTAINER) }
        if hadBagsBefore then global.containers[1].parts = Core.Copy(OLD_FLAGS_ORDER) end
      end
      if hadBagsBefore then
        -- (what a new install starts folded is saved as "opened" for them, so nothing folds on its own)
        for setting, startsFolded in pairs({ collapsed = OLD_FOLDED, bankCollapsed = OLD_BANK_FOLDED }) do
          if type(global[setting]) ~= "table" then global[setting] = {} end
          for unitKey in pairs(startsFolded) do
            if global[setting][unitKey] == nil then global[setting][unitKey] = false end
          end
        end
      end
    end,
    -- 3: the sections follow TSM's group tree and the eye on each group (RT Group Picker's sidebar), so there's
    -- no list to build any more. A group that had a section keeps its eye on; the saved sections, containers,
    -- order and names are put aside in layoutBefore. A new install (startedAt 0) starts without Other.
    [3] = function(saved, startedAt)
      saved.global = saved.global or {}
      local global = saved.global
      local shown = type(global.shown) == "table" and global.shown or {}
      for _, custom in ipairs(type(global.customSections) == "table" and global.customSections or {}) do
        if type(custom) == "table" and type(custom.group) == "string" then shown[custom.group:lower()] = true end
      end
      global.shown = shown
      if (startedAt or 0) > 0 then
        global.layoutBefore = { customSections = global.customSections, containers = global.containers,
          order = global.order, labels = global.labels, nextId = global.nextId }
      else
        if type(global.hidden) ~= "table" then global.hidden = {} end
        global.hidden.other = true
      end
      global.customSections, global.containers, global.order, global.labels, global.nextId = nil, nil, nil, nil, nil
    end,
    -- 4: a new install starts with Other on after all (Robot's call, 2026-12-03). Anyone whose settings were
    -- already here keeps Other as they had it.
    [4] = function(saved, startedAt)
      if (startedAt or 0) > 0 then return end
      local global = saved.global
      if type(global) == "table" and type(global.hidden) == "table" then global.hidden.other = nil end
    end,
    -- 5: Robot changed his mind (2026-12-03): a new install starts with Other off again (Full Inventory already
    -- shows those items). Other now sits inside Suggest; anyone whose settings were already here keeps it as is.
    [5] = function(saved, startedAt)
      if (startedAt or 0) > 0 then return end
      saved.global = saved.global or {}
      if type(saved.global.hidden) ~= "table" then saved.global.hidden = {} end
      saved.global.hidden.other = true
    end,
    -- 6: the RT rename renamed the windows' frames, and global.sizes is keyed by frame name: move each saved size over
    -- (a size already saved under the new name wins; the old key is cleared either way).
    [6] = function(saved)
      local sizes = type(saved.global) == "table" and saved.global.sizes
      if type(sizes) ~= "table" then return end
      for oldName, newName in pairs(OLD_SIZE_KEYS) do
        if sizes[oldName] ~= nil then
          if sizes[newName] == nil then sizes[newName] = sizes[oldName] end
          sizes[oldName] = nil
        end
      end
    end,
  },
  profiles = false,
  -- (global.sizes[window name] = { width, height }: a window's size once it's resized with its corner grip)
  defaults = { global = { autoSort = "open", collapsed = FOLDED, bankCollapsed = BANK_FOLDED, sizes = {} },
    profile = {} },
})
ns.RTBags = M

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

-- Other bag addons: RT Bags stays out of the way while one of these is on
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
    return ("%s's bags are on, so RT Bags stays out of the way. Turn off ElvUI's bags in its settings " ..
      "(/ec > Bags) to use it."):format(other)
  end
  return ("%s is on, so RT Bags stays out of the way. Turn %s off to use it."):format(other, other)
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
-- Equipment, and equipment set items) comes next, then your groups and DNS, and Vendor beats DE and AH (like
-- RT Mail). Being soulbound gear doesn't put an item in Equipment: it follows its flags like anything
-- else.
-- The flag sections follow the core's rule (Core.Item.Suggestions): a DE flag on something that can't be
-- disenchanted (an enchanting mat) goes to AH, or Vendor when soulbound; on a character without Enchanting,
-- soulbound items flagged for DE go to Vendor. Something you keep (a DNS or Equipment group, an equipment
-- set) never shows under a flag, whatever is turned off.
-- An item no section matches is only in All items. Rules: flag = a RoboTools flag ("ah" / "de" / "vendor"),
-- groups = TSM group names (any level of the item's group path), path = one TSM group and its subgroups (a
-- group section), grouped, quest, keyItems, sets (equipment set items). small = smaller squares (Keys, so the
-- window stays compact).
--
-- M.SECTIONS are the built-in ones; any of them can be turned off (global.hidden) and put back later.
-- The group sections aren't saved: there's one for every TSM group whose eye is on (M.IsGroupShown), worked
-- out from TSM's group tree, so a group made, renamed or moved in TSM just shows up. The deeper group wins
-- when two of them hold an item (DNS > Food beats DNS), so a group with its eye off hands its items to the
-- nearest group above it that's on.
-- ============================================================================

local DNS, EQUIPMENT = Core.Config.DNS_GROUP, Core.Config.EQUIPMENT_GROUP -- the guide's (Core/Config.lua)
local GROUP_CHECK = 4.5 -- where a group section is checked: after DNS (4), before Vendor (5)
-- ...except one for a group inside a DNS group (DNS > Resupply > Food and Water): it's more specific than DNS,
-- so it's checked just before DNS (and still after Equipment), or its section would always stay empty
local INSIDE_DNS_CHECK = 3.5
-- What a group section's key and a group box's key start with, before the group's lowercase path
local GROUP_PREFIX, BOX_PREFIX = "group:", "box:"

-- Whether a group sits inside a DNS group (a DNS level above its own, at any depth)
local function InsideDNS(path)
  local levels = TSM.GroupLevels(path)
  for index = 1, #levels - 1 do
    if levels[index]:lower() == DNS:lower() then return true end
  end
  return false
end
M.SECTIONS = {
  { key = "gear", label = "Equipment", sets = true, groups = { EQUIPMENT }, check = 3 },
  { key = "dns", label = DNS, groups = { DNS }, check = 4 },
  { key = "ah", label = "AH", flag = "ah", check = 7 },
  { key = "de", label = "Disenchant", flag = "de", check = 6 },
  { key = "vendor", label = "Vendor", flag = "vendor", check = 5 },
  { key = "other", label = "Other", grouped = true, check = 8 },
  { key = "quest", label = "Quest", quest = true, check = 2 },
  { key = "keys", label = "Keys", keyItems = true, check = 1, small = true },
}

-- The built-in sections' own names (global.names[key] renames one on screen; its key never changes)
local DEFAULT_LABELS = {}
for _, section in ipairs(M.SECTIONS) do DEFAULT_LABELS[section.key] = section.label end

-- What the Suggest box shows, in order: the three flag sections, then Other (grouped, no flag: nothing to act
-- on, but it's the same "what's left to deal with" question; Robot 2026-12-03)
local SUGGEST_SECTIONS = { "vendor", "de", "ah", "other" }

-- Every section that's on (the built-in ones that aren't turned off, then the group sections), by key, and in
-- the order they're checked. Filled by M.Rebuild, which runs at login, after every change to what's shown, and
-- when TSM's groups changed (M.GroupsChanged).
local sections, sectionByKey, checkOrder = {}, {}, {}
M.sectionByKey = sectionByKey

-- TSM's group tree as it was last read (TSM.GroupTree), and its groups as one text, to tell when they changed
local groupTree, groupsSignature = {}, nil

-- The module's account-wide saved settings, or nil until they're loaded
local function Saved()
  return M.db and M.db.global
end

-- The built-in sections that are turned off: { [key] = true } (saved)
local function Hidden()
  local saved = Saved()
  if not saved then return {} end
  if type(saved.hidden) ~= "table" then saved.hidden = {} end
  return saved.hidden
end

-- The eyes the player flipped: { [lowercase group path] = true / false } (saved)
local function Shown()
  local saved = Saved()
  if not saved then return {} end
  if type(saved.shown) ~= "table" then saved.shown = {} end
  return saved.shown
end

-- The player's names for the built-in rows: { [key] = name } (saved; missing = its own name)
local function Names()
  local saved = Saved()
  if not saved then return {} end
  if type(saved.names) ~= "table" then saved.names = {} end
  return saved.names
end

function M.AllSections()
  return sections
end

-- The built-in section a group's eye stands for: Equipment's for a group named Equipment or inside one, DNS's
-- for a group named DNS. nil for any other group (its eye is its own section).
local function BuiltInFor(path)
  local levels = TSM.GroupLevels(path)
  for _, level in ipairs(levels) do
    if level:lower() == EQUIPMENT:lower() then return "gear" end
  end
  if #levels > 0 and levels[#levels]:lower() == DNS:lower() then return "dns" end
end

-- Whether a TSM group shows as a section in the bags (its eye)
function M.IsGroupShown(path)
  if type(path) ~= "string" then return false end
  local builtIn = BuiltInFor(path)
  if builtIn then return not Hidden()[builtIn] end
  local flipped = Shown()[path:lower()]
  if flipped ~= nil then return flipped end
  return InsideDNS(path)
end

-- A group section's name in its box: the group's path under its top-level group ("Food", "Restock > Food"),
-- or the top-level group's own name
local function GroupLabel(levels)
  if #levels <= 1 then return levels[1] or "" end
  return table.concat(levels, " > ", 2)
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
  local hidden, names = Hidden(), Names()
  for _, section in ipairs(M.SECTIONS) do
    section.label = type(names[section.key]) == "string" and names[section.key] or DEFAULT_LABELS[section.key]
    if not hidden[section.key] then Add(section) end
  end
  -- The group sections, in TSM's tree order (a group right before its subgroups)
  local function AddShownGroups(nodes)
    for _, node in ipairs(nodes) do
      if not BuiltInFor(node.path) and M.IsGroupShown(node.path) then
        local levels = TSM.GroupLevels(node.path)
        Add({ key = GROUP_PREFIX .. node.path:lower(), label = GroupLabel(levels), path = node.path,
          topGroup = levels[1], check = InsideDNS(node.path) and INSIDE_DNS_CHECK or GROUP_CHECK, depth = #levels })
      end
      AddShownGroups(node.children)
    end
  end
  if Saved() then AddShownGroups(groupTree) end
  -- Lowest check first; of the group sections (same check), the deeper group first; then the order they were added
  table.sort(checkOrder, function(a, b)
    if a.check ~= b.check then return a.check < b.check end
    if (a.depth or 0) ~= (b.depth or 0) then return (a.depth or 0) > (b.depth or 0) end
    return a.index < b.index
  end)
end

-- ============================================================================
-- Units: what's shown, top to bottom, always in this order:
--   * a box for every top-level TSM group with something shown, its sections side by side under one header
--     that folds them all. DNS's comes first and also holds Equipment; the others follow in TSM's order.
--   * Suggest: the Vendor / Disenchant / AH flag sections and Other in one box.
--   * Quest, All items (every slot in its bag spot) and Keys.
-- A unit is { key, label, parts = { the keys of the sections it shows }, container = true when it's a box
-- with a header of its own }; All items is { key, label, all = true }.
-- ============================================================================

-- (its key stays "all" in saved settings, whatever it's called on screen)
local ALL_ITEMS = { key = "all", label = "Full Inventory", all = true,
  tip = "Every slot, each in its real bag spot, so nothing shifts when you loot or sell. Items already " ..
    "shown in an open section above are dimmed here." }
-- The flag sections' box (its key is the one it was saved under when it could be moved, so its fold stays)
local SUGGEST = { key = "actions", label = "Suggest", parts = SUGGEST_SECTIONS }
local LAST_UNITS = { "quest", "all", "keys" }

local units, unitByKey, unitOfSection = {}, {}, {}
M.unitOfSection = unitOfSection

local function RebuildUnits()
  units = {}
  for key in pairs(unitByKey) do unitByKey[key] = nil end
  for key in pairs(unitOfSection) do unitOfSection[key] = nil end
  -- (a box with nothing on in it isn't shown at all)
  local function Add(unit)
    if unitByKey[unit.key] or (unit.parts and #unit.parts == 0) then return end
    units[#units + 1] = unit
    unitByKey[unit.key] = unit
    for _, sectionKey in ipairs(unit.parts or {}) do unitOfSection[sectionKey] = unit end
  end
  -- The group boxes: one per top-level group, made the first time one of its sections comes up
  local boxes, boxByTopGroup = {}, {}
  local function BoxFor(topGroup)
    local boxKey = BOX_PREFIX .. topGroup:lower()
    if not boxByTopGroup[boxKey] then
      boxByTopGroup[boxKey] = { key = boxKey, label = topGroup, parts = {}, container = true }
      boxes[#boxes + 1] = boxByTopGroup[boxKey]
    end
    return boxByTopGroup[boxKey]
  end
  -- DNS's box first: Equipment, the items sitting in DNS itself, then (below) its subgroups
  for _, builtIn in ipairs({ "gear", "dns" }) do
    if sectionByKey[builtIn] then table.insert(BoxFor(DNS).parts, builtIn) end
  end
  for _, section in ipairs(sections) do
    if section.path then table.insert(BoxFor(section.topGroup).parts, section.key) end
  end
  -- (a box showing only one section, under the box's own name, is drawn as just that section: Window.lua)
  local dnsBox = boxByTopGroup[BOX_PREFIX .. DNS:lower()]
  if dnsBox then Add(dnsBox) end
  for _, box in ipairs(boxes) do Add(box) end
  local suggestParts = {}
  for _, sectionKey in ipairs(SUGGEST.parts) do
    if sectionByKey[sectionKey] then suggestParts[#suggestParts + 1] = sectionKey end
  end
  local suggestName = Names()[SUGGEST.key]
  Add({ key = SUGGEST.key, label = type(suggestName) == "string" and suggestName or SUGGEST.label,
    parts = suggestParts, container = true })
  for _, key in ipairs(LAST_UNITS) do
    local section = sectionByKey[key]
    if key == ALL_ITEMS.key then
      Add(ALL_ITEMS)
    elseif section then
      Add({ key = section.key, label = section.label, parts = { section.key } })
    end
  end
end

-- Works the sections and units out again from the saved settings and TSM's groups as they were last read: at
-- login, and after any change to what's shown. The windows redraw on their own next refresh (the caller
-- asks for it).
function M.Rebuild()
  RebuildSections()
  RebuildUnits()
end
M.Rebuild() -- (the built-in layout, until the saved settings are there)

function M:OnSettingsLoaded()
  M.Rebuild()
end

-- TSM's groups may have changed (one made, renamed, moved or deleted in TSM): reads them again and, when they
-- did, works the sections out again. Called when the bags open or sort, never at login (TSM is still loading
-- its groups then). Returns whether anything changed.
function M.GroupsChanged()
  local paths = {}
  for _, path in ipairs(TSM.GroupPaths()) do
    if type(path) == "string" then paths[#paths + 1] = path end
  end
  table.sort(paths)
  local signature = table.concat(paths, "\n")
  if signature == groupsSignature then return false end
  groupsSignature, groupTree = signature, TSM.GroupTree()
  M.Rebuild()
  return true
end

-- Flips a TSM group's eye: on = that group is a section in the bags. Saved only when it isn't the group's
-- default (on inside DNS, off elsewhere). Equipment's and DNS's own eyes turn their built-in section on and off.
local function SaveGroupShown(path, on)
  local builtIn = BuiltInFor(path)
  if builtIn then
    Hidden()[builtIn] = not on or nil
  elseif on == InsideDNS(path) then
    Shown()[path:lower()] = nil
  else
    Shown()[path:lower()] = on
  end
end

function M.SetGroupShown(path, on)
  if type(path) ~= "string" then return end
  SaveGroupShown(path, on and true or false)
  if not M.GroupsChanged() then M.Rebuild() end
end

-- Flips a group's eye and the eye of every group under it, folded away or not (one rebuild). A subgroup whose
-- eye is a built-in section's switch (Equipment, or a group named DNS) keeps its own: that switch is shared
-- with other groups, so a parent's eye mustn't move it.
function M.SetGroupBranchShown(path, on)
  if type(path) ~= "string" then return end
  on = on and true or false
  SaveGroupShown(path, on)
  local parent = { path = path }
  for _, other in ipairs(TSM.GroupPaths()) do
    if type(other) == "string" and other ~= path and TSM.GroupContains(parent, other) and not BuiltInFor(other) then
      SaveGroupShown(other, on)
    end
  end
  if not M.GroupsChanged() then M.Rebuild() end
end

-- ============================================================================
-- The parts of the window that aren't TSM groups: Suggest (the box) with its three flag sections and Other
-- under it, then Quest and Keys. Each is a row with an eye and a name of its own in the groups sidebar, right
-- under the groups (M.SECTION_LIST, offered through the core), so everything the bags show is managed in one
-- place.
-- ============================================================================

-- The rows, top to bottom: { key, depth (1 = under Suggest) }. Suggest's own row stands for all four in it.
-- Equipment sets comes first: the Equipment section, filled by your equipment sets (and a TSM Equipment group,
-- for anyone who has one), shown in DNS's box.
local SECTION_ROWS = { { key = "gear", depth = 0 }, { key = SUGGEST.key, depth = 0 } }
for _, sectionKey in ipairs(SUGGEST_SECTIONS) do SECTION_ROWS[#SECTION_ROWS + 1] = { key = sectionKey, depth = 1 } end
for _, sectionKey in ipairs({ "quest", "keys" }) do
  SECTION_ROWS[#SECTION_ROWS + 1] = { key = sectionKey, depth = 0 }
end
-- A row's own name where it isn't its section's: the Equipment section's row says where its items come from
local ROW_LABELS = { gear = "Equipment sets" }

-- The built-in sections a row's eye turns on and off: its own, or all four of Suggest's for its row
local function SectionsOfRow(key)
  return key == SUGGEST.key and SUGGEST_SECTIONS or { key }
end

-- Whether a row is shown in the bags (Suggest: while any of its flags is)
function M.IsRowShown(key)
  local hidden = Hidden()
  for _, sectionKey in ipairs(SectionsOfRow(key)) do
    if not hidden[sectionKey] then return true end
  end
  return false
end

-- Turns a row on or off (Suggest: its three flags together)
function M.SetRowShown(key, on)
  local hidden = Hidden()
  for _, sectionKey in ipairs(SectionsOfRow(key)) do hidden[sectionKey] = not on or nil end
  M.Rebuild()
end

-- A row's name on screen: the player's (it names its section in the bags too), else its own
function M.RowName(key)
  local name = Names()[key]
  if type(name) == "string" then return name end
  return key == SUGGEST.key and SUGGEST.label or ROW_LABELS[key] or DEFAULT_LABELS[key]
end

-- Renames a row (an empty name, or its own name, puts its own back). Returns false for a key that isn't a row.
function M.RenameRow(key, name)
  local ownName = key == SUGGEST.key and SUGGEST.label or ROW_LABELS[key] or DEFAULT_LABELS[key]
  if not ownName then return false end
  name = type(name) == "string" and strtrim(name) or ""
  Names()[key] = (name ~= "" and name ~= ownName and name ~= DEFAULT_LABELS[key]) and name or nil
  M.Rebuild()
  return true
end

M.SECTION_LIST = {
  module = M,
  title = "Also in your bags",
  rows = function()
    local rows = {}
    for index, row in ipairs(SECTION_ROWS) do
      rows[index] = { key = row.key, depth = row.depth, label = M.RowName(row.key), isOn = M.IsRowShown(row.key),
        flagKey = Core.Config.SOURCES[row.key] and row.key or nil } -- (Suggest's three flag rows: their flag)
    end
    return rows
  end,
  set = function(key, on)
    M.SetRowShown(key, on)
    M.SectionsChanged()
  end,
  rename = function(key, name)
    M.RenameRow(key, name)
    M.SectionsChanged()
  end,
}

-- The units, top to bottom
function M.Units()
  return units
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

-- Each time the bags are sorted the flags are read from TSM again (the core keeps them in between), so a
-- source the player retuned in TSM shows at the next sort
function M.ClearCache()
  Core.Verdict.Clear()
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

-- The core's verdict for an item (Core.Verdict), asked once per item per arrange (item.verdict): what the flags
-- say after the core's rule (a DE flag on something that can't be disenchanted goes to AH, or Vendor when
-- soulbound; a soulbound DE item on a character without Enchanting to Vendor), and whether it's something you
-- keep (a DNS or Equipment group, an equipment set). A kept item never shows under a flag, even while its
-- own section is turned off.
local function VerdictOf(item)
  if not item.verdict then
    item.verdict = Core.Verdict.For({ itemString = item.itemString, itemID = item.itemID, isBound = item.isBound,
      inSet = item.inSet, group = item.group or false })
  end
  return item.verdict
end

local function Matches(section, item)
  if section.keyItems and item.isKey then return true end
  if section.quest and item.isQuest then return true end
  if section.sets and item.inSet then return true end
  if section.path and InPath(item.group, section.path) then return true end
  if section.groups and InGroups(item.group, section.groups) then return true end
  if section.grouped and item.group then return true end
  if section.flag then
    local verdict = VerdictOf(item)
    return not verdict.isKept and verdict.says[section.flag] == true
  end
  return false
end

-- The key of the section an item goes in, or nil (only in All items)
function M.SectionOf(item)
  for _, section in ipairs(checkOrder) do
    if Matches(section, item) then return section.key end
  end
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
  set = function(path, on)
    M.SetGroupShown(path, on)
    M.SectionsChanged()
  end,
  setBranch = function(path, on)
    M.SetGroupBranchShown(path, on)
    M.SectionsChanged()
  end,
}

-- After the sections changed somewhere other than the settings page: redraw what shows them (Window.lua sets
-- this)
function M.SectionsChanged() end

-- The flag sources a section needs that TSM doesn't have: { "rtauction", ... }
function M.MissingSources()
  local missing = {}
  for _, section in ipairs(sections) do -- (not the ones turned off)
    if section.flag then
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
    -- (its TSM group, a waiting RT Group Picker move counted already: the core knows)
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

ns.Suite.AddCommand("bags", M, "RT Bags: open or close your bags", function() M.Toggle() end)

function M:OnEnable()
  M.CreateOptions()
  M.EnableBags()
  -- An item's group changed inside the Suite (an RT Group Picker move, waiting for a reload): it shows in its new
  -- section right away. The sections are packed again, so no empty square is left where it was (the player
  -- moved it on purpose; nothing in the real bags moves).
  TSM.OnItemGroupChanged(Core.Guard(M, "showing an item in its new group", function() M.RefreshAll(true) end))
end
