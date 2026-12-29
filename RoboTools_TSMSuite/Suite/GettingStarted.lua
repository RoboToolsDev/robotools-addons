-- The Getting started steps on the Suite's page

local _, ns = ...
local Core = ns.Core
local Options = Core.Options
local S = ns.Suite
local IsOn = S.IsOn

local STEP_BUTTON_WIDTH = 300

--- Stack the shown items under `top`, each at its own indent, and hide the rest. Gives the last one and its indent
local function StackItems(top, items)
  local regionAbove, aboveIndent = top, 0
  for _, item in ipairs(items) do
    local isShown = item.shown == nil or item.shown() and true or false
    item.region:SetShown(isShown)
    if isShown then
      item.region:ClearAllPoints()
      item.region:SetPoint("TOPLEFT", regionAbove, "BOTTOMLEFT", item.indent - aboveIndent, -item.gap)
      regionAbove, aboveIndent = item.region, item.indent
    end
  end

  return regionAbove, aboveIndent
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
    indent = 0,
    gap = 8,
    shown = function() return not stepRow.done end,
    load = function()
      local isDone = Core.RunSafely(step.module, "checking a setup step", step.isDone) and true or false
      stepRow.done = isDone
      mark:SetText(
        isDone and (Options.GetCode("good") .. "Done|r")
          or (Options.GetCode("dim") .. (step.optional and "Optional" or "To do") .. "|r")
      )
      Options.SetGlow(button, not isDone and not step.optional)
    end,
  }

  return stepRow
end

--- Add Getting started, which folds away once only optional steps are left. Gives the anchor for the next section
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
  local finish = page:AddMarker(nil)
  page:AddLoader(function()
    for _, item in ipairs(items) do item.load() end
    local isShown = false -- an optional step alone doesn't count
    for _, stepRow in ipairs(page.stepRows) do
      isShown = isShown or not (stepRow.done or stepRow.step.optional)
    end

    header:SetShown(isShown)
    finish:ClearAllPoints()
    if isShown then
      local last, lastIndent = StackItems(header, items)
      finish:SetPoint("TOPLEFT", last, "BOTTOMLEFT", -lastIndent, 0)
    else
      for _, item in ipairs(items) do item.region:Hide() end
      finish:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, 0)
    end
  end)

  return finish
end
