-- RoboTools TSM Suite: QOL tools for TradeSkillMaster, one module per folder (GroupMailFix/, CraftLinks/,
-- PriceTooltip/, GroupPicker/, QuickSetup/, TSMBags/).
-- This file is the Suite itself: its options page (module on/off + settings shared by every module), the
-- Profiles page, the minimap button, /robotools and the first-login welcome.
-- It loads before the modules, so it's the first module the core sets up at login.

local _, ns = ...
local Core = ns.Core
local UI, Options = Core.UI, Core.Options

local TITLE = Core.Config.TITLE
local ICON = "Interface\\Icons\\INV_Misc_Gear_01"
local MINIMAP_NAME = "RoboTools_TSMSuite" -- the minimap button's name in LibDataBroker / LibDBIcon
local WELCOME_DELAY = 3 -- seconds after login before the first-login welcome (the login screen settles first)

-- RoboTools_TSMSuiteDB = { schema = 1, modules = { [module name] = that module's settings },
--   errors = { the error log, newest first (Core/Errors.lua) } }.
-- Root migrations are only for the file's own layout; each module migrates its own settings.
Core.SetSavedRoot("RoboTools_TSMSuiteDB", { schema = 1, migrations = {} })

-- ============================================================================
-- Saved settings: RoboTools_TSMSuiteDB.modules.Suite (see Core.lua for the shape)
--   global.enabled[module name] = false when turned off (missing = on)
--   global.minimap = { hide, minimapPos }; global.opacity = side panel background (every module)
--   global.welcomed = true once the first-login welcome was shown (or for anyone who had the Suite before it)
--   global.windowSizes[window name] = { width, height }: the core's windows' sizes, once resized (UI.SavedSizes)
--   profiles / assign: the profile list and which realm + faction uses which, for every module
--     (Core.SetProfileOwner). Each module keeps its own settings per profile name.
--   schema = 4 (2: 1.0.2 drops global.imported, the marker of the removed import from the old addons;
--     3: 1.3.0 welcome on a new install: existing settings count as already welcomed;
--     4: the "Match TSM's theme" toggle is gone (always on): drops global.matchTheme. Never reuse that key.)
-- ============================================================================

local S = Core:NewModule("Suite", {
  title = TITLE,
  schema = 4,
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
  },
  defaults = {
    global = { enabled = {}, minimap = { hide = false }, opacity = Core.Config.PANEL_OPACITY, welcomed = false,
      windowSizes = {} },
    profile = {},
  },
})
ns.Suite = S
Core.SetProfileOwner(S)
S.WELCOME_DELAY = WELCOME_DELAY

UI.Opacity = function() return S.db and S.db.global.opacity or Core.Config.PANEL_OPACITY end
UI.SavedSizes = function() return S.db and S.db.global.windowSizes end

-- Whether a module can be turned off: every module but the Suite itself and its always-on parts (Quick Setup)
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
-- Commands: /robotools (alias /rts). Modules add theirs with S.AddCommand at load time, so a
-- turned-off module's command can still say it's off.
-- ============================================================================

S.commands, S.commandOrder = {}, {}
S.devCommands, S.devOrder = {}, {}

-- name = "status"; M = the module it belongs to; help = one line for /robotools; fn(rest)
function S.AddCommand(name, M, help, fn)
  S.commands[name] = { module = M, help = help, fn = fn }
  S.commandOrder[#S.commandOrder + 1] = name
end

-- Getting started: steps a new player does once, listed on the Suite page with a button and Done / To do.
-- Modules add theirs at load time. label = what to do; isDone() = true when done; open() = take them there;
-- order = where it goes in the list (lowest first).
S.setupSteps = {}
function S.AddSetupStep(M, label, isDone, open, order)
  S.setupSteps[#S.setupSteps + 1] = { module = M, label = label, isDone = isDone, open = open, order = order or 99 }
  table.sort(S.setupSteps, function(a, b) return a.order < b.order end)
end

-- The minimap button's right-click: a module claims it at load time (label = what its tooltip line says,
-- "Group Mail Fix status"; fn does it), so the Suite's code never calls into a module.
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
  return ("%s is turned off. /robotools opt to turn it on."):format(M.title)
end
S.OffMessage = OffMessage

local function PrintHelp()
  S:Print(("v%s. Commands (/robotools or /rts):"):format(Core.Version()))
  S:Print("  /robotools opt - open the options")
  for _, name in ipairs(S.commandOrder) do
    S:Print(("  /robotools %s - %s"):format(name, S.commands[name].help))
  end
end

local function OpenOptions()
  if S.page then S.page:Open() end
end

-- The error log as copyable text (Core/Errors.lua); "/robotools errors clear" empties it
local function ShowErrors(rest)
  if strtrim(rest or ""):lower() == "clear" then
    Core.Errors.Clear()
    S:Print("Error log cleared.")
    return
  end
  UI.ShowCopyWindow(TITLE .. ": error log", Core.Errors.Report())
end
S.AddCommand("errors", S, "show the error log to copy into a bug report (/robotools errors clear empties it)",
  ShowErrors)

-- "/robotools <name> <rest>" runs that command with `rest`; "/robotools dev <name> <rest>" a troubleshooting one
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
      for _, listed in ipairs(S.devOrder) do
        S:Print(("  /robotools dev %s - %s"):format(listed, S.devCommands[listed].help))
      end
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
    Core.SafeCall(command.module, "running /robotools " .. name, command.fn, rest)
  end
end)

-- ============================================================================
-- Which modules run this session
-- ============================================================================

-- A module runs unless it's turned off (parts of the Suite itself, like Quick Setup, always run)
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
  iconLibrary:Register(MINIMAP_NAME, launcher, S.db.global.minimap)
  minimapButtons = iconLibrary
end

-- ============================================================================
-- Options: the Suite's page (parent of every module's page)
-- ============================================================================

-- Sections other modules put on the Suite's page (Quick Setup's Preferred settings, Share, Backups).
-- Both slots sit in the "Your TSM setup" group: slot = "start" (inside its RoboTools Preferred TSM Settings
-- section) or "main" (sections of their own after it, each starting with page:Header);
-- build(page, anchor) adds them and returns the new anchor. Added at load time, built with the page.
S.pageSections = { start = {}, main = {} }
function S.AddPageSection(slot, M, build)
  table.insert(S.pageSections[slot], { module = M, build = build })
end

local function BuildSections(page, slot, anchor)
  for _, section in ipairs(S.pageSections[slot]) do
    anchor = Core.SafeCall(section.module, "building its part of the Suite page", section.build, page, anchor)
      or anchor
  end
  return anchor
end

-- Whether module on / off changes wait for a reload: shows / hides the Reload UI button on every page
function S.UpdateReload()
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
  row:SetSize(200, 26)
  local checkbox = CreateFrame("CheckButton", nil, row, "UICheckButtonTemplate")
  checkbox:SetSize(26, 26)
  checkbox:SetPoint("LEFT", row, "LEFT", -4, 0) -- (the box's art has a little room on its left)
  local text = row:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
  text:SetPoint("LEFT", checkbox, "RIGHT", 2, 0)
  text:SetText("Enable")
  page.enableRow = row
  checkbox:SetScript("OnClick", Core.Guard(S, "turning a module on or off", function(self)
    SetOn(M, self:GetChecked() and true or false)
    S.UpdateReload()
  end))
  Options.AddTip(checkbox, "Enable " .. M.title, "Turns this module on or off. Takes effect after a Reload UI.", S)
  page.enableCheck = checkbox
  page:Loader(function() checkbox:SetChecked(IsOn(M)) end)
end

local function CreateOptions()
  -- Named by the TOC's title when it adds to ours (a local test build's longer title), so the Options list
  -- shows which copy this is; otherwise the usual name
  local tocTitle = Core.Meta("Title")
  local name = type(tocTitle) == "string" and tocTitle:find(TITLE, 1, true) == 1 and tocTitle or TITLE
  local page = Options.NewPage(S, { title = name })
  S.page = page
  local anchor = page:Text(page.title, "Tools for TradeSkillMaster. Each module has its own page under this one.",
    nil, -8)

  -- Your TSM setup (everything here changes TSM itself): the Preferred TSM Settings, Share, Backups (Quick Setup)
  anchor = page:Group(anchor, "Your TSM setup")
  anchor = page:Header(anchor, "RoboTools Preferred TSM Settings")
  anchor = BuildSections(page, "start", anchor)
  anchor = BuildSections(page, "main", anchor)
  anchor = page:EndGroup(anchor)

  -- RoboTools TSM Suite (this addon's own settings): one row per module setup step (modules that are on),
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
      local mark = page.panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight") -- "Done" / "To do"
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
      anchor = page:CheckRow(anchor, M.title, function() return IsOn(M) end, function(on) SetOn(M, on) end,
        S.UpdateReload, M.spec.description)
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
    SetMinimapHidden, function() end)

  anchor = page:Header(anchor, "Help")
  anchor = page:Text(anchor, "Commands: /robotools (or /rts). Found a bug? Report it at " ..
    Core.Config.BUG_URL .. " with the error log below.")
  local errorsButton = Options.SmallButton(page.panel, "Show error log", 160)
  errorsButton:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -10)
  errorsButton:SetScript("OnClick", Core.Guard(S, "showing the error log", function() ShowErrors() end))
  local errorsText = page.panel:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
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

  page:Loader(S.UpdateReload)
  page:Register()
end

-- Profiles: its own page under the Suite's. One profile for every module: each module's per-realm settings
-- (like Group Mail Fix's alts) follow the profile picked here. The Suite still owns the list.
local function CreateProfilesPage()
  local page = Options.NewPage(S, {
    title = "Profiles (optional)",
    parent = S.page,
    noEnable = true,
    popupPrefix = "ROBOTOOLS",
    profileText = {
      copy = "Copy every setting from \"%s\" into \"%s\"? This replaces its settings in every module, "
        .. "like Group Mail Fix's Banker and Disenchanter.",
      reset = "Reset profile \"%s\" to the defaults? This clears its settings in every module, "
        .. "like Group Mail Fix's Banker and Disenchanter.",
    },
  })
  S.profilesPage = page
  -- (a new player wondered whether they had to do something here: the first line says they don't)
  local intro = page:Text(page.title, "Most players never need this page. Every realm and faction gets its own " ..
    "profile on its own, and your characters there share it.", nil, -8)
  page:ProfileSection(intro, "A profile holds the settings that differ by realm, like Group Mail Fix's Banker and " ..
    "Disenchanter.")
  page:Register()
end

-- A turned-off module still gets a child page, saying why it's off, with its Enable box to turn it back on
local function CreateOffPage(M)
  local page = Options.NewPage(M, { parent = S.page })
  M.offPage = page
  local note = page:Text(page.title, "", "GameFontNormal", -12)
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
  -- Every page is made: under RoboTools TSM Suite, Profiles first, then the modules a-z
  Options.RegisterChildren(function(page) return page == S.profilesPage end)
  if not S.db.global.welcomed then
    C_Timer.After(S.WELCOME_DELAY, Core.Guard(S, "welcoming a new player", S.Welcome))
  end
end

function S:OnEnable()
  CreateOptions()
  CreateProfilesPage()
  CreateMinimapButton()
  S:RegisterEvent("PLAYER_LOGIN", AfterModules, "adding pages for turned-off modules")
end

-- A new install's first login: one popup offering to set things up (never again, whatever they pick).
-- Waits for the login screen to settle (WELCOME_DELAY) and for combat to end (the settings panel is protected).
UI.Confirm("ROBOTOOLS_WELCOME", "Welcome to " .. TITLE .. "!\n\nSet it up now? It takes a minute: apply the " ..
  "RoboTools Preferred TSM Settings and set your mail alts.", OpenOptions,
  { accept = "Set up", cancel = "Later", module = S, context = "opening the setup" })

function S.Welcome()
  if S.db.global.welcomed then return end
  if InCombatLockdown() then
    S:RegisterEvent("PLAYER_REGEN_ENABLED", S.Welcome, "welcoming a new player after combat")
    return
  end
  S:UnregisterEvent("PLAYER_REGEN_ENABLED")
  S.db.global.welcomed = true
  StaticPopup_Show("ROBOTOOLS_WELCOME")
end
