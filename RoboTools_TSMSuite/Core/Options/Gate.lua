-- RoboToolsCore, front end: options pages, part of Options.lua: the first-run setup gate and a page's reload,
-- relayout and loader rows.

local _, ns = ...
local Core = ns.Core
local Options = Core.Options
local Page, Safe = Options.Page, Options.Safe

-- ============================================================================
-- First-run setup steps: while one is waiting, every settings page shows only that step in place of its
-- settings (a new player goes through setup before anything else). The Suite decides
-- which step is up; the core only shows it:
--   Options.SetGate(currentStep): currentStep() -> nil when there's nothing to ask, else { title,
--     text = fn() -> the step's words, yes = its button, no = the other (false = none), onYes / onNo =
--     fn() (inside the click, so onYes may reload), page = a page that shows its settings anyway (the one
--     the step sends you to), module, checks = fn() -> { { label, isOn, set = fn(on), enabled = false (grayed,
--     can't be clicked) }, ... } (a list of checkboxes drawn between the text and the buttons, each saving as it's
--     clicked, all in one column: no indent, Robot after UAT 1zb r9; the step is drawn again after a click, so one
--     box can change another and the text), checksTitle = fn() -> a heading over the checkboxes or nil,
--     footer = fn() -> a line under the buttons or nil }
-- ============================================================================

Options.gate = nil
---@param currentStep fun(): table|nil
function Options.SetGate(currentStep)
  Options.gate = currentStep
end

-- A setup step's layout: everything centered on the page, the title big, the two buttons the same size (as wide
-- as the longer label needs, never narrower than GATE_BUTTON_MIN_WIDTH) side by side under a "pick one" line
local GATE_TEXT_WIDTH = 520
local GATE_TITLE_GAP, GATE_PICK_ONE_GAP, GATE_BUTTONS_GAP = 18, 22, 14 -- title to text, text to "pick one", under it
local GATE_BUTTON_MIN_WIDTH, GATE_BUTTON_HEIGHT, GATE_BUTTON_GAP = 140, 30, 16
local GATE_LABEL_ROOM = 30 -- a button's label to its edges
local GATE_PICK_ONE = "Pick one to go on."
local GATE_CHECK_ROW, GATE_CHECK_GAP, GATE_CHECK_WIDTH = 24, 16, 220 -- a step's checkbox rows: height, gap above, width
local GATE_CHECKS_TITLE_GAP = 6 -- the heading over the checkboxes to the first row
local GATE_FOOTER_GAP = 16 -- the buttons to the line under them
local GATE_CHECK_OFF_ALPHA = 0.4 -- a row that can't be ticked now

-- After an answer: every page that's open shows what it should now (the question or its settings)
local function ReloadOpenPages()
  for _, page in ipairs(Options.pages) do
    if page.outer:IsShown() then page:Reload() end
  end
end
Options.ReloadOpenPages = ReloadOpenPages -- (a page's own "Done" button for a setup step calls it)

-- The settings window follows the setup (Robot after UAT 1zb r10): it shows the page of the part the step that's up
-- belongs to (step.home), so the list on the left has that part picked and its settings wait under the step's
-- message; once the setup is over (finished, or ended with its Cancel), the Suite's own page, the top of the list.
-- Nothing happens while the window is shut.
function Options.ShowSetupHome()
  if not Options.ShownPageName() then return end
  local home = Options.SetupHome() or Options.windowPages[1]
  if home and home.Open then home:Open() end
end

-- The step that's up, as the Suite describes it (Options.SetGate), or nil when there's nothing to ask
local function CurrentStep()
  local step = Options.gate and Core.SafeCall(nil, "checking the setup", Options.gate)
  return type(step) == "table" and step or nil
end

-- The page the setup's current step belongs to, or nil when no step is up
---@return RoboTools.Page|nil
function Options.SetupHome()
  local step = CurrentStep()
  return step and step.home or nil
end

-- The question on one page, made the first time it's needed
local function GateFrame(page)
  if page.gateFrame then return page.gateFrame end
  local gateFrame = CreateFrame("Frame", nil, page.outer)
  gateFrame:SetPoint("TOPLEFT", page.outer, "TOPLEFT", 16, -16)
  gateFrame:SetPoint("BOTTOMRIGHT", page.outer, "BOTTOMRIGHT", -16, 40)
  -- (everything below hangs off one block, sized to its content in ShowGate and centered up and down on the page)
  gateFrame.block = CreateFrame("Frame", nil, gateFrame)
  gateFrame.block:SetWidth(GATE_TEXT_WIDTH)
  gateFrame.block:SetPoint("CENTER", gateFrame, "CENTER", 0, 0)
  gateFrame.title = Core.Theme.Text(gateFrame:CreateFontString(nil, "ARTWORK"), "headline")
  gateFrame.title:SetPoint("TOP", gateFrame.block, "TOP", 0, 0)
  gateFrame.title:SetWidth(GATE_TEXT_WIDTH)
  gateFrame.title:SetJustifyH("CENTER")
  -- (the text block is centered on the page; its lines stay left-aligned, so a list reads as a list)
  gateFrame.text = Core.Theme.Text(gateFrame:CreateFontString(nil, "ARTWORK"), "text")
  gateFrame.text:SetPoint("TOP", gateFrame.title, "BOTTOM", 0, -GATE_TITLE_GAP)
  gateFrame.text:SetWidth(GATE_TEXT_WIDTH)
  gateFrame.text:SetJustifyH("LEFT")
  gateFrame.text:SetSpacing(3)
  -- (yellow only on the title, Robot after UAT 1zb r10 N3 and r11 N5: the rest is plain text, set in ShowGate)
  gateFrame.pickOne = Core.Theme.Text(gateFrame:CreateFontString(nil, "ARTWORK"), "dim")
  gateFrame.pickOne:SetPoint("TOP", gateFrame.text, "BOTTOM", 0, -GATE_PICK_ONE_GAP)
  gateFrame.pickOne:SetText(GATE_PICK_ONE)
  -- (the heading over the checkboxes, and the line under the buttons: placed in ShowGate, when the step has them)
  gateFrame.checksTitle = Core.Theme.Text(gateFrame:CreateFontString(nil, "ARTWORK"), "text")
  gateFrame.checksTitle:SetWidth(GATE_TEXT_WIDTH)
  gateFrame.checksTitle:SetJustifyH("LEFT")
  gateFrame.checksTitle:SetSpacing(3)
  gateFrame.footer = Core.Theme.Text(gateFrame:CreateFontString(nil, "ARTWORK"), "text")
  gateFrame.footer:SetWidth(GATE_TEXT_WIDTH)
  gateFrame.footer:SetJustifyH("CENTER")
  gateFrame.footer:SetSpacing(3)
  gateFrame.yes = Options.SmallButton(gateFrame, "", GATE_BUTTON_MIN_WIDTH)
  gateFrame.no = Options.SmallButton(gateFrame, "", GATE_BUTTON_MIN_WIDTH)
  for _, button in ipairs({ gateFrame.yes, gateFrame.no }) do button:SetHeight(GATE_BUTTON_HEIGHT) end
  -- (each button answers the step it was drawn for: the step's own onYes / onNo, then every open page follows)
  local function Answer(answer, context)
    local step = gateFrame.step
    if step and step[answer] then Core.SafeCall(step.module, context, step[answer]) end
    ReloadOpenPages()
    Options.ShowSetupHome()
  end
  gateFrame.yes:SetScript("OnClick", function() Answer("onYes", "going on with the setup") end)
  gateFrame.no:SetScript("OnClick", function() Answer("onNo", "skipping a setup step") end)
  gateFrame.checkRows = {}
  page.gateFrame = gateFrame
  return gateFrame
end

-- A step's checkbox row (made the first time it's needed): the box, then its label
local function CheckRow(gateFrame, index)
  local row = gateFrame.checkRows[index]
  if row then return row end
  row = CreateFrame("Frame", nil, gateFrame)
  row:SetSize(GATE_CHECK_WIDTH, GATE_CHECK_ROW)
  row.box = Core.UI.Checkbox(row, nil, nil)
  row.box:SetPoint("LEFT", row, "LEFT", 0, 0)
  row.label = Core.Theme.Text(row:CreateFontString(nil, "ARTWORK"), "text")
  row.label:SetPoint("LEFT", row.box, "RIGHT", 8, 0)
  row.box:SetScript("OnClick", function(box)
    local entry = row.entry
    if entry and entry.set then
      Core.SafeCall(gateFrame.step and gateFrame.step.module, "changing a setup choice", entry.set,
        box:GetChecked() and true or false)
      ReloadOpenPages() -- (the step again: a box that turns another off, and the text that says what changes)
    end
  end)
  gateFrame.checkRows[index] = row
  return row
end

local function LabelWidth(button)
  return tonumber(button.GetTextWidth and button:GetTextWidth()) or 0
end

local function TextHeight(fontString)
  return tonumber(fontString.GetStringHeight and fontString:GetStringHeight()) or 0
end

-- The step's two answers (or its one): their labels, and both buttons the same size, as wide as the longer label
-- needs. With one button there is nothing to pick between, so the "pick one" line goes too.
local function ShowAnswers(gateFrame, step, hasNo)
  gateFrame.yes:SetText(step.yes or YES or "Yes")
  gateFrame.no:SetText(hasNo and (step.no or NO or "No") or "")
  gateFrame.no:SetShown(hasNo)
  gateFrame.pickOne:SetShown(hasNo)
  local width = math.max(GATE_BUTTON_MIN_WIDTH, LabelWidth(gateFrame.yes) + GATE_LABEL_ROOM,
    hasNo and (LabelWidth(gateFrame.no) + GATE_LABEL_ROOM) or 0)
  gateFrame.yes:SetWidth(width)
  gateFrame.no:SetWidth(width)
end

-- The step's checkboxes (if it has some) sit between its text and the buttons, in one column with no indent, under
-- their heading when the step has one. Returns the last thing placed (what the buttons go under) and the height the
-- heading and the rows take.
local function ShowChecks(gateFrame, step)
  local entries = step.checks and Core.SafeCall(step.module, "showing a setup step's choices", step.checks) or {}
  local checksTitle = #entries > 0 and step.checksTitle
    and Core.SafeCall(step.module, "showing a setup step's choices", step.checksTitle) or nil
  if checksTitle == "" then checksTitle = nil end
  local checksHeight, above = 0, gateFrame.text
  gateFrame.checksTitle:ClearAllPoints()
  if checksTitle then
    gateFrame.checksTitle:SetText(checksTitle)
    gateFrame.checksTitle:SetPoint("TOP", gateFrame.text, "BOTTOM", 0, -GATE_CHECK_GAP)
    above = gateFrame.checksTitle
    checksHeight = GATE_CHECK_GAP + (tonumber(gateFrame.checksTitle:GetStringHeight()) or 0)
  end
  gateFrame.checksTitle:SetShown(checksTitle ~= nil)
  for index, entry in ipairs(entries) do
    local row = CheckRow(gateFrame, index)
    row.entry = nil
    row:ClearAllPoints()
    local gap = index > 1 and 0 or (checksTitle and GATE_CHECKS_TITLE_GAP or GATE_CHECK_GAP)
    row:SetPoint("TOP", above, "BOTTOM", 0, -gap)
    row.label:SetText(entry.label or "")
    row.box:SetChecked(entry.isOn and true or false)
    local enabled = entry.enabled ~= false
    if row.box.SetEnabled then row.box:SetEnabled(enabled) end
    row:SetAlpha(enabled and 1 or GATE_CHECK_OFF_ALPHA)
    row.entry = entry
    row:Show()
    above = row
    checksHeight = checksHeight + GATE_CHECK_ROW + gap
  end
  for index = #entries + 1, #gateFrame.checkRows do gateFrame.checkRows[index]:Hide() end
  return above, checksHeight
end

-- The "pick one" line under `above` and the two buttons side by side under it, or the one button centered
local function PlaceAnswers(gateFrame, above, hasNo)
  gateFrame.pickOne:ClearAllPoints()
  gateFrame.pickOne:SetPoint("TOP", above, "BOTTOM", 0, -GATE_PICK_ONE_GAP)
  local below = hasNo and gateFrame.pickOne or above
  gateFrame.yes:ClearAllPoints()
  gateFrame.no:ClearAllPoints()
  if hasNo then
    gateFrame.yes:SetPoint("TOPRIGHT", below, "BOTTOM", -GATE_BUTTON_GAP / 2, -GATE_BUTTONS_GAP)
    gateFrame.no:SetPoint("TOPLEFT", below, "BOTTOM", GATE_BUTTON_GAP / 2, -GATE_BUTTONS_GAP)
  else
    gateFrame.yes:SetPoint("TOP", below, "BOTTOM", 0, -GATE_PICK_ONE_GAP)
  end
end

-- The line under the buttons, when the step has one (the Preferred step: your setup is backed up first), centered
-- under the pair (the middle of the gap right of Yes) or under Yes alone. Returns whether the step has one.
local function ShowFooter(gateFrame, step, hasNo)
  local footer = step.footer and Core.SafeCall(step.module, "showing a setup step", step.footer) or nil
  if footer == "" then footer = nil end
  gateFrame.footer:ClearAllPoints()
  if footer then
    gateFrame.footer:SetText(footer)
    if hasNo then
      gateFrame.footer:SetPoint("TOP", gateFrame.yes, "BOTTOMRIGHT", GATE_BUTTON_GAP / 2, -GATE_FOOTER_GAP)
    else
      gateFrame.footer:SetPoint("TOP", gateFrame.yes, "BOTTOM", 0, -GATE_FOOTER_GAP)
    end
  end
  gateFrame.footer:SetShown(footer ~= nil)
  return footer ~= nil
end

-- Shows the setup step that's up in place of the page's settings (not on the page that step sends you to).
-- Returns whether it did.
local function ShowGate(page)
  local step = CurrentStep()
  if not step or step.page == page then
    if page.gateFrame then page.gateFrame:Hide() end
    page.scroll:Show()
    return false
  end
  local gateFrame = GateFrame(page)
  gateFrame.step = step
  -- (the title is the one gold thing on a step: the buttons stay plain, so neither answer is pushed on the player)
  gateFrame.title:SetText(step.title or "")
  gateFrame.title:SetTextColor(Options.RGB("key"))
  gateFrame.text:SetText((step.text and Core.SafeCall(step.module, "showing a setup step", step.text)) or "")
  local hasNo = step.no ~= false
  ShowAnswers(gateFrame, step, hasNo)
  local above, checksHeight = ShowChecks(gateFrame, step)
  PlaceAnswers(gateFrame, above, hasNo)
  local hasFooter = ShowFooter(gateFrame, step, hasNo)
  -- The block is as tall as what's in it: title, text, the checkboxes, the "pick one" line (when shown), the
  -- buttons, the footer
  local height = TextHeight(gateFrame.title) + GATE_TITLE_GAP + TextHeight(gateFrame.text) + checksHeight
    + GATE_BUTTON_HEIGHT
  if hasNo then
    height = height + GATE_PICK_ONE_GAP + TextHeight(gateFrame.pickOne) + GATE_BUTTONS_GAP
  else
    height = height + GATE_PICK_ONE_GAP -- (one button sits this far under the text)
  end
  if hasFooter then height = height + GATE_FOOTER_GAP + TextHeight(gateFrame.footer) end
  gateFrame.block:SetHeight(math.max(1, height))
  page.scroll:Hide()
  gateFrame:Show()
  return true
end

-- Fills every row with its saved value, then (next frame, once it's laid out) sizes the scroll area and the
-- section boxes to what's showing, so a long page never cuts off and a box follows what's in it. While the
-- question (Options.SetGate) is still asked, it shows that instead.
function Page:Reload()
  if ShowGate(self) then return end
  for _, row in ipairs(self.rows) do Safe(self, "showing its options", row.Load) end
  self:Relayout()
end

-- Re-fits the page and its boxes next frame: for a page that moves its own things around (adds a row, ...)
function Page:Relayout()
  if C_Timer then C_Timer.After(0, function() Safe(self, "laying out its options", self.FitHeight, self) end) end
end

-- Adds a row (anything with Load()); returns anchor so calls chain
---@param anchor RoboTools.Anchor
---@param row { Load: fun() }
---@return RoboTools.Anchor anchor
function Page:Add(anchor, row)
  self.rows[#self.rows + 1] = row
  return anchor
end

-- A row that only refreshes something when the page loads
---@param load fun()
function Page:Loader(load)
  self.rows[#self.rows + 1] = { Load = load }
end

