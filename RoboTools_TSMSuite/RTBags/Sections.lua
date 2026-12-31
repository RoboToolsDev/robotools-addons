-- RT Bags: the sections, the boxes that hold them, each group's eye and the built-in rows. Makes no frames

local _, ns = ...
local Core, M = ns.Core, ns.RTBags
local TSM = Core.TSM
local Flags = Core.Flags

-- A kept group goes before Other ("dns"), or its section would always stay empty
local MATCH_BEFORE_FLAGS = { "keys", "quest", "keptGroups", "gear", "dns", "junk", "groups" }
local MATCH_AFTER_FLAGS = { "other" }
-- What a group section's key and a group box's key start with, before the group's lowercase path
local GROUP_PREFIX, BOX_PREFIX = "group:", "box:"
-- The built-in section or box each job stands for. That group's eye and the section's checkbox are one setting
local SECTION_BY_ROLE = {
  equipment = "gear",
  quest = "quest",
  key = "keys",
  suggest = "actions",
  other = "dns",
  junk = "junk",
  inventory = "all",
}
-- Equipment, Quest and Keys, whose group can sit inside another box: [section key] = its job
local MOVABLE_SECTION_ROLES = { gear = "equipment", quest = "quest", keys = "key" }

-- The built-in sections that are no flag's. M.builtInSections has the flag rows' in between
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

-- Saved under "all", whatever it's called on screen
local ALL_ITEMS = { key = "all", label = "Full Inventory", all = true }
-- Saved under "actions" from the start, so its fold stays
local SUGGEST = { key = "actions", label = "Suggest" }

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

--- Sections: the rules an item is matched against, first match wins. One with no match is only in Full Inventory

M.matchPriority = {} -- the whole match order, with the flag rows in between
local matchPlace = {} -- [key] = its place in M.matchPriority

--- Check whether a group's items are kept (Do Not Sell)
local function IsGroupKept(path)
  return (Core.FileSystem.IsDNSGroup(path)) -- the first answer only
end

--- Find the built-in section, box or flag row a job stands for
local function FindRoleSection(role)
  if SECTION_BY_ROLE[role] then
    return SECTION_BY_ROLE[role]
  end

  if Flags.Has(role) then
    return role
  end

  return nil
end

--- Get the built-in box a group's job stands for ("gear", "all"), or nil for one of the player's own groups
local function GetPathRoleSection(path)
  local role = Core.FileSystem.GetGroupAttr(path, Core.FileSystem.ROLE_ATTR)
  if not role then
    return nil
  end

  return FindRoleSection(role)
end

M.GetPathRoleSection = GetPathRoleSection

-- SECTION_BY_ROLE the other way round: [section key] = its job
local ROLE_BY_SECTION = {}
for role, key in pairs(SECTION_BY_ROLE) do ROLE_BY_SECTION[key] = role end

--- Get the job a built-in box or Suggest part stands for: "suggest" for "actions"
function M.GetSectionRole(key)
  if ROLE_BY_SECTION[key] then
    return ROLE_BY_SECTION[key]
  end

  if Flags.Has(key) then
    return key
  end

  return nil
end

M.builtInSections = {} -- every section that isn't a group's: ours and the flag rows'. ReadFlagRows fills it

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
Flags.ReserveKeys(OWN_KEYS)

-- What ReadFlagRows fills: the flag keys by priority, the Suggest box's sections, the page's rows, each row's parent
local flagKeys, suggestSections, sectionRows, parentOfRow = {}, {}, {}, {}
-- A parent row turns its children on or off too
local childrenOfRow = { suggest = flagKeys }

--- Add one list's entries to another, and return it
local function Append(list, moreEntries)
  for _, entry in ipairs(moreEntries) do list[#list + 1] = entry end
  return list
end

--- Fill a list with the entries of the lists given. In place, since others hold on to the same table
local function RefillList(list, ...)
  for index = #list, 1, -1 do list[index] = nil end
  for _, part in ipairs({ ... }) do Append(list, part) end
end

--- Read the flag rows, and give each its section, its place in the match order and its row
local function ReadFlagRows()
  RefillList(flagKeys, Flags.GetKeys())
  RefillList(M.matchPriority, MATCH_BEFORE_FLAGS, flagKeys, MATCH_AFTER_FLAGS)

  for key in pairs(matchPlace) do matchPlace[key] = nil end
  for place, key in ipairs(M.matchPriority) do matchPlace[key] = place end

  local flagSections = {}
  for _, key in ipairs(flagKeys) do
    flagSections[#flagSections + 1] = { key = key, label = Flags.GetLabel(key), flag = key }
  end

  RefillList(M.builtInSections, BEFORE_FLAGS, flagSections, AFTER_FLAGS)

  for _, section in ipairs(M.builtInSections) do
    section.check = matchPlace[section.key]
  end

  RefillList(suggestSections, flagKeys, { "other" })
  RefillList(sectionRows, { "gear", "suggest" }, flagKeys, { "dns", "quest", "junk", "keys" })

  for key in pairs(parentOfRow) do parentOfRow[key] = nil end
  for _, key in ipairs(flagKeys) do parentOfRow[key] = "suggest" end
end

ReadFlagRows()

-- The sections: all of them, by key, and in match order. M.Rebuild fills these
local sections, sectionByKey, checkOrder = {}, {}, {}
M.sectionByKey = sectionByKey

-- TSM's groups as last read, and as one text to tell when they changed
local groupTree, groupsSignature = {}, nil

--- Get the saved settings, or nil until they're loaded
local function GetSaved()
  return M.db and M.db.global
end

--- Get the built-in sections that are off, as { [key] = true }
local function GetHiddenSections()
  local saved = GetSaved()
  if not saved then
    return {}
  end

  if type(saved.hidden) ~= "table" then
    saved.hidden = {}
  end

  return saved.hidden
end

--- Get what a group's eye is saved under: its path in lowercase, without numbers, so numbering the group keeps its eye
local function GetShownKey(path)
  return Core.Order.GetPlainPath(path):lower()
end

--- Get the saved eyes, as { [GetShownKey of the group] = true or false }
local function GetShownGroups()
  local saved = GetSaved()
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
  local saved = GetSaved()
  if not saved then
    return
  end

  local isFirstLook = type(saved.knownGroups) ~= "table"
  if isFirstLook then
    saved.knownGroups = {}
  end

  local knownGroups, shownGroups = saved.knownGroups, GetShownGroups()
  for _, path in ipairs(paths) do
    local key = GetShownKey(path)
    if not knownGroups[key] then
      knownGroups[key] = true
      if not isFirstLook and shownGroups[key] == nil and not GetPathRoleSection(path) then
        shownGroups[key] = true
      end
    end
  end
end

--- Put the eyes of groups that another account renamed or moved on their new paths, before the bags see those as new
---@param moves { from: string, to: string }[]
function M.CarryEyes(moves)
  local saved = GetSaved()
  if not saved then
    return
  end

  local shownGroups, eyes = GetShownGroups(), {}
  for index, move in ipairs(moves) do
    local key = GetShownKey(move.from)
    eyes[index] = shownGroups[key]
  end

  -- All off first: one group can take the path another one had. But two that differ in their number share an eye
  local usedKeys = {}
  for _, path in ipairs(Core.FileSystem.GetGroupPaths()) do
    usedKeys[GetShownKey(path)] = true
  end
  for _, move in ipairs(moves) do
    local key = GetShownKey(move.from)
    shownGroups[key] = usedKeys[key] and shownGroups[key] or nil
  end

  for index, move in ipairs(moves) do
    local key = GetShownKey(move.to)
    shownGroups[key] = eyes[index]
    if type(saved.knownGroups) == "table" then
      saved.knownGroups[key] = true
    end
  end
end

function M.GetAllSections()
  return sections
end

--- List the sections in the order an item is matched against them
function M.GetCheckOrder()
  return checkOrder
end

--- Check whether a group shows in the bags: by its box's row if it has a job, else its eye, on by default when kept
function M.IsGroupShown(path)
  if type(path) ~= "string" then
    return false
  end

  local boxKey = GetPathRoleSection(path)
  if boxKey then
    return M.IsRowShown(M.GetRowKey(boxKey))
  end

  local isEyeOn = GetShownGroups()[GetShownKey(path)] -- nil when nothing is saved
  if isEyeOn ~= nil then
    return isEyeOn
  end

  return IsGroupKept(path)
end

--- Name a group's section: its path under its top-level group ("Restock > Food"), or that group's own name
local function GetGroupLabel(levels)
  if #levels <= 1 then
    return levels[1] or ""
  end
  return table.concat(levels, " > ", 2)
end

local function AddSection(section)
  section.index = #sections + 1
  sections[section.index] = section
  sectionByKey[section.key] = section
  checkOrder[section.index] = section
end

--- Add the sections of the groups that show, in TSM's order
local function AddShownGroups(nodes)
  for _, node in ipairs(nodes) do
    if not GetPathRoleSection(node.path) and M.IsGroupShown(node.path) then
      local levels = TSM.GetPlainLevels(node.path)
      local check = matchPlace.groups
      if IsGroupKept(node.path) then
        check = matchPlace.keptGroups
      end

      AddSection({
        key = GROUP_PREFIX .. GetShownKey(node.path),
        label = GetGroupLabel(levels),
        path = node.path,
        check = check,
        depth = #levels,
      })
    end

    AddShownGroups(node.children)
  end
end

--- Check whether section a is matched before b: the lower check, then the deeper group (Food > Fruit beats Food)
local function IsCheckedBefore(a, b)
  if a.check ~= b.check then
    return a.check < b.check
  end

  if (a.depth or 0) ~= (b.depth or 0) then
    return (a.depth or 0) > (b.depth or 0)
  end

  return a.index < b.index
end

--- Make the list of sections again: the built-in ones, then a section for each group that shows
local function RebuildSections()
  sections, checkOrder = {}, {}
  for key in pairs(sectionByKey) do sectionByKey[key] = nil end

  local hiddenSections = GetHiddenSections()
  for _, section in ipairs(M.builtInSections) do
    -- One that's off still claims its items, so they land in no other section. It just isn't drawn
    section.off = hiddenSections[section.key] == true
    AddSection(section)
  end

  if GetSaved() then
    AddShownGroups(groupTree)
  end

  table.sort(checkOrder, IsCheckedBefore)
end

--- Units: the boxes, top to bottom (BoxOrder.lua has their order)

-- A unit: { key, label, parts = { section key, ... }, container = true for a box with a header of its own }
local units, unitByKey, unitOfSection = {}, {}, {}

--- Get the key of the box a group sits in: its top-level group's, or the built-in one with that group's job
local function GetPathBoxKey(path)
  local parent = Core.FileSystem.GetParent(path)
  while parent ~= "" do
    path, parent = parent, Core.FileSystem.GetParent(parent)
  end
  return GetPathRoleSection(path) or M.GetBoxKey(path)
end

--- Add a box, unless nothing in it is on
local function AddUnit(unit)
  if unitByKey[unit.key] or (unit.parts and #unit.parts == 0) then
    return
  end

  units[#units + 1] = unit
  unitByKey[unit.key] = unit
  for _, sectionKey in ipairs(unit.parts or {}) do
    unitOfSection[sectionKey] = unit
  end
end

local function IsSectionOn(key)
  local section = sectionByKey[key]
  return section ~= nil and not section.off
end

--- Put a group's section in its top-level group's box
local function PutInBox(boxes, path, sectionKey)
  local boxKey = GetPathBoxKey(path)
  local box = boxes[boxKey] or { key = boxKey, label = TSM.GetPlainLevels(path)[1], parts = {}, container = true }
  boxes[boxKey] = box
  box.parts[#box.parts + 1] = sectionKey
end

--[[
  Work out what the groups put in each top-level group's box. Also returns the keys of Equipment, Quest and Keys
  that get a box of their own: all of them, unless the player dragged their group inside another top-level one
]]
local function BuildGroupBoxes()
  local boxes, standalone = {}, {}
  for _, key in ipairs({ "gear", "quest", "keys" }) do
    if IsSectionOn(key) then
      local path = Core.DNSGroup.GetRolePath(MOVABLE_SECTION_ROLES[key])
      if path and Core.FileSystem.GetParent(path) ~= "" then
        PutInBox(boxes, path, key)
      else
        standalone[key] = true
      end
    end
  end

  for _, section in ipairs(sections) do
    if section.path then
      PutInBox(boxes, section.path, section.key)
    end
  end

  return boxes, standalone
end

--- Add each group's section under Full Inventory as a box of its own, then Full Inventory
local function AddFullInventoryUnits(groupParts)
  for _, partKey in ipairs(groupParts) do
    AddUnit({ key = partKey, label = sectionByKey[partKey].label, parts = { partKey } })
  end

  if not GetHiddenSections()[ALL_ITEMS.key] then
    AddUnit(ALL_ITEMS)
  end
end

--- Add the Suggest box. What its group holds goes right above No Suggestion, which is last
local function AddSuggestUnit(groupParts)
  local parts = {}
  for _, sectionKey in ipairs(suggestSections) do
    if sectionKey == "other" then
      Append(parts, groupParts)
    end

    if IsSectionOn(sectionKey) then
      parts[#parts + 1] = sectionKey
    end
  end

  AddUnit({ key = SUGGEST.key, label = SUGGEST.label, parts = parts, container = true })
end

--- Add a built-in box: its own section and what its group holds
local function AddBuiltInUnit(key, boxes, standalone)
  local section = sectionByKey[key]
  local groupParts = {}
  if boxes[key] then
    groupParts = boxes[key].parts
  end

  if key == ALL_ITEMS.key then
    AddFullInventoryUnits(groupParts)
  elseif key == SUGGEST.key then
    AddSuggestUnit(groupParts)
  elseif section then
    local hasOwnSection = standalone[key] or (not MOVABLE_SECTION_ROLES[key] and IsSectionOn(key))
    AddUnit({
      key = key,
      label = section.label,
      parts = Append(hasOwnSection and { key } or {}, groupParts),
      container = #groupParts > 0 or nil,
    })
  end
end

--- Make the list of boxes again, in their order
local function RebuildUnits()
  units = {}
  for key in pairs(unitByKey) do unitByKey[key] = nil end
  for key in pairs(unitOfSection) do unitOfSection[key] = nil end

  local boxes, standalone = BuildGroupBoxes()
  local groupKeys = {}
  for _, topBox in ipairs(M.GetTopBoxes()) do
    groupKeys[#groupKeys + 1] = topBox.key
  end

  for _, key in ipairs(M.OrderBoxes(groupKeys)) do
    if boxes[key] and not (sectionByKey[key] or key == SUGGEST.key or key == ALL_ITEMS.key) then
      AddUnit(boxes[key]) -- one of the player's own groups
    else
      AddBuiltInUnit(key, boxes, standalone)
    end
  end
end

--- Get a top-level group's box key, which numbering the group never changes
---@param path string
---@return string
function M.GetBoxKey(path)
  return BOX_PREFIX .. (TSM.GetPlainLevels(path)[1] or path):lower()
end

--- Get a group's section key, which numbering the group never changes
function M.GetGroupSectionKey(path)
  return GROUP_PREFIX .. GetShownKey(path)
end

--- Check whether the bags show this box or section now
function M.HasFold(key)
  return unitByKey[key] ~= nil or unitOfSection[key] ~= nil
end

--- List every top-level TSM group as a box, in TSM's order: { key, path }
---@return table[]
function M.GetTopBoxes()
  local topBoxes = {}
  for _, node in ipairs(groupTree) do
    topBoxes[#topBoxes + 1] = { key = GetPathRoleSection(node.path) or M.GetBoxKey(node.path), path = node.path }
  end
  return topBoxes
end

--- Get Full Inventory's name on screen
function M.GetAllItemsLabel()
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
  local isSuggestOff, hadKeys = not M.IsRowShown("suggest"), {}
  for _, key in ipairs(flagKeys) do hadKeys[key] = true end
  ReadFlagRows()
  for _, key in ipairs(flagKeys) do
    if isSuggestOff and not hadKeys[key] then
      GetHiddenSections()[key] = true
    end
  end

  M.Rebuild()
  M.OnSectionsChanged()
end)

function M:OnSettingsLoaded()
  M.Rebuild()
end

--- Tell what else shows the groups that their paths or jobs moved. Options.lua sets this
function M.OnGroupsMoved() end

--- Read TSM's groups again, and return whether anything changed. Never at login: TSM is still loading them then
function M.RebuildGroups()
  local signatureLines, groupPaths = {}, {}
  for _, path in ipairs(Core.FileSystem.GetGroupPaths()) do -- waiting changes counted
    if type(path) == "string" then
      -- Its job and being kept count too: a job moves after its group does, and Do Not Sell gives a group its box
      local boxKey, keptMark = GetPathRoleSection(path) or "", ""
      if IsGroupKept(path) then
        keptMark = "=kept"
      end

      signatureLines[#signatureLines + 1] = path .. "=" .. boxKey .. keptMark
      groupPaths[#groupPaths + 1] = path
    end
  end

  table.sort(signatureLines)
  local signature = table.concat(signatureLines, "\n")
  if signature == groupsSignature then
    return false
  end

  NoteNewGroups(groupPaths)
  groupsSignature, groupTree = signature, Core.FileSystem.BuildTree()
  M.Rebuild()
  M.OnGroupsMoved()
  return true
end

--- List the player's own top-level groups in TSM's order, after reading TSM's groups again
---@return table[] rows { path, label }
function M.GetGroupRows()
  M.RebuildGroups()
  local rows = {}
  for _, node in ipairs(groupTree) do
    if not GetPathRoleSection(node.path) then
      rows[#rows + 1] = { path = node.path, label = TSM.GetPlainLevels(node.path)[1] or node.path }
    end
  end

  return rows
end

--- Save a group's eye, unless it's the group's default (on for a kept group, off for the rest)
local function SaveGroupShown(path, isShown)
  local roleKey = GetPathRoleSection(path)
  if roleKey == SUGGEST.key then
    for _, key in ipairs(flagKeys) do
      GetHiddenSections()[key] = (not isShown) or nil
    end
    return
  end

  if roleKey then
    GetHiddenSections()[roleKey] = (not isShown) or nil
    return
  end

  if isShown == IsGroupKept(path) then
    GetShownGroups()[GetShownKey(path)] = nil
  else
    GetShownGroups()[GetShownKey(path)] = isShown
  end
end

--- Turn a group's eye on or off, and work the boxes out again
function M.SetGroupShown(path, isShown)
  if type(path) ~= "string" then
    return
  end

  SaveGroupShown(path, isShown and true or false)
  if not M.RebuildGroups() then
    M.Rebuild()
  end
end

--- Turn the eye of a group and every group under it on or off
function M.SetGroupBranchShown(path, isShown)
  if type(path) ~= "string" then
    return
  end

  isShown = isShown and true or false
  SaveGroupShown(path, isShown)
  for _, otherPath in ipairs(Core.FileSystem.GetGroupPaths()) do
    if otherPath ~= path and Core.FileSystem.IsUnder(otherPath, path) then
      SaveGroupShown(otherPath, isShown)
    end
  end

  if not M.RebuildGroups() then
    M.Rebuild()
  end
end

--- Redraw everything that shows the sections, the page and the trees included. Takeover.lua sets this
function M.OnSectionsChanged() end

--- The built-in rows: what in the window isn't one of the player's own groups, each with a switch, a name and a tip

--- Check whether a row is on. Suggest is when any of its parts is
function M.IsRowShown(key)
  if key == "suggest" then
    for _, child in ipairs(childrenOfRow.suggest) do
      if not GetHiddenSections()[child] then
        return true
      end
    end

    return false
  end

  return not GetHiddenSections()[key]
end

--- Write what a row holds, the first part of its tip
local function GetHoldsTip(key)
  if Flags.Has(key) then
    return Flags.GetHoldsText(key) or ("Items your %s flag suggests."):format(Flags.GetLabel(key))
  end

  if key ~= "suggest" then
    return SECTION_TIPS[key] or ""
  end

  local labels = {} -- "Vendor, Disenchant and AH"
  for index, flagKey in ipairs(flagKeys) do
    labels[index] = Flags.GetLabel(flagKey)
  end

  local flagNames = table.remove(labels) or ""
  if #labels > 0 then
    flagNames = table.concat(labels, ", ") .. " and " .. flagNames
  end

  return "The Suggest box: " .. flagNames .. "."
end

---@param key string a section row's key
---@return string
function M.GetSectionTip(key)
  if key == "junk" or key == "all" then
    return SECTION_TIPS[key]
  end

  local tip = GetHoldsTip(key) .. "\nOff: it isn't drawn; its items still show in Full Inventory."
  -- Suggest and its parts are only views. A flag row added later has no TSM group at all
  if key == "suggest" or (parentOfRow[key] and Flags.GetGroupName(key)) then
    tip = tip .. "\nIts TSM group stays empty: what shows here is worked out item by item."
  end

  return tip
end

--- Turn a row on or off, its children too
function M.SetRowShown(key, isShown)
  if key ~= "suggest" then
    GetHiddenSections()[key] = not isShown or nil
  end

  for _, child in ipairs(childrenOfRow[key] or {}) do
    GetHiddenSections()[child] = not isShown or nil
  end

  M.Rebuild()
end

function M.GetRowName(key)
  return DEFAULT_LABELS[key] or Flags.GetLabel(key)
end

-- The rows as one list, top to bottom, each flag row with Suggest as its parent
M.SECTION_LIST = {
  rows = function()
    local rows = {}
    for index, key in ipairs(sectionRows) do
      rows[index] = { key = key, label = M.GetRowName(key), parent = parentOfRow[key] }
    end
    return rows
  end,
}

function M.GetUnits()
  return units
end

--- Check whether an item shows in an open section above, so Full Inventory dims it
function M.IsShownAbove(item, viewKey)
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

  return not (section.path and M.FindFoldedGroupAbove(section.path, viewKey))
end
