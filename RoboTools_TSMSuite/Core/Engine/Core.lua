--[[
  The start of the core: modules, saved settings (M.db), the event frame and addon info. The TOC loads the core's files
  back end first, in an order that counts.
  A module lives in its own folder and only talks to the core and its own M.db. It registers events, frames and panels
  only in M:OnEnable, so one that is turned off costs nothing
]]

local ADDON_NAME, ns = ...
local Core = { modules = {}, moduleOrder = {} }
ns.Core = Core
Core.ADDON_NAME = ADDON_NAME

--[[
  Two copies of the Suite on at once would share the saved settings, slash commands, popups and minimap button and break
  each other, so only the first one runs. otherCopy is the folder the first copy loaded from, or true for one from
  before this check: it doesn't say its folder, but every version registers /robotools as it loads
]]
Core.SLASH_KEY = "ROBOTOOLS" -- the Suite's SlashCmdList key (/robotools, /rts)
Core.otherCopy = type(RoboTools_TSMSuiteLoadedFrom) == "string" and RoboTools_TSMSuiteLoadedFrom
  or (type(SlashCmdList) == "table" and SlashCmdList[Core.SLASH_KEY] ~= nil)
  or nil
if not Core.otherCopy then
  RoboTools_TSMSuiteLoadedFrom = ADDON_NAME
end

--- Tables

--- Make a deep copy (nil gives an empty table)
---@param source table|nil
---@return table
function Core.Copy(source)
  local copy = {}
  for key, value in pairs(source or {}) do
    if type(value) == "table" then
      copy[key] = Core.Copy(value)
    else
      copy[key] = value
    end
  end

  return copy
end

--- Keep a table as it is now. The function returned puts that back into the same table
---@param target table|nil
---@return fun() undo
function Core.CreateTableUndo(target)
  local keptValues = Core.Copy(target)
  return function()
    if not target then
      return
    end

    for key in pairs(target) do target[key] = nil end
    for key, value in pairs(keptValues) do target[key] = value end
  end
end

--- Fill in missing keys from the defaults, but nothing in a list ({ "DNS" }), so one the player emptied stays empty
---@param target table
---@param defaults table|nil
---@return table target
function Core.Fill(target, defaults)
  for key, default in pairs(defaults or {}) do
    if target[key] == nil then
      if type(default) == "table" then
        target[key] = Core.Copy(default)
      else
        target[key] = default
      end
    elseif type(default) == "table" and type(target[key]) == "table" and default[1] == nil then
      Core.Fill(target[key], default)
    end
  end

  return target
end

--- Check whether two values are the same, tables compared all the way down
---@param a any
---@param b any
---@return boolean
function Core.IsSame(a, b)
  if type(a) ~= type(b) then
    return false
  end

  if type(a) ~= "table" then
    return a == b
  end

  for key, value in pairs(a) do
    if not Core.IsSame(value, b[key]) then
      return false
    end
  end

  for key in pairs(b) do
    if a[key] == nil then
      return false
    end
  end

  return true
end

--- Sort a list of names a to z in place, ignoring letter case
---@param names string[]
---@return string[] names
function Core.SortNames(names)
  table.sort(names, function(a, b) return a:lower() < b:lower() end)
  return names
end

--- Get the game's clock in seconds, for timing things, or 0 where the client can't say
---@return number
function Core.GetNow()
  if not GetTime then
    return 0
  end

  return GetTime() or 0
end

--[[
  Get a value the game gave us, or nil when it keeps that one secret from addons (a text or a size on a tooltip, say).
  type() and tonumber() let a secret through, but math, a compare or a string call on it errors: ask here first
]]
---@param value any
---@return any
function Core.GetReadable(value)
  if issecretvalue and issecretvalue(value) then
    return nil
  end
  return value
end

--- Addon info (the TOC's fields)

--- Get a TOC field ("Version") of an addon, or of this one when none is named
---@param field string
---@param addon string|nil
---@return string|nil
function Core.GetMeta(field, addon)
  local getMetadata = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
  if not getMetadata then
    return nil
  end

  return getMetadata(addon or ADDON_NAME, field) or nil
end

--- Get this addon's version ("2.1.0"), or "?"
---@return string
function Core.GetVersion()
  return Core.GetMeta("Version") or "?"
end

--- Check whether this is a build for testers: the dev copy, or an alpha, whose version its release workflow writes in
---@return boolean
function Core.IsTestBuild()
  return ns.devStart == true or Core.GetVersion():find("-alpha", 1, true) ~= nil
end

--- Check whether an addon is loaded, by its folder name
---@param name string
---@return boolean
function Core.IsAddOnLoaded(name)
  local isAddOnLoaded = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded
  if not isAddOnLoaded then
    return false
  end

  return isAddOnLoaded(name) and true or false
end

--- Events: one frame for the whole core. Its script stays here, so the core's start-up runs before any handler

local frame = CreateFrame("Frame")
Core.frame = frame

--- Modules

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

--[[
  Make a module. Its settings are saved under modules[name] in the saved root (Core.SetSavedRoot)
  spec.title, spec.description: its words on screen
  spec.schema, spec.migrations: { [n] = callback(saved, startedAt) } brings the settings to schema n, in order at login.
    startedAt is the schema they were at before this login, 0 for a new install. They also run on an empty table each
    time Reset.lua works out a new install's settings, so change nothing but `saved`
  spec.defaults: { global = {}, profile = {} }
  spec.profiles: false when it saves nothing per realm + faction
  spec.devOnly: true when only the dev copy runs it (Core.IsHidden)
  spec.alwaysOn: true when it can't be turned off
  spec.order: its place in every module list (Core.CompareModules)
  spec.keepGlobal: global keys that Reset RoboTools Settings keeps (Reset.lua)
  spec.loginRecords: global keys a login writes as a record, not a setting. Reset clears them, no compare counts them
  spec.crosses: the settings a player's linked accounts share (AccountSync.lua). The rest stay on their account
  spec.resetNote: one line its page's Reset button adds to its question, what a player would miss most
  spec.statusNote: callback() -> what it has to say right now in the Suite page's module list
]]
---@param name string
---@param spec table
---@return RoboTools.Module
function Core:NewModule(name, spec)
  local M = setmetatable({ name = name, spec = spec, title = spec.title or name, enabled = false }, Module)

  --- Open the module's settings page, which its Options file makes. Nothing happens before that
  function M.OpenOptions()
    if M.optionsPage then
      M.optionsPage:Open()
    end
  end

  self.modules[name] = M
  self.moduleOrder[#self.moduleOrder + 1] = M
  return M
end

--- Get a module's own place in the list, after every placed one when it has none
local function GetListOrder(M)
  if M and M.spec.order then
    return M.spec.order
  end
  return math.huge
end

--- Compare two modules for the one order they're listed in everywhere: spec.order first, then a to z by title or name
---@param firstModule RoboTools.Module|nil
---@param secondModule RoboTools.Module|nil
---@param firstName string|nil
---@param secondName string|nil
---@return boolean
function Core.CompareModules(firstModule, secondModule, firstName, secondName)
  local firstOrder, secondOrder = GetListOrder(firstModule), GetListOrder(secondModule)
  if firstOrder ~= secondOrder then
    return firstOrder < secondOrder
  end

  firstName = firstName or (firstModule and firstModule.title) or ""
  secondName = secondName or (secondModule and secondModule.title) or ""
  return tostring(firstName):lower() < tostring(secondName):lower()
end

--- Check whether a module isn't for players yet and stays out of sight: only the dev copy sets ns.devStart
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

--- Register one of the module's own event handlers (Core.RegisterEvent)
---@param event string
---@param callback fun(event: string, ...: any)
---@param context string|nil
function Module:RegisterEvent(event, callback, context)
  Core.RegisterEvent(self, event, callback, context)
end

---@param event string
function Module:UnregisterEvent(event)
  Core.UnregisterEvent(self, event)
end

--- Print a chat line, "<name>: message", with the name in the Suite's chat color
---@param name string
---@param message string
function Core.Print(name, message)
  print(Core.Config.CHAT.name .. name .. "|r: " .. message)
end

--- Print a chat line under the module's own name
---@param message string
function Module:Print(message)
  Core.Print(self.title, message)
end

--- Set slash commands. key is the SlashCmdList key ("ROBOTOOLS"), commands = { "/robotools", "/rts" }
---@param key string
---@param commands string[]
---@param callback fun(message: string)
function Module:RegisterSlash(key, commands, callback)
  -- The commands stay the first copy's
  if Core.otherCopy then
    return
  end

  for index, command in ipairs(commands) do
    _G["SLASH_" .. key .. index] = command
  end

  SlashCmdList[key] = callback
end

--- Set who decides at login whether a module runs: callback(M) -> true or false. Without it they all run
---@param callback fun(M: RoboTools.Module): boolean
function Core.SetEnabledCheck(callback)
  Core.enabledCheck = callback
end

--[[
  Saved settings. A module only touches M.db, never the SavedVariables global
  db.saved = { schema = N, global = { account-wide }, profiles = { ["Horde - Roleplay PvP"] = {...} } }
  Every character on a realm + faction shares its profile, so there is nothing to pick or name
]]

--[[
  Set the SavedVariables global that holds every module's settings. The root has a schema of its own, for changes to the
  file's layout: spec = { schema = N, migrations = { [n] = callback(root) } }
]]
---@param globalName string the SavedVariables global's name, as the TOC lists it
---@param spec table|nil
function Core.SetSavedRoot(globalName, spec)
  Core.rootName, Core.rootSpec = globalName, spec or {}
end

--- Run the migrations up to latestSchema in order, or change nothing and return false when a newer version saved this
---@param saved table
---@param latestSchema number
---@param migrations table<number, fun(saved: table, startedAt: number)>|nil
---@return boolean
function Core.MigrateSettings(saved, latestSchema, migrations)
  if (saved.schema or 0) > latestSchema then
    return false
  end

  local startedAt = saved.schema or 0 -- 0 = nothing saved yet: a new install
  for schema = startedAt + 1, latestSchema do
    if migrations and migrations[schema] then
      migrations[schema](saved, startedAt)
    end

    saved.schema = schema
  end

  return true
end

---@class RoboTools.DB
---@field saved table the module's saved settings, as stored
---@field global table account-wide settings
---@field profile table the settings of the realm + faction you're on (always filled with the defaults)
---@field defaults table a profile's defaults
local DB = {}
DB.__index = DB

--- Make the db for a module's saved settings, migrated and filled, or nil when they're from a newer version
local function NewDB(M, saved)
  local spec = M.spec
  saved.profiles = saved.profiles or {}
  if not Core.MigrateSettings(saved, spec.schema or 0, spec.migrations) then
    return
  end

  local defaults = spec.defaults or {}
  saved.global = Core.Fill(saved.global or {}, defaults.global)
  local db = setmetatable({ saved = saved, global = saved.global, defaults = defaults.profile or {} }, DB)
  if spec.profiles ~= false then
    db:Refresh()
  end

  return db
end

--- Fill in what a profile is missing from the defaults
---@param profile table
---@return table profile
function DB:FillProfile(profile)
  return Core.Fill(profile, self.defaults)
end

--- Read the profile of the realm + faction you're on into db.profile, made and filled if needed
---@return table profile
function DB:Refresh()
  local realmFaction = Core.GetRealmFaction()
  self.saved.profiles[realmFaction] = self:FillProfile(self.saved.profiles[realmFaction] or {})
  self.profile = self.saved.profiles[realmFaction]
  return self.profile
end

--- Lifecycle

--- Make a db of only defaults for this session. It isn't saved
local function CreateDefaultsDB(M)
  -- At the latest schema already, so no migration runs
  return NewDB(M, { schema = M.spec.schema or 0 })
end

--- Load a module's settings at login, or defaults for this session when they can't be used
local function LoadModuleSettings(M, saved)
  -- NewDB gives nil for newer settings too, so a flag tells that apart from a migration that threw
  local isFinished = false
  local db = Core.RunSafely(M, ("upgrading its saved settings to schema %d"):format(M.spec.schema or 0), function()
    local newDB = NewDB(M, saved)
    isFinished = true
    return newDB
  end)

  if not isFinished then
    -- What is saved stays at the last step that worked, so the next login tries again after a fix
    M.hasBrokenSettings = true
    return CreateDefaultsDB(M)
  end

  if not db then
    -- An older copy was installed over a newer one: leave the settings alone
    M.hasNewerSettings = true
    M:Print(
      "these settings are from a newer version. Update the addon; until then this module runs on "
        .. "defaults and leaves your saved settings alone."
    )
    return CreateDefaultsDB(M)
  end

  return db
end

--- A second copy gets no settings, modules, pages or events, just one line at login naming the copy that runs
local function PrintOtherCopyLine()
  local otherCopyName = "an older version"
  if Core.otherCopy ~= true then
    otherCopyName = ("the %s folder"):format(Core.otherCopy)
  end

  -- stylua: ignore
  Core.Print(
    Core.GetMeta("Title") or ADDON_NAME,
    ("another copy is already on (%s), so this one stays off. "
      .. "Turn one of them off in the AddOns list."):format(otherCopyName)
  )
end

--- Run every module's OnInitialize, as the addon loads
local function RunModuleInitializers()
  for _, M in ipairs(Core.moduleOrder) do
    if M.OnInitialize then
      Core.RunSafely(M, "loading", M.OnInitialize, M)
    end
  end
end

--- Get a saved table, or a new one when what's saved there is something else: a bad write or an edit by hand
local function GetSavedTable(value)
  return type(value) == "table" and value or {}
end

--- Open the saved root and upgrade it, or get an empty stand-in when a newer version saved it
local function OpenSavedRoot()
  local root = GetSavedTable(_G[Core.rootName])
  _G[Core.rootName] = root
  root.schema = tonumber(root.schema)
  local rootSpec = Core.rootSpec or {}
  if not Core.MigrateSettings(root, rootSpec.schema or 0, rootSpec.migrations) then
    -- An older copy was installed over a newer one: leave the settings alone, run on defaults
    root = { modules = {} }
    Core.hasNewerSettings = true
    Core.Print(
      Core.ADDON_NAME,
      "your settings are from a newer version. Update the addon; "
        .. "until then it runs on defaults and leaves your saved settings alone."
    )
  end

  root.modules = GetSavedTable(root.modules)
  return root
end

--- Load every module's settings in load order, so an earlier one (the Suite) can prepare a later one's
local function LoadAllSettings(root)
  for _, M in ipairs(Core.moduleOrder) do
    root.modules[M.name] = GetSavedTable(root.modules[M.name])
    M.db = LoadModuleSettings(M, root.modules[M.name])
    if M.OnSettingsLoaded then
      Core.RunSafely(M, "loading its settings", M.OnSettingsLoaded, M)
    end
  end
end

--- Start the modules that are on
local function EnableModules()
  for _, M in ipairs(Core.moduleOrder) do
    M.enabled = not Core.enabledCheck or Core.enabledCheck(M)
    if M.enabled and M.OnEnable then
      Core.RunSafely(M, "starting up", M.OnEnable, M)
    end
  end
end

--- Open what's saved, then start the modules that are on
local function StartAtLogin()
  Core.root = OpenSavedRoot()

  -- The backups' own saved table goes before any module's settings: a module's upgrade moves its old list in
  Core.Backups.OpenFile()
  Core.Errors.FlushErrors() -- caught before the saved settings were ready
  Core.Errors.WatchGameErrors() -- errors the game shows that never came through our own capture

  -- All settings first, then the start-up
  LoadAllSettings(Core.root)
  EnableModules()
end

--- Run the start-up on the two loading events, then every event's handlers
local function OnFrameEvent(_, event, ...)
  if Core.otherCopy then
    if event == "PLAYER_LOGIN" then
      PrintOtherCopyLine()
    end

    return
  end

  if event == "ADDON_LOADED" and ... == ADDON_NAME then
    RunModuleInitializers()
  elseif event == "PLAYER_LOGIN" then
    StartAtLogin()
  end

  -- After the start-up above, so a handler a module registered in its OnEnable runs in this same login
  Core.Listeners.TellEvent(event, ...)
end

frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_LOGIN")
frame:SetScript("OnEvent", OnFrameEvent)
