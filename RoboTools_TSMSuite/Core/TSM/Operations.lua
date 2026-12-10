-- RoboToolsCore, back end: TSM's operations on a group. Two jobs: what a group has (the reads), and making every
-- group's operations match Do Not Sell at each write (TSM.SyncGroupOperations). Like every file in Core/TSM/, it works
-- on TSM's saved data (the keys are in TSM.KEYS). A group's saved operations already include what it takes from the
-- group above (TSM copies them down), so a group "has operations" when any kind lists one.

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM
local Reinherit, ByDepth = TSM.parts.Groups.Reinherit, TSM.parts.Groups.ByDepth

-- The kinds of TSM operations a group can have (TSM's modules that take operations)
TSM.OPERATION_KINDS = { "Auctioning", "Crafting", "Mailing", "Shopping", "Sniper", "Vendoring", "Warehousing" }

-- Whether a group's operations list any operation of any kind
local function HasAnyOperation(operations)
  for _, kind in ipairs(TSM.OPERATION_KINDS) do
    local names = type(operations) == "table" and operations[kind]
    if type(names) == "table" and #names > 0 then return true end
  end
  return false
end

-- Whether a group's operations set this kind for the group itself (override on) and list at least one
local function SetsOwnKind(operations, kind)
  local names = operations[kind]
  return type(names) == "table" and names.override == true and #names > 0
end

-- ============================================================================
-- What a group has
-- ============================================================================

-- A group's saved operations in a profile, or nil + why: TSM's data isn't there, or TSM doesn't have the group (a new
-- one still waiting for the reload)
local function SavedOperations(path, profile)
  local groups, why = TSM.ProfileTable("groups", profile)
  if not groups then return nil, why end
  if type(groups[path]) ~= "table" then return nil, "TSM doesn't have that group yet" end
  return groups[path]
end

-- Whether a group has any operation of any kind (its own or the ones it takes from above). Base Group ("") counts
-- too. false when it has none; nil when TSM doesn't have the group (a new one still waiting for the reload) or its
-- data isn't there (+ why).
---@param path string
---@param profile string|nil the TSM profile (the active one when left out)
---@return boolean|nil hasOperations, string|nil why
function TSM.GroupHasOperations(path, profile)
  local operations, why = SavedOperations(path, profile)
  if not operations then return nil, why end
  return HasAnyOperation(operations)
end

-- Whether a group sets operations of its own, not the ones it takes from the group above: some kind has override on
-- and at least one operation. This is what a player applies in TSM, so it tells those apart from what Do Not Sell
-- leaves behind (every kind override on, no operation). false when it has none; nil when TSM doesn't have the group
-- yet or its data isn't there.
---@param path string
---@param profile string|nil
---@return boolean|nil hasOwnOperations, string|nil why
function TSM.GroupHasOwnOperations(path, profile)
  local operations, why = SavedOperations(path, profile)
  if not operations then return nil, why end
  for _, kind in ipairs(TSM.OPERATION_KINDS) do
    if SetsOwnKind(operations, kind) then return true end
  end
  return false
end

-- Whether a group, or any group inside it, has an operation. false = nothing in that whole branch has any (the state
-- Do Not Sell leaves a group in), so it can sit inside a Do Not Sell group without losing anything. nil when TSM
-- doesn't have the group.
---@param path string
---@param profile string|nil
---@return boolean|nil hasOperations, string|nil why
function TSM.BranchHasOperations(path, profile)
  local groups, why = TSM.ProfileTable("groups", profile)
  if not groups then return nil, why end
  if type(groups[path]) ~= "table" then return nil, "TSM doesn't have that group yet" end
  for groupPath in pairs(groups) do
    if TSM.IsUnder(groupPath, path) and TSM.GroupHasOperations(groupPath, profile) then return true end
  end
  return false
end

-- ============================================================================
-- Making them match Do Not Sell
-- ============================================================================

-- Every group path under `path` in `groups`, and `path` itself
local function Branch(groups, path)
  local paths = {}
  for groupPath in pairs(groups) do
    if TSM.IsUnder(groupPath, path) then paths[#paths + 1] = groupPath end
  end
  return paths
end

-- A group set to not Do Not Sell inside a Do Not Sell group gets operations of its own, because its TSM parent has
-- none to pass down: per kind, the ones it had before (`kept`), else the ones of the nearest group above it that
-- isn't Do Not Sell (Base Group at the top). One whose parent has operations just takes them again (a kind Do Not
-- Sell left set with none goes back to following its parent). given[path] = true marks a group given some.
local function GiveOperations(groups, path, isOff, kept, given)
  local operations, parent = groups[path], TSM.ParentGroup(path)
  if HasAnyOperation(groups[parent]) then
    for _, kind in ipairs(TSM.OPERATION_KINDS) do
      local names = operations[kind]
      if type(names) == "table" and names.override and #names == 0 then operations[kind] = {} end
    end
  else
    local source = parent
    while source ~= "" and isOff(source) do source = TSM.ParentGroup(source) end
    local nearest = type(groups[source]) == "table" and groups[source] or {}
    for _, kind in ipairs(TSM.OPERATION_KINDS) do
      local names = operations[kind]
      if not (type(names) == "table" and #names > 0) then
        local from = type(kept[kind]) == "table" and #kept[kind] > 0 and kept[kind] or nearest[kind]
        local copy = { override = true }
        for _, name in ipairs(type(from) == "table" and from or {}) do copy[#copy + 1] = name end
        operations[kind] = copy
      end
    end
    given[path] = true
  end
  Reinherit(groups, Branch(groups, path))
end

-- Makes TSM's operations match Do Not Sell for every group of a profile (our groups and TSM's are 1:1, so every write
-- leaves them in step). isOff(path) = true for a Do Not Sell group (or one under one): every kind is set for it with
-- no operations (override), so TSM does nothing with its items, and what it had is kept in `stash` first. A group
-- that isn't Do Not Sell any more gets its kept operations back, then the kinds it doesn't set itself take its
-- parent's again. wantsOperations(path) = true for a group set to not Do Not Sell inside a Do Not Sell group: it gets
-- operations of its own (GiveOperations), marked in `given` so Do Not Sell can take them away again.
-- stash = { [group path] = its operations as they were } and given = { [group path] = true } are the caller's to
-- save; entries for groups TSM doesn't have any more go. TSM shows it after a reload. true, or false + why (in plain
-- words)
---@param profile string|nil the TSM profile (the active one when left out)
---@param isOff fun(path: string): boolean
---@param stash table<string, table>
---@param wantsOperations (fun(path: string): boolean)|nil
---@param given table<string, boolean>|nil
---@return boolean ok, string|nil why
function TSM.SyncGroupOperations(profile, isOff, stash, wantsOperations, given)
  local groups, why = TSM.ProfileTable("groups", profile)
  if not groups then return false, why end
  given = given or {}
  local restored, keptBefore = {}, {}
  -- What the player applied in TSM wins: a kind with operations of its own is never taken off. Operations RoboTools
  -- gave a group (`given`) aren't the player's, so they don't count here.
  local function IsPlayersKind(operations, kind, path)
    return not given[path] and SetsOwnKind(operations, kind)
  end
  for path, operations in pairs(groups) do
    if type(path) == "string" and path ~= "" and type(operations) == "table" then
      local hasPlayersKind = false
      for _, kind in ipairs(TSM.OPERATION_KINDS) do
        hasPlayersKind = hasPlayersKind or IsPlayersKind(operations, kind, path)
      end
      if isOff(path) and not hasPlayersKind then
        if stash[path] == nil then stash[path] = Core.Copy(operations) end
        given[path] = nil
        for typeName in pairs(operations) do operations[typeName] = { override = true } end
        for _, typeName in ipairs(TSM.OPERATION_KINDS) do operations[typeName] = { override = true } end
      elseif stash[path] ~= nil then
        keptBefore[path] = stash[path]
        local kept = Core.Copy(stash[path])
        -- (a kind the group sets itself now, whoever gave it, is never written over by what was kept before)
        for _, kind in ipairs(TSM.OPERATION_KINDS) do
          if SetsOwnKind(operations, kind) then kept[kind] = operations[kind] end
        end
        groups[path] = kept
        stash[path] = nil
        restored[#restored + 1] = path
      end
    end
  end
  for path in pairs(stash) do
    if type(groups[path]) ~= "table" then stash[path] = nil end
  end
  for path in pairs(given) do
    if type(groups[path]) ~= "table" then given[path] = nil end
  end
  Reinherit(groups, restored)
  local wanting = {}
  for path, operations in pairs(groups) do
    if wantsOperations and type(path) == "string" and path ~= "" and type(operations) == "table"
      and not isOff(path) and wantsOperations(path) then
      wanting[#wanting + 1] = path
    end
  end
  table.sort(wanting, ByDepth)
  for _, path in ipairs(wanting) do GiveOperations(groups, path, isOff, keptBefore[path] or {}, given) end
  return true
end
