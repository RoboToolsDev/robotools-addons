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
-- This session: the recipes whose item and mats were read (a recipe's never change while you play), the ones read and
-- left out of the book, the professions the game's list had, and whether a scan waits for the next frame
local wasRead, isLeftOut, wasListed, isScanWaiting = {}, {}, {}, false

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
-- one is there when it isn't running, too). nil when the game keeps any of it secret right now.
local function HasCooldown(recipeID)
  local secondsLeft, isDaily, _, mostCharges = C_TradeSkillUI.GetRecipeCooldown(recipeID)
  local own = GetSpellBaseCooldown and GetSpellBaseCooldown(recipeID)
  for _, value in pairs({ secondsLeft, isDaily, mostCharges, own }) do
    if Core.Readable(value) == nil then return nil end
  end
  return (secondsLeft or 0) > 0 or isDaily == true or (mostCharges or 0) > 0 or (own or 0) > 0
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

-- This character's saved professions, { [profession ID] = profession }: an empty table when there are none yet (Save
-- puts it in its place), nil before login
local function OwnProfessions()
  local saved = getStore and getStore()
  if type(saved) ~= "table" then return nil end
  local characters = saved[Core.RealmFaction()]
  return characters and characters[Core.PlayerFullName()] or {}
end

local function Save(professions)
  local saved, realmFaction = getStore(), Core.RealmFaction()
  saved[realmFaction] = saved[realmFaction] or {}
  saved[realmFaction][Core.PlayerFullName()] = professions
end

-- A recipe's mats, { [base item string] = how many }. nil and true when one it can't do without isn't one plain item
-- with one amount (a currency, a choice of several): a cost without it would be too low. nil and false when a slot is
-- still empty: the game hasn't loaded it yet.
local function ReadMats(slots)
  local mats = {}
  for _, slot in ipairs(slots) do
    if slot.required or slot.reagentType == Enum.CraftingReagentType.Basic then
      local reagents, quantity = slot.reagents or {}, slot.quantityRequired or 0
      if #reagents == 0 then return nil, false end
      local item = #reagents == 1 and reagents[1].itemID and Core.Item.Key(reagents[1].itemID)
      local isVaried = slot.variableQuantities and #slot.variableQuantities > 0
      if not item or quantity <= 0 or isVaried then return nil, true end
      mats[item] = (mats[item] or 0) + quantity
    end
  end
  return next(mats) and mats or nil, true
end

-- What a recipe makes and takes, as the book saves it (its cooldown comes after). nil and true when it has no place in
-- the book (an enchant makes no item); nil and false when the game hasn't loaded it all yet.
local function ReadRecipe(recipeID)
  local schematic = C_TradeSkillUI.GetRecipeSchematic(recipeID, false)
  if not schematic then return nil, false end
  if schematic.recipeType ~= Enum.TradeskillRecipeType.Item then return nil, true end
  local slots = schematic.reagentSlotSchematics
  if not schematic.outputItemID or not slots or #slots == 0 then return nil, false end
  local mats, isLoaded = ReadMats(slots)
  if not mats then return nil, isLoaded end
  local least = schematic.quantityMin or 1
  return { item = Core.Item.Key(schematic.outputItemID), least = least, most = schematic.quantityMax or least,
    mats = mats }
end

-- Takes out the character's professions the game's list no longer has. Only ones it had when they were saved (a
-- window can have an ID of its own), and never on an empty list. had = only the ones in here, or nil for all.
local function DropUnlearned(professions, listed, had)
  if not next(listed) then return end
  for professionID, profession in pairs(professions) do
    if profession.isListed and not listed[professionID] and (not had or had[professionID]) then
      professions[professionID] = nil
    end
  end
end

-- Remembers what the game's list has, to tell a dropped profession from a list that is still loading
local function NoteListed(listed)
  for professionID in pairs(listed) do wasListed[professionID] = true end
end

-- The open profession's recipes: { [recipe ID] = as saved }, and whether the game had all of them loaded. before = the
-- ones saved now. nil when the character knows none.
local function ReadRecipes(before)
  local recipes, isComplete, hasLearned = {}, true, false
  for _, recipeID in ipairs(C_TradeSkillUI.GetAllRecipeIDs() or {}) do
    local info, saved = C_TradeSkillUI.GetRecipeInfo(recipeID), before[recipeID]
    if not info then
      isComplete = false
    elseif info.learned then
      hasLearned = true
      local recipe = wasRead[recipeID] and saved
      if not recipe and not isLeftOut[recipeID] then
        recipe, isLeftOut[recipeID] = ReadRecipe(recipeID)
        if not recipe and not isLeftOut[recipeID] then isComplete = false end
      end
      local hasCooldown = recipe and (saved and saved.hasCooldown or HasCooldown(recipeID))
      if hasCooldown == nil and recipe then
        recipe, isComplete = nil, false -- (its saved copy stays, and the next scan asks again)
      end
      if recipe then
        -- (once seen, a cooldown stays: the game may only tell while it runs, and without it the cost could be too low)
        recipes[recipeID] = { item = recipe.item, least = recipe.least, most = recipe.most, mats = recipe.mats,
          hasCooldown = hasCooldown }
      end
    end
  end
  return hasLearned and recipes or nil, isComplete
end

-- Saves the open profession's recipes. With anything not loaded yet nothing is taken out, only added and brought up to
-- date; the next scan asks for the rest.
local function Scan()
  local professions = OwnProfessions()
  if not professions or not IsOwnAndReady() then return end
  local professionID = C_TradeSkillUI.GetBaseProfessionInfo().professionID
  if not professionID or professionID == 0 then return end
  local before = professions[professionID] and professions[professionID].recipes or {}
  local recipes, isComplete = ReadRecipes(before)
  -- (closed or switched meanwhile: what was read may be another profession's)
  if not recipes or not IsOwnAndReady() or C_TradeSkillUI.GetBaseProfessionInfo().professionID ~= professionID then
    return
  end
  for recipeID in pairs(recipes) do wasRead[recipeID] = true end
  if not isComplete then
    for recipeID, recipe in pairs(before) do recipes[recipeID] = recipes[recipeID] or recipe end
  end
  local listed = ListedProfessions()
  local isListed = listed[professionID] or false
  professions[professionID] = { at = GetServerTime(), isListed = isListed, recipes = recipes }
  if isListed then DropUnlearned(professions, listed) end
  NoteListed(listed)
  Save(professions)
end

-- One scan on the next frame, however many events the game sends as a window opens
local function ScanSoon()
  if isScanWaiting then return end
  isScanWaiting = true
  C_Timer.After(0, Core.Guard(RecipeBook, "saving your profession's recipes", function()
    isScanWaiting = false
    Scan()
  end))
end

-- Every saved profession on this realm and faction, any of your characters'
local function EachProfession(fn)
  local saved = getStore and getStore()
  local characters = type(saved) == "table" and saved[Core.RealmFaction()] or {}
  for _, professions in pairs(characters) do
    for _, profession in pairs(professions) do fn(profession) end
  end
end

-- One recipe for whoever asks, from its newest copy, or nil when that one makes another item now. It has a cooldown
-- when any character's copy says so.
local function BookRecipe(recipeID, item)
  local newest, newestAt, hasCooldown = nil, nil, false
  EachProfession(function(profession)
    local copy = profession.recipes[recipeID]
    if not copy then return end
    hasCooldown = hasCooldown or copy.hasCooldown
    if not newest or profession.at > newestAt then newest, newestAt = copy, profession.at end
  end)
  if newest.item ~= item then return nil end
  local mats = {}
  for mat, quantity in pairs(newest.mats) do mats[#mats + 1] = { item = mat, quantity = quantity } end
  table.sort(mats, function(a, b) return a.item < b.item end)
  return { spell = "c:" .. recipeID, mats = mats, makes = math.max((newest.least + newest.most) / 2, 1),
    hasCooldown = hasCooldown }
end

-- The book's recipes that make an item, any of your characters' on this realm and faction. {} when there are none.
---@param itemString string|nil
---@return RoboTools.BookRecipe[]
function RecipeBook.RecipesFor(itemString)
  local item, found, recipes = Core.Item.Key(itemString), {}, {}
  if not item then return recipes end
  EachProfession(function(profession)
    for recipeID, recipe in pairs(profession.recipes) do
      if recipe.item == item then found[recipeID] = true end
    end
  end)
  for recipeID in pairs(found) do recipes[#recipes + 1] = BookRecipe(recipeID, item) end
  table.sort(recipes, function(a, b) return a.spell < b.spell end)
  return recipes
end

for _, event in ipairs({ "TRADE_SKILL_LIST_UPDATE", "NEW_RECIPE_LEARNED" }) do
  Core.RegisterEvent(RecipeBook, event, ScanSoon, "saving your profession's recipes")
end
Core.RegisterEvent(RecipeBook, "SKILL_LINES_CHANGED", function()
  local professions, listed = OwnProfessions(), ListedProfessions()
  if professions then DropUnlearned(professions, listed, wasListed) end
  NoteListed(listed)
end, "noting a profession you dropped")
