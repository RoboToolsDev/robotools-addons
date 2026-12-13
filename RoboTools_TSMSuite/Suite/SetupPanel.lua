-- The Suite, part of Suite/Options.lua: the Getting started section at the top of the Suite's page. While the setup
-- is open (S.SetupOpen: pending, or /rts setup this session) it holds the setup panel: every optional module ticked
-- as it is now, each module's rows under it (S.AddSetupRow's build), then Set up and Not now. Nothing is saved until
-- Set up (the draft, Suite/Setup.lua). Under the panel, the Getting started steps (S.AddSetupStep). With neither, the
-- section folds away and the next one starts right under the page's description.

local _, ns = ...
local Core = ns.Core
local Options = Core.Options
local S = ns.Suite
local IsOptional, IsOn, HostOf = S.IsOptional, S.IsOn, S.HostOf

local CHECK_WIDTH = 280 -- a module's row on the panel: its box and its name
local ROW_INDENT = Options.CHECKBOX_ROW + 6 -- a row of a module's sits under that module's name, not its box
local SETUP_BUTTON_WIDTH, STEP_BUTTON_WIDTH = 140, 300
local OFF_ALPHA = 0.4 -- a part that can't be ticked while its module is unticked
local INTRO = "Everything is picked for you. Change what you like, then Set up: one reload at most."
local COMBAT_LINE = "Set up waits until you're out of combat."
local NOTHING_LINE = "Nothing to change: you're set."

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

-- A module's box on the panel: ticks it in the draft (its parts with it); a part is grayed while its module is
-- unticked
local function ModuleCheck(page, M, items)
  local holder = CreateFrame("Frame", nil, page.panel)
  holder:SetSize(CHECK_WIDTH, Options.CHECKBOX_ROW)
  local checkbox = Core.UI.Checkbox(holder, nil, S)
  Core.UI.SetDevName(checkbox, "Set up " .. tostring(M.title))
  checkbox:SetPoint("LEFT", holder, "LEFT", 0, 0)
  local label = Core.Theme.Text(holder:CreateFontString(nil, "ARTWORK"), "text")
  label:SetPoint("LEFT", checkbox, "RIGHT", 6, 0)
  label:SetText(M.title)
  holder.box, holder.nameText, holder.module = checkbox, label, M
  -- (its tip: the first line of what it does)
  Options.AddTip(checkbox, nil, tostring(M.spec.description or ""):match("^[^\n]*"), S, label)
  checkbox:SetScript("OnClick", Core.Guard(S, "picking a module in the setup", function(self)
    S.SetDraftModule(S.SetupDraft(), M, self:GetChecked() and true or false)
    page:Reload()
  end))
  items[#items + 1] = { region = holder, indent = 0, gap = 2, panel = true, shown = S.SetupOpen, load = function(draft)
    local host = HostOf(M)
    local enabled = host == nil or S.DraftIsOn(draft, host)
    checkbox:SetChecked(S.DraftIsOn(draft, M))
    if checkbox.SetEnabled then checkbox:SetEnabled(enabled) end
    holder:SetAlpha(enabled and 1 or OFF_ALPHA)
  end }
  return holder
end

-- A module's rows that draw on the panel (row.build), right under its box (or after the modules, for the Suite's
-- own and an always-on module's): shown while the module is ticked in the draft and the row doesn't fold itself
-- away (row.shown). page.setupRowFrames = the drawn rows ({ row, frame }), for Set up's Commit.
local function AddRowsOf(page, M, items)
  for _, row in ipairs(S.setupRows) do
    if row.module == M and row.build then
      local frame = Core.SafeCall(row.module, "drawing its setup row", row.build, page.panel,
        -- (read without making a draft: a row's widgets may ask as the page is built, with no setup open)
        function() return S.setupDraft and S.setupDraft.rows[row.key] end,
        function(value, quiet)
          S.SetDraftRow(S.SetupDraft(), row.key, value)
          if not quiet then page:Reload() end
        end)
      if type(frame) == "table" then
        page.setupRowFrames[#page.setupRowFrames + 1] = { row = row, frame = frame }
        items[#items + 1] = { region = frame, indent = IsOptional(M) and ROW_INDENT or 0, gap = 4, panel = true,
          shown = function()
            return S.SetupOpen() and S.DraftIsOn(S.SetupDraft(), M)
              and (row.shown == nil or Core.SafeCall(row.module, "checking its setup row", row.shown) and true)
              or false
          end,
          load = function()
            if frame.Refresh then Core.SafeCall(row.module, "showing its setup row", frame.Refresh) end
          end }
      end
    end
  end
end

-- Set up and Not now. Set up asks S.RunSetup first and touches no frame before it returns (a reload is blocked by a
-- frame hidden or shown in the click before it); grayed in combat.
local function SetupButtons(page, items)
  local holder = CreateFrame("Frame", nil, page.panel)
  holder:SetSize(SETUP_BUTTON_WIDTH * 2 + 12, Options.BUTTON_HEIGHT)
  local setUp = Options.SmallButton(holder, "Set up", SETUP_BUTTON_WIDTH)
  setUp:SetPoint("LEFT", holder, "LEFT", 0, 0)
  local notNow = Options.SmallButton(holder, "Not now", SETUP_BUTTON_WIDTH)
  notNow:SetPoint("LEFT", setUp, "RIGHT", 12, 0)
  Options.AddTip(setUp, nil, "Does what changed in one go, with one reload at most. Nothing changed, nothing happens.",
    S)
  Options.AddTip(notNow, nil, "Changes nothing. /rts setup brings this back.", S)
  setUp:SetScript("OnClick", Core.Guard(S, "running the setup", function()
    local draft = S.SetupDraft()
    -- (what is typed but not saved yet goes in first: a click on a button doesn't take the focus from a box)
    for _, entry in ipairs(page.setupRowFrames) do
      if entry.frame.Commit then Core.SafeCall(entry.row.module, "taking what was typed", entry.frame.Commit) end
    end
    S.FreshenSetupDraft(draft) -- (a module switched elsewhere since the panel last drew: no frame touched)
    local result = S.RunSetup(draft)
    if result == "reloading" then return end
    if result == "combat" then S:Print(COMBAT_LINE) end
    if result == "nothing" then S:Print(NOTHING_LINE) end
    page:Reload()
  end))
  notNow:SetScript("OnClick", Core.Guard(S, "closing the setup", function()
    S.SkipSetup()
    page:Reload()
  end))
  page.setUpButton, page.notNowButton = setUp, notNow
  items[#items + 1] = { region = holder, indent = 0, gap = 12, panel = true, shown = S.SetupOpen, load = function()
    if setUp.SetEnabled then setUp:SetEnabled(not InCombatLockdown()) end
  end }
end

-- A Getting started step (S.AddSetupStep): a button and Done / To do; a step still to do glows (an optional one says
-- Optional and doesn't). Only for a module that is on (the page is built before the other modules start, so it asks
-- the on / off setting itself); shown while it is still to do, or while the setup is open, unless the panel shows a
-- row that does the same (panelRow).
local function StepRow(page, step, items)
  local holder = CreateFrame("Frame", nil, page.panel)
  holder:SetSize(STEP_BUTTON_WIDTH + 100, Options.BUTTON_HEIGHT)
  local button = Options.SmallButton(holder, step.label, STEP_BUTTON_WIDTH)
  button:SetPoint("LEFT", holder, "LEFT", 0, 0)
  button:SetScript("OnClick", Core.Guard(step.module, "opening a setup step", function() step.open() end))
  local mark = Core.Theme.Text(holder:CreateFontString(nil, "ARTWORK"), "text") -- "Done" / "To do"
  mark:SetPoint("LEFT", button, "RIGHT", 8, 0)
  local stepRow = { step = step, button = button, mark = mark }
  items[#items + 1] = { region = holder, indent = 0, gap = 8,
    shown = function()
      if not S.SetupOpen() then return not stepRow.done end
      return not (step.panelRow and S.DraftIsOn(S.SetupDraft(), step.module))
    end,
    load = function()
      local done = Core.SafeCall(step.module, "checking a setup step", step.isDone) and true or false
      stepRow.done = done
      mark:SetText(done and (Options.Code("good") .. "Done|r")
        or (Options.Code("dim") .. (step.optional and "Optional" or "To do") .. "|r"))
      Options.Glow(button, not done and not step.optional)
    end }
  return stepRow
end

-- Getting started, under `anchor` (the page's description). Returns the anchor the next section hangs under: a
-- marker placed again every time the page loads, under the last thing showing, or right under `anchor` when the
-- section is folded away. page.stepRows = the steps' rows; page.setupChecks = the panel's module boxes.
---@param page RoboTools.Page
---@param anchor RoboTools.Anchor
---@return RoboTools.Anchor
function S.AddGettingStarted(page, anchor)
  local header = page:Header(anchor, "Getting started")
  local items = {}
  local intro = page:Text(header, INTRO)
  items[#items + 1] = { region = intro, indent = 0, gap = 6, shown = S.SetupOpen }
  page.setupChecks, page.setupRowFrames = {}, {}
  for _, M in ipairs(S.ModuleList()) do
    page.setupChecks[#page.setupChecks + 1] = ModuleCheck(page, M, items)
    AddRowsOf(page, M, items)
  end
  for _, M in ipairs(Core.moduleOrder) do
    if not IsOptional(M) then AddRowsOf(page, M, items) end
  end
  SetupButtons(page, items)
  page.stepRows = {}
  for _, step in ipairs(S.setupSteps) do
    if IsOn(step.module) then page.stepRows[#page.stepRows + 1] = StepRow(page, step, items) end
  end
  local finish = page:Marker(nil)
  page:Loader(function()
    local open = S.SetupOpen()
    if open then S.FreshenSetupDraft(S.SetupDraft()) end
    local draft = open and S.SetupDraft() or nil
    for _, item in ipairs(items) do
      if item.load and (draft or not item.panel) then item.load(draft) end
    end
    local shown = open -- (an optional step alone doesn't keep the section up: nothing asks for it)
    for _, stepRow in ipairs(page.stepRows) do shown = shown or not (stepRow.done or stepRow.step.optional) end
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
