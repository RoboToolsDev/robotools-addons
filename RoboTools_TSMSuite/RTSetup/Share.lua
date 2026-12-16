-- RT Setup: sharing a setup as a string (RTSetup.lua is the module; this is part of it).

local _, ns = ...
local Core, M = ns.Core, ns.RTSetup

-- ============================================================================
-- Sharing: export your setup as a string, import someone else's
--
-- A string is "RTQS:<format>:<D or R>:<payload>~<checksum>". The payload is the snapshot in our own little
-- text format (below), compressed with the LibDeflate copy TSM already loads (D) or as-is when it isn't there
-- (R). The checksum (8 hex digits over everything before the ~) catches a string that was cut off or mangled
-- in a paste; strings from 1.3.0 / 1.3.1 have none and still import.
-- Imported strings come from other people, so they're never run as code: a strict parser reads only
-- tables, strings, numbers and true / false, with size and depth limits, and the result is checked part by
-- part before anything is shown or written. Only the allow-listed settings can ever be written (Clean below, and
-- Write in Saves.lua).
-- (The checksum is no lock: anyone can work one out. The parser and the allow-list are what keep a made-up
-- string from doing harm.)
-- What the player is told when a string is refused never describes the format.
-- ============================================================================

local PREFIX = "RTQS"
local CHECK_MARK = "~" -- between the string and its checksum (never in a D payload; the last 9 characters)
local NOT_VALID = "That isn't a valid setup string."
local DAMAGED = "That setup string is damaged. Copy the whole string and try again."
local MAX_STRING = 4 * 1024 * 1024 -- characters in a pasted string
local MAX_DEPTH = 12 -- tables inside tables, when reading a pasted string
-- TSM's modules whose operations a setup carries (Mailing's are left out: they name your characters)
M.OPERATION_MODULES = {
  Auctioning = true, Crafting = true, Shopping = true, Sniper = true, Vendoring = true, Warehousing = true,
}

-- An Adler-32 style checksum as 8 hex digits (plain arithmetic: Lua 5.1 has no bit operations): a running
-- sum of the bytes, and a running sum of those sums, both kept under ADLER_MODULUS (Adler-32's own number,
-- the largest prime below 65536)
local ADLER_MODULUS = 65521
local function Checksum(text)
  local byteSum, sumOfSums = 1, 0
  for position = 1, #text do
    byteSum = (byteSum + text:byte(position)) % ADLER_MODULUS
    sumOfSums = (sumOfSums + byteSum) % ADLER_MODULUS
  end
  return ("%04x%04x"):format(sumOfSums, byteSum)
end
M.Checksum = Checksum

-- Serializing: s<len>:<bytes>  n<number>;  T / F  { key value key value ... }
-- Each value's text is added to `pieces`, joined at the end.
local function Serialize(value, pieces)
  local valueType = type(value)
  if valueType == "string" then
    pieces[#pieces + 1] = "s" .. #value .. ":" .. value
  elseif valueType == "number" then
    pieces[#pieces + 1] = "n" .. ("%.17g"):format(value) .. ";" -- (17 digits: every number comes back exact)
  elseif valueType == "boolean" then
    pieces[#pieces + 1] = value and "T" or "F"
  elseif valueType == "table" then
    pieces[#pieces + 1] = "{"
    local keys = {}
    for key in pairs(value) do
      if type(key) == "string" or type(key) == "number" then keys[#keys + 1] = key end
    end
    -- (sorted, numbers before text, so the same setup always gives the same string)
    table.sort(keys, function(a, b)
      if type(a) == type(b) then return a < b end
      return type(a) == "number"
    end)
    for _, key in ipairs(keys) do
      Serialize(key, pieces)
      Serialize(value[key], pieces)
    end
    pieces[#pieces + 1] = "}"
  end
end

function M.Serialize(value)
  local pieces = {}
  Serialize(value, pieces)
  return table.concat(pieces)
end

-- Reads what Serialize wrote; nil + why on anything else
function M.Deserialize(text)
  local position, textLength = 1, #text -- position = the next character to read
  local function ReadValue(depth)
    if depth > MAX_DEPTH then error("nested too deep", 0) end
    local marker = text:sub(position, position) -- the first character says what kind of value follows
    if marker == "s" then
      local colon = text:find(":", position + 1, true)
      local length = colon and tonumber(text:sub(position + 1, colon - 1))
      if not length or length < 0 or length ~= math.floor(length) or colon + length > textLength then
        error("bad text", 0)
      end
      local value = text:sub(colon + 1, colon + length)
      position = colon + length + 1
      return value
    elseif marker == "n" then
      local semicolon = text:find(";", position + 1, true)
      local number = semicolon and tonumber(text:sub(position + 1, semicolon - 1))
      -- (number ~= number is only true for "not a number")
      if not number or number ~= number or number == math.huge or number == -math.huge then
        error("bad number", 0)
      end
      position = semicolon + 1
      return number
    elseif marker == "T" or marker == "F" then
      position = position + 1
      return marker == "T"
    elseif marker == "{" then
      position = position + 1
      local result = {}
      while text:sub(position, position) ~= "}" do
        if position > textLength then error("cut off", 0) end
        local key = ReadValue(depth + 1)
        if type(key) ~= "string" and type(key) ~= "number" then error("bad key", 0) end
        result[key] = ReadValue(depth + 1)
      end
      position = position + 1
      return result
    end
    error("unexpected data", 0)
  end
  local ok, valueOrError = pcall(ReadValue, 0)
  if not ok then return nil, valueOrError end
  if position ~= textLength + 1 then return nil, "extra data at the end" end
  return valueOrError
end

-- LibDeflate (the compression library TSM loads), or nil when it isn't there
local function Deflate()
  return LibStub and LibStub("LibDeflate", true) or nil
end

-- A copy of a snapshot that's safe to share: no Mailing operations (they name your characters), groups keep
-- no links to them, and every operation's player / realm ignore lists are emptied
function M.Shareable(snapshot)
  local shareable = Core.Copy(snapshot)
  local fields = shareable.fields
  local sharedOperations = {}
  for module, operations in pairs(fields.operations or {}) do
    if M.OPERATION_MODULES[module] then
      for _, operation in pairs(operations) do
        if type(operation) == "table" then
          if operation.ignorePlayer ~= nil then operation.ignorePlayer = {} end
          if operation.ignoreFactionrealm ~= nil then operation.ignoreFactionrealm = {} end
        end
      end
      sharedOperations[module] = operations
    end
  end
  fields.operations = sharedOperations
  for _, group in pairs(fields.groups or {}) do -- group = { [TSM module] = the operations assigned to it }
    if type(group) == "table" and type(group.Mailing) == "table" then
      group.Mailing = group.Mailing.override and { override = true } or {}
    end
  end
  shareable.auto, shareable.profile = nil, nil
  return shareable
end

-- Your current setup (the active TSM profile) as a string to share, or nil + why
function M.Export()
  local ok, why = M.Check()
  if not ok then return nil, why end
  local snapshot = M.Shareable(M.Capture())
  snapshot.label = (M.Profile() or "TSM") .. " setup"
  local text = M.Serialize(snapshot)
  local deflate = Deflate()
  local body -- everything before the checksum: "RTQS:<format>:<D or R>:<payload>"
  if deflate then
    local compressed = deflate:EncodeForPrint(deflate:CompressDeflate(text))
    if compressed then body = ("%s:%d:D:%s"):format(PREFIX, M.FORMAT, compressed) end
  end
  body = body or ("%s:%d:R:%s"):format(PREFIX, M.FORMAT, text)
  return body .. CHECK_MARK .. Checksum(body)
end

local MAX_LABEL_LENGTH, MAX_INFO_LENGTH = 60, 32 -- an imported setup's name; its date and TSM version

-- Keeps only what RT Setup can use from an imported snapshot, in the shapes it expects. Returns the
-- snapshot, or nil + why when there's nothing usable.
local function Clean(imported)
  if type(imported) ~= "table" or type(imported.fields) ~= "table" then
    return nil, "it isn't an RT Setup string"
  end
  local given = imported.fields
  -- A copy of `map` with only the entries whose key and value pass their checks (nil when it isn't a table)
  local function OnlyValid(map, keyIsValid, valueIsValid)
    if type(map) ~= "table" then return nil end
    local valid = {}
    for key, value in pairs(map) do
      if keyIsValid(key) and valueIsValid(value) then valid[key] = value end
    end
    return valid
  end
  local function IsString(value) return type(value) == "string" end
  local function IsTable(value) return type(value) == "table" end
  local clean = {
    format = tonumber(imported.format) or 1,
    date = tostring(imported.date or "?"):sub(1, MAX_INFO_LENGTH),
    label = tostring(imported.label or "Imported setup"):sub(1, MAX_LABEL_LENGTH),
    tsmVersion = tostring(imported.tsmVersion or "?"):sub(1, MAX_INFO_LENGTH),
    tsmDBVersion = tonumber(imported.tsmDBVersion),
    fields = {},
  }
  local kept = clean.fields
  kept.sources = OnlyValid(given.sources, IsString, IsString)
  kept.sourceFormats = OnlyValid(given.sourceFormats, IsString, IsString)
  kept.groups = OnlyValid(given.groups, IsString, IsTable)
  -- Items: an item (or pet) string, in a group the setup itself has
  kept.items = OnlyValid(given.items,
    function(itemString) return type(itemString) == "string" and itemString:match("^[ip]:%d") ~= nil end,
    function(path) return type(path) == "string" and kept.groups ~= nil and kept.groups[path] ~= nil end)
  if type(given.operations) == "table" then
    kept.operations = {}
    for module, operations in pairs(given.operations) do
      if M.OPERATION_MODULES[module] and type(operations) == "table" then
        kept.operations[module] = OnlyValid(operations, IsString, IsTable)
      end
    end
  end
  if type(given.gatheringSources) == "table" then
    local gatheringSources = {}
    for _, source in ipairs(given.gatheringSources) do
      if type(source) == "string" then gatheringSources[#gatheringSources + 1] = source end
    end
    kept.gatheringSources = gatheringSources
  end
  kept.settings = OnlyValid(given.settings, function(setting) return M.SETTING_NAMES[setting] ~= nil end,
    function() return true end) or {}
  if not (kept.sources or kept.groups or kept.operations) then
    return nil, "it has no sources, groups or operations"
  end
  return clean
end

-- Reads a pasted string: the snapshot, or nil + why (in plain words)
function M.Decode(text)
  text = strtrim(text or "")
  if text == "" then return nil, "Paste a setup string first." end
  if #text > MAX_STRING then return nil, NOT_VALID end
  if not text:match("^" .. PREFIX .. ":%d+:[DR]:.") then return nil, NOT_VALID end
  -- The checksum, when the string has one (1.3.0 / 1.3.1 strings don't): a mismatch = cut off or mangled
  local body, checksum = text:match("^(.*)" .. CHECK_MARK .. "(%x%x%x%x%x%x%x%x)$")
  if body then
    if Checksum(body) ~= checksum:lower() then return nil, DAMAGED end
    text = body
  end
  -- kind: "D" = the payload is compressed, "R" = it's the plain serialized text
  local format, kind, payload = text:match("^" .. PREFIX .. ":(%d+):([DR]):(.+)$")
  if tonumber(format) > M.FORMAT then
    return nil, "That setup string comes from a newer RoboTools: TSM Enhancement Suite. Update the addon, " ..
      "then import it."
  end
  if kind == "D" then
    local deflate = Deflate()
    if not deflate then return nil, "That setup string can't be read until TradeSkillMaster is loaded." end
    local compressed = deflate:DecodeForPrint(payload)
    payload = compressed and deflate:DecompressDeflate(compressed)
    if type(payload) ~= "string" then return nil, DAMAGED end
  end
  local imported = M.Deserialize(payload)
  if imported == nil then return nil, DAMAGED end
  if type(imported) ~= "table" then return nil, NOT_VALID end -- (a bare value: read fine, but not a setup)
  imported.format = tonumber(format)
  local clean = Clean(imported)
  if not clean then return nil, NOT_VALID end
  local upgraded = M.UpgradeSnapshot(clean)
  if not upgraded then return nil, NOT_VALID end
  return upgraded
end

-- Reads a pasted string and keeps it, ready for the page's preview and Apply. true, or false + why.
function M.Import(text)
  local snapshot, why = M.Decode(text)
  if not snapshot then return false, why end
  M.imported = snapshot
  return true
end

