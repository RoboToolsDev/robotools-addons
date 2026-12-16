-- The Suite, part of Suite/Setup.lua: the guided setup's steps. /rts setup walks the real settings window: the Suite's
-- page first, then each module with a step, in the module order (Core.CompareModules). On a step, the sections it
-- names light one at a time, in its page's order (the window and the page draw it: Core/Options/Guided.lua and
-- Core/OptionsWindow.lua; this file only says where the setup stands). Everything picked on the way is a draft until
-- Set up (the module boxes in the setup's own draft, every other row in the core's: Options/Draft.lua).
-- Loads after Suite/Setup.lua; modules add their steps at load time with S.AddSetupStep.

local _, ns = ...
local Core = ns.Core
local Options = Core.Options
local S = ns.Suite

-- ============================================================================
-- The steps
-- ============================================================================

-- A module's step in the guided setup: sections = the headers of its own page's sections or groups it lights, in the
-- page's order ({ "Sort", "Look and Feel" }). A module that adds none has no step: its page is dimmed, like a page
-- of the Suite's with none (Levers, Profiles, Debug). One step per module.
S.setupSteps = {}
---@param M table the module (the Suite for its own page)
---@param sections string[]
function S.AddSetupStep(M, sections)
  S.setupSteps[#S.setupSteps + 1] = { module = M, sections = sections }
end

-- The page a module's step lights: the Suite's own, or the module's settings page (nil before the pages are made)
local function StepPage(M)
  if M == S then return S.page end
  return M.optionsPage
end

-- The modules in the setup's order: the Suite, then the optional ones in the module order (S.ModuleList)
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

-- The flow: the steps of the modules that run this session and are ticked in the draft, in the setup's order, each
-- with only the sections its page shows. A module ticked only in the draft doesn't run until the reload, so its
-- settings wait until after Set up. Worked out again each time: unticking a module on the Suite's step takes its
-- step out.
---@param draft table the setup's draft (S.SetupDraft)
---@return table[] steps { module, sections, named = every section the step names }
function S.SetupFlow(draft)
  local stepOf = {}
  for _, step in ipairs(S.setupSteps) do stepOf[step.module] = step end
  local flow = {}
  for _, M in ipairs(SetupOrder()) do
    local step = stepOf[M]
    local runs = M == S or (M.enabled == true and S.DraftIsOn(draft, M))
    local sections = step and runs and ShownSections(step) or {}
    if #sections > 0 then flow[#flow + 1] = { module = M, sections = sections, named = step.sections } end
  end
  return flow
end

-- ============================================================================
-- Where the setup stands: S.guidePlace = { module, section } (a module and a section's header, not numbers, so a
-- step taken out of the flow on the way never shifts the place)
-- ============================================================================

local function IndexOf(list, value)
  for index, entry in ipairs(list) do
    if entry == value then return index end
  end
end

-- A section's place in its step: a section the page hides now moves on to the next one it shows
local function SectionIndex(step, name)
  local index = IndexOf(step.sections, name)
  if index then return index end
  local rank = IndexOf(step.named, name) or 0
  for position, section in ipairs(step.sections) do
    if (IndexOf(step.named, section) or 0) > rank then return position end
  end
  return #step.sections
end

-- The step and section the setup is on, as numbers in this flow. A place whose module left the flow moves on to the
-- next step still in it (its first section); past the end, the last section of the last step.
---@return number|nil stepIndex, number|nil sectionIndex, table flow
local function Place()
  local flow = S.SetupFlow(S.SetupDraft())
  local place = S.guidePlace
  if not place or #flow == 0 then return nil, nil, flow end
  for index, step in ipairs(flow) do
    if step.module == place.module then return index, SectionIndex(step, place.section), flow end
  end
  local order = SetupOrder()
  local rank = IndexOf(order, place.module) or 0
  for index, step in ipairs(flow) do
    if (IndexOf(order, step.module) or 0) > rank then return index, 1, flow end
  end
  return #flow, #flow[#flow].sections, flow
end

-- Which step a page belongs to in the flow, or nil (a page with no step)
local function StepIndexOf(page, flow)
  for index, step in ipairs(flow) do
    if StepPage(step.module) == page then return index end
  end
end

-- A page's state: "done" (a step before the one the setup is on: it opens again), "current", "ahead" (can't open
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

-- Whether the setup is on the last section of its last step (Continue reads Set up there)
---@return boolean
function S.GuideIsLast()
  local stepIndex, sectionIndex, flow = Place()
  if not stepIndex then return true end
  return stepIndex == #flow and sectionIndex == #flow[stepIndex].sections
end

-- The page the setup is on
function S.GuidePage()
  local stepIndex, _, flow = Place()
  return stepIndex and StepPage(flow[stepIndex].module) or S.page
end

-- Continue: the next section of the step, or the next step's first, its page opened
function S.GuideContinue()
  local stepIndex, sectionIndex, flow = Place()
  if not stepIndex then return end
  local step = flow[stepIndex]
  if sectionIndex < #step.sections then
    S.guidePlace = { module = step.module, section = step.sections[sectionIndex + 1] }
    Options.ReloadOpenPages()
    return
  end
  local nextStep = flow[stepIndex + 1]
  if not nextStep then return end
  S.guidePlace = { module = nextStep.module, section = nextStep.sections[1] }
  local page = StepPage(nextStep.module)
  if page then page:Open() end
  Options.RefreshGuideWindow()
end

-- ============================================================================
-- Starting and ending it
-- ============================================================================

local COMBAT_LINE = "Set up waits until you're out of combat."
local NOTHING_LINE = "Nothing to change: you're set."

-- What the window and pages ask (Options.SetGuide)
local guide = {
  PageState = function(page) return S.GuidePageState(page) end,
  SectionState = function(page, name) return S.GuideSectionState(page, name) end,
  CurrentPage = function() return S.GuidePage() end,
  IsLast = function() return S.GuideIsLast() end,
  Continue = function() S.GuideContinue() end,
}

-- Set up from any step: what the steps not reached show stays as it is (nothing was drafted there). The drafted rows
-- are saved inside S.RunSetup's click (Options.ReplayDraft), after the reload is asked for when one is needed.
function guide.SetUp()
  S.guideReloading = true -- (a reload from here reopens the Suite's page, not the step's: S.ReopenPage)
  local draft = S.SetupDraft()
  S.TakeSetupRows(draft) -- (what is typed in a drawn row; no frame touched before the reload is asked for)
  local result = S.RunSetup(draft)
  if result == "reloading" then return end
  S.guideReloading = nil
  if result == "combat" then
    S:Print(COMBAT_LINE)
    return
  end
  if result == "nothing" then S:Print(NOTHING_LINE) end
  if S.page then S.page:Open() end
end

-- Cancel: nothing changes, the setup closes, the Suite's page as usual
function guide.Cancel()
  S.SkipSetup()
  if S.page then S.page:Open() end
end

-- Whether the guided setup runs
---@return boolean
function S.IsGuided()
  return Options.Guide() == guide
end

-- Begins the guided setup on the Suite's first lit section, without opening the window: the setup's draft (a
-- pending one kept, a rerun's fresh), the core's row draft, the guide the window and pages follow. Already running:
-- nothing changes.
function S.BeginGuide()
  if S.IsGuided() then return end
  if S.SetupPending() then
    S.setupDraft = S.setupDraft or S.FillSetupDraft()
  else
    S.setupRerunOpen = true
    S.setupDraft = S.FillSetupDraft()
  end
  Options.OpenDraft()
  local flow = S.SetupFlow(S.setupDraft)
  S.guidePlace = flow[1] and { module = flow[1].module, section = flow[1].sections[1] } or nil
  Options.SetGuide(guide)
end

-- /rts setup (the old "runsetup" still works): begins the guided setup and opens the window on the step's page. A
-- rerun shows every pick as it is now, so it clears nothing. Already running (a new player's setup, the window closed
-- on the way): it carries on where it was, every pick kept.
function S.StartGuide()
  S.BeginGuide()
  Options.OpenWindow(S.GuidePage())
end

-- A new player's setup is waiting (S.SetupPending): the settings window, opened any way (/rts opt, /rts <module>,
-- the minimap, a gear, the game's AddOns list, a page reopened after a reload), begins it, so the setup is what they
-- see first; it shows the step's page (Core/OptionsWindow.lua). A finished setup only comes back with /rts setup.
Options.SetGuideStarter(function()
  if S.SetupPending() then S.BeginGuide() end
end)

-- Ends it (S.CloseSetup calls this: Set up, Cancel, a rerun's window closed): the row draft dropped, nothing saved
-- that Set up didn't already save
function S.StopGuide()
  if not S.IsGuided() then return end
  S.guidePlace = nil
  Options.DropDraft()
  Options.SetGuide(nil)
end
