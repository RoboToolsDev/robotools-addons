-- RoboToolsCore: error capture. Every way into our code (events, startup, clicks, tooltips, window
-- updates, options, slash commands) runs through Core.SafeCall, so a Lua error never fails silently:
--   * it's saved to the error log (RoboTools_TSMSuiteDB.errors, last MAX_SAVED, repeats counted),
--     with the time, versions, what the module was doing, the message and the stack. The log survives
--     closing the game; at login anything older than KEEP_DAYS drops off, and the report shows this
--     session's errors first, so it never needs clearing by hand;
--   * chat gets one red line the first time each error happens in a session, naming the module and
--     what it was doing, and pointing at /robotools errors (a copyable report for bug reports);
--   * the game's error handler still gets it (BugSack / BugGrabber, or Blizzard's popup if
--     "Display Lua Errors" is on), a few times per session at most.
-- TSM API problems (a function missing or TSM throwing) are logged too, without chat lines.

local _, ns = ...
local Core = ns.Core

local Errors = {}
Core.Errors = Errors

local MAX_SAVED = 20 -- errors kept in the saved log
local KEEP_DAYS = 7 -- older saved errors drop off at login
local SECONDS_PER_DAY = 86400
local MAX_FORWARD = 3 -- times per session each error goes to the game's error handler
local seen = {} -- this session: key -> times seen
local pending = {} -- errors from before the saved settings were ready (saved once they are)
local Time = time or (os and os.time)
Errors.KEEP_DAYS = KEEP_DAYS

-- The date and time as text, for the report ("2026-12-02 18:30:05")
local function Timestamp()
  local formatDate = date or (os and os.date)
  return formatDate and formatDate("%Y-%m-%d %H:%M:%S") or "?"
end

-- Versions for the report header
---@return string suiteVersion, string wowVersion, string tsmVersion
function Errors.Versions()
  local wowVersion = "?"
  if GetBuildInfo then
    local version, build = GetBuildInfo()
    wowVersion = tostring(version) .. " (" .. tostring(build) .. ")"
  end
  return Core.Version(), wowVersion, Core.TSM.Version()
end

-- "Group Mail Fix" for a module, the label itself for a string, the addon's title otherwise
local function OwnerName(owner)
  if type(owner) == "table" and owner.title then return owner.title end
  if type(owner) == "string" then return owner end
  return Core.Config.TITLE
end

-- The saved log (a list, newest first); nil until the saved settings are loaded
local function Log()
  local root = Core.root
  if not root then return nil end
  root.errors = root.errors or {}
  return root.errors
end

local function Save(entry)
  local log = Log()
  if not log then
    pending[#pending + 1] = entry
    return
  end
  for index, existing in ipairs(log) do
    if existing.key == entry.key then -- same error again: count it, move it to the top (its newest stack kept)
      existing.count = (existing.count or 1) + 1
      existing.time, existing.t, existing.version = entry.time, entry.t, entry.version
      existing.stack = entry.stack or existing.stack
      table.remove(log, index)
      table.insert(log, 1, existing)
      return
    end
  end
  table.insert(log, 1, entry)
  while #log > MAX_SAVED do table.remove(log) end
end

-- Drops saved errors older than KEEP_DAYS (and ones from before errors had a timestamp)
local function Prune(log)
  local now = Time and Time()
  if not now then return end
  for index = #log, 1, -1 do
    local caughtAt = log[index].t
    if type(caughtAt) ~= "number" or now - caughtAt > KEEP_DAYS * SECONDS_PER_DAY then table.remove(log, index) end
  end
end

-- Called once at login, when the saved settings exist: old errors drop off, and anything caught
-- before then goes into the log
function Errors.Flush()
  local log = Log()
  if log then Prune(log) end
  local early = pending
  pending = {}
  for _, entry in ipairs(early) do Save(entry) end
end

-- Records an error. owner = the module (or a label); context = what it was doing, in plain words
-- ("sending a mail"); message = the Lua error; stack = debugstack text; quiet = no chat line.
-- A saved entry's `time` is when it was caught as text (for the report) and `t` the same moment in seconds
-- (for dropping old errors); both names are part of the saved log, so they stay as they are.
---@param owner table|string|nil
---@param context string|nil
---@param message any
---@param stack string|nil
---@param quiet boolean|nil
---@return number count times this error has happened this session
function Errors.Record(owner, context, message, stack, quiet)
  message = tostring(message or "?")
  local name = OwnerName(owner)
  local key = name .. "|" .. tostring(context) .. "|" .. message
  local count = (seen[key] or 0) + 1
  seen[key] = count
  local version = Errors.Versions()
  Save({ key = key, time = Timestamp(), t = Time and Time() or nil, version = version, module = name,
    context = context, message = message, stack = stack, count = 1 })
  if count == 1 and not quiet then
    local chat = Core.Config.CHAT
    print(("%s%s hit an error while %s.|r It's saved: type %s/robotools errors|r to see or copy it.")
      :format(chat.error, name, context or "running", chat.command))
  end
  return count
end

local function Stack()
  return debugstack and debugstack(3, 12, 4) or ""
end

-- Runs fn(...) and catches any error. Returns fn's results, or nothing if it failed.
-- owner = module (or a label) and context = what it was doing ("sending a mail"), for the message.
---@param owner table|string|nil
---@param context string|nil
---@param fn function
---@param ... any passed to fn
---@return any ... fn's results (nothing if it failed)
function Core.SafeCall(owner, context, fn, ...)
  local argCount, args = select("#", ...), { ... } -- (counted, so a nil argument isn't dropped)
  local results = { xpcall(function() return fn(unpack(args, 1, argCount)) end, function(err)
    local count = Errors.Record(owner, context, err, Stack())
    if count <= MAX_FORWARD and geterrorhandler then
      local handler = geterrorhandler()
      if handler then pcall(handler, err) end -- BugSack / BugGrabber / Blizzard's popup
    end
    return err
  end) }
  if results[1] then return unpack(results, 2, table.maxn(results)) end
end

-- fn wrapped in Core.SafeCall, for SetScript and callbacks
---@param owner table|string|nil
---@param context string|nil
---@param fn function
---@return function
function Core.Guard(owner, context, fn)
  return function(...) return Core.SafeCall(owner, context, fn, ...) end
end

-- ============================================================================
-- Blocked actions: the game refusing something our code did ("Interface action failed because of an
-- AddOn"). That's not a Lua error, so nothing above sees it, and the game's own message doesn't say what
-- was blocked. The game does tell addons which function it was, so it goes in the log like an error, with
-- the stack it was called from.
-- ============================================================================

local BLOCKED_STACK_DEPTH = 20 -- deeper than an error's: the call that got blocked sits under the event's own frames
local MAX_WRITTEN_NAMES = 80 -- the most "written by an addon" names one log entry lists

-- Why the game blocks a click on one of its own buttons (using a bag item, say): on the way, its code read
-- something an addon wrote last, and from there on it treats the whole click as that addon's. The stack only
-- shows the game's code, so a blocked action's log entry also lists which of the things below an addon wrote
-- ("BankFrame.selectedTab (SomeAddon)"): the game's tables and functions its item-click code reads, and every
-- field of the frame under the mouse (the button that was clicked). Whatever is on that list in a blocked
-- entry and not after a fresh login is the cause.
local CLICK_PATH_TABLES = {
  "BankFrame", "BankFrame.BankPanel", "MerchantFrame", "StackSplitFrame", "AuctionHouseFrame",
  "StaticPopup1", "StaticPopup2", "StaticPopup3", "StaticPopup4", "StaticPopup_DisplayedFrames",
  "ContainerFrameItemButtonMixin", "ItemButtonMixin", "ItemLocation", "ItemLocationMixin", "ItemButtonUtil",
  "EventRegistry", "C_Container", "C_Item", "C_Bank",
}
local CLICK_PATH_FUNCTIONS = {
  "ContainerFrameItemButton_OnClick", "ContainerFrame_GetExtendedPriceString", "MerchantFrame_ResetRefundItem",
  "BankUtil_IsAccountBankDepositRefundable", "HandleModifiedItemClick", "IsModifiedClick", "SpellIsTargeting",
  "StaticPopup_Show", "StaticPopup_Visible", "StaticPopup_FindVisible",
}

-- The game's table at a dotted name ("BankFrame.BankPanel"), or nil when this client doesn't have it
local function GameTable(path)
  local found = _G
  for name in path:gmatch("[^.]+") do
    if type(found) ~= "table" then return nil end
    found = found[name]
  end
  return type(found) == "table" and found or nil
end

-- Adds "label.field (addon)" to names for every field of a table that an addon wrote last
local function AddWrittenFields(names, label, fields)
  for field in pairs(fields) do
    if type(field) == "string" then
      local isSecure, addon = issecurevariable(fields, field)
      if not isSecure then names[#names + 1] = ("%s.%s (%s)"):format(label, field, tostring(addon)) end
    end
  end
end

-- The lines a blocked action's log entry gets under its stack: everything on the click path that an addon
-- wrote, a-z ("" when the client can't say, or nothing was)
local function WrittenByAddons()
  if not issecurevariable then return "" end
  local names = {}
  for _, name in ipairs(CLICK_PATH_FUNCTIONS) do
    local isSecure, addon = issecurevariable(name)
    if not isSecure then names[#names + 1] = ("%s (%s)"):format(name, tostring(addon)) end
  end
  for _, path in ipairs(CLICK_PATH_TABLES) do
    local rootName = path:match("^[^.]+")
    local isSecure, addon = issecurevariable(rootName)
    if not isSecure and rootName == path then names[#names + 1] = ("%s (%s)"):format(path, tostring(addon)) end
    local fields = GameTable(path)
    if fields then AddWrittenFields(names, path, fields) end
  end
  local underMouse = (GetMouseFoci and GetMouseFoci()[1]) or (GetMouseFocus and GetMouseFocus())
  if type(underMouse) == "table" then
    AddWrittenFields(names, "clicked", underMouse)
    local parent = underMouse.GetParent and underMouse:GetParent()
    if type(parent) == "table" then AddWrittenFields(names, "clicked's parent", parent) end
  end
  if #names == 0 then return "" end
  table.sort(names)
  local lines = { "Written by an addon (what the game's click code may read):" }
  for index = 1, math.min(#names, MAX_WRITTEN_NAMES) do lines[#lines + 1] = names[index] end
  if #names > MAX_WRITTEN_NAMES then lines[#lines + 1] = ("... and %d more"):format(#names - MAX_WRITTEN_NAMES) end
  return "\n" .. table.concat(lines, "\n")
end

local function OnBlocked(event, addon, blockedFunction)
  if addon ~= Core.ADDON_NAME then return end
  blockedFunction = tostring(blockedFunction or "?")
  local stack = debugstack and debugstack(2, BLOCKED_STACK_DEPTH, 4) or ""
  -- (pcall: the list is a help for the report; the blocked action is logged even if making it fails)
  local listed, written = pcall(WrittenByAddons)
  Errors.Record(nil, ("calling %s, which the game blocked"):format(blockedFunction),
    event .. ": " .. blockedFunction, stack .. (listed and written or ""))
end

for _, event in ipairs({ "ADDON_ACTION_BLOCKED", "ADDON_ACTION_FORBIDDEN" }) do
  Core.RegisterEvent(Errors, event, OnBlocked, "noting an action the game blocked")
end

-- ============================================================================
-- The report (/robotools errors): plain text to copy into a bug report
-- ============================================================================

-- Every saved error, newest first
---@return table[] entries { key, time, t, version, module, context, message, stack, count }
function Errors.List()
  return Log() or pending
end

-- The saved errors split into this session's and earlier ones (both newest first)
---@return table[] thisSession, table[] earlier
function Errors.Split()
  local thisSession, earlier = {}, {}
  for _, entry in ipairs(Errors.List()) do
    if seen[entry.key] then thisSession[#thisSession + 1] = entry else earlier[#earlier + 1] = entry end
  end
  return thisSession, earlier
end

function Errors.Clear()
  local log = Log()
  if log then for index = #log, 1, -1 do log[index] = nil end end
  pending, seen = {}, {}
end

---@return string report plain text, one error after another
function Errors.Report()
  local thisSession, earlier = Errors.Split()
  local suiteVersion, wowVersion, tsmVersion = Errors.Versions()
  local lines = {
    ("%s %s error log: %d this session, %d earlier (last %d days)"):format(Core.Config.TITLE, suiteVersion,
      #thisSession, #earlier, KEEP_DAYS),
    ("WoW %s, TradeSkillMaster %s"):format(wowVersion, tsmVersion),
    "Copy all of this (Ctrl+A, then Ctrl+C) into a bug report: " .. Core.Config.BUG_URL,
  }
  local errorNumber = 0 -- numbered across both sections
  local function Section(title, entries)
    if #entries == 0 then return end
    lines[#lines + 1] = ""
    lines[#lines + 1] = "== " .. title .. " =="
    for _, entry in ipairs(entries) do
      errorNumber = errorNumber + 1
      local repeats = (entry.count or 1) > 1 and ("  x" .. entry.count) or ""
      lines[#lines + 1] = ""
      lines[#lines + 1] = ("#%d  %s  %s, while %s%s  (version %s)"):format(errorNumber, entry.time or "?",
        entry.module or "?", entry.context or "running", repeats, entry.version or "?")
      lines[#lines + 1] = "Error: " .. tostring(entry.message)
      if entry.stack and entry.stack ~= "" then
        lines[#lines + 1] = "Stack:"
        for line in tostring(entry.stack):gmatch("[^\n]+") do lines[#lines + 1] = "  " .. line end
      end
    end
  end
  if #thisSession + #earlier == 0 then
    lines[#lines + 1] = ""
    lines[#lines + 1] = "No errors saved."
  end
  Section("This session", thisSession)
  Section("Earlier", earlier)
  return table.concat(lines, "\n")
end
