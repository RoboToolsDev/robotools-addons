-- The Suite, part of Suite/Options.lua: the Getting started steps on the Suite's page (S.AddGettingStartedStep, in
-- Suite.lua). The setup itself is the settings window in a guided mode (Suite/Guide.lua); Getting started has no step
-- in it and its glows stay off while it runs (one glow at a time).

local _, ns = ...
local Core = ns.Core
local Options = Core.Options
local S = ns.Suite
local IsOn = S.IsOn

local STEP_BUTTON_WIDTH = 300

-- Places the shown items one under the other below `top` (each at its own indent) and hides the rest. Returns the
-- last one placed (or `top`) and its indent.
local function Stack(top, items)
  local above, aboveIndent = top, 0
  for _, item in ipairs(items) do
    local shown = item.shown == nil or item.shown() and true or false
    item.region:SetShown(shown)
    if shown then
      item.region:ClearAllPoints()
      item.region:SetPoint("TOPLEFT", above, "BOTTOMLEFT", item.indent - aboveIndent, -item.gap)
      above, aboveIndent = item.region, item.indent
    end
  end

  return above, aboveIndent
end

-- A step: a button and Done / To do; a step still to do glows (an optional one says Optional and doesn't). Only for
-- a module that is on (the page is built before the other modules start, so it asks the on / off setting itself);
-- shown while it is still to do.
local function StepRow(page, step, items)
  local holder = CreateFrame("Frame", nil, page.panel)
  holder:SetSize(STEP_BUTTON_WIDTH + 100, Options.BUTTON_HEIGHT)
  local button = Options.SmallButton(holder, step.label, STEP_BUTTON_WIDTH)
  button:SetPoint("LEFT", holder, "LEFT", 0, 0)
  button:SetScript(
    "OnClick",
    Core.Guard(step.module, "opening a setup step", function() step.open() end)
  )
  local mark = Core.Theme.Text(holder:CreateFontString(nil, "ARTWORK"), "text") -- "Done" / "To do"
  mark:SetPoint("LEFT", button, "RIGHT", 8, 0)
  local stepRow = { step = step, button = button, mark = mark }
  items[#items + 1] = {
    region = holder,
    indent = 0,
    gap = 8,
    shown = function() return not stepRow.done end,
    load = function()
      local done = Core.SafeCall(step.module, "checking a setup step", step.isDone) and true or false
      stepRow.done = done
      mark:SetText(
        done and (Options.Code("good") .. "Done|r")
          or (Options.Code("dim") .. (step.optional and "Optional" or "To do") .. "|r")
      )
      Options.Glow(button, not done and not step.optional)
    end,
  }
  return stepRow
end

-- Getting started, under `anchor` (the page's description). Returns the anchor the next section hangs under: a
-- marker placed again every time the page loads, under the last step showing, or right under `anchor` when the
-- section is folded away (no step left to do that isn't optional). page.stepRows = the steps' rows.
---@param page RoboTools.Page
---@param anchor RoboTools.Anchor
---@return RoboTools.Anchor
function S.AddGettingStarted(page, anchor)
  local header = page:Header(anchor, "Getting started")
  local items = {}
  page.stepRows = {}
  for _, step in ipairs(S.gettingStartedSteps) do
    if IsOn(step.module) then
      page.stepRows[#page.stepRows + 1] = StepRow(page, step, items)
    end
  end

  local finish = page:Marker(nil)
  page:Loader(function()
    for _, item in ipairs(items) do item.load() end
    local shown = false -- (an optional step alone doesn't keep the section up: nothing asks for it)
    for _, stepRow in ipairs(page.stepRows) do
      shown = shown or not (stepRow.done or stepRow.step.optional)
    end

    header:SetShown(shown)
    finish:ClearAllPoints()
    if shown then
      local last, lastIndent = Stack(header, items)
      finish:SetPoint("TOPLEFT", last, "BOTTOMLEFT", -lastIndent, 0)
    else
      for _, item in ipairs(items) do item.region:Hide() end
      finish:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, 0)
    end
  end)

  return finish
end
