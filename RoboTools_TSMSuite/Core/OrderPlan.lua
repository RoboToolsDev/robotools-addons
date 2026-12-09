-- RoboToolsCore, back end: numbering TSM's groups (ADR 0020). `Order.Plan` works out which groups would be renamed to
-- carry their place (`010 - Equipment`) and nothing else: it never deletes, never merges and never writes.
-- `Order.Apply` queues those renames as waiting changes (Core.FileSystem: backup first, kept only by Confirm & Reload).
-- The default order of the top level (the shape, ADR 0022): Equipment, Suggest, Other, Quest, the player's own groups
-- (A to Z among themselves; item class groups an earlier build made count as theirs), Junk, Full Inventory, Keys. Below
-- the top level a group keeps the order it has (the numbered ones by number, then A to Z; Suggest's parts in theirs:
-- Vendor, Disenchant, AH), so one move or one new group changes one name when a gap is left.

local _, ns = ...
local Core = ns.Core
local TSM, FileSystem, Order = Core.TSM, Core.FileSystem, Core.Order

local OWN_RANK = 5 -- the rank of a top-level group with no job: the player's own
local MADE_RANK = 99 -- a group with no job just made in a RoboTools window: after the last group (UAT 1zb r11 step 12)
-- Where a group with a job goes by default: the top level's, then Suggest's parts (ranked among themselves). Only a
-- group with no number yet is placed by this (ADR 0020: TSM's numbers are the order).
local RANK_OF_ROLE = { equipment = 1, suggest = 2, other = 3, quest = 4, junk = 6, inventory = 7, key = 8,
  vendor = 1, de = 2, ah = 3 }

-- Where a group goes by its job. A top-level group with none is the player's own (an item class group an earlier
-- build made counts as theirs, ADR 0021); below the top level one with none keeps its place (0).
---@param path string
---@param isTop boolean
---@return integer rank, integer sub
local function RoleRank(path, isTop)
  local rank = RANK_OF_ROLE[FileSystem.FolderAttr(path, FileSystem.ROLE_ATTR) or ""]
  if rank then return rank, 0 end
  -- (one the player just made here, waiting for the reload: it goes where the Picker shows it, after the last group)
  if TSM.IsGroupWaiting(path) then return MADE_RANK, 0 end
  return isTop and OWN_RANK or 0, 0
end

local function LastLevel(path)
  local levels = TSM.GroupLevels(path)
  return levels[#levels] or path
end

-- The numbers for one level's groups, in the order they should have (a list of their names as TSM has them). A group
-- whose number already fits keeps it; the ones without one (or out of order) get a number in the gap between their
-- neighbours; with no gap left the whole level is numbered again, in gaps of 10 (closer when there are many).
-- Returns a number per group (nil = left unnumbered: past the last number).
---@param levels string[]
---@return (integer|nil)[]
local function AssignNumbers(levels)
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
    if number and number > lastKept then
      kept[index], assigned[index], lastKept = true, number, number
    end
  end
  local index = 1
  while index <= count do
    if kept[index] then
      index = index + 1
    else
      local after = index
      while after <= count and not kept[after] do after = after + 1 end
      local low = index > 1 and assigned[index - 1] or 0
      local high = after <= count and assigned[after] or (Order.MAX + 1)
      local gaps = after - index
      local step = math.min(Order.GAP, math.floor((high - low) / (gaps + 1)))
      if step < 1 then return NumberAll() end
      for offset = 0, gaps - 1 do assigned[index + offset] = low + step * (offset + 1) end
      index = after
    end
  end
  return assigned
end

-- One level's groups in the order they should have (the skipped ones left out). TSM's numbers are the order (ADR 0020
-- amended 2026-12-08, UAT 1zb r5): the numbered groups keep their places, by number, so a drag in RoboTools or a
-- renumber in /tsm is never undone. Only a group with no number yet is placed by its job: right after the last group
-- whose job comes before or with its own (Equipment, Quest, the player's own, Keys), so a fresh profile still gets
-- the default order and a new group of the player's lands after their others.
---@param entries table[] { path, level, rank, sub, skipped }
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
    if a.sub ~= b.sub then return a.sub < b.sub end
    return Order.Compare(a.level, b.level)
  end)
  local result = numbered
  for _, entry in ipairs(loose) do
    local place = 0
    for index, placed in ipairs(result) do
      if placed.rank < entry.rank or (placed.rank == entry.rank and placed.sub <= entry.sub) then place = index end
    end
    table.insert(result, place + 1, entry)
  end
  return result
end

-- The renames that would number every group (the ones in `opts.skipOwn` aside): { renames = { { from, to, own } ... },
-- own = the player's own top-level groups that would be renamed }. Parents come before the groups in them, and each
-- `from` is the path the group has by the time its turn comes (its parents already renamed), so the list can be
-- applied in order. opts.skipOwn = true: the player said No to numbering their own groups, so those (and everything
-- in them) are left as they are. A group just made in a RoboTools window (waiting for the reload) is never skipped
-- and goes after the last group of its level: the reload that makes it numbers it there, so the check after that
-- reload finds nothing to rename (UAT 1zb r11 step 12).
---@param opts { skipOwn: boolean|nil }|nil
---@return table plan
function Order.Plan(opts)
  opts = opts or {}
  local children = {}
  for _, path in ipairs(FileSystem.FolderPaths()) do
    if type(path) == "string" then
      local parent = FileSystem.Parent(path)
      children[parent] = children[parent] or {}
      table.insert(children[parent], path)
    end
  end
  local plan = { renames = {}, own = {} }
  local separator = TSM.GROUP_SEPARATOR
  local function Join(parent, level) return parent == "" and level or (parent .. separator .. level) end
  local function PlanLevel(parent, parentNow)
    local entries = {}
    for _, path in ipairs(children[parent] or {}) do
      local rank, sub = RoleRank(path, parent == "")
      entries[#entries + 1] = { path = path, level = LastLevel(path), rank = rank, sub = sub,
        skipped = opts.skipOwn and parent == "" and rank == OWN_RANK, made = rank == MADE_RANK }
    end
    local planned = OrderLevel(entries)
    local levels = {}
    for index, entry in ipairs(planned) do levels[index] = entry.level end
    local numbers = AssignNumbers(levels)
    for index, entry in ipairs(planned) do
      entry.finalLevel = numbers[index] and Order.WithNumber(entry.level, numbers[index]) or entry.level
      if entry.finalLevel ~= entry.level then
        local own = (entry.rank == OWN_RANK or entry.made) and parent == ""
        plan.renames[#plan.renames + 1] = { from = Join(parentNow, entry.level), to = Join(parentNow, entry.finalLevel),
          own = own or nil, made = entry.made or nil }
        if own and not entry.made then plan.own[#plan.own + 1] = entry.path end
      end
    end
    for _, entry in ipairs(planned) do PlanLevel(entry.path, Join(parentNow, entry.finalLevel)) end
  end
  PlanLevel("", "")
  return plan
end

-- ============================================================================
-- Moving one group among its siblings (a drag in the Group Picker or on the RT Bags page): the moved
-- group takes a number in the gap at its new place, so one drag is one rename while there's room. With no gap the
-- level is numbered again up to the moved group; siblings after it that have no number (the player said No to
-- numbering theirs) stay as they are, since they sort after every numbered one anyway. Any group moves, Equipment,
-- Quest and Keys included (Robot 2026-12-08): the new order is TSM's, and the picker and the bags follow it (ADR 0020).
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
  if not place then return nil, "That group isn't there any more." end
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
  if not target then return nil, "That group isn't there any more." end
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
-- changes (backup first, kept only by Resync and reload). Returns how many were queued, why it stopped (nil when all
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
