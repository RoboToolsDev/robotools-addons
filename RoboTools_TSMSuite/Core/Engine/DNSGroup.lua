-- RoboToolsCore, back end: the shape, RoboTools' own groups in TSM (the file keeps the name of its first job, the
-- Do Not Sell group). RT Bags' boxes are TSM groups, 1:1: Equipment, Suggest (Vendor, Disenchant, AH under it),
-- Other, Quest, Junk, Full Inventory and Keys, numbered from the start so TSM lists them in our order (010 -
-- Equipment...). Equipment, Quest and Keys are kept-item groups: Do Not Sell, so TSM can't post what's in them, and
-- the kept items in Base Group move in. The rest are blank shape groups: they never take an item (their boxes fill on
-- their own), and an item put in one in TSM is taken back out at the next Sync.
-- Built at /rts setup (RT Setup's Apply writes it straight into a profile: DNSGroup.BuildInto in
-- Core/Engine/DNSGroupWrite.lua), or, for a profile without it, offered in the Sync footer (DNSGroup.Build: waiting
-- changes through Core.FileSystem, backup first, kept only by Sync). A group of the player's that has a shape name
-- and can't take the job is never touched: ours is made beside it with the (RT) tag on its name (DNSGroup.Spot).
-- Nothing in here prints. A group's job is a folder attribute (FileSystem.ROLE_ATTR), saved per TSM profile, so a
-- rename or a drag carries it along. (A "class:<item class ID>" job, on a group an
-- earlier build made per item class, is no job now: that group counts as the player's own.)

local _, ns = ...
local Core = ns.Core
local TSM, Item, Bags, FileSystem, Config = Core.TSM, Core.Item, Core.Bags, Core.FileSystem, Core.Config

local DNSGroup = {}
Core.DNSGroup = DNSGroup

local NOT_LOADED = Config.WHY_NOT_LOADED

-- The kept-item groups (their items are kept), in the order they're made
DNSGroup.ROLES = { "equipment", "quest", "key" }
local IS_ROLE = { equipment = true, quest = true, key = true }
-- The whole shape, top level in its default order, Suggest's parts under it (the flag rows that have a group in the
-- shape, by priority: Core.Flags.ShapeKeys; a row added later never gets one). kept = a kept-item group; the rest
-- are blank shape groups.
DNSGroup.SHAPE = {
  { role = "equipment", kept = true },
  { role = "suggest", parts = Core.Flags.ShapeKeys() },
  { role = "other" },
  { role = "quest", kept = true },
  { role = "junk" },
  { role = "inventory" },
  { role = "key", kept = true },
}
-- The names the blank shape groups are built with (Suggest's parts: their flag rows' groupName, never the label)
local BLANK_NAMES = { suggest = "Suggest", other = "Other", junk = "Junk", inventory = "Full Inventory" }
local PART_OF = {} -- a Suggest part's job -> the job of the group it sits under
local PART_TYPES = {} -- a Suggest part's job -> its group type ({ name, icon }, FileSystem.GroupTypeInfo)
for _, entry in ipairs(DNSGroup.SHAPE) do
  for _, part in ipairs(entry.parts or {}) do
    BLANK_NAMES[part] = Core.Flags.GroupName(part)
    PART_OF[part] = entry.role
    PART_TYPES[part] = { name = Core.Flags.Label(part), icon = Core.Flags.Icon(part) }
  end
end

-- The job of the group a shape part sits under (Suggest, for its flag rows), or nil for a top-level job or none
---@param role string|nil
---@return string|nil
function DNSGroup.PartOf(role)
  return role and PART_OF[role]
end

-- What's been offered and built, saved per TSM profile: { profiles = { [profile] = "waiting" (queued, not written
-- yet) or "built" }, made = { [profile] = the roles a waiting build made }, skipped = { [profile] = { [role] = true } }
-- (groups of the player's own hold both of that job's names, DNSGroup.Spot) }. (An older build also saved a "Not
-- now" to the shape, declined and before it shapeDeclined: the Suite's schema 10 took them out. Never reuse them)
local function Section()
  local section = FileSystem.Section("dnsGroup")
  if section and type(section.profiles) ~= "table" then section.profiles = {} end
  return section
end

local ProfileName = TSM.ProfileName -- (the name the profile in use is saved under)

-- "waiting", "built", or nil (never built for the TSM profile in use)
---@return string|nil
function DNSGroup.State()
  local section = Section()
  return section and section.profiles[ProfileName()] or nil
end

-- ============================================================================
-- Where things are
-- ============================================================================

-- The path of the group that has that job (a role of the shape: "equipment", "suggest", "key"...), or nil when
-- there's none
---@param role string|nil
---@return string|nil
function DNSGroup.PathOf(role)
  if role == nil then return nil end -- (no job asked for: without this, the first group that has none would match)
  for _, path in ipairs(FileSystem.FolderPaths()) do
    if FileSystem.FolderAttr(path, FileSystem.ROLE_ATTR) == role then return path end
  end
  return nil
end

-- An item's role from where it sits: "equipment", "quest" or "key" when it's in (or under) that group, else nil (any
-- other group or none: plain Do Not Sell or a flag)
---@param itemString string|nil
---@return string|nil
function DNSGroup.ItemRole(itemString)
  local folder = FileSystem.FolderOf(itemString)
  if not folder then return nil end
  local role = FileSystem.InheritedAttr(folder, FileSystem.ROLE_ATTR)
  return IS_ROLE[role] and role or nil
end

-- ============================================================================
-- Who goes in
-- ============================================================================

-- The role of the group a kept item belongs in: the Suggest's own reason (equipment, quest, key), or a quest or key
-- item by its class; nil for any other kept item (it stays where it is)
local function RoleFor(sub, classID)
  if IS_ROLE[sub or ""] then return sub end
  if Item.IsQuestItem(nil, nil, classID) then return "quest" end -- (no slot to ask: by its class alone)
  if Item.IsKey(nil, classID) then return "key" end
  return nil
end

-- A shape group's name: a kept-item group's (Config.DNS_SUBTYPES) or a blank one's
local function NameFor(role)
  if IS_ROLE[role] then return Config.DNS_SUBTYPES[role] end
  return BLANK_NAMES[role]
end
-- The name a shape group is built with ("AH" for the AH flag's group), or nil for a role the shape hasn't got
---@param role string
---@return string|nil
DNSGroup.DefaultName = NameFor

-- Who would move: { items = { { itemString, link, role } }, roles = the kept-item roles (DNSGroup.ROLES), names =
-- { [role] = group name }, counts = { items, groups, byRole = { [role] = n } } }. The items are the ones in your bags
-- that the Suggest keeps and that sit in no group (Base Group): the player's own groups are never touched, and an
-- item already in a DNS group is where it should be. isFree(itemString) says whether an item sits in no group
-- (default: in the active profile, waiting moves counted).
---@param isFree (fun(itemString: string): boolean)|nil
---@return table
function DNSGroup.Candidates(isFree)
  isFree = isFree or function(itemString) return FileSystem.FolderOf(itemString) == nil end
  local result = { items = {}, roles = {}, names = {},
    counts = { items = 0, groups = #DNSGroup.ROLES, byRole = {} } }
  for index, role in ipairs(DNSGroup.ROLES) do
    result.roles[index], result.names[role], result.counts.byRole[role] = role, NameFor(role), 0
  end
  local setSlots, seen = Item.EquipmentSetSlots(), {}
  for _, entry in ipairs(Bags.Read("bags").entries) do -- (the keyring included)
    local itemString = TSM.ItemString(entry.link)
    local key = itemString and Item.Key(itemString)
    if key and not seen[key] then
      seen[key] = true
      if isFree(itemString) then
        local answer, facts = Bags.SuggestOf(entry, itemString, setSlots)
        local role = answer.isKept and RoleFor(answer.sub, facts.classID)
        if role then
          result.items[#result.items + 1] = { itemString = itemString, link = entry.link, role = role }
          result.counts.items = result.counts.items + 1
          result.counts.byRole[role] = result.counts.byRole[role] + 1
        end
      end
    end
  end
  return result
end

-- ============================================================================
-- The build
-- ============================================================================

-- Whether any item sits in a group: waiting moves counted, or, given a TSM profile, as that profile's saved items
-- have it
local function HasItems(path, profile)
  local items = TSM.ProfileTable("groupItems", profile)
  for itemString, itemPath in pairs(items or {}) do
    if (profile and itemPath or FileSystem.FolderOf(itemString)) == path then return true end
  end
  return false
end

-- Whether a group that goes by one of the shape's names can take that job: the one test for Sync's build, for the
-- check point's take-back and for the setup's write into a profile, so all agree on which group is ours. It holds no
-- job of the shape yet, and it is in TSM under that very path: a group waiting to be made, renamed or moved can still
-- be cancelled, which would leave the job on the wrong group. Only Sync's build passes waitingToo (the waiting change
-- is written in the same reload), and even then a kept-item group must be in TSM. A kept-item group (Equipment,
-- Quest, Keys): TSM lists no operation in its whole branch (Do Not Sell would take them). A blank one: no operation
-- of its own (only what it takes from the group above, like the build makes it) and no items. profile = read that
-- TSM profile's saved groups and items as they are, nothing waiting laid over them (the setup cancels what waits
-- before it writes). heldToo = asked of a group that already holds a job (the setup's write, in a profile the shape
-- was never built in: whether that group really fits it there), so holding one doesn't refuse it.
---@param path string
---@param role string a role of the shape ("equipment", "suggest", a Suggest part's flag key...)
---@param waitingToo boolean|nil
---@param profile string|nil
---@param heldToo boolean|nil
---@return boolean
function DNSGroup.CanTakeJob(path, role, waitingToo, profile, heldToo)
  if not heldToo and DNSGroup.IsDefault(path, profile) then return false end
  local saved
  if profile then
    local groups = TSM.ProfileTable("groups", profile)
    saved = type(groups) == "table" and type(groups[path]) == "table" and path or nil
  else
    saved = TSM.SavedGroupPath(path)
  end
  if saved ~= path and not waitingToo then return false end
  if IS_ROLE[role] then return saved ~= nil and TSM.BranchHasOperations(saved, profile) == false end
  if BLANK_NAMES[role] == nil then return false end
  return (saved == nil or TSM.GroupHasOwnOperations(saved, profile) == false) and not HasItems(path, profile)
end

-- A group's last level as TSM names it, number and all ("010 - Equipment"; FileSystem.Name gives the plain name)
local function LevelOf(path)
  local levels = TSM.GroupLevels(path)
  return levels[#levels] or ""
end

-- Where a job of the shape goes among one level's groups (`siblings`, their paths): the one rule for Sync's build, the
-- check point's take-back and the setup's write. The job's own name first, then that name with the (RT) tag
-- ("Other (RT)"): a group by that name that can take the job (canTake(path); numberedOnly: only one with an order
-- number, which every group RoboTools makes carries) is taken; when no group has the name, ours is made with it; when
-- a group of the player's has it and can't take the job, the next name is tried, so theirs is never touched and never
-- doubled. Returns { take = path } or { name = the plain name to make it with }, and `clash` = the player's group whose
-- name made ours take the tag; {} with only clash when both names are the player's.
---@param role string
---@param siblings string[]
---@param canTake fun(path: string): boolean
---@param numberedOnly boolean|nil
---@return table spot
function DNSGroup.Spot(role, siblings, canTake, numberedOnly)
  local ordered = {}
  for index, path in ipairs(siblings) do ordered[index] = path end
  table.sort(ordered, function(a, b) return Core.Order.Compare(LevelOf(a), LevelOf(b)) end) -- (numbered first)
  local clash
  for _, name in ipairs({ NameFor(role), NameFor(role) .. " " .. Config.RT_TAG }) do
    local found
    for _, path in ipairs(ordered) do
      local level = LevelOf(path)
      if Core.Order.PlainName(level) == name then
        found = found or path
        if (Core.Order.NumberOf(level) or not numberedOnly) and canTake(path) then
          return { take = path, clash = clash }
        end
      end
    end
    if not found then return { name = name, clash = clash } end
    clash = clash or found
  end
  return { clash = clash }
end

-- One level's groups as shown now (waiting changes counted): `parent` = its path, "" for the top level
local function ShownIn(parent)
  local siblings = {}
  for _, path in ipairs(FileSystem.FolderPaths()) do
    if type(path) == "string" and FileSystem.Parent(path) == parent then siblings[#siblings + 1] = path end
  end
  return siblings
end

-- Makes the group with that job under `parent` (or adopts one of that name there, DNSGroup.Spot), and gives it the
-- job (and Do Not Sell, for a kept-item group). Returns its path; nil when both of its names belong to groups of the
-- player's that can't take the job, so nothing is touched; or nil + why when something couldn't be queued.
local function EnsureGroup(role, parent, kept)
  local path = DNSGroup.PathOf(role)
  if not path then
    local spot = DNSGroup.Spot(role, ShownIn(parent), function(there) return DNSGroup.CanTakeJob(there, role, true) end)
    if spot.take then
      path = spot.take
    elseif spot.name then
      local made, why = FileSystem.NewFolder(spot.name, parent)
      if not made then return nil, why end
      path = made
    else
      return nil
    end
  end
  local done, why = FileSystem.SetFolderAttr(path, FileSystem.ROLE_ATTR, role)
  if not done then return nil, why end
  if kept then
    done, why = FileSystem.SetDNS(path, true) -- (a waiting edit; none when TSM lists no operation for it already)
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
-- leaving out any Build left out (groups of the player's hold both of its names)
---@return string[] roles
function DNSGroup.Missing()
  local section, missing = Section(), {}
  local skipped = section and type(section.skipped) == "table" and section.skipped[ProfileName()] or {}
  -- (one read of the groups for the whole shape; DNSGroup.PathOf would list them again for every job)
  local hasJob = {}
  for _, path in ipairs(FileSystem.FolderPaths()) do
    local role = FileSystem.FolderAttr(path, FileSystem.ROLE_ATTR)
    if role ~= nil then hasJob[role] = true end
  end
  EachShapeGroup(function(role)
    if not hasJob[role] and not skipped[role] then missing[#missing + 1] = role end
  end)
  return missing
end

-- Gives a job of the shape that no group has back to a group with its default name (or that name with the (RT) tag,
-- DNSGroup.Spot) and an order number in the shape's place (the top level; a Suggest part under the group that has
-- the Suggest job), the first that can take it (DNSGroup.CanTakeJob). Every group RoboTools makes carries a number
-- (010 - Equipment), so a plain-named group of the player's is left alone. For RoboTools settings that never knew
-- these groups: a new PC, a lost or older settings file, another copy of the addon. Saved in RoboTools only: nothing
-- is written into TSM, nothing waits, nothing prints. A job the build left out (both its names are the player's,
-- skipped) stays out until a Sync looks again. Returns how many jobs were given back.
---@return integer taken
function DNSGroup.TakeBack()
  local section = Section()
  if not section then return 0 end
  local skipped = type(section.skipped) == "table" and section.skipped[ProfileName()] or {}
  local paths, pathOf = FileSystem.FolderPaths(), {}
  for _, path in ipairs(paths) do
    local role = FileSystem.FolderAttr(path, FileSystem.ROLE_ATTR)
    if role ~= nil and pathOf[role] == nil then pathOf[role] = path end
  end
  local taken = 0
  EachShapeGroup(function(role, parentRole)
    if pathOf[role] or skipped[role] then return end
    local parent = ""
    if parentRole then
      parent = pathOf[parentRole]
      if not parent then return end
    end
    local path = DNSGroup.Spot(role, ShownIn(parent), function(there) return DNSGroup.CanTakeJob(there, role) end,
      true).take
    if path then
      FileSystem.SaveFolderAttr(path, FileSystem.ROLE_ATTR, role)
      pathOf[role], taken = path, taken + 1
    end
  end)
  return taken
end

-- Whether a group is a blank shape group (its own job: Suggest and its parts, Other, Junk, Full Inventory)
---@param path string|nil
---@return boolean
function DNSGroup.IsBlank(path)
  return type(path) == "string" and BLANK_NAMES[FileSystem.FolderAttr(path, FileSystem.ROLE_ATTR) or ""] ~= nil
end

-- Whether a group is one of RoboTools' default groups: a job of the shape is its own (a group the player made inside
-- one is theirs), in the TSM profile in use or the one given. The "(RT)" tag shows on it (UI.RTTag).
---@param path string|nil
---@param profile string|nil
---@return boolean
function DNSGroup.IsDefault(path, profile)
  if type(path) ~= "string" or path == "" then return false end
  local role = FileSystem.FolderAttr(path, FileSystem.ROLE_ATTR, profile) or ""
  return IS_ROLE[role] == true or BLANK_NAMES[role] ~= nil
end

-- The items that sit in a blank shape group (put there in TSM): { { itemString, path } }, sorted. One walk of TSM's
-- items table (TSM.EachGroupedItem), no TSM call per item: it runs every time the Sync footer's line is worked out.
---@return table[]
function DNSGroup.Strays()
  local strays = {}
  TSM.EachGroupedItem(function(itemString, path)
    if DNSGroup.IsBlank(path) then strays[#strays + 1] = { itemString = itemString, path = path } end
  end)
  table.sort(strays, function(a, b) return a.itemString < b.itemString end)
  return strays
end

--- Say how to keep an item Equipment or Keys won't take, or that it is kept already
local function KeepAdvice(itemString)
  if FileSystem.IsDNS(itemString) then
    return "It's Do Not Sell already, so RoboTools keeps it."
  end

  return "To keep it, put it in a Do Not Sell group."
end

--- Say why an item that can't be worn isn't Equipment: the one line for a drop on that group and the picker's entry
---@param name string the item's link or name
---@param itemString string
---@return string
function DNSGroup.NotWearableLine(name, itemString)
  return ("%s can't be worn, so it isn't %s. %s"):format(name, Config.EQUIPMENT_NAME, KeepAdvice(itemString))
end

-- Equipment and Keys take only what fits them: real gear in Equipment (or a group inside it), a key in Keys. Returns
-- why not in plain words (pointing to Do Not Sell), or nil when it fits or the game hasn't described the item yet (no
-- refusing on a guess). Quest isn't checked: a quest item can sit in another class, and only its bag slot says so.
-- name = the item's link or name for the line.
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
  -- says so; a group inside it can still take it)
  local itemID = Item.ItemID(itemString)
  if FileSystem.FolderAttr(path, FileSystem.ROLE_ATTR) == "equipment" and itemID and Item.IsInEquipmentSet(itemID) then
    return ("%s is already in %s."):format(name, Config.EQUIPMENT_NAME)
  end
  if role == "equipment" and not Item.IsWearable(itemString) then return DNSGroup.NotWearableLine(name, itemString) end
  if role == "key" then
    local classID = Item.ClassID(itemID or itemString)
    if classID ~= nil and not Item.IsKey(nil, classID) then
      return ("%s isn't a key, so it can't go in %s. %s"):format(name, Config.DNS_SUBTYPES.key, KeepAdvice(itemString))
    end
  end
  return nil
end

-- A group's kept kind ("equipment", "quest", "key": the job of it or a group above it), or nil. The file system's tree
-- puts it on each row, for the RT Group Picker's kind column. (This and the two functions after it are the file
-- system's, defined here because the shape's jobs answer them; Core/Engine/FileSystem.lua checks they're there.)
---@param path string|nil
---@return string|nil
function FileSystem.KindOf(path)
  if type(path) ~= "string" or path == "" then return nil end
  local role = FileSystem.InheritedAttr(path, FileSystem.ROLE_ATTR)
  return IS_ROLE[role] and role or nil
end

-- A group type's name and icon: { name, icon, atlas } (Config.GROUP_TYPES' entry, or a Suggest part's from its flag
-- row), or nil for no such type. Every reader of a type's look asks here.
---@param groupType string|nil
---@return { name: string, icon: string, atlas: string|nil }|nil
function FileSystem.GroupTypeInfo(groupType)
  if groupType == nil then return nil end
  return Config.GROUP_TYPES[groupType] or PART_TYPES[groupType]
end

-- A group's type (FileSystem.GroupTypeInfo's key), or nil for no group: its own job or the job of a group above it
-- (the shape's: Equipment, Suggest and its parts, Other, Quest, Junk, Full Inventory, Keys), else "dns" when it is Do
-- Not Sell (FileSystem.IsDNSGroup: a waiting edit counts at once), else "own" (a group of the player's RoboTools has
-- no job for).
---@param path string|nil
---@return string|nil
function FileSystem.GroupTypeOf(path)
  if type(path) ~= "string" or path == "" then return nil end
  local role = FileSystem.InheritedAttr(path, FileSystem.ROLE_ATTR)
  if type(role) == "string" and FileSystem.GroupTypeInfo(role) and role ~= "dns" and role ~= "own" then return role end
  if FileSystem.IsDNSGroup(path) then return "dns" end
  return "own"
end

-- A blank shape group never takes an item: the file system asks this before every move. Returns why, in plain
-- words, or nil when the group can take it.
---@param path string
---@return string|nil
function FileSystem.RefuseItems(path)
  if not DNSGroup.IsBlank(path) then return nil end
  return ("%s takes no items. It fills in your bags on its own. You can hide it in RT Bags' settings."):format(
    Core.Order.PlainName(FileSystem.Name(path)))
end

-- Queues what this profile is missing of the shape (a backup first, then every change waits for Sync), numbers it
-- (Core/Engine/OrderPlan.lua: in the gaps TSM's numbered groups leave; the player's own groups are never renamed),
-- moves the kept Base Group items into their groups and
-- takes any item out of a blank shape group. Returns the Candidates counts plus added (groups made) and strays (items
-- taken out), or nil + why (in plain words) when something couldn't be queued; what was queued before then waits like
-- any change and Cancel takes it back.
---@return table|nil counts, string|nil why
function DNSGroup.Build()
  local section = Section()
  if not section then return nil, NOT_LOADED end
  local profile = ProfileName()
  local candidates = DNSGroup.Candidates()
  local made, failed, added = {}, nil, 0
  section.skipped = type(section.skipped) == "table" and section.skipped or {}
  section.skipped[profile] = nil
  EachShapeGroup(function(role, parentRole, _, kept)
    if failed or DNSGroup.PathOf(role) then return end
    local parent = parentRole and DNSGroup.PathOf(parentRole)
    if parentRole and not parent then return end -- (its Suggest was left out: both its names are the player's)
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
  local _, whyNumbers = Core.Order.Apply(Core.Order.Plan())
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

-- (what Core/Engine/DNSGroupWrite.lua, the setup's write straight into a profile, shares with this file)
DNSGroup.parts = { Section = Section, EachShapeGroup = EachShapeGroup, NameFor = NameFor, LevelOf = LevelOf }

-- ============================================================================
-- At login
-- ============================================================================

-- Groups that were waiting are built once TSM has all of them (the reload was Sync), and forgotten when it was
-- cancelled and a group is missing (the Sync footer offers what is missing again). Called at login, after the
-- waiting moves are loaded.
function DNSGroup.Reconcile()
  local section = Section()
  if not section or DNSGroup.State() ~= "waiting" then return end
  local profile = ProfileName()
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
