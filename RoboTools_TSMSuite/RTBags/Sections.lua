-- RT Bags: the sections, the units the window shows, each group's eye, the built-in rows and the folds (RTBags.lua
-- is the module; this is part of it, logic only).

local _, ns = ...
local Core, M = ns.Core, ns.RTBags
local TSM = Core.TSM

-- ============================================================================
-- Sections: the rules an item is matched against, in one written order (M.PRIORITY, the first that matches wins):
-- keys and quest items always win, then your kept groups (Do Not Sell, set by you or worked out), equipment, Other
-- (kept items no group section claims), junk (grey items), your other groups, then the flags (Vendor beats DE and
-- AH, like RT Mail) and No Suggestion (in a group, no flag). Being soulbound gear doesn't put an item in
-- Equipment: it follows its flags like anything else.
-- The flag sections show what the core's Suggest says (Core.Suggest.For, asked in Items.lua), which applies the
-- flags' rule: a DE flag on something that can't be disenchanted (an enchanting mat) goes to AH, or Vendor when
-- soulbound; on a character without Enchanting, soulbound items flagged for DE go to Vendor. Something you keep
-- never shows under a flag, whatever is turned off.
-- An item no section matches is only in Full Inventory. A section's rule is one field: flag = a RoboTools flag
-- ("ah" / "de" / "vendor"), dnsFlag = kept items (Core.FileSystem.IsDNS), junk, path = one TSM group and its
-- subgroups (a group section), grouped (in any group), quest, keyItems, sets (equipment). small = smaller squares
-- (Keys, so the window stays compact).
--
-- M.SECTIONS are the built-in ones; any of them can be turned off (global.hidden) and put back later.
-- The group sections aren't saved: there's one for every TSM group whose eye is on (M.IsGroupShown), worked
-- out from TSM's group tree, so a group made, renamed or moved in TSM just shows up. The deeper group wins
-- when two of them hold an item (Food > Fruit beats Food), so a group with its eye off hands its items to the
-- next section that matches: Other (the DNS flag's own), for a kept group.
-- ============================================================================

-- The order an item is matched in, first to last. "keptGroups" and "groups" stand for the group sections: a kept
-- group is more specific than the Other section (the DNS flag's items) and goes before it, or its section would
-- always stay empty. Written once; the sections' `check` is their place in it.
M.PRIORITY = { "keys", "quest", "keptGroups", "gear", "dns", "junk", "groups", "vendor", "de", "ah", "other" }
local CHECK = {}
for place, key in ipairs(M.PRIORITY) do CHECK[key] = place end
-- What a group section's key and a group box's key start with, before the group's lowercase path
local GROUP_PREFIX, BOX_PREFIX = "group:", "box:"

-- Whether a group's items are kept (Do Not Sell: TSM lists no operation for it, or a waiting edit says so): such a
-- group starts shown, as a box of its own.
local function GroupIsKept(path)
  return (Core.FileSystem.IsDNSGroup(path)) -- (its first answer only)
end
-- The built-in section (or box) a group with a job stands for (Core.DNSGroup gives RoboTools' own groups their
-- jobs): its eye and that section's checkbox on the RT Bags page are one setting (global.hidden[key]), and the group
-- isn't a second box. Suggest's group is its box ("actions"), Full Inventory's is "all" (shown or hidden like the
-- rest).
local ROLE_SECTION = { equipment = "gear", quest = "quest", key = "keys", suggest = "actions", vendor = "vendor",
  de = "de", ah = "ah", other = "dns", junk = "junk", inventory = "all" }
local SUGGEST_PART_KEYS = { "vendor", "de", "ah" } -- (Suggest's group shows and hides these)
local function RoleSection(path)
  local role = Core.FileSystem.FolderAttr(path, Core.FileSystem.ROLE_ATTR)
  return role and ROLE_SECTION[role] or nil
end
-- The built-in box a group is by its job ("gear", "keys", "all"...), or nil for one of the player's own groups
M.RoleSection = RoleSection
-- The other way round: the job (Config.GROUP_TYPES' key) a built-in box or Suggest part stands for ("actions" ->
-- "suggest", "all" -> "inventory"), or nil. A group tree's view rows show its type icon.
local SECTION_ROLE = {}
for role, key in pairs(ROLE_SECTION) do SECTION_ROLE[key] = role end
function M.SectionRole(key) return SECTION_ROLE[key] end

M.SECTIONS = {
  { key = "dns", label = "Other", dnsFlag = true, check = CHECK.dns },
  { key = "gear", label = "Equipment", sets = true, check = CHECK.gear },
  { key = "ah", label = "AH", flag = "ah", check = CHECK.ah },
  { key = "de", label = "Disenchant", flag = "de", check = CHECK.de },
  { key = "vendor", label = "Vendor", flag = "vendor", check = CHECK.vendor },
  { key = "junk", label = "Junk", junk = true, check = CHECK.junk },
  { key = "other", label = Core.Config.NO_SUGGESTION, grouped = true, check = CHECK.other },
  { key = "quest", label = "Quest", quest = true, check = CHECK.quest },
  { key = "keys", label = "Keys", keyItems = true, check = CHECK.keys, small = true },
}

-- The built-in sections' own names (global.names[key] renames one on screen; its key never changes)
local DEFAULT_LABELS = {}
for _, section in ipairs(M.SECTIONS) do DEFAULT_LABELS[section.key] = section.label end

-- What the Suggest box shows, in order: the three flag sections, then No Suggestion (grouped, no flag: nothing to act
-- on, but it's the same "what's left to deal with" question). Junk (grey items) has a box of its own: it's a
-- Blizzard attribute, not something to act on.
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

-- What a group's eye is saved under: its path without the order numbers, lowercase, so numbering a group in TSM
-- never loses its eye and never changes its box's key
local function ShownKey(path)
  return Core.Order.PlainPath(path):lower()
end

-- The eyes the player flipped: { [ShownKey of the group] = true / false } (saved)
local function Shown()
  local saved = Saved()
  if not saved then return {} end
  if type(saved.shown) ~= "table" then saved.shown = {} end
  return saved.shown
end

-- A group that turns up after the bags' first look (made in TSM or in the Group Picker) comes in shown: ticked, its
-- eye on, a box in the bags. The groups seen are saved ({ [ShownKey] = true }); nothing saved yet is the first look
-- with this build, which only notes them, so the groups a player has keep their eyes.
local function NoteNewGroups(paths)
  local saved = Saved()
  if not saved then return end
  local firstLook = type(saved.knownGroups) ~= "table"
  if firstLook then saved.knownGroups = {} end
  local known, shown = saved.knownGroups, Shown()
  for _, path in ipairs(paths) do
    local key = ShownKey(path)
    if not known[key] then
      known[key] = true
      if not firstLook and shown[key] == nil and not RoleSection(path) then shown[key] = true end
    end
  end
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

-- Whether a TSM group shows as a section in the bags (its eye). A group with a job is its built-in box: its eye is
-- that box's checkbox (one setting). Any other group: the eye the player flipped, else on for a kept group (Do Not
-- Sell, set by you or worked out) and off for the rest.
function M.IsGroupShown(path)
  if type(path) ~= "string" then return false end
  local boxKey = RoleSection(path)
  if boxKey then return M.IsRowShown(M.RowKeyOf(boxKey)) end
  local flipped = Shown()[ShownKey(path)]
  if flipped ~= nil then return flipped end
  return GroupIsKept(path)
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
    -- (a section turned off still claims its items, so they land in no other section and show in Full Inventory
    -- only; it just isn't drawn: Units skips it)
    section.off = hidden[section.key] == true
    Add(section)
  end
  -- The group sections, in TSM's tree order (a group right before its subgroups)
  local function AddShownGroups(nodes)
    for _, node in ipairs(nodes) do
      if not RoleSection(node.path) and M.IsGroupShown(node.path) then
        local levels = TSM.PlainLevels(node.path)
        Add({ key = GROUP_PREFIX .. ShownKey(node.path), label = GroupLabel(levels), path = node.path,
          topGroup = levels[1], check = GroupIsKept(node.path) and CHECK.keptGroups or CHECK.groups,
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
-- Units: what's shown, top to bottom, in one order everywhere (BoxOrder.lua works it out): every
-- top-level TSM group's box in TSM's numbered order (Equipment, Quest and Keys included), and the boxes that are no
-- group (Suggest: the Vendor / Disenchant / AH flag sections and No Suggestion in one box, a view; Other: kept items
-- no group claims; Junk; Full Inventory) each right after the box the player put it under. The default is Equipment,
-- Suggest, Other, Quest, the player's groups, Junk, Full Inventory, Keys. A top-level group's box holds its sections
-- side by side under one header that folds them all.
-- Equipment, Quest and Keys are TSM groups once RoboTools' own groups are built (RT Setup or Sync builds them); one
-- the player dragged inside another top-level group is a part of that group's box instead.
-- A unit is { key, label, parts = { the keys of the sections it shows }, container = true when it's a box
-- with a header of its own }; Full Inventory is { key, label, all = true }.
-- ============================================================================

-- (its key stays "all" in saved settings, whatever it's called on screen)
local ALL_ITEMS = { key = "all", label = "Full Inventory", all = true,
  tip = "Every slot, each in its real bag spot, so nothing shifts when you loot or sell. Items already " ..
    "shown in an open section above are dimmed here." }
-- The flag sections' box (its key is the one it was saved under when it could be moved, so its fold stays)
local SUGGEST = { key = "actions", label = "Suggest", parts = SUGGEST_SECTIONS }
-- The built-in sections that stand for a group with a job in Core.DNSGroup, and which job each one is
local ROLE_OF_SECTION = { gear = "equipment", quest = "quest", keys = "key" }

local units, unitByKey, unitOfSection = {}, {}, {}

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
  local function On(key)
    local section = sectionByKey[key]
    return section ~= nil and not section.off
  end
  -- The group boxes: one per top-level group, made the first time one of its sections comes up
  local boxByTopGroup = {}
  local function BoxFor(topGroup)
    local boxKey = BOX_PREFIX .. topGroup:lower() -- (the same as M.BoxKey)
    if not boxByTopGroup[boxKey] then
      boxByTopGroup[boxKey] = { key = boxKey, label = topGroup, parts = {}, container = true }
    end
    return boxByTopGroup[boxKey]
  end
  -- Equipment, Quest and Keys: their own unit, unless the player dragged their group inside another top-level group
  -- (then they're a part of that group's box)
  local standalone = {}
  for _, key in ipairs({ "gear", "quest", "keys" }) do
    if On(key) then
      local path = Core.DNSGroup.PathOf(ROLE_OF_SECTION[key])
      if path and Core.FileSystem.Parent(path) ~= "" then
        table.insert(BoxFor(TSM.PlainLevels(path)[1]).parts, key)
      else
        standalone[key] = true
      end
    end
  end
  for _, section in ipairs(sections) do
    if section.path then table.insert(BoxFor(section.topGroup).parts, section.key) end
  end
  local function AddSection(key)
    local section = sectionByKey[key]
    if key == ALL_ITEMS.key then
      if not Hidden()[ALL_ITEMS.key] then Add(ALL_ITEMS) end -- (its eye or checkbox off: no box)
    elseif section and (standalone[key] or (not ROLE_OF_SECTION[key] and On(key))) then
      Add({ key = section.key, label = section.label, parts = { section.key } })
    end
  end
  local suggestParts = {}
  for _, sectionKey in ipairs(SUGGEST.parts) do
    if On(sectionKey) then suggestParts[#suggestParts + 1] = sectionKey end
  end
  local suggestName = Names()[SUGGEST.key]
  local suggest = { key = SUGGEST.key, label = type(suggestName) == "string" and suggestName or SUGGEST.label,
    parts = suggestParts, container = true }
  -- (a box showing only one section, under the box's own name, is drawn as just that section: Window.lua)
  local groupKeys = {}
  for _, top in ipairs(M.TopBoxKeys()) do groupKeys[#groupKeys + 1] = top.key end
  for _, key in ipairs(M.OrderBoxes(groupKeys)) do
    if key == SUGGEST.key then
      Add(suggest)
    elseif boxByTopGroup[key] then
      Add(boxByTopGroup[key])
    else
      AddSection(key)
    end
  end
end

-- A top-level group's box key (its plain name, lowercase, so a number in front never changes it)
---@param path string
---@return string
function M.BoxKey(path)
  return BOX_PREFIX .. (TSM.PlainLevels(path)[1] or path):lower()
end

-- Every top-level TSM group as a box, in TSM's order: { key, path }. Equipment, Quest and Keys are their sections'
-- keys ("gear", "quest", "keys"), the rest M.BoxKey. From TSM's groups as they were last read.
---@return table[]
function M.TopBoxKeys()
  local tops = {}
  for _, node in ipairs(groupTree) do
    tops[#tops + 1] = { key = RoleSection(node.path) or M.BoxKey(node.path), path = node.path }
  end
  return tops
end

-- Full Inventory's name on screen
function M.AllItemsLabel()
  return ALL_ITEMS.label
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

-- The groups' paths or jobs moved (a waiting move, a change in TSM): what shows them besides the bags catches up
-- (Options.lua sets this: the RT Bags page's tree follows the waiting order)
function M.GroupsMoved() end

-- TSM's groups may have changed (one made, renamed, moved or deleted in TSM): reads them again and, when they
-- did, works the sections out again. Called when the bags open or sort, never at login (TSM is still loading
-- its groups then). Returns whether anything changed. Each group's job counts too: a waiting rename or move tells
-- the bags before the job (a folder attribute) has moved to the new name, and the bags must redraw once it has, or a
-- dragged Keys keeps its old place until the reload. So does whether it is kept: a group turned Do Not Sell (or back)
-- gets or loses its box at once, while the edit still waits for Sync.
function M.GroupsChanged()
  local paths, folders = {}, {}
  for _, path in ipairs(Core.FileSystem.FolderPaths()) do -- (every folder: TSM groups and RT folders)
    if type(path) == "string" then
      paths[#paths + 1] = path .. "=" .. (RoleSection(path) or "") .. (GroupIsKept(path) and "=kept" or "")
      folders[#folders + 1] = path
    end
  end
  table.sort(paths)
  local signature = table.concat(paths, "\n")
  if signature == groupsSignature then return false end
  NoteNewGroups(folders)
  groupsSignature, groupTree = signature, Core.FileSystem.Tree()
  M.Rebuild()
  M.GroupsMoved()
  return true
end

-- The player's own top-level TSM groups, in TSM's order, as { path, label = its plain name }: every top-level group
-- except the ones with a job (Equipment, Quest, Keys...: those are built-in boxes). The tree is read again first.
---@return table[] rows { path, label }
function M.GroupRows()
  M.GroupsChanged()
  local rows = {}
  for _, node in ipairs(groupTree) do
    if not RoleSection(node.path) then
      rows[#rows + 1] = { path = node.path, label = TSM.PlainLevels(node.path)[1] or node.path }
    end
  end
  return rows
end

-- Flips a TSM group's eye: on = that group is a section in the bags. Saved only when it isn't the group's
-- default (on for a kept group, off elsewhere).
local function SaveGroupShown(path, on)
  local roleKey = RoleSection(path)
  if roleKey == SUGGEST.key then
    for _, key in ipairs(SUGGEST_PART_KEYS) do Hidden()[key] = (not on) or nil end
    return
  end
  if roleKey then
    Hidden()[roleKey] = (not on) or nil -- (Full Inventory too: it can be hidden like the rest)
    return
  end
  if on == GroupIsKept(path) then
    Shown()[ShownKey(path)] = nil
  else
    Shown()[ShownKey(path)] = on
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
  for _, other in ipairs(Core.FileSystem.FolderPaths()) do
    if other ~= path and Core.FileSystem.IsUnder(other, path) then SaveGroupShown(other, on) end
  end
  if not M.GroupsChanged() then M.Rebuild() end
end

-- After the sections changed (a group tree's eye, a checkbox on the settings page): redraw what shows them, the page's
-- checkboxes and every tree's eyes included, which are one setting (Takeover.lua sets this)
function M.SectionsChanged() end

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
    local boxKey = RoleSection(path)
    return boxKey and M.SectionTip(M.RowKeyOf(boxKey)) or nil
  end,
  -- (every group has its eye, Full Inventory too: one click does the same on every row)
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

-- ============================================================================
-- The built-in rows: the parts of the window that aren't plain TSM groups, each with a switch, a name and a hover
-- tip. The RT Bags page's tree and the Group Picker show them as views (M.VIEW_ROWS, BoxOrder.lua) or, once the TSM
-- group for one is built, as that group's row: its eye and the row's switch are one setting. M.SECTION_LIST is
-- the same rows as one flat list, offered through the core; no window reads that offer today.
-- ============================================================================

-- The rows, top to bottom: a section's key. The list mirrors the units: Equipment, Suggest with
-- Vendor, Disenchant and AH inside it, Other, Quest, Junk and Keys. A parent row turns its children on or
-- off too. "suggest" is only a parent: it has no section of its own.
local SECTION_ROWS = { "gear", "suggest", { key = "vendor", indent = true }, { key = "de", indent = true },
  { key = "ah", indent = true }, "dns", "quest", "junk", "keys" }
local CHILDREN = { suggest = SUGGEST_PART_KEYS }
local CHILD_OF = {}
for _, key in ipairs(SUGGEST_PART_KEYS) do CHILD_OF[key] = "suggest" end
-- What the flat list (M.SECTION_LIST) says about a row, for a window that shows it; none does today.
-- A row that says what fills it, to show dim after its name
local ROW_NOTES = { dns = "kept items in no group", gear = "sets, or you pick the items" }
-- The rows whose items the player picks (a hand-set list: Core.EquipmentList); the Equipment row is also filled by
-- the character's equipment sets
local LIST_FLAG_OF_ROW = { gear = "equipment" }
-- A row's own name where it isn't its section's (the Equipment row says where its items come from in its note)
local ROW_LABELS = { suggest = "Suggest" }

-- Whether a row is shown in the bags (Suggest: when any of its parts is)
function M.IsRowShown(key)
  if key == "suggest" then
    for _, child in ipairs(CHILDREN.suggest) do
      if not Hidden()[child] then return true end
    end
    return false
  end
  return not Hidden()[key]
end

-- What a section holds, for its checkbox's hover tip on the RT Bags page
local SECTION_TIPS = {
  dns = "Items RoboTools keeps (the game won't let you sell or move them, or their group is Do Not Sell) that sit " ..
    "in no group of yours. They stay in your bags.",
  vendor = "Items your vendor flag says to sell to a vendor.",
  de = "Items your disenchant flag says to disenchant.",
  ah = "Items your auction flag says to post on the auction house.",
  other = "Items in a group of yours that no flag has a Suggest for. They show in the Suggest box.",
  gear = "Items in your equipment sets, and any you mark as Equipment.",
  quest = "Quest items.",
  keys = "Keys.",
  suggest = "The Suggest box: Vendor, Disenchant and AH.",
  all = "Every slot, each in its real bag spot.\nOff: no Full Inventory box in your bags.",
  junk = "Grey (junk) items: a Blizzard attribute, so they never get a group. On: a Junk box, and they show in " ..
    "Full Inventory too.\nOff: they show nowhere in the bags. Their Suggest stays Vendor. Either way they never " ..
    "show in the Group Picker, and RT Mail has its own Show junk items box.",
}
---@param key string a section row's key
---@return string
function M.SectionTip(key)
  if key == "junk" or key == "all" then return SECTION_TIPS[key] end
  local tip = (SECTION_TIPS[key] or "") .. "\nOff: it isn't drawn; its items still show in Full Inventory."
  if key == "suggest" or CHILD_OF[key] then -- (Suggest and its parts: views, with no items in their TSM group)
    tip = tip .. "\nIts TSM group stays empty: what shows here is worked out item by item."
  end
  return tip
end

-- Turns a row on or off
function M.SetRowShown(key, on)
  if key ~= "suggest" then Hidden()[key] = not on or nil end
  for _, child in ipairs(CHILDREN[key] or {}) do Hidden()[child] = not on or nil end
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
      local key = type(row) == "table" and row.key or row
      rows[index] = { key = key, label = M.RowName(key), isOn = M.IsRowShown(key), note = ROW_NOTES[key],
        indent = type(row) == "table" and row.indent or nil,
        parent = CHILD_OF[key], -- (Vendor, Disenchant and AH: Suggest's parts; the views read this)
        listFlag = LIST_FLAG_OF_ROW[key], -- (the hand-set list a row's items come from)
        flagKey = Core.Config.SOURCES[key] and key or nil } -- (the three flag rows: their flag)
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

-- The boxes a new install starts with folded, per window: what you keep (Equipment, Quest, Keys; in the bank Other
-- too). What you act on starts open: Suggest, Other in the bags, Full Inventory and your own groups' boxes.
local FOLDED_AT_START = {
  bags = { gear = true, quest = true, keys = true },
  bank = { gear = true, quest = true, keys = true, dns = true },
}

function M.IsCollapsed(unitKey, viewKey)
  local saved = CollapsedTable(viewKey)[unitKey]
  if saved ~= nil then return saved == true end
  -- (a new install: global.foldNew. Anyone who had the bags before schema 7 keeps every unsaved box open.)
  return M.db.global.foldNew == true and FOLDED_AT_START[viewKey == "bank" and "bank" or "bags"][unitKey] == true
end

-- Folds / unfolds a unit (clicking its header). Unfolded is saved as false, not left out: some sections
-- start folded, and one left out would fold again at the next login.
function M.ToggleCollapsed(unitKey, viewKey)
  CollapsedTable(viewKey)[unitKey] = not M.IsCollapsed(unitKey, viewKey)
end

-- Whether an item is on show in an open section above (so Full Inventory dims it)
function M.ShownAbove(item, viewKey)
  local unit = item and item.section and unitOfSection[item.section]
  return unit ~= nil and not M.IsCollapsed(unit.key, viewKey)
end

