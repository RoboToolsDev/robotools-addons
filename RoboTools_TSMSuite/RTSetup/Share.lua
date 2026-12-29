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
local DAMAGED = "That setup string is damaged. Copy the whole string and try again."
local MAX_STRING = 4 * 1024 * 1024 -- characters, as pasted and once unpacked
-- TSM's modules whose operations are shared. Not Mailing: those name the player's characters
M.OPERATION_MODULES = {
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

--- Copy a snapshot without anything that names the player's characters or realms
function M.CopyShareable(snapshot)
  local shareable = Core.Copy(snapshot)
  local fields = shareable.fields
  local sharedOperations = {}
  for module, operations in pairs(fields.operations or {}) do
    if M.OPERATION_MODULES[module] then
      for _, operation in pairs(operations) do
        if type(operation) == "table" then
          if operation.ignorePlayer ~= nil then
            operation.ignorePlayer = {}
          end

          if operation.ignoreFactionrealm ~= nil then
            operation.ignoreFactionrealm = {}
          end
        end
      end

      sharedOperations[module] = operations
    end
  end

  fields.operations = sharedOperations
  for _, group in pairs(fields.groups or {}) do -- group = { [TSM module] = its operations }
    if type(group) == "table" and type(group.Mailing) == "table" then
      group.Mailing = group.Mailing.override and { override = true } or {}
    end
  end

  shareable.auto, shareable.profile = nil, nil
  return shareable
end

--- Write the current setup as a string to share, or return nil and why
function M.Export()
  local ok, reason = M.Check()
  if not ok then
    return nil, reason
  end

  local snapshot = M.CopyShareable(M.Capture())
  snapshot.label = (M.GetProfile() or "TSM") .. " setup"
  local text = DataText.Serialize(snapshot)
  local deflate = GetLibDeflate()
  local body -- everything before the checksum
  if deflate then
    local compressed = deflate:EncodeForPrint(deflate:CompressDeflate(text))
    if compressed then
      body = ("%s:%d:D:%s"):format(PREFIX, M.FORMAT, compressed)
    end
  end

  body = body or ("%s:%d:R:%s"):format(PREFIX, M.FORMAT, text)
  return body .. CHECK_MARK .. DataText.CalculateChecksum(body)
end

local MAX_LABEL_LENGTH, MAX_INFO_LENGTH = 60, 32 -- the label's, and the date's and TSM version's

--- Keep only what RT Setup can use from an imported snapshot, or return nil and why
local function CleanSnapshot(importedSetup)
  if type(importedSetup) ~= "table" or type(importedSetup.fields) ~= "table" then
    return nil, "it isn't an RT Setup string"
  end

  local givenFields = importedSetup.fields
  --- Copy the entries whose key and value both pass
  local function CopyValid(map, keyIsValid, valueIsValid)
    if type(map) ~= "table" then
      return nil
    end

    local valid = {}
    for key, value in pairs(map) do
      if keyIsValid(key) and valueIsValid(value) then
        valid[key] = value
      end
    end

    return valid
  end

  local function IsString(value) return type(value) == "string" end
  local function IsTable(value) return type(value) == "table" end
  local cleanSnapshot = {
    format = tonumber(importedSetup.format) or 1,
    date = tostring(importedSetup.date or "?"):sub(1, MAX_INFO_LENGTH),
    label = tostring(importedSetup.label or "Imported setup"):sub(1, MAX_LABEL_LENGTH),
    tsmVersion = tostring(importedSetup.tsmVersion or "?"):sub(1, MAX_INFO_LENGTH),
    tsmDBVersion = tonumber(importedSetup.tsmDBVersion),
    fields = {},
  }
  local keptFields = cleanSnapshot.fields
  keptFields.sources = CopyValid(givenFields.sources, IsString, IsString)
  keptFields.sourceFormats = CopyValid(givenFields.sourceFormats, IsString, IsString)
  keptFields.groups = CopyValid(givenFields.groups, IsString, IsTable)
  -- An item or pet, in a group the setup has
  keptFields.items = CopyValid(givenFields.items, function(itemString)
    return type(itemString) == "string" and itemString:match("^[ip]:%d") ~= nil
  end, function(path)
    return type(path) == "string" and keptFields.groups ~= nil and keptFields.groups[path] ~= nil
  end)

  if type(givenFields.operations) == "table" then
    keptFields.operations = {}
    for module, operations in pairs(givenFields.operations) do
      if M.OPERATION_MODULES[module] and type(operations) == "table" then
        keptFields.operations[module] = CopyValid(operations, IsString, IsTable)
      end
    end
  end

  if type(givenFields.gatheringSources) == "table" then
    local gatheringSources = {}
    for _, source in ipairs(givenFields.gatheringSources) do
      if type(source) == "string" then
        gatheringSources[#gatheringSources + 1] = source
      end
    end

    keptFields.gatheringSources = gatheringSources
  end

  keptFields.settings = CopyValid(givenFields.settings, function(setting)
    return M.SETTING_NAMES[setting] ~= nil
  end, function()
    return true
  end) or {}

  if not (keptFields.sources or keptFields.groups or keptFields.operations) then
    return nil, "it has no sources, groups or operations"
  end

  return cleanSnapshot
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

  -- Strings from 1.3 have no checksum
  local body, checksum = text:match("^(.*)" .. CHECK_MARK .. "(%x%x%x%x%x%x%x%x)$")
  if body then
    if DataText.CalculateChecksum(body) ~= checksum:lower() then
      return nil, DAMAGED
    end

    text = body
  end

  -- kind is D for compressed, R for plain
  local format, kind, payload = text:match("^" .. PREFIX .. ":(%d+):([DR]):(.+)$")
  if tonumber(format) > M.FORMAT then
    return nil,
      "That setup string comes from a newer RoboTools: TSM Enhancement Suite. Update the addon, " .. "then import it."
  end

  if kind == "D" then
    local deflate = GetLibDeflate()
    if not deflate then
      return nil, "That setup string can't be read until TradeSkillMaster is loaded."
    end

    local compressed = deflate:DecodeForPrint(payload)
    payload = compressed and deflate:DecompressDeflate(compressed)
    if type(payload) ~= "string" then
      return nil, DAMAGED
    end

    -- A short string can unpack into a huge one
    if #payload > MAX_STRING then
      return nil, NOT_VALID
    end
  end

  local importedSetup = DataText.Deserialize(payload)
  if importedSetup == nil then
    return nil, DAMAGED
  end

  -- A bare value reads fine, but it's no setup
  if type(importedSetup) ~= "table" then
    return nil, NOT_VALID
  end

  importedSetup.format = tonumber(format)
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

--- Read a pasted string and keep it for the preview and Apply. Returns true, or false and why
function M.Import(text)
  local snapshot, reason = M.Decode(text)
  if not snapshot then
    return false, reason
  end

  M.imported = snapshot
  return true
end
