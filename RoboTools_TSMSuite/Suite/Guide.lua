--[[
  The tour: it walks a player through the settings window, one section at a time. This file says where the tour stands.
  Core/Toolkit/OptionsWindow.lua and Core/Toolkit/Options/Guided.lua draw it.
  Settings save as they change on the way. What can't be done live waits for Finish, which does it all with one reload
  (S.RunSetup). The place is saved as it moves, so a reload or a logout on the way keeps it.
]]

local _, ns = ...
local Core = ns.Core
local UI, Options = Core.UI, Core.Options
local S = ns.Suite

local COMBAT_LINE = "The tour waits until you're out of combat."
local FINISH_LINE = "That's the tour. Every setting: /rts opt."
local WELCOME_POPUP, RELOAD_POPUP = "ROBOTOOLS_SUITE_WELCOME", "ROBOTOOLS_SUITE_TOUR_RELOAD"
local WELCOME_TEXT = "Want a quick tour of the settings?\n\nIt walks you through the few that matter, one section "
  .. "at a time. RoboTools' own defaults are already in place either way."
local RELOAD_ASK = "Ready to finish? RoboTools will:\n\n%s\n\nYour UI will reload. That's the end of the tour."

--- The steps

S.setupSteps = {}

--[[
  Add a module's step to the tour, as its page is made. One step per module. A module with none has its page dimmed.
  sections: the headers of its page's sections or groups to light, in the page's order
  texts: { [header] = the bubble's line }, or a function that returns the line when it can change
  after: the module's own line in chat once the tour is done
]]
---@param M table the module (the Suite for its own page)
---@param sections string[]
---@param texts table<string, string|fun(): string>|nil
---@param after string|nil
function S.AddSetupStep(M, sections, texts, after)
  S.setupSteps[#S.setupSteps + 1] = { module = M, sections = sections, texts = texts or {}, after = after }
end

--- Get the page a module's step lights. Nil before the pages are made
local function GetStepPage(M)
  if M == S then
    return S.page
  end
  return M.optionsPage
end

--- List the modules in the tour's order: the Suite, then the module order
local function GetSetupOrder()
  local order = { S }
  for _, M in ipairs(S.GetModuleList()) do order[#order + 1] = M end
  return order
end

--- Check whether a module runs this session and is still on. The Suite always does
local function IsRunning(M)
  return M == S or (M.enabled == true and S.IsOn(M))
end

--- List a step's sections that its page shows now
local function GetShownSections(step)
  local page, shownSections = GetStepPage(step.module), {}
  for _, section in ipairs(step.sections) do
    if page and Options.HasGuideUnit(page, section) then
      shownSections[#shownSections + 1] = section
    end
  end

  return shownSections
end

--- List the tour's steps as they are now. A module just ticked has none, since it only runs after the reload
---@return table[] steps { module, sections, named = every section the step names, texts }
function S.GetSetupFlow()
  local stepOf = {}
  for _, step in ipairs(S.setupSteps) do stepOf[step.module] = step end

  local flow = {}
  for _, M in ipairs(GetSetupOrder()) do
    local step = stepOf[M]
    local sections = step and IsRunning(M) and GetShownSections(step) or {}
    if #sections > 0 then
      flow[#flow + 1] = { module = M, sections = sections, named = step.sections, texts = step.texts }
    end
  end

  return flow
end

--- Where the tour stands

--[[
  Get the saved tour, or nil when there's none: { module, section, rerun }. They're names and never numbers, so a step
  that comes or goes doesn't shift the place. rerun is true for a tour started after the first setup.
]]
local function GetTour()
  return S.db and S.db.global.tour
end

--- Find a value's place in a list
local function FindIndex(list, value)
  for index, entry in ipairs(list) do
    if entry == value then
      return index
    end
  end
end

--- Find a module's place in the tour's order, by its name
local function FindModuleRank(order, name)
  for index, M in ipairs(order) do
    if M.name == name then
      return index
    end
  end
end

--- Get a section's place in its step. One the page hides now moves on to the next it shows
local function GetSectionIndex(step, name)
  local index = FindIndex(step.sections, name)
  if index then
    return index
  end

  local rank = FindIndex(step.named, name) or 0
  for position, section in ipairs(step.sections) do
    if (FindIndex(step.named, section) or 0) > rank then
      return position
    end
  end

  return #step.sections
end

--- Get where a tour stands once its module left the flow. Nil for a name another version saved
local function FindPlaceAfter(flow, moduleName)
  local order = GetSetupOrder()
  local rank = FindModuleRank(order, moduleName)
  if not rank then
    return
  end

  -- On to the next step still in the flow
  for index, step in ipairs(flow) do
    if (FindModuleRank(order, step.module.name) or 0) > rank then
      return index, 1
    end
  end

  -- With none after it, stay on the last section, so the tour still ends on a Finish that does what it holds
  return #flow, #flow[#flow].sections
end

--- Get the step and section the tour is on, as numbers in this flow. Nil when the tour is over
---@return number|nil stepIndex, number|nil sectionIndex, table flow
local function FindTourPlace()
  local flow = S.GetSetupFlow()
  local tour = GetTour()
  if not tour or #flow == 0 then
    return nil, nil, flow
  end

  for index, step in ipairs(flow) do
    if step.module.name == tour.module then
      return index, GetSectionIndex(step, tour.section), flow
    end
  end

  local stepIndex, sectionIndex = FindPlaceAfter(flow, tour.module)
  return stepIndex, sectionIndex, flow
end

--- Save the place
local function MoveTourTo(moduleName, section)
  local tour = GetTour()
  if not tour then
    return
  end
  tour.module, tour.section = moduleName, section
end

--- Get which step of the flow a page is, or nil
local function FindStepIndex(page, flow)
  for index, step in ipairs(flow) do
    if GetStepPage(step.module) == page then
      return index
    end
  end
end

--- Get a page's state: "done" (it opens again), "current", "ahead" (it can't open yet) or "off" (no step, so dimmed)
---@param page table
---@return string
function S.GetGuidePageState(page)
  local stepIndex, _, flow = FindTourPlace()
  local index = FindStepIndex(page, flow)
  if not index or not stepIndex then
    return "off"
  end

  if index < stepIndex then
    return "done"
  end

  return index == stepIndex and "current" or "ahead"
end

--- Get a section's state by its header: "done", "current" (the lit one), "ahead", or "off" when no step names it
---@param page table
---@param name string
---@return string
function S.GetGuideSectionState(page, name)
  local stepIndex, sectionIndex, flow = FindTourPlace()
  local index = FindStepIndex(page, flow)
  local position = index and FindIndex(flow[index].sections, name)
  if not (stepIndex and position) then
    return "off"
  end

  if index ~= stepIndex then
    return index < stepIndex and "done" or "ahead"
  end

  if position < sectionIndex then
    return "done"
  end

  return position == sectionIndex and "current" or "ahead"
end

--- Check whether Continue is the last one, so it reads Finish
---@return boolean
function S.IsLastGuideSection()
  local stepIndex, sectionIndex, flow = FindTourPlace()
  if not stepIndex then
    return true
  end
  return stepIndex == #flow and sectionIndex == #flow[stepIndex].sections
end

--- Get the page the tour is on
function S.GetGuidePage()
  local stepIndex, _, flow = FindTourPlace()
  return stepIndex and GetStepPage(flow[stepIndex].module) or S.page
end

--- Get the bubble's line for the lit section
---@return string
function S.GetGuideText()
  local stepIndex, sectionIndex, flow = FindTourPlace()
  if not stepIndex then
    return ""
  end

  local step = flow[stepIndex]
  local line = step.texts[step.sections[sectionIndex]]
  if type(line) == "function" then
    line = Core.RunSafely(step.module, "wording the tour's line", line)
  end

  if type(line) ~= "string" then
    return ""
  end
  return line
end

--- Starting and ending it

-- What the window and the pages ask
local guide = {
  GetPageState = function(page) return S.GetGuidePageState(page) end,
  GetSectionState = function(page, name)
    return S.GetGuideSectionState(page, name)
  end,
  GetCurrentPage = function() return S.GetGuidePage() end,
  IsLast = function() return S.IsLastGuideSection() end,
  GetText = function() return S.GetGuideText() end,
  Continue = function() S.ContinueGuide() end,
  Skip = function() S.SkipTour() end,
}

--- Check whether the tour runs
---@return boolean
function S.IsTourRunning()
  return Options.GetGuide() == guide
end

--- End the tour. What saved on the way stays, and what still waited for Finish is dropped
local function EndTour()
  S.db.global.tour = nil
  S.EndSetup()
  S.CloseSetup()
end

--- End the tour from the bubble's Skip tour
function S.SkipTour()
  EndTour()
end

--- Say the tour's closing lines: where every setting is, then each running module's own
function S.SayTourEnd()
  S:Print(FINISH_LINE)
  for _, step in ipairs(S.setupSteps) do
    local M = step.module
    if step.after and IsRunning(M) then
      M:Print(step.after)
    end
  end
end

--- Finish the tour with no reload to wait for
function S.FinishTour()
  EndTour()
  S.SayTourEnd()
end

--- Go on to the next step and open its page
local function GoToNextStep(stepIndex, flow)
  local nextStep = flow[stepIndex + 1]
  MoveTourTo(nextStep.module.name, nextStep.sections[1])
  local page = GetStepPage(nextStep.module)
  if page then
    page:Open()
  end

  Options.RefreshGuideWindow()
end

--- Do what the tour held. If that needs a reload it asks first, and in a fight it does nothing and the tour stays
local function FinishOrAskReload()
  if InCombatLockdown() then
    return S:Print(COMBAT_LINE)
  end

  local draft = S.GetSetupDraft()
  S.RefreshSetupDraft(draft)
  local plan = S.PlanSetup(draft)
  if plan.reload then
    UI.ShowConfirm(RELOAD_POPUP, "- " .. table.concat(plan.lines, "\n- "))
    return
  end

  S.RunSetup(draft)
  S.FinishTour()
end

--- Do what the tour held in its one reload, once the player accepts the ask
local function ReloadAndFinish()
  -- The window closes on the way, and that isn't the player ending the tour
  S.isTourReloading = true

  -- The place is forgotten in the same click, so the game comes back with the tour over
  local result = S.RunSetup(S.GetSetupDraft(), function()
    S.db.global.tour = nil
  end)

  if result == "reloading" then
    return
  end

  S.isTourReloading = nil
  if result == "combat" then
    return S:Print(COMBAT_LINE)
  end

  -- Nothing needs a reload since the ask, so the rest is done and the tour is over
  S.FinishTour()
end

UI.CreateConfirm(
  RELOAD_POPUP,
  RELOAD_ASK,
  ReloadAndFinish,
  { accept = "Finish and reload", module = S, context = "finishing the tour" }
)

--- Go on to the next section, or the next step's first. After the last one, it's Finish
function S.ContinueGuide()
  local stepIndex, sectionIndex, flow = FindTourPlace()
  if not stepIndex then
    return S.FinishTour()
  end

  local step = flow[stepIndex]
  if sectionIndex < #step.sections then
    MoveTourTo(step.module.name, step.sections[sectionIndex + 1])
    Options.RefreshGuideWindow()
    Options.ReloadOpenPages()
    return
  end

  if flow[stepIndex + 1] then
    return GoToNextStep(stepIndex, flow)
  end

  FinishOrAskReload()
end

--- Follow a module switched on or off while the tour runs, since its step comes or goes
function S.OnTourModulesChanged()
  if not S.IsTourRunning() then
    return
  end

  if not FindTourPlace() then
    return S.FinishTour()
  end

  Options.RefreshGuideWindow()
end

--- Begin the tour, or pick up a saved one, without opening the window. False when it has no step to show
---@return boolean
function S.BeginTour()
  if S.IsTourRunning() then
    return true
  end

  if not GetTour() then
    local flow = S.GetSetupFlow()
    if not flow[1] then
      return false
    end

    S.db.global.tour =
      { module = flow[1].module.name, section = flow[1].sections[1], rerun = not S.IsSetupPending() or nil }
  end

  if not FindTourPlace() then
    S.db.global.tour = nil
    S.EndSetup()
    return false
  end

  -- What was picked before the player's own reload isn't kept. Finish's ask says what it'll do
  S.setupDraft = S.CreateSetupDraft()
  Options.SetGuide(guide)
  return true
end

--- Begin the tour, or pick it up again, and open the window on its page
local function OpenTour()
  if S.BeginTour() then
    Options.OpenWindow(S.GetGuidePage())
  else
    Options.OpenWindow(S.page)
  end
end

-- Only for a new player. Skip tour or Esc ends the setup with no tour. Neither answer writes anything to TSM
UI.CreateConfirm(WELCOME_POPUP, WELCOME_TEXT, OpenTour, {
  title = "Welcome to RoboTools",
  accept = "Yes",
  cancel = "Skip tour",
  module = S,
  context = "answering the welcome",
  onCancel = function()
    S.EndSetup()
    if not Options.GetShownPageName() then
      Options.OpenWindow(S.page)
    end
  end,
})

--- Run /rts setup. A new player gets the welcome popup first, and a tour that was begun carries on
function S.RunSetupCommand()
  if S.IsTourRunning() or GetTour() or not S.IsSetupPending() then
    return OpenTour()
  end

  -- The window's starter below asks as it opens. With the window up already, ask here
  if Options.GetShownPageName() then
    return UI.ShowConfirm(WELCOME_POPUP)
  end

  Options.OpenWindow(S.page)
end

-- A begun tour carries on, however the window opened. A new player gets the welcome, but not when our reload opened it
Options.SetGuideStarter(function()
  if GetTour() then
    S.BeginTour()
  elseif S.IsSetupPending() and not S.isReopening then
    UI.ShowConfirm(WELCOME_POPUP)
  end
end)

--- End a rerun's tour when its window closes. It's its own function, so the dev session log can tell it from Skip tour
function S.EndTourWithWindow()
  EndTour()
end

-- A new player's tour waits for the window to open again, and our own reload closing it doesn't count
Options.OnWindowClosed(function()
  local tour = GetTour()
  if tour and tour.rerun and S.IsTourRunning() and not S.isTourReloading then
    S.EndTourWithWindow()
  end
end)

--- End the guide, for S.CloseSetup
function S.StopGuide()
  if not S.IsTourRunning() then
    return
  end
  Options.SetGuide(nil)
end
