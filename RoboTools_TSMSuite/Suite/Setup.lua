-- The Suite, part of Suite.lua: the first-run setup (the steps a new install goes through, /rts setup, the
-- first-login welcome). Loads after Suite.lua; modules add their steps at load time with S.AddSetupGateStep
-- (defined in Suite.lua).

local _, ns = ...
local Core = ns.Core
local UI, Options = Core.UI, Core.Options
local S = ns.Suite
local IsOptional, IsOn, OpenOptions = S.IsOptional, S.IsOn, S.OpenOptions
local HostOf, PartsOf = S.HostOf, S.PartsOf

local TITLE = Core.Config.TITLE

-- ============================================================================
-- First-run setup: which step is up (Options shows it on every settings page until the setup is over)
-- ============================================================================

local TOUR_ORDER = 1000 -- the tour comes after every module's step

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

-- A setup step's module checkboxes (Options.SetGate's checks): every optional module, or only the ones that have parts
-- and their parts (withPartsOnly: RT Bags and RT Group Picker, the bag choice on the Preferred step). A part sits
-- right under its module, in the same column (no indent), and can't be ticked while that one is off.
---@param withPartsOnly boolean|nil
---@return table[]
function S.ModuleChecks(withPartsOnly)
  local entries = {}
  for _, M in ipairs(S.ModuleList()) do
    local host = HostOf(M)
    if not withPartsOnly or host or #PartsOf(M) > 0 then
      entries[#entries + 1] = { label = tostring(M.title), isOn = IsOn(M),
        enabled = host == nil or IsOn(host),
        set = function(on)
          -- (what it was when the setup first touched it: the end of the setup asks to reload if any part differs)
          S.setupWas = S.setupWas or {}
          local touched = PartsOf(M)
          touched[#touched + 1] = M
          for _, changed in ipairs(touched) do
            if S.setupWas[changed.name] == nil then S.setupWas[changed.name] = IsOn(changed) end
          end
          S.SetOn(M, on)
          S.RefreshReloadNeeded()
        end }
    end
  end
  return entries
end

-- What the setup's one reload carries besides its own step's work (the setup reloads once, on the Preferred step,
-- whichever button). A module offers a part at load time: note = fn() -> a line for the step's text or nil,
-- apply = fn() -> whether it changed something that needs the reload (run inside the click, right before it: RT Bags
-- turns another bag add-on off).
S.setupReloadParts = {}
---@param M table the module
---@param part { note: fun(): string|nil, apply: fun(): boolean }
function S.AddSetupReloadPart(M, part)
  part.module = M
  S.setupReloadParts[#S.setupReloadParts + 1] = part
end

-- The parts' lines, one under the other ("" when none has one): the Preferred step's heading over its bag choice
-- ("Baganator is on..." sits right over the RT Bags and RT Group Picker boxes)
---@return string
function S.SetupReloadNotes()
  local lines = {}
  for _, part in ipairs(S.setupReloadParts) do
    local line = (part.module == S or IsOn(part.module))
      and Core.SafeCall(part.module, "saying what the setup's reload does", part.note)
    if type(line) == "string" and line ~= "" then lines[#lines + 1] = line end
  end
  return table.concat(lines, "\n")
end

-- Runs every part (inside the click); returns whether the setup needs its reload, for them or for a module turned on
-- or off in it
---@return boolean
function S.ApplySetupReloadParts()
  local needed = false
  for _, part in ipairs(S.setupReloadParts) do
    if (part.module == S or IsOn(part.module))
        and Core.SafeCall(part.module, "doing the setup's reload work", part.apply) == true then
      needed = true
    end
  end
  return needed or S.NeedsReload()
end

-- ============================================================================
-- The setup panel: a draft of every pick, and one Set up click that does what changed, the reload last
-- ============================================================================

-- Whether a setup is still to do: a new install that hasn't set up yet (the login line points at /rts setup)
---@return boolean
function S.SetupPending()
  return S.db ~= nil and S.db.global.setupDone == false
end

-- A new draft: every optional module as it is set now, and each row's value as it is now (S.AddSetupRow's fill).
-- Nothing is saved until Set up.
---@return table draft { modules = { [module name] = on }, rows = { [row key] = value } }
function S.FillSetupDraft()
  local draft = { modules = {}, rows = {} }
  for _, M in ipairs(S.ModuleList()) do draft.modules[M.name] = IsOn(M) end
  for _, row in ipairs(S.setupRows) do
    draft.rows[row.key] = Core.SafeCall(row.module, "filling in the setup", row.fill)
  end
  return draft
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
  draft.modules[M.name] = on and true or false
  for _, part in ipairs(PartsOf(M)) do draft.modules[part.name] = on and true or false end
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
    return "nothing"
  end
  if not plan.reload then
    for _, line in ipairs(DoSetup(draft, plan)) do S:Print(line) end
    return "saved"
  end
  S.firstSetupReload = first -- (the reload's listener below then saves no page to open again)
  UI.Reload(nil, function()
    S.db.global.setupRan = { first = first, lines = DoSetup(draft, plan) }
  end)
  S.firstSetupReload = nil
  return "reloading"
end

-- Not now: the setup is no longer pending, and nothing changes
function S.SkipSetup()
  S.db.global.setupDone = true
end

-- Step 1: which parts of the Suite to turn on. One checkbox per optional module, all on to start (a module's parts
-- right under it: RT Group Picker under RT Bags, off with it); Next goes on to the Preferred TSM Settings, then each
-- module's own step (a module turned off here has none). A change takes effect at the setup's one reload (the
-- Preferred step's, either button; otherwise the Reload UI button shows).
S.AddSetupGateStep(S, {
  key = "modules", order = 0.5, yes = "Next", no = false,
  title = "Which parts do you want on?",
  isOpen = function() return true end,
  text = function()
    return "Each part of the Suite can be turned on or off. Everything starts on, and you can change any of " ..
      "it later on the " .. TITLE .. " page, under Modules."
  end,
  checks = function() return S.ModuleChecks() end,
  onYes = function() S.db.global.setupSkipped.modules = true end,
})

-- The tour: one line per module that's on (its own description), where its page is, and Got it
S.AddSetupGateStep(S, {
  key = "tour", order = TOUR_ORDER, yes = "Got it", no = false,
  title = "You're set!",
  isOpen = function() return true end,
  text = function()
    local lines = { "Your settings are in place. Each part of the Suite has its own page in this list, under " ..
      TITLE .. ":", "" }
    for _, M in ipairs(Core.moduleOrder) do
      if IsOptional(M) and IsOn(M) then
        -- (its description's first line: what it does, not what turning it off does)
        local whatItDoes = tostring(M.spec.description or ""):match("^[^\n]*")
        lines[#lines + 1] = ("%s%s|r: %s"):format(Options.Code("key"), M.title, whatItDoes)
      end
    end
    lines[#lines + 1] = ""
    lines[#lines + 1] = "This page: your TSM setup, its backups, and each part on or off."
    lines[#lines + 1] = "Every command: /rts" --(its own line, so the command never wraps in two)
    return table.concat(lines, "\n")
  end,
  onYes = function()
    S.db.global.setupDone = true
    -- (a part was turned on or off in the setup: the usual centered, dimmed "Reload UI now?", not just the small
    -- button at the bottom of the page. Asked fresh, not from the flag the pages last drew, and a frame later so
    -- the pages have redrawn first)
    local function AskToReload()
      S.RefreshReloadNeeded()
      local changedInSetup = false
      for _, M in ipairs(Core.moduleOrder) do
        if IsOptional(M) and S.setupWas and S.setupWas[M.name] ~= nil and S.setupWas[M.name] ~= IsOn(M) then
          changedInSetup = true
        end
      end
      S.setupWas = nil
      if Core.IsDebugOn() then
        S:Print(("Setup is ending: a part was changed in it = %s, the reload flag = %s."):format(
          tostring(changedInSetup), tostring(Options.reloadNeeded)))
      end
      if changedInSetup or Options.reloadNeeded then
        Options.SetReloadNeeded(true) -- (the button at the bottom of every page shows too)
        UI.ShowConfirm("ROBOTOOLS_RELOAD_UI")
      end
    end
    if C_Timer and C_Timer.After then C_Timer.After(0, Core.Guard(S, "asking to reload after the setup", AskToReload))
    else AskToReload() end
  end,
})

-- /rts setup on a setup that's already finished asks first, so a stray command doesn't walk anyone through it
-- again: Run it again goes on to the steps, Cancel leaves the setup done. A setup still going just shows its step.
S.AddSetupGateStep(S, {
  key = "rerun", order = 0, endsSetup = true,
  title = "Run the setup again?",
  yes = "Run it again", no = "Cancel",
  isOpen = function() return S.askToRerun == true end,
  text = function()
    local text = "You've been through the setup already. Running it again asks the same questions: which parts " ..
      "to turn on, the Preferred TSM Settings (if there's anything left to apply), then the steps from each part " ..
      "of the Suite."
    for _, reset in ipairs(S.setupResets) do text = text .. "\n\n" .. reset.text end
    return text .. "\n\nNothing else changes until you answer them."
  end,
  onYes = function()
    S.askToRerun = nil
    -- (clearing happens now, on the answer, not when the command is typed)
    for _, reset in ipairs(S.setupResets) do Core.SafeCall(reset.module, "clearing for the setup", reset.fn) end
  end,
})

-- Whether a step is still to be asked: its module is on, it wasn't skipped, and it says it's open
local function IsAsked(step, saved)
  local isOn = step.module == S or IsOn(step.module)
  return isOn and not saved.setupSkipped[step.key]
    and Core.SafeCall(step.module, "checking a setup step", step.isOpen, S.setupReplay == true) and true or false
end

-- Whether the setup will still ask the step with this key (a module's step that stands in for another one when that
-- one isn't asked: RT Bags' own bag add-on question, when the Preferred step won't carry it)
---@param key string
---@return boolean
function S.WillAskSetupStep(key)
  local saved = S.db and S.db.global
  if not saved or saved.setupDone ~= false then return false end
  for _, step in ipairs(S.setupGateSteps) do
    if step.key == key then return IsAsked(step, saved) end
  end
  return false
end

-- The page a step belongs to, which the settings window shows while it's up (Options.ShowSetupHome): its own home, else
-- the page it sends you to, else its module's page, else the Suite's (the Suite's own steps, and RT Setup's, whose
-- settings are on the Suite's page)
local function HomeOf(step, page)
  local home = step.home and Core.SafeCall(step.module, "finding a setup step's page", step.home) or page
  if not home and step.module ~= S then home = step.module.optionsPage end
  for _, listed in ipairs(Options.windowPages) do
    if listed == home then return home end
  end
  return S.page
end

-- The step to show now, in the shape Options.SetGate takes, or nil once the setup is over
local function CurrentSetupStep()
  local saved = S.db and S.db.global
  if not saved or saved.setupDone ~= false then return nil end
  for _, step in ipairs(S.setupGateSteps) do
    if IsAsked(step, saved) then
      local page = step.page and Core.SafeCall(step.module, "finding a setup step's page", step.page) or nil
      return {
        title = step.title, text = step.text, yes = step.yes, no = step.no, module = step.module, checks = step.checks,
        checksTitle = step.checksTitle, footer = step.footer,
        page = page,
        home = HomeOf(step, page),
        onYes = function()
          -- (a Yes that reloads: the settings open again after it, on the next step)
          if step.reloads then saved.setupReopen = true end
          step.onYes()
        end,
        onNo = function()
          if step.endsSetup then saved.setupDone = true else saved.setupSkipped[step.key] = true end
          if step.onNo then step.onNo() end
        end,
      }
    end
  end
end
Options.SetGate(CurrentSetupStep)

-- /rts setup (the old "runsetup" still works): go through the setup again; anyone can, it's how a player gets
-- back to it. Until the next reload, steps are asked with replay = true (step 1 shows even when it was applied,
-- as long as there is something left to apply). A finished setup asks first (the "rerun" step above).
-- A setup that isn't finished (a new install that never answered, or one left half way) starts at the Welcome page
-- again, like a first login; Set up goes on to the steps.
local function RunSetupAgain()
  local saved = S.db.global
  S.askToRerun = saved.setupDone == true
  saved.setupDone, saved.setupSkipped, S.setupReplay = false, {}, true
  if S.askToRerun then
    OpenOptions()
  else
    UI.ShowConfirm("ROBOTOOLS_WELCOME")
  end
end
S.AddCommand("setup", S, "run the first-run setup again (its first step can re-apply the Preferred settings, " ..
  "backup first)", RunSetupAgain)
S.AddCommand("runsetup", S, "run the first-run setup again", RunSetupAgain, true)

-- At load: anyone who had the Suite before (already welcomed) never gets the setup; a new install has it to do
function S.MarkSetup()
  local saved = S.db.global
  if saved.setupDone == nil then saved.setupDone = saved.welcomed and true or false end
end

-- A new install's first login: one popup offering to set things up. It comes back at every login (a /reload from
-- /rts dev on, a crash) until it's answered, Set up or Later, and then never at login again. Set up opens our own
-- settings window. Waits for the login screen to settle (WELCOME_DELAY) and for combat to end (no popup in the
-- middle of a fight).
UI.Confirm("ROBOTOOLS_WELCOME", "Welcome to " .. TITLE .. "!\n\nSet it up now? It takes a minute: a few " ..
  "quick questions, then you're done.", function()
    S.db.global.welcomed = true
    OpenOptions()
  end,
  { accept = "Set up", cancel = "Later", module = S, context = "opening the setup", atTop = true, dim = false,
    onCancel = function() S.db.global.welcomed = true end })

-- After a setup step's reload: the settings window opens again, on the next step (once; it's ours, so even
-- in combat)
function S.ResumeSetup()
  if not S.db.global.setupReopen then return end
  S.db.global.setupReopen = nil
  if S.db.global.setupDone == false then OpenOptions() end
end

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
