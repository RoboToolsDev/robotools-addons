--[[
  Where prices come from. Every source of prices (TSM today, maybe another addon or our own scans later) signs up here
  as a provider, and every price the Suite reads comes through here. No caller names a provider: modules ask
  Core.Prices. A column is one price a provider has, by its name (dbmarket). When two providers have the same column,
  Core.Sync says which one answers.
]]

local _, ns = ...
local Core = ns.Core

local Sources = {}
Core.Sources = Sources

local KIND = "prices" -- what a provider is asked for, in Core.Sync's words
local FAILS_BEFORE_OFF = 3 -- a provider with this many errors is off until the next login

local providers = {} -- in sign-up order: { id, spec, failCount, isOff }
local providersByID = {}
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
  spec.hasColumn: callback(column) -> boolean. Left out = it has every column
  spec.calculateText: callback(text, itemString) -> number or nil, a whole price string. Left out = it can't
  spec.checkText: callback(text) -> boolean, why. Whether it can work a string out
  spec.listColumns: callback() -> { { key, label } }, its own columns to pick from
  spec.priority: signs it up in Core.Sync for prices. Left out when it's there already
]]
---@param id string
---@param spec table
function Sources.AddProvider(id, spec)
  local provider = providersByID[id]
  if provider then
    provider.spec, provider.failCount, provider.isOff = spec, 0, false
  else
    provider = { id = id, spec = spec, failCount = 0, isOff = false }
    providers[#providers + 1] = provider
    providersByID[id] = provider
  end

  if spec.priority then
    Core.Sync.RegisterSource(id, { priority = spec.priority, kinds = { KIND } })
  end

  RepickProviders()
end

--- List the providers that are on, in sign-up order
local function ListActiveProviders()
  local list = {}
  for _, provider in ipairs(providers) do
    if not provider.isOff then
      list[#list + 1] = provider
    end
  end

  return list
end

--- Count a provider's error. Only its first goes into the error log, and after a few it's off for the session
local function CountFailure(provider, context, message)
  provider.failCount = provider.failCount + 1
  if provider.failCount == 1 then
    Core.Errors.RecordError(provider.spec.label or provider.id, context, message, nil, true)
  end

  if provider.failCount >= FAILS_BEFORE_OFF and not provider.isOff then
    provider.isOff = true
    RepickProviders()
  end
end

--- Call a provider's function, or get nothing when it raised an error
local function AskProvider(provider, context, callback, ...)
  local results = { pcall(callback, ...) }
  local ok, message = results[1], results[2]
  if not ok then
    CountFailure(provider, context, message)
    return
  end

  return unpack(results, 2, table.maxn(results))
end

--- Get the one of these providers Sync says wins, or the first when Sync knows none of them
local function PickWinningProvider(candidates)
  if #candidates < 2 then
    return candidates[1]
  end

  local ids = {}
  for index, provider in ipairs(candidates) do ids[index] = provider.id end
  local id = Core.Sync.PickWinner(KIND, ids)
  return id and providersByID[id] or candidates[1]
end

--- Get the provider that answers a column. Only a yes is kept: TSM can still be loading, or get a new custom source
local function FindColumnProvider(column)
  local knownProvider = pickedProviders[column]
  if knownProvider then
    return knownProvider
  end

  local candidates = {}
  for _, provider in ipairs(ListActiveProviders()) do
    local hasColumn = provider.spec.hasColumn
    if not hasColumn or AskProvider(provider, "checking which prices it has", hasColumn, column) then
      candidates[#candidates + 1] = provider
    end
  end

  local provider = PickWinningProvider(candidates)
  pickedProviders[column] = provider
  return provider
end

local function ReadNothing()
  return nil
end

--- Get a read function for one provider's prices of an item, its errors caught
local function CreateSafeReader(provider, itemString)
  local read = AskProvider(provider, "reading an item's prices", provider.spec.read, itemString)
  if type(read) ~= "function" then
    return ReadNothing
  end

  return function(column)
    if provider.isOff then
      return nil
    end
    return AskProvider(provider, "reading an item's prices", read, column)
  end
end

--- Get a read function for one item: read(column) -> the price, 0 included, or nil. providerID = only that provider's
---@param itemString string
---@param providerID string|nil
---@return fun(column: string): number|nil read
function Sources.CreateReader(itemString, providerID)
  if providerID then
    local provider = providersByID[providerID]
    if not provider or provider.isOff then
      return ReadNothing
    end

    return CreateSafeReader(provider, itemString)
  end

  local activeProviders = ListActiveProviders()
  if #activeProviders == 1 then
    return CreateSafeReader(activeProviders[1], itemString)
  end

  local readers = {} -- provider -> its read function for this item
  return function(column)
    local provider = FindColumnProvider(column)
    if not provider then
      return nil
    end

    local read = readers[provider]
    if not read then
      read = CreateSafeReader(provider, itemString)
      readers[provider] = read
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
  for _, provider in ipairs(ListActiveProviders()) do
    if provider.spec.calculateText then
      candidates[#candidates + 1] = provider
    end
  end

  expressionProvider = PickWinningProvider(candidates) or false
  return expressionProvider or nil
end

--- Get the provider of a string that is just a column's name, and the name. nil when it's FindExpressionProvider's own
local function FindColumnOwner(text)
  if type(text) ~= "string" or #ListActiveProviders() < 2 then
    return nil
  end

  local column = text:match("^%s*(%a[%w]*)%s*$")
  if not column then
    return nil
  end

  column = column:lower()
  local provider = FindColumnProvider(column)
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

  local value = AskProvider(provider, "working out a price", provider.spec.calculateText, text, itemString)
  return type(value) == "number" and value or nil
end

--- Check whether a price string can be worked out. isForTSM = it goes to the provider that works out strings
---@param text string
---@param isForTSM boolean|nil
---@return boolean valid, string|nil reason
function Sources.IsValid(text, isForTSM)
  if not isForTSM and FindColumnOwner(text) then
    return true
  end

  local provider = FindExpressionProvider()
  if not provider then
    return false, "No price source is loaded."
  end

  if not provider.spec.checkText then
    return true
  end

  local valid, reason = AskProvider(provider, "checking a price", provider.spec.checkText, text)
  return valid and true or false, reason
end

--- Add one provider's own sources to the list, skipping keys that are on it
local function AddProviderColumns(list, seenKeys, provider)
  local ownSources = provider.spec.listColumns
    and AskProvider(provider, "listing its prices", provider.spec.listColumns)
  for _, entry in ipairs(type(ownSources) == "table" and ownSources or {}) do
    if type(entry.key) == "string" and not seenKeys[entry.key] then
      seenKeys[entry.key] = true
      list[#list + 1] = { key = entry.key, label = entry.label, provider = provider.id }
    end
  end
end

--- List the columns to pick from, each key once. isForTSM = only those of the provider that works out strings
---@param isForTSM boolean|nil
---@return { key: string, label: string|nil, provider: string }[]
function Sources.GetColumns(isForTSM)
  local askedProviders
  if isForTSM then
    askedProviders = { FindExpressionProvider() } -- empty when none can
  else
    askedProviders = ListActiveProviders()
  end

  local list, seenKeys = {}, {}
  for _, provider in ipairs(askedProviders) do
    AddProviderColumns(list, seenKeys, provider)
  end
  return list
end

--- List the ids of the providers that are on, in sign-up order
---@return string[]
function Sources.GetProviders()
  local ids = {}
  for index, provider in ipairs(ListActiveProviders()) do
    ids[index] = provider.id
  end
  return ids
end
