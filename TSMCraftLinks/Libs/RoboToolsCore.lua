-- RoboToolsCore: shared code for RoboTools addons (TSM Group Mail Fix, TSM Craft Links, later the Suite).
--
-- Each addon loads its own copy into its private addon namespace (local _, ns = ...), so two
-- installed addons never share one copy or fight over which version wins. The Suite will load
-- one copy for all its modules.
--
-- Source of truth: robotools-addons/RoboToolsCore/RoboToolsCore.lua. Edit it there, then run
-- `python tests/sync_core.py` to copy it into each addon's Libs folder (syntax_check.py fails
-- if a copy differs).

local ADDON_NAME, ns = ...
local Core = { VERSION = 1, modules = {}, moduleOrder = {} }
ns.Core = Core

-- ============================================================================
-- Tables
-- ============================================================================

function Core.Copy(t)
  local out = {}
  for k, v in pairs(t or {}) do out[k] = type(v) == "table" and Core.Copy(v) or v end
  return out
end

-- Fill missing keys from defaults (tables are copied). Goes into nested tables, but not into
-- lists ({ "DNS" }), so a list the user emptied stays empty.
function Core.Fill(t, defaults)
  for k, v in pairs(defaults or {}) do
    if t[k] == nil then
      t[k] = type(v) == "table" and Core.Copy(v) or v
    elseif type(v) == "table" and type(t[k]) == "table" and v[1] == nil then
      Core.Fill(t[k], v)
    end
  end
  return t
end

-- ============================================================================
-- Realm, faction, character
-- ============================================================================

function Core.IsForever()
  return WOW_PROJECT_CAMELOT ~= nil and WOW_PROJECT_ID == WOW_PROJECT_CAMELOT
end

-- Same as TSM v4.15.9 (LibTSMWoW/Source/Util/SessionInfo.lua): on Forever the
-- "realm" is always the ruleset name and GetRealmName() is never used.
-- Cached: the ruleset can't change mid-session. First call is at PLAYER_LOGIN,
-- when the game rules are ready.
local cachedRealm
function Core.RealmName()
  if not cachedRealm then
    local name
    if Core.IsForever() then
      local isRP = C_GameRules.IsGameRuleActive(Enum.GameRule.RPRuleset)
      local isPvP = C_GameRules.IsGameRuleActive(Enum.GameRule.PvPRuleset)
      if C_GameRules.IsGameRuleActive(Enum.GameRule.HardcoreRuleset) then name = "Hardcore"
      elseif isRP and isPvP then name = "Roleplay PvP"
      elseif isRP then name = "Roleplay"
      elseif isPvP then name = "PvP"
      else name = "Normal" end
    else
      name = GetRealmName()
    end
    if not name or name == "" then return "?" end -- not ready yet, don't cache
    cachedRealm = name
  end
  return cachedRealm
end

-- TSM's factionrealm format: "Horde - Roleplay PvP". Also the name of each realm + faction's own profile.
function Core.RealmFaction()
  return (UnitFactionGroup("player") or "?") .. " - " .. Core.RealmName()
end

-- Full character name. Forever characters can have a surname ("Dha Bankha").
function Core.PlayerFullName()
  local name, surname = UnitName("player")
  if surname and surname ~= "" then
    local sep = Constants and Constants.CharacterNameSeparatorConsts
      and Constants.CharacterNameSeparatorConsts.CHARACTERNAME_SURNAME_SEPARATOR or " "
    return name .. sep .. surname
  end
  return name or "?"
end

-- Matches TSM's disambiguated name: just the full name on Forever (names are unique), Name-Realm elsewhere.
function Core.CharKey()
  if Core.IsForever() then return Core.PlayerFullName() end
  return (gsub(Core.PlayerFullName() .. "-" .. (GetRealmName() or ""), "%s+", ""))
end

-- ============================================================================
-- Events: one frame for the whole core. Owners (modules, the tooltip helper) register
-- handlers; the game event is only registered while someone listens.
-- ============================================================================

local frame = CreateFrame("Frame")
Core.frame = frame
local handlers = {} -- handlers[event][owner] = fn(event, ...)
local LIFECYCLE = { ADDON_LOADED = true, PLAYER_LOGIN = true }

local function Register(owner, event, fn)
  local list = handlers[event]
  if not list then
    list = {}
    handlers[event] = list
  end
  if not next(list) and not LIFECYCLE[event] then frame:RegisterEvent(event) end
  list[owner] = fn
end

local function Unregister(owner, event)
  local list = handlers[event]
  if not list or not list[owner] then return end
  list[owner] = nil
  if not next(list) and not LIFECYCLE[event] then frame:UnregisterEvent(event) end
end

function Core.IsRegistered(owner, event)
  return handlers[event] ~= nil and handlers[event][owner] ~= nil
end

-- ============================================================================
-- Modules
-- ============================================================================

local Module = {}
Module.__index = Module

-- spec = { title, svName, schema, migrations = { [n] = fn(sv) }, defaults = { global = {}, profile = {} } }
-- migrations[n] upgrades saved settings to schema n; they run in order at PLAYER_LOGIN.
-- Lifecycle: M:OnInitialize() at ADDON_LOADED (don't read settings yet), then at PLAYER_LOGIN
-- the settings are migrated and filled (M.db) and M:OnEnable() runs.
function Core:NewModule(name, spec)
  local M = setmetatable({ name = name, spec = spec, title = spec.title or name }, Module)
  self.modules[name] = M
  self.moduleOrder[#self.moduleOrder + 1] = M
  return M
end

function Core:GetModule(name)
  return self.modules[name]
end

function Module:RegisterEvent(event, fn) Register(self, event, fn) end
function Module:UnregisterEvent(event) Unregister(self, event) end

function Module:Print(msg)
  print("|cff33ff99" .. self.title .. "|r: " .. msg)
end

-- key is the SlashCmdList key ("TSMGROUPMAILFIX"); commands = { "/gmf", "/groupmailfix" }
function Module:RegisterSlash(key, commands, fn)
  for i, cmd in ipairs(commands) do _G["SLASH_" .. key .. i] = cmd end
  SlashCmdList[key] = fn
end

-- ============================================================================
-- Saved settings (M.db). Modules only touch M.db, never their SavedVariables global, so the
-- Suite can hand a module part of its own saved settings later without the module changing.
--   sv = { schema = N, global = { account-wide }, profiles = { [name] = {...} },
--          assign = { ["Horde - Roleplay PvP"] = profile name } }
-- Each realm + faction uses its own profile (named like "Horde - Roleplay PvP") unless it was
-- pointed at another saved one. Every character there shares it.
-- ============================================================================

local DB = {}
DB.__index = DB

local function NewDB(M, sv)
  local spec = M.spec
  sv.profiles = sv.profiles or {}
  for n = (sv.schema or 0) + 1, spec.schema or 0 do
    if spec.migrations and spec.migrations[n] then spec.migrations[n](sv) end
    sv.schema = n
  end
  sv.global = Core.Fill(sv.global or {}, spec.defaults and spec.defaults.global)
  sv.assign = sv.assign or {}
  local db = setmetatable({ sv = sv, module = M, global = sv.global,
    defaults = spec.defaults and spec.defaults.profile or {} }, DB)
  db:Refresh()
  return db
end

function DB:FillProfile(p)
  return Core.Fill(p, self.defaults)
end

function DB:GetProfileName()
  local home = Core.RealmFaction()
  local name = self.sv.assign[home]
  if name and self.sv.profiles[name] then return name end
  return home
end

-- Re-reads the active profile (creating and filling it if needed) into db.profile.
-- Every profile change below calls it, so db.profile is always the active, filled profile.
function DB:Refresh()
  local name = self:GetProfileName()
  self.sv.profiles[name] = self:FillProfile(self.sv.profiles[name] or {})
  self.profile = self.sv.profiles[name]
  return self.profile
end

function DB:Changed()
  self:Refresh()
  local M = self.module
  if M.OnProfileChanged then M:OnProfileChanged() end
end

function DB:HasProfile(name)
  return self.sv.profiles[name] ~= nil
end

function DB:ListProfiles()
  local names = {}
  for name in pairs(self.sv.profiles) do names[#names + 1] = name end
  table.sort(names, function(a, b) return a:lower() < b:lower() end)
  return names
end

-- Profile names other than the active one (for Copy From and Delete)
function DB:OtherProfiles()
  local list, current = {}, self:GetProfileName()
  for _, name in ipairs(self:ListProfiles()) do
    if name ~= current then list[#list + 1] = name end
  end
  return list
end

-- Point this realm + faction at a profile (created if new, as a copy of copyFrom when given)
function DB:UseProfile(name, copyFrom)
  if not self.sv.profiles[name] then
    self.sv.profiles[name] = self:FillProfile(copyFrom and Core.Copy(copyFrom) or {})
  end
  local home = Core.RealmFaction()
  self.sv.assign[home] = name ~= home and name or nil
  self:Changed()
end

-- Copy every setting from another profile into the active one
function DB:CopyProfile(source)
  self.sv.profiles[self:GetProfileName()] = self:FillProfile(Core.Copy(self.sv.profiles[source]))
  self:Changed()
end

function DB:ResetProfile(name)
  self.sv.profiles[name] = self:FillProfile({})
  self:Changed()
end

-- Anything using it goes back to its own realm - faction profile. The active one can't be deleted.
function DB:DeleteProfile(name)
  if name == self:GetProfileName() then return false end
  self.sv.profiles[name] = nil
  for key, assigned in pairs(self.sv.assign) do
    if assigned == name then self.sv.assign[key] = nil end
  end
  self:Changed()
  return true
end

-- ============================================================================
-- Lifecycle
-- ============================================================================

frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_LOGIN")
frame:SetScript("OnEvent", function(_, event, ...)
  if event == "ADDON_LOADED" and ... == ADDON_NAME then
    for _, M in ipairs(Core.moduleOrder) do
      if M.OnInitialize then M:OnInitialize() end
    end
  elseif event == "PLAYER_LOGIN" then
    for _, M in ipairs(Core.moduleOrder) do
      if M.spec.svName then
        _G[M.spec.svName] = _G[M.spec.svName] or {}
        M.db = NewDB(M, _G[M.spec.svName])
      end
      if M.OnEnable then M:OnEnable() end
    end
  end
  local list = handlers[event]
  if list then
    for owner, fn in pairs(list) do fn(event, ...) end
  end
end)

-- ============================================================================
-- TSM (every call pcall-wrapped: TSM can be mid-load or change its API)
-- ============================================================================

local TSM = {}
Core.TSM = TSM

local function Call(name, ...)
  local fn = TSM_API and TSM_API[name]
  if not fn then return false, "TSM_API." .. name .. " missing" end
  return pcall(fn, ...)
end

-- TSM's item string for a link, or "i:<id>" if TSM can't make one
function TSM.ItemString(link)
  local ok, itemString = Call("ToItemString", link)
  if ok and itemString then return itemString end
  local id = type(link) == "string" and link:match("item:(%d+)")
  return id and ("i:" .. id)
end

function TSM.PriceValue(source, itemString)
  local ok, value = Call("GetCustomPriceValue", source, itemString)
  return ok and type(value) == "number" and value or nil
end

-- true, or false + TSM's error message
function TSM.IsPriceValid(source)
  local ok, valid, err = Call("IsCustomPriceValid", source)
  if not ok then return false, tostring(valid) end
  return valid, err
end

function TSM.GroupPath(itemString)
  local ok, path = Call("GetGroupPathByItem", itemString)
  return ok and path or nil
end

function TSM.GroupPaths()
  local ok, paths = Call("GetGroupPaths", {})
  return ok and type(paths) == "table" and paths or {}
end

-- TSM group paths use ` between levels: "Farming`DNS" -> { "Farming", "DNS" }
function TSM.GroupLevels(path)
  local levels = {}
  for level in (path or ""):gmatch("[^`]+") do levels[#levels + 1] = level end
  return levels
end

local function ReadQueue(list)
  for _, recipeString, itemString, num in TSM_API.CraftingQueueIterator() do
    if type(recipeString) == "string" and recipeString:match("^r:%d+") and type(num) == "number" and num > 0 then
      list[#list + 1] = { recipe = recipeString, item = type(itemString) == "string" and itemString or nil, num = num }
    end
  end
end

-- Queued crafts: { { recipe = "r:123", item = "i:456" or nil, num = 3 }, ... }
function TSM.Queue()
  local list = {}
  if not (TSM_API and TSM_API.CraftingQueueIterator) or not pcall(ReadQueue, list) then return {} end
  return list
end

-- Mats for one craft: { [itemString] = quantity }, or nil if TSM failed
function TSM.QueueMats(recipe)
  local mats = {}
  if not Call("GetCraftingQueueItemMaterials", recipe, mats) then return nil end
  return mats
end

function TSM.ItemName(itemString)
  local ok, name = Call("GetItemName", itemString)
  return ok and name or nil
end

-- TSM's hand-built link: fine in UI, but chat drops it (use Core.Item.ChatLink for chat)
function TSM.ItemLink(itemString)
  local ok, link = Call("GetItemLink", itemString)
  return ok and link or nil
end

function TSM.IsUIVisible(ui)
  local ok, visible = Call("IsUIVisible", ui)
  return ok and visible or false
end

-- ok, err
function TSM.RegisterUICallback(ui, name, fn)
  return Call("RegisterUICallback", ui, name, fn)
end

-- ============================================================================
-- Items + chat
-- ============================================================================

local Item = {}
Core.Item = Item

local GetInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
local RequestLoad = C_Item and C_Item.RequestLoadItemDataByID
local MAX_CHAT = 255

-- Icon for an item ID, link or "i:123" item string
function Item.Icon(item)
  if type(item) == "string" then
    local id = item:match("^i:(%d+)")
    if id then item = tonumber(id) end
  end
  if C_Item and C_Item.GetItemIconByID then return C_Item.GetItemIconByID(item) end
  if GetItemIcon then return GetItemIcon(item) end
end

-- A real Blizzard item link. TSM_API.GetItemLink hand-builds links ("|Hitem:123|h"),
-- which look fine in UI but the chat server silently drops messages containing them.
-- Returns link, name; or nil, nil, true while the client is still loading the item.
function Item.ChatLink(itemString)
  local id = tonumber(itemString:match("^i:(%d+)"))
  if not id then return nil end
  local name, link = GetInfo(id)
  if link then return link, name end
  if RequestLoad then RequestLoad(id) end
  return nil, nil, true
end

-- Text you'd actually see in chat: link codes stripped, "[Black Pearl]x1"
function Item.VisibleText(s)
  s = s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|cnIQ%d:", ""):gsub("|cn[^:|]*:", "")
  s = s:gsub("|H.-|h", ""):gsub("|h", ""):gsub("|r", ""):gsub("|A.-|a", "")
  return s
end

-- Limits from the real chat box, so a message is exactly what you could type yourself.
-- Modern clients cap the *visible* text at 255 and allow more raw bytes for links.
function Item.ChatLimits()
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

-- ============================================================================
-- Tooltip at the cursor. Show() remembers the owner and redraws while it still owns
-- GameTooltip: on Shift/Ctrl/Alt changes (modifier = true) and when item info arrives
-- (items = true). The events are only registered while such a tooltip is up.
-- ============================================================================

local Tooltip = {}
Core.Tooltip = Tooltip
local ttOwner, ttBuild, ttOpts

local function DrawTooltip()
  GameTooltip:SetOwner(ttOwner, "ANCHOR_CURSOR")
  ttBuild(GameTooltip)
  GameTooltip:Show()
end

local function StopTooltipEvents()
  Unregister(Tooltip, "MODIFIER_STATE_CHANGED")
  Unregister(Tooltip, "GET_ITEM_INFO_RECEIVED")
end

local function OnTooltipEvent()
  if not ttOwner then return end
  if not GameTooltip:IsOwned(ttOwner) then
    ttOwner, ttBuild = nil, nil
    StopTooltipEvents()
    return
  end
  DrawTooltip()
end

-- build(tooltip) adds the lines; opts = { modifier = true, items = true }
function Tooltip.Show(owner, build, opts)
  ttOwner, ttBuild, ttOpts = owner, build, opts or {}
  StopTooltipEvents()
  DrawTooltip()
  if ttOpts.modifier then Register(Tooltip, "MODIFIER_STATE_CHANGED", OnTooltipEvent) end
  if ttOpts.items then Register(Tooltip, "GET_ITEM_INFO_RECEIVED", OnTooltipEvent) end
end

-- Redraw now (after a click changed what it says), if owner's tooltip is still up
function Tooltip.Refresh(owner)
  if ttOwner == owner and GameTooltip:IsOwned(owner) then DrawTooltip() end
end

function Tooltip.Hide()
  ttOwner, ttBuild = nil, nil
  StopTooltipEvents()
  GameTooltip_Hide()
end

-- ============================================================================
-- UI widgets
-- ============================================================================

local UI = {}
Core.UI = UI
UI.BACKDROP_TEMPLATE = BackdropTemplateMixin and "BackdropTemplate" or nil

-- See-through tooltip-style box (black background at `alpha`, grey border)
function UI.Box(f, alpha)
  if not f.SetBackdrop then return end
  f:SetBackdrop({
    bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    edgeSize = 12,
    insets = { left = 3, right = 3, top = 3, bottom = 3 },
  })
  f:SetBackdropColor(0, 0, 0, alpha)
  f:SetBackdropBorderColor(0.6, 0.6, 0.6)
end

-- Scrollbar only when the list (scroll.contentH) is taller than the space it has. Checked on every
-- list update and whenever the scroll area resizes or shows; the scroll template re-shows the bar when
-- the range changes, so that's hooked too. Height 0 = not laid out yet; OnSizeChanged rechecks.
function UI.FitScrollBar(sf)
  local sb, h = sf.ScrollBar, sf:GetHeight()
  if type(sb) ~= "table" or type(h) ~= "number" or h <= 0 then return end
  local overflow = (sf.contentH or 0) > h + 1
  sb:SetShown(overflow)
  if not overflow then sf:SetVerticalScroll(0) end
end

-- A scroll frame with a `width`-wide child for rows. The caller anchors the scroll frame.
function UI.ScrollList(parent, width)
  local scroll = CreateFrame("ScrollFrame", nil, parent, "UIPanelScrollFrameTemplate")
  local child = CreateFrame("Frame", nil, scroll)
  child:SetSize(width, 1)
  scroll:SetScrollChild(child)
  scroll:HookScript("OnScrollRangeChanged", UI.FitScrollBar)
  scroll:HookScript("OnSizeChanged", UI.FitScrollBar)
  scroll:HookScript("OnShow", UI.FitScrollBar)
  return scroll, child
end

-- Content height of a list, then show or hide its scrollbar
function UI.SetListHeight(scroll, child, h)
  child:SetHeight(math.max(h, 1))
  scroll.contentH = h
  UI.FitScrollBar(scroll)
end

-- Small gold text button (+, -, <, >), white while hovered. tipText() gives its cursor tooltip.
function UI.GlyphButton(parent, size, tipText)
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(size, size)
  b.glyph = b:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
  b.glyph:SetPoint("CENTER", 0, 1)
  b:SetScript("OnEnter", function(self)
    self.glyph:SetTextColor(1, 1, 1)
    if tipText then Tooltip.Show(self, function(tt) tt:AddLine(tipText(self), 1, 1, 1, true) end) end
  end)
  b:SetScript("OnLeave", function(self)
    self.glyph:SetTextColor(1, 0.82, 0)
    Tooltip.Hide()
  end)
  return b
end

-- List row: icon, no-wrap text, and a right-aligned count the text can't push out of view.
-- opts.action = a GlyphButton on the left (row.action, with row.action.row = row; opts.actionTip(button)
-- for its tooltip);
-- opts.top = icon and count on the top line (room for a second line under the text);
-- opts.inset = icon/count distance from the edges (default 0); opts.highlight = highlight on mouseover.
function UI.ListRow(parent, width, height, opts)
  opts = opts or {}
  local inset = opts.inset or 0
  local row = CreateFrame("Button", nil, parent)
  row:SetSize(width, height)
  if opts.highlight then row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD") end
  row.icon = row:CreateTexture(nil, "ARTWORK")
  row.icon:SetSize(16, 16)
  if opts.action then
    row.action = UI.GlyphButton(row, 18, opts.actionTip)
    row.action.row = row
    if opts.top then row.action:SetPoint("TOPLEFT", 0, 0) else row.action:SetPoint("LEFT", 0, 0) end
    row.icon:SetPoint("LEFT", row.action, "RIGHT", 2, 0)
  elseif opts.top then
    row.icon:SetPoint("TOPLEFT", 2, -2)
  else
    row.icon:SetPoint("LEFT", inset, 0)
  end
  row.count = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  if opts.top then
    row.count:SetPoint("RIGHT", row, "TOPRIGHT", 0, -10) -- level with the icon
  else
    row.count:SetPoint("RIGHT", row, "RIGHT", -inset, 0)
  end
  row.text = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  row.text:SetPoint("LEFT", row.icon, "RIGHT", 4, 0)
  row.text:SetPoint("RIGHT", row.count, "LEFT", -4, 0)
  row.text:SetJustifyH("LEFT")
  row.text:SetWordWrap(false)
  return row
end

-- Plain gold < / > collapse button (text, so it shows on every client); white while hovered.
-- tipText() gives its tooltip line; onClick(self) flips the state; the tooltip follows the new state.
function UI.CollapseToggle(parent, tipText, onClick)
  local toggle = CreateFrame("Button", nil, parent)
  toggle:SetSize(18, 18)
  toggle.glyph = toggle:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
  toggle.glyph:SetPoint("CENTER", 0, 1)
  toggle:SetScript("OnClick", function(self)
    onClick(self)
    Tooltip.Refresh(self)
  end)
  toggle:SetScript("OnEnter", function(self)
    self.glyph:SetTextColor(1, 1, 1)
    Tooltip.Show(self, function(tt) tt:AddLine(tipText()) end)
  end)
  toggle:SetScript("OnLeave", function(self)
    self.glyph:SetTextColor(1, 0.82, 0)
    Tooltip.Hide()
  end)
  return toggle
end

-- Row of tabs across the top of a window. tabs = { { key, label, tip (text or function) }, ... }; onSelect(key) runs on a
-- click. bar:Select(key) shows which one is open (bright box) without calling onSelect.
-- The tabs share the bar's width evenly; anchor the bar's left and right edges.
function UI.TabBar(parent, tabs, onSelect)
  local bar = CreateFrame("Frame", nil, parent)
  bar:SetHeight(22)
  bar.buttons = {}
  local n = #tabs
  for i, tab in ipairs(tabs) do
    local b = CreateFrame("Button", nil, bar, UI.BACKDROP_TEMPLATE)
    b.key = tab.key
    b:SetHeight(22)
    b.text = b:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
    b.text:SetPoint("CENTER", 0, 0)
    b.text:SetText(tab.label)
    b:SetScript("OnClick", function(self) onSelect(self.key) end)
    b:SetScript("OnEnter", function(self)
      if not self.selected then self.text:SetTextColor(1, 1, 1) end
      if tab.tip then
        Tooltip.Show(self, function(tt)
          tt:AddLine(type(tab.tip) == "function" and tab.tip() or tab.tip, 1, 1, 1, true)
        end)
      end
    end)
    b:SetScript("OnLeave", function(self)
      bar:Select(bar.selected)
      Tooltip.Hide()
    end)
    bar.buttons[i] = b
  end
  local function Place()
    local w = bar:GetWidth()
    if type(w) ~= "number" or w <= 0 then return end
    local each = (w - (n - 1) * 2) / n
    for i, b in ipairs(bar.buttons) do
      b:ClearAllPoints()
      b:SetPoint("TOPLEFT", bar, "TOPLEFT", (i - 1) * (each + 2), 0)
      b:SetWidth(each)
    end
  end
  bar:SetScript("OnSizeChanged", Place)
  bar.Place = Place

  function bar:Select(key)
    Place() -- in case the bar got its width before OnSizeChanged was hooked
    self.selected = key
    for _, b in ipairs(self.buttons) do
      b.selected = b.key == key
      UI.Box(b, b.selected and 0.9 or 0.35)
      if b.SetBackdropBorderColor then
        if b.selected then b:SetBackdropBorderColor(1, 0.82, 0) else b:SetBackdropBorderColor(0.4, 0.4, 0.4) end
      end
      if b.selected then b.text:SetTextColor(1, 0.82, 0) else b.text:SetTextColor(0.6, 0.6, 0.6) end
    end
  end
  return bar
end

-- A scroll list in sections, each with a small header that hides when the section is empty.
-- list:Set(sections, emptyText) where sections = { { title, items, rowType, rowHeight, fill(row, item) }, ... };
-- makeRow(rowType, child) builds a row of that type (rows are pooled per type).
-- list.footer (optional FontString on list.child) sits under the last row, or under the empty text.
-- Returns the list; list.scroll / list.child are the frames (anchor list.scroll).
function UI.SectionList(parent, width, makeRow)
  local scroll, child = UI.ScrollList(parent, width)
  local list = { scroll = scroll, child = child, pools = {}, headers = {} }
  list.empty = child:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  list.empty:SetPoint("TOPLEFT", child, "TOPLEFT", 2, -4)
  list.empty:SetWidth(width - 4)
  list.empty:SetJustifyH("LEFT")

  local function Header(i)
    local h = list.headers[i]
    if not h then
      h = child:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
      h:SetJustifyH("LEFT")
      list.headers[i] = h
    end
    return h
  end

  function list:Set(sections, emptyText)
    local used, y, total = {}, 0, 0
    self.shown = {} -- shown rows, top to bottom
    for i, section in ipairs(sections) do
      local h = Header(i)
      local items = section.items or {}
      if #items > 0 then
        h:ClearAllPoints()
        h:SetPoint("TOPLEFT", child, "TOPLEFT", 2, -(y + 2))
        h:SetText(section.title)
        h:Show()
        y = y + 16
        local pool = self.pools[section.rowType] or {}
        self.pools[section.rowType] = pool
        for _, item in ipairs(items) do
          used[section.rowType] = (used[section.rowType] or 0) + 1
          local n = used[section.rowType]
          local row = pool[n]
          if not row then
            row = makeRow(section.rowType, child)
            pool[n] = row
          end
          row.data, row.section = item, section
          row:ClearAllPoints()
          row:SetPoint("TOPLEFT", child, "TOPLEFT", 0, -y)
          section.fill(row, item)
          row:Show()
          self.shown[#self.shown + 1] = row
          y = y + section.rowHeight
        end
        total = total + #items
        y = y + 4
      else
        h:Hide()
      end
    end
    for i = #sections + 1, #self.headers do self.headers[i]:Hide() end
    for rowType, pool in pairs(self.pools) do
      for n = (used[rowType] or 0) + 1, #pool do pool[n]:Hide() end
    end
    self.empty:SetText(total == 0 and (emptyText or "") or "")
    if total == 0 then y = 20 end
    if self.footer then
      self.footer:ClearAllPoints()
      self.footer:SetPoint("TOPLEFT", child, "TOPLEFT", 2, -(y + 2))
      y = y + 24 -- room for the footer (2 lines if it wraps)
    end
    UI.SetListHeight(scroll, child, y)
    self.count = total
    return total
  end
  return list
end

-- Full width with body shown, or a thin strip with just the toggle, centered at the top.
-- < collapses, > expands. With a label the strip's button reads "DNS >" at normal size, as wide as the strip.
function UI.ApplyCollapsed(f, body, toggle, collapsed, width, stripWidth, label)
  f:SetWidth(collapsed and stripWidth or width)
  body:SetShown(not collapsed)
  if label then
    toggle.glyph:SetFontObject(collapsed and "GameFontNormal" or "GameFontNormalLarge")
    toggle.glyph:SetText(collapsed and (label .. " >") or "<")
    toggle:SetSize(collapsed and stripWidth - 4 or 18, 18)
    if toggle:IsMouseOver() then toggle.glyph:SetTextColor(1, 1, 1) end -- SetFontObject resets the hover color
  else
    toggle.glyph:SetText(collapsed and ">" or "<")
  end
  toggle:ClearAllPoints()
  if collapsed then
    toggle:SetPoint("TOP", f, "TOP", 0, -4)
  else
    toggle:SetPoint("TOPRIGHT", f, "TOPRIGHT", -3, -4)
  end
end

-- Dock f to the right edge of target, top to bottom, so its height follows target's
function UI.DockRight(f, target)
  f:ClearAllPoints()
  f:SetPoint("TOPLEFT", target, "TOPRIGHT", 2, 0)
  f:SetPoint("BOTTOMLEFT", target, "BOTTOMRIGHT", 2, 0)
  f:SetFrameStrata(target:GetFrameStrata())
  f:SetFrameLevel(target:GetFrameLevel() + 20)
end

-- Run fn every `seconds` while f is shown
function UI.Throttle(f, seconds, fn)
  local elapsed = 0
  f:SetScript("OnUpdate", function(_, dt)
    elapsed = elapsed + dt
    if elapsed < seconds then return end
    elapsed = 0
    fn()
  end)
end

-- A TSM window that has no API callback (e.g. "MAILING"). Every TSM window registers itself
-- in UISpecialFrames (so Esc closes it) and has a resize button.
function UI.FindTSMWindow(ui)
  if not TSM.IsUIVisible(ui) then return end
  for _, name in ipairs(UISpecialFrames) do
    local f = _G[name]
    if type(f) == "table" and f.resizeBtn and f.resizeIcon and f.IsShown and f:IsShown() then
      return f
    end
  end
end

-- ============================================================================
-- Options page (Options > AddOns): scrolls, with a Save bar pinned at the bottom that's
-- disabled until a box changes. Boxes save on Save (or Enter for one box), Esc undoes typing;
-- checkboxes, sliders and profile changes save instantly. Built from rows that each have
-- Load() (show the saved value) and optionally IsDirty() / Commit().
-- ============================================================================

local Options = {}
Core.Options = Options
local Page = {}
Page.__index = Page

-- opts.onChange() runs after a setting changes (e.g. redraw the module's UI).
-- opts.profileText = { copy = ..., reset = ... } overrides the confirm popups' wording.
-- opts.popupPrefix names the popups (<prefix>_COPY_PROFILE etc.), unique per module.
function Options.NewPage(M, opts)
  local outer = CreateFrame("Frame")
  outer.name = M.title
  local scroll = CreateFrame("ScrollFrame", nil, outer, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", 0, -4)
  scroll:SetPoint("BOTTOMRIGHT", -28, 40) -- room for the Save bar
  local panel = CreateFrame("Frame", nil, scroll)
  panel:SetSize(650, 1000)
  scroll:SetScrollChild(panel)

  local page = setmetatable({ M = M, outer = outer, panel = panel, rows = {}, opts = opts or {} }, Page)
  page.onChange = page.opts.onChange or function() end

  local GetMeta = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
  local title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
  title:SetPoint("TOPLEFT", 16, -16)
  title:SetText(M.title .. "  |cff888888v" .. (GetMeta(ADDON_NAME, "Version") or "?") .. "|r")
  page.title = title

  -- Save button + state text
  local saveBtn = Options.SmallButton(outer, "Save", 90)
  saveBtn:SetPoint("BOTTOMRIGHT", outer, "BOTTOMRIGHT", -16, 10)
  saveBtn:Disable()
  local saveState = outer:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
  saveState:SetPoint("RIGHT", saveBtn, "LEFT", -8, 0)
  page.saveBtn, page.saveState, page.justSaved = saveBtn, saveState, false
  saveBtn:SetScript("OnClick", function()
    for _, row in ipairs(page.rows) do
      if row.Commit then row.Commit() end
    end
    page.justSaved = true
    page:Reload() -- also refreshes the Save state, now showing "Saved"
    page.onChange()
    C_Timer.After(3, function() -- "Saved" fades back to nothing
      page.justSaved = false
      page:UpdateSaveState()
    end)
  end)

  outer:SetScript("OnShow", function() page:Reload() end)
  return page
end

function Page:UpdateSaveState()
  local dirty = false
  for _, row in ipairs(self.rows) do
    if row.IsDirty and row.IsDirty() then dirty = true end
  end
  self.saveBtn:SetEnabled(dirty)
  if dirty then
    self.justSaved = false
    self.saveState:SetText("Unsaved changes")
    self.saveState:SetTextColor(1, 0.6, 0.1)
  elseif self.justSaved then
    self.saveState:SetText("Saved")
    self.saveState:SetTextColor(0.4, 1, 0.4)
  else
    self.saveState:SetText("")
  end
end

function Page:Reload()
  for _, row in ipairs(self.rows) do row.Load() end
  self:UpdateSaveState()
end

-- Adds a row (anything with Load()); returns anchor so calls chain
function Page:Add(anchor, row)
  self.rows[#self.rows + 1] = row
  return anchor
end

-- A row that only refreshes something when the page loads
function Page:Loader(load)
  self.rows[#self.rows + 1] = { Load = load }
end

-- Text under anchor. font defaults to small white, y to -8, width to 600.
function Page:Text(anchor, text, font, y, width)
  local fs = self.panel:CreateFontString(nil, "ARTWORK", font or "GameFontHighlightSmall")
  fs:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, y or -8)
  fs:SetWidth(width or 600)
  fs:SetJustifyH("LEFT")
  fs:SetText(text or "")
  return fs
end

function Page:Header(anchor, text, gap)
  local fs = self.panel:CreateFontString(nil, "ARTWORK", "GameFontNormal")
  fs:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, gap or -22)
  fs:SetText(text)
  return fs
end

function Page:Note(anchor, text)
  return self:Text(anchor, text, "GameFontDisableSmall")
end

-- Green "OK" or a red error next to a box
function Options.SetCheckStatus(fs, ok, text)
  fs:SetText(text or "")
  if ok then fs:SetTextColor(0.4, 1, 0.4) else fs:SetTextColor(1, 0.4, 0.4) end
end

-- Label + edit box + status text (check(statusFontString) fills it). Returns the label, for anchoring.
function Page:EditRow(anchor, label, getter, setter, check)
  local panel, page = self.panel, self
  local text = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
  text:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -14)
  text:SetWidth(170)
  text:SetJustifyH("LEFT")
  text:SetText(label)

  local box = CreateFrame("EditBox", nil, panel, "InputBoxTemplate")
  box:SetSize(180, 20)
  box:SetPoint("LEFT", text, "RIGHT", 8, 0)
  box:SetAutoFocus(false)

  local status = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
  status:SetPoint("LEFT", box, "RIGHT", 10, 0)
  status:SetWidth(240)
  status:SetJustifyH("LEFT")

  local row = {}
  function row.Load()
    box:SetText(getter() or "")
    box:SetCursorPosition(0)
    if check then check(status) end
  end
  function row.IsDirty()
    return strtrim(box:GetText() or "") ~= strtrim(getter() or "")
  end
  function row.Commit()
    if row.IsDirty() then setter(box:GetText()) end
    row.Load()
  end
  box:SetScript("OnEnterPressed", function(b)
    row.Commit()
    b:ClearFocus()
    page.onChange()
    page:UpdateSaveState()
  end)
  box:SetScript("OnEscapePressed", function(b)
    row.Load()
    b:ClearFocus()
    page:UpdateSaveState()
  end)
  box:SetScript("OnTextChanged", function() page:UpdateSaveState() end)
  return self:Add(text, row)
end

-- Checkbox that saves on click. after() runs next (default: the page's onChange).
function Page:CheckRow(anchor, label, getter, setter, after)
  local panel = self.panel
  after = after or self.onChange
  local holder = CreateFrame("Frame", nil, panel)
  holder:SetSize(26, 26)
  holder:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -8)
  local cb = CreateFrame("CheckButton", nil, holder, "UICheckButtonTemplate")
  cb:SetSize(26, 26)
  cb:SetPoint("TOPLEFT", -4, 0)
  local text = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
  text:SetPoint("LEFT", cb, "RIGHT", 4, 0)
  text:SetText(label)
  cb:SetScript("OnClick", function(b)
    setter(b:GetChecked() and true or false)
    after()
  end)
  return self:Add(holder, { Load = function() cb:SetChecked(getter()) end })
end

-- Label + slider + percent text, saving as it moves. Built by hand (no template) so it looks the
-- same on every client. after() runs on each step (default: the page's onChange).
function Page:SliderRow(anchor, label, minV, maxV, step, getter, setter, after)
  local panel = self.panel
  after = after or self.onChange
  local text = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
  text:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -16)
  text:SetWidth(170)
  text:SetJustifyH("LEFT")
  text:SetText(label)

  local slider = CreateFrame("Slider", nil, panel, UI.BACKDROP_TEMPLATE)
  slider:SetOrientation("HORIZONTAL")
  slider:SetSize(180, 17)
  slider:SetPoint("LEFT", text, "RIGHT", 8, 0)
  if slider.SetBackdrop then
    slider:SetBackdrop({
      bgFile = "Interface\\Buttons\\UI-SliderBar-Background",
      edgeFile = "Interface\\Buttons\\UI-SliderBar-Border",
      tile = true, tileSize = 8, edgeSize = 8,
      insets = { left = 3, right = 3, top = 6, bottom = 6 },
    })
  end
  slider:SetThumbTexture("Interface\\Buttons\\UI-SliderBar-Button-Horizontal")
  slider:SetMinMaxValues(minV, maxV)
  slider:SetValueStep(step)
  if slider.SetObeyStepOnDrag then slider:SetObeyStepOnDrag(true) end
  slider:EnableMouseWheel(true)

  local value = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
  value:SetPoint("LEFT", slider, "RIGHT", 10, 0)

  local loading = false
  slider:SetScript("OnValueChanged", function(_, v)
    v = math.floor(v / step + 0.5) * step
    value:SetText(("%d%%"):format(math.floor(v * 100 + 0.5)))
    if loading then return end
    setter(v)
    after()
  end)
  slider:SetScript("OnMouseWheel", function(s, delta)
    s:SetValue(s:GetValue() + delta * step)
  end)
  return self:Add(text, { Load = function()
    loading = true
    slider:SetValue(getter())
    value:SetText(("%d%%"):format(math.floor(getter() * 100 + 0.5)))
    loading = false
  end })
end

function Options.SmallButton(parent, text, width)
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetSize(width, 22)
  b:SetText(text)
  return b
end

-- Dropdown of profile names. With isSelected it's a pick-one list that shows the
-- choice (Set active profile); without, a pick-to-act menu (Copy From, Delete).
-- Uses the modern dropdown where the client has it, else the old UIDropDownMenu.
-- Returns the frame, an update function and the x offset to line it up with labels.
local dropdownCount = 0
function Options.ProfileDropdown(parent, width, placeholder, getList, isSelected, onPick)
  local ok, dd = pcall(CreateFrame, "DropdownButton", nil, parent, "WowStyle1DropdownTemplate")
  if ok and dd and dd.SetupMenu then
    dd:SetWidth(width)
    if dd.SetDefaultText then dd:SetDefaultText(placeholder) end
    dd:SetupMenu(function(_, root)
      for _, name in ipairs(getList()) do
        if isSelected then
          root:CreateRadio(name, function() return isSelected(name) end, function() onPick(name) end)
        else
          root:CreateButton(name, function() onPick(name) end)
        end
      end
    end)
    return dd, function()
      dd:GenerateMenu()
      dd:SetEnabled(#getList() > 0)
    end, 0
  end
  dropdownCount = dropdownCount + 1
  dd = CreateFrame("Frame", ADDON_NAME .. "Dropdown" .. dropdownCount, parent, "UIDropDownMenuTemplate")
  UIDropDownMenu_SetWidth(dd, width - 30)
  UIDropDownMenu_Initialize(dd, function(_, level)
    for _, name in ipairs(getList()) do
      local info = UIDropDownMenu_CreateInfo()
      info.text = name
      info.notCheckable = not isSelected
      info.checked = isSelected and isSelected(name) or nil
      info.func = function() onPick(name); CloseDropDownMenus() end
      UIDropDownMenu_AddButton(info, level)
    end
  end)
  return dd, function()
    local text = placeholder
    if isSelected then
      for _, name in ipairs(getList()) do if isSelected(name) then text = name end end
    end
    UIDropDownMenu_SetText(dd, text)
    if #getList() > 0 then UIDropDownMenu_EnableDropDown(dd) else UIDropDownMenu_DisableDropDown(dd) end
  end, -16
end

-- The profile section, laid out like the Ace3 profile panel most addons use: one column,
-- a short description above each control. Reset / New / Set active / Copy From / Delete,
-- with confirm popups, all driven by M.db.
function Page:ProfileSection(anchor)
  local page, M, panel = self, self.M, self.panel
  local db = function() return M.db end
  local prefix = self.opts.popupPrefix or (ADDON_NAME:upper() .. "_" .. M.name:upper())
  local texts = self.opts.profileText or {}
  local function Done()
    page:Reload()
    page.onChange()
  end

  StaticPopupDialogs[prefix .. "_COPY_PROFILE"] = {
    text = texts.copy or "Copy every setting from \"%s\" into \"%s\"? This replaces its settings.",
    button1 = ACCEPT,
    button2 = CANCEL,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    OnAccept = function(_, source)
      local target = db():GetProfileName()
      db():CopyProfile(source)
      M:Print(("Copied \"%s\" into \"%s\"."):format(source, target))
      Done()
    end,
  }
  StaticPopupDialogs[prefix .. "_RESET_PROFILE"] = {
    text = texts.reset or "Reset profile \"%s\" to the defaults?",
    button1 = OKAY or "Okay",
    button2 = CANCEL,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    OnAccept = function(_, name)
      db():ResetProfile(name)
      M:Print(("Reset profile \"%s\" to the defaults."):format(name))
      Done()
    end,
  }
  StaticPopupDialogs[prefix .. "_DELETE_PROFILE"] = {
    text = "Delete profile \"%s\"? Anything using it goes back to its own realm - faction profile.",
    button1 = DELETE or "Delete",
    button2 = CANCEL,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    OnAccept = function(_, name)
      if db():DeleteProfile(name) then
        M:Print("Deleted profile \"" .. name .. "\". Now using \"" .. db():GetProfileName() .. "\".")
      end
      Done()
    end,
  }

  local profHeader = self:Header(anchor, "Profile")
  local WIDTH = 400

  local function Label(a, text, y)
    local fs = panel:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    fs:SetPoint("TOPLEFT", a, "BOTTOMLEFT", 0, y or -8)
    fs:SetText(text)
    return fs
  end

  -- Intro, then Reset Profile with the current profile beside it
  local profNote = self:Text(profHeader, "", nil, -8)
  local resetBtn = Options.SmallButton(panel, "Reset Profile", 200)
  resetBtn:SetPoint("TOPLEFT", profNote, "BOTTOMLEFT", 0, -8)
  resetBtn:SetScript("OnClick", function()
    local name = db():GetProfileName()
    StaticPopup_Show(prefix .. "_RESET_PROFILE", name, nil, name)
  end)
  local curText = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
  curText:SetPoint("LEFT", resetBtn, "RIGHT", 8, 0)

  -- New, or pick an existing profile
  local pickDesc = self:Text(resetBtn, "Create a new profile by typing a name in the box and pressing Enter, " ..
    "or pick one of your saved profiles.", nil, -14)
  local newLabel = Label(pickDesc, "New")
  local newBox = CreateFrame("EditBox", nil, panel, "InputBoxTemplate")
  newBox:SetSize(WIDTH, 20)
  newBox:SetAutoFocus(false)
  newBox:SetPoint("TOPLEFT", newLabel, "BOTTOMLEFT", 6, -4)
  newBox:SetScript("OnEnterPressed", function(b)
    local name = strtrim(b:GetText() or "")
    b:SetText("")
    b:ClearFocus()
    if name == "" then return end
    if db():HasProfile(name) then
      M:Print("Switched to existing profile \"" .. name .. "\".")
    else
      M:Print("Created profile \"" .. name .. "\". " .. Core.RealmFaction() .. " now uses it.")
    end
    db():UseProfile(name)
    Done()
  end)
  newBox:SetScript("OnEscapePressed", function(b) b:SetText(""); b:ClearFocus() end)

  local activeLabel = Label(newLabel, "Set active profile", -34)
  local activeDD, activeUpdate, ddX = Options.ProfileDropdown(panel, WIDTH, "",
    function() return db():ListProfiles() end,
    function(name) return name == db():GetProfileName() end,
    function(name) db():UseProfile(name); Done() end)
  activeDD:SetPoint("TOPLEFT", activeLabel, "BOTTOMLEFT", ddX, -4)

  -- Copy From
  local copyDesc = self:Text(activeLabel, "Copy the settings from another saved profile into the active one.", nil, -40)
  local copyLabel = Label(copyDesc, "Copy From")
  local copyDD, copyUpdate = Options.ProfileDropdown(panel, WIDTH, "", function() return db():OtherProfiles() end, nil,
    function(name) StaticPopup_Show(prefix .. "_COPY_PROFILE", name, db():GetProfileName(), name) end)
  copyDD:SetPoint("TOPLEFT", copyLabel, "BOTTOMLEFT", ddX, -4)

  -- Delete a Profile
  local delDesc = self:Text(copyLabel, "Delete saved profiles you no longer use.", nil, -40)
  local delLabel = Label(delDesc, "Delete a Profile")
  local delDD, delUpdate = Options.ProfileDropdown(panel, WIDTH, "", function() return db():OtherProfiles() end, nil,
    function(name) StaticPopup_Show(prefix .. "_DELETE_PROFILE", name, nil, name) end)
  delDD:SetPoint("TOPLEFT", delLabel, "BOTTOMLEFT", ddX, -4)

  local spacer = CreateFrame("Frame", nil, panel)
  spacer:SetSize(1, 1)
  spacer:SetPoint("TOPLEFT", delLabel, "BOTTOMLEFT", 0, -30)

  -- Copy From / Delete labels go grey when there's nothing to pick, like Ace3
  local function Grey(fs, enabled)
    if enabled then fs:SetTextColor(1, 0.82, 0) else fs:SetTextColor(0.5, 0.5, 0.5) end
  end

  self:Loader(function()
    curText:SetText(("Current Profile: |cffffd100%s|r"):format(db():GetProfileName()))
    profNote:SetText(("Each realm and faction gets its own profile automatically, shared by all your characters there " ..
      "(you're on %s). Reset Profile puts the active profile back to its defaults."):format(Core.RealmFaction()))
    activeUpdate()
    copyUpdate()
    delUpdate()
    local others = #db():OtherProfiles() > 0
    Grey(copyLabel, others)
    Grey(delLabel, others)
  end)
  return spacer
end

-- Adds the page to Options > AddOns
function Page:Register()
  if Settings and Settings.RegisterCanvasLayoutCategory then
    self.category = Settings.RegisterCanvasLayoutCategory(self.outer, self.M.title)
    Settings.RegisterAddOnCategory(self.category)
  elseif InterfaceOptions_AddCategory then
    InterfaceOptions_AddCategory(self.outer)
  end
end

function Page:Open()
  if self.category and Settings and Settings.OpenToCategory then
    Settings.OpenToCategory(self.category:GetID())
  elseif InterfaceOptionsFrame_OpenToCategory then
    InterfaceOptionsFrame_OpenToCategory(self.outer)
    InterfaceOptionsFrame_OpenToCategory(self.outer) -- old client bug: first call can land on the wrong page
  end
end
