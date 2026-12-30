-- The settings pages: a page's rows (tips, text, notes, headers, groups, and the edit, info, check and slider rows)

local _, ns = ...
local Core = ns.Core
local UI, Options = Core.UI, Core.Options
local Page, RunSafely = Options.Page, Options.RunSafely
local SECTION, GROUP = Options.SECTION, Options.GROUP
local CreateSectionBox, AddPickArrow = Options.CreateSectionBox, Options.AddPickArrow

local TEXT_WIDTH = 600 -- a paragraph's, unless its caller says otherwise
local BUTTON_TEXT_PAD = 12 -- each side of a fitted button's text
-- The columns of a row's label, control and status, so rows line up down the page
local LABEL_WIDTH, CONTROL_WIDTH, STATUS_WIDTH = 170, 180, 240
local PICK_ARROW_ROOM = 22 -- at a text box's right end, for its pick arrow
local HEADER_GAP = -16 -- above a section's or a group's header, unless told
local HOW_TO_GAP = -8 -- between two of a how-to's bullets
local CHECKBOX_ROW = UI.CHECKBOX_SIZE + 4 -- the box and a little air

Options.LABEL_WIDTH, Options.CONTROL_WIDTH = LABEL_WIDTH, CONTROL_WIDTH
Options.PICK_ARROW_ROOM = PICK_ARROW_ROOM -- a module's own box with a pick arrow keeps the same room
Options.SECTION_SPACE = SECTION.space -- the extra room to leave above a header a page places itself
Options.CHECKBOX_ROW = CHECKBOX_ROW -- the Enable row on a module's page is as tall

--- Widen a button to fit its text, never under minWidth
---@param button Button
---@param minWidth number
function Options.FitButton(button, minWidth)
  local textWidth = button.label and tonumber(button.label:GetStringWidth()) or 0
  button:SetWidth(math.max(minWidth, textWidth + 2 * BUTTON_TEXT_PAD))
end

--- Add a hover tip to a frame, beside anchor when given. isData keeps it when help tooltips are off
---@param frame Frame
---@param title string|(fun(): string|nil)|nil
---@param text string|(fun(): string)|nil
---@param M RoboTools.Module
---@param anchor Frame|nil
---@param isData boolean|(fun(): boolean)|nil
function Options.AddTip(frame, title, text, M, anchor, isData)
  UI.AddTip(
    frame,
    { title = title, text = text, module = M, context = "showing a setting's tip", anchor = anchor, data = isData }
  )
end

--- Give a row's control its dev tooltip lines: the setting's saved key and its value now
local function TagSetting(control, savedKey, getter)
  UI.AddDevFields(control, function()
    return { { "Saves to", savedKey or "(not named)" }, { "Value", tostring(getter()) } }
  end)
end

--- Add a hover tip to a text on the page. A title that only repeats the text is left out
---@param fontString FontString
---@param title string|nil
---@param text string|(fun(): string)|nil
---@param anchor Frame|nil
---@param isData boolean|(fun(): boolean)|nil
---@return Frame hoverArea
function Page:AddTextTip(fontString, title, text, anchor, isData)
  local hoverArea = CreateFrame("Frame", nil, self.panel)
  hoverArea:SetAllPoints(fontString)
  fontString.rtTipHover = hoverArea -- the name UI.AddTip gives a bare text's hover frame
  local function GetTitle()
    if title ~= fontString:GetText() then
      return title
    end
  end

  Options.AddTip(hoverArea, GetTitle, text, self.M, anchor, isData)
  return hoverArea
end

--- Add text under anchor. gap is a negative number, -6 unless given
---@param anchor RoboTools.Anchor
---@param text string
---@param role RoboTools.TextRole|nil
---@param gap number|nil
---@param width number|nil
---@return FontString
function Page:AddText(anchor, text, role, gap, width)
  local fontString = Core.Theme.StyleText(self.panel:CreateFontString(nil, "ARTWORK"), role or "text")
  fontString:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, gap or -6)
  fontString:SetWidth(width or TEXT_WIDTH)
  fontString:SetJustifyH("LEFT")
  fontString:SetText(text or "")
  return fontString
end

--- Make a note's parts: the frame, the tinted strip and its bar, and the words
local function CreateNoteParts(parent, width, barWidth)
  local note = CreateFrame("Frame", nil, parent)
  note:SetSize(width, 1)

  note.fill = note:CreateTexture(nil, "BACKGROUND")
  note.fill:SetAllPoints()

  note.bar = note:CreateTexture(nil, "BORDER")
  note.bar:SetPoint("TOPLEFT", note, "TOPLEFT", 0, 0)
  note.bar:SetPoint("BOTTOMLEFT", note, "BOTTOMLEFT", 0, 0)
  note.bar:SetWidth(barWidth)

  note.text = Core.Theme.StyleText(note:CreateFontString(nil, "ARTWORK"), "text")
  note.text:SetJustifyH("LEFT")
  return note
end

--- Make a note. Fill it with note:Set(text, state): "good", "warn", "bad" or nil for plain. Empty, it folds to 1 px
---@param parent Frame
---@param width number|nil
---@return Frame note
function Options.CreateNote(parent, width)
  local NOTE = Core.Theme.NOTE
  width = width or TEXT_WIDTH
  local note = CreateNoteParts(parent, width, NOTE.bar)

  function note:Set(text, state)
    text = text or ""
    local inset = state and NOTE.bar + NOTE.pad or 0 -- the words' left edge
    local pad = state and NOTE.pad or 0

    self.text:ClearAllPoints()
    self.text:SetPoint("TOPLEFT", self, "TOPLEFT", inset, -pad)
    self.text:SetWidth(width - inset - pad)
    self.text:SetText(text)
    self.state = state

    local isStriped = state ~= nil and text ~= ""
    if isStriped then
      local r, g, b = Options.GetRGB(state)
      self.bar:SetColorTexture(r, g, b, 1)
      self.fill:SetColorTexture(r, g, b, NOTE.fillAlpha)
    end

    self.bar:SetShown(isStriped)
    self.fill:SetShown(isStriped)

    local height = 1
    if text ~= "" then
      height = math.max(1, (tonumber(self.text:GetStringHeight()) or 0) + 2 * pad)
    end

    self:SetHeight(height)
    if self.Place then
      self:Place(text == "")
    end
  end

  note:Set("")
  return note
end

--- Add a state note under anchor. gap is a negative number, -6 unless given, and folds away with an empty note
---@param anchor RoboTools.Anchor
---@param text string|nil
---@param state "good"|"warn"|"bad"|nil
---@param gap number|nil
---@param width number|nil
---@return Frame note
function Page:AddNote(anchor, text, state, gap, width)
  local note = Options.CreateNote(self.panel, width)
  function note:Place(isFolded)
    self:ClearAllPoints()
    self:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, isFolded and 0 or (gap or -6))
  end

  note:Set(text, state)
  return note
end

--- Put the page's Enable row just above its first section. Returns what that section goes under
local function PlaceEnableRow(page, anchor)
  local row = page.enableRow
  if not row or page.enablePlaced then
    return anchor
  end

  page.enablePlaced = true
  row:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -8)
  return row
end

--- Put the Enable row under anchor, for a page with no sections
---@param anchor RoboTools.Anchor
---@return RoboTools.Anchor
function Page:AddEnableRow(anchor)
  return PlaceEnableRow(self, anchor)
end

--- Add a module page's how-to, a bullet for each line. The lines come without their "- "
---@param anchor RoboTools.Anchor
---@param lines string[]
---@return FontString
function Page:AddHowToUse(anchor, lines)
  anchor = self:AddHeader(anchor, Options.HOW_TO_USE)
  for index, line in ipairs(lines) do
    anchor = self:AddText(anchor, "- " .. line, nil, index == 1 and -6 or HOW_TO_GAP)
  end
  return anchor
end

--- Start a section, down to the next header. It gets a box, or in a group a line between it and the one before
---@param anchor RoboTools.Anchor
---@param text string
---@param gap number|nil
---@return FontString header
function Page:AddHeader(anchor, text, gap)
  anchor = PlaceEnableRow(self, anchor)
  local group = self.openGroup
  local header = Core.Theme.StyleText(self.panel:CreateFontString(nil, "ARTWORK"), "header")

  -- A group's first header steps in, and everything after chains from it
  local indent = 0
  if group and anchor == group.header then
    indent = GROUP.indent
  end

  local place = { anchor = anchor, x = indent, y = (gap or HEADER_GAP) - SECTION.space }
  header:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", place.x, place.y)
  header:SetText(text)
  return self:AddSection(header, place)
end

--- Start a section at this header. place is where Page:AddHeader hung it, or nil for one the page placed itself
---@param header FontString
---@param place table|nil
---@return FontString header
function Page:AddSection(header, place)
  self.sections = self.sections or {}
  local section = { header = header, box = CreateSectionBox(self.panel), group = self.openGroup, place = place }
  self.sections[#self.sections + 1] = section
  -- What a step of the tour can light: a group, or a section outside one
  if not section.group then
    self.units = self.units or {}
    self.units[#self.units + 1] = section
  end

  return header
end

--- Start a group: a bigger box around the sections that follow, up to Page:EndGroup
---@param anchor RoboTools.Anchor
---@param text string
---@param gap number|nil
---@return FontString header
function Page:StartGroup(anchor, text, gap)
  anchor = PlaceEnableRow(self, anchor)

  local header = Core.Theme.StyleText(self.panel:CreateFontString(nil, "ARTWORK"), "title")
  local place = { anchor = anchor, x = 0, y = (gap or HEADER_GAP) - SECTION.space - GROUP.space }
  header:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", place.x, place.y)
  header:SetText(text)

  local group = { header = header, box = CreateSectionBox(self.panel, GROUP.edgeAlpha), isGroup = true, place = place }
  self.groups = self.groups or {}
  self.groups[#self.groups + 1] = group

  self.units = self.units or {}
  self.units[#self.units + 1] = group
  self.openGroup = group
  return header
end

--- End the open group. Returns an anchor back at the page's own left edge
---@param anchor RoboTools.Anchor
---@return RoboTools.Anchor
function Page:EndGroup(anchor)
  local group = self.openGroup
  self.openGroup = nil
  if not group or anchor == group.header then
    return anchor
  end

  local marker = self:AddMarker(anchor, -GROUP.indent, 0) -- back out of the group's indent
  marker.rtAnchorOnly = true -- no height of its own, so a hidden last part doesn't keep its room
  return marker
end

--- Add an unseen 1px frame for the next thing to anchor to. Without an anchor, the page places it
---@param anchor RoboTools.Anchor|nil
---@param x number|nil
---@param y number|nil
---@return Frame marker
function Page:AddMarker(anchor, x, y)
  local marker = CreateFrame("Frame", nil, self.panel)
  marker:SetSize(1, 1)
  if anchor then
    marker:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", x or 0, y or 0)
  end

  return marker
end

--- Set a row's status text, green when it's ok and red when it isn't
---@param status FontString
---@param ok boolean
---@param text string|nil
function Options.SetCheckStatus(status, ok, text)
  status:SetText(text or "")
  status:SetTextColor(Options.GetRGB(ok and "good" or "bad"))
end

--- Make the button beside an edit row's box. A click runs spec.onClick, then loads the row again
local function CreateRowButton(page, box, label, spec, row)
  local button = Options.CreateSmallButton(page.panel, spec.text, spec.width)
  UI.SetDevName(button, spec.text .. " " .. label)
  button:SetPoint("LEFT", box, "RIGHT", 10, 0)
  if spec.tip then
    Options.AddTip(button, nil, spec.tip, page.M)
  end

  button:SetScript("OnClick", function()
    RunSafely(page, spec.text .. " " .. label, spec.onClick)
    row.Load()
    RunSafely(page, "applying " .. label, page.onChange)
  end)

  function button.Refresh(isRowShown)
    button:SetShown(isRowShown and RunSafely(page, "checking " .. label, spec.shown) and true or false)
  end

  return button
end

--- Make an edit row's label, blank in a list whose columns say what they are
local function CreateEditLabel(panel, anchor, label, layout)
  local text = Core.Theme.StyleText(panel:CreateFontString(nil, "ARTWORK"), "text")
  text:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -10)
  text:SetWidth(layout and layout.labelWidth or LABEL_WIDTH)
  text:SetJustifyH("LEFT")

  if layout and layout.hideLabel then
    label = ""
  end

  text:SetText(label)
  return text
end

--- Put a row's status under its box, or after the box and its button
local function PlaceStatus(status, box, button, layout)
  if layout and layout.statusBelow then
    status:SetPoint("TOPLEFT", box, "BOTTOMLEFT", 2, -2)
    status:SetWidth((layout.width or CONTROL_WIDTH) + STATUS_WIDTH / 2)
  else
    status:SetPoint("LEFT", button or box, "RIGHT", 10, 0)
    status:SetWidth(STATUS_WIDTH - (button and layout.button.width + 10 or 0))
  end

  status:SetJustifyH("LEFT")
end

--[[
  Put a pick arrow inside a row's box, so the player can type too.
  Returns the arrow, and what hides it while its list has nothing to show
]]
local function AddRowPickArrow(page, row, choices, tip, layout)
  local box = row.box
  local arrow = AddPickArrow(box, choices, function(choice)
    box:SetText(choice)
    row.SaveTyped()
  end, page.M, layout and layout.pickHint)

  box:SetTextInsets(6, PICK_ARROW_ROOM, 0, 0)
  if tip then
    Options.AddTip(arrow, nil, tip, page.M, box)
  end

  local function RefreshPickArrow()
    local hasPickHint = layout and layout.pickHint ~= nil
    arrow:SetShown(hasPickHint or #(Core.RunSafely(page.M, "listing the choices", choices) or {}) > 0)
  end

  return arrow, RefreshPickArrow
end

--- Give an edit row its SetShown, which shows or hides the whole row. parts: its label, status and pick arrow
local function AddShowToEditRow(row, parts)
  local box, button = row.box, row.button
  function row.SetShown(isShown)
    parts.label:SetShown(isShown)
    box:SetShown(isShown)
    parts.status:SetShown(isShown)
    if button then
      button.Refresh(isShown)
    end

    if box.hint then
      box.hint:SetShown(isShown and (box:GetText() or "") == "")
    end

    if parts.pickArrow then
      if isShown then
        parts.refreshPickArrow()
      else
        parts.pickArrow:SetShown(false)
      end
    end
  end
end

--- Give an edit row its Load, which shows the saved value and what goes with it
local function AddLoadToEditRow(row, parts, getter, check)
  local box, button = row.box, row.button
  function row.Load()
    box:SetText(getter() or "")
    if box.RefreshHint then
      box.RefreshHint()
    end

    box:SetCursorPosition(0)
    if check then
      check(parts.status)
    end

    if parts.refreshPickArrow then
      parts.refreshPickArrow()
    end

    if button then
      button.Refresh(true)
    end
  end
end

--- Give an edit row its saving, and make its box save on Enter or a click away
local function AddSaveToEditRow(page, row, label, getter, setter)
  local box = row.box
  function row.IsDirty()
    return strtrim(box:GetText() or "") ~= strtrim(getter() or "")
  end

  --- Save what's typed, if it changed, and show the saved value back
  function row.SaveTyped()
    if not row.IsDirty() then
      return
    end

    RunSafely(page, "saving " .. label, setter, box:GetText())
    row.Load()
    RunSafely(page, "applying " .. label, page.onChange)
  end

  box:SetScript("OnEnterPressed", function(self)
    row.SaveTyped()
    self:ClearFocus()
  end)

  box:SetScript("OnEscapePressed", function(self)
    row.Load() -- back to the saved value, so leaving the box saves nothing
    self:ClearFocus()
  end)

  box:SetScript("OnEditFocusLost", function() row.SaveTyped() end)
end

--[[
  Add a row with a label, a text box and a status text. Returns the label, to anchor the next row to
  layout.labelWidth, layout.width: the label's width and the box's
  layout.hideLabel: no label, for a list whose columns say what they are
  layout.statusBelow: the status goes under the box
  layout.hint, layout.pickHint: a gray hint in the empty box, and one under the pick arrow's choices
  layout.button: { text, width, tip, onClick(), shown() }, a button beside the box. shown is asked at each load
]]
---@param anchor RoboTools.Anchor
---@param label string
---@param getter fun(): string
---@param setter fun(text: string)
---@param check (fun(status: FontString))|nil
---@param tip string|nil
---@param choices (fun(): string[])|nil a pick arrow inside the box: picking one fills the box and saves it
---@param savedKey string|nil where the setting is kept, for the dev tooltip
---@param layout table|nil { labelWidth, statusBelow, hideLabel, pickHint, hint, width, button } (all optional)
function Page:AddEditRow(anchor, label, getter, setter, check, tip, choices, savedKey, layout)
  local panel = self.panel
  local text = CreateEditLabel(panel, anchor, label, layout)

  local box = UI.CreateTextBox(panel, layout and layout.width or CONTROL_WIDTH, nil, self.M)
  UI.SetDevName(box, label)
  TagSetting(box, savedKey, getter)
  box:SetPoint("LEFT", text, "RIGHT", 8, 0)
  if layout and layout.hint then
    UI.SetHint(box, layout.hint)
  end

  local row = { box = box } -- a page anchors what's under the row to the box, which is taller than the label
  local status = Core.Theme.StyleText(panel:CreateFontString(nil, "ARTWORK"), "text")
  local button = layout and layout.button and CreateRowButton(self, box, label, layout.button, row)
  row.button = button
  PlaceStatus(status, box, button, layout)

  local parts = { label = text, status = status }
  if choices then
    parts.pickArrow, parts.refreshPickArrow = AddRowPickArrow(self, row, choices, tip, layout)
  end

  AddShowToEditRow(row, parts)
  AddLoadToEditRow(row, parts, getter, check)
  AddSaveToEditRow(self, row, label, getter, setter)
  if tip then
    self:AddTextTip(text, nil, tip, box)
    Options.AddTip(box, nil, tip, self.M)
  end

  return self:AddRow(text, row)
end

--- Add a row with a value the player can't edit, lined up with the edit rows. fill runs each time the page loads
---@param anchor RoboTools.Anchor
---@param label string
---@param fill fun(value: FontString, status: FontString)
---@param tip string|(fun(): string)|nil
---@return RoboTools.Anchor
function Page:AddInfoRow(anchor, label, fill, tip)
  local panel = self.panel
  local text = Core.Theme.StyleText(panel:CreateFontString(nil, "ARTWORK"), "text")
  text:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -10)
  text:SetWidth(LABEL_WIDTH)
  text:SetJustifyH("LEFT")
  text:SetText(label)

  -- An edit box's text starts 6px inside the box, so the value starts there too
  local value = Core.Theme.StyleText(panel:CreateFontString(nil, "ARTWORK"), "text")
  value:SetPoint("LEFT", text, "RIGHT", 14, 0)
  value:SetWidth(CONTROL_WIDTH - 6)
  value:SetJustifyH("LEFT")
  value:SetWordWrap(false)

  local status = Core.Theme.StyleText(panel:CreateFontString(nil, "ARTWORK"), "text")
  status:SetPoint("LEFT", value, "RIGHT", 10, 0)
  status:SetWidth(STATUS_WIDTH)
  status:SetJustifyH("LEFT")

  -- With a tip, a cut value shows in full only when that tip doesn't, like with help tooltips off
  if tip then
    local hoverArea = CreateFrame("Frame", nil, panel)
    hoverArea:SetPoint("TOPLEFT", text, "TOPLEFT")
    hoverArea:SetPoint("BOTTOMRIGHT", status, "BOTTOMRIGHT")
    UI.AddTip(hoverArea, { text = tip, reveals = value, module = self.M, context = "showing a setting's tip" })
  else
    UI.AddTip(value, { kind = "reveal", module = self.M, context = "showing a setting's full value" })
  end

  local page = self
  return self:AddRow(text, {
    Load = function()
      RunSafely(page, "showing " .. label, fill, value, status)
    end,
  })
end

--- Add a check row's tip, on its box and on the label
local function AddCheckTip(page, checkbox, text, tip, getter)
  if type(tip) ~= "table" then
    local labelArea = page:AddTextTip(text, nil, tip)
    Options.AddTip(checkbox, nil, tip, page.M, labelArea)
    return
  end

  local function GetTitle()
    return Options.BuildToggleTitle(tip.toggles, getter())
  end
  local labelArea = CreateFrame("Frame", nil, page.panel)
  labelArea:SetAllPoints(text)
  text.rtTipHover = labelArea

  -- Both tips sit at the row's end, past the label, so neither covers the row
  Options.AddTip(labelArea, GetTitle, tip.text, page.M, nil, tip.data)
  Options.AddTip(checkbox, GetTitle, tip.text, page.M, labelArea, tip.data)
end

--- Add a checkbox that saves on click. A tip with toggles = "<thing>" says Enable or Disable by the box's state
---@param anchor RoboTools.Anchor
---@param label string
---@param getter fun(): boolean
---@param setter fun(isOn: boolean)
---@param after (fun())|nil
---@param tip string|(fun(): string)|{ toggles: string, text: string|fun(): string, data: fun(): boolean }|nil
---@param savedKey string|nil where the setting is kept, for the dev tooltip
---@return Frame holder
function Page:AddCheckRow(anchor, label, getter, setter, after, tip, savedKey)
  local panel = self.panel
  after = after or self.onChange
  local holder = CreateFrame("Frame", nil, panel)
  holder:SetSize(CHECKBOX_ROW, CHECKBOX_ROW)
  holder:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -4)
  local row = {}

  local checkbox = UI.CreateCheckbox(holder, nil, self.M)
  UI.SetDevName(checkbox, label)
  TagSetting(checkbox, savedKey, getter)
  checkbox:SetPoint("LEFT", holder, "LEFT", 0, 0)
  holder.check, holder.row = checkbox, row

  local text = Core.Theme.StyleText(panel:CreateFontString(nil, "ARTWORK"), "text")
  text:SetPoint("LEFT", checkbox, "RIGHT", 6, 0)
  text:SetText(label)
  holder.label = text

  local page = self
  function row.Load() checkbox:SetChecked(getter()) end

  if tip then
    AddCheckTip(page, checkbox, text, tip, getter)
  end

  checkbox:SetScript("OnClick", function(self)
    local isOn = self:GetChecked() and true or false
    RunSafely(page, "saving " .. label, function()
      setter(isOn)
      after()
    end)
  end)

  return self:AddRow(holder, row)
end

--- Add a row with a slider and its percent, saving as it moves
---@param anchor RoboTools.Anchor
---@param label string
---@param minValue number
---@param maxValue number
---@param step number
---@param getter fun(): number
---@param setter fun(value: number)
---@param after (fun())|nil
---@param tip string|nil
---@param savedKey string|nil where the setting is kept, for the dev tooltip
---@return RoboTools.Anchor
function Page:AddSliderRow(anchor, label, minValue, maxValue, step, getter, setter, after, tip, savedKey)
  local panel = self.panel
  after = after or self.onChange
  local row = {}
  local text = Core.Theme.StyleText(panel:CreateFontString(nil, "ARTWORK"), "text")
  text:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -12)
  text:SetWidth(LABEL_WIDTH)
  text:SetJustifyH("LEFT")
  text:SetText(label)

  local slider = UI.CreateSlider(panel, CONTROL_WIDTH, minValue, maxValue, step, self.M)
  UI.SetDevName(slider, label)
  TagSetting(slider, savedKey, getter)
  slider:SetPoint("LEFT", text, "RIGHT", 8, 0)

  local percentText = Core.Theme.StyleText(panel:CreateFontString(nil, "ARTWORK"), "header")
  percentText:SetPoint("LEFT", slider, "RIGHT", 10, 0)
  if tip then
    self:AddTextTip(text, nil, tip, percentText)
  end

  local function ShowPercent(value)
    percentText:SetText(("%d%%"):format(math.floor(value * 100 + 0.5)))
  end

  local isLoading, page = false, self -- isLoading: Load is setting the slider, so don't save it
  slider:SetScript("OnValueChanged", function(_, value)
    value = math.floor(value / step + 0.5) * step -- a drag can land between two steps
    ShowPercent(value)
    if isLoading then
      return
    end

    RunSafely(page, "saving " .. label, function()
      setter(value)
      after()
    end)
  end)

  function row.Load()
    isLoading = true
    slider:SetValue(getter())
    ShowPercent(getter())
    isLoading = false
  end

  text.row = row -- callers get the label back, and its row goes along on it
  return self:AddRow(text, row)
end
