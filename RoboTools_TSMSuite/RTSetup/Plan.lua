-- RT Setup: the plan of a write into TSM (RTSetup.lua is the module; this is part of it, split off Compare.lua and
-- Saves.lua by job). One walk over a setup's parts says, for each one, what is written where and how it merges,
-- and what is left out and why. The preview counts the plan (M.Preview) and Apply, Restore and Update TSM run it
-- (M.WritePlan), so "nothing to change" is said exactly when the write would change nothing in TSM's saved data:
-- the merge rules and the rule for a refused write each live once (Compare.lua's AddedFields and MergedGroup; the
-- core's TSM.WriteRefusal and TSM.KeepsOperationsFor).

local _, ns = ...
local Core, M = ns.Core, ns.RTSetup
local TSM = Core.TSM
local SetupKey, SetupPartOrNew, WriteRefusal = TSM.SetupKey, TSM.SetupPartOrNew, TSM.WriteRefusal
local MergedGroup, AddedFields = M.setupParts.MergedGroup, M.setupParts.AddedFields
local SourcesToRemove = M.setupParts.SourcesToRemove
local Same = Core.Same

local WHY_NO_MODULE = "this TSM doesn't have that module"

-- The parts that merge entry by entry (a merge writes only the entries that differ, and never removes one); the
-- gathering order is one list, written whole even when the rest merges
local MERGED_PARTS = { sources = true, sourceFormats = true, groups = true, items = true, operations = true }

-- Notes in the report that something wasn't written, and why (said in chat after the reload). Saved as
-- { name, why }.
local function Skip(report, name, why)
  report.skipped[#report.skipped + 1] = { name, why }
end

--- Notes in the report that a write was refused. The core's writes answer true, or false + why in plain words.
local function NoteWrite(report, name, written, whyNot)
  if not written then
    Skip(report, name, whyNot)
  end
end

-- The entries of `value` that a merge into `mine` would change, or nil when none would. Groups merge as
-- MergedGroup says (`shippedOperations` = the setup's operations by module); operations go module by module.
local function ChangedEntries(field, value, mine, shippedOperations)
  local changed = {}
  for name, entry in pairs(value) do
    if field == "groups" then
      local merged = MergedGroup(entry, mine[name], shippedOperations)
      if not Same(merged, mine[name]) then
        changed[name] = merged
      end
    elseif field == "operations" then
      local myModule = type(mine[name]) == "table" and mine[name] or {}
      local moduleChanged = {}
      for operationName, operation in pairs(type(entry) == "table" and entry or {}) do
        if not Same(myModule[operationName], operation) then
          moduleChanged[operationName] = operation
        end
      end

      if next(moduleChanged) then
        changed[name] = moduleChanged
      end
    elseif not Same(mine[name], entry) then
      changed[name] = entry
    end
  end

  return next(changed) and changed or nil
end

--- The preview's counts for the entries a merge writes into a part (`mine` = what the part holds before)
local function CountEntries(changes, field, entries, mine)
  for name, entry in pairs(entries) do
    local existing = mine[name]
    if field == "sources" then
      local sources = changes.sources
      if existing == nil then
        sources.new = sources.new + 1
      elseif M.IsOurSource(name, existing) then
        sources.updated = sources.updated + 1 -- (an old text of ours: not one of the player's)
      else
        sources.replaced[#sources.replaced + 1] = name
      end
    elseif field == "sourceFormats" then
      changes.formats = changes.formats + 1
    elseif field == "groups" then
      local groups = changes.groups
      if existing == nil then
        groups.new = groups.new + 1
      else
        groups.changed = groups.changed + 1
      end
    elseif field == "items" then
      local items = changes.items
      if existing == nil then
        items.new = items.new + 1
      else
        items.moved = items.moved + 1
      end
    elseif field == "operations" then
      local myModule = type(existing) == "table" and existing or {}
      for operationName in pairs(entry) do
        if myModule[operationName] == nil then
          changes.operations.new = changes.operations.new + 1
        else
          changes.operations.replaced[#changes.operations.replaced + 1] = name .. ": " .. operationName
        end
      end
    end
  end
end

--- An empty set of counts (M.Preview's shape)
local function NoChanges()
  return {
    sources = { new = 0, updated = 0, replaced = {}, removed = {}, kept = {} },
    groups = { new = 0, changed = 0 },
    items = { new = 0, moved = 0 },
    operations = { new = 0, replaced = {} },
    settings = { changed = {} },
    blocksOff = {},
    destroyFilter = false,
    formats = 0,
    gathering = false,
    total = 0,
    shape = { made = 0, taken = 0, renamed = {}, items = 0 },
    doNotSell = 0,
  }
end

--- A step that writes nothing, and why
local function SkipStep(plan, name, why)
  plan.steps[#plan.steps + 1] = { name = name, why = why }
end

-- A part that merges entry by entry (MERGED_PARTS): only the entries that would change are written; the whole part
-- is skipped when TSM keeps it as something that can't take them, and a module TSM has no operations for is left
-- out and named, as TSM.MergeOperations does
local function PlanMergedPart(plan, field, value, key, shippedOperations)
  local name = M.FIELD_NAMES[field]
  local current = SetupPartOrNew(field, plan.profile)
  local mine = type(current) == "table" and current or {}
  local entries = ChangedEntries(field, value, mine, shippedOperations)
  if not entries then
    return
  end

  local whyNot = WriteRefusal(current, entries, true)
  if whyNot then
    return SkipStep(plan, name, whyNot)
  end

  if field == "operations" then
    local modules = {}
    for module in pairs(entries) do modules[#modules + 1] = module end
    table.sort(modules)
    for _, module in ipairs(modules) do
      if not TSM.KeepsOperationsFor(current, module) then
        SkipStep(plan, module .. " operations", WHY_NO_MODULE)
        entries[module] = nil
      end
    end

    if not next(entries) then
      return
    end
  end

  plan.steps[#plan.steps + 1] = { part = field, name = name, key = key, value = entries, merge = true }
  CountEntries(plan.changes, field, entries, mine)
end

--- The setup's parts in M.FIELDS order (`theirs` = what is written: a snapshot's fields, or Add's part of them)
local function PlanParts(plan, theirs, shippedOperations)
  for _, field in ipairs(M.FIELDS) do
    local value, name = theirs[field], M.FIELD_NAMES[field]
    local key, whyNoKey = SetupKey(field, plan.profile)
    if value == nil then
      -- not in this snapshot: nothing to do
    elseif not key then
      SkipStep(plan, name, whyNoKey)
    elseif plan.merge and MERGED_PARTS[field] and type(value) == "table" then
      PlanMergedPart(plan, field, value, key, shippedOperations)
    else
      local current = SetupPartOrNew(field, plan.profile)
      local whyNot = WriteRefusal(current, value, false)
      if whyNot then
        SkipStep(plan, name, whyNot)
      elseif not Same(current, value) then
        plan.steps[#plan.steps + 1] = { part = field, name = name, key = key, value = value, merge = false }
        if field == "gatheringSources" then
          plan.changes.gathering = true
        end
      end
    end
  end

  -- Add's hold: the player's groups that list no operation stay Do Not Sell (AddedFields says which)
  local paths = {}
  for path in pairs(plan.merge and theirs.doNotSell or {}) do
    paths[#paths + 1] = path
  end

  table.sort(paths)
  if #paths > 0 then
    plan.steps[#plan.steps + 1] = { part = "doNotSell", name = "your Do Not Sell groups", value = paths }
    plan.changes.doNotSell = #paths
  end
end

-- The TSM settings: only the allow-listed ones are ever written, whatever a snapshot (or an import string) holds;
-- each whole, in name order
local function PlanSettings(plan, theirs)
  local settings = {}
  for setting in pairs(theirs.settings or {}) do
    if M.SETTING_NAMES[setting] then
      settings[#settings + 1] = setting
    end
  end

  table.sort(settings)
  for _, setting in ipairs(settings) do
    local value, key, name = theirs.settings[setting], SetupKey(setting), M.SettingName(setting)
    local current = key and TSM.SetupPart(setting)
    local whyNot = key and WriteRefusal(current, value, false)
    if not key then
      -- (no TSM loaded: nothing is written at all)
    elseif whyNot then
      SkipStep(plan, name, whyNot)
    elseif not Same(current, value) then
      plan.steps[#plan.steps + 1] = { part = "setting", name = name, key = key, value = value, merge = false }
      plan.changes.settings.changed[#plan.changes.settings.changed + 1] = setting
      if setting == TSM.KEYS.destroyFilter then
        plan.changes.destroyFilter = true
      end
    end
  end
end

-- What a merge counts beyond its writes: RoboTools' own groups the core would make or take (Add only), the old
-- sources of ours taken out after the write (the Preferred settings only), and the player's sources Add keeps
local function PlanMergeExtras(plan, snapshot, theirs, isAdd)
  local changes = plan.changes
  local shape = isAdd and Core.DNSGroup.PlanInto(plan.profile)
  if shape then
    changes.shape.made, changes.shape.taken = #shape.make, #shape.take
    for _, group in ipairs(shape.make) do
      if shape.clash[group.role] then
        changes.shape.renamed[#changes.shape.renamed + 1] = group.path
      end
    end

    for _ in pairs(shape.items) do
      changes.shape.items = changes.shape.items + 1
    end
  end

  if M.IsPreferred(snapshot) then
    plan.removed = SourcesToRemove(theirs, plan.profile)
  end

  changes.sources.removed = plan.removed
  changes.sources.kept = theirs.keptSources or {}
end

-- What writing a snapshot into TSM would do, worked out without writing: the one home of which part goes where
-- and how it merges.
--   merge = true (the Preferred settings, an import, Update TSM): adds and replaces entries, never removes yours.
--   merge = false (a Restore): every part becomes exactly what was saved.
--   profile = the TSM profile its per-profile parts go into (the active one when left out); one TSM doesn't have
--     yet reads as Start fresh will make it (TSM.SetupPartOrNew).
--   mode = M.MODE_ADD: only what the player-wins rules write (Compare.lua's AddedFields), merging.
-- Returns { merge, profile, steps, changes, removed }:
--   steps = in order, each a write { part, name, key, value, merge } or a skip { name, why } (a part this TSM has
--     no key for, keeps as another kind of value, or a module it has no operations for). A part, entry or setting
--     that would come out the same is no step at all.
--   changes = the preview's counts of those writes (M.Preview), plus, for a merge, PlanMergeExtras' counts.
--   removed = the old sources of ours to take out after the write (Compare.lua's SourcesToRemove; {} but for the
--     Preferred settings), worked out before anything is written.
---@return table
function M.Plan(snapshot, merge, profile, mode)
  local isAdd = mode == M.MODE_ADD
  local theirs = isAdd and AddedFields(snapshot.fields, profile) or snapshot.fields
  local plan = { merge = merge and true or false, profile = profile, steps = {}, changes = NoChanges(), removed = {} }
  PlanParts(plan, theirs, snapshot.fields.operations or {})
  PlanSettings(plan, theirs)
  if merge then
    PlanMergeExtras(plan, snapshot, theirs, isAdd)
  end

  local changes = plan.changes
  changes.blocksOff = TSM.BlocksTurnedOff(changes.settings.changed)
  table.sort(changes.sources.replaced)
  table.sort(changes.operations.replaced)
  changes.total = changes.sources.new
    + changes.sources.updated
    + #changes.sources.replaced
    + #changes.sources.removed
    + changes.formats
    + changes.groups.new
    + changes.groups.changed
    + changes.items.new
    + changes.items.moved
    + changes.operations.new
    + #changes.operations.replaced
    + #changes.settings.changed
    + (changes.gathering and 1 or 0)
    + changes.shape.made
    + changes.shape.taken
    + changes.doNotSell
  return plan
end

-- Runs a plan (M.Plan): each write through the core (TSM.WriteGroupData, TSM.MergeOperations, TSM.SetNoOperations,
-- TSM.WriteSaved), each skip and each refused write noted in the report. Who asks: Saves.lua's Apply, Restore and
-- Update TSM, after the backup.
function M.WritePlan(plan, report)
  for _, step in ipairs(plan.steps) do
    if step.why then
      Skip(report, step.name, step.why)
    elseif step.part == "groups" or step.part == "items" then
      local part = step.part == "items" and "groupItems" or "groups"
      NoteWrite(report, step.name, TSM.WriteGroupData(plan.profile, part, step.value, step.merge))
    elseif step.part == "operations" and step.merge then
      local skippedModules, whyNot = TSM.MergeOperations(step.key, step.value)
      if not skippedModules then
        Skip(report, step.name, whyNot)
      end

      for _, module in ipairs(skippedModules or {}) do
        Skip(report, module .. " operations", WHY_NO_MODULE)
      end
    elseif step.part == "doNotSell" then
      NoteWrite(report, step.name, TSM.SetNoOperations(step.value, plan.profile))
    else
      NoteWrite(report, step.name, TSM.WriteSaved(step.key, step.value, step.merge))
    end
  end
end

-- What applying a snapshot would change in the current TSM: its plan's counts (M.Plan, merging), so "nothing to
-- change" is only said when Apply would write nothing:
-- { sources = { new, updated (an old text of ours brought up to date), replaced = { names of the player's },
--   removed = { old sources of ours nothing reads, taken out: the Preferred settings only }, kept = { the player's
--   same-named sources Add leaves: TSM reads theirs there } }, groups = { new, changed }, items = { new, moved },
--   operations = { new, replaced = { "Auctioning: #Default", ... } },
--   settings = { changed = { "namespace@key", ... } }, blocksOff = { crafting, disenchant, isReplaced }
--   (which of TSM's own tooltip blocks show now and go off with those settings), destroyFilter = whether TSM's
--   Destroying filter is one of those settings, gathering = bool,
--   formats = custom source formats that would change,
--   shape = { made, taken, renamed = { paths }, items } (Add only: RoboTools' own groups the core would make
--   or take, the ones made with the (RT) tag, and the kept items that move; items count nowhere else, as a new one
--   in the bags is the Sync's to group), doNotSell = groups of the player's Add keeps Do Not Sell (AddedFields),
--   total = changes in all }
-- profile = the TSM profile whose per-profile parts it is compared with (the active one when left out; for the
-- Preferred settings M.ApplyPlan's `basis`, see M.PreferredPreview); mode = M.MODE_ADD for the player-wins rules
-- (AddedFields), else every part merges in
function M.Preview(snapshot, profile, mode)
  return M.Plan(snapshot, true, profile, mode).changes
end

--- The names of what a plan (M.Plan) skips, as the report names them
local function SkippedBy(plan)
  local names = {}
  for _, step in ipairs(plan.steps) do
    if step.why then
      names[#names + 1] = step.name
    end
  end

  return names
end

-- What a Restore of this save would skip here, worked out without writing (Write's own rules for a restore: a part
-- this TSM has no key for, or keeps as another kind of value), as the report names them; {} when everything fits.
-- The backups list says it under a backup made with another TSM version (naming what, not "parts").
---@return string[]
function M.WontFit(save)
  local snapshot = M.UpgradeSnapshot(save)
  if not (snapshot and TSM.HasSavedData()) then
    return {}
  end
  return SkippedBy(M.Plan(snapshot, false))
end

-- The same for an Apply of the Preferred settings by a choice (M.ApplyPlan's rules and the profile it meets); {} too
-- when they can't be applied at all (the page says why itself: M.CantApplyWhy)
---@param mode string|nil
---@return string[]
function M.PreferredWontFit(mode)
  local snapshot = M.UpgradeSnapshot(M.Preferred())
  if not (snapshot and M.Check()) then
    return {}
  end

  local plan = M.ApplyPlan(mode)
  return SkippedBy(M.Plan(snapshot, true, plan.basis, plan.rules == M.MODE_ADD and M.MODE_ADD or nil))
end

-- What Saves.lua takes from this file too (it lists them at its top, under these names)
M.setupParts.Skip = Skip
