-- RT Bags: the sections, the boxes that hold them, each group's eye and the built-in rows. Makes no frames

local _, ns = ...
local Core, M = ns.Core, ns.RTBags
local TSM = Core.TSM

--- Sections: the rules an item is matched against, first match wins. One with no match is only in Full Inventory

local Flags = Core.Flags
-- A kept group goes before Other ("dns"), or its section would always stay empty
local MATCH_BEFORE_FLAGS = { "keys", "quest", "keptGroups", "gear", "dns", "junk", "groups" }
local MATCH_AFTER_FLAGS = { "other" }
M.PRIORITY = {} -- the whole match order, with the flag rows in between
local CHECK = {} -- [key] = its place in M.PRIORITY

-- What a group section's key and a group box's key start with, before the group's lowercase path
local GROUP_PREFIX, BOX_PREFIX = "group:", "box:"

--- Check whether a group's items are kept (Do Not Sell)
local function GroupIsKept(path)
  return (Core.FileSystem.IsDNSGroup(path)) -- the first answer only
end

-- The built-in section or box each job stands for. That group's eye and the section's checkbox are one setting
local ROLE_SECTION = {
  equipment = "gear",
  quest = "quest",
  key = "keys",
  suggest = "actions",
  other = "dns",
  junk = "junk",
  inventory = "all",
}

local function SectionOfRole(role)
  return ROLE_SECTION[role] or (Flags.Has(role) and role) or nil
end

--- Get the built-in box a group's job stands for ("gear", "all"), or nil for one of the player's own groups
local function RoleSection(path)
  local role = Core.FileSystem.FolderAttr(path, Core.FileSystem.ROLE_ATTR)
  return role and SectionOfRole(role) or nil
end

M.RoleSection = RoleSection

local SECTION_ROLE = {}
for role, key in pairs(ROLE_SECTION) do SECTION_ROLE[key] = role end

--- Get the job a built-in box or Suggest part stands for: "suggest" for "actions"
function M.SectionRole(key)
  return SECTION_ROLE[key] or (Flags.Has(key) and key) or nil
end

-- The built-in sections that are no flag's. M.SECTIONS has the flag rows' in between
local BEFORE_FLAGS = {
  { key = "dns", label = "Other", dnsFlag = true },
  { key = "gear", label = "Equipment", sets = true },
}
local AFTER_FLAGS = {
  { key = "junk", label = "Junk", junk = true },
  { key = "other", label = Core.Config.NO_SUGGESTION, grouped = true },
  { key = "quest", label = "Quest", quest = true },
  { key = "keys", label = "Keys", keyItems = true, small = true },
}
M.SECTIONS = {}

-- The built-in sections' own names, by key
local DEFAULT_LABELS = { suggest = "Suggest" }
for _, list in ipairs({ BEFORE_FLAGS, AFTER_FLAGS }) do
  for _, section in ipairs(list) do
    DEFAULT_LABELS[section.key] = section.label
  end
end

-- The flag rows' keys share one list with these, so a new flag can't take one
local OWN_KEYS = { "actions", "all", "groups", "keptGroups" }
for key in pairs(DEFAULT_LABELS) do OWN_KEYS[#OWN_KEYS + 1] = key end
Flags.Reserve(OWN_KEYS)

-- What ReadFlagRows fills: the flag keys by priority, the Suggest box's sections, the page's rows, each row's parent
local flagKeys, suggestSections, sectionRows, CHILD_OF = {}, {}, {}, {}

--- Add one list's entries to another, and return it
local function Append(list, more)
  for _, entry in ipairs(more) do list[#list + 1] = entry end
  return list
end

--- Fill a list with the entries of the lists given. In place, since others hold on to the same table
local function Refill(list, ...)
  for index = #list, 1, -1 do list[index] = nil end
  for _, part in ipairs({ ... }) do Append(list, part) end
end

--- Read the flag rows, and give each its section, its place in the match order and its row
local function ReadFlagRows()
  Refill(flagKeys, Flags.Keys())
  Refill(M.PRIORITY, MATCH_BEFORE_FLAGS, flagKeys, MATCH_AFTER_FLAGS)
  for key in pairs(CHECK) do CHECK[key] = nil end
  for place, key in ipairs(M.PRIORITY) do CHECK[key] = place end
  local flagSections = {}
  for _, key in ipairs(flagKeys) do
    flagSections[#flagSections + 1] = { key = key, label = Flags.Label(key), flag = key }
  end

  Refill(M.SECTIONS, BEFORE_FLAGS, flagSections, AFTER_FLAGS)
  for _, section in ipairs(M.SECTIONS) do section.check = CHECK[section.key] end
  Refill(suggestSections, flagKeys, { "other" })
  Refill(sectionRows, { "gear", "suggest" }, flagKeys, { "dns", "quest", "junk", "keys" })
  for key in pairs(CHILD_OF) do CHILD_OF[key] = nil end
  for _, key in ipairs(flagKeys) do CHILD_OF[key] = "suggest" end
end

ReadFlagRows()

-- The sections: all of them, by key, and in match order. M.Rebuild fills these
local sections, sectionByKey, checkOrder = {}, {}, {}
M.sectionByKey = sectionByKey

-- TSM's groups as last read, and as one text to tell when they changed
local groupTree, groupsSignature = {}, nil

--- Get the saved settings, or nil until they're loaded
local function Saved()
  return M.db and M.db.global
end

--- Get the built-in sections that are off, as { [key] = true }
local function Hidden()
  local saved = Saved()
  if not saved then
    return {}
  end

  if type(saved.hidden) ~= "table" then
    saved.hidden = {}
  end

  return saved.hidden
end

--- Get what a group's eye is saved under: its path in lowercase, without numbers, so numbering the group keeps its eye
local function ShownKey(path)
  return Core.Order.PlainPath(path):lower()
end

--- Get the eyes the player flipped, as { [ShownKey of the group] = true or false }
local function Shown()
  local saved = Saved()
  if not saved then
    return {}
  end

  if type(saved.shown) ~= "table" then
    saved.shown = {}
  end

  return saved.shown
end

--- Turn on the eye of each group made since the bags' first look. That look only notes the groups there are
local function NoteNewGroups(paths)
  local saved = Saved()
  if not saved then
    return
  end

  local firstLook = type(saved.knownGroups) ~= "table"
  if firstLook then
    saved.knownGroups = {}
  end

  local known, shown = saved.knownGroups, Shown()
  for _, path in ipairs(paths) do
    local key = ShownKey(path)
    if not known[key] then
      known[key] = true
      if not firstLook and shown[key] == nil and not RoleSection(path) then
        shown[key] = true
      end
    end
  end
end

function M.AllSections()
  return sections
end

--- List the sections in the order an item is matched against them
function M.CheckOrder()
  return checkOrder
end

--- Check whether a group shows in the bags: by the player's own choice, else on for a kept group and off for the rest
function M.IsGroupShown(path)
  if type(path) ~= "string" then
    return false
  end

  local boxKey = RoleSection(path)
  if boxKey then
    return M.IsRowShown(M.RowKeyOf(boxKey))
  end

  local flipped = Shown()[ShownKey(path)]
  if flipped ~= nil then
    return flipped
  end

  return GroupIsKept(path)
end

--- Name a group's section: its path under its top-level group ("Restock > Food"), or that group's own name
local function GroupLabel(levels)
  if #levels <= 1 then
    return levels[1] or ""
  end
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

  local hidden = Hidden()
  for _, section in ipairs(M.SECTIONS) do
    -- One that's off still claims its items, so they land in no other section. It just isn't drawn
    section.off = hidden[section.key] == true
    Add(section)
  end

  --- Add the sections of the groups that show, in TSM's order
  local function AddShownGroups(nodes)
    for _, node in ipairs(nodes) do
      if not RoleSection(node.path) and M.IsGroupShown(node.path) then
        local levels = TSM.PlainLevels(node.path)
        Add({
          key = GROUP_PREFIX .. ShownKey(node.path),
          label = GroupLabel(levels),
          path = node.path,
          check = GroupIsKept(node.path) and CHECK.keptGroups or CHECK.groups,
          depth = #levels,
        })
      end

      AddShownGroups(node.children)
    end
  end

  if Saved() then
    AddShownGroups(groupTree)
  end

  -- Lowest check first, then the deeper group, so Food > Fruit beats Food
  table.sort(checkOrder, function(a, b)
    if a.check ~= b.check then
      return a.check < b.check
    end

    if (a.depth or 0) ~= (b.depth or 0) then
      return (a.depth or 0) > (b.depth or 0)
    end

    return a.index < b.index
  end)
end

--- Units: the boxes, top to bottom (BoxOrder.lua has their order)

-- Saved under "all", whatever it's called on screen
local ALL_ITEMS = { key = "all", label = "Full Inventory", all = true }
-- Saved under "actions" from the start, so its fold stays
local SUGGEST = { key = "actions", label = "Suggest" }
-- The job each of these sections has when it's a TSM group
local ROLE_OF_SECTION = { gear = "equipment", quest = "quest", keys = "key" }

-- A unit: { key, label, parts = { section key, ... }, container = true for a box with a header of its own }
local units, unitByKey, unitOfSection = {}, {}, {}

--- Get the key of the box a group sits in: its top-level group's, or the built-in one with that group's job
local function BoxKeyOf(path)
  local parent = Core.FileSystem.Parent(path)
  while parent ~= "" do
    path, parent = parent, Core.FileSystem.Parent(parent)
  end
  return RoleSection(path) or M.BoxKey(path)
end

local function RebuildUnits()
  units = {}
  for key in pairs(unitByKey) do unitByKey[key] = nil end
  for key in pairs(unitOfSection) do unitOfSection[key] = nil end
  --- Add a box, unless nothing in it is on
  local function Add(unit)
    if unitByKey[unit.key] or (unit.parts and #unit.parts == 0) then
      return
    end

    units[#units + 1] = unit
    unitByKey[unit.key] = unit
    for _, sectionKey in ipairs(unit.parts or {}) do
      unitOfSection[sectionKey] = unit
    end
  end

  local function On(key)
    local section = sectionByKey[key]
    return section ~= nil and not section.off
  end

  -- What the groups put in each top-level group's box
  local boxes = {}
  local function PutInBox(path, sectionKey)
    local boxKey = BoxKeyOf(path)
    local box = boxes[boxKey] or { key = boxKey, label = TSM.PlainLevels(path)[1], parts = {}, container = true }
    boxes[boxKey] = box
    box.parts[#box.parts + 1] = sectionKey
  end

  -- A box of their own, unless the player dragged their group inside another top-level one
  local standalone = {}
  for _, key in ipairs({ "gear", "quest", "keys" }) do
    if On(key) then
      local path = Core.DNSGroup.PathOf(ROLE_OF_SECTION[key])
      if path and Core.FileSystem.Parent(path) ~= "" then
        PutInBox(path, key)
      else
        standalone[key] = true
      end
    end
  end

  for _, section in ipairs(sections) do
    if section.path then
      PutInBox(section.path, section.key)
    end
  end

  --- Add a built-in box: its own section and what its group holds. In Suggest, No Suggestion goes last
  local function AddBuiltIn(key)
    local section, inside = sectionByKey[key], boxes[key] and boxes[key].parts or {}
    if key == ALL_ITEMS.key then
      for _, partKey in ipairs(inside) do
        Add({ key = partKey, label = sectionByKey[partKey].label, parts = { partKey } })
      end

      if not Hidden()[ALL_ITEMS.key] then
        Add(ALL_ITEMS)
      end
    elseif key == SUGGEST.key then
      local parts = {}
      for _, sectionKey in ipairs(suggestSections) do
        if sectionKey == "other" then
          Append(parts, inside)
        end

        if On(sectionKey) then
          parts[#parts + 1] = sectionKey
        end
      end

      Add({ key = key, label = SUGGEST.label, parts = parts, container = true })
    elseif section then
      local own = standalone[key] or (not ROLE_OF_SECTION[key] and On(key))
      Add({
        key = key,
        label = section.label,
        parts = Append(own and { key } or {}, inside),
        container = #inside > 0 or nil,
      })
    end
  end

  local groupKeys = {}
  for _, top in ipairs(M.TopBoxKeys()) do
    groupKeys[#groupKeys + 1] = top.key
  end

  for _, key in ipairs(M.OrderBoxes(groupKeys)) do
    if boxes[key] and not (sectionByKey[key] or key == SUGGEST.key or key == ALL_ITEMS.key) then
      Add(boxes[key]) -- one of the player's own groups
    else
      AddBuiltIn(key)
    end
  end
end

--- Get a top-level group's box key, which numbering the group never changes
---@param path string
---@return string
function M.BoxKey(path)
  return BOX_PREFIX .. (TSM.PlainLevels(path)[1] or path):lower()
end

--- Get a group's section key, which numbering the group never changes
function M.GroupSectionKey(path)
  return GROUP_PREFIX .. ShownKey(path)
end

--- Check whether the bags show this box or section now
function M.HasFold(key)
  return unitByKey[key] ~= nil or unitOfSection[key] ~= nil
end

--- List every top-level TSM group as a box, in TSM's order: { key, path }
---@return table[]
function M.TopBoxKeys()
  local tops = {}
  for _, node in ipairs(groupTree) do
    tops[#tops + 1] = { key = RoleSection(node.path) or M.BoxKey(node.path), path = node.path }
  end
  return tops
end

--- Get Full Inventory's name on screen
function M.AllItemsLabel()
  return ALL_ITEMS.label
end

--- Work the sections and boxes out again, from the settings and TSM's groups as last read. The caller redraws
function M.Rebuild()
  RebuildSections()
  RebuildUnits()
end

M.Rebuild() -- the built-in layout, until the saved settings are there

-- A flag row added while Suggest is off starts off too
Flags.OnChanged(function()
  local suggestOff, had = not M.IsRowShown("suggest"), {}
  for _, key in ipairs(flagKeys) do had[key] = true end
  ReadFlagRows()
  for _, key in ipairs(flagKeys) do
    if suggestOff and not had[key] then
      Hidden()[key] = true
    end
  end

  M.Rebuild()
  M.SectionsChanged()
end)

function M:OnSettingsLoaded()
  M.Rebuild()
end

--- Tell what else shows the groups that their paths or jobs moved. Options.lua sets this
function M.GroupsMoved() end

--- Read TSM's groups again, and return whether anything changed. Never at login: TSM is still loading them then
function M.GroupsChanged()
  local paths, folders = {}, {}
  for _, path in ipairs(Core.FileSystem.FolderPaths()) do -- TSM groups and RT folders
    if type(path) == "string" then
      -- The job counts too: a waiting move gets here before its job has moved, and the bags must redraw once it has
      paths[#paths + 1] = path .. "=" .. (RoleSection(path) or "") .. (GroupIsKept(path) and "=kept" or "")
      folders[#folders + 1] = path
    end
  end

  table.sort(paths)
  local signature = table.concat(paths, "\n")
  if signature == groupsSignature then
    return false
  end

  NoteNewGroups(folders)
  groupsSignature, groupTree = signature, Core.FileSystem.Tree()
  M.Rebuild()
  M.GroupsMoved()
  return true
end

--- List the player's own top-level groups in TSM's order, after reading TSM's groups again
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

--- Save a group's eye, unless it's the group's default (on for a kept group, off for the rest)
local function SaveGroupShown(path, on)
  local roleKey = RoleSection(path)
  if roleKey == SUGGEST.key then
    for _, key in ipairs(flagKeys) do Hidden()[key] = (not on) or nil end
    return
  end

  if roleKey then
    Hidden()[roleKey] = (not on) or nil
    return
  end

  if on == GroupIsKept(path) then
    Shown()[ShownKey(path)] = nil
  else
    Shown()[ShownKey(path)] = on
  end
end

function M.SetGroupShown(path, on)
  if type(path) ~= "string" then
    return
  end

  SaveGroupShown(path, on and true or false)
  if not M.GroupsChanged() then
    M.Rebuild()
  end
end

--- Flip a group's eye, and the eye of every group under it
function M.SetGroupBranchShown(path, on)
  if type(path) ~= "string" then
    return
  end

  on = on and true or false
  SaveGroupShown(path, on)
  for _, other in ipairs(Core.FileSystem.FolderPaths()) do
    if other ~= path and Core.FileSystem.IsUnder(other, path) then
      SaveGroupShown(other, on)
    end
  end

  if not M.GroupsChanged() then
    M.Rebuild()
  end
end

--- Redraw everything that shows the sections, the page and the trees included. Takeover.lua sets this
function M.SectionsChanged() end

--- The built-in rows: what in the window isn't one of the player's own groups, each with a switch, a name and a tip

-- A parent row turns its children on or off too
local CHILDREN = { suggest = flagKeys }

--- Check whether a row is on. Suggest is when any of its parts is
function M.IsRowShown(key)
  if key == "suggest" then
    for _, child in ipairs(CHILDREN.suggest) do
      if not Hidden()[child] then
        return true
      end
    end

    return false
  end

  return not Hidden()[key]
end

-- What each section holds, for its checkbox's tip
local SECTION_TIPS = {
  dns = "Items RoboTools keeps (the game won't let you sell or move them, or their group is Do Not Sell) that sit "
    .. "in no group of yours. They stay in your bags.",
  other = "Items in a group of yours that no flag has a Suggest for. They show in the Suggest box.",
  gear = "Items in your equipment sets, and any you mark as Equipment.",
  quest = "Quest items.",
  keys = "Keys.",
  all = "Every slot, each in its real bag spot.\nOff: no Full Inventory box in your bags.",
  junk = "Grey (junk) items: a Blizzard attribute, so they never get a group. On: a Junk box, and they show in "
    .. "Full Inventory too.\nOff: they show nowhere in the bags. Their Suggest stays Vendor. Either way they never "
    .. "show in the Group Picker, and RT Mail has its own Show junk items box.",
}

local function HoldsTip(key)
  if Flags.Has(key) then
    return Flags.Holds(key) or ("Items your %s flag suggests."):format(Flags.Label(key))
  end

  if key ~= "suggest" then
    return SECTION_TIPS[key] or ""
  end

  local labels = {} -- "Vendor, Disenchant and AH"
  for index, flagKey in ipairs(flagKeys) do
    labels[index] = Flags.Label(flagKey)
  end

  local last = table.remove(labels) or ""
  return "The Suggest box: " .. (#labels > 0 and table.concat(labels, ", ") .. " and " or "") .. last .. "."
end

---@param key string a section row's key
---@return string
function M.SectionTip(key)
  if key == "junk" or key == "all" then
    return SECTION_TIPS[key]
  end

  local tip = HoldsTip(key) .. "\nOff: it isn't drawn; its items still show in Full Inventory."
  -- Suggest and its parts are only views. A flag row added later has no TSM group at all
  if key == "suggest" or (CHILD_OF[key] and Flags.GroupName(key)) then
    tip = tip .. "\nIts TSM group stays empty: what shows here is worked out item by item."
  end

  return tip
end

--- Turn a row on or off, its children too
function M.SetRowShown(key, on)
  if key ~= "suggest" then
    Hidden()[key] = not on or nil
  end

  for _, child in ipairs(CHILDREN[key] or {}) do
    Hidden()[child] = not on or nil
  end

  M.Rebuild()
end

function M.RowName(key)
  return DEFAULT_LABELS[key] or Flags.Label(key)
end

-- The rows as one list, top to bottom, each flag row with Suggest as its parent
M.SECTION_LIST = {
  rows = function()
    local rows = {}
    for index, key in ipairs(sectionRows) do
      rows[index] = { key = key, label = M.RowName(key), parent = CHILD_OF[key] }
    end
    return rows
  end,
}

function M.Units()
  return units
end

--- Check whether an item shows in an open section above, so Full Inventory dims it
function M.ShownAbove(item, viewKey)
  local key = item and item.section
  local unit, section = key and unitOfSection[key], key and sectionByKey[key]
  if unit == nil or M.IsCollapsed(unit.key, viewKey) then
    return false
  end

  if not (unit.container and section) then
    return true
  end

  -- Folded inside its box, or in a folded subgroup
  if section.depth ~= 1 and M.IsCollapsed(key, viewKey) then
    return false
  end

  return not (section.path and M.FoldedGroupOver(section.path, viewKey))
end
