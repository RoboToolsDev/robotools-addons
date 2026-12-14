-- RT Setup (RoboTools: TSM Enhancement Suite module; was Quick Setup): applies the RoboTools Preferred TSM
-- Settings in one click (custom
-- sources, groups + items, operations, and the TSM settings the guide has you set), shares setups as export
-- strings, and keeps backups of your own setup (handy after a TSM update or before trying something new).
--
-- How it writes: TSM_API can't change sources, groups, operations or settings, so the change goes into the table
-- TSM saves (TradeSkillMasterDB), then the UI reloads so TSM loads it fresh. This module says which part goes where
-- (the key map below: a TSM update that moves a key is one new map entry) and how it merges with what's there. The
-- writes themselves are the core's (Core.TSM: WriteSaved, MergeOperations, WriteGroupData), and each first checks
-- that the value fits what the installed TSM keeps there.
-- The Preferred settings: RTSetup/Data.lua (generated, never hand-edited).
-- Page: RTSetup/Options.lua.

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM
local TSMDB, KEYS = TSM.DB, TSM.KEYS

-- ============================================================================
-- Saved settings: RoboTools_TSMSuiteDB.modules.RTSetup (account-wide, like TSM's own setup; the key was
-- QuickSetup until the RT rename, the root migration 2 in Suite.lua moves it)
--   schema = 2 (2: every plain backup gets its number for good, oldest first; 1: first saved settings)
--   global.saves = { save, ... } newest first, at most MAX_SAVES. A save is a snapshot (below) plus
--     label (text), auto (true = made before an Apply / Restore), profile (the TSM profile it came from),
--     number (a plain backup's own number, given once when it's made: "Backup 03" stays 03; none on a
--     backup of a kind or Restore's own "Before restore"),
--     kind ("moves" = made before the first group move of a batch, Core/TSM/Moves.lua; "reset" = made before Reset
--     RoboTools Settings, Core/Reset.lua; one of each kind is kept and they don't count toward MAX_SAVES, and an older
--     "Before reset" stays as an ordinary backup, its kind taken off. A new key with no default: no schema bump.),
--     roboTools = every module's settings when it was made (Core.CaptureSettings): Restore puts them
--     back. A save from before has none and restores TSM only. Never in a share string or the Preferred
--     settings (M.Capture doesn't take it). (A new key with no default: no schema bump, no format bump.)
--   global.backupNumber = the last number a backup got (the next one gets one more; a deleted backup's number
--     never comes back)
--   global.applied = { date = the Preferred settings' version (date) applied, at = time() }
--   global.report = { what = "applied" / "restored", label, skipped = { { name, why }, ... } }: said in chat
--     once after the reload, then cleared
--   global.catalogApplied: left by "Add item groups to TSM", a button 1.x had; nothing reads it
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
-- A snapshot (Data.lua, and every save):
--   { format = FORMAT, date, tsmVersion, tsmDBVersion, fields = { sources, sourceFormats, groups, items,
--     operations = { [module] = { [name] = op } }, gatheringSources, settings = { ["namespace@key"] = value } } }
-- ============================================================================

-- Whether a save is a plain backup (Back up, or the one an Apply makes first): it carries a number. One of a kind
-- ("Before group moves", "Before reset") or with a name of its own doesn't.
local function IsPlain(save)
  return type(save) == "table" and save.kind == nil and save.label == save.date
end

local migrations = {
  -- 2: a backup's number was its spot in the list, so it moved as backups were made. Every plain backup
  -- gets its number for good, oldest first, and the count is kept. (Also runs on a backup's own settings part and
  -- on a new install, where there are no saves.)
  [2] = function(saved)
    local global = saved.global
    if type(global) ~= "table" or type(global.saves) ~= "table" then return end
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
}

-- Part of the Suite itself (alwaysOn): no on / off, no page of its own; it builds its parts of the Suite's page.
-- Its saved settings live under modules.RTSetup (the key is never renamed or reused again).
local M = Core:NewModule("RTSetup", {
  title = "RT Setup",
  description = Core.Config.PREFERRED_SETUP .. " in one click, setup sharing, and backups.",
  alwaysOn = true,
  schema = 2,
  migrations = migrations,
  profiles = false,
  defaults = { global = { saves = {} }, profile = {} },
  -- (stay through Reset RoboTools Settings and a backup's Restore, Core/Reset.lua: the backups and their count, what
  -- was applied, the account's TSM profile with who was moved to it, so neither turns that off or makes Apply read
  -- as never done, and the line said after the reload)
  keepGlobal = { "saves", "backupNumber", "applied", "accountProfile", "profilePick", "pickApplied", "report" },
})
M.IsPlainSave = IsPlain
ns.RTSetup = M

M.FORMAT = 1 -- the snapshot layout; bump with a SNAPSHOT_MIGRATIONS entry when it changes
M.MAX_SAVES = 5
M.MOVES_KIND = "moves" -- a save's `kind` for the backup before group moves (one is kept, not counted in MAX_SAVES)
M.MOVES_LABEL = "Before group moves"
M.RESET_KIND = "reset" -- a save's `kind` for the backup before Reset RoboTools Settings (the same rules as moves)
M.KIND_LABELS = { [M.MOVES_KIND] = M.MOVES_LABEL, [M.RESET_KIND] = Core.Config.BEFORE_RESET }
M.RESTORE_LABEL = "Before restore" -- the name of the backup Restore makes first (a plain name, no kind)
-- Whether the setup panel's TSM box has anything to do: TSM is there, and doesn't hold the Preferred settings yet
---@return boolean
function M.CanApplyPreferred() return (M.Check()) == true and M.HasChanges() and true or false end
-- Whether a newer version of the Preferred settings is out than the one applied (false when never applied)
---@return boolean
function M.NewerThanApplied()
  local applied, preferred = M.db.global.applied, ns.RTSetupData
  return type(applied) == "table" and type(preferred) == "table" and applied.date ~= preferred.date
end
local APP_HELPER = "TradeSkillMaster_AppHelper" -- the addon TSM's Desktop App installs: it brings TSM its AH prices
M.APP_HELPER_TEXT = "TSM's App Helper isn't loaded, so TSM has no auction house prices and RoboTools can't " ..
  "suggest Post Auction or Disenchant. Get the TSM Desktop App at tradeskillmaster.com, add your realm in it, " ..
  "then restart WoW."
-- What the built-in setup (Data.lua) is called everywhere: the core's value under the module's name, so the UI
-- files ask the module
M.PREFERRED = Core.Config.PREFERRED_SETUP
M.FIELDS = { "sources", "sourceFormats", "groups", "items", "operations", "gatheringSources" }
M.REQUIRED = { sources = true, groups = true, items = true, operations = true } -- no Apply / Restore without these
M.FIELD_NAMES = {
  sources = "custom sources", sourceFormats = "custom source formats", groups = "groups", items = "group items",
  operations = "operations", gatheringSources = "gathering source order",
}

-- Whether TSM's App Helper is loaded (without it TSM has no auction house prices, so nothing to base a Suggest on)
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
  ["tooltipOptions@destroyTooltipFormat"] = "Tooltips: destroy value format",
  ["tooltipOptions@convertTooltipFormat"] = "Tooltips: convert value format",
  ["tooltipOptions@moduleTooltips"] = "Tooltips: module lines",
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

-- The snapshot upgraded to this Suite's format, or nil if it's unreadable or from a newer Suite
function M.UpgradeSnapshot(snapshot)
  if type(snapshot) ~= "table" or type(snapshot.fields) ~= "table" then return nil end
  local itsFormat = tonumber(snapshot.format) or 1
  if itsFormat > M.FORMAT then return nil end
  for format = itsFormat + 1, M.FORMAT do
    if SNAPSHOT_MIGRATIONS[format] then SNAPSHOT_MIGRATIONS[format](snapshot) end
    snapshot.format = format
  end
  return snapshot
end

-- ============================================================================
-- Key map: where each part lives in TradeSkillMasterDB, by TSM's saved-data version
-- (TradeSkillMasterDB._version, which TSM bumps when it changes its layout). Newest first: a TSM update that
-- moves a key gets a new entry with minDB = the version it moved in, and older saves keep restoring.
-- The keys themselves live in Core/TSM.lua (TSM.KEYS), shared with the rest of the Suite.
-- Each part says its scope and key:
--   scope "global" = account-wide, "profile" = the active TSM profile,
--   "operations" = TSM's "store operations globally" setting picks shared or per-profile operations
--   (operationsAreGlobal = that setting's key; sharedOperations / profileOperations = the two places).
-- ============================================================================

local KEY_MAPS = {
  { minDB = 0, -- checked against saved-data v155 (TSM 4.15.10)
    sources = { scope = "global", key = KEYS.customSources },
    sourceFormats = { scope = "global", key = KEYS.customFormats },
    groups = { scope = "profile", key = KEYS.groups },
    items = { scope = "profile", key = KEYS.groupItems },
    operations = { scope = "operations" },
    gatheringSources = { scope = "profile", key = KEYS.gatheringSources },
    operationsAreGlobal = KEYS.globalOperations,
    sharedOperations = KEYS.sharedOperations,
    profileOperations = KEYS.operations,
  },
}

-- TSM's saved-data version (nil when TSM isn't loaded), and the installed TSM's version
M.DBVersion = TSM.DBVersion
M.TSMVersion = TSM.Version

-- The key map for the installed TSM's saved-data version
local function KeyMap()
  local dbVersion = M.DBVersion() or 0
  for _, map in ipairs(KEY_MAPS) do
    if dbVersion >= map.minDB then return map end
  end
  return KEY_MAPS[#KEY_MAPS]
end

-- The active TSM profile's name, or nil
M.Profile = TSM.Profile

-- TSM's key for a part ("groups") or a setting ("namespace@key"), or nil + why not. profile = the TSM profile
-- a per-profile part is asked for (the active one when it's left out).
function M.Key(field, profile)
  local db = TSMDB()
  if not db then return nil, TSM.WHY_NO_TSM end
  if field:find("@", 1, true) then return TSM.GlobalKey(field) end -- (a setting: they're all account-wide)
  local map = KeyMap()
  local location = map[field]
  if not location then return nil, "this version doesn't know where TSM keeps it" end
  local scope, key = location.scope, location.key
  if scope == "operations" then
    if db[TSM.GlobalKey(map.operationsAreGlobal)] then return TSM.GlobalKey(map.sharedOperations) end
    scope, key = "profile", map.profileOperations
  end
  if scope == "global" then return TSM.GlobalKey(key) end
  local profileKey = TSM.ProfileKey(key, profile)
  if not profileKey then return nil, TSM.WHY_NO_PROFILE end
  return profileKey
end

-- ============================================================================
-- The Preferred settings' own TSM profile. Applying them never touches the profile the player is on: they go
-- into a profile of their own (made the first time), and every character is moved to it. The player's old
-- profile stays exactly as it was, and picking it again under "TSM profile" on the Suite's page goes back.
-- (An imported setup, a backup and a restore all work on the active profile, as before.)
-- ============================================================================

M.PREFERRED_PROFILE = "RoboTools Default"
local PROFILE_FIELDS = { "groups", "items", "operations", "gatheringSources" } -- the parts TSM keeps per profile

-- Makes that profile if TSM doesn't have it yet, with an empty table for each per-profile part it's missing
-- (operations: one per TSM module, like the active profile's), so the setup has somewhere to go. TSM fills in
-- everything else itself when it next loads. true, or false + why
local function PreparePreferredProfile()
  local ok, why = TSM.CreateProfile(M.PREFERRED_PROFILE)
  if not ok then return false, why end
  local db = TSMDB()
  for _, field in ipairs(PROFILE_FIELDS) do
    local key, activeKey = M.Key(field, M.PREFERRED_PROFILE), M.Key(field)
    if key and key ~= activeKey and db[key] == nil then
      local part = {}
      if field == "operations" and type(db[activeKey]) == "table" then
        for module in pairs(db[activeKey]) do part[module] = {} end
      end
      TSM.AddSavedKey(key, part)
    end
  end
  return true
end

-- Whether TSM's saved data looks the way this version expects: ok, or false + one plain-words reason.
-- Nothing is ever written when this fails.
function M.Check()
  local db = TSMDB()
  if not db then return false, TSM.WHY_NO_TSM end
  for _, field in ipairs(M.FIELDS) do
    if M.REQUIRED[field] then
      local key, why = M.Key(field)
      if not key then return false, why end
      if type(db[key]) ~= "table" then
        local builtFor = ns.RTSetupData and ns.RTSetupData.tsmVersion or TSM.BUILT_FOR
        return false, ("TSM doesn't keep its %s where this version expects (built for TSM %s). Nothing was changed; "
          .. "set TSM up by hand instead."):format(M.FIELD_NAMES[field], builtFor)
      end
    end
  end
  return true
end

-- ============================================================================
-- Comparing
-- ============================================================================

-- Whether two values are the same, tables compared by what's in them (at every depth; the core's)
local Same = Core.Same
M.Same = Same

-- A setup's group as it lands on yours when merging (Apply): its operations for every module it ships
-- operations for; for a module it ships none for (Mailing: those name your own characters), yours stay. So do the
-- modules the shipped group says nothing about: TSM fills in every group's other operation lists itself (a group
-- that doesn't override a kind takes its parent's), and those are TSM's, not a difference to "fix" (the preview
-- kept saying "Will change" after an Apply).
-- A group is { [TSM module] = the operations assigned to it }. shippedOperations = the setup's operations by
-- module.
local function MergedGroup(theirs, mine, shippedOperations)
  if type(theirs) ~= "table" then return theirs end
  local merged = Core.Copy(theirs)
  if type(mine) == "table" then
    for module, assigned in pairs(mine) do
      if shippedOperations[module] == nil or theirs[module] == nil then
        merged[module] = type(assigned) == "table" and Core.Copy(assigned) or assigned
      end
    end
  end
  return merged
end

-- What applying a snapshot would change in the current TSM (the same rules Write follows, so "nothing to
-- change" is only said when Apply would write nothing):
-- { sources = { new, replaced = { names } }, groups = { new, changed }, items = { new, moved }, operations = { new,
--   replaced = { "Auctioning: #Default", ... } }, settings = { changed = { "namespace@key", ... } }, gathering = bool,
--   formats = custom source formats that would change, total = changes in all }
-- profile = the TSM profile its per-profile parts would go into (the active one when left out)
function M.Preview(snapshot, profile)
  local db = TSMDB() or {}
  local theirs = snapshot.fields
  local changes = {
    sources = { new = 0, replaced = {} }, groups = { new = 0, changed = 0 }, items = { new = 0, moved = 0 },
    operations = { new = 0, replaced = {} }, settings = { changed = {} }, formats = 0, gathering = false, total = 0,
  }
  -- What the current TSM has for a part ({} when it has none)
  local function Mine(field)
    local key = M.Key(field, profile)
    return key and type(db[key]) == "table" and db[key] or {}
  end
  local mySources = Mine("sources")
  for name, priceString in pairs(theirs.sources or {}) do
    if mySources[name] == nil then
      changes.sources.new = changes.sources.new + 1
    elseif mySources[name] ~= priceString then
      changes.sources.replaced[#changes.sources.replaced + 1] = name
    end
  end
  table.sort(changes.sources.replaced)
  local myFormats = Mine("sourceFormats")
  for name, format in pairs(theirs.sourceFormats or {}) do
    if myFormats[name] ~= format then changes.formats = changes.formats + 1 end
  end
  local myGroups = Mine("groups")
  local shippedOperations = theirs.operations or {}
  for path, group in pairs(theirs.groups or {}) do
    if myGroups[path] == nil then
      changes.groups.new = changes.groups.new + 1
    elseif not Same(MergedGroup(group, myGroups[path], shippedOperations), myGroups[path]) then
      changes.groups.changed = changes.groups.changed + 1 -- (its operations get replaced)
    end
  end
  local myItems = Mine("items")
  for item, path in pairs(theirs.items or {}) do
    if myItems[item] == nil then
      changes.items.new = changes.items.new + 1
    elseif myItems[item] ~= path then
      changes.items.moved = changes.items.moved + 1
    end
  end
  local myOperations = Mine("operations")
  for module, operations in pairs(theirs.operations or {}) do
    local myModuleOperations = type(myOperations[module]) == "table" and myOperations[module] or {}
    for name, operation in pairs(operations) do
      if myModuleOperations[name] == nil then
        changes.operations.new = changes.operations.new + 1
      elseif not Same(myModuleOperations[name], operation) then
        changes.operations.replaced[#changes.operations.replaced + 1] = module .. ": " .. name
      end
    end
  end
  table.sort(changes.operations.replaced)
  -- Settings: only the allow-listed ones this TSM has, kept the same way (the ones Write's TSM.WriteSaved takes)
  for setting, value in pairs(theirs.settings or {}) do
    local tsmKey = M.SETTING_NAMES[setting] and M.Key(setting)
    local myValue = tsmKey and db[tsmKey]
    if myValue ~= nil and type(myValue) == type(value) and not Same(myValue, value) then
      changes.settings.changed[#changes.settings.changed + 1] = setting
    end
  end
  table.sort(changes.settings.changed)
  changes.gathering = theirs.gatheringSources ~= nil
    and not Same(Mine("gatheringSources"), theirs.gatheringSources)
  changes.total = changes.sources.new + #changes.sources.replaced + changes.formats
    + changes.groups.new + changes.groups.changed + changes.items.new + changes.items.moved
    + changes.operations.new + #changes.operations.replaced + #changes.settings.changed
    + (changes.gathering and 1 or 0)
  return changes
end

-- The readable names of the settings a preview (M.Preview's changes) changes for every profile: each allow-listed
-- setting and the source formats. The gathering order isn't one of them: TSM keeps it per profile.
function M.SettingNames(changes)
  local names = {}
  for _, setting in ipairs(changes.settings.changed) do names[#names + 1] = M.SETTING_NAMES[setting] or setting end
  if changes.formats > 0 then names[#names + 1] = "custom source formats" end
  return names
end

-- Whether TSM keeps a part ("operations", when its store-operations-globally setting is on) once for every
-- profile, not per profile
function M.IsSharedPart(field)
  local key = M.Key(field)
  return type(key) == "string" and key:sub(1, 2) == "g@"
end

-- Whether TSM is brand new to this player: no groups of their own and only its stock profile. Nothing of theirs
-- could be replaced, so the Preferred settings' preview says what it does and skips the counts.
---@return boolean
function M.IsCleanTSM()
  return #TSM.GroupPaths() == 0 and #TSM.Profiles() <= 1
end

-- Whether applying a setup would change anything in the current TSM: the Preferred settings (no snapshot
-- given) or an imported one. false too when the setup can't be read or TSM's saved data isn't as expected
-- (M.Check).
function M.HasChanges(snapshot)
  local setup = M.UpgradeSnapshot(snapshot or ns.RTSetupData)
  return (setup ~= nil and M.Check() and M.Preview(setup, M.TargetProfile(snapshot)).total > 0) and true or false
end

-- The TSM profile a setup's groups and operations go into: the Preferred settings' own (no snapshot given),
-- or nil for an imported one (the active profile)
function M.TargetProfile(snapshot)
  if snapshot == nil then return M.PREFERRED_PROFILE end
end

-- What Saves.lua takes from this file (it lists them at its top, under these names)
M.setupParts = { MergedGroup = MergedGroup, PreparePreferredProfile = PreparePreferredProfile }

-- ============================================================================
-- Start up
-- ============================================================================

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
    C_Timer.After(0, Core.Guard(M, "switching TSM to your account's profile", function()
      switched = M.KeepAccountProfile(true) == "switched"
    end))
  end
  -- The login lines (the Suite says them together): what the last Apply or Restore did (news), the profile switch
  -- (left out right after Set up's reload: its line says what the Apply did, and the panel said every character
  -- moves), and every login until it's there, App Helper missing (a repeat: the Suggest can't work without it)
  local S = ns.Suite
  S.AddLoginLine(M, "saying what RT Setup did", M.TakeReportLine)
  S.AddLoginLine(M, "saying this character moved to your account's TSM profile", function()
    if switched then return M.SwitchedLine() end
  end, true)
  S.AddLoginLine(M, "saying TSM's App Helper is missing", function()
    if not M.HasAppHelper() then return Core.Config.CHAT.error .. M.APP_HELPER_TEXT .. "|r" end
  end, true)
end
