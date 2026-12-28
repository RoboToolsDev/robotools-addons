--[[
  RT Mail: one click at the mailbox sends one mail of bag items to the right character. TSM has the prices, the core's
  Suggest says what an item is, and the mail lines (Core.MailTargets) which character gets it.
  This file has the settings and the mail lines, and makes no frames.
]]

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

-- The keys of the two lines a profile used to start with. Only a migration and the tests use them
local KINDS = {
  { key = "ah" },
  { key = "de" },
}

-- The mailbox's one tab while nobody gets mail: it has nothing to send, and its button opens the page
local NOBODY = { key = "nobody", label = "", nobody = true }

local LEGACY_PROFILE = "Default" -- the shared profile of 1.4 to 1.6, for the migrations
local OLD_OPACITY = 0.75 -- a migration's panel background (frozen: a migration never changes)

--[[
  Make the mail lines a new profile starts with: one blank row, so nobody has to pick who gets mail.
  A row keeps its key for good ("t3", "t4"..., and "ah" and "de" from older versions), so its tab and what + moved there
  stay with it.
]]
local function DefaultTargets()
  return {
    { name = "", picks = {} },
  }
end

local DEFAULT_PROFILE = { alts = {}, flags = {}, targets = DefaultTargets() }

local function FillProfile(profile)
  return Core.Fill(profile, DEFAULT_PROFILE)
end

--- Check whether a profile is set up: at least one line has a character
local function IsSetUp(profile)
  for _, row in ipairs(profile.targets or {}) do
    if type(row.name) == "string" and row.name ~= "" then
      return true
    end
  end

  return false
end

--[[
  Saved settings, through M.db
  profiles["Horde - Roleplay PvP"].targets: that realm and faction's mail lines, { { key, name, picks }, ... }
    A pick is { group = "Sell`Mats" }, or { role = "ah" } for one of the Suggest's groups, saved by its job.
  global.panel.collapsed: true while the whole panel is shut
  global.panel.tab: the last tab used, by its row's key
  global.panel.split: the Grouped Items box's share of the room the two boxes share, 0 to 1, or nil for half
  global.showJunk: true when grey items show at the mailbox and follow the lines like any other. Off by default
  oldProfiles[name]: profiles no realm used when every realm got its own lines. Kept so nothing a player made is lost,
    and nothing reads them
  A profile's flags and alts are the older shape. Only migrations read them, and they need the empty ones a new profile
  gets (DEFAULT_PROFILE).
]]

--- The migrations, which take this module's saved settings as stored (RoboTools_TSMSuiteDB.modules.RTMail)

--- Fill in profiles from 1.1 and 1.2, which were { ah, de }, with the flags and skipped groups, then account-wide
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

--[[
  Name the profile this character had in 1.1 to 1.3 "Default", so the characters set in it carry over.
  Profiles were named "<realm> - <faction>" then, with a blank realm in 1.3.0.
]]
local function MigrateToDefaultProfile(saved)
  if saved.assign == nil then
    return
  end

  if not saved.profiles[LEGACY_PROFILE] then
    local faction = UnitFactionGroup("player") or "?"
    -- The names this character's profile may have, likeliest first
    local candidates = {}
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

    -- Else any profile with a character set
    if not source then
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

  -- The profiles with a blank realm (" - Horde") go
  for name in pairs(saved.profiles) do
    if name:match("^ %- ") then
      saved.profiles[name] = nil
    end
  end

  saved.assign = nil
end

local migrations = {
  --[[
    Profiles go by realm and faction, no longer by character. The realm and faction you're on get the profile this
    character was using, so a setup carries over.
  ]]
  [2] = function(saved)
    MigrateOldSettings(saved)

    -- Settings from before 1.4 still have assign, and this clears it
    if saved.assign then
      MigrateToDefaultProfile(saved)
    end

    saved.assign = {}
    local name = saved.charProfile and saved.charProfile[Core.CharacterKey()] or LEGACY_PROFILE
    if saved.profiles[name] then
      saved.assign[Core.RealmFaction()] = name
    end

    saved.charProfile = nil
  end,
  --[[
    A carried over "Default" takes its realm and faction's name. Only when no other one uses it, and the realm's own
    profile isn't set up.
  ]]
  [3] = function(saved)
    -- The realms and factions that use "Default"
    local realmsOnDefault = {}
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
  -- The mailbox panel gets account-wide settings: collapsed columns and its opacity
  [4] = function(saved)
    saved.panel = Core.Fill(saved.panel or {}, { collapsed = {}, opacity = OLD_OPACITY })
  end,
  --[[
    Account-wide settings live under global. The AH and the DE character 1.0 kept for everyone go in this realm and
    faction's profile, where it has none.
  ]]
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
  --[[
    Three columns became one window with tabs. It starts shut only if every column was, and Ignored Items counts as shut
    when it was never touched, its default then.
  ]]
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
  --[[
    The minimap button and the panel's background are the Suite's settings now. The old addon's are handed over, which
    works since the Suite's own settings load first.
  ]]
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
  --[[
    The mail lines are rows. Each profile's Banker and Disenchanter become the first two, with their flags picked, and a
    blank row follows. alts stays as it was.
  ]]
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
  --[[
    The panel starts shut on a new install. The older migrations leave a new install's panel open, so the default alone
    never reached it. Anyone who had RT Mail keeps theirs.
  ]]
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
  --[[
    The two rows every profile started with ("ah" and "de") go where nobody put a character on them, whatever they pick,
    since they sent nothing. A row with a character keeps everything, and so does one the player added.
    Each profile ends with one blank row.
  ]]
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
  --[[
    Only the lines' picks decide what mails now, so Do Not Mail groups, Skip ungrouped and the vendor hold go.
    clearedTargets, an old setup's copy of the mail names, goes too.
  ]]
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
  --[[
    A line picks groups only now, so a flag pick becomes its Suggest group, saved by the group's job. That takes the
    same items, so nothing that mails changes.
    A Suggest group sits on one line only: where a line higher up has it, or the same line has it twice, the later one
    goes. Picks of the player's own groups stay as they are.
    No TSM names are read, so this works before RoboTools' groups are built.
  ]]
  [12] = function(saved)
    for _, profile in pairs(saved.profiles or {}) do
      if type(profile) == "table" and type(profile.targets) == "table" then
        local taken = {} -- the Suggest groups already picked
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
  -- Asking before mailing a character that isn't yours can't be turned off any more, so the saved "don't ask" goes
  [13] = function(saved)
    if type(saved.global) == "table" then
      saved.global.trustAllRecipients = nil
    end
  end,
  --[[
    Every realm and faction has its own lines, with no profile to pick. One that used a profile by another name (the
    Suite kept which, and in an older build this module) gets a copy of it, so what mails stays the same. Profiles
    nobody used are set aside in oldProfiles.
    The Suite's list and picks are cleared here and not in a migration of its own: the Suite's run first, and this needs
    them.
  ]]
  [14] = function(saved)
    local suite = Core.root and Core.root.modules.Suite
    if type(suite) ~= "table" then
      suite = {}
    end

    -- [realm and faction] = the profile it used
    local picks = type(suite.assign) == "table" and suite.assign or {}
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
        own[realmFaction] = {} -- it used one RT Mail had nothing for, so no lines, not even its older ones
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

    -- A Reset runs the migrations too, on nothing, and then the Suite's list isn't touched
    if suite.assign ~= nil then
      suite.assign, suite.profiles = nil, {}
    end
  end,
}

--- List the mail lines that hold something, or nil for none. The blank one at the end is no change of the player's
local function FilledLines(rows)
  local filled = {}
  for _, row in ipairs(type(rows) == "table" and rows or {}) do
    if not Core.MailTargets.IsBlank(row) then
      filled[#filled + 1] = row
    end
  end

  return #filled > 0 and filled or nil
end

--- Turn that list back into what's saved: a copy, with the blank line at the end
local function WithBlankLine(filled)
  local rows = Core.Copy(filled)
  rows[#rows + 1] = DefaultTargets()[1]
  return rows
end

local MAX_NAME, MAX_GROUP = 100, 1000 -- characters in a name, a line's key or a pick's job, and in a group's path

--- Check whether mail lines from a linked account have the right shape, not whether their characters or groups exist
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
  order = 4, -- its place in every module list
  -- Shown on its page, in the setup and in its tips
  description = "RT Mail allows you to quickly mail groups of items to any character.",
  schema = 14,
  migrations = migrations,
  defaults = {
    global = { panel = { collapsed = true, tab = "ah" }, showJunk = false },
    profile = DEFAULT_PROFILE,
  },
  -- The page's Reset button says this when it asks. A Reset clears every realm's lines
  resetNote = "That clears who gets your mail, on every realm.",
  -- What linked accounts share (Core/Engine/AccountSync.lua)
  crosses = { { "profiles.*.targets", check = AreMailLines, counts = FilledLines, saves = WithBlankLine } },
})
ns.RTMail = M

M.MAX_ATTACH = ATTACHMENTS_MAX_SEND or 12
M.KINDS = KINDS
M.NOBODY = NOBODY
M.IsSetUp = IsSetUp

--- The mail lines of the realm and faction you're on

-- The core reads the lines for every window (Core.MailTargets), and they're saved in this module's profile
Core.MailTargets.UseStore(function()
  return M.db and M.db.profile and M.db.profile.targets
end)

--- Get the next free row key: "t3", "t4"...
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

--- Keep one blank row at the end and none elsewhere, and give every filled row its key. Returns the rows
function M.NormalizeTargets()
  local rows = Core.MailTargets.Normalize()
  for _, row in ipairs(rows) do
    if (row.key == nil or row.key == "") and not Core.MailTargets.IsBlank(row) then
      row.key = NextRowKey(rows)
    end
  end

  return rows
end

--- Get the row a kind is for, or nil
function M.RowOf(kind)
  for _, row in ipairs(Core.MailTargets.Rows()) do
    if row.key == kind.key then
      return row
    end
  end
end

--- Get the character a kind's mail goes to, or nil
function M.GetAlt(kind)
  local row = M.RowOf(kind)
  local alt = row and row.name
  if alt and alt ~= "" then
    return alt
  end
end

--- Set the character a kind's mail goes to. Only the tests use this
function M.SetAlt(kind, name)
  name = strtrim(name or "")
  local row = M.RowOf(kind)
  if not row then
    -- The row is gone, so it comes back, picking the Suggest group its key names
    local rows = Core.MailTargets.Rows()
    row = { key = kind.key, name = "", picks = Core.Flags.Has(kind.key) and { { role = kind.key } } or {} }
    table.insert(rows, math.max(#rows, 1), row)
  end

  row.name = name
  M.NormalizeTargets()
end

--- Check whether TSM is loaded
function M.TSMLoaded()
  return TSM.HasSavedData()
end

--- Check whether TSM says its mail window is up
function M.TSMMailOpen()
  return TSM.IsUIVisible("MAILING") and true or false
end

--[[
  List the characters the pick lists offer, from A to Z: yours on this realm and faction that TSM knows, but not the one
  you're on, since a mail can't go to yourself. Any other name can still be typed.
]]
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

--[[
  Check whether a character is one of yours: on a linked account, or on this realm and faction in TSM's list, which has
  the accounts linked in TSM too. Returns nil when TSM can't say.
]]
function M.IsOwnCharacter(name)
  -- "Name-Realm" counts as the name
  local character = strtrim(strtrim(name or ""):match("^[^%-]+") or "")

  -- The one you're on
  if character:lower() == Core.PlayerFullName():lower() then
    return true
  end

  if Core.AccountSync.IsOnLinkedAccount(character) then
    return true
  end

  local myCharacters = TSM.Characters(Core.RealmFaction())
  if not myCharacters then
    return nil
  end

  return myCharacters[character:lower()] ~= nil
end

--- Check whether to ask before mailing this kind's character: it isn't one of yours. When TSM can't say, it's no
function M.ShouldConfirmRecipient(kind)
  local alt = M.GetAlt(kind)
  return alt ~= nil and M.IsOwnCharacter(alt) == false
end

--- Get the mailbox panel's settings, the same on every realm
function M.Panel()
  return M.db.global.panel
end

--[[
  List TSM's groups by name: { { path, label, mailsNothing }, ... }
  mailsNothing: it's a group of RoboTools' that no item sits in and no pick stands for (Other, Junk, Full Inventory), so
  the picks list leaves it out. The Suggest's groups are picked by their job, so they mail.
]]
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

--[[
  Make a row's kind, what the scan, the tabs and Send work on: { key, label, heldBoEOnly }. label is its character.
  heldBoEOnly: the row picks only the Suggest's Disenchant group, so its tab lists only Bind on Equip items as held
  back.
  A disenchanter only takes those, and anything else there is noise.
]]
local function KindOf(row)
  local onlyDisenchant = #(row.picks or {}) > 0
  for _, pick in ipairs(row.picks or {}) do
    if Core.MailTargets.PickMove(pick) ~= Core.Flags.MOVE.disenchant then
      onlyDisenchant = false
    end
  end

  return { key = row.key, label = row.name or "", heldBoEOnly = onlyDisenchant }
end

--- List every row's kind, top to bottom. The blank row at the end has no key, so it isn't one
function M.Kinds()
  local kinds = {}
  for _, row in ipairs(Core.MailTargets.Rows()) do
    if type(row.key) == "string" and row.key ~= "" then
      kinds[#kinds + 1] = KindOf(row)
    end
  end

  return kinds
end

--- Get a tab's text: its character, or "Nobody set"
function M.TabLabel(kind)
  local row = M.RowOf(kind)
  if row and row.name ~= "" then
    return Core.MailTargets.TabLabel(row)
  end
  return "Nobody set"
end

--- List the kinds with a tab at the mailbox: the ones with a character, or only M.NOBODY when there are none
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

--- Get the open tab's kind: the last one used while it still shows, else the first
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

--- Build the settings page and listen for the mailbox. Nothing opens at login, so players who never mail see nothing
function M:OnEnable()
  M.CreateOptions()
  M.EnablePanel()
end
