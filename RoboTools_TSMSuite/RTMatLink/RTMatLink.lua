--- RT Mat Link: Shift-click a craft line and its mats go in the chat box. Nothing is sent: the player presses Enter

local _, ns = ...
local Core, S = ns.Core, ns.Suite
local TSM, Item = Core.TSM, Core.Item

-- Saved settings: global.linkMats is false when Shift-click on a recipe links the recipe itself

local M = Core:NewModule("RTMatLink", {
  title = "RT Mat Link",
  order = 5, -- its place in every module list
  description = "RT Mat Link allows you to Shift-click a craft and link its mats in chat.",
  schema = 3,
  migrations = {
    [1] = function(saved) saved.collapsed = saved.collapsed or false end,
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

--- TSM's crafting queue. A craft is { recipe = "r:123", item = "i:456" (nil for an enchant), quantity = 3 }

--- Find a queued craft by its recipe string
local function FindQueuedCraft(recipe)
  for _, craft in ipairs(TSM.GetQueue()) do
    if craft.recipe == recipe then
      return craft
    end
  end
end

--- Find a queued craft by its spell ID, since TSM's recipe string can carry more after the ID
local function FindQueuedCraftBySpell(spellID)
  for _, craft in ipairs(TSM.GetQueue()) do
    if TSM.GetRecipeSpellID(craft.recipe) == spellID then
      return craft
    end
  end
end

--- Find a recipe's spell name
local function FindRecipeName(recipe)
  local spellID = TSM.GetRecipeSpellID(recipe)
  if not spellID then
    return
  end

  local name
  if C_Spell and C_Spell.GetSpellName then
    name = C_Spell.GetSpellName(spellID)
  end

  if not name and GetSpellInfo then
    name = GetSpellInfo(spellID)
  end

  return name
end

--- Find the item a recipe makes, nil for an enchant
local function FindRecipeItem(spellID)
  local GetRecipeOutputItemData = C_TradeSkillUI and C_TradeSkillUI.GetRecipeOutputItemData
  local output = GetRecipeOutputItemData and GetRecipeOutputItemData(spellID)

  local itemID
  if type(output) == "table" then
    itemID = tonumber(output.itemID)
  end

  return Item.GetKey(itemID)
end

--- Watch TSM's Crafting window. TSM keeps one callback per name, so only Click.lua may call this
function M.WatchCraftingWindow(callback)
  local ok, reason = TSM.RegisterUICallback(
    "CRAFTING",
    "RoboToolsSuite:RTMatLink",
    Core.Guard(M, "opening or closing with TSM's Crafting window", callback)
  )

  if not ok then
    M:Print("Couldn't attach to TSM's Crafting window: " .. tostring(reason))
  end
end

--- Find TSM's queue line under the mouse and its craft
function M.FindQueueRow(shouldDescribe)
  return TSM.FindQueueRow(shouldDescribe)
end

--- Check whether Shift-click on a recipe links its mats
function M.IsLinkMatsOn()
  return M.db.global.linkMats ~= false
end

--- The chat message

-- Recipe links the game or TSM put in chat on a Shift-click: [spellID] = link
local seenRecipeLinks = {}

local function IsFilledText(value)
  return type(value) == "string" and value ~= ""
end

--- Ask the game for a recipe's link, or else its spell's link
local function FindGameRecipeLink(spellID)
  local link = C_TradeSkillUI and C_TradeSkillUI.GetRecipeLink and C_TradeSkillUI.GetRecipeLink(spellID)
  if IsFilledText(link) then
    return link
  end

  link = nil
  if C_Spell and C_Spell.GetSpellLink then
    link = C_Spell.GetSpellLink(spellID)
  end

  if not link and GetSpellLink then
    link = GetSpellLink(spellID)
  end

  if IsFilledText(link) then
    return link
  end
end

--- Find a recipe's chat link, one seen on a Shift-click first
local function FindRecipeChatLink(recipe)
  local spellID = TSM.GetRecipeSpellID(recipe)
  if not spellID then
    return
  end

  return seenRecipeLinks[spellID] or FindGameRecipeLink(spellID)
end

--- Build the start of the message: "[Tailoring: Brightcloth Cloak]x3: "
local function BuildMessagePrefix(craft, craftCount)
  local timesText = craftCount > 1 and ("x" .. craftCount) or ""
  local recipeLink = FindRecipeChatLink(craft.recipe)
  if recipeLink then
    return recipeLink .. timesText .. ": ", false
  end

  local label, isLabelLoading
  if craft.item then
    local link, name, isLoading = Item.GetChatLink(craft.item)
    label, isLabelLoading = link or name, isLoading
  end

  label = label or FindRecipeName(craft.recipe) or "this craft"
  return "Mats for " .. label .. timesText .. ": ", isLabelLoading
end

--- Add up the mats for this many crafts, whatever the player owns
local function CollectMats(craft, craftCount)
  local matsPerCraft = TSM.GetQueueMats(craft.recipe)
  if not matsPerCraft then
    return {}, false
  end

  local mats, areMatsLoading = {}, false
  for itemString, quantityPerCraft in pairs(matsPerCraft) do
    local quantity = math.ceil(quantityPerCraft * craftCount)
    if quantity > 0 then
      local link, name, isLoading = Item.GetChatLink(itemString)
      if isLoading then
        areMatsLoading = true
      end

      name = name or TSM.GetItemName(itemString) or itemString
      mats[#mats + 1] = { link = link or name, name = name, quantity = quantity }
    end
  end

  table.sort(mats, function(a, b) return a.name:lower() < b.name:lower() end)

  return mats, areMatsLoading
end

local function DoesFitInChat(text, visibleLimit, rawLimit)
  return #text <= rawLimit and #Item.GetVisibleText(text) <= visibleLimit
end

--- Split "Mats for [Item]x3: [Mat]x4, [Mat]x1" into parts that fit in the chat box
local function BuildMessageParts(mats, prefix)
  local visibleLimit, rawLimit = Item.GetChatLimits()
  local parts, line, matsOnLine = {}, prefix, 0
  for _, mat in ipairs(mats) do
    local piece = mat.link .. "x" .. mat.quantity
    local candidate = matsOnLine == 0 and (line .. piece) or (line .. ", " .. piece)
    if matsOnLine > 0 and not DoesFitInChat(candidate, visibleLimit, rawLimit) then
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

--- Build the message's parts for a craft
function M.BuildMessage(craft, isSingle)
  local craftCount = isSingle and 1 or craft.quantity
  local mats, areMatsLoading = CollectMats(craft, craftCount)
  local prefix, isPrefixLoading = BuildMessagePrefix(craft, craftCount)
  if areMatsLoading or isPrefixLoading then
    return nil, "loading"
  end

  if #mats == 0 then
    return nil, "none"
  end

  return BuildMessageParts(mats, prefix)
end

--- The chat box

local GetActiveWindow = ChatEdit_GetActiveWindow or (ChatFrameUtil and ChatFrameUtil.GetActiveWindow)
local OpenChat = ChatFrame_OpenChat or (ChatFrameUtil and ChatFrameUtil.OpenChat)

--- Put text in the chat box, opening it if needed
local function PutInChatBox(text)
  local editBox = GetActiveWindow and GetActiveWindow()
  if editBox then
    editBox:SetText(text)
  elseif OpenChat then
    OpenChat(text)
  else
    M:Print(text)
  end
end

--- Shift-clicks on a craft line: each click puts in one part of the message

-- The message being clicked through, by craft and mode ("r:123:queued:3")
local pendingParts, pendingKey, pendingIndex = nil, nil, 0

--- Forget the message being clicked through
function M.ResetPending()
  pendingParts, pendingKey, pendingIndex = nil, nil, 0
end

--- Build a craft's message, ready for its first part. Says in chat why when there's none
local function StartMessage(craft, isSingle, messageKey)
  local parts, reason = M.BuildMessage(craft, isSingle)
  if not parts then
    M.ResetPending()
    M:Print(
      reason == "loading" and "Loading item info from the server. Shift-click again in a second."
        or "No materials found."
    )
    return false
  end

  pendingParts, pendingKey, pendingIndex = parts, messageKey, 0
  return true
end

--- Say which part is in the chat box, when the message has more than one
local function PrintPartProgress(craft, isSingle)
  local partCount = #pendingParts
  if partCount == 1 then
    return
  end

  local amount = isSingle and "1x" or ("x" .. craft.quantity)
  if pendingIndex < partCount then
    M:Print(
      ("Part %d of %d in the chat box (%s). Shift-click again for part %d."):format(
        pendingIndex,
        partCount,
        amount,
        pendingIndex + 1
      )
    )
  else
    M:Print(("Last part (%d of %d) in the chat box (%s)."):format(pendingIndex, partCount, amount))
  end
end

--- Put the next part of a craft's message in the chat box
local function PutNextPart(craft, isSingle, messageKey)
  local needsNewMessage = pendingKey ~= messageKey or not pendingParts or pendingIndex >= #pendingParts
  if needsNewMessage and not StartMessage(craft, isSingle, messageKey) then
    return
  end

  pendingIndex = pendingIndex + 1
  PutInChatBox(pendingParts[pendingIndex])
  PrintPartProgress(craft, isSingle)
end

--- Put in the next part of the mats for the queued amount
function M.LinkQueuedCraft(recipe)
  local craft = FindQueuedCraft(recipe)
  if not craft then
    M.ResetPending()
    M:Print("That's no longer in the queue.")
    return
  end

  -- With the amount in the key, a new amount starts over
  PutNextPart(craft, false, recipe .. ":queued:" .. craft.quantity)
end

--- Put in the next part of the mats for one craft
function M.LinkRecipe(spellID, link)
  if IsFilledText(link) then
    seenRecipeLinks[spellID] = link
  end

  local craft = FindQueuedCraftBySpell(spellID)
    or { recipe = TSM.BuildRecipeString(spellID), item = FindRecipeItem(spellID), quantity = 1 }
  PutNextPart(craft, true, craft.recipe .. ":1x")
end

S.AddDebugCommand("chat", M, "chat box limits", function()
  local editBox = (DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.editBox) or ChatFrame1EditBox
  local function ReadChatBoxLimit(methodName)
    return editBox and editBox[methodName] and editBox[methodName](editBox)
  end

  local visibleLimit, rawLimit = Item.GetChatLimits()
  M:Print(
    ("Chat box: visibleLimit=%s maxBytes=%s maxLetters=%s -> using visible %d, raw %d"):format(
      tostring(ReadChatBoxLimit("GetVisibleTextByteLimit")),
      tostring(ReadChatBoxLimit("GetMaxBytes")),
      tostring(ReadChatBoxLimit("GetMaxLetters")),
      visibleLimit,
      rawLimit
    )
  )
end)

function M:OnEnable()
  M.CreateOptions()
  M.EnableClicks()
end
