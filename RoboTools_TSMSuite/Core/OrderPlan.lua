-- RoboToolsCore, back end: numbering TSM's groups (ADR 0020). `Order.Plan` works out which groups would be renamed
-- to carry their place (`010 - Equipment`) and nothing else: it never deletes, never merges and never writes.
-- `Order.Apply` queues those renames as waiting changes (Core.FileSystem: backup first, kept only by Confirm &
-- Reload). The default order of the top level (Robot 2026-12-07): Equipment, the item class groups in the game's
-- class order, Quest, the player's own groups (A to Z among themselves), Keys last. Below the top level a group
-- keeps the order it has (the numbered ones by number, then A to Z), so one move or one new group changes one name
-- when a gap is left.

local _, ns = ...
local Core = ns.Core
local TSM, FileSystem, Order = Core.TSM, Core.FileSystem, Core.Order

local CLASS_PREFIX = "class:"
local OWN_RANK = 4 -- the rank of a group with no job: the player's own

-- Where a top-level group goes by its job: 1 Equipment, 2 item classes (by class ID), 3 Quest, 4 the player's own,
-- 5 Keys
---@param path string
---@return integer rank, integer sub
local function TopRank(path)
  local role = FileSystem.FolderAttr(path, FileSystem.ROLE_ATTR)
  if role == "equipment" then return 1, 0 end
  if role == "quest" then return 3, 0 end
  if role == "key" then return 5, 0 end
  if type(role) == "string" and role:sub(1, #CLASS_PREFIX) == CLASS_PREFIX then
    return 2, tonumber(role:sub(#CLASS_PREFIX + 1)) or 99
  end
  return OWN_RANK, 0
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

-- The renames that would number every group (the ones in `opts.skipOwn` aside): { renames = { { from, to, own } ... },
-- own = the player's own top-level groups that would be renamed }. Parents come before the groups in them, and each
-- `from` is the path the group has by the time its turn comes (its parents already renamed), so the list can be
-- applied in order. opts.skipOwn = true: the player said No to numbering their own groups, so those (and everything
-- in them) are left as they are.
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
      local rank, sub = 0, 0
      if parent == "" then rank, sub = TopRank(path) end
      entries[#entries + 1] = { path = path, level = LastLevel(path), rank = rank, sub = sub,
        skipped = opts.skipOwn and parent == "" and rank == OWN_RANK }
    end
    table.sort(entries, function(a, b)
      if a.rank ~= b.rank then return a.rank < b.rank end
      if a.sub ~= b.sub then return a.sub < b.sub end
      return Order.Compare(a.level, b.level)
    end)
    local planned = {}
    for _, entry in ipairs(entries) do
      if not entry.skipped then planned[#planned + 1] = entry end
    end
    local levels = {}
    for index, entry in ipairs(planned) do levels[index] = entry.level end
    local numbers = AssignNumbers(levels)
    for index, entry in ipairs(planned) do
      entry.finalLevel = numbers[index] and Order.WithNumber(entry.level, numbers[index]) or entry.level
      if entry.finalLevel ~= entry.level then
        plan.renames[#plan.renames + 1] = { from = Join(parentNow, entry.level), to = Join(parentNow, entry.finalLevel),
          own = entry.rank == OWN_RANK and parent == "" or nil }
        if entry.rank == OWN_RANK and parent == "" then plan.own[#plan.own + 1] = entry.path end
      end
    end
    for _, entry in ipairs(planned) do PlanLevel(entry.path, Join(parentNow, entry.finalLevel)) end
  end
  PlanLevel("", "")
  return plan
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
