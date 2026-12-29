-- The Suite: what it saves (Suite.lua is the module; this loads right before it). The shape of the saved settings, the
-- migrations of the file's own layout and of the Suite's settings, the defaults, and what a Reset leaves alone.

local _, ns = ...
local Core = ns.Core

-- RoboTools_TSMSuiteDB = { schema = 3, modules = { [module name] = that module's settings },
--   errors = { the error log, newest first (Core/Engine/Errors.lua) } }.
-- Root migrations are only for the file's own layout; each module migrates its own settings.
--   schema = 3 (2: the modules' keys became their RT names; 3: RT Item Flags' key, the last old one, did too)

-- The modules' saved keys before the RT rename -> now (frozen for migrations: they never change). Root migration 2
-- moves each module's settings; the Suite's schema 5 moves the on / off switches keyed by the same names.
local OLD_MODULE_KEYS = {
  MailFix = "RTMail",
  TSMBags = "RTBags",
  CraftLinks = "RTMatLink",
  GroupPicker = "RTGroupPicker",
  PriceTooltip = "RTTooltip",
  QuickSetup = "RTSetup",
}
-- ...and the one renamed later (frozen too): root migration 3 and the Suite's schema 11 (RTItemFlags.lua has the rest)
local OLD_ITEM_FLAGS_KEY = { ItemLogic = "RTItemFlags" }

--- Moves each saved[oldKey] to saved[newKey] (an entry already there wins), clearing the old key. Safe to run twice.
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

Core.SetSavedRoot("RoboTools_TSMSuiteDB", {
  schema = 3,
  migrations = {
    [2] = function(root)
      if type(root.modules) == "table" then
        MoveOldKeys(root.modules, OLD_MODULE_KEYS)
      end
    end,
    [3] = function(root)
      MoveOldKeys(type(root.modules) == "table" and root.modules or {}, OLD_ITEM_FLAGS_KEY)
    end,
  },
})

-- ============================================================================
-- Saved settings: RoboTools_TSMSuiteDB.modules.Suite (see Core.lua for the shape)
--   global.enabled[module name] = false when turned off (missing = on)
--   global.minimap = { hide, minimapPos }; global.opacity = side panel background (every module)
--   global.helpTips = when help tooltips show, account-wide: one of UI.HELP_TIP_OFFERS ("always"; UI/Tips.lua). A new
--     key with a default: no schema bump.
--   global.setupDone = true once the setup is over (the welcome answered no, Skip tour or Finish), false while a new
--     install still has it to do (the login line points at /rts setup)
--   global.tour = { module = a module's name, section = a section's header, rerun = true for one started after the
--     first setup }: where the tour stands (Suite/Guide.lua), kept across a reload or a logout; nil = no tour. A new
--     key with no default: no schema bump. A Reset leaves it as it is (keepGlobal).
--   global.welcomed, global.setupSkipped, global.setupReopen: the welcome popup's and the old setup steps' keys,
--     dropped by schema 7. Never reuse them.
--   global.reopenPage = a page's name: one of our reloads ran while the settings showed that page; it opens again
--     after the next login (once)
--   global.setupRan = { first = true for a new player's first setup, lines = { what the rows said } }: the tour's
--     first step reloaded; read once after that reload. A new key with no default: no schema bump.
--   global.windowSizes[window name] = { width, height }: the core's windows' sizes, once resized (UI.SavedSizes)
--   global.dns[base item string] = true: the old hand-set DNS list. Left in the file and read by nothing since a
--     name stopped meaning Do Not Sell (no schema bump; never reuse the key).
--   global.equipment[base item string] = true: the items marked Equipment by hand (Core.EquipmentList; rtequipment is
--     this list, an equipment set or worn). A new key with a default needs no schema bump.
--   global.moves = the waiting group moves: the batch of changes to TSM's groups that TSM hasn't loaded yet, tied
--     to the TSM profile it was made in (Core/Engine/TSM/Moves.lua says what it holds; RT Group Picker and RT Setup go
--     through it). The core makes its tables as it needs them. A new key with a default: no schema bump.
--   global.fileSystem = the Suite's file system (Core/Engine/FileSystem.lua lists it: the groups' attributes, a
--     group's job; an earlier build's RoboTools-only folders until the core turns them into TSM groups at login).
--     The core makes its tables as it needs them. A new key with a default: no schema bump (that upgrade needs
--     TSM loaded, so it runs at login, not as a migration).
--     Its profilesSeen: the TSM profiles at the last check point, to tell a renamed one (Core/Engine/ProfileMatch.lua).
--   global.sync[TSM profile] = the snapshot of TSM's groups at the last sync (Core/Engine/Sync.lua): which groups
--     there were and which had operations of their own. A new key with a default: no schema bump.
--   global.debug, global.devTooltip = two debug switches (/rts debug on|off, /rts dtt on|off; Core/Engine/Errors.lua
--     says how they work, UI/DevTooltip.lua is the box). Both false until turned on; debug off clears the box too.
--     New keys with defaults: no schema bump.
--   global.resetUndo: a dev build's undo copy of Reset RoboTools Settings, never in a release. Not kept, so the next
--     Reset clears a dev file's; the name is never reused.
--   global.levers[lever name] = the value the player wants a lever of the default logic at (Core/Engine/Levers.lua;
--     only the ones changed from the default). Account-wide, like TSM's custom sources. A new key with a default: no
--     schema bump.
--   global.tsmWritten = what RoboTools last wrote into TSM's custom sources and the levers it was made from: kept
--     through a Reset, it says what TSM holds, not a setting (Core.Prices.Levers checks it against TSM).
--   global.tsmWrittenBefore = the writes before it, newest first (a restored backup puts one back into TSM): kept the
--     same way. A new key with no default: no schema bump.
--   global.leverImport = the old TSM knobs read into global.levers: goes with global.levers (a Reset
--     takes both), so the knobs TSM still holds are read again. (Core/Engine/Prices.lua says what both
--     hold.) New keys with no default: no schema bump.
--   global.accountSync = the link with the player's other WoW accounts, and when each shared setting last changed
--     (Core/Engine/AccountSync.lua says what it holds). Only there while linked; a Reset keeps it. A new key with no
--     default: no schema bump.
--   profiles / assign: an older build's list of profiles and which realm + faction used which. RT Mail's schema 14
--     (RTMail/RTMail.lua) takes both out once it has moved the mail lines. Never reuse those keys.
--   schema = 11 (2: 1.0.2 drops global.imported, the marker of the removed import from the old addons;
--     3: 1.3.0 welcome on a new install: existing settings count as already welcomed;
--     4: the "Match TSM's theme" toggle is gone (always on): drops global.matchTheme. Never reuse that key;
--     5: the modules' names are their RT names: global.enabled keys and the setup import window's size key;
--     6: Do Not Sell is read from TSM's operations: the settings saved for it per group are set aside in
--        global.fileSystem.dnsBefore, for the login step that compares them with TSM, S.UpgradeDNS;
--     7: the setup is one panel: setupDone from welcomed where it's missing; drops welcomed, setupSkipped and
--        setupReopen;
--     8: RoboTools numbers only its own groups: drops global.sync["numbering:<profile>"], an older
--        build's yes or no to numbering the player's groups. Never reuse that key;
--     9: the opacity slider's number is drawn through a curve: global.opacity moves to the number that
--        draws the same as before;
--     10: three saved keys nothing read go: global.moves.lastMoves and lastProfile (the group moves the last Sync
--        wrote, kept for an Undo that is gone) and global.fileSystem.dnsGroup.declined (an older build's "Not now"
--        to the shape), with the shapeDeclined before it. Never reuse those keys;
--     11: RT Item Flags' on / off switch follows its new key, global.enabled.RTItemFlags)
-- ============================================================================

--- Whether a value from a linked account can be one of the settings that cross (crosses, below)
local function IsTrue(value)
  return value == true
end

-- What Suite.lua hands Core:NewModule, but for its title
ns.SuiteSaved = {
  schema = 11,
  profiles = false, -- (nothing of the Suite's own is per realm)
  migrations = {
    [2] = function(saved)
      if saved.global then
        saved.global.imported = nil
      end
    end,
    -- A new install has no global table yet here (it's filled with defaults after migrating), so only
    -- people who already had the Suite are marked welcomed
    [3] = function(saved)
      if saved.global then
        saved.global.welcomed = true
      end
    end,
    [4] = function(saved)
      if saved.global then
        saved.global.matchTheme = nil
      end
    end,
    -- 5: a module that was turned off stays off under its new key; the setup import window's saved size follows
    -- its new frame name (a size already saved under the new name wins)
    [5] = function(saved)
      local global = saved.global
      if type(global) ~= "table" then
        return
      end

      if type(global.enabled) == "table" then
        MoveOldKeys(global.enabled, OLD_MODULE_KEYS)
      end

      local sizes = global.windowSizes
      if type(sizes) == "table" and sizes.RoboToolsQuickSetupImport ~= nil then
        if sizes.RoboTools_RTSetupImportWindow == nil then
          sizes.RoboTools_RTSetupImportWindow = sizes.RoboToolsQuickSetupImport
        end

        sizes.RoboToolsQuickSetupImport = nil
      end
    end,
    -- 6: every group's saved Do Not Sell setting (attrs[path].dns: true on, false off) moves out of the attributes
    -- into fileSystem.dnsBefore.settings, as it was. Nothing reads it there but the login step (S.UpgradeDNS), which
    -- needs TSM loaded and a TSM profile, so it can't be done here. No group gets anything for its name. 2.x's mark
    -- (dnsGroupMarked) is read by nothing and goes. A new install has no global table yet.
    [6] = function(saved)
      local global = saved.global
      if type(global) ~= "table" then
        return
      end

      if type(global.fileSystem) ~= "table" then
        global.fileSystem = {}
      end

      local fileSystem, settings = global.fileSystem, {}
      for path, attrs in pairs(type(fileSystem.attrs) == "table" and fileSystem.attrs or {}) do
        if type(attrs) == "table" and attrs.dns ~= nil then
          settings[path] = attrs.dns == true
          attrs.dns = nil
          if not next(attrs) then
            fileSystem.attrs[path] = nil
          end
        end
      end

      fileSystem.dnsGroupMarked = nil
      fileSystem.dnsBefore = { settings = settings }
    end,
    -- 7: the welcome popup and the setup steps are gone. A setup still open in the old steps (setupDone false: a new
    -- install mid-way, or a rerun left unfinished) stays to do, now as the one panel; a file with no setupDone yet
    -- (before 1.6) is set up if it answered the welcome. A new install has no global table yet (defaults: to do).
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
    -- 8: the saved numbering choice goes. Only the "numbering:" keys: the snapshots share the table.
    -- The groups an older yes numbered keep their names; nothing is renamed back.
    [8] = function(saved)
      local sync = type(saved.global) == "table" and saved.global.sync
      if type(sync) ~= "table" then
        return
      end

      local old = {}
      for key in pairs(sync) do
        if type(key) == "string" and key:sub(1, 10) == "numbering:" then
          old[#old + 1] = key
        end
      end

      for _, key in ipairs(old) do sync[key] = nil end
    end,
    -- 9: a saved opacity was the fill's alpha; now the alpha is the number ^ 0.5 (Config.OPACITY_CURVE at schema 9,
    -- frozen here), so the number that draws the same is the old one squared: on the slider's 0.05 steps, never
    -- under its 0.2 floor (a 20% look draws at 45% now: the floor is there to keep text readable). A new
    -- install has no global table yet; no saved opacity means the default, 100%, which is the same either way.
    [9] = function(saved)
      local global = saved.global
      if type(global) ~= "table" or type(global.opacity) ~= "number" then
        return
      end

      local same = math.floor(global.opacity ^ 2 / 0.05 + 0.5) * 0.05
      global.opacity = math.max(0.2, math.min(1, same))
    end,
    -- 10: saved keys nothing read. The last Sync's group moves were kept for an Undo that went; the shape's "Not
    -- now" was an older build's answer, and the Sync footer offered the shape whatever it said. Only this table is
    -- touched. A new install has no global table yet.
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
    [11] = function(saved) -- RT Item Flags turned off stays off under its new key (a new install: no global yet)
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
  -- What Reset RoboTools Settings leaves alone (Core/Engine/Reset.lua): setup marked done, where the tour stands, the
  -- Engine's stores (what keeps RoboTools and TSM in step, the Equipment marks, the old Do Not Sell list), the debug
  -- switches, the page a reload reopens, and what RoboTools wrote into TSM's custom sources (TSM isn't put back by a
  -- Reset: Core.Prices.Levers reads which of them TSM holds), and the link with the player's other accounts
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
  },
  -- (the lever import's once-only record: a Reset clears it with the levers, so the next login reads TSM's tuned
  -- knobs again, but writing it at login isn't a change of settings)
  loginRecords = { "leverImport" },
  -- What the player's linked accounts share (Core/Engine/AccountSync.lua): what the Suggest is worked out
  -- from (RT Mail names its lines itself)
  crosses = {
    { "global.equipment.*", check = IsTrue },
    {
      "global.levers.*",
      check = function(value, name) return (Core.Levers.Check(name, value)) end,
    },
  },
}
