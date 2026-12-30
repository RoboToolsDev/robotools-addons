-- The setup behind the tour: what waits for its Finish and the one reload, and our lines in chat at login

local _, ns = ...
local Core = ns.Core
local UI, Options = Core.UI, Core.Options
local S = ns.Suite
local IsOptional, IsOn = S.IsOptional, S.IsOn
local GetHost, GetParts = S.GetHost, S.GetParts

local MODULE_ON_LINE, MODULE_OFF_LINE = "Turn %s on.", "Turn %s off."
-- Seconds after login: after TSM's own lines, and before login's sync check (S.LOGIN_DELAY + 2)
S.LOGIN_LINES_DELAY = 4
-- Goes out under the Suite's name, so it doesn't say that again
local SETUP_LINE = "Type /rts setup to take the setup tour."

--- List the optional modules in the module order, each one's parts right under it
---@return table[] modules
function S.GetModuleList()
  local hosts = {}
  for _, M in ipairs(Core.moduleOrder) do
    if IsOptional(M) and not GetHost(M) then
      hosts[#hosts + 1] = M
    end
  end

  table.sort(hosts, function(firstModule, secondModule)
    return Core.CompareModules(firstModule, secondModule)
  end)

  local modules = {}
  for _, M in ipairs(hosts) do
    modules[#modules + 1] = M
    for _, part in ipairs(GetParts(M)) do modules[#modules + 1] = part end
  end

  return modules
end

--- What the tour holds until its Finish. Everything else on it saves as it changes

--- Check whether a new install still has its setup to do
---@return boolean
function S.IsSetupPending()
  return S.db ~= nil and S.db.global.setupDone == false
end

--- Mark the setup as over. The Sync footers look again, since they offer no repair of our groups before that
function S.EndSetup()
  S.db.global.setupDone = true
  Core.Sync.TellFooterChanged()
end

--- Make a new draft, with each row's value as it is now. touched has the rows picked on the tour
---@return table draft { rows = { [row key] = value }, touched = { rows } }
function S.CreateSetupDraft()
  local draft = { rows = {}, touched = { rows = {} } }
  for _, row in ipairs(S.setupRows) do
    draft.rows[row.key] = Core.RunSafely(row.module, "filling in the setup", row.fill)
  end

  return draft
end

--- Read every row again that wasn't picked on the tour
---@param draft table
function S.RefreshSetupDraft(draft)
  local touched = draft.touched or { rows = {} }
  draft.touched = touched
  for _, row in ipairs(S.setupRows) do
    if not touched.rows[row.key] then
      draft.rows[row.key] = Core.RunSafely(row.module, "filling in the setup", row.fill)
    end
  end
end

--- Get the open setup's draft. It's kept until the setup closes
---@return table draft
function S.GetSetupDraft()
  S.setupDraft = S.setupDraft or S.CreateSetupDraft()
  return S.setupDraft
end

--- Pick a row's value in the draft
---@param draft table
---@param key string the row's key
function S.SetDraftRow(draft, key, value)
  draft.rows[key] = value
  if draft.touched then
    draft.touched.rows[key] = true
  end
end

S.setupRowFrames = {}

--- Find the added row with this key
local function FindSetupRow(key)
  for _, row in ipairs(S.setupRows) do
    if row.key == key then
      return row
    end
  end
end

--- Draw a setup row. Call it once per row: Finish skips one with a build until it's drawn. Nil with nothing to draw
---@param key string the row's key
---@param parent Frame
---@param onChange fun()
---@return Frame|nil
function S.CreateSetupRowFrame(key, parent, onChange)
  local row = FindSetupRow(key)
  if not (row and row.build) then
    return nil
  end

  --- Get the row's picked value. It makes no draft, since a row may ask while its page is built and no setup is open
  local function GetValue()
    return S.setupDraft and S.setupDraft.rows[row.key]
  end

  local function SetValue(value, isQuiet)
    S.SetDraftRow(S.GetSetupDraft(), row.key, value)
    if not isQuiet then
      onChange()
    end
  end

  local frame = Core.RunSafely(row.module, "drawing its setup row", row.build, parent, GetValue, SetValue)
  if type(frame) ~= "table" then
    return nil
  end

  row.isDrawn = true
  frame.setupRow = row
  S.setupRowFrames[#S.setupRowFrames + 1] = { row = row, frame = frame }
  return frame
end

--- Check whether a drawn row has something to show. Its plan still decides whether it runs
---@param frame Frame from S.CreateSetupRowFrame
---@return boolean
function S.IsSetupRowShown(frame)
  local row = frame and frame.setupRow
  if not row then
    return false
  end

  if row.shown == nil then
    return true
  end
  return Core.RunSafely(row.module, "checking its setup row", row.shown) and true or false
end

--- Close the setup and end the guide. The next tour starts from what's set then
function S.CloseSetup()
  S.setupDraft = nil
  S.StopGuide()
end

--[[
  Check whether Finish runs a row: its module is on, and one that shows something has been on a page, so the player
  could see it first
]]
local function DoesRowRun(row)
  local isSeen = row.build == nil or row.isDrawn == true
  return isSeen and (not IsOptional(row.module) or IsOn(row.module))
end

--- Add a row that has something to do, with its line and whether it needs the reload
local function AddToPlan(plan, row, todo)
  plan.rows[#plan.rows + 1] = row
  if todo.reload then
    plan.reload = true
  end

  if type(todo.line) == "string" then
    plan.lines[#plan.lines + 1] = todo.line
  end
end

--- Ask every row that runs what it has to do
local function PlanRows(plan, draft)
  for _, row in ipairs(S.setupRows) do
    if DoesRowRun(row) then
      local todo = Core.RunSafely(row.module, "checking what the setup changes", row.plan, draft.rows[row.key])
      if type(todo) == "table" then
        AddToPlan(plan, row, todo)
      end
    end
  end
end

--- Add the modules that wait for a reload: a switch saves at once, but its module only follows after one
local function PlanModuleSwitches(plan)
  for _, M in ipairs(S.GetModuleList()) do
    local isOn = IsOn(M)
    if isOn ~= (M.enabled == true) then
      plan.reload = true
      plan.lines[#plan.lines + 1] = (isOn and MODULE_ON_LINE or MODULE_OFF_LINE):format(M.title)
    end
  end
end

--- Work out what Finish would do with a draft, without writing anything
---@return table plan { rows = { row, ... }, lines = { string, ... }, reload = boolean, isEmpty = boolean }
function S.PlanSetup(draft)
  local plan = { rows = {}, lines = {}, reload = false }
  PlanRows(plan, draft)
  PlanModuleSwitches(plan)
  plan.isEmpty = #plan.rows == 0 and not plan.reload
  return plan
end

--- Run the rows, each on its own, so one that fails leaves the others done. Returns what they said
local function ApplySetupRows(draft, plan)
  local lines = {}
  for _, row in ipairs(plan.rows) do
    local line = Core.RunSafely(row.module, "doing the setup", row.apply, draft.rows[row.key])
    if type(line) == "string" and line ~= "" then
      lines[#lines + 1] = line
    end
  end

  S.db.global.setupDone = true
  return lines
end

--[[
  Do what the draft holds, for the tour's Finish. It only reloads when a row or a module switch needs it. The reload is
  asked for first and the work runs after it in the same click, or a redraw on the way could block the reload.
  Returns "reloading", "saved", "nothing" or "combat". After "saved" and "nothing" the caller ends the tour
  (S.FinishTour). In a fight it does nothing: nobody has proven that a reload or an add-on switch works from a click
  there.
]]
---@param draft table from S.CreateSetupDraft
---@param beforeReload (fun())|nil
---@return string
function S.RunSetup(draft, beforeReload)
  if InCombatLockdown() then
    return "combat"
  end

  local isFirstSetup = S.IsSetupPending()
  local plan = S.PlanSetup(draft)
  if plan.isEmpty then
    S.db.global.setupDone = true
    return "nothing"
  end

  if not plan.reload then
    local lines = ApplySetupRows(draft, plan)
    if #lines > 0 then
      S:Print(table.concat(lines, " "))
    end

    return "saved"
  end

  UI.Reload(nil, function()
    S.db.global.setupRan = { first = isFirstSetup, lines = ApplySetupRows(draft, plan) }
    if beforeReload then
      beforeReload()
    end
  end)

  return "reloading"
end

-- Suite/Guide.lua loads after this file, so RunSetupCommand is looked up when the command runs
S.AddCommand("setup", S, "take the setup tour", function()
  S.RunSetupCommand()
end)
S.AddCommand("runsetup", S, "set up RoboTools", function()
  S.RunSetupCommand()
end, true)

--[[
  Login lines: what the modules say in chat at login, together. Nothing of ours pops up on its own. A few lines print
  without this, like settings from a newer version, or a TSM profile switch that failed.
  Two logins are quiet: one while the setup is still to do, and the one after the tour's reload. A line with
  skipWhenQuiet isn't asked for there. That's for a line that comes at every login until the player acts, or one the
  setup's own line covers. Any other line is news, so it's said even at a quiet login.
]]

S.loginLines = {}

--- Add a module's login line, from its OnEnable. getLine() is asked as the lines go out: a line, a list or nil
---@param M table the module
---@param context string
---@param getLine function
---@param skipWhenQuiet boolean|nil
function S.AddLoginLine(M, context, getLine, skipWhenQuiet)
  S.loginLines[#S.loginLines + 1] =
    { module = M, context = context, getLine = getLine, skipWhenQuiet = skipWhenQuiet == true }
end

--- Join what the setup's rows said into one line, or nil when they said nothing
---@param lines table|nil what the rows said
---@return string|nil
function S.JoinSetupLines(lines)
  local parts = {}
  for _, line in ipairs(type(lines) == "table" and lines or {}) do
    if type(line) == "string" and line ~= "" then
      parts[#parts + 1] = line
    end
  end

  if #parts > 0 then
    return table.concat(parts, " ")
  end
end

--- Ask a module for its login line and print what it returns
local function SayEntryLines(entry)
  local saidLines = Core.RunSafely(entry.module, entry.context, entry.getLine)
  if type(saidLines) == "string" then
    saidLines = { saidLines }
  end

  for _, line in ipairs(type(saidLines) == "table" and saidLines or {}) do
    if type(line) == "string" and line ~= "" then
      entry.module:Print(line)
    end
  end
end

--- Say the modules' lines. Each is asked on its own, so one that breaks stops nothing else
local function SayModuleLines(isQuiet)
  for _, entry in ipairs(S.loginLines) do
    if not (isQuiet and entry.skipWhenQuiet) then
      SayEntryLines(entry)
    end
  end
end

--- Say what the Suite itself has to tell. Returns whether that makes this a quiet login
local function SaySetupNews(lastRun)
  if type(lastRun) == "table" then
    local line = S.JoinSetupLines(lastRun.lines)
    if line then
      S:Print(line)
    end

    S.SayTourEnd()
    return true
  end

  if S.IsSetupPending() then
    S:Print(SETUP_LINE)
    return true
  end

  return false
end

--- Say what login has to tell, a few seconds in: the setup's line and the tour's closing ones, then the modules'
function S.StartLoginLines()
  -- Read and cleared now, so it's only said once
  local lastRun = S.db.global.setupRan
  S.db.global.setupRan = nil

  C_Timer.After(
    S.LOGIN_LINES_DELAY,
    Core.Guard(S, "saying what RoboTools found at login", function()
      SayModuleLines(SaySetupNews(lastRun))
    end)
  )
end

--- Open the settings page again that was up before our reload. With a tour in the middle, it's the tour's page
function S.ReopenPage()
  local page = S.reopenPage and Options.FindPage(S.reopenPage)
  S.reopenPage = nil
  if not page then
    return
  end

  if S.db.global.tour and S.BeginTour() then
    page = S.GetGuidePage() or page
  end

  -- The player didn't click for this one, so a new player's welcome popup stays away (Suite/Guide.lua)
  S.isReopening = true
  Core.RunSafely(S, "opening the settings page again", page.Open, page)
  S.isReopening = nil
end

-- Our reloads remember the page that was up. The tour's Finish doesn't: the tour is over, and chat says the rest
UI.OnReload(function()
  if not S.db then
    return
  end
  S.db.global.reopenPage = not S.isTourReloading and Options.GetShownPageName() or nil
end)
