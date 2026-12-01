-- Craft Links (RoboTools TSM Suite module): a side window on TSM's Crafting window listing every
-- queued craft. Click a craft: its mats for the queued amount go into the chat box as links with
-- counts. Shift-click: the same for 1x of the craft. Nothing is sent for you: you press Enter.
-- Long lists are split into 255-character parts; click again for each part.
-- Was the standalone TSM Craft Links addon (1.x - 2.1.0).
-- Files: CraftLinks.lua (this: settings, the queue, building the chat messages; no frames), Window.lua (the
-- side window), Options.lua (its page).

local _, ns = ...
local Core, S = ns.Core, ns.Suite
local TSM, Item = Core.TSM, Core.Item

-- ============================================================================
-- Saved settings, through M.db (RoboTools_TSMSuiteDB.modules.CraftLinks)
--   schema = 2 (1: v2.0 first saved settings; 2: v2.1 shared core layout)
--   global.collapsed = true while the side window is collapsed to a strip
--   profiles / assign: per realm + faction profiles (none used yet)
-- ============================================================================

local M = Core:NewModule("CraftLinks", {
  title = "Craft Links",
  description = "Puts a queued craft's mats in your chat box as item links.",
  schema = 2,
  migrations = {
    [1] = function(sv) sv.collapsed = sv.collapsed or false end,
    [2] = function(sv) -- v2.1: account-wide settings live under global
      sv.global = sv.global or {}
      sv.global.collapsed = sv.collapsed or false
      sv.collapsed = nil
    end,
  },
  defaults = { global = { collapsed = false }, profile = {} },
})
ns.CraftLinks = M

-- ============================================================================
-- TSM's crafting queue
-- ============================================================================

-- Queued crafts: { { recipe = "r:123", item = "i:456" or nil, num = 3 }, ... }
function M.Queue()
  return TSM.Queue()
end

local function FindQueued(recipe)
  for _, q in ipairs(TSM.Queue()) do
    if q.recipe == recipe then return q end
  end
end

-- The recipe's spell name (used for enchants, which have no crafted item)
local function RecipeName(recipe)
  local spellID = tonumber(recipe:match("^r:(%d+)"))
  return spellID and ((C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(spellID))
    or (GetSpellInfo and GetSpellInfo(spellID)))
end

-- Display text for a queued craft: the crafted item's link, or the recipe's spell name (enchants)
function M.CraftLabel(q)
  local link = q.item and TSM.ItemLink(q.item)
  return link or RecipeName(q.recipe) or q.recipe
end

-- The crafted item's icon, or the recipe's spell icon (enchants)
function M.CraftIcon(q)
  if q.item and q.item:match("^i:%d+") then return Item.Icon(q.item) end
  local spellID = tonumber(q.recipe:match("^r:(%d+)"))
  if spellID and C_Spell and C_Spell.GetSpellTexture then return C_Spell.GetSpellTexture(spellID) end
  if spellID and GetSpellTexture then return GetSpellTexture(spellID) end
end

-- TSM's Crafting window: fn(shown, frame) runs when it opens (true, the frame) and closes (false)
function M.WatchCraftingWindow(fn)
  local ok, err = TSM.RegisterUICallback("CRAFTING", "RoboToolsSuite:CraftLinks",
    Core.Guard(M, "opening or closing with TSM's Crafting window", fn))
  if not ok then M:Print("Couldn't attach to TSM's Crafting window: " .. tostring(err)) end
end

-- ============================================================================
-- The chat message
-- ============================================================================

-- "Mats for [Item]x3: " (the craft count only when it's more than 1).
-- Enchants have no item, so they use the recipe name. Second return: item info still loading.
local function MessagePrefix(q, num)
  local label, loading
  if q.item then
    local link, name, isLoading = Item.ChatLink(q.item)
    label, loading = link or name, isLoading
  end
  label = label or RecipeName(q.recipe) or "this craft"
  local count = num > 1 and ("x" .. num) or ""
  return "Mats for " .. label .. count .. ": ", loading
end

-- Total mats for `num` crafts of a queued recipe (everything needed, regardless of what you own).
-- Second return is true if some item info is still loading (try again in a moment).
local function CollectMats(q, num)
  local mats = TSM.QueueMats(q.recipe)
  if not mats then return {}, false end
  local out, loading = {}, false
  for itemString, qty in pairs(mats) do
    local n = math.ceil(qty * num)
    if n > 0 then
      local link, name, isLoading = Item.ChatLink(itemString)
      if isLoading then loading = true end
      name = name or TSM.ItemName(itemString) or itemString
      -- Unlinkable (not a normal item): plain text, which chat always accepts
      out[#out + 1] = { link = link or name, name = name, num = n }
    end
  end
  table.sort(out, function(a, b) return a.name:lower() < b.name:lower() end)
  return out, loading
end

local function Fits(text, visibleLimit, rawLimit)
  return #text <= rawLimit and #Item.VisibleText(text) <= visibleLimit
end

-- "Mats for [Item]x3: [Mat]x4, [Mat]x1" split into chat-sized parts.
-- Every mat shows its count, even x1. Later parts start with "(cont.)".
local function BuildParts(mats, prefix)
  local visibleLimit, rawLimit = Item.ChatLimits()
  local parts, line, count = {}, prefix or "", 0
  for _, m in ipairs(mats) do
    local piece = m.link .. "x" .. m.num
    local candidate = count == 0 and (line .. piece) or (line .. ", " .. piece)
    if count > 0 and not Fits(candidate, visibleLimit, rawLimit) then
      parts[#parts + 1] = line
      line, count = "(cont.) " .. piece, 1
    else
      line, count = candidate, count + 1
    end
  end
  if count > 0 then parts[#parts + 1] = line end
  return parts
end

-- The chat-sized parts for one queued craft: the queued amount, or 1x when single.
-- Returns nil, "loading" while item info is still coming from the server; nil, "none" if no mats.
function M.BuildMessage(q, single)
  local num = single and 1 or q.num
  local mats, loading = CollectMats(q, num)
  local prefix, prefixLoading = MessagePrefix(q, num)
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

local pendingParts, pendingKey, pendingIndex = nil, nil, 0

-- Start any multi-part message over (the queue changed, or the window closed)
function M.ResetPending()
  pendingParts, pendingKey, pendingIndex = nil, nil, 0
end

-- The next part of a craft's message goes into the chat box. Queued amount and 1x (single) keep separate
-- parts, so they never mix. Returns the window's status line, and true when it's a problem.
function M.LinkFor(recipe, single)
  local q = FindQueued(recipe)
  if not q then
    M.ResetPending()
    return "That's no longer in the queue.", true
  end

  local key = recipe .. (single and ":1x" or ":queued")
  if pendingKey ~= key or not pendingParts or pendingIndex >= #pendingParts then
    local parts, why = M.BuildMessage(q, single)
    if not parts then
      M.ResetPending()
      return why == "loading" and "Loading item info from the server. Click again in a second."
        or "No materials found."
    end
    pendingParts, pendingKey, pendingIndex = parts, key, 0
  end

  pendingIndex = pendingIndex + 1
  PutInChatBox(pendingParts[pendingIndex])
  local total, what = #pendingParts, single and "1x" or ("x" .. q.num)
  local done = "In the chat box (" .. what .. ")"
  if total == 1 then return done .. "." end
  if pendingIndex < total then
    return ("Part %d of %d: %s. Click again for part %d."):format(pendingIndex, total, done, pendingIndex + 1)
  end
  return ("Last part (%d of %d): %s."):format(pendingIndex, total, done)
end

-- ============================================================================
-- /robotools dev chat
-- ============================================================================

S.AddDevCommand("chat", M, "Craft Links: print the chat box limits it splits messages by", function()
  local editBox = (DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.editBox) or ChatFrame1EditBox
  local function Call(name) return editBox and editBox[name] and editBox[name](editBox) end
  local visible, raw = Item.ChatLimits()
  M:Print(("Chat box: visibleLimit=%s maxBytes=%s maxLetters=%s -> using visible %d, raw %d")
    :format(tostring(Call("GetVisibleTextByteLimit")), tostring(Call("GetMaxBytes")),
      tostring(Call("GetMaxLetters")), visible, raw))
end)
