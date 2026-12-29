--[[
  What it takes to craft an item. RoboTools' own table (Core.RecipeTable) answers first. Only for an item it doesn't
  have do the recipes TSM learned from your characters' profession windows, never a mix of both. The prices are TSM's.
]]

local _, ns = ...
local Core = ns.Core
local Item, TSM, Prices = Core.Item, Core.TSM, Core.Prices

local Recipes = {}
Core.Recipes = Recipes

local COST_SOURCE = "crafting" -- TSM's price for the cheapest way to craft one of an item
local MAT_SOURCE = "matprice" -- TSM's price for a material, by the player's own material price method

---@class RoboTools.Craft
---@field cost number|nil what one costs to craft, in copper (nil: a material has no price)
---@field value number|nil what one is worth crafted, by the player's own craft value method
---@field profit number|nil value less cost
---@field mats { item: string, quantity: number, price: number|nil }[] for ONE of the item (a fraction when a cast
---  makes more than one), price = one material's price; empty when no one recipe of TSM's can be named

--- Add up a recipe's cost for one of the item, or nil when a material has no price
local function CalculateRecipeCost(recipe, priceOf)
  local total = 0
  for _, mat in ipairs(recipe.mats) do
    local price = priceOf(mat.item)
    if not price then
      return nil
    end

    total = total + price * mat.quantity
  end

  return total / recipe.makes
end

--- Pick the recipe TSM's cost is about: the cheapest without a cooldown, or one with it when it's the only recipe
local function PickRecipe(recipes, priceOf)
  -- plainCount = how many have no cooldown, onlyRecipe = the last of them
  local bestRecipe, bestCost, plainCount, onlyRecipe = nil, nil, 0, nil
  for _, recipe in ipairs(recipes) do
    if not recipe.hasCooldown or #recipes == 1 then
      if not recipe.hasCooldown then
        plainCount, onlyRecipe = plainCount + 1, recipe
      end

      local cost = CalculateRecipeCost(recipe, priceOf)
      if cost and (not bestCost or cost < bestCost) then
        bestRecipe, bestCost = recipe, cost
      end
    end
  end

  -- With no cost at all, the only recipe without a cooldown: its materials still say what's needed
  return bestRecipe or (plainCount == 1 and onlyRecipe) or nil
end

--- List our own table's recipes for an item, oldest first
local function GetOwnRecipes(itemString)
  local recipes, itemID = {}, Item.GetItemID(itemString)
  if not itemID then
    return recipes
  end

  -- An entry: " <item ID>=<how many it makes>[c]:<mat's item ID>*<how many>,...", with a c when it has a cooldown
  local text, searchText = Core.RecipeTable.ENTRIES, (" %d="):format(itemID)
  local _, foundAt = text:find(searchText, 1, true)
  while foundAt do
    local makesText, cooldown, matText = text:match("^([%d%.]+)(c?):(%S+)", foundAt + 1)
    local mats = {}
    for mat, quantity in matText:gmatch("(%d+)%*(%d+)") do
      mats[#mats + 1] = { item = Item.GetKey(tonumber(mat)), quantity = tonumber(quantity) }
    end

    recipes[#recipes + 1] = { mats = mats, makes = tonumber(makesText), hasCooldown = cooldown == "c" }
    _, foundAt = text:find(searchText, foundAt, true)
  end

  return recipes
end

--- Pick which of our own recipes to show: the cheapest without a cooldown, or the cheapest when they all have one
local function PickOwn(recipes, priceOf)
  local plainRecipes = {}
  for _, recipe in ipairs(recipes) do
    if not recipe.hasCooldown then
      plainRecipes[#plainRecipes + 1] = recipe
    end
  end

  if #plainRecipes == 0 then
    plainRecipes = recipes
  end

  -- With no cost to go by the oldest: what an item is made of always shows
  local bestRecipe, bestCost = plainRecipes[1], nil
  for _, recipe in ipairs(plainRecipes) do
    local cost = CalculateRecipeCost(recipe, priceOf)
    if cost and (not bestCost or cost < bestCost) then
      bestRecipe, bestCost = recipe, cost
    end
  end

  return bestRecipe
end

--- Work out what it takes to craft one of an item, or nil when no recipe we know makes it
---@param itemString string|nil
---@return RoboTools.Craft|nil
function Recipes.CalculateCraft(itemString)
  if type(itemString) ~= "string" then
    return nil
  end

  local recipes = GetOwnRecipes(itemString)
  local isOwn = #recipes > 0
  if not isOwn then
    recipes = TSM.GetRecipesFor(itemString)
  end

  if #recipes == 0 then
    return nil
  end

  -- TSM's matprice may not know a material of a recipe TSM doesn't have: its default method prices those
  local matMethod = isOwn and TSM.GetMatPriceMethod()
  local prices = {}
  local function GetMatPrice(item)
    if prices[item] == nil then
      prices[item] = Prices.GetProvidedValue(MAT_SOURCE, item)
        or matMethod and Prices.GetProvidedValue(matMethod, item)
        or false
    end
    return prices[item] or nil
  end

  local recipe, mats = (isOwn and PickOwn or PickRecipe)(recipes, GetMatPrice), {}
  if recipe then
    for _, mat in ipairs(recipe.mats) do
      mats[#mats + 1] = { item = mat.item, quantity = mat.quantity / recipe.makes, price = GetMatPrice(mat.item) }
    end
  end

  -- Our own recipe's cost is its materials added up, so the rows always make the total
  local cost
  if isOwn then
    cost = CalculateRecipeCost(recipe, GetMatPrice)
  else
    cost = Prices.GetProvidedValue(COST_SOURCE, itemString)
  end

  local method = cost and TSM.GetCraftPriceMethod(itemString)
  local value = method and Prices.GetProvidedValue(method, itemString) or nil
  return { cost = cost, value = value, profit = value and value - cost or nil, mats = mats }
end
