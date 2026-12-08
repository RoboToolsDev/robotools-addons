-- RoboToolsCore, back end: the kept-item groups (ADR 0017, amended; ADR 0021). On the player's first auction post RT
-- Group Picker offers to build three top-level TSM groups for the items RoboTools keeps (DNS = 1): Equipment, Quest and
-- Keys, each with Do Not Sell so TSM can't post what's in it (ADR 0013), numbered from the start so TSM lists them in
-- our order (ADR 0020: 010 - Equipment...). No group per item class any more (ADR 0021): a kept item with no fixed job
-- stays where it is (ungrouped, it says Suggest: DNS and shows in RT Bags' Other box). There is no DNS folder. Only
-- items from Base Group move (the player's own groups stay where they are). Every change here is a waiting change
-- (Core.FileSystem: backup first, kept only by Confirm & Reload). The popup and the reload are RT Group Picker's; this
-- file works out who goes where and does the moves. Nothing in here prints. A group's job is a folder attribute
-- (FileSystem.ROLE_ATTR), so a rename carries it along: "equipment", "quest" or "key" ("class:<item class ID>" on a
-- group an earlier build made: it counts as the player's own now).

local _, ns = ...
local Core = ns.Core
local TSM, Item, FileSystem, Config = Core.TSM, Core.Item, Core.FileSystem, Core.Config

local DNSGroup = {}
Core.DNSGroup = DNSGroup

-- The groups that are always made (the default sections' own groups), in the order they're made
DNSGroup.ROLES = { "equipment", "quest", "key" }
local IS_ROLE = { equipment = true, quest = true, key = true }
local CLASS_PREFIX = "class:"
-- (the game's item classes: Quest and Key have groups of their own)
local CLASS_QUEST, CLASS_KEY, CLASS_MISC = 12, 13, 15

-- What's been offered and built: { declined = true (the player said No: never again, every profile),
-- profiles = { [TSM profile] = "waiting" (queued, not written yet) or "built" } }
local function Section()
  local section = FileSystem.Section("dnsGroup")
  if section and type(section.profiles) ~= "table" then section.profiles = {} end
  return section
end

-- "waiting", "built", or nil (never built for the TSM profile in use)
---@return string|nil
function DNSGroup.State()
  local section = Section()
  return section and section.profiles[TSM.Profile() or ""] or nil
end

---@return boolean
function DNSGroup.IsDeclined()
  local section = Section()
  return section ~= nil and section.declined == true
end

-- The player said No: don't ask again
function DNSGroup.Decline()
  local section = Section()
  if section then section.declined = true end
end

-- Whether the first-post offer is due: not turned down, and no tree built or waiting for this TSM profile
---@return boolean
function DNSGroup.ShouldOffer()
  local section = Section()
  return section ~= nil and section.declined ~= true and DNSGroup.State() == nil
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
  local classID = tonumber(role:sub(#CLASS_PREFIX + 1)) or CLASS_MISC
  local getName = (C_Item and C_Item.GetItemClassInfo) or GetItemClassInfo
  local name = getName and getName(classID)
  return (type(name) == "string" and name ~= "") and name or ("Items " .. classID)
end
DNSGroup.NameFor = NameFor

-- Who would move: { items = { { itemString, link, role } }, roles = { the roles that get a group, the three fixed
-- ones first }, names = { [role] = group name }, counts = { items, groups, byRole = { [role] = n } } }. The items are
-- the ones in your bags that the Suggest keeps and that sit in no group (Base Group): the player's own groups are
-- never touched, and an item already in a DNS group is where it should be.
---@return table
function DNSGroup.Candidates()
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
      if FileSystem.FolderOf(itemString) == nil then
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

-- The top-level group that goes by this plain name (its number, ADR 0020, doesn't count), as TSM has it; nil when none
local function TopLevelNamed(name)
  for _, path in ipairs(FileSystem.FolderPaths()) do
    local topLevel = type(path) == "string" and not path:find(TSM.GROUP_SEPARATOR, 1, true)
    if topLevel and Core.Order.PlainName(path) == name then return path end
  end
end

-- Makes the group (or adopts the one there) with that job, gives it the job and Do Not Sell. Returns its path; nil
-- when the name belongs to a group of the player's that has operations (it isn't touched, its items stay put); or
-- nil + why when something couldn't be queued.
local function EnsureGroup(role, name)
  local path = DNSGroup.PathOf(role)
  local there = not path and TopLevelNamed(name)
  if there then
    -- (a group of that name is there already, numbered or not: it takes the job only when Do Not Sell takes
    -- nothing from it)
    if TSM.BranchHasOperations(there) ~= false then return nil end
    path = there
  end
  if not path then
    local made, why = FileSystem.NewFolder(name, "")
    if not made then return nil, why end
    path = made
  end
  local done, why = FileSystem.SetFolderAttr(path, FileSystem.ROLE_ATTR, role)
  if not done then return nil, why end
  done, why = FileSystem.SetFolderAttr(path, FileSystem.DNS_ATTR, true)
  if not done then return nil, why end
  return path
end

-- Queues the groups (a backup first, then every change waits for Confirm & Reload), numbers them (ADR 0020: in the gaps
-- TSM's numbered groups leave; the player's own unnumbered groups aren't renamed unless they said yes to that,
-- Core.Sync.NumberingChoice) and moves the kept Base Group items into theirs. Returns the Candidates counts, or nil +
-- why (in plain words) when something couldn't be queued; what was queued before then waits like any change and Cancel
-- moves takes it back.
---@return table|nil counts, string|nil why
function DNSGroup.Build()
  local section = Section()
  if not section then return nil, "The Suite's settings aren't loaded. Nothing was changed." end
  local candidates = DNSGroup.Candidates()
  local paths, made = {}, {}
  for _, role in ipairs(candidates.roles) do
    local path, why = EnsureGroup(role, candidates.names[role])
    if path then
      paths[role] = path
      made[#made + 1] = role
    elseif why then
      return nil, why
    end
  end
  local _, whyNumbers = Core.Order.Apply(Core.Order.Plan({ skipOwn = Core.Sync.NumberingChoice() ~= "accepted" }))
  if whyNumbers then return nil, whyNumbers end
  for _, entry in ipairs(candidates.items) do
    local path = DNSGroup.PathOf(entry.role) -- (its path now, number and all)
    if path then
      local _, whyNot = FileSystem.Move(entry.itemString, path, entry.link)
      if whyNot then return nil, whyNot end
    end
  end
  section.profiles[TSM.Profile() or ""] = "waiting"
  section.made = type(section.made) == "table" and section.made or {}
  section.made[TSM.Profile() or ""] = made
  return candidates.counts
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
