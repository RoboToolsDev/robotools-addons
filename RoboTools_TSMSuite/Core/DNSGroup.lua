-- RoboToolsCore, back end: the shape (ADR 0022; the kept-item groups of ADR 0017 and 0021 are part of it). RT Bags'
-- boxes are TSM groups, 1:1: Equipment, Suggest (Vendor, Disenchant, AH under it), Other, Quest, Junk, Full Inventory
-- and Keys, numbered from the start so TSM lists them in our order (ADR 0020: 010 - Equipment...). Equipment, Quest and
-- Keys are kept-item groups: Do Not Sell, so TSM can't post what's in them (ADR 0013), and the kept items in Base
-- Group move in. The rest are blank shape groups: they never take an item (their boxes fill on their own), and an
-- item put in one in TSM is taken back out at the next resync.
-- Built at /rts setup (RT Setup's Apply writes it straight into the profile it makes: DNSGroup.BuildInto), or, for a
-- profile that hasn't got it, offered once in the resync popup (DNSGroup.Build: waiting changes, Core.FileSystem:
-- backup first, kept only by Resync and reload). Nothing in here prints. A group's job is a folder attribute
-- (FileSystem.ROLE_ATTR), so a rename or a drag carries it along ("class:<item class ID>" on a group an earlier
-- build made counts as the player's own).

local _, ns = ...
local Core = ns.Core
local TSM, Item, FileSystem, Config = Core.TSM, Core.Item, Core.FileSystem, Core.Config

local DNSGroup = {}
Core.DNSGroup = DNSGroup

-- The kept-item groups (their items are kept), in the order they're made
DNSGroup.ROLES = { "equipment", "quest", "key" }
local IS_ROLE = { equipment = true, quest = true, key = true }
-- The whole shape (ADR 0022), top level in its default order, Suggest's parts under it. kept = a kept-item group; the
-- rest are blank shape groups.
DNSGroup.SHAPE = {
  { role = "equipment", kept = true },
  { role = "suggest", parts = { "vendor", "de", "ah" } },
  { role = "other" },
  { role = "quest", kept = true },
  { role = "junk" },
  { role = "inventory" },
  { role = "key", kept = true },
}
local BLANK_NAMES = { suggest = "Suggest", vendor = "Vendor", de = "Disenchant", ah = "AH", other = "Other",
  junk = "Junk", inventory = "Full Inventory" }
local CLASS_PREFIX = "class:"
-- (the game's item classes: Quest and Key have groups of their own)
local CLASS_QUEST, CLASS_KEY, CLASS_MISC = 12, 13, 15

-- What's been offered and built: { profiles = { [TSM profile] = "waiting" (queued, not written yet) or "built" },
-- declined = { [TSM profile] = true } (the player said Not now to the shape on that profile) }
local function Section()
  local section = FileSystem.Section("dnsGroup")
  if section and type(section.profiles) ~= "table" then section.profiles = {} end
  if section and type(section.declined) ~= "table" then section.declined = {} end
  -- (a dev build saved one "Not now" for every profile; ADR 0018 amended keeps it per TSM profile, so it's dropped)
  if section then section.shapeDeclined = nil end
  return section
end

-- "waiting", "built", or nil (never built for the TSM profile in use)
---@return string|nil
function DNSGroup.State()
  local section = Section()
  return section and section.profiles[TSM.Profile() or ""] or nil
end

-- Whether the player said "Not now" to the shape in the resync popup, on the TSM profile in use (asked once per
-- profile)
---@return boolean
function DNSGroup.IsDeclined()
  local section = Section()
  return section ~= nil and section.declined[TSM.Profile() or ""] == true
end

-- The player said "Not now" to the shape on this profile: the popup doesn't offer it again (the Group Picker shows
-- what's missing as grayed rows, and its footer offers the resync). declined = false takes that back (a resync).
---@param declined boolean|nil
function DNSGroup.Decline(declined)
  local section = Section()
  if section then section.declined[TSM.Profile() or ""] = declined ~= false or nil end
end

-- How many of the shape's groups the resync popup would add on this profile: 0 when it has them all, when the player
-- turned the shape down, or when nothing is loaded yet
---@return integer
function DNSGroup.ShapeOffer()
  if not Section() or DNSGroup.IsDeclined() then return 0 end
  return #DNSGroup.Missing()
end

-- ============================================================================
-- Where things are
-- ============================================================================

-- The path of the group that has that job ("equipment", "quest", "key" or "class:<ID>"), or nil when there's none
---@param role string
---@return string|nil
function DNSGroup.PathOf(role)
  for _, path in ipairs(FileSystem.FolderPaths()) do
    if FileSystem.FolderAttr(path, FileSystem.ROLE_ATTR) == role then return path end
  end
  return nil
end

-- An item's role from where it sits: "equipment", "quest" or "key" when it's in (or under) that group, else nil (a
-- class group or none: plain DNS or a flag)
---@param itemString string|nil
---@return string|nil
function DNSGroup.ItemRole(itemString)
  local folder = FileSystem.FolderOf(itemString)
  if not folder then return nil end
  local role = FileSystem.InheritedAttr(folder, FileSystem.ROLE_ATTR)
  return IS_ROLE[role] and role or nil
end

-- Whether a group is one of the Blizzard item class groups the build made (it starts shown in the bags)
---@param path string
---@return boolean
function DNSGroup.IsClassGroup(path)
  local role = FileSystem.FolderAttr(path, FileSystem.ROLE_ATTR)
  return type(role) == "string" and role:sub(1, #CLASS_PREFIX) == CLASS_PREFIX
end

-- ============================================================================
-- Who goes in
-- ============================================================================

-- The role of the group a kept item belongs in: the Suggest's own reason (equipment, quest, key), or a quest or key
-- item by its class; nil for any other kept item (it stays where it is, ADR 0021)
local function RoleFor(sub, classID)
  if IS_ROLE[sub or ""] then return sub end
  if classID == CLASS_QUEST then return "quest" end
  if classID == CLASS_KEY then return "key" end
  return nil
end

-- A group's name: the fixed ones' own, else the game's name for that item class (localized)
local function NameFor(role)
  if IS_ROLE[role] then return Config.DNS_SUBTYPES[role] end
  if BLANK_NAMES[role] then return BLANK_NAMES[role] end
  local classID = tonumber(role:sub(#CLASS_PREFIX + 1)) or CLASS_MISC
  local getName = (C_Item and C_Item.GetItemClassInfo) or GetItemClassInfo
  local name = getName and getName(classID)
  return (type(name) == "string" and name ~= "") and name or ("Items " .. classID)
end
DNSGroup.NameFor = NameFor

-- Who would move: { items = { { itemString, link, role } }, roles = { the roles that get a group, the three fixed
-- ones first }, names = { [role] = group name }, counts = { items, groups, byRole = { [role] = n } } }. The items are
-- the ones in your bags that the Suggest keeps and that sit in no group (Base Group): the player's own groups are
-- never touched, and an item already in a DNS group is where it should be. isFree(itemString) says whether an item
-- sits in no group (default: in the active profile, waiting moves counted).
---@param isFree (fun(itemString: string): boolean)|nil
---@return table
function DNSGroup.Candidates(isFree)
  isFree = isFree or function(itemString) return FileSystem.FolderOf(itemString) == nil end
  local result = { items = {}, roles = {}, names = {}, counts = { items = 0, groups = 0, byRole = {} } }
  local wanted = {}
  local function Want(role)
    if not wanted[role] then
      wanted[role] = true
      result.roles[#result.roles + 1] = role
      result.names[role] = NameFor(role)
      result.counts.byRole[role] = 0
    end
  end
  for _, role in ipairs(DNSGroup.ROLES) do Want(role) end
  local setSlots, seen = Item.EquipmentSetSlots(), {}
  for _, entry in ipairs(Item.BagSlots()) do
    local itemString = TSM.ItemString(entry.link)
    local key = itemString and Item.Key(itemString)
    if key and not seen[key] then
      seen[key] = true
      if isFree(itemString) then
        local classID = Item.ClassID(entry.link)
        local answer = Core.Suggest.For({ itemString = itemString, isBound = entry.isBound,
          inSet = setSlots[entry.bag] ~= nil and setSlots[entry.bag][entry.slot] == true,
          isQuest = Item.IsQuestItem(entry.bag, entry.slot, classID), isKey = Item.IsKey(entry.bag, classID) })
        local role = answer.isKept and RoleFor(answer.sub, classID)
        if role then
          Want(role)
          result.items[#result.items + 1] = { itemString = itemString, link = entry.link, role = role }
          result.counts.items = result.counts.items + 1
          result.counts.byRole[role] = result.counts.byRole[role] + 1
        end
      end
    end
  end
  local fixedPlace = {}
  for place, role in ipairs(DNSGroup.ROLES) do fixedPlace[role] = place end
  table.sort(result.roles, function(a, b) -- (the fixed ones first, in order, then the classes by name)
    if fixedPlace[a] or fixedPlace[b] then return (fixedPlace[a] or math.huge) < (fixedPlace[b] or math.huge) end
    return result.names[a] < result.names[b]
  end)
  result.counts.groups = #result.roles
  return result
end

-- ============================================================================
-- The build
-- ============================================================================

-- The group under `parent` ("" = the top level) that goes by this plain name (its number, ADR 0020, doesn't count),
-- as shown now; nil when none
local function NamedIn(parent, name)
  for _, path in ipairs(FileSystem.FolderPaths()) do
    local plain = type(path) == "string" and Core.Order.PlainName(FileSystem.Name(path))
    if plain == name and FileSystem.Parent(path) == parent then return path end
  end
end

-- Whether any item sits in a group (waiting moves counted)
local function HasItems(path)
  local items = TSM.ProfileTable("groupItems")
  for itemString in pairs(items or {}) do
    if FileSystem.FolderOf(itemString) == path then return true end
  end
  return false
end

-- Makes the group with that job under `parent` (or adopts one of that name there), and gives it the job (and Do Not
-- Sell, for a kept-item group). Returns its path; nil when the name belongs to a group of the player's that can't take
-- the job (a kept one: it has operations, Do Not Sell would take them; a blank one: it has items), so it isn't
-- touched; or nil + why when something couldn't be queued.
local function EnsureGroup(role, parent, kept)
  local path = DNSGroup.PathOf(role)
  local there = not path and NamedIn(parent, NameFor(role))
  if there then
    if kept and TSM.BranchHasOperations(there) ~= false then return nil end
    if not kept and HasItems(there) then return nil end
    path = there
  end
  if not path then
    local made, why = FileSystem.NewFolder(NameFor(role), parent)
    if not made then return nil, why end
    path = made
  end
  local done, why = FileSystem.SetFolderAttr(path, FileSystem.ROLE_ATTR, role)
  if not done then return nil, why end
  if kept then
    done, why = FileSystem.SetFolderAttr(path, FileSystem.DNS_ATTR, true)
    if not done then return nil, why end
  end
  return path
end

-- Calls fn(role, parentRole, place, kept) for every group of the shape, top level first, each one's parts after it
local function EachShapeGroup(fn)
  for place, entry in ipairs(DNSGroup.SHAPE) do
    fn(entry.role, nil, place, entry.kept)
    for partPlace, part in ipairs(entry.parts or {}) do fn(part, entry.role, partPlace, false) end
  end
end

-- The shape's groups this profile hasn't got (a Suggest part counts once Suggest is there or not), in shape order,
-- leaving out any the player's own group of that name stood in the way of (Build skips those)
---@return string[] roles
function DNSGroup.Missing()
  local section, missing = Section(), {}
  local skipped = section and type(section.skipped) == "table" and section.skipped[TSM.Profile() or ""] or {}
  EachShapeGroup(function(role)
    if not DNSGroup.PathOf(role) and not skipped[role] then missing[#missing + 1] = role end
  end)
  return missing
end

-- Whether a group is a blank shape group (its own job: Suggest and its parts, Other, Junk, Full Inventory)
---@param path string|nil
---@return boolean
function DNSGroup.IsBlank(path)
  return type(path) == "string" and BLANK_NAMES[FileSystem.FolderAttr(path, FileSystem.ROLE_ATTR) or ""] ~= nil
end

-- The items that sit in a blank shape group (put there in TSM): { { itemString, path } }, sorted
---@return table[]
function DNSGroup.Strays()
  local strays = {}
  for itemString in pairs(TSM.ProfileTable("groupItems") or {}) do
    local path = FileSystem.FolderOf(itemString)
    if DNSGroup.IsBlank(path) then strays[#strays + 1] = { itemString = itemString, path = path } end
  end
  table.sort(strays, function(a, b) return a.itemString < b.itemString end)
  return strays
end

-- Equipment and Keys take only what fits them (rules.md 69 and 84, UAT 1zb r7 N10): real gear in Equipment (or a group
-- inside it), a key in Keys. Returns why not in plain words (pointing to Do Not Sell), or nil when it fits or the game
-- hasn't described the item yet (no refusing on a guess). Quest isn't checked: a quest item can sit in another class,
-- and only its bag slot says so. name = the item's link or name for the line.
---@param itemString string
---@param path string|nil
---@param name string|nil
---@return string|nil
function DNSGroup.RefuseItem(itemString, path, name)
  if not (itemString and path) then return nil end
  name = name or itemString
  local role
  local folder = path
  while folder and folder ~= "" and not role do
    local attr = FileSystem.FolderAttr(folder, FileSystem.ROLE_ATTR)
    if attr == "equipment" or attr == "key" then role = attr end
    folder = FileSystem.Parent(folder)
  end
  -- (an item in one of Blizzard's equipment sets is in Equipment already, by default: a drop on Equipment itself only
  -- says so; a group inside it can still take it. Robot, UAT 1zb r8 N9)
  local itemID = tonumber(tostring(itemString):match("^i:(%d+)"))
  if FileSystem.FolderAttr(path, FileSystem.ROLE_ATTR) == "equipment" and itemID and Item.IsInEquipmentSet(itemID) then
    return ("%s is already in %s."):format(name, Config.EQUIPMENT_NAME)
  end
  if role == "equipment" and not Item.IsWearable(itemString) then
    return ("%s can't be worn, so it isn't %s. To keep it, put it in a Do Not Sell group."):format(
      name, Config.EQUIPMENT_NAME)
  end
  if role == "key" then
    local classID = Item.ClassID(tonumber(tostring(itemString):match("^i:(%d+)")) or itemString)
    if classID ~= nil and not Item.IsKey(nil, classID) then
      return ("%s isn't a key, so it can't go in %s. To keep it, put it in a Do Not Sell group."):format(
        name, Config.DNS_SUBTYPES.key)
    end
  end
  return nil
end

-- A group's kept kind ("equipment", "quest", "key": the job of it or a group above it), or nil. The file system's tree
-- puts it on each row, for the RT Group Picker's kind column (Robot, UAT 1zb r8 N7).
---@param path string|nil
---@return string|nil
function FileSystem.KindOf(path)
  if type(path) ~= "string" or path == "" then return nil end
  local role = FileSystem.InheritedAttr(path, FileSystem.ROLE_ATTR)
  return IS_ROLE[role] and role or nil
end

-- A group's type (Config.GROUP_TYPES' key; Robot, UAT 1zb r10 6a), or nil for no group: its own job or the job of a
-- group above it (the shape's: Equipment, Suggest and its parts, Other, Quest, Junk, Full Inventory, Keys), else "dns"
-- when Do Not Sell is set on it or above it (a waiting change counts at once), else "own" (a group of the player's
-- RoboTools has no job for). Only a setting makes the X: a group that's Do Not Sell for having no operation stays a ?.
---@param path string|nil
---@return string|nil
function FileSystem.GroupTypeOf(path)
  if type(path) ~= "string" or path == "" then return nil end
  local role = FileSystem.InheritedAttr(path, FileSystem.ROLE_ATTR)
  if type(role) == "string" and Config.GROUP_TYPES[role] and role ~= "dns" and role ~= "own" then return role end
  if FileSystem.DNSSetting(path) then return "dns" end
  return "own"
end

-- A blank shape group never takes an item (ADR 0022): the file system asks this before every move. Returns why, in
-- plain words, or nil when the group can take it.
---@param path string
---@return string|nil
function FileSystem.RefuseItems(path)
  if not DNSGroup.IsBlank(path) then return nil end
  -- (Robot's words, UAT 1zb r8 N12)
  return ("%s takes no items. It fills in your bags on its own. You can hide it in RT Bags' settings."):format(
    Core.Order.PlainName(FileSystem.Name(path)))
end

-- Queues what this profile is missing of the shape (a backup first, then every change waits for Resync and reload),
-- numbers it (ADR 0020: in the gaps TSM's numbered groups leave; the player's own unnumbered groups aren't renamed
-- unless they said yes to that, Core.Sync.NumberingChoice), moves the kept Base Group items into their groups and
-- takes any item out of a blank shape group. Returns the Candidates counts plus added (groups made) and strays (items
-- taken out), or nil + why (in plain words) when something couldn't be queued; what was queued before then waits like
-- any change and Cancel moves takes it back.
---@return table|nil counts, string|nil why
function DNSGroup.Build()
  local section = Section()
  if not section then return nil, "The Suite's settings aren't loaded. Nothing was changed." end
  local profile = TSM.Profile() or ""
  local candidates = DNSGroup.Candidates()
  local made, failed, added = {}, nil, 0
  section.skipped = type(section.skipped) == "table" and section.skipped or {}
  section.skipped[profile] = nil
  EachShapeGroup(function(role, parentRole, _, kept)
    if failed or DNSGroup.PathOf(role) then return end
    local parent = parentRole and DNSGroup.PathOf(parentRole)
    if parentRole and not parent then return end -- (its Suggest stood in a group of the player's way)
    local path, why = EnsureGroup(role, parent or "", kept)
    if path then
      made[#made + 1], added = role, added + 1
    elseif why then
      failed = why
    else
      section.skipped[profile] = section.skipped[profile] or {}
      section.skipped[profile][role] = true
    end
  end)
  if failed then return nil, failed end
  local _, whyNumbers = Core.Order.Apply(Core.Order.Plan({ skipOwn = Core.Sync.NumberingChoice() ~= "accepted" }))
  if whyNumbers then return nil, whyNumbers end
  for _, entry in ipairs(candidates.items) do
    local path = DNSGroup.PathOf(entry.role) -- (its path now, number and all)
    if path then
      local _, whyNot = FileSystem.Move(entry.itemString, path, entry.link)
      if whyNot then return nil, whyNot end
    end
  end
  local strays = DNSGroup.Strays()
  for _, stray in ipairs(strays) do
    local _, whyNot = FileSystem.Move(stray.itemString, nil)
    if whyNot then return nil, whyNot end
  end
  if #made > 0 then
    section.profiles[profile] = "waiting"
    section.made = type(section.made) == "table" and section.made or {}
    section.made[profile] = made
  end
  candidates.counts.added, candidates.counts.strays = added, #strays
  return candidates.counts
end

-- Writes the shape straight into a TSM profile RoboTools is setting up (RT Setup's Apply: its backup is taken first,
-- and it reloads after), numbered 010, 020... at each level, with the kept items in your bags that sit in no group of
-- that profile moved into Equipment, Quest and Keys. Kept-item groups get no operations (Do Not Sell); blank ones take
-- Base Group's like any new group. A group of that name already there is used when it can take the job. Returns
-- { groups = made, items = moved }, or nil + why.
---@param profile string
---@return table|nil counts, string|nil why
function DNSGroup.BuildInto(profile)
  local section = Section()
  if not section then return nil, "The Suite's settings aren't loaded. Nothing was changed." end
  local groups, why = TSM.ProfileTable("groups", profile)
  if not groups then return nil, why end
  local items, whyItems = TSM.ProfileTable("groupItems", profile)
  if not items then return nil, whyItems end
  local attrs = FileSystem.Section("attrs") -- (the attributes by group path: these groups exist after the reload)
  local pathOf, counts, failed = {}, { groups = 0, items = 0 }, nil
  local function Find(parent, name)
    for path in pairs(groups) do
      local levels = TSM.GroupLevels(path)
      if #levels > 0 and TSM.ParentGroup(path) == parent and Core.Order.PlainName(levels[#levels]) == name then
        return path
      end
    end
  end
  EachShapeGroup(function(role, parentRole, place, kept)
    if failed then return end
    local parent = parentRole and pathOf[parentRole] or ""
    if parentRole and not pathOf[parentRole] then return end
    local path = Find(parent, NameFor(role))
    if path and kept and TSM.BranchHasOperations(path, profile) ~= false then return end -- (the player's own)
    if not path then
      local level = Core.Order.WithNumber(NameFor(role), place * Core.Order.GAP)
      path = parent == "" and level or (parent .. TSM.GROUP_SEPARATOR .. level)
      local made, whyNot = TSM.CreateGroup(path, { profile = profile,
        blockOperations = kept and TSM.OPERATION_KINDS or nil })
      if not made then failed = whyNot return end
      counts.groups = counts.groups + 1
    end
    attrs[path] = attrs[path] or {}
    attrs[path][FileSystem.ROLE_ATTR] = role
    if kept then attrs[path][FileSystem.DNS_ATTR] = true end
    pathOf[role] = path
  end)
  if failed then return nil, failed end
  local isFree = function(itemString) return TSM.StoredItemKey(itemString, items) == nil end
  for _, entry in ipairs(DNSGroup.Candidates(isFree).items) do
    if pathOf[entry.role] then
      items[entry.itemString] = pathOf[entry.role]
      counts.items = counts.items + 1
    end
  end
  section.profiles[profile] = "built"
  return counts
end

-- ============================================================================
-- At login
-- ============================================================================

-- Groups that were waiting are built once TSM has all of them (the reload was Confirm & Reload), and forgotten
-- when it was cancelled and a group is missing (so the next auction house visit offers again). Called at login,
-- after the waiting moves are loaded.
function DNSGroup.Reconcile()
  local section = Section()
  if not section or DNSGroup.State() ~= "waiting" then return end
  local profile = TSM.Profile() or ""
  local made = type(section.made) == "table" and section.made[profile] or nil
  local complete, synced = true, true
  for _, role in ipairs(type(made) == "table" and made or DNSGroup.ROLES) do
    local path = DNSGroup.PathOf(role)
    if not path then
      complete = false
    elseif not FileSystem.IsSynced(path) then
      synced = false
    end
  end
  if not complete then
    section.profiles[profile] = nil
  elseif synced then
    section.profiles[profile] = "built"
  end
end
