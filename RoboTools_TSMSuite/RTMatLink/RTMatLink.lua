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

-- TSM's Crafting window: fn(shown, frame) runs when it opens (true, the frame) and closes (false)
function M.WatchCraftingWindow(fn)
  local ok, err = TSM.RegisterUICallback("CRAFTING", "RoboToolsSuite:RTMatLink",
    Core.Guard(M, "opening or closing with TSM's Crafting window", fn))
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

-- The next part of a craft's message goes into the chat box. Queued amount and 1x (single) keep separate
-- parts, so they never mix. Returns the window's status line, and true when it's a problem.
function M.LinkFor(recipe, single)
  local craft = FindQueued(recipe)
  if not craft then
    M.ResetPending()
    return "That's no longer in the queue.", true
  end

  local key = recipe .. (single and ":1x" or ":queued")
  if pendingKey ~= key or not pendingParts or pendingIndex >= #pendingParts then
    local parts, why = M.BuildMessage(craft, single)
    if not parts then
      M.ResetPending()
      return why == "loading" and "Loading item info from the server. Click again in a second."
        or "No materials found."
    end
    pendingParts, pendingKey, pendingIndex = parts, key, 0
  end

  pendingIndex = pendingIndex + 1
  PutInChatBox(pendingParts[pendingIndex])
  local total, amount = #pendingParts, single and "1x" or ("x" .. craft.quantity)
  local done = "In the chat box (" .. amount .. ")"
  if total == 1 then return done .. "." end
  if pendingIndex < total then
    return ("Part %d of %d: %s. Click again for part %d."):format(pendingIndex, total, done, pendingIndex + 1)
  end
  return ("Last part (%d of %d): %s."):format(pendingIndex, total, done)
end

-- ============================================================================
-- /robotools dev chat
-- ============================================================================

S.AddDevCommand("chat", M, "RT Mat Link: print the chat box limits it splits messages by", function()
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

-- Its page (Options.lua) and the side window (Window.lua)
function M:OnEnable()
  M.CreateOptions()
  M.EnableWindow()
end
