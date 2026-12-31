-- RT Setup: sharing a setup as a string

local _, ns = ...
local Core, M = ns.Core, ns.RTSetup
local DataText = Core.DataText

--[[
  A string is "RTQS:<format>:<D or R>:<payload>~<checksum>".
  D is compressed with TSM's LibDeflate, R isn't. The checksum catches a bad paste. Strings from 1.3 have none.
  It comes from another player, so it's never run as code: a strict parser reads it, and only allow-listed settings
  are kept. The checksum is no protection, since anyone can work one out.
  A refusal never tells the player what the format is.
]]

local PREFIX = "RTQS"
local CHECK_MARK = "~" -- never in a D payload
local NOT_VALID = "That isn't a valid setup string."
local NEWER_STRING = "That setup string comes from a newer RoboTools: TSM Enhancement Suite. Update the addon, "
  .. "then import it."
local NEEDS_TSM = "That setup string can't be read until TradeSkillMaster is loaded."
local DAMAGED = "That setup string is damaged. Copy the whole string and try again."
local MAX_STRING = 2 ^ 21 -- characters, as pasted and once unpacked
-- Characters of a D payload, which can unpack to a thousand times as many. Room for some 20,000 items
local MAX_PACKED = 2 ^ 18
local MAX_LABEL_LENGTH, MAX_INFO_LENGTH = 60, 32 -- the label's, and the date's and TSM version's
-- The kinds of TSM operation that are shared. Not Mailing: those name the player's characters
M.SHARED_KINDS = {
  Auctioning = true,
  Crafting = true,
  Shopping = true,
  Sniper = true,
  Vendoring = true,
  Warehousing = true,
}

--- Get LibDeflate, which TSM loads, or nil
local function GetLibDeflate()
  return LibStub and LibStub("LibDeflate", true) or nil
end

--- Empty an operation's lists of characters and realms
local function ClearIgnoreLists(operation)
  if type(operation) ~= "table" then
    return
  end

  if operation.ignorePlayer ~= nil then
    operation.ignorePlayer = {}
  end

  if operation.ignoreFactionrealm ~= nil then
    operation.ignoreFactionrealm = {}
  end
end

--- Keep the shared kinds' operations, with no character or realm named in them
local function BuildSharedOperations(operationsByKind)
  local sharedOperations = {}
  for kind, operations in pairs(operationsByKind) do
    if M.SHARED_KINDS[kind] then
      for _, operation in pairs(operations) do ClearIgnoreLists(operation) end
      sharedOperations[kind] = operations
    end
  end

  return sharedOperations
end

--- Copy a snapshot without anything that names the player's characters or realms
function M.CopyShareable(snapshot)
  local shareable = Core.Copy(snapshot)
  local fields = shareable.fields
  fields.operations = BuildSharedOperations(fields.operations or {})
  for _, group in pairs(fields.groups or {}) do -- group = { [kind] = its operations }
    if type(group) == "table" and type(group.Mailing) == "table" then
      group.Mailing = group.Mailing.override and { override = true } or {}
    end
  end

  shareable.auto, shareable.profile = nil, nil
  return shareable
end

--- Build a string's body, everything before the checksum: compressed when TSM's LibDeflate is there
local function BuildBody(text)
  local deflate = GetLibDeflate()
  if deflate then
    local compressed = deflate:EncodeForPrint(deflate:CompressDeflate(text))
    if compressed then
      return ("%s:%d:D:%s"):format(PREFIX, M.FORMAT, compressed)
    end
  end

  return ("%s:%d:R:%s"):format(PREFIX, M.FORMAT, text)
end

--- Build the string that shares the current setup, or return nil and why
function M.Export()
  local ok, reason = M.CanUseTSMData()
  if not ok then
    return nil, reason
  end

  local snapshot = M.CopyShareable(M.Capture())
  snapshot.label = (M.GetProfile() or "TSM") .. " setup"
  local body = BuildBody(DataText.Serialize(snapshot))
  return body .. CHECK_MARK .. DataText.CalculateChecksum(body)
end

--- Copy the entries whose key and value both pass, or return nil when it isn't a table
local function CopyValid(map, isValidKey, isValidValue)
  if type(map) ~= "table" then
    return nil
  end

  local validEntries = {}
  for key, value in pairs(map) do
    if isValidKey(key) and isValidValue(value) then
      validEntries[key] = value
    end
  end

  return validEntries
end

local function IsString(value)
  return type(value) == "string"
end

local function IsTable(value)
  return type(value) == "table"
end

--- Check whether a key is an item's or a pet's
local function IsItemString(itemString)
  return type(itemString) == "string" and itemString:match("^[ip]:%d") ~= nil
end

local function IsKnownSetting(setting)
  return M.SETTING_NAMES[setting] ~= nil
end

local function IsAnything()
  return true
end

--- Copy the shared kinds' operations
local function CopyOperations(operationsByKind)
  local copiedOperations = {}
  for kind, operations in pairs(operationsByKind) do
    if M.SHARED_KINDS[kind] and type(operations) == "table" then
      copiedOperations[kind] = CopyValid(operations, IsString, IsTable)
    end
  end

  return copiedOperations
end

--- Copy the gathering order's texts
local function CopyGatheringSources(sources)
  local copiedSources = {}
  for _, source in ipairs(sources) do
    if type(source) == "string" then
      copiedSources[#copiedSources + 1] = source
    end
  end

  return copiedSources
end

--- Copy the parts of an imported setup that pass, field by field
local function CleanFields(importedFields)
  local cleanFields = {}
  cleanFields.sources = CopyValid(importedFields.sources, IsString, IsString)
  cleanFields.sourceFormats = CopyValid(importedFields.sourceFormats, IsString, IsString)
  cleanFields.groups = CopyValid(importedFields.groups, IsString, IsTable)
  -- An item or pet, in a group the setup has
  cleanFields.items = CopyValid(importedFields.items, IsItemString, function(path)
    return type(path) == "string" and cleanFields.groups ~= nil and cleanFields.groups[path] ~= nil
  end)

  if type(importedFields.operations) == "table" then
    cleanFields.operations = CopyOperations(importedFields.operations)
  end

  if type(importedFields.gatheringSources) == "table" then
    cleanFields.gatheringSources = CopyGatheringSources(importedFields.gatheringSources)
  end

  cleanFields.settings = CopyValid(importedFields.settings, IsKnownSetting, IsAnything) or {}
  return cleanFields
end

--- Keep only what RT Setup can use from an imported snapshot, or return nil
local function CleanSnapshot(importedSetup)
  if type(importedSetup) ~= "table" or type(importedSetup.fields) ~= "table" then
    return nil
  end

  local cleanSnapshot = {
    format = tonumber(importedSetup.format) or 1,
    date = tostring(importedSetup.date or "?"):sub(1, MAX_INFO_LENGTH),
    label = tostring(importedSetup.label or "Imported setup"):sub(1, MAX_LABEL_LENGTH),
    tsmVersion = tostring(importedSetup.tsmVersion or "?"):sub(1, MAX_INFO_LENGTH),
    tsmDBVersion = tonumber(importedSetup.tsmDBVersion),
    fields = CleanFields(importedSetup.fields),
  }
  local cleanFields = cleanSnapshot.fields
  if not (cleanFields.sources or cleanFields.groups or cleanFields.operations) then
    return nil
  end

  return cleanSnapshot
end

--- Check a string's checksum and take it off, or return nil and why. Strings from 1.3 have none
local function RemoveChecksum(text)
  local body, checksum = text:match("^(.*)" .. CHECK_MARK .. "(%x%x%x%x%x%x%x%x)$")
  if not body then
    return text
  end

  if DataText.CalculateChecksum(body) ~= checksum:lower() then
    return nil, DAMAGED
  end

  return body
end

--- Unpack a compressed payload, or return nil and why
local function ReadCompressedPayload(payload)
  if #payload > MAX_PACKED then
    return nil, NOT_VALID
  end

  local deflate = GetLibDeflate()
  if not deflate then
    return nil, NEEDS_TSM
  end

  local compressed = deflate:DecodeForPrint(payload)
  if not compressed then
    return nil, DAMAGED
  end

  -- Not with LibDeflate: a huge one would freeze the game. This can raise an error on a damaged one
  local isRead, unpacked = pcall(C_EncodingUtil.DecompressString, compressed)
  if not isRead or type(unpacked) ~= "string" then
    return nil, DAMAGED
  end

  if #unpacked > MAX_STRING then
    return nil, NOT_VALID
  end

  return unpacked
end

--- Turn a payload's text into a clean, upgraded snapshot, or return nil and why
local function ReadSnapshot(payload, format)
  local importedSetup = DataText.Deserialize(payload)
  if importedSetup == nil then
    return nil, DAMAGED
  end

  -- A bare value reads fine, but it's no setup
  if type(importedSetup) ~= "table" then
    return nil, NOT_VALID
  end

  importedSetup.format = format
  local cleanSnapshot = CleanSnapshot(importedSetup)
  if not cleanSnapshot then
    return nil, NOT_VALID
  end

  local upgradedSnapshot = M.UpgradeSnapshot(cleanSnapshot)
  if not upgradedSnapshot then
    return nil, NOT_VALID
  end

  return upgradedSnapshot
end

--- Read a pasted string into a snapshot, or return nil and why
function M.Decode(text)
  text = strtrim(text or "")
  if text == "" then
    return nil, "Paste a setup string first."
  end

  if #text > MAX_STRING then
    return nil, NOT_VALID
  end

  if not text:match("^" .. PREFIX .. ":%d+:[DR]:.") then
    return nil, NOT_VALID
  end

  local body, whyDamaged = RemoveChecksum(text)
  if not body then
    return nil, whyDamaged
  end

  -- kind is D for compressed, R for plain
  local format, kind, payload = body:match("^" .. PREFIX .. ":(%d+):([DR]):(.+)$")
  if not format then
    return nil, NOT_VALID
  end

  if tonumber(format) > M.FORMAT then
    return nil, NEWER_STRING
  end

  if kind == "D" then
    local unpacked, reason = ReadCompressedPayload(payload)
    if not unpacked then
      return nil, reason
    end

    payload = unpacked
  end

  return ReadSnapshot(payload, tonumber(format))
end

--- Read a pasted string and keep it for the preview and Apply. Returns true, or false and why
function M.Import(text)
  local snapshot, reason = M.Decode(text)
  if not snapshot then
    return false, reason
  end

  M.imported = snapshot
  return true
end
