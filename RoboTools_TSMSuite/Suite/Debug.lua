-- Debug mode and the start of a test run: /rts debug, /rts dtt and /rts dev. None of it is in the /rts help

local _, ns = ...
local Core = ns.Core
local UI = Core.UI
local Options = Core.Options
local S = ns.Suite
local PrintHelpLine, GetOffMessage = S.PrintHelpLine, S.GetOffMessage

local TURN_DEBUG_ON = "Debug is off. /rts debug on."
local DEBUG_BUTTON_WIDTH = 160
local DEBUG_PAGE_TIP = "Troubleshooting tools. This page shows only while debug mode is on (/rts dev on); "
  .. "/rts dev off hides it."

--- Read an on or off word. Nil for any other
local function ReadSwitchWord(word)
  word = (word or ""):lower()
  if word == "on" or word == "1" then
    return true
  end

  if word == "off" or word == "0" then
    return false
  end
end

local function SayDebugState()
  S:Print(
    ("Debug %s, dev tooltip %s."):format(Core.IsDebugOn() and "on" or "off", UI.IsDevTooltipOn() and "on" or "off")
  )
end

local function RunDevTooltipCommand(argument)
  local isOn = ReadSwitchWord(argument)
  if isOn == nil then
    SayDebugState()
    return
  end

  if isOn and not Core.IsDebugOn() then
    S:Print(TURN_DEBUG_ON)
    return
  end

  UI.SetDevTooltip(isOn)
  S:Print(isOn and "Dev tooltip on." or "Dev tooltip off.")
end

--- Say where debug stands and, while it's on, what tools there are
local function ListDebugTools()
  SayDebugState()
  if not Core.IsDebugOn() then
    S:Print(TURN_DEBUG_ON)
    return
  end

  for _, commandName in ipairs(S.debugOrder) do
    PrintHelpLine("debug " .. commandName, S.debugCommands[commandName].help)
  end
end

--- Switch debug mode, or run the tool with that word
local function RunDebugCommand(argument)
  local word, toolArgument = strtrim(argument or ""):match("^(%S*)%s*(.-)$")
  local isOn = ReadSwitchWord(word)
  if isOn ~= nil then
    Core.SetDebug(isOn)
    S:Print(isOn and "Debug on." or "Debug off.")
    return
  end

  local tool = S.debugCommands[(word or ""):lower()]
  if not tool then
    ListDebugTools()
    return
  end

  if not Core.IsDebugOn() then
    S:Print(TURN_DEBUG_ON)
    return
  end

  local offMessage = GetOffMessage(tool.module)
  if offMessage then
    S:Print(offMessage)
  else
    Core.RunSafely(tool.module, "running /rts debug " .. word, tool.callback, toolArgument)
  end
end

S.AddCommand("debug", S, "debug mode and its troubleshooting tools", RunDebugCommand, true)
S.AddCommand("dtt", S, "the dev tooltip (needs debug mode)", RunDevTooltipCommand, true)
S.AddDebugCommand("dtt", S, "dev tooltip (on|off)", RunDevTooltipCommand)

--- Start a test run: debug and the dev tooltip on, the error log emptied, then a reload. Off turns both off
local function RunDevCommand(argument)
  local word = strtrim(argument or ""):lower()
  local isOn = ReadSwitchWord(word)
  if isOn == nil then
    SayDebugState()
    if word ~= "" then
      S:Print("/rts dev on|off. Troubleshooting tools: /rts debug.")
    end

    return
  end

  if not isOn then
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

--- Start a dev build in debug mode. Only the dev copy's TOC loads the file that sets ns.devStart, never a player's
---@param isInitialLogin boolean|nil a fresh launch, not a /reload
function S.StartDev(_, isInitialLogin)
  if not ns.devStart then
    return
  end

  if not (Core.SetDebug(true) and UI.SetDevTooltip(true)) then
    return
  end

  -- After a fresh launch, not a /reload, the log starts with only this session's errors
  if isInitialLogin then
    Core.Errors.ClearEarlier()
  end

  -- The version is in the line, so a tester sees the build without typing /rts
  S:Print(
    ("Dev build: debug and dev tooltip on%s v%s"):format(
      isInitialLogin and ", earlier errors cleared." or ".",
      Core.GetVersion()
    )
  )
end

--- The Debug page

local function AddDevTooltipSwitch(page, anchor)
  anchor = page:AddHeader(anchor, "Dev tooltip")
  return page:AddCheckRow(
    anchor,
    "Dev tooltip (hold Ctrl + Alt over anything)",
    UI.IsDevTooltipOn,
    function(isOn) UI.SetDevTooltip(isOn) end,
    function() end,
    "Hold Ctrl and Alt over an item or a RoboTools window and a box lists what RoboTools knows about it.",
    "debug.devTooltip"
  )
end

--- Add the Show and Clear buttons with the error counts. Returns the Show button and what writes the counts
local function AddErrorLogSection(page, anchor)
  anchor = page:AddHeader(anchor, "Error log")
  local showButton = Options.CreateSmallButton(page.panel, "Show error log", DEBUG_BUTTON_WIDTH)
  showButton:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -10)
  showButton:SetScript(
    "OnClick",
    Core.Guard(S, "showing the error log", function() S.OpenErrorLog() end)
  )

  local status = Core.Theme.StyleText(page.panel:CreateFontString(nil, "ARTWORK"), "dim")
  local clearButton = Options.CreateSmallButton(page.panel, "Clear error log", DEBUG_BUTTON_WIDTH)
  clearButton:SetPoint("LEFT", showButton, "RIGHT", 10, 0)
  status:SetPoint("LEFT", clearButton, "RIGHT", 10, 0)

  local function ShowCounts()
    local thisSession, earlierErrors = Core.Errors.Split()
    status:SetText(("%d this session, %d earlier"):format(#thisSession, #earlierErrors))
  end

  clearButton:SetScript(
    "OnClick",
    Core.Guard(S, "clearing the error log", function()
      Core.Errors.Clear()
      ShowCounts()
    end)
  )
  return showButton, ShowCounts
end

local function AddToolList(page, anchor)
  anchor = page:AddHeader(anchor, "Troubleshooting tools")
  local lines = { "Run these in chat as /rts debug <tool>:" }
  for _, commandName in ipairs(S.debugOrder) do
    lines[#lines + 1] = ("  /rts debug %s: %s"):format(commandName, S.debugCommands[commandName].help)
  end

  return page:AddText(anchor, table.concat(lines, "\n"))
end

local function AddDebugOffButton(page, anchor)
  anchor = page:AddHeader(anchor, "Debug mode")
  local offButton = Options.CreateSmallButton(page.panel, "Turn debug mode off", DEBUG_BUTTON_WIDTH)
  offButton:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -10)
  offButton:SetScript(
    "OnClick",
    Core.Guard(S, "turning debug mode off", function()
      Core.SetDebug(false)
      S.page:Open()
    end)
  )
end

--- Make the Debug page, once every other page is there. It's only listed while debug mode is on
function S.CreateDebugPage()
  local page = Options.NewPage(S, { title = "Debug", parent = S.page, noEnable = true })
  S.debugPage = page

  local anchor = page:AddText(page.title, DEBUG_PAGE_TIP, nil, -8)
  anchor = AddDevTooltipSwitch(page, anchor)
  local showButton, ShowCounts = AddErrorLogSection(page, anchor)
  anchor = AddToolList(page, showButton)
  AddDebugOffButton(page, anchor)
  page:AddLoader(ShowCounts)

  Options.SetPageListed(page, Core.IsDebugOn())
  Core.OnDebugChanged(function(key)
    if key == "debug" then
      Options.SetPageListed(page, Core.IsDebugOn())
    end
  end)
end
