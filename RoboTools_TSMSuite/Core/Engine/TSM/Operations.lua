-- RoboToolsCore, back end: TSM's operations on a group. Three jobs: what a group has (the reads), writing the
-- waiting Do Not Sell edits (TSM.SyncGroupOperations), and looking after the operations RoboTools keeps for a group
-- it took them off. All work on TSM's saved data (the keys are in TSM.KEYS). A group's saved operations already
-- include what it takes from the group above (TSM copies them down), so a group "has operations" when any kind
-- lists one. A group that lists none is Do Not Sell: that is the one thing RoboTools reads for it.

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM
local Reinherit, ByDepth = TSM.parts.Groups.Reinherit, TSM.ByDepth
local Store = TSM.parts.Moves.Store

-- The kinds of TSM operations a group can have (TSM's modules that take operations)
TSM.OPERATION_KINDS = { "Auctioning", "Crafting", "Mailing", "Shopping", "Sniper", "Vendoring", "Warehousing" }
-- Base Group's path in TSM's saved groups (TSM calls it the root group)
TSM.BASE_GROUP = ""
local STOCK_OPERATION = "#Default" -- the operation TSM puts on Base Group when it makes it (its DEFAULT_OPERATION_NAME)

-- Whether a group's list of one kind's operations is what TSM leaves there itself: none, or just its stock "#Default"
-- (by name: a player who tuned #Default still counts as stock). RT Setup's Add puts RoboTools' Auctioning on Base
-- Group only then.
---@param names table|nil a group's saved list for one kind ({ "Op", override = true })
---@return boolean
function TSM.IsStockOperations(names)
  if type(names) ~= "table" or #names == 0 then
    return true
  end
  return #names == 1 and names[1] == STOCK_OPERATION
end

-- Sets every kind of each group to its own list with none (override on, empty), writing straight into a profile's
-- saved groups: what Do Not Sell leaves, and what keeps a group that lists none from taking what the group above has
-- at TSM's next load (TSM copies a kind down to every group that doesn't set it itself). Who asks: RT Setup's Apply
-- (the shape's kept-item groups it takes; Add's hold on the player's groups that list none), after its
-- backup, with the reload right after. true, or false + why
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

--- Whether a group's operations list any operation of any kind
local function HasAnyOperation(operations)
  for _, kind in ipairs(TSM.OPERATION_KINDS) do
    local names = type(operations) == "table" and operations[kind]
    if type(names) == "table" and #names > 0 then
      return true
    end
  end

  return false
end

--- Whether a group's operations set this kind for the group itself (override on) and list at least one
local function SetsOwnKind(operations, kind)
  local names = operations[kind]
  return type(names) == "table" and names.override == true and #names > 0
end

--- What a group has

-- A group's saved operations in a profile, or nil + why: TSM's data isn't there, or TSM doesn't have the group (a new
-- one still waiting for the reload)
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

-- Whether a group has any operation of any kind (its own or the ones it takes from above). Base Group ("") counts
-- too. false when it has none; nil when TSM doesn't have the group (a new one still waiting for the reload) or its
-- data isn't there (+ why).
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

-- Whether a group sets operations of its own, not the ones it takes from the group above: some kind has override on
-- and at least one operation. This is what a player applies in TSM, so it tells those apart from what Do Not Sell
-- leaves behind (every kind override on, no operation). false when it has none; nil when TSM doesn't have the group
-- yet or its data isn't there.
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

-- Whether a group, or any group inside it, has an operation. false = nothing in that whole branch has any (the state
-- Do Not Sell leaves a group in), so it can sit inside a Do Not Sell group without losing anything. nil when TSM
-- doesn't have the group.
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

-- The operation names of one kind the group shown at `path` will list once the waiting group changes are written
-- (the Do Not Sell edits aside). A group TSM has under that very path: what TSM lists. One a waiting rename or move
-- gave another path: the kinds it sets itself stay, the others are taken from the group above it again at the write
-- (TSM.MoveGroup), so that group answers for them. A group waiting to be made will list what the group above does
-- (TSM.CreateGroup). nil for a kind it doesn't list.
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

-- Whether the group shown at `path` will list any operation once the waiting group changes are written, the Do Not
-- Sell edits aside (those are the file system's to lay over this): for a group nothing waits on, what TSM lists now.
-- false = none of any kind, which is Do Not Sell. nil + why when TSM's data isn't there.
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

--- Whether a group's operations set any kind for the group itself
local function SetsOwn(operations)
  for _, kind in ipairs(TSM.OPERATION_KINDS) do
    if SetsOwnKind(operations, kind) then
      return true
    end
  end

  return false
end

--- A copy of one kind's operation names (no override flag)
local function Names(from)
  local copy = {}
  for _, name in ipairs(type(from) == "table" and from or {}) do
    copy[#copy + 1] = name
  end
  return copy
end

-- An off edit's groups get back what was kept for them (`stash`, used up here); one with nothing kept has its kinds
-- left set with none follow the group above again. Then each takes its parent's for the kinds it doesn't set.
local function GiveBack(groups, paths, stash)
  for _, path in ipairs(paths) do
    local operations = groups[path]
    if HasAnyOperation(stash[path]) then
      local back = Core.Copy(stash[path])
      -- (a kind the group sets itself now is never written over by what was kept before)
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

-- The group above passes nothing down, so the group an off edit was made on gets operations of its own: per kind what
-- was kept for it, else what it listed before the write, else those of the nearest group above that has any (Base
-- Group at the top). Returns whether it has any now.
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

-- Writes the waiting Do Not Sell edits into a profile's groups. edits = { [group path] = true (on) or false (off) },
-- under the paths TSM has by now. The nearest edit on a group or above it is the one that covers it.
-- On: the edited group loses every operation, the ones the player set on it in TSM included. A group under it loses
--   them too, unless it (or a group between) sets a kind itself that is the player's: that one and what is under it
--   stay as they are. Operations RoboTools gave a group (`given`) aren't the player's. What a group had is kept in
--   `stash` first.
-- Off: every group the edit covers gets its kept operations back; a kind left set with none follows the parent
--   again. The edited group has to end up with operations: where the group above has none to pass down, it gets its
--   own (GiveOwn). One that has operations under a group that lists none is marked in `given`.
-- A profile with no edit keeps every group's operations exactly as they are.
-- stash = { [group path] = its operations as they were } and given = { [group path] = true } are the caller's to
-- save; what they hold for a group TSM has no more goes. TSM shows it after a reload. Returns true (+ nil + the
-- groups an off edit found nothing to give), or false + why (in plain words).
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
  -- (what is kept for a group TSM doesn't have any more goes at every write: a delete written just before this)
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

  -- (the player's own operations on a group under an "on" edit, or on one between: the edit stops there)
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
    local before = Core.Copy(groups[editPath]) -- (what the edited group lists now)
    local kept = type(stash[editPath]) == "table" and Core.Copy(stash[editPath]) or {}
    GiveBack(groups, covered[editPath], stash)
    if not HasAnyOperation(groups[editPath]) then
      if not GiveOwn(groups, editPath, kept, before) then
        notGiven[#notGiven + 1] = editPath
      end

      Reinherit(groups, covered[editPath])
    end

    -- (operations it has while the group above lists none are there by this edit, not the player's hand in TSM: an
    -- "on" edit above takes them again)
    given[editPath] = HasAnyOperation(groups[editPath]) and not HasAnyOperation(groups[TSM.ParentGroup(editPath)])
      or nil
  end

  DropGone()
  table.sort(notGiven)
  return true, nil, notGiven
end

--- Kept operations (global.moves.dnsStash and dnsGiven, per TSM profile; Core/Engine/TSM/Moves.lua says what they hold)

--- A profile's kept operations and the groups RoboTools gave operations, or nil for each one never saved
local function Kept(profile)
  local store = Store()
  profile = profile or TSM.Profile()
  if not (store and profile) then
    return nil, nil
  end

  local stash, given = store.dnsStash[profile], store.dnsGiven[profile]
  return type(stash) == "table" and stash or nil, type(given) == "table" and given or nil
end

-- Whether RoboTools keeps operations for a group (it took them off for Do Not Sell): an off edit gives those back
---@param path string the group's path as TSM has it
---@param profile string|nil
---@return boolean
function TSM.HasKeptOperations(path, profile)
  local stash = Kept(profile)
  return stash ~= nil and HasAnyOperation(stash[path])
end

-- Whether a group could be given operations by an off edit: it lists some now, RoboTools keeps some for it, or a
-- group above it (Base Group included) lists some. false = a TSM with nothing to give it.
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

-- A check point's cleanup of what RoboTools keeps for a profile's groups, read against TSM's own table (never the
-- waiting changes laid over it): the kept operations of a group TSM no longer has go, and so do those of a group TSM
-- lists operations for again (the player gave it some: theirs now, nothing is merged back later). A group marked as
-- given operations that is gone, or sets none itself any more, loses the mark. Nothing is removed when the profile's
-- groups can't be read.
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

local KEPT = { "dnsStash", "dnsGiven" } -- (the two, by their saved names)

-- What RoboTools keeps for a profile's groups, as a copy: { dnsStash, dnsGiven }, each left out when there is none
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

-- A profile renamed in TSM keeps what RoboTools kept for its groups, over anything left under the new name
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

-- A profile's copy (TSM.CopyProfile, or one the player made in TSM) gets a copy of what RoboTools keeps for the
-- profile's groups, so a Do Not Sell group there gets its operations back the same way in both. Exactly that: what a
-- deleted profile left under the copy's name goes.
---@param from string the TSM profile copied
---@param to string its copy
function TSM.CopyKeptOperations(from, to)
  if type(from) ~= "string" or type(to) ~= "string" or from == to then
    return
  end
  TSM.PutKept(to, TSM.KeptForProfile(from))
end

-- A profile gets a copy of this (TSM.KeptForProfile's shape), in place of all that is kept for its groups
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

-- After TSM's groups were put back from a backup that says nothing of the marks (one from an older version): a group
-- whose operations differ from `before` (a copy of the profile's groups) loses its "RoboTools gave it these" mark. They
-- may be the player's own now, and a Do Not Sell on a group above must not take those.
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

-- A group renamed in TSM keeps what RoboTools kept for it, and the groups in it theirs (the sync matched the old
-- path to the new)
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
