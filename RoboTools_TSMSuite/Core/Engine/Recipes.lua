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
local function CalculateRecipeCost(recipe, getPrice)
  local total = 0
  for _, mat in ipairs(recipe.mats) do
    local price = getPrice(mat.item)
    if not price then
      return nil
    end

    total = total + price * mat.quantity
  end

  return total / recipe.makes
end

--- Find the recipe that costs least, or nil when none has a cost
local function FindCheapestRecipe(recipes, getPrice, canHaveCooldown)
  local bestRecipe, bestCost = nil, nil
  for _, recipe in ipairs(recipes) do
    if canHaveCooldown or not recipe.hasCooldown then
      local cost = CalculateRecipeCost(recipe, getPrice)
      if cost and (not bestCost or cost < bestCost) then
        bestRecipe, bestCost = recipe, cost
      end
    end
  end

  return bestRecipe
end

--- Find the recipe without a cooldown, or nil when there's none or more than one
local function FindOnlyPlainRecipe(recipes)
  local plainCount, onlyRecipe = 0, nil
  for _, recipe in ipairs(recipes) do
    if not recipe.hasCooldown then
      plainCount, onlyRecipe = plainCount + 1, recipe
    end
  end

  if plainCount == 1 then
    return onlyRecipe
  end
end

--- Find the recipe TSM's cost is about: the cheapest without a cooldown, or one with it when it's the only recipe
local function FindTSMRecipe(recipes, getPrice)
  -- With no cost at all, the only recipe without a cooldown: its materials still say what's needed
  return FindCheapestRecipe(recipes, getPrice, #recipes == 1) or FindOnlyPlainRecipe(recipes)
end

--- List our own table's recipes for an item, oldest first
local function GetOwnRecipes(itemString)
  local recipes, itemID = {}, Item.GetItemID(itemString)
  if not itemID then
    return recipes
  end

  -- An entry: " <item ID>=<how many it makes>[c]:<mat's item ID>*<how many>,...", with a c when it has a cooldown
  local entries, searchText = Core.RecipeTable.ENTRIES, (" %d="):format(itemID)
  local _, foundAt = entries:find(searchText, 1, true)
  while foundAt do
    local makesText, cooldown, matText = entries:match("^([%d%.]+)(c?):(%S+)", foundAt + 1)
    local mats = {}
    for matID, quantity in matText:gmatch("(%d+)%*(%d+)") do
      mats[#mats + 1] = { item = Item.GetKey(tonumber(matID)), quantity = tonumber(quantity) }
    end

    recipes[#recipes + 1] = { mats = mats, makes = tonumber(makesText), hasCooldown = cooldown == "c" }
    _, foundAt = entries:find(searchText, foundAt, true)
  end

  return recipes
end

--- Pick which of our own recipes to show: the cheapest without a cooldown, or the cheapest when they all have one
local function PickOwnRecipe(recipes, getPrice)
  local plainRecipes = {}
  for _, recipe in ipairs(recipes) do
    if not recipe.hasCooldown then
      plainRecipes[#plainRecipes + 1] = recipe
    end
  end

  if #plainRecipes == 0 then
    plainRecipes = recipes
  end

  -- With no cost at all, the oldest one: what an item is made of always shows
  local canHaveCooldown = true -- the list is only those without one, unless they all have one
  return FindCheapestRecipe(plainRecipes, getPrice, canHaveCooldown) or plainRecipes[1]
end

--[[
  Make a function that gives a material's price, asked for once per material
  isOwn = the recipe is from our table: TSM's matprice may not know a material of a recipe TSM doesn't have, so its
  default method prices those
]]
local function CreateMatPriceReader(isOwn)
  local matMethod = isOwn and TSM.GetMatPriceMethod()
  local prices = {}
  return function(item)
    if prices[item] == nil then
      local price = Prices.GetProvidedValue(MAT_SOURCE, item)
      if not price and matMethod then
        price = Prices.GetProvidedValue(matMethod, item)
      end

      prices[item] = price or false
    end

    return prices[item] or nil
  end
end

--- List a recipe's materials for one of the item, with their prices. Empty without a recipe
local function ListCraftMats(recipe, getPrice)
  local mats = {}
  if recipe then
    for _, mat in ipairs(recipe.mats) do
      mats[#mats + 1] = { item = mat.item, quantity = mat.quantity / recipe.makes, price = getPrice(mat.item) }
    end
  end

  return mats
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

  local getMatPrice = CreateMatPriceReader(isOwn)
  local pickRecipe = FindTSMRecipe
  if isOwn then
    pickRecipe = PickOwnRecipe
  end

  local recipe = pickRecipe(recipes, getMatPrice)
  local mats = ListCraftMats(recipe, getMatPrice)

  -- Our own recipe's cost is its materials added up, so the rows always make the total
  local cost
  if isOwn then
    cost = CalculateRecipeCost(recipe, getMatPrice)
  else
    cost = Prices.GetProvidedValue(COST_SOURCE, itemString)
  end

  local method = cost and TSM.GetCraftPriceMethod(itemString)
  local value = method and Prices.GetProvidedValue(method, itemString) or nil
  local profit = nil
  if value then
    profit = value - cost
  end

  return { cost = cost, value = value, profit = profit, mats = mats }
end
