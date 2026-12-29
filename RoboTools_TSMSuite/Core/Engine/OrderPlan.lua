--[[
  Numbers TSM's groups so they keep their place ("010 - Equipment"). Order.PlanOrder only works out the renames,
  Order.Apply queues them as waiting changes. Nothing here deletes or merges a group.
]]

local _, ns = ...
local Core = ns.Core
local TSM, FileSystem, Order = Core.TSM, Core.FileSystem, Core.Order

local OWN_RANK = 5 -- a top-level group with no job is the player's own
local MADE_RANK = 99 -- one just made in a RoboTools window goes after the last group
-- Where a group with a job goes, and Suggest's parts among themselves. It places only a group with no number yet
local RANK_OF_ROLE = { equipment = 1, suggest = 2, other = 3, quest = 4, junk = 6, inventory = 7, key = 8 }
for _, entry in ipairs(Core.DNSGroup.SHAPE) do
  for place, part in ipairs(entry.parts or {}) do RANK_OF_ROLE[part] = place end
end

--- Get where a group goes by its job. 0 = it keeps its place
---@param path string
---@param isTop boolean
---@return integer rank
local function GetPathRank(path, isTop)
  local rank = RANK_OF_ROLE[FileSystem.GetFolderAttr(path, FileSystem.ROLE_ATTR) or ""]
  if rank then
    return rank
  end

  -- Just made here and waiting for the reload: it goes where the Group Picker shows it, last
  if TSM.IsGroupWaiting(path) then
    return MADE_RANK
  end

  return isTop and OWN_RANK or 0
end

local function GetLastLevel(path)
  local levels = TSM.SplitGroupPath(path)
  return levels[#levels] or path
end

--[[
  Pick the numbers for one level's groups, given in the order they should have. One whose number fits keeps it, the rest
  get one between their neighbours. With no room the whole level is numbered again, in gaps of 10 or less
  fixedNumbers: { [index] = true } for the player's own groups, which are never renamed. With one of those on the level
    nothing is numbered again, so a group with no room stays without a number (nil)
]]
---@param levels string[]
---@param fixedNumbers table<integer, boolean>|nil
---@return (integer|nil)[]
local function AssignNumbers(levels, fixedNumbers)
  fixedNumbers = fixedNumbers or {}
  local count = #levels
  local function NumberAll()
    local step = math.min(Order.GAP, math.floor(Order.MAX / math.max(count, 1)))
    local numbers = {}
    for index = 1, count do
      local number = math.max(step, 1) * index
      numbers[index] = number <= Order.MAX and number or nil
    end

    return numbers
  end

  local assignedNumbers, isKept, lastKept = {}, {}, 0
  for index, level in ipairs(levels) do
    local number = Order.GetNumber(level)
    if number and (fixedNumbers[index] or number > lastKept) then
      isKept[index], assignedNumbers[index], lastKept = true, number, math.max(lastKept, number)
    end
  end

  local index, low = 1, 0
  while index <= count do
    if isKept[index] then
      low = math.max(low, assignedNumbers[index])
      index = index + 1
    else
      local after = index
      while after <= count and not isKept[after] do after = after + 1 end
      local high = after <= count and assignedNumbers[after] or (Order.MAX + 1)
      local gaps = after - index
      local step = math.min(Order.GAP, math.floor((high - low) / (gaps + 1)))
      if step >= 1 then
        for offset = 0, gaps - 1 do
          assignedNumbers[index + offset] = low + step * (offset + 1)
        end
      -- No room: number the whole level again. With one of the player's own groups on it, these get no new number
      elseif next(fixedNumbers) == nil then
        return NumberAll()
      end

      index = after
    end
  end

  return assignedNumbers
end

--[[
  Put one level's groups in the order they should have, without the skipped ones. TSM's numbers are the order, so a drag
  here or a new number in /tsm is never undone. Only a group with no number is placed by its job, after the last one
  whose job comes before it or is the same. Several just made go in the order they were made (`place`)
]]
---@param entries table[] { path, level, rank, skipped, place }
---@return table[]
local function OrderLevel(entries)
  local numberedEntries, looseEntries = {}, {}
  for _, entry in ipairs(entries) do
    if not entry.skipped then
      if Order.GetNumber(entry.level) then
        numberedEntries[#numberedEntries + 1] = entry
      else
        looseEntries[#looseEntries + 1] = entry
      end
    end
  end

  table.sort(numberedEntries, function(a, b)
    return Order.Compare(a.level, b.level)
  end)

  table.sort(looseEntries, function(a, b)
    if a.rank ~= b.rank then
      return a.rank < b.rank
    end

    if a.place and b.place and a.place ~= b.place then
      return a.place < b.place
    end

    return Order.Compare(a.level, b.level)
  end)

  local result = numberedEntries
  for _, entry in ipairs(looseEntries) do
    local place = 0
    for index, placedEntry in ipairs(result) do
      if placedEntry.rank <= entry.rank then
        place = index
      end
    end

    table.insert(result, place + 1, entry)
  end

  return result
end

--[[
  Work out the renames that number RoboTools' groups: { renames = { { from, to, made } } }, to apply in order. Parents
  come first, and each `from` already has its parent's new name. The player's own top-level groups, and what's in them,
  are never renamed: ours take the numbers they leave free. The one exception is a top-level group just made in our
  windows. made = true: a group just made there, numbered last on its level in the reload that makes it, so the check
  after that finds nothing
]]
---@return table plan
function Order.PlanOrder()
  local children = {}
  for _, path in ipairs(FileSystem.GetFolderPaths()) do
    if type(path) == "string" then
      local parent = FileSystem.GetParent(path)
      children[parent] = children[parent] or {}
      table.insert(children[parent], path)
    end
  end

  local plan = { renames = {} }
  local separator = TSM.GROUP_SEPARATOR
  local function Join(parent, level)
    return parent == "" and level or (parent .. separator .. level)
  end

  local function PlanLevel(parent, parentNow)
    local entries = {}
    for _, path in ipairs(children[parent] or {}) do
      local rank = GetPathRank(path, parent == "")
      local level = GetLastLevel(path)
      -- The player's own group is left as it is, but the number it has is taken
      local left = parent == "" and rank == OWN_RANK
      entries[#entries + 1] = {
        path = path,
        level = level,
        rank = rank,
        made = rank == MADE_RANK,
        place = rank == MADE_RANK and TSM.GetWaitingGroupPlace(path) or nil,
        skipped = left and Order.GetNumber(level) == nil,
        fixed = left or nil,
      }
    end

    local plannedOrder = OrderLevel(entries)
    local levels, fixedNumbers = {}, {}
    for index, entry in ipairs(plannedOrder) do
      levels[index], fixedNumbers[index] = entry.level, entry.fixed
    end

    local numbers = AssignNumbers(levels, fixedNumbers)
    for index, entry in ipairs(plannedOrder) do
      entry.finalLevel = (numbers[index] and not entry.fixed) and Order.AddNumber(entry.level, numbers[index])
        or entry.level
      if entry.finalLevel ~= entry.level then
        plan.renames[#plan.renames + 1] = {
          from = Join(parentNow, entry.level),
          to = Join(parentNow, entry.finalLevel),
          made = entry.made or nil,
        }
      end
    end

    for _, entry in ipairs(plannedOrder) do
      if not entry.fixed then
        PlanLevel(entry.path, Join(parentNow, entry.finalLevel))
      end
    end
  end

  PlanLevel("", "")
  return plan
end

--[[
  Get the names for new groups at a level where nothing may be renamed: RT Setup's, for a TSM profile that can hold a
  copy of the player's groups (Core.DNSGroup.PlanBuild). Each is placed by its job and takes a number its neighbours
  leave free, or keeps its plain name when there's none. Groups there without a number don't count: TSM lists those
  last anyway
]]
---@param isTop boolean the top level (below it a group of the player's keeps its place: ours go after theirs)
---@param existingGroups { level: string, role: string|nil }[] the level's groups now, each one's last level and job
---@param addedGroups { name: string, role: string }[] the groups to make, by plain name and job
---@return string[] levels the level name for each added group, in the same order
function Order.GetFreeLevels(isTop, existingGroups, addedGroups)
  local function GetRoleRank(role) return RANK_OF_ROLE[role or ""] end
  local entries, fixedNumbers = {}, {}
  for _, group in ipairs(existingGroups) do
    if Order.GetNumber(group.level) then
      entries[#entries + 1] =
        { level = group.level, rank = GetRoleRank(group.role) or (isTop and OWN_RANK or 0), fixed = true }
    end
  end

  for index, group in ipairs(addedGroups) do
    entries[#entries + 1] = { level = group.name, rank = GetRoleRank(group.role) or MADE_RANK, added = index }
  end

  local plannedOrder = OrderLevel(entries)
  local levels = {}
  for index, entry in ipairs(plannedOrder) do
    levels[index], fixedNumbers[index] = entry.level, entry.fixed
  end

  local numbers, result = AssignNumbers(levels, fixedNumbers), {}
  for index, entry in ipairs(plannedOrder) do
    if entry.added then
      result[entry.added] = numbers[index] and Order.AddNumber(entry.level, numbers[index]) or entry.level
    end
  end

  return result
end

--[[
  Moving a group among its siblings: a drag in RT Group Picker or on RT Bags' page. It takes a number between its new
  neighbours, so one drag is one rename while there's room. With no room the level is numbered again, the player's own
  groups too. Siblings after it with no number stay as they are (the player said No to numbering), because TSM lists
  them last anyway.
]]

--- List a group's siblings, itself included, in the order they're shown, and get its place among them
local function GetSiblings(path)
  local parent = FileSystem.GetParent(path)
  local siblings = {}
  for _, otherPath in ipairs(FileSystem.GetFolderPaths()) do
    if type(otherPath) == "string" and FileSystem.GetParent(otherPath) == parent then
      siblings[#siblings + 1] = otherPath
    end
  end

  table.sort(siblings, function(a, b)
    return Order.Compare(GetLastLevel(a), GetLastLevel(b))
  end)

  local place
  for index, otherPath in ipairs(siblings) do
    if otherPath == path then
      place = index
    end
  end

  return siblings, place, parent
end

--- Get the siblings' order with `path` moved next to `besidePath`, or nil and why not. No why = it's already there
local function GetReordered(path, besidePath, isBelow)
  if type(path) ~= "string" or type(besidePath) ~= "string" then
    return nil, "Nothing to move."
  end

  local siblings, place, parent = GetSiblings(path)
  if not place then
    return nil, Core.Config.WHY_GROUP_GONE
  end

  if besidePath == path then
    return nil
  end

  if FileSystem.GetParent(besidePath) ~= parent then
    return nil, "A group only moves among the groups beside it."
  end

  local order = {}
  for _, otherPath in ipairs(siblings) do
    if otherPath ~= path then
      order[#order + 1] = otherPath
    end
  end

  local target
  for index, otherPath in ipairs(order) do
    if otherPath == besidePath then
      target = isBelow and index + 1 or index
    end
  end

  if not target then
    return nil, Core.Config.WHY_GROUP_GONE
  end

  table.insert(order, target, path)
  if target == place then
    return nil
  end

  return order, target
end

--- Check whether `path` can move right before `besidePath`, or right after with `isBelow`. No why = it's already there
---@param path string
---@param besidePath string a group with the same parent
---@param isBelow boolean|nil
---@return boolean can, string|nil why (nil when it's already there)
function Order.CanMove(path, besidePath, isBelow)
  local order, reason = GetReordered(path, besidePath, isBelow)
  return order ~= nil, reason
end

--[[
  Move `path` right before `besidePath`, or right after it with `isBelow`, as waiting renames. Gets how many were
  queued, why it stopped, and the renames { { from, to } }, so the caller can carry what it keeps by path to the new
  names
]]
---@param path string
---@param besidePath string
---@param isBelow boolean|nil
---@return integer queued, string|nil reason, table renames
function Order.Move(path, besidePath, isBelow)
  local order, target = GetReordered(path, besidePath, isBelow)
  if not order then
    return 0, target, {}
  end

  -- Up to the moved group, and the numbered ones after it
  local levels, count = {}, #order
  for index = target + 1, #order do
    if not Order.GetNumber(GetLastLevel(order[index])) then
      count = index - 1
      break
    end
  end

  for index = 1, count do
    local level = GetLastLevel(order[index])
    -- Its old number would get the others renamed
    levels[index] = index == target and Order.GetPlainName(level) or level
  end

  local numbers = AssignNumbers(levels)
  local plan = { renames = {} }
  local separator, parent = TSM.GROUP_SEPARATOR, FileSystem.GetParent(path)
  for index = 1, count do
    local level = GetLastLevel(order[index])
    local wantedLevel = numbers[index] and Order.AddNumber(level, numbers[index]) or level
    if wantedLevel ~= level then
      plan.renames[#plan.renames + 1] =
        { from = order[index], to = parent == "" and wantedLevel or (parent .. separator .. wantedLevel) }
    end
  end

  local queuedCount, reason = Order.Apply(plan)
  local doneRenames = {}
  for index = 1, queuedCount do doneRenames[index] = plan.renames[index] end
  return queuedCount, reason, doneRenames
end

--- Queue a plan's renames, in order. The first one that can't be stops it, and the ones before it wait like any change
---@param plan table from Order.PlanOrder
---@return integer queued, string|nil reason
function Order.Apply(plan)
  local queuedCount = 0
  for _, rename in ipairs(plan.renames) do
    local isRenamed, reason = FileSystem.RenameFolder(rename.from, GetLastLevel(rename.to), true)
    if not isRenamed then
      return queuedCount, reason
    end

    queuedCount = queuedCount + 1
  end

  return queuedCount
end
