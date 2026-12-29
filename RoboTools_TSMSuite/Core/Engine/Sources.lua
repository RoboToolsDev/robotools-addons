--[[
  Where prices come from. Every source of prices (TSM today, maybe another addon or our own scans later) signs up here
  as a provider, and every price the Suite reads comes through here. No caller names a provider: modules ask
  Core.Prices. When two providers have the same column, Core.Sync says which one answers.
]]

local _, ns = ...
local Core = ns.Core

local Sources = {}
Core.Sources = Sources

local KIND = "prices" -- what a provider is asked for, in Core.Sync's words
local FAILS_BEFORE_OFF = 3 -- a provider with this many errors is off until the next login

local providers = {} -- in sign-up order: { id, spec, fails, off }
local byID = {}
local pickedProviders = {} -- column -> the provider that answers it, until one signs up or goes off
local expressionProvider -- the one that works out whole price strings. false = none can

--- Forget which provider answers what, after one signed up or went off
local function RepickProviders()
  pickedProviders, expressionProvider = {}, nil
end

--[[
  Sign up a provider. The same id again replaces it
  spec.label: its name in an error line
  spec.read: callback(itemString) -> callback(column) -> number or nil, one item's prices
  spec.has: callback(column) -> boolean. Left out = it has every column
  spec.expression: callback(text, itemString) -> number or nil, a whole price string. Left out = it can't
  spec.valid: callback(text) -> boolean, why. Whether it can work a string out
  spec.list: callback() -> { { key, label } }, its own columns to pick from
  spec.priority: signs it up in Core.Sync for prices. Left out when it's there already
]]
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

  RepickProviders()
end

--- List the providers that are on, in sign-up order
local function OnProviders()
  local list = {}
  for _, provider in ipairs(providers) do
    if not provider.off then
      list[#list + 1] = provider
    end
  end

  return list
end

--- Count a provider's error. Only its first goes into the error log, and after a few it's off for the session
local function CountFailure(provider, context, message)
  provider.fails = provider.fails + 1
  if provider.fails == 1 then
    Core.Errors.RecordError(provider.spec.label or provider.id, context, message, nil, true)
  end

  if provider.fails >= FAILS_BEFORE_OFF and not provider.off then
    provider.off = true
    RepickProviders()
  end
end

--- Call a provider's function, or get nothing when it raised an error
local function Ask(provider, context, callback, ...)
  local results = { pcall(callback, ...) }
  if not results[1] then
    CountFailure(provider, context, results[2])
    return
  end

  return unpack(results, 2, table.maxn(results))
end

--- Get the one of these providers Sync says wins, or the first when Sync knows none of them
local function PickWinner(candidates)
  if #candidates < 2 then
    return candidates[1]
  end

  local ids = {}
  for i, provider in ipairs(candidates) do ids[i] = provider.id end
  local id = Core.Sync.PickWinner(KIND, ids)
  return id and byID[id] or candidates[1]
end

--- Get the provider that answers a column. Only a yes is kept: TSM can still be loading, or get a new custom source
local function FindAnswerer(column)
  local knownProvider = pickedProviders[column]
  if knownProvider then
    return knownProvider
  end

  local candidates = {}
  for _, provider in ipairs(OnProviders()) do
    local has = provider.spec.has
    if not has or Ask(provider, "checking which prices it has", has, column) then
      candidates[#candidates + 1] = provider
    end
  end

  local provider = PickWinner(candidates)
  pickedProviders[column] = provider
  return provider
end

--- Get a read function for one provider's prices of an item, its errors caught
local function CreateSafeReader(provider, itemString)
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

--- Get a read function for one item: read(column) -> the price, 0 included, or nil. providerID = only that provider's
---@param itemString string
---@param providerID string|nil
---@return fun(column: string): number|nil read
function Sources.CreateReader(itemString, providerID)
  if providerID then
    local provider = byID[providerID]
    if not provider or provider.off then
      return function() return nil end
    end

    return CreateSafeReader(provider, itemString)
  end

  local on = OnProviders()
  if #on == 1 then
    return CreateSafeReader(on[1], itemString)
  end

  local rows = {} -- provider -> its read function for this item
  return function(column)
    local provider = FindAnswerer(column)
    if not provider then
      return nil
    end

    local read = rows[provider]
    if not read then
      read = CreateSafeReader(provider, itemString)
      rows[provider] = read
    end

    return read(column)
  end
end

--- Get the provider that works out whole price strings
local function FindExpressionProvider()
  if expressionProvider ~= nil then
    return expressionProvider or nil
  end

  local candidates = {}
  for _, provider in ipairs(OnProviders()) do
    if provider.spec.expression then
      candidates[#candidates + 1] = provider
    end
  end

  expressionProvider = PickWinner(candidates) or false
  return expressionProvider or nil
end

--- Get the provider of a string that is just a column's name, and the name. nil when it's FindExpressionProvider's own
local function FindColumnOwner(text)
  if type(text) ~= "string" or #OnProviders() < 2 then
    return nil
  end

  local column = text:match("^%s*(%a[%w]*)%s*$")
  if not column then
    return nil
  end

  column = column:lower()
  local provider = FindAnswerer(column)
  if provider and provider ~= FindExpressionProvider() then
    return provider, column
  end
end

--- Work out what a price string gives for an item: one column's name, or a whole formula
---@param text string
---@param itemString string
---@return number|nil
function Sources.CalculateValue(text, itemString)
  local owner, column = FindColumnOwner(text)
  if owner then
    local value = CreateSafeReader(owner, itemString)(column)
    return type(value) == "number" and value or nil
  end

  local provider = FindExpressionProvider()
  if not provider then
    return nil
  end

  local value = Ask(provider, "working out a price", provider.spec.expression, text, itemString)
  return type(value) == "number" and value or nil
end

--- Check whether a price string can be worked out. stringsOnly = it goes to the provider that works out strings
---@param text string
---@param stringsOnly boolean|nil
---@return boolean valid, string|nil reason
function Sources.IsValid(text, stringsOnly)
  if not stringsOnly and FindColumnOwner(text) then
    return true
  end

  local provider = FindExpressionProvider()
  if not provider then
    return false, "No price source is loaded."
  end

  if not provider.spec.valid then
    return true
  end

  local valid, reason = Ask(provider, "checking a price", provider.spec.valid, text)
  return valid and true or false, reason
end

--- List the columns to pick from, each key once. stringsOnly = only those of the provider that works out strings
---@param stringsOnly boolean|nil
---@return { key: string, label: string|nil, provider: string }[]
function Sources.GetColumns(stringsOnly)
  local list, seenKeys = {}, {}
  local stringWorker = stringsOnly and FindExpressionProvider()
  for _, provider in ipairs(stringsOnly and { stringWorker } or OnProviders()) do
    local ownSources = provider.spec.list and Ask(provider, "listing its prices", provider.spec.list)
    for _, entry in ipairs(type(ownSources) == "table" and ownSources or {}) do
      if type(entry.key) == "string" and not seenKeys[entry.key] then
        seenKeys[entry.key] = true
        list[#list + 1] = { key = entry.key, label = entry.label, provider = provider.id }
      end
    end
  end

  return list
end

--- List the ids of the providers that are on, in sign-up order
---@return string[]
function Sources.GetProviders()
  local ids = {}
  for i, provider in ipairs(OnProviders()) do ids[i] = provider.id end
  return ids
end
