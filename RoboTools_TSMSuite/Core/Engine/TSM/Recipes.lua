--[[
  The recipes TSM learned from your characters' profession windows, and the prices it values crafts and mats by.
  They're read from TSM's saved data, since TSM_API has no call for either. Nothing is written.
]]

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

local DESTROY_PRICE_DEFAULT = "dbmarket" -- TSM's own default for it
local CRAFTING = "Crafting" -- TSM's name for its crafting operations
local CHECK_SECONDS = 10 -- how often TSM's recipes are counted again, so how soon a new one shows up
local MAX_LINKS = 10 -- how many links a setting is followed through, in case they loop

---@class RoboTools.TSMRecipe
---@field spell string TSM's name for the recipe ("c:<spell>")
---@field mats { item: string, quantity: number }[] what one cast takes, in the items' own order
---@field makes number how many one cast makes
---@field hasCooldown boolean

-- Which recipes make an item: spells = { [item string] = { spell, ... } }. Only names, since there can be thousands
local index = { crafts = nil, count = 0, checkedAt = 0, spells = nil }

--- Read a saved recipe, or nil when it has no plain material to price
local function ReadRecipe(spell, saved)
  if type(saved.mats) ~= "table" then
    return nil
  end

  local mats = {}
  for item, quantity in pairs(saved.mats) do
    -- Plain items only. What a recipe can take on top, by choice or by quality, has a name of another shape
    if type(item) == "string" and Core.Item.GetKey(item) and type(quantity) == "number" and quantity > 0 then
      mats[#mats + 1] = { item = item, quantity = quantity }
    end
  end

  if #mats == 0 then
    return nil
  end

  table.sort(mats, function(a, b) return a.item < b.item end)
  local makesCount = tonumber(saved.numResult) or 1
  return {
    spell = spell,
    mats = mats,
    makes = makesCount > 0 and makesCount or 1,
    hasCooldown = saved.hasCD and true or false,
  }
end

local function CountRecipes(crafts)
  local count = 0
  for _ in pairs(crafts) do count = count + 1 end
  return count
end

--- Rebuild the index when TSM has more or fewer recipes than before
local function RefreshIndex(crafts)
  local now = Core.GetNow()
  local isSame = index.spells ~= nil and index.crafts == crafts
  if isSame and now - index.checkedAt < CHECK_SECONDS then
    return
  end

  index.checkedAt = now
  local count = CountRecipes(crafts)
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

--- Get the recipes that make exactly this item string, sorted by name
local function GetRecipesMaking(crafts, itemString)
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

--- Get the recipes TSM knows for an item on this realm and faction, or else for its base item
---@param itemString string
---@return RoboTools.TSMRecipe[]
function TSM.GetRecipesFor(itemString)
  local crafts = TSM.GetFactionValue("crafts")
  if type(crafts) ~= "table" then
    return {}
  end

  RefreshIndex(crafts)
  local recipes = GetRecipesMaking(crafts, itemString)
  if #recipes > 0 then
    return recipes
  end

  return GetRecipesMaking(crafts, Core.Item.GetKey(itemString))
end

--- Check whether TSM skips an operation for this character. It can skip one by character, or by realm and faction
local function IsIgnored(operation)
  local realmFaction = Core.GetRealmFaction()
  local byPlayer, byRealm = operation.ignorePlayer, operation.ignoreFactionrealm
  if type(byPlayer) == "table" and byPlayer[Core.GetPlayerFullName() .. " - " .. realmFaction] then
    return true
  end

  return type(byRealm) == "table" and byRealm[realmFaction] and true or false
end

--- Get an operation's setting, from the operation it's linked to when the player linked it
local function GetOperationSetting(operations, operation, setting)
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

--- Get the first Crafting operation of an item's group that TSM would use for this character
local function GetCraftingOperation(operations, itemString)
  local groups = TSM.GetProfileTable("groups")
  if not groups then
    return nil
  end

  local path = TSM.GetGroupPath(itemString)
  local savedPath = "" -- the Base Group, for an item with no group
  if path then
    savedPath = TSM.GetSavedGroupPath(path) or path
  end

  local group = groups[savedPath]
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

--- Get the price string TSM uses for the mats an item breaks down into
---@return string
function TSM.GetDestroyPriceMethod()
  local method = TSM.GetGlobal("destroyPriceMethod")
  return type(method) == "string" and method ~= "" and method or DESTROY_PRICE_DEFAULT
end

--- Get TSM's default price string for a mat. It works for any item. TSM's matprice only knows mats of known recipes
---@return string|nil
function TSM.GetMatPriceMethod()
  local method = TSM.GetGlobal("matPriceMethod")
  return type(method) == "string" and method ~= "" and method or nil
end

--- Get the price string TSM values a crafted item by: its Crafting operation's own, else TSM's default
---@param itemString string
---@return string|nil
function TSM.GetCraftPriceMethod(itemString)
  local saved = TSM.GetSetupPart("operations")
  local operations = type(saved) == "table" and saved[CRAFTING]
  local operation = type(operations) == "table" and GetCraftingOperation(operations, itemString)
  local ownMethod = operation and GetOperationSetting(operations, operation, "craftPriceMethod")
  if type(ownMethod) == "string" and ownMethod ~= "" then
    return ownMethod
  end

  local default = TSM.GetGlobal("craftPriceMethod")
  return type(default) == "string" and default ~= "" and default or nil
end
