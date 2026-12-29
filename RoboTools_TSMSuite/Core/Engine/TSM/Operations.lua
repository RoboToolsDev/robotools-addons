--[[
  TSM's operations on a group: reading them, writing the Do Not Sell edits, and the operations kept to give back.
  A group's saved operations include what it takes from the group above, since TSM copies them down. A group that lists
  none of any kind is Do Not Sell.
]]

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM
local Reinherit, ByDepth = TSM.parts.Groups.Reinherit, TSM.ByDepth
local Store = TSM.parts.Moves.Store

-- Every TSM module that takes operations
TSM.OPERATION_KINDS = { "Auctioning", "Crafting", "Mailing", "Shopping", "Sniper", "Vendoring", "Warehousing" }
-- Base Group's path in TSM's saved groups
TSM.BASE_GROUP = ""
local STOCK_OPERATION = "#Default" -- what TSM puts on Base Group when it makes it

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
---@return boolean ok, string|nil why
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
local function SetsOwnKind(operations, kind)
  local names = operations[kind]
  return type(names) == "table" and names.override == true and #names > 0
end

--- What a group has

--- Get a group's saved operations, or nil + why. TSM doesn't have a new group until the reload
local function SavedOperations(path, profile)
  local groups, why = TSM.ProfileTable("groups", profile)
  if not groups then
    return nil, why
  end

  if type(groups[path]) ~= "table" then
    return nil, "TSM doesn't have that group yet"
  end

  return groups[path]
end

--- Check whether a group has any operation, its own or from above. Nil + why when TSM can't say
---@param path string
---@param profile string|nil the TSM profile (the active one when left out)
---@return boolean|nil hasOperations, string|nil why
function TSM.GroupHasOperations(path, profile)
  local operations, why = SavedOperations(path, profile)
  if not operations then
    return nil, why
  end
  return HasAnyOperation(operations)
end

--- Check whether a group has operations of its own. An override with an empty list doesn't count: Do Not Sell leaves it
---@param path string
---@param profile string|nil
---@return boolean|nil hasOwnOperations, string|nil why
function TSM.GroupHasOwnOperations(path, profile)
  local operations, why = SavedOperations(path, profile)
  if not operations then
    return nil, why
  end

  for _, kind in ipairs(TSM.OPERATION_KINDS) do
    if SetsOwnKind(operations, kind) then
      return true
    end
  end

  return false
end

--- Check whether a group or any group in it has an operation. Nil + why when TSM can't say
---@param path string
---@param profile string|nil
---@return boolean|nil hasOperations, string|nil why
function TSM.BranchHasOperations(path, profile)
  local groups, why = TSM.ProfileTable("groups", profile)
  if not groups then
    return nil, why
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
local function WillList(groups, path, kind)
  if path == "" then
    return groups[""] and groups[""][kind]
  end

  local saved = TSM.SavedGroupPath(path)
  if not saved then
    return WillList(groups, TSM.ParentGroup(path), kind)
  end

  local names = groups[saved][kind]
  if saved == path or type(names) ~= "table" or names.override then
    return names
  end

  return WillList(groups, TSM.ParentGroup(path), kind)
end

--- Check whether a shown group will have operations after the waiting group changes, without the Do Not Sell edits
---@param path string the group's path as shown now
---@return boolean|nil willHave, string|nil why
function TSM.WillHaveOperations(path)
  local groups, why = TSM.ProfileTable("groups")
  if not groups then
    return nil, why
  end

  for _, kind in ipairs(TSM.OPERATION_KINDS) do
    local names = WillList(groups, path, kind)
    if type(names) == "table" and #names > 0 then
      return true
    end
  end

  return false
end

--- Writing the Do Not Sell edits

--- Check whether a group has operations of its own
local function SetsOwn(operations)
  for _, kind in ipairs(TSM.OPERATION_KINDS) do
    if SetsOwnKind(operations, kind) then
      return true
    end
  end

  return false
end

--- Copy one kind's operation names, without the override flag
local function Names(from)
  local copy = {}
  for _, name in ipairs(type(from) == "table" and from or {}) do
    copy[#copy + 1] = name
  end
  return copy
end

--- Give an off edit's groups their kept operations back. With none kept, its kinds set to none follow the group above
local function GiveBack(groups, paths, stash)
  for _, path in ipairs(paths) do
    local operations = groups[path]
    if HasAnyOperation(stash[path]) then
      local back = Core.Copy(stash[path])
      -- What the group sets itself by now is never written over
      for _, kind in ipairs(TSM.OPERATION_KINDS) do
        if SetsOwnKind(operations, kind) then
          back[kind] = operations[kind]
        end
      end

      groups[path] = back
    else
      for _, kind in ipairs(TSM.OPERATION_KINDS) do
        local names = operations[kind]
        if type(names) ~= "table" or (names.override and #names == 0) then
          operations[kind] = {}
        end
      end
    end

    stash[path] = nil
  end

  Reinherit(groups, paths)
end

--- Give a group its own operations when the one above has none: the kept ones, else its old ones, else from higher up
local function GiveOwn(groups, path, kept, before)
  local source = TSM.ParentGroup(path)
  while source ~= "" and not HasAnyOperation(groups[source]) do
    source = TSM.ParentGroup(source)
  end

  local nearest = type(groups[source]) == "table" and groups[source] or {}
  local operations = groups[path]
  for _, kind in ipairs(TSM.OPERATION_KINDS) do
    local from
    for _, candidate in ipairs({ kept[kind] or false, before[kind] or false, nearest[kind] or false }) do
      if not from and type(candidate) == "table" and #candidate > 0 then
        from = candidate
      end
    end

    local own = Names(from)
    own.override = true
    operations[kind] = own
  end

  return HasAnyOperation(operations)
end

--[[
  Write the Do Not Sell edits into a profile's groups, for TSM to load at the next reload. The nearest edit on a group
  or above it counts, and a group with none stays exactly as it is.
  On takes every operation off the group, the player's own too, after keeping them in `stash`. It takes them off the
  groups in it as well, but stops at one where the player set operations. Ones RoboTools gave (`given`) don't stop it.
  Off gives the kept ones back. With none kept, a kind left at none follows the group above again. If the edited group
  would still have none, it gets its own (GiveOwn).
  edits: { [group path] = true for on, false for off }, by the paths TSM has now
  stash: { [group path] = its operations from before }, changed here, for the caller to save
  given: { [group path] = true } for operations RoboTools gave, changed here, for the caller to save
  notGiven: the groups an off edit found no operations for
]]
---@param profile string|nil the TSM profile (the active one when left out)
---@param edits table<string, boolean>
---@param stash table<string, table>
---@param given table<string, boolean>|nil
---@return boolean ok, string|nil why, string[]|nil notGiven
function TSM.SyncGroupOperations(profile, edits, stash, given)
  local groups, why = TSM.ProfileTable("groups", profile)
  if not groups then
    return false, why
  end

  given = given or {}
  --- Drop what's kept for a group TSM no longer has, like one deleted just before this
  local function DropGone()
    for _, kept in ipairs({ stash, given }) do
      for path in pairs(kept) do
        if type(groups[path]) ~= "table" then
          kept[path] = nil
        end
      end
    end
  end

  if not next(edits) then
    DropGone()
    return true, nil, {}
  end

  local function Cover(path)
    local walk = path
    while walk ~= "" do
      if edits[walk] ~= nil then
        return walk, edits[walk]
      end

      walk = TSM.ParentGroup(walk)
    end
  end

  --- An "on" edit stops at a group with the player's own operations
  local function IsShielded(path, editPath)
    local walk = path
    while walk ~= editPath and walk ~= "" do
      if not given[walk] and type(groups[walk]) == "table" and SetsOwn(groups[walk]) then
        return true
      end

      walk = TSM.ParentGroup(walk)
    end

    return false
  end

  local covered = {} -- [off edit's path] = the groups it covers
  for path, operations in pairs(groups) do
    if type(path) == "string" and path ~= "" and type(operations) == "table" then
      local editPath, on = Cover(path)
      if on == true and not IsShielded(path, editPath) then
        if HasAnyOperation(operations) then
          stash[path] = Core.Copy(operations)
        end

        given[path] = nil
        for typeName in pairs(operations) do
          operations[typeName] = { override = true }
        end

        for _, typeName in ipairs(TSM.OPERATION_KINDS) do
          operations[typeName] = { override = true }
        end
      elseif on == false then
        covered[editPath] = covered[editPath] or {}
        table.insert(covered[editPath], path)
      end
    end
  end

  local offEdits, notGiven = {}, {}
  for editPath in pairs(covered) do offEdits[#offEdits + 1] = editPath end
  table.sort(offEdits, ByDepth)
  for _, editPath in ipairs(offEdits) do
    -- Copied first: GiveBack uses up the stash and changes the group
    local before = Core.Copy(groups[editPath])
    local kept = type(stash[editPath]) == "table" and Core.Copy(stash[editPath]) or {}
    GiveBack(groups, covered[editPath], stash)
    if not HasAnyOperation(groups[editPath]) then
      if not GiveOwn(groups, editPath, kept, before) then
        notGiven[#notGiven + 1] = editPath
      end

      Reinherit(groups, covered[editPath])
    end

    -- With none on the group above, this edit gave them, so an "on" edit above may take them again
    given[editPath] = HasAnyOperation(groups[editPath]) and not HasAnyOperation(groups[TSM.ParentGroup(editPath)])
      or nil
  end

  DropGone()
  table.sort(notGiven)
  return true, nil, notGiven
end

--- Kept operations: dnsStash and dnsGiven, per TSM profile (Moves.lua has their layout)

--- Get what's kept for a profile: the stash and the given marks, each nil when never saved
local function Kept(profile)
  local store = Store()
  profile = profile or TSM.Profile()
  if not (store and profile) then
    return nil, nil
  end

  local stash, given = store.dnsStash[profile], store.dnsGiven[profile]
  return type(stash) == "table" and stash or nil, type(given) == "table" and given or nil
end

--- Check whether RoboTools keeps operations for a group, to give back
---@param path string the group's path as TSM has it
---@param profile string|nil
---@return boolean
function TSM.HasKeptOperations(path, profile)
  local stash = Kept(profile)
  return stash ~= nil and HasAnyOperation(stash[path])
end

--- Check whether turning Do Not Sell off could give a group operations: it has some, some are kept, or one above does
---@param path string|nil the group's path as TSM has it (nil: a group TSM doesn't have yet)
---@param parent string the group above it, as TSM has it
---@param profile string|nil
---@return boolean
function TSM.CanGiveOperations(path, parent, profile)
  local groups = TSM.ProfileTable("groups", profile)
  if not groups then
    return false
  end

  if path and (HasAnyOperation(groups[path]) or TSM.HasKeptOperations(path, profile)) then
    return true
  end

  local walk = parent
  while true do
    if HasAnyOperation(groups[walk]) then
      return true
    end

    if walk == "" then
      return false
    end

    walk = TSM.ParentGroup(walk)
  end
end

--[[
  Clean up what's kept for a profile, against TSM's own groups. Kept operations go when the group is gone or has some
  again, since those are the player's now. A given mark goes when the group is gone or sets none itself.
  When the groups can't be read, nothing is removed.
]]
---@param profile string|nil
function TSM.PruneKept(profile)
  local groups = TSM.ProfileTable("groups", profile)
  if not groups then
    return
  end

  local stash, given = Kept(profile)
  for path in pairs(stash or {}) do
    if type(groups[path]) ~= "table" or HasAnyOperation(groups[path]) then
      stash[path] = nil
    end
  end

  for path in pairs(given or {}) do
    if type(groups[path]) ~= "table" or not SetsOwn(groups[path]) then
      given[path] = nil
    end
  end
end

local KEPT = { "dnsStash", "dnsGiven" }

--- Copy what's kept for a profile's groups
---@param profile string
---@return table
function TSM.KeptForProfile(profile)
  local store, kept = Store(), {}
  for _, name in ipairs(KEPT) do
    local saved = store and store[name][profile]
    if type(saved) == "table" and next(saved) then
      kept[name] = Core.Copy(saved)
    end
  end

  return kept
end

--- Move what's kept to a renamed profile, over anything left under the new name
---@param from string
---@param to string
function TSM.MoveKeptOperations(from, to)
  local store = Store()
  if not store or from == to then
    return
  end

  for _, name in ipairs(KEPT) do
    store[name][to], store[name][from] = store[name][from], nil
  end
end

--- Give a copied profile what's kept for the original, in place of anything a deleted profile left under its name
---@param from string the TSM profile copied
---@param to string its copy
function TSM.CopyKeptOperations(from, to)
  if type(from) ~= "string" or type(to) ~= "string" or from == to then
    return
  end
  TSM.PutKept(to, TSM.KeptForProfile(from))
end

--- Replace all that's kept for a profile with a copy of this, shaped like TSM.KeptForProfile's
---@param profile string
---@param kept table
function TSM.PutKept(profile, kept)
  local store = Store()
  if not store then
    return
  end

  for _, name in ipairs(KEPT) do
    store[name][profile] = type(kept[name]) == "table" and Core.Copy(kept[name]) or nil
  end
end

--[[
  Drop the given mark of every group whose operations differ from `before`, for a restored backup that doesn't have the
  marks. They may be the player's own now, and Do Not Sell above must not take those.
  before: a copy of the profile's groups from before the restore. Call this after it
]]
---@param before table
---@param profile string|nil
function TSM.DropChangedGiven(before, profile)
  local groups, _, given = TSM.ProfileTable("groups", profile), Kept(profile)
  for path in pairs(groups and given or {}) do
    if not Core.Same(groups[path], before[path]) then
      given[path] = nil
    end
  end
end

--- Move what's kept to the new path of a group renamed in TSM, and of the groups in it
---@param from string
---@param to string
---@param profile string|nil
function TSM.CarryKept(from, to, profile)
  local store = Store()
  profile = profile or TSM.Profile()
  if not (store and profile) or type(from) ~= "string" or type(to) ~= "string" or from == to then
    return
  end

  for _, name in ipairs(KEPT) do
    local saved = store[name][profile]
    if type(saved) == "table" then
      local moved = {}
      for path, value in pairs(saved) do
        moved[TSM.MovePath(path, from, to)] = value
      end

      store[name][profile] = moved
    end
  end
end
