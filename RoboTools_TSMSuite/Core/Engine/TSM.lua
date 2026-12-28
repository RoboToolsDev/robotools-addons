-- RoboToolsCore, back end: TSM. Every TSM_API call is in this file and the files of Core/Engine/TSM/ (the saved-data
-- writes, the groups, the waiting moves, operations, inventory, the Crafting window's frames), and no code outside
-- them names TSM_API or TradeSkillMasterDB. What these files hand out (TSM.DB, TSM.ProfileTable) is TSM's own
-- table: code outside only reads it, and changes it through a function of theirs (Core/Engine/TSM/SavedData.lua for
-- everything that isn't a group change). (The game's own item, bag, money and chat helpers: Core/Engine/Item.lua.)

local _, ns = ...
local Core = ns.Core

-- ============================================================================
-- TSM (every call pcall-wrapped: TSM can be mid-load or change its API)
-- ============================================================================

local TSM = {}
Core.TSM = TSM

-- The TSM version this was built and tested against. Every "TSM changed under us" message names it, so a
-- bug report shows right away whether a TSM update is the cause.
TSM.BUILT_FOR = "4.15"

-- Each TSM_API function that's missing or throws is logged once per session (no chat line: the
-- callers fall back quietly), so a TSM update that changes its API shows up clearly in the error log.
local reported = {}

local function Report(name, message)
  if reported[name] then return end
  reported[name] = true
  Core.Errors.Record("TradeSkillMaster", "calling TSM_API." .. name, message, nil, true)
end

local function MissingMessage(name)
  return ("TSM_API.%s is missing: TradeSkillMaster isn't loaded, or an update changed its API "
    .. "(this was built for TSM %s)."):format(name, TSM.BUILT_FOR)
end

-- Calls TSM_API[name](...) safely. Returns true + its results, or false + why it failed.
local function Call(name, ...)
  local fn = TSM_API and TSM_API[name]
  if not fn then
    local why = MissingMessage(name)
    Report(name, why)
    return false, why
  end
  local results = { pcall(fn, ...) }
  if not results[1] then
    Report(name, ("TSM_API.%s raised an error: %s"):format(name, tostring(results[2])))
  end
  return unpack(results, 1, table.maxn(results))
end
-- What the files of Core/Engine/TSM/ share with each other (each takes what it needs at its top; more is added
-- below and by Groups.lua and Moves.lua)
TSM.parts = { Call = Call }

-- TSM's item string for a link, or "i:<id>" if TSM can't make one
---@param link string an item link
---@return string|nil itemString
function TSM.ItemString(link)
  local ok, itemString = Call("ToItemString", link)
  if ok and itemString then return itemString end
  -- TSM couldn't: the link's own item, by its ID. Only a link answers here (an item string or a pet's link gives
  -- nothing, as it always has). Core.Item is asked for when called: Core/Engine/Item.lua loads after this file.
  return Core.Item.Key(Core.Item.LinkItemID(link))
end

-- What a price source (or any custom price string) gives for an item, in copper, or nil
---@param source string
---@param itemString string
---@return number|nil
function TSM.PriceValue(source, itemString)
  local ok, value = Call("GetCustomPriceValue", source, itemString)
  return ok and type(value) == "number" and value or nil
end

-- TSM's own price sources as it holds them, for the Suite's math (Core/Engine/Prices.lua). GetCustomPriceValue returns
-- whole copper only and drops a 0: a region sale rate of 0.123 would come back as nothing, and so would a vendor price
-- of 0. So each source is asked for as `name*1000+1` and taken back: a 0 comes back as 1, the two region numbers TSM
-- keeps in thousandths come back whole (and then as the very number TSM holds), a crafting cost keeps three decimals.
local PRICE_SCALE = 1000
local scaledText = {} -- name -> "name*1000+1"

-- A read of TSM's own price sources for one item: read(name) -> what TSM holds (a 0 included), nil when it has
-- nothing. Each name is asked of TSM once per read function. The stack size is the game's own answer instead: TSM keeps
-- a missing one until a reload, so asking before it has loaded an essence would leave its post gate shut.
---@param itemString string
---@return fun(name: string): number|nil read
function TSM.PriceInputs(itemString)
  local values = {}
  return function(name)
    local known = values[name]
    if known ~= nil then return known or nil end
    if name == "maxstack" then
      local info = Core.Item.Info(itemString)
      values[name] = info and info.stackSize or false
      return values[name] or nil
    end
    local text = scaledText[name]
    if not text then
      text = name .. "*" .. PRICE_SCALE .. "+1"
      scaledText[name] = text
    end
    local value = TSM.PriceValue(text, itemString)
    value = value and (value - 1) / PRICE_SCALE
    values[name] = value or false
    return value
  end
end

-- true, or false + TSM's error message
---@param source string
---@return boolean valid, string|nil err
function TSM.IsPriceValid(source)
  local ok, valid, err = Call("IsCustomPriceValid", source)
  if not ok then return false, tostring(valid) end
  return valid, err
end

-- TSM's built-in price sources: { { key = "dbmarket", label = "AuctionDB - Market Value" }, ... }
---@return { key: string, label: string|nil }[]
function TSM.PriceSources()
  local ok, keys = Call("GetPriceSourceKeys", {})
  if not ok or type(keys) ~= "table" then return {} end
  local list = {}
  for _, key in ipairs(keys) do
    if type(key) == "string" then
      local okLabel, label = Call("GetPriceSourceDescription", key)
      list[#list + 1] = { key = key, label = okLabel and type(label) == "string" and label or nil }
    end
  end
  return list
end

-- ============================================================================
-- TSM's saved data (TradeSkillMasterDB). Where TSM_API has no call for something, it's read here. The writes are
-- in Core/Engine/TSM/SavedData.lua; a group change is written by Groups.lua, Operations.lua and the waiting moves
-- (Moves.lua, MovesWrite.lua). Every key lives in TSM.KEYS, so a TSM update that moves one is one edit.
-- Keys are "g@ @<key>" for account-wide data and "p@<TSM profile>@<key>" for the active TSM profile's.
-- ============================================================================

TSM.KEYS = {
  customSources = "userData@customPriceSources",      -- global: { [name] = price string }
  customFormats = "userData@customPriceSourceFormat", -- global: { [name] = "gold" / "number" / "pct" }
  customTooltips = "tooltipOptions@customPriceTooltips", -- global: { [name] = true when TSM's tooltip shows it }
  ungroupedMode = "userData@ungroupedItemMode",       -- global: how new items are grouped ("specific" / "base" ...)
  groups = "userData@groups",                         -- profile: { [group path] = its operations }
  groupItems = "userData@items",                      -- profile: { [item string] = group path }
  operations = "userData@operations",                 -- profile: { [module] = { [name] = operation } }
  sharedOperations = "userData@sharedOperations",     -- global: the same, when operations are stored globally
  globalOperations = "coreOptions@globalOperations",  -- global: true when operations are stored globally
  gatheringSources = "gatheringOptions@sources",      -- profile: the gathering source order
  crafts = "internalData@crafts",                     -- realm + faction: { ["c:<spell>"] = a learned recipe }
  craftPriceMethod = "craftingOptions@defaultCraftPriceMethod", -- global: the price string a crafted item is worth
  matPriceMethod = "craftingOptions@defaultMatCostMethod", -- global: ...a crafting material, unless it has its own
  destroyPriceMethod = "coreOptions@destroyValueSource", -- global: ...a mat an item breaks down into
  tooltipsEnabled = "tooltipOptions@enabled",         -- global: false when TSM adds nothing to tooltips
  moduleTooltips = "tooltipOptions@moduleTooltips",   -- global: { [TSM module] = { [tooltip line] = shown } }
  destroyTooltip = "tooltipOptions@destroyTooltipFormat", -- global: "none" / "simple" / "full"
  destroyFilter = "destroyingOptions@deAbovePrice",   -- global: the Destroying window lists gear worth this or more
  theme = "appearanceOptions@activeThemeKey",         -- global: the theme's key ("default", "custom" ...)
  customTheme = "appearanceOptions@customThemeRamps", -- global: the Custom theme's ramps
  money = "internalData@money",                       -- per character: "s@<name> - <realm + faction>@<key>"
  scopeKeys = "_scopeKeys",                           -- top level: { sync = { "Name - Faction - Realm", ... },
                                                      --   char = { "Name - Realm", this account's only },
                                                      --   profile = { every TSM profile's name } }
  syncOwner = "_syncOwner",                           -- top level: { ["Name - Faction - Realm"] = account key }
  version = "_version",                               -- top level: the layout's number (TSM.DBVersion)
}

-- Why something that needs TSM's saved data wasn't done: there is no TSM, or it can't say which profile is active
TSM.WHY_NO_TSM = "TradeSkillMaster isn't loaded."
TSM.WHY_NO_PROFILE = "TSM didn't say which profile is active."
-- Why a group couldn't be made, renamed or moved, for the two reasons a waiting change and the write itself both
-- return (Core/Engine/TSM/Moves.lua checks when the player asks, Core/Engine/TSM/Groups.lua again when it is written)
TSM.WHY_NO_GROUP_NAME = "A group needs a name."
TSM.WHY_INSIDE_ITSELF = "A group can't go inside itself."

-- The gathering order TSM gives a new profile itself (its settings schema, TSM 4.15)
local STOCK_GATHERING = { "vendor", "guildBank", "alt", "altGuildBank", "craftProfit", "auction", "craftNoProfit" }

-- Whether a profile's saved gathering order is the one TSM gives a new profile itself, the player never having
-- changed it. RT Setup's Add puts RoboTools' order in only then. None saved is false:
-- there is no key to write into.
---@param sources table|nil a profile's saved gathering order (TSM.KEYS.gatheringSources)
---@return boolean
function TSM.IsStockGathering(sources)
  if type(sources) ~= "table" or #sources ~= #STOCK_GATHERING then return false end
  for index, source in ipairs(STOCK_GATHERING) do
    if sources[index] ~= source then return false end
  end
  return true
end

-- Whether TSM's Destroying filter is the one TSM starts with, which lists everything. RT Setup's Keep puts RoboTools'
-- in only then. None saved is false: there is no key to write into.
---@return boolean
function TSM.IsStockDestroyFilter()
  return TSM.Global("destroyFilter") == "0c"
end

-- TSM's saved-data table, or nil when TSM isn't loaded
---@return table|nil
function TSM.DB()
  return type(TradeSkillMasterDB) == "table" and TradeSkillMasterDB or nil
end

-- The number of TSM's saved-data layout, which TSM raises when it changes where it keeps things (nil when TSM isn't
-- loaded)
---@return number|nil
function TSM.DBVersion()
  local db = TSM.DB()
  return db and tonumber(db[TSM.KEYS.version]) or nil
end

-- "g@ @<key>": an account-wide key
---@param key string
---@return string
function TSM.GlobalKey(key)
  return "g@ @" .. key
end

-- "p@<profile>@<key>": a key of a TSM profile (the active one unless `profile` names another), or nil when
-- TSM doesn't say which profile is active
---@param key string
---@param profile string|nil
---@return string|nil
function TSM.ProfileKey(key, profile)
  profile = profile or TSM.Profile()
  return profile and ("p@" .. profile .. "@" .. key) or nil
end

-- An account-wide value (TSM.KEYS name or a raw "namespace@key"), or nil
---@param name string
---@return any
function TSM.Global(name)
  local db = TSM.DB()
  return db and db[TSM.GlobalKey(TSM.KEYS[name] or name)]
end

-- What TSM keeps for this realm and faction ("f@<faction - realm>@<key>"; a TSM.KEYS name), or nil
---@param name string
---@return any
function TSM.FactionValue(name)
  local db = TSM.DB()
  return db and db["f@" .. Core.RealmFaction() .. "@" .. TSM.KEYS[name]]
end

-- The active TSM profile's name, or nil. (Asked directly, not through Call: this is read all the time, and a TSM
-- that can't say is an answer here, nothing for the error log.)
---@return string|nil
function TSM.Profile()
  if not (TSM_API and TSM_API.GetActiveProfile) then return nil end
  local ok, profile = pcall(TSM_API.GetActiveProfile)
  return ok and type(profile) == "string" and profile or nil
end

-- The name a TSM profile goes by as a key in the Suite's own saved tables (the sync's snapshots, the shape's state):
-- the one given, else the active profile's, else "" when TSM can't say which is active
---@param profile string|nil
---@return string
function TSM.ProfileName(profile)
  return profile or TSM.Profile() or ""
end

-- Every TSM profile's name (TSM profiles are account-wide), or {} when TSM can't say
---@return string[]
function TSM.Profiles()
  local ok, list = Call("GetProfiles", {})
  local names = {}
  if not ok or type(list) ~= "table" then return names end
  for _, name in ipairs(list) do
    if type(name) == "string" then names[#names + 1] = name end
  end
  return Core.SortNames(names)
end

-- Whether TSM has a profile by that name (one can be made, renamed or deleted in TSM at any time): the one in use, or
-- one on its list
---@param name string|nil
---@return boolean
function TSM.HasProfile(name)
  if type(name) ~= "string" or name == "" then return false end
  if name == TSM.Profile() then return true end
  for _, existing in ipairs(TSM.Profiles()) do
    if existing == name then return true end
  end
  return false
end

-- Makes a TSM profile this character's active one, live (TSM's own call, no reload needed).
-- true, or false + why. The profile has to exist and not be the active one already.
---@param name string
---@return boolean ok, string|nil why
function TSM.SetProfile(name)
  local ok, err = Call("SetActiveProfile", name)
  if not ok then return false, tostring(err) end
  return true
end

-- The installed TSM's version ("v4.15.10"), or "?"
---@return string
function TSM.Version()
  return Core.Meta("Version", "TradeSkillMaster") or "?"
end

-- The player's TSM custom sources: { [name] = TSM's format for it ("gold" / "number" / "pct") }.
-- Read-only; empty if TSM ever stores them differently.
---@return table<string, string>
function TSM.CustomSources()
  local formatBySource = {}
  local sources = TSM.Global("customSources")
  if type(sources) ~= "table" then return formatBySource end
  local formats = TSM.Global("customFormats")
  if type(formats) ~= "table" then formats = {} end
  for name in pairs(sources) do
    if type(name) == "string" then
      formatBySource[name] = type(formats[name]) == "string" and formats[name] or "gold"
    end
  end
  return formatBySource
end

-- The player's TSM custom sources with their strings: { [name] = "string" } (read-only copy; {} if TSM
-- stores them differently)
---@return table<string, string>
function TSM.CustomSourceStrings()
  local stringBySource = {}
  local sources = TSM.Global("customSources")
  if type(sources) ~= "table" then return stringBySource end
  for name, text in pairs(sources) do
    if type(name) == "string" and type(text) == "string" then stringBySource[name] = text end
  end
  return stringBySource
end

local PRICE_STRING_DEPTH = 6 -- how deep a saved table is looked into (an operation is two levels under its key)

-- What a part of TSM's saved data holds that can't name a price source: groups (operation names) and items (group
-- paths), so a group named like a source doesn't count as reading it
local NO_PRICE_STRINGS = { "@" .. TSM.KEYS.groups, "@" .. TSM.KEYS.groupItems }

-- Every text in TSM's saved data that can name a price source, but the custom sources themselves: each string in
-- the operations (every profile's and the shared ones), the rest of TSM's user data and every TSM setting, plus the
-- name of each custom source TSM's own tooltip shows. `instead` = { [full key] = value } read in place of what TSM
-- holds at those keys (a write about to happen: RT Setup's preview and Apply ask with what they will write). What
-- RT Setup reads before it takes a source of its own out, so nothing that still names one loses it. {} when TSM
-- isn't loaded.
---@param instead table<string, any>|nil
---@return string[]
function TSM.PriceStrings(instead)
  local db, texts = TSM.DB(), {}
  if type(db) ~= "table" then return texts end
  instead = instead or {}
  local skip = { [TSM.GlobalKey(TSM.KEYS.customSources)] = true, [TSM.GlobalKey(TSM.KEYS.customFormats)] = true }
  local tooltipKey = TSM.GlobalKey(TSM.KEYS.customTooltips)
  local function Collect(value, depth)
    if type(value) == "string" then
      texts[#texts + 1] = value
    elseif type(value) == "table" and depth < PRICE_STRING_DEPTH then
      for _, inner in pairs(value) do Collect(inner, depth + 1) end
    end
  end
  local function Read(key, value)
    if type(key) ~= "string" or skip[key] then return end
    for _, ending in ipairs(NO_PRICE_STRINGS) do
      if key:sub(-#ending) == ending then return end
    end
    if key == tooltipKey then
      for name, shown in pairs(type(value) == "table" and value or {}) do
        if type(name) == "string" and shown == true then texts[#texts + 1] = name end
      end
    elseif key:find("@userData@", 1, true) or key:find("Options@", 1, true) then
      Collect(value, 0)
    end
  end
  for key, value in pairs(db) do
    if instead[key] == nil then Read(key, value) end
  end
  for key, value in pairs(instead) do Read(key, value) end
  return texts
end

local CHARACTER_PREFIX = "s@" -- TSM's per-character keys start with it: "s@<name> - <realm + faction>@<key>"

-- The "<name> - <realm + faction>" a saved key belongs to, when it is a character's value under the key given (a
-- TSM.KEYS text); nil for any other key. (Most saved keys aren't a character's: those cost one check.)
local function CharacterOf(savedKey, key)
  if type(savedKey) ~= "string" or savedKey:sub(1, #CHARACTER_PREFIX) ~= CHARACTER_PREFIX then return nil end
  local suffix = "@" .. key
  if savedKey:sub(-#suffix) == suffix then return savedKey:sub(#CHARACTER_PREFIX + 1, -#suffix - 1) end
end
TSM.parts.CharacterOf = CharacterOf

-- Gold of every character on one realm + faction ("Horde - Roleplay PvP"), as TSM saved it when each last
-- played: { { name = "Char Name", copper = 709482 }, ... } richest first. Read-only; {} if TSM stores it
-- differently.
---@param realmFaction string
---@return { name: string, copper: number }[]
function TSM.CharacterGold(realmFaction)
  local characters = {}
  local db = TSM.DB()
  if not db or type(realmFaction) ~= "string" then return characters end
  local realmSuffix = " - " .. realmFaction
  for key, copper in pairs(db) do
    local nameAndRealm = type(copper) == "number" and CharacterOf(key, TSM.KEYS.money)
    if nameAndRealm and nameAndRealm:sub(-#realmSuffix) == realmSuffix then
      characters[#characters + 1] = { name = nameAndRealm:sub(1, -#realmSuffix - 1), copper = copper }
    end
  end
  table.sort(characters, function(a, b)
    if a.copper ~= b.copper then return a.copper > b.copper end
    return a.name < b.name
  end)
  return characters
end

-- Every character of yours TSM knows on one realm + faction ("Horde - Roleplay PvP"): this account's, and
-- those of accounts linked with TSM's Account Syncing. { ["lowercase name"] = "Name" as TSM spells it }, or nil
-- when TSM's data isn't there (then nobody can say whose a character is). A character TSM hasn't seen logged in
-- isn't in it.
---@param realmFaction string
---@return table<string, string>|nil
function TSM.Characters(realmFaction)
  local db = TSM.DB()
  if not db or type(realmFaction) ~= "string" then return nil end
  local characters, foundData = {}, false
  local suffix = " - " .. realmFaction
  -- nameAndRealm = "Char Name - Horde - Roleplay PvP": kept (by name) when it's on this realm + faction
  local function Add(nameAndRealm)
    if type(nameAndRealm) == "string" and nameAndRealm:sub(-#suffix) == suffix then
      local name = nameAndRealm:sub(1, -#suffix - 1)
      characters[name:lower()] = name
    end
  end
  local scopes = db[TSM.KEYS.scopeKeys]
  if type(scopes) == "table" and type(scopes.sync) == "table" then
    foundData = true
    for _, nameAndRealm in ipairs(scopes.sync) do Add(nameAndRealm) end
  end
  local owners = db[TSM.KEYS.syncOwner]
  if type(owners) == "table" then
    foundData = true
    for nameAndRealm in pairs(owners) do Add(nameAndRealm) end
  end
  for key in pairs(db) do
    local nameAndRealm = CharacterOf(key, TSM.KEYS.money) -- (every character TSM has seen has its gold saved)
    if nameAndRealm then
      foundData = true
      Add(nameAndRealm)
    end
  end
  return foundData and characters or nil
end

-- The names of those characters, a-z ({} when TSM's data isn't there)
---@param realmFaction string
---@return string[]
function TSM.CharacterNames(realmFaction)
  local names = {}
  for _, name in pairs(TSM.Characters(realmFaction) or {}) do names[#names + 1] = name end
  return Core.SortNames(names)
end

--- List the characters TSM saw logged in on this account, on every realm, a-z (nil when TSM's data isn't there)
---@return string[]|nil
function TSM.OwnCharacterNames()
  local db = TSM.DB()
  local scopes = db and db[TSM.KEYS.scopeKeys]
  if type(scopes) ~= "table" or type(scopes.char) ~= "table" then
    return nil
  end

  -- Each one is "Name - Realm". A name twice is on two realms.
  local names, seen = {}, {}
  for _, nameAndRealm in ipairs(scopes.char) do
    local name = type(nameAndRealm) == "string" and nameAndRealm:match("^(.-) %- ")
    if name and not seen[name] then
      seen[name] = true
      names[#names + 1] = name
    end
  end

  return Core.SortNames(names)
end

-- TSM's string for a recipe: "r:<spell ID>", with more after the ID for some crafts
local RECIPE_PREFIX = "r:"

-- The spell ID in a recipe string ("r:123" -> 123), or nil when it isn't one
---@param recipe any
---@return number|nil
function TSM.RecipeSpellID(recipe)
  return type(recipe) == "string" and tonumber(recipe:match("^" .. RECIPE_PREFIX .. "(%d+)")) or nil
end

-- The recipe string for a plain craft of a spell
---@param spellID number
---@return string
function TSM.RecipeString(spellID)
  return RECIPE_PREFIX .. spellID
end

local function ReadQueue(list)
  for _, recipeString, itemString, quantity in TSM_API.CraftingQueueIterator() do
    local isRecipe = TSM.RecipeSpellID(recipeString) ~= nil
    if isRecipe and type(quantity) == "number" and quantity > 0 then
      local item = type(itemString) == "string" and itemString or nil
      list[#list + 1] = { recipe = recipeString, item = item, quantity = quantity }
    end
  end
end

-- Queued crafts: { { recipe = "r:123", item = "i:456" or nil, quantity = 3 }, ... }
---@return { recipe: string, item: string|nil, quantity: number }[]
function TSM.Queue()
  local list = {}
  if not (TSM_API and TSM_API.CraftingQueueIterator) then
    Report("CraftingQueueIterator", MissingMessage("CraftingQueueIterator"))
    return {}
  end
  local ok, err = pcall(ReadQueue, list)
  if not ok then
    Report("CraftingQueueIterator", "Reading TSM's crafting queue failed: " .. tostring(err))
    return {}
  end
  return list
end

-- Mats for one craft: { [itemString] = quantity }, or nil if TSM failed
---@param recipe string a recipe string from TSM.Queue ("r:123")
---@return table<string, number>|nil
function TSM.QueueMats(recipe)
  local mats = {}
  if not Call("GetCraftingQueueItemMaterials", recipe, mats) then return nil end
  return mats
end

-- An item's name as TSM knows it, or nil
---@param itemString string
---@return string|nil
function TSM.ItemName(itemString)
  local ok, name = Call("GetItemName", itemString)
  return ok and name or nil
end

-- Whether one of TSM's windows is open
---@param tsmWindow string TSM's name for it ("MAILING", "CRAFTING")
---@return boolean
function TSM.IsUIVisible(tsmWindow)
  local ok, visible = Call("IsUIVisible", tsmWindow)
  return ok and visible or false
end

-- Has TSM call fn(frame) whenever one of its windows is shown. Returns ok, err.
---@param tsmWindow string TSM's name for the window ("CRAFTING")
---@param name string a name for this callback
---@param fn fun(frame: Frame)
---@return boolean ok, string|nil err
function TSM.RegisterUICallback(tsmWindow, name, fn)
  return Call("RegisterUICallback", tsmWindow, name, fn)
end
