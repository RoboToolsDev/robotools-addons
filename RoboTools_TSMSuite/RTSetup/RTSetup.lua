--[[
  RT Setup: puts the RoboTools Preferred TSM Settings into TSM, shares setups as text, and keeps backups of TSM's.
  TSM_API can't change any of it, so a setup is written into TSM's saved data and the UI reloads.
]]

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

--[[
  Saved settings, account-wide
  global.backupsToMove: { entries, lastNumber }, the old list of backups, until login moves it to Core.Backups
  global.applied: what the last Apply of the Preferred settings wrote. An imported setup leaves it alone
    date: the Preferred settings' version
    at: when, from time()
    mode: M.MODE_ADD or M.MODE_FRESH
    profile: the TSM profile it went into
    isOurs: whether RoboTools made that profile, whatever its name is now
  global.report: what a write did, said in chat once after the reload
    what: "applied", "updated", "restored", or "refused" with did and why
    skipped: { { name, why }, ... }
    label, profile, copied: what was written, the TSM profile it went into, and the one copied into it first
    mode: the rules it went by, not the choice. nil for an imported setup
    removed, keptSources: our old sources taken out, and the player's same-named ones that stayed
    renamed: our groups made with the (RT) tag
  global.accountProfile: the TSM profile every character uses, false when each keeps its own, nil when never set
  global.profilePick: the number of its latest pick, one higher each time. nil counts as 1
  global.pickApplied: { [character key] = the pick it was last moved for }

  A setup, called a snapshot: { format, date, tsmVersion, tsmDBVersion, fields }
  fields: the parts in M.FIELDS, and settings = { ["namespace@key"] = value }

  A backup is a snapshot on Core.Backups' setup shelf, with more on it
    label, number: what it's called. One of a kind has no number when an older version made it
    auto: made by itself before an Apply, a Restore or group moves. Update TSM's isn't marked
    profile: the TSM profile it came from
    kind: "moves", "groups", "removed" or "joined" (Core/Engine/Backups.lua), "reset" for an older version's
    groupData: what RoboTools kept for that profile's groups. An older backup has none
    roboTools: every module's settings, in an older version's backup. Never read
]]

local PREFERRED_PROFILE = Core.Config.PREFERRED_PROFILE
-- Start fresh's profile up to 2.2. Only migration 3 names it, since it's the player's data now
local FIRST_PROFILE = "RoboTools Default"
local MODE_ADD, MODE_FRESH = "add", "fresh" -- Keep my TSM groups, and Start fresh

--- Check whether a save is a plain backup, not one of a kind or with a name of its own
local function IsPlain(save)
  return type(save) == "table" and save.kind == nil and save.label == save.date
end

-- These run on a new install too, before saved.global is made, so each one checks for it
local migrations = {
  -- Every plain backup gets its number for good, oldest first. It was the spot in the list before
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
  -- What was applied says which choice and into which profile. Before this, there was only a fresh start
  [3] = function(saved)
    local lastApply = type(saved.global) == "table" and saved.global.applied
    if type(lastApply) ~= "table" or lastApply.mode ~= nil then
      return
    end

    lastApply.mode = MODE_FRESH
    lastApply.profile = lastApply.profile or FIRST_PROFILE
  end,
  -- The mark of a button that's gone. Never reuse the key
  [4] = function(saved)
    if type(saved.global) == "table" then
      saved.global.catalogApplied = nil
    end
  end,
  -- The backups get a saved table of their own, and login moves them there (Saves.lua). Never reuse these two keys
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

-- Part of the Suite itself: always on, with no page of its own
local M = Core:NewModule("RTSetup", {
  title = "RT Setup",
  description = Core.Config.PREFERRED_SETUP .. " in one click, and backups of your TSM setup.",
  alwaysOn = true,
  schema = 5,
  migrations = migrations,
  profiles = false,
  defaults = { global = {}, profile = {} },
  -- What a Reset leaves alone: backups waiting to move, what was applied, the account's TSM profile, an unsaid report
  keepGlobal = { Core.Backups.WAITING_KEY, "applied", "accountProfile", "profilePick", "pickApplied", "report" },
})
ns.RTSetup = M

--- Settings

M.FORMAT = 1 -- the snapshot's layout. A new one needs a SNAPSHOT_MIGRATIONS entry
M.MAX_SAVES = 5
-- The kind of the backup made before group moves. One is kept, and it doesn't count in MAX_SAVES
M.MOVES_KIND = Core.Backups.MOVES_KIND
M.MODE_ADD, M.MODE_FRESH = MODE_ADD, MODE_FRESH
-- The name our TSM profile is made under. The player can rename it in TSM, so M.GetTargetProfile says what it is now
M.PREFERRED_PROFILE = PREFERRED_PROFILE

local APP_HELPER = "TradeSkillMaster_AppHelper" -- comes with TSM's Desktop App, and brings TSM its prices
M.APP_HELPER_TEXT = "TSM's App Helper isn't loaded, so TSM has no auction house prices and RoboTools can't "
  .. "suggest Post Auction or Disenchant. Get the TSM Desktop App at tradeskillmaster.com, add your realm in it, "
  .. "then restart WoW."
-- The same in chat, at every login until it's there
local APP_HELPER_LINE = "No TSM App Helper, so no auction prices: Post Auction and Disenchant can't be suggested. "
  .. "/rts opt shows how to get it."
-- What the built-in setup is called, for the UI files
M.PREFERRED = Core.Config.PREFERRED_SETUP
M.FIELDS = { "sources", "sourceFormats", "groups", "items", "operations", "gatheringSources" }
M.REQUIRED = { sources = true, groups = true, items = true, operations = true } -- no Apply or Restore without these
M.FIELD_NAMES = {
  sources = "custom sources",
  sourceFormats = "custom source formats",
  groups = "groups",
  items = "group items",
  operations = "operations",
  gatheringSources = "gathering source order",
}

-- The only TSM settings a setup ever holds or writes. The script that makes Data.lua reads this list too
M.SETTING_NAMES = {
  -- Tooltips. enabled is the master switch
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

-- The settings that are never copied, and why. A TSM setting on neither list fails a test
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

-- SNAPSHOT_MIGRATIONS[n](snapshot) upgrades a snapshot to format n
local SNAPSHOT_MIGRATIONS = {}

-- Made again only when a lever changes
local preferredSetup = { key = nil, setup = nil }

--- What the module offers

-- The version of TSM's saved data (nil when TSM isn't loaded), and TSM's own
M.GetDBVersion = TSM.GetDBVersion
M.GetTSMVersion = TSM.GetVersion

-- The active TSM profile's name, or nil
M.GetProfile = TSM.GetProfile

function M.GetSettingName(key)
  return M.SETTING_NAMES[key] or key
end

--- Check whether TSM's App Helper is loaded. Without it TSM has no auction house prices
function M.HasAppHelper()
  return Core.IsAddOnLoaded(APP_HELPER)
end

--- Check that TSM's saved data looks the way this version expects. When it doesn't, nothing may be written
function M.CanUseTSMData()
  if not TSM.HasSavedData() then
    return false, TSM.WHY_NO_TSM
  end

  for _, field in ipairs(M.FIELDS) do
    if M.REQUIRED[field] then
      local value, reason = TSM.GetSetupPart(field)
      if reason then
        return false, reason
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

--- Check that the groups linked accounts share don't stand in a write's way: they do while they're still coming in
---@param isPreferred boolean|nil whether it's an Apply of the Preferred settings, which goes into our own TSM profile
---@return boolean ok, string|nil reason
function M.CanChangeGroups(isPreferred)
  local reason = Core.SharedGroups.GetWriteRefusal(isPreferred and M.GetTargetProfile() or nil)
  return reason == nil, reason
end

--- Check whether a choice would change anything in TSM. No mode means Start fresh
---@param mode string|nil
---@return boolean
function M.CanApplyPreferred(mode)
  if not M.CanUseTSMData() or not M.CanChangeGroups(true) then
    return false
  end
  return M.HasChanges(nil, mode) and true or false
end

--- Get the choice the setup starts on: the one last applied, or Keep my TSM groups
---@return string
function M.GetChoice()
  local lastApply = M.db.global.applied
  local mode = type(lastApply) == "table" and lastApply.mode
  if mode == MODE_ADD or mode == MODE_FRESH then
    return mode
  end

  return MODE_ADD
end

--- Check whether the Preferred settings were last applied into a profile that isn't ours, as 2.2 and before did
---@return boolean
function M.WasAppliedElsewhere()
  local lastApply = M.db.global.applied
  return type(lastApply) == "table" and lastApply.profile ~= PREFERRED_PROFILE and not lastApply.isOurs
end

--- Check whether a newer version of the Preferred settings is out, and would change something in TSM
---@return boolean
function M.IsNewerThanApplied()
  local lastApply, preferredData = M.db.global.applied, ns.RTSetupData
  if type(lastApply) ~= "table" or type(preferredData) ~= "table" or lastApply.date == preferredData.date then
    return false
  end
  return M.HasChanges(nil, M.GetChoice()) and true or false
end

--- Make a text of the levers' values, which changes whenever one does
local function BuildLeverKey(levers)
  local values = {}
  for index, lever in ipairs(Core.Levers.LIST) do
    values[index] = tostring(levers[lever.name])
  end
  return table.concat(values, ",")
end

--- Build a copy of Data.lua's setup with the short list of custom sources made from these levers
local function BuildSetupFromLevers(preferredData, levers)
  local setup, fields = {}, {}
  for field, value in pairs(preferredData) do setup[field] = value end
  for field, value in pairs(preferredData.fields) do fields[field] = value end

  local Logic = Core.Logic
  fields.sources, fields.sourceFormats = Logic.Generate.WriteShortList(levers), {}
  for name in pairs(fields.sources) do
    fields.sourceFormats[name] = Logic.Formulas.FORMATS[name] or "gold"
  end

  setup.fields, setup.levers, setup.shipped = fields, levers, nil
  return setup
end

--- Get the Preferred settings: Data.lua's setup, its custom sources made from the levers. Read it, never change it
---@return table|nil
function M.GetPreferred()
  local preferredData = ns.RTSetupData
  if type(preferredData) ~= "table" or type(preferredData.fields) ~= "table" then
    return preferredData
  end

  local levers = Core.Levers.GetValues()
  local key = BuildLeverKey(levers)
  if preferredSetup.key ~= key then
    preferredSetup.key, preferredSetup.setup = key, BuildSetupFromLevers(preferredData, levers)
  end

  return preferredSetup.setup
end

--- Check whether a setup is the Preferred settings, by the table itself, not by what it says
---@param snapshot table|nil
---@return boolean
function M.IsPreferred(snapshot)
  return snapshot ~= nil and snapshot == preferredSetup.setup
end

--- Upgrade a snapshot to this version's format, or return nil when it's unreadable or from a newer one
function M.UpgradeSnapshot(snapshot)
  if type(snapshot) ~= "table" or type(snapshot.fields) ~= "table" then
    return nil
  end

  local snapshotFormat = tonumber(snapshot.format) or 1
  if snapshotFormat > M.FORMAT then
    return nil
  end

  for format = snapshotFormat + 1, M.FORMAT do
    if SNAPSHOT_MIGRATIONS[format] then
      SNAPSHOT_MIGRATIONS[format](snapshot)
    end

    snapshot.format = format
  end

  return snapshot
end

--- Make our TSM profile, empty, if TSM doesn't have it yet. Returns true, or false and why
local function PreparePreferredProfile()
  return TSM.CreateSetupProfile(M.PREFERRED_PROFILE)
end

-- What the module's other files share. Compare.lua and Plan.lua add theirs
M.setupParts = { PreparePreferredProfile = PreparePreferredProfile }

--- Start up

--- Finish last session's moves, keep the account's TSM profile, and add the login lines
function M:OnEnable()
  -- Last session's group moves are TSM's now, RT Group Picker on or off. Asking twice is safe
  TSM.StartMoves()
  M.AdoptAccountProfile()

  -- On the next frame, once TSM has finished its own login
  local hasSwitched = false
  if M.GetAccountProfile() then
    C_Timer.After(
      0,
      Core.Guard(M, "switching TSM to your account's profile", function()
        hasSwitched = M.KeepAccountProfile(true) == "switched"
      end)
    )
  end

  -- The last true leaves a line out while the setup is pending, and right after the tour's reload
  local S = ns.Suite
  S.AddLoginLine(M, "saying what RT Setup did", M.TakeReportLine)
  S.AddLoginLine(M, "saying this character moved to your account's TSM profile", function()
    if hasSwitched then
      return M.BuildSwitchedLine()
    end
  end, true)

  S.AddLoginLine(M, "saying TSM's App Helper is missing", function()
    if not M.HasAppHelper() then
      return Core.Config.CHAT.error .. APP_HELPER_LINE .. "|r"
    end
  end, true)
end
