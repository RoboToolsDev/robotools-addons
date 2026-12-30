--[[
  RT Mail: one click at the mailbox sends one mail of bag items to the right character. This file has the settings and
  the mail lines, and makes no frames.
]]

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

-- The keys of the two lines a profile used to start with. Only a migration and the tests use them
local KINDS = {
  { key = "ah" },
  { key = "de" },
}

-- The mailbox's one tab while nobody gets mail
local NOBODY = { key = "nobody", label = "", isNobody = true }

local LEGACY_PROFILE = "Default" -- the shared profile of 1.4 to 1.6, for the migrations
local OLD_OPACITY = 0.75 -- a migration's panel background (frozen: a migration never changes)
local MAX_NAME, MAX_GROUP = 100, 1000 -- bytes, the longest a linked account may send

--- Make the mail lines a new profile starts with
local function CreateDefaultTargets()
  return {
    { name = "", picks = {} },
  }
end

local DEFAULT_PROFILE = { alts = {}, flags = {}, targets = CreateDefaultTargets() }

local function FillProfile(profile)
  return Core.Fill(profile, DEFAULT_PROFILE)
end

--- Check whether at least one line has a character
local function IsSetUp(profile)
  for _, line in ipairs(profile.targets or {}) do
    if type(line.name) == "string" and line.name ~= "" then
      return true
    end
  end

  return false
end

--[[
  Saved settings
  profiles["Horde - Roleplay PvP"].targets: that realm and faction's mail lines, { { key, name, picks }, ... }
  A pick is { group = "Sell`Mats" }, or { role = "ah" } for one of the Suggest's groups, saved by its job
  global.panel.collapsed: true while the whole panel is shut
  global.panel.tab: the last tab used, by its line's key
  global.panel.split: the Grouped Items box's share of the room, 0 to 1, or nil for half
  global.showJunk: true when grey items show at the mailbox
  oldProfiles[name]: profiles no realm used, kept so nothing a player made is lost
  A profile's flags and alts are the older shape. Only migrations read them, and [5] needs the empty alts
]]

--- The migrations, which take this module's saved settings as stored

--- Fill in profiles from 1.1 and 1.2, which were { ah, de }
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

--- Find the name of the profile this character most likely used in 1.1 to 1.3
local function FindCharacterProfileName(saved)
  local faction = UnitFactionGroup("player") or "?"
  -- The names this character's profile may have, likeliest first
  local candidates = {}
  for _, realmFaction in ipairs({ Core.GetRealmName() .. " - " .. faction, " - " .. faction }) do
    if saved.assign[realmFaction] then
      candidates[#candidates + 1] = saved.assign[realmFaction]
    end

    candidates[#candidates + 1] = realmFaction
  end

  for _, name in ipairs(candidates) do
    if saved.profiles[name] then
      return name
    end
  end

  -- Else any profile with a character set
  for name, profile in pairs(saved.profiles) do
    if profile.alts and (profile.alts.ah or profile.alts.de) then
      return name
    end
  end
end

--- Name the profile this character had in 1.1 to 1.3 "Default". In 1.3.0 its realm was blank
local function MigrateToDefaultProfile(saved)
  if saved.assign == nil then
    return
  end

  if not saved.profiles[LEGACY_PROFILE] then
    local oldName = FindCharacterProfileName(saved)
    if oldName then
      saved.profiles[LEGACY_PROFILE], saved.profiles[oldName] = saved.profiles[oldName], nil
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

--- Check whether schema 10 keeps a line: all but the two starting lines nobody put a character on
local function IsKeptLine(line)
  if type(line) ~= "table" then
    return false
  end

  local isPreset = line.key == "ah" or line.key == "de"
  local isNamed = type(line.name) == "string" and strtrim(line.name) ~= ""
  return isNamed or not isPreset
end

--- List the lines schema 10 keeps, with one blank line at the end
local function ListKeptLines(lines)
  local keptLines = {}
  for _, line in ipairs(lines) do
    if IsKeptLine(line) then
      keptLines[#keptLines + 1] = line
    end
  end

  local last = keptLines[#keptLines]
  if not (last and (last.name or "") == "" and #(last.picks or {}) == 0) then
    keptLines[#keptLines + 1] = { name = "", picks = {} }
  end

  return keptLines
end

--- Turn a line's flag picks into Suggest group picks. takenRoles: the Suggest groups already picked
local function ConvertPicks(oldPicks, takenRoles)
  local picks = {}
  for _, pick in ipairs(oldPicks) do
    local role = type(pick) == "table" and (pick.flag or pick.role)
    if type(role) == "string" then
      if not takenRoles[role] then
        takenRoles[role] = true
        picks[#picks + 1] = { role = role }
      end
    elseif type(pick) == "table" then
      picks[#picks + 1] = pick
    end
  end

  return picks
end

--- Convert the picks of every line in a profile, so only the first line with a Suggest group keeps it
local function ConvertProfilePicks(profile)
  local takenRoles = {}
  for _, line in ipairs(profile.targets) do
    if type(line) == "table" and type(line.picks) == "table" then
      line.picks = ConvertPicks(line.picks, takenRoles)
    end
  end
end

--[[
  Add RT Mail's own list of which profile each realm and faction used to the Suite's saved list, where the Suite's
  wins. [14] clears that list after
]]
local function MergeAssignments(suite, saved)
  -- [realm and faction] = the profile it used
  local namesByRealm = type(suite.assign) == "table" and suite.assign or {}
  for realmFaction, name in pairs(type(saved.assign) == "table" and saved.assign or {}) do
    if namesByRealm[realmFaction] == nil then
      namesByRealm[realmFaction] = name
    end
  end

  return namesByRealm
end

--- Check whether a profile is named for a realm and faction
local function IsRealmFactionName(name)
  local faction = type(name) == "string" and name:match("^(%a+) %- .")
  return faction == "Horde" or faction == "Alliance" or faction == "Neutral" or name == Core.GetRealmFaction()
end

local migrations = {
  -- Profiles go by realm and faction, no longer by character
  [2] = function(saved)
    MigrateOldSettings(saved)

    -- Settings from before 1.4 still have assign, and this clears it
    if saved.assign then
      MigrateToDefaultProfile(saved)
    end

    saved.assign = {}
    local name = saved.charProfile and saved.charProfile[Core.GetOwnCharacterName()] or LEGACY_PROFILE
    if saved.profiles[name] then
      saved.assign[Core.GetRealmFaction()] = name
    end

    saved.charProfile = nil
  end,
  -- "Default" takes its realm and faction's name, if only that one uses it and its own profile isn't set up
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
  -- The mailbox panel gets account-wide settings
  [4] = function(saved)
    saved.panel = Core.Fill(saved.panel or {}, { collapsed = {}, opacity = OLD_OPACITY })
  end,
  -- Account-wide settings live under global. 1.0's characters go in this realm's profile where it has none
  [5] = function(saved)
    local home = Core.GetRealmFaction()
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
  -- Three columns became one window with tabs. It starts shut only if every column was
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
  -- The old addon's minimap button and opacity go to the Suite's settings, which must have loaded first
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
  -- There are mail lines now. Each profile's Banker and Disenchanter become the first two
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
  -- The panel starts shut on a new install, where the older migrations left it open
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
  -- The two lines every profile started with go where nobody put a character on them, since they sent nothing
  [10] = function(saved)
    for _, profile in pairs(saved.profiles or {}) do
      if type(profile) == "table" and type(profile.targets) == "table" then
        profile.targets = ListKeptLines(profile.targets)
      end
    end
  end,
  -- Only the lines' picks decide what mails now, so the older rules go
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
  -- A flag pick becomes its Suggest group. No TSM names are read, so this works before RoboTools' groups are built
  [12] = function(saved)
    for _, profile in pairs(saved.profiles or {}) do
      if type(profile) == "table" and type(profile.targets) == "table" then
        ConvertProfilePicks(profile)
      end
    end
  end,
  -- Asking before mailing a character that isn't yours can't be turned off any more
  [13] = function(saved)
    if type(saved.global) == "table" then
      saved.global.trustAllRecipients = nil
    end
  end,
  -- Every realm and faction has its own lines. The Suite's old list is cleared here, since its own migrations run first
  [14] = function(saved)
    local suite = Core.root and Core.root.modules.Suite
    if type(suite) ~= "table" then
      suite = {}
    end

    local namesByRealm = MergeAssignments(suite, saved)
    local suiteProfiles = type(suite.profiles) == "table" and suite.profiles or {}
    local oldProfiles, ownProfiles, usedNames, setAsideProfiles = saved.profiles or {}, {}, {}, {}

    for realmFaction, name in pairs(namesByRealm) do
      if type(oldProfiles[name]) == "table" then
        ownProfiles[realmFaction], usedNames[name] = Core.Copy(oldProfiles[name]), true
      elseif suiteProfiles[name] ~= nil then
        ownProfiles[realmFaction] = {} -- it used one RT Mail had nothing for, so no lines
      end
    end

    for name, profile in pairs(oldProfiles) do
      if IsRealmFactionName(name) and ownProfiles[name] == nil then
        ownProfiles[name] = profile
      elseif not usedNames[name] then
        setAsideProfiles[name] = profile
      end
    end

    saved.profiles, saved.assign = ownProfiles, nil
    if next(setAsideProfiles) ~= nil then
      saved.oldProfiles = setAsideProfiles
    end

    -- A Reset runs the migrations too, on nothing, and then the Suite's list isn't touched
    if suite.assign ~= nil then
      suite.assign, suite.profiles = nil, {}
    end
  end,
}

--- List the mail lines that hold something, or nil for none
local function GetFilledLines(lines)
  local filledLines = {}
  for _, line in ipairs(type(lines) == "table" and lines or {}) do
    if not Core.MailTargets.IsBlank(line) then
      filledLines[#filledLines + 1] = line
    end
  end

  return #filledLines > 0 and filledLines or nil
end

--- Copy the filled lines with one blank line after them, which is what's saved
local function CopyWithBlankLine(filledLines)
  local lines = Core.Copy(filledLines)
  lines[#lines + 1] = CreateDefaultTargets()[1]
  return lines
end

--- Check whether a pick from a linked account has the right shape
local function IsMailPick(pick)
  local IsText = Core.AccountSync.IsText
  return type(pick) == "table"
    and (pick.group == nil or IsText(pick.group, MAX_GROUP))
    and (pick.role == nil or IsText(pick.role, MAX_NAME))
end

--- Check whether one mail line from a linked account has the right shape
local function IsMailLine(line)
  local IsText = Core.AccountSync.IsText
  if
    type(line) ~= "table"
    or (line.name ~= nil and not IsText(line.name, MAX_NAME))
    or (line.key ~= nil and not IsText(line.key, MAX_NAME))
    or (line.picks ~= nil and type(line.picks) ~= "table")
  then
    return false
  end

  for _, pick in pairs(line.picks or {}) do
    if not IsMailPick(pick) then
      return false
    end
  end

  return true
end

--- Check whether mail lines from a linked account have the right shape
local function AreMailLines(lines)
  if type(lines) ~= "table" or #lines == 0 then
    return false
  end

  for index in pairs(lines) do
    if type(index) ~= "number" or index < 1 or index > #lines then
      return false
    end
  end

  for _, line in ipairs(lines) do
    if not IsMailLine(line) then
      return false
    end
  end

  return true
end

local M = Core:NewModule("RTMail", {
  title = "RT Mail",
  order = 4, -- its place in every module list
  description = "RT Mail allows you to quickly mail groups of items to any character.",
  schema = 14,
  migrations = migrations,
  defaults = {
    global = { panel = { collapsed = true, tab = "ah" }, showJunk = false },
    profile = DEFAULT_PROFILE,
  },
  -- The page's Reset button says this when it asks
  resetNote = "That clears who gets your mail, on every realm.",
  -- What linked accounts share
  crosses = { { "profiles.*.targets", check = AreMailLines, counts = GetFilledLines, saves = CopyWithBlankLine } },
})
ns.RTMail = M

M.MAX_ATTACH = ATTACHMENTS_MAX_SEND or 12
M.KINDS = KINDS
M.NOBODY = NOBODY
M.IsSetUp = IsSetUp

--- The mail lines of the realm and faction you're on

-- The core reads the lines for every window (Core.MailTargets)
Core.MailTargets.UseStore(function()
  return M.db and M.db.profile and M.db.profile.targets
end)

--- Make a line's key from the server time. Using a removed line's key again would bring back what + moved to it
local function NewLineKey(lines)
  local newKey = GetServerTime()
  for _, line in ipairs(lines) do
    local number = type(line.key) == "string" and tonumber(line.key:match("^t(%d+)$"))
    if number and number >= newKey then
      newKey = number + 1
    end
  end

  return "t" .. newKey
end

--[[
  Keep one blank line at the end and none elsewhere, and give every filled line its key. A line keeps its key for good,
  so its tab and what + moved there stay
]]
function M.NormalizeTargets()
  local lines = Core.MailTargets.KeepOneBlankRow()
  for _, line in ipairs(lines) do
    if (line.key == nil or line.key == "") and not Core.MailTargets.IsBlank(line) then
      line.key = NewLineKey(lines)
    end
  end

  return lines
end

--- Find the line a kind is for
function M.FindKindLine(kind)
  for _, line in ipairs(Core.MailTargets.GetRows()) do
    if line.key == kind.key then
      return line
    end
  end
end

--- Get the character a kind's mail goes to
function M.GetAlt(kind)
  local line = M.FindKindLine(kind)
  local alt = line and line.name
  if alt and alt ~= "" then
    return alt
  end
end

--- Set the character a kind's mail goes to. Only the tests use this
function M.SetAlt(kind, name)
  name = strtrim(name or "")
  local line = M.FindKindLine(kind)
  if not line then
    -- The line is gone, so it comes back, picking the Suggest group its key names
    local lines = Core.MailTargets.GetRows()
    line = { key = kind.key, name = "", picks = Core.Flags.Has(kind.key) and { { role = kind.key } } or {} }
    table.insert(lines, math.max(#lines, 1), line)
  end

  line.name = name
  M.NormalizeTargets()
end

function M.IsTSMLoaded()
  return TSM.HasSavedData()
end

--- Check whether TSM says its mail window is up
function M.IsTSMMailOpen()
  return TSM.IsUIVisible("MAILING") and true or false
end

--- List the characters the pick lists offer: yours on this realm and faction, but not the one you're on
---@return string[]
function M.GetTargetChoices()
  local currentName = Core.GetPlayerFullName():lower()
  local names = {}
  for _, name in ipairs(TSM.GetCharacterNames(Core.GetRealmFaction())) do
    if name:lower() ~= currentName then
      names[#names + 1] = name
    end
  end

  return names
end

--- Check whether a character is one of yours, or nil when TSM can't say
function M.IsOwnCharacter(name)
  -- "Name-Realm" counts as the name
  local character = strtrim(strtrim(name or ""):match("^[^%-]+") or "")

  -- The one you're on
  if character:lower() == Core.GetPlayerFullName():lower() then
    return true
  end

  if Core.AccountSync.IsOnLinkedAccount(character) then
    return true
  end

  local myCharacters = TSM.GetCharacters(Core.GetRealmFaction())
  if not myCharacters then
    return nil
  end

  return myCharacters[character:lower()] ~= nil
end

--- Check whether to ask before mailing this kind's character: only when TSM says it isn't one of yours
function M.ShouldConfirmRecipient(kind)
  local alt = M.GetAlt(kind)
  return alt ~= nil and M.IsOwnCharacter(alt) == false
end

function M.GetPanelSettings()
  return M.db.global.panel
end

--- List TSM's groups by name. mailsNothing is true for a RoboTools group that holds no items itself and has no Suggest
function M.GetGroupChoices()
  local paths = TSM.GetGroupPaths()
  table.sort(paths)
  local choices = {}
  for _, path in ipairs(paths) do
    choices[#choices + 1] = {
      path = path,
      label = TSM.FormatGroup(path),
      mailsNothing = Core.DNSGroup.IsBlank(path) and not Core.MailTargets.BuildGroupPick(path).role,
    }
  end

  return choices
end

--- Make a line's kind, what the scan, the tabs and Send work on: { key, label, isHeldBoEOnly }
local function BuildKind(line)
  local isOnlyDisenchant = #(line.picks or {}) > 0
  for _, pick in ipairs(line.picks or {}) do
    if Core.MailTargets.FindPickMove(pick) ~= Core.Flags.MOVE.disenchant then
      isOnlyDisenchant = false
    end
  end

  return { key = line.key, label = line.name or "", isHeldBoEOnly = isOnlyDisenchant }
end

--- List every line's kind, top to bottom
function M.GetKinds()
  local kinds = {}
  for _, line in ipairs(Core.MailTargets.GetRows()) do
    if type(line.key) == "string" and line.key ~= "" then
      kinds[#kinds + 1] = BuildKind(line)
    end
  end

  return kinds
end

--- Get a tab's text
function M.GetTabLabel(kind)
  local line = M.FindKindLine(kind)
  if line and line.name ~= "" then
    return Core.MailTargets.GetTabLabel(line)
  end
  return "Nobody set"
end

--- List the kinds with a tab at the mailbox
function M.GetShownKinds()
  local shownKinds = {}
  for _, kind in ipairs(M.GetKinds()) do
    if M.GetAlt(kind) then
      shownKinds[#shownKinds + 1] = kind
    end
  end

  if #shownKinds == 0 then
    return { NOBODY }
  end

  return shownKinds
end

--- Get the open tab's kind: the last one used while it still shows, else the first
function M.GetOpenKind()
  local key, shownKinds = M.db.global.panel.tab, M.GetShownKinds()
  for _, kind in ipairs(shownKinds) do
    if kind.key == key then
      return kind
    end
  end

  return shownKinds[1]
end

--- Start up

--- Build the settings page and listen for the mailbox
function M:OnEnable()
  M.CreateOptions()
  M.EnablePanel()
end
