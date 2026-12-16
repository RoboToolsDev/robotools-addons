-- RoboToolsCore, back end: numbering TSM's groups. `Order.Plan` works out which groups would be renamed to
-- carry their place (`010 - Equipment`) and nothing else: it never deletes, never merges and never writes.
-- `Order.Apply` queues those renames as waiting changes (Core.FileSystem: backup first, kept only by Sync).
-- The default order of the top level: Equipment, Suggest, Other, Quest, the player's own groups
-- (A to Z among themselves; item class groups an earlier build made count as theirs), Junk, Full Inventory, Keys. Below
-- the top level a group keeps the order it has (the numbered ones by number, then A to Z; Suggest's parts in theirs:
-- Vendor, Disenchant, AH), so one move or one new group changes one name when a gap is left.

local _, ns = ...
local Core = ns.Core
local TSM, FileSystem, Order = Core.TSM, Core.FileSystem, Core.Order

local OWN_RANK = 5 -- the rank of a top-level group with no job: the player's own
local MADE_RANK = 99 -- a group with no job just made in a RoboTools window: after the last group
-- Where a group with a job goes by default: the top level's, then Suggest's parts (ranked among themselves). Only a
-- group with no number yet is placed by this: once a group has a number, TSM's numbers are the order.
local RANK_OF_ROLE = { equipment = 1, suggest = 2, other = 3, quest = 4, junk = 6, inventory = 7, key = 8,
  vendor = 1, de = 2, ah = 3 }

-- The top level's default order, as the ranks its places have (the player's own groups, OWN_RANK, sit between the
-- fourth and the fifth)
local TOP_ROLES = { "equipment", "suggest", "other", "quest", "junk", "inventory", "key" }

-- The ranks for the top level's jobs in an order the player picked (the setup's RT Bags step): the job in the n-th
-- place takes the rank the n-th place has by default, so the player's own groups stay between the fourth and the
-- fifth. nil for anything but each top-level job once.
---@param roles string[]
---@return table<string, integer>|nil rankOf
function Order.RanksFor(roles)
  if type(roles) ~= "table" or #roles ~= #TOP_ROLES then return nil end
  local rankOf = {}
  for place, role in ipairs(roles) do
    if rankOf[role] or not RANK_OF_ROLE[role] then return nil end
    rankOf[role] = RANK_OF_ROLE[TOP_ROLES[place]]
  end
  for _, role in ipairs(TOP_ROLES) do
    if not rankOf[role] then return nil end
  end
  return rankOf
end

-- Where a group goes by its job. A top-level group with none is the player's own (an item class group an earlier
-- build made counts as theirs); below the top level one with none keeps its place (0).
---@param path string
---@param isTop boolean
---@return integer rank
local function RoleRank(path, isTop)
  local rank = RANK_OF_ROLE[FileSystem.FolderAttr(path, FileSystem.ROLE_ATTR) or ""]
  if rank then return rank end
  -- (one the player just made here, waiting for the reload: it goes where the Picker shows it, after the last group)
  if TSM.IsGroupWaiting(path) then return MADE_RANK end
  return isTop and OWN_RANK or 0
end

local function LastLevel(path)
  local levels = TSM.GroupLevels(path)
  return levels[#levels] or path
end

-- The numbers for one level's groups, in the order they should have (a list of their names as TSM has them). A group
-- whose number already fits keeps it; the ones without one (or out of order) get a number in the gap between their
-- neighbours; with no gap left the whole level is numbered again, in gaps of 10 (closer when there are many).
-- fixed = { [index] = true } for groups of the player's that are never renamed: each keeps its number whatever its
-- neighbours have, and when one is on the level nothing is numbered again: a group with no free number between its
-- neighbours stays unnumbered.
-- Returns a number per group (nil = left unnumbered: past the last number, or no free number).
---@param levels string[]
---@param fixed table<integer, boolean>|nil
---@return (integer|nil)[]
local function AssignNumbers(levels, fixed)
  fixed = fixed or {}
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
  local assigned, kept, lastKept = {}, {}, 0
  for index, level in ipairs(levels) do
    local number = Order.NumberOf(level)
    if number and (fixed[index] or number > lastKept) then
      kept[index], assigned[index], lastKept = true, number, math.max(lastKept, number)
    end
  end
  local index, low = 1, 0
  while index <= count do
    if kept[index] then
      low = math.max(low, assigned[index])
      index = index + 1
    else
      local after = index
      while after <= count and not kept[after] do after = after + 1 end
      local high = after <= count and assigned[after] or (Order.MAX + 1)
      local gaps = after - index
      local step = math.min(Order.GAP, math.floor((high - low) / (gaps + 1)))
      if step >= 1 then
        for offset = 0, gaps - 1 do assigned[index + offset] = low + step * (offset + 1) end
      elseif next(fixed) == nil then
        return NumberAll()
      end -- (else no free number here: these stay unnumbered, and the player's groups keep theirs)
      index = after
    end
  end
  return assigned
end

-- One level's groups in the order they should have (the skipped ones left out). TSM's numbers are the order: the
-- numbered groups keep their places, by number, so a drag in RoboTools or a
-- renumber in /tsm is never undone. Only a group with no number yet is placed by its job: right after the last group
-- whose job comes before or with its own (Equipment, Quest, the player's own, Keys), so a fresh profile still gets
-- the default order and a new group of the player's lands after their others. Several groups just made in a
-- RoboTools window go in the order they were made (`place`), the way the tree shows them.
---@param entries table[] { path, level, rank, skipped, place }
---@return table[]
local function OrderLevel(entries)
  local numbered, loose = {}, {}
  for _, entry in ipairs(entries) do
    if not entry.skipped then
      if Order.NumberOf(entry.level) then numbered[#numbered + 1] = entry else loose[#loose + 1] = entry end
    end
  end
  table.sort(numbered, function(a, b) return Order.Compare(a.level, b.level) end)
  table.sort(loose, function(a, b)
    if a.rank ~= b.rank then return a.rank < b.rank end
    if a.place and b.place and a.place ~= b.place then return a.place < b.place end
    return Order.Compare(a.level, b.level)
  end)
  local result = numbered
  for _, entry in ipairs(loose) do
    local place = 0
    for index, placed in ipairs(result) do
      if placed.rank <= entry.rank then place = index end
    end
    table.insert(result, place + 1, entry)
  end
  return result
end

-- The renames that would number RoboTools' groups: { renames = { { from, to, made } ... } }. Parents come before the
-- groups in them, and each `from` is the path the group has by the time its turn comes (its parents already renamed),
-- so the list can be applied in order. The player's own top-level groups (and everything in them) are never renamed
-- by it: a numbered one keeps its number, and ours take the numbers theirs leave free. A group just made in a
-- RoboTools window (waiting for the reload) is ours to number and goes after the last group of its level: the reload
-- that makes it numbers it there, so the check after that reload finds nothing to rename.
---@return table plan
function Order.Plan()
  local children = {}
  for _, path in ipairs(FileSystem.FolderPaths()) do
    if type(path) == "string" then
      local parent = FileSystem.Parent(path)
      children[parent] = children[parent] or {}
      table.insert(children[parent], path)
    end
  end
  local plan = { renames = {} }
  local separator = TSM.GROUP_SEPARATOR
  local function Join(parent, level) return parent == "" and level or (parent .. separator .. level) end
  local function PlanLevel(parent, parentNow)
    local entries = {}
    for _, path in ipairs(children[parent] or {}) do
      local rank = RoleRank(path, parent == "")
      local level = LastLevel(path)
      -- (a group of the player's: left as it is. One with a number still holds that number, so ours never take it)
      local left = parent == "" and rank == OWN_RANK
      entries[#entries + 1] = { path = path, level = level, rank = rank, made = rank == MADE_RANK,
        place = rank == MADE_RANK and TSM.WaitingGroupPlace(path) or nil,
        skipped = left and Order.NumberOf(level) == nil, fixed = left or nil }
    end
    local planned = OrderLevel(entries)
    local levels, fixed = {}, {}
    for index, entry in ipairs(planned) do levels[index], fixed[index] = entry.level, entry.fixed end
    local numbers = AssignNumbers(levels, fixed)
    for index, entry in ipairs(planned) do
      entry.finalLevel = (numbers[index] and not entry.fixed) and Order.WithNumber(entry.level, numbers[index])
        or entry.level
      if entry.finalLevel ~= entry.level then
        plan.renames[#plan.renames + 1] = { from = Join(parentNow, entry.level), to = Join(parentNow, entry.finalLevel),
          made = entry.made or nil }
      end
    end
    for _, entry in ipairs(planned) do
      if not entry.fixed then PlanLevel(entry.path, Join(parentNow, entry.finalLevel)) end
    end
  end
  PlanLevel("", "")
  return plan
end

-- The names new groups get at one level when nothing already there may be renamed (a write straight into the player's
-- own TSM profile, Core.DNSGroup.PlanInto): every numbered group there keeps its number, and each new one takes a
-- number its neighbours leave free, placed by its job like Order.Plan places a group with no number (Equipment,
-- Suggest, Other and Quest before the player's own groups, Junk, Full Inventory and Keys after them). With no free
-- number at its place a new group keeps its plain name. Groups there with no number are left out: TSM lists them after
-- every numbered one anyway. Changes nothing. rankOf (optional, from Order.RanksFor) places the top level's jobs in an
-- order the player picked instead of the default one.
---@param isTop boolean the top level (below it a group of the player's keeps its place: ours go after theirs)
---@param existing { level: string, role: string|nil }[] the level's groups now, each one's last level and job
---@param added { name: string, role: string }[] the groups to make, by plain name and job
---@param rankOf table<string, integer>|nil a job's rank, in place of the default one
---@return string[] levels the level name for each added group, in the same order
function Order.FreeLevels(isTop, existing, added, rankOf)
  local function RankOf(role) return rankOf and rankOf[role or ""] or RANK_OF_ROLE[role or ""] end
  local entries, fixed = {}, {}
  for _, group in ipairs(existing) do
    if Order.NumberOf(group.level) then
      entries[#entries + 1] = { level = group.level, rank = RankOf(group.role) or (isTop and OWN_RANK or 0),
        fixed = true }
    end
  end
  for index, group in ipairs(added) do
    entries[#entries + 1] = { level = group.name, rank = RankOf(group.role) or MADE_RANK, added = index }
  end
  local planned = OrderLevel(entries)
  local levels = {}
  for index, entry in ipairs(planned) do levels[index], fixed[index] = entry.level, entry.fixed end
  local numbers, result = AssignNumbers(levels, fixed), {}
  for index, entry in ipairs(planned) do
    if entry.added then
      result[entry.added] = numbers[index] and Order.WithNumber(entry.level, numbers[index]) or entry.level
    end
  end
  return result
end

-- ============================================================================
-- Moving one group among its siblings (a drag in the Group Picker or on the RT Bags page): the moved
-- group takes a number in the gap at its new place, so one drag is one rename while there's room. With no gap the
-- level is numbered again up to the moved group; siblings after it that have no number (the player said No to
-- numbering theirs) stay as they are, since they sort after every numbered one anyway. Any group moves, Equipment,
-- Quest and Keys included: the new order is TSM's, and the picker and the bags follow it.
-- ============================================================================

-- The group's siblings (itself included) in the order they're shown, and where it is among them
local function SiblingsOf(path)
  local parent = FileSystem.Parent(path)
  local siblings = {}
  for _, other in ipairs(FileSystem.FolderPaths()) do
    if type(other) == "string" and FileSystem.Parent(other) == parent then siblings[#siblings + 1] = other end
  end
  table.sort(siblings, function(a, b) return Order.Compare(LastLevel(a), LastLevel(b)) end)
  local place
  for index, other in ipairs(siblings) do
    if other == path then place = index end
  end
  return siblings, place, parent
end

-- The siblings in the order they'd have with `path` moved next to `beside` (below = after it), or nil + why not
local function Reordered(path, beside, below)
  if type(path) ~= "string" or type(beside) ~= "string" then return nil, "Nothing to move." end
  local siblings, place, parent = SiblingsOf(path)
  if not place then return nil, Core.Config.WHY_GROUP_GONE end
  if beside == path then return nil end
  if FileSystem.Parent(beside) ~= parent then return nil, "A group only moves among the groups beside it." end
  local order = {}
  for _, other in ipairs(siblings) do
    if other ~= path then order[#order + 1] = other end
  end
  local target
  for index, other in ipairs(order) do
    if other == beside then target = below and index + 1 or index end
  end
  if not target then return nil, Core.Config.WHY_GROUP_GONE end
  table.insert(order, target, path)
  if target == place then return nil end -- (where it already is)
  return order, target
end

-- Whether `path` can be moved next to `beside` (below = right after it, else right before it). Nothing changes.
---@param path string
---@param beside string a group with the same parent
---@param below boolean|nil
---@return boolean can, string|nil why (nil when it's already there)
function Order.CanMove(path, beside, below)
  local order, why = Reordered(path, beside, below)
  return order ~= nil, why
end

-- Moves `path` next to `beside` (below = right after it) by renaming the groups that need a new number, as waiting
-- changes (backup first, kept only by Sync). Returns how many were queued, why it stopped (nil when all
-- were, or when it was already there), and the renames { { from, to } ... } so the caller can carry what it keys by
-- path (open groups) over to the new names.
---@param path string
---@param beside string
---@param below boolean|nil
---@return integer queued, string|nil why, table renames
function Order.Move(path, beside, below)
  local order, target = Reordered(path, beside, below)
  if not order then return 0, target, {} end
  -- Up to the moved group, plus the numbered siblings after it (the unnumbered ones after it stay unnumbered)
  local levels, count = {}, #order
  for index = target + 1, #order do
    if not Order.NumberOf(LastLevel(order[index])) then count = index - 1 break end
  end
  for index = 1, count do
    local level = LastLevel(order[index])
    levels[index] = index == target and Order.PlainName(level) or level -- (its old number is no hint)
  end
  local numbers = AssignNumbers(levels)
  local plan = { renames = {} }
  local separator, parent = TSM.GROUP_SEPARATOR, FileSystem.Parent(path)
  for index = 1, count do
    local level = LastLevel(order[index])
    local wanted = numbers[index] and Order.WithNumber(level, numbers[index]) or level
    if wanted ~= level then
      plan.renames[#plan.renames + 1] = { from = order[index],
        to = parent == "" and wanted or (parent .. separator .. wanted) }
    end
  end
  local queued, why = Order.Apply(plan)
  local done = {}
  for index = 1, queued do done[index] = plan.renames[index] end
  return queued, why, done
end

-- Queues the plan's renames as waiting changes, in order (a backup is made first, by the first one). Stops at the
-- first one that can't be queued: what was queued before waits like any change, and Cancel takes it back. Never
-- deletes anything. Returns how many were queued, and why it stopped (nil when all were).
---@param plan table from Order.Plan
---@return integer queued, string|nil why
function Order.Apply(plan)
  local queued = 0
  for _, rename in ipairs(plan.renames) do
    local done, why = FileSystem.RenameFolder(rename.from, LastLevel(rename.to), true)
    if not done then return queued, why end
    queued = queued + 1
  end
  return queued
end
