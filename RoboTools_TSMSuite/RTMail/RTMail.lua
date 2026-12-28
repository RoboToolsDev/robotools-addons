-- RT Mail (RoboTools: TSM Enhancement Suite module; was Group Mail Fix): one click at the mailbox = one mail of
-- bag items to the right character. TSM supplies the prices; the core's Suggest decides what an item is, and the
-- mail targets (Core.MailTargets) which character gets it.
-- Was the standalone TSM Group Mail Fix addon (1.x - 2.2.0).
--
-- Files (load order): RTMail.lua (this: saved settings, the mail targets' rows), Lines.lua (the page's helpers for
-- the rows), Mail.lua (bag scan + sending),
-- Panel.lua (mailbox side panel), Options.lua (options page, the tour's step).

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

local LEGACY_PROFILE = "Default" -- v1.4-1.6 shared profile name, kept for migration
local OLD_OPACITY = 0.75 -- migration 4's panel background (frozen: migrations never change)
-- The mail targets: rows of a character and what it gets. A new profile starts with one blank row: nobody is made
-- to pick who gets mail, and nothing is picked for them. A row keeps its key for good ("t3", "t4"...; 2.x's first two
-- were "ah" and "de"), so a tab and a held-back move stay with their row.
local function DefaultTargets()
  return {
    { name = "", picks = {} },
  }
end

local DEFAULT_PROFILE = { alts = {}, flags = {}, targets = DefaultTargets() }

local function FillProfile(profile)
  return Core.Fill(profile, DEFAULT_PROFILE)
end

--- Set up = at least one target has a character
local function IsSetUp(profile)
  for _, row in ipairs(profile.targets or {}) do
    if type(row.name) == "string" and row.name ~= "" then
      return true
    end
  end

  return false
end

-- ============================================================================
-- Saved settings, through M.db (RoboTools_TSMSuiteDB.modules.RTMail; the key was MailFix until the RT rename, the root
-- migration 2 in Suite.lua moves it)
--   profiles["Horde - Roleplay PvP"] = { targets = { { key, name, picks = { { group = "Sell`Mats" } or
--       { role = "ah" }, ... } }, ... },
--     flags = {ah, de}; alts = {ah, de} is the old shape, left as it was }
--     A pick { role = job } is one of the Suggest's groups, saved by its job (schema 12; Core/Engine/MailTargets.lua).
--     A source name typed into the old flag boxes (the page no longer shows them) is ignored: the core's
--     Suggest decides what an item is, and player-made flags are a later feature. (dnmGroups, skipUngrouped and
--     flags.vendor = "" were the Do Not Mail groups, Skip ungrouped and the vendor hold: schema 11 takes them out.)
--   oldProfiles[name] = the profiles no realm used when schema 14 came, as they were: kept so nothing a player made is
--     lost, read by nothing (no account shares them, a Reset leaves them)
--   global.panel = { collapsed = true/false (the whole window), tab = the last tab used, by its row's key,
--     split = the Grouped Items box's share of the room the two boxes share, 0 to 1 (nil = half and half; added
--     without a schema bump: nothing old to change, and an older version just ignores it) }
--   (global.trustAllRecipients was the page's "Ask before mailing" box, off = never ask: schema 13 takes it out)
--   global.showJunk = true: grey items show in RT Mail and follow the lines like any other item (false = never shown,
--     the default; added with schema 11, a default needs no migration)
--   schema = 14 (14: every realm + faction has its own lines, no profile to pick;
--     13: the "Ask before mailing" box retires; 12: RT flag picks become their Suggest groups;
--     11: Do Not Mail groups, Skip ungrouped and the vendor hold retire; 10: the preset Auction and Disenchant
--     rows nobody put a character on go; 9: a new
--     install's panel starts shut; 8: mail targets as rows;
--     2: v1.7 profiles follow realm + faction; 3: v1.8.2; 4: v2.0 panel settings;
--     5: v2.1 account-wide settings under global; 6: v2.2 one tabbed window;
--     7: Suite 1.0 minimap button and panel opacity move to the Suite)
-- ============================================================================

-- The migrations below take `saved`: this module's saved settings as stored (RoboTools_TSMSuiteDB.modules.RTMail).

--- v1.1/1.2: profiles[realm - faction] = { ah, de } plus account-wide flags/skipGroups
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
  if saved.assign == nil then
    return
  end

  if not saved.profiles[LEGACY_PROFILE] then
    local faction = UnitFactionGroup("player") or "?"
    local candidates = {} -- profile names this character may have used, likeliest first
    for _, realmFaction in ipairs({ Core.RealmName() .. " - " .. faction, " - " .. faction }) do
      if saved.assign[realmFaction] then
        candidates[#candidates + 1] = saved.assign[realmFaction]
      end

      candidates[#candidates + 1] = realmFaction
    end

    local source
    for _, name in ipairs(candidates) do
      if saved.profiles[name] then
        source = name
        break
      end
    end

    if not source then -- fall back to any profile that has an alt set
      for name, profile in pairs(saved.profiles) do
        if profile.alts and (profile.alts.ah or profile.alts.de) then
          source = name
          break
        end
      end
    end

    if source then
      saved.profiles[LEGACY_PROFILE], saved.profiles[source] = saved.profiles[source], nil
    end
  end

  -- Drop leftover blank-realm profiles from v1.3.0 (" - Horde")
  for name in pairs(saved.profiles) do
    if name:match("^ %- ") then
      saved.profiles[name] = nil
    end
  end

  saved.assign = nil
end

local migrations = {
  -- v1.4-1.6 kept profiles per character (charProfile) with a shared "Default".
  -- v1.7 keys them by realm + faction: point this realm + faction at what this
  -- character was using, so existing setups carry over with no first-time popup.
  [2] = function(saved)
    MigrateOldSettings(saved)
    if saved.assign then
      MigrateToDefaultProfile(saved)
    end -- pre-1.4 data (sets assign to nil)

    saved.assign = {}
    local name = saved.charProfile and saved.charProfile[Core.CharacterKey()] or LEGACY_PROFILE
    if saved.profiles[name] then
      saved.assign[Core.RealmFaction()] = name
    end

    saved.charProfile = nil
  end,
  -- v1.8.2: the carried-over "Default" takes this realm + faction's name, so it matches
  -- the auto-naming. Only when nothing else uses "Default" and the realm's own profile is unused.
  [3] = function(saved)
    local realmsOnDefault = {} -- the realm + factions pointed at "Default"
    for realmFaction, name in pairs(saved.assign) do
      if name == LEGACY_PROFILE then
        realmsOnDefault[#realmsOnDefault + 1] = realmFaction
      end
    end

    local home = realmsOnDefault[1]
    local ownProfile = home and saved.profiles[home]
    if
      #realmsOnDefault == 1
      and saved.profiles[LEGACY_PROFILE]
      and not (ownProfile and IsSetUp(FillProfile(ownProfile)))
    then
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
        if oldAlt ~= "" and not hasAlt then
          profile.alts[kind.key] = oldAlt
        end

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
    if not panel then
      return
    end

    local columns = type(panel.collapsed) == "table" and panel.collapsed or {} -- { ah, de, ignored }
    local ignoredCollapsed = columns.ignored
    if ignoredCollapsed == nil then
      ignoredCollapsed = true
    end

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
      if type(global.minimap) == "table" then
        suiteGlobal.minimap = global.minimap
      end

      if global.panel and type(global.panel.opacity) == "number" then
        suiteGlobal.opacity = global.panel.opacity
      end
    end

    global.minimap = nil
    if global.panel then
      global.panel.opacity = nil
    end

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
    if (startedAt or 0) ~= 0 then
      return
    end

    saved.global = saved.global or {}
    if type(saved.global.panel) ~= "table" then
      saved.global.panel = {}
    end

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
          if type(row) == "table" and (named or not preset) then
            kept[#kept + 1] = row
          end
        end

        local last = kept[#kept]
        if not (last and (last.name or "") == "" and #(last.picks or {}) == 0) then
          kept[#kept + 1] = { name = "", picks = {} }
        end

        profile.targets = kept
      end
    end
  end,
  -- 11: the lines' picks alone decide what mails. Do Not Mail groups, Skip ungrouped and the vendor hold
  -- retire: their saved values go from every profile, with no chat line about it.
  -- global.clearedTargets (the old setup rerun's copy of the mail names) has had no writer or reader since the
  -- setup steps went, and goes too.
  [11] = function(saved)
    if type(saved.global) == "table" then
      saved.global.clearedTargets = nil
    end

    for _, profile in pairs(saved.profiles or {}) do
      if type(profile) == "table" then
        if type(profile.flags) == "table" and profile.flags.vendor == "" then
          profile.flags.vendor = nil
        end

        profile.dnmGroups, profile.skipUngrouped = nil, nil
      end
    end
  end,
  -- 12: a line picks groups only. Each RT flag pick becomes the pick of its Suggest group, saved by the group's job
  -- (Auction to Suggest > AH: { flag = "ah" } to { role = "ah" }), which takes the same items, so nothing that mails
  -- changes. Where a line higher up already has it (a group sits on one line only), or the same line has it twice,
  -- the lower one goes; the line keeps its character and its other picks. (Pure: no TSM names are read, so it also
  -- runs before RoboTools' groups are built.)
  [12] = function(saved)
    for _, profile in pairs(saved.profiles or {}) do
      if type(profile) == "table" and type(profile.targets) == "table" then
        local taken = {} -- (the Suggest groups a line above already picks)
        for _, row in ipairs(profile.targets) do
          if type(row) == "table" and type(row.picks) == "table" then
            local picks = {}
            for _, pick in ipairs(row.picks) do
              local role = type(pick) == "table" and (pick.flag or pick.role)
              if type(role) == "string" then
                if not taken[role] then
                  taken[role] = true
                  picks[#picks + 1] = { role = role }
                end
              elseif type(pick) == "table" then
                picks[#picks + 1] = pick
              end
            end

            row.picks = picks
          end
        end
      end
    end
  end,
  -- 13: the page's "Ask before mailing a character that isn't yours" box retires: RT Mail always asks before
  -- mailing a character TSM doesn't know, so the saved "don't ask" goes.
  [13] = function(saved)
    if type(saved.global) == "table" then
      saved.global.trustAllRecipients = nil
    end
  end,
  -- 14: no profile to pick any more, every realm + faction has its own lines. One that used a profile with another
  -- name (the Suite kept which, an older build this module) gets a copy of that one, so what mails stays the same. What
  -- no realm + faction uses after that is set aside in oldProfiles, as it was. The Suite's list and picks go here, not
  -- in a step of the Suite's: it upgrades first, and they have to be there until this went through.
  [14] = function(saved)
    local suite = Core.root and Core.root.modules.Suite
    if type(suite) ~= "table" then
      suite = {}
    end

    local picks = type(suite.assign) == "table" and suite.assign or {} -- (realm + faction -> the profile it used)
    for realmFaction, name in pairs(type(saved.assign) == "table" and saved.assign or {}) do
      if picks[realmFaction] == nil then
        picks[realmFaction] = name
      end
    end

    local listed = type(suite.profiles) == "table" and suite.profiles or {}
    local old, own, used, aside = saved.profiles or {}, {}, {}, {}
    for realmFaction, name in pairs(picks) do
      if type(old[name]) == "table" then
        own[realmFaction], used[name] = Core.Copy(old[name]), true
      elseif listed[name] ~= nil then
        own[realmFaction] = {} -- (it used one RT Mail had nothing for: no lines, not the ones it had before)
      end
    end

    for name, profile in pairs(old) do
      local faction = type(name) == "string" and name:match("^(%a+) %- .")
      local isRealms = faction == "Horde"
        or faction == "Alliance"
        or faction == "Neutral"
        or name == Core.RealmFaction()
      if isRealms and own[name] == nil then
        own[name] = profile
      elseif not used[name] then
        aside[name] = profile
      end
    end

    saved.profiles, saved.assign = own, nil
    if next(aside) ~= nil then
      saved.oldProfiles = aside
    end

    if suite.assign ~= nil then
      suite.assign, suite.profiles = nil, {}
    end -- (a Reset runs these steps too, on nothing)
  end,
}

-- The mail lines that hold something, or nil for none: the blank one at the end comes and goes by itself
-- (M.NormalizeTargets), so it is no change of the player's
local function FilledLines(rows)
  local filled = {}
  for _, row in ipairs(type(rows) == "table" and rows or {}) do
    if not Core.MailTargets.IsBlank(row) then
      filled[#filled + 1] = row
    end
  end

  return #filled > 0 and filled or nil
end

-- ...and what is saved of them again: with the blank line at the end
local function WithBlankLine(filled)
  local rows = Core.Copy(filled)
  rows[#rows + 1] = DefaultTargets()[1]
  return rows
end

-- Whether mail lines from a linked account can be ones: what each part is, not whether the character or group exists
-- here
local MAX_NAME, MAX_GROUP = 100, 1000 -- characters in a character's name or a line's key, and in a group's path
local function AreMailLines(rows)
  local IsText = Core.AccountSync.IsText
  if type(rows) ~= "table" or #rows == 0 then
    return false
  end

  for index in pairs(rows) do
    if type(index) ~= "number" or index < 1 or index > #rows then
      return false
    end
  end

  for _, row in ipairs(rows) do
    if
      type(row) ~= "table"
      or (row.name ~= nil and not IsText(row.name, MAX_NAME))
      or (row.key ~= nil and not IsText(row.key, MAX_NAME))
      or (row.picks ~= nil and type(row.picks) ~= "table")
    then
      return false
    end

    for _, pick in pairs(row.picks or {}) do
      if
        type(pick) ~= "table"
        or (pick.group ~= nil and not IsText(pick.group, MAX_GROUP))
        or (pick.role ~= nil and not IsText(pick.role, MAX_NAME))
      then
        return false
      end
    end
  end

  return true
end

local M = Core:NewModule("RTMail", {
  title = "RT Mail",
  order = 4, -- (every module list: after RT Tooltip)
  description = "RT Mail allows you to quickly mail groups of items to any character.",
  schema = 14,
  migrations = migrations,
  defaults = {
    global = { panel = { collapsed = true, tab = "ah" }, showJunk = false },
    profile = DEFAULT_PROFILE,
  },
  -- (its page's Reset button says this in its ask: the lines are per realm + faction, and all of them reset)
  resetNote = "That clears who gets your mail, on every realm.",
  -- What the player's linked accounts share (Core/Engine/AccountSync.lua)
  crosses = { { "profiles.*.targets", check = AreMailLines, counts = FilledLines, saves = WithBlankLine } },
})
ns.RTMail = M

M.MAX_ATTACH = ATTACHMENTS_MAX_SEND or 12
M.KINDS = KINDS
M.NOBODY = NOBODY
M.IsSetUp = IsSetUp

--- Getters + setters (the realm + faction you're on)

-- The mail targets live in the Core (Core.MailTargets); the rows are saved in this module's profile
Core.MailTargets.UseStore(function()
  return M.db and M.db.profile and M.db.profile.targets
end)

--- A row's key for good: "t3", "t4"... the next free one
local function NextRowKey(rows)
  local highest = 2
  for _, row in ipairs(rows) do
    local number = type(row.key) == "string" and tonumber(row.key:match("^t(%d+)$"))
    if number and number > highest then
      highest = number
    end
  end

  return "t" .. (highest + 1)
end

--- Keeps one blank row at the end, none elsewhere, and gives every filled row its key. Returns the rows.
function M.NormalizeTargets()
  local rows = Core.MailTargets.Normalize()
  for _, row in ipairs(rows) do
    if (row.key == nil or row.key == "") and not Core.MailTargets.IsBlank(row) then
      row.key = NextRowKey(rows)
    end
  end

  return rows
end

--- The row a kind is for (kinds carry their row's key)
function M.RowOf(kind)
  for _, row in ipairs(Core.MailTargets.Rows()) do
    if row.key == kind.key then
      return row
    end
  end
end

function M.GetAlt(kind)
  local row = M.RowOf(kind)
  local alt = row and row.name
  if alt and alt ~= "" then
    return alt
  end
end

function M.SetAlt(kind, name)
  name = strtrim(name or "")
  local row = M.RowOf(kind)
  if not row then
    -- (the tests' way in: a 2.x row comes back with the Suggest group of the flag its key named, as 2.x had its flag)
    local rows = Core.MailTargets.Rows()
    row = { key = kind.key, name = "", picks = Core.Flags.Has(kind.key) and { { role = kind.key } } or {} }
    table.insert(rows, math.max(#rows, 1), row)
  end

  row.name = name
  M.NormalizeTargets()
end

--- Whether TSM is loaded (so the mailbox should be TSM's mail window, or Blizzard's with TSM's switch button)
function M.TSMLoaded()
  return TSM.HasSavedData()
end

--- Whether TSM says its mail window is up (the panel then looks for that window to dock on)
function M.TSMMailOpen()
  return TSM.IsUIVisible("MAILING") and true or false
end

-- The characters a mail can go to, for the pick lists (the page's and the setup panel's): yours on this realm +
-- faction that TSM knows, a-z, never the one you're on (a mail can't go to yourself). Typing any name still works.
---@return string[]
function M.TargetChoices()
  local current = Core.PlayerFullName():lower()
  local names = {}
  for _, name in ipairs(TSM.CharacterNames(Core.RealmFaction())) do
    if name:lower() ~= current then
      names[#names + 1] = name
    end
  end

  return names
end

-- (The mail lines' helpers for the page: Lines.lua)

-- Whether a character is one of yours: on an account linked in RoboTools, or on this realm + faction by TSM's list
-- (this account's characters and accounts linked with its Account Syncing). true / false, or nil when TSM can't say.
function M.IsOwnCharacter(name)
  local character = strtrim(strtrim(name or ""):match("^[^%-]+") or "") -- (a "Name-Realm" typed in counts as Name)
  if character:lower() == Core.PlayerFullName():lower() then
    return true
  end -- (the one you're on is yours)

  if Core.AccountSync.IsOnLinkedAccount(character) then
    return true
  end

  local myCharacters = TSM.Characters(Core.RealmFaction())
  if not myCharacters then
    return nil
  end

  return myCharacters[character:lower()] ~= nil
end

-- Whether to ask before mailing this kind's alt: it isn't one of yours (M.IsOwnCharacter). Always asked: the
-- page's "Ask before mailing" box went (schema 13 takes its saved value out)
function M.ShouldConfirmRecipient(kind)
  local alt = M.GetAlt(kind)
  return alt ~= nil and M.IsOwnCharacter(alt) == false
end

--- Mailbox side panel settings, the same on every realm
function M.Panel()
  return M.db.global.panel
end

-- TSM's groups: { { path, label, mailsNothing }, ... } in name order (the page's picks list asks, so its UI file never
-- calls TSM). mailsNothing = one of RoboTools' groups no item sits in and no pick stands for (Other, Junk, Full
-- Inventory): the list leaves it out. The Suggest groups are picked by their job, so they mail.
function M.GroupChoices()
  local paths = TSM.GroupPaths()
  table.sort(paths)
  local choices = {}
  for _, path in ipairs(paths) do
    choices[#choices + 1] = {
      path = path,
      label = TSM.FormatGroup(path),
      mailsNothing = Core.DNSGroup.IsBlank(path) and not Core.MailTargets.PickOfGroup(path).role,
    }
  end

  return choices
end

-- A kind is what the scan, the tabs and Send work on: one per row, named for its character (label: the Send button
-- and the mail's subject). heldBoEOnly: a row that picks only Suggest > Disenchant lists only Bind on Equip items in
-- its Do Not Send (a disenchanter only ever disenchants BoE gear, so anything else held back is noise there).
local function KindOf(row)
  local onlyDisenchant = #(row.picks or {}) > 0
  for _, pick in ipairs(row.picks or {}) do
    if Core.MailTargets.PickMove(pick) ~= Core.Flags.MOVE.disenchant then
      onlyDisenchant = false
    end
  end

  return { key = row.key, label = row.name or "", heldBoEOnly = onlyDisenchant }
end

--- Every row's kind, top to bottom (the blank row at the end has no key yet, so it isn't one)
function M.Kinds()
  local kinds = {}
  for _, row in ipairs(Core.MailTargets.Rows()) do
    if type(row.key) == "string" and row.key ~= "" then
      kinds[#kinds + 1] = KindOf(row)
    end
  end

  return kinds
end

--- A tab's text: the character ("Bankalt"); "Nobody set" for the tab shown while nobody gets mail
function M.TabLabel(kind)
  local row = M.RowOf(kind)
  if row and row.name ~= "" then
    return Core.MailTargets.TabLabel(row)
  end
  return "Nobody set"
end

-- The kinds that get a tab at the mailbox: the ones with someone set. With nobody set, one tab (M.NOBODY) whose button
-- opens the page: nothing asks the player to set anyone.
function M.ShownKinds()
  local shown = {}
  for _, kind in ipairs(M.Kinds()) do
    if M.GetAlt(kind) then
      shown[#shown + 1] = kind
    end
  end

  if #shown == 0 then
    return { NOBODY }
  end

  return shown
end

--- The kind for the open tab: the last one used, while it's shown, else the first shown one
function M.OpenKind()
  local key, shown = M.db.global.panel.tab, M.ShownKinds()
  for _, kind in ipairs(shown) do
    if kind.key == key then
      return kind
    end
  end

  return shown[1]
end

--- Start up

-- Its page (Options.lua) and the mailbox side panel (Panel.lua). Nothing opens at login: with nobody set on a realm +
-- faction, the mailbox window's one tab has a button to the page, so players who never mail aren't interrupted.
function M:OnEnable()
  M.CreateOptions()
  M.EnablePanel()
end
