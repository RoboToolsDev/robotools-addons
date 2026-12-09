-- RoboTools: TSM Enhancement Suite: QOL tools for TradeSkillMaster, one module per folder (RTMail/, RTMatLink/,
-- RTTooltip/, RTGroupPicker/, RTSetup/, RTBags/).
-- This file is the Suite itself: its options page (module on/off + settings shared by every module), the
-- Profiles page, the minimap button, /rts and the first-login welcome. It loads before the modules, so it's
-- the first module the core sets up at login.

local _, ns = ...
local Core = ns.Core
local UI, Options = Core.UI, Core.Options

local TITLE = Core.Config.TITLE
local ICON = "Interface\\Icons\\INV_Misc_Gear_01"
local MINIMAP_NAME = "RoboTools_TSMSuite" -- the minimap button's name in LibDataBroker / LibDBIcon
local WELCOME_DELAY = 3 -- seconds after login before the first-login welcome (the login screen settles first)
local ENABLE_ROW_WIDTH = 200 -- a module page's Enable row (its checkbox and label)

-- RoboTools_TSMSuiteDB = { schema = 2, modules = { [module name] = that module's settings },
--   errors = { the error log, newest first (Core/Errors.lua) } }.
-- Root migrations are only for the file's own layout; each module migrates its own settings.
--   schema = 2 (the modules' keys became their RT names)

-- The modules' saved keys before the RT rename -> now (frozen for migrations: they never change). Root migration 2
-- moves each module's settings; the Suite's schema 5 moves the on / off switches keyed by the same names.
local OLD_MODULE_KEYS = {
  MailFix = "RTMail", TSMBags = "RTBags", CraftLinks = "RTMatLink",
  GroupPicker = "RTGroupPicker", PriceTooltip = "RTTooltip", QuickSetup = "RTSetup",
}

-- Moves each saved[oldKey] to saved[newKey] (an entry already there wins), clearing the old key. Safe to run twice.
local function MoveOldKeys(saved)
  for oldKey, newKey in pairs(OLD_MODULE_KEYS) do
    if saved[oldKey] ~= nil then
      if saved[newKey] == nil then saved[newKey] = saved[oldKey] end
      saved[oldKey] = nil
    end
  end
end

Core.SetSavedRoot("RoboTools_TSMSuiteDB", {
  schema = 2,
  migrations = {
    [2] = function(root)
      if type(root.modules) == "table" then MoveOldKeys(root.modules) end
    end,
  },
})

-- ============================================================================
-- Saved settings: RoboTools_TSMSuiteDB.modules.Suite (see Core.lua for the shape)
--   global.enabled[module name] = false when turned off (missing = on)
--   global.minimap = { hide, minimapPos }; global.opacity = side panel background (every module)
--   global.welcomed = true once the first-login welcome was shown (or for anyone who had the Suite before it)
--   global.setupDone = true once the first-run setup is over (finished, or No on its first step), false while a
--     new install still has it to do; set to true at load for anyone who had the Suite before it (welcomed)
--   global.setupSkipped[step key] = true: that setup step was skipped
--   global.setupReopen = true: a setup step reloaded the UI; the settings open again after the next login
--   global.reopenPage = a page's name: one of our reloads ran while the settings showed that page; it opens again
--     after the next login (once; the setup's own reopen wins)
--   global.windowSizes[window name] = { width, height }: the core's windows' sizes, once resized (UI.SavedSizes)
--   global.dns[base item string] = true: the old hand-set DNS list (Core.DoNotSell), emptied into TSM's DNS group
--     by Core.FileSystem.Upgrade (ADR 0014). A new key with a default needs no schema bump.
--   global.equipment[base item string] = true: the items marked Equipment by hand (Core.EquipmentList; rtequipment is
--     this list or an equipment set). Same: no schema bump.
--   global.moves = the waiting group moves: the batch of changes to TSM's groups that TSM hasn't loaded yet, tied
--     to the TSM profile it was made in (Core/TSM/Moves.lua says what it holds; RT Group Picker and RT Setup go
--     through it). The core makes its tables as it needs them. A new key with a default: no schema bump.
--   global.fileSystem = the Suite's file system (Core/FileSystem.lua says what it holds: the groups' attributes, like
--     Do Not Sell; an earlier build's RoboTools-only folders until the core turns them into TSM groups at login).
--     The core makes its tables as it needs them. A new key with a default: no schema bump (that upgrade needs
--     TSM loaded, so it runs at login, not as a migration).
--   global.sync[TSM profile] = the snapshot of TSM's groups at the last sync (Core/Sync.lua): which groups there were
--     and which had operations of their own. A new key with a default: no schema bump.
--   global.debug, global.devTooltip = the two debug switches (/rts debug on|off, /rts dtt on|off; Core/Errors.lua
--     says how they work, UI/DevTooltip.lua is the box). Both false until turned on; debug off clears the box too.
--     New keys with defaults: no schema bump.
--   profiles / assign: the profile list and which realm + faction uses which, for every module
--     (Core.SetProfileOwner). Each module keeps its own settings per profile name.
--   schema = 5 (2: 1.0.2 drops global.imported, the marker of the removed import from the old addons;
--     3: 1.3.0 welcome on a new install: existing settings count as already welcomed;
--     4: the "Match TSM's theme" toggle is gone (always on): drops global.matchTheme. Never reuse that key;
--     5: the modules' names are their RT names: global.enabled keys and the setup import window's size key)
-- ============================================================================

local S = Core:NewModule("Suite", {
  title = TITLE,
  schema = 5,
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
      if type(global.enabled) == "table" then MoveOldKeys(global.enabled) end
      local sizes = global.windowSizes
      if type(sizes) == "table" and sizes.RoboToolsQuickSetupImport ~= nil then
        if sizes.RoboTools_RTSetupImportWindow == nil then
          sizes.RoboTools_RTSetupImportWindow = sizes.RoboToolsQuickSetupImport
        end
        sizes.RoboToolsQuickSetupImport = nil
      end
    end,
  },
  defaults = {
    global = { enabled = {}, minimap = { hide = false }, opacity = Core.Config.PANEL_OPACITY, welcomed = false,
      windowSizes = {}, setupSkipped = {}, dns = {}, equipment = {}, moves = {}, fileSystem = {}, sync = {},
      debug = false, devTooltip = false },
    profile = {},
  },
})
ns.Suite = S
Core.SetProfileOwner(S)
S.WELCOME_DELAY = WELCOME_DELAY

-- The DNS flag's list (Core.DoNotSell) is saved here, account-wide
Core.DoNotSell.UseStore(function() return S.db and S.db.global.dns end)
-- ...and so is the list of items marked Equipment by hand (Core.EquipmentList)
Core.EquipmentList.UseStore(function() return S.db and S.db.global.equipment end)
-- ...and the waiting group moves (Core/TSM/Moves.lua), tied to the TSM profile they were made in
Core.UseMovesStore(function() return S.db and S.db.global.moves end)
-- ...and the Suite's file system (Core/FileSystem.lua): the groups' attributes
Core.UseFileSystemStore(function() return S.db and S.db.global.fileSystem end)
-- ...and what the sync last saw of each TSM profile's groups (Core/Sync.lua), to tell which side changed
Core.UseSyncStore(function() return S.db and S.db.global.sync end)
-- ...and the two debug switches (Core.IsDebugOn, UI.IsDevTooltipOn)
Core.UseDebugStore(function() return S.db and S.db.global end)

UI.Opacity = function() return S.db and S.db.global.opacity or Core.Config.PANEL_OPACITY end
UI.SavedSizes = function() return S.db and S.db.global.windowSizes end

-- Whether a module can be turned off: all but the Suite, its always-on parts (RT Setup) and hidden ones (Core.IsHidden)
local function IsOptional(M)
  return M ~= S and not M.spec.alwaysOn and not Core.IsHidden(M)
end

-- A module that only works inside another one (spec.partOf = that module's name; RT Group Picker docks on RT Bags,
-- Robot after UAT 1zb r8): it's listed right under it, and it's off whenever that one is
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
local function SetOn(M, on) -- on = nothing saved (an and/or one-liner can't give false-or-nil here)
  if on then S.db.global.enabled[M.name] = nil else S.db.global.enabled[M.name] = false end
  for _, part in ipairs(PartsOf(M)) do
    if on then S.db.global.enabled[part.name] = nil else S.db.global.enabled[part.name] = false end
  end
end
S.SetOn = SetOn -- (the first-run setup's "which parts do you want on?" step)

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
-- order = where it goes in the list (lowest first).
S.setupSteps = {}
function S.AddSetupStep(M, label, isDone, open, order)
  S.setupSteps[#S.setupSteps + 1] = { module = M, label = label, isDone = isDone, open = open, order = order or 99 }
  table.sort(S.setupSteps, function(a, b) return a.order < b.order end)
end

-- First-run setup: a new install goes through these steps before its settings pages show (each page
-- shows the step that's up instead, Options.SetGate). Modules add theirs at load time:
--   S.AddSetupGateStep(M, { key (saved when skipped), order (lowest first), isOpen = fn(replay) -> true while
--     it's still to do (replay = /rts setup is going through it again), title, text = fn(), yes,
--     no (false = no second button), onYes = fn() (inside the click),
--     endsSetup = true: its No ends the whole setup (everything shows as it always did),
--     reloads = true: its Yes reloads the UI, so the settings open again after the reload, on the next step,
--     onNo = fn() (optional: what its No also does, after the skip is saved),
--     checks = fn() -> checkboxes, checksTitle = fn() -> their heading, footer = fn() -> a line under the buttons
--     (Options.SetGate has the shapes),
--     page = fn() -> the page that shows its settings during this step (the one it sends you to) })
-- A No skips just that step unless it endsSetup. The Suite's own tour comes last; its "Got it" ends the setup.
S.setupGateSteps = {}
function S.AddSetupGateStep(M, step)
  step.module = M
  S.setupGateSteps[#S.setupGateSteps + 1] = step
  table.sort(S.setupGateSteps, function(a, b) return a.order < b.order end)
end

-- What running the setup again clears (Robot, UAT 1w): a module says, at load time, what it wipes (text = a line the
-- "Run the setup again?" question shows, so nothing is cleared unannounced) and how (fn, run when the player
-- answers Run it again; it keeps a copy of what it clears). The first setup never clears anything.
S.setupResets = {}
function S.AddSetupReset(M, text, fn)
  S.setupResets[#S.setupResets + 1] = { module = M, text = text, fn = fn }
end

-- The minimap button's right-click: a module claims it at load time (label = what its tooltip line says,
-- "RT Mail status"; fn does it), so the Suite's code never calls into a module.
function S.SetMinimapAction(M, label, fn)
  S.minimapAction = { module = M, label = label, fn = fn }
end

-- Troubleshooting tools: /rts debug <name> [rest], kept out of the normal help list and only run while debug mode is
-- on (/rts debug on). They used to be /rts dev <name>.
function S.AddDebugCommand(name, M, help, fn)
  S.debugCommands[name] = { module = M, help = help, fn = fn }
  S.debugOrder[#S.debugOrder + 1] = name
end

-- Why a module isn't running this session, or nil if it is
local function OffMessage(M)
  if M.enabled then return end
  return ("%s is turned off. /rts opt to turn it on."):format(M.title)
end
S.OffMessage = OffMessage

-- One help line under the header (the Suite's name is on the header only, so the list stays short)
local function PrintHelpLine(name, help) print(("  %s/rts %s|r - %s"):format(Options.Code("key"), name, help)) end
S.PrintHelpLine = PrintHelpLine -- (Suite/Debug.lua lists the debug tools with it)

-- The modules' commands in the order they load, then the Suite's own (errors, setup) at the bottom
local function PrintHelp()
  S:Print(("v%s. Commands:"):format(Core.Version()))
  PrintHelpLine("opt", "open the options")
  for _, ownCommands in ipairs({ false, true }) do
    for _, name in ipairs(S.commandOrder) do
      if (S.commands[name].module == S) == ownCommands then PrintHelpLine(name, S.commands[name].help) end
    end
  end
end

local function OpenOptions() -- (during the setup, on the page of the step that's up)
  local home = S.db and S.db.global.setupDone == false and Options.SetupHome() or S.page
  if home then home:Open() end
end
S.OpenOptions = OpenOptions -- (Suite/Setup.lua opens the settings on the setup's step)

-- The error log as copyable text (Core/Errors.lua); "/rts errors clear" (or the old "/rts clearlog") empties it
local function OpenErrorLog(rest)
  if strtrim(rest or ""):lower() ~= "clear" then
    UI.OpenCopyWindow(TITLE .. ": error log", Core.Errors.Report())
    return
  end
  Core.Errors.Clear()
  S:Print("Error log cleared.")
end
S.AddCommand("errors", S, "copy the error log into a bug report (\"errors clear\" empties it)", OpenErrorLog)
S.AddCommand("clearlog", S, "empty the error log", function() OpenErrorLog("clear") end, true)

-- "/rts <name> <rest>" runs that command with `rest` (/robotools is the long name for /rts, and works the same)
S:RegisterSlash(Core.SLASH_KEY, { "/robotools", "/rts" }, function(message)
  local name, rest = strtrim(message or ""):match("^(%S*)%s*(.-)$")
  name = (name or ""):lower()
  if name == "opt" or name == "options" then
    Core.SafeCall(S, "opening the options", OpenOptions)
    return
  end
  local command = S.commands[name]
  if not command then
    PrintHelp()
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

local function SetMinimapHidden(hide)
  S.db.global.minimap.hide = hide
  if minimapButtons then
    if hide then minimapButtons:Hide(MINIMAP_NAME) else minimapButtons:Show(MINIMAP_NAME) end
  end
end

local function CreateMinimapButton()
  if not LibStub then return end
  local dataBroker = LibStub("LibDataBroker-1.1", true)
  local iconLibrary = LibStub("LibDBIcon-1.0", true)
  if not dataBroker or not iconLibrary then return end
  local launcher = dataBroker:NewDataObject(MINIMAP_NAME, {
    type = "launcher",
    text = TITLE,
    icon = ICON,
    OnClick = function(_, mouseButton)
      local action = S.minimapAction
      if mouseButton == "RightButton" and action then
        local offMessage = OffMessage(action.module)
        if offMessage then
          S:Print(offMessage)
        else
          Core.SafeCall(action.module, "running the minimap button's right-click", action.fn)
        end
      else
        Core.SafeCall(S, "opening the options", OpenOptions)
      end
    end,
    OnTooltipShow = function(tooltip)
      local Theme = Core.Theme
      tooltip:AddLine(TITLE, Theme.Color("accent"))
      tooltip:AddLine(Core.RealmFaction(), Theme.Color("textDim"))
      tooltip:AddLine("Profile: " .. S.db:GetProfileName(), Theme.Color("textDim"))
      tooltip:AddLine("Left-click: options", Theme.Color("text"))
      if S.minimapAction then
        tooltip:AddLine("Right-click: " .. S.minimapAction.label, Theme.Color("text"))
      end
    end,
  })
  -- (no launcher: something else already took that name with the data broker. No button then, rather than an
  -- error that would stop the rest of the Suite's startup.)
  if not launcher then return end
  iconLibrary:Register(MINIMAP_NAME, launcher, S.db.global.minimap)
  minimapButtons = iconLibrary
end

-- ============================================================================
-- Options: the Suite's page (parent of every module's page)
-- ============================================================================

-- Sections other modules put on the Suite's page (RT Setup's Preferred settings, Share, Backups).
-- Both slots sit in the "Your TSM setup" group: slot = "start" (inside its RoboTools Preferred TSM Settings
-- section) or "main" (sections of their own after it, each starting with page:Header);
-- build(page, anchor) adds them and returns the new anchor. Added at load time, built with the page.
S.pageSections = { start = {}, main = {} }
function S.AddPageSection(slot, M, build)
  table.insert(S.pageSections[slot], { module = M, build = build })
end

local function AddModuleSections(page, slot, anchor)
  for _, section in ipairs(S.pageSections[slot]) do
    anchor = Core.SafeCall(section.module, "building its part of the Suite page", section.build, page, anchor)
      or anchor
  end
  return anchor
end

-- Whether module on / off changes wait for a reload: shows / hides the Reload UI button on every page
function S.RefreshReloadNeeded()
  local changed = false
  for _, M in ipairs(Core.moduleOrder) do
    if IsOptional(M) and IsOn(M) ~= M.enabled then changed = true end
  end
  Options.SetReloadNeeded(changed)
end

-- Every module's own page gets an Enable checkbox on the left, under its title and description (the page
-- puts page.enableRow just above its first section): the same setting as its box in the Suite page's
-- Modules list (they always match)
Options.EnableRow = function(page)
  local M = page.M
  if not IsOptional(M) then return end
  local row = CreateFrame("Frame", nil, page.panel)
  row:SetSize(ENABLE_ROW_WIDTH, Options.CHECKBOX_ROW)
  local checkbox = UI.Checkbox(row, nil, M)
  UI.SetDevName(checkbox, "Enable " .. tostring(M.title))
  checkbox:SetPoint("LEFT", row, "LEFT", 0, 0)
  local text = Core.Theme.Text(row:CreateFontString(nil, "ARTWORK"), "text")
  text:SetPoint("LEFT", checkbox, "RIGHT", 6, 0)
  text:SetText("Enable")
  page.enableRow = row
  checkbox:SetScript("OnClick", Core.Guard(S, "turning a module on or off", function(self)
    SetOn(M, self:GetChecked() and true or false)
    S.RefreshReloadNeeded()
  end))
  Options.AddTip(checkbox, "Enable " .. M.title, "Turns this module on or off.\nTakes effect after a reload.", S)
  page.enableCheck = checkbox
  page:Loader(function() checkbox:SetChecked(IsOn(M)) end)
end

local function CreateOptions()
  -- Named by the TOC's title when it adds to ours (a local test build's longer title), so the Options list
  -- shows which copy this is; otherwise the usual name
  local tocTitle = Core.Meta("Title")
  local name = type(tocTitle) == "string" and tocTitle:find(TITLE, 1, true) == 1 and tocTitle or TITLE
  local page = Options.NewPage(S, { title = name, shortTitle = "Suite" })
  S.page = page
  local anchor = page:Text(page.title, "Tools for TradeSkillMaster. Each module has its own page under this one.",
    nil, -8)

  -- The page, top to bottom, is the order a new player goes in (Robot, UAT 1t): the Preferred TSM Settings, then the
  -- setup steps (Banker and Disenchanter), then Look, then the rest of your TSM setup (profile, share and backups),
  -- then the modules on and off, then Help.
  anchor = page:Group(anchor, "Your TSM setup")
  anchor = page:Header(anchor, "RoboTools Preferred TSM Settings")
  anchor = AddModuleSections(page, "start", anchor)
  anchor = page:EndGroup(anchor)

  -- Getting started: one row per module setup step (modules that are on), Done / To do; then Look (shared by every
  -- module)
  anchor = page:Group(anchor, TITLE)
  anchor = page:Header(anchor, "Getting started")
  local stepRows = {}
  for _, step in ipairs(S.setupSteps) do
    -- (the Suite page is built before the other modules start, so ask the on / off setting itself)
    if IsOn(step.module) then
      local button = Options.SmallButton(page.panel, step.label, 300)
      button:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -8)
      button:SetScript("OnClick", Core.Guard(step.module, "opening a setup step", function() step.open() end))
      local mark = Core.Theme.Text(page.panel:CreateFontString(nil, "ARTWORK"), "text") -- "Done" / "To do"
      mark:SetPoint("LEFT", button, "RIGHT", 8, 0)
      stepRows[#stepRows + 1] = { step = step, button = button, mark = mark }
      anchor = button
    end
  end
  page.setupRows = stepRows
  page:Loader(function()
    for _, stepRow in ipairs(stepRows) do
      local step = stepRow.step
      local done = Core.SafeCall(step.module, "checking a setup step", step.isDone)
      stepRow.mark:SetText(done and (Options.Code("good") .. "Done|r") or (Options.Code("dim") .. "To do|r"))
      Options.Glow(stepRow.button, not done) -- (a step still to do glows)
    end
  end)

  -- Shared by every module
  anchor = page:Header(anchor, "Look (all modules)")
  anchor = page:SliderRow(anchor, "Window background", 0.2, 1, 0.05,
    function() return S.db.global.opacity end,
    function(opacity) S.db.global.opacity = opacity end,
    UI.RelayoutPanels, "How see-through your bags, the mailbox and crafting windows are.", "global.opacity")
  anchor = page:CheckRow(anchor, "Hide minimap button",
    function() return S.db.global.minimap.hide end,
    SetMinimapHidden, function() end, "/rts opt still opens these settings.", "global.minimap.hide")

  anchor = page:EndGroup(anchor)

  -- The rest of your TSM setup (everything here changes TSM itself): the TSM profile, share and backups (RT Setup)
  anchor = page:Group(anchor, "Your TSM profile and backups")
  anchor = AddModuleSections(page, "main", anchor)
  anchor = page:EndGroup(anchor)

  -- Modules: on/off (a change shows the Reload UI button); what each does is in its tooltip
  anchor = page:Header(anchor, "Modules")
  for _, M in ipairs(S.ModuleList()) do
    if IsOptional(M) then
      -- (its tip: what it does, plus anything it has to say right now: spec.statusNote() -> text or nil)
      local function Tip()
        local note = M.spec.statusNote and Core.SafeCall(M, "checking its status", M.spec.statusNote)
        local description = tostring(M.spec.description or "")
        return note and (description .. "\n\n" .. Options.Code("bad") .. note .. "|r") or description
      end
      -- (a part, RT Group Picker, sits right under its module and goes off with it: the page redraws so its box
      -- follows)
      anchor = page:CheckRow(anchor, M.title, function() return IsOn(M) end, function(on) SetOn(M, on) end,
        function()
          S.RefreshReloadNeeded()
          page:Reload()
        end, Tip, "global.enabled." .. M.name .. " (nothing saved = on)")
    end
  end

  anchor = page:Header(anchor, "Help")
  anchor = page:Text(anchor, "Commands: /rts (or /robotools). Found a bug? Report it at " ..
    Core.Config.BUG_URL .. " with the error log below.")
  local errorsButton = Options.SmallButton(page.panel, "Show error log", 160)
  errorsButton:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -10)
  errorsButton:SetScript("OnClick", Core.Guard(S, "showing the error log", function() OpenErrorLog() end))
  local errorsText = Core.Theme.Text(page.panel:CreateFontString(nil, "ARTWORK"), "dim")
  errorsText:SetPoint("LEFT", errorsButton, "RIGHT", 10, 0)
  page:Loader(function()
    local thisSession, earlier = Core.Errors.Split()
    local text = #thisSession == 0 and "No errors this session." or
      (#thisSession == 1 and "1 error this session." or (#thisSession .. " errors this session."))
    if #earlier > 0 then
      text = text .. (" %s(%d from the last %d days)|r"):format(Options.Code("dim"), #earlier, Core.Errors.KEEP_DAYS)
    end
    errorsText:SetText(text)
  end)

  page:Loader(S.RefreshReloadNeeded)
  page:Register()
end

-- Profiles: its own page under the Suite's. One profile for every module: each module's per-realm settings
-- (like RT Mail's alts) follow the profile picked here. The Suite still owns the list.
local function CreateProfilesPage()
  local page = Options.NewPage(S, {
    title = "Profiles",
    parent = S.page,
    noEnable = true,
    popupPrefix = "ROBOTOOLS",
    profileText = {
      copy = "Copy every setting from \"%s\" into \"%s\"? This replaces its settings in every module, "
        .. "like RT Mail's Banker and Disenchanter.",
      reset = "Reset profile \"%s\" to the defaults? This clears its settings in every module, "
        .. "like RT Mail's Banker and Disenchanter.",
    },
  })
  S.profilesPage = page
  -- (a new player wondered whether they had to do something here: the first line says they don't)
  local intro = page:Text(page.title, "Most players never need this page. Every realm and faction gets its own " ..
    "profile on its own, and your characters there share it.", nil, -8)
  page:ProfileSection(intro, "A profile holds the settings that differ by realm, like RT Mail's Banker and " ..
    "Disenchanter.")
  page:Register()
end

-- A turned-off module still gets a child page, saying why it's off, with its Enable box to turn it back on
local function CreateOffPage(M)
  local page = Options.NewPage(M, { parent = S.page })
  M.offPage = page
  local note = page:Text(page.title, "", "header", -12)
  page:EnableUnder(note)
  page:Loader(function() note:SetText(OffMessage(M) or "") end)
  page:Register()
end

-- After every module had its turn at login (the core runs PLAYER_LOGIN handlers after every OnEnable):
-- child pages for the ones that are off; the welcome on a new install
local function AfterModules()
  for _, M in ipairs(Core.moduleOrder) do
    if IsOptional(M) and not M.enabled then CreateOffPage(M) end
  end
  -- Every page is made: under RoboTools: TSM Enhancement Suite, Profiles first, then the modules a-z
  Options.RegisterChildren(function(page) return page == S.profilesPage end, "Module Options")
  S.SetupDebugPage() -- (Suite/Debug.lua: the Debug page, listed only while debug mode is on)
  if not S.db.global.welcomed then
    C_Timer.After(S.WELCOME_DELAY, Core.Guard(S, "welcoming a new player", S.Welcome))
  elseif S.db.global.setupReopen then
    C_Timer.After(S.WELCOME_DELAY, Core.Guard(S, "going on with the setup", S.ResumeSetup))
  elseif S.db.global.reopenPage then
    C_Timer.After(S.WELCOME_DELAY, Core.Guard(S, "opening the settings again", S.ReopenPage))
  end
  S.reopenPage, S.db.global.reopenPage = S.db.global.reopenPage, nil -- (once, whichever way it went)
  -- The first sync of TSM and RoboTools (Suite/Sync.lua), once the welcome and the TSM groups are behind. Only for
  -- a profile RoboTools built its groups in: a player who never did has nothing of ours to put in order.
  if Core.DNSGroup.State() ~= nil then
    C_Timer.After(S.WELCOME_DELAY + 2, Core.Guard(S, "checking that TSM and RoboTools agree", function()
      Core.Sync.Check("login")
    end))
  end
end

function S:OnEnable()
  S.MarkSetup() -- (defined with the setup steps below)
  CreateOptions()
  CreateProfilesPage()
  CreateMinimapButton()
  S:RegisterEvent("PLAYER_LOGIN", AfterModules, "adding pages for turned-off modules")
  S:RegisterEvent("PLAYER_ENTERING_WORLD", function(...) S.DevStart(...) end, "starting a dev build in dev mode")
  UI.RefreshDevTooltip() -- (debug mode and the dev tooltip are saved: the box is ready again after a reload)
  if Core.IsDebugOn() then S:Print("Debug is on. /rts debug off.") end
end

-- (The first-run setup, /rts setup and the welcome are in Suite/Setup.lua.)
