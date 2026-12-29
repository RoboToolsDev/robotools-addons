-- RT Setup (RoboTools: TSM Enhancement Suite module; was Quick Setup): applies the RoboTools Preferred TSM
-- Settings in one click (custom
-- sources, groups + items, operations, and the TSM settings the guide has you set), shares setups as export
-- strings, and keeps backups of your own TSM setup (handy after a TSM update or before trying something new).
--
-- How it writes: TSM_API can't change sources, groups, operations or settings, so the change goes into the table
-- TSM saves (TradeSkillMasterDB), then the UI reloads so TSM loads it fresh. This module says which parts a setup
-- has and how they merge with what's there. Where each part lives in TSM's saved data, the reads and the writes are
-- the core's (Core.TSM: SetupKey, SetupPart; WriteSaved, MergeOperations, WriteGroupData), and each write first
-- checks that the value fits what the installed TSM keeps there.
-- The Preferred settings: RTSetup/Data.lua (generated, never hand-edited) with the short list of custom sources made
-- from the levers (M.Preferred).
-- Page: RTSetup/Options.lua.

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

-- ============================================================================
-- Saved settings: RoboTools_TSMSuiteDB.modules.RTSetup (account-wide, like TSM's own setup; the key was
-- QuickSetup until the RT rename, the root migration 2 in Suite.lua moves it)
--   schema = 5 (5: the backups move to their own saved table, Core.Backups' setup shelf: global.saves and
--     global.backupNumber are set aside as global.backupsToMove = { entries, lastNumber } and the login moves them
--     there, never reuse either key; 4: global.catalogApplied goes, the mark 1.x's "Add item groups to TSM" button
--     left and nothing read; never reuse the key; 3: what was applied says which choice and into which profile; 2:
--     every plain backup gets its number for good, oldest first; 1: first saved settings)
--   global.backupsToMove = the old list, until the login after the upgrade moves it (only while the backups' table
--     can't take it: one a newer version saved)
--   The backups (not here since schema 5): the entries of Core.Backups' setup shelf, newest first, at most MAX_SAVES
--     (Saves.lua offers the shelf; only the service adds, numbers, prunes or removes one). A save is a snapshot
--     (below) plus
--     label (text), auto (true = made before an Apply / Restore), profile (the TSM profile it came from),
--     number (its own number, given once when it's made: "Backup 03" stays 03; every backup made now has
--     one, a kind's included; an older one of a kind or named for what it came before, like "Before
--     restore", has none and keeps that name),
--     kind ("moves" = made before the first group move of a batch, Core/Engine/TSM/Moves.lua; one is kept and it
--     doesn't count toward MAX_SAVES. "reset" = an older version's, made before a reset: none is made now, one that is
--     there stays, not counted. A new key with no default: no schema bump.),
--     groupData = what RoboTools kept for that profile's groups when it was made (Core.ProfileData.Capture): Restore
--     puts it back with the groups. A save from before has none, and a Restore leaves that data as it is. Never in a
--     share string or the Preferred settings (M.Capture doesn't take it). (A new key with no default: no schema bump,
--     no format bump.)
--     roboTools = every module's settings, only in a save an older version made: left there, never read.
--   global.applied = { date = the Preferred settings' version (date) applied, at = time(), mode = the choice made,
--     M.MODE_ADD (Keep my TSM groups) / M.MODE_FRESH (Start fresh), profile = the TSM profile they went into:
--     M.PREFERRED_PROFILE, for both } (mode and profile since schema 3; an older record is a fresh start in
--     "RoboTools Default", and one made in 2.2 names that profile, or for an "add" the player's own, which 2.2's
--     Add to my profile wrote into); isOurs = whether that profile is the one RoboTools made: true from an Apply on,
--     whatever name the player gives it in TSM (so it is still the one an Apply writes, M.TargetProfile), false once
--     it is deleted. A record from before the key, or one an older version wrote since, gets it at login by the name
--     (M.NoteOurs), so no schema bump.
--   global.report = { what = "applied" / "restored", label, skipped = { { name, why }, ... }, mode, profile,
--     renamed = { groups of ours made with the (RT) tag } }: said in chat once after the reload, then cleared; or
--     { what = "refused", did = "applied" / "restored" / "updated", label, why }: a write the page's ask ran inside
--     its reload that didn't go through (M.WriteInReload; a new shape of a key that was there: no schema bump)
--   global.accountProfile = the TSM profile every character on the account uses; false = each character keeps
--     its own (picked on the page); nil = never set. Apply (the Preferred settings or an import) sets it to the
--     profile it went into; the page's dropdown changes it. Never a hard-coded name. When it was never set but a
--     setup was applied before this existed, login takes the profile of the newest automatic backup (Apply makes
--     one first, in the profile it applies to). (A new key with no default: no schema bump.)
--   global.profilePick = how many times the account profile was picked (Apply, an import, the page's dropdown);
--     missing = 1 (an account profile from before this existed counts as one pick)
--   global.pickApplied = { [character key] = the pick it was last put on the account profile for }: each
--     character is moved over once per pick, so a profile the player picks in TSM afterwards stays.
--     (New keys with no default: no schema bump.)
--
-- A snapshot (M.Preferred, and every save):
--   { format = FORMAT, date, tsmVersion, tsmDBVersion, fields = { sources, sourceFormats, groups, items,
--     operations = { [module] = { [name] = op } }, gatheringSources, settings = { ["namespace@key"] = value } } }
--   Data.lua itself has no sources or formats (M.Preferred makes them) and has `shipped` = { [name] = { every text
--   that source had in a Data.lua ever shipped } }: what counts as ours (Compare.lua's IsOurs).
-- ============================================================================

-- Whether a save is a plain backup (Back up, or the one an Apply makes first): it carries a number. One of a kind
-- ("Before group moves", "Before reset") or with a name of its own doesn't.
local function IsPlain(save)
  return type(save) == "table" and save.kind == nil and save.label == save.date
end

-- The TSM profile the Preferred settings go into (the core's name for it), and the two setup choices: both write
-- that profile and move every character to it. Keep my TSM groups (MODE_ADD: its saved value, "add", and the name
-- of its rules stay from when it was Add to my profile) copies the profile the player is on into it first and adds
-- ours by the player-wins rules; Start fresh makes it with only ours. The profile the player was on is never
-- written. (Here, above the migrations, which name the choices; the module's fields below are these.)
local PREFERRED_PROFILE = Core.Config.PREFERRED_PROFILE
-- (the profile Start fresh made in 2.2 and before. Only migration 3 names it: a profile by that name is the
-- player's data now, read and written like any other of theirs)
local FIRST_PROFILE = "RoboTools Default"
local MODE_ADD, MODE_FRESH = "add", "fresh"

local migrations = {
  -- 2: a backup's number was its spot in the list, so it moved as backups were made. Every plain backup
  -- gets its number for good, oldest first, and the count is kept. (Also runs on a backup's own settings part and
  -- on a new install, where there are no saves.)
  [2] = function(saved)
    local global = saved.global
    if type(global) ~= "table" or type(global.saves) ~= "table" then
      return
    end

    local count = 0
    for index = #global.saves, 1, -1 do
      local save = global.saves[index]
      if IsPlain(save) then
        count = count + 1
        save.number = count
      end
    end

    global.backupNumber = count
  end,
  -- 3: setup offers two choices, so what was applied says which and where. Everything applied before was
  -- the one way there was: a fresh start in the Preferred settings' own profile. (Also runs on a backup's own
  -- settings part and on a new install, where nothing was applied.)
  [3] = function(saved)
    local applied = type(saved.global) == "table" and saved.global.applied
    if type(applied) ~= "table" or applied.mode ~= nil then
      return
    end

    applied.mode = MODE_FRESH
    applied.profile = applied.profile or FIRST_PROFILE
  end,
  -- 4: the mark 1.x's "Add item groups to TSM" button left goes: the button and its catalog are long gone and
  -- nothing read the mark. (Also runs on a backup's own settings part and on a new install, where there is none.)
  [4] = function(saved)
    if type(saved.global) == "table" then
      saved.global.catalogApplied = nil
    end
  end,
  -- 5: the backups leave the main settings for their own saved table. Here the list and its last number are
  -- only set aside, as they were, under backupsToMove; the login moves them onto Core.Backups' setup shelf
  -- (Saves.lua, M:OnSettingsLoaded). Never reuse saves or backupNumber. (A backup's own settings part never held
  -- them, and a new install has none: nothing to set aside.)
  [5] = function(saved)
    local global = saved.global
    if type(global) ~= "table" then
      return
    end

    if global.saves ~= nil or global.backupNumber ~= nil then
      global.backupsToMove =
        { entries = type(global.saves) == "table" and global.saves or {}, lastNumber = global.backupNumber }
    end

    global.saves, global.backupNumber = nil, nil
  end,
}

-- Part of the Suite itself (alwaysOn): no on / off, no page of its own; it builds its parts of the Suite's page.
-- Its saved settings live under modules.RTSetup (the key is never renamed or reused again).
local M = Core:NewModule("RTSetup", {
  title = "RT Setup",
  description = Core.Config.PREFERRED_SETUP .. " in one click, and backups of your TSM setup.",
  alwaysOn = true,
  schema = 5,
  migrations = migrations,
  profiles = false,
  defaults = { global = {}, profile = {} },
  -- (stay through Reset RoboTools Settings, Core/Engine/Reset.lua: the old backups still waiting to
  -- move to their own table, what was applied, the account's TSM profile with who was moved to it, so neither turns
  -- that off or makes Apply read as never done, and the line said after the reload)
  keepGlobal = { Core.Backups.WAITING_KEY, "applied", "accountProfile", "profilePick", "pickApplied", "report" },
})
ns.RTSetup = M

M.FORMAT = 1 -- the snapshot layout; bump with a SNAPSHOT_MIGRATIONS entry when it changes
M.MAX_SAVES = 5
-- (a save's `kind`, the core's name: the backup before group moves, one kept and not counted in MAX_SAVES)
M.MOVES_KIND = Core.Backups.MOVES_KIND
M.MODE_ADD, M.MODE_FRESH = MODE_ADD, MODE_FRESH
-- Whether the setup's TSM box has anything to do: TSM is there, and the choice (mode: M.MODE_ADD, or Start
-- fresh when left out) would change something
---@param mode string|nil
---@return boolean
function M.CanApplyPreferred(mode)
  return (M.Check()) == true and M.HasChanges(nil, mode) and true or false
end

-- The choice the setup's TSM box starts on: the one last applied (a rerun remembers it), else Keep my TSM groups
---@return string
function M.Choice()
  local applied = M.db.global.applied
  local mode = type(applied) == "table" and applied.mode
  if mode == MODE_ADD or mode == MODE_FRESH then
    return mode
  end

  return MODE_ADD
end

-- Whether the Preferred settings were applied by 2.2 or an earlier version, into another profile than
-- M.PREFERRED_PROFILE ("RoboTools Default", or the player's own). That setup still stands where it went, so nothing
-- on the page says "do this first" (no glow) until a newer version is out, though either choice is there to take.
-- (The one RoboTools made isn't another one, whatever its name is now.)
---@return boolean
function M.AppliedElsewhere()
  local applied = M.db.global.applied
  return type(applied) == "table" and applied.profile ~= PREFERRED_PROFILE and not applied.isOurs
end

-- Whether a newer version of the Preferred settings is out than the one applied and it would change something in
-- TSM, by the choice last applied (false when never applied). A newer version that changes nothing, like one whose
-- only change Update TSM already wrote, isn't news: the page says applied, and the setup's box isn't ticked for it.
---@return boolean
function M.NewerThanApplied()
  local applied, preferred = M.db.global.applied, ns.RTSetupData
  if not (type(applied) == "table" and type(preferred) == "table" and applied.date ~= preferred.date) then
    return false
  end
  return M.HasChanges(nil, M.Choice()) and true or false
end

-- The Preferred settings as a setup, the one way every reader gets them: Data.lua's groups, operations and settings
-- with the short list of custom sources (and their formats) made from the levers as the player set them
-- (Core.Logic.Generate), so Preview, the page and Apply all see what Apply writes. `levers` = the values the sources
-- were made from (Saves.lua records them with the write). Made again only when a lever changes; read it, don't
-- change it.
local preferredSetup = { key = nil, setup = nil }
---@return table|nil
function M.Preferred()
  local data = ns.RTSetupData
  if type(data) ~= "table" or type(data.fields) ~= "table" then
    return data
  end

  local Levers, Logic = Core.Levers, Core.Logic
  local levers, parts = Levers.Values(), {}
  for index, lever in ipairs(Levers.LIST) do
    parts[index] = tostring(levers[lever.name])
  end

  local key = table.concat(parts, ",")
  if preferredSetup.key ~= key then
    local setup, fields = {}, {}
    for field, value in pairs(data) do setup[field] = value end
    for field, value in pairs(data.fields) do fields[field] = value end
    fields.sources, fields.sourceFormats = Logic.Generate.ShortList(levers), {}
    for name in pairs(fields.sources) do
      fields.sourceFormats[name] = Logic.Formulas.FORMATS[name] or "gold"
    end

    setup.fields, setup.levers, setup.shipped = fields, levers, nil
    preferredSetup.key, preferredSetup.setup = key, setup
  end

  return preferredSetup.setup
end

-- Whether a setup is the Preferred settings (M.Preferred's own table, not anything a string or a backup could say)
---@param snapshot table|nil
---@return boolean
function M.IsPreferred(snapshot)
  return snapshot ~= nil and snapshot == preferredSetup.setup
end

local APP_HELPER = "TradeSkillMaster_AppHelper" -- the addon TSM's Desktop App installs: it brings TSM its AH prices
M.APP_HELPER_TEXT = "TSM's App Helper isn't loaded, so TSM has no auction house prices and RoboTools can't "
  .. "suggest Post Auction or Disenchant. Get the TSM Desktop App at tradeskillmaster.com, add your realm in it, "
  .. "then restart WoW."
-- The same in chat, at every login until it's there: what is missing, and where the steps above are
local APP_HELPER_LINE = "No TSM App Helper, so no auction prices: Post Auction and Disenchant can't be suggested. "
  .. "/rts opt shows how to get it."
-- What the built-in setup (Data.lua) is called everywhere: the core's value under the module's name, so the UI
-- files ask the module
M.PREFERRED = Core.Config.PREFERRED_SETUP
M.FIELDS = { "sources", "sourceFormats", "groups", "items", "operations", "gatheringSources" }
M.REQUIRED = { sources = true, groups = true, items = true, operations = true } -- no Apply / Restore without these
M.FIELD_NAMES = {
  sources = "custom sources",
  sourceFormats = "custom source formats",
  groups = "groups",
  items = "group items",
  operations = "operations",
  gatheringSources = "gathering source order",
}

--- Whether TSM's App Helper is loaded (without it TSM has no auction house prices, so nothing to base a Suggest on)
function M.HasAppHelper()
  return Core.IsAddOnLoaded(APP_HELPER)
end

-- The settings RT Setup copies, with readable names: every setting on TSM's settings pages that a friend
-- should get (TSM 4.15's schema, LibTSMSystem AddonSettings/Schema.lua), plus the post scan columns.
-- This is the allow-list: nothing else is ever captured or written, whatever a snapshot or an import string
-- holds. The script that generates Data.lua reads this same list, and the project's tests check it against
-- TSM's own schema, so a setting TSM adds later shows up as a failed test until it's put here or in
-- SETTINGS_NEVER.
M.SETTING_NAMES = {
  -- Tooltips (enabled = the master switch; a player with tooltips off gets them back)
  ["tooltipOptions@enabled"] = "Tooltips: enable TSM tooltips",
  ["tooltipOptions@tooltipShowModifier"] = "Tooltips: show on modifier",
  ["tooltipOptions@embeddedTooltip"] = "Tooltips: embedded tooltip",
  ["tooltipOptions@tooltipPriceFormat"] = "Tooltips: price format",
  ["tooltipOptions@inventoryTooltipFormat"] = "Tooltips: inventory format",
  ["tooltipOptions@groupNameTooltip"] = "Tooltips: group name",
  ["tooltipOptions@vendorBuyTooltip"] = "Tooltips: vendor buy price",
  ["tooltipOptions@vendorSellTooltip"] = "Tooltips: vendor sell price",
  ["tooltipOptions@destroyTooltipFormat"] = "Tooltips: disenchant, mill, prospect and transform values",
  ["tooltipOptions@convertTooltipFormat"] = "Tooltips: convert value format",
  ["tooltipOptions@moduleTooltips"] = "Tooltips: module lines (crafting cost, market value and so on)",
  ["tooltipOptions@operationTooltips"] = "Tooltips: operation lines",
  ["tooltipOptions@customPriceTooltips"] = "Tooltips: custom source lines",
  -- General
  ["coreOptions@destroyValueSource"] = "General: destroy value source",
  ["coreOptions@groupPriceSource"] = "General: group price source",
  ["coreOptions@regionWide"] = "General: region-wide trading",
  ["coreOptions@protectAuctionHouse"] = "General: don't close the Auction House with Esc",
  -- Accounting
  ["accountingOptions@trackTrades"] = "Accounting: track sales / purchases via trade",
  ["accountingOptions@autoTrackTrades"] = "Accounting: don't prompt to record trades",
  -- Auctioning
  ["auctioningOptions@cancelWithBid"] = "Auctioning: cancel auctions with bids",
  ["auctioningOptions@disableInvalidMsg"] = "Auctioning: disable invalid price warnings",
  ["auctionUIContext@auctioningBagScrollingTable"] = "Auctioning: post scan columns",
  -- Crafting
  ["craftingOptions@defaultMatCostMethod"] = "Crafting: default material cost method",
  ["craftingOptions@defaultCraftPriceMethod"] = "Crafting: default craft value method",
  ["craftingOptions@mixedQualityThreshold"] = "Crafting: mixed material quality threshold",
  -- Destroying
  ["destroyingOptions@autoStack"] = "Destroying: automatic stack combination",
  ["destroyingOptions@autoShow"] = "Destroying: show destroying frame automatically",
  ["destroyingOptions@includeSoulbound"] = "Destroying: include soulbound items",
  ["destroyingOptions@deMaxQuality"] = "Destroying: maximum disenchant quality",
  ["destroyingOptions@deAbovePrice"] = "Destroying: only show items worth more than",
  -- Mailing
  ["mailingOptions@sendItemsIndividually"] = "Mailing: send grouped items individually",
  ["mailingOptions@inboxMessages"] = "Mailing: inbox chat messages",
  ["mailingOptions@sendMessages"] = "Mailing: sending chat messages",
  ["mailingOptions@resendDelay"] = "Mailing: restart delay (minutes)",
  ["mailingOptions@keepMailSpace"] = "Mailing: bag space to keep free",
  ["mailingOptions@deMaxQuality"] = "Mailing: mail disenchantables max quality",
  -- Shopping
  ["shoppingOptions@minDeSearchLvl"] = "Shopping: minimum disenchant level",
  ["shoppingOptions@maxDeSearchLvl"] = "Shopping: maximum disenchant level",
  ["shoppingOptions@maxDeSearchPercent"] = "Shopping: maximum disenchant search percent",
  ["shoppingOptions@pctSource"] = "Shopping: market value source",
  ["shoppingOptions@buyoutConfirm"] = "Shopping: buyout confirmation",
  ["shoppingOptions@buyoutAlertSource"] = "Shopping: buyout confirmation price",
  ["shoppingOptions@searchAutoFocus"] = "Shopping: focus the search box",
  -- Vendoring
  ["vendoringOptions@displayMoneyCollected"] = "Vendoring: display total money received in chat",
  ["vendoringOptions@qsMarketValue"] = "Vendoring: quick sell market value source",
}

-- Settings-page keys that are never copied, and why (the schema test counts these as looked at).
-- The rule: a setup carries what makes TSM and the Suite work the same way (sources, prices, what each module
-- does); how a player likes their own TSM to look and sound stays theirs.
M.SETTINGS_NEVER = {
  ["coreOptions@auctionSaleSound"] = "the player's own sounds",
  ["auctioningOptions@scanCompleteSound"] = "the player's own sounds",
  ["auctioningOptions@confirmCompleteSound"] = "the player's own sounds",
  ["mailingOptions@openMailSound"] = "the player's own sounds",
  ["sniperOptions@sniperSound"] = "the player's own sounds",
  ["coreOptions@globalOperations"] = "says where TSM keeps operations: flipping it raw would orphan them",
  ["coreOptions@chatFrame"] = "the player's own chat tab",
  ["coreOptions@minimapIcon"] = "the player's own minimap button spot",
  ["craftingOptions@ignoreCharacters"] = "character names",
  ["craftingOptions@ignoreGuilds"] = "guild names",
  ["mailingOptions@recentlyMailedList"] = "character names",
  ["appearanceOptions@activeThemeKey"] = "the player's own look",
  ["appearanceOptions@customThemeRamps"] = "the player's own look",
  ["appearanceOptions@lockWindows"] = "the player's own look",
  ["appearanceOptions@showTotalMoney"] = "the player's own look",
  ["appearanceOptions@taskListBackgroundLock"] = "the player's own look",
}

function M.SettingName(key)
  return M.SETTING_NAMES[key] or key
end

-- SNAPSHOT_MIGRATIONS[n](snapshot) upgrades a snapshot (a save, or an old Data.lua) to format n
local SNAPSHOT_MIGRATIONS = {}

--- The snapshot upgraded to this Suite's format, or nil if it's unreadable or from a newer Suite
function M.UpgradeSnapshot(snapshot)
  if type(snapshot) ~= "table" or type(snapshot.fields) ~= "table" then
    return nil
  end

  local itsFormat = tonumber(snapshot.format) or 1
  if itsFormat > M.FORMAT then
    return nil
  end

  for format = itsFormat + 1, M.FORMAT do
    if SNAPSHOT_MIGRATIONS[format] then
      SNAPSHOT_MIGRATIONS[format](snapshot)
    end

    snapshot.format = format
  end

  return snapshot
end

-- (Where each part lives in TSM's saved data, by TSM's saved-data version, and the reads of those parts are the
-- core's: Core/Engine/TSM/Setup.lua, TSM.SetupKey and TSM.SetupPart. A TSM update that moves a key is one new entry
-- in its key map.)

-- TSM's saved-data version (nil when TSM isn't loaded), and the installed TSM's version
M.DBVersion = TSM.DBVersion
M.TSMVersion = TSM.Version

-- The active TSM profile's name, or nil
M.Profile = TSM.Profile

-- ============================================================================
-- The Preferred settings' own TSM profile (one, for both choices; this is the name it is made under, and the one it
-- has now is M.TargetProfile's: the player can rename it in TSM). Applying them never touches
-- the profile the player is on: they go into that profile (made the first time: empty for Start fresh, a copy of the
-- player's for Keep my TSM groups, Core.DNSGroup.CopyProfile), and every character is moved to it. The player's old
-- profile stays exactly as it was, and picking it again in "Every character uses" on the Suite's page goes back.
-- (An imported setup, a backup and a restore all work on the active profile, as before.)
-- ============================================================================

M.PREFERRED_PROFILE = PREFERRED_PROFILE

-- Start fresh's empty profile: makes that profile if TSM doesn't have it yet, with an empty part for each one TSM
-- keeps per profile (the core's, TSM.CreateSetupProfile), so the setup has somewhere to go. true, or false + why
local function PreparePreferredProfile()
  return TSM.CreateSetupProfile(M.PREFERRED_PROFILE)
end

-- Whether TSM's saved data looks the way this version expects: ok, or false + one plain-words reason.
-- Nothing is ever written when this fails.
function M.Check()
  if not TSM.HasSavedData() then
    return false, TSM.WHY_NO_TSM
  end

  for _, field in ipairs(M.FIELDS) do
    if M.REQUIRED[field] then
      local value, why = TSM.SetupPart(field)
      if why then
        return false, why
      end

      if type(value) ~= "table" then
        local builtFor = ns.RTSetupData and ns.RTSetupData.tsmVersion or TSM.BUILT_FOR
        return false,
          (
            "TSM doesn't keep its %s where this version expects (built for TSM %s). Nothing was changed; "
            .. "set TSM up by hand instead."
          ):format(M.FIELD_NAMES[field], builtFor)
      end
    end
  end

  return true
end

-- (Comparing a setup with the player's TSM, Add's rules and the preview: Compare.lua)

-- What Saves.lua takes from this file (it lists them at its top, under these names; Compare.lua adds its own)
M.setupParts = { PreparePreferredProfile = PreparePreferredProfile }

--- Start up

-- (No page and no command of its own: its Apply sits under Getting started on the Suite's page, and the Suite's
-- first-run setup, /rts setup, asks for it as its first step. Both are in Options.lua.)

function M:OnEnable()
  -- Last session's group moves are TSM's now, whether or not RT Group Picker is on (it's safe to ask twice)
  TSM.StartMoves()
  M.AdoptAccountProfile()
  -- (next frame: TSM finishes its own login first, then it's switched before you open anything; the switch is said
  -- with the login lines, a failed one at once)
  local switched = false
  if M.AccountProfile() then
    C_Timer.After(
      0,
      Core.Guard(M, "switching TSM to your account's profile", function()
        switched = M.KeepAccountProfile(true) == "switched"
      end)
    )
  end

  -- The login lines (the Suite says them together): what the last Apply or Restore did (news), the profile switch
  -- (left out right after the tour's reload: its line says what the Apply did, and its ask said every character
  -- moves), and every login until it's there, App Helper missing (a repeat: the Suggest can't work without it)
  local S = ns.Suite
  S.AddLoginLine(M, "saying what RT Setup did", M.TakeReportLine)
  S.AddLoginLine(M, "saying this character moved to your account's TSM profile", function()
    if switched then
      return M.SwitchedLine()
    end
  end, true)

  S.AddLoginLine(M, "saying TSM's App Helper is missing", function()
    if not M.HasAppHelper() then
      return Core.Config.CHAT.error .. APP_HELPER_LINE .. "|r"
    end
  end, true)
end
