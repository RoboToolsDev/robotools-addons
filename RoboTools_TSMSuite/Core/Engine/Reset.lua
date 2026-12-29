-- RoboToolsCore, back end: Reset RoboTools Settings, and Reset <Module> Settings. The settings are what the player sets
-- on a settings page or by moving a window, on every realm and faction. Kept out of them: every global key a module's
-- spec lists in keepGlobal (what keeps RoboTools and TSM in step, records, setup marked done). TSM is never read or
-- written here, so a reset works with TSM off. There is no backup of a setting and no way back: the ask says so.
--   Core.ResetSettings: puts every setting back to what a new install starts with, all of them or (it stopped on an
--     error) none. Handed a module, it resets that module's settings only (a module page's own Reset button).
-- It changes the saved tables in place (modules hold M.db.global and M.db.profile) and prints nothing; the caller
-- reloads after, so every module starts again on what it now has.
--
-- spec.keepGlobal = { "key", ... } on a module (Core:NewModule): the global keys a reset leaves as they are.
-- spec.loginRecords = { "key", ... }: global keys a login writes as a record of what it did (not a setting): Reset
-- clears them, but no compare counts them (Core.SettingsAtDefaults), so a relog that writes one isn't a change.

local _, ns = ...
local Core = ns.Core

-- The modules these touch, and Account Sync: every module whose saved settings are its own this session (one running
-- on defaults because its settings are from a newer version, or failed to upgrade, is left alone)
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

--- The kept keys plus the module's login records (spec.loginRecords): what a compare of settings leaves out
local function NotCompared(M)
  local skip = KeptKeys(M)
  for _, key in ipairs(M.spec.loginRecords or {}) do skip[key] = true end
  return skip
end

--- Empties a table in place, but for the keys in keep
local function Wipe(target, keep)
  for key in pairs(target) do
    if not (keep and keep[key]) then
      target[key] = nil
    end
  end
end

--- Puts source's entries into target (copies), but for the keys in skip
local function PutIn(target, source, skip)
  for key, value in pairs(source) do
    if not (skip and skip[key]) then
      target[key] = type(value) == "table" and Core.Copy(value) or value
    end
  end
end

-- What a new install of this module starts with: its migrations from nothing, then its defaults (the same path a
-- first login takes, so a default a migration sets for a new install is there too)
local function NewInstallGlobal(M)
  local fresh = { profiles = {} } -- (as a first login hands it over)
  Core.Migrate(fresh, M.spec.schema or 0, M.spec.migrations)
  return Core.Fill(fresh.global or {}, M.spec.defaults and M.spec.defaults.global)
end

-- A copy without its empty tables, at every depth (nil when nothing is left): a module that makes a table the first
-- time it reads it (RT Bags' shown eyes at login) hasn't changed a setting
local function Pruned(value)
  if type(value) ~= "table" then
    return value
  end

  local copy = {}
  for key, inner in pairs(value) do copy[key] = Pruned(inner) end
  return next(copy) ~= nil and copy or nil
end

--- Whether one module's settings are a new install's already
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

-- Whether every setting is a new install's already (a reset would change nothing). only = a module: just its own
-- (one a reset leaves alone this session reads as nothing to change).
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

-- (a module running on defaults this session, its saved settings a newer version's or unreadable: left alone)
local NOT_THIS_SESSION = "%s's saved settings can't be changed this session, so nothing was reset."

-- What stops with nothing changed: the reset broke on the way, and every table was put back
local STOPPED = "Nothing was reset: %s."

-- Works out one module's settings as a new install has them, changing nothing yet. Returns { Reset = puts them in, in
-- every realm + faction, in place (its kept keys stay), Undo = takes that back }.
---@return { Reset: fun(), Undo: fun() }
local function PlanReset(M)
  local saved, kept = M.db.saved, KeptKeys(M)
  local fresh, before = NewInstallGlobal(M), {}
  -- (the tables inside aren't copied: a reset replaces them whole, and a module may be holding one)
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

-- Whether a reset can change this module's settings this session (they're its own: not a newer version's, not
-- unreadable). true, or false + why, in words for the player.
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

-- Puts every module's settings back to a new install's, on every realm + faction. only = a module: just that
-- module's settings (every other module stays as it is). Returns true, or false + why (that module's settings
-- aren't its own this session, or it stopped on an error, caught and logged: then nothing changed).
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
