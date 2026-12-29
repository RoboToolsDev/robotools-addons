-- The Suite, part of Suite.lua: the setup (/rts setup: what the tour holds for its Finish and the one reload; the tour
-- through the settings window is Suite/Guide.lua) and the login lines (S.AddLoginLine). Loads after Suite.lua;
-- modules add their rows at load time with S.AddSetupRow (defined in Suite.lua) and draw them on the Suite's page
-- with S.SetupRowFrame.

local _, ns = ...
local Core = ns.Core
local UI, Options = Core.UI, Core.Options
local S = ns.Suite
local IsOptional, IsOn = S.IsOptional, S.IsOn
local HostOf, PartsOf = S.HostOf, S.PartsOf -- (S.ModuleList's)

--- The modules in the setup's order

-- The optional modules in the one module order (Core.CompareModules: RT Bags, RT Tooltip, RT Mail, RT Mat Link),
-- each one's parts right under it (RT Group Picker under RT Bags)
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

-- ============================================================================
-- What the tour holds until its Finish (the setup rows, picked on the Suite's page: the TSM pick, another bag add-on
-- going off), done in one go with the one reload. Everything else on the tour saves as it changes.
-- ============================================================================

-- Whether a setup is still to do: a new install that hasn't answered the welcome yet (the login line points at
-- /rts setup)
---@return boolean
function S.SetupPending()
  return S.db ~= nil and S.db.global.setupDone == false
end

-- The setup is over (the welcome answered no, Skip tour, or the tour's end). The Sync footers look again: while the
-- setup was pending they offered no repair of RoboTools' groups, now they may.
function S.SetupOver()
  S.db.global.setupDone = true
  Core.Sync.FooterChanged()
end

-- A new draft: each row's value as it is now (S.AddSetupRow's fill). Nothing of it is done until the tour's Finish.
-- `touched` holds the rows picked in on the tour: the others follow what is set now (S.FreshenSetupDraft).
---@return table draft { rows = { [row key] = value }, touched = { rows } }
function S.FillSetupDraft()
  local draft = { rows = {}, touched = { rows = {} } }
  for _, row in ipairs(S.setupRows) do
    draft.rows[row.key] = Core.SafeCall(row.module, "filling in the setup", row.fill)
  end
  return draft
end

-- Every row not picked in on the tour, read again from what is set now (at the tour's Finish)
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

-- The open setup's draft (made the first time it's asked for; kept across the pages' redraws until the setup closes)
---@return table draft
function S.SetupDraft()
  S.setupDraft = S.setupDraft or S.FillSetupDraft()
  return S.setupDraft
end

-- A row's value picked in the setup
---@param draft table
---@param key string the row's key
function S.SetDraftRow(draft, key, value)
  draft.rows[key] = value
  if draft.touched then
    draft.touched.rows[key] = true
  end
end

S.setupRowFrames = {}

-- A setup row drawn on a settings page, for that page to show while the tour runs (RT Setup's TSM box in TSM Sync
-- and Backups): the row's build, its get() reading the draft and its set(value, quiet) picking one there, then
-- onChange() unless quiet. Drawn once, as the page is made; the row is then one the tour's Finish runs (a row with
-- something to show runs only once it is on a page: S.SetupPlan). Returns the frame, or nil (no such
-- row, or its build failed). S.setupRowFrames = the drawn rows ({ row, frame }).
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
    -- (read without making a draft: a row's widgets may ask as the page is built, with no setup open)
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

-- Whether a drawn row has something to show now (its row.shown; none = always: the TSM box folds away when TSM
-- isn't there or already holds RoboTools' settings). What it shows only: the setup's plan still decides.
---@param frame Frame from S.SetupRowFrame
---@return boolean
function S.SetupRowShown(frame)
  local row = frame and frame.setupRow
  if not row then
    return false
  end
  return row.shown == nil or Core.SafeCall(row.module, "checking its setup row", row.shown) and true or false
end

-- The tour closes (Finish, Skip tour, a rerun's window closed: Suite/Guide.lua): the draft gone (the next tour starts
-- from what is set then), the guide ended
function S.CloseSetup()
  S.setupDraft = nil
  S.StopGuide()
end

-- Whether the tour's Finish runs a row: one with something to show (a build) only once a page drew it
-- (S.SetupRowFrame), so nothing happens that the player couldn't see first; a row with nothing to show always
local function RowRuns(row)
  return row.build == nil or row.drawn == true
end

local MODULE_ON_LINE, MODULE_OFF_LINE = "Turn %s on.", "Turn %s off."

-- What the tour's Finish would do with this draft, worked out without writing anything: the rows with
-- something to do (RowRuns, their module on), whether a reload is needed (a row says so, or a module switched on
-- this page, or elsewhere, still waits for its reload: the boxes save at once, M.enabled is what runs), and what the
-- ask before that reload lists (a row's `line`, a line per module switch).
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

--- The setup's work: each row on its own, so one that fails leaves the others done. Returns what the rows said.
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

-- The tour's Finish: does what the setup's rows hold and reloads only when that, or a module switch, needs it, the
-- reload asked for first (UI.Reload: the click's work runs after it, so nothing redrawn on the way can block it);
-- beforeReload() runs in that click too (the tour forgets its place). Returns "reloading", "saved" (no reload
-- needed, and the rows' lines are said now), "nothing" (nothing to do) or "combat" (not in a fight: a reload and an
-- add-on switch from a click in combat are unproven). Ending the tour is the caller's.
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

-- (S.StartGuide is Suite/Guide.lua's, which loads after this file: looked up when the command runs)
S.AddCommand("setup", S, "take the setup tour", function() S.StartGuide() end)
S.AddCommand("runsetup", S, "set up RoboTools", function()
  S.StartGuide()
end, true)

-- ============================================================================
-- Login lines: what the modules say in chat at login, together, a few seconds in (TSM's own lines come first).
-- Nothing of ours pops up on its own: a problem found at login is one of these lines. Two logins are quiet: while
-- the setup is pending ("Type /rts setup ..." is said; the pages show the rest) and right after the tour's reload
-- (what its Finish did, then the tour's closing lines). On those, a line added with skipWhenQuiet isn't asked for:
--   a repeat, said at every login until the player acts (another bag add-on, App Helper missing): it comes at the
--     next login anyway;
--   a line the setup's own line covers (this character moved to the profile the tour's Apply made).
-- Every other line is news, said once (what an Apply did, what a reload cancelled): asked and said at every login,
-- the quiet ones too, so it's never said a login late about the wrong reload.
-- Not through here: the core's own lines (a second copy, settings from a newer version: no Suite to ask), the
-- Do Not Sell upgrade's lines (said by the sync check that does it, login or not), a profile switch that failed
-- (said at once), and the dev lines (debug on, a dev build's start, the measure tool).
-- ============================================================================

-- seconds after login before our lines: TSM loads its groups and says its own first; before the login sync check
-- (S.LOGIN_DELAY + 2), so what TSM picked up is said before anything compares with it
S.LOGIN_LINES_DELAY = 4
-- (each line goes out under the Suite's name, so it never names the Suite again)
local SETUP_LINE = "Type /rts setup to take the setup tour."

S.loginLines = {}

-- A module's line at login: say() returns a line, a list of lines or nil, and is asked at the time the lines are
-- said (call this from M:OnEnable, so a module that's off says nothing). context = what it does, for the error
-- log. skipWhenQuiet = true: not asked on the two quiet logins (a repeat, or a line the setup's own line covers);
-- left out, it's news (said once, on any login).
---@param M table the module
---@param context string
---@param say function
---@param skipWhenQuiet boolean|nil
function S.AddLoginLine(M, context, say, skipWhenQuiet)
  S.loginLines[#S.loginLines + 1] = { module = M, context = context, say = say, skipWhenQuiet = skipWhenQuiet == true }
end

-- What the tour's Finish did, in one line after its reload: whatever the rows said (what the Apply did, or why it
-- couldn't, or that TSM was left as it is); nil when they said nothing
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

-- The modules' lines, in the order they were added, each asked on its own (one that breaks stops nothing else);
-- quiet = the skipWhenQuiet ones aren't asked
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

-- At login (after every module's OnEnable): the setup's line after its reload (read and cleared now, so it's said
-- once) and the tour's closing lines (S.SayTourEnd, Suite/Guide.lua: that reload was the tour's Finish), else the
-- pending setup's line, then the modules' lines (on those two logins, only their news)
function S.StartLoginLines()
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

-- After one of our reloads that ran while the settings showed a page (UI.Reload): that page opens again (once). With
-- a tour in the middle (a module's Reset on the way), the window opens on the step it carries on at instead.
function S.ReopenPage()
  local page = S.reopenPage and Options.PageNamed(S.reopenPage)
  S.reopenPage = nil
  if not page then
    return
  end

  if S.db.global.tour and S.BeginGuide() then
    page = S.GuidePage() or page
  end

  -- (no click of the player's opens it: a pending setup's welcome popup stays down, Guide.lua's starter)
  S.reopening = true
  Core.SafeCall(S, "opening the settings page again", page.Open, page)
  S.reopening = nil
end

-- Our reloads remember the settings page that was up (not the player's own /reload, which isn't ours; nor the
-- tour's Finish, S.guideReloading: the tour is over, so the game comes back with no window and chat says the rest)
UI.OnReload(function()
  if not S.db then
    return
  end
  S.db.global.reopenPage = not S.guideReloading and Options.ShownPageName() or nil
end)
