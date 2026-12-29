-- RoboToolsCore, back end: where each part of a TSM setup lives in TSM's saved data, and the reads of those parts
-- (RT Setup's backups, preview and layout check ask here; it kept its own key map once). A setup's parts are the
-- ones RT Setup's snapshots carry ("sources", "sourceFormats", "groups", "items", "operations", "gatheringSources")
-- and the account-wide TSM settings, each named "namespace@key". The writes are SavedData.lua's and Groups.lua's;
-- nothing outside Core/Engine/TSM asks for TSM's table.

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM
local KEYS = TSM.KEYS

-- ============================================================================
-- Key map: where each part lives in TradeSkillMasterDB, by TSM's saved-data version
-- (TradeSkillMasterDB._version, which TSM bumps when it changes its layout). Newest first: a TSM update that
-- moves a key gets a new entry with minDB = the version it moved in, and older backups keep restoring.
-- The keys themselves are TSM.KEYS (Core/Engine/TSM.lua).
-- Each part says its scope and key:
--   scope "global" = account-wide, "profile" = a TSM profile (the active one unless one is named),
--   "operations" = TSM's "store operations globally" setting picks shared or per-profile operations
--   (operationsAreGlobal = that setting's key; sharedOperations / profileOperations = the two places).
-- ============================================================================

local KEY_MAPS = {
  {
    minDB = 0, -- checked against saved-data v155 (TSM 4.15.10)
    sources = { scope = "global", key = KEYS.customSources },
    sourceFormats = { scope = "global", key = KEYS.customFormats },
    groups = { scope = "profile", key = KEYS.groups },
    items = { scope = "profile", key = KEYS.groupItems },
    operations = { scope = "operations" },
    gatheringSources = { scope = "profile", key = KEYS.gatheringSources },
    operationsAreGlobal = KEYS.globalOperations,
    sharedOperations = KEYS.sharedOperations,
    profileOperations = KEYS.operations,
  },
}

-- The parts TSM keeps per profile (a new profile gets an empty one of each it's missing: TSM.CreateSetupProfile)
local PROFILE_PARTS = { "groups", "items", "operations", "gatheringSources" }

--- The key map for the installed TSM's saved-data version
local function KeyMap()
  local dbVersion = TSM.DBVersion() or 0
  for _, map in ipairs(KEY_MAPS) do
    if dbVersion >= map.minDB then
      return map
    end
  end

  return KEY_MAPS[#KEY_MAPS]
end

-- Whether TSM's saved data is there to read (TSM is loaded)
---@return boolean
function TSM.HasSavedData()
  return TSM.DB() ~= nil
end

-- TSM's full key for a setup part ("groups") or a setting ("namespace@key"), or nil + why not in plain words.
-- Who asks: RT Setup (its writes hand the key to SavedData.lua; its preview and backups name a part by it).
---@param part string a setup part, or a TSM setting as "namespace@key"
---@param profile string|nil the TSM profile a per-profile part is asked for (the active one when left out)
---@return string|nil key
---@return string|nil whyNot
function TSM.SetupKey(part, profile)
  local db = TSM.DB()
  if not db then
    return nil, TSM.WHY_NO_TSM
  end

  if part:find("@", 1, true) then
    return TSM.GlobalKey(part)
  end -- (a setting: they're all account-wide)

  local map = KeyMap()
  local location = map[part]
  if not location then
    return nil, "this version doesn't know where TSM keeps it"
  end

  local scope, key = location.scope, location.key
  if scope == "operations" then
    if db[TSM.GlobalKey(map.operationsAreGlobal)] then
      return TSM.GlobalKey(map.sharedOperations)
    end

    scope, key = "profile", map.profileOperations
  end

  if scope == "global" then
    return TSM.GlobalKey(key)
  end

  local profileKey = TSM.ProfileKey(key, profile)
  if not profileKey then
    return nil, TSM.WHY_NO_PROFILE
  end

  return profileKey
end

-- What TSM holds for a setup part or a setting right now: TSM's own value, never to be written into (a write is
-- TSM.WriteSaved, TSM.MergeOperations or TSM.WriteGroupData; copy it to keep it). nil + why when there's no key
-- for it, nil alone when TSM has none saved there.
---@param part string a setup part, or a TSM setting as "namespace@key"
---@param profile string|nil the TSM profile a per-profile part is read from (the active one when left out)
---@return any value
---@return string|nil whyNot
function TSM.SetupPart(part, profile)
  local key, whyNot = TSM.SetupKey(part, profile)
  if not key then
    return nil, whyNot
  end
  return TSM.DB()[key]
end

-- Whether TSM keeps a part once for every profile (operations, when its store-operations-globally setting is on;
-- the custom sources and their formats always), not per profile
---@param part string a setup part
---@return boolean
function TSM.IsSharedSetupPart(part)
  local key = TSM.SetupKey(part)
  return type(key) == "string" and key:sub(1, 2) == "g@"
end

-- The key a part TSM keeps per profile goes at in profile `name`, and the empty value TSM.CreateSetupProfile puts
-- there (operations: one table per TSM module, like the active profile's); nil for a part that isn't kept per
-- profile, or is kept where the active profile's is (operations stored globally)
local function NewPart(part, name)
  local isProfilePart = false
  for _, profilePart in ipairs(PROFILE_PARTS) do
    if profilePart == part then
      isProfilePart = true
    end
  end

  local key, activeKey = TSM.SetupKey(part, name), TSM.SetupKey(part)
  if not (isProfilePart and key) or key == activeKey then
    return nil
  end

  local value, active = {}, TSM.DB()[activeKey]
  if part == "operations" and type(active) == "table" then
    for module in pairs(active) do value[module] = {} end
  end

  return key, value
end

-- Makes a TSM profile if TSM doesn't have it yet (TSM.CreateProfile), with an empty table for each per-profile part
-- it's missing (operations: one per TSM module, like the active profile's), so a setup has somewhere to go. TSM
-- fills in everything else itself when it next loads. Who asks: RT Setup's Apply, for Start fresh's empty profile.
---@param name string
---@return boolean ok
---@return string|nil whyNot
function TSM.CreateSetupProfile(name)
  local ok, whyNot = TSM.CreateProfile(name)
  if not ok then
    return false, whyNot
  end

  local db = TSM.DB()
  for _, part in ipairs(PROFILE_PARTS) do
    local key, value = NewPart(part, name)
    if key and db[key] == nil then
      TSM.AddSavedKey(key, value)
    end
  end

  return true
end

-- What TSM holds for a setup part in a profile, as TSM.SetupPart, except that a part of a profile TSM doesn't have
-- yet reads as what TSM.CreateSetupProfile would give it (an empty table; operations one per TSM module), so a plan
-- worked out before the profile is made says what the write into it will do. Who asks: RT Setup's plan
-- (RTSetup/Plan.lua), for Start fresh's preview. nil + why when there's no key for it.
---@param part string a setup part, or a TSM setting as "namespace@key"
---@param profile string|nil the TSM profile (the active one when left out)
---@return any value
---@return string|nil whyNot
function TSM.SetupPartOrNew(part, profile)
  local value, whyNot = TSM.SetupPart(part, profile)
  if value ~= nil or whyNot or profile == nil or TSM.HasProfile(profile) then
    return value, whyNot
  end

  local key, new = NewPart(part, profile)
  if key then
    return new
  end
end
