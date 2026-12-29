-- RoboToolsCore, back end: Core.Recipes, the one door to what it takes to craft an item. RoboTools' own table answers
-- first (Core.RecipeTable: every recipe the game has, whoever can make it). Only for an item it doesn't have, one newer
-- than the table, the recipes TSM learned from your characters' profession windows do (TSM.RecipesFor), never a mix of
-- both. The prices are TSM's either way. Nothing here draws, prints or writes.

local _, ns = ...
local Core = ns.Core
local Item, TSM, Prices = Core.Item, Core.TSM, Core.Prices

local Recipes = {}
Core.Recipes = Recipes

local COST_SOURCE = "crafting" -- TSM's price source for the cheapest way to craft one of an item
local MAT_SOURCE = "matprice" -- TSM's price source for a material, by the player's own material price method

---@class RoboTools.Craft
---@field cost number|nil what one costs to craft, in copper (nil: a material has no price)
---@field value number|nil what one is worth crafted, by the player's own craft value method
---@field profit number|nil value less cost
---@field mats { item: string, quantity: number, price: number|nil }[] for ONE of the item (a fraction when a cast
---  makes more than one), price = one material's price; empty when no one recipe of TSM's can be named

--- A recipe's cost for one of the item, or nil when a material has no price
local function RecipeCost(recipe, priceOf)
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

-- The recipe the cost is about, as TSM picks it: the cheapest one without a cooldown; one with a cooldown only when
-- it is the only way to make the item. With no cost at all, the only recipe without a cooldown (its materials still
-- say what's needed), else nil.
local function PickRecipe(recipes, priceOf)
  local best, bestCost, plain, only = nil, nil, 0, nil -- (plain = how many have no cooldown; only = the last of them)
  for _, recipe in ipairs(recipes) do
    if not recipe.hasCooldown or #recipes == 1 then
      if not recipe.hasCooldown then
        plain, only = plain + 1, recipe
      end

      local cost = RecipeCost(recipe, priceOf)
      if cost and (not bestCost or cost < bestCost) then
        best, bestCost = recipe, cost
      end
    end
  end

  return best or (plain == 1 and only) or nil
end

-- Our own table's recipes for an item, oldest first, {} when it has none. An entry of the table (RecipeTable.lua):
-- " <item ID>=<how many it makes>[c]:<mat's item ID>*<how many>,..." with a c when the recipe has a cooldown.
local function OwnRecipes(itemString)
  local recipes, itemID = {}, Item.ItemID(itemString)
  if not itemID then
    return recipes
  end

  local text, wanted = Core.RecipeTable.ENTRIES, (" %d="):format(itemID)
  local _, found = text:find(wanted, 1, true)
  while found do
    local makes, cooldown, matText = text:match("^([%d%.]+)(c?):(%S+)", found + 1)
    local mats = {}
    for mat, quantity in matText:gmatch("(%d+)%*(%d+)") do
      mats[#mats + 1] = { item = Item.Key(tonumber(mat)), quantity = tonumber(quantity) }
    end

    recipes[#recipes + 1] = { mats = mats, makes = tonumber(makes), hasCooldown = cooldown == "c" }
    _, found = text:find(wanted, found, true)
  end

  return recipes
end

-- Which of our own recipes to show: the cheapest without a cooldown, or the cheapest when they all have one. With no
-- cost to go by, the oldest: what an item is made of always shows.
local function PickOwn(recipes, priceOf)
  local plain = {}
  for _, recipe in ipairs(recipes) do
    if not recipe.hasCooldown then
      plain[#plain + 1] = recipe
    end
  end

  if #plain == 0 then
    plain = recipes
  end

  local best, bestCost = plain[1], nil
  for _, recipe in ipairs(plain) do
    local cost = RecipeCost(recipe, priceOf)
    if cost and (not bestCost or cost < bestCost) then
      best, bestCost = recipe, cost
    end
  end

  return best
end

-- What it takes to craft one of an item, or nil when no recipe we know makes it
---@param itemString string|nil
---@return RoboTools.Craft|nil
function Recipes.For(itemString)
  if type(itemString) ~= "string" then
    return nil
  end

  local recipes = OwnRecipes(itemString)
  local isOwn = #recipes > 0
  if not isOwn then
    recipes = TSM.RecipesFor(itemString)
  end

  if #recipes == 0 then
    return nil
  end

  -- (TSM's matprice may not know a material of a recipe TSM doesn't have: its default method prices those)
  local matMethod = isOwn and TSM.MatPriceMethod()
  local prices = {}
  local function PriceOf(item)
    if prices[item] == nil then
      prices[item] = Prices.Provided(MAT_SOURCE, item) or matMethod and Prices.Provided(matMethod, item) or false
    end
    return prices[item] or nil
  end

  local recipe, mats = (isOwn and PickOwn or PickRecipe)(recipes, PriceOf), {}
  if recipe then
    for _, mat in ipairs(recipe.mats) do
      mats[#mats + 1] = { item = mat.item, quantity = mat.quantity / recipe.makes, price = PriceOf(mat.item) }
    end
  end

  -- (our own recipe's cost is its materials added up, so the rows always make the total)
  local cost
  if isOwn then
    cost = RecipeCost(recipe, PriceOf)
  else
    cost = Prices.Provided(COST_SOURCE, itemString)
  end

  local method = cost and TSM.CraftPriceMethod(itemString)
  local value = method and Prices.Provided(method, itemString) or nil
  return { cost = cost, value = value, profit = value and value - cost or nil, mats = mats }
end
