-- RT Setup: comparing a setup with the player's TSM (RTSetup.lua is the module; this is part of it, split off it by
-- job). How a setup's group merges with the player's, the player-wins rules (Keep my TSM groups writes by them
-- into a copy of the player's profile), which old sources of ours go, and where each choice lands (M.ApplyPlan).
-- The plan of a write, which the preview counts and the write runs, is Plan.lua's.

local _, ns = ...
local Core, M = ns.Core, ns.RTSetup
local TSM = Core.TSM
local SetupKey, SetupPart = TSM.SetupKey, TSM.SetupPart

-- What TSM holds for a setup part right now, in a profile ({} when it has none, or holds no table there). TSM's own
-- table: read it, never write into it.
local function TablePart(field, profile)
  local value = SetupPart(field, profile)
  return type(value) == "table" and value or {}
end

-- Whether two values are the same, tables compared by what's in them (at every depth; the core's)
local Same = Core.Same
M.Same = Same

-- A setup's group as it lands on yours when merging (Apply): its operations for every module it ships
-- operations for; for a module it ships none for (Mailing: those name your own characters), yours stay. So do the
-- modules the shipped group says nothing about: TSM fills in every group's other operation lists itself (a group
-- that doesn't override a kind takes its parent's), and those are TSM's, not a difference to "fix" (the preview
-- kept saying "Will change" after an Apply).
-- A group is { [TSM module] = the operations assigned to it }. shippedOperations = the setup's operations by
-- module.
local function MergedGroup(theirs, mine, shippedOperations)
  if type(theirs) ~= "table" then
    return theirs
  end

  local merged = Core.Copy(theirs)
  if type(mine) == "table" then
    for module, assigned in pairs(mine) do
      if shippedOperations[module] == nil or theirs[module] == nil then
        merged[module] = type(assigned) == "table" and Core.Copy(assigned) or assigned
      end
    end
  end

  return merged
end

-- Whether a custom source is one of RoboTools' own flags (the Suggest and posting read them, so Add replaces a
-- same-named one of the player's)
local function IsFlagSource(name)
  for _, key in ipairs(Core.Flags.Keys()) do
    if Core.Flags.IsDefault(key) and Core.Flags.Source(key) == name then
      return true
    end
  end

  return false
end

-- ============================================================================
-- Which custom sources are RoboTools' own, and which old ones an Apply of the Preferred settings takes out. A
-- source is ours by its text, never its name alone: a text a version of the Preferred settings shipped under that
-- name (Data.lua's `shipped`, every one ever committed), what RoboTools last wrote there (Core.Prices.WroteText), or
-- an old knob holding a plain number (Apply reads those into the levers first: Core.Prices.ImportOldLevers). An old
-- one goes only when it is ours, isn't on the short list, and nothing TSM keeps still names it once the setup's
-- sources are written (TSM.PriceStrings: operations of every profile, settings, TSM's tooltip lines; and every
-- custom source that stays). Backed up first, like the rest of an Apply, and named in the preview.
-- ============================================================================

local Lang = Core.Logic.Lang
local shippedTrees = {} -- shipped text -> its tree (false when it doesn't parse), parsed once

--- Two texts that read the same in TSM (the same tree: TSM may lowercase or space a text it saves again)
local function SameText(shipped, text)
  if shipped == text then
    return true
  end

  local tree = shippedTrees[shipped]
  if tree == nil then
    tree = Lang.Parse(shipped) or false
    shippedTrees[shipped] = tree
  end

  local other = tree and Lang.Parse(text:lower())
  return other and Lang.Same(tree, other) or false
end

local oldKnobs = {} -- an old TSM knob's name -> true (the levers' `old` names)
for _, lever in ipairs(Core.Levers.LIST) do
  if lever.old then
    oldKnobs[lever.old] = true
  end
end

-- Whether TSM's custom source `name`, holding `text`, is RoboTools' own (the rule above)
---@param name string
---@param text string|nil
---@return boolean
local function IsOurs(name, text)
  if type(name) ~= "string" or type(text) ~= "string" then
    return false
  end

  if Core.Prices.WroteText(name, text) then
    return true
  end

  local shipped = type(ns.RTSetupData) == "table"
    and type(ns.RTSetupData.shipped) == "table"
    and ns.RTSetupData.shipped[name]
  for _, old in ipairs(type(shipped) == "table" and shipped or {}) do
    if SameText(old, text) then
      return true
    end
  end

  return oldKnobs[name] and next(Core.Prices.OldLevers({ [name] = text }).values) ~= nil or false
end

M.IsOurSource = IsOurs

-- The source names a text reads (lowercase), or, when it doesn't parse, every word in it that could be one (so a
-- text TSM can't read still keeps what it names)
local function NamesIn(text)
  local lower = text:lower()
  local tree = Lang.Parse(lower)
  if tree then
    return Lang.Names(tree)
  end

  local names = {}
  for word in lower:gmatch("[%a_][%w_]*") do names[word] = true end
  return names
end

-- What TSM will hold, once a setup's parts are written, at the keys the write replaces: each allow-listed setting
-- whole, and the operations with the setup's taking the place of same-named ones (as TSM.MergeOperations writes
-- them). For TSM.PriceStrings, so the removal is worked out on what TSM holds after the write, before it happens.
local function AfterWrite(theirs, profile)
  local instead = {}
  for setting, value in pairs(theirs.settings or {}) do
    local key = M.SETTING_NAMES[setting] and SetupKey(setting)
    if key then
      instead[key] = value
    end
  end

  local key = type(theirs.operations) == "table" and SetupKey("operations", profile)
  if key then
    local merged = {}
    for module, operations in pairs(TablePart("operations", profile)) do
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

-- The old custom sources of RoboTools' an Apply takes out, sorted, worked out before it writes: `theirs` = what it
-- writes (a snapshot's fields, or Add's part of them: sources, settings, operations), `profile` = where its
-- operations go. Only for the Preferred settings (an imported setup removes nothing). The preview lists exactly
-- these, and Apply takes out no other.
---@param theirs table
---@param profile string|nil
---@return string[]
local function SourcesToRemove(theirs, profile)
  local writing = theirs.sources or {}
  local texts, short = Core.TSM.CustomSourceStrings(), {}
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

  local read, seen = {}, {} -- what is still named by a text that stays; the texts already read
  for _, text in ipairs(Core.TSM.PriceStrings(AfterWrite(theirs, profile))) do
    if not seen[text] then
      seen[text] = true
      for name in pairs(NamesIn(text)) do read[name] = true end
    end
  end

  -- (a source that stays reads its names too: every one not taken out, by the text it has after the write; one
  -- kept because something names it then keeps what it names, until nothing more changes)
  local after = {}
  for name, text in pairs(texts) do after[name] = text end
  for name, text in pairs(writing) do after[name] = text end
  local counted, changed = {}, true
  while changed do
    changed = false
    for name, text in pairs(after) do
      if not candidates[name] and not counted[name] then
        counted[name] = true
        for named in pairs(NamesIn(text)) do read[named] = true end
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

-- The player-wins rules (2.2's Add to my profile; Keep my TSM groups writes by them into a copy of the player's
-- profile, and so does any write into a Preferred profile TSM already has: M.ApplyPlan), the one home of them: the
-- parts of a setup that are written into a TSM profile by them, as a snapshot's fields, so Preview counts and Write
-- writes only these (both merging, as for any setup). `profile` = the one whose groups they meet. The player wins
-- everywhere:
--   sources and their formats: ours where the player has none of that name, where what is there is ours by its
--     text (IsOurs: an old version of it, or our last write), and RoboTools' own flags; a same-named source of the
--     player's otherwise stays theirs (`keptSources`, named in the preview and the report: TSM reads theirs there);
--   groups: a group the player doesn't have; Base Group takes only our Auctioning, and only while the player's is
--     TSM's stock one (every group of theirs that doesn't set its own follows Base Group, and TSM copies it down at
--     load); its other kinds stay theirs;
--   doNotSell (when Base Group takes ours): every group of the player's that lists no operation of any kind (it reads
--     Do Not Sell) is set to "none of its own" for every kind, so ours can't flow into it at TSM's load (it
--     would start selling what the player keeps). RoboTools' own groups there (taken, made or already holding a
--     job) are left out: a blank one follows Base Group. A group that takes the player's own operations from above
--     lists them, so isn't held.
--     { [path] = true }, written apart from the groups (a merge would keep the kinds the setup ships none for);
--   items: only one the profile groups nowhere; operations: only a name the player has none of;
--   TSM settings: only TSM's own Crafting and Disenchant tooltip blocks go off, each where RT Tooltip shows its own
--     (TSM.OwnBlocksOff), and its Destroying filter takes ours while it is still TSM's own (TSM.IsStockDestroyFilter)
--     and the source it names is ours there; the gathering order: ours only while the profile's is still TSM's own
--     (TSM.IsStockGathering).
-- The shape (RoboTools' own groups) is the core's to work out: Core.DNSGroup.PlanInto.
local function AddedFields(theirs, profile)
  local function Mine(field) return TablePart(field, profile) end
  local added = {}
  if type(theirs.sources) == "table" then
    local mine, part, kept = Mine("sources"), {}, {}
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

  -- (a format goes with its source: written only where the source is, so a source of the player's that has no format
  -- of its own doesn't get ours)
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
    local mine, part = Mine("groups"), {}
    for path, group in pairs(theirs.groups) do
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
      local plan, ours, held = Core.DNSGroup.PlanInto(profile), {}, {}
      for _, path in pairs(plan and plan.pathOf or {}) do ours[path] = true end
      -- (one that sets every kind itself already, TSM's own Do Not Sell, has nothing to write)
      local function SetsEveryKind(group)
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
          and not SetsEveryKind(group)
          and TSM.GroupHasOperations(path, profile) == false
        then
          held[path] = true
        end
      end

      added.doNotSell = held
    end
  end

  if type(theirs.items) == "table" then
    local mine, part = Mine("items"), {}
    for item, path in pairs(theirs.items) do
      if TSM.StoredItemKey(item, mine) == nil then
        part[item] = path
      end
    end

    added.items = part
  end

  if type(theirs.operations) == "table" then
    local mine, part = Mine("operations"), {}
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
    added.settings = TSM.OwnBlocksOff()
    local filter = theirs.settings[TSM.KEYS.destroyFilter]
    if filter and added.sources and added.sources[filter] and TSM.IsStockDestroyFilter() then
      added.settings[TSM.KEYS.destroyFilter] = filter
    end
  end

  -- (the gathering order only where TSM's own still stands: there is nothing of the player's to keep)
  if type(theirs.gatheringSources) == "table" and TSM.IsStockGathering(SetupPart("gatheringSources", profile)) then
    added.gatheringSources = theirs.gatheringSources
  end

  return added
end

-- (What applying a setup would change, M.Preview, is the count of its write's plan: Plan.lua.)

-- The readable names of the settings a preview (M.Preview's changes) changes for every profile: each allow-listed
-- setting and the source formats. The gathering order isn't one of them: TSM keeps it per profile.
function M.SettingNames(changes)
  local names = {}
  for _, setting in ipairs(changes.settings.changed) do
    names[#names + 1] = M.SETTING_NAMES[setting] or setting
  end

  if changes.formats > 0 then
    names[#names + 1] = "custom source formats"
  end

  return names
end

-- Whether TSM keeps a part ("operations", when its store-operations-globally setting is on) once for every
-- profile, not per profile (the core's)
M.IsSharedPart = TSM.IsSharedSetupPart

-- Whether TSM is brand new to this player: no groups of their own and only its stock profile. Nothing of theirs
-- could be replaced, so the Preferred settings' preview says what it does and skips the counts.
---@return boolean
function M.IsCleanTSM()
  return #TSM.GroupPaths() == 0 and #TSM.Profiles() <= 1
end

-- Where a choice of the Preferred settings lands, the one home of it: the ask, the preview and the write
-- all read this, so what the player agrees to is what is written. Both choices write RoboTools' own TSM profile
-- (M.TargetProfile: "RoboTools", or the name the player gave it since) and move every character to it; another
-- profile the player is on is never written.
--   profile  = M.TargetProfile()
--   copyFrom = the profile Keep my TSM groups (mode = M.MODE_ADD) copies into it first, the one this character is on:
--              only while TSM has no such profile yet
--   basis    = the profile whose groups, items and operations the write meets, so the one a preview compares with:
--              "RoboTools" once TSM has it; before that the copy's source for Keep, and for Start fresh "RoboTools"
--              itself, which reads as empty
--   rules    = M.MODE_ADD: the player wins (AddedFields, the strict shape); M.MODE_FRESH: every part merges in, only
--              ever into the profile Start fresh makes empty in the same write. Once TSM has "RoboTools", whatever is
--              in it is the player's (a rerun, or one they went back from), so either choice writes by the
--              player-wins rules and nothing is copied over it.
---@param mode string|nil M.MODE_ADD (Keep my TSM groups), else Start fresh
---@return { profile: string, basis: string|nil, rules: string, copyFrom: string|nil }
function M.ApplyPlan(mode)
  local profile = M.TargetProfile()
  if TSM.HasProfile(profile) then
    return { profile = profile, basis = profile, rules = M.MODE_ADD }
  end

  if mode == M.MODE_ADD then
    local current = M.Profile()
    return { profile = profile, basis = current, rules = M.MODE_ADD, copyFrom = current }
  end

  return { profile = profile, basis = profile, rules = M.MODE_FRESH }
end

-- What applying the Preferred settings by a choice would change (M.Preview's changes, by that choice's plan: the
-- profile it compares with and its rules), and the plan; nil when they can't be read
---@param mode string|nil
---@return table|nil changes, table|nil plan
function M.PreferredPreview(mode)
  local setup = M.UpgradeSnapshot(M.Preferred())
  if not setup then
    return nil
  end

  local plan = M.ApplyPlan(mode)
  return M.Preview(setup, plan.basis, plan.rules == M.MODE_ADD and M.MODE_ADD or nil), plan
end

-- Whether applying a setup would change anything in the current TSM: the Preferred settings (no snapshot
-- given; mode = M.MODE_ADD for Keep my TSM groups, else Start fresh) or an imported one. Making the copy counts: a
-- Keep that would add nothing to the player's profile still makes "RoboTools" and moves every character to it.
-- false too when the setup can't be read or TSM's saved data isn't as expected (M.Check).
function M.HasChanges(snapshot, mode)
  if not M.Check() then
    return false
  end

  if snapshot == nil then
    local changes, plan = M.PreferredPreview(mode)
    return changes ~= nil and (changes.total > 0 or plan.copyFrom ~= nil)
  end

  local setup = M.UpgradeSnapshot(snapshot)
  return (setup ~= nil and M.Preview(setup).total > 0) and true or false
end

-- Whether all a choice would still change is TSM settings the player may have set back on purpose, so the page offers
-- Apply without pointing at it: TSM's own tooltip blocks, and its Destroying filter once this version was applied
---@param mode string|nil
---@return boolean
function M.OnlyOwnSettingsChange(mode)
  local changes, plan = M.PreferredPreview(mode)
  if not changes or plan.copyFrom or changes.total == 0 then
    return false
  end

  local off = changes.blocksOff
  local filter = changes.destroyFilter and not M.NewerThanApplied()
  return changes.total == (off.crafting and 1 or 0) + (off.disenchant and 1 or 0) + (filter and 1 or 0)
end

-- The TSM profile a setup's groups and operations go into: the Preferred settings' own (no snapshot given), whatever
-- the choice; nil for an imported one (the active profile). Their own is the one we last set up, by the name it has in
-- TSM now (the applied record follows a rename, M.FollowRename), also beside another "RoboTools"; else
-- M.PREFERRED_PROFILE. Never the player's own: a record of 2.2's there isn't isOurs, and a renamed one whose groups are
-- all gone is another profile that got its name (ProfileMatch.IsReplaced).
---@param snapshot table|nil
---@return string|nil
function M.TargetProfile(snapshot)
  if snapshot ~= nil then
    return nil
  end

  local applied = M.db.global.applied
  local name = type(applied) == "table" and applied.isOurs and applied.profile
  if name and TSM.HasProfile(name) and not Core.ProfileMatch.IsReplaced(name) then
    return name
  end

  return M.PREFERRED_PROFILE
end

-- A record from before isOurs: the profile is the one RoboTools made when it has that name. (Run at login before any
-- rename is followed, so by the name it had then.)
function M.NoteOurs()
  local applied = M.db.global.applied
  if type(applied) == "table" and applied.isOurs == nil then
    applied.isOurs = applied.profile == M.PREFERRED_PROFILE
  end
end

-- The profile RoboTools made was deleted in TSM: the record goes back to its first name and is no profile's, so one of
-- the player's own that gets either name later is never taken for ours.
---@param name string
function M.ForgetOurs(name)
  local applied = M.db.global.applied
  if type(applied) == "table" and applied.isOurs and applied.profile == name then
    applied.profile, applied.isOurs = M.PREFERRED_PROFILE, false
  end
end

-- What the levers page's Update TSM (M.WriteLevers) would do: the short list made from the levers as the player set
-- them (M.Preferred), only its sources and their formats, by Add's rules (AddedFields: ours where TSM has none of that
-- name or what is there is ours by its text, the flags always; a same-named one of the player's stays, `kept`), and
-- RoboTools' old sources that nothing reads once those are written (SourcesToRemove), so the ask and the write can't
-- disagree. `waiting` = the levers TSM's strings don't have yet (Core.Prices.Waiting); `outOfDate` = there is
-- something to write (a lever waits, TSM's short-list names aren't any write of ours, or a formula changed since
-- the write TSM holds: Core.Prices.OutOfDate); `formulasChanged` = that last one alone (Core.Prices.FormulasChanged),
-- for the ask's wording. nil when the Preferred settings can't be read.
---@return { waiting: table[], outOfDate: boolean, formulasChanged: boolean, fields: table, levers: table,
--- removed: string[], kept: string[] }|nil
function M.PlanLeverWrite()
  local preferred = M.Preferred()
  if type(preferred) ~= "table" or type(preferred.fields) ~= "table" then
    return nil
  end

  local fields = AddedFields({ sources = preferred.fields.sources, sourceFormats = preferred.fields.sourceFormats })
  return {
    waiting = Core.Prices.Waiting(),
    outOfDate = Core.Prices.OutOfDate(),
    formulasChanged = Core.Prices.FormulasChanged(),
    fields = fields,
    levers = preferred.levers,
    removed = SourcesToRemove(fields),
    kept = fields.keptSources or {},
  }
end

-- What Saves.lua takes from this file too (it lists them at its top, under these names)
M.setupParts.MergedGroup, M.setupParts.AddedFields = MergedGroup, AddedFields
M.setupParts.SourcesToRemove = SourcesToRemove
