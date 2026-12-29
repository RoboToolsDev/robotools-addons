--[[
  Reset RoboTools Settings, for everything or one module. It never touches TSM. It makes no backup and there's no way
  back, so the caller asks first, and reloads after.
  A module's spec can list global keys to treat differently:
  keepGlobal: a reset leaves them alone
  loginRecords: a reset clears them, but they don't count as a change (Core.SettingsAtDefaults)
]]

local _, ns = ...
local Core = ns.Core

--- List the modules whose saved settings are their own this session, not a newer version's or broken ones
---@return RoboTools.Module[]
function Core.ModulesOnOwnSettings()
  local list = {}
  for _, M in ipairs(Core.moduleOrder) do
    if M.db and M.db.saved and not M.newerSettings and not M.brokenSettings then
      list[#list + 1] = M
    end
  end

  return list
end

local function KeptKeys(M)
  local kept = {}
  for _, key in ipairs(M.spec.keepGlobal or {}) do kept[key] = true end
  return kept
end

--- Get the keys a compare of settings leaves out
local function NotCompared(M)
  local skip = KeptKeys(M)
  for _, key in ipairs(M.spec.loginRecords or {}) do skip[key] = true end
  return skip
end

--- Empty a table in place, but for the keys in keep
local function Wipe(target, keep)
  for key in pairs(target) do
    if not (keep and keep[key]) then
      target[key] = nil
    end
  end
end

--- Copy source's entries into target, but for the keys in skip
local function PutIn(target, source, skip)
  for key, value in pairs(source) do
    if not (skip and skip[key]) then
      target[key] = type(value) == "table" and Core.Copy(value) or value
    end
  end
end

--- Make what a new install starts with. The migrations run too, since one can set a default
local function NewInstallGlobal(M)
  local fresh = { profiles = {} } -- like a first login has it
  Core.Migrate(fresh, M.spec.schema or 0, M.spec.migrations)
  return Core.Fill(fresh.global or {}, M.spec.defaults and M.spec.defaults.global)
end

--- Copy a value without its empty tables. A module can make one just by reading, and that's no change of a setting
local function Pruned(value)
  if type(value) ~= "table" then
    return value
  end

  local copy = {}
  for key, inner in pairs(value) do copy[key] = Pruned(inner) end
  return next(copy) ~= nil and copy or nil
end

--- Check whether a module's settings are a new install's
local function ModuleAtDefaults(M)
  local saved, kept = M.db.saved, NotCompared(M)
  local now, fresh = {}, {}
  PutIn(now, saved.global, kept)
  PutIn(fresh, NewInstallGlobal(M), kept)
  if not Core.Same(Pruned(now), Pruned(fresh)) then
    return false
  end

  for _, profile in pairs(saved.profiles) do
    if not Core.Same(Pruned(profile), Pruned(M.db:FillProfile({}))) then
      return false
    end
  end

  return true
end

--- Check whether a reset would change nothing. True for a module it can't reset too (ask Core.CanResetSettings first)
---@param only RoboTools.Module|nil
---@return boolean
function Core.SettingsAtDefaults(only)
  for _, M in ipairs(Core.ModulesOnOwnSettings()) do
    if (only == nil or M == only) and not ModuleAtDefaults(M) then
      return false
    end
  end

  return true
end

-- For a module on defaults because its saved settings are a newer version's or broken
local NOT_THIS_SESSION = "%s's saved settings can't be changed this session, so nothing was reset."

-- For a reset that broke on the way, after every table was put back
local STOPPED = "Nothing was reset: %s."

--- Work out a module's reset, changing nothing yet. Every table is emptied in place, because the modules hold them
---@return { Reset: fun(), Undo: fun() }
local function PlanReset(M)
  local saved, kept = M.db.saved, KeptKeys(M)
  local fresh, before = NewInstallGlobal(M), {}
  --- The tables inside aren't copied: a reset replaces them whole, and a module may be holding one
  local function Remember(target)
    before[target] = {}
    for key, value in pairs(target) do before[target][key] = value end
  end

  Remember(saved.global)
  for _, profile in pairs(saved.profiles) do Remember(profile) end
  local plan = {}
  function plan.Reset()
    Wipe(saved.global, kept)
    PutIn(saved.global, fresh, kept)
    for _, profile in pairs(saved.profiles) do
      Wipe(profile)
      M.db:FillProfile(profile)
    end
  end

  function plan.Undo()
    for target, values in pairs(before) do
      Wipe(target)
      for key, value in pairs(values) do target[key] = value end
    end
  end

  return plan
end

--- Check whether a module's settings can be reset this session. False comes with why
---@param M RoboTools.Module
---@return boolean canReset
---@return string|nil why
function Core.CanResetSettings(M)
  for _, resettable in ipairs(Core.ModulesOnOwnSettings()) do
    if resettable == M then
      return true
    end
  end

  return false, NOT_THIS_SESSION:format(tostring(M.title))
end

--- Reset every module's settings on every realm and faction, or just one module's. On an error, nothing changes
---@param only RoboTools.Module|nil
---@return boolean reset
---@return string|nil why
function Core.ResetSettings(only)
  local modules = Core.ModulesOnOwnSettings()
  if only then
    local canReset, whyNot = Core.CanResetSettings(only)
    if not canReset then
      return false, whyNot
    end

    modules = { only }
  end

  local plans = {}
  local done = Core.SafeCall(only or "Settings", "resetting RoboTools' settings", function()
    for index, M in ipairs(modules) do plans[index] = PlanReset(M) end
    for _, plan in ipairs(plans) do plan.Reset() end
    return true
  end)

  if done then
    return true
  end

  for _, plan in ipairs(plans) do plan.Undo() end
  return false, STOPPED:format(Core.Backups.WHY_STOPPED)
end
