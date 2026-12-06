-- The Suite, part of Suite.lua: debug mode and test-run start-up (/rts debug, /rts dtt, /rts dev). None of it
-- is in the normal /rts help. Loads right after Suite.lua (it needs S.AddCommand and S.AddDebugCommand).

local _, ns = ...
local Core = ns.Core
local UI = Core.UI
local S = ns.Suite
local PrintHelpLine, OffMessage = S.PrintHelpLine, S.OffMessage

-- Debug mode: "/rts debug on|1" and "/rts debug off|0" turn it on or off (off also turns the dev tooltip
-- off); with it on, "/rts debug <tool> [rest]" runs a troubleshooting tool (S.AddDebugCommand) and "/rts dtt
-- on|1|off|0" the dev tooltip. Bare, they say where things stand. None of it is in the normal /rts help.
local function SwitchWord(word)
  word = (word or ""):lower()
  if word == "on" or word == "1" then return true end
  if word == "off" or word == "0" then return false end
end

local TURN_DEBUG_ON = "Debug is off. /rts debug on."

local function SayDebugState()
  S:Print(("Debug %s, dev tooltip %s."):format(Core.IsDebugOn() and "on" or "off",
    UI.IsDevTooltipOn() and "on" or "off"))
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
      for _, listed in ipairs(S.debugOrder) do PrintHelpLine("debug " .. listed, S.debugCommands[listed].help) end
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
    if word ~= "" then S:Print("/rts dev on|off. Troubleshooting tools: /rts debug.") end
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
