--[[
  Where each part of a TSM setup lives in TSM's saved data, and the reads of those parts. The parts are the ones RT
  Setup's snapshots carry, and TSM's account-wide settings by "namespace@key".
  Nothing outside Core/Engine/TSM asks for TSM's table.
]]

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM
local KEYS = TSM.KEYS

--[[
  Where each part lives, by the version of TSM's saved data. The newest goes first. When a TSM update moves a key, add
  an entry with minDB = the version it moved in, so older backups still restore.
  scope: "global" is account-wide, and "profile" is a TSM profile, the active one unless one is named
  scope "operations": TSM's own setting (operationsAreGlobal) picks sharedOperations or profileOperations
]]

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

-- The parts TSM keeps per profile
local PROFILE_PARTS = { "groups", "items", "operations", "gatheringSources" }

--- Get the key map for the installed TSM
local function GetKeyMap()
  local dbVersion = TSM.GetDBVersion() or 0
  for _, map in ipairs(KEY_MAPS) do
    if dbVersion >= map.minDB then
      return map
    end
  end

  return KEY_MAPS[#KEY_MAPS]
end

--- Check whether TSM's saved data is there to read
---@return boolean
function TSM.HasSavedData()
  return TSM.GetDB() ~= nil
end

--- Get TSM's full key for a setup part or a setting, or nil + why not
---@param part string a setup part, or a TSM setting as "namespace@key"
---@param profile string|nil the TSM profile a per-profile part is asked for (the active one when left out)
---@return string|nil key
---@return string|nil reason
function TSM.GetSetupKey(part, profile)
  local db = TSM.GetDB()
  if not db then
    return nil, TSM.WHY_NO_TSM
  end

  -- A setting is always account-wide
  if part:find("@", 1, true) then
    return TSM.GetGlobalKey(part)
  end

  local map = GetKeyMap()
  local location = map[part]
  if not location then
    return nil, "this version doesn't know where TSM keeps it"
  end

  local scope, key = location.scope, location.key
  if scope == "operations" then
    if db[TSM.GetGlobalKey(map.operationsAreGlobal)] then
      return TSM.GetGlobalKey(map.sharedOperations)
    end

    scope, key = "profile", map.profileOperations
  end

  if scope == "global" then
    return TSM.GetGlobalKey(key)
  end

  local profileKey = TSM.GetProfileKey(key, profile)
  if not profileKey then
    return nil, TSM.WHY_NO_PROFILE
  end

  return profileKey
end

--[[
  Get what TSM has for a setup part or a setting. It's TSM's own table, so copy it to keep it, and never write into it.
  TSM.WriteSaved, TSM.MergeOperations and TSM.WriteGroupData do the writes. Nil + why when there's no key for it, nil
  alone when TSM has nothing saved there.
]]
---@param part string a setup part, or a TSM setting as "namespace@key"
---@param profile string|nil the TSM profile a per-profile part is read from (the active one when left out)
---@return any value
---@return string|nil reason
function TSM.GetSetupPart(part, profile)
  local key, reason = TSM.GetSetupKey(part, profile)
  if not key then
    return nil, reason
  end
  return TSM.GetDB()[key]
end

--- Check whether TSM keeps a part once for every profile: always the custom sources, and operations by a TSM setting
---@param part string a setup part
---@return boolean
function TSM.IsSharedSetupPart(part)
  local key = TSM.GetSetupKey(part)
  return type(key) == "string" and key:sub(1, 2) == "g@"
end

--- Check whether TSM keeps a part per profile
local function IsProfilePart(part)
  for _, profilePart in ipairs(PROFILE_PARTS) do
    if profilePart == part then
      return true
    end
  end

  return false
end

--- Get the key and the empty value of a part in a new profile. Nil for a part TSM keeps once for every profile
local function GetNewPart(part, name)
  local key, activeKey = TSM.GetSetupKey(part, name), TSM.GetSetupKey(part)
  if not (IsProfilePart(part) and key) or key == activeKey then
    return nil
  end

  local value, active = {}, TSM.GetDB()[activeKey]
  -- Operations get one table per TSM module, like the active profile's
  if part == "operations" and type(active) == "table" then
    for module in pairs(active) do value[module] = {} end
  end

  return key, value
end

--- Make a TSM profile if it's missing, with an empty table for each part it lacks. TSM fills in the rest when it loads
---@param name string
---@return boolean ok
---@return string|nil reason
function TSM.CreateSetupProfile(name)
  local ok, reason = TSM.CreateProfile(name)
  if not ok then
    return false, reason
  end

  local db = TSM.GetDB()
  for _, part in ipairs(PROFILE_PARTS) do
    local key, value = GetNewPart(part, name)
    if key and db[key] == nil then
      TSM.AddSavedKey(key, value)
    end
  end

  return true
end

--- Get what TSM.GetSetupPart gives. A profile TSM doesn't have yet reads as if it was just made, for RT Setup's preview
---@param part string a setup part, or a TSM setting as "namespace@key"
---@param profile string|nil the TSM profile (the active one when left out)
---@return any value
---@return string|nil reason
function TSM.GetSetupPartOrNew(part, profile)
  local value, reason = TSM.GetSetupPart(part, profile)
  if value ~= nil or reason or profile == nil or TSM.HasProfile(profile) then
    return value, reason
  end

  local key, newPart = GetNewPart(part, profile)
  if key then
    return newPart
  end
end
