-- RoboToolsCore, back end: the writes into TSM's saved data that aren't a group change (a group change is written
-- by Groups.lua, Operations.lua and the waiting moves). TSM_API can't make a profile or change sources, operations
-- or settings, so these put the value into the table TSM saves, and TSM loads it at the next reload. Each one says
-- who asks for it and what comes first. The keys are in TSM.KEYS (Core/Engine/TSM.lua).

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

-- Why a write was refused (RT Setup says these in chat after its reload)
local WHY_MISSING, WHY_OTHER_KIND = "this TSM doesn't have it", "this TSM keeps it differently"

-- Adds a key TSM's saved data doesn't have yet (a new TSM profile's part). While the game runs, TSM locks that
-- table against new keys ("Attempting to modify a protected table"); changing a key that's there is fine. TSM
-- reads its saved data only when it loads, so the reload that follows picks it up. A key that's there is left as
-- it is. Who asks: RT Setup's Apply, for the parts the Preferred settings' own profile is missing. true when it
-- was added
---@param key string
---@param value any
---@return boolean
function TSM.AddSavedKey(key, value)
  local db = TSM.DB()
  if not db or type(key) ~= "string" or rawget(db, key) ~= nil then
    return false
  end

  rawset(db, key, value)
  return true
end

-- Writes a value at a key TSM's saved data already has, when it is the same kind of value as what's there (a TSM
-- that keeps something differently is left alone). merge = true: the entries of `value` go into the table that's
-- there, replacing the ones of the same name and never removing one. Without merge the key becomes a copy of
-- `value`. Who asks: RT Setup's Apply and Restore, each after its backup and before its reload, and
-- TSM.WriteGroupData. true, or false + why (plain words, the way RT Setup's report says what it skipped)
---@param key string a full key (TSM.GlobalKey, TSM.ProfileKey)
---@param value any
---@param merge boolean|nil
---@return boolean ok, string|nil why
function TSM.WriteSaved(key, value, merge)
  local db = TSM.DB()
  if not db then
    return false, TSM.WHY_NO_TSM
  end

  local current = db[key]
  local whyNot = TSM.WriteRefusal(current, value, merge)
  if whyNot then
    return false, whyNot
  end

  if merge then
    for entryKey, entry in pairs(value) do
      current[entryKey] = type(entry) == "table" and Core.Copy(entry) or entry
    end

    return true
  end

  db[key] = type(value) == "table" and Core.Copy(value) or value
  return true
end

-- Why TSM.WriteSaved would refuse to write `value` over `current` (what the key holds now), or nil when it would
-- write: the one home of that rule, so a plan can say what a write will skip before anything is written. merge =
-- true needs a table there; a whole write needs something there, of the same kind. Who asks: TSM.WriteSaved, and
-- RT Setup's plan (RTSetup/Plan.lua), with what the key will hold by then (TSM.SetupPartOrNew).
---@param current any
---@param value any
---@param merge boolean|nil
---@return string|nil whyNot
function TSM.WriteRefusal(current, value, merge)
  if merge then
    return type(current) ~= "table" and WHY_OTHER_KIND or nil
  end

  if current == nil then
    return WHY_MISSING
  end

  if type(current) ~= type(value) then
    return WHY_OTHER_KIND
  end
end

-- Adds operations to the ones saved at a key ({ [TSM module] = { [name] = operation } }: a profile's, or the
-- account's when TSM stores operations globally), replacing the ones of the same name and never removing one. A
-- module this TSM keeps no operations for is left out and named in the list that comes back. Who asks: RT Setup's
-- Apply, after its backup. The modules left out ({} when none), or nil + why
---@param key string a full key
---@param operationsByModule table<string, table<string, table>>
---@return string[]|nil skippedModules, string|nil why
function TSM.MergeOperations(key, operationsByModule)
  local db = TSM.DB()
  if not db then
    return nil, TSM.WHY_NO_TSM
  end

  local saved = db[key]
  local whyNot = TSM.WriteRefusal(saved, operationsByModule, true)
  if whyNot then
    return nil, whyNot
  end

  local skippedModules = {}
  for module, operations in pairs(operationsByModule) do
    if not TSM.KeepsOperationsFor(saved, module) then
      skippedModules[#skippedModules + 1] = module
    else
      for name, operation in pairs(operations) do
        saved[module][name] = Core.Copy(operation)
      end
    end
  end

  return skippedModules
end

-- Whether operations saved as `saved` ({ [TSM module] = { [name] = operation } }) have a place for that module's:
-- TSM.MergeOperations leaves out a module they don't. Who asks: it, and RT Setup's plan, before writing.
---@param saved table|nil
---@param module string
---@return boolean
function TSM.KeepsOperationsFor(saved, module)
  return type(saved) == "table" and type(saved[module]) == "table"
end

-- Makes a TSM profile. TSM_API can switch profiles but not make one, so the name goes on TSM's saved list of
-- profiles; TSM gives a listed profile its default for every setting it's missing when it next loads (after a
-- reload), and from then on it's a profile like any other. Who asks: RT Setup's Apply, for the Preferred settings'
-- own profile. true (also when it's there already), or false + why
---@param name string
---@return boolean ok, string|nil why
function TSM.CreateProfile(name)
  local db = TSM.DB()
  if not db then
    return false, TSM.WHY_NO_TSM
  end

  -- (TSM's own rule for a profile's name: some text without the @ its saved keys are split by)
  if type(name) ~= "string" or name == "" or name:find("@", 1, true) then
    return false, "That isn't a name TSM takes for a profile."
  end

  if name == TSM.Profile() then
    return true
  end -- (the profile TSM is on is there, whatever its list looks like)

  local scopeKeys = db[TSM.KEYS.scopeKeys]
  local profiles = type(scopeKeys) == "table" and scopeKeys.profile
  if type(profiles) ~= "table" then
    -- stylua: ignore
    return false, (
      "TSM's saved profiles aren't where this version expects them (built for TSM %s). "
      .. "Nothing was changed."
    ):format(TSM.BUILT_FOR)
  end

  for _, existing in ipairs(profiles) do
    if existing == name then
      return true
    end
  end

  profiles[#profiles + 1] = name
  Core.ProfileMatch.Made(name) -- (ours: never read as one the player renamed)
  return true
end

-- Copies a TSM profile under a new name, the way TSM's own "Copy From" does: the name goes on TSM's saved list
-- (TSM.CreateProfile) and everything TSM saves for `from` (every "p@<from>@..." key: its groups, items, operations,
-- gathering order and whether TSM made its stock operations, the whole of a profile in TSM 4.15) is copied to the
-- same key of `to`. `from` is left exactly as it was. The operations RoboTools keeps for that profile's Do Not Sell
-- groups go along (TSM.CopyKeptOperations). TSM reads the copy when it next loads. Refused when TSM already has
-- `to`: a profile is never written over. Who asks: the shape's own copy (Core.DNSGroup.CopyProfile, for RT Setup's
-- Keep my TSM groups), after the backup and before the reload. true, or false + why
---@param from string the TSM profile to copy
---@param to string the new profile's name
---@return boolean ok, string|nil why
function TSM.CopyProfile(from, to)
  local db = TSM.DB()
  if not db then
    return false, TSM.WHY_NO_TSM
  end

  if type(from) ~= "string" or from == "" then
    return false, TSM.WHY_NO_PROFILE
  end

  if TSM.HasProfile(to) then
    return false, ('TSM already has a profile named "%s".'):format(tostring(to))
  end

  local ok, why = TSM.CreateProfile(to)
  if not ok then
    return false, why
  end

  -- (a plain compare, never a pattern: a profile's name can hold any character but the @ the keys are split by)
  local prefix, target, copies = "p@" .. from .. "@", "p@" .. to .. "@", {}
  for key, value in pairs(db) do
    if type(key) == "string" and key:sub(1, #prefix) == prefix then
      copies[target .. key:sub(#prefix + 1)] = type(value) == "table" and Core.Copy(value) or value
    end
  end

  -- (rawset, as TSM.AddSavedKey: TSM locks its table against new keys. A key left under a name TSM has no profile
  -- for is nobody's, so the copy takes its place)
  for key, value in pairs(copies) do rawset(db, key, value) end
  TSM.CopyKeptOperations(from, to)
  return true
end

-- TSM's two custom source tables (texts, formats), or nil + why when TSM doesn't keep them where this version
-- expects. Nothing is written when this fails.
local function CustomSourceTables()
  local sources, formats = TSM.Global("customSources"), TSM.Global("customFormats")
  if type(sources) ~= "table" or type(formats) ~= "table" then
    -- stylua: ignore
    return nil, nil, (
      "TSM doesn't keep its custom sources where this version expects (built for TSM %s). "
      .. "Nothing was changed."
    ):format(TSM.BUILT_FOR)
  end

  return sources, formats
end

local WHY_NAME = "TSM names can only use letters." -- (the rule itself: Lang.IsTSMName)

-- Whether TSM.SetCustomSource and TSM.RemoveCustomSource would take every one of these names now (TSM keeps its
-- custom sources where this version expects, and each name is one TSM takes). Changes nothing. Who asks: the Flag
-- Editor, before its ask and again before its backup, so a write it starts can't be refused part-way.
---@param names string[]
---@return boolean ok, string|nil why
function TSM.CanWriteCustomSources(names)
  local sources, _, why = CustomSourceTables()
  if not sources then
    return false, why
  end

  for _, name in ipairs(names) do
    if not Core.Logic.Lang.IsTSMName(name) then
      return false, ("%s: %s"):format(tostring(name), WHY_NAME)
    end
  end

  return true
end

-- Writes one custom source into TSM (account-wide): its text and its format ("gold" / "number" / "pct", gold
-- when left out). TSM reads its saved data when it loads, so the caller reloads after. Who asks: the Flag Editor,
-- after the player's yes and a backup of what was there. true, or false + why
---@param name string lowercase letters only, TSM's rule for a source's name
---@param text string the TSM price string
---@param format string|nil
---@return boolean ok, string|nil why
function TSM.SetCustomSource(name, text, format)
  if not Core.Logic.Lang.IsTSMName(name) then
    return false, WHY_NAME
  end

  if type(text) ~= "string" or text == "" then
    return false, "There's nothing to save."
  end

  local sources, formats, why = CustomSourceTables()
  if not sources then
    return false, why
  end

  sources[name] = text
  formats[name] = format or "gold"
  return true
end

-- Takes one custom source out of TSM: its text, its format and its line in TSM's own tooltip setting, so nothing is
-- left naming it. The caller reloads after. Who asks: the Flag Editor (a flag removed, or put back to how it was),
-- and RT Setup's Apply (an old source of RoboTools' that nothing reads, after its backup). true, or false + why
---@param name string
---@return boolean ok, string|nil why
function TSM.RemoveCustomSource(name)
  local sources, formats, why = CustomSourceTables()
  if not sources then
    return false, why
  end

  sources[name], formats[name] = nil, nil
  local tooltips = TSM.Global("customTooltips")
  if type(tooltips) == "table" then
    tooltips[name] = nil
  end

  return true
end
