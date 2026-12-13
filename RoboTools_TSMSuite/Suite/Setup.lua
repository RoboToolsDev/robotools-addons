-- The Suite, part of Suite.lua: the setup (/rts setup: one panel on the Suite's page, its draft and its one Set up
-- click; the first-login welcome). Loads after Suite.lua; modules add their rows at load time with S.AddSetupRow
-- (defined in Suite.lua). The panel itself is drawn by Suite/SetupPanel.lua.

local _, ns = ...
local Core = ns.Core
local UI, Options = Core.UI, Core.Options
local S = ns.Suite
local IsOptional, IsOn, OpenOptions = S.IsOptional, S.IsOn, S.OpenOptions
local HostOf, PartsOf = S.HostOf, S.PartsOf

local TITLE = Core.Config.TITLE

-- ============================================================================
-- The modules in the setup's order
-- ============================================================================

-- The optional modules in list order, each one's parts right under it (RT Group Picker under RT Bags)
---@return table[] modules
function S.ModuleList()
  local list = {}
  for _, M in ipairs(Core.moduleOrder) do
    if IsOptional(M) and not HostOf(M) then
      list[#list + 1] = M
      for _, part in ipairs(PartsOf(M)) do list[#list + 1] = part end
    end
  end
  return list
end

-- ============================================================================
-- The setup panel: a draft of every pick, and one Set up click that does what changed, the reload last
-- ============================================================================

-- Whether a setup is still to do: a new install that hasn't set up yet (the login line points at /rts setup)
---@return boolean
function S.SetupPending()
  return S.db ~= nil and S.db.global.setupDone == false
end

-- Whether the setup panel is open: a pending setup, or a rerun opened with /rts setup this session, until Set up, Not
-- now or (a rerun only) the settings window closing. While it is, /rts <module> and /rts opt open the Suite's page with
-- the panel.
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

-- The panel closes: no rerun open, the draft gone (the next /rts setup starts from what is set then)
function S.CloseSetup()
  S.setupRerunOpen, S.setupDraft = nil, nil
end

-- A rerun closed with Esc or the window's X is cancelled, like Not now (a new player's pending setup stays open)
Options.OnWindowClosed(function()
  if S.setupRerunOpen and not S.SetupPending() then S.CloseSetup() end
end)

-- /rts setup (the old "runsetup" still works): the panel on the Suite's page, every pick as it is now, so a rerun
-- clears nothing. A finished setup stays finished until Set up; Not now just closes it.
function S.OpenSetup()
  if not S.SetupPending() then S.setupRerunOpen = true end
  S.setupDraft = S.FillSetupDraft()
  OpenOptions()
  if S.page then S.page:Reload() end -- (the Suite page may be up already: opening it again doesn't redraw it)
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
-- their parts), the rows with something to do, whether a reload is needed (a module switched, or a row says so)
---@return table plan { modules = { module, ... }, rows = { row, ... }, reload = boolean, empty = boolean }
function S.SetupPlan(draft)
  local plan = { modules = {}, rows = {}, reload = false }
  for _, M in ipairs(S.ModuleList()) do
    if S.DraftIsOn(draft, M) ~= IsOn(M) then plan.modules[#plan.modules + 1] = M end
  end
  if #plan.modules > 0 then plan.reload = true end
  for _, row in ipairs(S.setupRows) do
    if S.DraftIsOn(draft, row.module) then
      local todo = Core.SafeCall(row.module, "checking what the setup changes", row.plan, draft.rows[row.key])
      if type(todo) == "table" then
        plan.rows[#plan.rows + 1] = row
        if todo.reload then plan.reload = true end
      end
    end
  end
  plan.empty = #plan.modules == 0 and #plan.rows == 0
  return plan
end

-- The click's work, in order: modules on or off (hosts first), then each row; each step on its own, so one that
-- fails leaves the others done. Returns what the rows said.
local function DoSetup(draft, plan)
  local enabled, lines = S.db.global.enabled, {}
  for _, M in ipairs(plan.modules) do
    if S.DraftIsOn(draft, M) then enabled[M.name] = nil else enabled[M.name] = false end
  end
  for _, row in ipairs(plan.rows) do
    local line = Core.SafeCall(row.module, "doing the setup", row.apply, draft.rows[row.key])
    if type(line) == "string" and line ~= "" then lines[#lines + 1] = line end
  end
  S.db.global.setupDone = true
  return lines
end

-- Set up: writes only what changed and reloads only when that needs it, the reload asked for first (UI.Reload: the
-- click's work runs after it, so a footer redrawn on the way can't block it). A first setup lands in the game with
-- the settings shut; a rerun opens them again on the page they were on. Returns "reloading", "saved" (no reload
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
    for _, line in ipairs(DoSetup(draft, plan)) do S:Print(line) end
    S.CloseSetup()
    return "saved"
  end
  S.firstSetupReload = first -- (the reload's listener below then saves no page to open again)
  UI.Reload(nil, function()
    S.db.global.setupRan = { first = first, lines = DoSetup(draft, plan) }
  end)
  S.firstSetupReload = nil
  return "reloading"
end

-- Not now: the setup is no longer pending, nothing changes, and the panel closes
function S.SkipSetup()
  S.db.global.setupDone = true
  S.CloseSetup()
end

S.AddCommand("setup", S, "set up RoboTools: every module and choice on one panel, one click", S.OpenSetup)
S.AddCommand("runsetup", S, "set up RoboTools", S.OpenSetup, true)

-- At load: anyone who had the Suite before (already welcomed) never gets the setup; a new install has it to do
function S.MarkSetup()
  local saved = S.db.global
  if saved.setupDone == nil then saved.setupDone = saved.welcomed and true or false end
end

-- A new install's first login: one popup offering to set things up. It comes back at every login (a /reload from
-- /rts dev on, a crash) until it's answered, Set up or Later, and then never at login again. Set up opens our own
-- settings window. Waits for the login screen to settle (WELCOME_DELAY) and for combat to end (no popup in the
-- middle of a fight).
UI.Confirm("ROBOTOOLS_WELCOME", "Welcome to " .. TITLE .. "!\n\nSet it up now? Everything is picked for you: " ..
  "one click.", function()
    S.db.global.welcomed = true
    OpenOptions()
  end,
  { accept = "Set up", cancel = "Later", module = S, context = "opening the setup", atTop = true, dim = false,
    onCancel = function() S.db.global.welcomed = true end })

-- After one of our reloads that ran while the settings showed a page (UI.Reload): that page opens again (once)
function S.ReopenPage()
  local page = S.reopenPage and Options.PageNamed(S.reopenPage)
  S.reopenPage = nil
  if page then page:Open() end
end

-- Our reloads remember the settings page that was up (not the player's own /reload, which isn't ours), except a
-- new player's first Set up, which lands in the game with the settings shut
UI.OnReload(function()
  if S.db and not S.firstSetupReload then S.db.global.reopenPage = Options.ShownPageName() end
end)

-- The settings window is open, whichever way it got there (/rts opt, the minimap button, the welcome's Set up): the
-- welcome has done its job (it's only the door in), so it's answered and never comes back at login or after a reload
function S.WelcomeAnswered()
  local saved = S.db and S.db.global
  if not saved or saved.welcomed then return end
  saved.welcomed = true
  UI.HideConfirm("ROBOTOOLS_WELCOME")
end
Options.OnWindowOpened(S.WelcomeAnswered)

function S.Welcome()
  if S.db.global.welcomed then return end
  if InCombatLockdown() then
    S:RegisterEvent("PLAYER_REGEN_ENABLED", S.Welcome, "welcoming a new player after combat")
    return
  end
  S:UnregisterEvent("PLAYER_REGEN_ENABLED")
  UI.ShowConfirm("ROBOTOOLS_WELCOME") -- ("welcomed" is saved when it's answered, not when it shows)
end
