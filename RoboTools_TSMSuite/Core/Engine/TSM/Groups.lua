--[[
  TSM's groups: reading them, with the changes that wait for a reload laid over what TSM has, and making, moving and
  deleting them in TSM's saved data. While the shared groups are on (SharedGroups/Account.lua), the reads of what shows
  answer from those instead.
]]

local _, ns = ...
local Core = ns.Core
local TSM, SharedGroups = Core.TSM, Core.SharedGroups
local Call = TSM.parts.Call

TSM.GROUP_SEPARATOR = "`" -- what TSM puts between the levels of a group path (typed here only)
-- Base Group's path in TSM's saved groups, so the parent of every top-level group
TSM.BASE_GROUP = ""

local NO_PENDING = {}

-- The item moves TSM hasn't loaded yet, by TSM's own key for the item: a group path, or false for no group
local waitingGroups = {}
local groupListeners = Core.Listeners.NewList("TSM groups", "redrawing after an item's group changed")
-- The TSM profile the waiting changes were made in, nil when none wait. They only show while TSM is on that one
local waitingProfile
-- The group moves TSM hasn't loaded yet, oldest first: { from = "Sell", to = "DNS`Sell" }. A delete has to = false
local waitingMoves = {}
-- The new groups TSM doesn't have yet. Inside the Suite they count right away
local waitingPaths = {}

--- Paths and TSM's saved tables

--- Check whether a path is a group or one inside it
---@param path string|nil
---@param group string
---@return boolean
function TSM.IsUnder(path, group)
  return type(path) == "string" and (path == group or path:sub(1, #group + 1) == group .. TSM.GROUP_SEPARATOR)
end

local IsUnder = TSM.IsUnder

--- Get the path of a group in another: BASE_GROUP for one on top
---@param parentPath string
---@param level string
---@return string
function TSM.JoinGroupPath(parentPath, level)
  return parentPath == TSM.BASE_GROUP and level or parentPath .. TSM.GROUP_SEPARATOR .. level
end

--- Split a group path into its levels: "Farming`DNS" gives { "Farming", "DNS" }
---@param path string|nil
---@return string[]
function TSM.SplitGroupPath(path)
  local levels = {}
  for level in (path or ""):gmatch("[^" .. TSM.GROUP_SEPARATOR .. "]+") do
    levels[#levels + 1] = level
  end
  return levels
end

--- Split a path into its levels without their order numbers, for showing and for matching by name
---@param path string|nil
---@return string[]
function TSM.GetPlainLevels(path)
  local levels = TSM.SplitGroupPath(path)
  for index, level in ipairs(levels) do
    levels[index] = Core.Order.GetPlainName(level)
  end
  return levels
end

--- Get the path of the group above. A top-level group's is Base Group, ""
---@param path string
---@return string
function TSM.GetParentGroup(path)
  local levels = TSM.SplitGroupPath(path)
  return table.concat(levels, TSM.GROUP_SEPARATOR, 1, math.max(#levels - 1, 0))
end

--- Get a profile's saved table by its TSM.KEYS name, or nil + why. It's TSM's own: only Core/Engine/TSM/ writes to it
---@param name string
---@param profile string|nil
---@return table|nil saved, string|nil reason
function TSM.GetProfileTable(name, profile)
  local db = TSM.GetDB()
  if not db then
    return nil, TSM.WHY_NO_TSM
  end

  local key = TSM.GetProfileKey(TSM.KEYS[name], profile)
  if not key then
    return nil, TSM.WHY_NO_PROFILE
  end

  local saved = db[key]
  if type(saved) ~= "table" then
    -- stylua: ignore
    return nil, (
      "TSM's saved groups aren't where this version expects them (built for TSM %s). "
      .. "Nothing was changed."
    ):format(TSM.BUILT_FOR)
  end

  return saved
end

--- The waiting changes, laid over what TSM has

--- Set the profile the waiting changes belong to
---@param profile string|nil
function TSM.SetWaitingProfile(profile)
  waitingProfile = profile
end

--- Check whether the waiting changes show right now
local function IsOverlayOn()
  return waitingProfile == nil or waitingProfile == TSM.GetProfile()
end

--- Replace the waiting item moves with these (pass all of them), and tell the listeners
---@param moves table<string, string|false>
function TSM.SetWaitingGroups(moves)
  waitingGroups = {}
  for key, path in pairs(moves) do waitingGroups[key] = path or false end
  groupListeners.Tell()
end

--- Get the group an item waits to move to: false for no group, nil when no move of its own waits
---@param itemString string
---@return string|false|nil
function TSM.GetItemWaitingGroup(itemString)
  if not IsOverlayOn() then
    return nil
  end
  return waitingGroups[itemString]
end

--- Run callback() whenever items or groups change inside the Suite, before TSM has loaded it
---@param callback fun()
function TSM.OnItemGroupChanged(callback)
  groupListeners.Add(callback)
end

--- Tell them the shared groups changed, which TSM and the waiting changes know nothing of
function TSM.TellGroupsChanged()
  groupListeners.Tell()
end

--[[
  Get an item's group path after one group move. A group's subgroups move with it. When its group is deleted, the item
  goes up to the group above, or out of every group (nil). TSM's own delete takes it out of every group.
]]
---@param path string|nil
---@param from string
---@param to string|false
---@return string|nil
function TSM.GetPathAfterMove(path, from, to)
  if type(path) ~= "string" or from == TSM.BASE_GROUP or not IsUnder(path, from) then
    return path
  end

  if to == false then
    local parent = TSM.GetParentGroup(from)
    return parent ~= TSM.BASE_GROUP and parent or nil
  end

  return to .. path:sub(#from + 1)
end

--- Get an item's group path after the moves that come after number `after` (none given: all of them)
---@param path string|nil
---@param moves { from: string, to: string|false }[]
---@param after number|nil
---@return string|nil
function TSM.GetMovedPath(path, moves, after)
  for index = (after or 0) + 1, #moves do
    path = TSM.GetPathAfterMove(path, moves[index].from, moves[index].to)
  end
  return path
end

--- Get a group's own path after those moves. Unlike an item's, a deleted group's is nil
---@param path string|nil
---@param moves { from: string, to: string|false }[]
---@param after number|nil
---@return string|nil
function TSM.GetMovedGroupPath(path, moves, after)
  for index = (after or 0) + 1, #moves do
    local move = moves[index]
    if move.to == false and IsUnder(path, move.from) then
      return nil
    end

    path = TSM.GetPathAfterMove(path, move.from, move.to)
  end

  return path
end

--- Get the path a group had before the first `upTo` moves (none given: all of them). A delete takes nothing back
---@param path string|nil
---@param moves { from: string, to: string|false }[]
---@param upTo number|nil
---@return string|nil
function TSM.GetUnmovedPath(path, moves, upTo)
  for index = math.min(upTo or #moves, #moves), 1, -1 do
    local move = moves[index]
    if move.to and IsUnder(path, move.to) then
      path = move.from .. path:sub(#move.to + 1)
    end
  end

  return path
end

--- Replace the waiting group moves with these (pass all of them), and tell the listeners
---@param moves { from: string, to: string|false }[]
function TSM.SetWaitingGroupMoves(moves)
  waitingMoves = {}
  for index, move in ipairs(moves) do
    waitingMoves[index] = { from = move.from, to = move.to }
  end
  groupListeners.Tell()
end

--- Get the group TSM itself has an item in, or nil
---@param itemString string
---@return string|nil
function TSM.GetTSMGroupPath(itemString)
  local ok, path = Call("GetGroupPathByItem", itemString)
  return ok and path or nil
end

local GetTSMGroupPath = TSM.GetTSMGroupPath

--- Get the group an item is in, waiting moves included, or nil when it's in none
---@param itemString string
---@return string|nil
function TSM.GetGroupPath(itemString)
  local view = SharedGroups.GetView()
  if view then
    return SharedGroups.GetItemPath(view, itemString)
  end

  local isOverlayOn = IsOverlayOn()
  if isOverlayOn then
    local waitingGroup = waitingGroups[itemString]
    if waitingGroup ~= nil then
      return waitingGroup or nil
    end
  end

  local path = GetTSMGroupPath(itemString)
  if not isOverlayOn then
    return path
  end

  -- TSM groups a variant with its base item unless it has a group of its own, so it follows the base item's move
  local baseItem = next(waitingGroups) and Core.Item.GetKey(itemString)
  if baseItem and baseItem ~= itemString and waitingGroups[baseItem] ~= nil then
    if GetTSMGroupPath(baseItem) == path then
      return waitingGroups[baseItem] or nil
    end
  end

  return TSM.GetMovedPath(path, waitingMoves)
end

--[[
  Run callback(key, path) for every item in TSM's items table, path as TSM.GetGroupPath would give it but with no TSM
  call per item. The base-item rule is copied from there, so change both. False when TSM's items aren't there. With the
  shared groups on, it's every item in one of those.
]]
---@param callback fun(key: string, path: string|nil)
---@return boolean read
function TSM.ForEachGroupedItem(callback)
  local view = SharedGroups.GetView()
  if view then
    SharedGroups.ForEachItem(view, callback)
    return true
  end

  local items = TSM.GetProfileTable("groupItems")
  if type(items) ~= "table" then
    return false
  end

  local isOverlayOn = IsOverlayOn()
  local isAnyWaiting = isOverlayOn and next(waitingGroups) ~= nil
  local pendingMoves = isAnyWaiting and TSM.GetWaitingMoves() or NO_PENDING
  local function GetTSMPath(key)
    -- A waiting move already wrote its new group to this table. TSM itself still has the one it came from
    local move = pendingMoves[key]
    if move then
      return move.from or nil
    end

    return items[key]
  end

  for key, savedPath in pairs(items) do
    local path = savedPath
    if isOverlayOn then
      local waitingGroup = waitingGroups[key]
      local baseItem = isAnyWaiting and waitingGroup == nil and Core.Item.GetKey(key)
      if waitingGroup ~= nil then
        path = waitingGroup or nil
      elseif baseItem and baseItem ~= key and waitingGroups[baseItem] ~= nil and GetTSMPath(baseItem) == path then
        path = waitingGroups[baseItem] or nil
      else
        path = TSM.GetMovedPath(path, waitingMoves)
      end
    end

    callback(key, path)
  end

  return true
end

--- Replace the waiting new groups with these (pass all of them), and tell the listeners
---@param paths string[]
function TSM.SetWaitingGroupPaths(paths)
  waitingPaths = {}
  for index, path in ipairs(paths) do waitingPaths[index] = path end
  groupListeners.Tell()
end

--- List a profile's groups as TSM has them, with no waiting change laid over. Nil + why when TSM's data isn't there
---@param profile string|nil the TSM profile (the active one when left out)
---@return string[]|nil paths, string|nil reason
function TSM.GetRawGroupPaths(profile)
  local groups, reason = TSM.GetProfileTable("groups", profile)
  if not groups then
    return nil, reason
  end

  local paths = {}
  for path in pairs(groups) do
    if type(path) == "string" and path ~= TSM.BASE_GROUP then
      paths[#paths + 1] = path
    end
  end

  table.sort(paths)
  return paths
end

--- List every group's path as shown now, waiting changes included
---@return string[]
function TSM.GetGroupPaths()
  local view = SharedGroups.GetView()
  if view then
    return Core.Copy(view.paths)
  end

  local ok, paths
  local readProfile = TSM.parts.GetReadProfile()
  if readProfile then
    ok, paths = true, TSM.GetRawGroupPaths(readProfile)
  else
    ok, paths = Call("GetGroupPaths", {})
  end

  paths = ok and type(paths) == "table" and paths or {}
  if #waitingMoves == 0 and #waitingPaths == 0 or not IsOverlayOn() then
    return paths
  end

  if #waitingMoves > 0 then
    local movedPaths = {}
    -- A deleted group gives nil, so it drops out
    for _, path in ipairs(paths) do
      movedPaths[#movedPaths + 1] = TSM.GetMovedGroupPath(path, waitingMoves)
    end

    paths = movedPaths
  end

  if #waitingPaths == 0 then
    return paths
  end

  local allPaths, knownPaths = {}, {}
  for _, path in ipairs(paths) do
    allPaths[#allPaths + 1] = path
    knownPaths[path] = true
  end

  for _, path in ipairs(waitingPaths) do
    if not knownPaths[path] then
      allPaths[#allPaths + 1] = path
    end
  end

  return allPaths
end

--[[
  Get the path a saved group shows under now, or nil when a waiting delete took it. Ask before looking up its settings.
  With a profile it's for that one's own jobs, which stay by TSM's paths while the shared groups are on
]]
---@param path string
---@param profile string|nil the TSM profile the path was read from (the one in use when left out)
---@return string|nil
function TSM.GetShownGroupPath(path, profile)
  if profile ~= nil and profile ~= TSM.GetProfileName() then
    return path
  end

  local view = SharedGroups.GetView()
  if view then
    return profile and path or view.shownPaths[path]
  end

  if #waitingMoves == 0 or not IsOverlayOn() then
    return path
  end

  return TSM.GetMovedGroupPath(path, waitingMoves)
end

--- Check whether a group shows at this path now. Base Group ("") never counts, since TSM doesn't list it either
---@param path string|nil
---@param anyCase boolean|nil
---@return boolean
function TSM.DoesGroupExist(path, anyCase)
  if type(path) ~= "string" or path == TSM.BASE_GROUP then
    return false
  end

  for _, existingPath in ipairs(TSM.GetGroupPaths()) do
    if existingPath == path then
      return true
    end

    if anyCase and type(existingPath) == "string" and existingPath:lower() == path:lower() then
      return true
    end
  end

  return false
end

--- Get the path TSM itself has a shown group under, to look up what TSM saves for it. Nil when TSM doesn't have it yet
---@param path string|nil
---@return string|nil
function TSM.GetSavedGroupPath(path)
  if type(path) ~= "string" or path == TSM.BASE_GROUP then
    return nil
  end

  local savedPath, view = path, SharedGroups.GetView()
  if view then
    savedPath = view.savedPaths[path]
  elseif IsOverlayOn() then
    for _, waitingPath in ipairs(waitingPaths) do
      if waitingPath == path then
        return nil
      end
    end

    savedPath = TSM.GetUnmovedPath(path, waitingMoves)
  end

  local groups = TSM.GetProfileTable("groups")
  return savedPath and groups and type(groups[savedPath]) == "table" and savedPath or nil
end

--- Check for a group with the same plain name in the same place, whatever its number and letter case, except one path
---@param path string
---@param exceptPath string|nil
---@return boolean
function TSM.DoesPlainPathExist(path, exceptPath)
  if type(path) ~= "string" then
    return false
  end

  local plainPath = Core.Order.GetPlainPath(path):lower()
  for _, existingPath in ipairs(TSM.GetGroupPaths()) do
    if
      type(existingPath) == "string"
      and existingPath ~= exceptPath
      and Core.Order.GetPlainPath(existingPath):lower() == plainPath
    then
      return true
    end
  end

  return false
end

--[[
  Writing TSM's groups. TSM_API can't, so a change goes into TSM's saved data, and TSM loads it at the next reload.
  These write at once and take no backup: a window's change goes through Moves.lua instead.
]]

--- Copy a group's operation names, kind by kind, without the override flags
local function CopyOperationLists(source)
  local operations = {}
  for kind, names in pairs(type(source) == "table" and source or {}) do
    if type(names) == "table" then
      local copiedNames = {}
      for _, operationName in ipairs(names) do
        copiedNames[#copiedNames + 1] = operationName
      end
      operations[kind] = copiedNames
    end
  end

  return operations
end

--- Add a group to TSM's saved groups with its parent's operations, but none of the blocked kinds
local function AddSavedGroup(groups, path, blockOperations)
  local operations = CopyOperationLists(groups[TSM.GetParentGroup(path)])
  for _, kind in ipairs(blockOperations or {}) do
    operations[kind] = { override = true }
  end

  groups[path] = operations
end

--[[
  Make a TSM group and any missing group above it. Like on TSM's own Groups page, a new one copies its parent's
  operations and keeps following them. One that's there already stays as it is. TSM shows it after a reload.
  profile: the TSM profile, the active one when left out
  blockOperations: kinds ("Auctioning") the new groups set to none instead. A Do Not Sell group must never be posted
]]
---@param path string
---@param options { profile: string|nil, blockOperations: string[]|nil }|nil
---@return boolean ok, string|nil reason
function TSM.CreateGroup(path, options)
  if type(path) ~= "string" or #TSM.SplitGroupPath(path) == 0 then
    return false, TSM.WHY_NO_GROUP_NAME
  end

  options = options or {}
  local groups, reason = TSM.GetProfileTable("groups", options.profile)
  if not groups then
    return false, reason
  end

  local levels = TSM.SplitGroupPath(path)
  for depth = 1, #levels do
    local levelPath = table.concat(levels, TSM.GROUP_SEPARATOR, 1, depth)
    if type(groups[levelPath]) ~= "table" then
      AddSavedGroup(groups, levelPath, options.blockOperations)
    end
  end

  return true
end

--- Get the key an item is grouped under in TSM's items table: its own, or its base item's. Nil when it isn't grouped
---@param itemString string
---@param items table<string, string>
---@return string|nil
function TSM.GetStoredItemKey(itemString, items)
  if items[itemString] then
    return itemString
  end

  local baseItem = Core.Item.GetKey(itemString)
  if baseItem and items[baseItem] then
    return baseItem
  end
end

--- Get the key a new item goes under, by TSM's "Ungrouped item mode". On Forever, "level" is the base item too
---@param itemString string
---@return string
function TSM.GetNewItemKey(itemString)
  local mode = TSM.GetGlobal("ungroupedMode") or "specific"
  if mode == "base" or mode == "level" then
    return Core.Item.GetKey(itemString) or itemString
  end
  return itemString
end

--- Sort group paths from the top level down, for table.sort where a parent has to come before its groups
---@param a string
---@param b string
---@return boolean
function TSM.IsHigherGroup(a, b)
  local depthA, depthB = #TSM.SplitGroupPath(a), #TSM.SplitGroupPath(b)
  if depthA ~= depthB then
    return depthA < depthB
  end
  return a < b
end

local IsHigherGroup = TSM.IsHigherGroup

--- Change a list's names to these, keeping the list itself
local function ReplaceNames(names, newNames)
  for index = #names, 1, -1 do names[index] = nil end
  for _, operationName in ipairs(type(newNames) == "table" and newNames or {}) do
    names[#names + 1] = operationName
  end
end

--- Give each group its parent's operations for the kinds it doesn't set itself, from the top down, like TSM does
local function InheritOperations(groups, paths)
  table.sort(paths, IsHigherGroup)
  for _, path in ipairs(paths) do
    local operations, parentOperations = groups[path], groups[TSM.GetParentGroup(path)]

    for kind, names in pairs(type(operations) == "table" and operations or {}) do
      if type(names) == "table" and not names.override then
        ReplaceNames(names, type(parentOperations) == "table" and parentOperations[kind])
      end
    end
  end
end

TSM.parts.Groups = { InheritOperations = InheritOperations }

--[[
  Work out the new path of a group and of every group in it. Gives { [old path] = new path } and the list of new paths.
  When TSM has one of those already, it's nil, nil and why.
]]
local function PlanGroupPaths(groups, from, to)
  local changes, newPaths = {}, {}
  for path in pairs(groups) do
    if type(path) == "string" and TSM.GetPathAfterMove(path, from, to) ~= path then
      local newPath = TSM.GetPathAfterMove(path, from, to)
      if groups[newPath] ~= nil then
        return nil, nil, ("TSM already has a group %s."):format(TSM.FormatGroup(newPath))
      end

      changes[path] = newPath
      newPaths[#newPaths + 1] = newPath
    end
  end

  return changes, newPaths
end

--- Give the items of a moved group their new paths, but for the ones in keepItems
local function MoveItems(items, from, to, keepItems)
  for key, path in pairs(items) do
    if type(path) == "string" and not (keepItems and keepItems[key]) then
      local newPath = TSM.GetPathAfterMove(path, from, to)
      if newPath ~= path then
        items[key] = newPath
      end
    end
  end
end

--[[
  Move a TSM group and all in it to a new path, the way TSM's own Groups page does (GroupOperation.MoveGroup). TSM shows
  it after a reload. Everything is checked before the first write, so a move that doesn't fit changes nothing.
  keepItems: { [item key] = true }, items put in a group after the move was asked for. They have their new path already
  profile: the TSM profile, the active one when left out
]]
---@param from string
---@param to string
---@param keepItems table<string, boolean>|nil
---@param profile string|nil
---@return boolean ok, string|nil reason
function TSM.MoveGroup(from, to, keepItems, profile)
  local groups, reason = TSM.GetProfileTable("groups", profile)
  if not groups then
    return false, reason
  end

  local items, whyItems = TSM.GetProfileTable("groupItems", profile)
  if not items then
    return false, whyItems
  end

  if type(from) ~= "string" or from == TSM.BASE_GROUP or type(groups[from]) ~= "table" then
    return false, ("TSM doesn't have the group %s."):format(TSM.FormatGroup(tostring(from)))
  end

  if type(to) ~= "string" or #TSM.SplitGroupPath(to) == 0 then
    return false, "A group needs a place to go."
  end

  local parent = TSM.GetParentGroup(to)
  if parent ~= TSM.BASE_GROUP and type(groups[parent]) ~= "table" then
    return false, ("TSM doesn't have the group %s it was moved into."):format(TSM.FormatGroup(parent))
  end

  if IsUnder(to, from) then
    return false, TSM.WHY_INSIDE_ITSELF
  end

  -- All checked before the first one is touched
  local changes, newPaths, refusal = PlanGroupPaths(groups, from, to)
  if not changes then
    return false, refusal
  end

  for oldPath, newPath in pairs(changes) do
    groups[newPath] = groups[oldPath]
    groups[oldPath] = nil
  end

  MoveItems(items, from, to, keepItems)
  InheritOperations(groups, newPaths)
  return true
end

--[[
  Delete a TSM group and every group under it with their operations. The items go up to the group above, or out of every
  group (TSM's own delete takes them all out). TSM shows it after a reload.
  keepItems: { [item key] = true }, items put somewhere after the delete was asked for
  profile: the TSM profile, the active one when left out
]]
---@param path string
---@param keepItems table<string, boolean>|nil
---@param profile string|nil
---@return boolean ok, string|nil reason
function TSM.DeleteGroup(path, keepItems, profile)
  local groups, reason = TSM.GetProfileTable("groups", profile)
  if not groups then
    return false, reason
  end

  local items, whyItems = TSM.GetProfileTable("groupItems", profile)
  if not items then
    return false, whyItems
  end

  if type(path) ~= "string" or path == TSM.BASE_GROUP or type(groups[path]) ~= "table" then
    return false, ("TSM doesn't have the group %s."):format(TSM.FormatGroup(tostring(path)))
  end

  for groupPath in pairs(groups) do
    if IsUnder(groupPath, path) then
      groups[groupPath] = nil
    end
  end

  for key, itemPath in pairs(items) do
    if IsUnder(itemPath, path) and not (keepItems and keepItems[key]) then
      items[key] = TSM.GetPathAfterMove(itemPath, path, false)
    end
  end

  return true
end

--[[
  Write whole groups or group items into a profile, for RT Setup's Apply and Restore. The caller backs up and cancels
  the waiting changes first, and reloads right after.
  With merge, entries are added and replaced and none removed. Without it, the part becomes exactly `value`.
]]
---@param profile string|nil the TSM profile (the active one when left out)
---@param part string "groups" or "groupItems"
---@param value table
---@param merge boolean
---@return boolean ok, string|nil reason
function TSM.WriteGroupData(profile, part, value, merge)
  if (part ~= "groups" and part ~= "groupItems") or type(value) ~= "table" then
    return false, "that isn't groups or group items"
  end

  if not TSM.GetDB() then
    return false, TSM.WHY_NO_TSM
  end

  local key = TSM.GetProfileKey(TSM.KEYS[part], profile)
  if not key then
    return false, TSM.WHY_NO_PROFILE
  end

  return TSM.WriteSaved(key, value, merge)
end
