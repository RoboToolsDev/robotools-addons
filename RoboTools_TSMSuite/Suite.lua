-- RoboTools: TSM Enhancement Suite: QOL tools for TradeSkillMaster, one module per folder (RTMail/, RTMatLink/,
-- RTTooltip/, RTGroupPicker/, RTSetup/, RTBags/, RTItemFlags/).
-- This file is the Suite itself: its saved settings, which modules are on, /rts, the minimap button and login. It
-- loads before the modules, so it's the first module the core sets up at login. The rest of the Suite is in Suite/:
-- Stores.lua (where the core's shared pieces keep their data), Options.lua (its settings pages), Setup.lua (the
-- setup's logic and the login lines), Guide.lua (the tour), GettingStarted.lua, Debug.lua (debug mode), Sync.lua
-- (the sync with TSM).

local _, ns = ...
local Core = ns.Core
local UI, Options = Core.UI, Core.Options

local TITLE = Core.Config.TITLE
local ICON = "Interface\\Icons\\INV_Misc_Gear_01"
local MINIMAP_NAME = "RoboTools_TSMSuite" -- the minimap button's name in LibDataBroker / LibDBIcon
-- The minimap button's hover, three lines: the short name, the profile in use, what a click does
local MINIMAP_TIP_TITLE, MINIMAP_TIP_PROFILE, MINIMAP_TIP_CLICK = "RoboTools", "Profile: %s", "Click: open settings"
local LOGIN_DELAY = 3 -- seconds after login before the settings open again after one of our reloads (it settles first)

-- RoboTools_TSMSuiteDB = { schema = 3, modules = { [module name] = that module's settings },
--   errors = { the error log, newest first (Core/Engine/Errors.lua) } }.
-- Root migrations are only for the file's own layout; each module migrates its own settings.
--   schema = 3 (2: the modules' keys became their RT names; 3: RT Item Flags' key, the last old one, did too)

-- The modules' saved keys before the RT rename -> now (frozen for migrations: they never change). Root migration 2
-- moves each module's settings; the Suite's schema 5 moves the on / off switches keyed by the same names.
local OLD_MODULE_KEYS = {
  MailFix = "RTMail", TSMBags = "RTBags", CraftLinks = "RTMatLink",
  GroupPicker = "RTGroupPicker", PriceTooltip = "RTTooltip", QuickSetup = "RTSetup",
}
-- ...and the one renamed later (frozen too): root migration 3 and the Suite's schema 11 (RTItemFlags.lua has the rest)
local OLD_ITEM_FLAGS_KEY = { ItemLogic = "RTItemFlags" }

-- Moves each saved[oldKey] to saved[newKey] (an entry already there wins), clearing the old key. Safe to run twice.
local function MoveOldKeys(saved, keys)
  for oldKey, newKey in pairs(keys) do
    if saved[oldKey] ~= nil then
      if saved[newKey] == nil then saved[newKey] = saved[oldKey] end
      saved[oldKey] = nil
    end
  end
end

Core.SetSavedRoot("RoboTools_TSMSuiteDB", {
  schema = 3,
  migrations = {
    [2] = function(root)
      if type(root.modules) == "table" then MoveOldKeys(root.modules, OLD_MODULE_KEYS) end
    end,
    [3] = function(root) MoveOldKeys(type(root.modules) == "table" and root.modules or {}, OLD_ITEM_FLAGS_KEY) end,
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
--     key with no default: no schema bump. Never in a backup; a Reset or a Restore leaves it as it is (keepGlobal).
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
--   global.resetUndo: a dev build's undo copy of Reset RoboTools Settings, never in a release (a backup holds the
--     settings now). Not kept, so the next Reset clears a dev file's; the name is never reused.
--   global.levers[lever name] = the value the player wants a lever of the default logic at (Core/Engine/Levers.lua;
--     only the ones changed from the default). Account-wide, like TSM's custom sources. A new key with a default: no
--     schema bump.
--   global.tsmWritten = what RoboTools last wrote into TSM's custom sources and the levers it was made from: kept
--     through Reset and Restore, it says what TSM holds, not a setting (Core.Prices.Levers checks it against TSM).
--   global.tsmWrittenBefore = the writes before it, newest first (a restored backup puts one back into TSM): kept the
--     same way. A new key with no default: no schema bump.
--   global.leverImport = the old TSM knobs read into global.levers: goes with global.levers (a Reset, or a backup
--     from before it, takes both), so the knobs TSM still holds are read again. (Core/Engine/Prices.lua says what both
--     hold.) New keys with no default: no schema bump.
--   global.recipeBook[realm + faction][character][profession ID] = { at = server time, isListed = the game's profession
--     list had it, recipes = { [recipe ID] = { item, least, most, hasCooldown, mats = { [base item string] = how
--     many } } } }: our own recipe book (Core/Engine/RecipeBook.lua). Kept through Reset and Restore, never in a
--     backup. A new key with a default: no schema bump.
--   global.disenchantCounts[game build][quality]["weapon" or "armor"][item level] = { total = how many were
--     disenchanted, mats = { [item ID] = how many of them gave it } }: the player's own disenchants
--     (Core/Engine/DisenchantCounts.lua). Never shared; kept the same way. A new key with a default: no schema bump.
--   profiles / assign: the profile list and which realm + faction uses which, for every module
--     (Core.SetProfileOwner). Each module keeps its own settings per profile name.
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

local S = Core:NewModule("Suite", {
  title = TITLE,
  schema = 11,
  migrations = {
    [2] = function(saved)
      if saved.global then saved.global.imported = nil end
    end,
    -- A new install has no global table yet here (it's filled with defaults after migrating), so only
    -- people who already had the Suite are marked welcomed
    [3] = function(saved)
      if saved.global then saved.global.welcomed = true end
    end,
    [4] = function(saved)
      if saved.global then saved.global.matchTheme = nil end
    end,
    -- 5: a module that was turned off stays off under its new key; the setup import window's saved size follows
    -- its new frame name (a size already saved under the new name wins)
    [5] = function(saved)
      local global = saved.global
      if type(global) ~= "table" then return end
      if type(global.enabled) == "table" then MoveOldKeys(global.enabled, OLD_MODULE_KEYS) end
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
      if type(global) ~= "table" then return end
      if type(global.fileSystem) ~= "table" then global.fileSystem = {} end
      local fileSystem, settings = global.fileSystem, {}
      for path, attrs in pairs(type(fileSystem.attrs) == "table" and fileSystem.attrs or {}) do
        if type(attrs) == "table" and attrs.dns ~= nil then
          settings[path] = attrs.dns == true
          attrs.dns = nil
          if not next(attrs) then fileSystem.attrs[path] = nil end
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
      if type(global) ~= "table" then return end
      if global.setupDone == nil then global.setupDone = global.welcomed == true end
      global.welcomed, global.setupSkipped, global.setupReopen = nil, nil, nil
    end,
    -- 8: the saved numbering choice goes. Only the "numbering:" keys: the snapshots share the table.
    -- The groups an older yes numbered keep their names; nothing is renamed back.
    [8] = function(saved)
      local sync = type(saved.global) == "table" and saved.global.sync
      if type(sync) ~= "table" then return end
      local old = {}
      for key in pairs(sync) do
        if type(key) == "string" and key:sub(1, 10) == "numbering:" then old[#old + 1] = key end
      end
      for _, key in ipairs(old) do sync[key] = nil end
    end,
    -- 9: a saved opacity was the fill's alpha; now the alpha is the number ^ 0.5 (Config.OPACITY_CURVE at schema 9,
    -- frozen here), so the number that draws the same is the old one squared: on the slider's 0.05 steps, never
    -- under its 0.2 floor (a 20% look draws at 45% now: the floor is there to keep text readable). A new
    -- install has no global table yet; no saved opacity means the default, 100%, which is the same either way.
    [9] = function(saved)
      local global = saved.global
      if type(global) ~= "table" or type(global.opacity) ~= "number" then return end
      local same = math.floor(global.opacity ^ 2 / 0.05 + 0.5) * 0.05
      global.opacity = math.max(0.2, math.min(1, same))
    end,
    -- 10: saved keys nothing read. The last Sync's group moves were kept for an Undo that went; the shape's "Not
    -- now" was an older build's answer, and the Sync footer offered the shape whatever it said. Only this table is
    -- touched (it also runs on a backup's own settings part). A new install has no global table yet.
    [10] = function(saved)
      local global = saved.global
      if type(global) ~= "table" then return end
      if type(global.moves) == "table" then global.moves.lastMoves, global.moves.lastProfile = nil, nil end
      local shape = type(global.fileSystem) == "table" and global.fileSystem.dnsGroup
      if type(shape) == "table" then shape.declined, shape.shapeDeclined = nil, nil end
    end,
    [11] = function(saved) -- RT Item Flags turned off stays off under its new key (a new install: no global yet)
      local enabled = type(saved.global) == "table" and saved.global.enabled
      if type(enabled) == "table" then MoveOldKeys(enabled, OLD_ITEM_FLAGS_KEY) end
    end,
  },
  defaults = {
    global = { enabled = {}, minimap = { hide = true }, opacity = Core.Config.PANEL_OPACITY, setupDone = false,
      windowSizes = {}, equipment = {}, moves = {}, fileSystem = {}, sync = {},
      debug = false, devTooltip = false, levers = {}, helpTips = "always", recipeBook = {}, disenchantCounts = {} },
    profile = {},
  },
  -- What Reset RoboTools Settings and a backup's Restore leave alone (Core/Engine/Reset.lua): setup marked done, where
  -- the tour stands (the tour's own backup is taken mid-tour: restoring it must not bring the tour back), the
  -- Engine's stores (what keeps RoboTools and TSM in step, the Equipment marks, the old Do Not Sell list), the debug
  -- switches, the page a reload reopens, and what RoboTools wrote into TSM's custom sources (TSM isn't put back by a
  -- Reset, and a Restore puts TSM back itself: Core.Prices.Levers reads which of them TSM holds), and what the game
  -- told us (the recipe book, the disenchant counts: a backup rolling a count back would make it wrong)
  keepGlobal = { "setupDone", "setupRan", "tour", "reopenPage", "dns", "equipment", "moves", "fileSystem", "sync",
    "debug", "devTooltip", "tsmWritten", "tsmWrittenBefore", "recipeBook", "disenchantCounts" },
  -- (only how a window was left, not a setting: a backup's "(Active)" doesn't compare it, Core/Engine/Reset.lua)
  windowState = { "windowSizes" },
  -- (the lever import's once-only record: a Reset clears it with the levers, so the next login reads TSM's tuned
  -- knobs again, but writing it at login isn't a change of settings)
  loginRecords = { "leverImport" },
})
ns.Suite = S
Core.SetProfileOwner(S)
S.LOGIN_DELAY = LOGIN_DELAY
-- (where the core's shared pieces keep their data, the backups' own table included: Suite/Stores.lua)

-- (the slider's number, saved as the player sees it; drawn through the curve)
UI.Opacity = function()
  return UI.OpacityAlpha(S.db and S.db.global.opacity or Core.Config.PANEL_OPACITY)
end
UI.SavedSizes = function() return S.db and S.db.global.windowSizes end
UI.HelpTips = function() return S.db and S.db.global.helpTips end

-- Whether a module can be turned off: all but the Suite, its always-on parts (RT Setup) and hidden ones (Core.IsHidden)
local function IsOptional(M)
  return M ~= S and not M.spec.alwaysOn and not Core.IsHidden(M)
end

-- A module that only works inside another one (spec.partOf = that module's name; RT Group Picker docks on RT
-- Bags): it's listed right under it, and it's off whenever that one is
---@param M RoboTools.Module
---@return RoboTools.Module|nil
local function HostOf(M)
  local name = M.spec and M.spec.partOf
  return name and Core.modules[name] or nil
end

---@param M RoboTools.Module
---@return RoboTools.Module[]
local function PartsOf(M)
  local parts = {}
  for _, other in ipairs(Core.moduleOrder) do
    if HostOf(other) == M and IsOptional(other) then parts[#parts + 1] = other end
  end
  return parts
end

-- The saved on / off setting (missing = on), and off while the module it's a part of is off. A change takes effect
-- after a reload: M.enabled is what's running.
local function IsOn(M)
  local host = HostOf(M)
  if host and not IsOn(host) then return false end
  return S.db.global.enabled[M.name] ~= false
end

-- (Suite/Setup.lua's tour lists the modules that are on, its module checkboxes put each part under its module)
S.IsOptional, S.IsOn, S.HostOf, S.PartsOf = IsOptional, IsOn, HostOf, PartsOf

-- Turning a module off turns its parts off too; turning it on brings them back on (each can be unticked after)
local function SetOn(M, on)
  local saved = S.db.global.enabled
  local value = nil -- (on = nothing saved)
  if not on then value = false end
  saved[M.name] = value
  for _, part in ipairs(PartsOf(M)) do saved[part.name] = value end
end
S.SetOn = SetOn

-- ============================================================================
-- Commands: /rts (long name /robotools). Modules add theirs with S.AddCommand at load time, so a
-- turned-off module's command can still say it's off.
-- ============================================================================

S.commands, S.commandOrder, S.debugCommands, S.debugOrder = {}, {}, {}, {}

-- name = "mail"; M = its module; help = one line for /rts; fn(rest); hidden = an old name, works but isn't listed
function S.AddCommand(name, M, help, fn, hidden)
  if Core.IsHidden(M) then return end -- (a hidden module's commands don't exist: not listed, not run)
  S.commands[name] = { module = M, help = help, fn = fn }
  if not hidden then S.commandOrder[#S.commandOrder + 1] = name end
end

-- Getting started: steps a new player does once, listed on the Suite page with a button and Done / To do.
-- Modules add theirs at load time. label = what to do; isDone() = true when done; open() = take them there;
-- order = where it goes in the list (lowest first). opts (optional) = { optional = true for a step nothing asks for
-- (it says Optional, never glows, and alone it doesn't keep Getting started on the page) }.
S.gettingStartedSteps = {}
function S.AddGettingStartedStep(M, label, isDone, open, order, opts)
  opts = opts or {}
  S.gettingStartedSteps[#S.gettingStartedSteps + 1] = { module = M, label = label, isDone = isDone, open = open,
    order = order or 99, optional = opts.optional == true }
  table.sort(S.gettingStartedSteps, function(a, b) return a.order < b.order end)
end

-- The setup's rows: what the tour holds until its Finish, which does them in one go with the one reload
-- (Suite/Setup.lua holds the draft and the click; everything else on the tour saves as it changes). Only for what
-- can't be done live: a write to TSM, another add-on switched off. Modules add theirs at load time and draw them
-- with S.SetupRowFrame (shown on the Suite's page while the tour runs); the Suite only runs what it was given:
--   S.AddSetupRow(M, { key (one per row), order (lowest first),
--     fill = fn() -> the row's value in a new draft: what is in place now, so a rerun clears nothing,
--     plan = fn(value) -> nil when Finish has nothing to do for that value, else { reload = true when it needs the
--       reload, line = what the ask before that reload says it does, in plain words }. Only reads: it is asked
--       before the reload is, so it never writes,
--     apply = fn(value) -> nil, or a line to say (inside the click, after the reload is asked for when there is one;
--       a row that can fail checks in plan first, since a line said here is said after the reload),
--     build = fn(parent, get, set) -> frame (optional, from the module's UI file: what the row shows on its page,
--       drawn once into its own frame by S.SetupRowFrame, which sets its own height; get() is the draft's value,
--       set(value) picks one and redraws the page, set(value, true) picks one without a redraw; frame.Refresh(), if
--       there is one, is the page's to run as it loads),
--     shown = fn() -> false folds the row away on its page (optional; what it shows only: plan still decides),
--     underModule = true: the Suite draws it under the module's box in its page's Modules while the tour runs (RT
--       Bags' note about another bag add-on), not the module's own page })
-- A row is asked and run only while its module is on (the Suite's and an always-on module's always), and a row with
-- a build only once a page drew it (nothing happens at the reload that the player couldn't see first).
S.setupRows = {}
function S.AddSetupRow(M, row)
  row.module = M
  S.setupRows[#S.setupRows + 1] = row
  table.sort(S.setupRows, function(a, b) return a.order < b.order end)
end

-- Troubleshooting tools: /rts debug <name> [rest], kept out of the normal help list and only run while debug mode is
-- on (/rts debug on).
function S.AddDebugCommand(name, M, help, fn)
  S.debugCommands[name] = { module = M, help = help, fn = fn }
  S.debugOrder[#S.debugOrder + 1] = name
end

-- Why a module isn't running this session, or nil if it is
local function OffMessage(M)
  if M.enabled then return end
  local host = HostOf(M)
  if host and not host.enabled then -- (its own box doesn't matter while the module it's a part of is off)
    return ("%s is off while %s is off. Turn %s on first: /rts opt."):format(M.title, host.title, host.title)
  end
  return ("%s is turned off. /rts opt to turn it on."):format(M.title)
end
S.OffMessage = OffMessage

-- One help line under the header (the Suite's name is on the header only, so the list stays short)
local function PrintHelpLine(name, help) print(("  %s/rts %s|r - %s"):format(Options.Code("key"), name, help)) end
S.PrintHelpLine = PrintHelpLine -- (Suite/Debug.lua lists the debug tools with it)

-- /rts <module>: every module with a settings page of its own (a CreateOptions) answers to its name on screen
-- without "RT " and spaces ("RT Mat Link" -> "matlink"), so a module added later gets its word with no code of its
-- own. A command of the same name wins.
local function ModuleWord(M) return (M.title:gsub("^RT ", ""):gsub("%s", ""):lower()) end
local function PageModules() -- (in module order, like every module list: Core.CompareModules; never the Suite
  -- itself, nor a module hidden from this build)
  local found = {}
  for _, M in ipairs(Core.moduleOrder) do
    if M ~= S and M.CreateOptions and not Core.IsHidden(M) then found[#found + 1] = M end
  end
  table.sort(found, function(a, b) return Core.CompareModules(a, b) end)
  return found
end
local function ModuleByWord(word)
  for _, M in ipairs(PageModules()) do
    if ModuleWord(M) == word then return M end
  end
end
-- Every module word, in module order ({ "bags", "grouppicker", ... }): the help line and the tests read it
---@return string[]
function S.ModuleWords()
  local words = {}
  for _, M in ipairs(PageModules()) do words[#words + 1] = ModuleWord(M) end
  return words
end

-- The help's first command, right under the version line (a new player's first stop)
local FIRST_COMMAND = "setup"

-- The setup first, then opt and the module words, the modules' commands in the order they load, then the Suite's
-- own (sync, errors) at the bottom
local function PrintHelp()
  S:Print(("v%s. Commands:"):format(Core.Version()))
  if S.commands[FIRST_COMMAND] then PrintHelpLine(FIRST_COMMAND, S.commands[FIRST_COMMAND].help) end
  PrintHelpLine("opt", "open the settings")
  PrintHelpLine("<module>", "open that module's settings: " .. table.concat(S.ModuleWords(), ", "))
  for _, ownCommands in ipairs({ false, true }) do
    for _, name in ipairs(S.commandOrder) do
      if name ~= FIRST_COMMAND and (S.commands[name].module == S) == ownCommands then
        PrintHelpLine(name, S.commands[name].help)
      end
    end
  end
end

-- The Suite's page (the top of the list; a new player's setup still to do begins as the window opens, and a guided
-- setup shows its step's page: Suite/Guide.lua, Core/Toolkit/OptionsWindow.lua)
local function OpenOptions()
  if S.page then S.page:Open() end
end
S.OpenOptions = OpenOptions

-- The error log as copyable text (Core/Engine/Errors.lua); "/rts errors clear" (or the old "/rts clearlog") empties it
-- (kept, but off the help line)
local function OpenErrorLog(rest)
  if strtrim(rest or ""):lower() ~= "clear" then
    UI.OpenCopyWindow(TITLE .. ": error log", Core.Errors.Report())
    return
  end
  Core.Errors.Clear()
  S:Print("Error log cleared.")
end
S.OpenErrorLog = OpenErrorLog -- (the Suite page's Help section and the Debug page each have a button for it)
S.AddCommand("errors", S, "show a copyable error log", OpenErrorLog)
S.AddCommand("clearlog", S, "empty the error log", function() OpenErrorLog("clear") end, true)

-- "/rts <name> <rest>" runs that command with `rest`, or opens the settings page of the module with that word; while
-- the tour runs, a page ahead of its step opens the step's page instead (Core/Toolkit/OptionsWindow.lua).
-- (/robotools is the long name for /rts, and works the same)
S:RegisterSlash(Core.SLASH_KEY, { "/robotools", "/rts" }, function(message)
  local name, rest = strtrim(message or ""):match("^(%S*)%s*(.-)$")
  name = (name or ""):lower()
  if name == "opt" or name == "options" then
    Core.SafeCall(S, "opening the options", OpenOptions)
    return
  end
  local command = S.commands[name]
  if not command then
    local M = ModuleByWord(name)
    local page = M and (M.enabled and M.optionsPage or M.offPage) -- (a turned-off module's page is its off page,
    -- which says why and has its Enable box)
    if not M then
      PrintHelp()
    elseif page then
      Core.SafeCall(M, "opening its settings", function() page:Open() end)
    else
      S:Print(OffMessage(M) or ("%s has no settings page yet."):format(M.title))
    end
    return
  end
  local offMessage = OffMessage(command.module)
  if offMessage then
    S:Print(offMessage)
  else
    Core.SafeCall(command.module, "running /rts " .. name, command.fn, rest)
  end
end)

-- ============================================================================
-- Which modules run this session
-- ============================================================================

-- A module runs unless it's turned off (parts of the Suite itself, like RT Setup, always run) or hidden
Core.SetEnabledCheck(function(M)
  return not Core.IsHidden(M) and (not IsOptional(M) or IsOn(M))
end)

-- ============================================================================
-- Minimap button (uses the LibDataBroker/LibDBIcon copies TSM already loads; none if missing)
-- ============================================================================

local minimapButtons -- LibDBIcon (the library that draws minimap buttons), once ours is registered with it

local function ShowMinimapButton(show)
  if not minimapButtons then return end
  if show then minimapButtons:Show(MINIMAP_NAME) else minimapButtons:Hide(MINIMAP_NAME) end
end

local function SetMinimapHidden(hide)
  S.db.global.minimap.hide = hide
  ShowMinimapButton(not hide)
end
S.SetMinimapHidden = SetMinimapHidden -- (the Suite page's "Hide minimap button" box, Suite/Options.lua)

local function CreateMinimapButton()
  if not LibStub then return end
  local dataBroker = LibStub("LibDataBroker-1.1", true)
  local iconLibrary = LibStub("LibDBIcon-1.0", true)
  if not dataBroker or not iconLibrary then return end
  local launcher = dataBroker:NewDataObject(MINIMAP_NAME, {
    type = "launcher",
    text = TITLE,
    icon = ICON,
    -- (any click opens the settings: the right-click's RT Mail status went with /rts status)
    OnClick = function()
      Core.SafeCall(S, "opening the options", OpenOptions)
    end,
    OnTooltipShow = function(tooltip)
      local Theme = Core.Theme
      tooltip:AddLine(MINIMAP_TIP_TITLE, Theme.Color("accent"))
      tooltip:AddLine(MINIMAP_TIP_PROFILE:format(S.db:GetProfileName()), Theme.Color("textDim"))
      tooltip:AddLine(MINIMAP_TIP_CLICK, Theme.Color("text"))
    end,
  })
  -- (no launcher: something else already took that name with the data broker. No button then, rather than an
  -- error that would stop the rest of the Suite's startup.)
  if not launcher then return end
  iconLibrary:Register(MINIMAP_NAME, launcher, S.db.global.minimap)
  minimapButtons = iconLibrary
end

-- The Do Not Sell settings an earlier version saved per group, brought over for the TSM profile in use
-- (Core/Engine/FileSystem/DNSUpgrade.lua has the rule: never a Keep into a sell without the player). Run on the frame
-- after login and at every check point (a TSM profile switched to later is done the first time it's in use); it does
-- nothing once every profile is done. The core queues and returns, the Suite says it: one line when changes wait for
-- Sync, one naming the groups that were set to sell but list no operation in TSM, so they are Do Not Sell now.
function S.UpgradeDNS()
  local queued, named = Core.FileSystem.UpgradeDNS()
  if queued > 0 then
    local one = queued == 1
    S:Print(("%d Do Not Sell %s still %s operations in TSM. Sync to fix that: under Groups on your bags, or "
      .. "/rts sync."):format(queued, one and "group" or "groups", one and "has" or "have"))
  end
  if #named > 0 then
    local one = #named == 1
    S:Print(("%s %s Do Not Sell now. To sell from %s, add an operation in TSM."):format(
      table.concat(named, ", "), one and "is" or "are", one and "it" or "them"))
  end
end

-- After every module had its turn at login (the core runs PLAYER_LOGIN handlers after every OnEnable):
-- child pages for the ones that are off; the settings again after one of our reloads; the login lines
local function AfterModules()
  for _, M in ipairs(Core.moduleOrder) do
    if IsOptional(M) and not M.enabled then S.CreateOffPage(M) end
  end
  -- Every page is made: under RoboTools: TSM Enhancement Suite, the Suite's own (Levers, Profiles: a to z) first, then
  -- the modules in their order
  Options.RegisterChildren(function(page) return page == S.profilesPage or page == S.leversPage end, "Module Options")
  S.SetupDebugPage() -- (Suite/Debug.lua: the Debug page, listed only while debug mode is on)
  if S.db.global.reopenPage then
    C_Timer.After(S.LOGIN_DELAY, Core.Guard(S, "opening the settings again", S.ReopenPage))
  end
  S.reopenPage, S.db.global.reopenPage = S.db.global.reopenPage, nil -- (once)
  S.StartLoginLines() -- (Suite/Setup.lua: the modules' lines, or the setup's one line)
  -- An earlier version's Do Not Sell settings, on the next frame: by then RT Setup has put this character on the
  -- account's TSM profile, and the last session's waiting changes are cleared (TSM.StartMoves, in a module's OnEnable).
  -- A whole check point, not the step alone: it reads a rename made in TSM since the last session first, so what is
  -- held follows its group (S.UpgradeDNS is the check's last listener, S:OnEnable).
  if Core.FileSystem.HasDNSUpgrade() then
    C_Timer.After(0, Core.Guard(S, "bringing your Do Not Sell groups over from an earlier version", function()
      Core.Sync.Check("login")
    end))
  end
  -- The first sync of TSM and RoboTools (Suite/Sync.lua), once the TSM groups have loaded. On every profile, one
  -- these settings never saw included: RoboTools' groups that are in TSM already get their jobs back there.
  C_Timer.After(S.LOGIN_DELAY + 2, Core.Guard(S, "checking that TSM and RoboTools agree", function()
    Core.Sync.Check("login")
  end))
end

function S:OnEnable()
  -- (before the RT Group Picker's exit hook, which writes or cancels what waits: this module starts first)
  S:RegisterEvent("PLAYER_LOGOUT", Core.ProfileMatch.Run, "following a TSM profile renamed just before a reload")
  S.CreateOptions() -- (Suite/Options.lua: the Suite's page, then Profiles)
  CreateMinimapButton()
  S:RegisterEvent("PLAYER_LOGIN", AfterModules, "adding pages for turned-off modules")
  -- (registered here, not as the file loads, so it runs after Suite/Sync.lua's own check: that one reads a rename
  -- made in TSM first and carries what the upgrade holds to the new path)
  Core.Sync.OnCheck(function() S.UpgradeDNS() end)
  -- The old TSM knobs a player tuned become their levers, once (TSM's saved data is loaded before us), and the next
  -- login lines say which
  Core.SafeCall(S, "reading your tuned TSM knobs into RoboTools' levers", Core.Prices.ImportOldLevers)
  S.AddLoginLine(S, "saying which TSM knobs RoboTools read", Core.Prices.TakeImportLine)
  S:RegisterEvent("PLAYER_ENTERING_WORLD", function(...) S.DevStart(...) end, "starting a dev build in dev mode")
  UI.RefreshDevTooltip() -- (debug mode and the dev tooltip are saved: the box is ready again after a reload)
  -- (a dev build's own start-up line says debug is on: one line, not two)
  if Core.IsDebugOn() and not ns.devStart then S:Print("Debug is on. /rts debug off.") end
end
