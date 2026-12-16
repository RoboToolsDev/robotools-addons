-- The Suite, part of Suite.lua: the setup (/rts setup: the welcome page, its draft and its one Set up click) and the
-- login lines (S.AddLoginLine). Loads after Suite.lua; modules add their rows at load time with S.AddSetupRow
-- (defined in Suite.lua). The welcome page itself is drawn by Suite/SetupPanel.lua.

local _, ns = ...
local Core = ns.Core
local UI, Options = Core.UI, Core.Options
local S = ns.Suite
local IsOptional, IsOn, OpenOptions = S.IsOptional, S.IsOn, S.OpenOptions
local HostOf, PartsOf = S.HostOf, S.PartsOf

-- ============================================================================
-- The modules in the setup's order
-- ============================================================================

-- The optional modules in the one module order (Core.CompareModules: RT Bags, RT Tooltip, RT Mail, RT Mat Link),
-- each one's parts right under it (RT Group Picker under RT Bags)
---@return table[] modules
function S.ModuleList()
  local hosts = {}
  for _, M in ipairs(Core.moduleOrder) do
    if IsOptional(M) and not HostOf(M) then hosts[#hosts + 1] = M end
  end
  table.sort(hosts, function(first, second) return Core.CompareModules(first, second) end)
  local list = {}
  for _, M in ipairs(hosts) do
    list[#list + 1] = M
    for _, part in ipairs(PartsOf(M)) do list[#list + 1] = part end
  end
  return list
end

-- ============================================================================
-- The setup (its welcome page is the panel): a draft of every pick, and one Set up click that does what changed, the
-- reload last
-- ============================================================================

-- Whether a setup is still to do: a new install that hasn't set up yet (the login line points at /rts setup)
---@return boolean
function S.SetupPending()
  return S.db ~= nil and S.db.global.setupDone == false
end

-- Whether the setup is open: a pending setup, or a rerun opened with /rts setup this session, until Set up, Cancel
-- or (a rerun only) the settings window closing. While it is, the settings window shows only the welcome page, so
-- /rts <module> and /rts opt come back to it.
---@return boolean
function S.SetupOpen()
  return S.SetupPending() or S.setupRerunOpen == true
end

-- A new draft: every optional module as it is set now, and each row's value as it is now (S.AddSetupRow's fill).
-- Nothing is saved until Set up. `touched` holds the picks changed on the panel: the others follow what is set now
-- (S.FreshenSetupDraft), so a module switched on its own page while the panel is open isn't switched back.
---@return table draft { modules = { [module name] = on }, rows = { [row key] = value }, touched = { modules, rows } }
function S.FillSetupDraft()
  local draft = { modules = {}, rows = {}, touched = { modules = {}, rows = {} } }
  for _, M in ipairs(S.ModuleList()) do draft.modules[M.name] = IsOn(M) end
  for _, row in ipairs(S.setupRows) do
    draft.rows[row.key] = Core.SafeCall(row.module, "filling in the setup", row.fill)
  end
  return draft
end

-- Every pick not changed on the panel, read again from what is set now (the panel does this each time it loads)
---@param draft table
function S.FreshenSetupDraft(draft)
  local touched = draft.touched or { modules = {}, rows = {} }
  draft.touched = touched
  for _, M in ipairs(S.ModuleList()) do
    if not touched.modules[M.name] then draft.modules[M.name] = IsOn(M) end
  end
  for _, row in ipairs(S.setupRows) do
    if not touched.rows[row.key] then
      draft.rows[row.key] = Core.SafeCall(row.module, "filling in the setup", row.fill)
    end
  end
end

-- The open panel's draft (made the first time it's asked for; kept across the page's redraws until the panel closes)
---@return table draft
function S.SetupDraft()
  S.setupDraft = S.setupDraft or S.FillSetupDraft()
  return S.setupDraft
end

-- A row's value picked on the panel
---@param draft table
---@param key string the row's key
function S.SetDraftRow(draft, key, value)
  draft.rows[key] = value
  if draft.touched then draft.touched.rows[key] = true end
end

-- The panel closes: no rerun open, the draft gone (the next /rts setup starts from what is set then), the guided
-- setup ended with its row draft (Suite/Guide.lua)
function S.CloseSetup()
  S.setupRerunOpen, S.setupDraft = nil, nil
  S.StopGuide()
end

-- A rerun closed with Esc or the window's X is cancelled, like Cancel (a new player's pending setup stays open)
Options.OnWindowClosed(function()
  if S.setupRerunOpen and not S.SetupPending() then S.CloseSetup() end
end)

-- /rts setup (the old "runsetup" still works): the welcome page, every pick as it is now, so a rerun clears nothing.
-- A finished setup stays finished until Set up; Cancel just closes it. A new player's setup still open keeps its
-- draft (picks made on the page, then the window closed: typing /rts setup again doesn't drop them).
function S.OpenSetup()
  if S.SetupPending() then
    S.setupDraft = S.setupDraft or S.FillSetupDraft()
  else
    S.setupRerunOpen = true
    S.setupDraft = S.FillSetupDraft()
  end
  OpenOptions()
  -- (the welcome page may be up already: opening it again doesn't redraw it)
  if S.welcomePage then S.welcomePage:Reload() end
end

-- Whether a module is on in the draft: off while its host is; the Suite and always-on modules always
function S.DraftIsOn(draft, M)
  if M == S or not IsOptional(M) then return true end
  local host = HostOf(M)
  if host and not S.DraftIsOn(draft, host) then return false end
  return draft.modules[M.name] ~= false
end

-- A module ticked or unticked in the draft, its parts with it (like S.SetOn: each part can be unticked after)
function S.SetDraftModule(draft, M, on)
  local changed = PartsOf(M)
  changed[#changed + 1] = M
  for _, module in ipairs(changed) do
    draft.modules[module.name] = on and true or false
    if draft.touched then draft.touched.modules[module.name] = true end
  end
end

-- What Set up would do with this draft, worked out without writing anything: the modules to switch (hosts before
-- their parts), the rows with something to do, whether a reload is needed (a module that runs this session and
-- shouldn't, or the other way round: one switched by this draft, or one switched elsewhere that still waits for its
-- reload, so Set up never says "nothing to change" with a reload still owed; or a row says so), and how many
-- settings the guided setup's pages hold in the core's row draft (Options.DraftChanges)
---@return table plan { modules = { module, ... }, rows = { row, ... }, drafted = number, reload = boolean,
---  empty = boolean }
function S.SetupPlan(draft)
  local plan = { modules = {}, rows = {}, drafted = Options.DraftChanges(), reload = false }
  for _, M in ipairs(S.ModuleList()) do
    local on = S.DraftIsOn(draft, M)
    if on ~= IsOn(M) then plan.modules[#plan.modules + 1] = M end
    if on ~= (M.enabled == true) then plan.reload = true end
  end
  for _, row in ipairs(S.setupRows) do
    if S.DraftIsOn(draft, row.module) then
      local todo = Core.SafeCall(row.module, "checking what the setup changes", row.plan, draft.rows[row.key])
      if type(todo) == "table" then
        plan.rows[#plan.rows + 1] = row
        if todo.reload then plan.reload = true end
      end
    end
  end
  plan.empty = #plan.modules == 0 and #plan.rows == 0 and plan.drafted == 0 and not plan.reload
  return plan
end

-- The click's work, in order: modules on or off (hosts first), then the settings drafted on the guided setup's pages,
-- then each row; each step on its own, so one that fails leaves the others done. Returns what the rows said.
local function DoSetup(draft, plan)
  local enabled, lines = S.db.global.enabled, {}
  for _, M in ipairs(plan.modules) do
    if S.DraftIsOn(draft, M) then enabled[M.name] = nil else enabled[M.name] = false end
  end
  Options.ReplayDraft()
  for _, row in ipairs(plan.rows) do
    local line = Core.SafeCall(row.module, "doing the setup", row.apply, draft.rows[row.key])
    if type(line) == "string" and line ~= "" then lines[#lines + 1] = line end
  end
  S.db.global.setupDone = true
  return lines
end

-- Set up: writes only what changed and reloads only when that needs it, the reload asked for first (UI.Reload: the
-- click's work runs after it, so a footer redrawn on the way can't block it). After the reload the settings open on
-- the Suite's page (the reload's listener below). Returns "reloading", "saved" (no reload
-- needed, and the rows' lines are said now), "nothing" (nothing changed: nothing written, the setup is done) or
-- "combat" (not in a fight: a reload and an add-on switch from a click in combat are unproven).
---@param draft table from S.FillSetupDraft
---@return string
function S.RunSetup(draft)
  if InCombatLockdown() then return "combat" end
  local first = S.SetupPending()
  local plan = S.SetupPlan(draft)
  if plan.empty then
    S.db.global.setupDone = true
    S.CloseSetup()
    return "nothing"
  end
  if not plan.reload then
    S:Print(S.SetupLine(first, DoSetup(draft, plan)))
    S.CloseSetup()
    return "saved"
  end
  UI.Reload(nil, function()
    S.db.global.setupRan = { first = first, lines = DoSetup(draft, plan) }
  end)
  return "reloading"
end

-- Cancel (was Not now): the setup is no longer pending, nothing changes, and the welcome page closes
function S.SkipSetup()
  S.db.global.setupDone = true
  S.CloseSetup()
end

S.AddCommand("setup", S, "run the quick setup", S.OpenSetup)
S.AddCommand("runsetup", S, "set up RoboTools", S.OpenSetup, true)

-- ============================================================================
-- Login lines: what the modules say in chat at login, together, a few seconds in (TSM's own lines come first).
-- Nothing of ours pops up on its own: a problem found at login is one of these lines. Two logins are quiet: while
-- the setup is pending ("Type /rts setup ..." is said; the panel shows the rest) and right after Set up's reload
-- (its one line, what the setup did). On those, a line added with skipWhenQuiet isn't asked for:
--   a repeat, said at every login until the player acts (another bag add-on, App Helper missing): it comes at the
--     next login anyway;
--   a line the setup's own line covers (this character moved to the profile Set up's Apply made).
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
local SETUP_LINE = "Type /rts setup to run the quick setup."
local SETUP_DONE_LINE = "Setup done."
local SETTINGS_LINE = "Every setting: /rts opt." -- (after a first setup: where the rest is)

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
  S.loginLines[#S.loginLines + 1] = { module = M, context = context, say = say,
    skipWhenQuiet = skipWhenQuiet == true }
end

-- What Set up did, in one line: "Setup done.", whatever the rows said (what the Apply did, or why it couldn't, or
-- that TSM was left as it is), and after a first setup where the rest of the settings are
---@param first boolean a new player's first setup
---@param lines table|nil what the rows said
---@return string
function S.SetupLine(first, lines)
  local parts = { SETUP_DONE_LINE }
  for _, line in ipairs(type(lines) == "table" and lines or {}) do
    if type(line) == "string" and line ~= "" then parts[#parts + 1] = line end
  end
  if first then parts[#parts + 1] = SETTINGS_LINE end
  return table.concat(parts, " ")
end

-- The modules' lines, in the order they were added, each asked on its own (one that breaks stops nothing else);
-- quiet = the skipWhenQuiet ones aren't asked
local function SayModuleLines(quiet)
  for _, entry in ipairs(S.loginLines) do
    if not (quiet and entry.skipWhenQuiet) then
      local said = Core.SafeCall(entry.module, entry.context, entry.say)
      if type(said) == "string" then said = { said } end
      for _, line in ipairs(type(said) == "table" and said or {}) do
        if type(line) == "string" and line ~= "" then entry.module:Print(line) end
      end
    end
  end
end

-- At login (after every module's OnEnable): the setup's line after its reload (read and cleared now, so it's said
-- once), else the pending setup's line, then the modules' lines (on those two logins, only their news)
function S.StartLoginLines()
  local ran = S.db.global.setupRan
  S.db.global.setupRan = nil
  C_Timer.After(S.LOGIN_LINES_DELAY, Core.Guard(S, "saying what RoboTools found at login", function()
    local quiet = true
    if type(ran) == "table" then
      S:Print(S.SetupLine(ran.first == true, ran.lines))
    elseif S.SetupPending() then
      S:Print(SETUP_LINE)
    else
      quiet = false
    end
    SayModuleLines(quiet)
  end))
end

-- After one of our reloads that ran while the settings showed a page (UI.Reload): that page opens again (once)
function S.ReopenPage()
  local page = S.reopenPage and Options.PageNamed(S.reopenPage)
  S.reopenPage = nil
  if page then page:Open() end
end

-- Our reloads remember the settings page that was up (not the player's own /reload, which isn't ours). The welcome
-- page, and a guided setup's step, reopen as the Suite's page: after Set up's reload the full settings window opens
-- as normal, a first setup's too.
UI.OnReload(function()
  if not S.db then return end
  local shown = Options.ShownPageName()
  local setupShown = S.welcomePage and shown == S.welcomePage.outer.name
  if shown and (setupShown or S.guideReloading) then shown = S.page and S.page.outer.name end
  S.guideReloading = nil
  S.db.global.reopenPage = shown
end)

