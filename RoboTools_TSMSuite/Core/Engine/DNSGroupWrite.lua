--[[
  The shape written straight into a TSM profile, for RT Setup's Apply. PlanInto works it out and changes nothing, and
  BuildInto writes it. No group of the player's is renamed, renumbered, moved, emptied or given operations. Nothing in
  here prints.
]]

local _, ns = ...
local Core = ns.Core
local TSM, FileSystem = Core.TSM, Core.FileSystem
local DNSGroup = Core.DNSGroup
local parts = DNSGroup.parts

local function Count(map)
  local count = 0
  for _ in pairs(map) do count = count + 1 end
  return count
end

--[[
  Work out what BuildInto would do to a TSM profile, from its saved groups as they are. Changes nothing.
  take: { { role, path, kept } }, the player's groups that get a job
  make: { { role, path, kept } }, the groups to make, the top level first
  clash: { [role] = path }, the player's group that made ours take the (RT) tag
  left: { role }, left out because the player's groups have both names, or its parent was left out
  items: { [item key] = path }, the kept items in your bags that sit in no group
  pathOf: { [role] = path }, every job's group once it's written
]]
---@param profile string the TSM profile
---@return table|nil plan, string|nil why
function DNSGroup.PlanInto(profile)
  local groups, why = TSM.ProfileTable("groups", profile)
  if not groups then
    return nil, why
  end

  local items, whyItems = TSM.ProfileTable("groupItems", profile)
  if not items then
    return nil, whyItems
  end

  local paths = {}
  for path in pairs(groups) do
    if type(path) == "string" and path ~= "" then
      paths[#paths + 1] = path
    end
  end

  table.sort(paths)
  local plan = { take = {}, make = {}, clash = {}, left = {}, items = {}, pathOf = {} }
  local pathOf, ROLE = plan.pathOf, FileSystem.ROLE_ATTR
  -- A group with a job keeps it. Where the shape was never built, an older build or TakeBack gave it, so it has to fit
  local section = parts.Section()
  local built = section ~= nil and section.profiles[profile] ~= nil
  --- Get a saved group's job. A waiting move carries the job to the new path at once, while TSM still has the old one
  local function RoleOf(path)
    local shown = TSM.ShownGroupPath(path, profile)
    return shown and FileSystem.FolderAttr(shown, ROLE, profile) or nil
  end

  for _, path in ipairs(paths) do
    local role = RoleOf(path)
    if
      type(role) == "string"
      and DNSGroup.DefaultName(role)
      and not pathOf[role]
      and (built or DNSGroup.CanTakeJob(path, role, nil, profile, true))
    then
      pathOf[role] = path
    end
  end

  local function PlanLevel(parent, entries)
    local siblings, existing = {}, {}
    for _, path in ipairs(paths) do
      if TSM.ParentGroup(path) == parent then
        siblings[#siblings + 1] = path
        existing[#existing + 1] = { path = path, level = parts.LevelOf(path), role = RoleOf(path) }
      end
    end

    local added = {}
    for _, entry in ipairs(entries) do
      local role = entry.role
      if not pathOf[role] then
        local spot = DNSGroup.Spot(role, siblings, function(path)
          return DNSGroup.CanTakeJob(path, role, nil, profile)
        end, true)

        if spot.take then
          pathOf[role] = spot.take
          plan.take[#plan.take + 1] = { role = role, path = spot.take, kept = entry.kept }
          for _, group in ipairs(existing) do
            if group.path == spot.take then
              group.role = role
            end
          end
        elseif spot.name then
          added[#added + 1] = { name = spot.name, role = role, kept = entry.kept }
        else
          plan.left[#plan.left + 1] = role
        end

        plan.clash[role] = spot.clash
      end
    end

    local levels = Core.Order.FreeLevels(parent == "", existing, added)
    for index, group in ipairs(added) do
      local path = parent == "" and levels[index] or (parent .. TSM.GROUP_SEPARATOR .. levels[index])
      pathOf[group.role] = path
      plan.make[#plan.make + 1] = { role = group.role, path = path, kept = group.kept }
    end
  end

  local top = {}
  for index, entry in ipairs(DNSGroup.SHAPE) do
    top[index] = { role = entry.role, kept = entry.kept }
  end

  PlanLevel("", top)
  for _, entry in ipairs(DNSGroup.SHAPE) do
    if entry.parts then
      local under = {}
      for index, role in ipairs(entry.parts) do
        under[index] = { role = role }
      end

      if pathOf[entry.role] then
        PlanLevel(pathOf[entry.role], under)
      else
        for _, part in ipairs(under) do
          if not pathOf[part.role] then
            plan.left[#plan.left + 1] = part.role
          end
        end
      end
    end
  end

  -- The items go under the key TSM's own Groups page would use
  local isFree = function(itemString)
    return TSM.StoredItemKey(itemString, items) == nil
  end

  for _, entry in ipairs(DNSGroup.Candidates(isFree).items) do
    if pathOf[entry.role] then
      plan.items[TSM.NewItemKey(entry.itemString)] = pathOf[entry.role]
    end
  end

  return plan
end

--[[
  Copy a TSM profile with everything RoboTools saves for its groups, for RT Setup's Keep my TSM groups. Back up first.
  PlanInto then reads the copy just like the original, so what the preview said is what gets written.
]]
---@param from string the TSM profile to copy
---@param to string the new profile's name
---@return boolean ok, string|nil why
function DNSGroup.CopyProfile(from, to)
  local section = parts.Section()
  if not section then
    return false, Core.Config.WHY_NOT_LOADED
  end

  local copied, why = TSM.CopyProfile(from, to)
  if not copied then
    return false, why
  end

  FileSystem.CopyJobs(from, to)
  section.profiles[to] = section.profiles[from] == "built" and "built" or nil
  if type(section.skipped) == "table" then
    section.skipped[to] = type(section.skipped[from]) == "table" and Core.Copy(section.skipped[from]) or nil
  end

  return true
end

--[[
  Write the shape into a TSM profile. The caller asks the player, backs up and cancels the waiting changes first, and
  reloads right after. Gives counts, or nil + why. renamed lists the groups made with the (RT) tag.
]]
---@param profile string the TSM profile
---@return table|nil counts, string|nil why
function DNSGroup.BuildInto(profile)
  local section = parts.Section()
  if not section then
    return nil, Core.Config.WHY_NOT_LOADED
  end

  local plan, why = DNSGroup.PlanInto(profile)
  if not plan then
    return nil, why
  end

  for _, group in ipairs(plan.make) do
    local made, whyNot =
      TSM.CreateGroup(group.path, { profile = profile, blockOperations = group.kept and TSM.OPERATION_KINDS or nil })
    if not made then
      return nil, whyNot
    end
  end

  --[[
    A kept group with no operations sets every kind to none itself, or TSM copies the group above's down at its next
    load and it could sell. One that lists operations is left alone.
  ]]
  local blocked = {}
  for _, entry in ipairs(DNSGroup.SHAPE) do
    local path = entry.kept and plan.pathOf[entry.role]
    if path and TSM.GroupHasOperations(path, profile) == false then
      blocked[#blocked + 1] = path
    end
  end

  local held, whyNotHeld = TSM.SetNoOperations(blocked, profile)
  if not held then
    return nil, whyNotHeld
  end

  -- Saved directly, not queued, since TSM has the groups after the reload
  for role, path in pairs(plan.pathOf) do
    FileSystem.SaveFolderAttr(path, FileSystem.ROLE_ATTR, role, profile)
  end

  local written, whyNot = TSM.WriteGroupData(profile, "groupItems", plan.items, true)
  if not written then
    return nil, whyNot
  end

  section.profiles[profile] = "built"
  local renamed = {}
  for _, group in ipairs(plan.make) do
    if plan.clash[group.role] then
      renamed[#renamed + 1] = group.path
    end
  end

  return {
    groups = #plan.make,
    taken = #plan.take,
    clashes = Count(plan.clash),
    left = #plan.left,
    items = Count(plan.items),
    renamed = renamed,
  }
end
