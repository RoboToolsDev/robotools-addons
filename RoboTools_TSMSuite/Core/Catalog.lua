-- RoboToolsCore, back end: the item catalog. Every item gets a home in one two-level tree (Consumables > Potions,
-- Materials > Herbs, Gear > Plate ...), worked out from what the game itself says about the item (its class and
-- subclass, where it's worn) plus a few rules of our own for the ones those don't settle. There's no item list
-- here: a new item in the game sorts itself, and only a rule ever needs changing (then VERSION moves).
-- The catalog is a bucket, never a verdict: what to do with an item still comes only from Core.Verdict.
-- It fills in where TSM has nothing: an item the player put in a TSM group is shown in that group, and the
-- catalog is asked only for items in no group (or in Base Group).
-- Everything that sorts or labels items by category (RT Tooltip, RT Bags, RT Setup's "Add item groups to TSM")
-- asks here; none of them has rules of its own.

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

local Catalog = {}
Core.Catalog = Catalog

-- The baseline's version (a date). It moves when a rule or a name changes, and it's remembered by RT Setup next
-- to the item groups it added to TSM, so a refresh can say what's new. It has nothing to do with the Preferred
-- settings' own version.
Catalog.VERSION = "2026-12-04"

-- The tree: top-level groups, in the order they're shown, each with its subgroups.
Catalog.TREE = {
  { name = "Bags", subgroups = { "Bags", "Quivers and Ammo Pouches" } },
  { name = "Consumables", subgroups = { "Bandages", "Elixirs", "Engineering Explosives", "First Aid", "Flasks",
    "Food and Drink", "Other Consumables", "Potions", "Scrolls" } },
  { name = "Enhancements", subgroups = { "Armor Kits", "Other Enhancements", "Weapon Oils",
    "Weapon and Armor Upgrades" } },
  { name = "Gear", subgroups = { "Accessories", "Cloth", "Leather", "Mail", "Plate", "Shields", "Weapons" } },
  { name = "Materials", subgroups = { "Bars", "Cloth and Bolts", "Cooking and Fish", "Elementals", "Enchanting",
    "Engineering Parts", "Gems and Pearls", "Herb Seeds", "Herbs", "Leather Hides Scales", "Ores",
    "Other Reagents", "Stone and Mining Extras", "Vendor and Processing Reagents" } },
  { name = "Recipes", subgroups = { "Alchemy", "Blacksmithing", "Books", "Cooking", "Enchanting", "Engineering",
    "First Aid", "Fishing", "Leatherworking", "Tailoring" } },
  { name = "Utility", subgroups = { "Ammunition", "Camping", "Class Reagents", "Crates and Writs",
    "Darkmoon and Turn-ins", "Engineering Devices", "Fishing Supplies", "Keys and Lockpicks", "Lockboxes", "Pets",
    "Profession Tools", "Reputation and Special Reagents", "Shirts" } },
}

-- The game's item classes and the subclasses the rules look at (the numbers GetItemInfoInstant returns)
local CLASS = { consumable = 0, container = 1, weapon = 2, gem = 3, armor = 4, reagent = 5, projectile = 6,
  tradeGoods = 7, enhancement = 8, recipe = 9, quiver = 11, key = 13, misc = 15 }

local function Path(top, sub)
  return sub and (top .. TSM.GROUP_SEPARATOR .. sub) or top
end

-- Every group path of the tree, in order: each top-level group, then its subgroups
---@return string[]
function Catalog.Paths()
  local paths = {}
  for _, top in ipairs(Catalog.TREE) do
    paths[#paths + 1] = top.name
    for _, sub in ipairs(top.subgroups) do paths[#paths + 1] = Path(top.name, sub) end
  end
  return paths
end

-- Whether a path is a group of the tree (a top-level group or one of its subgroups)
---@param path string|nil
---@return boolean
function Catalog.Has(path)
  for _, known in ipairs(Catalog.Paths()) do
    if known == path then return true end
  end
  return false
end

-- Which group an item's name points to (the first pattern that fits), or `default`. The game puts very different
-- things in one subclass (Metal & Stone holds bars, ores and stone), so those few go by name. name = nil (the
-- game hasn't loaded it yet) gives the default.
---@param rules { [1]: string, [2]: string }[] { Lua pattern, subgroup }
---@param name string|nil
---@param default string|nil
---@return string|nil
local function ByName(rules, name, default)
  if name then
    for _, rule in ipairs(rules) do
      if name:find(rule[1]) then return rule[2] end
    end
  end
  return default
end

local METAL_AND_STONE_NAMES = { { "Bar$", "Bars" }, { "Ingot$", "Bars" }, { "Ore$", "Ores" } }
-- (the stones are named in full: Healthstone and Soulstone are consumables, not weapon oils)
local ENHANCEMENT_NAMES = { { "Armor Kit", "Armor Kits" }, { "Oil$", "Weapon Oils" },
  { "Sharpening Stone$", "Weapon Oils" }, { "Weightstone$", "Weapon Oils" }, { "Whetstone$", "Weapon Oils" },
  { "Grinding Stone$", "Weapon Oils" }, { "Arcanum", "Weapon and Armor Upgrades" } }
local MISC_NAMES = { { "Lockbox", "Lockboxes" }, { "Box$", "Lockboxes" }, { "Footlocker", "Lockboxes" },
  { "Crate$", "Crates and Writs" }, { "Writ", "Crates and Writs" }, { "Lockpick", "Keys and Lockpicks" },
  { "Skeleton Key", "Keys and Lockpicks" }, { "Darkmoon", "Darkmoon and Turn-ins" } }

-- Consumable subclasses -> subgroup
local CONSUMABLE = { [1] = "Potions", [2] = "Elixirs", [3] = "Flasks", [4] = "Scrolls", [5] = "Food and Drink",
  [7] = "Bandages" }
-- Trade Goods subclasses that name their subgroup outright
local TRADE_GOODS = { [1] = { "Materials", "Engineering Parts" }, [2] = { "Consumables", "Engineering Explosives" },
  [3] = { "Utility", "Engineering Devices" }, [4] = { "Materials", "Gems and Pearls" },
  [5] = { "Materials", "Cloth and Bolts" }, [6] = { "Materials", "Leather Hides Scales" },
  [8] = { "Materials", "Cooking and Fish" }, [10] = { "Materials", "Elementals" },
  [12] = { "Materials", "Enchanting" }, [14] = { "Enhancements", "Weapon and Armor Upgrades" },
  [15] = { "Enhancements", "Weapon and Armor Upgrades" }, [0] = { "Materials", "Vendor and Processing Reagents" } }
-- Recipe subclasses (the profession) -> subgroup; Books is the plain book; the two professions the tree has no
-- subgroup for sit in Recipes itself
local RECIPE = { [0] = "Books", [1] = "Leatherworking", [2] = "Tailoring", [3] = "Engineering",
  [4] = "Blacksmithing", [5] = "Cooking", [6] = "Alchemy", [7] = "First Aid", [8] = "Enchanting", [9] = "Fishing" }
-- Armor subclasses -> subgroup (everything else that's worn goes by where it's worn, below)
local ARMOR = { [1] = "Cloth", [2] = "Leather", [3] = "Mail", [4] = "Plate", [6] = "Shields" }
-- Where an item is worn (the game's names) that sends it to Accessories whatever its armor type, and to Shirts
local ACCESSORY_SLOTS = { INVTYPE_FINGER = true, INVTYPE_NECK = true, INVTYPE_TRINKET = true, INVTYPE_CLOAK = true,
  INVTYPE_HOLDABLE = true, INVTYPE_RELIC = true }
local SHIRT_SLOTS = { INVTYPE_BODY = true, INVTYPE_TABARD = true }
local WEAPON_MISC, WEAPON_FISHING_POLE = 14, 20 -- (a pickaxe or hammer is a miscellaneous weapon)
local MISC_PET, MISC_MOUNT = 2, 5

-- The catalog path for an item the game described: info = { classID, subclassID, equipLoc, name } (any can be
-- nil). nil when the catalog has no place for it (quest items, money, a class it doesn't know).
---@param info { classID: number|nil, subclassID: number|nil, equipLoc: string|nil, name: string|nil }
---@return string|nil
function Catalog.PathFor(info)
  local classID, subclassID, equipLoc, name = info.classID, info.subclassID or 0, info.equipLoc, info.name
  if classID == CLASS.consumable then
    local sub = CONSUMABLE[subclassID]
    if sub then return Path("Consumables", sub) end
    -- (generic, Item Enhancement and Other: the oils and kits go by name, the rest are Other Consumables)
    local enhancement = ByName(ENHANCEMENT_NAMES, name, nil)
    if enhancement then return Path("Enhancements", enhancement) end
    if subclassID == 6 then return Path("Enhancements", "Other Enhancements") end
    return Path("Consumables", "Other Consumables")
  elseif classID == CLASS.enhancement then
    return Path("Enhancements", ByName(ENHANCEMENT_NAMES, name, "Other Enhancements"))
  elseif classID == CLASS.container then
    return Path("Bags", "Bags")
  elseif classID == CLASS.quiver then
    return Path("Bags", "Quivers and Ammo Pouches")
  elseif classID == CLASS.weapon then
    if subclassID == WEAPON_MISC then return Path("Utility", "Profession Tools") end
    if subclassID == WEAPON_FISHING_POLE then return Path("Utility", "Fishing Supplies") end
    return Path("Gear", "Weapons")
  elseif classID == CLASS.armor then
    if equipLoc and SHIRT_SLOTS[equipLoc] then return Path("Utility", "Shirts") end
    if equipLoc and ACCESSORY_SLOTS[equipLoc] then return Path("Gear", "Accessories") end
    if ARMOR[subclassID] then return Path("Gear", ARMOR[subclassID]) end
    -- (generic and cosmetic armor not worn in a slot above, and the class items: librams, idols, totems, sigils)
    return Path("Gear", "Accessories")
  elseif classID == CLASS.gem then
    return Path("Materials", "Gems and Pearls")
  elseif classID == CLASS.reagent then
    return Path("Utility", "Class Reagents")
  elseif classID == CLASS.projectile then
    return Path("Utility", "Ammunition")
  elseif classID == CLASS.tradeGoods then
    local fixed = TRADE_GOODS[subclassID]
    if fixed then return Path(fixed[1], fixed[2]) end
    if subclassID == 7 then return Path("Materials", ByName(METAL_AND_STONE_NAMES, name, "Stone and Mining Extras")) end
    if subclassID == 9 then return Path("Materials", ByName({ { "Seed", "Herb Seeds" } }, name, "Herbs")) end
    return Path("Materials", "Other Reagents")
  elseif classID == CLASS.recipe then
    return Path("Recipes", RECIPE[subclassID])
  elseif classID == CLASS.key then
    return Path("Utility", "Keys and Lockpicks")
  elseif classID == CLASS.misc then
    if subclassID == MISC_PET or subclassID == MISC_MOUNT then return Path("Utility", "Pets") end
    return Path("Utility", ByName(MISC_NAMES, name, nil))
  end
  return nil -- quest items, money, glyphs, tokens: nothing to file
end

-- What the game says about an item, without asking the server: { classID, subclassID, equipLoc, name }, or nil
-- when the game doesn't know the item. The name is there only once the game has loaded it.
---@param itemString string TSM's item string ("i:9292", "p:123")
---@return table|nil
function Catalog.InfoFor(itemString)
  local itemID = tonumber(type(itemString) == "string" and itemString:match("^i:(%d+)") or nil)
  if not (itemID and C_Item and C_Item.GetItemInfoInstant) then return nil end
  -- (the 4th return is where it's worn, the 6th and 7th its class and subclass)
  local _, _, _, equipLoc, _, classID, subclassID = C_Item.GetItemInfoInstant(itemID)
  if not classID then return nil end
  local name = C_Item.GetItemNameByID and C_Item.GetItemNameByID(itemID) or nil
  return { classID = classID, subclassID = subclassID, equipLoc = equipLoc, name = name }
end

-- The catalog path for an item (TSM's item string), or nil when it has none ("Consumables`Potions"). A pet
-- is in Utility > Pets.
---@param itemString string|nil
---@return string|nil
function Catalog.Path(itemString)
  if type(itemString) ~= "string" then return nil end
  if itemString:match("^p:") then return Path("Utility", "Pets") end
  local info = Catalog.InfoFor(itemString)
  return info and Catalog.PathFor(info) or nil
end

-- What to show for an item whose TSM group is `tsmGroup` (nil or "" = in none, or in Base Group): its catalog
-- path, or nil when it's in a real TSM group (that wins, always) or the catalog has nothing for it
---@param itemString string|nil
---@param tsmGroup string|nil
---@return string|nil
function Catalog.Category(itemString, tsmGroup)
  if tsmGroup and tsmGroup ~= "" then return nil end
  return Catalog.Path(itemString)
end

-- "Consumables > Potions" from "Consumables`Potions"
---@param path string
---@return string
function Catalog.Label(path)
  return TSM.FormatGroup(path)
end
