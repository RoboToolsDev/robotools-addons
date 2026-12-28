--[[
  RT Mat Link: Shift-click a craft line and its mats go in the chat box. Nothing is sent: the player presses Enter.
  A line in TSM's crafting queue gives the mats for the queued amount, a recipe in TSM's Crafting window for one craft.
  This file has the settings, the queue and the messages, and makes no frames.
]]

local _, ns = ...
local Core, S = ns.Core, ns.Suite
local TSM, Item = Core.TSM, Core.Item

--[[
  Saved settings, through M.db
  global.linkMats: false when Shift-click on a recipe links the recipe itself. Nothing saved means its mats.
]]

local M = Core:NewModule("RTMatLink", {
  title = "RT Mat Link",
  order = 5, -- its place in every module list
  -- Shown on its page, in the setup and in its tips
  description = "RT Mat Link allows you to Shift-click a craft and link its mats in chat.",
  schema = 3,
  migrations = {
    [1] = function(saved)
      saved.collapsed = saved.collapsed or false
    end,
    -- Account-wide settings live under global
    [2] = function(saved)
      saved.global = saved.global or {}
      saved.global.collapsed = saved.collapsed or false
      saved.collapsed = nil
    end,
    -- The side window is gone, and whether it was collapsed goes with it
    [3] = function(saved)
      if type(saved.global) == "table" then
        saved.global.collapsed = nil
      end
    end,
  },
  profiles = false,
  defaults = { global = {}, profile = {} },
})
ns.RTMatLink = M

--[[
  TSM's crafting queue. A craft is one queued entry, or one craft of a recipe:
  { recipe = "r:123", item = "i:456" (nil for an enchant), quantity = 3 }
]]

local function FindQueued(recipe)
  for _, craft in ipairs(TSM.Queue()) do
    if craft.recipe == recipe then
      return craft
    end
  end
end

--- Find a queued craft by its spell ID, since TSM's recipe string can carry more after the ID
local function FindQueuedSpell(spellID)
  for _, craft in ipairs(TSM.Queue()) do
    if TSM.RecipeSpellID(craft.recipe) == spellID then
      return craft
    end
  end
end

--- Look up a recipe's spell name, for an enchant, which makes no item
local function RecipeName(recipe)
  local spellID = TSM.RecipeSpellID(recipe)
  return spellID
    and (
      (C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(spellID))
      or (GetSpellInfo and GetSpellInfo(spellID))
    )
end

--- Look up the item a recipe makes, as an item string, or nil for an enchant
local function RecipeItem(spellID)
  local GetOutput = C_TradeSkillUI and C_TradeSkillUI.GetRecipeOutputItemData
  local output = GetOutput and GetOutput(spellID)
  return Item.Key(type(output) == "table" and tonumber(output.itemID) or nil)
end

--[[
  Run fn(true, frame) when TSM's Crafting window opens and fn(false) when it closes.
  TSM keeps one callback per name, so only Click.lua may call this.
]]
function M.WatchCraftingWindow(fn)
  local ok, err = TSM.RegisterUICallback(
    "CRAFTING",
    "RoboToolsSuite:RTMatLink",
    Core.Guard(M, "opening or closing with TSM's Crafting window", fn)
  )

  if not ok then
    M:Print("Couldn't attach to TSM's Crafting window: " .. tostring(err))
  end
end

--- Find TSM's queue line under the mouse and its craft (describe: also list what it looked at, for the probe)
function M.QueueRowAt(describe)
  return TSM.QueueRowAt(describe)
end

--- Check whether Shift-click on a recipe links its mats, which is on unless turned off
function M.LinkMatsOn()
  return M.db.global.linkMats ~= false
end

--- The chat message

-- Recipe links the game or TSM put in chat on a Shift-click: [spellID] = link
local seenRecipeLinks = {}

--- Get a recipe's chat link, so a reader can open it and see the player really crafts it, or nil without one
local function RecipeChatLink(recipe)
  local spellID = TSM.RecipeSpellID(recipe)
  if not spellID then
    return
  end

  if seenRecipeLinks[spellID] then
    return seenRecipeLinks[spellID]
  end

  local link = C_TradeSkillUI and C_TradeSkillUI.GetRecipeLink and C_TradeSkillUI.GetRecipeLink(spellID)
  if type(link) ~= "string" or link == "" then
    link = (C_Spell and C_Spell.GetSpellLink and C_Spell.GetSpellLink(spellID))
      or (GetSpellLink and GetSpellLink(spellID))
  end

  return type(link) == "string" and link ~= "" and link or nil
end

--[[
  Build the start of the message: "[Tailoring: Brightcloth Cloak]x3: ", with no count for one craft.
  Without a recipe link it's "Mats for [Item]x3: ", or the recipe's name for an enchant, which has no item.
  Also returns true while the item's info is still loading.
]]
local function MessagePrefix(craft, crafts)
  local timesText = crafts > 1 and ("x" .. crafts) or ""
  local recipeLink = RecipeChatLink(craft.recipe)
  if recipeLink then
    return recipeLink .. timesText .. ": ", false
  end

  local label, loading
  if craft.item then
    local link, name, isLoading = Item.ChatLink(craft.item)
    label, loading = link or name, isLoading
  end

  label = label or RecipeName(craft.recipe) or "this craft"
  return "Mats for " .. label .. timesText .. ": ", loading
end

--[[
  Add up the mats for this many crafts, whatever the player owns: { { link, name, quantity }, ... } from A to Z.
  Also returns true while some item info is still loading.
]]
local function CollectMats(craft, crafts)
  -- [itemString] = how many one craft takes
  local perCraft = TSM.QueueMats(craft.recipe)
  if not perCraft then
    return {}, false
  end

  local mats, loading = {}, false
  for itemString, quantityPerCraft in pairs(perCraft) do
    local quantity = math.ceil(quantityPerCraft * crafts)
    if quantity > 0 then
      local link, name, isLoading = Item.ChatLink(itemString)
      if isLoading then
        loading = true
      end

      -- An item with no link goes in as its name: chat always takes plain text
      name = name or TSM.ItemName(itemString) or itemString
      mats[#mats + 1] = { link = link or name, name = name, quantity = quantity }
    end
  end

  table.sort(mats, function(a, b)
    return a.name:lower() < b.name:lower()
  end)

  return mats, loading
end

local function Fits(text, visibleLimit, rawLimit)
  return #text <= rawLimit and #Item.VisibleText(text) <= visibleLimit
end

--[[
  Split "Mats for [Item]x3: [Mat]x4, [Mat]x1" into parts that fit in the chat box.
  Every mat shows its count, even x1, and each later part starts with "(cont.)".
]]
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

  if matsOnLine > 0 then
    parts[#parts + 1] = line
  end

  return parts
end

--[[
  Build the message's parts for a craft: for its whole quantity, or for one when single.
  Returns nil and "loading" while item info is still coming from the server, nil and "none" when it has no mats.
]]
function M.BuildMessage(craft, single)
  local crafts = single and 1 or craft.quantity
  local mats, loading = CollectMats(craft, crafts)
  local prefix, prefixLoading = MessagePrefix(craft, crafts)
  if loading or prefixLoading then
    return nil, "loading"
  end

  if #mats == 0 then
    return nil, "none"
  end

  return BuildParts(mats, prefix)
end

--- The chat box (this never sends: the player checks it and presses Enter)

local GetActiveChat = ChatEdit_GetActiveWindow or (ChatFrameUtil and ChatFrameUtil.GetActiveWindow)
local OpenChat = ChatFrame_OpenChat or (ChatFrameUtil and ChatFrameUtil.OpenChat)

--- Put text in the chat box, opening it if needed. The box keeps its channel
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

--[[
  Shift-clicks on a craft line (from Click.lua): each click puts in one part of the message.
  The chat box is the preview, so only a problem or a message in parts gets a chat line.
]]

-- The message being clicked through: its parts, its craft and mode ("r:123:queued:3"), and how many parts are in
local pendingParts, pendingKey, pendingIndex = nil, nil, 0

--- Forget the message being clicked through, so the next click starts from its first part
function M.ResetPending()
  pendingParts, pendingKey, pendingIndex = nil, nil, 0
end

--- Put the next part of a craft's message in the chat box. key is the craft and mode, so two never mix
local function NextPart(craft, single, key)
  if pendingKey ~= key or not pendingParts or pendingIndex >= #pendingParts then
    local parts, why = M.BuildMessage(craft, single)
    if not parts then
      M.ResetPending()
      M:Print(
        why == "loading" and "Loading item info from the server. Shift-click again in a second."
          or "No materials found."
      )
      return
    end

    pendingParts, pendingKey, pendingIndex = parts, key, 0
  end

  pendingIndex = pendingIndex + 1
  PutInChatBox(pendingParts[pendingIndex])

  local total = #pendingParts
  if total == 1 then
    return
  end

  local amount = single and "1x" or ("x" .. craft.quantity)
  if pendingIndex < total then
    M:Print(
      ("Part %d of %d in the chat box (%s). Shift-click again for part %d."):format(
        pendingIndex,
        total,
        amount,
        pendingIndex + 1
      )
    )
  else
    M:Print(("Last part (%d of %d) in the chat box (%s)."):format(pendingIndex, total, amount))
  end
end

--- Shift-click on a queue line: put in the next part of the mats for the queued amount
function M.LinkQueued(recipe)
  local craft = FindQueued(recipe)
  if not craft then
    M.ResetPending()
    M:Print("That's no longer in the queue.")
    return
  end

  -- The amount is part of the key, so a new amount starts over
  NextPart(craft, false, recipe .. ":queued:" .. craft.quantity)
end

--[[
  Shift-click on a recipe line: put in the next part of the mats for one craft.
  link is the recipe's own chat link. It leads the message, and later ones from that recipe's queue line too.
]]
function M.LinkRecipe(spellID, link)
  if type(link) == "string" and link ~= "" then
    seenRecipeLinks[spellID] = link
  end

  local queued = FindQueuedSpell(spellID)
  local craft = queued or { recipe = TSM.RecipeString(spellID), item = RecipeItem(spellID), quantity = 1 }
  NextPart(craft, true, craft.recipe .. ":1x")
end

S.AddDebugCommand("chat", M, "chat box limits", function()
  local editBox = (DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.editBox) or ChatFrame1EditBox
  local function Ask(method)
    return editBox and editBox[method] and editBox[method](editBox)
  end

  local visible, raw = Item.ChatLimits()
  M:Print(
    ("Chat box: visibleLimit=%s maxBytes=%s maxLetters=%s -> using visible %d, raw %d"):format(
      tostring(Ask("GetVisibleTextByteLimit")),
      tostring(Ask("GetMaxBytes")),
      tostring(Ask("GetMaxLetters")),
      visible,
      raw
    )
  )
end)

--- Build the settings page and start watching for Shift-clicks
function M:OnEnable()
  M.CreateOptions()
  M.EnableClicks()
end
