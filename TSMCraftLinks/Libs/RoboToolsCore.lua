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

-- List row: icon, no-wrap text, and a right-aligned count the text can't push out of view.
-- opts.check = tick box on the left; opts.top = icon and count on the top line (room for a
-- second line under the text); opts.inset = icon/count distance from the edges (default 0);
-- opts.highlight = highlight on mouseover.
function UI.ListRow(parent, width, height, opts)
  opts = opts or {}
  local inset = opts.inset or 0
  local row = CreateFrame("Button", nil, parent)
  row:SetSize(width, height)
  if opts.highlight then row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD") end
  row.icon = row:CreateTexture(nil, "ARTWORK")
  row.icon:SetSize(16, 16)
  if opts.check then
    row.check = CreateFrame("CheckButton", nil, row, "UICheckButtonTemplate")
    row.check:SetSize(20, 20)
    row.check:SetPoint("LEFT", 0, 0)
    row.icon:SetPoint("LEFT", row.check, "RIGHT", 2, 0)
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
