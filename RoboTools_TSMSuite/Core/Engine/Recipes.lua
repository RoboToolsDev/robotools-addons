-- RoboToolsCore, back end: Core.Recipes, the one door to what it takes to craft an item. The recipes are the ones TSM
-- learned from your characters' profession windows (TSM.RecipesFor); only for an item TSM has none for, RoboTools' own
-- book answers (Core.RecipeBook), never a mix of both. Nothing here draws, prints or writes.

local _, ns = ...
local Core = ns.Core
local TSM, Prices = Core.TSM, Core.Prices

local Recipes = {}
Core.Recipes = Recipes

local COST_SOURCE = "crafting" -- TSM's price source for the cheapest way to craft one of an item
local MAT_SOURCE = "matprice" -- TSM's price source for a material, by the player's own material price method

---@class RoboTools.Craft
---@field cost number|nil what one costs to craft, in copper (nil: a material has no price)
---@field value number|nil what one is worth crafted, by the player's own craft value method
---@field profit number|nil value less cost
---@field mats { item: string, quantity: number, price: number|nil }[] for ONE of the item (a fraction when a cast
---  makes more than one), price = one material's price; empty when no single recipe can be named

-- A recipe's cost for one of the item, or nil when a material has no price
local function RecipeCost(recipe, priceOf)
  local total = 0
  for _, mat in ipairs(recipe.mats) do
    local price = priceOf(mat.item)
    if not price then return nil end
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
      if not recipe.hasCooldown then plain, only = plain + 1, recipe end
      local cost = RecipeCost(recipe, priceOf)
      if cost and (not bestCost or cost < bestCost) then best, bestCost = recipe, cost end
    end
  end
  return best or (plain == 1 and only) or nil
end

-- What it takes to craft one of an item, or nil when none of your characters' recipes makes it
---@param itemString string|nil
---@return RoboTools.Craft|nil
function Recipes.For(itemString)
  if type(itemString) ~= "string" then return nil end
  local recipes, matMethod = TSM.RecipesFor(itemString), nil
  local isFromBook = #recipes == 0
  if isFromBook then
    -- (TSM's matprice may not know a material of a recipe TSM doesn't have: its default method prices those)
    recipes, matMethod = Core.RecipeBook.RecipesFor(itemString), TSM.MatPriceMethod()
    if #recipes == 0 then return nil end
  end
  local prices = {}
  local function PriceOf(item)
    if prices[item] == nil then
      prices[item] = Prices.Provided(MAT_SOURCE, item) or matMethod and Prices.Provided(matMethod, item) or false
    end
    return prices[item] or nil
  end
  local recipe, mats = PickRecipe(recipes, PriceOf), {}
  if isFromBook and not recipe then
    -- (the only recipe still says what's needed; with several and no cost there is nothing to show, and TSM has
    -- nothing on the item either)
    if #recipes > 1 then return nil end
    recipe = recipes[1]
  end
  if recipe then
    for _, mat in ipairs(recipe.mats) do
      mats[#mats + 1] = { item = mat.item, quantity = mat.quantity / recipe.makes, price = PriceOf(mat.item) }
    end
  end
  -- (TSM has no crafting cost for a recipe it doesn't know: the book's is its materials added up)
  local cost
  if isFromBook then
    cost = recipe and RecipeCost(recipe, PriceOf)
  else
    cost = Prices.Provided(COST_SOURCE, itemString)
  end
  local method = cost and TSM.CraftPriceMethod(itemString)
  local value = method and Prices.Provided(method, itemString) or nil
  return { cost = cost, value = value, profit = value and value - cost or nil, mats = mats }
end
