-- RT Setup: the plan of a write into TSM. The preview counts it and the write runs it, so the two always agree

local _, ns = ...
local Core, M = ns.Core, ns.RTSetup
local TSM = Core.TSM
local GetSetupKey, GetSetupPartOrNew, GetWriteRefusal = TSM.GetSetupKey, TSM.GetSetupPartOrNew, TSM.GetWriteRefusal
local MergeGroup, GetAddedFields = M.setupParts.MergeGroup, M.setupParts.GetAddedFields
local GetSourcesToRemove = M.setupParts.GetSourcesToRemove
local IsSame = Core.IsSame

local WHY_NO_MODULE = "this TSM doesn't have that module"

-- The parts a merge writes entry by entry. The gathering order is one list, so it's written whole
local MERGED_PARTS = { sources = true, sourceFormats = true, groups = true, items = true, operations = true }

--- Note in the report that something wasn't written, and why
local function Skip(report, name, reason)
  report.skipped[#report.skipped + 1] = { name, reason }
end

--- Note in the report that a write was refused
local function NoteWrite(report, name, isWritten, reason)
  if not isWritten then
    Skip(report, name, reason)
  end
end

--- Get the entries of a part that a merge would change, or nil when none would
local function GetChangedEntries(field, value, ownEntries, shippedOperations)
  local changedEntries = {}
  for name, entry in pairs(value) do
    if field == "groups" then
      local mergedEntry = MergeGroup(entry, ownEntries[name], shippedOperations)
      if not IsSame(mergedEntry, ownEntries[name]) then
        changedEntries[name] = mergedEntry
      end
    elseif field == "operations" then
      local myModule = type(ownEntries[name]) == "table" and ownEntries[name] or {}
      local moduleChanged = {}
      for operationName, operation in pairs(type(entry) == "table" and entry or {}) do
        if not IsSame(myModule[operationName], operation) then
          moduleChanged[operationName] = operation
        end
      end

      if next(moduleChanged) then
        changedEntries[name] = moduleChanged
      end
    elseif not IsSame(ownEntries[name], entry) then
      changedEntries[name] = entry
    end
  end

  return next(changedEntries) and changedEntries or nil
end

--- Count the entries a merge writes into a part, for the preview. ownEntries is what the part holds before
local function CountEntries(changes, field, entries, ownEntries)
  for name, entry in pairs(entries) do
    local ownEntry = ownEntries[name]
    if field == "sources" then
      local sources = changes.sources
      if ownEntry == nil then
        sources.new = sources.new + 1
      elseif M.IsOurSource(name, ownEntry) then
        sources.updated = sources.updated + 1 -- an old text of ours, not one of the player's
      else
        sources.replaced[#sources.replaced + 1] = name
      end
    elseif field == "sourceFormats" then
      changes.formats = changes.formats + 1
    elseif field == "groups" then
      local groups = changes.groups
      if ownEntry == nil then
        groups.new = groups.new + 1
      else
        groups.changed = groups.changed + 1
      end
    elseif field == "items" then
      local items = changes.items
      if ownEntry == nil then
        items.new = items.new + 1
      else
        items.moved = items.moved + 1
      end
    elseif field == "operations" then
      local myModule = type(ownEntry) == "table" and ownEntry or {}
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

--- Make an empty set of counts, as M.PreviewChanges returns them
local function CreateNoChanges()
  return {
    -- updated: an old text of ours. kept: the player's, not replaced
    sources = { new = 0, updated = 0, replaced = {}, removed = {}, kept = {} },
    groups = { new = 0, changed = 0 },
    items = { new = 0, moved = 0 },
    operations = { new = 0, replaced = {} },
    settings = { changed = {} },
    blocksOff = {}, -- TSM's own tooltip blocks that go off
    destroyFilter = false, -- whether TSM's Destroying filter changes
    formats = 0,
    gathering = false,
    total = 0,
    shape = { made = 0, taken = 0, renamed = {}, items = 0 }, -- our own groups, when the player wins
    doNotSell = 0, -- the player's groups held Do Not Sell
  }
end

--- Add a step that writes nothing, and why
local function SkipStep(plan, name, reason)
  plan.steps[#plan.steps + 1] = { name = name, reason = reason }
end

--- Plan a part that merges entry by entry, leaving out and naming what this TSM can't take
local function PlanMergedPart(plan, field, value, key, shippedOperations)
  local name = M.FIELD_NAMES[field]
  local currentPart = GetSetupPartOrNew(field, plan.profile)
  local ownPart = type(currentPart) == "table" and currentPart or {}
  local entries = GetChangedEntries(field, value, ownPart, shippedOperations)
  if not entries then
    return
  end

  local reason = GetWriteRefusal(currentPart, entries, true)
  if reason then
    return SkipStep(plan, name, reason)
  end

  if field == "operations" then
    local modules = {}
    for module in pairs(entries) do modules[#modules + 1] = module end
    table.sort(modules)
    for _, module in ipairs(modules) do
      if not TSM.CanKeepOperations(currentPart, module) then
        SkipStep(plan, module .. " operations", WHY_NO_MODULE)
        entries[module] = nil
      end
    end

    if not next(entries) then
      return
    end
  end

  plan.steps[#plan.steps + 1] = { part = field, name = name, key = key, value = entries, merge = true }
  CountEntries(plan.changes, field, entries, ownPart)
end

--- Plan the setup's parts, in M.FIELDS order
local function PlanParts(plan, setupFields, shippedOperations)
  for _, field in ipairs(M.FIELDS) do
    local value, name = setupFields[field], M.FIELD_NAMES[field]
    local key, whyNoKey = GetSetupKey(field, plan.profile)
    if value == nil then
      -- Not in this setup, so there's nothing to do
    elseif not key then
      SkipStep(plan, name, whyNoKey)
    elseif plan.merge and MERGED_PARTS[field] and type(value) == "table" then
      PlanMergedPart(plan, field, value, key, shippedOperations)
    else
      local currentPart = GetSetupPartOrNew(field, plan.profile)
      local reason = GetWriteRefusal(currentPart, value, false)
      if reason then
        SkipStep(plan, name, reason)
      elseif not IsSame(currentPart, value) then
        plan.steps[#plan.steps + 1] = { part = field, name = name, key = key, value = value, merge = false }
        if field == "gatheringSources" then
          plan.changes.gathering = true
        end
      end
    end
  end

  -- The player's groups that list no operation stay Do Not Sell (GetAddedFields)
  local paths = {}
  for path in pairs(plan.merge and setupFields.doNotSell or {}) do
    paths[#paths + 1] = path
  end

  table.sort(paths)
  if #paths > 0 then
    plan.steps[#plan.steps + 1] = { part = "doNotSell", name = "your Do Not Sell groups", value = paths }
    plan.changes.doNotSell = #paths
  end
end

--- Plan the TSM settings. Only the allow-listed ones are ever written, whatever the setup holds
local function PlanSettings(plan, setupFields)
  local settings = {}
  for setting in pairs(setupFields.settings or {}) do
    if M.SETTING_NAMES[setting] then
      settings[#settings + 1] = setting
    end
  end

  table.sort(settings)
  for _, setting in ipairs(settings) do
    local value, key, name = setupFields.settings[setting], GetSetupKey(setting), M.GetSettingName(setting)
    local currentPart = key and TSM.GetSetupPart(setting)
    local reason = key and GetWriteRefusal(currentPart, value, false)
    if not key then
      -- TSM isn't loaded, so nothing is written at all
    elseif reason then
      SkipStep(plan, name, reason)
    elseif not IsSame(currentPart, value) then
      plan.steps[#plan.steps + 1] = { part = "setting", name = name, key = key, value = value, merge = false }
      plan.changes.settings.changed[#plan.changes.settings.changed + 1] = setting
      if setting == TSM.KEYS.destroyFilter then
        plan.changes.destroyFilter = true
      end
    end
  end
end

--- Count what a merge does beyond its writes: groups made or taken, old sources taken out, the player's kept
local function PlanMergeExtras(plan, snapshot, setupFields, isAdd)
  local changes = plan.changes
  local shape = isAdd and Core.DNSGroup.PlanBuild(plan.profile)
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
    plan.removed = GetSourcesToRemove(setupFields, plan.profile)
  end

  changes.sources.removed = plan.removed
  changes.sources.kept = setupFields.keptSources or {}
end

--[[
  Work out what writing a setup into TSM would do, without writing.
  merge: adds and replaces entries, never removes one of the player's. Without it, every part becomes the setup's.
  mode: M.MODE_ADD for the player-wins rules (GetAddedFields).
  steps: a write { part, name, key, value, merge }, or a skip { name, why }. What would come out the same is no step.
  removed: the old sources of ours to take out after the write.
]]
---@return table
function M.PlanWrite(snapshot, merge, profile, mode)
  local isAdd = mode == M.MODE_ADD
  local setupFields = isAdd and GetAddedFields(snapshot.fields, profile) or snapshot.fields
  local plan =
    { merge = merge and true or false, profile = profile, steps = {}, changes = CreateNoChanges(), removed = {} }
  PlanParts(plan, setupFields, snapshot.fields.operations or {})
  PlanSettings(plan, setupFields)
  if merge then
    PlanMergeExtras(plan, snapshot, setupFields, isAdd)
  end

  local changes = plan.changes
  changes.blocksOff = TSM.GetBlocksTurnedOff(changes.settings.changed)
  table.sort(changes.sources.replaced)
  table.sort(changes.operations.replaced)
  -- Not shape.items: a new quest item in the bags is no reason to apply again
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

--- Run a plan, and note what was skipped or refused in the report
function M.WritePlan(plan, report)
  for _, step in ipairs(plan.steps) do
    if step.reason then
      Skip(report, step.name, step.reason)
    elseif step.part == "groups" or step.part == "items" then
      local part = step.part == "items" and "groupItems" or "groups"
      NoteWrite(report, step.name, TSM.WriteGroupData(plan.profile, part, step.value, step.merge))
    elseif step.part == "operations" and step.merge then
      local skippedModules, reason = TSM.MergeOperations(step.key, step.value)
      if not skippedModules then
        Skip(report, step.name, reason)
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

--- Count what applying a setup would change, by the plan of its write
function M.PreviewChanges(snapshot, profile, mode)
  return M.PlanWrite(snapshot, true, profile, mode).changes
end

--- List what a plan skips, as the report names it
local function GetPlanSkips(plan)
  local names = {}
  for _, step in ipairs(plan.steps) do
    if step.reason then
      names[#names + 1] = step.name
    end
  end

  return names
end

--- List what a Restore of this backup would skip, without writing
---@return string[]
function M.GetSkippedParts(save)
  local snapshot = M.UpgradeSnapshot(save)
  if not (snapshot and TSM.HasSavedData()) then
    return {}
  end
  return GetPlanSkips(M.PlanWrite(snapshot, false))
end

--- List what applying the Preferred settings by a choice would skip, without writing
---@param mode string|nil
---@return string[]
function M.GetPreferredSkippedParts(mode)
  local snapshot = M.UpgradeSnapshot(M.GetPreferred())
  if not (snapshot and M.Check()) then
    return {}
  end

  local plan = M.GetApplyPlan(mode)
  return GetPlanSkips(M.PlanWrite(snapshot, true, plan.basis, plan.rules == M.MODE_ADD and M.MODE_ADD or nil))
end

-- What Saves.lua takes from this file too
M.setupParts.Skip = Skip
