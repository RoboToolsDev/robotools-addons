--[[
  The shape written straight into a TSM profile, for RT Setup's Apply. PlanBuild works it out and changes nothing, and
  BuildInto writes it. No group of the player's is renamed, renumbered, moved, emptied or given operations. Nothing in
  here prints.
]]

local _, ns = ...
local Core = ns.Core
local TSM, FileSystem = Core.TSM, Core.FileSystem
local DNSGroup = Core.DNSGroup
local GetSection, GetLastLevel = DNSGroup.parts.GetSection, DNSGroup.parts.GetLastLevel

local function CountEntries(map)
  local count = 0
  for _ in pairs(map) do count = count + 1 end
  return count
end

--- List a profile's saved group paths, sorted
local function ListSavedPaths(groups)
  local paths = {}
  for path in pairs(groups) do
    if type(path) == "string" and path ~= "" then
      paths[#paths + 1] = path
    end
  end

  table.sort(paths)
  return paths
end

--- Get a saved group's job. A waiting move carries the job to the new path at once, while TSM still has the old one
local function GetSavedRole(path, profile)
  local shownPath = TSM.GetShownGroupPath(path, profile)
  if not shownPath then
    return nil
  end

  return FileSystem.GetGroupAttr(shownPath, FileSystem.ROLE_ATTR, profile) or nil
end

--[[
  Let each group that holds a job keep it. Where the shape isn't marked built, the job can be a leftover, so it has
  to fit
]]
local function KeepHeldJobs(plan, savedGroups)
  local section = GetSection()
  local isBuilt = section ~= nil and section.profiles[savedGroups.profile] ~= nil

  for _, path in ipairs(savedGroups.paths) do
    local role = GetSavedRole(path, savedGroups.profile)
    if
      type(role) == "string"
      and DNSGroup.GetDefaultName(role)
      and not plan.pathOf[role]
      and (isBuilt or DNSGroup.CanTakeJob(path, role, nil, savedGroups.profile, true))
    then
      plan.pathOf[role] = path
    end
  end
end

--- Create the plan for one parent's groups: the saved ones, and an empty list for the new ones
local function CreateLevelPlan(savedGroups, parent)
  local levelPlan = { siblings = {}, existingGroups = {}, addedGroups = {} }
  for _, path in ipairs(savedGroups.paths) do
    if TSM.GetParentGroup(path) == parent then
      levelPlan.siblings[#levelPlan.siblings + 1] = path
      levelPlan.existingGroups[#levelPlan.existingGroups + 1] =
        { path = path, level = GetLastLevel(path), role = GetSavedRole(path, savedGroups.profile) }
    end
  end

  return levelPlan
end

--- Plan where one job goes: a group of the player's to take, a new group, or left out
local function PlanRole(plan, profile, levelPlan, entry)
  local role = entry.role
  local spot = DNSGroup.PickSpot(role, levelPlan.siblings, function(path)
    return DNSGroup.CanTakeJob(path, role, nil, profile)
  end, true)

  if spot.takePath then
    plan.pathOf[role] = spot.takePath
    plan.takenGroups[#plan.takenGroups + 1] = { role = role, path = spot.takePath, isKept = entry.isKept }
    for _, group in ipairs(levelPlan.existingGroups) do
      if group.path == spot.takePath then
        group.role = role
      end
    end
  elseif spot.name then
    levelPlan.addedGroups[#levelPlan.addedGroups + 1] = { name = spot.name, role = role, isKept = entry.isKept }
  else
    plan.leftOutRoles[#plan.leftOutRoles + 1] = role
  end

  plan.clashPaths[role] = spot.clashPath
end

--- Give a level's new groups their numbered paths, and add them to the plan
local function AddNewGroups(plan, parent, levelPlan)
  local levelNames = Core.Order.GetFreeLevels(parent == "", levelPlan.existingGroups, levelPlan.addedGroups)
  for index, group in ipairs(levelPlan.addedGroups) do
    local path = parent == "" and levelNames[index] or (parent .. TSM.GROUP_SEPARATOR .. levelNames[index])
    plan.pathOf[group.role] = path
    plan.groupsToCreate[#plan.groupsToCreate + 1] = { role = group.role, path = path, isKept = group.isKept }
  end
end

--- Plan the jobs that go right under one parent. "" is the top level
---@param plan table
---@param savedGroups { profile: string, paths: string[] }
---@param parent string
---@param entries { role: string, isKept: boolean|nil }[]
local function PlanLevel(plan, savedGroups, parent, entries)
  local levelPlan = CreateLevelPlan(savedGroups, parent)
  for _, entry in ipairs(entries) do
    if not plan.pathOf[entry.role] then
      PlanRole(plan, savedGroups.profile, levelPlan, entry)
    end
  end

  AddNewGroups(plan, parent, levelPlan)
end

--- Plan the groups inside a shape group, or leave them out when it has no group itself
local function PlanParts(plan, savedGroups, entry)
  local partEntries = {}
  for index, role in ipairs(entry.parts) do
    partEntries[index] = { role = role }
  end

  if plan.pathOf[entry.role] then
    PlanLevel(plan, savedGroups, plan.pathOf[entry.role], partEntries)
    return
  end

  for _, role in ipairs(entry.parts) do
    if not plan.pathOf[role] then
      plan.leftOutRoles[#plan.leftOutRoles + 1] = role
    end
  end
end

--- Plan which group each kept item in your bags goes into
local function PlanKeptItems(plan, storedItems)
  --- Check whether an item sits in no group, under the key TSM's own Groups page would use
  local function IsFree(itemString)
    return TSM.GetStoredItemKey(itemString, storedItems) == nil
  end

  for _, entry in ipairs(DNSGroup.GetCandidates(IsFree).items) do
    if plan.pathOf[entry.role] then
      plan.items[TSM.GetNewItemKey(entry.itemString)] = plan.pathOf[entry.role]
    end
  end
end

--[[
  Work out what BuildInto would do to a TSM profile, from its saved groups as they are. Changes nothing.
  takenGroups: { { role, path, isKept } }, the player's groups that get a job
  groupsToCreate: { { role, path, isKept } }, the groups to make, the top level first
  clashPaths: { [role] = path }, the player's group that made ours take the (RT) tag
  leftOutRoles: { role }, left out because the player's groups have both names, or its parent was left out
  items: { [item key] = path }, the kept items in your bags that sit in no group
  pathOf: { [role] = path }, every job's group once it's written
]]
---@param profile string the TSM profile
---@return table|nil plan, string|nil reason
function DNSGroup.PlanBuild(profile)
  local groups, reason = TSM.GetProfileTable("groups", profile)
  if not groups then
    return nil, reason
  end

  local items, whyItems = TSM.GetProfileTable("groupItems", profile)
  if not items then
    return nil, whyItems
  end

  local savedGroups = { profile = profile, paths = ListSavedPaths(groups) }
  local plan = { takenGroups = {}, groupsToCreate = {}, clashPaths = {}, leftOutRoles = {}, items = {}, pathOf = {} }
  KeepHeldJobs(plan, savedGroups)

  PlanLevel(plan, savedGroups, "", DNSGroup.SHAPE)
  for _, entry in ipairs(DNSGroup.SHAPE) do
    if entry.parts then
      PlanParts(plan, savedGroups, entry)
    end
  end

  PlanKeptItems(plan, items)
  return plan
end

--[[
  Copy a TSM profile with everything RoboTools saves for its groups, for RT Setup's Keep my TSM groups. Back up first.
  PlanBuild then reads the copy just like the original, so what the preview said is what gets written.
]]
---@param from string the TSM profile to copy
---@param to string the new profile's name
---@return boolean ok, string|nil reason
function DNSGroup.CopyProfile(from, to)
  local section = GetSection()
  if not section then
    return false, Core.Config.WHY_NOT_LOADED
  end

  local isCopied, reason = TSM.CopyProfile(from, to)
  if not isCopied then
    return false, reason
  end

  FileSystem.CopyJobs(from, to)
  section.profiles[to] = section.profiles[from] == "built" and "built" or nil
  if type(section.skipped) == "table" then
    section.skipped[to] = type(section.skipped[from]) == "table" and Core.Copy(section.skipped[from]) or nil
  end

  return true
end

--- Create the plan's new groups. A kept one can't be given operations
local function CreatePlannedGroups(plan, profile)
  for _, group in ipairs(plan.groupsToCreate) do
    local isMade, refusal =
      TSM.CreateGroup(group.path, { profile = profile, blockOperations = group.isKept and TSM.OPERATION_KINDS or nil })
    if not isMade then
      return false, refusal
    end
  end

  return true
end

--[[
  A kept group with no operations sets every kind to none itself, or TSM copies the group above's down at its next
  load and it could sell. One that lists operations is left alone.
]]
local function BlockKeptGroups(plan, profile)
  local blockedPaths = {}
  for _, entry in ipairs(DNSGroup.SHAPE) do
    local path = entry.isKept and plan.pathOf[entry.role]
    if path and TSM.HasOperations(path, profile) == false then
      blockedPaths[#blockedPaths + 1] = path
    end
  end

  return TSM.SetNoOperations(blockedPaths, profile)
end

--- Get what a written plan did, as counts, with the groups made under the (RT) tag
local function CountBuild(plan)
  local renamedPaths = {}
  for _, group in ipairs(plan.groupsToCreate) do
    if plan.clashPaths[group.role] then
      renamedPaths[#renamedPaths + 1] = group.path
    end
  end

  return {
    groups = #plan.groupsToCreate,
    taken = #plan.takenGroups,
    clashes = CountEntries(plan.clashPaths),
    left = #plan.leftOutRoles,
    items = CountEntries(plan.items),
    renamed = renamedPaths,
  }
end

--[[
  Write the shape into a TSM profile. The caller asks the player, backs up and cancels the waiting changes first, and
  reloads right after. Gives counts, or nil + why. renamed lists the groups made with the (RT) tag.
]]
---@param profile string the TSM profile
---@return table|nil counts, string|nil reason
function DNSGroup.BuildInto(profile)
  local section = GetSection()
  if not section then
    return nil, Core.Config.WHY_NOT_LOADED
  end

  local plan, reason = DNSGroup.PlanBuild(profile)
  if not plan then
    return nil, reason
  end

  local isCreated, whyNotCreated = CreatePlannedGroups(plan, profile)
  if not isCreated then
    return nil, whyNotCreated
  end

  local isSet, whyNotSet = BlockKeptGroups(plan, profile)
  if not isSet then
    return nil, whyNotSet
  end

  -- Saved directly, not queued, since TSM has the groups after the reload
  for role, path in pairs(plan.pathOf) do
    FileSystem.SaveGroupAttr(path, FileSystem.ROLE_ATTR, role, profile)
  end

  local isWritten, refusal = TSM.WriteGroupData(profile, "groupItems", plan.items, true)
  if not isWritten then
    return nil, refusal
  end

  section.profiles[profile] = "built"
  return CountBuild(plan)
end
