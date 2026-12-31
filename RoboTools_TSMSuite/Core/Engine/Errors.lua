--[[
  Error capture. Every way into our code (events, clicks, tooltips, window updates, options, slash commands) runs
  through Core.RunSafely, so a Lua error never fails silently. It's saved in the error log (/rts errors), said in chat
  the first time each session, and handed to the game's own error handler (BugSack, BugGrabber or Blizzard's popup).
  Also here: debug mode's switches, actions the game blocked, and errors from outside our code.
]]

local _, ns = ...
local Core = ns.Core

local Errors = {}
Core.Errors = Errors

local MAX_SAVED = 20 -- errors in the saved log
local KEEP_DAYS = 7 -- older ones drop off at login
local SECONDS_PER_DAY = 86400
local MAX_FORWARD = 3 -- times per session each error goes to the game's error handler
local STACK_TOP_LINES, STACK_BOTTOM_LINES = 12, 4 -- of an error's stack, what's kept from each end
local MAX_OUTSIDE = 10 -- errors from outside our capture, kept for the session
local OUR_FILES = "RoboTools_TSMSuite" -- our folder's name, in every path of ours an error or its stack names
local ERROR_MESSAGE_TYPE = 0 -- the game's error window: 0 = an error, 1 = a warning

local BLOCKED_STACK_DEPTH = 20 -- deeper than an error's: the blocked call sits under the event's own frames
local MAX_WRITTEN_NAMES = 80 -- "written by an addon" names in one log entry

--[[
  Why the game blocks a click on one of its own buttons: on the way its code read something an addon wrote last, and
  from there on the whole click counts as that addon's. The stack only shows the game's code, so the log entry also
  lists what an addon wrote of the things below, which the game's item-click code reads, and of the frame under the
  mouse. What is on that list in a blocked entry and not after a fresh login is the cause.
]]
local CLICK_PATH_TABLES = {
  "BankFrame",
  "BankFrame.BankPanel",
  "MerchantFrame",
  "StackSplitFrame",
  "AuctionHouseFrame",
  "StaticPopup1",
  "StaticPopup2",
  "StaticPopup3",
  "StaticPopup4",
  "StaticPopup_DisplayedFrames",
  "ContainerFrameItemButtonMixin",
  "ItemButtonMixin",
  "ItemLocation",
  "ItemLocationMixin",
  "ItemButtonUtil",
  "EventRegistry",
  "C_Container",
  "C_Item",
  "C_Bank",
}
local CLICK_PATH_FUNCTIONS = {
  "ContainerFrameItemButton_OnClick",
  "ContainerFrame_GetExtendedPriceString",
  "MerchantFrame_ResetRefundItem",
  "BankUtil_IsAccountBankDepositRefundable",
  "HandleModifiedItemClick",
  "IsModifiedClick",
  "SpellIsTargeting",
  "StaticPopup_Show",
  "StaticPopup_Visible",
  "StaticPopup_FindVisible",
}

local seenCounts = {} -- this session: key -> times seen
local pendingErrors = {} -- errors from before the saved settings were ready
local outsideErrors = {} -- newest first: { time, message, stack, count }
local getUnixTime = time or (os and os.time)
Errors.KEEP_DAYS = KEEP_DAYS

--- Get the date and time as text ("2026-12-02 18:30:05")
local function GetTimestamp()
  local formatDate = date or (os and os.date)
  return formatDate and formatDate("%Y-%m-%d %H:%M:%S") or "?"
end

--- Get the versions for the report's header
---@return string suiteVersion, string wowVersion, string tsmVersion
function Errors.GetVersions()
  local wowVersion = "?"
  if GetBuildInfo then
    local version, build = GetBuildInfo()
    wowVersion = tostring(version) .. " (" .. tostring(build) .. ")"
  end

  return Core.GetVersion(), wowVersion, Core.TSM.GetVersion()
end

--- Get an owner's name: a module's title, a label as it is, or the addon's title
local function GetOwnerName(owner)
  if type(owner) == "table" and owner.title then
    return owner.title
  end

  if type(owner) == "string" then
    return owner
  end

  return Core.Config.TITLE
end

--- Get the saved log, newest first, made when there is none. nil until the saved settings are loaded
local function EnsureLog()
  local root = Core.root
  if not root then
    return nil
  end

  if type(root.errors) ~= "table" then
    root.errors = {}
  end

  return root.errors
end

--- Count an error that's in the log already and move it to the top, with its newest stack. False when it's a new one
local function CountRepeatedError(log, entry)
  for index, loggedEntry in ipairs(log) do
    if loggedEntry.key == entry.key then
      loggedEntry.count = (loggedEntry.count or 1) + 1
      loggedEntry.time, loggedEntry.t, loggedEntry.version = entry.time, entry.t, entry.version
      loggedEntry.stack = entry.stack or loggedEntry.stack
      table.remove(log, index)
      table.insert(log, 1, loggedEntry)
      return true
    end
  end

  return false
end

--- Put an error in the saved log, or keep it until the saved settings are ready
local function SaveError(entry)
  local log = EnsureLog()
  if not log then
    pendingErrors[#pendingErrors + 1] = entry
    return
  end

  if CountRepeatedError(log, entry) then
    return
  end

  table.insert(log, 1, entry)
  while #log > MAX_SAVED do table.remove(log) end
end

--- Drop saved errors older than KEEP_DAYS, ones from before errors had a time, and what isn't an error at all
local function PruneLog(log)
  local now = getUnixTime and getUnixTime()
  if not now then
    return
  end

  for index = #log, 1, -1 do
    local entry = log[index]
    local caughtAt = type(entry) == "table" and entry.t
    if type(caughtAt) ~= "number" or now - caughtAt > KEEP_DAYS * SECONDS_PER_DAY then
      table.remove(log, index)
    end
  end
end

--- Drop old errors, and save what was caught before the saved settings were ready. Called once at login
function Errors.FlushErrors()
  local log = EnsureLog()
  if log then
    PruneLog(log)
  end

  local earlyErrors = pendingErrors
  pendingErrors = {}
  for _, entry in ipairs(earlyErrors) do SaveError(entry) end
end

--- Say in chat that something broke, and where to read it
local function PrintErrorLine(name, context)
  local chat = Core.Config.CHAT
  print(
    ("%s%s hit an error while %s.|r It's saved: type %s/rts errors|r to see or copy it."):format(
      chat.error,
      name,
      context or "running",
      chat.command
    )
  )
end

--- Record an error. context = what it was doing, in plain words ("sending a mail"), isQuiet = no chat line
---@param owner table|string|nil
---@param context string|nil
---@param message any
---@param stack string|nil
---@param isQuiet boolean|nil
---@return number count times this error has happened this session
function Errors.RecordError(owner, context, message, stack, isQuiet)
  message = tostring(message or "?")
  local name = GetOwnerName(owner)
  local key = name .. "|" .. tostring(context) .. "|" .. message
  local count = (seenCounts[key] or 0) + 1
  seenCounts[key] = count

  local version = Errors.GetVersions()
  SaveError({
    key = key,
    time = GetTimestamp(), -- as text, for the report. Every name here is in the saved log, so it stays
    t = getUnixTime and getUnixTime() or nil, -- in seconds, for dropping old errors
    version = version,
    module = name,
    context = context,
    message = message,
    stack = stack,
    count = 1,
  })

  if count == 1 and not isQuiet then
    PrintErrorLine(name, context)
  end

  return count
end

local function GetStack()
  -- 3 = past this function and the error handler, to what broke
  return debugstack and debugstack(3, STACK_TOP_LINES, STACK_BOTTOM_LINES) or ""
end

--- Run callback(...) and catch any error. context = what it does, in plain words for the chat line ("sending a mail")
---@param owner table|string|nil
---@param context string|nil
---@param callback function
---@param ... any passed to callback
---@return any ... callback's results (nothing if it failed)
function Core.RunSafely(owner, context, callback, ...)
  local argumentCount, arguments = select("#", ...), { ... } -- counted, so a nil argument isn't dropped

  local results = {
    xpcall(function()
      -- A caller that passed nothing gets a plain message, not "attempt to call a nil value"
      if callback == nil then
        error("no function to call (got nil)", 0)
      end

      return callback(unpack(arguments, 1, argumentCount))
    end, function(message)
      local count = Errors.RecordError(owner, context, message, GetStack())
      if count <= MAX_FORWARD and geterrorhandler then
        local handler = geterrorhandler()
        if handler then
          Errors.isForwarding = true -- so OnGameError doesn't count it a second time
          pcall(handler, message) -- BugSack / BugGrabber / Blizzard's popup
          Errors.isForwarding = false
        end
      end

      return message
    end),
  }

  if results[1] then
    -- Not #results, which can stop at a nil among them
    return unpack(results, 2, table.maxn(results))
  end
end

--- Wrap callback in Core.RunSafely, for SetScript and callbacks
---@param owner table|string|nil
---@param context string|nil
---@param callback function
---@return function
function Core.Guard(owner, context, callback)
  return function(...) return Core.RunSafely(owner, context, callback, ...) end
end

--[[
  Debug mode: /rts debug on unlocks the troubleshooting tools (/rts debug <name>) and the dev tooltip (/rts dtt on).
  Both switches are account-wide in the Suite's settings.
]]

local readDebugStore -- callback() -> the saved table that holds the switches, nil until the saved settings are ready
local debugListeners = Core.Listeners.NewList("debug mode", "telling a listener debug mode changed")

--- Take where the switches are saved from the Suite
---@param read fun(): table|nil
function Core.UseDebugStore(read)
  readDebugStore = read
end

--- Check a switch, false until it's turned on and saved
---@param key string "debug" or "devTooltip"
---@return boolean
function Core.IsDebugSettingOn(key)
  local saved = readDebugStore and readDebugStore()
  return type(saved) == "table" and saved[key] == true
end

--- Check whether debug mode is on
---@return boolean
function Core.IsDebugOn()
  return Core.IsDebugSettingOn("debug")
end

--- Set a switch and save it, or return false when it can't be. The dev tooltip needs debug mode, and goes off with it
---@param key string "debug" or "devTooltip"
---@param isOn boolean
---@return boolean changed
function Core.SetDebugSetting(key, isOn)
  local saved = readDebugStore and readDebugStore()
  if type(saved) ~= "table" then
    return false
  end

  if key == "devTooltip" and isOn and not Core.IsDebugOn() then
    return false
  end

  saved[key] = isOn and true or false
  if key == "debug" and not isOn then
    saved.devTooltip = false
  end

  debugListeners.Tell(key, isOn)
  return true
end

--- Turn debug mode on or off. Off turns the dev tooltip off too
---@param isOn boolean
---@return boolean changed
function Core.SetDebug(isOn)
  return Core.SetDebugSetting("debug", isOn)
end

--- Run callback(key, isOn) after "debug" or "devTooltip" changed
---@param callback fun(key: string, isOn: boolean)
function Core.OnDebugChanged(callback)
  debugListeners.Add(callback)
end

--[[
  Blocked actions: the game refusing something our code did ("Interface action failed because of an AddOn"). That's no
  Lua error, and the game's own message doesn't say what was blocked. It does tell addons, so it's logged like an error.
]]

--- Get the game's table at a dotted name ("BankFrame.BankPanel"), or nil when this client doesn't have it
local function GetGameTable(path)
  local foundValue = _G
  for name in path:gmatch("[^.]+") do
    if type(foundValue) ~= "table" then
      return nil
    end

    foundValue = foundValue[name]
  end

  return type(foundValue) == "table" and foundValue or nil
end

--- Add "label.field (addon)" to names for every field of a table that an addon wrote last
local function AddWrittenFields(names, label, fields)
  for field in pairs(fields) do
    if type(field) == "string" then
      local isSecure, addon = issecurevariable(fields, field)
      if not isSecure then
        names[#names + 1] = ("%s.%s (%s)"):format(label, field, tostring(addon))
      end
    end
  end
end

--- Add "function (addon)" to names for every click path function that an addon wrote last
local function AddWrittenFunctions(names)
  for _, name in ipairs(CLICK_PATH_FUNCTIONS) do
    local isSecure, addon = issecurevariable(name)
    if not isSecure then
      names[#names + 1] = ("%s (%s)"):format(name, tostring(addon))
    end
  end
end

--- Add the click path tables an addon wrote last, and their fields
local function AddWrittenTables(names)
  for _, path in ipairs(CLICK_PATH_TABLES) do
    local rootName = path:match("^[^.]+")
    local isSecure, addon = issecurevariable(rootName)
    if not isSecure and rootName == path then
      names[#names + 1] = ("%s (%s)"):format(path, tostring(addon))
    end

    local fields = GetGameTable(path)
    if fields then
      AddWrittenFields(names, path, fields)
    end
  end
end

--- Find the frame the mouse is over
local function FindFrameUnderMouse()
  local focus = GetMouseFoci and GetMouseFoci()[1]
  if focus then
    return focus
  end
  return GetMouseFocus and GetMouseFocus()
end

--- Add what an addon wrote on the clicked frame and its parent
local function AddWrittenUnderMouse(names)
  local underMouse = FindFrameUnderMouse()
  if type(underMouse) ~= "table" then
    return
  end

  AddWrittenFields(names, "clicked", underMouse)
  local parent = underMouse.GetParent and underMouse:GetParent()
  if type(parent) == "table" then
    AddWrittenFields(names, "clicked's parent", parent)
  end
end

--- Build the list of everything on the click path that an addon wrote, for a blocked action's log entry. "" for nothing
local function BuildAddonWrittenText()
  if not issecurevariable then
    return ""
  end

  local names = {}
  AddWrittenFunctions(names)
  AddWrittenTables(names)
  AddWrittenUnderMouse(names)
  if #names == 0 then
    return ""
  end

  table.sort(names)
  local lines = { "Written by an addon (what the game's click code may read):" }
  for index = 1, math.min(#names, MAX_WRITTEN_NAMES) do
    lines[#lines + 1] = names[index]
  end

  if #names > MAX_WRITTEN_NAMES then
    lines[#lines + 1] = ("... and %d more"):format(#names - MAX_WRITTEN_NAMES)
  end

  return "\n" .. table.concat(lines, "\n")
end

--- Log an action of ours that the game blocked
local function OnBlocked(event, addon, blockedFunction)
  if addon ~= Core.ADDON_NAME then
    return
  end

  blockedFunction = tostring(blockedFunction or "?")
  -- 2 = past this function, to what called it
  local stack = debugstack and debugstack(2, BLOCKED_STACK_DEPTH, STACK_BOTTOM_LINES) or ""
  -- The list only helps the report: the blocked action is logged even if making it fails
  local isListed, writtenText = pcall(BuildAddonWrittenText)
  Errors.RecordError(
    nil,
    ("calling %s, which the game blocked"):format(blockedFunction),
    event .. ": " .. blockedFunction,
    stack .. (isListed and writtenText or "")
  )
end

for _, event in ipairs({ "ADDON_ACTION_BLOCKED", "ADDON_ACTION_FORBIDDEN" }) do
  Core.RegisterEvent(Errors, event, OnBlocked, "noting an action the game blocked")
end

--[[
  Errors from outside our own capture: in the game's or another addon's code, sometimes set off by something we did. The
  game hands every Lua error to its error window (ScriptErrorsFrame), and we listen there. One that names our files is
  saved like any other. The rest are kept for this session only, so a popup that closed too fast can still be read.
  With BugSack or BugGrabber the game's window never hears about errors: those addons keep them.
]]

--- Keep an error that isn't ours for this session, counting a repeat
local function KeepOutsideError(message, stack)
  for _, entry in ipairs(outsideErrors) do
    if entry.message == message then
      entry.count, entry.time = entry.count + 1, GetTimestamp()
      return
    end
  end

  table.insert(outsideErrors, 1, { time = GetTimestamp(), message = message, stack = stack, count = 1 })
  while #outsideErrors > MAX_OUTSIDE do table.remove(outsideErrors) end
end

--- Log an error the game's window got that names our files, keep any other
local function OnGameError(_, message, messageType, stack)
  -- One of ours, already logged, on its way to the game's window, or only a warning
  if Errors.isForwarding or messageType ~= ERROR_MESSAGE_TYPE then
    return
  end

  message = tostring(Core.GetReadable(message) or "?")
  stack = tostring(Core.GetReadable(stack) or "")
  local isInOurs = message:find(OUR_FILES, 1, true) ~= nil
  if isInOurs or stack:find(OUR_FILES, 1, true) then
    -- With ours only in the stack it can be another addon's error, so chat doesn't call it RoboTools'
    Errors.RecordError(nil, "running code its own error capture doesn't cover", message, stack, not isInOurs)
    return
  end

  KeepOutsideError(message, stack)
end

--- Start listening to the game's error window. Called once at login
function Errors.WatchGameErrors()
  if Errors.isWatching or not hooksecurefunc then
    return
  end

  if type(ScriptErrorsFrame) ~= "table" or type(ScriptErrorsFrame.DisplayMessageInternal) ~= "function" then
    return
  end

  Errors.isWatching = true
  -- pcall: nothing may throw inside the game's own error handling
  hooksecurefunc(ScriptErrorsFrame, "DisplayMessageInternal", function(...)
    pcall(OnGameError, ...)
  end)
end

--- Get this session's errors from outside the Suite, newest first
---@return table[] entries { time, message, stack, count }
function Errors.GetOutsideErrors()
  return outsideErrors
end

--- The report (/rts errors): plain text to copy into a bug report

--- Get every saved error, newest first
---@return table[] entries { key, time, t, version, module, context, message, stack, count }
function Errors.GetSavedErrors()
  return EnsureLog() or pendingErrors
end

--- Split the saved errors into this session's and earlier ones, both newest first
---@return table[] thisSession, table[] earlier
function Errors.Split()
  local thisSession, earlierErrors = {}, {}
  for _, entry in ipairs(Errors.GetSavedErrors()) do
    if seenCounts[entry.key] then
      thisSession[#thisSession + 1] = entry
    else
      earlierErrors[#earlierErrors + 1] = entry
    end
  end

  return thisSession, earlierErrors
end

--- Drop every error from before this session, for a dev build's start-up. Load-time errors of this session stay
function Errors.ClearEarlier()
  local log = EnsureLog()
  if not log then
    return
  end

  for index = #log, 1, -1 do
    if not seenCounts[log[index].key] then
      table.remove(log, index)
    end
  end
end

--- Empty the log and forget this session's errors
function Errors.Clear()
  local log = EnsureLog()
  if log then
    for index = #log, 1, -1 do log[index] = nil end
  end

  pendingErrors, seenCounts, outsideErrors = {}, {}, {}
end

--- Get "  x3" for an error that happened 3 times, "" for once
local function GetRepeatText(count)
  if count > 1 then
    return "  x" .. count
  end
  return ""
end

--- Add an error's message and stack to the report's lines
local function AddErrorLines(lines, message, stack)
  lines[#lines + 1] = "Error: " .. tostring(message)
  if not stack or stack == "" then
    return
  end

  lines[#lines + 1] = "Stack:"
  for line in tostring(stack):gmatch("[^\n]+") do
    lines[#lines + 1] = "  " .. line
  end
end

--- Add a titled section of saved errors, numbered from firstNumber. No errors, no section
local function AddSavedSection(lines, title, entries, firstNumber)
  if #entries == 0 then
    return
  end

  lines[#lines + 1] = ""
  lines[#lines + 1] = "== " .. title .. " =="

  for index, entry in ipairs(entries) do
    lines[#lines + 1] = ""
    lines[#lines + 1] = ("#%d  %s  %s, while %s%s  (version %s)"):format(
      firstNumber + index - 1,
      entry.time or "?",
      entry.module or "?",
      entry.context or "running",
      GetRepeatText(entry.count or 1),
      entry.version or "?"
    )
    AddErrorLines(lines, entry.message, entry.stack)
  end
end

--- Add this session's errors from outside the Suite, so a popup that closed can still be read
local function AddOutsideSection(lines)
  if #outsideErrors == 0 then
    return
  end

  lines[#lines + 1] = ""
  lines[#lines + 1] = ("== Other errors this session (%d, not from %s: another addon or the game) =="):format(
    #outsideErrors,
    Core.Config.TITLE
  )

  for _, entry in ipairs(outsideErrors) do
    lines[#lines + 1] = ""
    lines[#lines + 1] = ("%s%s"):format(entry.time, GetRepeatText(entry.count))
    AddErrorLines(lines, entry.message, entry.stack)
  end
end

---@return string report plain text, one error after another
function Errors.BuildReport()
  local thisSession, earlierErrors = Errors.Split()
  local suiteVersion, wowVersion, tsmVersion = Errors.GetVersions()

  local lines = {
    ("%s %s error log: %d this session, %d earlier (last %d days)"):format(
      Core.Config.TITLE,
      suiteVersion,
      #thisSession,
      #earlierErrors,
      KEEP_DAYS
    ),
    ("WoW %s, TradeSkillMaster %s"):format(wowVersion, tsmVersion),
    "Copy all of this (Ctrl+A, then Ctrl+C) into a bug report: " .. Core.Config.BUG_URL,
  }

  if #thisSession + #earlierErrors == 0 then
    lines[#lines + 1] = ""
    lines[#lines + 1] = "No errors saved."
  end

  -- The numbers count on across both sections
  AddSavedSection(lines, "This session", thisSession, 1)
  AddSavedSection(lines, "Earlier", earlierErrors, #thisSession + 1)
  AddOutsideSection(lines)

  return table.concat(lines, "\n")
end
