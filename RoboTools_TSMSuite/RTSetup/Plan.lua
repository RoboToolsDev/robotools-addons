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

--- Notes for the report

--- Note in the report that something wasn't written, and why
local function NoteSkipped(report, name, reason)
  report.skipped[#report.skipped + 1] = { name, reason }
end

--- Note a write in the report, if it was refused
local function NoteRefusal(report, name, isWritten, reason)
  if not isWritten then
    NoteSkipped(report, name, reason)
  end
end

--- What a merge would change

--- Get a kind's operations that TSM doesn't hold as they are, or nil when it holds them all
local function GetChangedOperations(operations, ownOperations)
  local ownKindOperations = type(ownOperations) == "table" and ownOperations or {}
  local changedOperations = {}
  for name, operation in pairs(type(operations) == "table" and operations or {}) do
    if not IsSame(ownKindOperations[name], operation) then
      changedOperations[name] = operation
    end
  end

  if next(changedOperations) then
    return changedOperations
  end
end

--- Get the entries of a part that a merge would change, or nil when none would
local function GetChangedEntries(field, value, ownEntries, shippedOperations)
  local changedEntries = {}

  for name, entry in pairs(value) do
    local ownEntry = ownEntries[name]
    if field == "groups" then
      local mergedEntry = MergeGroup(entry, ownEntry, shippedOperations)
      if not IsSame(mergedEntry, ownEntry) then
        changedEntries[name] = mergedEntry
      end
    elseif field == "operations" then
      local changedOperations = GetChangedOperations(entry, ownEntry)
      if changedOperations then
        changedEntries[name] = changedOperations
      end
    elseif not IsSame(ownEntry, entry) then
      changedEntries[name] = entry
    end
  end

  return next(changedEntries) and changedEntries or nil
end

--- The preview's counts

--- Count a custom source the merge writes: new, an update of ours, or one of the player's replaced
local function CountSource(sourceCounts, name, ownText)
  if ownText == nil then
    sourceCounts.new = sourceCounts.new + 1
  elseif M.IsOurSource(name, ownText) then
    sourceCounts.updated = sourceCounts.updated + 1 -- an old text of ours, not one of the player's
  else
    sourceCounts.replaced[#sourceCounts.replaced + 1] = name
  end
end

--- Count the operations the merge writes of one kind
local function CountOperations(operationCounts, kind, operations, ownOperations)
  local ownKindOperations = type(ownOperations) == "table" and ownOperations or {}
  for operationName in pairs(operations) do
    if ownKindOperations[operationName] == nil then
      operationCounts.new = operationCounts.new + 1
    else
      operationCounts.replaced[#operationCounts.replaced + 1] = kind .. ": " .. operationName
    end
  end
end

--- Count an entry as new, or under existingKey when the player has it already
local function CountEntry(counts, ownEntry, existingKey)
  if ownEntry == nil then
    counts.new = counts.new + 1
  else
    counts[existingKey] = counts[existingKey] + 1
  end
end

--- Count the entries a merge writes into a part, for the preview. ownEntries is what the part holds before
local function CountEntries(changes, field, entries, ownEntries)
  for name, entry in pairs(entries) do
    local ownEntry = ownEntries[name]
    if field == "sources" then
      CountSource(changes.sources, name, ownEntry)
    elseif field == "sourceFormats" then
      changes.formats = changes.formats + 1
    elseif field == "groups" then
      CountEntry(changes.groups, ownEntry, "changed")
    elseif field == "items" then
      CountEntry(changes.items, ownEntry, "moved")
    elseif field == "operations" then
      CountOperations(changes.operations, name, entry, ownEntry)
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

--- The plan's steps

--- Add a step that writes nothing, and why
local function SkipStep(plan, name, reason)
  plan.steps[#plan.steps + 1] = { name = name, reason = reason }
end

--- Take out the kinds TSM keeps no operations for, and name each in the plan
local function SkipUnknownKinds(plan, currentPart, entries)
  local kinds = {}
  for kind in pairs(entries) do kinds[#kinds + 1] = kind end
  table.sort(kinds)

  for _, kind in ipairs(kinds) do
    if not TSM.CanKeepOperations(currentPart, kind) then
      SkipStep(plan, kind .. " operations", WHY_NO_MODULE)
      entries[kind] = nil
    end
  end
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
    SkipUnknownKinds(plan, currentPart, entries)
    if not next(entries) then
      return
    end
  end

  plan.steps[#plan.steps + 1] = { part = field, name = name, key = key, value = entries, merge = true }
  CountEntries(plan.changes, field, entries, ownPart)
end

--- Plan a part that's written whole, when that would change it
local function PlanWholePart(plan, field, value, key)
  local name = M.FIELD_NAMES[field]
  local currentPart = GetSetupPartOrNew(field, plan.profile)
  local reason = GetWriteRefusal(currentPart, value, false)
  if reason then
    return SkipStep(plan, name, reason)
  end

  if IsSame(currentPart, value) then
    return
  end

  plan.steps[#plan.steps + 1] = { part = field, name = name, key = key, value = value, merge = false }
  if field == "gatheringSources" then
    plan.changes.gathering = true
  end
end

--- Plan one part of the setup, merged or whole
local function PlanPart(plan, field, value, shippedOperations)
  local key, whyNoKey = GetSetupKey(field, plan.profile)
  -- Not in this setup, so there's nothing to do
  if value == nil then
    return
  end

  if not key then
    return SkipStep(plan, M.FIELD_NAMES[field], whyNoKey)
  end

  if plan.merge and MERGED_PARTS[field] and type(value) == "table" then
    PlanMergedPart(plan, field, value, key, shippedOperations)
  else
    PlanWholePart(plan, field, value, key)
  end
end

--- Plan the setup's parts, in M.FIELDS order
local function PlanParts(plan, setupFields, shippedOperations)
  for _, field in ipairs(M.FIELDS) do
    PlanPart(plan, field, setupFields[field], shippedOperations)
  end
end

--- Plan keeping the player's groups that list no operation Do Not Sell (GetAddedFields)
local function PlanDoNotSell(plan, setupFields)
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

--- Plan one TSM setting, when writing it would change it
local function PlanSetting(plan, setting, value)
  local key = GetSetupKey(setting)
  -- TSM isn't loaded, so nothing is written at all
  if not key then
    return
  end

  local name = M.GetSettingName(setting)
  local currentPart = TSM.GetSetupPart(setting)
  local reason = GetWriteRefusal(currentPart, value, false)
  if reason then
    return SkipStep(plan, name, reason)
  end

  if IsSame(currentPart, value) then
    return
  end

  plan.steps[#plan.steps + 1] = { part = "setting", name = name, key = key, value = value, merge = false }
  plan.changes.settings.changed[#plan.changes.settings.changed + 1] = setting
  if setting == TSM.KEYS.destroyFilter then
    plan.changes.destroyFilter = true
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
    PlanSetting(plan, setting, setupFields.settings[setting])
  end
end

--- Count our own groups that the player-wins rules make or take, and the items that wait for them
local function CountShape(shapeCounts, shape)
  shapeCounts.made, shapeCounts.taken = #shape.groupsToCreate, #shape.takenGroups
  for _, group in ipairs(shape.groupsToCreate) do
    if shape.clashPaths[group.role] then
      shapeCounts.renamed[#shapeCounts.renamed + 1] = group.path
    end
  end

  for _ in pairs(shape.items) do shapeCounts.items = shapeCounts.items + 1 end
end

--- Count what a merge does beyond its writes: groups made or taken, old sources taken out, the player's kept
local function PlanMergeExtras(plan, snapshot, setupFields, isAdd)
  local changes = plan.changes
  local shape = isAdd and Core.DNSGroup.PlanBuild(plan.profile)
  if shape then
    CountShape(changes.shape, shape)
  end

  if M.IsPreferred(snapshot) then
    plan.removed = GetSourcesToRemove(setupFields, plan.profile)
  end

  changes.sources.removed = plan.removed
  changes.sources.kept = setupFields.keptSources or {}
end

--- Add up everything the plan changes, for the preview's "nothing to change"
local function CalculateTotal(changes)
  -- Not shape.items: a new quest item in the bags is no reason to apply again
  return changes.sources.new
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
end

--[[
  Work out what writing a setup into TSM would do, without writing.
  merge: adds and replaces entries, never removes one of the player's. Without it, every part becomes the setup's.
  mode: M.MODE_ADD for the player-wins rules (GetAddedFields).
  steps: a write { part, name, key, value, merge }, or a skip { name, reason }. What would come out the same is no step.
  removed: the old sources of ours to take out after the write.
]]
---@return table
function M.PlanWrite(snapshot, merge, profile, mode)
  local isAdd = mode == M.MODE_ADD
  local setupFields = isAdd and GetAddedFields(snapshot.fields, profile) or snapshot.fields
  local plan =
    { merge = merge and true or false, profile = profile, steps = {}, changes = CreateNoChanges(), removed = {} }
  PlanParts(plan, setupFields, snapshot.fields.operations or {})
  PlanDoNotSell(plan, setupFields)
  PlanSettings(plan, setupFields)
  if merge then
    PlanMergeExtras(plan, snapshot, setupFields, isAdd)
  end

  local changes = plan.changes
  changes.blocksOff = TSM.GetBlocksTurnedOff(changes.settings.changed)
  table.sort(changes.sources.replaced)
  table.sort(changes.operations.replaced)
  changes.total = CalculateTotal(changes)
  return plan
end

--- Writing it

--- Merge operations into TSM, and note the kinds it left out
local function WriteOperations(step, report)
  local skippedKinds, reason = TSM.MergeOperations(step.key, step.value)
  if not skippedKinds then
    NoteSkipped(report, step.name, reason)
  end

  for _, kind in ipairs(skippedKinds or {}) do
    NoteSkipped(report, kind .. " operations", WHY_NO_MODULE)
  end
end

--- Run one step of a plan
local function WriteStep(plan, step, report)
  if step.reason then
    NoteSkipped(report, step.name, step.reason)
  elseif step.part == "groups" or step.part == "items" then
    local part = step.part == "items" and "groupItems" or "groups"
    NoteRefusal(report, step.name, TSM.WriteGroupData(plan.profile, part, step.value, step.merge))
  elseif step.part == "operations" and step.merge then
    WriteOperations(step, report)
  elseif step.part == "doNotSell" then
    NoteRefusal(report, step.name, TSM.SetNoOperations(step.value, plan.profile))
  else
    NoteRefusal(report, step.name, TSM.WriteSaved(step.key, step.value, step.merge))
  end
end

--- Run a plan, and note what was skipped or refused in the report
function M.WritePlan(plan, report)
  for _, step in ipairs(plan.steps) do WriteStep(plan, step, report) end
end

--- Previews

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
  if not (snapshot and M.CanUseTSMData()) then
    return {}
  end

  local applyPlan = M.GetApplyPlan(mode)
  return GetPlanSkips(M.PlanWrite(snapshot, true, applyPlan.basis, applyPlan.rules))
end

-- What Saves.lua takes from this file too
M.setupParts.NoteSkipped = NoteSkipped
