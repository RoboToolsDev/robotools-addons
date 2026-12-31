--[[
  TSM's operations on a group: reading them, writing the Do Not Sell edits, and the operations kept to give back.
  A group's saved operations include what it takes from the group above, since TSM copies them down. A group that lists
  none of any kind is Do Not Sell.
]]

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM
local InheritOperations, IsHigherGroup = TSM.parts.Groups.InheritOperations, TSM.IsHigherGroup
local GetStore = TSM.parts.Moves.GetStore

-- Every TSM module that takes operations
TSM.OPERATION_KINDS = { "Auctioning", "Crafting", "Mailing", "Shopping", "Sniper", "Vendoring", "Warehousing" }
local STOCK_OPERATION = "#Default" -- what TSM puts on Base Group when it makes it
local KEPT_TABLES = { "dnsStash", "dnsGiven" } -- what's kept per TSM profile, by its name in the batch's table

--[[
  Check whether one kind's list is TSM's own: none, or just "#Default" (even a tuned one). RT Setup may replace that.
  For Base Group only: on any other group, none can mean Do Not Sell.
]]
---@param names table|nil a group's saved list for one kind ({ "Op", override = true })
---@return boolean
function TSM.IsStockOperations(names)
  if type(names) ~= "table" or #names == 0 then
    return true
  end
  return #names == 1 and names[1] == STOCK_OPERATION
end

--[[
  Set groups to no operations of any kind, straight in a profile's saved groups. Override has to be on, or TSM copies
  the group above's back down at its next load. Only for groups that list none already: what they had isn't kept.
  The caller takes a backup before and reloads right after.
]]
---@param paths string[] group paths TSM has in that profile
---@param profile string|nil the TSM profile (the active one when left out)
---@return boolean ok, string|nil reason
function TSM.SetNoOperations(paths, profile)
  local entries = {}
  for _, path in ipairs(paths) do
    local operations = {}
    for _, kind in ipairs(TSM.OPERATION_KINDS) do
      operations[kind] = { override = true }
    end

    entries[path] = operations
  end

  if not next(entries) then
    return true
  end

  return TSM.WriteGroupData(profile, "groups", entries, true)
end

--- Check whether a group lists any operation
local function HasAnyOperation(operations)
  for _, kind in ipairs(TSM.OPERATION_KINDS) do
    local names = type(operations) == "table" and operations[kind]
    if type(names) == "table" and #names > 0 then
      return true
    end
  end

  return false
end

--- Check whether a group lists operations of a kind that are its own, not the group above's
local function DoesSetOwnKind(operations, kind)
  local names = operations[kind]
  return type(names) == "table" and names.override == true and #names > 0
end

--- Check whether a group has operations of its own
local function DoesSetOwnOperations(operations)
  for _, kind in ipairs(TSM.OPERATION_KINDS) do
    if DoesSetOwnKind(operations, kind) then
      return true
    end
  end

  return false
end

--- What a group has

--- Get a group's saved operations, or nil + why. TSM doesn't have a new group until the reload
local function GetSavedOperations(path, profile)
  local groups, reason = TSM.GetProfileTable("groups", profile)
  if not groups then
    return nil, reason
  end

  if type(groups[path]) ~= "table" then
    return nil, "TSM doesn't have that group yet"
  end

  return groups[path]
end

--- Check whether a group has any operation, its own or from above. Nil + why when TSM can't say
---@param path string
---@param profile string|nil the TSM profile (the active one when left out)
---@return boolean|nil hasOperations, string|nil reason
function TSM.HasOperations(path, profile)
  local operations, reason = GetSavedOperations(path, profile)
  if not operations then
    return nil, reason
  end
  return HasAnyOperation(operations)
end

--- Check whether a group has operations of its own. An override with an empty list doesn't count: Do Not Sell leaves it
---@param path string
---@param profile string|nil
---@return boolean|nil hasOwnOperations, string|nil reason
function TSM.HasOwnOperations(path, profile)
  local operations, reason = GetSavedOperations(path, profile)
  if not operations then
    return nil, reason
  end

  return DoesSetOwnOperations(operations)
end

--- Check whether a group or any group in it has an operation. Nil + why when TSM can't say
---@param path string
---@param profile string|nil
---@return boolean|nil hasOperations, string|nil reason
function TSM.DoesBranchHaveOperations(path, profile)
  local groups, reason = TSM.GetProfileTable("groups", profile)
  if not groups then
    return nil, reason
  end

  if type(groups[path]) ~= "table" then
    return nil, "TSM doesn't have that group yet"
  end

  for groupPath, operations in pairs(groups) do
    if TSM.IsUnder(groupPath, path) and HasAnyOperation(operations) then
      return true
    end
  end

  return false
end

--[[
  Get the operations of one kind a shown group will list once the waiting group changes are written, without the Do Not
  Sell edits. A new or moved group takes what it doesn't set itself from its new parent (TSM.CreateGroup,
  TSM.MoveGroup).
]]
local function GetOperationsAfterWrite(groups, path, kind)
  if path == TSM.BASE_GROUP then
    return groups[TSM.BASE_GROUP] and groups[TSM.BASE_GROUP][kind]
  end

  local savedPath = TSM.GetSavedGroupPath(path)
  if not savedPath then
    return GetOperationsAfterWrite(groups, TSM.GetParentGroup(path), kind)
  end

  local names = groups[savedPath][kind]
  if savedPath == path or type(names) ~= "table" or names.override then
    return names
  end

  return GetOperationsAfterWrite(groups, TSM.GetParentGroup(path), kind)
end

--- Check whether a shown group will have operations after the waiting group changes, without the Do Not Sell edits
---@param path string the group's path as shown now
---@return boolean|nil willHave, string|nil reason
function TSM.WillHaveOperations(path)
  local groups, reason = TSM.GetProfileTable("groups")
  if not groups then
    return nil, reason
  end

  for _, kind in ipairs(TSM.OPERATION_KINDS) do
    local names = GetOperationsAfterWrite(groups, path, kind)
    if type(names) == "table" and #names > 0 then
      return true
    end
  end

  return false
end

--- Writing the Do Not Sell edits

--- Copy one kind's operation names, without the override flag
local function CopyNames(names)
  local copy = {}
  for _, name in ipairs(type(names) == "table" and names or {}) do
    copy[#copy + 1] = name
  end
  return copy
end

--- Copy what was kept for a group, but for the kinds it sets itself by now
local function BuildRestoredOperations(operations, keptOperations)
  local restoredOperations = Core.Copy(keptOperations)
  for _, kind in ipairs(TSM.OPERATION_KINDS) do
    if DoesSetOwnKind(operations, kind) then
      restoredOperations[kind] = operations[kind]
    end
  end

  return restoredOperations
end

--- Let a group's kinds that are set to none follow the group above again
local function FollowGroupAbove(operations)
  for _, kind in ipairs(TSM.OPERATION_KINDS) do
    local names = operations[kind]
    if type(names) ~= "table" or (names.override and #names == 0) then
      operations[kind] = {}
    end
  end
end

--- Give an off edit's groups their kept operations back. With none kept, its kinds set to none follow the group above
local function GiveBackOperations(groups, paths, stashedOperations)
  for _, path in ipairs(paths) do
    if HasAnyOperation(stashedOperations[path]) then
      groups[path] = BuildRestoredOperations(groups[path], stashedOperations[path])
    else
      FollowGroupAbove(groups[path])
    end

    stashedOperations[path] = nil
  end

  InheritOperations(groups, paths)
end

--- Find the first list that names an operation
local function FindNamedList(lists)
  for _, names in ipairs(lists) do
    if type(names) == "table" and #names > 0 then
      return names
    end
  end
end

--- Give a group its own operations when the one above has none: the kept ones, else its old ones, else from higher up
local function GiveOwnOperations(groups, path, keptOperations, operationsBefore)
  local sourcePath = TSM.GetParentGroup(path)
  while sourcePath ~= TSM.BASE_GROUP and not HasAnyOperation(groups[sourcePath]) do
    sourcePath = TSM.GetParentGroup(sourcePath)
  end

  local nearestOperations = type(groups[sourcePath]) == "table" and groups[sourcePath] or {}
  local operations = groups[path]
  for _, kind in ipairs(TSM.OPERATION_KINDS) do
    -- false stands in for a missing list, since ipairs stops at the first nil
    local namedList = FindNamedList({
      keptOperations[kind] or false,
      operationsBefore[kind] or false,
      nearestOperations[kind] or false,
    })
    local ownOperations = CopyNames(namedList)
    ownOperations.override = true
    operations[kind] = ownOperations
  end

  return HasAnyOperation(operations)
end

--- Drop what's kept for a group TSM no longer has, like one deleted just before this
local function DropGoneGroups(groups, stashedOperations, givenPaths)
  for _, keptTable in ipairs({ stashedOperations, givenPaths }) do
    for path in pairs(keptTable) do
      if type(groups[path]) ~= "table" then
        keptTable[path] = nil
      end
    end
  end
end

--- Find the nearest edit on a group or above it. Gives the edited path and whether it's on
local function FindCoveringEdit(edits, path)
  local currentPath = path
  while currentPath ~= TSM.BASE_GROUP do
    if edits[currentPath] ~= nil then
      return currentPath, edits[currentPath]
    end

    currentPath = TSM.GetParentGroup(currentPath)
  end
end

--- Check whether the player's own operations keep an "on" edit off a group
local function IsShielded(groups, givenPaths, path, editPath)
  local currentPath = path
  while currentPath ~= editPath and currentPath ~= TSM.BASE_GROUP do
    if
      not givenPaths[currentPath]
      and type(groups[currentPath]) == "table"
      and DoesSetOwnOperations(groups[currentPath])
    then
      return true
    end

    currentPath = TSM.GetParentGroup(currentPath)
  end

  return false
end

--- Take every operation off a group, after keeping them in the stash
local function TakeOffOperations(path, operations, stashedOperations, givenPaths)
  if HasAnyOperation(operations) then
    stashedOperations[path] = Core.Copy(operations)
  end

  givenPaths[path] = nil

  -- Every kind TSM saved here, one that isn't on our list too
  for kind in pairs(operations) do operations[kind] = { override = true } end

  for _, kind in ipairs(TSM.OPERATION_KINDS) do
    operations[kind] = { override = true }
  end
end

--- Take the operations off the groups the "on" edits cover, and list the groups each "off" edit covers
local function ApplyOnEdits(groups, edits, stashedOperations, givenPaths)
  local coveredGroups = {} -- [off edit's path] = the groups it covers
  for path, operations in pairs(groups) do
    if type(path) == "string" and path ~= TSM.BASE_GROUP and type(operations) == "table" then
      local editPath, isOn = FindCoveringEdit(edits, path)
      if isOn == true and not IsShielded(groups, givenPaths, path, editPath) then
        TakeOffOperations(path, operations, stashedOperations, givenPaths)
      elseif isOn == false then
        coveredGroups[editPath] = coveredGroups[editPath] or {}
        table.insert(coveredGroups[editPath], path)
      end
    end
  end

  return coveredGroups
end

--- Write one "off" edit. False when there was no operation to give the edited group
local function ApplyOffEdit(groups, editPath, coveredPaths, stashedOperations)
  -- Copied first: GiveBackOperations uses up the stash and changes the group
  local operationsBefore = Core.Copy(groups[editPath])
  local keptOperations = type(stashedOperations[editPath]) == "table" and Core.Copy(stashedOperations[editPath]) or {}
  GiveBackOperations(groups, coveredPaths, stashedOperations)
  if HasAnyOperation(groups[editPath]) then
    return true
  end

  local isGiven = GiveOwnOperations(groups, editPath, keptOperations, operationsBefore)
  InheritOperations(groups, coveredPaths)
  return isGiven
end

--[[
  Write the Do Not Sell edits into a profile's groups, for TSM to load at the next reload. The nearest edit on a group
  or above it counts, and a group with none stays exactly as it is.
  On takes every operation off the group, the player's own too, after keeping them in `stashedOperations`. It takes them
  off the groups in it as well, but stops at one where the player set operations. Ones RoboTools gave (`givenPaths`)
  don't stop it. Off gives the kept ones back. With none kept, a kind left at none follows the group above again. If the
  edited group would still have none, it gets its own (GiveOwnOperations).
  edits: { [group path] = true for on, false for off }, by the paths TSM has now
  stashedOperations: { [group path] = its operations from before }, changed here, for the caller to save
  givenPaths: { [group path] = true } for operations RoboTools gave, changed here, for the caller to save
  pathsNotGiven: the groups an off edit found no operations for
]]
---@param profile string|nil the TSM profile (the active one when left out)
---@param edits table<string, boolean>
---@param stashedOperations table<string, table>
---@param givenPaths table<string, boolean>|nil
---@return boolean ok, string|nil reason, string[]|nil pathsNotGiven
function TSM.ApplyDNSEdits(profile, edits, stashedOperations, givenPaths)
  local groups, reason = TSM.GetProfileTable("groups", profile)
  if not groups then
    return false, reason
  end

  givenPaths = givenPaths or {}
  if not next(edits) then
    DropGoneGroups(groups, stashedOperations, givenPaths)
    return true, nil, {}
  end

  local coveredGroups = ApplyOnEdits(groups, edits, stashedOperations, givenPaths)
  local offEdits, pathsNotGiven = {}, {}
  for editPath in pairs(coveredGroups) do offEdits[#offEdits + 1] = editPath end
  table.sort(offEdits, IsHigherGroup)

  for _, editPath in ipairs(offEdits) do
    if not ApplyOffEdit(groups, editPath, coveredGroups[editPath], stashedOperations) then
      pathsNotGiven[#pathsNotGiven + 1] = editPath
    end

    -- With none on the group above, this edit gave them, so an "on" edit above may take them again
    local isGiven = HasAnyOperation(groups[editPath]) and not HasAnyOperation(groups[TSM.GetParentGroup(editPath)])
    givenPaths[editPath] = isGiven or nil
  end

  DropGoneGroups(groups, stashedOperations, givenPaths)
  table.sort(pathsNotGiven)
  return true, nil, pathsNotGiven
end

--- Kept operations: dnsStash and dnsGiven, per TSM profile (Moves.lua has their layout)

--- Get what's kept for a profile: the stash and the given marks, each nil when never saved
local function GetKeptOperations(profile)
  local store = GetStore()
  profile = profile or TSM.GetProfile()
  if not (store and profile) then
    return nil, nil
  end

  local stashedOperations, givenPaths = store.dnsStash[profile], store.dnsGiven[profile]
  return type(stashedOperations) == "table" and stashedOperations or nil,
    type(givenPaths) == "table" and givenPaths or nil
end

--- Find the operations RoboTools keeps for a group, as TSM saves them, or nil
---@param path string the group's path as TSM has it
---@param profile string|nil
---@return table|nil
function TSM.FindKeptOperations(path, profile)
  local stashedOperations = GetKeptOperations(profile)
  return stashedOperations and stashedOperations[path]
end

--- Check whether RoboTools keeps operations for a group, to give back
---@param path string the group's path as TSM has it
---@param profile string|nil
---@return boolean
function TSM.HasKeptOperations(path, profile)
  local stashedOperations = GetKeptOperations(profile)
  return stashedOperations ~= nil and HasAnyOperation(stashedOperations[path])
end

--- Check whether turning Do Not Sell off could give a group operations: it has some, some are kept, or one above does
---@param path string|nil the group's path as TSM has it (nil: a group TSM doesn't have yet)
---@param parent string the group above it, as TSM has it
---@param profile string|nil
---@return boolean
function TSM.CanGiveOperations(path, parent, profile)
  local groups = TSM.GetProfileTable("groups", profile)
  if not groups then
    return false
  end

  if path and (HasAnyOperation(groups[path]) or TSM.HasKeptOperations(path, profile)) then
    return true
  end

  local currentPath = parent
  while true do
    if HasAnyOperation(groups[currentPath]) then
      return true
    end

    if currentPath == TSM.BASE_GROUP then
      return false
    end

    currentPath = TSM.GetParentGroup(currentPath)
  end
end

--[[
  Clean up what's kept for a profile, against TSM's own groups. Kept operations go when the group is gone or has some
  again, since those are the player's now. A given mark goes when the group is gone or sets none itself.
  When the groups can't be read, nothing is removed.
]]
---@param profile string|nil
function TSM.PruneKeptOperations(profile)
  local groups = TSM.GetProfileTable("groups", profile)
  if not groups then
    return
  end

  local stashedOperations, givenPaths = GetKeptOperations(profile)
  for path in pairs(stashedOperations or {}) do
    if type(groups[path]) ~= "table" or HasAnyOperation(groups[path]) then
      stashedOperations[path] = nil
    end
  end

  for path in pairs(givenPaths or {}) do
    if type(groups[path]) ~= "table" or not DoesSetOwnOperations(groups[path]) then
      givenPaths[path] = nil
    end
  end
end

--- Copy what's kept for a profile's groups
---@param profile string
---@return table
function TSM.CopyKeptOperationsForProfile(profile)
  local store, keptTables = GetStore(), {}
  for _, name in ipairs(KEPT_TABLES) do
    local saved = store and store[name][profile]
    if type(saved) == "table" and next(saved) then
      keptTables[name] = Core.Copy(saved)
    end
  end

  return keptTables
end

--- Move what's kept to a renamed profile, over anything left under the new name
---@param from string
---@param to string
function TSM.MoveKeptOperations(from, to)
  local store = GetStore()
  if not store or from == to then
    return
  end

  for _, name in ipairs(KEPT_TABLES) do
    store[name][to], store[name][from] = store[name][from], nil
  end
end

--- Replace all that's kept for a profile with a copy of this, shaped like TSM.CopyKeptOperationsForProfile's
---@param profile string
---@param keptTables table
function TSM.PutKeptOperations(profile, keptTables)
  local store = GetStore()
  if not store then
    return
  end

  for _, name in ipairs(KEPT_TABLES) do
    store[name][profile] = type(keptTables[name]) == "table" and Core.Copy(keptTables[name]) or nil
  end
end

--- Give a copied profile what's kept for the original, in place of anything a deleted profile left under its name
---@param from string the TSM profile copied
---@param to string its copy
function TSM.CopyKeptOperations(from, to)
  if type(from) ~= "string" or type(to) ~= "string" or from == to then
    return
  end
  TSM.PutKeptOperations(to, TSM.CopyKeptOperationsForProfile(from))
end

--[[
  Drop the given mark of every group whose operations differ from `before`, for a restored backup that doesn't have the
  marks. They may be the player's own now, and Do Not Sell above must not take those.
  before: a copy of the profile's groups from before the restore. Call this after it.
]]
---@param before table
---@param profile string|nil
function TSM.DropChangedGivenMarks(before, profile)
  local groups = TSM.GetProfileTable("groups", profile)
  local _, givenPaths = GetKeptOperations(profile)
  for path in pairs(groups and givenPaths or {}) do
    if not Core.IsSame(groups[path], before[path]) then
      givenPaths[path] = nil
    end
  end
end

--- Move what's kept to the new path of a renamed or moved group, and of the groups in it
---@param from string
---@param to string
---@param profile string|nil
function TSM.CarryKeptOperations(from, to, profile)
  local store = GetStore()
  profile = profile or TSM.GetProfile()
  if not (store and profile) or type(from) ~= "string" or type(to) ~= "string" or from == to then
    return
  end

  for _, name in ipairs(KEPT_TABLES) do
    local saved = store[name][profile]
    if type(saved) == "table" then
      local movedPaths = {}
      for path, value in pairs(saved) do
        movedPaths[TSM.GetPathAfterMove(path, from, to)] = value
      end

      store[name][profile] = movedPaths
    end
  end
end
