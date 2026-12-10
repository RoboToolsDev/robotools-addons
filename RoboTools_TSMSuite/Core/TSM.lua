-- RoboToolsCore, back end: TSM. Every TSM_API call is in this file and the files of Core/TSM/ (the groups, the
-- waiting moves, operations, inventory, the Crafting window's frames), and no code outside them names TSM_API or
-- TradeSkillMasterDB. What these files hand out (TSM.DB, TSM.ProfileTable) is TSM's own table: RT Setup's Apply and
-- Restore write into it (a whole part, or entries merged into one); the other code outside only reads it. (The
-- game's own item, bag, money and chat helpers: Core/Item.lua.)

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
-- What the files of Core/TSM/ share with each other (each takes what it needs at its top; more is added below and
-- by Groups.lua and Moves.lua)
TSM.parts = { Call = Call }

-- TSM's item string for a link, or "i:<id>" if TSM can't make one
---@param link string an item link
---@return string|nil itemString
function TSM.ItemString(link)
  local ok, itemString = Call("ToItemString", link)
  if ok and itemString then return itemString end
  -- TSM couldn't: the link's own item, by its ID. Only a link answers here (an item string or a pet's link gives
  -- nothing, as it always has). Core.Item is asked for when called: Core/Item.lua loads after this file.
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

-- true, or false + TSM's error message
---@param source string
---@return boolean valid, string|nil err
function TSM.IsPriceValid(source)
  local ok, valid, err = Call("IsCustomPriceValid", source)
  if not ok then return false, tostring(valid) end
  return valid, err
end

-- ============================================================================
-- The RoboTools flags (Core/Config.lua names them): the one place that reads them. A flag marks an item when
-- its source gives a value above 0. A TSM setup from before the flags were renamed only has the old names, so
-- each flag is read by its new name when TSM has it, else by its old one.
-- ============================================================================

-- source name (new or old, lowercase) -> which flag it is ("ah" / "de" / "vendor")
local flagKeyBySource = {}
for _, names in ipairs({ Core.Config.SOURCES, Core.Config.OLD_SOURCES }) do
  for key, source in pairs(names) do flagKeyBySource[source] = key end
end

-- Which flag a source name is ("ah" / "de" / "vendor"), under its new or its old name; nil for any other source
---@param source string|nil
---@return string|nil
function TSM.FlagKey(source)
  if type(source) ~= "string" then return nil end
  return flagKeyBySource[strtrim(source):lower()]
end

-- flag key -> the name TSM has for it. Only a name TSM said it has is remembered (for the session): a flag TSM
-- doesn't have yet is asked about again, so one made in TSM after login shows up without a reload.
local flagSources = {}

-- The source name a flag is read by: its new name when TSM has it, else its old name when TSM has that one,
-- else the new name (so a missing flag is reported under the name RT Setup adds)
---@param key string "ah" / "de" / "vendor"
---@return string|nil source nil when key isn't a flag
function TSM.FlagSource(key)
  if flagSources[key] then return flagSources[key] end
  local source, oldSource = Core.Config.SOURCES[key], Core.Config.OLD_SOURCES[key]
  if not source then return nil end
  if TSM.IsPriceValid(source) then
    flagSources[key] = source
  elseif oldSource and TSM.IsPriceValid(oldSource) then
    flagSources[key] = oldSource
  end
  return flagSources[key] or source
end

-- Every name a flag goes by: its name now, then the name it had before the rename (for a list of every source
-- that is that flag, like the Flag Editor's)
---@param key string "ah" / "de" / "vendor"
---@return string[]
function TSM.FlagNames(key)
  local names = {}
  local source, oldSource = Core.Config.SOURCES[key], Core.Config.OLD_SOURCES[key]
  if source then names[#names + 1] = source end
  if oldSource then names[#names + 1] = oldSource end
  return names
end

-- Whether a source marks an item (gives it a value above 0)
---@param source string
---@param itemString string|nil
---@return boolean
function TSM.IsFlagged(source, itemString)
  if not itemString then return false end -- (an item TSM has no item string for: nothing to price)
  local value = TSM.PriceValue(source, itemString)
  return value ~= nil and value > 0
end

-- Which RoboTools flags mark an item: { ah = true / false, de = ..., vendor = ... }
---@param itemString string|nil
---@return table<string, boolean>
function TSM.Flags(itemString)
  local flagged = {}
  for key in pairs(Core.Config.SOURCES) do flagged[key] = TSM.IsFlagged(TSM.FlagSource(key), itemString) end
  return flagged
end

-- The numbers the three flags are worked out from, as TSM has them for an item (the shipped sources: Core/Config.lua,
-- RT Setup's data): the net from selling on the AH, from disenchanting (TSM's destroy value counts transforming,
-- milling and prospecting too), from vendoring, the bar the AH has to clear over the vendor price, and the vendor
-- price. nil when TSM doesn't have them as the shipped sources give them (missing, or under 1 copper: the shipped
-- AH and disenchant nets never are): the caller then asks the flag sources themselves (TSM.Flags).
---@param itemString string
---@return { ahNet: number, deNet: number, vendorNet: number, vendorFloor: number, vendorSell: number }|nil
function TSM.FlagInputs(itemString)
  local sources = Core.Config.NET_SOURCES
  local ahNet, deNet = TSM.PriceValue(sources.ahNet, itemString), TSM.PriceValue(sources.deNet, itemString)
  local vendorNet = TSM.PriceValue(sources.vendorNet, itemString)
  local vendorFloor = TSM.PriceValue(sources.vendorFloor, itemString)
  if ahNet == nil or deNet == nil or vendorNet == nil or vendorFloor == nil then return nil end
  if ahNet < 1 or deNet < 1 then return nil end
  return { ahNet = ahNet, deNet = deNet, vendorNet = vendorNet, vendorFloor = vendorFloor,
    vendorSell = TSM.PriceValue(sources.vendorSell, itemString) or 0 }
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
-- TSM's saved data (TradeSkillMasterDB). Where TSM_API has no call for something, it's read here, or written (each
-- write says who asks for it and what comes first). Every key lives in TSM.KEYS, so a TSM update that moves one is
-- one edit.
-- Keys are "g@ @<key>" for account-wide data and "p@<TSM profile>@<key>" for the active TSM profile's.
-- ============================================================================

TSM.KEYS = {
  customSources = "userData@customPriceSources",      -- global: { [name] = price string }
  customFormats = "userData@customPriceSourceFormat", -- global: { [name] = "gold" / "number" / "pct" }
  ungroupedMode = "userData@ungroupedItemMode",       -- global: how new items are grouped ("specific" / "base" ...)
  groups = "userData@groups",                         -- profile: { [group path] = its operations }
  groupItems = "userData@items",                      -- profile: { [item string] = group path }
  operations = "userData@operations",                 -- profile: { [module] = { [name] = operation } }
  sharedOperations = "userData@sharedOperations",     -- global: the same, when operations are stored globally
  globalOperations = "coreOptions@globalOperations",  -- global: true when operations are stored globally
  gatheringSources = "gatheringOptions@sources",      -- profile: the gathering source order
  theme = "appearanceOptions@activeThemeKey",         -- global: the theme's key ("default", "custom" ...)
  customTheme = "appearanceOptions@customThemeRamps", -- global: the Custom theme's ramps
  money = "internalData@money",                       -- per character: "s@<name> - <realm + faction>@<key>"
  warbankQuantity = "internalData@warbankQuantity",   -- global: { [item string] = how many in the warband bank }
  characterQuantities = { "internalData@bagQuantity", "internalData@bankQuantity", -- per character: the same,
    "internalData@mailQuantity", "internalData@auctionQuantity" },                 --   in bags, bank, mail, auctions
  scopeKeys = "_scopeKeys",                           -- top level: { sync = { "Name - Faction - Realm", ... },
                                                      --   profile = { every TSM profile's name } }
  syncOwner = "_syncOwner",                           -- top level: { ["Name - Faction - Realm"] = account key }
}

-- TSM's saved-data table, or nil when TSM isn't loaded
---@return table|nil
function TSM.DB()
  return type(TradeSkillMasterDB) == "table" and TradeSkillMasterDB or nil
end

-- Adds a key TSM's saved data doesn't have yet (a new TSM profile's part). While the game runs, TSM locks that
-- table against new keys ("Attempting to modify a protected table"); changing a key that's there is fine. TSM
-- reads its saved data only when it loads, so the reload that follows picks it up. A key that's there is left as
-- it is. true when it was added
---@param key string
---@param value any
---@return boolean
function TSM.AddSavedKey(key, value)
  local db = TSM.DB()
  if not db or type(key) ~= "string" or rawget(db, key) ~= nil then return false end
  rawset(db, key, value)
  return true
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

-- Makes a TSM profile. TSM_API can switch profiles but not make one, so the name goes on TSM's saved list of
-- profiles; TSM gives a listed profile its default for every setting it's missing when it next loads (after a
-- reload), and from then on it's a profile like any other. true (also when it's there already), or false + why
---@param name string
---@return boolean ok, string|nil why
function TSM.CreateProfile(name)
  local db = TSM.DB()
  if not db then return false, "TradeSkillMaster isn't loaded." end
  -- (TSM's own rule for a profile's name: some text without the @ its saved keys are split by)
  if type(name) ~= "string" or name == "" or name:find("@", 1, true) then
    return false, "That isn't a name TSM takes for a profile."
  end
  if name == TSM.Profile() then return true end -- (the profile TSM is on is there, whatever its list looks like)
  local scopeKeys = db[TSM.KEYS.scopeKeys]
  local profiles = type(scopeKeys) == "table" and scopeKeys.profile
  if type(profiles) ~= "table" then
    return false, ("TSM's saved profiles aren't where this version expects them (built for TSM %s). "
      .. "Nothing was changed."):format(TSM.BUILT_FOR)
  end
  for _, existing in ipairs(profiles) do
    if existing == name then return true end
  end
  profiles[#profiles + 1] = name
  return true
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

-- TSM's two custom source tables (texts, formats), or nil + why when TSM doesn't keep them where this version
-- expects. Nothing is written when this fails.
local function CustomSourceTables()
  local sources, formats = TSM.Global("customSources"), TSM.Global("customFormats")
  if type(sources) ~= "table" or type(formats) ~= "table" then
    return nil, nil, ("TSM doesn't keep its custom sources where this version expects (built for TSM %s). "
      .. "Nothing was changed."):format(TSM.BUILT_FOR)
  end
  return sources, formats
end

-- Writes one custom source into TSM (account-wide): its text and its format ("gold" / "number" / "pct", gold
-- when left out). TSM reads its saved data when it loads, so the caller reloads after. Only the player's yes
-- (and a backup of what was there) comes before this. true, or false + why
---@param name string lowercase letters only, TSM's rule for a source's name
---@param text string the TSM price string
---@param format string|nil
---@return boolean ok, string|nil why
function TSM.SetCustomSource(name, text, format)
  if type(name) ~= "string" or not name:match("^%l+$") then return false, "TSM names can only use letters." end
  if type(text) ~= "string" or text == "" then return false, "There's nothing to save." end
  local sources, formats, why = CustomSourceTables()
  if not sources then return false, why end
  sources[name] = text
  formats[name] = format or "gold"
  return true
end

-- Takes one custom source out of TSM (its text and its format). The caller reloads after. true, or false + why
---@param name string
---@return boolean ok, string|nil why
function TSM.RemoveCustomSource(name)
  local sources, formats, why = CustomSourceTables()
  if not sources then return false, why end
  sources[name], formats[name] = nil, nil
  return true
end

local CHARACTER_PREFIX = "s@" -- TSM's per-character keys start with it: "s@<name> - <realm + faction>@<key>"

-- The "<name> - <realm + faction>" a saved key belongs to, when it is a character's value under one of the keys
-- given (TSM.KEYS texts); nil for any other key. (Most saved keys aren't a character's: those cost one check.)
local function CharacterOf(savedKey, ...)
  if type(savedKey) ~= "string" or savedKey:sub(1, #CHARACTER_PREFIX) ~= CHARACTER_PREFIX then return nil end
  for index = 1, select("#", ...) do
    local suffix = "@" .. select(index, ...)
    if savedKey:sub(-#suffix) == suffix then return savedKey:sub(#CHARACTER_PREFIX + 1, -#suffix - 1) end
  end
end
TSM.parts.CharacterOf = CharacterOf -- (Core/TSM/Inventory.lua reads per-character keys too)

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

-- Copper as TSM shows it (its own formatter), or "1g 2s 3c" if that's not available
---@param copper number
---@return string
function TSM.Money(copper)
  local ok, text = Call("FormatMoneyString", math.floor(copper + 0.5))
  if ok and type(text) == "string" then return text end
  return Core.Item.PlainMoney(copper)
end

local function ReadQueue(list)
  for _, recipeString, itemString, quantity in TSM_API.CraftingQueueIterator() do
    local isRecipe = type(recipeString) == "string" and recipeString:match("^r:%d+")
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
