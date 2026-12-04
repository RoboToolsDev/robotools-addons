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
--   global.windowSizes[window name] = { width, height }: the core's windows' sizes, once resized (UI.SavedSizes)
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
      windowSizes = {}, setupSkipped = {} },
    profile = {},
  },
})
ns.Suite = S
Core.SetProfileOwner(S)
S.WELCOME_DELAY = WELCOME_DELAY

UI.Opacity = function() return S.db and S.db.global.opacity or Core.Config.PANEL_OPACITY end
UI.SavedSizes = function() return S.db and S.db.global.windowSizes end

-- Whether a module can be turned off: every module but the Suite itself and its always-on parts (RT Setup)
local function IsOptional(M)
  return M ~= S and not M.spec.alwaysOn
end

-- The saved on / off setting (missing = on). A change takes effect after a reload: M.enabled is what's running.
local function IsOn(M)
  return S.db.global.enabled[M.name] ~= false
end

local function SetOn(M, on) -- on = nothing saved (an and/or one-liner can't give false-or-nil here)
  if on then S.db.global.enabled[M.name] = nil else S.db.global.enabled[M.name] = false end
end

-- ============================================================================
-- Commands: /rts (long name /robotools). Modules add theirs with S.AddCommand at load time, so a
-- turned-off module's command can still say it's off.
-- ============================================================================

S.commands, S.commandOrder, S.devCommands, S.devOrder = {}, {}, {}, {}

-- name = "mail"; M = its module; help = one line for /rts; fn(rest); hidden = an old name, works but isn't listed
function S.AddCommand(name, M, help, fn, hidden)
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
--     page = fn() -> the page that shows its settings during this step (the one it sends you to) })
-- A No skips just that step unless it endsSetup. The Suite's own tour comes last; its "Got it" ends the setup.
S.setupGateSteps = {}
function S.AddSetupGateStep(M, step)
  step.module = M
  S.setupGateSteps[#S.setupGateSteps + 1] = step
  table.sort(S.setupGateSteps, function(a, b) return a.order < b.order end)
end

-- The minimap button's right-click: a module claims it at load time (label = what its tooltip line says,
-- "RT Mail status"; fn does it), so the Suite's code never calls into a module.
function S.SetMinimapAction(M, label, fn)
  S.minimapAction = { module = M, label = label, fn = fn }
end

-- Troubleshooting commands: /robotools dev <name>, kept out of the normal help list
function S.AddDevCommand(name, M, help, fn)
  S.devCommands[name] = { module = M, help = help, fn = fn }
  S.devOrder[#S.devOrder + 1] = name
end

-- Why a module isn't running this session, or nil if it is
local function OffMessage(M)
  if M.enabled then return end
  return ("%s is turned off. /rts opt to turn it on."):format(M.title)
end
S.OffMessage = OffMessage

-- One help line under the header (the Suite's name is on the header only, so the list stays short)
local function PrintHelpLine(name, help) print(("  %s/rts %s|r - %s"):format(Options.Code("key"), name, help)) end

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

local function OpenOptions()
  if S.page then S.page:Open() end
end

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

-- "/rts <name> <rest>" runs that command with `rest`; "/rts dev <name> <rest>" a troubleshooting one
-- (/robotools is the long name for /rts, and works the same)
S:RegisterSlash(Core.SLASH_KEY, { "/robotools", "/rts" }, function(message)
  local name, rest = strtrim(message or ""):match("^(%S*)%s*(.-)$")
  name = (name or ""):lower()
  if name == "opt" or name == "options" then
    Core.SafeCall(S, "opening the options", OpenOptions)
    return
  end
  local command = S.commands[name]
  if name == "dev" then
    local devName
    devName, rest = (rest or ""):match("^(%S*)%s*(.-)$")
    command = S.devCommands[(devName or ""):lower()]
    if not command then
      S:Print("Troubleshooting commands:")
      for _, listed in ipairs(S.devOrder) do PrintHelpLine("dev " .. listed, S.devCommands[listed].help) end
      return
    end
    name = "dev " .. devName
  end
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

-- A module runs unless it's turned off (parts of the Suite itself, like RT Setup, always run)
Core.SetEnabledCheck(function(M)
  return not IsOptional(M) or IsOn(M)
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
  local checkbox = UI.Checkbox(row)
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

  -- Your TSM setup (everything here changes TSM itself): the Preferred TSM Settings, Share, Backups (RT Setup)
  anchor = page:Group(anchor, "Your TSM setup")
  anchor = page:Header(anchor, "RoboTools Preferred TSM Settings")
  anchor = AddModuleSections(page, "start", anchor)
  anchor = AddModuleSections(page, "main", anchor)
  anchor = page:EndGroup(anchor)

  -- RoboTools: TSM Enhancement Suite (this addon's own settings): one row per module setup step (modules that are on),
  -- Done / To do; then Modules, Look, Help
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

  -- Modules: on/off (a change shows the Reload UI button); what each does is in its tooltip
  anchor = page:Header(anchor, "Modules")
  for _, M in ipairs(Core.moduleOrder) do
    if IsOptional(M) then
      -- (its tip: what it does, plus anything it has to say right now: spec.statusNote() -> text or nil)
      local function Tip()
        local note = M.spec.statusNote and Core.SafeCall(M, "checking its status", M.spec.statusNote)
        local description = tostring(M.spec.description or "")
        return note and (description .. "\n\n" .. Options.Code("bad") .. note .. "|r") or description
      end
      anchor = page:CheckRow(anchor, M.title, function() return IsOn(M) end, function(on) SetOn(M, on) end,
        S.RefreshReloadNeeded, Tip)
    end
  end

  -- Shared by every module
  anchor = page:Header(anchor, "Look (all modules)")
  anchor = page:SliderRow(anchor, "Window background", 0.2, 1, 0.05,
    function() return S.db.global.opacity end,
    function(opacity) S.db.global.opacity = opacity end,
    UI.RelayoutPanels, "How see-through the mailbox and crafting windows are.")
  anchor = page:CheckRow(anchor, "Hide minimap button",
    function() return S.db.global.minimap.hide end,
    SetMinimapHidden, function() end, "/rts opt still opens these settings.")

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
  if not S.db.global.welcomed then
    C_Timer.After(S.WELCOME_DELAY, Core.Guard(S, "welcoming a new player", S.Welcome))
  elseif S.db.global.setupReopen then
    C_Timer.After(S.WELCOME_DELAY, Core.Guard(S, "going on with the setup", S.ResumeSetup))
  end
end

function S:OnEnable()
  S.MarkSetup() -- (defined with the setup steps below)
  CreateOptions()
  CreateProfilesPage()
  CreateMinimapButton()
  S:RegisterEvent("PLAYER_LOGIN", AfterModules, "adding pages for turned-off modules")
end

-- ============================================================================
-- First-run setup: which step is up (Options shows it on every settings page until the setup is over)
-- ============================================================================

local TOUR_ORDER = 1000 -- the tour comes after every module's step

-- The tour: one line per module that's on (its own description), where its page is, and Got it
S.AddSetupGateStep(S, {
  key = "tour", order = TOUR_ORDER, yes = "Got it", no = false,
  title = "You're set!",
  isOpen = function() return true end,
  text = function()
    local lines = { "Your settings are in place. Each part of the Suite has its own page in this list, under " ..
      TITLE .. ":", "" }
    for _, M in ipairs(Core.moduleOrder) do
      if IsOptional(M) and IsOn(M) then
        -- (its description's first line: what it does, not what turning it off does)
        local whatItDoes = tostring(M.spec.description or ""):match("^[^\n]*")
        lines[#lines + 1] = ("%s%s|r: %s"):format(Options.Code("key"), M.title, whatItDoes)
      end
    end
    lines[#lines + 1] = ""
    lines[#lines + 1] = "This page: your TSM setup, its backups, and each part on or off."
    lines[#lines + 1] = "Every command: /rts" --(its own line, so the command never wraps in two)
    return table.concat(lines, "\n")
  end,
  onYes = function() S.db.global.setupDone = true end,
})

-- The step to show now ({ ... } for Options.SetGate), or nil once the setup is over
local function CurrentSetupStep()
  local saved = S.db and S.db.global
  if not saved or saved.setupDone ~= false then return nil end
  for _, step in ipairs(S.setupGateSteps) do
    local isOn = step.module == S or IsOn(step.module)
    if isOn and not saved.setupSkipped[step.key]
      and Core.SafeCall(step.module, "checking a setup step", step.isOpen, S.setupReplay == true) then
      return {
        title = step.title, text = step.text, yes = step.yes, no = step.no, module = step.module,
        page = step.page and Core.SafeCall(step.module, "finding a setup step's page", step.page) or nil,
        onYes = function()
          -- (a Yes that reloads: the settings open again after it, on the next step)
          if step.reloads then saved.setupReopen = true end
          step.onYes()
        end,
        onNo = function()
          if step.endsSetup then saved.setupDone = true else saved.setupSkipped[step.key] = true end
        end,
      }
    end
  end
end
Options.SetGate(CurrentSetupStep)

-- /rts setup (the old "runsetup" still works): go through the setup again; anyone can, it's how a player gets
-- back to it. Until the next reload, steps are asked with replay = true (step 1 shows even when it was applied).
local function RunSetupAgain()
  S.db.global.setupDone, S.db.global.setupSkipped, S.setupReplay = false, {}, true
  OpenOptions()
end
S.AddCommand("setup", S, "run the first-run setup again (its first step can re-apply the Preferred settings, " ..
  "backup first)", RunSetupAgain)
S.AddCommand("runsetup", S, "run the first-run setup again", RunSetupAgain, true)

-- At load: anyone who had the Suite before (already welcomed) never gets the setup; a new install has it to do
function S.MarkSetup()
  local saved = S.db.global
  if saved.setupDone == nil then saved.setupDone = saved.welcomed and true or false end
end

-- A new install's first login: one popup offering to set things up (never again, whatever they pick); Set up
-- opens our own settings window. Waits for the login screen to settle (WELCOME_DELAY) and for combat to end
-- (no popup in the middle of a fight).
UI.Confirm("ROBOTOOLS_WELCOME", "Welcome to " .. TITLE .. "!\n\nSet it up now? It takes a minute: a few " ..
  "quick questions, then you're done.", OpenOptions,
  { accept = "Set up", cancel = "Later", module = S, context = "opening the setup", atTop = true, dim = false })

-- After a setup step's reload: the settings window opens again, on the next step (once; it's ours, so even
-- in combat)
function S.ResumeSetup()
  if not S.db.global.setupReopen then return end
  S.db.global.setupReopen = nil
  if S.db.global.setupDone == false then OpenOptions() end
end

function S.Welcome()
  if S.db.global.welcomed then return end
  if InCombatLockdown() then
    S:RegisterEvent("PLAYER_REGEN_ENABLED", S.Welcome, "welcoming a new player after combat")
    return
  end
  S:UnregisterEvent("PLAYER_REGEN_ENABLED")
  S.db.global.welcomed = true
  UI.ShowConfirm("ROBOTOOLS_WELCOME")
end
