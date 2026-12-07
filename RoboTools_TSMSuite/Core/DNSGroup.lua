-- RoboToolsCore, back end: the DNS group tree (ADR 0017). On the player's first auction post RT Group Picker offers to
-- build a TSM group `DNS` with `DNS > Equipment`, `DNS > Quest` and `DNS > Keys`, and to move into it the items the
-- Suggest says are kept (DNS = 1) and the player's own groups that have no operation anywhere in them. A DNS group
-- carries no TSM operations (ADR 0013), so TSM can't post what's in it. Every change here is a waiting change
-- (Core.FileSystem: backup first, kept only by Confirm & Reload). The popup and the reload are RT Group Picker's;
-- this file works out who goes where and does the moves. Nothing in here prints.
-- A group's job in the tree is a folder attribute (FileSystem.ROLE_ATTR), so a rename carries it along.

local _, ns = ...
local Core = ns.Core
local TSM, Item, FileSystem, Config = Core.TSM, Core.Item, Core.FileSystem, Core.Config

local DNSGroup = {}
Core.DNSGroup = DNSGroup

local ROOT = "root"
DNSGroup.ROOT = ROOT
-- The subgroups, in the order they're made; a kept item's role is Core.Suggest's `sub`
DNSGroup.ROLES = { "equipment", "quest", "key" }
local IS_ROLE = { equipment = true, quest = true, key = true }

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

-- The path of the group that has a job in the tree ("root" or a role), or nil when there's none
---@param role string
---@return string|nil
function DNSGroup.PathOf(role)
  for _, path in ipairs(FileSystem.FolderPaths()) do
    if FileSystem.FolderAttr(path, FileSystem.ROLE_ATTR) == role then return path end
  end
  return nil
end

-- An item's role from where it sits: "equipment", "quest" or "key" when it's in (or under) that group of the tree,
-- else nil (plain DNS or no tree)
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

-- Whether a group is part of the tree, or inside a Do Not Sell group (nothing to move)
local function InsideDNS(path)
  return FileSystem.InheritedAttr(path, FileSystem.DNS_ATTR) ~= nil
end

-- The player's own groups that can move into the tree: nothing in the group or in the groups inside it has a TSM
-- operation (so ADR 0013 takes nothing from them), they aren't in a DNS group already, and only the top one of a
-- branch (a group whose parent moves goes along). Base Group never moves.
---@return string[]
local function MovableGroups()
  local paths = FileSystem.FolderPaths()
  table.sort(paths, function(a, b)
    local depthA, depthB = #TSM.GroupLevels(a), #TSM.GroupLevels(b)
    if depthA ~= depthB then return depthA < depthB end
    return a < b
  end)
  local chosen = {}
  for _, path in ipairs(paths) do
    local covered = InsideDNS(path)
    for _, taken in ipairs(chosen) do
      if FileSystem.IsUnder(path, taken) then covered = true end
    end
    local isTreeGroup = FileSystem.FolderAttr(path, FileSystem.ROLE_ATTR) ~= nil
    if not covered and not isTreeGroup and TSM.BranchHasOperations(path) == false then
      chosen[#chosen + 1] = path
    end
  end
  return chosen
end

-- Who would move: { items = { { itemString, link, role } } (role = "equipment" / "quest" / "key", or "root" for
-- plain DNS), groups = { paths }, counts = { items, groups, equipment, quest, key, root } }. The items are the ones in
-- your bags that the Suggest keeps and that aren't in a DNS group (or a group that moves) already.
---@return table
function DNSGroup.Candidates()
  local groups = MovableGroups()
  local result = { items = {}, groups = groups,
    counts = { items = 0, groups = #groups, equipment = 0, quest = 0, key = 0, root = 0 } }
  local setSlots, seen = Item.EquipmentSetSlots(), {}
  for _, entry in ipairs(Item.BagSlots()) do
    local itemString = TSM.ItemString(entry.link)
    local key = itemString and Item.Key(itemString)
    if key and not seen[key] then
      seen[key] = true
      local folder = FileSystem.FolderOf(itemString)
      local covered = folder ~= nil and InsideDNS(folder)
      for _, taken in ipairs(groups) do
        if folder and FileSystem.IsUnder(folder, taken) then covered = true end
      end
      if not covered then
        local classID = Item.ClassID(entry.link)
        local answer = Core.Suggest.For({ itemString = itemString, isBound = entry.isBound,
          inSet = setSlots[entry.bag] ~= nil and setSlots[entry.bag][entry.slot] == true,
          isQuest = Item.IsQuestItem(entry.bag, entry.slot, classID), isKey = Item.IsKey(entry.bag, classID) })
        if answer.isKept then
          local role = answer.sub or ROOT
          result.items[#result.items + 1] = { itemString = itemString, link = entry.link, role = role }
          result.counts.items = result.counts.items + 1
          result.counts[role] = result.counts[role] + 1
        end
      end
    end
  end
  return result
end

-- ============================================================================
-- The build
-- ============================================================================

-- Makes the group (or adopts the one there) with a job in the tree and gives it that job. Returns its path, or
-- nil + why.
local function EnsureGroup(role, name, parent)
  local path = DNSGroup.PathOf(role)
  if not path then -- (a group of that name is there already, like the one RT Setup used to make: it takes the job)
    local named = parent == "" and name or parent .. FileSystem.SEPARATOR .. name
    if FileSystem.Exists(named) then path = named end
  end
  if not path then
    local made, why = FileSystem.NewFolder(name, parent)
    if not made then return nil, why end
    path = made
  end
  local done, why = FileSystem.SetFolderAttr(path, FileSystem.ROLE_ATTR, role)
  if not done then return nil, why end
  return path
end

-- Queues the tree (a backup first, then every change waits for Confirm & Reload): `DNS` with its three subgroups, Do
-- Not Sell on `DNS`, the kept items in their group, and the player's own groups with no operations inside `DNS`.
-- Returns the Candidates counts, or nil + why (in plain words) when something couldn't be queued; what was queued
-- before then waits like any change and Cancel moves takes it back.
---@return table|nil counts, string|nil why
function DNSGroup.Build()
  local section = Section()
  if not section then return nil, "The Suite's settings aren't loaded. Nothing was changed." end
  local candidates = DNSGroup.Candidates()
  local root, why = EnsureGroup(ROOT, Config.DNS_GROUP, "")
  if not root then return nil, why end
  local done
  done, why = FileSystem.SetFolderAttr(root, FileSystem.DNS_ATTR, true)
  if not done then return nil, why end
  local paths = { [ROOT] = root }
  for _, role in ipairs(DNSGroup.ROLES) do
    paths[role], why = EnsureGroup(role, Config.DNS_SUBTYPES[role], root)
    if not paths[role] then return nil, why end
  end
  for _, groupPath in ipairs(candidates.groups) do
    local moved, whyNot = FileSystem.MoveFolder(groupPath, root)
    if not moved then return nil, whyNot end
  end
  for _, entry in ipairs(candidates.items) do
    local _, whyNot = FileSystem.Move(entry.itemString, paths[entry.role], entry.link)
    if whyNot then return nil, whyNot end
  end
  section.profiles[TSM.Profile() or ""] = "waiting"
  return candidates.counts
end

-- ============================================================================
-- At login
-- ============================================================================

-- A tree that was waiting is built once TSM has all of it (the reload was Confirm & Reload), and is forgotten when it
-- was cancelled and a group is missing (so the next auction house visit offers again). Called at login, after the
-- waiting moves are loaded.
function DNSGroup.Reconcile()
  local section = Section()
  if not section or DNSGroup.State() ~= "waiting" then return end
  local complete, synced = true, true
  for _, role in ipairs({ ROOT, "equipment", "quest", "key" }) do
    local path = DNSGroup.PathOf(role)
    if not path then
      complete = false
    elseif not FileSystem.IsSynced(path) then
      synced = false
    end
  end
  local profile = TSM.Profile() or ""
  if not complete then
    section.profiles[profile] = nil
  elseif synced then
    section.profiles[profile] = "built"
  end
end
