-- The Suite, part of Suite.lua: the first-run setup (the steps a new install goes through, /rts setup, the
-- first-login welcome). Loads right after Suite.lua; modules add their steps at load time with
-- S.AddSetupGateStep (defined in Suite.lua).

local _, ns = ...
local Core = ns.Core
local UI, Options = Core.UI, Core.Options
local S = ns.Suite
local IsOptional, IsOn, OpenOptions = S.IsOptional, S.IsOn, S.OpenOptions

local TITLE = Core.Config.TITLE

-- ============================================================================
-- First-run setup: which step is up (Options shows it on every settings page until the setup is over)
-- ============================================================================

local TOUR_ORDER = 1000 -- the tour comes after every module's step

-- Step 1 (Robot, UAT 1t): which parts of the Suite to turn on. One checkbox per optional module, all on to start;
-- Next goes on to the Preferred TSM Settings, then each module's own step (a module turned off here has none).
-- A change takes effect at the next reload (the Preferred step reloads; otherwise the Reload UI button shows).
S.AddSetupGateStep(S, {
  key = "modules", order = 0.5, yes = "Next", no = false,
  title = "Which parts do you want on?",
  isOpen = function() return true end,
  text = function()
    return "Each part of the Suite can be turned on or off. Everything starts on, and you can change any of " ..
      "it later on the " .. TITLE .. " page, under Modules."
  end,
  checks = function()
    local entries = {}
    for _, M in ipairs(Core.moduleOrder) do
      if IsOptional(M) then
        entries[#entries + 1] = { label = tostring(M.title), isOn = IsOn(M),
          set = function(on)
            -- (what it was when the setup first touched it: the end of the setup asks to reload if any part differs)
            S.setupWas = S.setupWas or {}
            if S.setupWas[M.name] == nil then S.setupWas[M.name] = IsOn(M) end
            S.SetOn(M, on)
            S.RefreshReloadNeeded()
          end }
      end
    end
    return entries
  end,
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
    -- button at the bottom of the page: UAT 1u)
    -- (asked fresh, not from the flag the pages last drew, and a frame later so the pages have redrawn first)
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

-- The step to show now ({ ... } for Options.SetGate), or nil once the setup is over
local function CurrentSetupStep()
  local saved = S.db and S.db.global
  if not saved or saved.setupDone ~= false then return nil end
  for _, step in ipairs(S.setupGateSteps) do
    local isOn = step.module == S or IsOn(step.module)
    if isOn and not saved.setupSkipped[step.key]
      and Core.SafeCall(step.module, "checking a setup step", step.isOpen, S.setupReplay == true) then
      return {
        title = step.title, text = step.text, yes = step.yes, no = step.no, module = step.module, checks = step.checks,
        page = step.page and Core.SafeCall(step.module, "finding a setup step's page", step.page) or nil,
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
-- again, like a first login (Robot, UAT 1x); Set up goes on to the steps.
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

-- Our reloads remember the settings page that was up (not the player's own /reload, which isn't ours)
UI.OnReload(function()
  if S.db then S.db.global.reopenPage = Options.ShownPageName() end
end)

-- Whether the first-run setup is behind the player (welcomed, and finished or ended): a module's own login
-- question waits until then, so it never lands on top of the welcome or the setup
---@return boolean
function S.IsSetupOver()
  local saved = S.db and S.db.global
  return saved ~= nil and saved.welcomed == true and saved.setupDone ~= false
end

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
