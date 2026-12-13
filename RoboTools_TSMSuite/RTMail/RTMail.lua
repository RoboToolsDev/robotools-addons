-- RT Mail (RoboTools: TSM Enhancement Suite module; was Group Mail Fix): one click at the mailbox = one mail of
-- bag items to the right character. TSM supplies the prices; the core's Suggest decides what an item is, and the
-- mail targets (Core.MailTargets) which character gets it.
-- Was the standalone TSM Group Mail Fix addon (1.x - 2.2.0).
--
-- Files (load order): RTMail.lua (this: saved settings, the mail targets' rows), Mail.lua (bag scan + sending),
-- Panel.lua (mailbox side panel), Options.lua (options page, /rts status, the setup's step).

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

-- The keys of the two lines 2.x started every profile with (the Auction line and the Disenchant line, then named
-- Banker and Disenchanter). Only migrations read them, and the tests' M.SetAlt; every line is named for its
-- character now (KindOf, below).
local KINDS = {
  { key = "ah" },
  { key = "de" },
}

-- The one tab the mailbox shows while nobody gets mail: no lists, and its button opens the page
local NOBODY = { key = "nobody", label = "", nobody = true }

-- Not a Send button: items this flag marks stay in the bags (Do Not Send > Vendor), even when a mail
-- flag marks them too. It can be turned off (profile.flags.vendor = "").
local VENDOR = { key = "vendor", label = "Vendor" }

local LEGACY_PROFILE = "Default" -- v1.4-1.6 shared profile name, kept for migration
local OLD_OPACITY = 0.75 -- migration 4's panel background (frozen: migrations never change)
-- ("dnm" is short for Do Not Mail throughout this module: the saved setting is dnmGroups, so the short form
-- stays wherever it's a key that goes with it)
-- The mail targets: rows of a character and what it gets. A new profile starts with one blank row: nobody is made
-- to pick who gets mail, and nothing is picked for them. A row keeps its key for good ("t3", "t4"...; 2.x's first two
-- were "ah" and "de"), so a tab and a held-back move stay with their row.
local function DefaultTargets()
  return {
    { name = "", picks = {} },
  }
end
local DEFAULT_PROFILE = { alts = {}, flags = {}, dnmGroups = { Core.Config.DNS_GROUP }, skipUngrouped = false,
  targets = DefaultTargets() }

local function FillProfile(profile)
  return Core.Fill(profile, DEFAULT_PROFILE)
end

-- Set up = at least one target has a character
local function IsSetUp(profile)
  for _, row in ipairs(profile.targets or {}) do
    if type(row.name) == "string" and row.name ~= "" then return true end
  end
  return false
end

-- ============================================================================
-- Saved settings, through M.db (RoboTools_TSMSuiteDB.modules.RTMail; the key was MailFix until the RT rename, the root
-- migration 2 in Suite.lua moves it)
--   profiles[name] = { targets = { { key, name, picks = { { flag = "ah" } or { group = "Sell`Mats" }, ... } }, ... },
--     flags = {ah, de, vendor}, dnmGroups = {...}, skipUngrouped; alts = {ah, de} is the old shape, left as it was }
--     flags.vendor = "" means the Vendor hold is off; anything else (or nothing) is the default flag
--     (flags.vendor came after Suite 1.1.1: a missing key is already the default, so no schema bump).
--     A source name typed into the old flag boxes (the page no longer shows them) is ignored: the core's
--     Suggest decides what an item is, and player-made flags are a later feature.
--   assign["Horde - Roleplay PvP"] = profile name (nil = the realm - faction's own profile)
--   global.panel = { collapsed = true/false (the whole window), tab = the last tab used, by its row's key,
--     split = the Items to Send box's share of the room the two boxes share, 0 to 1 (nil = half and half; added
--     without a schema bump: nothing old to change, and an older version just ignores it) }
--   global.trustAllRecipients = true: never ask before mailing a character that isn't yours (nil = ask)
--   schema = 10 (10: the preset Auction and Disenchant rows nobody put a character on go; 9: a new install's panel
--     starts shut; 8: mail targets as rows;
--     2: v1.7 profiles follow realm + faction; 3: v1.8.2; 4: v2.0 panel settings;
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
  -- Mail targets as rows: every profile's Banker and Disenchanter become the first two rows (their
  -- characters kept, the Auction and Disenchant flags picked), with a blank row after them. alts stays as it was.
  [8] = function(saved)
    for _, profile in pairs(saved.profiles or {}) do
      if type(profile) == "table" and profile.targets == nil then
        local alts = type(profile.alts) == "table" and profile.alts or {}
        profile.targets = {
          { key = "ah", name = type(alts.ah) == "string" and alts.ah or "", picks = { { flag = "ah" } } },
          { key = "de", name = type(alts.de) == "string" and alts.de or "", picks = { { flag = "de" } } },
          { name = "", picks = {} },
        }
      end
    end
  end,
  -- 9: on a new install the panel beside the mailbox starts shut (its tab opens it). Migrations 4 and 6 leave a
  -- new install's panel open, so the default alone never reached it. Anyone who had RT Mail keeps theirs as it is.
  [9] = function(saved, startedAt)
    if (startedAt or 0) ~= 0 then return end
    saved.global = saved.global or {}
    if type(saved.global.panel) ~= "table" then saved.global.panel = {} end
    saved.global.panel.collapsed = true
  end,
  -- 10: nobody is made to pick who gets mail. The two rows every profile started with (keys "ah" and "de") go when
  -- nobody put a character on them, whatever is ticked on them (with no character they sent nothing). A row with a
  -- character keeps everything it has, its picks and its key too; a row the player added is never touched. Each
  -- profile ends with one blank row.
  [10] = function(saved)
    for _, profile in pairs(saved.profiles or {}) do
      if type(profile) == "table" and type(profile.targets) == "table" then
        local kept = {}
        for _, row in ipairs(profile.targets) do
          local preset = type(row) == "table" and (row.key == "ah" or row.key == "de")
          local named = type(row) == "table" and type(row.name) == "string" and strtrim(row.name) ~= ""
          if type(row) == "table" and (named or not preset) then kept[#kept + 1] = row end
        end
        local last = kept[#kept]
        if not (last and (last.name or "") == "" and #(last.picks or {}) == 0) then
          kept[#kept + 1] = { name = "", picks = {} }
        end
        profile.targets = kept
      end
    end
  end,
}

local M = Core:NewModule("RTMail", {
  title = "RT Mail",
  description = "Mails bag items to the characters you pick, one click per mail.",
  schema = 10,
  migrations = migrations,
  defaults = {
    global = { panel = { collapsed = true, tab = "ah" } },
    profile = DEFAULT_PROFILE,
  },
})
ns.RTMail = M

M.MAX_ATTACH = ATTACHMENTS_MAX_SEND or 12
M.KINDS = KINDS
M.NOBODY = NOBODY
M.VENDOR = VENDOR
M.IsSetUp = IsSetUp

-- ============================================================================
-- Getters + setters (active profile)
-- ============================================================================

-- The mail targets live in the Core (Core.MailTargets); the rows are saved in this module's profile
Core.MailTargets.UseStore(function() return M.db and M.db.profile and M.db.profile.targets end)

-- A row's key for good: "t3", "t4"... the next free one
local function NextRowKey(rows)
  local highest = 2
  for _, row in ipairs(rows) do
    local number = type(row.key) == "string" and tonumber(row.key:match("^t(%d+)$"))
    if number and number > highest then highest = number end
  end
  return "t" .. (highest + 1)
end

-- Keeps one blank row at the end, none elsewhere, and gives every filled row its key. Returns the rows.
function M.NormalizeTargets()
  local rows = Core.MailTargets.Normalize()
  for _, row in ipairs(rows) do
    if (row.key == nil or row.key == "") and not Core.MailTargets.IsBlank(row) then row.key = NextRowKey(rows) end
  end
  return rows
end

-- The row a kind is for (kinds carry their row's key)
function M.RowOf(kind)
  for _, row in ipairs(Core.MailTargets.Rows()) do
    if row.key == kind.key then return row end
  end
end

function M.GetAlt(kind)
  local row = M.RowOf(kind)
  local alt = row and row.name
  if alt and alt ~= "" then return alt end
end

function M.SetAlt(kind, name)
  name = strtrim(name or "")
  local row = M.RowOf(kind)
  if not row then
    -- (the tests' way in: the "ah" or "de" row comes back with its flag, as 2.x had it)
    local rows = Core.MailTargets.Rows()
    row = { key = kind.key, name = "", picks = kind.key == "ah" and { { flag = "ah" } }
      or kind.key == "de" and { { flag = "de" } } or {} }
    table.insert(rows, math.max(#rows, 1), row)
  end
  row.name = name
  M.NormalizeTargets()
end

-- Whether TSM is loaded (so the mailbox should be TSM's mail window, or Blizzard's with TSM's switch button)
function M.TSMLoaded()
  return TSM.DB() ~= nil
end

-- The characters a mail can go to, for the pick lists (the page's and the setup panel's): yours on this realm +
-- faction that TSM knows, a-z, never the one you're on (a mail can't go to yourself). Typing any name still works.
---@return string[]
function M.TargetChoices()
  local current = Core.PlayerFullName():lower()
  local names = {}
  for _, name in ipairs(TSM.CharacterNames(Core.RealmFaction())) do
    if name:lower() ~= current then names[#names + 1] = name end
  end
  return names
end

-- Whether a name is the character you're on (a "Name-Realm" typed in counts as Name)
---@param name string|nil
---@return boolean
function M.IsCurrentCharacter(name)
  local character = strtrim(strtrim(name or ""):match("^[^%-]+") or "")
  return character ~= "" and character:lower() == Core.PlayerFullName():lower()
end

-- ============================================================================
-- The mail lines as a draft (the setup panel's row): a copy of the rows that the panel edits, compared with the
-- saved rows and saved in one go at Set up. The saved rows are never edited through a draft.
-- ============================================================================

-- A copy of some rows: every filled row (its key, character and picks, each pick copied), then one blank row
---@param rows table[]|nil the rows to copy (nil = the saved ones)
---@return table[]
function M.CopyTargets(rows)
  local copy = {}
  for _, row in ipairs(rows or Core.MailTargets.Rows()) do
    if not Core.MailTargets.IsBlank(row) then
      local picks = {}
      for _, pick in ipairs(row.picks or {}) do picks[#picks + 1] = { flag = pick.flag, group = pick.group } end
      copy[#copy + 1] = { key = row.key, name = strtrim(row.name or ""), picks = picks }
    end
  end
  copy[#copy + 1] = { name = "", picks = {} }
  return copy
end

-- Whether two lists of rows say the same: the same characters with the same picks, in the same order (blank rows
-- and keys don't count)
---@param first table[]
---@param second table[]
---@return boolean
function M.SameTargets(first, second)
  local a, b = M.CopyTargets(first or {}), M.CopyTargets(second or {})
  if #a ~= #b then return false end
  for index, row in ipairs(a) do
    local other = b[index]
    if row.name ~= other.name or #row.picks ~= #other.picks then return false end
    for pickIndex, pick in ipairs(row.picks) do
      local otherPick = other.picks[pickIndex]
      if pick.flag ~= otherPick.flag or pick.group ~= otherPick.group then return false end
    end
  end
  return true
end

-- Saves a draft's rows as the mail targets: a row that came from a saved one keeps its key (so its tab and held-back
-- moves stay with it), a new one gets the next key
---@param rows table[]
function M.SetTargets(rows)
  M.db.profile.targets = M.CopyTargets(rows)
  M.NormalizeTargets()
end

-- One line of chat for what the mail lines are: "Bankalt gets Auction, Potions; Dealt gets Disenchant"
---@param rows table[]|nil (nil = the saved ones)
---@return string
function M.TargetsText(rows)
  local lines = {}
  for _, row in ipairs(M.CopyTargets(rows)) do
    if not Core.MailTargets.IsBlank(row) then
      local picks = {}
      for _, pick in ipairs(row.picks) do picks[#picks + 1] = Core.MailTargets.PickLabel(pick) end
      local gets = #picks > 0 and table.concat(picks, ", ") or "nothing picked yet"
      lines[#lines + 1] = row.name ~= "" and (row.name .. " gets " .. gets) or (gets .. " (no character yet)")
    end
  end
  if #lines == 0 then return "nobody gets mail" end
  return table.concat(lines, "; ")
end

-- Whether a character is one of yours on this realm + faction (TSM's list: this account's characters and
-- accounts linked with its Account Syncing). true / false, or nil when TSM can't say.
function M.IsOwnCharacter(name)
  local character = strtrim(strtrim(name or ""):match("^[^%-]+") or "") -- (a "Name-Realm" typed in counts as Name)
  if character:lower() == Core.PlayerFullName():lower() then return true end -- (the one you're on is yours)
  local myCharacters = TSM.Characters(Core.RealmFaction())
  if not myCharacters then return nil end
  return myCharacters[character:lower()] ~= nil
end

-- Whether to ask before mailing this kind's alt: it isn't one of yours (as far as TSM knows), and asking
-- isn't turned off (account-wide: global.trustAllRecipients)
function M.ShouldConfirmRecipient(kind)
  if M.db.global.trustAllRecipients then return false end
  local alt = M.GetAlt(kind)
  return alt ~= nil and M.IsOwnCharacter(alt) == false
end

-- The kind's TSM source, as the status rows show it; "" when it's turned off (Vendor only). Always the kind's
-- own RoboTools flag, read by the name TSM has for it (the core knows): the Suggest decides what an item is, so a
-- source typed into the old per-kind boxes (the page no longer shows them) is ignored.
function M.GetFlag(kind)
  if M.db.profile.flags[kind.key] == "" then return "" end
  return TSM.FlagSource(kind.key)
end

-- Whether the Vendor hold is on
function M.VendorHold()
  return M.GetFlag(VENDOR) ~= ""
end

-- Turns the Vendor hold off ("" saved) or back on (the default flag again)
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
  local ok, err = TSM.IsPriceValid(flag)
  if ok then return true end
  return false, err or "Not a valid TSM source"
end

-- The TSM source of the first RT flag the kind's row picks that TSM doesn't have (a new player before RT Setup),
-- else nil
function M.MissingFlag(kind)
  local row = M.RowOf(kind)
  for _, pick in ipairs(row and row.picks or {}) do
    local flag = pick.flag and M.GetFlag({ key = pick.flag })
    if flag and flag ~= "" and not M.CheckFlag(flag) then return flag end
  end
end

-- Do Not Mail group names TSM has no group for: { "Name", ... }
function M.MissingDoNotMailGroups()
  return Core.GroupRefs.MissingNames(M.db.profile.dnmGroups, TSM.GroupPaths())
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
  if #TSM.GroupPaths() == 0 then return {} end
  local missing = M.MissingDoNotMailGroups()
  if #missing == 0 then return missing end
  local isMissing, kept = {}, {}
  for _, name in ipairs(missing) do isMissing[name] = true end
  for _, name in ipairs(M.db.profile.dnmGroups) do
    if not isMissing[name] then kept[#kept + 1] = name end
  end
  local default = Core.Config.DNS_GROUP
  if #kept == 0 and TSM.GroupExists(default) then kept[1] = default end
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

-- The groups a row can pick from: { { path, label }, ... } in name order (the page's picks list asks, so its UI
-- file never calls TSM)
function M.GroupChoices()
  local paths = TSM.GroupPaths()
  table.sort(paths)
  local choices = {}
  for _, path in ipairs(paths) do choices[#choices + 1] = { path = path, label = TSM.FormatGroup(path) } end
  return choices
end

-- A kind is what the scan, the tabs and Send work on: one per row, named for its character (label: the Send button
-- and the mail's subject). heldBoEOnly: a row that picks only Disenchant lists only Bind on Equip items in its Do
-- Not Send (a disenchanter only ever disenchants BoE gear, so anything else held back is noise there).
local function KindOf(row)
  local onlyDisenchant = #(row.picks or {}) > 0
  for _, pick in ipairs(row.picks or {}) do
    if pick.flag ~= "de" then onlyDisenchant = false end
  end
  return { key = row.key, label = row.name or "", heldBoEOnly = onlyDisenchant }
end

-- Every row's kind, top to bottom (the blank row at the end has no key yet, so it isn't one)
function M.Kinds()
  local kinds = {}
  for _, row in ipairs(Core.MailTargets.Rows()) do
    if type(row.key) == "string" and row.key ~= "" then kinds[#kinds + 1] = KindOf(row) end
  end
  return kinds
end

-- A tab's text: the character and its first pick ("Bankalt: Potions"); "Nobody set" for the tab shown while nobody
-- gets mail
function M.TabLabel(kind)
  local row = M.RowOf(kind)
  if row and row.name ~= "" then return Core.MailTargets.TabLabel(row) end
  return "Nobody set"
end

-- The kinds that get a tab at the mailbox: the ones with someone set. With nobody set, one tab (M.NOBODY) whose button
-- opens the page: nothing asks the player to set anyone.
function M.ShownKinds()
  local shown = {}
  for _, kind in ipairs(M.Kinds()) do
    if M.GetAlt(kind) then shown[#shown + 1] = kind end
  end
  if #shown == 0 then return { NOBODY } end
  return shown
end

-- The kind for the open tab: the last one used, while it's shown, else the first shown one
function M.OpenKind()
  local key, shown = M.db.global.panel.tab, M.ShownKinds()
  for _, kind in ipairs(shown) do
    if kind.key == key then return kind end
  end
  return shown[1]
end

-- ============================================================================
-- Start up
-- ============================================================================

-- Its page (Options.lua) and the mailbox side panel (Panel.lua). Nothing opens at login: with nobody set on a realm +
-- faction, the mailbox window's one tab has a button to the page, so players who never mail aren't interrupted.
function M:OnEnable()
  M.CreateOptions()
  M.EnablePanel()
end
