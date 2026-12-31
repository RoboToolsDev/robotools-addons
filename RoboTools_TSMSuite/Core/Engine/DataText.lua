--[[
  A value as text and back, for what comes from outside: a setup someone shared (RT Setup), a message from another of
  the player's accounts (Core.Messages). It's read as data, never run as code. Whether the values make sense is the
  asker's to check.
]]

local _, ns = ...
local Core = ns.Core

local DataText = {}
Core.DataText = DataText

local MAX_DEPTH = 12 -- tables inside tables, when reading

-- Adler-32's own number, the largest prime below 65536
local ADLER_MODULUS = 65521

-- The modulus is the largest prime below 2 ^ 32, so every step stays exact in a Lua number
local HASH_MODULUS, HASH_STEP = 4294967291, 1000003

--- Get an Adler-32 style checksum as 8 hex digits, to catch a cut off or mangled text. No lock: anyone can make one
---@param text string
---@return string
function DataText.CalculateChecksum(text)
  local byteSum, sumOfSums = 1, 0
  for position = 1, #text do
    byteSum = (byteSum + text:byte(position)) % ADLER_MODULUS
    sumOfSums = (sumOfSums + byteSum) % ADLER_MODULUS
  end

  return ("%04x%04x"):format(sumOfSums, byteSum)
end

--- Get a text's hash as 8 hex digits, to compare values. Unlike the checksum, short texts use its whole range too
---@param text string
---@return string
function DataText.CalculateHash(text)
  local hash = #text
  for position = 1, #text do
    hash = (hash * HASH_STEP + text:byte(position)) % HASH_MODULUS
  end

  return ("%04x%04x"):format(math.floor(hash / 65536), hash % 65536)
end

--- Check whether a key sorts before another: numbers before text
local function IsKeyBefore(a, b)
  if type(a) == type(b) then
    return a < b
  end
  return type(a) == "number"
end

--- Get the keys that go into the text, sorted so the same value always gives the same text
local function GetSortedKeys(values)
  local keys = {}
  for key in pairs(values) do
    if type(key) == "string" or type(key) == "number" then
      keys[#keys + 1] = key
    end
  end

  table.sort(keys, IsKeyBefore)
  return keys
end

--- Add a value's text to pieces: s<length>:<bytes>  n<number>;  T / F  { key value key value ... }
local function SerializeValue(value, pieces)
  local valueType = type(value)
  if valueType == "string" then
    pieces[#pieces + 1] = "s" .. #value .. ":" .. value
  elseif valueType == "number" then
    pieces[#pieces + 1] = "n" .. ("%.17g"):format(value) .. ";" -- 17 digits: every number comes back exact
  elseif valueType == "boolean" then
    pieces[#pieces + 1] = value and "T" or "F"
  elseif valueType == "table" then
    pieces[#pieces + 1] = "{"
    for _, key in ipairs(GetSortedKeys(value)) do
      SerializeValue(key, pieces)
      SerializeValue(value[key], pieces)
    end

    pieces[#pieces + 1] = "}"
  end
end

--- Write a value as text. Plain data only: a value of another type breaks the text. Only text and number keys go in
---@param value any
---@return string
function DataText.Serialize(value)
  local pieces = {}
  SerializeValue(value, pieces)
  return table.concat(pieces)
end

--[[
  The readers below each take the whole text and where their value starts (its marker), and give back the value and
  where the next one starts. Broken text is an error, which Deserialize catches
]]
local ReadValue

--- Read a text: s<length>:<bytes>
local function ReadString(text, position)
  local colon = text:find(":", position + 1, true)
  local length = colon and tonumber(text:sub(position + 1, colon - 1))
  if not length or length < 0 or length ~= math.floor(length) or colon + length > #text then
    error("bad text", 0)
  end

  return text:sub(colon + 1, colon + length), colon + length + 1
end

--- Read a number: n<number>;
local function ReadNumber(text, position)
  local semicolon = text:find(";", position + 1, true)
  local number = semicolon and tonumber(text:sub(position + 1, semicolon - 1))
  -- number ~= number is only true for "not a number"
  if not number or number ~= number or number == math.huge or number == -math.huge then
    error("bad number", 0)
  end

  return number, semicolon + 1
end

--- Read a table: { key value key value ... }
local function ReadTable(text, position, depth)
  local result = {}
  position = position + 1
  while text:sub(position, position) ~= "}" do
    if position > #text then
      error("cut off", 0)
    end

    local key, value
    key, position = ReadValue(text, position, depth + 1)
    if type(key) ~= "string" and type(key) ~= "number" then
      error("bad key", 0)
    end

    value, position = ReadValue(text, position, depth + 1)
    result[key] = value
  end

  return result, position + 1
end

--- Read the value at position, whatever kind it is. depth = how many tables it sits in
---@param text string
---@param position number
---@param depth number
function ReadValue(text, position, depth)
  if depth > MAX_DEPTH then
    error("nested too deep", 0)
  end

  local marker = text:sub(position, position) -- says what kind of value follows
  if marker == "s" then
    return ReadString(text, position)
  elseif marker == "n" then
    return ReadNumber(text, position)
  elseif marker == "T" or marker == "F" then
    return marker == "T", position + 1
  elseif marker == "{" then
    return ReadTable(text, position, depth)
  end

  error("unexpected data", 0)
end

--- Read what Serialize wrote, or return nil and why for anything else
---@param text string
---@return any value nil when it isn't ours
---@return string|nil reason
function DataText.Deserialize(text)
  local textLength = #text
  local ok, valueOrError, nextPosition = pcall(ReadValue, text, 1, 0)
  if not ok then
    return nil, valueOrError
  end

  if nextPosition ~= textLength + 1 then
    return nil, "extra data at the end"
  end

  return valueOrError
end
