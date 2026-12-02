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

local function Now()
  local fn = date or (os and os.date)
  return fn and fn("%Y-%m-%d %H:%M:%S") or "?"
end

-- Versions for the report header
---@return string suite, string wow, string tsm
function Errors.Versions()
  local wow = "?"
  if GetBuildInfo then
    local version, build = GetBuildInfo()
    wow = tostring(version) .. " (" .. tostring(build) .. ")"
  end
  return Core.Version(), wow, Core.TSM.Version()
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
  for i, e in ipairs(log) do
    if e.key == entry.key then -- same error again: count it, move it to the top
      e.count, e.time, e.t, e.version = (e.count or 1) + 1, entry.time, entry.t, entry.version
      table.remove(log, i)
      table.insert(log, 1, e)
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
  for i = #log, 1, -1 do
    local t = log[i].t
    if type(t) ~= "number" or now - t > KEEP_DAYS * SECONDS_PER_DAY then table.remove(log, i) end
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
  Save({ key = key, time = Now(), t = Time and Time() or nil, version = version, module = name,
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
  local n, args = select("#", ...), { ... }
  local results = { xpcall(function() return fn(unpack(args, 1, n)) end, function(err)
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

local function OnBlocked(event, addon, func)
  if addon ~= Core.ADDON_NAME then return end
  func = tostring(func or "?")
  Errors.Record(nil, ("calling %s, which the game blocked"):format(func), event .. ": " .. func,
    debugstack and debugstack(2, BLOCKED_STACK_DEPTH, 4) or "")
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
---@return table[] now, table[] earlier
function Errors.Split()
  local now, earlier = {}, {}
  for _, e in ipairs(Errors.List()) do
    if seen[e.key] then now[#now + 1] = e else earlier[#earlier + 1] = e end
  end
  return now, earlier
end

function Errors.Clear()
  local log = Log()
  if log then for i = #log, 1, -1 do log[i] = nil end end
  pending, seen = {}, {}
end

---@return string report plain text, one error after another
function Errors.Report()
  local now, earlier = Errors.Split()
  local version, wow, tsm = Errors.Versions()
  local lines = {
    ("%s %s error log: %d this session, %d earlier (last %d days)"):format(Core.Config.TITLE, version, #now,
      #earlier, KEEP_DAYS),
    ("WoW %s, TradeSkillMaster %s"):format(wow, tsm),
    "Copy all of this (Ctrl+A, then Ctrl+C) into a bug report: " .. Core.Config.BUG_URL,
  }
  local n = 0
  local function Section(title, list)
    if #list == 0 then return end
    lines[#lines + 1] = ""
    lines[#lines + 1] = "== " .. title .. " =="
    for _, e in ipairs(list) do
      n = n + 1
      lines[#lines + 1] = ""
      lines[#lines + 1] = ("#%d  %s  %s, while %s%s  (version %s)"):format(n, e.time or "?", e.module or "?",
        e.context or "running", (e.count or 1) > 1 and ("  x" .. e.count) or "", e.version or "?")
      lines[#lines + 1] = "Error: " .. tostring(e.message)
      if e.stack and e.stack ~= "" then
        lines[#lines + 1] = "Stack:"
        for line in tostring(e.stack):gmatch("[^\n]+") do lines[#lines + 1] = "  " .. line end
      end
    end
  end
  if #now + #earlier == 0 then
    lines[#lines + 1] = ""
    lines[#lines + 1] = "No errors saved."
  end
  Section("This session", now)
  Section("Earlier", earlier)
  return table.concat(lines, "\n")
end
