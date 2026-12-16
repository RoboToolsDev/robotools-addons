-- RoboToolsCore, back end: the shape written straight into a TSM profile (RT Setup's Apply), split off
-- Core/DNSGroup.lua by job. One strict rule for any profile, the player's own included: nothing of theirs is renamed,
-- renumbered, moved, given operations or emptied. A group of the shape already in that profile is used; a numbered
-- group with a shape name in the shape's place is taken when it can take the job (DNSGroup.CanTakeJob); a group of
-- the player's with that name that can't makes ours take the (RT) tag beside it (DNSGroup.Spot); ours are numbered
-- where the player's numbered groups leave room (Order.FreeLevels), in the order the setup picked when it picked one
-- (DNSGroup.SetSetupOrder). PlanInto works it out and changes nothing (the setup's preview and report read it);
-- BuildInto writes it. Nothing in here prints.

local _, ns = ...
local Core = ns.Core
local TSM, FileSystem = Core.TSM, Core.FileSystem
local DNSGroup = Core.DNSGroup
local parts = DNSGroup.parts

-- The top level's order picked in the setup (RT Bags' step, for a new player), as Order.RanksFor's ranks, or nil for
-- the default one. Held in memory while the setup is open (the step hands it over as it changes, so the setup's
-- preview reads it as well as Set up's Apply; the setup closing drops it): nothing saved.
local setupRanks

-- Sets the order the shape's top-level groups are made in by the next write (DNSGroup.PlanInto / BuildInto): the
-- jobs in the player's order ("equipment", "suggest", ...: each top-level job once), or nil for the default. Returns
-- whether the order was taken.
---@param roles string[]|nil
---@return boolean
function DNSGroup.SetSetupOrder(roles)
  if roles == nil then
    setupRanks = nil
    return true
  end
  local ranks = Core.Order.RanksFor(roles)
  if not ranks then return false end
  setupRanks = ranks
  return true
end

-- Whether a setup can pick the order of the shape's top-level groups: the TSM profile in use holds none of them yet,
-- so a write would make every one (on a reinstall the groups are there and their numbers are the order, so an order
-- picked in the setup would move nothing, so the step shows no grips then). True when TSM's groups
-- aren't loaded (nothing there to keep an order).
---@return boolean
function DNSGroup.CanPickOrder()
  local plan = DNSGroup.PlanInto(TSM.ProfileName())
  if not plan then return true end
  local made = 0
  for _, group in ipairs(plan.make) do
    if TSM.ParentGroup(group.path) == "" then made = made + 1 end
  end
  return made == #DNSGroup.SHAPE
end

local function Count(map)
  local count = 0
  for _ in pairs(map) do count = count + 1 end
  return count
end

-- What writing the shape into that TSM profile would do, read from its saved groups and items as they are (the setup
-- cancels what waits first): { take = { { role, path } } (a group of the player's that takes a job), make = { { role,
-- path, kept } } (groups to make, top level first, each with its number when one is free), clash = { [role] = the
-- player's group whose name made ours take the (RT) tag }, left = { role } (both of its names are the player's, or
-- the group it goes in is left out), items = { [item string] = path } (the kept items in your bags that sit in no
-- group there, into Equipment, Quest and Keys), pathOf = { [role] = path } (every job's group once written) }, or
-- nil + why. Changes nothing.
---@param profile string the TSM profile
---@return table|nil plan, string|nil why
function DNSGroup.PlanInto(profile)
  local groups, why = TSM.ProfileTable("groups", profile)
  if not groups then return nil, why end
  local items, whyItems = TSM.ProfileTable("groupItems", profile)
  if not items then return nil, whyItems end
  local paths = {}
  for path in pairs(groups) do
    if type(path) == "string" and path ~= "" then paths[#paths + 1] = path end
  end
  table.sort(paths)
  local plan = { take = {}, make = {}, clash = {}, left = {}, items = {}, pathOf = {} }
  local pathOf, ROLE = plan.pathOf, FileSystem.ROLE_ATTR
  -- (a group there that already holds a job of the shape in that profile keeps it, wherever the player put it: a
  -- rerun. In a profile the shape was never built in, a job there came from the take-back or the hand-out of an
  -- earlier build's jobs: the group must still fit the job, or it is the player's)
  local section = parts.Section()
  local built = section ~= nil and section.profiles[profile] ~= nil
  for _, path in ipairs(paths) do
    local role = FileSystem.FolderAttr(path, ROLE, profile)
    if type(role) == "string" and DNSGroup.DefaultName(role) and not pathOf[role]
      and (built or DNSGroup.CanTakeJob(path, role, nil, profile, true)) then
      pathOf[role] = path
    end
  end
  local function PlanLevel(parent, entries)
    local siblings, existing = {}, {}
    for _, path in ipairs(paths) do
      if TSM.ParentGroup(path) == parent then
        siblings[#siblings + 1] = path
        existing[#existing + 1] = { path = path, level = parts.LevelOf(path),
          role = FileSystem.FolderAttr(path, ROLE, profile) }
      end
    end
    local added = {}
    for _, entry in ipairs(entries) do
      local role = entry.role
      if not pathOf[role] then
        local spot = DNSGroup.Spot(role, siblings,
          function(path) return DNSGroup.CanTakeJob(path, role, nil, profile) end, true)
        if spot.take then
          pathOf[role] = spot.take
          plan.take[#plan.take + 1] = { role = role, path = spot.take, kept = entry.kept }
          for _, group in ipairs(existing) do
            if group.path == spot.take then group.role = role end
          end
        elseif spot.name then
          added[#added + 1] = { name = spot.name, role = role, kept = entry.kept }
        else
          plan.left[#plan.left + 1] = role
        end
        plan.clash[role] = spot.clash
      end
    end
    local levels = Core.Order.FreeLevels(parent == "", existing, added, parent == "" and setupRanks or nil)
    for index, group in ipairs(added) do
      local path = parent == "" and levels[index] or (parent .. TSM.GROUP_SEPARATOR .. levels[index])
      pathOf[group.role] = path
      plan.make[#plan.make + 1] = { role = group.role, path = path, kept = group.kept }
    end
  end
  local top = {}
  for index, entry in ipairs(DNSGroup.SHAPE) do top[index] = { role = entry.role, kept = entry.kept } end
  PlanLevel("", top)
  for _, entry in ipairs(DNSGroup.SHAPE) do
    if entry.parts then
      local under = {}
      for index, role in ipairs(entry.parts) do under[index] = { role = role } end
      if pathOf[entry.role] then
        PlanLevel(pathOf[entry.role], under)
      else
        for _, part in ipairs(under) do
          if not pathOf[part.role] then plan.left[#plan.left + 1] = part.role end
        end
      end
    end
  end
  local isFree = function(itemString) return TSM.StoredItemKey(itemString, items) == nil end
  for _, entry in ipairs(DNSGroup.Candidates(isFree).items) do
    if pathOf[entry.role] then plan.items[entry.itemString] = pathOf[entry.role] end
  end
  return plan
end

-- Writes the shape straight into a TSM profile (RT Setup's Apply: the player's OK and a backup come first, every
-- waiting change is cancelled first, and it reloads right after, the way its Restore writes into the profile in use),
-- as DNSGroup.PlanInto works it out. Kept-item groups are made with no operations (Do Not Sell); blank ones take the
-- group above's, like any new group. Returns { groups = made, taken, clashes, left, items = moved, renamed = { the
-- full path of each group made with the (RT) tag beside a group of the player's } }, or nil + why.
---@param profile string the TSM profile
---@return table|nil counts, string|nil why
function DNSGroup.BuildInto(profile)
  local section = parts.Section()
  if not section then return nil, Core.Config.WHY_NOT_LOADED end
  local plan, why = DNSGroup.PlanInto(profile)
  if not plan then return nil, why end
  for _, group in ipairs(plan.make) do
    local made, whyNot = TSM.CreateGroup(group.path, { profile = profile,
      blockOperations = group.kept and TSM.OPERATION_KINDS or nil })
    if not made then return nil, whyNot end
  end
  -- (a kept-item group that lists no operation now, one of the player's that takes the job or one already holding it
  -- (Sync's repair makes it under a Base Group with none), still has a kind it doesn't set itself copied down from the
  -- group above at TSM's next load, and the setup may have just given Base Group one: it sets every kind itself, with
  -- none, as a group made for the job does, so it stays Do Not Sell. One that lists operations is left as it is)
  local blocked = {}
  for _, entry in ipairs(DNSGroup.SHAPE) do
    local path = entry.kept and plan.pathOf[entry.role]
    if path and TSM.GroupHasOperations(path, profile) == false then blocked[#blocked + 1] = path end
  end
  local held, whyNotHeld = TSM.SetNoOperations(blocked, profile)
  if not held then return nil, whyNotHeld end
  -- (saved as it is: the group is in TSM after the reload, so there is nothing to check or queue. A kept one is Do
  -- Not Sell by what was just written: it lists no operation)
  for role, path in pairs(plan.pathOf) do FileSystem.SaveFolderAttr(path, FileSystem.ROLE_ATTR, role, profile) end
  local written, whyNot = TSM.WriteGroupData(profile, "groupItems", plan.items, true)
  if not written then return nil, whyNot end
  section.profiles[profile] = "built"
  local renamed = {}
  for _, group in ipairs(plan.make) do
    if plan.clash[group.role] then renamed[#renamed + 1] = group.path end
  end
  return { groups = #plan.make, taken = #plan.take, clashes = Count(plan.clash), left = #plan.left,
    items = Count(plan.items), renamed = renamed }
end
