-- The setup behind the tour: what waits for its Finish and the one reload, and our lines in chat at login

local _, ns = ...
local Core = ns.Core
local UI, Options = Core.UI, Core.Options
local S = ns.Suite
local IsOptional, IsOn = S.IsOptional, S.IsOn
local HostOf, PartsOf = S.HostOf, S.PartsOf

--- List the optional modules in the module order, each one's parts right under it
---@return table[] modules
function S.ModuleList()
  local hosts = {}
  for _, M in ipairs(Core.moduleOrder) do
    if IsOptional(M) and not HostOf(M) then
      hosts[#hosts + 1] = M
    end
  end

  table.sort(hosts, function(first, second)
    return Core.CompareModules(first, second)
  end)

  local list = {}
  for _, M in ipairs(hosts) do
    list[#list + 1] = M
    for _, part in ipairs(PartsOf(M)) do list[#list + 1] = part end
  end

  return list
end

--- What the tour holds until its Finish. Everything else on it saves as it changes

--- Check whether a new install still has its setup to do
---@return boolean
function S.SetupPending()
  return S.db ~= nil and S.db.global.setupDone == false
end

--- Mark the setup as over. The Sync footers look again, since they offer no repair of our groups before that
function S.SetupOver()
  S.db.global.setupDone = true
  Core.Sync.FooterChanged()
end

--- Make a new draft, with each row's value as it is now. touched has the rows picked on the tour
---@return table draft { rows = { [row key] = value }, touched = { rows } }
function S.FillSetupDraft()
  local draft = { rows = {}, touched = { rows = {} } }
  for _, row in ipairs(S.setupRows) do
    draft.rows[row.key] = Core.SafeCall(row.module, "filling in the setup", row.fill)
  end

  return draft
end

--- Read every row again that wasn't picked on the tour
---@param draft table
function S.FreshenSetupDraft(draft)
  local touched = draft.touched or { rows = {} }
  draft.touched = touched
  for _, row in ipairs(S.setupRows) do
    if not touched.rows[row.key] then
      draft.rows[row.key] = Core.SafeCall(row.module, "filling in the setup", row.fill)
    end
  end
end

--- Get the open setup's draft. It's kept until the setup closes
---@return table draft
function S.SetupDraft()
  S.setupDraft = S.setupDraft or S.FillSetupDraft()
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

--- Draw a setup row. A page calls it once per row, and Finish skips a row that isn't drawn. Nil when it can't be
---@param key string the row's key
---@param parent Frame
---@param onChange fun()
---@return Frame|nil
function S.SetupRowFrame(key, parent, onChange)
  local row
  for _, candidate in ipairs(S.setupRows) do
    if candidate.key == key then
      row = candidate
    end
  end

  if not (row and row.build) then
    return nil
  end

  local frame = Core.SafeCall(
    row.module,
    "drawing its setup row",
    row.build,
    parent,
    --- This makes no draft, since a row may ask while its page is built and no setup is open
    function() return S.setupDraft and S.setupDraft.rows[row.key] end,
    function(value, quiet)
      S.SetDraftRow(S.SetupDraft(), row.key, value)
      if not quiet then
        onChange()
      end
    end
  )
  if type(frame) ~= "table" then
    return nil
  end

  row.drawn = true
  frame.setupRow = row
  S.setupRowFrames[#S.setupRowFrames + 1] = { row = row, frame = frame }
  return frame
end

--- Check whether a drawn row has something to show. Its plan still decides whether it runs
---@param frame Frame from S.SetupRowFrame
---@return boolean
function S.SetupRowShown(frame)
  local row = frame and frame.setupRow
  if not row then
    return false
  end
  return row.shown == nil or Core.SafeCall(row.module, "checking its setup row", row.shown) and true or false
end

--- Close the setup and end the guide. The next tour starts from what's set then
function S.CloseSetup()
  S.setupDraft = nil
  S.StopGuide()
end

--- Check whether Finish runs a row. One that shows something has to be on a page, so the player could see it first
local function RowRuns(row)
  return row.build == nil or row.drawn == true
end

local MODULE_ON_LINE, MODULE_OFF_LINE = "Turn %s on.", "Turn %s off."

--- Work out what Finish would do with a draft, without writing anything
---@return table plan { rows = { row, ... }, lines = { string, ... }, reload = boolean, empty = boolean }
function S.SetupPlan(draft)
  local plan = { rows = {}, lines = {}, reload = false }
  for _, row in ipairs(S.setupRows) do
    if RowRuns(row) and (row.module == S or not IsOptional(row.module) or IsOn(row.module)) then
      local todo = Core.SafeCall(row.module, "checking what the setup changes", row.plan, draft.rows[row.key])
      if type(todo) == "table" then
        plan.rows[#plan.rows + 1] = row
        if todo.reload then
          plan.reload = true
        end

        if type(todo.line) == "string" then
          plan.lines[#plan.lines + 1] = todo.line
        end
      end
    end
  end

  -- A module's switch saves at once, but the module only follows after a reload
  for _, M in ipairs(S.ModuleList()) do
    local on = IsOn(M)
    if on ~= (M.enabled == true) then
      plan.reload = true
      plan.lines[#plan.lines + 1] = (on and MODULE_ON_LINE or MODULE_OFF_LINE):format(M.title)
    end
  end

  plan.empty = #plan.rows == 0 and not plan.reload
  return plan
end

--- Run the rows, each on its own, so one that fails leaves the others done. Gives what they said
local function DoSetup(draft, plan)
  local lines = {}
  for _, row in ipairs(plan.rows) do
    local line = Core.SafeCall(row.module, "doing the setup", row.apply, draft.rows[row.key])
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
  Gives "reloading", "saved", "nothing" or "combat". After "saved" and "nothing" the caller ends the tour
  (S.FinishTour). In a fight it does nothing: nobody has proven that a reload or an add-on switch works from a click
  there.
]]
---@param draft table from S.FillSetupDraft
---@param beforeReload (fun())|nil
---@return string
function S.RunSetup(draft, beforeReload)
  if InCombatLockdown() then
    return "combat"
  end

  local first = S.SetupPending()
  local plan = S.SetupPlan(draft)
  if plan.empty then
    S.db.global.setupDone = true
    return "nothing"
  end

  if not plan.reload then
    local lines = DoSetup(draft, plan)
    if #lines > 0 then
      S:Print(table.concat(lines, " "))
    end

    return "saved"
  end

  UI.Reload(nil, function()
    S.db.global.setupRan = { first = first, lines = DoSetup(draft, plan) }
    if beforeReload then
      beforeReload()
    end
  end)

  return "reloading"
end

-- Suite/Guide.lua loads after this file, so StartGuide is looked up when the command runs
S.AddCommand("setup", S, "take the setup tour", function() S.StartGuide() end)
S.AddCommand("runsetup", S, "set up RoboTools", function()
  S.StartGuide()
end, true)

--[[
  Login lines: what the modules say in chat at login, together. Nothing of ours pops up on its own. Not through here:
  settings from a newer version, the Do Not Sell upgrade, a failed TSM profile switch and the dev lines.
  Two logins are quiet: one while the setup is still to do, and the one after the tour's reload. A line with
  skipWhenQuiet isn't asked for there. That's for a line that comes at every login until the player acts, or one the
  setup's own line covers. Any other line is news, said once. Held back, it'd come a login late, about the wrong reload.
]]

-- Seconds after login: after TSM's own lines, and before login's sync check (S.LOGIN_DELAY + 2)
S.LOGIN_LINES_DELAY = 4
-- Goes out under the Suite's name, so it doesn't say that again
local SETUP_LINE = "Type /rts setup to take the setup tour."

S.loginLines = {}

--- Add a module's login line, from its OnEnable. say() is asked as the lines go out: a line, a list, or nil for none
---@param M table the module
---@param context string
---@param say function
---@param skipWhenQuiet boolean|nil
function S.AddLoginLine(M, context, say, skipWhenQuiet)
  S.loginLines[#S.loginLines + 1] = { module = M, context = context, say = say, skipWhenQuiet = skipWhenQuiet == true }
end

--- Join what the setup's rows said into one line, or nil when they said nothing
---@param lines table|nil what the rows said
---@return string|nil
function S.SetupLine(lines)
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

--- Say the modules' lines. Each is asked on its own, so one that breaks stops nothing else
local function SayModuleLines(quiet)
  for _, entry in ipairs(S.loginLines) do
    if not (quiet and entry.skipWhenQuiet) then
      local said = Core.SafeCall(entry.module, entry.context, entry.say)
      if type(said) == "string" then
        said = { said }
      end

      for _, line in ipairs(type(said) == "table" and said or {}) do
        if type(line) == "string" and line ~= "" then
          entry.module:Print(line)
        end
      end
    end
  end
end

--- Say what login has to tell, a few seconds in: the setup's line and the tour's closing ones, then the modules'
function S.StartLoginLines()
  -- Read and cleared now, so it's only said once
  local ran = S.db.global.setupRan
  S.db.global.setupRan = nil

  C_Timer.After(
    S.LOGIN_LINES_DELAY,
    Core.Guard(S, "saying what RoboTools found at login", function()
      local quiet = true
      if type(ran) == "table" then
        local line = S.SetupLine(ran.lines)
        if line then
          S:Print(line)
        end

        S.SayTourEnd()
      elseif S.SetupPending() then
        S:Print(SETUP_LINE)
      else
        quiet = false
      end

      SayModuleLines(quiet)
    end)
  )
end

--- Open the settings page again that was up before our reload. With a tour in the middle, it's the tour's page
function S.ReopenPage()
  local page = S.reopenPage and Options.PageNamed(S.reopenPage)
  S.reopenPage = nil
  if not page then
    return
  end

  if S.db.global.tour and S.BeginGuide() then
    page = S.GuidePage() or page
  end

  -- The player didn't click for this one, so a new player's welcome popup stays away (Suite/Guide.lua)
  S.reopening = true
  Core.SafeCall(S, "opening the settings page again", page.Open, page)
  S.reopening = nil
end

-- Our reloads remember the page that was up. The tour's Finish doesn't: the tour is over, and chat says the rest
UI.OnReload(function()
  if not S.db then
    return
  end
  S.db.global.reopenPage = not S.guideReloading and Options.ShownPageName() or nil
end)
