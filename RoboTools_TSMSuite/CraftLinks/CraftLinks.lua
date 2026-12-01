-- Craft Links (RoboTools TSM Suite module): a side window on TSM's Crafting window listing every
-- queued craft. Click a craft: its mats for the queued amount go into the chat box as links with
-- counts. Shift-click: the same for 1x of the craft. Nothing is sent for you: you press Enter.
-- Long lists are split into 255-character parts; click again for each part.
-- Was the standalone TSM Craft Links addon (1.x - 2.1.0). Options page: CraftLinks/Options.lua.

local _, ns = ...
local Core, S = ns.Core, ns.Suite
local TSM, Item, UI, Tooltip, Theme = Core.TSM, Core.Item, Core.UI, Core.Tooltip, Core.Theme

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

local COL_W, ROW_H = 280, 20
local LIST_W = COL_W - 24 -- 8px padding left, then the list, its thin scrollbar and 8px on the right

local panel, win, body, scroll, child, emptyText, statusText -- panel = the side panel (Core.UI.SidePanel)
local rows = {}
local anchorFrame -- TSM's Crafting window while it's open
local queueSig -- the queue as of the last refresh; a change resets the pending parts and redraws the rows
local labelsDirty = false -- item info arrived while the window shows: redraw the rows once
local pendingParts, pendingKey, pendingIndex = nil, nil, 0
M.rows = rows

local function SetWindowStatus(text)
  if statusText then statusText:SetText(text or "") end
end

local function ResetPending()
  pendingParts, pendingKey, pendingIndex = nil, nil, 0
end

-- ============================================================================
-- TSM data
-- ============================================================================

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
local function CraftLabel(q)
  local link = q.item and TSM.ItemLink(q.item)
  return link or RecipeName(q.recipe) or q.recipe
end

-- The crafted item's icon, or the recipe's spell icon (enchants)
local function CraftIcon(q)
  if q.item and q.item:match("^i:%d+") then return Item.Icon(q.item) end
  local spellID = tonumber(q.recipe:match("^r:(%d+)"))
  if spellID and C_Spell and C_Spell.GetSpellTexture then return C_Spell.GetSpellTexture(spellID) end
  if spellID and GetSpellTexture then return GetSpellTexture(spellID) end
end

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
local function BuildMessage(q, single)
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

-- The channel your chat box is set to right now (what Enter would send to)
local function CurrentChat()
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

-- Click on a craft: the next part of its message goes into the chat box.
-- Queued amount and 1x (single) keep separate parts, so they never mix.
local function LinkFor(recipe, single)
  local q = FindQueued(recipe)
  if not q then
    SetWindowStatus(Theme.Code("negative") .. "That's no longer in the queue.|r")
    ResetPending()
    return
  end

  local key = recipe .. (single and ":1x" or ":queued")
  if pendingKey ~= key or not pendingParts or pendingIndex >= #pendingParts then
    local parts, why = BuildMessage(q, single)
    if not parts then
      SetWindowStatus(why == "loading" and "Loading item info from the server. Click again in a second."
        or "No materials found.")
      ResetPending()
      return
    end
    pendingParts, pendingKey, pendingIndex = parts, key, 0
  end

  pendingIndex = pendingIndex + 1
  PutInChatBox(pendingParts[pendingIndex])
  local total, what = #pendingParts, single and "1x" or ("x" .. q.num)
  local done = "In the chat box (" .. what .. ")"
  if total == 1 then
    SetWindowStatus(done .. ".")
  elseif pendingIndex < total then
    SetWindowStatus(("Part %d of %d: %s. Click again for part %d."):format(pendingIndex, total, done, pendingIndex + 1))
  else
    SetWindowStatus(("Last part (%d of %d): %s."):format(pendingIndex, total, done))
  end
end

-- ============================================================================
-- Side window
-- ============================================================================

-- Preview of what a click puts in the chat box: part 1, plus the part count if it's split.
-- cache holds the built message per mode for one hover, so the redraws while item info pours in
-- (it floods during AH scans) don't rebuild it; only a "loading" result is rebuilt.
local function AddPreview(tt, q, single, cache)
  local mode = single and "1x" or "queued"
  local parts, why = cache[mode], nil
  if not parts then
    parts, why = BuildMessage(q, single)
    cache[mode] = parts
  end
  if not parts then
    tt:AddLine(why == "loading" and "Loading item info..." or "No materials found.", Theme.Color("textDim"))
    return
  end
  local r, g, b = Theme.Color("text")
  tt:AddLine(parts[1], r, g, b, true)
  if #parts > 1 then
    tt:AddLine(("(%d parts: click again for each)"):format(#parts), Theme.Color("textDim"))
  end
end

-- Previews what a click would do right now: the queued amount, or 1x while Shift is held.
-- Redrawn when Shift is pressed or released, and when item info arrives.
local function BuildRowTooltip(tt, row)
  local q = row.q
  local single = IsShiftKeyDown()
  local _, _, label = CurrentChat()
  tt:AddLine(CraftLabel(q) .. " x" .. (single and 1 or q.num)) -- x1 while Shift is held
  local ar, ag, ab = Theme.Color("accent")
  tt:AddLine("Preview of message (" .. (label or "?") .. "):", ar, ag, ab, true)
  AddPreview(tt, q, single, row.preview)
  tt:AddLine(" ")
  local dr, dg, db = Theme.Color("textDim")
  tt:AddLine(single and "Release shift for total queued materials" or "Hold shift for single craft materials",
    dr, dg, db, true)
end

local function GetRow(i)
  if rows[i] then return rows[i] end
  local row = UI.ListRow(child, LIST_W, ROW_H, { inset = 2, highlight = true, module = M })
  row:SetScript("OnClick", Core.Guard(M, "putting a craft's mats in the chat box", function(self)
    if self.q then LinkFor(self.q.recipe, IsShiftKeyDown()) end
  end))
  row:SetScript("OnEnter", function(self)
    self.preview = {} -- fresh message on every hover
    Tooltip.Show(self, function(tt) BuildRowTooltip(tt, self) end,
      { modifier = true, items = true, module = M, context = "previewing a craft's message" })
  end)
  row:SetScript("OnLeave", Tooltip.Hide)
  rows[i] = row
  return row
end

local function Layout()
  panel:Layout()
end
M.Layout = function() if panel then Layout() end end

-- One row per queued craft. Checked twice a second while the window shows (TSM has no queue event);
-- the rows are only redrawn when the queue changed, item info arrived, or force is set.
local function Refresh(force)
  if not win then return end
  local queue = TSM.Queue()
  local sigParts = {}
  for i, q in ipairs(queue) do sigParts[i] = q.recipe .. "=" .. q.num end
  local sig = table.concat(sigParts, ",")
  if sig ~= queueSig then -- queue changed: start any multi-part message over
    queueSig = sig
    ResetPending()
    SetWindowStatus("")
  elseif not force and not labelsDirty then
    return
  end
  labelsDirty = false

  local y = 0
  for i, q in ipairs(queue) do
    local row = GetRow(i)
    row.q = q
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", child, "TOPLEFT", 0, -y)
    row.icon:SetTexture(CraftIcon(q))
    row.text:SetText(CraftLabel(q))
    row.count:SetText("x" .. q.num)
    row:Show()
    y = y + ROW_H
  end
  for i = #queue + 1, #rows do rows[i]:Hide() end
  UI.SetListHeight(scroll, child, y)
  emptyText:SetText(#queue == 0 and "The crafting queue is empty." or "")
  Layout()
end
M.Refresh = function() Refresh(true) end

local function CreateWindow()
  panel = UI.SidePanel({
    name = "Craft Links",
    module = M,
    width = COL_W,
    collapsed = function() return M.db.global.collapsed end,
    setCollapsed = function(v) M.db.global.collapsed = v end,
  })
  win, body = panel.win, panel.body

  local title = Theme.Text(body:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "title")
  title:SetPoint("TOPLEFT", 8, -8)
  title:SetText("Craft Links")

  -- Fixed width + word wrap so it wraps instead of cutting off with "..."; the list starts below it
  local hint = Theme.Text(body:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  hint:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -4)
  hint:SetWidth(COL_W - 16)
  hint:SetJustifyH("LEFT")
  hint:SetWordWrap(true)
  if hint.SetMaxLines then hint:SetMaxLines(0) end -- 0 = no limit
  hint:SetText("Left-click: Link mats for the queued amount.\nShift-Left-click: Link mats for single craft.")

  scroll, child = UI.ScrollList(body, LIST_W)
  scroll:SetPoint("TOPLEFT", hint, "BOTTOMLEFT", 0, -8)
  scroll:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -16, 40)

  emptyText = Theme.Text(body:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  emptyText:SetPoint("TOPLEFT", scroll, "TOPLEFT", 4, -4)

  statusText = Theme.Text(body:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall"), "header")
  statusText:SetPoint("BOTTOMLEFT", 8, 8)
  statusText:SetPoint("BOTTOMRIGHT", -8, 8)
  statusText:SetHeight(28)
  statusText:SetWordWrap(true)
  statusText:SetJustifyH("LEFT")
  statusText:SetJustifyV("BOTTOM")

  UI.Throttle(win, 0.5, function() Refresh(false) end, M, "updating the craft list")
  M.frames = { win = win, body = body, toggle = panel.toggle, status = statusText, empty = emptyText, scroll = scroll }
end

-- TSM calls this with (true, frame) when its Crafting window opens and (false) when it closes.
-- The window docks to its right edge, top to bottom, so its height follows TSM's window.
local function OnCraftingUI(shown, frame)
  if shown and frame then
    anchorFrame = frame
    panel:Dock(frame)
    -- Item names/links can arrive after the rows are drawn; redraw once they do (only while shown)
    M:RegisterEvent("GET_ITEM_INFO_RECEIVED", function() labelsDirty = true end, "updating craft names")
    Refresh(true)
  else
    anchorFrame = nil
    M:UnregisterEvent("GET_ITEM_INFO_RECEIVED")
    panel:Dock(nil)
    ResetPending()
    SetWindowStatus("")
  end
end

-- ============================================================================
-- Setup (M.EnableWindow runs from M:OnEnable in Options.lua) + /robotools commands
-- ============================================================================

function M.EnableWindow()
  CreateWindow()
  local ok, err = TSM.RegisterUICallback("CRAFTING", "RoboToolsSuite:CraftLinks",
    Core.Guard(M, "opening or closing with TSM's Crafting window", OnCraftingUI))
  if not ok then M:Print("Couldn't attach to TSM's Crafting window: " .. tostring(err)) end
end

S.AddCommand("collapse", M, "Craft Links: collapse or expand the side window", function()
  if not anchorFrame then
    M:Print("Open TSM's Crafting window first. The Craft Links list sits on its right.")
    return
  end
  M.db.global.collapsed = not M.db.global.collapsed
  Layout()
end)

S.AddDevCommand("chat", M, "Craft Links: print the chat box limits it splits messages by", function()
  local editBox = (DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.editBox) or ChatFrame1EditBox
  local function Call(name) return editBox and editBox[name] and editBox[name](editBox) end
  local visible, raw = Item.ChatLimits()
  M:Print(("Chat box: visibleLimit=%s maxBytes=%s maxLetters=%s -> using visible %d, raw %d")
    :format(tostring(Call("GetVisibleTextByteLimit")), tostring(Call("GetMaxBytes")),
      tostring(Call("GetMaxLetters")), visible, raw))
end)
