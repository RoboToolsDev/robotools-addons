--[[
  TSM: every TSM_API call and every touch of TradeSkillMasterDB is in this file and Core/Engine/TSM/.
  What they hand out can be TSM's own table (like from TSM.GetDB, TSM.GetGlobal and TSM.GetProfileTable). Code outside
  only reads it, and changes it through a function in here.
]]

local _, ns = ...
local Core = ns.Core

local TSM = {}
Core.TSM = TSM

-- The TSM version this was tested with. Every "TSM changed" message names it, so a bug report shows if TSM moved on
TSM.BUILT_FOR = "4.15"

--[[
  TSM's saved data (TradeSkillMasterDB), for what TSM_API has no call for. When a TSM update moves a key, change it here
  and in RT Setup's own lists of TSM settings (RTSetup.lua and Data.lua). For a setup part, first give the old key its
  own entry in KEY_MAPS (TSM/Setup.lua), or older backups won't restore. In full they are "g@ @<key>" (account),
  "p@<profile>@<key>", "f@<faction - realm>@<key>" and "s@..." (a character).
]]
TSM.KEYS = {
  customSources = "userData@customPriceSources", -- global: { [name] = price string }
  customFormats = "userData@customPriceSourceFormat", -- global: { [name] = "gold" / "number" / "pct" }
  customTooltips = "tooltipOptions@customPriceTooltips", -- global: { [name] = true when TSM's tooltip shows it }
  ungroupedMode = "userData@ungroupedItemMode", -- global: how new items are grouped ("specific" / "base" ...)
  groups = "userData@groups", -- profile: { [group path] = its operations }
  groupItems = "userData@items", -- profile: { [item string] = group path }
  operations = "userData@operations", -- profile: { [module] = { [name] = operation } }
  sharedOperations = "userData@sharedOperations", -- global: the same, when operations are stored globally
  globalOperations = "coreOptions@globalOperations", -- global: true when operations are stored globally
  gatheringSources = "gatheringOptions@sources", -- profile: the gathering source order
  crafts = "internalData@crafts", -- realm + faction: { ["c:<spell>"] = a learned recipe }
  craftPriceMethod = "craftingOptions@defaultCraftPriceMethod", -- global: the price string a crafted item is worth
  matPriceMethod = "craftingOptions@defaultMatCostMethod", -- global: ...a crafting material, unless it has its own
  destroyPriceMethod = "coreOptions@destroyValueSource", -- global: ...a mat an item breaks down into
  tooltipsEnabled = "tooltipOptions@enabled", -- global: false when TSM adds nothing to tooltips
  moduleTooltips = "tooltipOptions@moduleTooltips", -- global: { [TSM module] = { [tooltip line] = shown } }
  destroyTooltip = "tooltipOptions@destroyTooltipFormat", -- global: "none" / "simple" / "full"
  destroyFilter = "destroyingOptions@deAbovePrice", -- global: the Destroying window lists gear worth this or more
  theme = "appearanceOptions@activeThemeKey", -- global: the theme's key ("default", "custom" ...)
  customTheme = "appearanceOptions@customThemeRamps", -- global: the Custom theme's ramps
  money = "internalData@money", -- per character: "s@<name> - <realm + faction>@<key>"
  -- top level: name lists. sync = "Name - Faction - Realm", char = "Name - Realm" (this account's), profile = "Name"
  scopeKeys = "_scopeKeys",
  syncOwner = "_syncOwner", -- top level: { ["Name - Faction - Realm"] = account key }
  version = "_version", -- top level: the layout's number (TSM.GetDBVersion)
}

-- Why something that needs TSM's saved data wasn't done
TSM.WHY_NO_TSM = "TradeSkillMaster isn't loaded."
TSM.WHY_NO_PROFILE = "TSM didn't say which profile is active."
-- Why a group change was refused. Checked when the player asks (Moves.lua) and again at the write (Groups.lua)
TSM.WHY_NO_GROUP_NAME = "A group needs a name."
TSM.WHY_INSIDE_ITSELF = "A group can't go inside itself."

-- The gathering order TSM 4.15 gives a new profile
local STOCK_GATHERING = { "vendor", "guildBank", "alt", "altGuildBank", "craftProfit", "auction", "craftNoProfit" }

--[[
  GetCustomPriceValue gives whole copper only and drops a 0, so a sale rate of 0.123 or a vendor price of 0 comes back
  as nothing. Asking for name*1000+1 and undoing it keeps the 0 and three decimals.
]]
local PRICE_SCALE = 1000

local PRICE_STRING_DEPTH = 6 -- how deep a saved table is looked into (an operation is two levels under its key)
-- These hold operation names and group paths. A group named like a price source doesn't count as reading it
local GROUP_KEY_ENDINGS = { "@" .. TSM.KEYS.groups, "@" .. TSM.KEYS.groupItems }

local CHARACTER_PREFIX = "s@" -- TSM's per-character keys start with it: "s@<name> - <realm + faction>@<key>"
local RECIPE_PREFIX = "r:" -- how TSM's recipe strings start. Some crafts have more after the ID

--- Calling TSM_API

-- The TSM_API functions that failed this session, so each one is logged once
local reportedCalls = {}

--- Log a failed TSM_API call, the first time this session
local function ReportError(name, message)
  if reportedCalls[name] then
    return
  end
  reportedCalls[name] = true
  Core.Errors.RecordError("TradeSkillMaster", "calling TSM_API." .. name, message, nil, true)
end

local function GetMissingMessage(name)
  return (
    "TSM_API.%s is missing: TradeSkillMaster isn't loaded, or an update changed its API "
    .. "(this was built for TSM %s)."
  ):format(name, TSM.BUILT_FOR)
end

--- Call TSM_API[name](...) in a pcall: TSM can be mid-load or change its API. Gives true + results, or false + why
local function Call(name, ...)
  local callback = TSM_API and TSM_API[name]
  if not callback then
    local reason = GetMissingMessage(name)
    ReportError(name, reason)
    return false, reason
  end

  local results = { pcall(callback, ...) }
  if not results[1] then
    ReportError(name, ("TSM_API.%s raised an error: %s"):format(name, tostring(results[2])))
  end

  return unpack(results, 1, table.maxn(results))
end

-- What the files of Core/Engine/TSM/ share. Groups.lua and Moves.lua add to it
TSM.parts = { Call = Call }

--- Get the installed TSM's version ("v4.15.10"), or "?"
---@return string
function TSM.GetVersion()
  return Core.GetMeta("Version", "TradeSkillMaster") or "?"
end

--- Items and prices

--- Get TSM's item string for a link, or "i:<id>" if TSM can't make one
---@param link string an item link
---@return string|nil itemString
function TSM.GetItemString(link)
  local ok, itemString = Call("ToItemString", link)
  if ok and itemString then
    return itemString
  end

  -- GetLinkItemID on purpose, so an item string or a pet's link gives nothing. Core.Item loads after this file
  return Core.Item.GetKey(Core.Item.GetLinkItemID(link))
end

--- Get an item's name as TSM knows it
---@param itemString string
---@return string|nil
function TSM.GetItemName(itemString)
  local ok, name = Call("GetItemName", itemString)
  return ok and name or nil
end

--- Get what a price string gives for an item, in copper, or nil
---@param source string
---@param itemString string
---@return number|nil
function TSM.GetPriceValue(source, itemString)
  local ok, value = Call("GetCustomPriceValue", source, itemString)
  return ok and type(value) == "number" and value or nil
end

local scaledText = {} -- name -> "name*1000+1"

--- Make read(name) for one item's price sources: what TSM holds, 0 too, or nil. Each name is asked of TSM once
---@param itemString string
---@return fun(name: string): number|nil read
function TSM.CreatePriceReader(itemString)
  local values = {}
  return function(name)
    local knownValue = values[name]
    if knownValue ~= nil then
      return knownValue or nil
    end

    -- From the game: TSM keeps a missing stack size till a reload, so an essence's destroy value shuts its post gate
    if name == "maxstack" then
      local gameItem = Core.Item.GetInfo(itemString)
      values[name] = gameItem and gameItem.stackSize or false
      return values[name] or nil
    end

    local text = scaledText[name]
    if not text then
      text = name .. "*" .. PRICE_SCALE .. "+1"
      scaledText[name] = text
    end

    local value = TSM.GetPriceValue(text, itemString)
    value = value and (value - 1) / PRICE_SCALE
    values[name] = value or false
    return value
  end
end

--- Check a price string with TSM. False comes with TSM's error
---@param source string
---@return boolean valid, string|nil reason
function TSM.IsPriceValid(source)
  local ok, isValid, reason = Call("IsCustomPriceValid", source)
  if not ok then
    return false, tostring(isValid)
  end
  return isValid, reason
end

--- List TSM's built-in price sources
---@return { key: string, label: string|nil }[]
function TSM.GetPriceSources()
  local ok, keys = Call("GetPriceSourceKeys", {})
  if not ok or type(keys) ~= "table" then
    return {}
  end

  local list = {}
  for _, key in ipairs(keys) do
    if type(key) == "string" then
      local okLabel, label = Call("GetPriceSourceDescription", key)
      list[#list + 1] = { key = key, label = okLabel and type(label) == "string" and label or nil }
    end
  end

  return list
end

--- Profiles

local readProfile -- the profile TSM.ReadInProfile reads instead of the active one

--- Get the profile TSM.ReadInProfile reads right now, or nil outside of it
---@return string|nil
function TSM.parts.GetReadProfile()
  return readProfile
end

--- Get the active TSM profile's name. Not through Call: this is asked all the time, and no answer isn't an error
---@return string|nil
function TSM.GetProfile()
  if readProfile then
    return readProfile
  end

  if not (TSM_API and TSM_API.GetActiveProfile) then
    return nil
  end
  local ok, profile = pcall(TSM_API.GetActiveProfile)
  return ok and type(profile) == "string" and profile or nil
end

--[[
  Run read(...) as if TSM were on a profile, and give what it returns. For the waiting changes made in a profile the
  player left since. Only for reading saved groups: TSM itself still answers for its own.
]]
---@param profile string|nil
---@param read function
---@param ... any
---@return any
function TSM.ReadInProfile(profile, read, ...)
  if not profile or profile == TSM.GetProfile() then
    return read(...)
  end

  local profileBefore = readProfile
  readProfile = profile
  local ok, answer = pcall(read, ...)
  readProfile = profileBefore

  if not ok then
    error(answer, 0)
  end

  return answer
end

--- Get the name a profile has in the Suite's own saved tables: "" when none is given and TSM can't say
---@param profile string|nil
---@return string
function TSM.GetProfileName(profile)
  return profile or TSM.GetProfile() or ""
end

--- List every TSM profile's name on the account, a-z. An empty list means TSM can't say, not that there are none
---@return string[]
function TSM.GetProfiles()
  local ok, list = Call("GetProfiles", {})
  local names = {}
  if not ok or type(list) ~= "table" then
    return names
  end

  for _, name in ipairs(list) do
    if type(name) == "string" then
      names[#names + 1] = name
    end
  end

  return Core.SortNames(names)
end

--- Check whether TSM has a profile. The player can make, rename or delete one in TSM at any time
---@param name string|nil
---@return boolean
function TSM.HasProfile(name)
  if type(name) ~= "string" or name == "" then
    return false
  end

  if name == TSM.GetProfile() then
    return true
  end

  for _, listedProfile in ipairs(TSM.GetProfiles()) do
    if listedProfile == name then
      return true
    end
  end

  return false
end

--- Put this character on another TSM profile, live. It has to exist and not be the active one
---@param name string
---@return boolean ok, string|nil reason
function TSM.SetProfile(name)
  local ok, reason = Call("SetActiveProfile", name)
  if not ok then
    return false, tostring(reason)
  end
  return true
end

--- Saved data and its keys

--- Get TSM's saved-data table, or nil when TSM isn't loaded
---@return table|nil
function TSM.GetDB()
  return type(TradeSkillMasterDB) == "table" and TradeSkillMasterDB or nil
end

--- Get the version of TSM's saved-data layout. TSM raises it when it moves things
---@return number|nil
function TSM.GetDBVersion()
  local db = TSM.GetDB()
  return db and tonumber(db[TSM.KEYS.version]) or nil
end

--- Make the full key of an account-wide value
---@param key string
---@return string
function TSM.GetGlobalKey(key)
  return "g@ @" .. key
end

--- Make the full key of a profile's value, or nil when TSM doesn't say which profile is active
---@param key string
---@param profile string|nil
---@return string|nil
function TSM.GetProfileKey(key, profile)
  profile = profile or TSM.GetProfile()
  return profile and ("p@" .. profile .. "@" .. key) or nil
end

--- Get an account-wide value, by its TSM.KEYS name or as "namespace@key"
---@param name string
---@return any
function TSM.GetGlobal(name)
  local db = TSM.GetDB()
  return db and db[TSM.GetGlobalKey(TSM.KEYS[name] or name)]
end

--- Get what TSM keeps for this realm and faction, by its TSM.KEYS name
---@param name string
---@return any
function TSM.GetFactionValue(name)
  local db = TSM.GetDB()
  return db and db["f@" .. Core.GetRealmFaction() .. "@" .. TSM.KEYS[name]]
end

--- Check whether a gathering order is still TSM's own, so RT Setup may replace it. None saved is false: no key to write
---@param sources table|nil a profile's saved gathering order (TSM.KEYS.gatheringSources)
---@return boolean
function TSM.IsStockGathering(sources)
  if type(sources) ~= "table" or #sources ~= #STOCK_GATHERING then
    return false
  end

  for index, source in ipairs(STOCK_GATHERING) do
    if sources[index] ~= source then
      return false
    end
  end

  return true
end

--- Check whether TSM's Destroying filter is still TSM's own ("0c", lists everything), like TSM.IsStockGathering
---@return boolean
function TSM.IsStockDestroyFilter()
  return TSM.GetGlobal("destroyFilter") == "0c"
end

--- Custom sources

--- Get the player's custom sources, each with its format ("gold", "number" or "pct")
---@return table<string, string>
function TSM.GetCustomSources()
  local formatBySource = {}
  local sources = TSM.GetGlobal("customSources")
  if type(sources) ~= "table" then
    return formatBySource
  end

  local formats = TSM.GetGlobal("customFormats")
  if type(formats) ~= "table" then
    formats = {}
  end

  for name in pairs(sources) do
    if type(name) == "string" then
      formatBySource[name] = type(formats[name]) == "string" and formats[name] or "gold"
    end
  end

  return formatBySource
end

--- Get the player's custom sources, each with its price string
---@return table<string, string>
function TSM.GetCustomSourceStrings()
  local stringBySource = {}
  local sources = TSM.GetGlobal("customSources")
  if type(sources) ~= "table" then
    return stringBySource
  end

  for name, text in pairs(sources) do
    if type(name) == "string" and type(text) == "string" then
      stringBySource[name] = text
    end
  end

  return stringBySource
end

--- Put every text in a saved value on the list, from its tables too
local function CollectTexts(texts, value, depth)
  if type(value) == "string" then
    texts[#texts + 1] = value
  elseif type(value) == "table" and depth < PRICE_STRING_DEPTH then
    for _, innerValue in pairs(value) do
      CollectTexts(texts, innerValue, depth + 1)
    end
  end
end

--- Put the names TSM's tooltip shows on the list
local function CollectShownNames(texts, tooltips)
  for name, isShown in pairs(type(tooltips) == "table" and tooltips or {}) do
    if type(name) == "string" and isShown == true then
      texts[#texts + 1] = name
    end
  end
end

--- Check whether a saved key holds a profile's groups or group items
local function IsGroupKey(key)
  for _, ending in ipairs(GROUP_KEY_ENDINGS) do
    if key:sub(-#ending) == ending then
      return true
    end
  end

  return false
end

--[[
  List every text in TSM's saved data that can name a price source, all profiles included, but not the custom sources'
  own texts. RT Setup reads it before it takes out a source of its own, so nothing is left naming one that's gone.
  Empty when TSM isn't loaded.
  replacements: { [full key] = value }, read in place of what TSM holds there, for a write that's about to happen
]]
---@param replacements table<string, any>|nil
---@return string[]
function TSM.GetPriceStrings(replacements)
  local db, texts = TSM.GetDB(), {}
  if type(db) ~= "table" then
    return texts
  end

  replacements = replacements or {}
  local skip = { [TSM.GetGlobalKey(TSM.KEYS.customSources)] = true, [TSM.GetGlobalKey(TSM.KEYS.customFormats)] = true }
  local tooltipKey = TSM.GetGlobalKey(TSM.KEYS.customTooltips)

  local function CollectFromKey(key, value)
    if type(key) ~= "string" or skip[key] or IsGroupKey(key) then
      return
    end

    if key == tooltipKey then
      CollectShownNames(texts, value)
    elseif key:find("@userData@", 1, true) or key:find("Options@", 1, true) then
      CollectTexts(texts, value, 0)
    end
  end

  for key, value in pairs(db) do
    if replacements[key] == nil then
      CollectFromKey(key, value)
    end
  end

  for key, value in pairs(replacements) do CollectFromKey(key, value) end
  return texts
end

--- Characters

--- Get the "<name> - <realm + faction>" from a full saved key that ends in this key, or nil for any other
local function ReadCharacter(savedKey, key)
  if type(savedKey) ~= "string" or savedKey:sub(1, #CHARACTER_PREFIX) ~= CHARACTER_PREFIX then
    return nil
  end

  local suffix = "@" .. key
  if savedKey:sub(-#suffix) == suffix then
    return savedKey:sub(#CHARACTER_PREFIX + 1, -#suffix - 1)
  end
end

TSM.parts.ReadCharacter = ReadCharacter

--- List each character's gold on a realm and faction, as TSM saved it when they last played, richest first
---@param realmFaction string
---@return { name: string, copper: number }[]
function TSM.GetCharacterGold(realmFaction)
  local characters = {}
  local db = TSM.GetDB()
  if not db or type(realmFaction) ~= "string" then
    return characters
  end

  local realmSuffix = " - " .. realmFaction
  for key, copper in pairs(db) do
    local nameAndRealm = type(copper) == "number" and ReadCharacter(key, TSM.KEYS.money)
    if nameAndRealm and nameAndRealm:sub(-#realmSuffix) == realmSuffix then
      characters[#characters + 1] = { name = nameAndRealm:sub(1, -#realmSuffix - 1), copper = copper }
    end
  end

  table.sort(characters, function(a, b)
    if a.copper ~= b.copper then
      return a.copper > b.copper
    end
    return a.name < b.name
  end)

  return characters
end

--[[
  Get every character TSM knows on a realm and faction, linked accounts' too: { ["lowercase name"] = "Name" }.
  Nil when TSM's data isn't there, so nobody can say whose a character is. One TSM never saw log in isn't in it.
]]
---@param realmFaction string
---@return table<string, string>|nil
function TSM.GetCharacters(realmFaction)
  local db = TSM.GetDB()
  if not db or type(realmFaction) ~= "string" then
    return nil
  end

  local characters, hasData = {}, false
  local suffix = " - " .. realmFaction

  --- Add a character on this realm and faction, from "Char Name - Horde - Roleplay PvP"
  local function Add(nameAndRealm)
    if type(nameAndRealm) == "string" and nameAndRealm:sub(-#suffix) == suffix then
      local name = nameAndRealm:sub(1, -#suffix - 1)
      characters[name:lower()] = name
    end
  end

  local scopes = db[TSM.KEYS.scopeKeys]
  if type(scopes) == "table" and type(scopes.sync) == "table" then
    hasData = true
    for _, nameAndRealm in ipairs(scopes.sync) do Add(nameAndRealm) end
  end

  local owners = db[TSM.KEYS.syncOwner]
  if type(owners) == "table" then
    hasData = true
    for nameAndRealm in pairs(owners) do Add(nameAndRealm) end
  end

  for key in pairs(db) do
    -- TSM saves the gold of every character it has seen
    local nameAndRealm = ReadCharacter(key, TSM.KEYS.money)
    if nameAndRealm then
      hasData = true
      Add(nameAndRealm)
    end
  end

  return hasData and characters or nil
end

--- List the names of every character TSM knows on a realm and faction, a-z
---@param realmFaction string
---@return string[]
function TSM.GetCharacterNames(realmFaction)
  local names = {}
  for _, name in pairs(TSM.GetCharacters(realmFaction) or {}) do
    names[#names + 1] = name
  end
  return Core.SortNames(names)
end

--- List the characters TSM saw log in on this account, on every realm, a-z. Nil when TSM's data isn't there
---@return string[]|nil
function TSM.GetOwnCharacterNames()
  local db = TSM.GetDB()
  local scopes = db and db[TSM.KEYS.scopeKeys]
  if type(scopes) ~= "table" or type(scopes.char) ~= "table" then
    return nil
  end

  -- Each is "Name - Realm". The same name twice is on two realms
  local names, seenNames = {}, {}
  for _, nameAndRealm in ipairs(scopes.char) do
    local name = type(nameAndRealm) == "string" and nameAndRealm:match("^(.-) %- ")
    if name and not seenNames[name] then
      seenNames[name] = true
      names[#names + 1] = name
    end
  end

  return Core.SortNames(names)
end

--- The crafting queue

--- Get the spell ID in a recipe string, or nil when it isn't one
---@param recipe any
---@return number|nil
function TSM.GetRecipeSpellID(recipe)
  return type(recipe) == "string" and tonumber(recipe:match("^" .. RECIPE_PREFIX .. "(%d+)")) or nil
end

--- Make the recipe string for a plain craft of a spell
---@param spellID number
---@return string
function TSM.BuildRecipeString(spellID)
  return RECIPE_PREFIX .. spellID
end

--- Add TSM's queued crafts to a list. Can raise, so it's called in a pcall
local function ReadQueue(list)
  for _, recipeString, itemString, quantity in TSM_API.CraftingQueueIterator() do
    local isRecipe = TSM.GetRecipeSpellID(recipeString) ~= nil
    if isRecipe and type(quantity) == "number" and quantity > 0 then
      local item = type(itemString) == "string" and itemString or nil
      list[#list + 1] = { recipe = recipeString, item = item, quantity = quantity }
    end
  end
end

--- List the crafts in TSM's queue
---@return { recipe: string, item: string|nil, quantity: number }[]
function TSM.GetQueue()
  local list = {}
  if not (TSM_API and TSM_API.CraftingQueueIterator) then
    ReportError("CraftingQueueIterator", GetMissingMessage("CraftingQueueIterator"))
    return {}
  end

  local ok, reason = pcall(ReadQueue, list)
  if not ok then
    ReportError("CraftingQueueIterator", "Reading TSM's crafting queue failed: " .. tostring(reason))
    return {}
  end

  return list
end

--- Get the mats for one craft, or nil if TSM failed
---@param recipe string a recipe string from TSM.GetQueue ("r:123")
---@return table<string, number>|nil
function TSM.GetQueueMats(recipe)
  local mats = {}
  if not Call("GetCraftingQueueItemMaterials", recipe, mats) then
    return nil
  end
  return mats
end

--- TSM's windows

--- Check whether one of TSM's windows is open
---@param tsmWindow string TSM's name for it ("MAILING", "CRAFTING")
---@return boolean
function TSM.IsUIVisible(tsmWindow)
  local ok, isVisible = Call("IsUIVisible", tsmWindow)
  return ok and isVisible or false
end

--- Have TSM call callback(shown, frame) when one of its windows opens or closes. The frame is nil on a close
---@param tsmWindow string TSM's name for the window ("CRAFTING")
---@param name string a name for this callback
---@param callback fun(shown: boolean, frame: Frame|nil)
---@return boolean ok, string|nil reason
function TSM.RegisterUICallback(tsmWindow, name, callback)
  return Call("RegisterUICallback", tsmWindow, name, callback)
end
