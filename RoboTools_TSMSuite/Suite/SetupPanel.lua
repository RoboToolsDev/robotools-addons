-- The Suite, part of Suite/Options.lua: the welcome page (/rts setup) and the Getting started steps on the Suite's
-- page.
-- The welcome page is a page of its own, never in the settings window's list: while the setup is open (S.SetupOpen:
-- pending, or /rts setup this session) the window shows it alone (Options.SetSoloPage), whatever it was opened on. It
-- holds only the essentials, each part in its own section: Modules (every optional module ticked as it is now, a
-- module's own rows under it: the bag add-on note), then a section per row that names one (S.AddSetupRow's section:
-- RT Mail's lines, RoboTools' TSM settings), then Set up and Cancel in the page's footer, where no redraw can move
-- them. Nothing is saved until Set up
-- (the draft, Suite/Setup.lua). Once the setup closes, the window opens on the Suite's page as normal.

local _, ns = ...
local Core = ns.Core
local Options = Core.Options
local S = ns.Suite
local IsOptional, IsOn, HostOf = S.IsOptional, S.IsOn, S.HostOf

local WELCOME_TITLE = "Welcome to RoboTools"
local CHECK_WIDTH = 280 -- a module's row on the welcome page: its box and its name
local ROW_INDENT = Options.CHECKBOX_ROW + 6 -- a row of a module's sits under that module's name, not its box
local SETUP_BUTTON_WIDTH, STEP_BUTTON_WIDTH = 140, 300
local FOOTER_GAP = 12 -- between Set up and Cancel, in the page's footer
local OFF_ALPHA = 0.4 -- a part that can't be ticked while its module is unticked
local INTRO = "Everything is picked for you. Change what you like, then Set up: one reload."
local PICKS_HEADER = "Modules" -- (the first section: the module boxes; the Suite page's section has the same name)
local SECTION_GAP = 16 + Options.SECTION_SPACE -- above a later section's header, as Page:Header leaves
local SECTION_ROW_GAP = 8 -- between a section's header and its row, and between its rows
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

-- ============================================================================
-- The welcome page
-- ============================================================================

-- A module's box: ticks it in the draft (its parts with it); a part is grayed while its module is unticked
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
  -- (its tip, on the box: "Disable <module>" / "Enable <module>" by its tick, the module's one line under it)
  Options.AddTip(checkbox, function() return Options.ToggleTitle(M.title, checkbox:GetChecked()) end,
    function() return Options.ModuleLine(M) end, S)
  checkbox:SetScript("OnClick", Core.Guard(S, "picking a module in the setup", function(self)
    S.SetDraftModule(S.SetupDraft(), M, self:GetChecked() and true or false)
    page:Reload()
  end))
  items[#items + 1] = { region = holder, indent = 0, gap = 2, load = function(draft)
    local host = HostOf(M)
    local enabled = host == nil or S.DraftIsOn(draft, host)
    checkbox:SetChecked(S.DraftIsOn(draft, M))
    if checkbox.SetEnabled then checkbox:SetEnabled(enabled) end
    holder:SetAlpha(enabled and 1 or OFF_ALPHA)
  end }
  return holder
end

-- A module's rows that draw on the page (row.build), right under its box (or after the modules, for the Suite's
-- own and an always-on module's): shown while the module is ticked in the draft and the row doesn't fold itself
-- away (row.shown). page.setupRowFrames = the drawn rows ({ row, frame }), for Set up's Commit.
local function AddRow(page, row, items, indent, gap)
  local M = row.module
  local frame = Core.SafeCall(M, "drawing its setup row", row.build, page.panel,
    -- (read without making a draft: a row's widgets may ask as the page is built, with no setup open)
    function() return S.setupDraft and S.setupDraft.rows[row.key] end,
    function(value, quiet)
      S.SetDraftRow(S.SetupDraft(), row.key, value)
      if not quiet then page:Reload() end
    end)
  if type(frame) ~= "table" then return nil end
  page.setupRowFrames[#page.setupRowFrames + 1] = { row = row, frame = frame }
  local item = { region = frame, indent = indent, gap = gap,
    shown = function()
      return S.DraftIsOn(S.SetupDraft(), M)
        and (row.shown == nil or Core.SafeCall(M, "checking its setup row", row.shown) and true)
        or false
    end,
    load = function()
      if frame.Refresh then Core.SafeCall(M, "showing its setup row", frame.Refresh) end
    end }
  items[#items + 1] = item
  return item
end

-- The rows of M that stay in the Modules section (no row.section), under its box
local function AddRowsOf(page, M, items)
  for _, row in ipairs(S.setupRows) do
    if row.module == M and row.build and not row.section then
      AddRow(page, row, items, IsOptional(M) and ROW_INDENT or 0, 4)
    end
  end
end

-- The rows that name a section of their own (row.section: RT Mail's lines, the TSM box), after the modules, in the
-- rows' order: each section's header, then its rows at the page's edge. A header shows while one of its rows does,
-- so a section folds away with its module (each part of the setup in its own box).
local function AddRowSections(page, items)
  local rowsOf, names = {}, {}
  for _, row in ipairs(S.setupRows) do
    if row.build and row.section then
      if not rowsOf[row.section] then
        rowsOf[row.section] = {}
        names[#names + 1] = row.section
      end
      table.insert(rowsOf[row.section], row)
    end
  end
  for _, name in ipairs(names) do
    local header = Core.Theme.Text(page.panel:CreateFontString(nil, "ARTWORK"), "header")
    header:SetText(name)
    page:AddSection(header)
    local rowItems = {}
    items[#items + 1] = { region = header, indent = 0, gap = SECTION_GAP, shown = function()
      for _, rowItem in ipairs(rowItems) do
        if rowItem.shown() then return true end
      end
      return false
    end }
    for _, row in ipairs(rowsOf[name]) do
      rowItems[#rowItems + 1] = AddRow(page, row, items, 0, SECTION_ROW_GAP)
    end
  end
end

-- After Set up with no reload, or Cancel: the setup is closed, so the window shows the Suite's page as normal
local function ShowSuitePage()
  if S.page then S.page:Open() end
end

-- Set up and Cancel, in the page's footer under its scroll area: a pick that redraws the page (a name typed in a mail
-- line, saved as the box loses the focus to the click) can't move them out from under the cursor between the
-- button's press and its release (the click was lost). Set up asks S.RunSetup first and touches no frame before it
-- returns (a reload is blocked by a frame hidden or shown in the click before it); grayed in combat.
local function SetupButtons(page)
  local setUp = Options.SmallButton(page.outer, "Set up", SETUP_BUTTON_WIDTH)
  setUp:SetPoint("BOTTOMRIGHT", page.outer, "BOTTOM", -FOOTER_GAP / 2, 10)
  local cancel = Options.SmallButton(page.outer, "Cancel", SETUP_BUTTON_WIDTH)
  cancel:SetPoint("BOTTOMLEFT", page.outer, "BOTTOM", FOOTER_GAP / 2, 10)
  Options.AddTip(setUp, nil, "Does what changed in one go, with one reload at most.", S)
  Options.AddTip(cancel, nil, "Changes nothing. /rts setup brings this back.", S)
  setUp:SetScript("OnClick", Core.Guard(S, "running the setup", function()
    local draft = S.SetupDraft()
    -- (what is typed but not saved yet goes in first: a box that kept the focus through the click)
    for _, entry in ipairs(page.setupRowFrames) do
      if entry.frame.Commit then Core.SafeCall(entry.row.module, "taking what was typed", entry.frame.Commit) end
    end
    S.FreshenSetupDraft(draft) -- (a module switched elsewhere since the page last drew: no frame touched)
    local result = S.RunSetup(draft)
    if result == "reloading" then return end
    if result == "combat" then
      S:Print(COMBAT_LINE)
      page:Reload()
      return
    end
    if result == "nothing" then S:Print(NOTHING_LINE) end
    ShowSuitePage()
  end))
  cancel:SetScript("OnClick", Core.Guard(S, "closing the setup", function()
    S.SkipSetup()
    ShowSuitePage()
  end))
  page.setUpButton, page.cancelButton = setUp, cancel
  page:Loader(function()
    if setUp.SetEnabled then setUp:SetEnabled(not InCombatLockdown()) end
  end)
end

-- The welcome page (S.CreateOptions): made once, never listed; the window shows it alone while the setup is open.
-- page.setupChecks = its module boxes (.box, .module); page.setupRowFrames; page.setUpButton, page.cancelButton.
function S.CreateWelcomePage()
  local page = Options.NewPage(S, { title = WELCOME_TITLE, noEnable = true, noReload = true })
  S.welcomePage = page
  local intro = page:Text(page.title, INTRO, nil, -8)
  local header = page:Header(intro, PICKS_HEADER)
  local items = {}
  page.setupChecks, page.setupRowFrames = {}, {}
  for _, M in ipairs(S.ModuleList()) do
    page.setupChecks[#page.setupChecks + 1] = ModuleCheck(page, M, items)
    AddRowsOf(page, M, items)
  end
  for _, M in ipairs(Core.moduleOrder) do
    if not IsOptional(M) then AddRowsOf(page, M, items) end
  end
  AddRowSections(page, items)
  SetupButtons(page)
  page:Loader(function()
    if not S.SetupOpen() then return end -- (no draft made for a page that is on its way out)
    local draft = S.SetupDraft()
    S.FreshenSetupDraft(draft)
    for _, item in ipairs(items) do
      if item.load then item.load(draft) end
    end
    Stack(header, items)
  end)
  Options.SetSoloPage(function() return S.SetupOpen() and page or nil end)
  return page
end

-- ============================================================================
-- Getting started on the Suite's page: the steps a new player does once (S.AddGettingStartedStep)
-- ============================================================================

-- A step: a button and Done / To do; a step still to do glows (an optional one says Optional and doesn't). Only for
-- a module that is on (the page is built before the other modules start, so it asks the on / off setting itself);
-- shown while it is still to do.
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
    shown = function() return not stepRow.done end,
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
    if IsOn(step.module) then page.stepRows[#page.stepRows + 1] = StepRow(page, step, items) end
  end
  local finish = page:Marker(nil)
  page:Loader(function()
    for _, item in ipairs(items) do item.load() end
    local shown = false -- (an optional step alone doesn't keep the section up: nothing asks for it)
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
