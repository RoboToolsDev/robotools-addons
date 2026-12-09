-- RT Mat Link (RoboTools: TSM Enhancement Suite module; was Craft Links): Shift-click a craft line and its mats go
-- into the chat box as links with counts, after the recipe's own link. A line in TSM's crafting queue: the queued
-- amount. A recipe in TSM's Crafting window: one craft (the game's profession window keeps its own Shift-click).
-- Nothing is sent for you: you press Enter.
-- Long lists are split into 255-character parts; Shift-click again for each part.
-- Was the standalone TSM Craft Links addon (1.x - 2.1.0).
-- Files: RTMatLink.lua (this: settings, the queue, building the chat messages; no frames), Click.lua (the
-- Shift-clicks), Options.lua (its page).

local _, ns = ...
local Core, S = ns.Core, ns.Suite
local TSM, Item = Core.TSM, Core.Item

-- ============================================================================
-- Saved settings, through M.db (RoboTools_TSMSuiteDB.modules.RTMatLink; the key was CraftLinks until the RT rename, the
-- root migration 2 in Suite.lua moves it)
--   schema = 3 (1: v2.0 first saved settings; 2: v2.1 shared core layout; 3: the side window is gone)
--   global.linkMats = false when Shift-click on a recipe links the recipe, not its mats (nothing saved = mats)
--   profiles / assign: per realm + faction profiles (none used yet)
-- ============================================================================

local M = Core:NewModule("RTMatLink", {
  title = "RT Mat Link",
  description = "Shift-click a craft line: its mats go in your chat box as item links.",
  schema = 3,
  migrations = {
    [1] = function(saved) saved.collapsed = saved.collapsed or false end,
    [2] = function(saved) -- v2.1: account-wide settings live under global
      saved.global = saved.global or {}
      saved.global.collapsed = saved.collapsed or false
      saved.collapsed = nil
    end,
    [3] = function(saved) -- the side window (and its collapsed state) is gone: Shift-click on craft lines instead
      if type(saved.global) == "table" then saved.global.collapsed = nil end
    end,
  },
  defaults = { global = {}, profile = {} },
})
ns.RTMatLink = M

-- ============================================================================
-- TSM's crafting queue. A "craft" below is one queued entry, or one craft of a recipe:
-- { recipe = "r:123", item = "i:456" (nil for an enchant), quantity = 3 }
-- ============================================================================

local function FindQueued(recipe)
  for _, craft in ipairs(TSM.Queue()) do
    if craft.recipe == recipe then return craft end
  end
end

-- The spell ID in a recipe string ("r:123" -> 123), or nil
local function RecipeSpellID(recipe)
  return tonumber(recipe:match("^r:(%d+)"))
end

-- The queued craft for a recipe's spell ID (TSM's recipe string can carry more after the ID), or nil
local function FindQueuedSpell(spellID)
  for _, craft in ipairs(TSM.Queue()) do
    if RecipeSpellID(craft.recipe) == spellID then return craft end
  end
end

-- The recipe's spell name (used for enchants, which have no crafted item)
local function RecipeName(recipe)
  local spellID = RecipeSpellID(recipe)
  return spellID and ((C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(spellID))
    or (GetSpellInfo and GetSpellInfo(spellID)))
end

-- The item a recipe makes, as an item string, or nil (enchants make none)
local function RecipeItem(spellID)
  local GetOutput = C_TradeSkillUI and C_TradeSkillUI.GetRecipeOutputItemData
  local output = GetOutput and GetOutput(spellID)
  local itemID = type(output) == "table" and output.itemID
  return itemID and ("i:" .. itemID) or nil
end

-- TSM's Crafting window: fn(shown, frame) runs when it opens (true, the frame) and closes (false). TSM takes one
-- callback per name, so every watcher shares the one.
local craftingWatchers = {}
function M.WatchCraftingWindow(fn)
  craftingWatchers[#craftingWatchers + 1] = fn
  if #craftingWatchers > 1 then return end
  local ok, err = TSM.RegisterUICallback("CRAFTING", "RoboToolsSuite:RTMatLink",
    Core.Guard(M, "opening or closing with TSM's Crafting window", function(shown, frame)
      for _, watcher in ipairs(craftingWatchers) do watcher(shown, frame) end
    end))
  if not ok then M:Print("Couldn't attach to TSM's Crafting window: " .. tostring(err)) end
end

-- The line of TSM's crafting queue under the mouse and its queued craft, or nil (Core.TSM.QueueRowAt; describe =
-- also what it looked at, for the probe)
function M.QueueRowAt(describe)
  return TSM.QueueRowAt(describe)
end

-- Whether Shift-click on a recipe links its mats (on unless turned off) instead of the recipe itself
function M.LinkMatsOn()
  return M.db.global.linkMats ~= false
end

-- ============================================================================
-- The chat message
-- ============================================================================

-- The recipes' own chat links, as the game or TSM put them in chat on a Shift-click: [spellID] = link
local seenRecipeLinks = {}

-- A recipe's clickable chat link ("[Tailoring: Brightcloth Cloak]"), so whoever reads the line can open the recipe
-- and see you really craft it; nil when the game can't make one
local function RecipeChatLink(recipe)
  local spellID = RecipeSpellID(recipe)
  if not spellID then return end
  if seenRecipeLinks[spellID] then return seenRecipeLinks[spellID] end
  local link = C_TradeSkillUI and C_TradeSkillUI.GetRecipeLink and C_TradeSkillUI.GetRecipeLink(spellID)
  if type(link) ~= "string" or link == "" then
    link = (C_Spell and C_Spell.GetSpellLink and C_Spell.GetSpellLink(spellID))
      or (GetSpellLink and GetSpellLink(spellID))
  end
  return type(link) == "string" and link ~= "" and link or nil
end

-- "[Tailoring: Brightcloth Cloak]x3: " leading with the recipe's link (the craft count only when it's more than 1).
-- No recipe link: "Mats for [Item]x3: " (an enchant, which has no item, uses the recipe name). Second return: item
-- info still loading.
local function MessagePrefix(craft, crafts)
  local timesText = crafts > 1 and ("x" .. crafts) or ""
  local recipeLink = RecipeChatLink(craft.recipe)
  if recipeLink then return recipeLink .. timesText .. ": ", false end
  local label, loading
  if craft.item then
    local link, name, isLoading = Item.ChatLink(craft.item)
    label, loading = link or name, isLoading
  end
  label = label or RecipeName(craft.recipe) or "this craft"
  return "Mats for " .. label .. timesText .. ": ", loading
end

-- Total mats for `crafts` crafts of a recipe (everything needed, regardless of what you own):
-- { { link = its chat link (or its name), name, quantity }, ... } a-z.
-- Second return is true if some item info is still loading (try again in a moment).
local function CollectMats(craft, crafts)
  local perCraft = TSM.QueueMats(craft.recipe) -- { [itemString] = how many one craft takes }
  if not perCraft then return {}, false end
  local mats, loading = {}, false
  for itemString, quantityPerCraft in pairs(perCraft) do
    local quantity = math.ceil(quantityPerCraft * crafts)
    if quantity > 0 then
      local link, name, isLoading = Item.ChatLink(itemString)
      if isLoading then loading = true end
      name = name or TSM.ItemName(itemString) or itemString
      -- Unlinkable (not a normal item): plain text, which chat always accepts
      mats[#mats + 1] = { link = link or name, name = name, quantity = quantity }
    end
  end
  table.sort(mats, function(a, b) return a.name:lower() < b.name:lower() end)
  return mats, loading
end

local function Fits(text, visibleLimit, rawLimit)
  return #text <= rawLimit and #Item.VisibleText(text) <= visibleLimit
end

-- "Mats for [Item]x3: [Mat]x4, [Mat]x1" split into chat-sized parts.
-- Every mat shows its count, even x1. Later parts start with "(cont.)".
local function BuildParts(mats, prefix)
  local visibleLimit, rawLimit = Item.ChatLimits()
  local parts, line, matsOnLine = {}, prefix or "", 0
  for _, mat in ipairs(mats) do
    local piece = mat.link .. "x" .. mat.quantity
    local candidate = matsOnLine == 0 and (line .. piece) or (line .. ", " .. piece)
    if matsOnLine > 0 and not Fits(candidate, visibleLimit, rawLimit) then
      parts[#parts + 1] = line
      line, matsOnLine = "(cont.) " .. piece, 1
    else
      line, matsOnLine = candidate, matsOnLine + 1
    end
  end
  if matsOnLine > 0 then parts[#parts + 1] = line end
  return parts
end

-- The chat-sized parts for a craft: its quantity, or 1x when single.
-- Returns nil, "loading" while item info is still coming from the server; nil, "none" if no mats.
function M.BuildMessage(craft, single)
  local crafts = single and 1 or craft.quantity
  local mats, loading = CollectMats(craft, crafts)
  local prefix, prefixLoading = MessagePrefix(craft, crafts)
  if loading or prefixLoading then return nil, "loading" end
  if #mats == 0 then return nil, "none" end
  return BuildParts(mats, prefix)
end

-- ============================================================================
-- Chat box (never sends: you check it and press Enter)
-- ============================================================================

local GetActiveChat = ChatEdit_GetActiveWindow or (ChatFrameUtil and ChatFrameUtil.GetActiveWindow)
local OpenChat = ChatFrame_OpenChat or (ChatFrameUtil and ChatFrameUtil.OpenChat)

-- Drop the text in the chat box (opening it if needed) and let you press Enter. The chat box keeps its channel.
local function PutInChatBox(text)
  local editBox = GetActiveChat and GetActiveChat()
  if editBox then
    editBox:SetText(text)
  elseif OpenChat then
    OpenChat(text)
  else
    M:Print(text)
  end
end

-- ============================================================================
-- Shift-click on a craft line (Click.lua): one part of its message per click. The chat box is the preview, so
-- only a problem or a split message gets a chat line.
-- ============================================================================

-- The multi-part message being clicked through: its parts, which craft and mode it's for ("r:123:queued"),
-- and how many parts have gone into the chat box so far
local pendingParts, pendingKey, pendingIndex = nil, nil, 0

-- Start any multi-part message over (TSM's Crafting window closed)
function M.ResetPending()
  pendingParts, pendingKey, pendingIndex = nil, nil, 0
end

-- The next part of a craft's message goes into the chat box. key keeps each craft and mode's parts apart (queued
-- amount and 1x never mix). Says in chat when it's a problem or the message has more parts.
local function NextPart(craft, single, key)
  if pendingKey ~= key or not pendingParts or pendingIndex >= #pendingParts then
    local parts, why = M.BuildMessage(craft, single)
    if not parts then
      M.ResetPending()
      M:Print(why == "loading" and "Loading item info from the server. Shift-click again in a second."
        or "No materials found.")
      return
    end
    pendingParts, pendingKey, pendingIndex = parts, key, 0
  end

  pendingIndex = pendingIndex + 1
  PutInChatBox(pendingParts[pendingIndex])
  local total = #pendingParts
  if total == 1 then return end
  local amount = single and "1x" or ("x" .. craft.quantity)
  if pendingIndex < total then
    M:Print(("Part %d of %d in the chat box (%s). Shift-click again for part %d.")
      :format(pendingIndex, total, amount, pendingIndex + 1))
  else
    M:Print(("Last part (%d of %d) in the chat box (%s)."):format(pendingIndex, total, amount))
  end
end

-- Shift-click on a queue line: the next part of the mats for the queued amount
function M.LinkQueued(recipe)
  local craft = FindQueued(recipe)
  if not craft then
    M.ResetPending()
    M:Print("That's no longer in the queue.")
    return
  end
  NextPart(craft, false, recipe .. ":queued:" .. craft.quantity) -- (a new amount starts over)
end

-- Shift-click on a recipe line in TSM's Crafting window: the next part of the mats for one craft. link = the
-- recipe's own chat link, which leads the line (and later lines for that recipe's queue line)
function M.LinkRecipe(spellID, link)
  if type(link) == "string" and link ~= "" then seenRecipeLinks[spellID] = link end
  local queued = FindQueuedSpell(spellID)
  local craft = queued or { recipe = "r:" .. spellID, item = RecipeItem(spellID), quantity = 1 }
  NextPart(craft, true, craft.recipe .. ":1x")
end

-- ============================================================================
-- /rts debug chat
-- ============================================================================

S.AddDebugCommand("chat", M, "chat box limits", function()
  local editBox = (DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.editBox) or ChatFrame1EditBox
  local function Ask(method) return editBox and editBox[method] and editBox[method](editBox) end
  local visible, raw = Item.ChatLimits()
  M:Print(("Chat box: visibleLimit=%s maxBytes=%s maxLetters=%s -> using visible %d, raw %d")
    :format(tostring(Ask("GetVisibleTextByteLimit")), tostring(Ask("GetMaxBytes")),
      tostring(Ask("GetMaxLetters")), visible, raw))
end)

-- ============================================================================
-- Start up
-- ============================================================================

-- Its page (Options.lua) and Shift-click on craft lines (Click.lua)
function M:OnEnable()
  M.CreateOptions()
  M.EnableClicks()
end
