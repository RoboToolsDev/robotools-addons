-- The Getting started steps on the Suite's page

local _, ns = ...
local Core = ns.Core
local Options = Core.Options
local S = ns.Suite
local IsOn = S.IsOn

local STEP_BUTTON_WIDTH = 300

--- Stack the shown items under `topRegion` and hide the rest. Returns the last one
local function StackItems(topRegion, items)
  local regionAbove = topRegion
  for _, item in ipairs(items) do
    local isShown = item.shown()
    item.region:SetShown(isShown)
    if isShown then
      item.region:ClearAllPoints()
      item.region:SetPoint("TOPLEFT", regionAbove, "BOTTOMLEFT", 0, -item.gap)
      regionAbove = item.region
    end
  end

  return regionAbove
end

--- Check a step again and mark its row: Done, Optional or To do
local function RefreshStepRow(stepRow)
  local step, button = stepRow.step, stepRow.button
  local isDone = Core.RunSafely(step.module, "checking a setup step", step.isDone) and true or false
  stepRow.isStepDone = isDone
  if isDone then
    stepRow.mark:SetText(Options.GetCode("good") .. "Done|r")
  else
    stepRow.mark:SetText(Options.GetCode("dim") .. (step.optional and "Optional" or "To do") .. "|r")
  end

  Options.SetGlow(button, not isDone and not step.optional)
end

--- Make a step's row: its button, and Done or To do. It only shows while the step isn't done
local function CreateStepRow(page, step, items)
  local holder = CreateFrame("Frame", nil, page.panel)
  holder:SetSize(STEP_BUTTON_WIDTH + 100, Options.BUTTON_HEIGHT)

  local button = Options.CreateSmallButton(holder, step.label, STEP_BUTTON_WIDTH)
  button:SetPoint("LEFT", holder, "LEFT", 0, 0)
  button:SetScript(
    "OnClick",
    Core.Guard(step.module, "opening a setup step", function() step.open() end)
  )

  local mark = Core.Theme.StyleText(holder:CreateFontString(nil, "ARTWORK"), "text")
  mark:SetPoint("LEFT", button, "RIGHT", 8, 0)

  local stepRow = { step = step, button = button, mark = mark }
  items[#items + 1] = {
    region = holder,
    gap = 8,
    shown = function() return not stepRow.isStepDone end,
    load = function() RefreshStepRow(stepRow) end,
  }

  return stepRow
end

--- Check whether a step that isn't optional is still to do. An optional one alone doesn't count
local function HasStepToDo(stepRows)
  for _, stepRow in ipairs(stepRows) do
    if not (stepRow.isStepDone or stepRow.step.optional) then
      return true
    end
  end

  return false
end

--- Add Getting started, which folds away once only optional steps are left. Returns the anchor for the next section
---@param page RoboTools.Page
---@param anchor RoboTools.Anchor
---@return RoboTools.Anchor
function S.AddGettingStarted(page, anchor)
  local header = page:AddHeader(anchor, "Getting started")

  local items = {}
  page.stepRows = {}
  for _, step in ipairs(S.gettingStartedSteps) do
    -- Not M.enabled: this page is built before the other modules start, so theirs is still false
    if IsOn(step.module) then
      page.stepRows[#page.stepRows + 1] = CreateStepRow(page, step, items)
    end
  end

  -- What the next section hangs under. It moves every time the page loads
  local marker = page:AddMarker(nil)
  page:AddLoader(function()
    for _, item in ipairs(items) do item.load() end

    local isShown = HasStepToDo(page.stepRows)
    header:SetShown(isShown)
    marker:ClearAllPoints()
    if isShown then
      marker:SetPoint("TOPLEFT", StackItems(header, items), "BOTTOMLEFT", 0, 0)
    else
      for _, item in ipairs(items) do item.region:Hide() end
      marker:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, 0)
    end
  end)

  return marker
end
