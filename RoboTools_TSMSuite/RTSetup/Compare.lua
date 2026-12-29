-- RT Setup: comparing a setup with the player's TSM: how groups merge, which old sources go, where a choice lands

local _, ns = ...
local Core, M = ns.Core, ns.RTSetup
local TSM = Core.TSM
local GetSetupKey, GetSetupPart = TSM.GetSetupKey, TSM.GetSetupPart

--- Get what TSM holds for a part of a setup, or an empty table. It's TSM's own table: never write into it
local function GetTablePart(field, profile)
  local value = GetSetupPart(field, profile)
  return type(value) == "table" and value or {}
end

-- Compares tables by what's in them
local IsSame = Core.IsSame
M.IsSame = IsSame

--- Merge a setup's group (theirs) into the player's (mine). mine stays for a module the setup has no operations for
local function MergeGroup(theirs, mine, shippedOperations)
  if type(theirs) ~= "table" then
    return theirs
  end

  local merged = Core.Copy(theirs)
  if type(mine) == "table" then
    for module, assigned in pairs(mine) do
      -- TSM fills in the lists a group leaves out, so those are no difference to fix
      if shippedOperations[module] == nil or theirs[module] == nil then
        merged[module] = type(assigned) == "table" and Core.Copy(assigned) or assigned
      end
    end
  end

  return merged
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

--- Which custom sources are RoboTools' own, and which old ones an Apply takes out

local Lang = Core.Logic.Lang
local shippedTrees = {} -- [shipped text] = its tree, or false when it doesn't parse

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

  local other = tree and Lang.Parse(text:lower())
  return other and Lang.IsSameTree(tree, other) or false
end

local oldKnobs = {} -- [an old TSM knob's name] = true
for _, lever in ipairs(Core.Levers.LIST) do
  if lever.old then
    oldKnobs[lever.old] = true
  end
end

--- Check whether a TSM custom source is RoboTools' own, by its text and never by its name alone
---@param name string
---@param text string|nil
---@return boolean
local function IsOurs(name, text)
  if type(name) ~= "string" or type(text) ~= "string" then
    return false
  end

  if Core.Prices.DidWriteText(name, text) then
    return true
  end

  -- shipped has the texts from before the levers, which DidWriteText can miss. Without one, an old copy reads as theirs
  local shipped = type(ns.RTSetupData) == "table"
    and type(ns.RTSetupData.shipped) == "table"
    and ns.RTSetupData.shipped[name]
  for _, old in ipairs(type(shipped) == "table" and shipped or {}) do
    if IsSameText(old, text) then
      return true
    end
  end

  return oldKnobs[name] and next(Core.Prices.FindOldLevers({ [name] = text }).values) ~= nil or false
end

M.IsOurSource = IsOurs

--- List the source names a text reads. One that doesn't parse gives every word, so whatever it may name is kept
local function FindNames(text)
  local lower = text:lower()
  local tree = Lang.Parse(lower)
  if tree then
    return Lang.FindNames(tree)
  end

  local names = {}
  for word in lower:gmatch("[%a_][%w_]*") do names[word] = true end
  return names
end

--- Get what TSM will hold at the keys a write replaces, so what to take out is known before the write
local function GetAfterWrite(theirs, profile)
  local instead = {}
  for setting, value in pairs(theirs.settings or {}) do
    local key = M.SETTING_NAMES[setting] and GetSetupKey(setting)
    if key then
      instead[key] = value
    end
  end

  local key = type(theirs.operations) == "table" and GetSetupKey("operations", profile)
  if key then
    local merged = {}
    for module, operations in pairs(GetTablePart("operations", profile)) do
      merged[module] = {}
      for name, operation in pairs(type(operations) == "table" and operations or {}) do
        merged[module][name] = operation
      end
    end

    for module, operations in pairs(theirs.operations) do
      merged[module] = merged[module] or {}
      for name, operation in pairs(operations) do
        merged[module][name] = operation
      end
    end

    instead[key] = merged
  end

  return instead
end

--- List our old custom sources to take out: ours by their text, and named by nothing TSM holds after the write
---@param theirs table
---@param profile string|nil
---@return string[]
local function GetSourcesToRemove(theirs, profile)
  local writing = theirs.sources or {}
  local texts, short = Core.TSM.GetCustomSourceStrings(), {}
  for _, name in ipairs(Core.Logic.Formulas.SHORT_LIST) do
    short[name] = true
  end

  local candidates, any = {}, false
  for name, text in pairs(texts) do
    if writing[name] == nil and not short[name] and IsOurs(name, text) then
      candidates[name], any = true, true
    end
  end

  if not any then
    return {}
  end

  local read, seen = {}, {} -- the names used by texts that stay, and the texts already looked at
  for _, text in ipairs(Core.TSM.GetPriceStrings(GetAfterWrite(theirs, profile))) do
    if not seen[text] then
      seen[text] = true
      for name in pairs(FindNames(text)) do read[name] = true end
    end
  end

  -- A source that stays reads names too, so keeping one can keep others: go on until nothing changes
  local after = {}
  for name, text in pairs(texts) do after[name] = text end
  for name, text in pairs(writing) do after[name] = text end
  local counted, changed = {}, true
  while changed do
    changed = false
    for name, text in pairs(after) do
      if not candidates[name] and not counted[name] then
        counted[name] = true
        for named in pairs(FindNames(text)) do read[named] = true end
      end
    end

    for name in pairs(candidates) do
      if read[name] then
        candidates[name], changed = nil, true
      end
    end
  end

  local names = {}
  for name in pairs(candidates) do names[#names + 1] = name end
  table.sort(names)
  return names
end

--- Get the parts of a setup to write by the player-wins rules: ours only where nothing of the player's is in the way
local function GetAddedFields(theirs, profile)
  local function GetOwnPart(field) return GetTablePart(field, profile) end
  local added = {}
  if type(theirs.sources) == "table" then
    local mine, part, kept = GetOwnPart("sources"), {}, {}
    for name, value in pairs(theirs.sources) do
      if mine[name] == nil or IsFlagSource(name) or mine[name] == value or IsOurs(name, mine[name]) then
        part[name] = value
      else
        kept[#kept + 1] = name
      end
    end

    table.sort(kept)
    added.sources, added.keptSources = part, kept
  end

  -- A format goes with its source, so a source the player keeps doesn't get our format
  if type(theirs.sourceFormats) == "table" then
    local part = {}
    for name, format in pairs(theirs.sourceFormats) do
      if added.sources and added.sources[name] ~= nil then
        part[name] = format
      end
    end

    added.sourceFormats = part
  end

  if type(theirs.groups) == "table" then
    local mine, part = GetOwnPart("groups"), {}
    for path, group in pairs(theirs.groups) do
      -- Base Group takes only our Auctioning, and only over TSM's stock one: every group that sets none follows it
      if mine[path] == nil then
        part[path] = group
      elseif
        path == TSM.BASE_GROUP
        and type(group) == "table"
        and type(mine[path]) == "table"
        and type(group.Auctioning) == "table"
        and TSM.IsStockOperations(mine[path].Auctioning)
      then
        part[path] = { Auctioning = group.Auctioning }
      end
    end

    added.groups = part
    if part[TSM.BASE_GROUP] then
      -- The player's groups with no operations are held, or Base Group's new one would sell what they keep
      local plan, ours, held = Core.DNSGroup.PlanBuild(profile), {}, {}
      -- Not our own groups: a blank one follows Base Group
      for _, path in pairs(plan and plan.pathOf or {}) do ours[path] = true end
      --- Check whether a group sets every kind itself already, so there's nothing to hold
      local function DoesSetEveryKind(group)
        for _, kind in ipairs(TSM.OPERATION_KINDS) do
          if type(group[kind]) ~= "table" or not group[kind].override then
            return false
          end
        end

        return true
      end

      for path, group in pairs(mine) do
        if
          type(path) == "string"
          and path ~= TSM.BASE_GROUP
          and not ours[path]
          and type(group) == "table"
          and not DoesSetEveryKind(group)
          and TSM.HasOperations(path, profile) == false
        then
          held[path] = true
        end
      end

      -- Kept apart from the groups: a merge keeps the player's lists for kinds the setup ships no operations for
      added.doNotSell = held
    end
  end

  if type(theirs.items) == "table" then
    local mine, part = GetOwnPart("items"), {}
    for item, path in pairs(theirs.items) do
      if TSM.GetStoredItemKey(item, mine) == nil then
        part[item] = path
      end
    end

    added.items = part
  end

  if type(theirs.operations) == "table" then
    local mine, part = GetOwnPart("operations"), {}
    for module, operations in pairs(theirs.operations) do
      local myModule = type(mine[module]) == "table" and mine[module] or {}
      local moduleOperations = {}
      for name, operation in pairs(operations) do
        if myModule[name] == nil then
          moduleOperations[name] = operation
        end
      end

      if next(moduleOperations) then
        part[module] = moduleOperations
      end
    end

    added.operations = part
  end

  if type(theirs.settings) == "table" then
    -- Only the tooltip blocks ours replace go off. A Destroying filter still TSM's own takes ours if its source is ours
    added.settings = TSM.GetSettingsWithBlocksOff()
    local filter = theirs.settings[TSM.KEYS.destroyFilter]
    if filter and added.sources and added.sources[filter] and TSM.IsStockDestroyFilter() then
      added.settings[TSM.KEYS.destroyFilter] = filter
    end
  end

  -- Only while it's still TSM's own order
  if type(theirs.gatheringSources) == "table" and TSM.IsStockGathering(GetSetupPart("gatheringSources", profile)) then
    added.gatheringSources = theirs.gatheringSources
  end

  return added
end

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

-- Whether TSM keeps a part once for every profile, as it can with operations
M.IsSharedPart = TSM.IsSharedSetupPart

--- Check whether TSM is brand new to this player: no groups, and only its stock profile
---@return boolean
function M.IsCleanTSM()
  return #TSM.GetGroupPaths() == 0 and #TSM.GetProfiles() <= 1
end

--[[
  Get where a choice of the Preferred settings lands. The ask, the preview and the write all read this.
  profile: our TSM profile. No other one the player has is ever written.
  copyFrom: the profile that Keep my TSM groups copies into it first, while TSM doesn't have ours yet.
  basis: the profile whose groups, items and operations the write meets.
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
    local current = M.GetProfile()
    return { profile = profile, basis = current, rules = M.MODE_ADD, copyFrom = current }
  end

  return { profile = profile, basis = profile, rules = M.MODE_FRESH }
end

--- Count what a choice of the Preferred settings would change, and return its plan too
---@param mode string|nil
---@return table|nil changes, table|nil plan
function M.GetPreferredPreview(mode)
  local setup = M.UpgradeSnapshot(M.GetPreferred())
  if not setup then
    return nil
  end

  local plan = M.GetApplyPlan(mode)
  return M.PreviewChanges(setup, plan.basis, plan.rules == M.MODE_ADD and M.MODE_ADD or nil), plan
end

--- Check whether applying a setup would change anything in TSM. No snapshot means the Preferred settings
function M.HasChanges(snapshot, mode)
  if not M.Check() then
    return false
  end

  if snapshot == nil then
    local changes, plan = M.GetPreferredPreview(mode)
    -- Making the copy counts too, even when nothing gets added to it
    return changes ~= nil and (changes.total > 0 or plan.copyFrom ~= nil)
  end

  local setup = M.UpgradeSnapshot(snapshot)
  return (setup ~= nil and M.PreviewChanges(setup).total > 0) and true or false
end

--- Check whether all that's left are TSM settings the player may have set back on purpose
---@param mode string|nil
---@return boolean
function M.DoOnlyOwnSettingsChange(mode)
  local changes, plan = M.GetPreferredPreview(mode)
  if not changes or plan.copyFrom or changes.total == 0 then
    return false
  end

  local off = changes.blocksOff
  local filter = changes.destroyFilter and not M.IsNewerThanApplied()
  return changes.total == (off.crafting and 1 or 0) + (off.disenchant and 1 or 0) + (filter and 1 or 0)
end

--- Get the TSM profile the Preferred settings go into, by the name it has now, or nil for an imported setup
---@param snapshot table|nil
---@return string|nil
function M.GetTargetProfile(snapshot)
  if snapshot ~= nil then
    return nil
  end

  local applied = M.db.global.applied
  local name = type(applied) == "table" and applied.isOurs and applied.profile
  -- One that only took over our profile's name is the player's
  if name and TSM.HasProfile(name) and not Core.ProfileMatch.IsReplaced(name) then
    return name
  end

  return M.PREFERRED_PROFILE
end

--- Fill in isOurs on an older record, by the profile's name. Runs at login, before any rename is followed
function M.NoteOurs()
  local applied = M.db.global.applied
  if type(applied) == "table" and applied.isOurs == nil then
    applied.isOurs = applied.profile == M.PREFERRED_PROFILE
  end
end

--- Forget our profile once it's deleted in TSM, so one the player names the same later is never taken for ours
---@param name string
function M.ForgetOurs(name)
  local applied = M.db.global.applied
  if type(applied) == "table" and applied.isOurs and applied.profile == name then
    applied.profile, applied.isOurs = M.PREFERRED_PROFILE, false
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
