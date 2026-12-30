--[[
  Reset RoboTools Settings, for everything or one module. It never touches TSM. It makes no backup and there's no way
  back, so the caller asks first, and reloads after.
  A module's spec can list global keys to treat differently:
  keepGlobal: a reset leaves them alone
  loginRecords: a reset clears them, but they don't count as a change (Core.AreSettingsAtDefaults)
]]

local _, ns = ...
local Core = ns.Core

-- For a module on defaults because its saved settings are a newer version's or broken
local NOT_THIS_SESSION = "%s's saved settings can't be changed this session, so nothing was reset."

-- For a reset that broke on the way, after every table was put back
local STOPPED = "Nothing was reset: %s."

--- List the modules whose saved settings are their own this session, not a newer version's or broken ones
---@return RoboTools.Module[]
function Core.GetModulesOnOwnSettings()
  local list = {}
  for _, M in ipairs(Core.moduleOrder) do
    if M.db and M.db.saved and not M.hasNewerSettings and not M.hasBrokenSettings then
      list[#list + 1] = M
    end
  end

  return list
end

local function GetKeptKeys(M)
  local keptKeys = {}
  for _, key in ipairs(M.spec.keepGlobal or {}) do keptKeys[key] = true end
  return keptKeys
end

--- Get the keys a compare of settings leaves out
local function GetNotComparedKeys(M)
  local skippedKeys = GetKeptKeys(M)
  for _, key in ipairs(M.spec.loginRecords or {}) do skippedKeys[key] = true end
  return skippedKeys
end

--- Empty a table in place, but for the kept keys
local function WipeTable(target, keptKeys)
  for key in pairs(target) do
    if not (keptKeys and keptKeys[key]) then
      target[key] = nil
    end
  end
end

--- Copy source's entries into target, but for the skipped keys
local function CopyInto(target, source, skippedKeys)
  for key, value in pairs(source) do
    if not (skippedKeys and skippedKeys[key]) then
      if type(value) == "table" then
        target[key] = Core.Copy(value)
      else
        target[key] = value
      end
    end
  end
end

--- Make what a new install starts with. The migrations run too, since one can set a default
local function CreateNewInstallGlobal(M)
  local newSaved = { profiles = {} } -- like a first login has it
  Core.MigrateSettings(newSaved, M.spec.schema or 0, M.spec.migrations)
  return Core.Fill(newSaved.global or {}, M.spec.defaults and M.spec.defaults.global)
end

--- Copy a value without its empty tables. A module can make one just by reading, and that's no change of a setting
local function CopyWithoutEmptyTables(value)
  if type(value) ~= "table" then
    return value
  end

  local copy = {}
  for key, innerValue in pairs(value) do
    copy[key] = CopyWithoutEmptyTables(innerValue)
  end

  if next(copy) == nil then
    return nil
  end
  return copy
end

--- Check whether a module's settings are a new install's
local function IsModuleAtDefaults(M)
  local saved, skippedKeys = M.db.saved, GetNotComparedKeys(M)
  local currentValues, defaults = {}, {}
  CopyInto(currentValues, saved.global, skippedKeys)
  CopyInto(defaults, CreateNewInstallGlobal(M), skippedKeys)
  if not Core.IsSame(CopyWithoutEmptyTables(currentValues), CopyWithoutEmptyTables(defaults)) then
    return false
  end

  for _, profile in pairs(saved.profiles) do
    if not Core.IsSame(CopyWithoutEmptyTables(profile), CopyWithoutEmptyTables(M.db:FillProfile({}))) then
      return false
    end
  end

  return true
end

--- Check whether a reset would change nothing. True for a module it can't reset too (ask Core.CanResetSettings first)
---@param onlyModule RoboTools.Module|nil
---@return boolean
function Core.AreSettingsAtDefaults(onlyModule)
  for _, M in ipairs(Core.GetModulesOnOwnSettings()) do
    if (onlyModule == nil or M == onlyModule) and not IsModuleAtDefaults(M) then
      return false
    end
  end

  return true
end

--- Work out a module's reset, changing nothing yet. Every table is emptied in place, because the modules hold them
---@return { Reset: fun(), Undo: fun() }
local function PlanReset(M)
  local saved, keptKeys = M.db.saved, GetKeptKeys(M)
  local defaults, valuesBefore = CreateNewInstallGlobal(M), {}

  --[[
    Remember a table's values. The tables inside aren't copied: a reset replaces them whole, and a module may be
    holding one
  ]]
  local function RememberTable(target)
    valuesBefore[target] = {}
    for key, value in pairs(target) do valuesBefore[target][key] = value end
  end

  RememberTable(saved.global)
  for _, profile in pairs(saved.profiles) do RememberTable(profile) end

  local plan = {}
  function plan.Reset()
    WipeTable(saved.global, keptKeys)
    CopyInto(saved.global, defaults, keptKeys)
    for _, profile in pairs(saved.profiles) do
      WipeTable(profile)
      M.db:FillProfile(profile)
    end
  end

  function plan.Undo()
    for target, values in pairs(valuesBefore) do
      WipeTable(target)
      for key, value in pairs(values) do target[key] = value end
    end
  end

  return plan
end

--- Check whether a module's settings can be reset this session. False comes with why
---@param M RoboTools.Module
---@return boolean canReset
---@return string|nil reason
function Core.CanResetSettings(M)
  for _, resettable in ipairs(Core.GetModulesOnOwnSettings()) do
    if resettable == M then
      return true
    end
  end

  return false, NOT_THIS_SESSION:format(tostring(M.title))
end

--- Reset every module's settings on every realm and faction, or just one module's. On an error, nothing changes
---@param onlyModule RoboTools.Module|nil
---@return boolean reset
---@return string|nil reason
function Core.ResetSettings(onlyModule)
  local modules = Core.GetModulesOnOwnSettings()
  if onlyModule then
    local canReset, reason = Core.CanResetSettings(onlyModule)
    if not canReset then
      return false, reason
    end

    modules = { onlyModule }
  end

  local plans = {}
  local isDone = Core.RunSafely(onlyModule or "Settings", "resetting RoboTools' settings", function()
    for index, M in ipairs(modules) do plans[index] = PlanReset(M) end
    for _, plan in ipairs(plans) do plan.Reset() end
    return true
  end)

  if isDone then
    return true
  end

  for _, plan in ipairs(plans) do plan.Undo() end
  return false, STOPPED:format(Core.Backups.WHY_STOPPED)
end
