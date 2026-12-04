-- RoboToolsCore, back end: every TSM call and every read / write of TSM's saved data. Nothing else in the Suite
-- touches TSM_API or TradeSkillMasterDB. (The game's own item, bag, money and chat helpers: Core/Item.lua.)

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

-- TSM's item string for a link, or "i:<id>" if TSM can't make one
---@param link string an item link
---@return string|nil itemString
function TSM.ItemString(link)
  local ok, itemString = Call("ToItemString", link)
  if ok and itemString then return itemString end
  local id = type(link) == "string" and link:match("item:(%d+)")
  return id and ("i:" .. id)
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
-- that is that flag, like the Item Logic Editor's)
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
-- TSM's saved data (TradeSkillMasterDB). Where TSM_API has no call for something, it's read (or, for Group
-- Picker and RT Setup, written) here. Every key lives in TSM.KEYS, so a TSM update that moves one is one edit.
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

-- The active TSM profile's name, or nil
---@return string|nil
function TSM.Profile()
  if not (TSM_API and TSM_API.GetActiveProfile) then return nil end
  local ok, profile = pcall(TSM_API.GetActiveProfile)
  return ok and type(profile) == "string" and profile or nil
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

-- Gold of every character on one realm + faction ("Horde - Roleplay PvP"), as TSM saved it when each last
-- played: { { name = "Char Name", copper = 709482 }, ... } richest first. Read-only; {} if TSM stores it
-- differently.
---@param realmFaction string
---@return { name: string, copper: number }[]
function TSM.CharacterGold(realmFaction)
  local characters = {}
  local db = TSM.DB()
  if not db or type(realmFaction) ~= "string" then return characters end
  local suffix = " - " .. realmFaction .. "@" .. TSM.KEYS.money
  for key, copper in pairs(db) do
    if type(key) == "string" and type(copper) == "number" and key:sub(1, #CHARACTER_PREFIX) == CHARACTER_PREFIX
      and key:sub(-#suffix) == suffix then
      characters[#characters + 1] = { name = key:sub(#CHARACTER_PREFIX + 1, -#suffix - 1), copper = copper }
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
  local moneySuffix = "@" .. TSM.KEYS.money -- (every character's gold: "s@<name> - <realm + faction>@...")
  for key in pairs(db) do
    if type(key) == "string" and key:sub(1, #CHARACTER_PREFIX) == CHARACTER_PREFIX
      and key:sub(-#moneySuffix) == moneySuffix then
      foundData = true
      Add(key:sub(#CHARACTER_PREFIX + 1, -#moneySuffix - 1))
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

-- "i:9292" from "i:9292::1:12750" (pets: "p:123"): the base item a variant belongs to
---@param itemString string|nil
---@return string|nil
function TSM.BaseItemString(itemString)
  return type(itemString) == "string" and itemString:match("^([ip]:%d+)") or nil
end

-- Group moves TSM hasn't loaded yet (RT Group Picker's, waiting for a reload): { [the item's key in TSM's items
-- table] = group path, or false for "out of its group" }. Inside the Suite they count right away, so the bags,
-- the tooltip and the mailbox show an item in its new group the moment it's moved.
local waitingGroups = {}
local groupListeners = {} -- called after the waiting moves change

-- Hands over the waiting moves (all of them, each time they change), then tells whoever asked to hear
---@param moves table<string, string|false>
function TSM.SetWaitingGroups(moves)
  waitingGroups = {}
  for key, path in pairs(moves) do waitingGroups[key] = path or false end
  for _, listener in ipairs(groupListeners) do listener() end
end

-- fn() runs whenever an item's group changed inside the Suite (a waiting move made or cancelled)
---@param fn fun()
function TSM.OnItemGroupChanged(fn)
  groupListeners[#groupListeners + 1] = fn
end

-- Group moves TSM hasn't loaded yet (a group dragged into another in the RT Group Picker's sidebar), oldest first:
-- { { from = "Sell", to = "DNS`Sell" }, ... }. TSM still has the old paths until it reloads; inside the Suite
-- every path TSM gives is shown under its new name right away (TSM.GroupPath, TSM.GroupPaths).
local waitingMoves = {}

-- Where a group's path goes when the group `from` is moved to `to`: the group itself, and every group under it,
-- take the new path ("Sell`Mats" under "Sell" moved to "DNS`Sell" is "DNS`Sell`Mats"). Any other path is as it was.
---@param path string|nil
---@param from string
---@param to string
---@return string|nil
function TSM.MovePath(path, from, to)
  if type(path) ~= "string" or from == "" then return path end
  if path == from or path:sub(1, #from + 1) == from .. TSM.GROUP_SEPARATOR then return to .. path:sub(#from + 1) end
  return path
end

-- A path after the moves in a list, from the one after `after` on (0 = all of them): what a path made before
-- those moves is called now
---@param path string|nil
---@param moves { from: string, to: string }[]
---@param after number|nil
---@return string|nil
function TSM.MovedPath(path, moves, after)
  for index = (after or 0) + 1, #moves do path = TSM.MovePath(path, moves[index].from, moves[index].to) end
  return path
end

-- Hands over the waiting group moves (all of them, each time they change), then tells whoever asked to hear
-- about group changes
---@param moves { from: string, to: string }[]
function TSM.SetWaitingGroupMoves(moves)
  waitingMoves = {}
  for index, move in ipairs(moves) do waitingMoves[index] = { from = move.from, to = move.to } end
  for _, listener in ipairs(groupListeners) do listener() end
end

-- The TSM group an item is in ("Farming`DNS"), or nil when it's in none. A waiting move counts already.
---@param itemString string
---@return string|nil
function TSM.GroupPath(itemString)
  local waiting = waitingGroups[itemString]
  if waiting ~= nil then return waiting or nil end
  local ok, path = Call("GetGroupPathByItem", itemString)
  path = ok and path or nil
  -- A move of the base item moves every variant that follows it (TSM groups a variant with its base item
  -- unless the variant has a group of its own)
  local base = next(waitingGroups) and TSM.BaseItemString(itemString)
  if base and base ~= itemString and waitingGroups[base] ~= nil then
    local okBase, basePath = Call("GetGroupPathByItem", base)
    if (okBase and basePath or nil) == path then return waitingGroups[base] or nil end
  end
  return TSM.MovedPath(path, waitingMoves) -- (TSM's path, under the name a waiting group move gave it)
end

-- Groups the Suite will make in TSM at the next reload (RT Group Picker's "+ New group"): TSM doesn't have them
-- yet, but inside the Suite they count as groups right away, like a waiting move.
local waitingPaths = {}

-- Hands over the groups waiting to be made (all of them, each time they change), then tells whoever asked to
-- hear about group changes
---@param paths string[]
function TSM.SetWaitingGroupPaths(paths)
  waitingPaths = {}
  for index, path in ipairs(paths) do waitingPaths[index] = path end
  for _, listener in ipairs(groupListeners) do listener() end
end

-- Every TSM group's path, the ones waiting to be made included, and the ones a waiting move moved under their new
-- paths
---@return string[]
function TSM.GroupPaths()
  local ok, paths = Call("GetGroupPaths", {})
  paths = ok and type(paths) == "table" and paths or {}
  if #waitingMoves > 0 then
    local moved = {}
    for index, path in ipairs(paths) do moved[index] = TSM.MovedPath(path, waitingMoves) end
    paths = moved
  end
  if #waitingPaths == 0 then return paths end
  local all, known = {}, {}
  for _, path in ipairs(paths) do
    all[#all + 1] = path
    known[path] = true
  end
  for _, path in ipairs(waitingPaths) do
    if not known[path] then all[#all + 1] = path end
  end
  return all
end

-- Whether TSM has a group at this path (anyCase = true: whatever its letter case)
---@param path string
---@param anyCase boolean|nil
---@return boolean
function TSM.GroupExists(path, anyCase)
  if type(path) ~= "string" then return false end
  for _, existing in ipairs(TSM.GroupPaths()) do
    if existing == path then return true end
    if anyCase and type(existing) == "string" and existing:lower() == path:lower() then return true end
  end
  return false
end

TSM.GROUP_SEPARATOR = "`" -- what TSM puts between the levels of a group path

-- A group path's levels: "Farming`DNS" -> { "Farming", "DNS" }
---@param path string|nil
---@return string[]
function TSM.GroupLevels(path)
  local levels = {}
  for level in (path or ""):gmatch("[^" .. TSM.GROUP_SEPARATOR .. "]+") do levels[#levels + 1] = level end
  return levels
end

-- ============================================================================
-- Writing TSM's groups (RT Group Picker, RT Setup). TSM_API reads groups but can't change them, so a change
-- goes into TSM's saved data for the active profile, and TSM loads it on the next reload.
-- ============================================================================

-- The active TSM profile's saved table under a TSM.KEYS name ("groups", "groupItems"), or nil + why not (said
-- in plain words)
---@param name string
---@return table|nil saved, string|nil why
function TSM.ProfileTable(name)
  local db = TSM.DB()
  if not db then return nil, "TradeSkillMaster isn't loaded." end
  local key = TSM.ProfileKey(TSM.KEYS[name])
  if not key then return nil, "TSM didn't say which profile is active." end
  local saved = db[key]
  if type(saved) ~= "table" then
    return nil, ("TSM's saved groups aren't where this version expects them (built for TSM %s). "
      .. "Nothing was changed."):format(TSM.BUILT_FOR)
  end
  return saved
end

-- The group a path sits under: "Sell`Mats" -> "Sell"; a top-level group's is Base Group, ""
---@param path string
---@return string
function TSM.ParentGroup(path)
  local levels = TSM.GroupLevels(path)
  return table.concat(levels, TSM.GROUP_SEPARATOR, 1, math.max(#levels - 1, 0))
end

-- Makes a TSM group, and any missing group above it, the way TSM's own Groups page does: a new group starts
-- with its parent's operations, not overriding them (TSM fills in the rest when it loads). TSM shows it after
-- a reload. true (also when it's there already), or false + why
---@param path string
---@return boolean ok, string|nil why
function TSM.CreateGroup(path)
  if type(path) ~= "string" or #TSM.GroupLevels(path) == 0 then return false, "A group needs a name." end
  local groups, why = TSM.ProfileTable("groups")
  if not groups then return false, why end
  local levels = TSM.GroupLevels(path)
  for depth = 1, #levels do
    local levelPath = table.concat(levels, TSM.GROUP_SEPARATOR, 1, depth)
    if type(groups[levelPath]) ~= "table" then
      local operations = {}
      local parentOperations = groups[TSM.ParentGroup(levelPath)]
      for typeName, names in pairs(type(parentOperations) == "table" and parentOperations or {}) do
        if type(names) == "table" then
          local inherited = {}
          for _, operationName in ipairs(names) do inherited[#inherited + 1] = operationName end
          operations[typeName] = inherited
        end
      end
      groups[levelPath] = operations
    end
  end
  return true
end

-- Moves a TSM group, and every group under it, to a new path the way TSM's own Groups page does (its
-- GroupOperation.MoveGroup): the groups take the new paths, every item in them follows, and a group that doesn't
-- set its own operations of a kind takes its new parent's. TSM shows it after a reload. Nothing is written unless
-- the whole move fits: TSM has the group, the group it goes into, and no group at any new path.
-- keepItems = { [item key] = true }: items that already have their new path (put in a group after the move was
-- asked for), left as they are. true, or false + why (in plain words)
---@param from string
---@param to string
---@param keepItems table<string, boolean>|nil
---@return boolean ok, string|nil why
function TSM.MoveGroup(from, to, keepItems)
  local groups, why = TSM.ProfileTable("groups")
  if not groups then return false, why end
  local items, whyItems = TSM.ProfileTable("groupItems")
  if not items then return false, whyItems end
  if type(from) ~= "string" or from == "" or type(groups[from]) ~= "table" then
    return false, ("TSM doesn't have the group %s."):format(TSM.FormatGroup(tostring(from)))
  end
  if type(to) ~= "string" or #TSM.GroupLevels(to) == 0 then return false, "A group needs a place to go." end
  local parent = TSM.ParentGroup(to)
  if parent ~= "" and type(groups[parent]) ~= "table" then
    return false, ("TSM doesn't have the group %s it was moved into."):format(TSM.FormatGroup(parent))
  end
  if to == from or to:sub(1, #from + 1) == from .. TSM.GROUP_SEPARATOR then
    return false, "A group can't go inside itself."
  end
  -- Every group that moves, and the path it takes (all checked before the first one is touched)
  local changes, newPaths = {}, {}
  for path in pairs(groups) do
    if type(path) == "string" and TSM.MovePath(path, from, to) ~= path then
      local newPath = TSM.MovePath(path, from, to)
      if groups[newPath] ~= nil then
        return false, ("TSM already has a group %s."):format(TSM.FormatGroup(newPath))
      end
      changes[path] = newPath
      newPaths[#newPaths + 1] = newPath
    end
  end
  for oldPath, newPath in pairs(changes) do
    groups[newPath] = groups[oldPath]
    groups[oldPath] = nil
  end
  for key, path in pairs(items) do
    if type(path) == "string" and not (keepItems and keepItems[key]) then
      local newPath = TSM.MovePath(path, from, to)
      if newPath ~= path then items[key] = newPath end
    end
  end
  -- A group that doesn't set its own operations of a kind takes its parent's, from the top of the moved groups
  -- down (TSM does the same: it re-inherits, then every group below follows)
  table.sort(newPaths, function(a, b)
    local depthA, depthB = #TSM.GroupLevels(a), #TSM.GroupLevels(b)
    if depthA ~= depthB then return depthA < depthB end
    return a < b
  end)
  for _, path in ipairs(newPaths) do
    local operations, parentOperations = groups[path], groups[TSM.ParentGroup(path)]
    for typeName, names in pairs(operations) do
      if type(names) == "table" and not names.override then
        for index = #names, 1, -1 do names[index] = nil end
        local inherited = type(parentOperations) == "table" and parentOperations[typeName]
        for _, operationName in ipairs(type(inherited) == "table" and inherited or {}) do
          names[#names + 1] = operationName
        end
      end
    end
  end
  return true
end

-- ============================================================================
-- The group tree: TSM's groups as nodes, for anything that lists them (UI.GroupTree draws it)
-- ============================================================================

-- "Sell > Mats" from "Sell`Mats"
---@param path string
---@return string
function TSM.FormatGroup(path)
  return table.concat(TSM.GroupLevels(path), " > ")
end

-- { name, path, children = { ... } } nodes for every group, a-z at every level
---@return table[] nodes the top-level groups
function TSM.GroupTree()
  local root, byPath = { children = {} }, {}
  local paths = {}
  for _, path in ipairs(TSM.GroupPaths()) do
    if type(path) == "string" and not byPath[path] then
      paths[#paths + 1] = path
      byPath[path] = false
    end
  end
  Core.SortNames(paths)
  -- The node for a path, made (with the nodes above it) the first time it's asked for
  local function Node(path)
    if byPath[path] then return byPath[path] end
    local levels = TSM.GroupLevels(path)
    local node = { name = levels[#levels] or path, path = path, children = {} }
    byPath[path] = node
    local parentPath = #levels > 1 and table.concat(levels, TSM.GROUP_SEPARATOR, 1, #levels - 1) or nil
    local parent = parentPath and Node(parentPath) or root
    parent.children[#parent.children + 1] = node
    return node
  end
  for _, path in ipairs(paths) do Node(path) end
  local function Sort(node)
    table.sort(node.children, function(a, b) return a.name:lower() < b.name:lower() end)
    for _, child in ipairs(node.children) do Sort(child) end
  end
  Sort(root)
  return root.children
end

-- The node at a path in a TSM.GroupTree (its subgroups under it), or nil when there's no such group
---@param tree table[] from TSM.GroupTree
---@param path string
---@return table|nil
function TSM.GroupNode(tree, path)
  for _, node in ipairs(tree) do
    if node.path == path then return node end
    if TSM.GroupContains(node, path) then return TSM.GroupNode(node.children, path) end
  end
  return nil
end

-- true when path is node's own group or one of its subgroups
---@param node table a TSM.GroupTree node
---@param path string|nil
---@return boolean
function TSM.GroupContains(node, path)
  return path ~= nil and (path == node.path or path:sub(1, #node.path + 1) == node.path .. TSM.GROUP_SEPARATOR)
end

-- The rows a group list shows: the tree without collapsed groups' subgroups, indented by depth; or, while
-- searching, every group whose name matches, flat with its full path (like TSM's own group tree).
---@param tree table[] from TSM.GroupTree
---@param collapsed table<string, boolean> group paths whose subgroups are folded away
---@param filter string|nil the search text
---@return { node: table, depth: number, label: string }[]
function TSM.GroupRows(tree, collapsed, filter)
  local rows = {}
  filter = strtrim(filter or ""):lower()
  local function Walk(nodes, depth)
    for _, node in ipairs(nodes) do
      if filter ~= "" then
        if node.name:lower():find(filter, 1, true) then
          rows[#rows + 1] = { node = node, depth = 0, label = TSM.FormatGroup(node.path) }
        end
        Walk(node.children, depth + 1)
      else
        rows[#rows + 1] = { node = node, depth = depth, label = node.name }
        if not collapsed[node.path] then Walk(node.children, depth + 1) end
      end
    end
  end
  Walk(tree, 0)
  return rows
end

-- Groups that start collapsed: every one with subgroups, except the branch holding `current` and the top
-- `openLevels` levels (2 = the top-level groups and their subgroups start open; default 0)
---@param tree table[] from TSM.GroupTree
---@param current string|nil a group path
---@param openLevels number|nil
---@return table<string, boolean>
function TSM.CollapsedGroups(tree, current, openLevels)
  local collapsed = {}
  local function Walk(nodes, depth)
    for _, node in ipairs(nodes) do
      if #node.children > 0 then
        local startsOpen = depth < (openLevels or 0) or TSM.GroupContains(node, current)
        if not startsOpen then collapsed[node.path] = true end
        Walk(node.children, depth + 1)
      end
    end
  end
  Walk(tree, 0)
  return collapsed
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

-- TSM's hand-built link: fine in UI, but chat drops it (use Core.Item.ChatLink for chat)
---@param itemString string
---@return string|nil
function TSM.ItemLink(itemString)
  local ok, link = Call("GetItemLink", itemString)
  return ok and link or nil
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
