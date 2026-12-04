-- RT Mail (RoboTools: TSM Enhancement Suite module; was Group Mail Fix): one click at the mailbox = one mail of
-- flagged items to the right alt. The flag logic lives in TSM. Retune your sources there and this follows along.
-- Was the standalone TSM Group Mail Fix addon (1.x - 2.2.0).
--
-- Files (load order): RTMail.lua (this: saved settings), Mail.lua (bag scan + sending),
-- Panel.lua (mailbox side panel), Options.lua (options page, /robotools status, setup).

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

-- One row per Send button. key is the RoboTools flag it mails (Core/Config.lua names its TSM source; the core
-- finds it in the player's TSM custom sources with no setup). Add a row here to mail another flag to another alt.
-- label = the short name on buttons and in the mail's subject; role = who gets that mail, as players see it on
-- the page and in the tabs (any character works: your main, an alt, another player).
-- heldBoEOnly: this tab's Do Not Send only lists Bind on Equip items, in every section (the disenchanter
-- only ever disenchants BoE gear, so anything else held back is just noise there).
local KINDS = {
  { key = "ah", label = "AH", role = "Banker", job = "posts your auctions" },
  { key = "de", label = "DE", role = "Disenchanter", job = "disenchants your gear", heldBoEOnly = true },
}

-- Not a Send button: items this flag marks stay in the bags (Do Not Send > Vendor), even when a mail
-- flag marks them too. It can be turned off (profile.flags.vendor = "").
local VENDOR = { key = "vendor", label = "Vendor" }

local LEGACY_PROFILE = "Default" -- v1.4-1.6 shared profile name, kept for migration
local OLD_OPACITY = 0.75 -- migration 4's panel background (frozen: migrations never change)
-- ("dnm" is short for Do Not Mail throughout this module: the saved setting is dnmGroups, so the short form
-- stays wherever it's a key that goes with it)
local DEFAULT_PROFILE = { alts = {}, flags = {}, dnmGroups = { Core.Config.DNS_GROUP }, skipUngrouped = false }

local function FillProfile(profile)
  return Core.Fill(profile, DEFAULT_PROFILE)
end

-- Set up = at least one alt filled in
local function IsSetUp(profile)
  for _, kind in ipairs(KINDS) do
    if profile.alts[kind.key] and profile.alts[kind.key] ~= "" then return true end
  end
  return false
end

-- ============================================================================
-- Saved settings, through M.db (RoboTools_TSMSuiteDB.modules.RTMail; the key was MailFix until the RT rename, the root
-- migration 2 in Suite.lua moves it)
--   profiles[name] = { alts = {ah, de}, flags = {ah, de, vendor}, dnmGroups = {...}, skipUngrouped }
--     flags[key] = nil means that kind's default source; flags.vendor = "" means the Vendor hold is off
--     (flags.vendor came after Suite 1.1.1: a missing key is already the default, so no schema bump).
--     Another source name in flags[key] was typed into the old flag boxes (the page only shows flags now);
--     still honored. A flag's old name typed there ("zdenow") counts as that flag, whatever TSM calls it now.
--   assign["Horde - Roleplay PvP"] = profile name (nil = the realm - faction's own profile)
--   global.panel = { collapsed = true/false (the whole window), tab = "ah" / "de" (last tab used),
--     split = the Items to Send box's share of the room the two boxes share, 0 to 1 (nil = half and half; added
--     without a schema bump: nothing old to change, and an older version just ignores it) }
--   global.trustAllRecipients = true: never ask before mailing a character that isn't yours (nil = ask)
--   schema = 7 (2: v1.7 profiles follow realm + faction; 3: v1.8.2; 4: v2.0 panel settings;
--     5: v2.1 account-wide settings under global; 6: v2.2 one tabbed window;
--     7: Suite 1.0 minimap button and panel opacity move to the Suite)
-- ============================================================================

-- The migrations below take `saved`: this module's saved settings as stored (RoboTools_TSMSuiteDB.modules.RTMail).

-- v1.1/1.2: profiles[realm - faction] = { ah, de } plus account-wide flags/skipGroups
local function MigrateOldSettings(saved)
  for name, profile in pairs(saved.profiles) do
    if not profile.alts then
      saved.profiles[name] = FillProfile({
        alts = { ah = profile.ah, de = profile.de },
        flags = Core.Copy(saved.flags),
        dnmGroups = saved.skipGroups and Core.Copy(saved.skipGroups) or nil,
      })
    end
  end
  saved.flags, saved.skipGroups = nil, nil
end

-- v1.1-1.3 named profiles after "<realm> - <faction>" (v1.3.0 with a blank realm).
-- Rename this character's old profile to "Default" so the saved alts carry over.
local function MigrateToDefaultProfile(saved)
  if saved.assign == nil then return end
  if not saved.profiles[LEGACY_PROFILE] then
    local faction = UnitFactionGroup("player") or "?"
    local candidates = {} -- profile names this character may have used, likeliest first
    for _, realmFaction in ipairs({ Core.RealmName() .. " - " .. faction, " - " .. faction }) do
      if saved.assign[realmFaction] then candidates[#candidates + 1] = saved.assign[realmFaction] end
      candidates[#candidates + 1] = realmFaction
    end
    local source
    for _, name in ipairs(candidates) do
      if saved.profiles[name] then source = name break end
    end
    if not source then -- fall back to any profile that has an alt set
      for name, profile in pairs(saved.profiles) do
        if profile.alts and (profile.alts.ah or profile.alts.de) then source = name break end
      end
    end
    if source then
      saved.profiles[LEGACY_PROFILE], saved.profiles[source] = saved.profiles[source], nil
    end
  end
  -- Drop leftover blank-realm profiles from v1.3.0 (" - Horde")
  for name in pairs(saved.profiles) do
    if name:match("^ %- ") then saved.profiles[name] = nil end
  end
  saved.assign = nil
end

local migrations = {
  -- v1.4-1.6 kept profiles per character (charProfile) with a shared "Default".
  -- v1.7 keys them by realm + faction: point this realm + faction at what this
  -- character was using, so existing setups carry over with no first-time popup.
  [2] = function(saved)
    MigrateOldSettings(saved)
    if saved.assign then MigrateToDefaultProfile(saved) end -- pre-1.4 data (sets assign to nil)
    saved.assign = {}
    local name = saved.charProfile and saved.charProfile[Core.CharacterKey()] or LEGACY_PROFILE
    if saved.profiles[name] then saved.assign[Core.RealmFaction()] = name end
    saved.charProfile = nil
  end,
  -- v1.8.2: the carried-over "Default" takes this realm + faction's name, so it matches
  -- the auto-naming. Only when nothing else uses "Default" and the realm's own profile is unused.
  [3] = function(saved)
    local realmsOnDefault = {} -- the realm + factions pointed at "Default"
    for realmFaction, name in pairs(saved.assign) do
      if name == LEGACY_PROFILE then realmsOnDefault[#realmsOnDefault + 1] = realmFaction end
    end
    local home = realmsOnDefault[1]
    local ownProfile = home and saved.profiles[home]
    if #realmsOnDefault == 1 and saved.profiles[LEGACY_PROFILE]
      and not (ownProfile and IsSetUp(FillProfile(ownProfile))) then
      saved.profiles[home], saved.profiles[LEGACY_PROFILE] = saved.profiles[LEGACY_PROFILE], nil
      saved.assign[home] = nil
    end
  end,
  -- v2.0: account-wide settings for the mailbox side panel (collapsed columns, opacity)
  [4] = function(saved)
    saved.panel = Core.Fill(saved.panel or {}, { collapsed = {}, opacity = OLD_OPACITY })
  end,
  -- v2.1: account-wide settings move under global. Also moves the v1.0 global AH/DE alt into
  -- this realm + faction's profile (2.0.2 and older did that at every login).
  [5] = function(saved)
    local home = Core.RealmFaction()
    local name = saved.assign[home] and saved.profiles[saved.assign[home]] and saved.assign[home] or home
    for _, kind in ipairs(KINDS) do
      local oldAlt = saved[kind.key]
      if type(oldAlt) == "string" then
        oldAlt = strtrim(oldAlt)
        local profile = FillProfile(saved.profiles[name] or {})
        saved.profiles[name] = profile
        local hasAlt = profile.alts[kind.key] and profile.alts[kind.key] ~= ""
        if oldAlt ~= "" and not hasAlt then profile.alts[kind.key] = oldAlt end
        saved[kind.key] = nil
      end
    end
    saved.global = saved.global or {}
    saved.global.minimap = saved.minimap
    saved.global.panel = saved.panel
    saved.minimap, saved.panel = nil, nil
  end,
  -- v2.2: one tabbed window instead of three columns. It starts collapsed only if every column
  -- was (Ignored Items counted as collapsed when never touched, its old default).
  [6] = function(saved)
    local panel = saved.global and saved.global.panel
    if not panel then return end
    local columns = type(panel.collapsed) == "table" and panel.collapsed or {} -- { ah, de, ignored }
    local ignoredCollapsed = columns.ignored
    if ignoredCollapsed == nil then ignoredCollapsed = true end
    panel.collapsed = (columns.ah == true and columns.de == true and ignoredCollapsed) and true or false
    panel.tab = "ah"
  end,
  -- Suite 1.0: the minimap button and the panel background are Suite settings now (shared by every
  -- module). Settings imported from the old addon hand theirs over; the Suite runs first, so its
  -- settings exist already.
  [7] = function(saved)
    local global = saved.global or {}
    if saved.fromOldAddon and ns.Suite and ns.Suite.db then
      local suiteGlobal = ns.Suite.db.global
      if type(global.minimap) == "table" then suiteGlobal.minimap = global.minimap end
      if global.panel and type(global.panel.opacity) == "number" then suiteGlobal.opacity = global.panel.opacity end
    end
    global.minimap = nil
    if global.panel then global.panel.opacity = nil end
    saved.fromOldAddon = nil
  end,
}

local M = Core:NewModule("RTMail", {
  title = "RT Mail",
  description = "Mails flagged bag items to your Banker and Disenchanter, one click per mail.",
  schema = 7,
  migrations = migrations,
  defaults = {
    global = { panel = { collapsed = false, tab = "ah" } },
    profile = DEFAULT_PROFILE,
  },
})
ns.RTMail = M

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

-- Whether TSM is loaded (so the mailbox should be TSM's mail window, or Blizzard's with TSM's switch button)
function M.TSMLoaded()
  return Core.TSM.DB() ~= nil
end

-- Your characters on this realm + faction that TSM knows, a-z (for the page's pick list)
function M.OwnCharacters()
  return Core.TSM.CharacterNames(Core.RealmFaction())
end

-- Whether a character is one of yours on this realm + faction (TSM's list: this account's characters and
-- accounts linked with its Account Syncing). true / false, or nil when TSM can't say.
function M.IsOwnCharacter(name)
  local myCharacters = Core.TSM.Characters(Core.RealmFaction())
  if not myCharacters then return nil end
  local character = strtrim(name or ""):match("^[^%-]+") or "" -- (a "Name-Realm" typed in counts as Name)
  return myCharacters[strtrim(character):lower()] ~= nil
end

-- Whether to ask before mailing this kind's alt: it isn't one of yours (as far as TSM knows), and asking
-- isn't turned off (account-wide: global.trustAllRecipients)
function M.ShouldConfirmRecipient(kind)
  if M.db.global.trustAllRecipients then return false end
  local alt = M.GetAlt(kind)
  return alt ~= nil and M.IsOwnCharacter(alt) == false
end

-- The kind's TSM source; "" when it's turned off (Vendor only). Its own flag unless another source was typed
-- in. A RoboTools flag (by its new or old name) is read by the name TSM has for it (the core knows).
function M.GetFlag(kind)
  local typed = M.db.profile.flags[kind.key]
  if typed == "" then return "" end
  local flagKey = kind.key -- (nothing typed: the kind's own flag)
  if typed then flagKey = TSM.FlagKey(typed) end
  return flagKey and TSM.FlagSource(flagKey) or typed
end

-- The source a kind uses or would use when on (for showing: never "")
function M.FlagName(kind)
  local flag = M.GetFlag(kind)
  return flag ~= "" and flag or TSM.FlagSource(kind.key)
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

-- The kind's TSM source when TSM doesn't have it (a new player before RT Setup), else nil
function M.MissingFlag(kind)
  local flag = M.GetFlag(kind)
  if flag ~= "" and not M.CheckFlag(flag) then return flag end
end

-- Do Not Mail group names TSM has no group for: { "Name", ... }
function M.MissingDoNotMailGroups()
  return Core.GroupRefs.MissingNames(M.db.profile.dnmGroups, Core.TSM.GroupPaths())
end

-- The Do Not Mail list is one of the group-name lists the core knows about, so RT Setup's Apply can say which of
-- its names would go (it never reads this module's settings itself)
Core.GroupRefs.Register("Do Not Mail (RT Mail)", function()
  return M.db and M.db.profile and M.db.profile.dnmGroups or {}
end)

-- Takes the names TSM has no group for out of the Do Not Mail list (a group that's gone, like the old
-- RESTOCK CONSUMES after the Preferred groups went in): a missing group never holds anything back, so it only
-- misleads. A list left empty by that goes back to the default (DNS), when TSM has that group. Does nothing
-- while TSM has no groups at all (not loaded yet). Says it in one chat line. Returns the dropped names.
-- (RT Setup can't call this, so it runs when the mailbox opens and when the page opens.)
function M.DropMissingDoNotMail()
  if #Core.TSM.GroupPaths() == 0 then return {} end
  local missing = M.MissingDoNotMailGroups()
  if #missing == 0 then return missing end
  local isMissing, kept = {}, {}
  for _, name in ipairs(missing) do isMissing[name] = true end
  for _, name in ipairs(M.db.profile.dnmGroups) do
    if not isMissing[name] then kept[#kept + 1] = name end
  end
  local default = Core.Config.DNS_GROUP
  if #kept == 0 and Core.TSM.GroupExists(default) then kept[1] = default end
  M.db.profile.dnmGroups = kept
  M:Print(("Do Not Mail dropped %s: TSM has no group by that name anymore.%s"):format(
    table.concat(missing, ", "), #kept > 0 and (" Now: " .. table.concat(kept, ", ") .. ".") or ""))
  return missing
end

-- The Do Not Mail groups as the page shows them: "DNS, Keep"
function M.DoNotMailText()
  return table.concat(M.db.profile.dnmGroups, ", ")
end

-- Saves the Do Not Mail groups from that text (names between commas; blanks dropped)
function M.SetDoNotMail(text)
  local groups = {}
  for name in (text or ""):gmatch("[^,]+") do
    name = strtrim(name)
    if name ~= "" then groups[#groups + 1] = name end
  end
  M.db.profile.dnmGroups = groups
end

-- Mailbox side panel settings, shared by every profile
function M.Panel()
  return M.db.global.panel
end

-- The kinds that get a tab at the mailbox: the ones with someone set (no empty Disenchanter tab beside a
-- Banker). With nobody set, every kind: each tab offers to set one.
function M.ShownKinds()
  local shown = {}
  for _, kind in ipairs(KINDS) do
    if M.GetAlt(kind) then shown[#shown + 1] = kind end
  end
  if #shown == 0 then return KINDS end
  return shown
end

-- The kind for the open tab: the last one used, while it's shown, else the first shown one
function M.OpenKind()
  local key, shown = M.db.global.panel.tab, M.ShownKinds()
  for _, kind in ipairs(shown) do
    if kind.key == key then return kind end
  end
  return shown[1] or KINDS[1]
end

-- ============================================================================
-- Start up
-- ============================================================================

-- Its page (Options.lua) and the mailbox side panel (Panel.lua). Nothing opens at login: with no Banker or
-- Disenchanter set on a realm + faction, the mailbox window offers a button to set one, so players who never
-- mail aren't interrupted.
function M:OnEnable()
  M.CreateOptions()
  M.EnablePanel()
end
