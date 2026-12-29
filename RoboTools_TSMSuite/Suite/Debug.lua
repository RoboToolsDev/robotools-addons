-- The Suite, part of Suite.lua: debug mode and test-run start-up (/rts debug, /rts dtt, /rts dev). None of it
-- is in the normal /rts help. Loads right after Suite.lua (it needs S.AddCommand and S.AddDebugCommand).

local _, ns = ...
local Core = ns.Core
local UI = Core.UI
local Options = Core.Options
local S = ns.Suite
local PrintHelpLine, OffMessage = S.PrintHelpLine, S.OffMessage

-- Debug mode: "/rts debug on|1" and "/rts debug off|0" turn it on or off (off also turns the dev tooltip
-- off); with it on, "/rts debug <tool> [rest]" runs a troubleshooting tool (S.AddDebugCommand) and "/rts dtt
-- on|1|off|0" the dev tooltip. Bare, they say where things stand. None of it is in the normal /rts help.
local function SwitchWord(word)
  word = (word or ""):lower()
  if word == "on" or word == "1" then
    return true
  end

  if word == "off" or word == "0" then
    return false
  end
end

local TURN_DEBUG_ON = "Debug is off. /rts debug on."

local function SayDebugState()
  S:Print(
    ("Debug %s, dev tooltip %s."):format(Core.IsDebugOn() and "on" or "off", UI.IsDevTooltipOn() and "on" or "off")
  )
end

local function RunDevTooltipCommand(rest)
  local on = SwitchWord(rest)
  if on == nil then
    SayDebugState()
    return
  end

  if on and not Core.IsDebugOn() then
    S:Print(TURN_DEBUG_ON)
    return
  end

  UI.SetDevTooltip(on)
  S:Print(on and "Dev tooltip on." or "Dev tooltip off.")
end

local function RunDebugCommand(rest)
  local word, more = strtrim(rest or ""):match("^(%S*)%s*(.-)$")
  local on = SwitchWord(word)
  if on ~= nil then
    Core.SetDebug(on)
    S:Print(on and "Debug on." or "Debug off.")
    return
  end

  local tool = S.debugCommands[(word or ""):lower()]
  if not tool then
    SayDebugState()
    if Core.IsDebugOn() then
      for _, listed in ipairs(S.debugOrder) do
        PrintHelpLine("debug " .. listed, S.debugCommands[listed].help)
      end
    else
      S:Print(TURN_DEBUG_ON)
    end

    return
  end

  if not Core.IsDebugOn() then
    S:Print(TURN_DEBUG_ON)
    return
  end

  local offMessage = OffMessage(tool.module)
  if offMessage then
    S:Print(offMessage)
  else
    Core.SafeCall(tool.module, "running /rts debug " .. word, tool.fn, more)
  end
end

S.AddCommand("debug", S, "debug mode and its troubleshooting tools", RunDebugCommand, true)
S.AddCommand("dtt", S, "the dev tooltip (needs debug mode)", RunDevTooltipCommand, true)
S.AddDebugCommand("dtt", S, "dev tooltip (on|off)", RunDevTooltipCommand)
-- Test-run start-up in one command: "/rts dev on" turns debug and the dev tooltip on, empties the error
-- log, then reloads, so the log holds only what happens from the reload on. "/rts dev off" turns both off (no
-- reload). Bare, it says where things stand; any other word points at /rts debug for the tools.
local function RunDevCommand(rest)
  local word = strtrim(rest or ""):lower()
  local on = SwitchWord(word)
  if on == nil then
    SayDebugState()
    if word ~= "" then
      S:Print("/rts dev on|off. Troubleshooting tools: /rts debug.")
    end

    return
  end

  if not on then
    Core.SetDebug(false)
    S:Print("Debug off, dev tooltip off.")
    return
  end

  if not (Core.SetDebug(true) and UI.SetDevTooltip(true)) then
    S:Print("Saved settings aren't ready yet. Try /rts dev on again in a moment.")
    return
  end

  Core.Errors.Clear()
  S:Print("Debug and dev tooltip on, error log empty. Reloading...")
  UI.Reload()
end

S.AddCommand("dev", S, "test-run start-up: debug, dev tooltip, empty error log, reload", RunDevCommand, true)

-- A dev build's start-up: a file only the dev copy's TOC loads sets ns.devStart, and then every
-- launch starts in dev mode: debug and the dev tooltip on and, after a fresh launch (not a /reload), only this
-- session's errors in the log. No /rts dev on, no reload. Alpha and release builds on CurseForge never have that
-- file, so players turn dev mode on by hand (/rts dev on). Registered in S:OnEnable (PLAYER_ENTERING_WORLD).
---@param isInitialLogin boolean|nil a fresh launch, not a /reload
function S.DevStart(_, isInitialLogin)
  if not ns.devStart then
    return
  end

  if not (Core.SetDebug(true) and UI.SetDevTooltip(true)) then
    return
  end

  if isInitialLogin then
    Core.Errors.ClearEarlier()
  end

  -- (the version rides in the line, so a tester reads the build without typing /rts)
  S:Print(
    ("Dev build: debug and dev tooltip on%s v%s"):format(
      isInitialLogin and ", earlier errors cleared." or ".",
      Core.Version()
    )
  )
end

-- ============================================================================
-- The Debug page: in the settings window's list only while debug mode is on (made once, listed and unlisted as the
-- switch changes; the window rebuilds its list when it next opens)
-- ============================================================================

local DEBUG_BUTTON_WIDTH = 160
local DEBUG_PAGE_TIP = "Troubleshooting tools. This page shows only while debug mode is on (/rts dev on); "
  .. "/rts dev off hides it."

local function CreateDebugPage()
  local page = Options.NewPage(S, { title = "Debug", parent = S.page, noEnable = true })
  S.debugPage = page
  local anchor = page:Text(page.title, DEBUG_PAGE_TIP, nil, -8)
  anchor = page:Header(anchor, "Dev tooltip")
  anchor = page:CheckRow(
    anchor,
    "Dev tooltip (hold Ctrl + Alt over anything)",
    UI.IsDevTooltipOn,
    function(on) UI.SetDevTooltip(on) end,
    function() end,
    "Hold Ctrl and Alt over an item or a RoboTools window and a box lists what RoboTools knows about it.",
    "debug.devTooltip"
  )
  anchor = page:Header(anchor, "Error log")
  local showButton = Options.SmallButton(page.panel, "Show error log", DEBUG_BUTTON_WIDTH)
  showButton:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -10)
  showButton:SetScript(
    "OnClick",
    Core.Guard(S, "showing the error log", function() S.OpenErrorLog() end)
  )
  local status = Core.Theme.Text(page.panel:CreateFontString(nil, "ARTWORK"), "dim")
  local clearButton = Options.SmallButton(page.panel, "Clear error log", DEBUG_BUTTON_WIDTH)
  clearButton:SetPoint("LEFT", showButton, "RIGHT", 10, 0)
  status:SetPoint("LEFT", clearButton, "RIGHT", 10, 0)
  local function ShowCounts()
    local thisSession, earlier = Core.Errors.Split()
    status:SetText(("%d this session, %d earlier"):format(#thisSession, #earlier))
  end

  clearButton:SetScript(
    "OnClick",
    Core.Guard(S, "clearing the error log", function()
      Core.Errors.Clear()
      ShowCounts()
    end)
  )
  anchor = page:Header(showButton, "Troubleshooting tools")
  local tools = { "Run these in chat as /rts debug <tool>:" }
  for _, listed in ipairs(S.debugOrder) do
    tools[#tools + 1] = ("  /rts debug %s: %s"):format(listed, S.debugCommands[listed].help)
  end

  anchor = page:Text(anchor, table.concat(tools, "\n"))
  anchor = page:Header(anchor, "Debug mode")
  local offButton = Options.SmallButton(page.panel, "Turn debug mode off", DEBUG_BUTTON_WIDTH)
  offButton:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -10)
  offButton:SetScript(
    "OnClick",
    Core.Guard(S, "turning debug mode off", function()
      Core.SetDebug(false)
      S.page:Open()
    end)
  )
  page:Loader(ShowCounts)
  return page
end

--- Called once every page is registered (Suite.lua): makes the page and lists it if debug is already on
function S.SetupDebugPage()
  local page = CreateDebugPage()
  Options.SetPageListed(page, Core.IsDebugOn())
  Core.OnDebugChanged(function(key)
    if key == "debug" then
      Options.SetPageListed(page, Core.IsDebugOn())
    end
  end)
end
