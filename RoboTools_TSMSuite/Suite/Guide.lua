-- The Suite, part of Suite/Setup.lua: the tour. A new player's /rts setup (or their first click on any way into the
-- settings) opens the settings window with a welcome popup over it; Yes walks that window (a finished setup's
-- /rts setup starts the walk at once):
-- the Suite's page first, then each module with a step, in the module order (Core.CompareModules). On a step, the
-- sections it names light one at a time, in its page's order, with a guide bubble beside the lit one (the window and
-- the page draw it: Core/OptionsWindow.lua and Core/Options/Guided.lua; this file only says where the tour stands).
-- Every setting on the way saves as it changes. The Suite's step ends in the one reload (Suite/Setup.lua's
-- S.RunSetup: the TSM pick, another bag add-on off, modules switched), asked for first; the tour's place is saved,
-- so it carries on after it.
-- Loads after Suite/Setup.lua; modules add their steps at load time with S.AddSetupStep.

local _, ns = ...
local Core = ns.Core
local UI, Options = Core.UI, Core.Options
local S = ns.Suite

-- ============================================================================
-- The steps
-- ============================================================================

-- A module's step in the tour: sections = the headers of its own page's sections or groups it lights, in the page's
-- order ({ "Look and Feel", "Item Groups" }); texts = { [header] = the bubble's line for that section, or a function
-- that returns it when what the section asks changes (the Suite's TSM section with nothing left to pick) }. A module
-- that adds none has no step: its page is dimmed, like a page of the Suite's with none (Levers, Profiles, Debug).
-- One step per module.
S.setupSteps = {}
---@param M table the module (the Suite for its own page)
---@param sections string[]
---@param texts table<string, string|fun(): string>|nil
function S.AddSetupStep(M, sections, texts)
  S.setupSteps[#S.setupSteps + 1] = { module = M, sections = sections, texts = texts or {} }
end

-- The page a module's step lights: the Suite's own, or the module's settings page (nil before the pages are made)
local function StepPage(M)
  if M == S then return S.page end
  return M.optionsPage
end

-- The modules in the tour's order: the Suite, then the optional ones in the module order (S.ModuleList)
local function SetupOrder()
  local order = { S }
  for _, M in ipairs(S.ModuleList()) do order[#order + 1] = M end
  return order
end

-- A step's sections its page shows now (Options.HasGuideUnit), in its order
local function ShownSections(step)
  local page, shown = StepPage(step.module), {}
  for _, section in ipairs(step.sections) do
    if page and Options.HasGuideUnit(page, section) then shown[#shown + 1] = section end
  end
  return shown
end

-- The flow: the steps of the modules that run this session and are on, in the tour's order, each with only the
-- sections its page shows. A module just ticked doesn't run until the reload, so its step comes after it. Worked out
-- again each time: unticking a module takes its step out.
---@return table[] steps { module, sections, named = every section the step names, texts }
function S.SetupFlow()
  local stepOf = {}
  for _, step in ipairs(S.setupSteps) do stepOf[step.module] = step end
  local flow = {}
  for _, M in ipairs(SetupOrder()) do
    local step = stepOf[M]
    local runs = M == S or (M.enabled == true and S.IsOn(M))
    local sections = step and runs and ShownSections(step) or {}
    if #sections > 0 then
      flow[#flow + 1] = { module = M, sections = sections, named = step.sections, texts = step.texts }
    end
  end
  return flow
end

-- The first module whose step comes after the Suite step's reload: one with a step that is switched on (the boxes
-- save at once, so a module just ticked counts and one just unticked doesn't). nil = the Suite's step is the last.
local function FirstStepAfterReload()
  local hasStep = {}
  for _, step in ipairs(S.setupSteps) do hasStep[step.module] = true end
  for _, M in ipairs(S.ModuleList()) do
    if hasStep[M] and S.IsOn(M) then return M end
  end
end

-- ============================================================================
-- Where the tour stands: saved as it moves (the Suite's global.tour = { module = a module's name, section = a
-- section's header, rerun = true for one started after the first setup }), names and never numbers, so a step taken
-- out of the flow on the way never shifts the place, and a reload or a logout keeps it. nil = no tour.
-- ============================================================================

local function Tour()
  return S.db and S.db.global.tour
end

local function IndexOf(list, value)
  for index, entry in ipairs(list) do
    if entry == value then return index end
  end
end

-- A module's place in the tour's order, by its name
local function RankOf(order, name)
  for index, M in ipairs(order) do
    if M.name == name then return index end
  end
end

-- A section's place in its step: a section the page hides now moves on to the next one it shows; none named = the
-- first
local function SectionIndex(step, name)
  local index = IndexOf(step.sections, name)
  if index then return index end
  local rank = IndexOf(step.named, name) or 0
  for position, section in ipairs(step.sections) do
    if (IndexOf(step.named, section) or 0) > rank then return position end
  end
  return #step.sections
end

-- The step and section the tour is on, as numbers in this flow. A place whose module left the flow moves on to the
-- next step still in it (its first section); with none after it, or a module this build doesn't know (a name saved
-- by another version), nil: the tour is over.
---@return number|nil stepIndex, number|nil sectionIndex, table flow
local function Place()
  local flow = S.SetupFlow()
  local tour = Tour()
  if not tour or #flow == 0 then return nil, nil, flow end
  for index, step in ipairs(flow) do
    if step.module.name == tour.module then return index, SectionIndex(step, tour.section), flow end
  end
  local order = SetupOrder()
  local rank = RankOf(order, tour.module)
  if not rank then return nil, nil, flow end
  for index, step in ipairs(flow) do
    if (RankOf(order, step.module.name) or 0) > rank then return index, 1, flow end
  end
  return nil, nil, flow
end

-- Saves the place: a module's name and a section's header (nil = the step's first)
local function MoveTo(moduleName, section)
  local tour = Tour()
  if not tour then return end
  tour.module, tour.section = moduleName, section
end

-- Which step a page belongs to in the flow, or nil (a page with no step)
local function StepIndexOf(page, flow)
  for index, step in ipairs(flow) do
    if StepPage(step.module) == page then return index end
  end
end

-- A page's state: "done" (a step before the one the tour is on: it opens again), "current", "ahead" (can't open
-- yet) or "off" (no step: dimmed the whole way)
---@param page table
---@return string
function S.GuidePageState(page)
  local stepIndex, _, flow = Place()
  local index = StepIndexOf(page, flow)
  if not index or not stepIndex then return "off" end
  if index < stepIndex then return "done" end
  return index == stepIndex and "current" or "ahead"
end

-- A section's state on a page, by its header's text: on the step's page, a section before the one lit is "done",
-- the lit one "current", the rest of the step's "ahead"; a section the step doesn't name is "off"; on a done page
-- the step's sections are "done"; on a page ahead, "ahead"
---@param page table
---@param name string
---@return string
function S.GuideSectionState(page, name)
  local stepIndex, sectionIndex, flow = Place()
  local index = StepIndexOf(page, flow)
  local position = index and IndexOf(flow[index].sections, name)
  if not (stepIndex and position) then return "off" end
  if index ~= stepIndex then return index < stepIndex and "done" or "ahead" end
  if position < sectionIndex then return "done" end
  return position == sectionIndex and "current" or "ahead"
end

-- Whether the tour is on the Suite's own step (its page shows the setup's rows then: RT Setup's TSM box, RT Bags'
-- note; once the step is done the page is as usual)
---@return boolean
function S.OnSuiteStep()
  if not S.IsGuided() then return false end
  local stepIndex, _, flow = Place()
  return stepIndex ~= nil and flow[stepIndex].module == S
end

-- Whether the tour is on the last section of the Suite's step: its Continue is the one that asks and reloads
local function OnSuiteEnd()
  local stepIndex, sectionIndex, flow = Place()
  if not stepIndex then return false end
  local step = flow[stepIndex]
  return step.module == S and sectionIndex == #step.sections
end

-- Whether Continue is the last one (it reads Finish): the last section of the last step, unless that is the Suite's
-- and a module's step follows its reload (a module ticked on this session has its step only after it)
---@return boolean
function S.GuideIsLast()
  local stepIndex, sectionIndex, flow = Place()
  if not stepIndex then return true end
  if not (stepIndex == #flow and sectionIndex == #flow[stepIndex].sections) then return false end
  if flow[stepIndex].module == S and S.SetupPlan(S.SetupDraft()).reload then return FirstStepAfterReload() == nil end
  return true
end

-- The page the tour is on
function S.GuidePage()
  local stepIndex, _, flow = Place()
  return stepIndex and StepPage(flow[stepIndex].module) or S.page
end

-- The lit section's line for the bubble
---@return string
function S.GuideText()
  local stepIndex, sectionIndex, flow = Place()
  if not stepIndex then return "" end
  local step = flow[stepIndex]
  local text = step.texts[step.sections[sectionIndex]]
  if type(text) == "function" then text = Core.SafeCall(step.module, "wording the tour's line", text) end
  return type(text) == "string" and text or ""
end

-- ============================================================================
-- Starting and ending it
-- ============================================================================

local COMBAT_LINE = "The tour waits until you're out of combat."
local FINISH_LINE = "That's the tour. Every setting: /rts opt."
local WELCOME_POPUP, RELOAD_POPUP = "ROBOTOOLS_SUITE_WELCOME", "ROBOTOOLS_SUITE_TOUR_RELOAD"
local WELCOME_TEXT = "Want a quick tour of the settings?\n\nIt walks you through the few that matter, one section " ..
  "at a time. RoboTools' own defaults are already in place either way."
local RELOAD_ASK = "Ready for the next step? RoboTools will:\n\n%s\n\nYour UI will reload%s"
-- (the ask's last words: a module's step follows the reload, or the Suite's step was the last)
local RELOAD_THEN_MORE, RELOAD_THEN_DONE = ", then the tour carries on.", ". That's the end of the tour."

-- What the window and pages ask (Options.SetGuide)
local guide = {
  PageState = function(page) return S.GuidePageState(page) end,
  SectionState = function(page, name) return S.GuideSectionState(page, name) end,
  CurrentPage = function() return S.GuidePage() end,
  IsLast = function() return S.GuideIsLast() end,
  Text = function() return S.GuideText() end,
  Continue = function() S.GuideContinue() end,
  Skip = function() S.SkipTour() end,
}

-- Whether the tour runs
---@return boolean
function S.IsGuided()
  return Options.Guide() == guide
end

-- Ends the tour: its place forgotten, the setup no longer pending, the window as usual on the page it shows.
-- Everything saved on the way stays; what the Suite's step still held for its Continue (the TSM pick) is dropped.
local function EndTour()
  S.db.global.tour = nil
  S.db.global.setupDone = true
  S.CloseSetup()
end

-- Skip tour (the bubble's second button)
function S.SkipTour()
  EndTour()
end

-- Finish (the last step's Continue)
function S.FinishTour()
  EndTour()
  S:Print(FINISH_LINE)
end

-- On to the step after this one, its page opened; with none, the tour is finished
local function NextStep(stepIndex, flow)
  local nextStep = flow[stepIndex + 1]
  if not nextStep then return S.FinishTour() end
  MoveTo(nextStep.module.name, nextStep.sections[1])
  local page = StepPage(nextStep.module)
  if page then page:Open() end
  Options.RefreshGuideWindow()
end

-- The Suite's step ends (Continue on its last section): what it held is done in one go. With a reload to do it asks
-- first, saying what changes (the popup's accept runs it); with none it does the rest now and moves on.
local function EndSuiteStep(stepIndex, flow)
  local draft = S.SetupDraft()
  S.FreshenSetupDraft(draft)
  local plan = S.SetupPlan(draft)
  if plan.reload then
    if InCombatLockdown() then return S:Print(COMBAT_LINE) end
    UI.ShowConfirm(RELOAD_POPUP, "- " .. table.concat(plan.lines, "\n- "),
      FirstStepAfterReload() and RELOAD_THEN_MORE or RELOAD_THEN_DONE)
    return
  end
  -- (in a fight nothing was done: the tour stays on this step)
  if S.RunSetup(draft) == "combat" then return S:Print(COMBAT_LINE) end
  NextStep(stepIndex, flow)
end

-- The reload's ask, answered yes: the place saved for after it is the first module's step there will be then (one
-- whose page shows none of its sections moves on to the next, Place; with no module's step the tour ends with the
-- reload), then the click's work and the reload (S.RunSetup)
UI.Confirm(RELOAD_POPUP, RELOAD_ASK, function()
  local first = FirstStepAfterReload()
  S.guideReloading = true -- (the window closing on the way isn't the player ending a rerun's tour)
  local result = S.RunSetup(S.SetupDraft(), function()
    if first then MoveTo(first.name, nil) else S.db.global.tour = nil end
  end)
  if result == "reloading" then return end
  S.guideReloading = nil
  if result == "combat" then return S:Print(COMBAT_LINE) end
  -- (nothing left to reload for since the ask: the rest is done, so on to the next step now)
  local stepIndex, _, flow = Place()
  if stepIndex then NextStep(stepIndex, flow) end
end, { accept = "Continue and reload", module = S, context = "ending the tour's first step" })

-- Continue: the next section of the step, or the next step's first, its page opened; the Suite's last section ends
-- its step (EndSuiteStep); the last one of all is Finish
function S.GuideContinue()
  local stepIndex, sectionIndex, flow = Place()
  if not stepIndex then return S.FinishTour() end
  local step = flow[stepIndex]
  if sectionIndex < #step.sections then
    MoveTo(step.module.name, step.sections[sectionIndex + 1])
    Options.RefreshGuideWindow()
    Options.ReloadOpenPages()
    return
  end
  if OnSuiteEnd() then return EndSuiteStep(stepIndex, flow) end
  NextStep(stepIndex, flow)
end

-- A module was switched on or off while the tour runs: its step comes or goes; a tour left with no step ahead (the
-- last step's module unticked on its own page) is finished
function S.TourModulesChanged()
  if not S.IsGuided() then return end
  if not Place() then return S.FinishTour() end
  Options.RefreshGuideWindow()
end

-- Begins the tour, or picks a saved one up where it stood, without opening the window: the Suite step's rows as they
-- are now, the guide the window and pages follow. Already running: nothing changes. Returns whether a tour runs (a
-- saved one with no step left, every module with one turned off since, is over).
---@return boolean
function S.BeginGuide()
  if S.IsGuided() then return true end
  if not Tour() then
    local flow = S.SetupFlow()
    if not flow[1] then return false end
    S.db.global.tour = { module = flow[1].module.name, section = flow[1].sections[1],
      rerun = not S.SetupPending() or nil }
  end
  if not Place() then
    S.db.global.tour = nil
    S.db.global.setupDone = true
    return false
  end
  S.setupDraft = S.FillSetupDraft()
  Options.SetGuide(guide)
  return true
end

-- Yes on the welcome popup, and a tour picked up again: begins it and opens the window on the step's page
local function OpenTour()
  if S.BeginGuide() then
    Options.OpenWindow(S.GuidePage())
  else
    Options.OpenWindow(S.page)
  end
end

-- The welcome popup, a new player's only: Yes starts the tour; Cancel (or Esc) leaves the settings unlocked, with no
-- tour, and the setup is no longer pending. Nothing is written to TSM either way.
UI.Confirm(WELCOME_POPUP, WELCOME_TEXT, OpenTour, {
  title = "Welcome to RoboTools", accept = "Yes", module = S, context = "answering the welcome",
  onCancel = function()
    S.db.global.setupDone = true
    if not Options.ShownPageName() then Options.OpenWindow(S.page) end
  end,
})

-- /rts setup (the old "runsetup" still works). A new player's first: the settings window opens and the welcome popup
-- shows over it, the window dimmed behind (the window's starter below asks; with the window up already, here). A
-- finished setup gets no welcome: the tour starts at once. A tour already begun (the window closed on the way, or a
-- reload in the middle) carries on where it was.
function S.StartGuide()
  if S.IsGuided() or Tour() or not S.SetupPending() then return OpenTour() end
  if Options.ShownPageName() then return UI.ShowConfirm(WELCOME_POPUP) end
  Options.OpenWindow(S.page)
end

-- The settings window opened any way (/rts opt, /rts <module>, the minimap, a gear, the game's AddOns list): a tour
-- that was begun carries on, so the window shows its step's page (Core/OptionsWindow.lua); a new player's setup still
-- to do gets the welcome popup over the window (their own click opened it; never as the window comes back by itself
-- after a reload, S.ReopenPage). A finished setup only comes back with /rts setup.
Options.SetGuideStarter(function()
  if Tour() then
    S.BeginGuide()
  elseif S.SetupPending() and not S.reopening then
    UI.ShowConfirm(WELCOME_POPUP)
  end
end)

-- A rerun's tour (one started after the first setup) ends when its window is closed with Esc or the X, like Skip
-- tour (its own function, so the dev session log tells the two apart); a new player's waits for the window to open
-- again. Not our own reload's closing.
function S.EndTourWithWindow()
  EndTour()
end
Options.OnWindowClosed(function()
  local tour = Tour()
  if tour and tour.rerun and S.IsGuided() and not S.guideReloading then S.EndTourWithWindow() end
end)

-- Ends the guide (S.CloseSetup calls this: Finish, Skip tour, a rerun's window closed)
function S.StopGuide()
  if not S.IsGuided() then return end
  Options.SetGuide(nil)
end
