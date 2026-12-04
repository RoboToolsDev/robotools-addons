-- RT Setup (RoboTools: TSM Enhancement Suite module; was Quick Setup): applies the RoboTools Preferred TSM
-- Settings in one click (custom
-- sources, groups + items, operations, and the TSM settings the guide has you set), shares setups as export
-- strings, and keeps backups of your own setup (handy after a TSM update or before trying something new).
--
-- How it writes: TSM_API can't change sources, groups, operations or settings, so the change goes straight
-- into the table TSM saves (TradeSkillMasterDB), then the UI reloads so TSM loads it fresh. Same path as
-- RT Group Picker. Everything goes through one key map (below), so a TSM update that moves a key is one new map
-- entry, and every write checks the value fits what the installed TSM keeps there first.
-- The Preferred settings: RTSetup/Data.lua (generated, never hand-edited).
-- Page: RTSetup/Options.lua.

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM
local TSMDB, KEYS = TSM.DB, TSM.KEYS

-- ============================================================================
-- Saved settings: RoboTools_TSMSuiteDB.modules.RTSetup (account-wide, like TSM's own setup; the key was
-- QuickSetup until the RT rename, the root migration 2 in Suite.lua moves it)
--   schema = 1 (1: first saved settings)
--   global.saves = { save, ... } newest first, at most MAX_SAVES. A save is a snapshot (below) plus
--     label (text), auto (true = made before an Apply / Restore), profile (the TSM profile it came from)
--   global.applied = { date = the Preferred settings' version (date) applied, at = time() }
--   global.report = { what = "applied" / "restored", label, skipped = { { name, why }, ... } }: said in chat
--     once after the reload, then cleared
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

-- Part of the Suite itself (alwaysOn): no on / off, no page of its own; it builds its parts of the Suite's page.
-- Its saved settings live under modules.RTSetup (the key is never renamed or reused again).
local M = Core:NewModule("RTSetup", {
  title = "RT Setup",
  description = "RoboTools Preferred TSM Settings in one click, setup sharing, and backups.",
  alwaysOn = true,
  schema = 1,
  migrations = {},
  profiles = false,
  defaults = { global = { saves = {} }, profile = {} },
})
ns.RTSetup = M

M.FORMAT = 1 -- the snapshot layout; bump with a SNAPSHOT_MIGRATIONS entry when it changes
M.MAX_SAVES = 5
M.REPORT_DELAY = 5 -- seconds after login before the "applied / restored" line (TSM's own login lines come first)
M.PREFERRED = "RoboTools Preferred TSM Settings" -- what the built-in setup (Data.lua) is called everywhere
M.FIELDS = { "sources", "sourceFormats", "groups", "items", "operations", "gatheringSources" }
M.REQUIRED = { sources = true, groups = true, items = true, operations = true } -- no Apply / Restore without these
M.FIELD_NAMES = {
  sources = "custom sources", sourceFormats = "custom source formats", groups = "groups", items = "group items",
  operations = "operations", gatheringSources = "gathering source order",
}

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

-- TSM's saved-data version (nil when TSM isn't loaded)
function M.DBVersion()
  local db = TSMDB()
  return db and tonumber(db._version) or nil
end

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
  if not db then return nil, "TradeSkillMaster isn't loaded." end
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
  if not profileKey then return nil, "TSM didn't say which profile is active." end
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
  if not db then return false, "TradeSkillMaster isn't loaded." end
  for _, field in ipairs(M.FIELDS) do
    if M.REQUIRED[field] then
      local key, why = M.Key(field)
      if not key then return false, why end
      if type(db[key]) ~= "table" then
        local builtFor = ns.RTSetupData and ns.RTSetupData.tsmVersion or TSM.BUILT_FOR
        return false, ("TSM doesn't keep its %s where this version expects (built for TSM %s). Nothing was changed; "
          .. "use the guide instead."):format(M.FIELD_NAMES[field], builtFor)
      end
    end
  end
  return true
end

-- ============================================================================
-- Comparing
-- ============================================================================

-- Whether two values are the same, tables compared by what's in them (at every depth)
local function Same(a, b)
  if type(a) ~= type(b) then return false end
  if type(a) ~= "table" then return a == b end
  for key, value in pairs(a) do
    if not Same(value, b[key]) then return false end
  end
  for key in pairs(b) do
    if a[key] == nil then return false end
  end
  return true
end
M.Same = Same

-- A setup's group as it lands on yours when merging (Apply): its operations for every module it ships
-- operations for; for a module it ships none for (Mailing: those name your own characters), yours stay.
-- A group is { [TSM module] = the operations assigned to it }. shippedOperations = the setup's operations by
-- module.
local function MergedGroup(theirs, mine, shippedOperations)
  if type(theirs) ~= "table" then return theirs end
  local merged = Core.Copy(theirs)
  if type(mine) == "table" then
    for module, assigned in pairs(mine) do
      if shippedOperations[module] == nil then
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
  -- Settings: only the allow-listed ones this TSM has, kept the same way (the ones Write's Put would write)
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

-- ============================================================================
-- Saves: your own setup, kept in the Suite's saved settings
-- ============================================================================

-- Now, in UTC, to the second: "2026-12-01 18:13:45 UTC" (a backup's name and every snapshot's date)
function M.Stamp()
  return date and (date("!%Y-%m-%d %H:%M:%S") .. " UTC") or "?"
end

-- A snapshot of your current TSM setup: the same parts and settings the Preferred settings have
function M.Capture()
  local db = TSMDB() or {}
  local snapshot = { format = M.FORMAT, date = M.Stamp(), tsmVersion = M.TSMVersion(),
    tsmDBVersion = M.DBVersion(), fields = { settings = {} } }
  for _, field in ipairs(M.FIELDS) do
    local key = M.Key(field)
    if key and db[key] ~= nil then snapshot.fields[field] = Core.Copy(db[key]) end
  end
  for setting in pairs(M.SETTING_NAMES) do
    local key = M.Key(setting)
    if key and db[key] ~= nil then
      local value = db[key]
      snapshot.fields.settings[setting] = type(value) == "table" and Core.Copy(value) or value
    end
  end
  return snapshot
end

-- Too many saves: the oldest automatic one goes first, else the oldest. Never the newest (index 1): that's
-- the one just made, and an Apply / Restore counts on it being there.
local function Trim(saves)
  while #saves > M.MAX_SAVES do
    local oldestAutomatic
    for index = #saves, 2, -1 do
      if saves[index].auto then oldestAutomatic = index break end
    end
    table.remove(saves, oldestAutomatic or #saves)
  end
end

-- Saves the current TSM setup, named for when it was made (UTC, to the second; Rename changes it).
-- auto = made before an Apply / Restore (those go first when there are too many).
function M.Save(auto)
  local save = M.Capture()
  save.label = save.date
  save.auto = auto and true or nil
  save.profile = M.Profile()
  local saves = M.db.global.saves
  table.insert(saves, 1, save)
  Trim(saves)
  return save
end

-- Where a save sits in the list right now, or nil once it's gone. The list shifts as backups are made and
-- deleted, so anything that asks first (a popup) holds on to the save itself and looks its spot up after.
function M.SaveIndex(save)
  for index, existing in ipairs(M.db.global.saves) do
    if existing == save then return index end
  end
end

function M.Delete(index)
  table.remove(M.db.global.saves, index)
end

function M.Rename(index, label)
  local save = M.db.global.saves[index]
  label = strtrim(label or "")
  if save and label ~= "" then save.label = label end
end

-- The newest save's TSM version when it differs from the installed one (TSM was updated since), else nil
function M.TSMChangedSince()
  local newest = M.db.global.saves[1]
  if newest and newest.tsmVersion and newest.tsmVersion ~= M.TSMVersion() then return newest.tsmVersion end
end

-- ============================================================================
-- Writing into TSM
-- ============================================================================

-- Notes in the report that something wasn't written, and why (said in chat after the reload). Saved as
-- { name, why }.
local function Skip(report, name, why)
  report.skipped[#report.skipped + 1] = { name, why }
end

-- Writes one value at TSM's key when it fits what's there now (same kind of value). report.skipped gets why not.
local function Put(db, key, value, name, report)
  local current = db[key]
  if current == nil then
    Skip(report, name, "this TSM doesn't have it")
    return false
  end
  if type(current) ~= type(value) then
    Skip(report, name, "this TSM keeps it differently")
    return false
  end
  db[key] = type(value) == "table" and Core.Copy(value) or value
  return true
end

-- Copies a snapshot in. merge = true (Preferred / imported): adds and replaces entries, never removes yours.
-- merge = false (restoring a save): every part becomes exactly what was saved.
-- profile = the TSM profile its per-profile parts go into (the active one when left out).
local function Write(snapshot, merge, report, profile)
  local db = TSMDB()
  local theirs = snapshot.fields
  for _, field in ipairs(M.FIELDS) do
    local value, name = theirs[field], M.FIELD_NAMES[field]
    local key, why = M.Key(field, profile)
    if value == nil then
      -- not in this snapshot: nothing to do
    elseif not key then
      Skip(report, name, why)
    elseif not merge or field == "gatheringSources" then
      Put(db, key, value, name, report)
    elseif type(db[key]) ~= "table" then
      Skip(report, name, "this TSM keeps it differently")
    elseif field == "operations" then
      local myOperations = db[key]
      for module, operations in pairs(value) do
        if type(myOperations[module]) ~= "table" then
          Skip(report, module .. " operations", "this TSM doesn't have that module")
        else
          for operationName, operation in pairs(operations) do
            myOperations[module][operationName] = Core.Copy(operation)
          end
        end
      end
    elseif field == "groups" then
      local myGroups, shippedOperations = db[key], theirs.operations or {}
      for path, group in pairs(value) do myGroups[path] = MergedGroup(group, myGroups[path], shippedOperations) end
    else
      local mine = db[key]
      for entryKey, entry in pairs(value) do
        mine[entryKey] = type(entry) == "table" and Core.Copy(entry) or entry
      end
    end
  end
  -- Only the allow-listed settings are ever written, whatever a snapshot (or an import string) holds
  for setting, value in pairs(theirs.settings or {}) do
    local key = M.SETTING_NAMES[setting] and M.Key(setting)
    if key then Put(db, key, value, M.SettingName(setting), report) end
  end
end

-- Copies a setup in, after backing yours up. Returns true, or false + why. The caller reloads the UI.
--   * The Preferred settings (no snapshot given) go into their own TSM profile (M.PREFERRED_PROFILE, made the
--     first time), so the profile the player is on isn't touched; applying them again only tops that profile up.
--   * An imported setup (snapshot = M.imported) goes into the active profile.
-- Either way every character on the account is then moved to that profile, once. Custom sources and TSM's
-- settings are account-wide, whatever the profile.
function M.Apply(snapshot)
  local isPreferred = snapshot == nil
  local profile = M.TargetProfile(snapshot)
  snapshot = M.UpgradeSnapshot(snapshot or ns.RTSetupData)
  if not snapshot then return false, "That setup can't be read by this version." end
  local ok, why = M.Check()
  if not ok then return false, why end
  local label = isPreferred and M.PREFERRED or ("\"" .. tostring(snapshot.label or "?") .. "\"")
  M.Save(true)
  if isPreferred then
    local prepared, whyNot = PreparePreferredProfile()
    if not prepared then return false, whyNot end
  end
  local report = { what = "applied", label = label, skipped = {} }
  Write(snapshot, true, report, profile)
  if isPreferred then M.db.global.applied = { date = snapshot.date, at = time and time() or 0 } end
  M.SetAccountProfile(profile or M.Profile()) -- every character on the account moves to this profile, once
  M.db.global.report = report
  return true
end

-- Puts a save back exactly, after saving the current setup. Returns true, or false + why. The caller reloads.
function M.Restore(index)
  local save = M.db.global.saves[index]
  local snapshot = save and M.UpgradeSnapshot(save)
  if not snapshot then return false, "That save can't be read by this version." end
  local ok, why = M.Check()
  if not ok then return false, why end
  local label = save.label
  M.Save(true)
  local report = { what = "restored", label = label, skipped = {} }
  Write(snapshot, false, report)
  M.db.global.report = report
  return true
end

-- After the reload: one line saying what was done, naming anything skipped
function M.SayReport()
  local report = M.db.global.report
  if type(report) ~= "table" then return end
  M.db.global.report = nil
  local line = (report.what == "restored" and "Restored \"%s\"." or "Applied %s."):format(tostring(report.label))
  if type(report.skipped) == "table" and #report.skipped > 0 then
    local parts = {}
    for _, skipped in ipairs(report.skipped) do
      local name, why = skipped[1], skipped[2]
      parts[#parts + 1] = ("%s (%s)"):format(tostring(name), tostring(why))
    end
    line = line .. " Skipped: " .. table.concat(parts, ", ") .. "."
  end
  M:Print(line)
end

-- ============================================================================
-- One TSM profile for the whole account. TSM keeps groups and operations per profile and lets each
-- character pick its own, so a character on another profile sees other groups (an RT Group Picker move on a main
-- didn't show on a bank alt). Price sources aren't affected: AuctionDB follows the realm you're on.
-- ============================================================================

-- Every TSM profile's name, for the page's dropdown
M.TSMProfiles = TSM.Profiles

-- The TSM profile every character on the account uses, or nil when each keeps its own
function M.AccountProfile()
  local name = M.db.global.accountProfile
  return type(name) == "string" and name ~= "" and name or nil
end

-- Which pick of the account profile this is (see global.profilePick)
local function ProfilePick()
  return tonumber(M.db.global.profilePick) or 1
end

-- character key -> the pick it was last put on the account profile for
local function PicksApplied()
  local global = M.db.global
  if type(global.pickApplied) ~= "table" then global.pickApplied = {} end
  return global.pickApplied
end

-- Sets it (nil or "" = each character keeps its own, remembered as picked so login never fills it in). A
-- profile is a new pick: every character moves to it once, the next time it logs in.
function M.SetAccountProfile(name)
  local profile = type(name) == "string" and name ~= "" and name or false
  M.db.global.accountProfile = profile
  if profile then M.db.global.profilePick = ProfilePick() + 1 end
end

-- A setup applied before the account profile existed: take the profile of the newest automatic backup (made
-- by that Apply, in the profile it went into) when TSM still has it. Only when it was never set at all.
function M.AdoptAccountProfile()
  if M.db.global.accountProfile ~= nil or not M.db.global.applied then return end
  local tsmHasProfile = {}
  for _, name in ipairs(TSM.Profiles()) do tsmHasProfile[name] = true end
  for _, save in ipairs(M.db.global.saves) do -- (newest first)
    if save.auto and type(save.profile) == "string" then
      if tsmHasProfile[save.profile] then M.db.global.accountProfile = save.profile end
      return
    end
  end
end

-- Puts this character on the account's TSM profile when it's on another one, saying so in one line. Once per
-- pick: a character already moved over for this pick stays on whatever profile the player picked in TSM since.
-- Returns what happened: "off" / "same" / "kept" (the player's own pick in TSM) / "switched" / "missing" (the
-- profile was renamed or deleted) / "failed". quiet = the caller says it in its own line (a switch that worked
-- isn't announced here; one that didn't still is).
---@param quiet boolean|nil
function M.KeepAccountProfile(quiet)
  local accountProfile = M.AccountProfile()
  if not accountProfile then return "off" end
  local current = M.Profile()
  if not current then return "failed" end -- (TSM isn't loaded)
  local character, pick, picksApplied = Core.CharacterKey(), ProfilePick(), PicksApplied()
  if current == accountProfile then
    picksApplied[character] = pick
    return "same"
  end
  if (tonumber(picksApplied[character]) or 0) >= pick then return "kept" end
  local exists = false
  for _, name in ipairs(TSM.Profiles()) do
    if name == accountProfile then exists = true break end
  end
  if not exists then
    M:Print(("TSM profile \"%s\" isn't there anymore, so this character stays on \"%s\". Pick one under "
      .. "TSM profile on the RoboTools: TSM Enhancement Suite page."):format(accountProfile, current))
    return "missing"
  end
  local ok, why = TSM.SetProfile(accountProfile)
  if not ok then
    M:Print(("Couldn't switch TSM to profile \"%s\": %s"):format(accountProfile, tostring(why)))
    return "failed"
  end
  picksApplied[character] = pick
  if not quiet then
    M:Print(("Switched TSM to profile \"%s\", same as your other characters."):format(accountProfile))
  end
  return "switched"
end

-- ============================================================================
-- Sharing: export your setup as a string, import someone else's
--
-- A string is "RTQS:<format>:<D or R>:<payload>~<checksum>". The payload is the snapshot in our own little
-- text format (below), compressed with the LibDeflate copy TSM already loads (D) or as-is when it isn't there
-- (R). The checksum (8 hex digits over everything before the ~) catches a string that was cut off or mangled
-- in a paste; strings from 1.3.0 / 1.3.1 have none and still import.
-- Imported strings come from other people, so they're never run as code: a strict parser reads only
-- tables, strings, numbers and true / false, with size and depth limits, and the result is checked part by
-- part before anything is shown or written. Only the allow-listed settings can ever be written (see Write).
-- (The checksum is no lock: anyone can work one out. The parser and the allow-list are what keep a made-up
-- string from doing harm.)
-- What the player is told when a string is refused never describes the format.
-- ============================================================================

local PREFIX = "RTQS"
local CHECK_MARK = "~" -- between the string and its checksum (never in a D payload; the last 9 characters)
local NOT_VALID = "That isn't a valid setup string."
local DAMAGED = "That setup string is damaged. Copy the whole string and try again."
local MAX_STRING = 4 * 1024 * 1024 -- characters in a pasted string
local MAX_DEPTH = 12 -- tables inside tables, when reading a pasted string
-- TSM's modules whose operations a setup carries (Mailing's are left out: they name your characters)
M.OPERATION_MODULES = {
  Auctioning = true, Crafting = true, Shopping = true, Sniper = true, Vendoring = true, Warehousing = true,
}

-- An Adler-32 style checksum as 8 hex digits (plain arithmetic: Lua 5.1 has no bit operations): a running
-- sum of the bytes, and a running sum of those sums, both kept under ADLER_MODULUS (Adler-32's own number,
-- the largest prime below 65536)
local ADLER_MODULUS = 65521
local function Checksum(text)
  local byteSum, sumOfSums = 1, 0
  for position = 1, #text do
    byteSum = (byteSum + text:byte(position)) % ADLER_MODULUS
    sumOfSums = (sumOfSums + byteSum) % ADLER_MODULUS
  end
  return ("%04x%04x"):format(sumOfSums, byteSum)
end
M.Checksum = Checksum

-- Serializing: s<len>:<bytes>  n<number>;  T / F  { key value key value ... }
-- Each value's text is added to `pieces`, joined at the end.
local function Serialize(value, pieces)
  local valueType = type(value)
  if valueType == "string" then
    pieces[#pieces + 1] = "s" .. #value .. ":" .. value
  elseif valueType == "number" then
    pieces[#pieces + 1] = "n" .. ("%.17g"):format(value) .. ";" -- (17 digits: every number comes back exact)
  elseif valueType == "boolean" then
    pieces[#pieces + 1] = value and "T" or "F"
  elseif valueType == "table" then
    pieces[#pieces + 1] = "{"
    local keys = {}
    for key in pairs(value) do
      if type(key) == "string" or type(key) == "number" then keys[#keys + 1] = key end
    end
    -- (sorted, numbers before text, so the same setup always gives the same string)
    table.sort(keys, function(a, b)
      if type(a) == type(b) then return a < b end
      return type(a) == "number"
    end)
    for _, key in ipairs(keys) do
      Serialize(key, pieces)
      Serialize(value[key], pieces)
    end
    pieces[#pieces + 1] = "}"
  end
end

function M.Serialize(value)
  local pieces = {}
  Serialize(value, pieces)
  return table.concat(pieces)
end

-- Reads what Serialize wrote; nil + why on anything else
function M.Deserialize(text)
  local position, textLength = 1, #text -- position = the next character to read
  local function ReadValue(depth)
    if depth > MAX_DEPTH then error("nested too deep", 0) end
    local marker = text:sub(position, position) -- the first character says what kind of value follows
    if marker == "s" then
      local colon = text:find(":", position + 1, true)
      local length = colon and tonumber(text:sub(position + 1, colon - 1))
      if not length or length < 0 or length ~= math.floor(length) or colon + length > textLength then
        error("bad text", 0)
      end
      local value = text:sub(colon + 1, colon + length)
      position = colon + length + 1
      return value
    elseif marker == "n" then
      local semicolon = text:find(";", position + 1, true)
      local number = semicolon and tonumber(text:sub(position + 1, semicolon - 1))
      -- (number ~= number is only true for "not a number")
      if not number or number ~= number or number == math.huge or number == -math.huge then
        error("bad number", 0)
      end
      position = semicolon + 1
      return number
    elseif marker == "T" or marker == "F" then
      position = position + 1
      return marker == "T"
    elseif marker == "{" then
      position = position + 1
      local result = {}
      while text:sub(position, position) ~= "}" do
        if position > textLength then error("cut off", 0) end
        local key = ReadValue(depth + 1)
        if type(key) ~= "string" and type(key) ~= "number" then error("bad key", 0) end
        result[key] = ReadValue(depth + 1)
      end
      position = position + 1
      return result
    end
    error("unexpected data", 0)
  end
  local ok, valueOrError = pcall(ReadValue, 0)
  if not ok then return nil, valueOrError end
  if position ~= textLength + 1 then return nil, "extra data at the end" end
  return valueOrError
end

-- LibDeflate (the compression library TSM loads), or nil when it isn't there
local function Deflate()
  return LibStub and LibStub("LibDeflate", true) or nil
end

-- A copy of a snapshot that's safe to share: no Mailing operations (they name your characters), groups keep
-- no links to them, and every operation's player / realm ignore lists are emptied
function M.Shareable(snapshot)
  local shareable = Core.Copy(snapshot)
  local fields = shareable.fields
  local sharedOperations = {}
  for module, operations in pairs(fields.operations or {}) do
    if M.OPERATION_MODULES[module] then
      for _, operation in pairs(operations) do
        if type(operation) == "table" then
          if operation.ignorePlayer ~= nil then operation.ignorePlayer = {} end
          if operation.ignoreFactionrealm ~= nil then operation.ignoreFactionrealm = {} end
        end
      end
      sharedOperations[module] = operations
    end
  end
  fields.operations = sharedOperations
  for _, group in pairs(fields.groups or {}) do -- group = { [TSM module] = the operations assigned to it }
    if type(group) == "table" and type(group.Mailing) == "table" then
      group.Mailing = group.Mailing.override and { override = true } or {}
    end
  end
  shareable.auto, shareable.profile = nil, nil
  return shareable
end

-- Your current setup (the active TSM profile) as a string to share, or nil + why
function M.Export()
  local ok, why = M.Check()
  if not ok then return nil, why end
  local snapshot = M.Shareable(M.Capture())
  snapshot.label = (M.Profile() or "TSM") .. " setup"
  local text = M.Serialize(snapshot)
  local deflate = Deflate()
  local body -- everything before the checksum: "RTQS:<format>:<D or R>:<payload>"
  if deflate then
    local compressed = deflate:EncodeForPrint(deflate:CompressDeflate(text))
    if compressed then body = ("%s:%d:D:%s"):format(PREFIX, M.FORMAT, compressed) end
  end
  body = body or ("%s:%d:R:%s"):format(PREFIX, M.FORMAT, text)
  return body .. CHECK_MARK .. Checksum(body)
end

local MAX_LABEL_LENGTH, MAX_INFO_LENGTH = 60, 32 -- an imported setup's name; its date and TSM version

-- Keeps only what RT Setup can use from an imported snapshot, in the shapes it expects. Returns the
-- snapshot, or nil + why when there's nothing usable.
local function Clean(imported)
  if type(imported) ~= "table" or type(imported.fields) ~= "table" then
    return nil, "it isn't an RT Setup string"
  end
  local given = imported.fields
  -- A copy of `map` with only the entries whose key and value pass their checks (nil when it isn't a table)
  local function OnlyValid(map, keyIsValid, valueIsValid)
    if type(map) ~= "table" then return nil end
    local valid = {}
    for key, value in pairs(map) do
      if keyIsValid(key) and valueIsValid(value) then valid[key] = value end
    end
    return valid
  end
  local function IsString(value) return type(value) == "string" end
  local function IsTable(value) return type(value) == "table" end
  local clean = {
    format = tonumber(imported.format) or 1,
    date = tostring(imported.date or "?"):sub(1, MAX_INFO_LENGTH),
    label = tostring(imported.label or "Imported setup"):sub(1, MAX_LABEL_LENGTH),
    tsmVersion = tostring(imported.tsmVersion or "?"):sub(1, MAX_INFO_LENGTH),
    tsmDBVersion = tonumber(imported.tsmDBVersion),
    fields = {},
  }
  local kept = clean.fields
  kept.sources = OnlyValid(given.sources, IsString, IsString)
  kept.sourceFormats = OnlyValid(given.sourceFormats, IsString, IsString)
  kept.groups = OnlyValid(given.groups, IsString, IsTable)
  -- Items: an item (or pet) string, in a group the setup itself has
  kept.items = OnlyValid(given.items,
    function(itemString) return type(itemString) == "string" and itemString:match("^[ip]:%d") ~= nil end,
    function(path) return type(path) == "string" and kept.groups ~= nil and kept.groups[path] ~= nil end)
  if type(given.operations) == "table" then
    kept.operations = {}
    for module, operations in pairs(given.operations) do
      if M.OPERATION_MODULES[module] and type(operations) == "table" then
        kept.operations[module] = OnlyValid(operations, IsString, IsTable)
      end
    end
  end
  if type(given.gatheringSources) == "table" then
    local gatheringSources = {}
    for _, source in ipairs(given.gatheringSources) do
      if type(source) == "string" then gatheringSources[#gatheringSources + 1] = source end
    end
    kept.gatheringSources = gatheringSources
  end
  kept.settings = OnlyValid(given.settings, function(setting) return M.SETTING_NAMES[setting] ~= nil end,
    function() return true end) or {}
  if not (kept.sources or kept.groups or kept.operations) then
    return nil, "it has no sources, groups or operations"
  end
  return clean
end

-- Reads a pasted string: the snapshot, or nil + why (in plain words)
function M.Decode(text)
  text = strtrim(text or "")
  if text == "" then return nil, "Paste a setup string first." end
  if #text > MAX_STRING then return nil, NOT_VALID end
  if not text:match("^" .. PREFIX .. ":%d+:[DR]:.") then return nil, NOT_VALID end
  -- The checksum, when the string has one (1.3.0 / 1.3.1 strings don't): a mismatch = cut off or mangled
  local body, checksum = text:match("^(.*)" .. CHECK_MARK .. "(%x%x%x%x%x%x%x%x)$")
  if body then
    if Checksum(body) ~= checksum:lower() then return nil, DAMAGED end
    text = body
  end
  -- kind: "D" = the payload is compressed, "R" = it's the plain serialized text
  local format, kind, payload = text:match("^" .. PREFIX .. ":(%d+):([DR]):(.+)$")
  if tonumber(format) > M.FORMAT then
    return nil, "That setup string comes from a newer RoboTools: TSM Enhancement Suite. Update the addon, " ..
      "then import it."
  end
  if kind == "D" then
    local deflate = Deflate()
    if not deflate then return nil, "That setup string can't be read until TradeSkillMaster is loaded." end
    local compressed = deflate:DecodeForPrint(payload)
    payload = compressed and deflate:DecompressDeflate(compressed)
    if type(payload) ~= "string" then return nil, DAMAGED end
  end
  local imported = M.Deserialize(payload)
  if not imported then return nil, DAMAGED end
  imported.format = tonumber(format)
  local clean = Clean(imported)
  if not clean then return nil, NOT_VALID end
  local upgraded = M.UpgradeSnapshot(clean)
  if not upgraded then return nil, NOT_VALID end
  return upgraded
end

-- Reads a pasted string and keeps it, ready for the page's preview and Apply. true, or false + why.
function M.Import(text)
  local snapshot, why = M.Decode(text)
  if not snapshot then return false, why end
  M.imported = snapshot
  return true
end

-- ============================================================================
-- Start up
-- ============================================================================

-- (Its Apply sits right under Getting started on the Suite page, so it has no setup step of its own)
ns.Suite.AddCommand("setup", M, "RT Setup: open it (on the RoboTools: TSM Enhancement Suite page)",
  function() if M.page then M.page:Open() end end)

function M:OnEnable()
  M.AdoptAccountProfile()
  -- (next frame: TSM finishes its own login first, then it's switched before you open anything)
  if M.AccountProfile() then
    C_Timer.After(0, Core.Guard(M, "switching TSM to your account's profile", M.KeepAccountProfile))
  end
  if M.db.global.report then
    C_Timer.After(M.REPORT_DELAY, Core.Guard(M, "saying what RT Setup did", M.SayReport))
  end
end
