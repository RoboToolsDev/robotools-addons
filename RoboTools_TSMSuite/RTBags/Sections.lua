-- RT Bags: the sections, the units the window shows and the folds (RTBags.lua is the module; this is part of it).

local _, ns = ...
local Core, M = ns.Core, ns.RTBags
local TSM = Core.TSM

-- ============================================================================
-- Sections: the rules an item is matched against, in one written order (M.PRIORITY, the first that matches wins):
-- keys and quest items always win, then your groups inside DNS, the DNS flag, equipment sets, your other groups,
-- then the flags (Vendor beats DE and AH, like RT Mail). Being soulbound gear doesn't put an item in Equipment: it
-- follows its flags like anything else.
-- The flag sections follow the core's rule (Core.Item.Suggestions): a DE flag on something that can't be
-- disenchanted (an enchanting mat) goes to AH, or Vendor when soulbound; on a character without Enchanting,
-- soulbound items flagged for DE go to Vendor. Something you keep (the DNS flag, an equipment set) never shows
-- under a flag, whatever is turned off.
-- An item no section matches is only in All items. Rules: flag = a RoboTools flag ("ah" / "de" / "vendor"),
-- dnsFlag = the DNS flag's items (Core.DoNotSell), path = one TSM group and its subgroups (a group section),
-- grouped, quest, keyItems, sets (equipment set items). small = smaller squares (Keys, so the window stays
-- compact).
--
-- M.SECTIONS are the built-in ones; any of them can be turned off (global.hidden) and put back later.
-- The group sections aren't saved: there's one for every TSM group whose eye is on (M.IsGroupShown), worked
-- out from TSM's group tree, so a group made, renamed or moved in TSM just shows up. The deeper group wins
-- when two of them hold an item (DNS > Food beats DNS), so a group with its eye off hands its items to the
-- next section that matches: the DNS flag's own, for a group inside DNS.
-- ============================================================================

local DNS = Core.Config.DNS_GROUP
-- The order an item is matched in, first to last. "groupsInDNS" and "groups" stand for the group sections: a
-- group inside a DNS group is more specific than the DNS flag and goes before it, or its section would always
-- stay empty. Written once; the sections' `check` is their place in it.
M.PRIORITY = { "keys", "quest", "groupsInDNS", "dns", "gear", "groups", "vendor", "de", "ah", "other" }
local CHECK = {}
for place, key in ipairs(M.PRIORITY) do CHECK[key] = place end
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
-- The built-in section a group with a job in the DNS tree stands for (Core.DNSGroup, ADR 0017): its eye and that
-- section's checkbox on the RT Bags page are one setting (global.hidden[key]), and the group isn't a second box
local ROLE_SECTION = { root = "dns", equipment = "gear", quest = "quest", key = "keys" }
local function RoleSection(path)
  local role = Core.FileSystem.FolderAttr(path, Core.FileSystem.ROLE_ATTR)
  return role and ROLE_SECTION[role] or nil
end

M.SECTIONS = {
  { key = "dns", label = Core.Config.DNS_NAME, dnsFlag = true, check = CHECK.dns },
  { key = "gear", label = "Equipment", sets = true, check = CHECK.gear },
  { key = "ah", label = "AH", flag = "ah", check = CHECK.ah },
  { key = "de", label = "Disenchant", flag = "de", check = CHECK.de },
  { key = "vendor", label = "Vendor", flag = "vendor", check = CHECK.vendor },
  { key = "other", label = "Other", grouped = true, check = CHECK.other },
  { key = "quest", label = "Quest", quest = true, check = CHECK.quest },
  { key = "keys", label = "Keys", keyItems = true, check = CHECK.keys, small = true },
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

-- The same sections in the order an item is matched against them (lowest check first)
function M.CheckOrder()
  return checkOrder
end

-- Whether a TSM group shows as a section in the bags (its eye). Every TSM group is an ordinary group here, the one
-- named DNS and one named Equipment too (their built-in sections are the DNS flag and equipment sets, with rows of
-- their own); a group inside a DNS group starts on, any other starts off.
function M.IsGroupShown(path)
  if type(path) ~= "string" then return false end
  local roleKey = RoleSection(path)
  if roleKey then return not Hidden()[roleKey] end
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
      if not RoleSection(node.path) and M.IsGroupShown(node.path) then
        local levels = TSM.GroupLevels(node.path)
        Add({ key = GROUP_PREFIX .. node.path:lower(), label = GroupLabel(levels), path = node.path,
          topGroup = levels[1], check = InsideDNS(node.path) and CHECK.groupsInDNS or CHECK.groups,
          depth = #levels })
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
  -- DNS's box first: the DNS flag's items, then (below) the groups inside DNS. Equipment (equipment sets) has a box
  -- of its own right after it (UAT 1t, Robot): it isn't part of Do Not Sell.
  if sectionByKey.dns then table.insert(BoxFor(DNS).parts, "dns") end
  for _, section in ipairs(sections) do
    if section.path then table.insert(BoxFor(section.topGroup).parts, section.key) end
  end
  -- (a box showing only one section, under the box's own name, is drawn as just that section: Window.lua)
  local dnsBox = boxByTopGroup[BOX_PREFIX .. DNS:lower()]
  if dnsBox then Add(dnsBox) end
  if sectionByKey.gear then
    Add({ key = "gear", label = sectionByKey.gear.label, parts = { "gear" } })
  end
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
  for _, path in ipairs(Core.FileSystem.FolderPaths()) do -- (every folder: TSM groups and RT folders)
    if type(path) == "string" then paths[#paths + 1] = path end
  end
  table.sort(paths)
  local signature = table.concat(paths, "\n")
  if signature == groupsSignature then return false end
  groupsSignature, groupTree = signature, Core.FileSystem.Tree()
  M.Rebuild()
  return true
end

-- Flips a TSM group's eye: on = that group is a section in the bags. Saved only when it isn't the group's
-- default (on inside DNS, off elsewhere).
local function SaveGroupShown(path, on)
  local roleKey = RoleSection(path)
  if roleKey then
    Hidden()[roleKey] = (not on) or nil
    return
  end
  if on == InsideDNS(path) then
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

-- Flips a group's eye and the eye of every group under it, folded away or not (one rebuild).
function M.SetGroupBranchShown(path, on)
  if type(path) ~= "string" then return end
  on = on and true or false
  SaveGroupShown(path, on)
  local parent = { path = path }
  for _, other in ipairs(Core.FileSystem.FolderPaths()) do
    if type(other) == "string" and other ~= path and TSM.GroupContains(parent, other) then
      SaveGroupShown(other, on)
    end
  end
  if not M.GroupsChanged() then M.Rebuild() end
end

-- ============================================================================
-- The parts of the window that aren't TSM groups, each a row with an eye and a name of its own in the groups
-- sidebar, right under the groups (M.SECTION_LIST, offered through the core), so everything the bags show is
-- managed in one place. Two flat lists, no parent row: the RoboTools flags (DNS, Vendor, Disenchant, AH), then the
-- built-in ones (Equipment sets, Quest, Keys). Other has no row: it's always on, in the Suggest box.
-- ============================================================================

-- The rows, top to bottom: a section's key, or { heading = text } for the label that starts the second list.
-- Equipment sets: the Equipment section, filled by your equipment sets, shown in DNS's box.
local SECTION_ROWS = { "dns", "vendor", "de", "ah", { heading = "Built-in" }, "gear", "quest", "keys" }
-- A row that says what fills it, shown dim after its name: DNS is the one flag you fill yourself (from the Group
-- Picker: its Add to DNS button, or an item dragged onto this row)
local ROW_NOTES = { dns = "you pick the items", gear = "sets, or you pick the items" }
-- The rows whose items the player picks (by hand-set flag: Core.DoNotSell, Core.EquipmentList); the Equipment row is
-- also filled by the character's equipment sets
local LIST_FLAG_OF_ROW = { dns = "dns", gear = "equipment" }
-- A row's own name where it isn't its section's (none now: the Equipment row says where its items come from in its
-- note instead)
local ROW_LABELS = {}

-- Whether a row is shown in the bags
function M.IsRowShown(key)
  return not Hidden()[key]
end

-- What a section holds, for its checkbox's hover tip on the RT Bags page
local SECTION_TIPS = {
  dns = "Items that are Do Not Sell: the game won't let you sell or move them, or their group is Do Not Sell. " ..
    "They stay in your bags.",
  vendor = "Items your vendor flag says to sell to a vendor.",
  de = "Items your disenchant flag says to disenchant.",
  ah = "Items your auction flag says to post on the auction house.",
  gear = "Items in your equipment sets, and any you mark as Equipment.",
  quest = "Quest items.",
  keys = "Keys.",
}
---@param key string a section row's key
---@return string
function M.SectionTip(key)
  return (SECTION_TIPS[key] or "") .. "\nOff: this section isn't drawn; its items show in All items."
end

-- Turns a row on or off
function M.SetRowShown(key, on)
  Hidden()[key] = not on or nil
  M.Rebuild()
end

-- A row's name on screen: the player's (it names its section in the bags too), else its own
function M.RowName(key)
  local name = Names()[key]
  if type(name) == "string" then return name end
  return ROW_LABELS[key] or DEFAULT_LABELS[key]
end

-- Renames a row (an empty name, or its own name, puts its own back). Returns false for a key that isn't a row.
function M.RenameRow(key, name)
  local ownName = ROW_LABELS[key] or DEFAULT_LABELS[key]
  if not ownName then return false end
  name = type(name) == "string" and strtrim(name) or ""
  Names()[key] = (name ~= "" and name ~= ownName and name ~= DEFAULT_LABELS[key]) and name or nil
  M.Rebuild()
  return true
end

M.SECTION_LIST = {
  module = M,
  title = "RT Flags",
  rows = function()
    local rows = {}
    for index, row in ipairs(SECTION_ROWS) do
      if type(row) == "table" then
        rows[index] = { heading = row.heading }
      else
        rows[index] = { key = row, label = M.RowName(row), isOn = M.IsRowShown(row), note = ROW_NOTES[row],
          listFlag = LIST_FLAG_OF_ROW[row], -- (a hand-set flag's row takes dropped items, RT Group Picker)
          flagKey = Core.Config.SOURCES[row] and row or nil } -- (the three flag rows: their flag)
      end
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

