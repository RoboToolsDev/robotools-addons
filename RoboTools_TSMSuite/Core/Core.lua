-- RoboToolsCore: modules, saved settings (profiles), events, realm helpers.
-- The core's files, in load order. Back end: Core.lua (this), Config.lua (shared values), Errors.lua (error
-- capture), TSM.lua (every TSM call + item / chat helpers). Front end: Theme.lua (colors, fonts, sizes),
-- UI.lua (tooltip + widgets), Options.lua (settings pages).
--
-- Rules that keep modules easy to edit on their own:
--   * A module lives in its own folder and only talks to the core and its own M.db, never to
--     another module's code or saved settings.
--   * A module registers events, frames and panels only in M:OnEnable, so a turned-off module costs nothing.

local ADDON_NAME, ns = ...
local Core = { modules = {}, moduleOrder = {} }
ns.Core = Core
Core.ADDON_NAME = ADDON_NAME

-- Two copies of the Suite on at once (an old copy left in a second folder, or a test build next to the
-- released one): only the first one runs. They'd share the saved settings, slash commands, popups and minimap
-- button and break each other, so a second copy does nothing but say so at login (see Lifecycle).
-- Core.otherCopy = the folder the first copy loaded from; true for a copy from before this check (it doesn't
-- say its folder, but every version registers /robotools as it loads); nil when this is the only one.
Core.SLASH_KEY = "ROBOTOOLS" -- the Suite's SlashCmdList key (/robotools, /rts)
Core.otherCopy = type(RoboTools_TSMSuiteLoadedFrom) == "string" and RoboTools_TSMSuiteLoadedFrom
  or (type(SlashCmdList) == "table" and SlashCmdList[Core.SLASH_KEY] ~= nil) or nil
if not Core.otherCopy then RoboTools_TSMSuiteLoadedFrom = ADDON_NAME end

-- ============================================================================
-- Tables
-- ============================================================================

-- A deep copy (nil gives an empty table)
---@param t table|nil
---@return table
function Core.Copy(t)
  local out = {}
  for k, v in pairs(t or {}) do out[k] = type(v) == "table" and Core.Copy(v) or v end
  return out
end

-- Fill missing keys from defaults (tables are copied). Goes into nested tables, but not into
-- lists ({ "DNS" }), so a list the user emptied stays empty.
---@param t table
---@param defaults table|nil
---@return table t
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
-- Addon info (the TOC's fields)
-- ============================================================================

-- A TOC field ("Version") of an addon (default: this one), or nil
---@param field string
---@param addon string|nil
---@return string|nil
function Core.Meta(field, addon)
  local get = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
  return get and get(addon or ADDON_NAME, field) or nil
end

-- This addon's version ("1.3.0"), or "?"
---@return string
function Core.Version()
  return Core.Meta("Version") or "?"
end

-- ============================================================================
-- Realm, faction, character
-- ============================================================================

-- Whether this is the WoW Forever client
---@return boolean
function Core.IsForever()
  return WOW_PROJECT_CAMELOT ~= nil and WOW_PROJECT_ID == WOW_PROJECT_CAMELOT
end

-- Same as TSM v4.15.9 (LibTSMWoW/Source/Util/SessionInfo.lua): on Forever the
-- "realm" is always the ruleset name and GetRealmName() is never used.
-- Cached: the ruleset can't change mid-session. First call is at PLAYER_LOGIN,
-- when the game rules are ready.
local cachedRealm
---@return string realm "?" until the game knows it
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
---@return string
function Core.RealmFaction()
  return (UnitFactionGroup("player") or "?") .. " - " .. Core.RealmName()
end

-- Full character name. Forever characters can have a surname ("Firstname Surname").
---@return string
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
---@return string
function Core.CharKey()
  if Core.IsForever() then return Core.PlayerFullName() end
  return (gsub(Core.PlayerFullName() .. "-" .. (GetRealmName() or ""), "%s+", ""))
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
---@param owner table the module (or any table) the handler belongs to: one handler per owner per event
---@param event string
---@param fn fun(event: string, ...: any)
---@param context string|nil
function Core.RegisterEvent(owner, event, fn, context)
  local list = handlers[event]
  if not list then
    list = {}
    handlers[event] = list
  end
  if not next(list) and not LIFECYCLE[event] then frame:RegisterEvent(event) end
  list[owner] = { fn = fn, context = context or ("reacting to " .. event) }
end

---@param owner table
---@param event string
function Core.UnregisterEvent(owner, event)
  local list = handlers[event]
  if not list or not list[owner] then return end
  list[owner] = nil
  if not next(list) and not LIFECYCLE[event] then frame:UnregisterEvent(event) end
end

---@param owner table
---@param event string
---@return boolean
function Core.IsRegistered(owner, event)
  return handlers[event] ~= nil and handlers[event][owner] ~= nil
end

-- ============================================================================
-- Modules
-- ============================================================================

---@class RoboTools.Module
---@field name string its key in the saved settings ("MailFix")
---@field title string its name on screen ("Group Mail Fix")
---@field spec table what Core:NewModule was given
---@field enabled boolean
---@field db RoboTools.DB its saved settings, from login on
local Module = {}
Module.__index = Module

-- spec = { title, description, schema, migrations = { [n] = fn(sv) },
--          defaults = { global = {}, profile = {} }, profiles = false (no per realm + faction profiles) }
-- The module's saved settings live in the saved root (Core.SetSavedRoot) under modules[name].
-- migrations[n] upgrades them to schema n; they run in order at PLAYER_LOGIN.
-- Lifecycle at PLAYER_LOGIN: settings migrated and filled (M.db) for every module in load order, each
-- followed by M:OnSettingsLoaded() if it has one; shared profiles merged; then M:OnEnable() for every
-- module that's turned on (M.enabled). Turned-off modules get M.db but nothing runs.
---@param name string
---@param spec table
---@return RoboTools.Module
function Core:NewModule(name, spec)
  local M = setmetatable({ name = name, spec = spec, title = spec.title or name, enabled = false }, Module)
  self.modules[name] = M
  self.moduleOrder[#self.moduleOrder + 1] = M
  return M
end

---@param name string
---@return RoboTools.Module|nil
function Core:GetModule(name)
  return self.modules[name]
end

-- The module's own event handlers (see Core.RegisterEvent)
---@param event string
---@param fn fun(event: string, ...: any)
---@param context string|nil
function Module:RegisterEvent(event, fn, context) Core.RegisterEvent(self, event, fn, context) end
---@param event string
function Module:UnregisterEvent(event) Core.UnregisterEvent(self, event) end

-- One chat line, "<name>: msg", with the name in the Suite's chat color (Config.CHAT)
---@param name string
---@param msg string
function Core.Print(name, msg)
  print(Core.Config.CHAT.name .. name .. "|r: " .. msg)
end

-- A chat line under the module's own name
---@param msg string
function Module:Print(msg)
  Core.Print(self.title, msg)
end

-- key is the SlashCmdList key ("ROBOTOOLS"); commands = { "/robotools", "/rts" }
---@param key string
---@param commands string[]
---@param fn fun(msg: string)
function Module:RegisterSlash(key, commands, fn)
  if Core.otherCopy then return end -- (the commands stay the first copy's)
  for i, cmd in ipairs(commands) do _G["SLASH_" .. key .. i] = cmd end
  SlashCmdList[key] = fn
end

-- The SavedVariables global that holds every module's settings: root.modules[module name].
-- The root has its own schema too, for changes to the file's layout itself (not a module's settings):
-- spec = { schema = N, migrations = { [n] = fn(root) } }.
---@param svName string
---@param spec table|nil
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
---@param fn fun(M: RoboTools.Module): boolean
function Core.SetEnabledCheck(fn)
  Core.enabledCheck = fn
end

-- ============================================================================
-- Saved settings (M.db). Modules only touch M.db, never the SavedVariables global.
--   sv = { schema = N, global = { account-wide }, profiles = { [name] = {...} },
--          assign = { ["Horde - Roleplay PvP"] = profile name } }
-- Each realm + faction uses its own profile (named like "Horde - Roleplay PvP") unless it was
-- pointed at another saved one. Every character there shares it.
--
-- Shared profiles: one module (the Suite, Core.SetProfileOwner) owns the profile list and the
-- realm + faction assignments, so one profile covers every module. Each module still keeps its own
-- settings per profile name in its own sv.profiles. Profile actions on any db (use, copy, reset,
-- delete) go to the owner, which applies them to every module.
-- ============================================================================

---@class RoboTools.DB
---@field sv table the module's saved settings, as stored
---@field module RoboTools.Module
---@field global table account-wide settings
---@field profile table the active profile's settings (always filled with the defaults)
---@field defaults table a profile's defaults
local DB = {}
DB.__index = DB

-- The module that owns the profile list and the realm + faction assignments (the Suite)
---@param M RoboTools.Module
function Core.SetProfileOwner(M)
  Core.profileOwner = M
end

-- The owner's db when profiles are shared and this db isn't the owner's
---@return RoboTools.DB|nil
function DB:Owner()
  local o = Core.profileOwner
  if o and o ~= self.module and o.db then return o.db end
end

-- Every module's db that keeps profile settings, other than the owner's
local function SharedDBs()
  local out = {}
  for _, M in ipairs(Core.moduleOrder) do
    if M ~= Core.profileOwner and M.db and M.spec.profiles ~= false then out[#out + 1] = M.db end
  end
  return out
end

local function NewDB(M, sv)
  local spec = M.spec
  sv.profiles = sv.profiles or {}
  if not Migrate(sv, spec.schema or 0, spec.migrations) then return end
  sv.global = Core.Fill(sv.global or {}, spec.defaults and spec.defaults.global)
  sv.assign = sv.assign or {}
  local db = setmetatable({ sv = sv, module = M, global = sv.global,
    defaults = spec.defaults and spec.defaults.profile or {} }, DB)
  if spec.profiles ~= false then db:Refresh() end
  return db
end

-- p with any setting it's missing filled in from the defaults
---@param p table
---@return table p
function DB:FillProfile(p)
  return Core.Fill(p, self.defaults)
end

-- The profile this realm + faction uses
---@return string
function DB:GetProfileName()
  local owner = self:Owner()
  if owner then return owner:GetProfileName() end
  local home = Core.RealmFaction()
  local name = self.sv.assign[home]
  if name and self.sv.profiles[name] then return name end
  return home
end

-- Re-reads the active profile (creating and filling it if needed) into db.profile.
-- Every profile change below calls it, so db.profile is always the active, filled profile.
---@return table profile
function DB:Refresh()
  local name = self:GetProfileName()
  self.sv.profiles[name] = self:FillProfile(self.sv.profiles[name] or {})
  self.profile = self.sv.profiles[name]
  return self.profile
end

-- After a profile change: the owner and every module re-read their active profile
function DB:Changed()
  local dbs = { self }
  if Core.profileOwner and Core.profileOwner.db == self then
    for _, db in ipairs(SharedDBs()) do dbs[#dbs + 1] = db end
  end
  for _, db in ipairs(dbs) do
    db:Refresh()
    local M = db.module
    if M.OnProfileChanged then Core.SafeCall(M, "switching to the new profile", M.OnProfileChanged, M) end
  end
end

---@param name string
---@return boolean
function DB:HasProfile(name)
  local owner = self:Owner()
  if owner then return owner:HasProfile(name) end
  return self.sv.profiles[name] ~= nil
end

-- Every profile name, A to Z
---@return string[]
function DB:ListProfiles()
  local owner = self:Owner()
  if owner then return owner:ListProfiles() end
  local names = {}
  for name in pairs(self.sv.profiles) do names[#names + 1] = name end
  table.sort(names, function(a, b) return a:lower() < b:lower() end)
  return names
end

-- Profile names other than the active one (for Copy From and Delete)
---@return string[]
function DB:OtherProfiles()
  local list, current = {}, self:GetProfileName()
  for _, name in ipairs(self:ListProfiles()) do
    if name ~= current then list[#list + 1] = name end
  end
  return list
end

-- Point this realm + faction at a profile (created with defaults if new)
---@param name string
function DB:UseProfile(name)
  local owner = self:Owner()
  if owner then return owner:UseProfile(name) end
  if not self.sv.profiles[name] then self.sv.profiles[name] = self:FillProfile({}) end
  local home = Core.RealmFaction()
  self.sv.assign[home] = name ~= home and name or nil
  self:Changed()
end

-- This db and (for the owner) every module: run fn(db) on each, then Changed()
local function Everywhere(self, fn)
  fn(self)
  if Core.profileOwner and Core.profileOwner.db == self then
    for _, db in ipairs(SharedDBs()) do fn(db) end
  end
  self:Changed()
end

-- Copy every setting from another profile into the active one (in every module)
---@param source string the profile to copy from
function DB:CopyProfile(source)
  local owner = self:Owner()
  if owner then return owner:CopyProfile(source) end
  local target = self:GetProfileName()
  Everywhere(self, function(db)
    db.sv.profiles[target] = db:FillProfile(Core.Copy(db.sv.profiles[source]))
  end)
end

-- Puts a profile back to the defaults (in every module)
---@param name string
function DB:ResetProfile(name)
  local owner = self:Owner()
  if owner then return owner:ResetProfile(name) end
  Everywhere(self, function(db) db.sv.profiles[name] = db:FillProfile({}) end)
end

-- Anything using it goes back to its own realm - faction profile. The active one can't be deleted.
---@param name string
---@return boolean deleted
function DB:DeleteProfile(name)
  local owner = self:Owner()
  if owner then return owner:DeleteProfile(name) end
  if name == self:GetProfileName() then return false end
  for key, assigned in pairs(self.sv.assign) do
    if assigned == name then self.sv.assign[key] = nil end
  end
  Everywhere(self, function(db) db.sv.profiles[name] = nil end)
  return true
end

-- At login: a module's own profile names and realm + faction assignments (from before profiles were
-- shared) move to the owner. An assignment the owner already has wins. Names are added, never removed,
-- so no settings are lost.
local function MergeIntoOwner(db)
  local o = Core.profileOwner and Core.profileOwner.db
  if not o or db == o then return end
  for name in pairs(db.sv.profiles) do
    if not o.sv.profiles[name] then o.sv.profiles[name] = o:FillProfile({}) end
  end
  for key, name in pairs(db.sv.assign) do
    if o.sv.assign[key] == nil then o.sv.assign[key] = name end
    db.sv.assign[key] = nil
  end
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
  if Core.otherCopy then
    -- A second copy: no settings, modules, pages or events, just one line at login naming the copy that runs
    if event == "PLAYER_LOGIN" then
      local which = Core.otherCopy == true and "an older version" or ("the %s folder"):format(Core.otherCopy)
      Core.Print(Core.Meta("Title") or ADDON_NAME, ("another copy is already on (%s), so this one stays off. "
        .. "Turn one of them off in the AddOns list."):format(which))
    end
    return
  end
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
      Core.Print(Core.ADDON_NAME, "your settings are from a newer version. Update the addon; "
        .. "until then it runs on defaults and leaves your saved settings alone.")
    end
    root.modules = root.modules or {}
    Core.root = root
    Core.Errors.Flush() -- anything caught before the saved settings were ready
    -- 1. Every module's settings, in load order, so an earlier module (the Suite) can prepare later
    --    modules' settings in M:OnSettingsLoaded
    for _, M in ipairs(Core.moduleOrder) do
      root.modules[M.name] = root.modules[M.name] or {}
      M.db = LoadModuleSettings(M, root.modules[M.name])
      if M.OnSettingsLoaded then Core.SafeCall(M, "loading its settings", M.OnSettingsLoaded, M) end
    end
    -- 2. Shared profiles: profile names and assignments move to the owner, then everyone re-reads
    local owner = Core.profileOwner
    if owner and owner.db then
      for _, db in ipairs(SharedDBs()) do MergeIntoOwner(db) end
      owner.db:Refresh()
      for _, db in ipairs(SharedDBs()) do db:Refresh() end
    end
    -- 3. Start the modules that are on
    for _, M in ipairs(Core.moduleOrder) do
      M.enabled = not Core.enabledCheck or Core.enabledCheck(M)
      if M.enabled and M.OnEnable then Core.SafeCall(M, "starting up", M.OnEnable, M) end
    end
  end
  local list = handlers[event]
  if list then
    for owner, h in pairs(list) do Core.SafeCall(owner, h.context, h.fn, event, ...) end
  end
end)
