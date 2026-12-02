-- Group Mail Fix (RoboTools TSM Suite module): one click at the mailbox = one mail of flagged items
-- to the right alt. The flag logic lives in TSM. Retune your sources there and this follows along.
-- Was the standalone TSM Group Mail Fix addon (1.x - 2.2.0).
--
-- Files (load order): Settings.lua (this: saved settings), Mail.lua (bag scan + sending),
-- Panel.lua (mailbox side panel), Options.lua (options page, /robotools status, setup).

local _, ns = ...
local Core = ns.Core
local SOURCES = Core.Config.SOURCES

-- One row per Send button. flag is the TSM source it mails (the guide's, from Core/Config.lua), found in the
-- player's TSM custom sources with no setup. Add a row here to mail another flag to another alt.
-- heldBoEOnly: this tab's Do Not Send only lists Bind on Equip items, in every section (the DE alt
-- only ever disenchants BoE gear, so anything else held back is just noise there).
local KINDS = {
  { key = "ah", label = "AH", flag = SOURCES.ah },
  { key = "de", label = "DE", flag = SOURCES.de, heldBoEOnly = true },
}

-- Not a Send button: items this flag marks stay in the bags (Do Not Send > Vendor), even when a mail
-- flag marks them too. It can be turned off (profile.flags.vendor = "").
local VENDOR = { key = "vendor", label = "Vendor", flag = SOURCES.vendor }

local LEGACY_PROFILE = "Default" -- v1.4-1.6 shared profile name, kept for migration
local OLD_OPACITY = 0.75 -- migration 4's panel background (frozen: migrations never change)
local DEFAULT_PROFILE = { alts = {}, flags = {}, dnmGroups = { Core.Config.DNS_GROUP }, skipUngrouped = false }

local function FillProfile(p)
  return Core.Fill(p, DEFAULT_PROFILE)
end

-- Set up = at least one alt filled in
local function IsSetUp(p)
  for _, kind in ipairs(KINDS) do
    if p.alts[kind.key] and p.alts[kind.key] ~= "" then return true end
  end
  return false
end

-- ============================================================================
-- Saved settings, through M.db (RoboTools_TSMSuiteDB.modules.MailFix)
--   profiles[name] = { alts = {ah, de}, flags = {ah, de, vendor}, dnmGroups = {...}, skipUngrouped }
--     flags[key] = nil means that kind's default source; flags.vendor = "" means the Vendor hold is off
--     (flags.vendor came after Suite 1.1.1: a missing key is already the default, so no schema bump).
--     Another source name in flags[key] was typed into the old flag boxes (the page only shows flags now);
--     still honored.
--   assign["Horde - Roleplay PvP"] = profile name (nil = the realm - faction's own profile)
--   global.panel = { collapsed = true/false (the whole window), tab = "ah" / "de" (last tab used) }
--   global.trustAllRecipients = true: never ask before mailing a character that isn't yours (nil = ask)
--   schema = 7 (2: v1.7 profiles follow realm + faction; 3: v1.8.2; 4: v2.0 panel settings;
--     5: v2.1 account-wide settings under global; 6: v2.2 one tabbed window;
--     7: Suite 1.0 minimap button and panel opacity move to the Suite)
-- ============================================================================

-- v1.1/1.2: profiles[realm - faction] = { ah, de } plus account-wide flags/skipGroups
local function MigrateOldSettings(db)
  for key, p in pairs(db.profiles) do
    if not p.alts then
      db.profiles[key] = FillProfile({
        alts = { ah = p.ah, de = p.de },
        flags = Core.Copy(db.flags),
        dnmGroups = db.skipGroups and Core.Copy(db.skipGroups) or nil,
      })
    end
  end
  db.flags, db.skipGroups = nil, nil
end

-- v1.1-1.3 named profiles after "<realm> - <faction>" (v1.3.0 with a blank realm).
-- Rename this character's old profile to "Default" so the saved alts carry over.
local function MigrateToDefaultProfile(db)
  if db.assign == nil then return end
  if not db.profiles[LEGACY_PROFILE] then
    local faction = UnitFactionGroup("player") or "?"
    local candidates = {}
    for _, key in ipairs({ Core.RealmName() .. " - " .. faction, " - " .. faction }) do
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

local migrations = {
  -- v1.4-1.6 kept profiles per character (charProfile) with a shared "Default".
  -- v1.7 keys them by realm + faction: point this realm + faction at what this
  -- character was using, so existing setups carry over with no first-time popup.
  [2] = function(db)
    MigrateOldSettings(db)
    if db.assign then MigrateToDefaultProfile(db) end -- pre-1.4 data (sets assign to nil)
    db.assign = {}
    local name = db.charProfile and db.charProfile[Core.CharKey()] or LEGACY_PROFILE
    if db.profiles[name] then db.assign[Core.RealmFaction()] = name end
    db.charProfile = nil
  end,
  -- v1.8.2: the carried-over "Default" takes this realm + faction's name, so it matches
  -- the auto-naming. Only when nothing else uses "Default" and the realm's own profile is unused.
  [3] = function(db)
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
  end,
  -- v2.0: account-wide settings for the mailbox side panel (collapsed columns, opacity)
  [4] = function(db)
    db.panel = Core.Fill(db.panel or {}, { collapsed = {}, opacity = OLD_OPACITY })
  end,
  -- v2.1: account-wide settings move under global. Also moves the v1.0 global AH/DE alt into
  -- this realm + faction's profile (2.0.2 and older did that at every login).
  [5] = function(db)
    local home = Core.RealmFaction()
    local name = db.assign[home] and db.profiles[db.assign[home]] and db.assign[home] or home
    for _, kind in ipairs(KINDS) do
      local old = db[kind.key]
      if type(old) == "string" then
        old = strtrim(old)
        local p = FillProfile(db.profiles[name] or {})
        db.profiles[name] = p
        if old ~= "" and not (p.alts[kind.key] and p.alts[kind.key] ~= "") then p.alts[kind.key] = old end
        db[kind.key] = nil
      end
    end
    db.global = db.global or {}
    db.global.minimap = db.minimap
    db.global.panel = db.panel
    db.minimap, db.panel = nil, nil
  end,
  -- v2.2: one tabbed window instead of three columns. It starts collapsed only if every column
  -- was (Ignored Items counted as collapsed when never touched, its old default).
  [6] = function(db)
    local panel = db.global and db.global.panel
    if not panel then return end
    local old = type(panel.collapsed) == "table" and panel.collapsed or {}
    local ignored = old.ignored
    if ignored == nil then ignored = true end
    panel.collapsed = (old.ah == true and old.de == true and ignored) and true or false
    panel.tab = "ah"
  end,
  -- Suite 1.0: the minimap button and the panel background are Suite settings now (shared by every
  -- module). Settings imported from the old addon hand theirs over; the Suite runs first, so its
  -- settings exist already.
  [7] = function(db)
    local g = db.global or {}
    if db.fromOldAddon and ns.Suite and ns.Suite.db then
      local sg = ns.Suite.db.global
      if type(g.minimap) == "table" then sg.minimap = g.minimap end
      if g.panel and type(g.panel.opacity) == "number" then sg.opacity = g.panel.opacity end
    end
    g.minimap = nil
    if g.panel then g.panel.opacity = nil end
    db.fromOldAddon = nil
  end,
}

local M = Core:NewModule("MailFix", {
  title = "Group Mail Fix",
  description = "Mails flagged bag items to your AH and DE alts, one click per mail.",
  schema = 7,
  migrations = migrations,
  defaults = {
    global = { panel = { collapsed = false, tab = "ah" } },
    profile = DEFAULT_PROFILE,
  },
})
ns.MailFix = M

M.MAX_ATTACH = ATTACHMENTS_MAX_SEND or 12
M.KINDS = KINDS
M.VENDOR = VENDOR
M.IsSetUp = IsSetUp

-- ============================================================================
-- Getters + setters (active profile)
-- ============================================================================

function M.GetAlt(kind)
  local alt = M.db.profile.alts[kind.key]
  if alt and alt ~= "" then return alt end
end

function M.SetAlt(kind, name)
  name = strtrim(name or "")
  M.db.profile.alts[kind.key] = name ~= "" and name or nil
end

-- Whether a character is one of yours on this realm + faction (TSM's list: this account's characters and
-- accounts linked with its Account Syncing). true / false, or nil when TSM can't say.
function M.IsOwnCharacter(name)
  local mine = Core.TSM.Characters(Core.RealmFaction())
  if not mine then return nil end
  local character = strtrim(name or ""):match("^[^%-]+") or "" -- (a "Name-Realm" typed in counts as Name)
  return mine[strtrim(character):lower()] == true
end

-- Whether to ask before mailing this kind's alt: it isn't one of yours (as far as TSM knows), and asking
-- isn't turned off (account-wide: global.trustAllRecipients)
function M.ShouldConfirmRecipient(kind)
  if M.db.global.trustAllRecipients then return false end
  local alt = M.GetAlt(kind)
  return alt ~= nil and M.IsOwnCharacter(alt) == false
end

-- The kind's TSM source; "" when it's turned off (Vendor only)
function M.GetFlag(kind)
  return M.db.profile.flags[kind.key] or kind.flag
end

-- The source a kind uses or would use when on (for showing: never "")
function M.FlagName(kind)
  local flag = M.GetFlag(kind)
  return flag ~= "" and flag or kind.flag
end

-- Whether the Vendor hold is on
function M.VendorHold()
  return M.GetFlag(VENDOR) ~= ""
end

-- Turning it back on keeps a source typed into the old flag boxes, if there was one
function M.SetVendorHold(on)
  local flags = M.db.profile.flags
  if not on then
    flags.vendor = ""
  elseif flags.vendor == "" then
    flags.vendor = nil
  end
end

-- Whether TSM has this source: true, or false + TSM's reason
function M.CheckFlag(flag)
  local ok, err = Core.TSM.IsPriceValid(flag)
  if ok then return true end
  return false, err or "Not a valid TSM source"
end

-- The kind's TSM source when TSM doesn't have it (a new player before Quick Setup), else nil
function M.MissingFlag(kind)
  local flag = M.GetFlag(kind)
  if flag ~= "" and not M.CheckFlag(flag) then return flag end
end

-- Do Not Mail group names TSM has no group for: { "Name", ... }
function M.MissingDnmGroups()
  local known = {}
  for _, path in ipairs(Core.TSM.GroupPaths()) do
    for _, level in ipairs(Core.TSM.GroupLevels(path)) do known[level] = true end
  end
  local missing = {}
  for _, name in ipairs(M.db.profile.dnmGroups) do
    if not known[name] then missing[#missing + 1] = name end
  end
  return missing
end

function M.DnmText()
  return table.concat(M.db.profile.dnmGroups, ", ")
end

function M.SetDnm(text)
  local list = {}
  for name in (text or ""):gmatch("[^,]+") do
    name = strtrim(name)
    if name ~= "" then list[#list + 1] = name end
  end
  M.db.profile.dnmGroups = list
end

-- Mailbox side panel settings, shared by every profile
function M.Panel()
  return M.db.global.panel
end

-- The kind for the open tab (the last one used)
function M.OpenKind()
  local key = M.db.global.panel.tab
  for _, kind in ipairs(KINDS) do
    if kind.key == key then return kind end
  end
  return KINDS[1]
end
