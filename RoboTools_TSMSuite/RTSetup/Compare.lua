-- RT Setup: comparing a setup with the player's TSM: how groups merge, which old sources go, where a choice lands

local _, ns = ...
local Core, M = ns.Core, ns.RTSetup
local TSM = Core.TSM
local GetSetupKey, GetSetupPart = TSM.GetSetupKey, TSM.GetSetupPart
local Lang = Core.Logic.Lang

-- Compares tables by what's in them
M.IsSame = Core.IsSame

-- Whether TSM keeps a part once for every profile, as it can with operations
M.IsSharedPart = TSM.IsSharedSetupPart

local shippedTrees = {} -- [shipped text] = its tree, or false when it doesn't parse
local oldKnobs = {} -- [an old TSM knob's name] = true
for _, lever in ipairs(Core.Levers.LIST) do
  if lever.old then
    oldKnobs[lever.old] = true
  end
end

--- Get what TSM holds for a part of a setup, or an empty table. It's TSM's own table: never write into it
local function GetTablePart(field, profile)
  local value = GetSetupPart(field, profile)
  return type(value) == "table" and value or {}
end

--- Merge a setup's group into the player's own, which stays for a kind the setup has no operations for
local function MergeGroup(setupGroup, ownGroup, shippedOperations)
  if type(setupGroup) ~= "table" then
    return setupGroup
  end

  local mergedGroup = Core.Copy(setupGroup)
  if type(ownGroup) == "table" then
    for kind, assignedOperations in pairs(ownGroup) do
      -- TSM fills in the lists a group leaves out, so those are no difference to fix
      if shippedOperations[kind] == nil or setupGroup[kind] == nil then
        mergedGroup[kind] = type(assignedOperations) == "table" and Core.Copy(assignedOperations) or assignedOperations
      end
    end
  end

  return mergedGroup
end

--- Check whether a custom source is one of our flags. Those always go in, since the Suggest and posting read them
local function IsFlagSource(name)
  for _, key in ipairs(Core.Flags.GetKeys()) do
    if Core.Flags.IsDefault(key) and Core.Flags.GetSource(key) == name then
      return true
    end
  end

  return false
end

--- Our own sources

--- Check whether two texts read the same in TSM, which may lowercase or space one it saves again
local function IsSameText(shipped, text)
  if shipped == text then
    return true
  end

  local tree = shippedTrees[shipped]
  if tree == nil then
    tree = Lang.Parse(shipped) or false
    shippedTrees[shipped] = tree
  end

  local otherTree = tree and Lang.Parse(text:lower())
  return otherTree and Lang.IsSameTree(tree, otherTree) or false
end

--- Get every text a source of ours has shipped with, or an empty list
local function GetShippedTexts(name)
  local preferredData = ns.RTSetupData
  local shipped = type(preferredData) == "table"
    and type(preferredData.shipped) == "table"
    and preferredData.shipped[name]
  return type(shipped) == "table" and shipped or {}
end

--- Check whether a TSM custom source is RoboTools' own, by its text and never by its name alone
---@param name string
---@param text string|nil
---@return boolean
local function IsOurSource(name, text)
  if type(name) ~= "string" or type(text) ~= "string" then
    return false
  end

  if Core.Prices.DidWriteText(name, text) then
    return true
  end

  -- Texts we shipped before the levers. DidWriteText can miss these, and they'd count as the player's
  for _, oldText in ipairs(GetShippedTexts(name)) do
    if IsSameText(oldText, text) then
      return true
    end
  end

  -- An old TSM knob counts as ours when it still reads as a lever
  if not oldKnobs[name] then
    return false
  end
  return next(Core.Prices.ReadOldLevers({ [name] = text }).values) ~= nil
end

M.IsOurSource = IsOurSource

--- List the source names a text reads. One that doesn't parse gives every word, so whatever it may name is kept
local function GetSourceNames(text)
  local lower = text:lower()
  local tree = Lang.Parse(lower)
  if tree then
    return Lang.CollectNames(tree)
  end

  local names = {}
  for word in lower:gmatch("[%a_][%w_]*") do names[word] = true end
  return names
end

--- Build TSM's operations as they'll be once these are written over the ones a profile has
local function BuildMergedOperations(addedOperations, profile)
  local mergedOperations = {}
  for kind, operations in pairs(GetTablePart("operations", profile)) do
    mergedOperations[kind] = {}
    for name, operation in pairs(type(operations) == "table" and operations or {}) do
      mergedOperations[kind][name] = operation
    end
  end

  for kind, operations in pairs(addedOperations) do
    mergedOperations[kind] = mergedOperations[kind] or {}
    for name, operation in pairs(operations) do
      mergedOperations[kind][name] = operation
    end
  end

  return mergedOperations
end

--- Get what TSM will hold at the keys a write replaces, so what to take out is known before the write
local function GetValuesAfterWrite(setupFields, profile)
  local replacements = {}
  for setting, value in pairs(setupFields.settings or {}) do
    local key = M.SETTING_NAMES[setting] and GetSetupKey(setting)
    if key then
      replacements[key] = value
    end
  end

  local key = type(setupFields.operations) == "table" and GetSetupKey("operations", profile)
  if key then
    replacements[key] = BuildMergedOperations(setupFields.operations, profile)
  end

  return replacements
end

--- Find our old sources that the write leaves as they are, by name. The short list's are never among them
local function FindOldSources(texts, newSources)
  local shortListNames = {}
  for _, name in ipairs(Core.Logic.Formulas.SHORT_LIST) do
    shortListNames[name] = true
  end

  local oldSources = {}
  for name, text in pairs(texts) do
    if newSources[name] == nil and not shortListNames[name] and IsOurSource(name, text) then
      oldSources[name] = true
    end
  end

  return oldSources
end

--- Mark every name a text reads
local function AddSourceNames(readNames, text)
  for name in pairs(GetSourceNames(text)) do readNames[name] = true end
end

--- Collect the names that TSM's price texts read after the write
local function CollectPriceNames(setupFields, profile)
  local readNames, seenTexts = {}, {}
  for _, text in ipairs(TSM.GetPriceStrings(GetValuesAfterWrite(setupFields, profile))) do
    if not seenTexts[text] then
      seenTexts[text] = true
      AddSourceNames(readNames, text)
    end
  end

  return readNames
end

--[[
  Keep every old source that something staying still reads, by taking it off the list to remove.
  A source that stays reads names too, so keeping one can keep others: this goes on until nothing changes.
]]
local function KeepReadSources(oldSources, sourcesAfter, readNames)
  local countedNames, isChanged = {}, true
  while isChanged do
    isChanged = false
    for name, text in pairs(sourcesAfter) do
      if not oldSources[name] and not countedNames[name] then
        countedNames[name] = true
        AddSourceNames(readNames, text)
      end
    end

    for name in pairs(oldSources) do
      if readNames[name] then
        oldSources[name], isChanged = nil, true
      end
    end
  end
end

--- List our old custom sources to take out: ours by their text, and named by nothing TSM holds after the write
---@param setupFields table
---@param profile string|nil
---@return string[]
local function GetSourcesToRemove(setupFields, profile)
  local newSources = setupFields.sources or {}
  local texts = TSM.GetCustomSourceStrings()
  local oldSources = FindOldSources(texts, newSources)
  if not next(oldSources) then
    return {}
  end

  local readNames = CollectPriceNames(setupFields, profile)
  local sourcesAfter = {}
  for name, text in pairs(texts) do sourcesAfter[name] = text end
  for name, text in pairs(newSources) do sourcesAfter[name] = text end
  KeepReadSources(oldSources, sourcesAfter, readNames)

  local names = {}
  for name in pairs(oldSources) do names[#names + 1] = name end
  table.sort(names)
  return names
end

--- What goes in

--- Get the setup's custom sources to write, and the names where the player's own stays
local function GetAddedSources(setupSources, profile)
  local ownSources, addedSources, keptNames = GetTablePart("sources", profile), {}, {}
  for name, value in pairs(setupSources) do
    if
      ownSources[name] == nil
      or IsFlagSource(name)
      or ownSources[name] == value
      or IsOurSource(name, ownSources[name])
    then
      addedSources[name] = value
    else
      keptNames[#keptNames + 1] = name
    end
  end

  table.sort(keptNames)
  return addedSources, keptNames
end

--- Get the formats to write. A format goes with its source, so a source the player keeps doesn't get ours
local function GetAddedFormats(setupFormats, addedSources)
  local addedFormats = {}
  for name, format in pairs(setupFormats) do
    if addedSources and addedSources[name] ~= nil then
      addedFormats[name] = format
    end
  end

  return addedFormats
end

--[[
  Get the setup's groups that the player doesn't have.
  Base Group takes only our Auctioning, and only over TSM's stock one: every group that sets none follows it.
]]
local function GetAddedGroups(setupGroups, ownGroups)
  local addedGroups = {}
  for path, group in pairs(setupGroups) do
    if ownGroups[path] == nil then
      addedGroups[path] = group
    elseif
      path == TSM.BASE_GROUP
      and type(group) == "table"
      and type(ownGroups[path]) == "table"
      and type(group.Auctioning) == "table"
      and TSM.IsStockOperations(ownGroups[path].Auctioning)
    then
      addedGroups[path] = { Auctioning = group.Auctioning }
    end
  end

  return addedGroups
end

--- Check whether a group sets every kind itself already, so there's nothing to hold
local function DoesSetEveryKind(group)
  for _, kind in ipairs(TSM.OPERATION_KINDS) do
    if type(group[kind]) ~= "table" or not group[kind].override then
      return false
    end
  end

  return true
end

--[[
  Find the player's groups with no operations.
  They stay Do Not Sell, or Base Group's new Auctioning would sell their items.
]]
local function FindHeldPaths(ownGroups, profile)
  local shape, ourPaths, heldPaths = Core.DNSGroup.PlanBuild(profile), {}, {}
  -- Not our own groups: a blank one follows Base Group
  for _, path in pairs(shape and shape.pathOf or {}) do
    ourPaths[path] = true
  end

  for path, group in pairs(ownGroups) do
    if
      type(path) == "string"
      and path ~= TSM.BASE_GROUP
      and not ourPaths[path]
      and type(group) == "table"
      and not DoesSetEveryKind(group)
      and TSM.HasOperations(path, profile) == false
    then
      heldPaths[path] = true
    end
  end

  return heldPaths
end

--- Get where the setup puts the items that are in none of the player's groups
local function GetAddedItems(setupItems, profile)
  local ownItems, addedItems = GetTablePart("items", profile), {}
  for item, path in pairs(setupItems) do
    if TSM.GetStoredItemKey(item, ownItems) == nil then
      addedItems[item] = path
    end
  end

  return addedItems
end

--- Get the setup's operations whose name the player doesn't have, by kind
local function GetAddedOperations(setupOperations, profile)
  local ownOperations, addedOperations = GetTablePart("operations", profile), {}
  for kind, operations in pairs(setupOperations) do
    local ownKindOperations = type(ownOperations[kind]) == "table" and ownOperations[kind] or {}
    local kindOperations = {}
    for name, operation in pairs(operations) do
      if ownKindOperations[name] == nil then
        kindOperations[name] = operation
      end
    end

    if next(kindOperations) then
      addedOperations[kind] = kindOperations
    end
  end

  return addedOperations
end

--[[
  Get the settings to write: the tooltip blocks ours replace go off,
  and a Destroying filter that's still TSM's own becomes ours.
]]
local function GetAddedSettings(setupSettings, addedSources)
  local addedSettings = TSM.GetSettingsWithBlocksOff()
  -- The filter takes ours only if its source is ours
  local filterSource = setupSettings[TSM.KEYS.destroyFilter]
  if filterSource and addedSources and addedSources[filterSource] and TSM.IsStockDestroyFilter() then
    addedSettings[TSM.KEYS.destroyFilter] = filterSource
  end

  return addedSettings
end

--- Get the parts of a setup to write by the player-wins rules: ours only where nothing of the player's is in the way
local function GetAddedFields(setupFields, profile)
  local addedFields = {}
  if type(setupFields.sources) == "table" then
    addedFields.sources, addedFields.keptSources = GetAddedSources(setupFields.sources, profile)
  end

  if type(setupFields.sourceFormats) == "table" then
    addedFields.sourceFormats = GetAddedFormats(setupFields.sourceFormats, addedFields.sources)
  end

  if type(setupFields.groups) == "table" then
    local ownGroups = GetTablePart("groups", profile)
    addedFields.groups = GetAddedGroups(setupFields.groups, ownGroups)
    if addedFields.groups[TSM.BASE_GROUP] then
      -- Kept apart from the groups: a merge keeps the player's lists for kinds the setup ships no operations for
      addedFields.doNotSell = FindHeldPaths(ownGroups, profile)
    end
  end

  if type(setupFields.items) == "table" then
    addedFields.items = GetAddedItems(setupFields.items, profile)
  end

  if type(setupFields.operations) == "table" then
    addedFields.operations = GetAddedOperations(setupFields.operations, profile)
  end

  if type(setupFields.settings) == "table" then
    addedFields.settings = GetAddedSettings(setupFields.settings, addedFields.sources)
  end

  -- Only while it's still TSM's own order
  if
    type(setupFields.gatheringSources) == "table" and TSM.IsStockGathering(GetSetupPart("gatheringSources", profile))
  then
    addedFields.gatheringSources = setupFields.gatheringSources
  end

  return addedFields
end

--- What a choice does

--- List the settings an Apply changes for every profile. The gathering order isn't one: TSM keeps it per profile
function M.GetSettingNames(changes)
  local names = {}
  for _, setting in ipairs(changes.settings.changed) do
    names[#names + 1] = M.SETTING_NAMES[setting] or setting
  end

  if changes.formats > 0 then
    names[#names + 1] = "custom source formats"
  end

  return names
end

--- Check whether TSM is brand new to this player: no groups, and only its stock profile
---@return boolean
function M.IsCleanTSM()
  return #TSM.GetGroupPaths() == 0 and #TSM.GetProfiles() <= 1
end

--- Get the TSM profile the Preferred settings go into, by the name it has now, or nil for an imported setup
---@param snapshot table|nil
---@return string|nil
function M.GetTargetProfile(snapshot)
  if snapshot ~= nil then
    return nil
  end

  local lastApply = M.db.global.applied
  local name = type(lastApply) == "table" and lastApply.isOurs and lastApply.profile
  -- One that only took over our profile's name is the player's
  if name and TSM.HasProfile(name) and not Core.ProfileMatch.IsReplaced(name) then
    return name
  end

  return M.PREFERRED_PROFILE
end

--[[
  Get where a choice of the Preferred settings lands. The ask, the preview and the write all read this.
  profile: our TSM profile. No other one the player has is ever written.
  copyFrom: the profile that Keep my TSM groups copies into it first, while TSM doesn't have ours yet.
  basis: the profile whose groups, items and operations the write is compared with.
  rules: M.MODE_ADD (the player wins), or M.MODE_FRESH (everything goes in) for a profile this same write makes.
]]
---@param mode string|nil M.MODE_ADD (Keep my TSM groups), else Start fresh
---@return { profile: string, basis: string|nil, rules: string, copyFrom: string|nil }
function M.GetApplyPlan(mode)
  local profile = M.GetTargetProfile()
  if TSM.HasProfile(profile) then
    -- Whatever is in it is the player's now, so either choice goes by the player-wins rules
    return { profile = profile, basis = profile, rules = M.MODE_ADD }
  end

  if mode == M.MODE_ADD then
    local currentProfile = M.GetProfile()
    return { profile = profile, basis = currentProfile, rules = M.MODE_ADD, copyFrom = currentProfile }
  end

  return { profile = profile, basis = profile, rules = M.MODE_FRESH }
end

--- Count what a choice of the Preferred settings would change, and return its plan too
---@param mode string|nil
---@return table|nil changes, table|nil applyPlan
function M.GetPreferredPreview(mode)
  local setup = M.UpgradeSnapshot(M.GetPreferred())
  if not setup then
    return nil
  end

  local applyPlan = M.GetApplyPlan(mode)
  return M.PreviewChanges(setup, applyPlan.basis, applyPlan.rules), applyPlan
end

--- Check whether applying a setup would change anything in TSM. No snapshot means the Preferred settings
function M.HasChanges(snapshot, mode)
  if not M.CanUseTSMData() then
    return false
  end

  if snapshot == nil then
    local changes, applyPlan = M.GetPreferredPreview(mode)
    -- Making the copy counts too, even when nothing gets added to it
    return changes ~= nil and (changes.total > 0 or applyPlan.copyFrom ~= nil)
  end

  local setup = M.UpgradeSnapshot(snapshot)
  if not setup then
    return false
  end
  return M.PreviewChanges(setup).total > 0
end

--- Check whether all that's left are TSM settings the player may have set back on purpose
---@param mode string|nil
---@return boolean
function M.HasOnlyOwnSettingsLeft(mode)
  local changes, applyPlan = M.GetPreferredPreview(mode)
  if not changes or applyPlan.copyFrom or changes.total == 0 then
    return false
  end

  -- The player may have set these back. Anything else left is a real change
  local blocksOff = changes.blocksOff
  local isFilterSetBack = changes.destroyFilter and not M.IsNewerThanApplied()
  return changes.total
    == (blocksOff.crafting and 1 or 0) + (blocksOff.disenchant and 1 or 0) + (isFilterSetBack and 1 or 0)
end

--- Fill in isOurs on an older record, by the profile's name. Runs at login, before any rename is followed
function M.NoteOurProfile()
  local lastApply = M.db.global.applied
  if type(lastApply) == "table" and lastApply.isOurs == nil then
    lastApply.isOurs = lastApply.profile == M.PREFERRED_PROFILE
  end
end

--- Forget our profile once it's deleted in TSM, so one the player names the same later is never taken for ours
---@param name string
function M.ForgetOurProfile(name)
  local lastApply = M.db.global.applied
  if type(lastApply) == "table" and lastApply.isOurs and lastApply.profile == name then
    lastApply.profile, lastApply.isOurs = M.PREFERRED_PROFILE, false
  end
end

--- Work out what Update TSM would write: the custom sources made from the levers, by the player-wins rules
---@return { waiting: table[], outOfDate: boolean, formulasChanged: boolean, fields: table, levers: table,
--- removed: string[], kept: string[] }|nil
function M.PlanLeverWrite()
  local preferred = M.GetPreferred()
  if type(preferred) ~= "table" or type(preferred.fields) ~= "table" then
    return nil
  end

  local fields = GetAddedFields({ sources = preferred.fields.sources, sourceFormats = preferred.fields.sourceFormats })
  return {
    waiting = Core.Prices.GetWaitingLevers(),
    outOfDate = Core.Prices.IsOutOfDate(),
    formulasChanged = Core.Prices.HaveFormulasChanged(),
    fields = fields,
    levers = preferred.levers,
    removed = GetSourcesToRemove(fields),
    kept = fields.keptSources or {},
  }
end

-- What Plan.lua and Saves.lua take from this file
M.setupParts.MergeGroup, M.setupParts.GetAddedFields = MergeGroup, GetAddedFields
M.setupParts.GetSourcesToRemove = GetSourcesToRemove
