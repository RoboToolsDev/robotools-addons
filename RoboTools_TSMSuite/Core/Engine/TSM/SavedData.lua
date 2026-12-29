--[[
  The writes into TSM's saved data that aren't a group change: profiles, settings, operations and custom sources.
  TSM_API can't do these, and TSM loads them at the next reload. The caller has to have a backup, and reload after.
]]

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

-- Why a write was refused, for RT Setup's report
local WHY_MISSING, WHY_OTHER_KIND = "this TSM doesn't have it", "this TSM keeps it differently"

--- Add a key TSM doesn't have yet. rawset, since TSM locks its table against new keys while the game runs
---@param key string
---@param value any
---@return boolean
function TSM.AddSavedKey(key, value)
  local db = TSM.GetDB()
  if not db or type(key) ~= "string" or rawget(db, key) ~= nil then
    return false
  end

  rawset(db, key, value)
  return true
end

--[[
  Write a copy of a value at a key TSM already has, if it's the same kind of value as what's there.
  With merge, entries are added and replaced and none removed. Without it, the old value is gone.
]]
---@param key string a full key (TSM.GetGlobalKey, TSM.GetProfileKey)
---@param value any
---@param merge boolean|nil
---@return boolean ok, string|nil reason
function TSM.WriteSaved(key, value, merge)
  local db = TSM.GetDB()
  if not db then
    return false, TSM.WHY_NO_TSM
  end

  local currentValue = db[key]
  local reason = TSM.GetWriteRefusal(currentValue, value, merge)
  if reason then
    return false, reason
  end

  if merge then
    for entryKey, entry in pairs(value) do
      currentValue[entryKey] = type(entry) == "table" and Core.Copy(entry) or entry
    end

    return true
  end

  db[key] = type(value) == "table" and Core.Copy(value) or value
  return true
end

--- Get why TSM.WriteSaved would refuse a write, or nil. RT Setup's plan asks too, so both follow one rule
---@param currentValue any
---@param value any
---@param merge boolean|nil
---@return string|nil reason
function TSM.GetWriteRefusal(currentValue, value, merge)
  if merge then
    return type(currentValue) ~= "table" and WHY_OTHER_KIND or nil
  end

  if currentValue == nil then
    return WHY_MISSING
  end

  if type(currentValue) ~= type(value) then
    return WHY_OTHER_KIND
  end
end

--- Add operations to the ones saved at a key, replacing those of the same name. Gives the modules TSM has no place for
---@param key string a full key
---@param operationsByModule table<string, table<string, table>>
---@return string[]|nil skippedModules, string|nil reason
function TSM.MergeOperations(key, operationsByModule)
  local db = TSM.GetDB()
  if not db then
    return nil, TSM.WHY_NO_TSM
  end

  local saved = db[key]
  local reason = TSM.GetWriteRefusal(saved, operationsByModule, true)
  if reason then
    return nil, reason
  end

  local skippedModules = {}
  for module, operations in pairs(operationsByModule) do
    if not TSM.CanKeepOperations(saved, module) then
      skippedModules[#skippedModules + 1] = module
    else
      for name, operation in pairs(operations) do
        saved[module][name] = Core.Copy(operation)
      end
    end
  end

  return skippedModules
end

--- Check whether saved operations have a place for a TSM module's
---@param saved table|nil
---@param module string
---@return boolean
function TSM.CanKeepOperations(saved, module)
  return type(saved) == "table" and type(saved[module]) == "table"
end

--[[
  Make a TSM profile. TSM_API can't, so the name goes on TSM's saved list, and TSM fills in its settings at the next
  load. Don't switch to it before that, or it runs without settings. True when it's there already.
]]
---@param name string
---@return boolean ok, string|nil reason
function TSM.CreateProfile(name)
  local db = TSM.GetDB()
  if not db then
    return false, TSM.WHY_NO_TSM
  end

  -- TSM's saved keys are split by @, so a name can't have one
  if type(name) ~= "string" or name == "" or name:find("@", 1, true) then
    return false, "That isn't a name TSM takes for a profile."
  end

  -- The profile TSM is on is there, whatever its list looks like
  if name == TSM.GetProfile() then
    return true
  end

  local scopeKeys = db[TSM.KEYS.scopeKeys]
  local profiles = type(scopeKeys) == "table" and scopeKeys.profile
  if type(profiles) ~= "table" then
    -- stylua: ignore
    return false, (
      "TSM's saved profiles aren't where this version expects them (built for TSM %s). "
      .. "Nothing was changed."
    ):format(TSM.BUILT_FOR)
  end

  for _, listedProfile in ipairs(profiles) do
    if listedProfile == name then
      return true
    end
  end

  profiles[#profiles + 1] = name
  -- So it's never read as one the player renamed
  Core.ProfileMatch.NoteMadeProfile(name)
  return true
end

--[[
  Copy a TSM profile under a new name, like TSM's own "Copy From": every "p@<from>@..." key, and what RoboTools keeps
  for its Do Not Sell groups. A profile that's there already is never written over.
]]
---@param from string the TSM profile to copy
---@param to string the new profile's name
---@return boolean ok, string|nil reason
function TSM.CopyProfile(from, to)
  local db = TSM.GetDB()
  if not db then
    return false, TSM.WHY_NO_TSM
  end

  if type(from) ~= "string" or from == "" then
    return false, TSM.WHY_NO_PROFILE
  end

  if TSM.HasProfile(to) then
    return false, ('TSM already has a profile named "%s".'):format(tostring(to))
  end

  local ok, reason = TSM.CreateProfile(to)
  if not ok then
    return false, reason
  end

  -- A plain compare, since a profile's name can hold pattern characters
  local prefix, target, copies = "p@" .. from .. "@", "p@" .. to .. "@", {}
  for key, value in pairs(db) do
    if type(key) == "string" and key:sub(1, #prefix) == prefix then
      copies[target .. key:sub(#prefix + 1)] = type(value) == "table" and Core.Copy(value) or value
    end
  end

  -- rawset, like TSM.AddSavedKey. TSM has no profile by this name, so a key left under it is nobody's
  for key, value in pairs(copies) do rawset(db, key, value) end
  TSM.CopyKeptOperations(from, to)
  return true
end

--- Get TSM's two custom source tables (texts, formats), or nil, nil + why
local function GetCustomSourceTables()
  local sources, formats = TSM.GetGlobal("customSources"), TSM.GetGlobal("customFormats")
  if type(sources) ~= "table" or type(formats) ~= "table" then
    -- stylua: ignore
    return nil, nil, (
      "TSM doesn't keep its custom sources where this version expects (built for TSM %s). "
      .. "Nothing was changed."
    ):format(TSM.BUILT_FOR)
  end

  return sources, formats
end

local WHY_NAME = "TSM names can only use letters." -- Lang.IsTSMName has the rule

--- Check whether TSM would take a write to all these sources. Ask before writing, so it can't stop half way
---@param names string[]
---@return boolean ok, string|nil reason
function TSM.CanWriteCustomSources(names)
  local sources, _, reason = GetCustomSourceTables()
  if not sources then
    return false, reason
  end

  for _, name in ipairs(names) do
    if not Core.Logic.Lang.IsTSMName(name) then
      return false, ("%s: %s"):format(tostring(name), WHY_NAME)
    end
  end

  return true
end

--- Write one custom source into TSM, for the whole account. The caller backs up first and reloads after
---@param name string lowercase letters only, TSM's rule for a source's name
---@param text string the TSM price string
---@param format string|nil
---@return boolean ok, string|nil reason
function TSM.SetCustomSource(name, text, format)
  if not Core.Logic.Lang.IsTSMName(name) then
    return false, WHY_NAME
  end

  if type(text) ~= "string" or text == "" then
    return false, "There's nothing to save."
  end

  local sources, formats, reason = GetCustomSourceTables()
  if not sources then
    return false, reason
  end

  sources[name] = text
  formats[name] = format or "gold"
  return true
end

--[[
  Take a custom source out of TSM, its tooltip line too. The caller has to check first that nothing in TSM reads it,
  have a backup, and reload after.
]]
---@param name string
---@return boolean ok, string|nil reason
function TSM.RemoveCustomSource(name)
  local sources, formats, reason = GetCustomSourceTables()
  if not sources then
    return false, reason
  end

  sources[name], formats[name] = nil, nil
  local tooltips = TSM.GetGlobal("customTooltips")
  if type(tooltips) == "table" then
    tooltips[name] = nil
  end

  return true
end
