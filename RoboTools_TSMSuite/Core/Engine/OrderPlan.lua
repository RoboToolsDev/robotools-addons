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

local function GetRoleRank(role)
  return RANK_OF_ROLE[role or ""]
end

--- Get where a group goes by its job. 0 = it keeps its place
---@param path string
---@param isTop boolean
---@return integer rank
local function GetPathRank(path, isTop)
  local rank = GetRoleRank(FileSystem.GetGroupAttr(path, FileSystem.ROLE_ATTR))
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

--- Work out numbers for a whole level from the start, in gaps of 10, or less when there isn't room
local function CalculateEvenNumbers(count)
  local step = math.min(Order.GAP, math.floor(Order.MAX / math.max(count, 1)))
  local numbers = {}
  for index = 1, count do
    local number = math.max(step, 1) * index
    numbers[index] = number <= Order.MAX and number or nil
  end

  return numbers
end

--- Get the numbers that can stay: each one higher than the last kept one, and every one of the player's own groups
local function GetKeptNumbers(levels, fixedNumbers)
  local keptNumbers, lastKept = {}, 0
  for index, level in ipairs(levels) do
    local number = Order.GetNumber(level)
    if number and (fixedNumbers[index] or number > lastKept) then
      keptNumbers[index], lastKept = number, math.max(lastKept, number)
    end
  end

  return keptNumbers
end

--- Number the places from first to last with room between low and high. false = there's no room
local function FillGap(numbers, first, last, low, high)
  local step = math.min(Order.GAP, math.floor((high - low) / (last - first + 2)))
  if step < 1 then
    return false
  end

  for place = first, last do
    numbers[place] = low + step * (place - first + 1)
  end
  return true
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
  local numbers = GetKeptNumbers(levels, fixedNumbers)

  local index, low = 1, 0
  while index <= count do
    if numbers[index] then
      low = math.max(low, numbers[index])
      index = index + 1
    else
      local after = index
      while after <= count and not numbers[after] do after = after + 1 end
      local high = after <= count and numbers[after] or (Order.MAX + 1)

      -- No room: number the whole level again. With one of the player's own groups on it, these get no new number
      if not FillGap(numbers, index, after - 1, low, high) and next(fixedNumbers) == nil then
        return CalculateEvenNumbers(count)
      end

      index = after
    end
  end

  return numbers
end

--- Check whether group a goes before group b when neither has a number: by job, then by when it was made
local function IsEarlierUnnumbered(a, b)
  if a.rank ~= b.rank then
    return a.rank < b.rank
  end

  if a.place and b.place and a.place ~= b.place then
    return a.place < b.place
  end

  return Order.IsBefore(a.level, b.level)
end

--- Put a group with no number after the last one whose job comes before its own, or is the same
local function InsertByRank(orderedEntries, entry)
  local place = 0
  for index, placedEntry in ipairs(orderedEntries) do
    if placedEntry.rank <= entry.rank then
      place = index
    end
  end

  table.insert(orderedEntries, place + 1, entry)
end

--[[
  Put one level's groups in the order they should have, without the skipped ones. TSM's numbers are the order, so a drag
  here or a new number in /tsm is never undone. Only a group with no number is placed by its job, after the last one
  whose job comes before it or is the same. Several just made go in the order they were made (`place`).
]]
---@param entries table[] { path, level, rank, isSkipped, place }
---@return table[]
local function OrderLevel(entries)
  local numberedEntries, looseEntries = {}, {}
  for _, entry in ipairs(entries) do
    if not entry.isSkipped then
      if Order.GetNumber(entry.level) then
        numberedEntries[#numberedEntries + 1] = entry
      else
        looseEntries[#looseEntries + 1] = entry
      end
    end
  end

  table.sort(numberedEntries, function(a, b)
    return Order.IsBefore(a.level, b.level)
  end)

  table.sort(looseEntries, IsEarlierUnnumbered)
  for _, entry in ipairs(looseEntries) do
    InsertByRank(numberedEntries, entry)
  end

  return numberedEntries
end

--- Get a level's name with its new number, or as it is when there's none for it
local function GetNumberedLevel(level, number)
  if not number then
    return level
  end

  return Order.AddNumber(level, number)
end

--- Pick the numbers for one level's entries, already in their order
local function AssignEntryNumbers(orderedEntries)
  local levels, fixedNumbers = {}, {}
  for index, entry in ipairs(orderedEntries) do
    levels[index], fixedNumbers[index] = entry.level, entry.isFixed
  end

  return AssignNumbers(levels, fixedNumbers)
end

--- List the groups right under each parent, as { [parent] = { path } }. "" is the top level
local function GetGroupsByParent()
  local children = {}
  for _, path in ipairs(FileSystem.GetGroupPaths()) do
    if type(path) == "string" then
      local parent = FileSystem.GetParent(path)
      children[parent] = children[parent] or {}
      table.insert(children[parent], path)
    end
  end

  return children
end

local function JoinPath(parent, level)
  return parent == "" and level or (parent .. TSM.GROUP_SEPARATOR .. level)
end

--- Create what numbering needs to know about one group
local function CreateEntry(path, isTop)
  local rank = GetPathRank(path, isTop)
  local level = GetLastLevel(path)
  -- The player's own group is left as it is, but the number it has is taken
  local isPlayers = isTop and rank == OWN_RANK

  return {
    path = path,
    level = level,
    rank = rank,
    isMade = rank == MADE_RANK,
    place = rank == MADE_RANK and TSM.GetWaitingGroupPlace(path) or nil,
    isSkipped = isPlayers and Order.GetNumber(level) == nil,
    isFixed = isPlayers or nil,
  }
end

--- Number one level's entries and add the renames that takes. parentNow is the parent's path once it's renamed
local function AddRenames(plan, orderedEntries, parentNow)
  local numbers = AssignEntryNumbers(orderedEntries)
  for index, entry in ipairs(orderedEntries) do
    entry.finalLevel = entry.level
    if not entry.isFixed then
      entry.finalLevel = GetNumberedLevel(entry.level, numbers[index])
    end

    if entry.finalLevel ~= entry.level then
      plan.renames[#plan.renames + 1] = {
        from = JoinPath(parentNow, entry.level),
        to = JoinPath(parentNow, entry.finalLevel),
        isMade = entry.isMade or nil,
      }
    end
  end
end

--- Plan the renames for one parent's groups, then for the groups inside each
local function PlanLevel(plan, children, parent, parentNow)
  local entries = {}
  for _, path in ipairs(children[parent] or {}) do
    entries[#entries + 1] = CreateEntry(path, parent == "")
  end

  local orderedEntries = OrderLevel(entries)
  AddRenames(plan, orderedEntries, parentNow)
  for _, entry in ipairs(orderedEntries) do
    if not entry.isFixed then
      PlanLevel(plan, children, entry.path, JoinPath(parentNow, entry.finalLevel))
    end
  end
end

--[[
  Work out the renames that number RoboTools' groups: { renames = { { from, to, isMade } } }, to apply in order. Parents
  come first, and each `from` already has its parent's new name. The player's own top-level groups, and what's in them,
  are never renamed: ours take the numbers they leave free. The one exception is a top-level group just made in our
  windows. isMade = true: a group just made there, numbered last on its level in the reload that makes it, so the check
  after that finds nothing.
]]
---@return table plan
function Order.PlanOrder()
  local plan = { renames = {} }
  PlanLevel(plan, GetGroupsByParent(), "", "")
  return plan
end

--[[
  Get the names for new groups at a level where nothing may be renamed: RT Setup's, for a TSM profile that can hold a
  copy of the player's groups (Core.DNSGroup.PlanBuild). Each is placed by its job and takes a number its neighbours
  leave free, or keeps its plain name when there's none. Groups there without a number don't count: TSM lists those
  last anyway.
]]
---@param isTop boolean the top level (below it a group of the player's keeps its place: ours go after theirs)
---@param existingGroups { level: string, role: string|nil }[] the level's groups now, each one's last level and job
---@param addedGroups { name: string, role: string }[] the groups to make, by plain name and job
---@return string[] levels the level name for each added group, in the same order
function Order.GetFreeLevels(isTop, existingGroups, addedGroups)
  local entries, defaultRank = {}, isTop and OWN_RANK or 0
  for _, group in ipairs(existingGroups) do
    if Order.GetNumber(group.level) then
      entries[#entries + 1] = { level = group.level, rank = GetRoleRank(group.role) or defaultRank, isFixed = true }
    end
  end

  for index, group in ipairs(addedGroups) do
    entries[#entries + 1] = { level = group.name, rank = GetRoleRank(group.role) or MADE_RANK, addedIndex = index }
  end

  local orderedEntries = OrderLevel(entries)
  local numbers, levelNames = AssignEntryNumbers(orderedEntries), {}
  for index, entry in ipairs(orderedEntries) do
    if entry.addedIndex then
      levelNames[entry.addedIndex] = GetNumberedLevel(entry.level, numbers[index])
    end
  end

  return levelNames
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
  for _, otherPath in ipairs(FileSystem.GetGroupPaths()) do
    if type(otherPath) == "string" and FileSystem.GetParent(otherPath) == parent then
      siblings[#siblings + 1] = otherPath
    end
  end

  table.sort(siblings, function(a, b)
    return Order.IsBefore(GetLastLevel(a), GetLastLevel(b))
  end)

  local place
  for index, otherPath in ipairs(siblings) do
    if otherPath == path then
      place = index
    end
  end

  return siblings, place, parent
end

--- Find the place in the order right before a path, or right after it. A path can be listed twice: the last one counts
local function FindInsertPlace(order, besidePath, isBelow)
  local place
  for index, otherPath in ipairs(order) do
    if otherPath == besidePath then
      place = isBelow and index + 1 or index
    end
  end

  return place
end

--[[
  Get the siblings' order with `path` moved next to `besidePath`, and its place in it. With no order, the third value
  is why not. No why = it's already there.
]]
local function GetReorderedSiblings(path, besidePath, isBelow)
  if type(path) ~= "string" or type(besidePath) ~= "string" then
    return nil, nil, "Nothing to move."
  end

  local siblings, place, parent = GetSiblings(path)
  if not place then
    return nil, nil, Core.Config.WHY_GROUP_GONE
  end

  if besidePath == path then
    return nil
  end

  if FileSystem.GetParent(besidePath) ~= parent then
    return nil, nil, "A group only moves among the groups beside it."
  end

  local order = {}
  for _, otherPath in ipairs(siblings) do
    if otherPath ~= path then
      order[#order + 1] = otherPath
    end
  end

  local target = FindInsertPlace(order, besidePath, isBelow)
  if not target then
    return nil, nil, Core.Config.WHY_GROUP_GONE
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
  local order, _, reason = GetReorderedSiblings(path, besidePath, isBelow)
  return order ~= nil, reason
end

--- Count the groups a move can number: up to the moved one, and the numbered ones right after it
local function CountGroupsToNumber(order, target)
  for index = target + 1, #order do
    if not Order.GetNumber(GetLastLevel(order[index])) then
      return index - 1
    end
  end

  return #order
end

--- Work out the renames that give a level its new order
local function PlanMoveRenames(order, target, parent)
  local levels, count = {}, CountGroupsToNumber(order, target)
  for index = 1, count do
    local level = GetLastLevel(order[index])
    -- Its old number would get the others renamed
    levels[index] = index == target and Order.GetPlainName(level) or level
  end

  local numbers = AssignNumbers(levels)
  local plan = { renames = {} }
  for index = 1, count do
    local level = GetLastLevel(order[index])
    local wantedLevel = GetNumberedLevel(level, numbers[index])
    if wantedLevel ~= level then
      plan.renames[#plan.renames + 1] = { from = order[index], to = JoinPath(parent, wantedLevel) }
    end
  end

  return plan
end

--[[
  Move `path` right before `besidePath`, or right after it with `isBelow`, as waiting renames. Gives how many were
  queued, why it stopped, and the renames { { from, to } }, so the caller can carry what it keeps by path to the new
  names.
]]
---@param path string
---@param besidePath string
---@param isBelow boolean|nil
---@return integer queued, string|nil reason, table renames
function Order.Move(path, besidePath, isBelow)
  local order, target, reason = GetReorderedSiblings(path, besidePath, isBelow)
  if not order then
    return 0, reason, {}
  end

  local plan = PlanMoveRenames(order, target, FileSystem.GetParent(path))
  local queuedCount, applyReason = Order.Apply(plan)
  local doneRenames = {}
  for index = 1, queuedCount do doneRenames[index] = plan.renames[index] end

  return queuedCount, applyReason, doneRenames
end

--- Queue a plan's renames, in order. The first one that can't be stops it, and the ones before it wait like any change
---@param plan table from Order.PlanOrder
---@return integer queued, string|nil reason
function Order.Apply(plan)
  local queuedCount = 0
  for _, rename in ipairs(plan.renames) do
    local isRenamed, reason = FileSystem.RenameGroup(rename.from, GetLastLevel(rename.to), true)
    if not isRenamed then
      return queuedCount, reason
    end

    queuedCount = queuedCount + 1
  end

  return queuedCount
end
