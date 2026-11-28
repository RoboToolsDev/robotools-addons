-- TSM Group Mail Fix: one click at the mailbox = one mail of flagged items to the right alt.
-- The flag logic lives in TSM. Retune your sources there and this follows along.
-- /gmf for commands, /gmf opt for the options panel.

local ADDON_NAME = "TSMGroupMailFix"
local TITLE = "TSM Group Mail Fix"
local ICON = "Interface\\Icons\\INV_Letter_15"
local MAX_ATTACH = ATTACHMENTS_MAX_SEND or 12
local LEGACY_PROFILE = "Default" -- v1.4-1.6 shared profile name, kept for migration

-- One row per Send button. flag is the default TSM source (changeable per profile).
-- Add a row here to mail another flag to another alt.
local KINDS = {
  { key = "ah", label = "AH", flag = "zpostaucnow" },
  { key = "de", label = "DE", flag = "zdenow" },
}

local DEFAULT_DNM_GROUPS = { "DNS" }
local DEFAULT_OPACITY = 0.75 -- mailbox panel background
local DEFAULT_COLLAPSED = { ignored = true } -- columns collapsed until you open them

local buttons, pending = {}, false
local Refresh -- mailbox side panel; defined with the mailbox code
local bar, mailOpen = nil, false -- bar holds the side panel; follows whichever mail UI is showing
local settingsCategory, optionsPanel, minimapIcon
local ReloadOptions -- set once the panel exists

local function Print(msg)
  print("|cff33ff99" .. TITLE .. "|r: " .. msg)
end

local function Copy(t)
  local out = {}
  for k, v in pairs(t or {}) do out[k] = type(v) == "table" and Copy(v) or v end
  return out
end

-- ============================================================================
-- Saved settings (TSMGroupMailFixDB)
--   profiles[name] = { alts = {ah, de}, flags = {ah, de}, dnmGroups = {...}, skipUngrouped }
--   assign["Horde - Roleplay PvP"] = profile name (nil = the realm - faction's own profile)
--   schema = 4 (2: v1.7 profiles follow realm + faction; 3: v1.8.2; 4: v2.0 panel settings)
--   minimap = { hide, minimapPos }  (account-wide)
--   panel = { collapsed = { ah, de, ignored = true/false }, opacity }  (account-wide, v2.0+;
--     a column missing from collapsed uses DEFAULT_COLLAPSED)
-- ============================================================================

local function DB() return TSMGroupMailFixDB end

local function IsForever()
  return WOW_PROJECT_CAMELOT ~= nil and WOW_PROJECT_ID == WOW_PROJECT_CAMELOT
end

-- Same as TSM v4.15.9 (LibTSMWoW/Source/Util/SessionInfo.lua): on Forever the
-- "realm" is always the ruleset name and GetRealmName() is never used.
-- Cached: the ruleset can't change mid-session, and Profile() asks for it constantly.
-- First call is at PLAYER_LOGIN (MigrateSchema), when the game rules are ready.
local cachedRealm
local function RealmName()
  if not cachedRealm then
    local name
    if IsForever() then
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

-- TSM's factionrealm format: "Horde - Roleplay PvP". Display only.
local function RealmFaction()
  return (UnitFactionGroup("player") or "?") .. " - " .. RealmName()
end

-- Full character name. Forever characters can have a surname ("Dha Bankha").
local function PlayerFullName()
  local name, surname = UnitName("player")
  if surname and surname ~= "" then
    local sep = Constants and Constants.CharacterNameSeparatorConsts
      and Constants.CharacterNameSeparatorConsts.CHARACTERNAME_SURNAME_SEPARATOR or " "
    return name .. sep .. surname
  end
  return name or "?"
end

-- Key for "which profile does this character use". Matches TSM's disambiguated
-- name: just the full name on Forever (names are unique), Name-Realm elsewhere.
local function CharKey()
  if IsForever() then return PlayerFullName() end
  return (gsub(PlayerFullName() .. "-" .. (GetRealmName() or ""), "%s+", ""))
end

local function FillProfile(p)
  p.alts = p.alts or {}
  p.flags = p.flags or {}
  p.dnmGroups = p.dnmGroups or Copy(DEFAULT_DNM_GROUPS)
  if p.skipUngrouped == nil then p.skipUngrouped = false end
  return p
end

-- Mailbox side panel settings, shared by every profile
local function PanelSettings()
  local s = DB().panel or {}
  DB().panel = s
  s.collapsed = s.collapsed or {}
  s.opacity = s.opacity or DEFAULT_OPACITY
  return s
end

local function IsCollapsed(key)
  local v = PanelSettings().collapsed[key]
  if v == nil then return DEFAULT_COLLAPSED[key] or false end
  return v
end

-- Each realm + faction uses its own profile ("Horde - Roleplay PvP") unless it was
-- pointed at another saved one. Every character there shares it.
local function ProfileName()
  local home = RealmFaction()
  local name = (DB().assign or {})[home]
  if name and DB().profiles[name] then return name end
  return home
end

local function Profile()
  local name = ProfileName()
  DB().profiles[name] = FillProfile(DB().profiles[name] or {})
  return DB().profiles[name]
end

local function ProfileNames()
  local names = {}
  Profile() -- make sure the current one exists
  for name in pairs(DB().profiles) do names[#names + 1] = name end
  table.sort(names, function(a, b) return a:lower() < b:lower() end)
  return names
end

-- Point this realm + faction at a profile (created if new)
local function UseProfile(name, copyFrom)
  if not DB().profiles[name] then
    DB().profiles[name] = FillProfile(copyFrom and Copy(copyFrom) or {})
  end
  DB().assign[RealmFaction()] = name ~= RealmFaction() and name or nil
end

-- Anything using it goes back to its own realm - faction profile
local function DeleteProfile(name)
  if name == ProfileName() then return false end
  DB().profiles[name] = nil
  for key, assigned in pairs(DB().assign) do
    if assigned == name then DB().assign[key] = nil end
  end
  return true
end

-- Set up = at least one alt filled in
local function IsSetUp(p)
  for _, kind in ipairs(KINDS) do
    if p.alts[kind.key] and p.alts[kind.key] ~= "" then return true end
  end
  return false
end

local function GetAlt(kind)
  local alt = Profile().alts[kind.key]
  if alt and alt ~= "" then return alt end
end

local function SetAlt(kind, name)
  name = strtrim(name or "")
  Profile().alts[kind.key] = name ~= "" and name or nil
end

local function GetFlag(kind)
  return Profile().flags[kind.key] or kind.flag
end

local function SetFlag(kind, v)
  v = strtrim(v or "")
  Profile().flags[kind.key] = (v ~= "" and v ~= kind.flag) and v or nil
end

local function DnmText()
  return table.concat(Profile().dnmGroups, ", ")
end

local function SetDnm(text)
  local list = {}
  for name in (text or ""):gmatch("[^,]+") do
    name = strtrim(name)
    if name ~= "" then list[#list + 1] = name end
  end
  Profile().dnmGroups = list
end

local function MigrateOldSettings()
  local db = DB()
  -- v1.1/1.2: profiles[realm - faction] = { ah, de } plus account-wide flags/skipGroups
  for key, p in pairs(db.profiles) do
    if not p.alts then
      db.profiles[key] = FillProfile({
        alts = { ah = p.ah, de = p.de },
        flags = Copy(db.flags),
        dnmGroups = db.skipGroups and Copy(db.skipGroups) or nil,
      })
    end
  end
  db.flags, db.skipGroups = nil, nil
end

-- v1.1-1.3 named profiles after "<realm> - <faction>" (v1.3.0 with a blank realm).
-- Rename this character's old profile to "Default" so the saved alts carry over.
-- Needs the player's faction, so it runs at PLAYER_LOGIN.
local function MigrateToDefaultProfile()
  local db = DB()
  if db.assign == nil then return end
  if not db.profiles[LEGACY_PROFILE] then
    local faction = UnitFactionGroup("player") or "?"
    local candidates = {}
    for _, key in ipairs({ RealmName() .. " - " .. faction, " - " .. faction }) do
      if db.assign[key] then candidates[#candidates + 1] = db.assign[key] end
      candidates[#candidates + 1] = key
    end
    local source
    for _, name in ipairs(candidates) do
      if db.profiles[name] then source = name break end
    end
    if not source then -- fall back to any profile that has an alt set
      for name, p in pairs(db.profiles) do
        if p.alts and (p.alts.ah or p.alts.de) then source = name break end
      end
    end
    if source then
      db.profiles[LEGACY_PROFILE], db.profiles[source] = db.profiles[source], nil
    end
  end
  -- Drop leftover blank-realm profiles from v1.3.0 (" - Horde")
  for name in pairs(db.profiles) do
    if name:match("^ %- ") then db.profiles[name] = nil end
  end
  db.assign = nil
end

-- v1.4-1.6 kept profiles per character (charProfile) with a shared "Default".
-- v1.7 keys them by realm + faction: point this realm + faction at what this
-- character was using, so existing setups carry over with no first-time popup.
local function MigrateSchema()
  local db = DB()
  if not db.schema then
    if db.assign then MigrateToDefaultProfile() end -- pre-1.4 data (sets assign to nil)
    db.assign = {}
    local name = db.charProfile and db.charProfile[CharKey()] or LEGACY_PROFILE
    if db.profiles[name] then db.assign[RealmFaction()] = name end
    db.charProfile = nil
    db.schema = 2
  end
  -- v1.8.2: the carried-over "Default" takes this realm + faction's name, so it matches
  -- the auto-naming. Only when nothing else uses "Default" and the realm's own profile is unused.
  if db.schema == 2 then
    local users = {}
    for key, name in pairs(db.assign) do
      if name == LEGACY_PROFILE then users[#users + 1] = key end
    end
    local home = users[1]
    local own = home and db.profiles[home]
    if #users == 1 and db.profiles[LEGACY_PROFILE] and not (own and IsSetUp(FillProfile(own))) then
      db.profiles[home], db.profiles[LEGACY_PROFILE] = db.profiles[LEGACY_PROFILE], nil
      db.assign[home] = nil
    end
    db.schema = 3
  end
  -- v2.0: account-wide settings for the mailbox side panel (collapsed columns, opacity)
  if db.schema == 3 then
    PanelSettings()
    db.schema = 4
  end
end

-- ============================================================================
-- Bags + TSM
-- ============================================================================

-- Container API: C_Container on newer clients, old globals as fallback
local GetNumSlots = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
local PickupItem = (C_Container and C_Container.PickupContainerItem) or PickupContainerItem

local function GetSlotInfo(bag, slot)
  if C_Container and C_Container.GetContainerItemInfo then
    local info = C_Container.GetContainerItemInfo(bag, slot)
    if info then return info.hyperlink, info.isLocked, info.isBound, info.stackCount end
    return
  end
  local _, count, locked, _, _, _, link, _, _, _, isBound = GetContainerItemInfo(bag, slot)
  return link, locked, isBound, count
end

local function ToItemString(link)
  local itemString = TSM_API.ToItemString(link)
  if itemString then return itemString end
  local id = link:match("item:(%d+)")
  return id and ("i:" .. id)
end

-- False, "dnm", group if the item is in a Do Not Mail group (or a subgroup of one);
-- false, "ungrouped" if it's in no group while "Skip ungrouped items" is on.
-- TSM group paths use ` between levels, e.g. "Farming`DNS"
local function PassesGroupRules(itemString, profile)
  local ok, path = pcall(TSM_API.GetGroupPathByItem, itemString)
  if not ok then path = nil end
  if not path then
    if profile.skipUngrouped then return false, "ungrouped" end
    return true
  end
  for level in path:gmatch("[^`]+") do
    for _, dnm in ipairs(profile.dnmGroups) do
      if level == dnm then return false, "dnm", dnm end
    end
  end
  return true
end

local function IsFlagged(itemString, flag)
  local ok, value = pcall(TSM_API.GetCustomPriceValue, flag, itemString)
  return ok and type(value) == "number" and value >= 1
end

-- Bags 0-4 plus the reagent bag on clients that have one (same as TSM's Container.lua on Forever)
local function LastBag()
  local reagent = Constants and Constants.InventoryConstants
    and Constants.InventoryConstants.NumReagentBagSlots or 0
  return NUM_BAG_SLOTS + reagent
end

-- Items unticked in the mailbox lists: unticked[kind.key][itemString] = true.
-- Memory only, never saved: an unticked item stays unticked across mailbox visits
-- until you log out or /reload.
local unticked = {}

local function IsTicked(kind, itemString)
  return not (unticked[kind.key] and unticked[kind.key][itemString])
end

local function SetTicked(kind, itemString, on)
  unticked[kind.key] = unticked[kind.key] or {}
  unticked[kind.key][itemString] = (not on) or nil
end

-- Every unbound, unlocked bag slot flagged for one of the given kinds, in one pass over the bags.
--   lists[kind.key] = { {bag, slot, link, count, item, ticked}, ... }  (passes the group rules)
--   ignored = { {bag, slot, link, count, item, why, group, kinds}, ... }  flagged but held back:
--     why = "dnm" (group = the Do Not Mail group it matched) or "ungrouped";
--     kinds = labels it's flagged for ({"AH"}, {"AH", "DE"}). One entry per slot.
local function Scan(kinds)
  local lists, ignored, flags, profile = {}, {}, {}, Profile()
  for _, kind in ipairs(kinds) do
    lists[kind.key], flags[kind.key] = {}, GetFlag(kind)
  end
  for bag = 0, LastBag() do
    for slot = 1, (GetNumSlots(bag) or 0) do
      local link, locked, bound, count = GetSlotInfo(bag, slot)
      if link and not locked and not bound then
        local itemString = ToItemString(link)
        if itemString then
          local passes, why, group, held -- group rules only checked once, and only for flagged items
          for _, kind in ipairs(kinds) do
            if IsFlagged(itemString, flags[kind.key]) then
              if passes == nil then passes, why, group = PassesGroupRules(itemString, profile) end
              if passes then
                local list = lists[kind.key]
                list[#list + 1] = { bag, slot, link = link, count = count or 1, item = itemString,
                  ticked = IsTicked(kind, itemString) }
              else
                if not held then
                  held = { bag, slot, link = link, count = count or 1, item = itemString,
                    why = why, group = group, kinds = {} }
                  ignored[#ignored + 1] = held
                end
                held.kinds[#held.kinds + 1] = kind.label
              end
            end
          end
        end
      end
    end
  end
  return lists, ignored
end

local function Ticked(list)
  local out = {}
  for _, e in ipairs(list) do
    if e.ticked then out[#out + 1] = e end
  end
  return out
end

-- What a click on this kind's button would mail (ticked items only), plus the full flagged list
local function Collect(kind)
  local all = Scan({ kind })[kind.key]
  return Ticked(all), all
end

-- ============================================================================
-- Sending
-- ============================================================================

local function ShowSendTab()
  if MailFrameTab_OnClick then
    MailFrameTab_OnClick(nil, 2)
  elseif MailFrameTab2 then
    MailFrameTab2:Click()
  end
end

local function SendBatch(kind)
  if pending then return end
  local alt = GetAlt(kind)
  if not alt then
    Print(("No %s alt set in profile \"%s\". /gmf opt to set one."):format(kind.label, ProfileName()))
    return
  end
  if alt:lower() == PlayerFullName():lower() then
    Print("That's you. Pick a different alt.")
    return
  end

  if MailFrame:IsShown() then ShowSendTab() end -- TSM's mail UI doesn't need Blizzard's Send tab
  for i = 1, MAX_ATTACH do
    if GetSendMailItem(i) then
      Print("A mail already has items attached. Send it or clear it first.")
      return
    end
  end

  local list, all = Collect(kind)
  if #list == 0 then
    Print(#all > 0 and ("Nothing ticked for " .. kind.label .. ".") or ("Nothing flagged for " .. kind.label .. "."))
    return
  end

  local attached = 0
  for i = 1, #list do
    if attached >= MAX_ATTACH then break end
    ClearCursor()
    PickupItem(list[i][1], list[i][2])
    ClickSendMailItemButton(attached + 1)
    if CursorHasItem() then
      ClearCursor() -- couldn't be mailed, skip it
    else
      attached = attached + 1
    end
  end
  if attached == 0 then return end

  pending = true
  Refresh()
  -- Never send gold or COD by accident (TSM does the same before its sends)
  SetSendMailMoney(0)
  SetSendMailCOD(0)
  SendMail(alt, "TSM " .. kind.label, "")
  local left = #list - attached
  Print(("Sent %d to %s.%s"):format(attached, alt,
    left > 0 and (" %d left, click again."):format(left) or ""))
end

-- Tooltip list of what the next click mails (first MAX_ATTACH stacks), grouped by item
local function AddSendPreview(tt, list, all)
  local skipped = #all - #list
  if #list == 0 then
    tt:AddLine(skipped > 0 and "Everything flagged is unticked." or "Nothing flagged in your bags.", 0.7, 0.7, 0.7)
    return
  end
  local batch = math.min(#list, MAX_ATTACH)
  local order, totals, stacks = {}, {}, {}
  for i = 1, batch do
    local link = list[i].link
    if not totals[link] then order[#order + 1] = link end
    totals[link] = (totals[link] or 0) + list[i].count
    stacks[link] = (stacks[link] or 0) + 1
  end
  tt:AddLine(("This mail (%d of %d stacks):"):format(batch, #list), 1, 0.82, 0)
  for _, link in ipairs(order) do
    local extra = stacks[link] > 1 and (" |cff888888(%d stacks)|r"):format(stacks[link]) or ""
    tt:AddLine(("%s x%d%s"):format(link, totals[link], extra), 1, 1, 1)
  end
  local left = #list - batch
  if left > 0 then
    tt:AddLine(("+%d more stacks on the next click(s)"):format(left), 0.7, 0.7, 0.7)
  end
  if skipped > 0 then
    tt:AddLine(("%d unticked stacks stay in your bags"):format(skipped), 0.7, 0.7, 0.7)
  end
end

-- ============================================================================
-- Mailbox side panel: one column per Send button, then Ignored Items.
-- Docked to the right of whichever mail window is showing (Blizzard's or TSM's).
-- ============================================================================

local BACKDROP_TEMPLATE = BackdropTemplateMixin and "BackdropTemplate" or nil
local COL_W, STRIP_W, COL_GAP, ROW_H, IGN_ROW_H = 260, 32, 2, 20, 30 -- strip fits "DNS"
local content -- holds the columns; hidden while no mail window shows
local columns, columnOrder = {}, {} -- columns[key]: KINDS keys, then "ignored"

local function SetBox(frame, bg, border)
  if not frame.SetBackdrop then return end
  frame:SetBackdrop({
    bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    edgeSize = 12,
    insets = { left = 3, right = 3, top = 3, bottom = 3 },
  })
  frame:SetBackdropColor(bg[1], bg[2], bg[3], bg[4])
  frame:SetBackdropBorderColor(border[1], border[2], border[3])
end

local function ItemIcon(link)
  if C_Item and C_Item.GetItemIconByID then return C_Item.GetItemIconByID(link) end
  if GetItemIcon then return GetItemIcon(link) end
end

-- One line per item (stacks added up), in bag order
local function GroupByItem(list)
  local order, byItem = {}, {}
  for _, e in ipairs(list) do
    local g = byItem[e.item]
    if not g then
      g = { item = e.item, link = e.link, count = 0, stacks = 0, ticked = e.ticked,
        why = e.why, group = e.group, kinds = e.kinds }
      byItem[e.item] = g
      order[#order + 1] = g
    end
    g.count = g.count + e.count
    g.stacks = g.stacks + 1
  end
  return order
end

-- "x27 (2 stacks)": shown right-aligned on its own, so a long item name can't push it out of view
local function CountText(g)
  local stacks = g.stacks > 1 and (" |cff888888(%d stacks)|r"):format(g.stacks) or ""
  return ("x%d%s"):format(g.count, stacks)
end

-- Why an ignored item isn't mailed. Short for the list, long for its tooltip.
local function ReasonText(g, long)
  local kinds = table.concat(g.kinds or {}, ", ")
  if long then
    local why = g.why == "dnm" and ("It's in the Do Not Mail group \"%s\"."):format(g.group or "?")
      or "It's not in any TSM group and \"Skip ungrouped items\" is on."
    return why .. " Flagged for " .. kinds .. "."
  end
  local why = g.why == "dnm" and ("Do Not Mail (%s)"):format(g.group or "?") or "Ungrouped"
  return why .. " - " .. kinds
end

-- One list row. Send columns get a tick box; Ignored Items gets a reason line instead.
local function ListRow(col, i)
  local row = col.rows[i]
  if row then return row end
  local ignored = col.kind == nil
  row = CreateFrame("Button", nil, col.child)
  row:SetSize(COL_W - 40, ignored and IGN_ROW_H or ROW_H)
  row.icon = row:CreateTexture(nil, "ARTWORK")
  row.icon:SetSize(16, 16)
  if ignored then
    row.icon:SetPoint("TOPLEFT", 2, -2)
  else
    row.check = CreateFrame("CheckButton", nil, row, "UICheckButtonTemplate")
    row.check:SetSize(20, 20)
    row.check:SetPoint("LEFT", 0, 0)
    row.check:SetScript("OnClick", function(self)
      SetTicked(col.kind, row.data.item, self:GetChecked() and true or false)
      Refresh()
    end)
    row:SetScript("OnClick", function() row.check:Click() end)
    row.icon:SetPoint("LEFT", row.check, "RIGHT", 2, 0)
  end
  row.count = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  if ignored then
    row.count:SetPoint("RIGHT", row, "TOPRIGHT", 0, -10) -- level with the icon
  else
    row.count:SetPoint("RIGHT", row, "RIGHT", 0, 0)
  end
  row.text = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  row.text:SetPoint("LEFT", row.icon, "RIGHT", 4, 0)
  row.text:SetPoint("RIGHT", row.count, "LEFT", -4, 0)
  row.text:SetJustifyH("LEFT")
  row.text:SetWordWrap(false)
  if ignored then
    row.reason = row:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    row.reason:SetPoint("TOPLEFT", row.text, "BOTTOMLEFT", 0, -3)
    row.reason:SetPoint("RIGHT", row, "RIGHT", 0, 0)
    row.reason:SetJustifyH("LEFT")
    row.reason:SetWordWrap(false)
  end
  row:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_CURSOR")
    GameTooltip:SetHyperlink(self.data.link)
    if ignored then
      GameTooltip:AddLine(" ")
      GameTooltip:AddLine("Not mailed. " .. ReasonText(self.data, true), 1, 0.82, 0, true)
    end
    GameTooltip:Show()
  end)
  row:SetScript("OnLeave", GameTooltip_Hide)
  col.rows[i] = row
  return row
end

-- Scrollbar only when the list (scroll.contentH) is taller than the space it has. Checked on every
-- refresh and whenever the scroll area resizes or shows; the scroll template re-shows the bar when
-- the range changes, so that's hooked too. Height 0 = not laid out yet; OnSizeChanged rechecks.
local function FitScrollBar(scroll)
  local sb, h = scroll.ScrollBar, scroll:GetHeight()
  if type(sb) ~= "table" or type(h) ~= "number" or h <= 0 then return end
  local overflow = (scroll.contentH or 0) > h + 1
  sb:SetShown(overflow)
  if not overflow then scroll:SetVerticalScroll(0) end
end

-- Lays out a column's rows; fill(row, item) sets each row's contents
local function FillList(col, items, emptyText, fill)
  local y, rowH = 0, col.kind and ROW_H or IGN_ROW_H
  for i, g in ipairs(items) do
    local row = ListRow(col, i)
    row.data = g
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", col.child, "TOPLEFT", 0, -y)
    fill(row, g)
    row:Show()
    y = y + rowH
  end
  for i = #items + 1, #col.rows do col.rows[i]:Hide() end
  col.child:SetHeight(math.max(y, 1))
  col.scroll.contentH = y
  FitScrollBar(col.scroll)
  col.empty:SetText(#items == 0 and emptyText or "")
end

local function UpdateSendColumn(col, list)
  local kind, alt = col.kind, GetAlt(col.kind)
  local items, allTicked = GroupByItem(list), true
  local numTicked = #Ticked(list) -- stacks, for the button count
  col.title:SetText(("Mail to %s alt %s"):format(kind.label,
    alt and ("|cff888888(" .. alt .. ")|r") or "|cffff6666(no alt set)|r"))
  FillList(col, items, "Nothing flagged in your bags.", function(row, g)
    row.check:SetChecked(g.ticked)
    row.icon:SetTexture(ItemIcon(g.link))
    row.text:SetText(g.link)
    row.count:SetText(CountText(g))
    row.text:SetAlpha(g.ticked and 1 or 0.45)
    row.count:SetAlpha(g.ticked and 1 or 0.45)
    if not g.ticked then allTicked = false end
  end)
  col.allBox:SetChecked(#items > 0 and allTicked)
  col.allBox:SetShown(#items > 0) -- no Select all on an empty list
  col.allText:SetShown(#items > 0)
  col.send:SetText(("Send %s (%d)"):format(kind.label, numTicked))
  col.send:SetEnabled(not pending and alt ~= nil)
end

local function UpdateIgnoredColumn(col, ignored)
  local items = GroupByItem(ignored)
  FillList(col, items, "Nothing flagged is being held back.", function(row, g)
    row.icon:SetTexture(ItemIcon(g.link))
    row.text:SetText(g.link)
    row.count:SetText(CountText(g))
    row.reason:SetText(ReasonText(g))
  end)
  -- The /gmf opt note goes right after the last item, or under "Nothing flagged..." when empty
  col.note:ClearAllPoints()
  if #items > 0 then
    local y = #items * IGN_ROW_H + 4
    col.note:SetPoint("TOPLEFT", col.child, "TOPLEFT", 2, -y)
    col.child:SetHeight(y + 24)
    col.scroll.contentH = y + 24 -- room for the note (2 lines if it wraps)
    FitScrollBar(col.scroll)
  else
    col.note:SetPoint("TOPLEFT", col.empty, "BOTTOMLEFT", 0, -6)
  end
end

-- Columns left to right; collapsed ones shrink to a strip. Also applies the opacity setting.
local function Layout()
  local s = PanelSettings()
  local x = 0
  for _, key in ipairs(columnOrder) do
    local col = columns[key]
    local collapsed = IsCollapsed(key)
    local w = collapsed and STRIP_W or COL_W
    col:ClearAllPoints()
    col:SetPoint("TOPLEFT", content, "TOPLEFT", x, 0)
    col:SetPoint("BOTTOMLEFT", content, "BOTTOMLEFT", x, 0)
    col:SetWidth(w)
    col.body:SetShown(not collapsed)
    -- < collapses, > expands. On a strip the button sits centered at the top.
    -- Collapsed, the button is the column's short label (AH / DE / DNS) with a > under it, at normal
    -- size and as wide as the strip
    local toggle = col.toggle
    toggle.glyph:SetFontObject(collapsed and "GameFontNormal" or "GameFontNormalLarge")
    toggle.glyph:SetJustifyH("CENTER")
    toggle.glyph:SetText(collapsed and (col.short .. "\n>") or "<")
    toggle:SetSize(collapsed and STRIP_W - 4 or 18, collapsed and 32 or 18)
    if toggle:IsMouseOver() then toggle.glyph:SetTextColor(1, 1, 1) end -- SetFontObject resets the hover color
    col.toggle:ClearAllPoints()
    if collapsed then
      col.toggle:SetPoint("TOP", col, "TOP", 0, -4)
    else
      col.toggle:SetPoint("TOPRIGHT", col, "TOPRIGHT", -3, -4)
    end
    if col.SetBackdropColor then col:SetBackdropColor(0, 0, 0, s.opacity) end
    x = x + w + COL_GAP
  end
  bar:SetWidth(x - COL_GAP)
end

Refresh = function()
  if not mailOpen or not bar then return end
  local lists, ignored = Scan(KINDS)
  for _, kind in ipairs(KINDS) do UpdateSendColumn(columns[kind.key], lists[kind.key]) end
  UpdateIgnoredColumn(columns.ignored, ignored)
  Layout()
end

-- A column: backdrop, title and a </> collapse button. Collapsed, it's a thin strip with
-- just the button. Everything shown while expanded lives in col.body.
local function NewColumn(key)
  local col = CreateFrame("Frame", nil, content, BACKDROP_TEMPLATE)
  col.key = key
  SetBox(col, { 0, 0, 0, DEFAULT_OPACITY }, { 0.6, 0.6, 0.6 })
  col:EnableMouse(true) -- don't click through to the world
  col.body = CreateFrame("Frame", nil, col)
  col.body:SetAllPoints()
  col.title = col.body:CreateFontString(nil, "ARTWORK", "GameFontNormal")
  col.title:SetPoint("TOPLEFT", 8, -8)
  col.title:SetPoint("RIGHT", col, "RIGHT", -26, 0)
  col.title:SetJustifyH("LEFT")
  col.title:SetWordWrap(false)

  -- Plain gold < / > (text, so it shows on every client); white while hovered
  local toggle = CreateFrame("Button", nil, col)
  toggle:SetSize(18, 18)
  toggle.glyph = toggle:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
  toggle.glyph:SetPoint("CENTER", 0, 1)
  toggle:SetScript("OnClick", function(self)
    PanelSettings().collapsed[key] = not IsCollapsed(key)
    Refresh()
    if GameTooltip:IsOwned(self) then self:GetScript("OnEnter")(self) end -- tooltip follows the new state
  end)
  toggle:SetScript("OnEnter", function(self)
    self.glyph:SetTextColor(1, 1, 1)
    GameTooltip:SetOwner(self, "ANCHOR_CURSOR")
    GameTooltip:AddLine((IsCollapsed(key) and "Expand %s Panel" or "Collapse %s Panel"):format(col.name or "?"))
    GameTooltip:Show()
  end)
  toggle:SetScript("OnLeave", function(self)
    self.glyph:SetTextColor(1, 0.82, 0)
    GameTooltip_Hide()
  end)
  col.toggle = toggle

  columns[key] = col
  columnOrder[#columnOrder + 1] = key
  return col
end

-- Scrolling list area inside a column, from `top` down to `bottom` px above the column's bottom
local function AddScrollList(col, top, bottom)
  local scroll = CreateFrame("ScrollFrame", nil, col.body, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", col.body, "TOPLEFT", 8, top)
  scroll:SetPoint("BOTTOMRIGHT", col.body, "BOTTOMRIGHT", -28, bottom)
  local child = CreateFrame("Frame", nil, scroll)
  child:SetSize(COL_W - 40, 1)
  scroll:SetScrollChild(child)
  scroll:HookScript("OnScrollRangeChanged", FitScrollBar)
  scroll:HookScript("OnSizeChanged", FitScrollBar)
  scroll:HookScript("OnShow", FitScrollBar)
  col.scroll, col.child, col.rows = scroll, child, {}
  -- "Nothing flagged..." sits at the same height in every column (where Select all would be),
  -- not at the top of each list, since the lists start at different heights
  col.empty = col.body:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  col.empty:SetPoint("TOPLEFT", col.body, "TOPLEFT", 10, -60)
  col.empty:SetPoint("RIGHT", scroll, "RIGHT", 0, 0)
  col.empty:SetJustifyH("LEFT")
end

local function CreateSendColumn(kind)
  local col = NewColumn(kind.key)
  col.kind, col.name, col.short = kind, ("Mail to %s alt"):format(kind.label), kind.label

  local send = CreateFrame("Button", nil, col.body, "UIPanelButtonTemplate")
  send:SetSize(COL_W - 16, 22)
  send:SetPoint("TOPLEFT", 8, -28)
  send:SetScript("OnClick", function() SendBatch(kind) end)
  send:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_CURSOR")
    GameTooltip:AddLine("Send " .. kind.label .. " to " .. (GetAlt(kind) or "|cffff6666no alt set|r"))
    AddSendPreview(GameTooltip, Collect(kind))
    GameTooltip:Show()
  end)
  send:SetScript("OnLeave", GameTooltip_Hide)
  buttons[kind.key], col.send = send, send

  -- Ticks or unticks everything in this column
  local allBox = CreateFrame("CheckButton", nil, col.body, "UICheckButtonTemplate")
  allBox:SetSize(22, 22)
  allBox:SetPoint("TOPLEFT", 6, -54)
  local allText = col.body:CreateFontString(nil, "ARTWORK", "GameFontNormal")
  allText:SetPoint("LEFT", allBox, "RIGHT", 2, 0)
  allText:SetText("Select all")
  col.allText = allText
  allBox:SetScript("OnClick", function(self)
    local on = self:GetChecked() and true or false
    local _, all = Collect(kind)
    for _, e in ipairs(all) do SetTicked(kind, e.item, on) end
    Refresh()
  end)
  col.allBox = allBox

  AddScrollList(col, -80, 8)
end

local function CreateIgnoredColumn()
  local col = NewColumn("ignored")
  col.name, col.short = "Ignored Items", "DNS"
  col.title:SetText(col.name)
  AddScrollList(col, -30, 8)
  -- Sits right under the last item (in the list, so it scrolls with it); placed by UpdateIgnoredColumn.
  -- Fixed width + word wrap so it wraps instead of cutting off.
  local note = col.child:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  note:SetWidth(COL_W - 40)
  note:SetJustifyH("LEFT")
  note:SetWordWrap(true)
  if note.SetMaxLines then note:SetMaxLines(0) end -- 0 = no limit
  note:SetText("Type /gmf opt to change Ignored Item rules")
  col.note = note
end

-- TSM's Mailing window. TSM has no API callback for it, but every TSM window registers
-- itself in UISpecialFrames (so Esc closes it) and has a resize button.
local function FindTSMMailFrame()
  local ok, visible = pcall(TSM_API.IsUIVisible, "MAILING")
  if not ok or not visible then return end
  for _, name in ipairs(UISpecialFrames) do
    local frame = _G[name]
    if type(frame) == "table" and frame.resizeBtn and frame.resizeIcon
      and frame.IsShown and frame:IsShown() then
      return frame
    end
  end
end

-- Dock the panel to whichever mail window is showing, top to bottom, so its height follows
-- the window (the lists scroll). Runs a few times a second while the mailbox is open, since
-- you can switch UIs. currentAnchor = false means "not placed yet" (forces the first placement).
local currentAnchor
local function UpdateAnchor()
  -- Already attached to a window that's still up: nothing to do (Blizzard's wins if both show)
  if currentAnchor and currentAnchor:IsShown()
    and (currentAnchor == MailFrame or not MailFrame:IsShown()) then
    return
  end
  local target = MailFrame:IsShown() and MailFrame or FindTSMMailFrame()
  if target ~= currentAnchor then
    currentAnchor = target
    if target then
      bar:ClearAllPoints()
      bar:SetPoint("TOPLEFT", target, "TOPRIGHT", 2, 0)
      bar:SetPoint("BOTTOMLEFT", target, "BOTTOMRIGHT", 2, 0)
      bar:SetFrameStrata(target:GetFrameStrata())
      bar:SetFrameLevel(target:GetFrameLevel() + 20)
    end
    content:SetShown(target ~= nil)
  end
end

local function CreatePanel()
  bar = CreateFrame("Frame", nil, UIParent)
  bar:SetSize(COL_W, 400)
  bar:Hide()
  content = CreateFrame("Frame", nil, bar)
  content:SetAllPoints()
  content:Hide()
  local elapsed = 0
  bar:SetScript("OnUpdate", function(_, dt)
    elapsed = elapsed + dt
    if elapsed < 0.2 then return end
    elapsed = 0
    UpdateAnchor()
  end)
  for _, kind in ipairs(KINDS) do CreateSendColumn(kind) end
  CreateIgnoredColumn()
end

-- ============================================================================
-- Status + minimap button
-- ============================================================================

local function PrintStatus()
  local p = Profile()
  Print(("Profile \"%s\"  |cff888888(%s, %s)|r"):format(ProfileName(), PlayerFullName(), RealmFaction()))
  for _, kind in ipairs(KINDS) do
    Print(("  %s: %s -> %s"):format(kind.label, GetFlag(kind), GetAlt(kind) or "not set"))
  end
  Print("  Do Not Mail groups: " .. (DnmText() ~= "" and DnmText() or "none"))
  Print("  Skip ungrouped items: " .. (p.skipUngrouped and "on" or "off"))
end

local function SetMinimapHidden(hide)
  DB().minimap.hide = hide
  if minimapIcon then
    if hide then minimapIcon:Hide(ADDON_NAME) else minimapIcon:Show(ADDON_NAME) end
  end
end

local OpenOptions -- defined below

-- Uses the LibDataBroker/LibDBIcon copies TSM already loads. No button if they're missing.
local function CreateMinimapButton()
  if not LibStub then return end
  local ldb = LibStub("LibDataBroker-1.1", true)
  local dbicon = LibStub("LibDBIcon-1.0", true)
  if not ldb or not dbicon then return end
  local obj = ldb:NewDataObject(ADDON_NAME, {
    type = "launcher",
    text = TITLE,
    icon = ICON,
    OnClick = function(_, button)
      if button == "RightButton" then PrintStatus() else OpenOptions() end
    end,
    OnTooltipShow = function(tt)
      tt:AddLine(TITLE)
      tt:AddLine("Profile: " .. ProfileName(), 0.7, 0.7, 0.7)
      tt:AddLine(RealmFaction(), 0.7, 0.7, 0.7)
      tt:AddLine("Left-click: options", 1, 1, 1)
      tt:AddLine("Right-click: status", 1, 1, 1)
    end,
  })
  dbicon:Register(ADDON_NAME, obj, DB().minimap)
  minimapIcon = dbicon
end

-- ============================================================================
-- Options panel (Options > AddOns)
-- ============================================================================

local function SetStatus(fs, ok, text)
  fs:SetText(text or "")
  if ok then fs:SetTextColor(0.4, 1, 0.4) else fs:SetTextColor(1, 0.4, 0.4) end
end

local function CheckFlag(fs, flag)
  local ok, err = TSM_API.IsCustomPriceValid(flag)
  if ok then SetStatus(fs, true, "OK") else SetStatus(fs, false, err or "Not a valid TSM source") end
end

local function CheckGroups(fs)
  local known = {}
  for _, path in ipairs(TSM_API.GetGroupPaths({})) do
    for level in path:gmatch("[^`]+") do known[level] = true end
  end
  local missing = {}
  for _, name in ipairs(Profile().dnmGroups) do
    if not known[name] then missing[#missing + 1] = name end
  end
  if #missing == 0 then
    SetStatus(fs, true, #Profile().dnmGroups > 0 and "OK" or "")
  else
    SetStatus(fs, false, "No TSM group named: " .. table.concat(missing, ", "))
  end
end

local function Header(parent, anchor, text, gap)
  local fs = parent:CreateFontString(nil, "ARTWORK", "GameFontNormal")
  fs:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, gap or -22)
  fs:SetText(text)
  return fs
end

local function Note(parent, anchor, text)
  local fs = parent:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  fs:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -8)
  fs:SetWidth(600)
  fs:SetJustifyH("LEFT")
  fs:SetText(text)
  return fs
end

-- Label + edit box + status text. Returns the label (for anchoring) and a loader.
local function EditRow(parent, anchor, label, getter, setter, check)
  local text = parent:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
  text:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -14)
  text:SetWidth(170)
  text:SetJustifyH("LEFT")
  text:SetText(label)

  local box = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
  box:SetSize(180, 20)
  box:SetPoint("LEFT", text, "RIGHT", 8, 0)
  box:SetAutoFocus(false)

  local status = parent:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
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
  box:SetScript("OnEnterPressed", function(self)
    row.Commit()
    self:ClearFocus()
    Refresh()
    if parent.UpdateSaveState then parent.UpdateSaveState() end
  end)
  box:SetScript("OnEscapePressed", function(self)
    row.Load()
    self:ClearFocus()
    if parent.UpdateSaveState then parent.UpdateSaveState() end
  end)
  box:SetScript("OnTextChanged", function()
    if parent.UpdateSaveState then parent.UpdateSaveState() end
  end)
  return text, row
end

local function CheckRow(parent, anchor, label, getter, setter)
  local holder = CreateFrame("Frame", nil, parent)
  holder:SetSize(26, 26)
  holder:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -8)
  local cb = CreateFrame("CheckButton", nil, holder, "UICheckButtonTemplate")
  cb:SetSize(26, 26)
  cb:SetPoint("TOPLEFT", -4, 0)
  local text = parent:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
  text:SetPoint("LEFT", cb, "RIGHT", 4, 0)
  text:SetText(label)
  cb:SetScript("OnClick", function(self)
    setter(self:GetChecked() and true or false)
    Refresh()
  end)
  return holder, { Load = function() cb:SetChecked(getter()) end }
end

-- Label + slider + value text. Built by hand (no template) so it looks the same on every client.
local function SliderRow(parent, anchor, label, minV, maxV, step, getter, setter)
  local text = parent:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
  text:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -16)
  text:SetWidth(170)
  text:SetJustifyH("LEFT")
  text:SetText(label)

  local slider = CreateFrame("Slider", nil, parent, BACKDROP_TEMPLATE)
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

  local value = parent:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
  value:SetPoint("LEFT", slider, "RIGHT", 10, 0)

  local loading = false
  slider:SetScript("OnValueChanged", function(_, v)
    v = math.floor(v / step + 0.5) * step
    value:SetText(("%d%%"):format(math.floor(v * 100 + 0.5)))
    if loading then return end
    setter(v)
    Refresh()
  end)
  slider:SetScript("OnMouseWheel", function(self, delta)
    self:SetValue(self:GetValue() + delta * step)
  end)
  return text, { Load = function()
    loading = true
    slider:SetValue(getter())
    value:SetText(("%d%%"):format(math.floor(getter() * 100 + 0.5)))
    loading = false
  end }
end

-- Profile names other than the active one (for Copy From and Delete)
local function OtherProfiles()
  local list, current = {}, ProfileName()
  for _, name in ipairs(ProfileNames()) do
    if name ~= current then list[#list + 1] = name end
  end
  return list
end

StaticPopupDialogs["TSMGMF_COPY_PROFILE"] = {
  text = "Copy every setting from \"%s\" into \"%s\"? This replaces its alts and settings.",
  button1 = ACCEPT,
  button2 = CANCEL,
  timeout = 0,
  whileDead = true,
  hideOnEscape = true,
  OnAccept = function(_, source)
    local target = ProfileName()
    DB().profiles[target] = FillProfile(Copy(DB().profiles[source]))
    Print(("Copied \"%s\" into \"%s\"."):format(source, target))
    if ReloadOptions then ReloadOptions() end
    Refresh()
  end,
}

StaticPopupDialogs["TSMGMF_RESET_PROFILE"] = {
  text = "Reset profile \"%s\" to the defaults? This clears its alts.",
  button1 = OKAY or "Okay",
  button2 = CANCEL,
  timeout = 0,
  whileDead = true,
  hideOnEscape = true,
  OnAccept = function(_, name)
    DB().profiles[name] = FillProfile({})
    Print(("Reset profile \"%s\" to the defaults."):format(name))
    if ReloadOptions then ReloadOptions() end
    Refresh()
  end,
}

StaticPopupDialogs["TSMGMF_DELETE_PROFILE"] = {
  text = "Delete profile \"%s\"? Anything using it goes back to its own realm - faction profile.",
  button1 = DELETE or "Delete",
  button2 = CANCEL,
  timeout = 0,
  whileDead = true,
  hideOnEscape = true,
  OnAccept = function(_, name)
    if DeleteProfile(name) then
      Print("Deleted profile \"" .. name .. "\". Now using \"" .. ProfileName() .. "\".")
    end
    if ReloadOptions then ReloadOptions() end
    Refresh()
  end,
}

local function SmallButton(parent, text, width)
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
local function ProfileDropdown(parent, width, placeholder, getList, isSelected, onPick)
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
  dd = CreateFrame("Frame", "TSMGroupMailFixDropdown" .. dropdownCount, parent, "UIDropDownMenuTemplate")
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

local function CreateOptions()
  -- The page scrolls: everything lives in `panel`, a scroll child of `outer`
  local outer = CreateFrame("Frame")
  outer.name = TITLE
  local scroll = CreateFrame("ScrollFrame", nil, outer, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", 0, -4)
  scroll:SetPoint("BOTTOMRIGHT", -28, 40) -- room for the Save bar
  local panel = CreateFrame("Frame", nil, scroll)
  panel:SetSize(650, 1000)
  scroll:SetScrollChild(panel)
  local rows = {}
  local function Add(anchor, row) rows[#rows + 1] = row; return anchor end

  local GetMeta = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
  local title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
  title:SetPoint("TOPLEFT", 16, -16)
  title:SetText(TITLE .. "  |cff888888v" .. (GetMeta(ADDON_NAME, "Version") or "?") .. "|r")

  local desc = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  desc:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8)
  desc:SetWidth(600)
  desc:SetJustifyH("LEFT")
  desc:SetText("Adds a panel next to the mailbox with a Send button per alt. Each click mails up to " .. MAX_ATTACH ..
    " bag items whose TSM flag source returns 1 to that button's alt. Soulbound items are never sent. " ..
    "Type in a box, then click Save at the bottom (or press Enter to save just that box). " ..
    "Esc undoes typing; checkboxes, the slider and profile changes save instantly. " ..
    "At the mailbox, untick items to keep them in your bags until you log out or /reload. " ..
    "Ignored Items lists flagged items held back by the rules below.")

  -- Save button + state text
  local saveBtn = SmallButton(outer, "Save", 90)
  saveBtn:SetPoint("BOTTOMRIGHT", outer, "BOTTOMRIGHT", -16, 10)
  saveBtn:Disable()
  local saveState = outer:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
  saveState:SetPoint("RIGHT", saveBtn, "LEFT", -8, 0)
  local justSaved = false
  function panel.UpdateSaveState()
    local dirty = false
    for _, row in ipairs(rows) do
      if row.IsDirty and row.IsDirty() then dirty = true end
    end
    saveBtn:SetEnabled(dirty)
    if dirty then
      justSaved = false
      saveState:SetText("Unsaved changes")
      saveState:SetTextColor(1, 0.6, 0.1)
    elseif justSaved then
      saveState:SetText("Saved")
      saveState:SetTextColor(0.4, 1, 0.4)
    else
      saveState:SetText("")
    end
  end
  saveBtn:SetScript("OnClick", function()
    for _, row in ipairs(rows) do
      if row.Commit then row.Commit() end
    end
    justSaved = true
    ReloadOptions() -- also refreshes the Save state, now showing "Saved"
    Refresh()
    C_Timer.After(3, function() -- "Saved" fades back to nothing
      justSaved = false
      panel.UpdateSaveState()
    end)
  end)

  -- First-time setup line, right under the description so a new user sees it first
  local setupBanner = panel:CreateFontString(nil, "ARTWORK", "GameFontNormal")
  setupBanner:SetPoint("TOPLEFT", desc, "BOTTOMLEFT", 0, -10)
  setupBanner:SetWidth(600)
  setupBanner:SetJustifyH("LEFT")
  Add(setupBanner, { Load = function()
    setupBanner:SetText(IsSetUp(Profile()) and "" or
      ("First-time setup for %s: enter your AH and DE alts below, then click Save. " ..
      "DNS is already set as a Do Not Mail group."):format(RealmFaction()))
  end })

  -- Alts
  local anchor = Header(panel, setupBanner, "Alts")
  for _, kind in ipairs(KINDS) do
    anchor = Add(EditRow(panel, anchor, kind.label .. " alt",
      function() return Profile().alts[kind.key] end,
      function(v) SetAlt(kind, v) end))
  end

  -- What to skip
  anchor = Header(panel, anchor, "Never mail")
  anchor = Add(EditRow(panel, anchor, "Do Not Mail group(s)", DnmText, SetDnm, CheckGroups))
  anchor = Note(panel, anchor, "TSM group names, comma-separated. Subgroups count too. Default: DNS.")
  anchor = Add(CheckRow(panel, anchor, "Skip ungrouped items (not in any TSM group)",
    function() return Profile().skipUngrouped end,
    function(v) Profile().skipUngrouped = v end))

  -- Flag sources
  anchor = Header(panel, anchor, "TSM flag sources")
  for _, kind in ipairs(KINDS) do
    anchor = Add(EditRow(panel, anchor, kind.label .. " flag source",
      function() return GetFlag(kind) end,
      function(v) SetFlag(kind, v) end,
      function(fs) CheckFlag(fs, GetFlag(kind)) end))
  end
  anchor = Note(panel, anchor, "Any TSM custom source that returns 1 to send. Leave blank to reset to the default.")

  -- General (all profiles)
  anchor = Header(panel, anchor, "General (all profiles)")
  anchor = Add(CheckRow(panel, anchor, "Hide minimap button",
    function() return DB().minimap.hide end,
    SetMinimapHidden))
  anchor = Add(SliderRow(panel, anchor, "Mailbox panel background", 0.2, 1, 0.05,
    function() return PanelSettings().opacity end,
    function(v) PanelSettings().opacity = v end))

  -- Profile, laid out like the Ace3 profile panel most addons use: one column,
  -- a short description above each control.
  local profHeader = Header(panel, anchor, "Profile")
  local WIDTH = 400

  local function Desc(anchor, text, y)
    local fs = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    fs:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, y or -12)
    fs:SetWidth(600)
    fs:SetJustifyH("LEFT")
    fs:SetText(text)
    return fs
  end
  local function Label(anchor, text, y)
    local fs = panel:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    fs:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, y or -8)
    fs:SetText(text)
    return fs
  end

  -- Intro (+ first-time setup banner), then Reset Profile with the current profile beside it
  local profNote = Desc(profHeader, "", -8)
  local resetBtn = SmallButton(panel, "Reset Profile", 200)
  resetBtn:SetPoint("TOPLEFT", profNote, "BOTTOMLEFT", 0, -8)
  resetBtn:SetScript("OnClick", function()
    local name = ProfileName()
    StaticPopup_Show("TSMGMF_RESET_PROFILE", name, nil, name)
  end)
  local curText = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
  curText:SetPoint("LEFT", resetBtn, "RIGHT", 8, 0)

  -- New, or pick an existing profile
  local pickDesc = Desc(resetBtn, "Create a new profile by typing a name in the box and pressing Enter, " ..
    "or pick one of your saved profiles.", -14)
  local newLabel = Label(pickDesc, "New")
  local newBox = CreateFrame("EditBox", nil, panel, "InputBoxTemplate")
  newBox:SetSize(WIDTH, 20)
  newBox:SetAutoFocus(false)
  newBox:SetPoint("TOPLEFT", newLabel, "BOTTOMLEFT", 6, -4)
  newBox:SetScript("OnEnterPressed", function(self)
    local name = strtrim(self:GetText() or "")
    self:SetText("")
    self:ClearFocus()
    if name == "" then return end
    if DB().profiles[name] then
      Print("Switched to existing profile \"" .. name .. "\".")
    else
      Print("Created profile \"" .. name .. "\". " .. RealmFaction() .. " now uses it.")
    end
    UseProfile(name)
    ReloadOptions()
    Refresh()
  end)
  newBox:SetScript("OnEscapePressed", function(self) self:SetText(""); self:ClearFocus() end)

  local activeLabel = Label(newLabel, "Set active profile", -34)
  local activeDD, activeUpdate, ddX = ProfileDropdown(panel, WIDTH, "", ProfileNames,
    function(name) return name == ProfileName() end,
    function(name) UseProfile(name); ReloadOptions(); Refresh() end)
  activeDD:SetPoint("TOPLEFT", activeLabel, "BOTTOMLEFT", ddX, -4)

  -- Copy From
  local copyDesc = Desc(activeLabel, "Copy the settings from another saved profile into the active one.", -40)
  local copyLabel = Label(copyDesc, "Copy From")
  local copyDD, copyUpdate = ProfileDropdown(panel, WIDTH, "", OtherProfiles, nil,
    function(name) StaticPopup_Show("TSMGMF_COPY_PROFILE", name, ProfileName(), name) end)
  copyDD:SetPoint("TOPLEFT", copyLabel, "BOTTOMLEFT", ddX, -4)

  -- Delete a Profile
  local delDesc = Desc(copyLabel, "Delete saved profiles you no longer use.", -40)
  local delLabel = Label(delDesc, "Delete a Profile")
  local delDD, delUpdate = ProfileDropdown(panel, WIDTH, "", OtherProfiles, nil,
    function(name) StaticPopup_Show("TSMGMF_DELETE_PROFILE", name, nil, name) end)
  delDD:SetPoint("TOPLEFT", delLabel, "BOTTOMLEFT", ddX, -4)

  local spacer = CreateFrame("Frame", nil, panel)
  spacer:SetSize(1, 1)
  spacer:SetPoint("TOPLEFT", delLabel, "BOTTOMLEFT", 0, -30)

  -- Copy From / Delete labels go grey when there's nothing to pick, like Ace3
  local function Grey(fs, enabled)
    if enabled then fs:SetTextColor(1, 0.82, 0) else fs:SetTextColor(0.5, 0.5, 0.5) end
  end

  Add(profNote, { Load = function()
    curText:SetText(("Current Profile: |cffffd100%s|r"):format(ProfileName()))
    profNote:SetText(("Each realm and faction gets its own profile automatically, shared by all your characters there " ..
      "(you're on %s). Reset Profile puts the active profile back to its defaults."):format(RealmFaction()))
    activeUpdate()
    copyUpdate()
    delUpdate()
    local others = #OtherProfiles() > 0
    Grey(copyLabel, others)
    Grey(delLabel, others)
  end })

  ReloadOptions = function()
    for _, row in ipairs(rows) do row.Load() end
    panel.UpdateSaveState()
  end
  outer:SetScript("OnShow", ReloadOptions)

  if Settings and Settings.RegisterCanvasLayoutCategory then
    settingsCategory = Settings.RegisterCanvasLayoutCategory(outer, TITLE)
    Settings.RegisterAddOnCategory(settingsCategory)
  elseif InterfaceOptions_AddCategory then
    InterfaceOptions_AddCategory(outer)
  end
  optionsPanel = outer
end

OpenOptions = function()
  if settingsCategory and Settings and Settings.OpenToCategory then
    Settings.OpenToCategory(settingsCategory:GetID())
  elseif InterfaceOptionsFrame_OpenToCategory then
    InterfaceOptionsFrame_OpenToCategory(optionsPanel)
    InterfaceOptionsFrame_OpenToCategory(optionsPanel) -- old client bug: first call can land on the wrong page
  end
end

-- First login on a realm + faction with no alts set: open the options panel so the
-- user can fill them in. Waits until out of combat (the settings panel is protected).
local setupFrame = CreateFrame("Frame")
local function FirstTimeSetup()
  if IsSetUp(Profile()) then return end
  if InCombatLockdown() then
    setupFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
    return
  end
  setupFrame:UnregisterEvent("PLAYER_REGEN_ENABLED")
  Print(("First-time setup for %s: enter your AH and DE alts, then click Save."):format(RealmFaction()))
  OpenOptions()
end
setupFrame:SetScript("OnEvent", FirstTimeSetup)

-- ============================================================================
-- Events
-- ============================================================================

local f = CreateFrame("Frame")
f:RegisterEvent("ADDON_LOADED")
f:RegisterEvent("PLAYER_LOGIN")
f:RegisterEvent("MAIL_SHOW")
f:RegisterEvent("MAIL_CLOSED")
f:RegisterEvent("MAIL_SEND_SUCCESS")
f:RegisterEvent("MAIL_FAILED")
f:RegisterEvent("BAG_UPDATE_DELAYED")
f:SetScript("OnEvent", function(_, event, arg1)
  if event == "ADDON_LOADED" and arg1 == ADDON_NAME then
    TSMGroupMailFixDB = TSMGroupMailFixDB or {}
    local db = TSMGroupMailFixDB
    db.profiles = db.profiles or {}
    db.minimap = db.minimap or { hide = false }
    MigrateOldSettings()
    CreateOptions()
  elseif event == "PLAYER_LOGIN" then
    MigrateSchema() -- must run before anything touches Profile()
    -- v1.0 saved one global AH/DE alt; move it into this character's profile
    local db = TSMGroupMailFixDB
    for _, kind in ipairs(KINDS) do
      if type(db[kind.key]) == "string" then
        if db[kind.key] ~= "" and not GetAlt(kind) then SetAlt(kind, db[kind.key]) end
        db[kind.key] = nil
      end
    end
    CreateMinimapButton()
    C_Timer.After(3, FirstTimeSetup) -- let the login screen settle first
  elseif event == "MAIL_SHOW" then
    if not bar then CreatePanel() end
    mailOpen = true -- unticked items stay unticked (session only, see `unticked`)
    currentAnchor = false
    bar:Show()
    UpdateAnchor() -- TSM's window appears a frame later; the bar's OnUpdate catches it
    Refresh()
  elseif event == "MAIL_CLOSED" then
    mailOpen, pending = false, false
    if bar then bar:Hide() end
  elseif event == "MAIL_SEND_SUCCESS" or event == "MAIL_FAILED" then
    pending = false
    Refresh()
  elseif event == "BAG_UPDATE_DELAYED" then
    Refresh()
  end
end)

-- ============================================================================
-- Slash commands: /gmf or /groupmailfix
-- ============================================================================

local function PrintHelp()
  Print("Commands (/gmf or /groupmailfix):")
  Print("  /gmf opt | options - open the options panel")
  Print("  /gmf status - show the current profile's settings")
  Print("  /gmf ah <name> - set the AH alt")
  Print("  /gmf de <name> - set the DE alt")
  Print("  /gmf dnm <group, group> - set Do Not Mail groups")
  Print("  /gmf ungrouped on | off - skip items not in any TSM group")
  Print("  /gmf profile <name> - switch this realm + faction to a profile (saves a copy if new)")
  Print("  /gmf profiles - list saved profiles")
  Print("  /gmf minimap - show or hide the minimap button")
end

SLASH_TSMGROUPMAILFIX1 = "/gmf"
SLASH_TSMGROUPMAILFIX2 = "/groupmailfix"
SlashCmdList.TSMGROUPMAILFIX = function(msg)
  local cmd, rest = strtrim(msg or ""):match("^(%S*)%s*(.-)$")
  cmd = (cmd or ""):lower()

  if cmd == "opt" or cmd == "options" then
    OpenOptions()
  elseif cmd == "status" then
    PrintStatus()
  elseif cmd == "dnm" then
    SetDnm(rest)
    Print("Do Not Mail groups: " .. (DnmText() ~= "" and DnmText() or "none"))
  elseif cmd == "ungrouped" and (rest == "on" or rest == "off") then
    Profile().skipUngrouped = rest == "on"
    Print("Skip ungrouped items: " .. rest)
  elseif cmd == "profile" and rest ~= "" then
    UseProfile(rest, DB().profiles[rest] == nil and Profile() or nil)
    Print("Now using profile \"" .. rest .. "\".")
  elseif cmd == "profiles" then
    local names = ProfileNames()
    for i, n in ipairs(names) do
      if n == ProfileName() then names[i] = n .. " (current)" end
    end
    Print("Profiles: " .. table.concat(names, ", "))
  elseif cmd == "minimap" then
    SetMinimapHidden(not DB().minimap.hide)
    Print("Minimap button " .. (DB().minimap.hide and "hidden." or "shown."))
  else
    local handled = false
    for _, kind in ipairs(KINDS) do
      if cmd == kind.key and rest ~= "" then
        SetAlt(kind, rest)
        Print(("%s alt set to %s (profile \"%s\")."):format(kind.label, rest, ProfileName()))
        handled = true
      end
    end
    if not handled then PrintHelp() return end
  end
  Refresh()
  if optionsPanel and optionsPanel:IsVisible() and ReloadOptions then ReloadOptions() end
end
