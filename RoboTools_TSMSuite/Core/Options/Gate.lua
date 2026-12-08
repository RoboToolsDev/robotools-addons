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
--     the step sends you to), module, checks = fn() -> { { label, isOn, set = fn(on), indent = true (a part of
--     the row above), enabled = false (grayed, can't be clicked) }, ... } (a list of checkboxes drawn between the
--     text and the buttons, each saving as it's clicked; the step is drawn again after a click, so one box can
--     change another and the text) }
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
local GATE_CHECK_INDENT = 24 -- a part's row (RT Group Picker under RT Bags), right of the row above
local GATE_CHECK_OFF_ALPHA = 0.4 -- a row that can't be ticked now

-- After an answer: every page that's open shows what it should now (the question or its settings)
local function ReloadOpenPages()
  for _, page in ipairs(Options.pages) do
    if page.outer:IsShown() then page:Reload() end
  end
end
Options.ReloadOpenPages = ReloadOpenPages -- (a page's own "Done" button for a setup step calls it)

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
  gateFrame.text:SetPoint("TOP", gateFrame.title, "BOTTOM", 0, -18)
  gateFrame.text:SetWidth(GATE_TEXT_WIDTH)
  gateFrame.text:SetJustifyH("LEFT")
  gateFrame.text:SetSpacing(3)
  gateFrame.pickOne = Core.Theme.Text(gateFrame:CreateFontString(nil, "ARTWORK"), "header")
  gateFrame.pickOne:SetPoint("TOP", gateFrame.text, "BOTTOM", 0, -22)
  gateFrame.pickOne:SetText(GATE_PICK_ONE)
  gateFrame.yes = Options.SmallButton(gateFrame, "", GATE_BUTTON_MIN_WIDTH)
  gateFrame.no = Options.SmallButton(gateFrame, "", GATE_BUTTON_MIN_WIDTH)
  for _, button in ipairs({ gateFrame.yes, gateFrame.no }) do button:SetHeight(GATE_BUTTON_HEIGHT) end
  -- (each button answers the step it was drawn for)
  gateFrame.yes:SetScript("OnClick", function(button)
    local step = button:GetParent().step
    if step and step.onYes then Core.SafeCall(step.module, "going on with the setup", step.onYes) end
    ReloadOpenPages()
  end)
  gateFrame.no:SetScript("OnClick", function(button)
    local step = button:GetParent().step
    if step and step.onNo then Core.SafeCall(step.module, "skipping a setup step", step.onNo) end
    ReloadOpenPages()
  end)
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

-- Shows the setup step that's up in place of the page's settings (not on the page that step sends you to).
-- Returns whether it did.
local function ShowGate(page)
  local step = Options.gate and Core.SafeCall(nil, "checking the setup", Options.gate)
  if type(step) ~= "table" or step.page == page then
    if page.gateFrame then page.gateFrame:Hide() end
    page.scroll:Show()
    return false
  end
  local gateFrame = GateFrame(page)
  gateFrame.step = step
  gateFrame.title:SetText(step.title or "")
  gateFrame.text:SetText((step.text and Core.SafeCall(step.module, "showing a setup step", step.text)) or "")
  gateFrame.yes:SetText(step.yes or YES or "Yes")
  local hasNo = step.no ~= false
  gateFrame.no:SetText(hasNo and (step.no or NO or "No") or "")
  gateFrame.no:SetShown(hasNo)
  gateFrame.pickOne:SetShown(hasNo) -- (one button: nothing to pick between)
  -- Both buttons the same size, as wide as the longer label needs, centered side by side (or one, centered)
  local function LabelWidth(button)
    return tonumber(button.GetTextWidth and button:GetTextWidth()) or 0
  end
  local width = math.max(GATE_BUTTON_MIN_WIDTH, LabelWidth(gateFrame.yes) + GATE_LABEL_ROOM,
    hasNo and (LabelWidth(gateFrame.no) + GATE_LABEL_ROOM) or 0)
  gateFrame.yes:SetWidth(width)
  gateFrame.no:SetWidth(width)
  -- The step's checkboxes (if it has some) sit between its text and the buttons
  local entries = step.checks and Core.SafeCall(step.module, "showing a setup step's choices", step.checks) or {}
  local checksHeight, above = 0, gateFrame.text
  for index, entry in ipairs(entries) do
    local row = CheckRow(gateFrame, index)
    row.entry = nil
    row:ClearAllPoints()
    row:SetPoint("TOP", above, "BOTTOM", entry.indent and GATE_CHECK_INDENT or 0, index == 1 and -GATE_CHECK_GAP or 0)
    if index > 1 and entries[index - 1].indent then -- (the row above was pushed right: line back up with the rest)
      row:ClearAllPoints()
      row:SetPoint("TOP", above, "BOTTOM", entry.indent and 0 or -GATE_CHECK_INDENT, 0)
    end
    row.label:SetText(entry.label or "")
    row.box:SetChecked(entry.isOn and true or false)
    local enabled = entry.enabled ~= false
    if row.box.SetEnabled then row.box:SetEnabled(enabled) end
    row:SetAlpha(enabled and 1 or GATE_CHECK_OFF_ALPHA)
    row.entry = entry
    row:Show()
    above = row
    checksHeight = checksHeight + GATE_CHECK_ROW + (index == 1 and GATE_CHECK_GAP or 0)
  end
  for index = #entries + 1, #gateFrame.checkRows do gateFrame.checkRows[index]:Hide() end
  gateFrame.pickOne:ClearAllPoints()
  gateFrame.pickOne:SetPoint("TOP", above, "BOTTOM", 0, -22)
  local below = hasNo and gateFrame.pickOne or above
  gateFrame.yes:ClearAllPoints()
  gateFrame.no:ClearAllPoints()
  if hasNo then
    gateFrame.yes:SetPoint("TOPRIGHT", below, "BOTTOM", -GATE_BUTTON_GAP / 2, -14)
    gateFrame.no:SetPoint("TOPLEFT", below, "BOTTOM", GATE_BUTTON_GAP / 2, -14)
  else
    gateFrame.yes:SetPoint("TOP", below, "BOTTOM", 0, -22)
  end
  -- (both glow the same: neither answer is pushed on the player)
  Options.Glow(gateFrame.yes, true)
  Options.Glow(gateFrame.no, hasNo)
  -- The block is as tall as what's in it: title, text, the "pick one" line (when shown), the buttons
  local function TextHeight(fontString)
    return tonumber(fontString.GetStringHeight and fontString:GetStringHeight()) or 0
  end
  local height = TextHeight(gateFrame.title) + GATE_TITLE_GAP + TextHeight(gateFrame.text) + checksHeight
    + GATE_BUTTON_HEIGHT
  if hasNo then
    height = height + GATE_PICK_ONE_GAP + TextHeight(gateFrame.pickOne) + GATE_BUTTONS_GAP
  else
    height = height + GATE_PICK_ONE_GAP -- (one button sits this far under the text)
  end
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

