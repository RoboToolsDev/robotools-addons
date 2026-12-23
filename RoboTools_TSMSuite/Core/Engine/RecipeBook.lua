-- RoboToolsCore, back end: Core.RecipeBook, RoboTools' own record of what your characters can craft. It fills when a
-- character opens a profession window and is read only for an item TSM has no recipe for (Core.Recipes.For asks, and
-- nobody else). Only the player's own profession counts, and the window's filters are never touched. The Suite says
-- where it is saved. Nothing here draws, prints or writes to TSM.

local _, ns = ...
local Core = ns.Core

local PROFESSION_PLACES = 7 -- how many the game's profession list has: two main ones and five others

local RecipeBook = {}
Core.RecipeBook = RecipeBook

---@class RoboTools.BookRecipe
---@field spell string "c:<recipe ID>", the way TSM names a recipe
---@field mats { item: string, quantity: number }[] what one cast takes, in the items' own order
---@field makes number how many one cast makes, on average
---@field hasCooldown boolean

local getStore -- fn() -> the saved table, or nil before login

-- The Suite offers where the book is saved (called once when the Suite loads)
---@param get fun(): table|nil
function RecipeBook.UseStore(get)
  getStore = get
end

-- Whether the profession window shows the player's own profession, with its data all there
local function IsOwnAndReady()
  local trade = C_TradeSkillUI
  if not trade or not trade.GetAllRecipeIDs then return false end
  if not C_TradeSkillUI.IsTradeSkillReady() or C_TradeSkillUI.IsDataSourceChanging() then return false end
  return not (C_TradeSkillUI.IsNPCCrafting() or C_TradeSkillUI.IsTradeSkillLinked()
    or C_TradeSkillUI.IsTradeSkillGuild() or C_TradeSkillUI.IsTradeSkillGuildMember() or C_TradeSkillUI.IsRuneforging())
end

-- Whether the game says a recipe has a cooldown: one running, a daily one, one by charges, or the spell's own (that
-- one is there when it isn't running, too)
local function HasCooldown(recipeID)
  local secondsLeft, isDaily, _, mostCharges = C_TradeSkillUI.GetRecipeCooldown(recipeID)
  local own = GetSpellBaseCooldown and GetSpellBaseCooldown(recipeID)
  return secondsLeft ~= nil or isDaily == true or (mostCharges or 0) > 0 or (own or 0) > 0
end

-- The character's professions as the game lists them: { [skill line] = true }, {} when it says nothing (yet)
local function ListedProfessions()
  local listed = {}
  -- (any place can be nil: a character with one profession and Cooking has gaps)
  local places = { GetProfessions() }
  for place = 1, PROFESSION_PLACES do
    local skillLine = places[place] and select(7, GetProfessionInfo(places[place]))
    if skillLine then listed[skillLine] = true end
  end
  return listed
end

-- The book's recipes that make an item, any of your characters' on this realm and faction. {} when there are none.
---@param itemString string|nil
---@return RoboTools.BookRecipe[]
function RecipeBook.RecipesFor(itemString)
  return {}
end

-- (the scan goes here)
Core.RegisterEvent(RecipeBook, "TRADE_SKILL_LIST_UPDATE", function()
  if not IsOwnAndReady() or not next(ListedProfessions()) then return end
  for _, recipeID in ipairs(C_TradeSkillUI.GetAllRecipeIDs()) do HasCooldown(recipeID) end
end, "saving your profession's recipes")
