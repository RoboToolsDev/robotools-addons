--[[
  The shape: RoboTools' own groups in TSM, one for each of RT Bags' boxes. Equipment, Quest and Keys keep their items,
  so they're Do Not Sell. The rest are blank: they never take an item. A group's job is a folder attribute
  (FileSystem.ROLE_ATTR), so a rename or a move keeps it. A group of the player's that can't take a job is never
  touched. Nothing in here prints.
]]

local _, ns = ...
local Core = ns.Core
local TSM, Item, Bags, FileSystem, Config = Core.TSM, Core.Item, Core.Bags, Core.FileSystem, Core.Config

local DNSGroup = {}
Core.DNSGroup = DNSGroup

local GetProfileName = TSM.GetProfileName
local NOT_LOADED = Config.WHY_NOT_LOADED

-- The groups that keep their items, in the order they're made
DNSGroup.ROLES = { "equipment", "quest", "key" }
local IS_ROLE = { equipment = true, quest = true, key = true }
-- The whole shape in its default order. isKept = its items are kept, parts = the groups inside Suggest
DNSGroup.SHAPE = {
  { role = "equipment", isKept = true },
  { role = "suggest", parts = Core.Flags.GetShapeKeys() },
  { role = "other" },
  { role = "quest", isKept = true },
  { role = "junk" },
  { role = "inventory" },
  { role = "key", isKept = true },
}
-- What the blank groups are called. Suggest's parts take their flag row's groupName, never its label
local BLANK_NAMES = { suggest = "Suggest", other = "Other", junk = "Junk", inventory = "Full Inventory" }
local PART_OF = {} -- a Suggest part's job, and the job of the group above it
local PART_TYPES = {} -- a Suggest part's job, and its name and icon
for _, entry in ipairs(DNSGroup.SHAPE) do
  for _, part in ipairs(entry.parts or {}) do
    BLANK_NAMES[part] = Core.Flags.GetGroupName(part)
    PART_OF[part] = entry.role
    PART_TYPES[part] = { name = Core.Flags.GetLabel(part), icon = Core.Flags.GetIcon(part) }
  end
end

--- Get the job of the group a shape part sits under, or nil for a top-level one
---@param role string|nil
---@return string|nil
function DNSGroup.GetParentRole(role)
  return role and PART_OF[role]
end

--[[
  What was built, per TSM profile
  profiles: { [profile] = "waiting" (not written yet) or "built" }
  made: { [profile] = the roles a waiting build made }
  skipped: { [profile] = { [role] = true } }, the jobs left out because the player's groups have both of their names
  declined and shapeDeclined were an older build's. Never reuse them
]]
local function GetSection()
  local section = FileSystem.GetSection("dnsGroup")
  if section and type(section.profiles) ~= "table" then
    section.profiles = {}
  end
  return section
end

--- Get "waiting" or "built" for the TSM profile in use, or nil when the shape was never built there
---@return string|nil
function DNSGroup.GetState()
  local section = GetSection()
  return section and section.profiles[GetProfileName()] or nil
end

--- Where things are

--- Get the path of the group with a job, or nil
---@param role string|nil
---@return string|nil
function DNSGroup.GetRolePath(role)
  -- Without this, the first group that has no job would match
  if role == nil then
    return nil
  end

  for _, path in ipairs(FileSystem.GetGroupPaths()) do
    if FileSystem.GetGroupAttr(path, FileSystem.ROLE_ATTR) == role then
      return path
    end
  end

  return nil
end

--- Get "equipment", "quest" or "key" for an item in that group or under it
---@param itemString string|nil
---@return string|nil
function DNSGroup.GetItemRole(itemString)
  local folder = FileSystem.GetItemGroup(itemString)
  if not folder then
    return nil
  end

  local role = FileSystem.GetInheritedAttr(folder, FileSystem.ROLE_ATTR)
  return IS_ROLE[role] and role or nil
end

--- Who goes in

--- Get the role a kept item belongs in, or nil when it stays where it is
local function GetKeptItemRole(subtype, classID)
  if IS_ROLE[subtype or ""] then
    return subtype
  end

  -- By its class alone, since there's no slot to ask
  if Item.IsQuestItem(nil, nil, classID) then
    return "quest"
  end

  if Item.IsKey(nil, classID) then
    return "key"
  end

  return nil
end

local function GetRoleName(role)
  if IS_ROLE[role] then
    return Config.DNS_SUBTYPES[role]
  end
  return BLANK_NAMES[role]
end

--- Get the name a shape group is built with, or nil for a role the shape doesn't have
---@param role string
---@return string|nil
DNSGroup.GetDefaultName = GetRoleName

--- Add a bag's item to the candidates, when it's a kept one with a group to go in
local function AddKeptItem(candidates, entry, itemString, setSlots)
  local suggest, facts = Bags.GetSuggest(entry, itemString, setSlots)
  local role = suggest.isKept and GetKeptItemRole(suggest.keptAs, facts.classID)
  if not role then
    return
  end

  candidates.items[#candidates.items + 1] = { itemString = itemString, link = entry.link, role = role }
  candidates.counts.items = candidates.counts.items + 1
  candidates.counts.byRole[role] = candidates.counts.byRole[role] + 1
end

--[[
  List the kept items in your bags that sit in no group, for the group each belongs in. The player's own groups are
  never touched. isFree(itemString) says whether an item sits in no group, by the profile in use when left out.
]]
---@param isFree (fun(itemString: string): boolean)|nil
---@return table
function DNSGroup.GetCandidates(isFree)
  isFree = isFree or function(itemString)
    return FileSystem.GetItemGroup(itemString) == nil
  end

  local candidates = {
    items = {},
    roles = {},
    names = {},
    counts = { items = 0, groups = #DNSGroup.ROLES, byRole = {} },
  }
  for index, role in ipairs(DNSGroup.ROLES) do
    candidates.roles[index] = role
    candidates.names[role] = GetRoleName(role)
    candidates.counts.byRole[role] = 0
  end

  local setSlots, seenKeys = Item.GetEquipmentSetSlots(), {}
  for _, entry in ipairs(Bags.ReadSlots("bags").entries) do -- the keyring too
    local itemString = TSM.GetItemString(entry.link)
    local key = itemString and Item.GetKey(itemString)
    if key and not seenKeys[key] then
      seenKeys[key] = true
      if isFree(itemString) then
        AddKeptItem(candidates, entry, itemString, setSlots)
      end
    end
  end

  return candidates
end

--- Which group has which job

--- Check whether any item sits in a group, waiting moves counted. With a profile it's that one's saved items instead
local function HasItems(path, profile)
  if Core.SharedGroups.GetView() and not profile then
    return TSM.CountGroupItems()[path] ~= nil
  end

  local items = TSM.GetProfileTable("groupItems", profile)
  for itemString, itemPath in pairs(items or {}) do
    local folder = itemPath
    if not (profile and itemPath) then
      folder = FileSystem.GetItemGroup(itemString)
    end

    if folder == path then
      return true
    end
  end

  return false
end

--- Get a group's path when it's saved in TSM, in the profile named or the one in use
local function FindSavedPath(path, profile)
  if not profile then
    return TSM.GetSavedGroupPath(path)
  end

  local groups = TSM.GetProfileTable("groups", profile)
  if type(groups) == "table" and type(groups[path]) == "table" then
    return path
  end

  return nil
end

--[[
  Check whether a group with one of the shape's names can take that job. Sync's build, the check point and RT Setup's
  write all ask here, so they agree on which group is ours. A kept one can't have an operation anywhere in its branch,
  since Do Not Sell would take it. A blank one can't have its own operations, or items.
  waitingToo: a waiting group may take a blank job. Only for a caller that writes both in the same reload, like Sync's
    build. Anywhere else a Cancel would leave the job on the wrong group. No effect on a saved group
  profile: read that profile's saved groups as they are, with nothing waiting laid over
  heldToo: a group that already has a job can take it too
]]
---@param path string
---@param role string a role of the shape ("equipment", "suggest", a Suggest part's flag key...)
---@param waitingToo boolean|nil
---@param profile string|nil
---@param heldToo boolean|nil
---@return boolean
function DNSGroup.CanTakeJob(path, role, waitingToo, profile, heldToo)
  if not heldToo and DNSGroup.IsDefault(path, profile) then
    return false
  end

  local view = not profile and Core.SharedGroups.GetView()
  if view then
    if IS_ROLE[role] then
      return not Core.SharedGroups.DoesBranchHaveOperations(view, path)
    end

    return BLANK_NAMES[role] ~= nil and not Core.SharedGroups.HasOwnOperations(view, path) and not HasItems(path)
  end

  local savedPath = FindSavedPath(path, profile)
  if savedPath ~= path and not waitingToo then
    return false
  end

  if IS_ROLE[role] then
    return savedPath ~= nil and TSM.DoesBranchHaveOperations(savedPath, profile) == false
  end

  if BLANK_NAMES[role] == nil then
    return false
  end

  return (savedPath == nil or TSM.HasOwnOperations(savedPath, profile) == false) and not HasItems(path, profile)
end

--- Get a group's last level as TSM names it, number and all
local function GetLastLevel(path)
  local levels = TSM.SplitGroupPath(path)
  return levels[#levels] or ""
end

--- Find the groups with one name: the first one there is, and the first that can be taken
local function FindNamedGroups(orderedPaths, name, canTake, numberedOnly)
  local foundPath
  for _, path in ipairs(orderedPaths) do
    local level = GetLastLevel(path)
    if Core.Order.GetPlainName(level) == name then
      foundPath = foundPath or path
      if (Core.Order.GetNumber(level) or not numberedOnly) and canTake(path) then
        return foundPath, path
      end
    end
  end

  return foundPath, nil
end

--[[
  Find where a job goes among one level's groups: a group to take, or the name to make ours with. It tries the job's
  own name, then that name with the (RT) tag, so a group of the player's is never touched or doubled.
  numberedOnly: only take a group with an order number, which every group RoboTools makes has
  clash: the player's group that made ours take the tag. With both names taken, clash is all it gives
]]
---@param role string
---@param siblings string[]
---@param canTake fun(path: string): boolean
---@param numberedOnly boolean|nil
---@return table spot
function DNSGroup.PickSpot(role, siblings, canTake, numberedOnly)
  local orderedPaths = {}
  for index, path in ipairs(siblings) do orderedPaths[index] = path end
  -- Numbered first
  table.sort(orderedPaths, function(a, b)
    return Core.Order.IsBefore(GetLastLevel(a), GetLastLevel(b))
  end)

  local clashPath
  for _, name in ipairs({ GetRoleName(role), GetRoleName(role) .. " " .. Config.RT_TAG }) do
    local foundPath, takePath = FindNamedGroups(orderedPaths, name, canTake, numberedOnly)
    if takePath then
      return { takePath = takePath, clashPath = clashPath }
    end

    if not foundPath then
      return { name = name, clashPath = clashPath }
    end

    clashPath = clashPath or foundPath
  end

  return { clashPath = clashPath }
end

--- List one level's groups as shown now. "" is the top level
local function GetShownGroups(parent)
  local siblings = {}
  for _, path in ipairs(FileSystem.GetGroupPaths()) do
    if type(path) == "string" and FileSystem.GetParent(path) == parent then
      siblings[#siblings + 1] = path
    end
  end

  return siblings
end

--- Find a group of the player's to take for a job, or create ours. Nil alone: theirs have both names
local function FindOrCreateGroup(role, parent)
  local spot = DNSGroup.PickSpot(role, GetShownGroups(parent), function(groupPath)
    return DNSGroup.CanTakeJob(groupPath, role, true)
  end)

  if spot.takePath then
    return spot.takePath
  end

  if spot.name then
    return FileSystem.CreateGroup(spot.name, parent)
  end

  return nil
end

--- Make or adopt the group with a job. Nil alone: the player's groups have both names. Nil + why: it couldn't be queued
local function EnsureGroup(role, parent, isKept)
  local path = DNSGroup.GetRolePath(role)
  if not path then
    local newPath, reason = FindOrCreateGroup(role, parent)
    if not newPath then
      return nil, reason
    end

    path = newPath
  end

  local isSaved, reason = FileSystem.SetGroupAttr(path, FileSystem.ROLE_ATTR, role)
  if not isSaved then
    return nil, reason
  end

  if isKept then
    -- Waits for Sync, unless TSM lists no operation for it already
    isSaved, reason = FileSystem.SetDNS(path, true)
    if not isSaved then
      return nil, reason
    end
  end

  return path
end

--- Run callback(role, parentRole, place, isKept) for every shape group, each one's parts right after it
local function ForEachShapeGroup(callback)
  for place, entry in ipairs(DNSGroup.SHAPE) do
    callback(entry.role, nil, place, entry.isKept)
    for partPlace, part in ipairs(entry.parts or {}) do
      callback(part, entry.role, partPlace, false)
    end
  end
end

--- Get the first group with each job, as { [role] = path }
local function GetPathsByRole()
  local pathOf = {}
  for _, path in ipairs(FileSystem.GetGroupPaths()) do
    local role = FileSystem.GetGroupAttr(path, FileSystem.ROLE_ATTR)
    if role ~= nil and pathOf[role] == nil then
      pathOf[role] = path
    end
  end

  return pathOf
end

--- List the jobs no group has in this profile, but for the ones Build left out
---@return string[] roles
function DNSGroup.GetMissingRoles()
  local section, missingRoles = GetSection(), {}
  local skipped = section and type(section.skipped) == "table" and section.skipped[GetProfileName()] or {}
  -- GetRolePath would list every group again for each job
  local pathOf = GetPathsByRole()
  ForEachShapeGroup(function(role)
    if not pathOf[role] and not skipped[role] then
      missingRoles[#missingRoles + 1] = role
    end
  end)

  return missingRoles
end

--[[
  Give the shape's jobs back to groups that look like ours: the right name, place and order number, and it can take the
  job. For settings that never knew them, like on a new PC. It's saved in RoboTools only: nothing is written into TSM.
  Never while the shared groups are on: those know their jobs, and a job is a change there, which is the player's.
]]
---@return integer taken
function DNSGroup.TakeBack()
  local section = GetSection()
  if not section or Core.SharedGroups.GetView() then
    return 0
  end

  local skipped = type(section.skipped) == "table" and section.skipped[GetProfileName()] or {}
  local pathOf, takenCount = GetPathsByRole(), 0
  ForEachShapeGroup(function(role, parentRole)
    if pathOf[role] or skipped[role] then
      return
    end

    local parent = ""
    if parentRole then
      parent = pathOf[parentRole]
      if not parent then
        return
      end
    end

    local path = DNSGroup.PickSpot(role, GetShownGroups(parent), function(groupPath)
      return DNSGroup.CanTakeJob(groupPath, role)
    end, true).takePath

    if path then
      FileSystem.SaveGroupAttr(path, FileSystem.ROLE_ATTR, role)
      pathOf[role], takenCount = path, takenCount + 1
    end
  end)

  return takenCount
end

--- Check whether a group is a blank shape group
---@param path string|nil
---@return boolean
function DNSGroup.IsBlank(path)
  return type(path) == "string" and BLANK_NAMES[FileSystem.GetGroupAttr(path, FileSystem.ROLE_ATTR) or ""] ~= nil
end

--- Check whether a group is one of RoboTools' own. One the player made inside it isn't
---@param path string|nil
---@param profile string|nil
---@return boolean
function DNSGroup.IsDefault(path, profile)
  if type(path) ~= "string" or path == "" then
    return false
  end
  local role = FileSystem.GetGroupAttr(path, FileSystem.ROLE_ATTR, profile) or ""
  return IS_ROLE[role] == true or BLANK_NAMES[role] ~= nil
end

--- What doesn't belong

--- List the items that sit in a blank shape group. It runs often, so it walks TSM's items only once
---@return table[]
function DNSGroup.GetStrays()
  local strays = {}
  TSM.ForEachGroupedItem(function(itemString, path)
    if DNSGroup.IsBlank(path) then
      strays[#strays + 1] = { itemString = itemString, path = path }
    end
  end)

  table.sort(strays, function(a, b) return a.itemString < b.itemString end)
  return strays
end

--- Say how to keep an item Equipment or Keys won't take
local function GetKeepAdvice(itemString)
  if FileSystem.IsDNS(itemString) then
    return "It's Do Not Sell already, so RoboTools keeps it."
  end

  return "To keep it, put it in a Do Not Sell group."
end

--- Say why an item that can't be worn isn't Equipment
---@param name string the item's link or name
---@param itemString string
---@return string
function DNSGroup.GetNotWearableLine(name, itemString)
  return ("%s can't be worn, so it isn't %s. %s"):format(name, Config.EQUIPMENT_NAME, GetKeepAdvice(itemString))
end

--- Find the job that limits what fits here: "equipment" or "key", from this group or one above it
local function FindLimitingRole(path)
  local folder = path
  while folder and folder ~= "" do
    local role = FileSystem.GetGroupAttr(folder, FileSystem.ROLE_ATTR)
    if role == "equipment" or role == "key" then
      return role
    end

    folder = FileSystem.GetParent(folder)
  end

  return nil
end

--[[
  Say why an item doesn't fit in Equipment or Keys, or nil when it does or the game hasn't described it yet. Quest isn't
  checked, since only an item's bag slot can say it's a quest item.
]]
---@param itemString string
---@param path string|nil
---@param name string|nil
---@return string|nil
function DNSGroup.GetItemRefusal(itemString, path, name)
  if not (itemString and path) then
    return nil
  end

  name = name or itemString
  local role = FindLimitingRole(path)

  -- Equipment has the sets' items by default. A group inside it can still take one
  local itemID = Item.GetItemID(itemString)
  if
    FileSystem.GetGroupAttr(path, FileSystem.ROLE_ATTR) == "equipment"
    and itemID
    and Item.IsInEquipmentSet(itemID)
  then
    return ("%s is already in %s."):format(name, Config.EQUIPMENT_NAME)
  end

  if role == "equipment" and not Item.IsWearable(itemString) then
    return DNSGroup.GetNotWearableLine(name, itemString)
  end

  if role == "key" then
    local classID = Item.GetClassID(itemID or itemString)
    if classID ~= nil and not Item.IsKey(nil, classID) then
      return ("%s isn't a key, so it can't go in %s. %s"):format(
        name,
        Config.DNS_SUBTYPES.key,
        GetKeepAdvice(itemString)
      )
    end
  end

  return nil
end

--- What the file system asks, that only the shape's jobs can answer

--- Get "equipment", "quest" or "key" from a group's job or the one above it
---@param path string|nil
---@return string|nil
function FileSystem.GetKind(path)
  if type(path) ~= "string" or path == "" then
    return nil
  end
  local role = FileSystem.GetInheritedAttr(path, FileSystem.ROLE_ATTR)
  return IS_ROLE[role] and role or nil
end

--- Get a group type's name and icon
---@param groupType string|nil
---@return { name: string, icon: string, atlas: string|nil }|nil
function FileSystem.GetGroupTypeInfo(groupType)
  if groupType == nil then
    return nil
  end
  return Config.GROUP_TYPES[groupType] or PART_TYPES[groupType]
end

--- Get a group's type: its job or the one above it, else "dns" for Do Not Sell, else "own" for the player's
---@param path string|nil
---@return string|nil
function FileSystem.GetGroupType(path)
  if type(path) ~= "string" or path == "" then
    return nil
  end

  local role = FileSystem.GetInheritedAttr(path, FileSystem.ROLE_ATTR)
  if type(role) == "string" and FileSystem.GetGroupTypeInfo(role) and role ~= "dns" and role ~= "own" then
    return role
  end

  if FileSystem.IsDNSGroup(path) then
    return "dns"
  end

  return "own"
end

--- Say why a group takes no items, or nil. The file system asks before every move
---@param path string
---@return string|nil
function FileSystem.GetGroupRefusal(path)
  if not DNSGroup.IsBlank(path) then
    return nil
  end

  return ("%s takes no items. It fills in your bags on its own. You can hide it in RT Bags' settings."):format(
    Core.Order.GetPlainName(FileSystem.GetName(path))
  )
end

--- The build

--- Queue every shape group that's missing. Gives the jobs it made a group for, or nil + why it stopped
local function AddMissingGroups(section, profile)
  local madeRoles, failReason = {}, nil
  section.skipped = type(section.skipped) == "table" and section.skipped or {}
  section.skipped[profile] = nil
  ForEachShapeGroup(function(role, parentRole, _, isKept)
    if failReason or DNSGroup.GetRolePath(role) then
      return
    end

    local parent = parentRole and DNSGroup.GetRolePath(parentRole)
    -- Its Suggest was left out
    if parentRole and not parent then
      return
    end

    local path, reason = EnsureGroup(role, parent or "", isKept)
    if path then
      madeRoles[#madeRoles + 1] = role
    elseif reason then
      failReason = reason
    else
      section.skipped[profile] = section.skipped[profile] or {}
      section.skipped[profile][role] = true
    end
  end)

  if failReason then
    return nil, failReason
  end

  return madeRoles
end

--- Queue the kept items' moves into their groups. Gives why it stopped, or nil
local function MoveKeptItems(keptItems)
  for _, entry in ipairs(keptItems) do
    local path = DNSGroup.GetRolePath(entry.role) -- its path now, with the number
    if path then
      local _, reason = FileSystem.Move(entry.itemString, path, entry.link)
      if reason then
        return reason
      end
    end
  end

  return nil
end

--- Queue the moves that take items out of the blank groups. Gives why it stopped, or nil
local function MoveOutStrays(strays)
  for _, strayItem in ipairs(strays) do
    local _, reason = FileSystem.Move(strayItem.itemString, nil)
    if reason then
      return reason
    end
  end

  return nil
end

--[[
  Queue what's missing of the shape for Sync, then number it, put the kept items in and take items out of the blank
  groups. A batch's first change backs up your TSM setup (TSM/Moves.lua). The player's groups are never renamed. Gives
  counts, or nil + why. What was queued before it failed still waits, and Cancel takes it back.
  In the shared groups it's a change like any other, but not while those are still coming in.
]]
---@return table|nil counts, string|nil reason
function DNSGroup.Build()
  local section = GetSection()
  if not section then
    return nil, NOT_LOADED
  end

  local whyShared = Core.SharedGroups.GetWriteRefusal()
  if whyShared then
    return nil, whyShared
  end

  local profile = GetProfileName()
  local candidates = DNSGroup.GetCandidates()
  local madeRoles, whyGroups = AddMissingGroups(section, profile)
  if not madeRoles then
    return nil, whyGroups
  end

  local _, whyNumbers = Core.Order.Apply(Core.Order.PlanOrder())
  if whyNumbers then
    return nil, whyNumbers
  end

  local whyItems = MoveKeptItems(candidates.items)
  if whyItems then
    return nil, whyItems
  end

  local strays = DNSGroup.GetStrays()
  local whyStrays = MoveOutStrays(strays)
  if whyStrays then
    return nil, whyStrays
  end

  if #madeRoles > 0 then
    section.profiles[profile] = "waiting"
    section.made = type(section.made) == "table" and section.made or {}
    section.made[profile] = madeRoles
  end

  candidates.counts.added, candidates.counts.strays = #madeRoles, #strays
  return candidates.counts
end

-- For DNSGroupWrite.lua
DNSGroup.parts = { GetSection = GetSection, GetLastLevel = GetLastLevel }

--- At login

--- Mark a waiting build as built once TSM has all of it, or forget it. Call at login, after the waiting moves load
function DNSGroup.ReconcileBuild()
  local section = GetSection()
  if not section or DNSGroup.GetState() ~= "waiting" then
    return
  end

  local profile = GetProfileName()
  local madeRoles = type(section.made) == "table" and section.made[profile]
  if type(madeRoles) ~= "table" then
    madeRoles = DNSGroup.ROLES
  end

  local isComplete, isSynced = true, true
  for _, role in ipairs(madeRoles) do
    local path = DNSGroup.GetRolePath(role)
    if not path then
      isComplete = false
    elseif not FileSystem.IsSynced(path) then
      isSynced = false
    end
  end

  if not isComplete then
    section.profiles[profile] = nil
  elseif isSynced then
    section.profiles[profile] = "built"
  end
end
