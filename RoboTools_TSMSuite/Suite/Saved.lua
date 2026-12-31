-- What the Suite saves: the shape of its settings, their migrations, the defaults and what a Reset leaves alone

local _, ns = ...
local Core = ns.Core

--[[
  RoboTools_TSMSuiteDB: { schema, modules = { [module name] = its settings }, errors = the error log, newest first }
  SetSavedRoot's migrations are only for the file's own layout. Each module migrates its own settings.
]]

-- The modules' saved keys before their RT names. Migrations read these two lists, so they never change
local OLD_MODULE_KEYS = {
  MailFix = "RTMail",
  TSMBags = "RTBags",
  CraftLinks = "RTMatLink",
  GroupPicker = "RTGroupPicker",
  PriceTooltip = "RTTooltip",
  QuickSetup = "RTSetup",
}

-- The one that was renamed later
local OLD_ITEM_FLAGS_KEY = { ItemLogic = "RTItemFlags" }

--- Move each old key to its new one and drop the old. An entry that's there already stays
local function MoveOldKeys(saved, keys)
  for oldKey, newKey in pairs(keys) do
    if saved[oldKey] ~= nil then
      if saved[newKey] == nil then
        saved[newKey] = saved[oldKey]
      end

      saved[oldKey] = nil
    end
  end
end

--- Give the setup import window's saved size its new window name. A size saved under the new name already stays
local function MoveImportWindowSize(sizes)
  if sizes.RoboToolsQuickSetupImport == nil then
    return
  end

  if sizes.RoboTools_RTSetupImportWindow == nil then
    sizes.RoboTools_RTSetupImportWindow = sizes.RoboToolsQuickSetupImport
  end

  sizes.RoboToolsQuickSetupImport = nil
end

--- Take each group's Do Not Sell setting out of its attributes, and drop a group's attributes left empty
local function TakeDNSSettings(fileSystem)
  local settings = {}
  for path, attrs in pairs(type(fileSystem.attrs) == "table" and fileSystem.attrs or {}) do
    if type(attrs) == "table" and attrs.dns ~= nil then
      settings[path] = attrs.dns == true
      attrs.dns = nil
      if not next(attrs) then
        fileSystem.attrs[path] = nil
      end
    end
  end

  return settings
end

Core.SetSavedRoot("RoboTools_TSMSuiteDB", {
  schema = 3,
  migrations = {
    -- The modules' keys became their RT names
    [2] = function(root)
      if type(root.modules) == "table" then
        MoveOldKeys(root.modules, OLD_MODULE_KEYS)
      end
    end,
    -- RT Item Flags' key, the last old one, did too
    [3] = function(root)
      MoveOldKeys(type(root.modules) == "table" and root.modules or {}, OLD_ITEM_FLAGS_KEY)
    end,
  },
})

--[[
  Saved settings
  global.enabled[module name]: false for a module that's off, and nothing for one that's on
  global.minimap: { hide, minimapPos }
  global.opacity: how solid our windows' background is, as the slider's number
  global.helpTips: when help tooltips show, one of UI.HELP_TIP_OFFERS
  global.setupDone: true once the setup is over, false while a new install still has it to do
  global.setupRan: { first = whether it was a new player's setup, lines = what the rows said }, from the tour's Finish.
    Read once after its reload
  global.tour: { module, section, rerun }, where the tour stands (Suite/Guide.lua). Nothing means no tour
  global.reopenPage: the settings page that was up before our reload. Read once after it
  global.windowSizes[window name]: { width, height }, for a window the player resized
  global.equipment[base item string]: true for an item marked Equipment by hand
  global.moves: the changes to TSM's groups that wait for Sync, and the operations Do Not Sell took off
    (Core/Engine/TSM/Moves.lua has its shape)
  global.fileSystem: the groups' attributes and jobs (Core/Engine/FileSystem.lua has its shape)
  global.sync[TSM profile]: the profile's groups at the last check. "syncing:<profile>" marks a reload of our own
    (Core/Engine/Sync.lua)
  global.debug, global.devTooltip: true while debug mode and the dev tooltip are on
  global.levers[lever name]: a lever's value, only when it isn't the default
  global.tsmWritten: what RoboTools last wrote into TSM's custom sources, and from which levers (Core/Engine/Prices.lua)
  global.tsmWrittenBefore: the writes before that one, newest first
  global.leverImport: the older TSM knobs that were read into levers, once
  global.accountSync: the link with the player's other accounts, once there is one (Core/Engine/AccountSync.lua)
  global.sharedGroups: the groups linked accounts share, only while they're on (Core/Engine/SharedGroups/Account.lua)
  assign, and what's in profiles (both beside global): an older build's, until RT Mail's schema 14 clears them
  global.dns: the older hand-set Do Not Sell list. Nothing reads it

  A new key needs no new schema, with or without a default. Never reuse these old names: global.dns,
  global.imported, global.matchTheme, global.welcomed, global.setupSkipped, global.setupReopen, global.resetUndo,
  assign, global.sync["numbering:<profile>"], global.moves.lastMoves and lastProfile, and
  global.fileSystem.dnsGroup.declined and shapeDeclined.
]]

--- Check a value from a linked account that can only be true
local function IsTrue(value)
  return value == true
end

-- What Suite.lua gives Core:NewModule, all but the title
ns.SuiteSaved = {
  schema = 11,
  profiles = false, -- nothing of the Suite's own is per realm
  migrations = {
    -- The import from the old addons is gone, and this marked it as done
    [2] = function(saved)
      if saved.global then
        saved.global.imported = nil
      end
    end,
    -- Players who had the Suite count as welcomed. A new install has no global table yet, in any of these
    [3] = function(saved)
      if saved.global then
        saved.global.welcomed = true
      end
    end,
    -- Our windows always match TSM's theme now, so the switch is gone
    [4] = function(saved)
      if saved.global then
        saved.global.matchTheme = nil
      end
    end,
    -- The modules go by their RT names, so one that's off stays off. The setup import window's size follows too
    [5] = function(saved)
      local global = saved.global
      if type(global) ~= "table" then
        return
      end

      if type(global.enabled) == "table" then
        MoveOldKeys(global.enabled, OLD_MODULE_KEYS)
      end

      if type(global.windowSizes) == "table" then
        MoveImportWindowSize(global.windowSizes)
      end
    end,
    --[[
      Every group's saved Do Not Sell setting moves out of its attributes into dnsBefore, as it was. Only the login step
      (S.UpgradeDNS) can compare it with TSM, since that needs TSM loaded and a TSM profile.
    ]]
    [6] = function(saved)
      local global = saved.global
      if type(global) ~= "table" then
        return
      end

      if type(global.fileSystem) ~= "table" then
        global.fileSystem = {}
      end

      local fileSystem = global.fileSystem
      local settings = TakeDNSSettings(fileSystem)

      -- An older build's mark that nothing reads
      fileSystem.dnsGroupMarked = nil
      fileSystem.dnsBefore = { settings = settings }
    end,
    -- The setup is one panel now, so the older steps' keys go. A file with no setupDone is set up if it was welcomed
    [7] = function(saved)
      local global = saved.global
      if type(global) ~= "table" then
        return
      end

      if global.setupDone == nil then
        global.setupDone = global.welcomed == true
      end

      global.welcomed, global.setupSkipped, global.setupReopen = nil, nil, nil
    end,
    -- RoboTools only numbers its own groups now, so the saved yes or no goes. The snapshots share this table and stay
    [8] = function(saved)
      local sync = type(saved.global) == "table" and saved.global.sync
      if type(sync) ~= "table" then
        return
      end

      local oldKeys = {}
      for key in pairs(sync) do
        if type(key) == "string" and key:sub(1, 10) == "numbering:" then
          oldKeys[#oldKeys + 1] = key
        end
      end

      for _, key in ipairs(oldKeys) do sync[key] = nil end
    end,
    --[[
      The opacity goes through a curve now, ^ 0.5 (Config.OPACITY_CURVE back then, written out so it never changes). So
      the old number squared draws the same, on the slider's 0.05 steps and never under its 0.2 floor.
    ]]
    [9] = function(saved)
      local global = saved.global
      if type(global) ~= "table" or type(global.opacity) ~= "number" then
        return
      end

      local sameLook = math.floor(global.opacity ^ 2 / 0.05 + 0.5) * 0.05
      global.opacity = math.max(0.2, math.min(1, sameLook))
    end,
    -- Keys nothing read: the last Sync's group moves, and an older build's "Not now" to RoboTools' groups
    [10] = function(saved)
      local global = saved.global
      if type(global) ~= "table" then
        return
      end

      if type(global.moves) == "table" then
        global.moves.lastMoves, global.moves.lastProfile = nil, nil
      end

      local shape = type(global.fileSystem) == "table" and global.fileSystem.dnsGroup
      if type(shape) == "table" then
        shape.declined, shape.shapeDeclined = nil, nil
      end
    end,
    -- RT Item Flags that's off stays off under its new key
    [11] = function(saved)
      local enabled = type(saved.global) == "table" and saved.global.enabled
      if type(enabled) == "table" then
        MoveOldKeys(enabled, OLD_ITEM_FLAGS_KEY)
      end
    end,
  },
  defaults = {
    global = {
      enabled = {},
      minimap = { hide = true },
      opacity = Core.Config.PANEL_OPACITY,
      setupDone = false,
      windowSizes = {},
      equipment = {},
      moves = {},
      fileSystem = {},
      sync = {},
      debug = false,
      devTooltip = false,
      levers = {},
      helpTips = "always",
    },
  },
  --[[
    What Reset RoboTools Settings leaves alone: the setup and the tour, what keeps RoboTools and TSM in step, the
    Equipment marks, the debug switches, and the link and the groups shared with other accounts. tsmWritten says what
    TSM holds, and a Reset doesn't change TSM.
  ]]
  keepGlobal = {
    "setupDone",
    "setupRan",
    "tour",
    "reopenPage",
    "dns",
    "equipment",
    "moves",
    "fileSystem",
    "sync",
    "debug",
    "devTooltip",
    "tsmWritten",
    "tsmWrittenBefore",
    "accountSync",
    "sharedGroups",
  },
  -- A Reset clears this with the levers, so the next login reads TSM's knobs again. It's no change of settings
  loginRecords = { "leverImport" },
  -- What linked accounts share: what the Suggest is worked out from. RT Mail names its lines itself
  crosses = {
    { "global.equipment.*", check = IsTrue },
    {
      "global.levers.*",
      check = function(value, name) return (Core.Levers.Check(name, value)) end,
    },
  },
}
