-- RoboToolsCore, back end: Reset RoboTools Settings, and the RoboTools part of every backup. The
-- settings are what the player sets on a settings page or by moving a window, in every profile. Kept out of them:
-- the profile names and which realm uses which, and every global key a module's spec lists in keepGlobal (what keeps
-- RoboTools and TSM in step, backups, records, setup marked done). TSM is never read or written here.
--   Core.CaptureSettings: a copy of every module's settings (a backup holds it next to the TSM setup).
--   Core.PutBackSettings: puts such a copy back (Restore); Core.SettingsMatch: whether that would change nothing.
--   Core.ResetSettings: backs up first (the backup maker RT Setup offers), then puts every setting back to what a
--     new install starts with. Nothing is queued, so nothing goes out of step. Handed a module, it resets that
--     module's settings only (a module page's own Reset button): the same backup, the same rules, one module.
-- All change the saved tables in place (modules hold M.db.global and M.db.profile) and print nothing; the caller
-- reloads after, so every module starts again on what it now has. A later Backups service reuses these.
--
-- spec.keepGlobal = { "key", ... } on a module (Core:NewModule): the global keys these leave as they are.
-- spec.loginRecords = { "key", ... }: global keys a login writes as a record of what it did (not a setting): Reset
-- clears them and a backup holds them like any setting, but no compare counts them (Core.SettingsAtDefaults,
-- Core.SettingsMatch), so a relog that writes one isn't a change.

local _, ns = ...
local Core = ns.Core

---@class RoboTools.SettingsCopy
---@field modules table<string, { schema: number|nil, global: table, profiles: table }>

local backupMaker -- fn(atDefaults) -> true when the backup was made (or kept), else false + why

-- RT Setup offers how to back up before a reset (called once when it loads; TSM.SetBackupMaker's pattern).
-- fn(atDefaults): atDefaults = every setting is a new install's already, so the last "Before reset" backup (the
-- one holding the player's real settings) may stay instead of being replaced by one of defaults.
---@param fn fun(atDefaults: boolean): boolean|table|nil, string|nil
function Core.SetResetBackupMaker(fn)
  backupMaker = fn
end

-- The modules these touch: every module whose saved settings are its own this session (one running on defaults
-- because its settings are from a newer version, or failed to upgrade, is left alone)
local function ResettableModules()
  local list = {}
  for _, M in ipairs(Core.moduleOrder) do
    if M.db and M.db.saved and not M.newerSettings and not M.brokenSettings then list[#list + 1] = M end
  end
  return list
end

local function KeptKeys(M)
  local kept = {}
  for _, key in ipairs(M.spec.keepGlobal or {}) do kept[key] = true end
  return kept
end

-- The kept keys plus the module's login records (spec.loginRecords): what a compare of settings leaves out
local function NotCompared(M)
  local skip = KeptKeys(M)
  for _, key in ipairs(M.spec.loginRecords or {}) do skip[key] = true end
  return skip
end

-- Empties a table in place, but for the keys in keep
local function Wipe(target, keep)
  for key in pairs(target) do
    if not (keep and keep[key]) then target[key] = nil end
  end
end

-- Puts source's entries into target (copies), but for the keys in skip
local function PutIn(target, source, skip)
  for key, value in pairs(source) do
    if not (skip and skip[key]) then target[key] = type(value) == "table" and Core.Copy(value) or value end
  end
end

-- What a new install of this module starts with: its migrations from nothing, then its defaults (the same path a
-- first login takes, so a default a migration sets for a new install is there too)
local function NewInstallGlobal(M)
  local fresh = { profiles = {} } -- (as a first login hands it over)
  Core.Migrate(fresh, M.spec.schema or 0, M.spec.migrations)
  return Core.Fill(fresh.global or {}, M.spec.defaults and M.spec.defaults.global)
end

-- A copy of every module's settings: { modules = { [module name] = { schema, global, profiles } } }, each global
-- without its kept keys
---@return RoboTools.SettingsCopy
function Core.CaptureSettings()
  local copy = { modules = {} }
  for _, M in ipairs(ResettableModules()) do
    local saved = M.db.saved
    local part = { schema = saved.schema, global = {}, profiles = Core.Copy(saved.profiles) }
    PutIn(part.global, saved.global, KeptKeys(M))
    copy.modules[M.name] = part
  end
  return copy
end

-- A copy without its empty tables, at every depth (nil when nothing is left): a module that makes a table the first
-- time it reads it (RT Bags' shown eyes at login) hasn't changed a setting
local function Pruned(value)
  if type(value) ~= "table" then return value end
  local copy = {}
  for key, inner in pairs(value) do copy[key] = Pruned(inner) end
  return next(copy) ~= nil and copy or nil
end

-- Whether one module's settings are a new install's already
local function ModuleAtDefaults(M)
  local saved, kept = M.db.saved, NotCompared(M)
  local now, fresh = {}, {}
  PutIn(now, saved.global, kept)
  PutIn(fresh, NewInstallGlobal(M), kept)
  if not Core.Same(Pruned(now), Pruned(fresh)) then return false end
  for _, profile in pairs(saved.profiles) do
    if not Core.Same(Pruned(profile), Pruned(M.db:FillProfile({}))) then return false end
  end
  return true
end

-- Whether every setting is a new install's already (a reset would change nothing). only = a module: just its own
-- (one a reset leaves alone this session reads as nothing to change).
---@param only RoboTools.Module|nil
---@return boolean
function Core.SettingsAtDefaults(only)
  for _, M in ipairs(ResettableModules()) do
    if (only == nil or M == only) and not ModuleAtDefaults(M) then return false end
  end
  return true
end

-- Puts a copy back (Core.CaptureSettings' shape), for every module it holds and still fits: a module's part from an
-- older schema is upgraded first (on a copy: the backup itself stays as it was), one from a newer schema (or whose
-- upgrade throws) is skipped and named. A module the copy doesn't hold stays as it is; so do the kept keys, a
-- profile made since, and a profile deleted since (stays deleted). Returns false when there's no copy to put back.
---@param copy RoboTools.SettingsCopy|nil
---@return boolean putBack
---@return string[] skipped the titles of the modules skipped
function Core.PutBackSettings(copy)
  local skipped = {}
  if type(copy) ~= "table" or type(copy.modules) ~= "table" then return false, skipped end
  local resettable = {}
  for _, M in ipairs(ResettableModules()) do resettable[M] = true end
  for _, M in ipairs(Core.moduleOrder) do
    local stored = copy.modules[M.name]
    if type(stored) == "table" and not resettable[M] then
      skipped[#skipped + 1] = M.title -- (its settings this session are a newer version's, or couldn't be read)
    elseif type(stored) == "table" then
      local part = Core.Copy(stored)
      local ok = pcall(Core.Migrate, part, M.spec.schema or 0, M.spec.migrations)
      if ok and (part.schema or 0) == (M.spec.schema or 0) then
        local saved, kept = M.db.saved, KeptKeys(M)
        Wipe(saved.global, kept)
        PutIn(saved.global, type(part.global) == "table" and part.global or {}, kept)
        for name, profile in pairs(saved.profiles) do
          local old = type(part.profiles) == "table" and part.profiles[name]
          if type(old) == "table" then
            Wipe(profile)
            PutIn(profile, old)
          end
        end
      else
        skipped[#skipped + 1] = M.title
      end
    end
  end
  return true, skipped
end

-- Whether putting a copy back (Core.PutBackSettings) would change nothing: every module part it holds matches the
-- settings now, by PutBackSettings' own rules (a part from an older schema upgraded on a copy first; the kept keys, a
-- profile made since and a profile deleted since left out; a module running on another version's settings this
-- session isn't compared). A part from a newer schema, or one whose upgrade fails, doesn't match: it's another
-- version's settings. Left out too: what only remembers how a window was left (spec.windowState: its place, size,
-- folds, last tab), which the addon writes on its own, and its login records. The backed-up part gets the module's
-- defaults filled in first, as a login does after a Restore (a default added since isn't a change). Empty tables
-- don't count (Pruned). A backup's "(Active)" mark asks this.
---@param copy RoboTools.SettingsCopy|nil
---@return boolean
function Core.SettingsMatch(copy)
  if type(copy) ~= "table" or type(copy.modules) ~= "table" then return false end
  for _, M in ipairs(ResettableModules()) do
    local stored = copy.modules[M.name]
    if type(stored) == "table" then
      local part = Core.Copy(stored)
      local ok = pcall(Core.Migrate, part, M.spec.schema or 0, M.spec.migrations)
      if not (ok and (part.schema or 0) == (M.spec.schema or 0)) then return false end
      local saved, skip = M.db.saved, NotCompared(M)
      for _, key in ipairs(M.spec.windowState or {}) do skip[key] = true end
      local filled = Core.Fill(type(part.global) == "table" and part.global or {},
        M.spec.defaults and M.spec.defaults.global)
      local now, backedUp = {}, {}
      PutIn(now, saved.global, skip)
      PutIn(backedUp, filled, skip)
      if not Core.Same(Pruned(now), Pruned(backedUp)) then return false end
      for name, profile in pairs(saved.profiles) do
        local old = type(part.profiles) == "table" and part.profiles[name]
        if type(old) == "table" and not Core.Same(Pruned(profile), Pruned(M.db:FillProfile(old))) then return false end
      end
    end
  end
  return true
end

local NO_BACKUP = "Couldn't back up your setup first, so nothing was reset."
-- (a module running on defaults this session, its saved settings a newer version's or unreadable: left alone)
local NOT_THIS_SESSION = "%s's saved settings can't be changed this session, so nothing was reset."

-- Puts one module's settings back to a new install's, in every profile, in place (its kept keys stay)
local function ResetModule(M)
  local saved, kept = M.db.saved, KeptKeys(M)
  local fresh = NewInstallGlobal(M)
  Wipe(saved.global, kept)
  PutIn(saved.global, fresh, kept)
  for _, profile in pairs(saved.profiles) do
    Wipe(profile)
    M.db:FillProfile(profile)
  end
end

-- Whether a reset can change this module's settings this session (they're its own: not a newer version's, not
-- unreadable). true, or false + why, in words for the player.
---@param M RoboTools.Module
---@return boolean canReset
---@return string|nil why
function Core.CanResetSettings(M)
  for _, resettable in ipairs(ResettableModules()) do
    if resettable == M then return true end
  end
  return false, NOT_THIS_SESSION:format(tostring(M.title))
end

-- Backs up first, then puts every module's settings back to a new install's, in every profile. only = a module:
-- just that module's settings (the same backup first; every other module stays as it is). Returns true, or
-- false + why (no backup made, or that module's settings aren't its own this session: then nothing changes).
---@param only RoboTools.Module|nil
---@return boolean reset
---@return string|nil why
function Core.ResetSettings(only)
  local modules = ResettableModules()
  if only then
    local canReset, whyNot = Core.CanResetSettings(only)
    if not canReset then return false, whyNot end
    modules = { only }
  end
  if not backupMaker then return false, NO_BACKUP end
  local made, why = backupMaker(Core.SettingsAtDefaults())
  if not made then return false, why and ("%s (%s)"):format(NO_BACKUP, tostring(why)) or NO_BACKUP end
  for _, M in ipairs(modules) do ResetModule(M) end
  return true
end
