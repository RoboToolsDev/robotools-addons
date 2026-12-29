-- RoboToolsCore, back end: a value as text and back, for what comes from outside: a setup someone shared (RT Setup), a
-- message from another of the player's accounts (Core.Messages). What is read is never run as code: a strict parser
-- takes only tables, strings, numbers and true / false, up to a depth. Whether the values make sense is the asker's to
-- check. The checksum catches a text that was cut off or mangled; it is no lock, anyone can work one out.

local _, ns = ...
local Core = ns.Core

local DataText = {}
Core.DataText = DataText

local MAX_DEPTH = 12 -- tables inside tables, when reading

-- An Adler-32 style checksum as 8 hex digits (plain arithmetic: Lua 5.1 has no bit operations): a running
-- sum of the bytes, and a running sum of those sums, both kept under ADLER_MODULUS (Adler-32's own number,
-- the largest prime below 65536)
local ADLER_MODULUS = 65521
---@param text string
---@return string
function DataText.Checksum(text)
  local byteSum, sumOfSums = 1, 0
  for position = 1, #text do
    byteSum = (byteSum + text:byte(position)) % ADLER_MODULUS
    sumOfSums = (sumOfSums + byteSum) % ADLER_MODULUS
  end

  return ("%04x%04x"):format(sumOfSums, byteSum)
end

-- A text's hash as 8 hex digits, to tell whether two accounts' values are the same: unlike the checksum it is spread
-- over all of its range for a short text too. A running number times HASH_STEP plus each byte, kept under a prime (the
-- largest below 2 ^ 32), so every step stays exact in a Lua number.
local HASH_MODULUS, HASH_STEP = 4294967291, 1000003
---@param text string
---@return string
function DataText.Hash(text)
  local hash = #text
  for position = 1, #text do
    hash = (hash * HASH_STEP + text:byte(position)) % HASH_MODULUS
  end
  return ("%04x%04x"):format(math.floor(hash / 65536), hash % 65536)
end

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
      if type(key) == "string" or type(key) == "number" then
        keys[#keys + 1] = key
      end
    end

    -- (sorted, numbers before text, so the same setup always gives the same string)
    table.sort(keys, function(a, b)
      if type(a) == type(b) then
        return a < b
      end
      return type(a) == "number"
    end)

    for _, key in ipairs(keys) do
      Serialize(key, pieces)
      Serialize(value[key], pieces)
    end

    pieces[#pieces + 1] = "}"
  end
end

-- A value as text (functions and the like can't be: hand it plain data)
---@param value any
---@return string
function DataText.Serialize(value)
  local pieces = {}
  Serialize(value, pieces)
  return table.concat(pieces)
end

-- Reads what Serialize wrote; nil + why on anything else
---@param text string
---@return any value nil when it isn't ours
---@return string|nil why
function DataText.Deserialize(text)
  local position, textLength = 1, #text -- position = the next character to read
  local function ReadValue(depth)
    if depth > MAX_DEPTH then
      error("nested too deep", 0)
    end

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
        if position > textLength then
          error("cut off", 0)
        end

        local key = ReadValue(depth + 1)
        if type(key) ~= "string" and type(key) ~= "number" then
          error("bad key", 0)
        end

        result[key] = ReadValue(depth + 1)
      end

      position = position + 1
      return result
    end

    error("unexpected data", 0)
  end

  local ok, valueOrError = pcall(ReadValue, 0)
  if not ok then
    return nil, valueOrError
  end

  if position ~= textLength + 1 then
    return nil, "extra data at the end"
  end

  return valueOrError
end
