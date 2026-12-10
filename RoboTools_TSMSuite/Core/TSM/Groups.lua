-- RoboToolsCore, back end: TSM's groups, the second half of Core/TSM.lua (the group items table, the moves
-- waiting for a reload, making, moving and reading groups). Like TSM.lua, it's where TSM's saved data is read
-- and written; nothing else in the Suite does that.

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM
local Call = TSM.parts.Call

TSM.GROUP_SEPARATOR = "`" -- what TSM puts between the levels of a group path (typed here only)

-- Whether `path` is the group `group` or one inside it
---@param path string|nil
---@param group string
---@return boolean
function TSM.IsUnder(path, group)
  return type(path) == "string" and (path == group or path:sub(1, #group + 1) == group .. TSM.GROUP_SEPARATOR)
end
local IsUnder = TSM.IsUnder

-- Group moves TSM hasn't loaded yet (RT Group Picker's, waiting for a reload): { [the item's key in TSM's items
-- table] = group path, or false for "out of its group" }. Inside the Suite they count right away, so the bags,
-- the tooltip and the mailbox show an item in its new group the moment it's moved.
local waitingGroups = {}
local groupListeners = {} -- called after the waiting moves change

-- The TSM profile the waiting changes were made in (Core/TSM/Moves.lua hands it over; nil = none waiting). They
-- are shown only while TSM is on that profile: another profile's groups are not the ones that were changed.
local waitingProfile

-- Hands over the profile the waiting changes belong to (nil when none wait)
---@param profile string|nil
function TSM.SetWaitingProfile(profile)
  waitingProfile = profile
end

-- Whether the waiting changes apply right now (none waiting, or TSM is on the profile they were made in)
local function OverlayOn()
  return waitingProfile == nil or waitingProfile == TSM.Profile()
end

-- Hands over the waiting moves (all of them, each time they change), then tells whoever asked to hear
---@param moves table<string, string|false>
function TSM.SetWaitingGroups(moves)
  waitingGroups = {}
  for key, path in pairs(moves) do waitingGroups[key] = path or false end
  for _, listener in ipairs(groupListeners) do listener() end
end

-- The group move waiting for an item (RT Group Picker's, until TSM reloads): its path, false for "out of its
-- group", or nil when none is waiting. A read only; the dev tooltip shows it for a bag item.
---@param itemString string
---@return string|false|nil
function TSM.WaitingGroup(itemString)
  if not OverlayOn() then return nil end
  return waitingGroups[itemString]
end

-- fn() runs whenever an item's group changed inside the Suite (a waiting move made or cancelled)
---@param fn fun()
function TSM.OnItemGroupChanged(fn)
  groupListeners[#groupListeners + 1] = fn
end

-- Group moves TSM hasn't loaded yet (a group dragged into another in the RT Group Picker's sidebar, renamed or
-- deleted), oldest first: { { from = "Sell", to = "DNS`Sell" }, { from = "Old", to = false }, ... } (to = false: the
-- group is deleted). TSM still has the old paths until it reloads; inside the Suite every path TSM gives is shown
-- under its new name right away (TSM.GroupPath, TSM.GroupPaths), and a deleted group is gone.
local waitingMoves = {}

-- Where an ITEM's group path goes when the group `from` is moved to `to`: the group itself, and every group under
-- it, take the new path ("Sell`Mats" under "Sell" moved to "DNS`Sell" is "DNS`Sell`Mats"). to = false: `from` is
-- deleted, and an item in it or in a group under it goes up to the group above `from` (nil: out of every group),
-- the way TSM's own Groups page deletes a group. Any other path is as it was.
---@param path string|nil
---@param from string
---@param to string|false
---@return string|nil
function TSM.MovePath(path, from, to)
  if type(path) ~= "string" or from == "" or not IsUnder(path, from) then return path end
  if to == false then
    local parent = TSM.ParentGroup(from)
    return parent ~= "" and parent or nil
  end
  return to .. path:sub(#from + 1)
end

-- An item's group path after the moves in a list, from the one after `after` on (0 = all of them): what a path
-- made before those moves is called now
---@param path string|nil
---@param moves { from: string, to: string|false }[]
---@param after number|nil
---@return string|nil
function TSM.MovedPath(path, moves, after)
  for index = (after or 0) + 1, #moves do path = TSM.MovePath(path, moves[index].from, moves[index].to) end
  return path
end

-- A GROUP's path after the moves in a list (from the one after `after` on): like TSM.MovedPath, but a group that a
-- delete covers is gone (nil), not moved up
---@param path string|nil
---@param moves { from: string, to: string|false }[]
---@param after number|nil
---@return string|nil
function TSM.MovedGroupPath(path, moves, after)
  for index = (after or 0) + 1, #moves do
    local move = moves[index]
    if move.to == false and IsUnder(path, move.from) then return nil end
    path = TSM.MovePath(path, move.from, move.to)
  end
  return path
end

-- A group's path as it was before the moves in a list (the first `upTo` of them; all when left out), last move
-- first: the moves taken back (a Cancel). A delete takes nothing back: the group kept its path.
---@param path string|nil
---@param moves { from: string, to: string|false }[]
---@param upTo number|nil
---@return string|nil
function TSM.UnmovedPath(path, moves, upTo)
  for index = math.min(upTo or #moves, #moves), 1, -1 do
    local move = moves[index]
    if move.to and IsUnder(path, move.to) then path = move.from .. path:sub(#move.to + 1) end
  end
  return path
end

-- Hands over the waiting group moves (all of them, each time they change), then tells whoever asked to hear
-- about group changes
---@param moves { from: string, to: string|false }[]
function TSM.SetWaitingGroupMoves(moves)
  waitingMoves = {}
  for index, move in ipairs(moves) do waitingMoves[index] = { from = move.from, to = move.to } end
  for _, listener in ipairs(groupListeners) do listener() end
end

-- The TSM group an item is in ("Farming`DNS"), or nil when it's in none. A waiting move counts already.
---@param itemString string
---@return string|nil
function TSM.GroupPath(itemString)
  local overlay = OverlayOn()
  if overlay then
    local waiting = waitingGroups[itemString]
    if waiting ~= nil then return waiting or nil end
  end
  local ok, path = Call("GetGroupPathByItem", itemString)
  path = ok and path or nil
  if not overlay then return path end
  -- A move of the base item moves every variant that follows it (TSM groups a variant with its base item
  -- unless the variant has a group of its own)
  local base = next(waitingGroups) and Core.Item.Key(itemString)
  if base and base ~= itemString and waitingGroups[base] ~= nil then
    local okBase, basePath = Call("GetGroupPathByItem", base)
    if (okBase and basePath or nil) == path then return waitingGroups[base] or nil end
  end
  return TSM.MovedPath(path, waitingMoves) -- (TSM's path, under the name a waiting group move gave it)
end

-- Groups the Suite will make in TSM at the next reload (RT Group Picker's New group): TSM doesn't have them
-- yet, but inside the Suite they count as groups right away, like a waiting move.
local waitingPaths = {}

-- Hands over the groups waiting to be made (all of them, each time they change), then tells whoever asked to
-- hear about group changes
---@param paths string[]
function TSM.SetWaitingGroupPaths(paths)
  waitingPaths = {}
  for index, path in ipairs(paths) do waitingPaths[index] = path end
  for _, listener in ipairs(groupListeners) do listener() end
end

-- Every TSM group's path, the ones waiting to be made included, the ones a waiting move moved under their new
-- paths, and none a waiting delete took away
---@return string[]
function TSM.GroupPaths()
  local ok, paths = Call("GetGroupPaths", {})
  paths = ok and type(paths) == "table" and paths or {}
  if #waitingMoves == 0 and #waitingPaths == 0 or not OverlayOn() then return paths end
  if #waitingMoves > 0 then
    local moved = {}
    for _, path in ipairs(paths) do moved[#moved + 1] = TSM.MovedGroupPath(path, waitingMoves) end
    paths = moved
  end
  if #waitingPaths == 0 then return paths end
  local all, known = {}, {}
  for _, path in ipairs(paths) do
    all[#all + 1] = path
    known[path] = true
  end
  for _, path in ipairs(waitingPaths) do
    if not known[path] then all[#all + 1] = path end
  end
  return all
end

-- Every group TSM has saved in a profile as TSM has it: no waiting change laid over it (TSM.GroupPaths has them).
-- What the sync compares against its last snapshot (Core/Sync.lua). nil + why when TSM's data isn't there.
---@param profile string|nil the TSM profile (the active one when left out)
---@return string[]|nil paths, string|nil why
function TSM.RawGroupPaths(profile)
  local groups, why = TSM.ProfileTable("groups", profile)
  if not groups then return nil, why end
  local paths = {}
  for path in pairs(groups) do
    if type(path) == "string" and path ~= "" then paths[#paths + 1] = path end
  end
  table.sort(paths)
  return paths
end

-- Whether TSM has a group at this path (anyCase = true: whatever its letter case)
---@param path string
---@param anyCase boolean|nil
---@return boolean
function TSM.GroupExists(path, anyCase)
  if type(path) ~= "string" then return false end
  for _, existing in ipairs(TSM.GroupPaths()) do
    if existing == path then return true end
    if anyCase and type(existing) == "string" and existing:lower() == path:lower() then return true end
  end
  return false
end

-- A group path's levels: "Farming`DNS" -> { "Farming", "DNS" }
---@param path string|nil
---@return string[]
function TSM.GroupLevels(path)
  local levels = {}
  for level in (path or ""):gmatch("[^" .. TSM.GROUP_SEPARATOR .. "]+") do levels[#levels + 1] = level end
  return levels
end

-- A group path's levels without their order numbers (ADR 0020): "010 - Sell`020 - Mats" -> { "Sell", "Mats" }. What
-- anything shows or matches by name uses these; the paths themselves keep the numbers.
---@param path string|nil
---@return string[]
function TSM.PlainLevels(path)
  local levels = TSM.GroupLevels(path)
  for index, level in ipairs(levels) do levels[index] = Core.Order.PlainName(level) end
  return levels
end

-- Whether TSM has a group (the ones waiting to be made included) that goes by the same plain name as `path`, at the
-- same place, whatever its numbers and letter case: "Consumable" next to "020 - Consumable" would be two groups with
-- one name. `except` = a path that doesn't count (the group being renamed or moved itself).
---@param path string
---@param except string|nil
---@return boolean
function TSM.PlainPathExists(path, except)
  if type(path) ~= "string" then return false end
  local plain = Core.Order.PlainPath(path):lower()
  for _, existing in ipairs(TSM.GroupPaths()) do
    if type(existing) == "string" and existing ~= except and Core.Order.PlainPath(existing):lower() == plain then
      return true
    end
  end
  return false
end

-- ============================================================================
-- Writing TSM's groups (RT Group Picker, RT Setup). TSM_API reads groups but can't change them, so a change
-- goes into TSM's saved data for the active profile, and TSM loads it on the next reload.
-- ============================================================================

-- A TSM profile's saved table under a TSM.KEYS name ("groups", "groupItems"; the active profile's unless
-- `profile` names another), or nil + why not (said in plain words)
---@param name string
---@param profile string|nil
---@return table|nil saved, string|nil why
function TSM.ProfileTable(name, profile)
  local db = TSM.DB()
  if not db then return nil, "TradeSkillMaster isn't loaded." end
  local key = TSM.ProfileKey(TSM.KEYS[name], profile)
  if not key then return nil, "TSM didn't say which profile is active." end
  local saved = db[key]
  if type(saved) ~= "table" then
    return nil, ("TSM's saved groups aren't where this version expects them (built for TSM %s). "
      .. "Nothing was changed."):format(TSM.BUILT_FOR)
  end
  return saved
end

-- The group a path sits under: "Sell`Mats" -> "Sell"; a top-level group's is Base Group, ""
---@param path string
---@return string
function TSM.ParentGroup(path)
  local levels = TSM.GroupLevels(path)
  return table.concat(levels, TSM.GROUP_SEPARATOR, 1, math.max(#levels - 1, 0))
end

-- Makes a TSM group, and any missing group above it, the way TSM's own Groups page does: a new group starts
-- with its parent's operations, not overriding them (TSM fills in the rest when it loads). TSM shows it after
-- a reload. true (also when it's there already), or false + why.
-- opts.profile = the TSM profile it is made in (the active one when left out); opts.blockOperations = operation
-- kinds ("Auctioning", ...) the new group sets for itself with no operations (override), instead of taking its
-- parent's, so TSM does nothing of that kind with its items (a DNS group must never be posted).
---@param path string
---@param opts { profile: string|nil, blockOperations: string[]|nil }|nil
---@return boolean ok, string|nil why
function TSM.CreateGroup(path, opts)
  if type(path) ~= "string" or #TSM.GroupLevels(path) == 0 then return false, "A group needs a name." end
  opts = opts or {}
  local groups, why = TSM.ProfileTable("groups", opts.profile)
  if not groups then return false, why end
  local levels = TSM.GroupLevels(path)
  for depth = 1, #levels do
    local levelPath = table.concat(levels, TSM.GROUP_SEPARATOR, 1, depth)
    if type(groups[levelPath]) ~= "table" then
      local operations = {}
      local parentOperations = groups[TSM.ParentGroup(levelPath)]
      for typeName, names in pairs(type(parentOperations) == "table" and parentOperations or {}) do
        if type(names) == "table" then
          local inherited = {}
          for _, operationName in ipairs(names) do inherited[#inherited + 1] = operationName end
          operations[typeName] = inherited
        end
      end
      for _, typeName in ipairs(opts.blockOperations or {}) do operations[typeName] = { override = true } end
      groups[levelPath] = operations
    end
  end
  return true
end

-- The key an item is grouped under in TSM's items table (`items`: TSM.ProfileTable("groupItems")): its own
-- string, or its base item's (Core.Item.Key: TSM groups every variant of a base item that's grouped). nil when it
-- isn't grouped.
---@param itemString string
---@param items table<string, string>
---@return string|nil
function TSM.StoredItemKey(itemString, items)
  if items[itemString] then return itemString end
  local base = Core.Item.Key(itemString)
  if base and items[base] then return base end
end

-- The key a new (ungrouped) item gets, the way TSM's Groups page adds items: its "Ungrouped item mode"
-- (TSM > Groups > Items). "specific" keeps the variant; "base" and "level" use the base item (on Forever an
-- item's level string is its base string).
---@param itemString string
---@return string
function TSM.NewItemKey(itemString)
  local mode = TSM.Global("ungroupedMode") or "specific"
  if mode == "base" or mode == "level" then return Core.Item.Key(itemString) or itemString end
  return itemString
end

-- A group that doesn't set its own operations of a kind takes its parent's, from the top of `paths` down (TSM does
-- the same: it re-inherits, then every group below follows)
local function Reinherit(groups, paths)
  table.sort(paths, function(a, b)
    local depthA, depthB = #TSM.GroupLevels(a), #TSM.GroupLevels(b)
    if depthA ~= depthB then return depthA < depthB end
    return a < b
  end)
  for _, path in ipairs(paths) do
    local operations, parentOperations = groups[path], groups[TSM.ParentGroup(path)]
    for typeName, names in pairs(type(operations) == "table" and operations or {}) do
      if type(names) == "table" and not names.override then
        for index = #names, 1, -1 do names[index] = nil end
        local inherited = type(parentOperations) == "table" and parentOperations[typeName]
        for _, operationName in ipairs(type(inherited) == "table" and inherited or {}) do
          names[#names + 1] = operationName
        end
      end
    end
  end
end

-- Moves a TSM group, and every group under it, to a new path the way TSM's own Groups page does (its
-- GroupOperation.MoveGroup): the groups take the new paths, every item in them follows, and a group that doesn't
-- set its own operations of a kind takes its new parent's. TSM shows it after a reload. Nothing is written unless
-- the whole move fits: TSM has the group, the group it goes into, and no group at any new path.
-- keepItems = { [item key] = true }: items that already have their new path (put in a group after the move was
-- asked for), left as they are. profile = the TSM profile it is moved in (the active one when left out).
-- true, or false + why (in plain words)
---@param from string
---@param to string
---@param keepItems table<string, boolean>|nil
---@param profile string|nil
---@return boolean ok, string|nil why
function TSM.MoveGroup(from, to, keepItems, profile)
  local groups, why = TSM.ProfileTable("groups", profile)
  if not groups then return false, why end
  local items, whyItems = TSM.ProfileTable("groupItems", profile)
  if not items then return false, whyItems end
  if type(from) ~= "string" or from == "" or type(groups[from]) ~= "table" then
    return false, ("TSM doesn't have the group %s."):format(TSM.FormatGroup(tostring(from)))
  end
  if type(to) ~= "string" or #TSM.GroupLevels(to) == 0 then return false, "A group needs a place to go." end
  local parent = TSM.ParentGroup(to)
  if parent ~= "" and type(groups[parent]) ~= "table" then
    return false, ("TSM doesn't have the group %s it was moved into."):format(TSM.FormatGroup(parent))
  end
  if IsUnder(to, from) then return false, "A group can't go inside itself." end
  -- Every group that moves, and the path it takes (all checked before the first one is touched)
  local changes, newPaths = {}, {}
  for path in pairs(groups) do
    if type(path) == "string" and TSM.MovePath(path, from, to) ~= path then
      local newPath = TSM.MovePath(path, from, to)
      if groups[newPath] ~= nil then
        return false, ("TSM already has a group %s."):format(TSM.FormatGroup(newPath))
      end
      changes[path] = newPath
      newPaths[#newPaths + 1] = newPath
    end
  end
  for oldPath, newPath in pairs(changes) do
    groups[newPath] = groups[oldPath]
    groups[oldPath] = nil
  end
  for key, path in pairs(items) do
    if type(path) == "string" and not (keepItems and keepItems[key]) then
      local newPath = TSM.MovePath(path, from, to)
      if newPath ~= path then items[key] = newPath end
    end
  end
  Reinherit(groups, newPaths)
  return true
end

-- Deletes a TSM group and every group under it the way TSM's own Groups page does: their items go up to the group
-- above it (out of every group for a top-level one), their operations go with them. TSM shows it after a reload.
-- keepItems = { [item key] = true }: items put somewhere after the delete was asked for, left as they are.
-- profile = the TSM profile (the active one when left out). true, or false + why (in plain words)
---@param path string
---@param keepItems table<string, boolean>|nil
---@param profile string|nil
---@return boolean ok, string|nil why
function TSM.DeleteGroup(path, keepItems, profile)
  local groups, why = TSM.ProfileTable("groups", profile)
  if not groups then return false, why end
  local items, whyItems = TSM.ProfileTable("groupItems", profile)
  if not items then return false, whyItems end
  if type(path) ~= "string" or path == "" or type(groups[path]) ~= "table" then
    return false, ("TSM doesn't have the group %s."):format(TSM.FormatGroup(tostring(path)))
  end
  for groupPath in pairs(groups) do
    if IsUnder(groupPath, path) then groups[groupPath] = nil end
  end
  for key, itemPath in pairs(items) do
    if IsUnder(itemPath, path) and not (keepItems and keepItems[key]) then
      items[key] = TSM.MovePath(itemPath, path, false)
    end
  end
  return true
end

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

-- Every group path under `path` in `groups`, and `path` itself
local function Branch(groups, path)
  local paths = {}
  for groupPath in pairs(groups) do
    if IsUnder(groupPath, path) then paths[#paths + 1] = groupPath end
  end
  return paths
end

-- A group set to not Do Not Sell inside a Do Not Sell group (ADR 0021) gets operations of its own, because its TSM
-- parent has none to pass down: per kind, the ones it had before (`kept`), else the ones of the nearest group above
-- it that isn't Do Not Sell (Base Group at the top). One whose parent has operations just takes them again (a kind
-- Do Not Sell left set with none goes back to following its parent). given[path] = true marks a group given some.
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

-- Makes TSM's operations match Do Not Sell for every group of a profile (ADR 0013, Robot 2026-12-06: our groups and
-- TSM's are 1:1, so every write leaves them in step). isOff(path) = true for a Do Not Sell group (or one under
-- one): every kind is set for it with no operations (override), so TSM does nothing with its items, and what it
-- had is kept in `stash` first. A group that isn't Do Not Sell any more gets its kept operations back, then the
-- kinds it doesn't set itself take its parent's again. wantsOperations(path) = true for a group set to not Do Not
-- Sell inside a Do Not Sell group: it gets operations of its own (GiveOperations, ADR 0021), marked in `given` so Do
-- Not Sell can take them away again. stash = { [group path] = its operations as they were } and given =
-- { [group path] = true } are the caller's to save; entries for groups TSM doesn't have any more go. TSM shows it
-- after a reload. true, or false + why (in plain words)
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
  -- (ADR 0018: what the player applied in TSM wins. A kind with operations of its own is never taken off, and never
  -- written over by what was kept before. Operations RoboTools gave a group (`given`) aren't the player's.)
  local function OwnKind(operations, kind, path)
    local names = operations[kind]
    return not given[path] and type(names) == "table" and names.override == true and #names > 0
  end
  for path, operations in pairs(groups) do
    if type(path) == "string" and path ~= "" and type(operations) == "table" then
      local ownKind = false
      for _, kind in ipairs(TSM.OPERATION_KINDS) do ownKind = ownKind or OwnKind(operations, kind, path) end
      if isOff(path) and not ownKind then
        if stash[path] == nil then stash[path] = Core.Copy(operations) end
        given[path] = nil
        for typeName in pairs(operations) do operations[typeName] = { override = true } end
        for _, typeName in ipairs(TSM.OPERATION_KINDS) do operations[typeName] = { override = true } end
      elseif stash[path] ~= nil then
        keptBefore[path] = stash[path]
        local kept = Core.Copy(stash[path])
        for _, kind in ipairs(TSM.OPERATION_KINDS) do
          if OwnKind(operations, kind) then kept[kind] = operations[kind] end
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
  table.sort(wanting, function(a, b)
    local depthA, depthB = #TSM.GroupLevels(a), #TSM.GroupLevels(b)
    if depthA ~= depthB then return depthA < depthB end
    return a < b
  end)
  for _, path in ipairs(wanting) do GiveOperations(groups, path, isOff, keptBefore[path] or {}, given) end
  return true
end

-- Writes whole groups or group items into a TSM profile's saved data (RT Setup's Apply, Restore and Add item
-- groups; the one write path besides the waiting moves, Core/TSM/Moves.lua). part = "groups" or "groupItems".
-- merge = true adds and replaces the entries in `value`, never removing yours; merge = false makes the part exactly
-- `value`. The part has to be there already and be the same kind of value. true, or false + why (plain words,
-- the way RT Setup's report says what it skipped).
---@param profile string|nil the TSM profile (the active one when left out)
---@param part string "groups" or "groupItems"
---@param value table
---@param merge boolean
---@return boolean ok, string|nil why
function TSM.WriteGroupData(profile, part, value, merge)
  if (part ~= "groups" and part ~= "groupItems") or type(value) ~= "table" then
    return false, "that isn't groups or group items"
  end
  local db = TSM.DB()
  if not db then return false, "TradeSkillMaster isn't loaded." end
  local key = TSM.ProfileKey(TSM.KEYS[part], profile)
  if not key then return false, "TSM didn't say which profile is active." end
  local current = db[key]
  if merge then
    if type(current) ~= "table" then return false, "this TSM keeps it differently" end
    for entryKey, entry in pairs(value) do
      current[entryKey] = type(entry) == "table" and Core.Copy(entry) or entry
    end
    return true
  end
  if current == nil then return false, "this TSM doesn't have it" end
  if type(current) ~= "table" then return false, "this TSM keeps it differently" end
  db[key] = Core.Copy(value)
  return true
end
