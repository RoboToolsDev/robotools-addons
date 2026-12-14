-- RoboToolsCore, back end: Reset RoboTools Settings and its undo. Every module's settings go back to what a new
-- install starts with: what the player sets on a settings page or by moving a window, in every profile. Kept: the
-- profile names and which realm uses which (each profile's contents reset), and every global key a module's spec
-- lists in keepGlobal (what keeps RoboTools and TSM in step, backups, records, setup marked done). TSM is never
-- read or written here and nothing is queued, so nothing goes out of step.
-- One copy of what a reset replaced is kept where the Suite says (Core.UseResetStore) until the next reset:
-- Core.UndoReset puts it back. Both change the saved tables in place (modules hold M.db.global and M.db.profile)
-- and print nothing; the caller asks for the reload first, UI.Reload(nil, Core.ResetSettings), so every module
-- starts again on what it now has.
--
-- spec.keepGlobal = { "key", ... } on a module (Core:NewModule): the global keys a reset leaves as they are.
-- The store's shape: { modules = { [module name] = { schema, global, profiles } } } (empty = no undo).

local _, ns = ...
local Core = ns.Core

local getStore -- fn() -> the saved table above, or nil

-- The Suite offers where the undo copy is saved (called once when the Suite loads; Core.UseMovesStore's pattern)
---@param get fun(): table|nil
function Core.UseResetStore(get)
  getStore = get
end

-- The modules a reset can touch: every module whose saved settings are its own this session (one running on
-- defaults because its settings are from a newer version, or failed to upgrade, is left alone)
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

-- Whether a reset's copy waits to be put back
---@return boolean
function Core.HasResetUndo()
  local store = getStore and getStore()
  return store ~= nil and type(store.modules) == "table" and next(store.modules) ~= nil
end

-- Puts every module's page settings back to a new install's, in every profile; keeps the copy for Core.UndoReset.
-- Returns false when there's nowhere to keep the copy (the saved settings aren't ready): then nothing changes.
---@return boolean reset
function Core.ResetSettings()
  local store = getStore and getStore()
  if not store then return false end
  local copy = {}
  for _, M in ipairs(ResettableModules()) do
    local saved, kept = M.db.saved, KeptKeys(M)
    local before = { schema = saved.schema, global = {}, profiles = Core.Copy(saved.profiles) }
    PutIn(before.global, saved.global, kept)
    copy[M.name] = before
    local fresh = NewInstallGlobal(M)
    Wipe(saved.global, kept)
    PutIn(saved.global, fresh, kept)
    for _, profile in pairs(saved.profiles) do
      Wipe(profile)
      M.db:FillProfile(profile)
    end
  end
  Wipe(store)
  store.modules = copy -- (after the wipe: the store sits in a kept key of the Suite's global)
  return true
end

-- Puts back what the last reset replaced, for every module it still fits: a copy from an older schema is upgraded
-- first, one from a newer schema (or one whose upgrade throws) is skipped. What changed since in the kept keys stays
-- as it is now; a profile deleted since stays deleted. The copy is then dropped. Returns false when there's none.
---@return boolean undone
function Core.UndoReset()
  if not Core.HasResetUndo() then return false end
  local store = getStore()
  for _, M in ipairs(ResettableModules()) do
    local before = store.modules[M.name]
    if before then
      local ok = pcall(Core.Migrate, before, M.spec.schema or 0, M.spec.migrations)
      if ok and (before.schema or 0) == (M.spec.schema or 0) then
        local saved, kept = M.db.saved, KeptKeys(M)
        Wipe(saved.global, kept)
        PutIn(saved.global, before.global or {}, kept)
        for name, profile in pairs(saved.profiles) do
          local old = before.profiles and before.profiles[name]
          if old then
            Wipe(profile)
            PutIn(profile, old)
          end
        end
      end
    end
  end
  Wipe(store)
  return true
end
