--[[
  RoboTools: TSM Enhancement Suite, QOL tools for TradeSkillMaster. This file is the Suite itself: which modules are on,
  /rts, the minimap button and login. It loads before the modules, so the core sets it up first at login.
]]

local _, ns = ...
local Core = ns.Core
local UI, Options = Core.UI, Core.Options

local TITLE = Core.Config.TITLE
local ICON = "Interface\\Icons\\INV_Misc_Gear_01"
local MINIMAP_NAME = "RoboTools_TSMSuite" -- the minimap button's name in LibDataBroker / LibDBIcon
-- The minimap button's hover
local MINIMAP_TIP_TITLE, MINIMAP_TIP_CLICK = "RoboTools", "Click: open settings"
local LOGIN_DELAY = 3 -- seconds after login before our settings open again after a reload

local spec = ns.SuiteSaved
spec.title = TITLE
local S = Core:NewModule("Suite", spec)
ns.Suite = S
S.LOGIN_DELAY = LOGIN_DELAY

--- The saved number is the slider's own, and UI.CalculateOpacityAlpha turns it into what's drawn
UI.GetOpacity = function()
  return UI.CalculateOpacityAlpha(S.db and S.db.global.opacity or Core.Config.PANEL_OPACITY)
end

UI.GetSavedSizes = function()
  return S.db and S.db.global.windowSizes
end

UI.GetSavedHelpTipChoice = function()
  return S.db and S.db.global.helpTips
end

--- Check whether a module can be turned off
local function IsOptional(M)
  return M ~= S and not M.spec.alwaysOn and not Core.IsHidden(M)
end

--- Get the module this one only works inside (spec.partOf). It's off whenever that one is
---@param M RoboTools.Module
---@return RoboTools.Module|nil
local function GetHost(M)
  local name = M.spec and M.spec.partOf
  return name and Core.modules[name] or nil
end

---@param M RoboTools.Module
---@return RoboTools.Module[]
local function GetParts(M)
  local parts = {}
  for _, otherModule in ipairs(Core.moduleOrder) do
    if GetHost(otherModule) == M and IsOptional(otherModule) then
      parts[#parts + 1] = otherModule
    end
  end

  return parts
end

--- Check whether a module is set to on. A change needs a reload, and M.enabled is what's running now
local function IsOn(M)
  local host = GetHost(M)
  if host and not IsOn(host) then
    return false
  end
  return S.db.global.enabled[M.name] ~= false
end

S.IsOptional, S.IsOn, S.GetHost, S.GetParts = IsOptional, IsOn, GetHost, GetParts

--- Turn a module on or off, and its parts with it
local function SetOn(M, on)
  local saved = S.db.global.enabled
  local value = nil -- on saves nothing
  if not on then
    value = false
  end

  saved[M.name] = value
  for _, part in ipairs(GetParts(M)) do saved[part.name] = value end
end

S.SetOn = SetOn

--- Commands

S.commands, S.commandOrder, S.debugCommands, S.debugOrder = {}, {}, {}, {}

--- Add a /rts command as a file loads, so a turned-off module's can say it's off. isHidden: it works, but isn't listed
function S.AddCommand(name, M, help, callback, isHidden)
  if Core.IsHidden(M) then
    return
  end

  S.commands[name] = { module = M, help = help, callback = callback }
  if not isHidden then
    S.commandOrder[#S.commandOrder + 1] = name
  end
end

S.gettingStartedSteps = {}

--[[
  Add a step to Getting started on the Suite's page, as a file loads. The lowest order goes first.
  options.optional: it says Optional, never glows, and doesn't keep Getting started on the page by itself
]]
function S.AddGettingStartedStep(M, label, isDone, open, order, options)
  options = options or {}
  S.gettingStartedSteps[#S.gettingStartedSteps + 1] = {
    module = M,
    label = label,
    isDone = isDone,
    open = open,
    order = order or 99,
    optional = options.optional == true,
  }
  table.sort(S.gettingStartedSteps, function(a, b) return a.order < b.order end)
end

S.setupRows = {}

--[[
  Add a setup row, as a file loads: something the tour's Finish does in one go, with the one reload. It's only for what
  can't be done live, like a write to TSM or another add-on going off. Only runs while its module is on, and a row with
  a build only once a page drew it, so nothing happens that the player couldn't see first.
  key, order: one key per row, and the lowest order goes first
  fill(): the value a new draft starts with. It's what's in place now, so a rerun clears nothing
  plan(value): nil when there's nothing to do, else { reload, line }, with what the ask before the reload says. It runs
    before that ask, so it only reads
  apply(value): does it, and gives a line to say or nil. With a reload it runs after the ask, and the line comes after
    the reload, so what can fail is checked in plan
  build(parent, get, set): draws it once and gives its frame, with its height set. set(value) picks a value and redraws
    the page, and set(value, true) picks without the redraw. The page runs frame.Refresh, if there is one, as it loads.
    Without underModule, the module's own page has to draw it (S.CreateSetupRowFrame), or Finish never runs it
  shown(): false folds it away on its page. plan still decides what runs
  underModule: the Suite draws it under the module's box in Modules, while the tour runs
]]
function S.AddSetupRow(M, row)
  row.module = M
  S.setupRows[#S.setupRows + 1] = row
  table.sort(S.setupRows, function(a, b) return a.order < b.order end)
end

--- Add a tool to /rts debug, which only runs in debug mode
function S.AddDebugCommand(name, M, help, callback)
  S.debugCommands[name] = { module = M, help = help, callback = callback }
  S.debugOrder[#S.debugOrder + 1] = name
end

--- Say why a module isn't running this session, or nil if it is
local function GetOffMessage(M)
  if M.enabled then
    return
  end

  -- Its own switch doesn't matter while the module it's in is off
  local host = GetHost(M)
  if host and not host.enabled then
    return ("%s is off while %s is off. Turn %s on first: /rts opt."):format(M.title, host.title, host.title)
  end

  return ("%s is turned off. /rts opt to turn it on."):format(M.title)
end

S.GetOffMessage = GetOffMessage

--- Print a help line. The Suite's name is only on the header, so the list stays short
local function PrintHelpLine(name, help)
  print(("  %s/rts %s|r - %s"):format(Options.GetCode("key"), name, help))
end

S.PrintHelpLine = PrintHelpLine

--- Get a module's own word for /rts: its name on screen without "RT " and spaces, so "RT Mat Link" gives "matlink"
local function GetModuleWord(M)
  return (M.title:gsub("^RT ", ""):gsub("%s", ""):lower())
end

--- List the modules that have settings of their own, in the module order
local function GetPageModules()
  local foundModules = {}
  for _, M in ipairs(Core.moduleOrder) do
    if M ~= S and M.CreateOptions and not Core.IsHidden(M) then
      foundModules[#foundModules + 1] = M
    end
  end

  table.sort(foundModules, function(a, b) return Core.CompareModules(a, b) end)
  return foundModules
end

local function FindModuleByWord(word)
  for _, M in ipairs(GetPageModules()) do
    if GetModuleWord(M) == word then
      return M
    end
  end
end

--- List every module's word, in the module order
---@return string[]
function S.GetModuleWords()
  local words = {}
  for _, M in ipairs(GetPageModules()) do
    words[#words + 1] = GetModuleWord(M)
  end
  return words
end

-- The first line of the help, for a new player
local FIRST_COMMAND = "setup"

--- Print the setup, opt and the module words, then the modules' commands, then the Suite's own
local function PrintHelp()
  S:Print(("v%s. Commands:"):format(Core.GetVersion()))
  if S.commands[FIRST_COMMAND] then
    PrintHelpLine(FIRST_COMMAND, S.commands[FIRST_COMMAND].help)
  end

  PrintHelpLine("opt", "open the settings")
  PrintHelpLine("<module>", "open that module's settings: " .. table.concat(S.GetModuleWords(), ", "))
  for _, ownCommands in ipairs({ false, true }) do
    for _, name in ipairs(S.commandOrder) do
      if name ~= FIRST_COMMAND and (S.commands[name].module == S) == ownCommands then
        PrintHelpLine(name, S.commands[name].help)
      end
    end
  end
end

local function OpenOptions()
  if S.page then
    S.page:Open()
  end
end

S.OpenOptions = OpenOptions

--- Show the error log as text to copy, or empty it with "clear"
local function OpenErrorLog(argument)
  if strtrim(argument or ""):lower() ~= "clear" then
    UI.OpenCopyWindow(TITLE .. ": error log", Core.Errors.BuildReport())
    return
  end

  Core.Errors.Clear()
  S:Print("Error log cleared.")
end

S.OpenErrorLog = OpenErrorLog
S.AddCommand("errors", S, "show a copyable error log", OpenErrorLog)
S.AddCommand("clearlog", S, "empty the error log", function()
  OpenErrorLog("clear")
end, true)

--- Run a command, or else open the settings of the module with that word
S:RegisterSlash(Core.SLASH_KEY, { "/robotools", "/rts" }, function(message)
  local name, argument = strtrim(message or ""):match("^(%S*)%s*(.-)$")
  name = (name or ""):lower()
  if name == "opt" or name == "options" then
    Core.RunSafely(S, "opening the options", OpenOptions)
    return
  end

  local command = S.commands[name]
  if not command then
    local M = FindModuleByWord(name)
    -- A turned-off module's page says why it's off, with its Enable box
    local page = M and (M.enabled and M.optionsPage or M.offPage)
    if not M then
      PrintHelp()
    elseif page then
      Core.RunSafely(M, "opening its settings", function() page:Open() end)
    else
      S:Print(GetOffMessage(M) or ("%s has no settings page yet."):format(M.title))
    end

    return
  end

  local offMessage = GetOffMessage(command.module)
  if offMessage then
    S:Print(offMessage)
  else
    Core.RunSafely(command.module, "running /rts " .. name, command.callback, argument)
  end
end)

--- What runs and the minimap button

-- Parts of the Suite itself, like RT Setup, always run
Core.SetEnabledCheck(function(M)
  return not Core.IsHidden(M) and (not IsOptional(M) or IsOn(M))
end)

local minimapButtons -- LibDBIcon, once our button is registered with it. TSM loads it

local function ShowMinimapButton(show)
  if not minimapButtons then
    return
  end

  if show then
    minimapButtons:Show(MINIMAP_NAME)
  else
    minimapButtons:Hide(MINIMAP_NAME)
  end
end

local function SetMinimapHidden(hide)
  S.db.global.minimap.hide = hide
  ShowMinimapButton(not hide)
end

S.SetMinimapHidden = SetMinimapHidden

local function CreateMinimapButton()
  if not LibStub then
    return
  end

  local dataBroker = LibStub("LibDataBroker-1.1", true)
  local iconLibrary = LibStub("LibDBIcon-1.0", true)
  if not dataBroker or not iconLibrary then
    return
  end

  local launcher = dataBroker:NewDataObject(MINIMAP_NAME, {
    type = "launcher",
    text = TITLE,
    icon = ICON,
    OnClick = function()
      Core.RunSafely(S, "opening the options", OpenOptions)
    end,
    OnTooltipShow = function(tooltip)
      local Theme = Core.Theme
      tooltip:AddLine(MINIMAP_TIP_TITLE, Theme.GetColor("accent"))
      tooltip:AddLine(MINIMAP_TIP_CLICK, Theme.GetColor("text"))
    end,
  })
  -- Something else has that name already. No button then, since an error here would stop the rest of the Suite
  if not launcher then
    return
  end

  iconLibrary:Register(MINIMAP_NAME, launcher, S.db.global.minimap)
  minimapButtons = iconLibrary
end

--[[
  Bring over an older version's Do Not Sell settings, and say what came of it (FileSystem/DNSUpgrade.lua has the rules).
  It runs at every check point, since a TSM profile is only done once it's in use.
]]
function S.UpgradeDNS()
  local queuedCount, groupNames = Core.FileSystem.UpgradeDNS()
  if queuedCount > 0 then
    local isOne = queuedCount == 1
    -- stylua: ignore
    S:Print((
      "%d Do Not Sell %s still %s operations in TSM. Sync to fix that: under Groups on your bags, or "
      .. "/rts sync."
    ):format(queuedCount, isOne and "group" or "groups", isOne and "has" or "have"))
  end

  if #groupNames > 0 then
    local isOne = #groupNames == 1
    S:Print(
      ("%s %s Do Not Sell now. To sell from %s, add an operation in TSM."):format(
        table.concat(groupNames, ", "),
        isOne and "is" or "are",
        isOne and "it" or "them"
      )
    )
  end
end

-- What chat says when the link with the player's other accounts ends by itself. Linked Accounts says it too
S.LINK_ENDED_LINES = {
  [Core.AccountSync.ENDED.COPIED] = "This account isn't linked any more: its settings are a copy of another account's. "
    .. "Link it again.",
  [Core.AccountSync.ENDED.UNLINKED] = "This account was unlinked from your other accounts. It keeps its settings.",
  [Core.AccountSync.ENDED.DAMAGED] = "This account isn't linked any more: what was saved about the link is damaged. "
    .. "Link it again.",
}
Core.AccountSync.OnEnded(function(reason)
  S:Print(S.LINK_ENDED_LINES[reason])
end)

--- Finish the login once every module had its turn: the core runs PLAYER_LOGIN after every OnEnable
local function FinishLogin()
  for _, M in ipairs(Core.moduleOrder) do
    if IsOptional(M) and not M.enabled then
      S.CreateOffPage(M)
    end
  end

  -- Every page is made by now. The Suite's own goes first, then the modules in their order
  Options.RegisterChildren(function(page)
    return page.M == S
  end, "Module Options")

  S.CreateDebugPage()

  if S.db.global.reopenPage then
    C_Timer.After(S.LOGIN_DELAY, Core.Guard(S, "opening the settings again", S.ReopenPage))
  end

  S.reopenPage, S.db.global.reopenPage = S.db.global.reopenPage, nil -- only once
  S.StartLoginLines()

  --[[
    An older version's Do Not Sell settings, on the next frame. By then RT Setup put this character on the account's TSM
    profile, and last session's waiting changes are cleared (TSM.StartMoves). It's a whole check, since that reads a
    rename made in TSM first, so a setting follows its group.
  ]]
  if Core.FileSystem.HasDNSUpgrade() then
    C_Timer.After(
      0,
      Core.Guard(S, "bringing your Do Not Sell groups over from an earlier version", function()
        Core.Sync.Check("login")
      end)
    )
  end

  -- Login's own check of TSM against RoboTools, once TSM's groups have loaded
  C_Timer.After(
    S.LOGIN_DELAY + 2,
    Core.Guard(S, "checking that TSM and RoboTools agree", function()
      Core.Sync.Check("login")
    end)
  )

  -- The next frame, so the modules' own changes at login don't count as the player's
  if Core.AccountSync.GetSavedLink() then
    C_Timer.After(0, Core.Guard(S, "looking for your linked accounts", Core.AccountSync.Start))
  end
end

function S:OnEnable()
  -- This has to run before RT Group Picker's exit hook, which writes or cancels what waits. The Suite starts first
  S:RegisterEvent("PLAYER_LOGOUT", Core.ProfileMatch.Run, "following a TSM profile renamed just before a reload")
  S.CreateOptions()
  CreateMinimapButton()
  S:RegisterEvent("PLAYER_LOGIN", FinishLogin, "adding pages for turned-off modules")
  -- Added here and not as the file loads, so it runs after Suite/Sync.lua's check. That one reads a rename in TSM first
  Core.Sync.OnCheck(function() S.UpgradeDNS() end)

  -- The older TSM knobs a player tuned become their levers, once
  Core.RunSafely(S, "reading your tuned TSM knobs into RoboTools' levers", Core.Prices.ImportOldLevers)
  S.AddLoginLine(S, "saying which TSM knobs RoboTools read", Core.Prices.TakeImportLine)

  S:RegisterEvent("PLAYER_ENTERING_WORLD", function(...)
    S.StartDev(...)
  end, "starting a dev build in dev mode")

  UI.RefreshDevTooltip()
  -- A dev build says it in its own line
  if Core.IsDebugOn() and not ns.devStart then
    S:Print("Debug is on. /rts debug off.")
  end
end
