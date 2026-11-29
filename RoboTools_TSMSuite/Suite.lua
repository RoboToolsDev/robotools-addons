-- RoboTools TSM Suite: QOL fixes for TradeSkillMaster, one module per fix (GroupMailFix/, CraftLinks/).
-- This file is the Suite itself: its options page (module on/off + settings shared by every module),
-- the minimap button, /robotools, and the one-time import from the old standalone addons.
-- It loads before the modules, so it's the first module the core sets up at login.

local _, ns = ...
local Core = ns.Core
local UI, Options = Core.UI, Core.Options

local TITLE = "RoboTools TSM Suite"
local ICON = "Interface\\Icons\\INV_Misc_Gear_01"

-- RoboTools_TSMSuiteDB = { schema = 1, modules = { [module name] = that module's settings },
--   errors = { the error log, newest first (Core/Errors.lua) } }.
-- Root migrations are only for the file's own layout; each module migrates its own settings.
Core.SetSavedRoot("RoboTools_TSMSuiteDB", { schema = 1, migrations = {} })

-- The standalone addons each module came from (2.x). Their saved settings are imported once.
local OLD = {
  MailFix = { addon = "TSMGroupMailFix", sv = "TSMGroupMailFixDB" },
  CraftLinks = { addon = "TSMCraftLinks", sv = "TSMCraftLinksDB" },
}

-- ============================================================================
-- Saved settings: RoboTools_TSMSuiteDB.modules.Suite (see Core.lua for the shape)
--   global.enabled[module name] = false when turned off (missing = on)
--   global.imported[module name] = true once the old addon's settings were looked for
--   global.minimap = { hide, minimapPos }; global.opacity = side panel background (every module)
--   profiles / assign: the profile list and which realm + faction uses which, for every module
--     (Core.SetProfileOwner). Each module keeps its own settings per profile name.
-- ============================================================================

local S = Core:NewModule("Suite", {
  title = TITLE,
  schema = 1,
  defaults = { global = { enabled = {}, imported = {}, minimap = { hide = false }, opacity = 0.75 }, profile = {} },
})
ns.Suite = S
S.OLD = OLD
Core.SetProfileOwner(S)

UI.Opacity = function() return S.db and S.db.global.opacity or 0.75 end

-- ============================================================================
-- Commands: /robotools (alias /rts). Modules add theirs with S.AddCommand at load time, so a
-- turned-off module's command can still say it's off.
-- ============================================================================

S.commands, S.commandOrder = {}, {}

-- name = "status"; M = the module it belongs to; help = one line for /robotools; fn(rest)
function S.AddCommand(name, M, help, fn)
  S.commands[name] = { module = M, help = help, fn = fn }
  S.commandOrder[#S.commandOrder + 1] = name
end

-- Why a module isn't running this session, or nil if it is
local function OffMessage(M)
  if M.enabled then return end
  if S.oldLoaded and S.oldLoaded[M.name] then
    return ("%s is waiting: the old %s addon is still on. Turn it off and /reload."):format(M.title, OLD[M.name].addon)
  end
  return ("%s is turned off. /robotools opt to turn it on."):format(M.title)
end
S.OffMessage = OffMessage

local function PrintHelp()
  S:Print("Commands (/robotools or /rts):")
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
  UI.ShowCopyWindow("RoboTools TSM Suite: error log", Core.Errors.Report())
end
S.AddCommand("errors", S, "show the error log to copy into a bug report (/robotools errors clear empties it)",
  ShowErrors)

S:RegisterSlash("ROBOTOOLS", { "/robotools", "/rts" }, function(msg)
  local cmd, rest = strtrim(msg or ""):match("^(%S*)%s*(.-)$")
  cmd = (cmd or ""):lower()
  if cmd == "opt" or cmd == "options" then
    Core.SafeCall(S, "opening the options", OpenOptions)
    return
  end
  local c = S.commands[cmd]
  if not c then
    PrintHelp()
    return
  end
  local off = OffMessage(c.module)
  if off then
    S:Print(off)
  else
    Core.SafeCall(c.module, "running /robotools " .. cmd, c.fn, rest)
  end
end)

-- ============================================================================
-- Which modules run this session
-- ============================================================================

-- A module runs unless it's turned off, or its old standalone addon is still loaded
-- (that addon is already showing its own panel this session).
Core.SetEnabledCheck(function(M)
  if M == S then return true end
  if S.oldLoaded[M.name] then return false end
  return S.db.global.enabled[M.name] ~= false
end)

-- ============================================================================
-- One-time import from the old standalone addons (TSMGroupMailFix / TSMCraftLinks 2.x).
-- Their saved settings are only in memory while they're loaded (OptionalDeps in the TOC loads them
-- first). They're copied as-is; the module's own migrations upgrade them. Never writes to the old ones.
-- ============================================================================

local function ImportOldSettings()
  local g, modules = S.db.global, Core.root.modules
  S.oldLoaded, S.importedNow = {}, {}
  local frozen = Core.newerSettings or S.newerSettings -- saved by a newer version: never import over it
  for key, old in pairs(OLD) do
    S.oldLoaded[key] = Core.IsAddOnLoaded(old.addon)
    if not g.imported[key] and not frozen then
      local data = _G[old.sv]
      if type(data) == "table" and next(data) then
        modules[key] = Core.Copy(data)
        modules[key].fromOldAddon = true -- the module's migrations hand shared settings to the Suite
        S.importedNow[key] = true
        S:Print(("Imported your %s settings. Turn off or delete the old %s folder and /reload."):format(
          key == "MailFix" and "Group Mail Fix" or "Craft Links", old.addon))
      end
      g.imported[key] = true
    end
  end
end

-- ============================================================================
-- Minimap button (uses the LibDataBroker/LibDBIcon copies TSM already loads; none if missing)
-- ============================================================================

local minimapIcon

local function SetMinimapHidden(hide)
  S.db.global.minimap.hide = hide
  if minimapIcon then
    if hide then minimapIcon:Hide("RoboTools_TSMSuite") else minimapIcon:Show("RoboTools_TSMSuite") end
  end
end

local function CreateMinimapButton()
  if not LibStub then return end
  local ldb = LibStub("LibDataBroker-1.1", true)
  local dbicon = LibStub("LibDBIcon-1.0", true)
  if not ldb or not dbicon then return end
  local obj = ldb:NewDataObject("RoboTools_TSMSuite", {
    type = "launcher",
    text = TITLE,
    icon = ICON,
    OnClick = function(_, button)
      if button == "RightButton" and S.commands.status then
        SlashCmdList.ROBOTOOLS("status")
      else
        Core.SafeCall(S, "opening the options", OpenOptions)
      end
    end,
    OnTooltipShow = function(tt)
      tt:AddLine(TITLE)
      tt:AddLine(Core.RealmFaction(), 0.7, 0.7, 0.7)
      tt:AddLine("Profile: " .. S.db:GetProfileName(), 0.7, 0.7, 0.7)
      tt:AddLine("Left-click: options", 1, 1, 1)
      tt:AddLine("Right-click: Group Mail Fix status", 1, 1, 1)
    end,
  })
  dbicon:Register("RoboTools_TSMSuite", obj, S.db.global.minimap)
  minimapIcon = dbicon
end

-- ============================================================================
-- Options: the Suite's page (parent of every module's page)
-- ============================================================================

local function CreateOptions()
  local page = Options.NewPage(S, {
    noSave = true,
    popupPrefix = "ROBOTOOLS",
    profileText = {
      copy = "Copy every setting from \"%s\" into \"%s\"? This replaces its settings in every module, "
        .. "like Group Mail Fix's alts.",
      reset = "Reset profile \"%s\" to the defaults? This clears its settings in every module, like Group Mail Fix's alts.",
    },
  })
  S.page = page
  local anchor = page:Text(page.title, "Quality-of-life fixes for TradeSkillMaster. Each module has its own " ..
    "settings page: click the + next to RoboTools TSM Suite in this list.")

  -- Modules: on/off (takes effect after /reload)
  anchor = page:Header(anchor, "Modules")
  local reloadBtn = Options.SmallButton(page.panel, "Reload UI", 120)
  reloadBtn:SetScript("OnClick", function() ReloadUI() end)
  reloadBtn:Hide()
  S.reloadBtn = reloadBtn
  local function UpdateReload()
    local changed = false
    for _, M in ipairs(Core.moduleOrder) do
      if M ~= S and not S.oldLoaded[M.name] and (S.db.global.enabled[M.name] ~= false) ~= M.enabled then
        changed = true
      end
    end
    reloadBtn:SetShown(changed)
  end
  for _, M in ipairs(Core.moduleOrder) do
    if M ~= S then
      anchor = page:CheckRow(anchor, M.title,
        function() return S.db.global.enabled[M.name] ~= false end,
        function(v) S.db.global.enabled[M.name] = v and nil or false end,
        UpdateReload)
      anchor = page:Note(anchor, M.spec.description or "")
    end
  end
  reloadBtn:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -10)
  local reloadNote = page:Note(reloadBtn, "Turning a module on or off takes effect after a reload.")
  anchor = reloadNote

  -- Shared by every module
  anchor = page:Header(anchor, "Look (all modules)")
  anchor = page:SliderRow(anchor, "Side panel background", 0.2, 1, 0.05,
    function() return S.db.global.opacity end,
    function(v) S.db.global.opacity = v end,
    UI.RelayoutPanels)
  anchor = page:CheckRow(anchor, "Hide minimap button",
    function() return S.db.global.minimap.hide end,
    SetMinimapHidden, function() end)

  -- One profile for every module: each module's per-realm settings (like Group Mail Fix's alts)
  -- follow the profile picked here
  anchor = page:ProfileSection(anchor, "Every module's realm-specific settings (like Group Mail Fix's alts and " ..
    "Do Not Mail groups) follow this profile.")

  anchor = page:Header(anchor, "Help")
  anchor = page:Text(anchor, "Type /robotools (or /rts) for commands. Found a bug? Report it at " ..
    "github.com/RoboToolsDev/robotools-addons/issues and paste in the error log below.")
  local errorsBtn = Options.SmallButton(page.panel, "Show error log", 160)
  errorsBtn:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -10)
  errorsBtn:SetScript("OnClick", Core.Guard(S, "showing the error log", function() ShowErrors() end))
  local errorsText = page.panel:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  errorsText:SetPoint("LEFT", errorsBtn, "RIGHT", 10, 0)
  page:Loader(function()
    local n = #Core.Errors.List()
    errorsText:SetText(n == 0 and "No errors saved." or (n == 1 and "1 error saved." or (n .. " errors saved.")))
  end)

  page:Loader(UpdateReload)
  page:Register()
end

-- A turned-off module still gets a child page, saying why it's off
local function CreateOffPage(M)
  local page = Options.NewPage(M, { parent = S.page, noSave = true })
  M.offPage = page
  local note = page:Text(page.title, "", "GameFontNormal", -12)
  page:Loader(function() note:SetText(OffMessage(M) or "") end)
  page:Register()
end

-- Runs right after the Suite's own settings load, before any module's: their imported settings
-- are then migrated like any other
function S:OnSettingsLoaded()
  ImportOldSettings()
end

function S:OnEnable()
  CreateOptions()
  CreateMinimapButton()
  -- Old addon still on after the import session: say why the Suite's module is waiting
  for key, loaded in pairs(S.oldLoaded) do
    local M = Core:GetModule(key)
    if loaded and M and not S.importedNow[key] then S:Print(OffMessage(M)) end
  end
end

-- After every module had its turn at login: child pages for the ones that are off
S:RegisterEvent("PLAYER_LOGIN", function()
  for _, M in ipairs(Core.moduleOrder) do
    if M ~= S and not M.enabled then CreateOffPage(M) end
  end
end, "adding pages for turned-off modules")
