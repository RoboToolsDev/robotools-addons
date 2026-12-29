-- RoboToolsCore, back end: where prices come from. The Suite is the data warehouse: every source of
-- prices (TSM today; another auction addon, our own scans or the game later) is a provider that signs up here with the
-- columns it can answer and a reader per item, and every price the Suite reads comes through here (Core.Prices asks;
-- modules ask Core.Prices). No caller names a provider. Each provider's columns are its own (TSM's are `dbmarket`,
-- `dbminbuyout` and the rest); with one provider every read goes straight through to it, so nothing is compared.
-- Which provider answers a column two of them have is `Core.Sync.Winner` for the "prices" kind (the priority each
-- has there), picked once per column and kept. A provider's error is caught per ask, reported once a session, and a
-- provider that keeps failing is off for the session (the next one answers).

local _, ns = ...
local Core = ns.Core

local Sources = {}
Core.Sources = Sources

local KIND = "prices" -- (the Sync kind a provider is the authority for)
local FAILS_BEFORE_OFF = 3 -- errors in one session before a provider is left out until the next login

local providers = {} -- in sign-up order: { id, spec, fails, off }
local byID = {}
local picked = {} -- column -> the provider that answers it (kept until a provider signs up or goes off)
local expressionProvider -- the provider that works out a whole price string (false = none), kept the same way

--- Forgets which provider answers what (a provider signed up or went off)
local function Repick()
  picked, expressionProvider = {}, nil
end

-- A provider signs up. spec = { label (its name in an error line), read = fn(itemString) -> fn(column) -> number|nil
-- (one item's row: what it holds for a column, nil when nothing), has = fn(column) -> boolean (left out: every
-- column), expression = fn(text, itemString) -> number|nil (a whole price string, left out when it can't), valid =
-- fn(text) -> boolean, why (whether it can work a string out), list = fn() -> { { key, label } } (its own columns, to
-- pick from), priority (signs it up in Core.Sync for prices; left out when it is there already) }. Signing up an id
-- again replaces it.
---@param id string
---@param spec table
function Sources.AddProvider(id, spec)
  local provider = byID[id]
  if provider then
    provider.spec, provider.fails, provider.off = spec, 0, false
  else
    provider = { id = id, spec = spec, fails = 0, off = false }
    providers[#providers + 1] = provider
    byID[id] = provider
  end

  if spec.priority then
    Core.Sync.RegisterSource(id, { priority = spec.priority, kinds = { KIND } })
  end

  Repick()
end

--- The providers that are on, in sign-up order
local function OnProviders()
  local list = {}
  for _, provider in ipairs(providers) do
    if not provider.off then
      list[#list + 1] = provider
    end
  end

  return list
end

--- An error from a provider: one quiet line in the error log for its first, and off for the session after a few
local function Failed(provider, context, message)
  provider.fails = provider.fails + 1
  if provider.fails == 1 then
    Core.Errors.Record(provider.spec.label or provider.id, context, message, nil, true)
  end

  if provider.fails >= FAILS_BEFORE_OFF and not provider.off then
    provider.off = true
    Repick()
  end
end

--- Calls one of a provider's functions safely: its results, or nothing when it raised an error
local function Ask(provider, context, fn, ...)
  local results = { pcall(fn, ...) }
  if not results[1] then
    Failed(provider, context, results[2])
    return
  end

  return unpack(results, 2, table.maxn(results))
end

--- The one of these providers Sync says wins (the first listed when Sync knows none of them)
local function Winner(candidates)
  if #candidates < 2 then
    return candidates[1]
  end

  local ids = {}
  for i, provider in ipairs(candidates) do ids[i] = provider.id end
  local id = Core.Sync.Winner(KIND, ids)
  return id and byID[id] or candidates[1]
end

-- The provider that answers a column (nil when none has it). Only a yes is kept: a column no provider has yet (a
-- custom source made in TSM after login, or TSM still loading) is asked about again next time.
local function Answerer(column)
  local known = picked[column]
  if known then
    return known
  end

  local candidates = {}
  for _, provider in ipairs(OnProviders()) do
    local has = provider.spec.has
    if not has or Ask(provider, "checking which prices it has", has, column) then
      candidates[#candidates + 1] = provider
    end
  end

  local provider = Winner(candidates)
  picked[column] = provider
  return provider
end

--- A reader of one provider's row for an item, its errors caught
local function SafeRead(provider, itemString)
  local read = Ask(provider, "reading an item's prices", provider.spec.read, itemString)
  if type(read) ~= "function" then
    return function() return nil end
  end

  return function(column)
    if provider.off then
      return nil
    end
    return Ask(provider, "reading an item's prices", read, column)
  end
end

-- A read of one item's prices: read(column) -> what the provider that answers that column holds (a 0 included), nil
-- when it has nothing. providerID = read that provider's own row only. With one provider on, this is its reader.
---@param itemString string
---@param providerID string|nil
---@return fun(column: string): number|nil read
function Sources.Reader(itemString, providerID)
  if providerID then
    local provider = byID[providerID]
    if not provider or provider.off then
      return function() return nil end
    end

    return SafeRead(provider, itemString)
  end

  local on = OnProviders()
  if #on == 1 then
    return SafeRead(on[1], itemString)
  end

  local rows = {} -- provider -> its reader for this item, made when first asked
  return function(column)
    local provider = Answerer(column)
    if not provider then
      return nil
    end

    local read = rows[provider]
    if not read then
      read = SafeRead(provider, itemString)
      rows[provider] = read
    end

    return read(column)
  end
end

--- The provider that works out whole price strings (nil when none can)
local function ExpressionProvider()
  if expressionProvider ~= nil then
    return expressionProvider or nil
  end

  local candidates = {}
  for _, provider in ipairs(OnProviders()) do
    if provider.spec.expression then
      candidates[#candidates + 1] = provider
    end
  end

  expressionProvider = Winner(candidates) or false
  return expressionProvider or nil
end

-- With two providers or more on: the provider other than the one that works out price strings that answers a
-- string that is one column's name, and that name (nil for a whole formula, a column of the string worker's own, or
-- one provider on)
local function ColumnOwner(text)
  if type(text) ~= "string" or #OnProviders() < 2 then
    return nil
  end

  local column = text:match("^%s*(%a[%w]*)%s*$")
  if not column then
    return nil
  end

  column = column:lower()
  local provider = Answerer(column)
  if provider and provider ~= ExpressionProvider() then
    return provider, column
  end
end

-- What a price string (one column's name, or a whole formula) gives for an item, in copper, or nil: a column another
-- provider answers comes from that provider's row, anything else from the provider that works out strings
---@param text string
---@param itemString string
---@return number|nil
function Sources.Value(text, itemString)
  local owner, column = ColumnOwner(text)
  if owner then
    local value = SafeRead(owner, itemString)(column)
    return type(value) == "number" and value or nil
  end

  local provider = ExpressionProvider()
  if not provider then
    return nil
  end

  local value = Ask(provider, "working out a price", provider.spec.expression, text, itemString)
  return type(value) == "number" and value or nil
end

-- Whether a price string can be worked out: true, or false + why (a column another provider answers is).
-- stringsOnly = only what the provider that works out strings takes (a string to be written into it, like the Flag
-- Editor's sources)
---@param text string
---@param stringsOnly boolean|nil
---@return boolean valid, string|nil why
function Sources.IsValid(text, stringsOnly)
  if not stringsOnly and ColumnOwner(text) then
    return true
  end

  local provider = ExpressionProvider()
  if not provider then
    return false, "No price source is loaded."
  end

  if not provider.spec.valid then
    return true
  end

  local valid, why = Ask(provider, "checking a price", provider.spec.valid, text)
  return valid and true or false, why
end

-- Every column the providers offer to pick from: { { key, label, provider }, ... }, each key once (the first
-- provider's), in sign-up order. stringsOnly = only the columns of the provider that works out strings
---@param stringsOnly boolean|nil
---@return { key: string, label: string|nil, provider: string }[]
function Sources.List(stringsOnly)
  local list, seen = {}, {}
  local stringWorker = stringsOnly and ExpressionProvider()
  for _, provider in ipairs(stringsOnly and { stringWorker } or OnProviders()) do
    local own = provider.spec.list and Ask(provider, "listing its prices", provider.spec.list)
    for _, entry in ipairs(type(own) == "table" and own or {}) do
      if type(entry.key) == "string" and not seen[entry.key] then
        seen[entry.key] = true
        list[#list + 1] = { key = entry.key, label = entry.label, provider = provider.id }
      end
    end
  end

  return list
end

-- The ids of the providers that are on, in sign-up order
---@return string[]
function Sources.Providers()
  local ids = {}
  for i, provider in ipairs(OnProviders()) do ids[i] = provider.id end
  return ids
end
