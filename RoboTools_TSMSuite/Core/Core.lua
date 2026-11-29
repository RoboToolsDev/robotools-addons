-- RoboToolsCore, part 1 of 4: modules, saved settings (profiles), events, realm helpers.
-- (TSM.lua = TSM + item/chat helpers, UI.lua = tooltip + widgets, Options.lua = options pages.)
--
-- Rules that keep modules easy to edit on their own:
--   * A module lives in its own folder and only talks to the core and its own M.db, never to
--     another module's code or saved settings.
--   * A module registers events, frames and panels only in M:OnEnable, so a turned-off module costs nothing.

local ADDON_NAME, ns = ...
local Core = { VERSION = 2, modules = {}, moduleOrder = {} }
ns.Core = Core
Core.ADDON_NAME = ADDON_NAME

-- ============================================================================
-- Tables
-- ============================================================================

function Core.Copy(t)
  local out = {}
  for k, v in pairs(t or {}) do out[k] = type(v) == "table" and Core.Copy(v) or v end
  return out
end

-- Fill missing keys from defaults (tables are copied). Goes into nested tables, but not into
-- lists ({ "DNS" }), so a list the user emptied stays empty.
function Core.Fill(t, defaults)
  for k, v in pairs(defaults or {}) do
    if t[k] == nil then
      t[k] = type(v) == "table" and Core.Copy(v) or v
    elseif type(v) == "table" and type(t[k]) == "table" and v[1] == nil then
      Core.Fill(t[k], v)
    end
  end
  return t
end

-- ============================================================================
-- Realm, faction, character
-- ============================================================================

function Core.IsForever()
  return WOW_PROJECT_CAMELOT ~= nil and WOW_PROJECT_ID == WOW_PROJECT_CAMELOT
end

-- Same as TSM v4.15.9 (LibTSMWoW/Source/Util/SessionInfo.lua): on Forever the
-- "realm" is always the ruleset name and GetRealmName() is never used.
-- Cached: the ruleset can't change mid-session. First call is at PLAYER_LOGIN,
-- when the game rules are ready.
local cachedRealm
function Core.RealmName()
  if not cachedRealm then
    local name
    if Core.IsForever() then
      local isRP = C_GameRules.IsGameRuleActive(Enum.GameRule.RPRuleset)
      local isPvP = C_GameRules.IsGameRuleActive(Enum.GameRule.PvPRuleset)
      if C_GameRules.IsGameRuleActive(Enum.GameRule.HardcoreRuleset) then name = "Hardcore"
      elseif isRP and isPvP then name = "Roleplay PvP"
      elseif isRP then name = "Roleplay"
      elseif isPvP then name = "PvP"
      else name = "Normal" end
    else
      name = GetRealmName()
    end
    if not name or name == "" then return "?" end -- not ready yet, don't cache
    cachedRealm = name
  end
  return cachedRealm
end

-- TSM's factionrealm format: "Horde - Roleplay PvP". Also the name of each realm + faction's own profile.
function Core.RealmFaction()
  return (UnitFactionGroup("player") or "?") .. " - " .. Core.RealmName()
end

-- Full character name. Forever characters can have a surname ("Dha Bankha").
function Core.PlayerFullName()
  local name, surname = UnitName("player")
  if surname and surname ~= "" then
    local sep = Constants and Constants.CharacterNameSeparatorConsts
      and Constants.CharacterNameSeparatorConsts.CHARACTERNAME_SURNAME_SEPARATOR or " "
    return name .. sep .. surname
  end
  return name or "?"
end

-- Matches TSM's disambiguated name: just the full name on Forever (names are unique), Name-Realm elsewhere.
function Core.CharKey()
  if Core.IsForever() then return Core.PlayerFullName() end
  return (gsub(Core.PlayerFullName() .. "-" .. (GetRealmName() or ""), "%s+", ""))
end

-- True if another addon (by folder name) is loaded this session
function Core.IsAddOnLoaded(name)
  local fn = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded
  return fn ~= nil and fn(name) and true or false
end

-- ============================================================================
-- Events: one frame for the whole core. Owners (modules, the tooltip helper) register
-- handlers; the game event is only registered while someone listens.
-- ============================================================================

local frame = CreateFrame("Frame")
Core.frame = frame
local handlers = {} -- handlers[event][owner] = { fn = fn(event, ...), context = "opening the mailbox" }
local LIFECYCLE = { ADDON_LOADED = true, PLAYER_LOGIN = true }

-- context = what the handler does, in plain words, for error messages ("opening the mailbox");
-- defaults to "reacting to EVENT_NAME"
function Core.RegisterEvent(owner, event, fn, context)
  local list = handlers[event]
  if not list then
    list = {}
    handlers[event] = list
  end
  if not next(list) and not LIFECYCLE[event] then frame:RegisterEvent(event) end
  list[owner] = { fn = fn, context = context or ("reacting to " .. event) }
end

function Core.UnregisterEvent(owner, event)
  local list = handlers[event]
  if not list or not list[owner] then return end
  list[owner] = nil
  if not next(list) and not LIFECYCLE[event] then frame:UnregisterEvent(event) end
end

function Core.IsRegistered(owner, event)
  return handlers[event] ~= nil and handlers[event][owner] ~= nil
end

-- ============================================================================
-- Modules
-- ============================================================================

local Module = {}
Module.__index = Module

-- spec = { title, description, schema, migrations = { [n] = fn(sv) },
--          defaults = { global = {}, profile = {} }, profiles = false (no per realm + faction profiles) }
-- The module's saved settings live in the saved root (Core.SetSavedRoot) under modules[name].
-- migrations[n] upgrades them to schema n; they run in order at PLAYER_LOGIN.
-- Lifecycle at PLAYER_LOGIN, in load order: settings migrated and filled (M.db) for every module,
-- then M:OnEnable() if the module is turned on (M.enabled). Turned-off modules get M.db but nothing runs.
function Core:NewModule(name, spec)
  local M = setmetatable({ name = name, spec = spec, title = spec.title or name, enabled = false }, Module)
  self.modules[name] = M
  self.moduleOrder[#self.moduleOrder + 1] = M
  return M
end

function Core:GetModule(name)
  return self.modules[name]
end

function Module:RegisterEvent(event, fn, context) Core.RegisterEvent(self, event, fn, context) end
function Module:UnregisterEvent(event) Core.UnregisterEvent(self, event) end

function Module:Print(msg)
  print("|cff33ff99" .. self.title .. "|r: " .. msg)
end

-- key is the SlashCmdList key ("ROBOTOOLS"); commands = { "/robotools", "/rts" }
function Module:RegisterSlash(key, commands, fn)
  for i, cmd in ipairs(commands) do _G["SLASH_" .. key .. i] = cmd end
  SlashCmdList[key] = fn
end

-- The SavedVariables global that holds every module's settings: root.modules[module name].
-- The root has its own schema too, for changes to the file's layout itself (not a module's settings):
-- spec = { schema = N, migrations = { [n] = fn(root) } }.
function Core.SetSavedRoot(svName, spec)
  Core.rootName, Core.rootSpec = svName, spec or {}
end

-- Runs migrations[n] for every schema after sv.schema up to `latest`, in order.
-- Returns false (and changes nothing) if sv is from a newer version than this code knows.
local function Migrate(sv, latest, migrations)
  if (sv.schema or 0) > latest then return false end
  for n = (sv.schema or 0) + 1, latest do
    if migrations and migrations[n] then migrations[n](sv) end
    sv.schema = n
  end
  return true
end

-- Decides at login whether a module runs this session: fn(M) -> true/false (default: all on)
function Core.SetEnabledCheck(fn)
  Core.enabledCheck = fn
end

-- ============================================================================
-- Saved settings (M.db). Modules only touch M.db, never the SavedVariables global.
--   sv = { schema = N, global = { account-wide }, profiles = { [name] = {...} },
--          assign = { ["Horde - Roleplay PvP"] = profile name } }
-- Each realm + faction uses its own profile (named like "Horde - Roleplay PvP") unless it was
-- pointed at another saved one. Every character there shares it.
-- ============================================================================

local DB = {}
DB.__index = DB

local function NewDB(M, sv)
  local spec = M.spec
  sv.profiles = sv.profiles or {}
  if not Migrate(sv, spec.schema or 0, spec.migrations) then return end
  sv.fromOldAddon = nil -- set by the Suite's import for this login's migrations only
  sv.global = Core.Fill(sv.global or {}, spec.defaults and spec.defaults.global)
  sv.assign = sv.assign or {}
  local db = setmetatable({ sv = sv, module = M, global = sv.global,
    defaults = spec.defaults and spec.defaults.profile or {} }, DB)
  if spec.profiles ~= false then db:Refresh() end
  return db
end

function DB:FillProfile(p)
  return Core.Fill(p, self.defaults)
end

function DB:GetProfileName()
  local home = Core.RealmFaction()
  local name = self.sv.assign[home]
  if name and self.sv.profiles[name] then return name end
  return home
end

-- Re-reads the active profile (creating and filling it if needed) into db.profile.
-- Every profile change below calls it, so db.profile is always the active, filled profile.
function DB:Refresh()
  local name = self:GetProfileName()
  self.sv.profiles[name] = self:FillProfile(self.sv.profiles[name] or {})
  self.profile = self.sv.profiles[name]
  return self.profile
end

function DB:Changed()
  self:Refresh()
  local M = self.module
  if M.OnProfileChanged then M:OnProfileChanged() end
end

function DB:HasProfile(name)
  return self.sv.profiles[name] ~= nil
end

function DB:ListProfiles()
  local names = {}
  for name in pairs(self.sv.profiles) do names[#names + 1] = name end
  table.sort(names, function(a, b) return a:lower() < b:lower() end)
  return names
end

-- Profile names other than the active one (for Copy From and Delete)
function DB:OtherProfiles()
  local list, current = {}, self:GetProfileName()
  for _, name in ipairs(self:ListProfiles()) do
    if name ~= current then list[#list + 1] = name end
  end
  return list
end

-- Point this realm + faction at a profile (created if new, as a copy of copyFrom when given)
function DB:UseProfile(name, copyFrom)
  if not self.sv.profiles[name] then
    self.sv.profiles[name] = self:FillProfile(copyFrom and Core.Copy(copyFrom) or {})
  end
  local home = Core.RealmFaction()
  self.sv.assign[home] = name ~= home and name or nil
  self:Changed()
end

-- Copy every setting from another profile into the active one
function DB:CopyProfile(source)
  self.sv.profiles[self:GetProfileName()] = self:FillProfile(Core.Copy(self.sv.profiles[source]))
  self:Changed()
end

function DB:ResetProfile(name)
  self.sv.profiles[name] = self:FillProfile({})
  self:Changed()
end

-- Anything using it goes back to its own realm - faction profile. The active one can't be deleted.
function DB:DeleteProfile(name)
  if name == self:GetProfileName() then return false end
  self.sv.profiles[name] = nil
  for key, assigned in pairs(self.sv.assign) do
    if assigned == name then self.sv.assign[key] = nil end
  end
  self:Changed()
  return true
end

-- ============================================================================
-- Lifecycle
-- ============================================================================

frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_LOGIN")
-- Defaults-only settings for this session, not saved: already at the latest schema, so no migration runs
local function DefaultsDB(M)
  return NewDB(M, { schema = M.spec.schema or 0 })
end

-- Settings for one module at login, migrated and filled. A failed migration (a bug) is logged; the module
-- then runs on defaults this session and its saved settings stay at the last step that worked, so the
-- next login tries again after a fix.
local function LoadModuleSettings(M, sv)
  local ok, db = true, nil
  db = Core.SafeCall(M, ("upgrading its saved settings to schema %d"):format(M.spec.schema or 0), function()
    ok = false
    local result = NewDB(M, sv)
    ok = true
    return result
  end)
  if not ok then
    M.brokenSettings = true
    return DefaultsDB(M)
  end
  if not db then
    -- Settings from a newer version (an older copy was installed over it): leave them alone
    M.newerSettings = true
    M:Print("these settings are from a newer version. Update the addon; until then this module runs on "
      .. "defaults and leaves your saved settings alone.")
    return DefaultsDB(M)
  end
  return db
end

frame:SetScript("OnEvent", function(_, event, ...)
  if event == "ADDON_LOADED" and ... == ADDON_NAME then
    for _, M in ipairs(Core.moduleOrder) do
      if M.OnInitialize then Core.SafeCall(M, "loading", M.OnInitialize, M) end
    end
  elseif event == "PLAYER_LOGIN" then
    local root = _G[Core.rootName] or {}
    _G[Core.rootName] = root
    local rootSpec = Core.rootSpec or {}
    if not Migrate(root, rootSpec.schema or 0, rootSpec.migrations) then
      -- Saved by a newer version (an older copy was installed over it): leave it alone, run on defaults
      root = { modules = {} }
      Core.newerSettings = true
      print("|cff33ff99" .. Core.ADDON_NAME .. "|r: your settings are from a newer version. Update the addon; "
        .. "until then it runs on defaults and leaves your saved settings alone.")
    end
    root.modules = root.modules or {}
    Core.root = root
    Core.Errors.Flush() -- anything caught before the saved settings were ready
    -- In load order, so an earlier module (the Suite) can prepare later modules' settings
    for _, M in ipairs(Core.moduleOrder) do
      root.modules[M.name] = root.modules[M.name] or {}
      M.db = LoadModuleSettings(M, root.modules[M.name])
      M.enabled = not Core.enabledCheck or Core.enabledCheck(M)
      if M.enabled and M.OnEnable then Core.SafeCall(M, "starting up", M.OnEnable, M) end
    end
  end
  local list = handlers[event]
  if list then
    for owner, h in pairs(list) do Core.SafeCall(owner, h.context, h.fn, event, ...) end
  end
end)
