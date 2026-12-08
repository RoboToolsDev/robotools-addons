-- RT Mat Link (RoboTools: TSM Enhancement Suite module; was Craft Links): a side window on TSM's Crafting
-- window listing every queued craft. Click a craft: its mats for the queued amount go into the chat box as links with
-- counts. Shift-click: the same for 1x of the craft. Nothing is sent for you: you press Enter.
-- Long lists are split into 255-character parts; click again for each part.
-- Was the standalone TSM Craft Links addon (1.x - 2.1.0).
-- Files: RTMatLink.lua (this: settings, the queue, building the chat messages; no frames), Window.lua (the
-- side window), Options.lua (its page).

local _, ns = ...
local Core, S = ns.Core, ns.Suite
local TSM, Item = Core.TSM, Core.Item

-- ============================================================================
-- Saved settings, through M.db (RoboTools_TSMSuiteDB.modules.RTMatLink; the key was CraftLinks until the RT rename, the
-- root migration 2 in Suite.lua moves it)
--   schema = 2 (1: v2.0 first saved settings; 2: v2.1 shared core layout)
--   global.collapsed = true while the side window is collapsed to a strip
--   profiles / assign: per realm + faction profiles (none used yet)
-- ============================================================================

local M = Core:NewModule("RTMatLink", {
  title = "RT Mat Link",
  description = "Puts the mats for your queued crafts in your chat box as item links.",
  schema = 2,
  migrations = {
    [1] = function(saved) saved.collapsed = saved.collapsed or false end,
    [2] = function(saved) -- v2.1: account-wide settings live under global
      saved.global = saved.global or {}
      saved.global.collapsed = saved.collapsed or false
      saved.collapsed = nil
    end,
  },
  defaults = { global = { collapsed = false }, profile = {} },
})
ns.RTMatLink = M

-- ============================================================================
-- TSM's crafting queue. A "craft" below is one queued entry:
-- { recipe = "r:123", item = "i:456" (nil for an enchant), quantity = 3 }
-- ============================================================================

-- Every queued craft, in TSM's order
function M.Queue()
  return TSM.Queue()
end

local function FindQueued(recipe)
  for _, craft in ipairs(TSM.Queue()) do
    if craft.recipe == recipe then return craft end
  end
end

-- The spell ID in a recipe string ("r:123" -> 123), or nil
local function RecipeSpellID(recipe)
  return tonumber(recipe:match("^r:(%d+)"))
end

-- The recipe's spell name (used for enchants, which have no crafted item)
local function RecipeName(recipe)
  local spellID = RecipeSpellID(recipe)
  return spellID and ((C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(spellID))
    or (GetSpellInfo and GetSpellInfo(spellID)))
end

-- Display text for a queued craft: the crafted item's link, or the recipe's spell name (enchants)
function M.CraftLabel(craft)
  local link = craft.item and TSM.ItemLink(craft.item)
  return link or RecipeName(craft.recipe) or craft.recipe
end

-- The crafted item's icon, or the recipe's spell icon (enchants)
function M.CraftIcon(craft)
  if craft.item and craft.item:match("^i:%d+") then return Item.Icon(craft.item) end
  local spellID = RecipeSpellID(craft.recipe)
  if spellID and C_Spell and C_Spell.GetSpellTexture then return C_Spell.GetSpellTexture(spellID) end
  if spellID and GetSpellTexture then return GetSpellTexture(spellID) end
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

-- ============================================================================
-- The chat message
-- ============================================================================

-- "Mats for [Item]x3: " (the craft count only when it's more than 1).
-- Enchants have no item, so they use the recipe name. Second return: item info still loading.
local function MessagePrefix(craft, crafts)
  local label, loading
  if craft.item then
    local link, name, isLoading = Item.ChatLink(craft.item)
    label, loading = link or name, isLoading
  end
  label = label or RecipeName(craft.recipe) or "this craft"
  local timesText = crafts > 1 and ("x" .. crafts) or ""
  return "Mats for " .. label .. timesText .. ": ", loading
end

-- Total mats for `crafts` crafts of a queued recipe (everything needed, regardless of what you own):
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

-- The chat-sized parts for one queued craft: the queued amount, or 1x when single.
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
local GetLastChat = ChatEdit_GetLastActiveWindow or (ChatFrameUtil and ChatFrameUtil.GetLastActiveWindow)
local OpenChat = ChatFrame_OpenChat or (ChatFrameUtil and ChatFrameUtil.OpenChat)

local CHAT_LABELS = {
  SAY = "Say", YELL = "Yell", EMOTE = "Emote", PARTY = "Party", RAID = "Raid",
  RAID_WARNING = "Raid Warning", INSTANCE_CHAT = "Instance", GUILD = "Guild", OFFICER = "Officer",
}

-- The channel your chat box is set to right now (what Enter would send to): chatType, target, label
function M.CurrentChat()
  local editBox = (GetActiveChat and GetActiveChat()) or (GetLastChat and GetLastChat())
    or (DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.editBox) or ChatFrame1EditBox
  if not editBox then return end
  local chatType = editBox:GetAttribute("chatType") or "SAY"
  local target, label
  if chatType == "WHISPER" or chatType == "BN_WHISPER" then
    target = editBox:GetAttribute("tellTarget")
    label = "Whisper to " .. (target or "?")
  elseif chatType == "CHANNEL" then
    target = editBox:GetAttribute("channelTarget")
    local _, name = GetChannelName(target or 0)
    label = name and (target .. ". " .. name) or ("channel " .. tostring(target))
  else
    label = CHAT_LABELS[chatType] or chatType
  end
  return chatType, target, label
end

-- Drop the text in the chat box (opening it if needed) and let you press Enter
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
-- Clicking a craft: one part of its message per click
-- ============================================================================

-- The multi-part message being clicked through: its parts, which craft and mode it's for ("r:123:queued"),
-- and how many parts have gone into the chat box so far
local pendingParts, pendingKey, pendingIndex = nil, nil, 0

-- Start any multi-part message over (the queue changed, or the window closed)
function M.ResetPending()
  pendingParts, pendingKey, pendingIndex = nil, nil, 0
end

-- The next part of a craft's message goes into the chat box. key keeps each craft and mode's parts apart (queued
-- amount and 1x never mix); again = what to do for the next part ("Click", "Shift-click"). Returns the status
-- line, true when it's a problem, and how many parts the message has.
local function NextPart(craft, single, key, again)
  if pendingKey ~= key or not pendingParts or pendingIndex >= #pendingParts then
    local parts, why = M.BuildMessage(craft, single)
    if not parts then
      M.ResetPending()
      return why == "loading" and ("Loading item info from the server. " .. again .. " again in a second.")
        or "No materials found.", true, 0
    end
    pendingParts, pendingKey, pendingIndex = parts, key, 0
  end

  pendingIndex = pendingIndex + 1
  PutInChatBox(pendingParts[pendingIndex])
  local total, amount = #pendingParts, single and "1x" or ("x" .. craft.quantity)
  local done = "In the chat box (" .. amount .. ")"
  if total == 1 then return done .. ".", false, total end
  if pendingIndex < total then
    return ("Part %d of %d: %s. %s again for part %d."):format(pendingIndex, total, done, again, pendingIndex + 1),
      false, total
  end
  return ("Last part (%d of %d): %s."):format(pendingIndex, total, done), false, total
end

-- The side window's click: the next part of a queued craft's message (single = 1x). Returns the window's status
-- line, and true when it's a problem.
function M.LinkFor(recipe, single)
  local craft = FindQueued(recipe)
  if not craft then
    M.ResetPending()
    return "That's no longer in the queue.", true
  end
  local status, isProblem = NextPart(craft, single, recipe .. (single and ":1x" or ":queued"), "Click")
  return status, isProblem
end

-- ============================================================================
-- Shift-click on a craft line (Click.lua): the chat box is the preview, so only a problem or a split message
-- gets a chat line
-- ============================================================================

-- Whether Shift-click on a recipe links its mats (on unless turned off) instead of the recipe itself
function M.LinkMatsOn()
  return M.db.global.linkMats ~= false
end

-- The queued craft for a recipe's spell ID (TSM's recipe string can carry more after the ID), or nil
local function FindQueuedSpell(spellID)
  for _, craft in ipairs(TSM.Queue()) do
    if RecipeSpellID(craft.recipe) == spellID then return craft end
  end
end

-- The item a recipe makes, as an item string, or nil (enchants make none)
local function RecipeItem(spellID)
  local GetOutput = C_TradeSkillUI and C_TradeSkillUI.GetRecipeOutputItemData
  local output = GetOutput and GetOutput(spellID)
  local itemID = type(output) == "table" and output.itemID
  return itemID and ("i:" .. itemID) or nil
end

local function SayPart(status, isProblem, total)
  if isProblem or total > 1 then M:Print(status) end
end

-- Shift-click on a queue line: the next part of the mats for the queued amount
function M.LinkQueued(recipe)
  local craft = FindQueued(recipe)
  if not craft then
    M.ResetPending()
    M:Print("That's no longer in the queue.")
    return
  end
  SayPart(NextPart(craft, false, recipe .. ":queued", "Shift-click"))
end

-- Shift-click on a recipe line (TSM's Crafting window or the game's profession window): the next part of the
-- mats for one craft
function M.LinkRecipe(spellID)
  local queued = FindQueuedSpell(spellID)
  local craft = queued or { recipe = "r:" .. spellID, item = RecipeItem(spellID), quantity = 1 }
  SayPart(NextPart(craft, true, craft.recipe .. ":1x", "Shift-click"))
end

-- The line of TSM's crafting queue under the mouse and its queued craft, or nil (Core.TSM.QueueRowAt; describe =
-- also what it looked at, for the probe)
function M.QueueRowAt(describe)
  return TSM.QueueRowAt(describe)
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

-- Its page (Options.lua), the side window (Window.lua) and Shift-click on craft lines (Click.lua)
function M:OnEnable()
  M.CreateOptions()
  M.EnableWindow()
  M.EnableClicks()
end
