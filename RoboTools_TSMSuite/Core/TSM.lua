-- RoboToolsCore, back end: every TSM call, every read / write of TSM's saved data, and item / chat helpers.
-- Nothing else in the Suite touches TSM_API or TradeSkillMasterDB.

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
-- Picker and Quick Setup, written) here. Every key lives in TSM.KEYS, so a TSM update that moves one is one edit.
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
  scopeKeys = "_scopeKeys",                           -- top level: { sync = { "Name - Faction - Realm", ... } }
  syncOwner = "_syncOwner",                           -- top level: { ["Name - Faction - Realm"] = account key }
}

-- TSM's saved-data table, or nil when TSM isn't loaded
---@return table|nil
function TSM.DB()
  return type(TradeSkillMasterDB) == "table" and TradeSkillMasterDB or nil
end

-- "g@ @<key>": an account-wide key
---@param key string
---@return string
function TSM.GlobalKey(key)
  return "g@ @" .. key
end

-- "p@<profile>@<key>": a key of the active TSM profile, or nil when TSM doesn't say which profile is active
---@param key string
---@return string|nil
function TSM.ProfileKey(key)
  local profile = TSM.Profile()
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

-- Said when a part of TSM's saved data isn't laid out the way this version expects, before anything is written
local function NotWhereExpected(what)
  return ("TSM doesn't keep its %s where this version expects (built for TSM %s). Nothing was changed.")
    :format(what, TSM.BUILT_FOR)
end

-- TSM's saved custom source list, for writing (Source Editor's uvar Save): the live table, or nil + why.
-- TSM only reads it at load, so a write takes a /reload to show up in TSM.
---@return table<string, string>|nil sources, string|nil why
function TSM.WritableSources()
  if not TSM.DB() then return nil, "TradeSkillMaster isn't loaded." end
  local sources = TSM.Global("customSources")
  if type(sources) ~= "table" then return nil, NotWhereExpected("custom sources") end
  return sources
end

-- TSM's custom source formats, for writing: the live table { [name] = "gold" / "number" / "pct" }, or nil +
-- why. TSM errors on any other value, so only write those three. Read at load, like the sources.
TSM.FORMATS = { gold = true, number = true, pct = true }
---@return table<string, string>|nil formats, string|nil why
function TSM.WritableFormats()
  if not TSM.DB() then return nil, "TradeSkillMaster isn't loaded." end
  local formats = TSM.Global("customFormats")
  if type(formats) ~= "table" then return nil, NotWhereExpected("custom source formats") end
  return formats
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
  table.sort(names, function(a, b) return a:lower() < b:lower() end)
  return names
end

-- Copper as TSM shows it (its own formatter), or "1g 2s 3c" if that's not available
---@param copper number
---@return string
function TSM.Money(copper)
  local ok, text = Call("FormatMoneyString", math.floor(copper + 0.5))
  if ok and type(text) == "string" then return text end
  return Core.Item.PlainMoney(copper)
end

-- The TSM group an item is in ("Farming`DNS"), or nil when it's in none
---@param itemString string
---@return string|nil
function TSM.GroupPath(itemString)
  local ok, path = Call("GetGroupPathByItem", itemString)
  return ok and path or nil
end

-- Every TSM group's path
---@return string[]
function TSM.GroupPaths()
  local ok, paths = Call("GetGroupPaths", {})
  return ok and type(paths) == "table" and paths or {}
end

-- TSM group paths use ` between levels: "Farming`DNS" -> { "Farming", "DNS" }
---@param path string|nil
---@return string[]
function TSM.GroupLevels(path)
  local levels = {}
  for level in (path or ""):gmatch("[^`]+") do levels[#levels + 1] = level end
  return levels
end

-- ============================================================================
-- The group tree: TSM's groups as nodes, for anything that lists them (UI.GroupTree draws it)
-- ============================================================================

TSM.GROUP_SEP = "`" -- what TSM puts between the levels of a group path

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
    local parentPath = #levels > 1 and table.concat(levels, TSM.GROUP_SEP, 1, #levels - 1) or nil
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

-- true when path is node's own group or one of its subgroups
---@param node table a TSM.GroupTree node
---@param path string|nil
---@return boolean
function TSM.GroupContains(node, path)
  return path ~= nil and (path == node.path or path:sub(1, #node.path + 1) == node.path .. TSM.GROUP_SEP)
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

-- ============================================================================
-- Items, bags, money + chat (game helpers that more than one module needs)
-- ============================================================================

local Item = {}
Core.Item = Item

-- (the game's own functions: newer clients keep them under C_Item, older ones as globals)
local GetItemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
local RequestItemLoad = C_Item and C_Item.RequestLoadItemDataByID
local DEFAULT_CHAT_LIMIT = 255 -- a chat message's length where the chat box doesn't say its own limit
local LINK_CHAT_LIMIT = 1000 -- raw bytes a message with links may use, where the chat box doesn't say
local COPPER_PER_SILVER, COPPER_PER_GOLD = 100, 10000
local DEFAULT_BAG_SLOTS = 4 -- bags 1-4 next to the backpack (bag 0), where the client doesn't say

-- How many reagent bags this client has (WoW Forever: 1; older clients: 0)
---@return number
function Item.ReagentBagCount()
  local inventory = Constants and Constants.InventoryConstants
  return inventory and inventory.NumReagentBagSlots or 0
end

-- The last bag you carry: bags run from 0 (the backpack) to this, the reagent bag included
---@return number
function Item.LastBag()
  return (NUM_BAG_SLOTS or DEFAULT_BAG_SLOTS) + Item.ReagentBagCount()
end

-- Copper as plain text, "1g 2s 3c": the fallback wherever the game's or TSM's own money text isn't there
---@param copper number
---@return string
function Item.PlainMoney(copper)
  copper = math.floor(copper + 0.5)
  local gold = math.floor(copper / COPPER_PER_GOLD)
  local silver = math.floor(copper / COPPER_PER_SILVER) % 100
  local copperLeft = copper % COPPER_PER_SILVER
  if gold > 0 then return ("%dg %ds %dc"):format(gold, silver, copperLeft) end
  if silver > 0 then return ("%ds %dc"):format(silver, copperLeft) end
  return ("%dc"):format(copperLeft)
end

-- Icon for an item ID, link or "i:123" item string
---@param item number|string
---@return number|string|nil icon a texture the game can show
function Item.Icon(item)
  if type(item) == "string" then
    local id = item:match("^i:(%d+)")
    if id then item = tonumber(id) end
  end
  if C_Item and C_Item.GetItemIconByID then return C_Item.GetItemIconByID(item) end
  if GetItemIcon then return GetItemIcon(item) end
end

-- The link of the item a tooltip is showing, or nil
---@param tooltip GameTooltip
---@return string|nil
function Item.TooltipLink(tooltip)
  -- (both calls give the item's name first, then its link)
  if TooltipUtil and TooltipUtil.GetDisplayedItem then
    local _, link = TooltipUtil.GetDisplayedItem(tooltip)
    if link then return link end
  end
  if tooltip.GetItem then
    local _, link = tooltip:GetItem()
    if type(link) == "string" then return link end
  end
end

-- How the game filled a tooltip: { getterName = the game function that filled it ("GetBagItem" for a bag
-- slot, "GetInboxItem" for mail), getterArgs = what it was called with }, or nil when the client doesn't say
---@param tooltip GameTooltip
---@return { getterName: string|nil, getterArgs: table|nil }|nil
function Item.TooltipSource(tooltip)
  local info = tooltip.processingInfo
  if type(info) ~= "table" and tooltip.GetPrimaryTooltipInfo then info = tooltip:GetPrimaryTooltipInfo() end
  return type(info) == "table" and info or nil
end

-- The bag or bank slot an item tooltip's data points at (the game's ItemLocation, found through the item's
-- GUID), or nil when the item isn't in one
---@param data table|nil what the game hands an item tooltip's hooks
---@return table|nil location
function Item.TooltipBagLocation(data)
  if type(data) == "table" and data.guid and C_Item and C_Item.GetItemLocation then
    local location = C_Item.GetItemLocation(data.guid)
    if location and location.IsBagAndSlot and location:IsBagAndSlot() then return location end
  end
end

-- Whether the item an item tooltip shows sits soulbound in a bag or bank slot (false anywhere else, or when the
-- game can't say)
---@param data table|nil what the game hands an item tooltip's hooks
---@return boolean
function Item.TooltipIsBound(data)
  local location = Item.TooltipBagLocation(data)
  if not location then return false end
  if C_Item and C_Item.IsBound then return C_Item.IsBound(location) and true or false end
  if not (location.GetBagAndSlot and C_Container) then return false end
  local bag, slot = location:GetBagAndSlot()
  local info = C_Container.GetContainerItemInfo(bag, slot)
  return info and info.isBound and true or false
end

-- Whether this character can disenchant (knows Enchanting's Disenchant spell). Asked each time, so learning
-- Enchanting counts right away. true when the client can't say (then nothing changes because of it).
local DISENCHANT_SPELL = 13262
---@return boolean
function Item.CanDisenchant()
  if IsPlayerSpell then return IsPlayerSpell(DISENCHANT_SPELL) and true or false end
  if IsSpellKnown then return IsSpellKnown(DISENCHANT_SPELL) and true or false end
  return true
end

-- Whether a soulbound item that TSM says to disenchant should be vendored here instead: it can't be mailed to a
-- disenchanter, so on a character without Enchanting selling is what's left. One rule for RoboTools Bags (it
-- goes in Vendor), Price Tooltip and Group Picker (they say Vendor Item).
---@param isBound boolean
---@return boolean
function Item.VendorInsteadOfDisenchant(isBound)
  return isBound == true and not Item.CanDisenchant()
end

-- Whether an item can be disenchanted at all: weapons and armor, uncommon (green) or better. TSM's "destroy"
-- price counts every way to destroy an item, transforming too, so an enchanting mat that turns into three
-- lesser ones gets a disenchant value and a DE flag it can't use. Unknown (the game hasn't loaded it) counts
-- as yes, so nothing changes until it can tell.
local CLASS_WEAPON, CLASS_ARMOR = 2, 4 -- Enum.ItemClass
local MIN_DISENCHANT_QUALITY = 2 -- Enum.ItemQuality.Uncommon
local QUALITY_RETURN = 3 -- GetItemInfo's quality return
---@param item string|number an item string ("i:123..."), link or ID
---@return boolean
function Item.CanBeDisenchanted(item)
  local itemID = type(item) == "number" and item or tonumber(tostring(item):match("^i:(%d+)"))
    or tonumber(tostring(item):match("item:(%d+)"))
  if not itemID or not (C_Item and C_Item.GetItemInfoInstant) then return true end
  local classID = select(6, C_Item.GetItemInfoInstant(itemID)) -- (its 6th return is the item's class)
  if classID == nil then return true end
  if classID ~= CLASS_WEAPON and classID ~= CLASS_ARMOR then return false end
  local quality = C_Item.GetItemQualityByID and C_Item.GetItemQualityByID(itemID)
  if quality == nil and GetItemInfo then quality = select(QUALITY_RETURN, GetItemInfo(itemID)) end
  return quality == nil or quality >= MIN_DISENCHANT_QUALITY
end

-- What the guide's flags mean for one item: { ah, de, vendor } (true = do that) from what TSM's flag sources
-- say. A DE flag on something that can't be disenchanted means post it (vendor it when it's soulbound, since a
-- soulbound item can't be posted); a soulbound DE item on a character without Enchanting means vendor it. The
-- one rule RoboTools Bags, Group Mail Fix, Price Tooltip and Group Picker all follow.
---@param flagged { ah: boolean, de: boolean, vendor: boolean } what the flag sources say
---@param item string|number
---@param isBound boolean
---@return { ah: boolean, de: boolean, vendor: boolean }
function Item.Suggestions(flagged, item, isBound)
  local post, disenchant = flagged.ah and true or false, flagged.de and true or false
  local sell = flagged.vendor and true or false
  if disenchant and not Item.CanBeDisenchanted(item) then
    disenchant = false
    if isBound then sell = true else post = true end
  elseif disenchant and Item.VendorInsteadOfDisenchant(isBound) then
    disenchant, sell = false, true
  end
  return { ah = post, de = disenchant, vendor = sell }
end

-- A real Blizzard item link. TSM_API.GetItemLink hand-builds links ("|Hitem:123|h"),
-- which look fine in UI but the chat server silently drops messages containing them.
-- Returns link, name; or nil, nil, true while the client is still loading the item.
---@param itemString string
---@return string|nil link, string|nil name, boolean|nil loading
function Item.ChatLink(itemString)
  local id = tonumber(itemString:match("^i:(%d+)"))
  if not id then return nil end
  local name, link = GetItemInfo(id)
  if link then return link, name end
  if RequestItemLoad then RequestItemLoad(id) end
  return nil, nil, true
end

-- Text you'd actually see in chat: link codes stripped, "[Black Pearl]x1"
---@param text string
---@return string
function Item.VisibleText(text)
  -- color codes (hex, item-quality and named), then links, color resets and inline icons
  text = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|cnIQ%d:", ""):gsub("|cn[^:|]*:", "")
  text = text:gsub("|H.-|h", ""):gsub("|h", ""):gsub("|r", ""):gsub("|A.-|a", "")
  return text
end

-- Limits from the real chat box, so a message is exactly what you could type yourself.
-- Modern clients cap the *visible* text at 255 and allow more raw bytes for links.
---@return number visible, number raw
function Item.ChatLimits()
  local editBox = (DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.editBox) or ChatFrame1EditBox
  local visible, raw = DEFAULT_CHAT_LIMIT, DEFAULT_CHAT_LIMIT
  if editBox then
    local visibleLimit = editBox.GetVisibleTextByteLimit and editBox:GetVisibleTextByteLimit()
    local maxLetters = editBox.GetMaxLetters and editBox:GetMaxLetters()
    if visibleLimit and visibleLimit > 0 then
      visible = visibleLimit
      local maxBytes = editBox.GetMaxBytes and editBox:GetMaxBytes()
      raw = (maxBytes and maxBytes > 0 and maxBytes - 1) or (maxLetters and maxLetters > 0 and maxLetters)
        or LINK_CHAT_LIMIT
    elseif maxLetters and maxLetters > 0 then
      visible, raw = maxLetters, maxLetters
    end
  end
  return visible, raw
end
