-- RoboToolsCore, back end: the recipes TSM has learned from your characters' profession windows, and the price
-- method it values a crafted item by, both read from TSM's saved data (the keys are in TSM.KEYS). TSM_API has no
-- call for either. Nothing is written. Who asks: Core.Recipes (Core/Engine/Recipes.lua), and nobody else.

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

local DESTROY_PRICE_DEFAULT = "dbmarket" -- TSM's own default for it
local CRAFTING = "Crafting" -- TSM's name for its crafting operations
local CHECK_SECONDS = 10 -- how often TSM's recipes are counted again: a newly opened profession shows up this soon
local MAX_LINKS = 10 -- how many operations a linked setting is followed through (TSM allows no loop)

---@class RoboTools.TSMRecipe
---@field spell string TSM's name for the recipe ("c:<spell>")
---@field mats { item: string, quantity: number }[] what one cast takes, in the items' own order
---@field makes number how many one cast makes
---@field hasCooldown boolean

-- Which recipes make an item, by TSM's names for them ({ [item string] = { spell, ... } }). Names only: a player can
-- have thousands of recipes, so one is read when its item is asked about.
local index = { crafts = nil, count = 0, checkedAt = 0, spells = nil }

--- One saved recipe in our words, or nil when it has no plain material (nothing to price)
local function ReadRecipe(spell, saved)
  if type(saved.mats) ~= "table" then
    return nil
  end

  local mats = {}
  for item, quantity in pairs(saved.mats) do
    -- (a plain item only: what an item can take on top, by choice or by quality, has a name of another shape)
    if type(item) == "string" and Core.Item.Key(item) and type(quantity) == "number" and quantity > 0 then
      mats[#mats + 1] = { item = item, quantity = quantity }
    end
  end

  if #mats == 0 then
    return nil
  end

  table.sort(mats, function(a, b) return a.item < b.item end)
  local makes = tonumber(saved.numResult) or 1
  return { spell = spell, mats = mats, makes = makes > 0 and makes or 1, hasCooldown = saved.hasCD and true or false }
end

local function CountOf(crafts)
  local count = 0
  for _ in pairs(crafts) do count = count + 1 end
  return count
end

--- Brings the index in step with TSM's saved recipes: made again only when there are more or fewer than before
local function RefreshIndex(crafts)
  local now = Core.Now()
  local isSame = index.spells ~= nil and index.crafts == crafts
  if isSame and now - index.checkedAt < CHECK_SECONDS then
    return
  end

  index.checkedAt = now
  local count = CountOf(crafts)
  if isSame and index.count == count then
    return
  end

  local spells = {}
  for spell, saved in pairs(crafts) do
    local item = type(saved) == "table" and saved.itemString
    if type(item) == "string" then
      local names = spells[item] or {}
      names[#names + 1] = spell
      spells[item] = names
    end
  end

  index.crafts, index.count, index.spells = crafts, count, spells
end

--- The recipes that make exactly this item string, in the order of their names
local function RecipesMaking(crafts, itemString)
  local recipes = {}
  for _, spell in ipairs(itemString and index.spells[itemString] or {}) do
    local saved = crafts[spell]
    local recipe = type(saved) == "table" and saved.itemString == itemString and ReadRecipe(tostring(spell), saved)
    if recipe then
      recipes[#recipes + 1] = recipe
    end
  end

  table.sort(recipes, function(a, b) return a.spell < b.spell end)
  return recipes
end

-- The recipes TSM knows that make an item, on this realm and faction (any of your characters'): the item as it is,
-- else its base item. {} when there are none.
---@param itemString string
---@return RoboTools.TSMRecipe[]
function TSM.RecipesFor(itemString)
  local crafts = TSM.FactionValue("crafts")
  if type(crafts) ~= "table" then
    return {}
  end

  RefreshIndex(crafts)
  local recipes = RecipesMaking(crafts, itemString)
  if #recipes > 0 then
    return recipes
  end

  return RecipesMaking(crafts, Core.Item.Key(itemString))
end

--- Whether TSM skips an operation for this character: it can be told to by character or by realm and faction
local function IsIgnored(operation)
  local realmFaction = Core.RealmFaction()
  local byPlayer, byRealm = operation.ignorePlayer, operation.ignoreFactionrealm
  return type(byPlayer) == "table" and byPlayer[Core.PlayerFullName() .. " - " .. realmFaction] and true
    or type(byRealm) == "table" and byRealm[realmFaction] and true
    or false
end

--- An operation's setting, from the operation it is linked to when the player linked it
local function OperationSetting(operations, operation, setting)
  for _ = 1, MAX_LINKS do
    local links = operation.relationships
    local target = type(links) == "table" and operations[links[setting]]
    if type(target) ~= "table" then
      break
    end

    operation = target
  end

  return operation[setting]
end

--- The first of a group's Crafting operations TSM would use for this character, or nil
local function CraftingOperation(operations, itemString)
  local groups = TSM.ProfileTable("groups")
  if not groups then
    return nil
  end

  local path = TSM.GroupPath(itemString)
  local group = groups[path and (TSM.SavedGroupPath(path) or path) or ""] -- ("" = Base Group: an ungrouped item)
  local names = type(group) == "table" and group[CRAFTING]
  if type(names) ~= "table" then
    return nil
  end

  for _, name in ipairs(names) do
    local operation = operations[name]
    if type(operation) == "table" and not IsIgnored(operation) then
      return operation
    end
  end

  return nil
end

-- The price string TSM values what an item breaks down into by (its destroy value is made of these): the player's, else
-- TSM's default
---@return string
function TSM.DestroyPriceMethod()
  local method = TSM.Global("destroyPriceMethod")
  return type(method) == "string" and method ~= "" and method or DESTROY_PRICE_DEFAULT
end

-- The price string TSM values a crafting material by when the player gave that one no price of its own, or nil when
-- TSM doesn't say. TSM's matprice only answers for a material of a recipe TSM knows; this one answers for any item.
---@return string|nil
function TSM.MatPriceMethod()
  local method = TSM.Global("matPriceMethod")
  return type(method) == "string" and method ~= "" and method or nil
end

-- The price string TSM values a crafted item by (its profit is that less the cost): the item's Crafting operation's
-- own when it has one, else TSM's default. nil when TSM says neither.
---@param itemString string
---@return string|nil
function TSM.CraftPriceMethod(itemString)
  local saved = TSM.SetupPart("operations")
  local operations = type(saved) == "table" and saved[CRAFTING]
  local operation = type(operations) == "table" and CraftingOperation(operations, itemString)
  local own = operation and OperationSetting(operations, operation, "craftPriceMethod")
  if type(own) == "string" and own ~= "" then
    return own
  end

  local default = TSM.Global("craftPriceMethod")
  return type(default) == "string" and default ~= "" and default or nil
end
