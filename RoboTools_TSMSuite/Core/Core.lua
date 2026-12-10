-- RoboToolsCore: modules, saved settings (profiles), events, realm helpers.
-- The core's files load in the TOC's order (the TOC is the full list), back end first. The main ones: this file,
-- Config.lua (shared values), Errors.lua (error capture), TSM.lua and the TSM folder (every TSM call), Item.lua (the
-- game's item, bag, money and chat helpers), then the files that answer questions about an item (FileSystem.lua: its
-- group and record; Suggest.lua: what to do with it). Front end after that: Theme.lua (colors, fonts, sizes), UI.lua
-- and the UI folder (tooltip + widgets), Options.lua and the Options folder (settings pages).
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
---@param source table|nil
---@return table
function Core.Copy(source)
  local copy = {}
  for key, value in pairs(source or {}) do
    copy[key] = type(value) == "table" and Core.Copy(value) or value
  end
  return copy
end

-- Fill missing keys from defaults (tables are copied). Goes into nested tables, but not into
-- lists ({ "DNS" }), so a list the user emptied stays empty.
---@param target table
---@param defaults table|nil
---@return table target
function Core.Fill(target, defaults)
  for key, default in pairs(defaults or {}) do
    if target[key] == nil then
      target[key] = type(default) == "table" and Core.Copy(default) or default
    elseif type(default) == "table" and type(target[key]) == "table" and default[1] == nil then
      Core.Fill(target[key], default)
    end
  end
  return target
end

-- Sorts a list of names a to z, ignoring letter case (in place)
---@param names string[]
---@return string[] names
function Core.SortNames(names)
  table.sort(names, function(a, b) return a:lower() < b:lower() end)
  return names
end

-- Seconds since the game started (with fractions), for timing things; 0 where the client can't say
---@return number
function Core.Now()
  return GetTime and GetTime() or 0
end

-- ============================================================================
-- Addon info (the TOC's fields)
-- ============================================================================

-- A TOC field ("Version") of an addon (default: this one), or nil
---@param field string
---@param addon string|nil
---@return string|nil
function Core.Meta(field, addon)
  local getMetadata = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
  return getMetadata and getMetadata(addon or ADDON_NAME, field) or nil
end

-- This addon's version ("2.1.0"), or "?"
---@return string
function Core.Version()
  return Core.Meta("Version") or "?"
end

-- Whether an addon is loaded (by its folder name; the client's C_AddOns, or the older global)
---@param name string
---@return boolean
function Core.IsAddOnLoaded(name)
  local isAddOnLoaded = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded
  return isAddOnLoaded ~= nil and isAddOnLoaded(name) and true or false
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
    local separator = Constants and Constants.CharacterNameSeparatorConsts
      and Constants.CharacterNameSeparatorConsts.CHARACTERNAME_SURNAME_SEPARATOR or " "
    return name .. separator .. surname
  end
  return name or "?"
end

-- Matches TSM's disambiguated name: just the full name on Forever (names are unique), Name-Realm elsewhere.
---@return string
function Core.CharacterKey()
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
---@field name string its key in the saved settings ("RTMail")
---@field title string its name on screen ("RT Mail")
---@field spec table what Core:NewModule was given
---@field enabled boolean
---@field db RoboTools.DB its saved settings, from login on
---@field optionsPage table|nil its settings page, once its Options file made it
---@field OpenOptions fun() opens that page
local Module = {}
Module.__index = Module

-- spec = { title, description, schema, migrations = { [n] = fn(saved, startedAt) },
--          defaults = { global = {}, profile = {} }, profiles = false (no per realm + faction profiles),
--          devOnly = true (only the dev copy runs it, Core.IsHidden) }
-- The module's saved settings live in the saved root (Core.SetSavedRoot) under modules[name].
-- migrations[n] upgrades them to schema n; they run in order at PLAYER_LOGIN. startedAt = the schema the
-- settings were at before this login's upgrade began (0 = a new install, nothing saved yet).
-- Lifecycle at PLAYER_LOGIN: settings migrated and filled (M.db) for every module in load order, each
-- followed by M:OnSettingsLoaded() if it has one; shared profiles merged; then M:OnEnable() for every
-- module that's turned on (M.enabled). Turned-off modules get M.db but nothing runs.
---@param name string
---@param spec table
---@return RoboTools.Module
function Core:NewModule(name, spec)
  local M = setmetatable({ name = name, spec = spec, title = spec.title or name, enabled = false }, Module)
  -- Opens the module's settings page (M.optionsPage, which its Options file sets): its windows' gear buttons call
  -- this. Nothing happens before the page exists.
  function M.OpenOptions()
    if M.optionsPage then M.optionsPage:Open() end
  end
  self.modules[name] = M
  self.moduleOrder[#self.moduleOrder + 1] = M
  return M
end

-- A module that isn't for players yet (spec.devOnly = true) runs only in the dev copy, whose TOC loads a start-up
-- file first that sets ns.devStart (Suite/Debug.lua). Anywhere else it's as if it weren't there: the Suite keeps it
-- off, with no settings page, module checkbox or /rts command.
---@param M RoboTools.Module
---@return boolean
function Core.IsHidden(M)
  return M.spec.devOnly == true and not ns.devStart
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

-- One chat line, "<name>: message", with the name in the Suite's chat color (Config.CHAT)
---@param name string
---@param message string
function Core.Print(name, message)
  print(Core.Config.CHAT.name .. name .. "|r: " .. message)
end

-- A chat line under the module's own name
---@param message string
function Module:Print(message)
  Core.Print(self.title, message)
end

-- key is the SlashCmdList key ("ROBOTOOLS"); commands = { "/robotools", "/rts" }
---@param key string
---@param commands string[]
---@param fn fun(message: string)
function Module:RegisterSlash(key, commands, fn)
  if Core.otherCopy then return end -- (the commands stay the first copy's)
  for index, command in ipairs(commands) do _G["SLASH_" .. key .. index] = command end
  SlashCmdList[key] = fn
end

-- The SavedVariables global that holds every module's settings: root.modules[module name].
-- The root has its own schema too, for changes to the file's layout itself (not a module's settings):
-- spec = { schema = N, migrations = { [n] = fn(root) } }.
---@param globalName string the SavedVariables global's name, as the TOC lists it
---@param spec table|nil
function Core.SetSavedRoot(globalName, spec)
  Core.rootName, Core.rootSpec = globalName, spec or {}
end

-- Runs migrations[n] for every schema after saved.schema up to `latest`, in order.
-- Returns false (and changes nothing) if `saved` is from a newer version than this code knows.
local function Migrate(saved, latest, migrations)
  if (saved.schema or 0) > latest then return false end
  local startedAt = saved.schema or 0 -- (0 = nothing saved yet: a new install)
  for schema = startedAt + 1, latest do
    if migrations and migrations[schema] then migrations[schema](saved, startedAt) end
    saved.schema = schema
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
--   db.saved = { schema = N, global = { account-wide }, profiles = { [name] = {...} },
--                assign = { ["Horde - Roleplay PvP"] = profile name } }
-- Each realm + faction uses its own profile (named like "Horde - Roleplay PvP") unless it was
-- pointed at another saved one. Every character there shares it.
--
-- Shared profiles: one module (the Suite, Core.SetProfileOwner) owns the profile list and the
-- realm + faction assignments, so one profile covers every module. Each module still keeps its own
-- settings per profile name in its own saved.profiles. Profile actions on any db (use, copy, reset,
-- delete) go to the owner, which applies them to every module.
-- ============================================================================

---@class RoboTools.DB
---@field saved table the module's saved settings, as stored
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
  local owner = Core.profileOwner
  if owner and owner ~= self.module and owner.db then return owner.db end
end

-- Every module's db that keeps profile settings, other than the owner's
local function SharedDBs()
  local shared = {}
  for _, M in ipairs(Core.moduleOrder) do
    if M ~= Core.profileOwner and M.db and M.spec.profiles ~= false then shared[#shared + 1] = M.db end
  end
  return shared
end

-- The db for a module's saved settings (migrated and filled), or nil when they're from a newer version
local function NewDB(M, saved)
  local spec = M.spec
  saved.profiles = saved.profiles or {}
  if not Migrate(saved, spec.schema or 0, spec.migrations) then return end
  saved.global = Core.Fill(saved.global or {}, spec.defaults and spec.defaults.global)
  saved.assign = saved.assign or {}
  local db = setmetatable({ saved = saved, module = M, global = saved.global,
    defaults = spec.defaults and spec.defaults.profile or {} }, DB)
  if spec.profiles ~= false then db:Refresh() end
  return db
end

-- A profile's settings with any it's missing filled in from the defaults
---@param profile table
---@return table profile
function DB:FillProfile(profile)
  return Core.Fill(profile, self.defaults)
end

-- The profile this realm + faction uses
---@return string
function DB:GetProfileName()
  local owner = self:Owner()
  if owner then return owner:GetProfileName() end
  local home = Core.RealmFaction()
  local name = self.saved.assign[home]
  if name and self.saved.profiles[name] then return name end
  return home
end

-- Re-reads the active profile (creating and filling it if needed) into db.profile.
-- Every profile change below calls it, so db.profile is always the active, filled profile.
---@return table profile
function DB:Refresh()
  local name = self:GetProfileName()
  self.saved.profiles[name] = self:FillProfile(self.saved.profiles[name] or {})
  self.profile = self.saved.profiles[name]
  return self.profile
end

-- After a profile change: the owner and every module re-read their active profile
function DB:Changed()
  local affected = { self }
  if Core.profileOwner and Core.profileOwner.db == self then
    for _, db in ipairs(SharedDBs()) do affected[#affected + 1] = db end
  end
  for _, db in ipairs(affected) do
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
  return self.saved.profiles[name] ~= nil
end

-- Every profile name, A to Z
---@return string[]
function DB:ListProfiles()
  local owner = self:Owner()
  if owner then return owner:ListProfiles() end
  local names = {}
  for name in pairs(self.saved.profiles) do names[#names + 1] = name end
  return Core.SortNames(names)
end

-- Profile names other than the active one (for Copy From and Delete)
---@return string[]
function DB:OtherProfiles()
  local others, active = {}, self:GetProfileName()
  for _, name in ipairs(self:ListProfiles()) do
    if name ~= active then others[#others + 1] = name end
  end
  return others
end

-- Point this realm + faction at a profile (created with defaults if new)
---@param name string
function DB:UseProfile(name)
  local owner = self:Owner()
  if owner then return owner:UseProfile(name) end
  if not self.saved.profiles[name] then self.saved.profiles[name] = self:FillProfile({}) end
  local home = Core.RealmFaction()
  self.saved.assign[home] = name ~= home and name or nil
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
    db.saved.profiles[target] = db:FillProfile(Core.Copy(db.saved.profiles[source]))
  end)
end

-- Puts a profile back to the defaults (in every module)
---@param name string
function DB:ResetProfile(name)
  local owner = self:Owner()
  if owner then return owner:ResetProfile(name) end
  Everywhere(self, function(db) db.saved.profiles[name] = db:FillProfile({}) end)
end

-- Anything using it goes back to its own realm - faction profile. The active one can't be deleted.
---@param name string
---@return boolean deleted
function DB:DeleteProfile(name)
  local owner = self:Owner()
  if owner then return owner:DeleteProfile(name) end
  if name == self:GetProfileName() then return false end
  for realmFaction, assigned in pairs(self.saved.assign) do
    if assigned == name then self.saved.assign[realmFaction] = nil end
  end
  Everywhere(self, function(db) db.saved.profiles[name] = nil end)
  return true
end

-- At login: a module's own profile names and realm + faction assignments (from before profiles were
-- shared) move to the owner. An assignment the owner already has wins. Names are added, never removed,
-- so no settings are lost.
local function MergeIntoOwner(db)
  local ownerDb = Core.profileOwner and Core.profileOwner.db
  if not ownerDb or db == ownerDb then return end
  for name in pairs(db.saved.profiles) do
    if not ownerDb.saved.profiles[name] then ownerDb.saved.profiles[name] = ownerDb:FillProfile({}) end
  end
  for realmFaction, name in pairs(db.saved.assign) do
    if ownerDb.saved.assign[realmFaction] == nil then ownerDb.saved.assign[realmFaction] = name end
    db.saved.assign[realmFaction] = nil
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
local function LoadModuleSettings(M, saved)
  -- (NewDB gives nil for newer settings too, so a flag tells that apart from a migration that threw)
  local migrated = true
  local db = Core.SafeCall(M, ("upgrading its saved settings to schema %d"):format(M.spec.schema or 0), function()
    migrated = false
    local result = NewDB(M, saved)
    migrated = true
    return result
  end)
  if not migrated then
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
    Core.Errors.WatchGameErrors() -- errors the game shows that never came through our own capture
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
    for owner, handler in pairs(list) do Core.SafeCall(owner, handler.context, handler.fn, event, ...) end
  end
end)
