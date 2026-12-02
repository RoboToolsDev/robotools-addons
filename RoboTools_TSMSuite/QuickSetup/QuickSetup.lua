-- Quick Setup (RoboTools TSM Suite module): applies the RoboTools Preferred TSM Settings in one click (custom
-- sources, groups + items, operations, and the TSM settings the guide has you set), shares setups as export
-- strings, and keeps backups of your own setup (handy after a TSM update or before trying something new).
--
-- How it writes: TSM_API can't change sources, groups, operations or settings, so the change goes straight
-- into the table TSM saves (TradeSkillMasterDB), then the UI reloads so TSM loads it fresh. Same path as
-- Group Picker. Everything goes through one key map (below), so a TSM update that moves a key is one new map
-- entry, and every write checks the value fits what the installed TSM keeps there first.
-- The Preferred settings: QuickSetup/Data.lua (generated, never hand-edited).
-- Page: QuickSetup/Options.lua.

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM
local TSMDB, KEYS = TSM.DB, TSM.KEYS

-- ============================================================================
-- Saved settings: RoboTools_TSMSuiteDB.modules.QuickSetup (account-wide, like TSM's own setup)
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
--
-- A snapshot (Data.lua, and every save):
--   { format = FORMAT, date, tsmVersion, tsmDBVersion, fields = { sources, sourceFormats, groups, items,
--     operations = { [module] = { [name] = op } }, gatheringSources, settings = { ["namespace@key"] = value } } }
-- ============================================================================

-- Part of the Suite itself (alwaysOn): no on / off, no page of its own; it builds its parts of the Suite's page.
-- Its saved settings stay under modules.QuickSetup (the key is never renamed or reused).
local M = Core:NewModule("QuickSetup", {
  title = "Quick Setup",
  description = "RoboTools Preferred TSM Settings in one click, setup sharing, and backups.",
  alwaysOn = true,
  schema = 1,
  migrations = {},
  profiles = false,
  defaults = { global = { saves = {} }, profile = {} },
})
ns.QuickSetup = M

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

-- The settings Quick Setup copies, with readable names: every setting on TSM's settings pages that a friend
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

-- SNAPSHOT_MIGRATIONS[n](snap) upgrades a snapshot (a save, or an old Data.lua) to format n
local SNAPSHOT_MIGRATIONS = {}

-- The snapshot upgraded to this Suite's format, or nil if it's unreadable or from a newer Suite
function M.UpgradeSnapshot(snap)
  if type(snap) ~= "table" or type(snap.fields) ~= "table" then return nil end
  local from = tonumber(snap.format) or 1
  if from > M.FORMAT then return nil end
  for n = from + 1, M.FORMAT do
    if SNAPSHOT_MIGRATIONS[n] then SNAPSHOT_MIGRATIONS[n](snap) end
    snap.format = n
  end
  return snap
end

-- ============================================================================
-- Key map: where each part lives in TradeSkillMasterDB, by TSM's saved-data version
-- (TradeSkillMasterDB._version, which TSM bumps when it changes its layout). Newest first: a TSM update that
-- moves a key gets a new entry with minDB = the version it moved in, and older saves keep restoring.
-- The keys themselves live in Core/TSM.lua (TSM.KEYS), shared with the rest of the Suite.
--   scope "g" = global, "p" = the active TSM profile,
--   "ops" = TSM's "store operations globally" setting picks shared or per-profile operations.
-- ============================================================================

local KEY_MAPS = {
  { minDB = 0, -- checked against saved-data v155 (TSM 4.15.10)
    sources = { "g", KEYS.customSources },
    sourceFormats = { "g", KEYS.customFormats },
    groups = { "p", KEYS.groups },
    items = { "p", KEYS.groupItems },
    operations = { "ops" },
    gatheringSources = { "p", KEYS.gatheringSources },
    globalOps = KEYS.globalOperations,
    sharedOps = KEYS.sharedOperations,
    profileOps = KEYS.operations,
  },
}
M.KEY_MAPS = KEY_MAPS

-- TSM's saved-data version (nil when TSM isn't loaded)
function M.DBVersion()
  local db = TSMDB()
  return db and tonumber(db._version) or nil
end

M.TSMVersion = TSM.Version

local function KeyMap()
  local v = M.DBVersion() or 0
  for _, map in ipairs(KEY_MAPS) do
    if v >= map.minDB then return map end
  end
  return KEY_MAPS[#KEY_MAPS]
end

-- The active TSM profile's name, or nil
M.Profile = TSM.Profile

-- TSM's key for a part ("groups") or a setting ("namespace@key"), or nil + why not
function M.Key(field)
  local db = TSMDB()
  if not db then return nil, "TradeSkillMaster isn't loaded." end
  if field:find("@", 1, true) then return TSM.GlobalKey(field) end
  local map = KeyMap()
  local spec = map[field]
  if not spec then return nil, "this version doesn't know where TSM keeps it" end
  local scope, key = spec[1], spec[2]
  if scope == "ops" then
    if db[TSM.GlobalKey(map.globalOps)] then return TSM.GlobalKey(map.sharedOps) end
    scope, key = "p", map.profileOps
  end
  if scope == "g" then return TSM.GlobalKey(key) end
  local profileKey = TSM.ProfileKey(key)
  if not profileKey then return nil, "TSM didn't say which profile is active." end
  return profileKey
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
        local builtFor = ns.QuickSetupData and ns.QuickSetupData.tsmVersion or TSM.BUILT_FOR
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

local function Same(a, b)
  if type(a) ~= type(b) then return false end
  if type(a) ~= "table" then return a == b end
  for k, v in pairs(a) do
    if not Same(v, b[k]) then return false end
  end
  for k in pairs(b) do
    if a[k] == nil then return false end
  end
  return true
end
M.Same = Same

-- A setup's group as it lands on yours when merging (Apply): its operations for every module it ships
-- operations for; for a module it ships none for (Mailing: those name your own characters), yours stay.
-- shipped = the setup's operations by module.
local function MergedGroup(theirs, mine, shipped)
  if type(theirs) ~= "table" then return theirs end
  local out = Core.Copy(theirs)
  if type(mine) == "table" then
    for module, assigned in pairs(mine) do
      if shipped[module] == nil then out[module] = type(assigned) == "table" and Core.Copy(assigned) or assigned end
    end
  end
  return out
end

-- What applying `snap` would change in the current TSM (the same rules Write follows, so "nothing to change"
-- is only said when Apply would write nothing):
-- { sources = { new, replaced = { names } }, groups = { new, changed }, items = { new, moved }, operations = { new,
--   replaced = { "Auctioning: #Default", ... } }, settings = { changed = { "namespace@key", ... } }, gathering = bool,
--   total = changes in all }
function M.Preview(snap)
  local db = TSMDB() or {}
  local f = snap.fields
  local out = { sources = { new = 0, replaced = {} }, groups = { new = 0, changed = 0 }, items = { new = 0, moved = 0 },
    operations = { new = 0, replaced = {} }, settings = { changed = {} }, formats = 0, gathering = false, total = 0 }
  local function Cur(field)
    local key = M.Key(field)
    return key and type(db[key]) == "table" and db[key] or {}
  end
  local sources = Cur("sources")
  for name, value in pairs(f.sources or {}) do
    if sources[name] == nil then out.sources.new = out.sources.new + 1
    elseif sources[name] ~= value then out.sources.replaced[#out.sources.replaced + 1] = name end
  end
  table.sort(out.sources.replaced)
  local formats = Cur("sourceFormats")
  for name, value in pairs(f.sourceFormats or {}) do
    if formats[name] ~= value then out.formats = out.formats + 1 end
  end
  local groups = Cur("groups")
  local shipped = f.operations or {}
  for path, value in pairs(f.groups or {}) do
    if groups[path] == nil then
      out.groups.new = out.groups.new + 1
    elseif not Same(MergedGroup(value, groups[path], shipped), groups[path]) then
      out.groups.changed = out.groups.changed + 1 -- (its operations get replaced)
    end
  end
  local items = Cur("items")
  for item, path in pairs(f.items or {}) do
    if items[item] == nil then out.items.new = out.items.new + 1
    elseif items[item] ~= path then out.items.moved = out.items.moved + 1 end
  end
  local ops = Cur("operations")
  for module, list in pairs(f.operations or {}) do
    local mine = type(ops[module]) == "table" and ops[module] or {}
    for name, op in pairs(list) do
      if mine[name] == nil then
        out.operations.new = out.operations.new + 1
      elseif not Same(mine[name], op) then
        out.operations.replaced[#out.operations.replaced + 1] = module .. ": " .. name
      end
    end
  end
  table.sort(out.operations.replaced)
  -- Settings: only the allow-listed ones this TSM has, kept the same way (the ones Write's Put would write)
  for key, value in pairs(f.settings or {}) do
    local tsmKey = M.SETTING_NAMES[key] and M.Key(key)
    local cur = tsmKey and db[tsmKey]
    if cur ~= nil and type(cur) == type(value) and not Same(cur, value) then
      out.settings.changed[#out.settings.changed + 1] = key
    end
  end
  table.sort(out.settings.changed)
  out.gathering = f.gatheringSources ~= nil and not Same(Cur("gatheringSources"), f.gatheringSources)
  out.total = out.sources.new + #out.sources.replaced + out.formats + out.groups.new + out.groups.changed
    + out.items.new + out.items.moved + out.operations.new + #out.operations.replaced + #out.settings.changed
    + (out.gathering and 1 or 0)
  return out
end

-- Whether applying a setup would change anything in the current TSM: the Preferred settings (no snap given)
-- or an imported one. false too when the setup can't be read or TSM's saved data isn't as expected (M.Check).
function M.HasChanges(snap)
  local data = M.UpgradeSnapshot(snap or ns.QuickSetupData)
  return (data ~= nil and M.Check() and M.Preview(data).total > 0) and true or false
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
  local snap = { format = M.FORMAT, date = M.Stamp(), tsmVersion = M.TSMVersion(),
    tsmDBVersion = M.DBVersion(), fields = { settings = {} } }
  for _, field in ipairs(M.FIELDS) do
    local key = M.Key(field)
    if key and db[key] ~= nil then snap.fields[field] = Core.Copy(db[key]) end
  end
  for setting in pairs(M.SETTING_NAMES) do
    local key = M.Key(setting)
    if key and db[key] ~= nil then
      local v = db[key]
      snap.fields.settings[setting] = type(v) == "table" and Core.Copy(v) or v
    end
  end
  return snap
end

-- Too many saves: the oldest automatic one goes first, else the oldest. Never the newest (index 1): that's
-- the one just made, and an Apply / Restore counts on it being there.
local function Trim(saves)
  while #saves > M.MAX_SAVES do
    local drop
    for i = #saves, 2, -1 do
      if saves[i].auto then drop = i break end
    end
    table.remove(saves, drop or #saves)
  end
end

-- Saves the current TSM setup, named for when it was made (UTC, to the second; Rename changes it).
-- auto = made before an Apply / Restore (those go first when there are too many).
function M.Save(auto)
  local snap = M.Capture()
  snap.label = snap.date
  snap.auto = auto and true or nil
  snap.profile = M.Profile()
  local saves = M.db.global.saves
  table.insert(saves, 1, snap)
  Trim(saves)
  return snap
end

-- Where a save sits in the list right now, or nil once it's gone. The list shifts as backups are made and
-- deleted, so anything that asks first (a popup) holds on to the save itself and looks its spot up after.
function M.SaveIndex(save)
  for i, s in ipairs(M.db.global.saves) do
    if s == save then return i end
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

-- Writes one value at TSM's key when it fits what's there now (same kind of value). report.skipped gets why not.
local function Put(db, key, value, name, report)
  local cur = db[key]
  if cur == nil then
    report.skipped[#report.skipped + 1] = { name, "this TSM doesn't have it" }
    return false
  end
  if type(cur) ~= type(value) then
    report.skipped[#report.skipped + 1] = { name, "this TSM keeps it differently" }
    return false
  end
  db[key] = type(value) == "table" and Core.Copy(value) or value
  return true
end

-- Copies a snapshot in. merge = true (Preferred / imported): adds and replaces entries, never removes yours.
-- merge = false (restoring a save): every part becomes exactly what was saved.
local function Write(snap, merge, report)
  local db = TSMDB()
  local f = snap.fields
  for _, field in ipairs(M.FIELDS) do
    local value, name = f[field], M.FIELD_NAMES[field]
    local key, why = M.Key(field)
    if value == nil then
      -- not in this snapshot: nothing to do
    elseif not key then
      report.skipped[#report.skipped + 1] = { name, why }
    elseif not merge or field == "gatheringSources" then
      Put(db, key, value, name, report)
    elseif type(db[key]) ~= "table" then
      report.skipped[#report.skipped + 1] = { name, "this TSM keeps it differently" }
    elseif field == "operations" then
      local ops = db[key]
      for module, list in pairs(value) do
        if type(ops[module]) ~= "table" then
          report.skipped[#report.skipped + 1] = { module .. " operations", "this TSM doesn't have that module" }
        else
          for opName, op in pairs(list) do ops[module][opName] = Core.Copy(op) end
        end
      end
    elseif field == "groups" then
      local cur, shipped = db[key], f.operations or {}
      for path, group in pairs(value) do cur[path] = MergedGroup(group, cur[path], shipped) end
    else
      local cur = db[key]
      for k, v in pairs(value) do cur[k] = type(v) == "table" and Core.Copy(v) or v end
    end
  end
  -- Only the allow-listed settings are ever written, whatever a snapshot (or an import string) holds
  for setting, value in pairs(f.settings or {}) do
    local key = M.SETTING_NAMES[setting] and M.Key(setting)
    if key then Put(db, key, value, M.SettingName(setting), report) end
  end
end

-- Copies a setup into the active TSM profile, after backing yours up: the Preferred settings (no snap given)
-- or an imported one (snap = M.imported). Returns true, or false + why. The caller reloads the UI.
function M.Apply(snap)
  local preferred = snap == nil
  snap = M.UpgradeSnapshot(snap or ns.QuickSetupData)
  if not snap then return false, "That setup can't be read by this version." end
  local ok, why = M.Check()
  if not ok then return false, why end
  local label = preferred and M.PREFERRED or ("\"" .. tostring(snap.label or "?") .. "\"")
  M.Save(true)
  local report = { what = "applied", label = label, skipped = {} }
  Write(snap, true, report)
  if preferred then M.db.global.applied = { date = snap.date, at = time and time() or 0 } end
  M.db.global.accountProfile = M.Profile() -- every character on the account follows this profile from now on
  M.db.global.report = report
  return true
end

-- Puts a save back exactly, after saving the current setup. Returns true, or false + why. The caller reloads.
function M.Restore(index)
  local save = M.db.global.saves[index]
  local snap = save and M.UpgradeSnapshot(save)
  if not snap then return false, "That save can't be read by this version." end
  local ok, why = M.Check()
  if not ok then return false, why end
  local label = save.label
  M.Save(true)
  local report = { what = "restored", label = label, skipped = {} }
  Write(snap, false, report)
  M.db.global.report = report
  return true
end

-- After the reload: one line saying what was done, naming anything skipped
function M.SayReport()
  local r = M.db.global.report
  if type(r) ~= "table" then return end
  M.db.global.report = nil
  local line = (r.what == "restored" and "Restored \"%s\"." or "Applied %s."):format(tostring(r.label))
  if type(r.skipped) == "table" and #r.skipped > 0 then
    local parts = {}
    for _, s in ipairs(r.skipped) do parts[#parts + 1] = ("%s (%s)"):format(tostring(s[1]), tostring(s[2])) end
    line = line .. " Skipped: " .. table.concat(parts, ", ") .. "."
  end
  M:Print(line)
end

-- ============================================================================
-- One TSM profile for the whole account. TSM keeps groups and operations per profile and lets each
-- character pick its own, so a character on another profile sees other groups (a Group Picker move on a main
-- didn't show on a bank alt). Price sources aren't affected: AuctionDB follows the realm you're on.
-- ============================================================================

-- Every TSM profile's name, for the page's dropdown
M.TSMProfiles = TSM.Profiles

-- The TSM profile every character on the account uses, or nil when each keeps its own
function M.AccountProfile()
  local name = M.db.global.accountProfile
  return type(name) == "string" and name ~= "" and name or nil
end

-- Sets it (nil or "" = each character keeps its own, remembered as picked so login never fills it in)
function M.SetAccountProfile(name)
  M.db.global.accountProfile = type(name) == "string" and name ~= "" and name or false
end

-- A setup applied before the account profile existed: take the profile of the newest automatic backup (made
-- by that Apply, in the profile it went into) when TSM still has it. Only when it was never set at all.
function M.AdoptAccountProfile()
  if M.db.global.accountProfile ~= nil or not M.db.global.applied then return end
  local have = {}
  for _, name in ipairs(TSM.Profiles()) do have[name] = true end
  for _, save in ipairs(M.db.global.saves) do
    if save.auto and type(save.profile) == "string" then
      if have[save.profile] then M.db.global.accountProfile = save.profile end
      return
    end
  end
end

-- Puts this character on the account's TSM profile when it's on another one, saying so in one line.
-- Returns what happened: "off" / "same" / "switched" / "missing" (the profile was renamed or deleted) / "failed"
function M.KeepAccountProfile()
  local want = M.AccountProfile()
  if not want then return "off" end
  local current = M.Profile()
  if not current then return "failed" end -- (TSM isn't loaded)
  if current == want then return "same" end
  local exists = false
  for _, name in ipairs(TSM.Profiles()) do
    if name == want then exists = true break end
  end
  if not exists then
    M:Print(("TSM profile \"%s\" isn't there anymore, so this character stays on \"%s\". Pick one under "
      .. "TSM profile on the RoboTools TSM Suite page."):format(want, current))
    return "missing"
  end
  local ok, why = TSM.SetProfile(want)
  if not ok then
    M:Print(("Couldn't switch TSM to profile \"%s\": %s"):format(want, tostring(why)))
    return "failed"
  end
  M:Print(("Switched TSM to profile \"%s\", same as your other characters."):format(want))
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
M.OP_MODULES = {
  Auctioning = true, Crafting = true, Shopping = true, Sniper = true, Vendoring = true, Warehousing = true,
}

-- An Adler-32 style checksum as 8 hex digits (plain arithmetic: Lua 5.1 has no bit operations)
local function Checksum(s)
  local a, b = 1, 0
  for i = 1, #s do
    a = (a + s:byte(i)) % 65521
    b = (b + a) % 65521
  end
  return ("%04x%04x"):format(b, a)
end
M.Checksum = Checksum

-- Serializing: s<len>:<bytes>  n<number>;  T / F  { key value key value ... }
local function Serialize(v, out)
  local t = type(v)
  if t == "string" then
    out[#out + 1] = "s" .. #v .. ":" .. v
  elseif t == "number" then
    out[#out + 1] = "n" .. ("%.17g"):format(v) .. ";"
  elseif t == "boolean" then
    out[#out + 1] = v and "T" or "F"
  elseif t == "table" then
    out[#out + 1] = "{"
    local keys = {}
    for k in pairs(v) do
      if type(k) == "string" or type(k) == "number" then keys[#keys + 1] = k end
    end
    table.sort(keys, function(a, b)
      if type(a) == type(b) then return a < b end
      return type(a) == "number"
    end)
    for _, k in ipairs(keys) do
      Serialize(k, out)
      Serialize(v[k], out)
    end
    out[#out + 1] = "}"
  end
end

function M.Serialize(v)
  local out = {}
  Serialize(v, out)
  return table.concat(out)
end

-- Reads what Serialize wrote; nil + why on anything else
function M.Deserialize(s)
  local pos, len = 1, #s
  local function Value(depth)
    if depth > MAX_DEPTH then error("nested too deep", 0) end
    local c = s:sub(pos, pos)
    if c == "s" then
      local colon = s:find(":", pos + 1, true)
      local n = colon and tonumber(s:sub(pos + 1, colon - 1))
      if not n or n < 0 or n ~= math.floor(n) or colon + n > len then error("bad text", 0) end
      local str = s:sub(colon + 1, colon + n)
      pos = colon + n + 1
      return str
    elseif c == "n" then
      local semi = s:find(";", pos + 1, true)
      local n = semi and tonumber(s:sub(pos + 1, semi - 1))
      if not n or n ~= n or n == math.huge or n == -math.huge then error("bad number", 0) end
      pos = semi + 1
      return n
    elseif c == "T" or c == "F" then
      pos = pos + 1
      return c == "T"
    elseif c == "{" then
      pos = pos + 1
      local t = {}
      while s:sub(pos, pos) ~= "}" do
        if pos > len then error("cut off", 0) end
        local k = Value(depth + 1)
        if type(k) ~= "string" and type(k) ~= "number" then error("bad key", 0) end
        t[k] = Value(depth + 1)
      end
      pos = pos + 1
      return t
    end
    error("unexpected data", 0)
  end
  local ok, v = pcall(Value, 0)
  if not ok then return nil, v end
  if pos ~= len + 1 then return nil, "extra data at the end" end
  return v
end

local function Deflate()
  return LibStub and LibStub("LibDeflate", true) or nil
end

-- A copy of a snapshot that's safe to share: no Mailing operations (they name your characters), groups keep
-- no links to them, and every operation's player / realm ignore lists are emptied
function M.Shareable(snap)
  local out = Core.Copy(snap)
  local f = out.fields
  local ops = {}
  for module, list in pairs(f.operations or {}) do
    if M.OP_MODULES[module] then
      for _, op in pairs(list) do
        if type(op) == "table" then
          if op.ignorePlayer ~= nil then op.ignorePlayer = {} end
          if op.ignoreFactionrealm ~= nil then op.ignoreFactionrealm = {} end
        end
      end
      ops[module] = list
    end
  end
  f.operations = ops
  for _, modules in pairs(f.groups or {}) do
    if type(modules) == "table" and type(modules.Mailing) == "table" then
      modules.Mailing = modules.Mailing.override and { override = true } or {}
    end
  end
  out.auto, out.profile = nil, nil
  return out
end

-- Your current setup (the active TSM profile) as a string to share, or nil + why
function M.Export()
  local ok, why = M.Check()
  if not ok then return nil, why end
  local snap = M.Shareable(M.Capture())
  snap.label = (M.Profile() or "TSM") .. " setup"
  local text = M.Serialize(snap)
  local lib = Deflate()
  local body
  if lib then
    local packed = lib:EncodeForPrint(lib:CompressDeflate(text))
    if packed then body = ("%s:%d:D:%s"):format(PREFIX, M.FORMAT, packed) end
  end
  body = body or ("%s:%d:R:%s"):format(PREFIX, M.FORMAT, text)
  return body .. CHECK_MARK .. Checksum(body)
end

-- Keeps only what Quick Setup can use from an imported snapshot, in the shapes it expects. Returns the
-- snapshot, or nil + why when there's nothing usable.
local function Clean(snap)
  if type(snap) ~= "table" or type(snap.fields) ~= "table" then return nil, "it isn't a Quick Setup string" end
  local f = snap.fields
  local function Map(t, keyOk, valueOk)
    if type(t) ~= "table" then return nil end
    local out = {}
    for k, v in pairs(t) do
      if keyOk(k) and valueOk(v) then out[k] = v end
    end
    return out
  end
  local function IsString(v) return type(v) == "string" end
  local function IsTable(v) return type(v) == "table" end
  local clean = {
    format = tonumber(snap.format) or 1,
    date = tostring(snap.date or "?"):sub(1, 32),
    label = tostring(snap.label or "Imported setup"):sub(1, 60),
    tsmVersion = tostring(snap.tsmVersion or "?"):sub(1, 32),
    tsmDBVersion = tonumber(snap.tsmDBVersion),
    fields = {},
  }
  local c = clean.fields
  c.sources = Map(f.sources, IsString, IsString)
  c.sourceFormats = Map(f.sourceFormats, IsString, IsString)
  c.groups = Map(f.groups, IsString, IsTable)
  c.items = Map(f.items, function(k) return type(k) == "string" and k:match("^[ip]:%d") ~= nil end,
    function(v) return type(v) == "string" and c.groups ~= nil and c.groups[v] ~= nil end)
  if type(f.operations) == "table" then
    c.operations = {}
    for module, list in pairs(f.operations) do
      if M.OP_MODULES[module] and type(list) == "table" then c.operations[module] = Map(list, IsString, IsTable) end
    end
  end
  if type(f.gatheringSources) == "table" then
    local list = {}
    for _, v in ipairs(f.gatheringSources) do
      if type(v) == "string" then list[#list + 1] = v end
    end
    c.gatheringSources = list
  end
  c.settings = Map(f.settings, function(k) return M.SETTING_NAMES[k] ~= nil end, function() return true end) or {}
  if not (c.sources or c.groups or c.operations) then return nil, "it has no sources, groups or operations" end
  return clean
end

-- Reads a pasted string: the snapshot, or nil + why (in plain words)
function M.Decode(text)
  text = strtrim(text or "")
  if text == "" then return nil, "Paste a setup string first." end
  if #text > MAX_STRING then return nil, NOT_VALID end
  if not text:match("^" .. PREFIX .. ":%d+:[DR]:.") then return nil, NOT_VALID end
  -- The checksum, when the string has one (1.3.0 / 1.3.1 strings don't): a mismatch = cut off or mangled
  local body, sum = text:match("^(.*)" .. CHECK_MARK .. "(%x%x%x%x%x%x%x%x)$")
  if body then
    if Checksum(body) ~= sum:lower() then return nil, DAMAGED end
    text = body
  end
  local format, kind, payload = text:match("^" .. PREFIX .. ":(%d+):([DR]):(.+)$")
  if tonumber(format) > M.FORMAT then
    return nil, "That setup string comes from a newer RoboTools TSM Suite. Update the addon, then import it."
  end
  if kind == "D" then
    local lib = Deflate()
    if not lib then return nil, "That setup string can't be read until TradeSkillMaster is loaded." end
    local packed = lib:DecodeForPrint(payload)
    payload = packed and lib:DecompressDeflate(packed)
    if type(payload) ~= "string" then return nil, DAMAGED end
  end
  local snap = M.Deserialize(payload)
  if not snap then return nil, DAMAGED end
  snap.format = tonumber(format)
  local clean = Clean(snap)
  if not clean then return nil, NOT_VALID end
  local upgraded = M.UpgradeSnapshot(clean)
  if not upgraded then return nil, NOT_VALID end
  return upgraded
end

-- Reads a pasted string and keeps it, ready for the page's preview and Apply. true, or false + why.
function M.Import(text)
  local snap, why = M.Decode(text)
  if not snap then return false, why end
  M.imported = snap
  return true
end

-- ============================================================================
-- Start up
-- ============================================================================

-- (Its Apply sits right under Getting started on the Suite page, so it has no setup step of its own)
ns.Suite.AddCommand("setup", M, "Quick Setup: open it (on the RoboTools TSM Suite page)",
  function() if M.page then M.page:Open() end end)

function M:OnEnable()
  M.AdoptAccountProfile()
  -- (next frame: TSM finishes its own login first, then it's switched before you open anything)
  if M.AccountProfile() then
    C_Timer.After(0, Core.Guard(M, "switching TSM to your account's profile", M.KeepAccountProfile))
  end
  if M.db.global.report then
    C_Timer.After(M.REPORT_DELAY, Core.Guard(M, "saying what Quick Setup did", M.SayReport))
  end
end
