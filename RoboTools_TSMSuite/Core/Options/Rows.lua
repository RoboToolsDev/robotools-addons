-- RoboToolsCore, front end: options pages, part of Options.lua: a page's rows (tips, text, headers and groups,
-- edit / info / check / slider rows, dropdown; the profile section is Options/Profiles.lua).

local _, ns = ...
local Core = ns.Core
local UI, Options = Core.UI, Core.Options
local Page, Safe = Options.Page, Options.Safe
local SECTION, GROUP = Options.SECTION, Options.GROUP
local SectionBox, PickArrow = Options.SectionBox, Options.PickArrow

local TEXT_WIDTH = 600 -- a paragraph on a page, unless its caller says otherwise
-- The columns every label + control + status row shares, so rows line up down the page
local LABEL_WIDTH, CONTROL_WIDTH, STATUS_WIDTH = 170, 180, 240
local PICK_ARROW_ROOM = 22 -- room kept at a text box's right end for its pick arrow (Page:EditRow's choices)
Options.PICK_ARROW_ROOM = PICK_ARROW_ROOM -- (a box of a module's own with Options.PickArrow keeps the same room)

-- A hover tooltip on a frame (help lives here, not in gray text on the page). title in the theme's gold (nil for
-- none: a settings row's tip never repeats its label), text in its text color; either may be a function, read each
-- time it shows. M = the page's module, for error messages. anchor = the frame it sits beside (default frame): a
-- settings row's tips sit at the row's end, so they never cover the row's own box.
---@param frame Frame
---@param title string|(fun(): string|nil)|nil
---@param text string|(fun(): string)|nil
---@param M RoboTools.Module
---@param anchor Frame|nil
function Options.AddTip(frame, title, text, M, anchor)
  UI.AddTip(frame, { title = title, text = text, module = M, context = "showing a setting's tip", anchor = anchor })
end

-- The dev tooltip's lines for a settings row's control (checkbox, text box, slider): the setting's saved key and
-- its value right now. savedKey = where it's kept, in words a dev can find ("profile.alts.banker"); nil says it
-- isn't named.
local function TagSetting(control, savedKey, getter)
  UI.AddDevFields(control, function()
    return { { "Saves to", savedKey or "(not named)" }, { "Value", tostring(getter()) } }
  end)
end

-- A see-through frame over a font string, so hovering the text shows a tooltip. A title that only repeats the
-- text is left out. anchor = the frame the tip sits beside (default: the text).
---@param fontString FontString
---@param title string|nil
---@param text string|(fun(): string)|nil
---@param anchor Frame|nil
---@return Frame hoverArea
function Page:TipOver(fontString, title, text, anchor)
  local hoverArea = CreateFrame("Frame", nil, self.panel)
  hoverArea:SetAllPoints(fontString)
  fontString.rtTipHover = hoverArea -- (as UI.AddTip names a bare text's hover frame)
  local function Title() if title ~= fontString:GetText() then return title end end
  Options.AddTip(hoverArea, Title, text, self.M, anchor)
  return hoverArea
end

-- Text under anchor. role is how it's styled (a Theme text role; default "text", the page's normal text; "header"
-- is the gold one), gap (the space under anchor, a negative number) to -6, width to TEXT_WIDTH.
---@param anchor RoboTools.Anchor
---@param text string
---@param role RoboTools.TextRole|nil
---@param gap number|nil
---@param width number|nil
---@return FontString
function Page:Text(anchor, text, role, gap, width)
  local fontString = Core.Theme.Text(self.panel:CreateFontString(nil, "ARTWORK"), role or "text")
  fontString:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, gap or -6)
  fontString:SetWidth(width or TEXT_WIDTH)
  fontString:SetJustifyH("LEFT")
  fontString:SetText(text or "")
  return fontString
end

-- A state note (ui-design.md, "Colors"): `text`-colored words on a strip tinted with the state's color and a bar of
-- that color on its left (Theme.NOTE), so a note never reads as a gold section header. Options.Note(parent, width)
-- makes one on any frame (a setup step's box); Page:Note puts one under anchor on a page. note:Set(text, state):
-- state "good" / "warn" / "bad" (Options.COLORS), or nil for a plain line (no strip, the words at the page's edge,
-- like Page:Text); empty text folds it to 1 px, so what hangs under it moves up. note.text is its FontString (a
-- hover over it: Page:TipOver(note.text, ...)).
---@param parent Frame
---@param width number|nil
---@return Frame note
function Options.Note(parent, width)
  local NOTE = Core.Theme.NOTE
  width = width or TEXT_WIDTH
  local note = CreateFrame("Frame", nil, parent)
  note:SetSize(width, 1)
  note.fill = note:CreateTexture(nil, "BACKGROUND")
  note.fill:SetAllPoints()
  note.bar = note:CreateTexture(nil, "BORDER")
  note.bar:SetPoint("TOPLEFT", note, "TOPLEFT", 0, 0)
  note.bar:SetPoint("BOTTOMLEFT", note, "BOTTOMLEFT", 0, 0)
  note.bar:SetWidth(NOTE.bar)
  note.text = Core.Theme.Text(note:CreateFontString(nil, "ARTWORK"), "text")
  note.text:SetJustifyH("LEFT")
  function note:Set(text, state)
    text = text or ""
    local inset = state and NOTE.bar + NOTE.pad or 0 -- (the words' left edge; the strip's top and bottom: NOTE.pad)
    local pad = state and NOTE.pad or 0
    self.text:ClearAllPoints()
    self.text:SetPoint("TOPLEFT", self, "TOPLEFT", inset, -pad)
    self.text:SetWidth(width - inset - pad)
    self.text:SetText(text)
    self.state = state
    local striped = state ~= nil and text ~= ""
    if striped then
      local r, g, b = Options.RGB(state)
      self.bar:SetColorTexture(r, g, b, 1)
      self.fill:SetColorTexture(r, g, b, NOTE.fillAlpha)
    end
    self.bar:SetShown(striped)
    self.fill:SetShown(striped)
    local height = 1
    if text ~= "" then height = math.max(1, (tonumber(self.text:GetStringHeight()) or 0) + 2 * pad) end
    self:SetHeight(height)
    if self.Place then self:Place(text == "") end
  end
  note:Set("")
  return note
end

-- A state note under anchor (Options.Note), gap (negative) to -6 like Page:Text, text and state to start with.
-- Folded (empty) it drops its gap too, so what hangs under it sits where it would without the note.
---@param anchor RoboTools.Anchor
---@param text string|nil
---@param state "good"|"warn"|"bad"|nil
---@param gap number|nil
---@param width number|nil
---@return Frame note
function Page:Note(anchor, text, state, gap, width)
  local note = Options.Note(self.panel, width)
  function note:Place(folded)
    self:ClearAllPoints()
    self:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, folded and 0 or (gap or -6))
  end
  note:Set(text, state)
  return note
end

-- The page's Enable row (Options.EnableRow) sits under the title and description, just above the first
-- section: the first header or group goes under it. Returns the anchor to put that header under.
local function PlaceEnableRow(page, anchor)
  local row = page.enableRow
  if not row or page.enablePlaced then return anchor end
  page.enablePlaced = true
  row:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -8)
  return row
end

-- For a page with no sections (a turned-off module's): puts the Enable row under anchor. Returns what to
-- anchor the next thing under.
---@param anchor RoboTools.Anchor
---@return RoboTools.Anchor
function Page:EnableUnder(anchor)
  return PlaceEnableRow(self, anchor)
end

local HEADER_GAP = -16 -- the space a section's or group's header leaves under what's above it, unless told

local HOW_TO_GAP = -8 -- the air between two of a how-to's bullets

-- A module page's how-to: its own section under the one title every page shares (Options.HOW_TO_USE), then one
-- bullet per line with air between them. lines = the bullets' words, without the "- ". Returns the last bullet.
---@param anchor RoboTools.Anchor
---@param lines string[]
---@return FontString
function Page:HowToUse(anchor, lines)
  anchor = self:Header(anchor, Options.HOW_TO_USE)
  for index, line in ipairs(lines) do
    anchor = self:Text(anchor, "- " .. line, nil, index == 1 and -6 or HOW_TO_GAP)
  end
  return anchor
end

-- A section's header. Everything from here to the next header is that section and gets a box around it
-- (Page:LayoutSections), so every page is laid out in the same boxed sections. gap = the space under anchor.
-- Inside a group (Page:Group), its first header steps in by GROUP.indent; everything after chains from there.
---@param anchor RoboTools.Anchor
---@param text string
---@param gap number|nil
---@return FontString header
function Page:Header(anchor, text, gap)
  anchor = PlaceEnableRow(self, anchor)
  local group = self.openGroup
  local header = Core.Theme.Text(self.panel:CreateFontString(nil, "ARTWORK"), "header")
  header.rtPlace = { anchor = anchor, x = (group and anchor == group.header) and GROUP.indent or 0,
    y = (gap or HEADER_GAP) - SECTION.space } -- (the guided setup's room for Continue moves it down from here)
  header:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", header.rtPlace.x, header.rtPlace.y)
  header:SetText(text)
  return self:AddSection(header)
end

-- A header a page places itself (inside a frame that lays itself out, like RT Tooltip's line editor) that
-- starts a section like Page:Header's. Leave Options.SECTION_SPACE extra room above it for the box edges.
Options.SECTION_SPACE = SECTION.space
---@param header FontString
---@return FontString header
function Page:AddSection(header)
  self.sections = self.sections or {}
  local section = { header = header, box = SectionBox(self.panel), group = self.openGroup }
  self.sections[#self.sections + 1] = section
  -- (page.units: the sections outside a group and the groups, top to bottom: what a guided setup step lights)
  if not section.group then self.units = self.units or {}; self.units[#self.units + 1] = section end
  return header
end

-- A group: a bigger box around the sections (Page:Header) that come after it, up to Page:EndGroup, so the
-- page shows which settings belong together. Its header is a size up from a section's. Returns the header.
---@param anchor RoboTools.Anchor
---@param text string
---@param gap number|nil
---@return FontString header
function Page:Group(anchor, text, gap)
  anchor = PlaceEnableRow(self, anchor)
  local header = Core.Theme.Text(self.panel:CreateFontString(nil, "ARTWORK"), "title")
  header.rtPlace = { anchor = anchor, x = 0, y = (gap or HEADER_GAP) - SECTION.space - GROUP.space }
  header:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, header.rtPlace.y)
  header:SetText(text)
  local group = { header = header, box = SectionBox(self.panel, GROUP.edgeAlpha), isGroup = true }
  self.groups = self.groups or {}
  self.groups[#self.groups + 1] = group
  self.units = self.units or {}
  self.units[#self.units + 1] = group
  self.openGroup = group
  return header
end

-- Ends the open group; returns an anchor back at the page's own left edge for what comes next
---@param anchor RoboTools.Anchor
---@return RoboTools.Anchor
function Page:EndGroup(anchor)
  local group = self.openGroup
  self.openGroup = nil
  if not group or anchor == group.header then return anchor end
  return self:Marker(anchor, -GROUP.indent, 0) -- (stepped back out by the group's indent)
end

-- An unseen 1px frame at an offset from under `anchor`, for the next thing on the page to anchor under: where
-- a row has to start somewhere its neighbor's own edges don't give (below a dropdown, back out of an indent).
-- Without an anchor it's left unplaced, for a page that moves it around itself.
---@param anchor RoboTools.Anchor|nil
---@param x number|nil
---@param y number|nil
---@return Frame marker
function Page:Marker(anchor, x, y)
  local marker = CreateFrame("Frame", nil, self.panel)
  marker:SetSize(1, 1)
  if anchor then marker:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", x or 0, y or 0) end
  return marker
end

-- Green "OK" or a red error next to a box
---@param status FontString
---@param ok boolean
---@param text string|nil
function Options.SetCheckStatus(status, ok, text)
  status:SetText(text or "")
  status:SetTextColor(Options.RGB(ok and "good" or "bad"))
end

-- An edit row's small button right of its box (Page:EditRow's layout.button = spec): a click runs spec.onClick, then
-- the row loads again and the page's onChange runs; button.Refresh(rowShown) shows it while spec.shown() says so
local function RowButton(page, box, label, spec, row)
  local button = Options.SmallButton(page.panel, spec.text, spec.width)
  UI.SetDevName(button, spec.text .. " " .. label)
  button:SetPoint("LEFT", box, "RIGHT", 10, 0)
  if spec.tip then Options.AddTip(button, nil, spec.tip, page.M) end
  button:SetScript("OnClick", function()
    Safe(page, spec.text .. " " .. label, spec.onClick)
    row.Load()
    Safe(page, "applying " .. label, page.onChange)
  end)
  function button.Refresh(rowShown)
    button:SetShown(rowShown and Safe(page, "checking " .. label, spec.shown) and true or false)
  end
  return button
end

-- Label + edit box + status text (check(statusFontString) fills it). Saves on Enter or when you click away;
-- Esc puts the saved value back. tip = hover help on the label and box. Returns the label, for anchoring.
-- layout = the label and status look; layout.pickHint = a gray line under the pick arrow's choices (Options.PickArrow);
-- layout.hint = a gray hint in the box while it's empty (UI.SetHint); layout.width = the box's width.
-- layout.button = a small button right of the box, the status after it: { text, width, tip, onClick(), shown() }
-- (shown is asked each load; onClick runs, then the row loads again; the levers page's Reset).
---@param anchor RoboTools.Anchor
---@param label string
---@param getter fun(): string
---@param setter fun(text: string)
---@param check (fun(status: FontString))|nil
---@param tip string|nil
---@param choices (fun(): string[])|nil a pick arrow inside the box: picking one fills the box and saves it
---@param savedKey string|nil where the setting is kept, for the dev tooltip
---@param layout table|nil { labelWidth, statusBelow, hideLabel, pickHint, hint, width, button } (all optional)
function Page:EditRow(anchor, label, getter, setter, check, tip, choices, savedKey, layout)
  local panel, page = self.panel, self
  local text = Core.Theme.Text(panel:CreateFontString(nil, "ARTWORK"), "text")
  text:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -10)
  text:SetWidth(layout and layout.labelWidth or LABEL_WIDTH)
  text:SetJustifyH("LEFT")
  text:SetText(layout and layout.hideLabel and "" or label) -- (hideLabel: a list whose columns say what they are)

  local boxWidth = layout and layout.width or CONTROL_WIDTH
  local box = UI.TextBox(panel, boxWidth, nil, page.M)
  UI.SetDevName(box, label)
  TagSetting(box, savedKey, getter)
  box:SetPoint("LEFT", text, "RIGHT", 8, 0)
  if layout and layout.hint then UI.SetHint(box, layout.hint) end

  -- (refreshPickArrow: the arrow only shows while there's a choice)
  local row, refreshPickArrow, pickArrow = {}, nil, nil
  local status = Core.Theme.Text(panel:CreateFontString(nil, "ARTWORK"), "text")
  local button = layout and layout.button and RowButton(page, box, label, layout.button, row)
  if layout and layout.statusBelow then
    status:SetPoint("TOPLEFT", box, "BOTTOMLEFT", 2, -2)
    status:SetWidth(boxWidth + STATUS_WIDTH / 2)
  else
    status:SetPoint("LEFT", button or box, "RIGHT", 10, 0)
    status:SetWidth(STATUS_WIDTH - (button and layout.button.width + 10 or 0))
  end
  status:SetJustifyH("LEFT")

  if choices then -- one field: the pick arrow sits inside the box's right end (typing stays open)
    local arrow = PickArrow(box, choices, function(choice)
      box:SetText(choice)
      row.Commit()
    end, page.M, layout and layout.pickHint)
    pickArrow = arrow
    box:SetTextInsets(6, PICK_ARROW_ROOM, 0, 0)
    if tip then Options.AddTip(arrow, nil, tip, page.M, box) end
    refreshPickArrow = function()
      arrow:SetShown(layout and layout.pickHint ~= nil
        or #(Core.SafeCall(page.M, "listing the choices", choices) or {}) > 0)
    end
  end

  row.box = box -- (a page that puts something under the row anchors it to the box, which is taller than the label)
  row.button = button -- (layout.button's, or nil)
  -- Shows or hides the whole row (a page with a list of rows shows only as many as it needs)
  function row.SetShown(shown)
    text:SetShown(shown)
    box:SetShown(shown)
    status:SetShown(shown)
    if button then button.Refresh(shown) end
    if box.hint then box.hint:SetShown(shown and (box:GetText() or "") == "") end
    if pickArrow then
      if shown and refreshPickArrow then refreshPickArrow() else pickArrow:SetShown(false) end
    end
  end
  function row.Load()
    box:SetText(getter() or "")
    if box.RefreshHint then box.RefreshHint() end
    box:SetCursorPosition(0)
    if check then check(status) end
    if refreshPickArrow then refreshPickArrow() end
    if button then button.Refresh(true) end
  end
  function row.IsDirty()
    return strtrim(box:GetText() or "") ~= strtrim(getter() or "")
  end
  -- Saves what's typed (if it changed), shows the saved value back, and applies it
  function row.Commit()
    if not row.IsDirty() then return end
    Safe(page, "saving " .. label, setter, box:GetText())
    row.Load()
    Safe(page, "applying " .. label, page.onChange)
  end
  box:SetScript("OnEnterPressed", function(self)
    row.Commit()
    self:ClearFocus()
  end)
  box:SetScript("OnEscapePressed", function(self)
    row.Load() -- back to the saved value, so leaving the box saves nothing
    self:ClearFocus()
  end)
  box:SetScript("OnEditFocusLost", function() row.Commit() end)
  if tip then -- (the label's and the box's, both beside the box)
    page:TipOver(text, nil, tip, box)
    Options.AddTip(box, nil, tip, page.M)
  end
  return self:Add(text, row)
end

-- Label + a value the player can't edit + status text, lined up with EditRow's label, box and status:
-- for something found on its own (fill(value, status) fills both each time the page loads). tip = hover help
-- on the whole row. Returns the label, for anchoring.
---@param anchor RoboTools.Anchor
---@param label string
---@param fill fun(value: FontString, status: FontString)
---@param tip string|(fun(): string)|nil
---@return RoboTools.Anchor
function Page:InfoRow(anchor, label, fill, tip)
  local panel = self.panel
  local text = Core.Theme.Text(panel:CreateFontString(nil, "ARTWORK"), "text")
  text:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -10)
  text:SetWidth(LABEL_WIDTH)
  text:SetJustifyH("LEFT")
  text:SetText(label)

  -- (an edit box's typed text starts 6px inside the box: the value starts and ends where that text would)
  local value = Core.Theme.Text(panel:CreateFontString(nil, "ARTWORK"), "text")
  value:SetPoint("LEFT", text, "RIGHT", 14, 0)
  value:SetWidth(CONTROL_WIDTH - 6)
  value:SetJustifyH("LEFT")
  value:SetWordWrap(false)

  local status = Core.Theme.Text(panel:CreateFontString(nil, "ARTWORK"), "text")
  status:SetPoint("LEFT", value, "RIGHT", 10, 0)
  status:SetWidth(STATUS_WIDTH)
  status:SetJustifyH("LEFT")

  -- (the row's tip, or else the value in full on a pause when it's cut)
  if tip then
    local hoverArea = CreateFrame("Frame", nil, panel)
    hoverArea:SetPoint("TOPLEFT", text, "TOPLEFT")
    hoverArea:SetPoint("BOTTOMRIGHT", status, "BOTTOMRIGHT")
    UI.AddTip(hoverArea, { text = tip, reveals = value, module = self.M, context = "showing a setting's tip" })
  else
    UI.AddTip(value, { kind = "reveal", module = self.M, context = "showing a setting's full value" })
  end
  local page = self
  return self:Add(text, { Load = function() Safe(page, "showing " .. label, fill, value, status) end })
end

local CHECKBOX_ROW = UI.CHECKBOX_SIZE + 4 -- a checkbox row's height: the box and a little air
Options.CHECKBOX_ROW = CHECKBOX_ROW -- (the Suite's Enable row on every module page is the same height)

-- Checkbox that saves on click. after() runs next (default: the page's onChange). tip = hover help on the
-- box and its label: a text, or { toggles = "<thing>", text = a line under it (or a function) } for the tip every
-- checkbox is moving to: "Enable <thing>" / "Disable <thing>" by the box's state (Options.ToggleTitle), sitting on
-- the box. Returns the row's holder frame (for anchoring); the checkbox is holder.check, the row holder.row (set
-- holder.row.ownDraft for a box whose getter and setter keep a draft of their own). While a draft is open
-- (Options/Draft.lua) a click goes into it and nothing is saved.
---@param anchor RoboTools.Anchor
---@param label string
---@param getter fun(): boolean
---@param setter fun(on: boolean)
---@param after (fun())|nil
---@param tip string|(fun(): string)|{ toggles: string, text: string|(fun(): string)|nil }|nil
---@param savedKey string|nil where the setting is kept, for the dev tooltip
---@return Frame holder
function Page:CheckRow(anchor, label, getter, setter, after, tip, savedKey)
  local panel = self.panel
  after = after or self.onChange
  local holder = CreateFrame("Frame", nil, panel)
  holder:SetSize(CHECKBOX_ROW, CHECKBOX_ROW)
  holder:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -4)
  local row = {}
  local savedGetter = getter
  getter = function() return Options.DraftValue(row, savedGetter) end -- (the draft's value while one is open)
  local checkbox = UI.Checkbox(holder, nil, self.M)
  UI.SetDevName(checkbox, label)
  TagSetting(checkbox, savedKey, getter)
  checkbox:SetPoint("LEFT", holder, "LEFT", 0, 0)
  holder.check, holder.row = checkbox, row
  local text = Core.Theme.Text(panel:CreateFontString(nil, "ARTWORK"), "text")
  text:SetPoint("LEFT", checkbox, "RIGHT", 6, 0)
  text:SetText(label)
  holder.label = text
  local page = self
  function row.Load() checkbox:SetChecked(getter()) end
  if type(tip) == "table" then
    -- (the flipping tip: "Enable <thing>" / "Disable <thing>" by the box's state, tip.text under it; the box's
    -- and the label's both sit at the row's end, past the label, so it never covers the row)
    local function Title() return Options.ToggleTitle(tip.toggles, getter()) end
    local labelArea = CreateFrame("Frame", nil, panel)
    labelArea:SetAllPoints(text)
    text.rtTipHover = labelArea
    Options.AddTip(labelArea, Title, tip.text, page.M)
    Options.AddTip(checkbox, Title, tip.text, page.M, labelArea)
  elseif tip then -- (the box's and the label's, both beside the label: the row's end)
    local labelArea = page:TipOver(text, nil, tip)
    Options.AddTip(checkbox, nil, tip, page.M, labelArea)
  end
  checkbox:SetScript("OnClick", function(self)
    local on = self:GetChecked() and true or false
    if Options.DraftsRow(row) then
      Options.SetDraftValue(row, on, savedGetter, setter, after, label)
      return
    end
    Safe(page, "saving " .. label, function()
      setter(on)
      after()
    end)
  end)
  return self:Add(holder, row)
end

-- Label + slider + percent text, saving as it moves. after() runs on each step (default: the page's
-- onChange). tip = hover help. While a draft is open (Options/Draft.lua) a move goes into it and nothing is saved.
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
function Page:SliderRow(anchor, label, minValue, maxValue, step, getter, setter, after, tip, savedKey)
  local panel = self.panel
  after = after or self.onChange
  local row = {}
  local savedGetter = getter
  getter = function() return Options.DraftValue(row, savedGetter) end -- (the draft's value while one is open)
  local text = Core.Theme.Text(panel:CreateFontString(nil, "ARTWORK"), "text")
  text:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -12)
  text:SetWidth(LABEL_WIDTH)
  text:SetJustifyH("LEFT")
  text:SetText(label)

  local slider = UI.Slider(panel, CONTROL_WIDTH, minValue, maxValue, step, self.M)
  UI.SetDevName(slider, label)
  TagSetting(slider, savedKey, getter)
  slider:SetPoint("LEFT", text, "RIGHT", 8, 0)

  local percentText = Core.Theme.Text(panel:CreateFontString(nil, "ARTWORK"), "header")
  percentText:SetPoint("LEFT", slider, "RIGHT", 10, 0)
  if tip then self:TipOver(text, nil, tip, percentText) end -- (at the row's end)
  local function ShowPercent(value) percentText:SetText(("%d%%"):format(math.floor(value * 100 + 0.5))) end

  local loading, page = false, self -- loading = Load is setting the slider: show it, don't save it
  slider:SetScript("OnValueChanged", function(_, value)
    value = math.floor(value / step + 0.5) * step -- (snapped to a step: dragging can land in between)
    ShowPercent(value)
    if loading then return end
    if Options.DraftsRow(row) then
      Options.SetDraftValue(row, value, savedGetter, setter, after, label)
      return
    end
    Safe(page, "saving " .. label, function()
      setter(value)
      after()
    end)
  end)
  function row.Load()
    loading = true
    slider:SetValue(getter())
    ShowPercent(getter())
    loading = false
  end
  text.row = row -- (the label is what comes back, for anchoring: its row rides on it)
  return self:Add(text, row)
end

-- Dropdown of names (profiles, formats, backups...): the core's UI.Dropdown behind the page API. With isSelected
-- it's a pick-one list that shows the choice (Set active profile); without, a pick-to-act menu (Copy From,
-- Delete). A long list scrolls.
-- getList() gives the entries each time the list opens: plain names, or { text = shown, value = handed to
-- isSelected / onPick } when two entries can share a name (backups). Values are compared with ==.
-- Returns the frame and a function that refreshes it (after the list or the choice changed).
-- drafted = true: a pick-one list that is a setting (not a view's pick, like the backup shown): while a draft is open
-- (Options/Draft.lua) a pick goes into it and nothing is saved.
---@param parent Frame
---@param width number
---@param placeholder string
---@param getList fun(): (string|{ text: string, value: any })[]
---@param isSelected (fun(value: any): boolean)|nil
---@param onPick fun(value: any)
---@param drafted boolean|nil
---@return Frame dropdown, fun() refresh
function Options.Dropdown(parent, width, placeholder, getList, isSelected, onPick, drafted)
  local function Items()
    local items = {}
    for index, item in ipairs(getList()) do
      if type(item) == "table" then
        items[index] = { key = item.value, label = item.text }
      else
        items[index] = { key = item, label = item }
      end
    end
    return items
  end
  local get, set = nil, onPick
  if isSelected then
    get = function()
      for _, item in ipairs(Items()) do
        if isSelected(item.key) then return item.key end
      end
    end
    if drafted then
      local row, savedGet = {}, get
      get = function() return Options.DraftValue(row, savedGet) end
      set = function(value)
        if Options.DraftsRow(row) then
          Options.SetDraftValue(row, value, savedGet, onPick, nil, placeholder)
        else
          onPick(value)
        end
      end
    end
  end
  local dropdown = UI.Dropdown(parent, { width = width, items = Items, get = get, set = set,
    placeholder = placeholder, context = "picking from a settings list" })
  return dropdown, function() dropdown:Refresh() end
end

-- (The profile section, Page:ProfileSection, is Options/Profiles.lua's.)

