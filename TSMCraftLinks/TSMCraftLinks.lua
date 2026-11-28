-- TSM Craft Links: a side window on TSM's Crafting window listing every queued craft.
-- Click a craft: its mats for the queued amount go into the chat box as links with counts.
-- Shift-click: the same for 1x of the craft. Nothing is sent for you: you press Enter.
-- Long lists are split into 255-character parts; click again for each part.

local TITLE = "TSM Craft Links"
local MAX_CHAT = 255
local COL_W, STRIP_W, ROW_H = 280, 24, 20
local BG_ALPHA = 0.75 -- see-through background, like Mail Fix's panel
local BACKDROP_TEMPLATE = BackdropTemplateMixin and "BackdropTemplate" or nil

local win, body, scroll, child, emptyText, statusText, toggle
local rows = {}
local anchorFrame -- TSM's Crafting window while it's open
local hoveredRow -- row whose tooltip is showing (re-drawn when item info arrives)
local summary = "" -- "3 queued crafts", for the collapse button's tooltip
local queueSig -- the queue as of the last refresh; a change resets the pending parts
local pendingParts, pendingKey, pendingIndex = nil, nil, 0

local function Print(msg)
  print("|cff33ff99" .. TITLE .. "|r: " .. msg)
end

local function SetStatus(text)
  if statusText then statusText:SetText(text or "") end
end

local function ResetPending()
  pendingParts, pendingKey, pendingIndex = nil, nil, 0
end

-- ============================================================================
-- Saved settings (TSMCraftLinksDB), account-wide
--   schema = 1
--   collapsed = true while the side window is collapsed to a strip
-- ============================================================================

local function DB() return TSMCraftLinksDB end

local function MigrateSchema()
  TSMCraftLinksDB = TSMCraftLinksDB or {}
  local db = TSMCraftLinksDB
  if not db.schema then -- v2.0: first saved settings
    db.collapsed = db.collapsed or false
    db.schema = 1
  end
end

-- ============================================================================
-- TSM data
-- ============================================================================

-- Queued crafts: { recipe = "r:123", item = "i:456" or nil, num = 3 }
local function GetQueue()
  local list = {}
  local ok = pcall(function()
    for _, recipeString, itemString, num in TSM_API.CraftingQueueIterator() do
      if type(recipeString) == "string" and recipeString:match("^r:%d+") and type(num) == "number" and num > 0 then
        list[#list + 1] = { recipe = recipeString, item = type(itemString) == "string" and itemString or nil, num = num }
      end
    end
  end)
  if not ok then return {} end
  return list
end

local function FindQueued(recipe)
  for _, q in ipairs(GetQueue()) do
    if q.recipe == recipe then return q end
  end
end

local function ItemName(itemString)
  local ok, name = pcall(TSM_API.GetItemName, itemString)
  return (ok and name) or itemString
end

-- The recipe's spell name (used for enchants, which have no crafted item)
local function RecipeName(recipe)
  local spellID = tonumber(recipe:match("^r:(%d+)"))
  return spellID and ((C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(spellID))
    or (GetSpellInfo and GetSpellInfo(spellID)))
end

-- Display text for a queued craft: the crafted item's link, or the recipe's spell name (enchants)
local function CraftLabel(q)
  if q.item then
    local ok, link = pcall(TSM_API.GetItemLink, q.item)
    if ok and link then return link end
  end
  return RecipeName(q.recipe) or q.recipe
end

-- The crafted item's icon, or the recipe's spell icon (enchants)
local function CraftIcon(q)
  local id = q.item and tonumber(q.item:match("^i:(%d+)"))
  if id and C_Item and C_Item.GetItemIconByID then return C_Item.GetItemIconByID(id) end
  if id and GetItemIcon then return GetItemIcon(id) end
  local spellID = tonumber(q.recipe:match("^r:(%d+)"))
  if spellID and C_Spell and C_Spell.GetSpellTexture then return C_Spell.GetSpellTexture(spellID) end
  if spellID and GetSpellTexture then return GetSpellTexture(spellID) end
end

local GetInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
local RequestLoad = C_Item and C_Item.RequestLoadItemDataByID

-- A real Blizzard item link. TSM_API.GetItemLink hand-builds links ("|Hitem:123|h"),
-- which look fine in UI but the chat server silently drops messages containing them.
-- Returns link, name; or nil, nil, true while the client is still loading the item.
local function ChatLink(itemString)
  local id = tonumber(itemString:match("^i:(%d+)"))
  if not id then return nil end
  local name, link = GetInfo(id)
  if link then return link, name end
  if RequestLoad then RequestLoad(id) end
  return nil, nil, true
end

-- "Mats for [Item]x3: " (the craft count only when it's more than 1).
-- Enchants have no item, so they use the recipe name. Second return: item info still loading.
local function MessagePrefix(q, num)
  local label, loading
  if q.item then
    local link, name, isLoading = ChatLink(q.item)
    label, loading = link or name, isLoading
  end
  label = label or RecipeName(q.recipe) or "this craft"
  local count = num > 1 and ("x" .. num) or ""
  return "Mats for " .. label .. count .. ": ", loading
end

-- Total mats for `num` crafts of a queued recipe (everything needed, regardless of what you own).
-- Second return is true if some item info is still loading (try again in a moment).
local function CollectMats(q, num)
  local mats = {}
  if not pcall(TSM_API.GetCraftingQueueItemMaterials, q.recipe, mats) then return {}, false end
  local out, loading = {}, false
  for itemString, qty in pairs(mats) do
    local n = math.ceil(qty * num)
    if n > 0 then
      local link, name, isLoading = ChatLink(itemString)
      if isLoading then loading = true end
      name = name or ItemName(itemString)
      -- Unlinkable (not a normal item): plain text, which chat always accepts
      out[#out + 1] = { link = link or name, name = name, num = n }
    end
  end
  table.sort(out, function(a, b) return a.name:lower() < b.name:lower() end)
  return out, loading
end

-- Text you'd actually see in chat: link codes stripped, "[Black Pearl]x1"
local function VisibleText(s)
  s = s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|cnIQ%d:", ""):gsub("|cn[^:|]*:", "")
  s = s:gsub("|H.-|h", ""):gsub("|h", ""):gsub("|r", ""):gsub("|A.-|a", "")
  return s
end

-- Limits from the real chat box, so a part is exactly what you could type yourself.
-- Modern clients cap the *visible* text at 255 and allow more raw bytes for links.
local function ChatLimits()
  local editBox = (DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.editBox) or ChatFrame1EditBox
  local visible, raw = MAX_CHAT, MAX_CHAT
  if editBox then
    local v = editBox.GetVisibleTextByteLimit and editBox:GetVisibleTextByteLimit()
    if v and v > 0 then
      visible = v
      local b = editBox.GetMaxBytes and editBox:GetMaxBytes()
      local l = editBox.GetMaxLetters and editBox:GetMaxLetters()
      raw = (b and b > 0 and b - 1) or (l and l > 0 and l) or 1000
    else
      local l = editBox.GetMaxLetters and editBox:GetMaxLetters()
      if l and l > 0 then visible, raw = l, l end
    end
  end
  return visible, raw
end

local function Fits(text, visibleLimit, rawLimit)
  return #text <= rawLimit and #VisibleText(text) <= visibleLimit
end

-- "Mats for [Item]x3: [Mat]x4, [Mat]x1" split into chat-sized parts.
-- Every mat shows its count, even x1. Later parts start with "(cont.)".
local function BuildParts(mats, prefix)
  local visibleLimit, rawLimit = ChatLimits()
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
    label = "whisper to " .. (target or "?")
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
    Print(text)
  end
end

-- Click on a craft: the next part of its message goes into the chat box.
-- Queued amount and 1x (single) keep separate parts, so they never mix.
local function LinkFor(recipe, single)
  local q = FindQueued(recipe)
  if not q then
    SetStatus("|cffff6666That's no longer in the queue.|r")
    ResetPending()
    return
  end

  local key = recipe .. (single and ":1x" or ":queued")
  if pendingKey ~= key or not pendingParts or pendingIndex >= #pendingParts then
    local parts, why = BuildMessage(q, single)
    if not parts then
      SetStatus(why == "loading" and "Loading item info from the server. Click again in a second."
        or "No materials found.")
      ResetPending()
      return
    end
    pendingParts, pendingKey, pendingIndex = parts, key, 0
  end

  pendingIndex = pendingIndex + 1
  PutInChatBox(pendingParts[pendingIndex])
  local total, what = #pendingParts, single and "1x" or ("x" .. q.num)
  local done = "In the chat box (" .. what .. "). Press Enter to send"
  if total == 1 then
    SetStatus(done .. ".")
  elseif pendingIndex < total then
    SetStatus(("Part %d of %d: %s. Click again for part %d."):format(pendingIndex, total, done, pendingIndex + 1))
  else
    SetStatus(("Last part (%d of %d): %s."):format(pendingIndex, total, done))
  end
end

-- ============================================================================
-- Side window
-- ============================================================================

-- Preview of what a click puts in the chat box: part 1, plus the part count if it's split
local function AddPreview(tt, q, single)
  local parts, why = BuildMessage(q, single)
  if not parts then
    tt:AddLine(why == "loading" and "Loading item info..." or "No materials found.", 0.7, 0.7, 0.7)
    return
  end
  tt:AddLine(parts[1], 1, 1, 1, true)
  if #parts > 1 then
    tt:AddLine(("(%d parts: click again for each)"):format(#parts), 0.7, 0.7, 0.7)
  end
end

-- Previews what a click would do right now: the queued amount, or 1x while Shift is held.
-- Redrawn when Shift is pressed or released (MODIFIER_STATE_CHANGED).
local function ShowRowTooltip(row)
  local q = row.q
  local single = IsShiftKeyDown()
  local _, _, label = CurrentChat()
  hoveredRow = row
  GameTooltip:SetOwner(row, "ANCHOR_CURSOR")
  GameTooltip:AddLine(CraftLabel(q) .. " x" .. q.num)
  if single then
    GameTooltip:AddLine(("Shift-click: puts the mats for 1x in your chat box (%s):"):format(label or "?"),
      1, 0.82, 0, true)
  else
    GameTooltip:AddLine(("Click: puts the mats for x%d in your chat box (%s):"):format(q.num, label or "?"),
      1, 0.82, 0, true)
  end
  AddPreview(GameTooltip, q, single)
  GameTooltip:AddLine(" ")
  if single then
    GameTooltip:AddLine(("Let go of Shift for the queued amount (x%d)."):format(q.num), 0.6, 0.6, 0.6, true)
  else
    GameTooltip:AddLine("Hold Shift to see the 1x version; shift-click puts that in instead.", 0.6, 0.6, 0.6, true)
  end
  GameTooltip:AddLine("Nothing is sent until you press Enter.", 0.6, 0.6, 0.6, true)
  GameTooltip:Show()
end

local function GetRow(i)
  if rows[i] then return rows[i] end
  local row = CreateFrame("Button", nil, child)
  row:SetSize(COL_W - 40, ROW_H)
  row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
  row.icon = row:CreateTexture(nil, "ARTWORK")
  row.icon:SetSize(16, 16)
  row.icon:SetPoint("LEFT", 2, 0)
  row.count = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  row.count:SetPoint("RIGHT", -2, 0)
  row.text = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  row.text:SetPoint("LEFT", row.icon, "RIGHT", 4, 0)
  row.text:SetPoint("RIGHT", row.count, "LEFT", -4, 0)
  row.text:SetJustifyH("LEFT")
  row.text:SetWordWrap(false)
  row:SetScript("OnClick", function(self)
    if self.q then LinkFor(self.q.recipe, IsShiftKeyDown()) end
  end)
  row:SetScript("OnEnter", ShowRowTooltip)
  row:SetScript("OnLeave", function()
    hoveredRow = nil
    GameTooltip_Hide()
  end)
  rows[i] = row
  return row
end

-- Scrollbar only when the list (scroll.contentH) is taller than the space it has. Checked on every
-- refresh and whenever the scroll area resizes or shows; the scroll template re-shows the bar when
-- the range changes, so that's hooked too. Height 0 = not laid out yet; OnSizeChanged rechecks.
local function FitScrollBar(sf)
  local sb, h = sf.ScrollBar, sf:GetHeight()
  if type(sb) ~= "table" or type(h) ~= "number" or h <= 0 then return end
  local overflow = (sf.contentH or 0) > h + 1
  sb:SetShown(overflow)
  if not overflow then sf:SetVerticalScroll(0) end
end

-- Full width, or a thin strip with just the > button
local function Layout()
  local collapsed = DB().collapsed
  win:SetWidth(collapsed and STRIP_W or COL_W)
  body:SetShown(not collapsed)
  -- < collapses, > expands. On the strip the button sits centered at the top.
  toggle.glyph:SetText(collapsed and ">" or "<")
  toggle:ClearAllPoints()
  if collapsed then
    toggle:SetPoint("TOP", win, "TOP", 0, -4)
  else
    toggle:SetPoint("TOPRIGHT", win, "TOPRIGHT", -3, -4)
  end
end

-- One row per queued craft. Runs twice a second while the window shows (TSM has no queue event).
local function Refresh()
  if not win then return end
  local queue = GetQueue()
  local sigParts = {}
  local y = 0
  for i, q in ipairs(queue) do
    sigParts[i] = q.recipe .. "=" .. q.num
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
  child:SetHeight(math.max(y, 1))
  scroll.contentH = y
  FitScrollBar(scroll)
  emptyText:SetText(#queue == 0 and "The crafting queue is empty." or "")
  summary = #queue == 1 and "1 queued craft" or (#queue .. " queued crafts")

  local sig = table.concat(sigParts, ",")
  if sig ~= queueSig then -- queue changed: start any multi-part message over
    queueSig = sig
    ResetPending()
    SetStatus("")
  end
  Layout()
end

local function CreateWindow()
  win = CreateFrame("Frame", nil, UIParent, BACKDROP_TEMPLATE)
  win:SetWidth(COL_W)
  if win.SetBackdrop then
    win:SetBackdrop({
      bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
      edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
      edgeSize = 12,
      insets = { left = 3, right = 3, top = 3, bottom = 3 },
    })
    win:SetBackdropColor(0, 0, 0, BG_ALPHA)
    win:SetBackdropBorderColor(0.6, 0.6, 0.6)
  end
  win:EnableMouse(true) -- don't click through to the world
  win:Hide()

  body = CreateFrame("Frame", nil, win) -- everything but the collapse button
  body:SetAllPoints()

  local title = body:CreateFontString(nil, "ARTWORK", "GameFontNormal")
  title:SetPoint("TOPLEFT", 8, -8)
  title:SetText("Craft Links")

  -- Fixed width + word wrap so it wraps instead of cutting off with "..."; the list starts below it
  local hint = body:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  hint:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -4)
  hint:SetWidth(COL_W - 16)
  hint:SetJustifyH("LEFT")
  hint:SetWordWrap(true)
  if hint.SetMaxLines then hint:SetMaxLines(0) end -- 0 = no limit
  hint:SetText("Click: mats for the queued amount. Shift-click: 1x. Goes in the chat box; you press Enter.")

  scroll = CreateFrame("ScrollFrame", nil, body, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", hint, "BOTTOMLEFT", 0, -8)
  scroll:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -28, 40)
  child = CreateFrame("Frame", nil, scroll)
  child:SetSize(COL_W - 40, 1)
  scroll:SetScrollChild(child)
  scroll:HookScript("OnScrollRangeChanged", FitScrollBar)
  scroll:HookScript("OnSizeChanged", FitScrollBar)
  scroll:HookScript("OnShow", FitScrollBar)

  emptyText = body:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  emptyText:SetPoint("TOPLEFT", scroll, "TOPLEFT", 4, -4)

  statusText = body:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
  statusText:SetPoint("BOTTOMLEFT", 8, 8)
  statusText:SetPoint("BOTTOMRIGHT", -8, 8)
  statusText:SetHeight(28)
  statusText:SetWordWrap(true)
  statusText:SetJustifyH("LEFT")
  statusText:SetJustifyV("BOTTOM")

  -- Plain gold < / > (text, so it shows on every client); white while hovered
  toggle = CreateFrame("Button", nil, win)
  toggle:SetSize(18, 18)
  toggle.glyph = toggle:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
  toggle.glyph:SetPoint("CENTER", 0, 1)
  toggle:SetScript("OnClick", function(self)
    DB().collapsed = not DB().collapsed
    Layout()
    if GameTooltip:IsOwned(self) then self:GetScript("OnEnter")(self) end -- tooltip follows the new state
  end)
  toggle:SetScript("OnEnter", function(self)
    self.glyph:SetTextColor(1, 1, 1)
    GameTooltip:SetOwner(self, "ANCHOR_CURSOR")
    GameTooltip:AddLine(DB().collapsed and "Expand \"Craft Links\"" or "Collapse \"Craft Links\"")
    GameTooltip:AddLine(summary, 1, 1, 1)
    GameTooltip:AddLine(DB().collapsed and "Click to show the list." or "Click to shrink it to a thin strip.",
      0.6, 0.6, 0.6)
    GameTooltip:Show()
  end)
  toggle:SetScript("OnLeave", function(self)
    self.glyph:SetTextColor(1, 0.82, 0)
    GameTooltip_Hide()
  end)

  local elapsed = 0
  win:SetScript("OnUpdate", function(_, dt)
    elapsed = elapsed + dt
    if elapsed < 0.5 then return end
    elapsed = 0
    Refresh()
  end)
end

-- TSM calls this with (true, frame) when its Crafting window opens and (false) when it closes.
-- The window docks to its right edge, top to bottom, so its height follows TSM's window.
local function OnCraftingUI(shown, frame)
  if shown and frame then
    anchorFrame = frame
    win:ClearAllPoints()
    win:SetPoint("TOPLEFT", frame, "TOPRIGHT", 2, 0)
    win:SetPoint("BOTTOMLEFT", frame, "BOTTOMRIGHT", 2, 0)
    win:SetFrameStrata(frame:GetFrameStrata())
    win:SetFrameLevel(frame:GetFrameLevel() + 20)
    win:Show()
    Refresh()
  else
    anchorFrame = nil
    win:Hide()
    ResetPending()
    SetStatus("")
  end
end

-- ============================================================================
-- Events + slash command
-- ============================================================================

local f = CreateFrame("Frame")
f:RegisterEvent("PLAYER_LOGIN")
f:RegisterEvent("GET_ITEM_INFO_RECEIVED")
f:RegisterEvent("MODIFIER_STATE_CHANGED")
f:SetScript("OnEvent", function(self, event)
  if event == "PLAYER_LOGIN" then
    self:UnregisterEvent("PLAYER_LOGIN") -- one-time setup
    MigrateSchema()
    CreateWindow()
    local ok, err = pcall(TSM_API.RegisterUICallback, "CRAFTING", "TSMCraftLinks:SideWindow", OnCraftingUI)
    if not ok then Print("Couldn't attach to TSM's Crafting window: " .. tostring(err)) end
  elseif event == "GET_ITEM_INFO_RECEIVED" or event == "MODIFIER_STATE_CHANGED" then
    -- Redraw a hovered craft's preview: Shift switched it between queued and 1x,
    -- or it said "Loading" and the item info is in now
    if hoveredRow and GameTooltip:IsOwned(hoveredRow) then ShowRowTooltip(hoveredRow) end
  end
end)

SLASH_TSMCRAFTLINKS1 = "/tcl"
SlashCmdList.TSMCRAFTLINKS = function(msg)
  if strtrim(msg or ""):lower() == "debug" then
    local editBox = (DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.editBox) or ChatFrame1EditBox
    local function Call(name) return editBox and editBox[name] and editBox[name](editBox) end
    local visible, raw = ChatLimits()
    Print(("Chat box: visibleLimit=%s maxBytes=%s maxLetters=%s -> using visible %d, raw %d")
      :format(tostring(Call("GetVisibleTextByteLimit")), tostring(Call("GetMaxBytes")),
        tostring(Call("GetMaxLetters")), visible, raw))
    return
  end
  if not anchorFrame then
    Print("Open TSM's Crafting window first. The Craft Links list sits on its right.")
    return
  end
  DB().collapsed = not DB().collapsed
  Layout()
end
