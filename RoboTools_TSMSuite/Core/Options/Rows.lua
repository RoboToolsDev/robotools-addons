-- RoboToolsCore, front end: options pages, part of Options.lua: a page's rows (tips, text, headers and groups,
-- edit / info / check / slider rows, dropdown, the profile section).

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
  header:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", (group and anchor == group.header) and GROUP.indent or 0,
    (gap or HEADER_GAP) - SECTION.space)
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
  self.sections[#self.sections + 1] = { header = header, box = SectionBox(self.panel), group = self.openGroup }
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
  header:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, (gap or HEADER_GAP) - SECTION.space - GROUP.space)
  header:SetText(text)
  local group = { header = header, box = SectionBox(self.panel, GROUP.edgeAlpha), isGroup = true }
  self.groups = self.groups or {}
  self.groups[#self.groups + 1] = group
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

-- Label + edit box + status text (check(statusFontString) fills it). Saves on Enter or when you click away;
-- Esc puts the saved value back. tip = hover help on the label and box. Returns the label, for anchoring.
-- layout = the label and status look; layout.pickHint = a gray line under the pick arrow's choices (Options.PickArrow);
-- layout.hint = a gray hint in the box while it's empty (UI.SetHint); layout.width = the box's width.
---@param anchor RoboTools.Anchor
---@param label string
---@param getter fun(): string
---@param setter fun(text: string)
---@param check (fun(status: FontString))|nil
---@param tip string|nil
---@param choices (fun(): string[])|nil a pick arrow inside the box: picking one fills the box and saves it
---@param savedKey string|nil where the setting is kept, for the dev tooltip
---@param layout table|nil { labelWidth, statusBelow, hideLabel, pickHint, hint, width } (all optional)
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

  local status = Core.Theme.Text(panel:CreateFontString(nil, "ARTWORK"), "text")
  if layout and layout.statusBelow then
    status:SetPoint("TOPLEFT", box, "BOTTOMLEFT", 2, -2)
    status:SetWidth(boxWidth + STATUS_WIDTH / 2)
  else
    status:SetPoint("LEFT", box, "RIGHT", 10, 0)
    status:SetWidth(STATUS_WIDTH)
  end
  status:SetJustifyH("LEFT")

  -- (refreshPickArrow: the arrow only shows while there's a choice)
  local row, refreshPickArrow, pickArrow = {}, nil, nil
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
  -- Shows or hides the whole row (a page with a list of rows shows only as many as it needs)
  function row.SetShown(shown)
    text:SetShown(shown)
    box:SetShown(shown)
    status:SetShown(shown)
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
-- box and its label. Returns the row's holder frame (for anchoring); the checkbox is holder.check.
---@param anchor RoboTools.Anchor
---@param label string
---@param getter fun(): boolean
---@param setter fun(on: boolean)
---@param after (fun())|nil
---@param tip string|(fun(): string)|nil
---@param savedKey string|nil where the setting is kept, for the dev tooltip
---@return Frame holder
function Page:CheckRow(anchor, label, getter, setter, after, tip, savedKey)
  local panel = self.panel
  after = after or self.onChange
  local holder = CreateFrame("Frame", nil, panel)
  holder:SetSize(CHECKBOX_ROW, CHECKBOX_ROW)
  holder:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -4)
  local checkbox = UI.Checkbox(holder, nil, self.M)
  UI.SetDevName(checkbox, label)
  TagSetting(checkbox, savedKey, getter)
  checkbox:SetPoint("LEFT", holder, "LEFT", 0, 0)
  holder.check = checkbox
  local text = Core.Theme.Text(panel:CreateFontString(nil, "ARTWORK"), "text")
  text:SetPoint("LEFT", checkbox, "RIGHT", 6, 0)
  text:SetText(label)
  holder.label = text
  local page = self
  local function Load() checkbox:SetChecked(getter()) end
  if tip then -- (the box's and the label's, both beside the label: the row's end)
    local labelArea = page:TipOver(text, nil, tip)
    Options.AddTip(checkbox, nil, tip, page.M, labelArea)
  end
  checkbox:SetScript("OnClick", function(self)
    local on = self:GetChecked() and true or false
    Safe(page, "saving " .. label, function()
      setter(on)
      after()
    end)
  end)
  return self:Add(holder, { Load = Load })
end

-- Label + slider + percent text, saving as it moves. after() runs on each step (default: the page's
-- onChange). tip = hover help.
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
    Safe(page, "saving " .. label, function()
      setter(value)
      after()
    end)
  end)
  return self:Add(text, { Load = function()
    loading = true
    slider:SetValue(getter())
    ShowPercent(getter())
    loading = false
  end })
end

-- Dropdown of names (profiles, formats, backups...): the core's UI.Dropdown behind the page API. With isSelected
-- it's a pick-one list that shows the choice (Set active profile); without, a pick-to-act menu (Copy From,
-- Delete). A long list scrolls.
-- getList() gives the entries each time the list opens: plain names, or { text = shown, value = handed to
-- isSelected / onPick } when two entries can share a name (backups). Values are compared with ==.
-- Returns the frame and a function that refreshes it (after the list or the choice changed).
---@param parent Frame
---@param width number
---@param placeholder string
---@param getList fun(): (string|{ text: string, value: any })[]
---@param isSelected (fun(value: any): boolean)|nil
---@param onPick fun(value: any)
---@return Frame dropdown, fun() refresh
function Options.Dropdown(parent, width, placeholder, getList, isSelected, onPick)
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
  local get
  if isSelected then
    get = function()
      for _, item in ipairs(Items()) do
        if isSelected(item.key) then return item.key end
      end
    end
  end
  local dropdown = UI.Dropdown(parent, { width = width, items = Items, get = get, set = onPick,
    placeholder = placeholder, context = "picking from a settings list" })
  return dropdown, function() dropdown:Refresh() end
end

-- ============================================================================
-- The profile section (Page:ProfileSection) and its parts. The profiles are M.db's: the Suite's, shared by every
-- module.
-- ============================================================================

local PROFILE_CONTROLS_WIDTH = 400 -- the name box and the three dropdowns

-- After a profile was switched, copied, reset or deleted: the page shows it, and the module catches up
local function ProfileChanged(page)
  page:Reload()
  page.onChange()
end

-- The three questions the section asks before it copies, resets or deletes; `prefix` names them
-- (<prefix>_COPY_PROFILE ...), opts.profileText may reword the first two
local function AddProfileConfirms(page, prefix)
  local M = page.M
  local texts = page.opts.profileText or {}
  UI.Confirm(prefix .. "_COPY_PROFILE",
    texts.copy or "Copy every setting from \"%s\" into \"%s\"? This replaces its settings.",
    function(_, source)
      local target = M.db:GetProfileName()
      M.db:CopyProfile(source)
      M:Print(("Copied \"%s\" into \"%s\"."):format(source, target))
      ProfileChanged(page)
    end, { module = M, context = "copying a profile" })
  UI.Confirm(prefix .. "_RESET_PROFILE", texts.reset or "Reset profile \"%s\" to the defaults?",
    function(_, name)
      M.db:ResetProfile(name)
      M:Print(("Reset profile \"%s\" to the defaults."):format(name))
      ProfileChanged(page)
    end, { accept = OKAY or "Okay", module = M, context = "resetting a profile" })
  UI.Confirm(prefix .. "_DELETE_PROFILE",
    "Delete profile \"%s\"? Anything using it goes back to its own realm - faction profile.",
    function(_, name)
      if M.db:DeleteProfile(name) then
        M:Print("Deleted profile \"" .. name .. "\". Now using \"" .. M.db:GetProfileName() .. "\".")
      end
      ProfileChanged(page)
    end, { accept = DELETE or "Delete", module = M, context = "deleting a profile" })
end

-- A gold label under `above`, `gap` below it (a negative number)
local function ProfileLabel(page, above, text, gap)
  local label = Core.Theme.Text(page.panel:CreateFontString(nil, "ARTWORK"), "header")
  label:SetPoint("TOPLEFT", above, "BOTTOMLEFT", 0, gap)
  label:SetText(text)
  return label
end

-- The box under the "New" label: Enter makes a profile of that name and switches to it (or switches to the one
-- that has the name already); Esc empties the box
local function AddNewProfileBox(page, newLabel)
  local M = page.M
  local newBox = UI.TextBox(page.panel, PROFILE_CONTROLS_WIDTH, nil, M)
  UI.SetDevName(newBox, "New profile")
  newBox:SetPoint("TOPLEFT", newLabel, "BOTTOMLEFT", 0, -4)
  newBox:SetScript("OnEnterPressed", function(self)
    local name = strtrim(self:GetText() or "")
    self:SetText("")
    self:ClearFocus()
    if name == "" then return end
    Safe(page, "switching profiles", function()
      if M.db:HasProfile(name) then
        M:Print("Switched to existing profile \"" .. name .. "\".")
      else
        M:Print("Created profile \"" .. name .. "\". " .. Core.RealmFaction() .. " now uses it.")
      end
      M.db:UseProfile(name)
      ProfileChanged(page)
    end)
  end)
  newBox:SetScript("OnEscapePressed", function(self) self:SetText(""); self:ClearFocus() end)
  page.newProfileBox = newBox
end

-- The profile section, laid out like the Ace3 profile panel most addons use: one column, a short label above each
-- control, help in tooltips. Top to bottom: the current profile (hover: how profiles work), New, Set active,
-- Copy From, Delete, and Reset Profile last. Copy, Delete and Reset ask first.
-- intro = an extra sentence for the description. Starts its own boxed section ("Profile"), like every setting.
---@param anchor RoboTools.Anchor
---@param intro string|nil
---@return RoboTools.Anchor
function Page:ProfileSection(anchor, intro)
  local page, M, panel = self, self.M, self.panel
  local prefix = self.opts.popupPrefix or ("ROBOTOOLS_" .. M.name:upper())
  AddProfileConfirms(page, prefix)

  local profileHeader = self:Header(anchor, "Profile")
  local currentText = self:Text(profileHeader, "", nil, -10)
  self:TipOver(currentText, "Profiles", function()
    return ("Each realm and faction gets its own profile, shared by your characters there (you're on %s)."):
      format(Core.RealmFaction()) .. (intro and (" " .. intro) or "")
  end)
  page.profileText = currentText

  local newLabel = ProfileLabel(page, currentText, "New", -12)
  page:TipOver(newLabel, "New profile", "Type a name and press Enter. This realm and faction switch to it.")
  AddNewProfileBox(page, newLabel)

  local activeLabel = ProfileLabel(page, newLabel, "Set active profile", -30)
  local activeDropdown, refreshActive = Options.Dropdown(panel, PROFILE_CONTROLS_WIDTH, "",
    function() return M.db:ListProfiles() end,
    function(name) return name == M.db:GetProfileName() end,
    function(name)
      Safe(page, "switching profiles", function()
        M.db:UseProfile(name)
        ProfileChanged(page)
      end)
    end)
  activeDropdown:SetPoint("TOPLEFT", activeLabel, "BOTTOMLEFT", 0, -4)

  local copyLabel = ProfileLabel(page, activeLabel, "Copy From", -40)
  page:TipOver(copyLabel, "Copy From", "Copies another profile's settings into the active one. Asks first.")
  local copyDropdown, refreshCopy = Options.Dropdown(panel, PROFILE_CONTROLS_WIDTH, "",
    function() return M.db:OtherProfiles() end, nil,
    function(name) UI.ShowConfirm(prefix .. "_COPY_PROFILE", name, M.db:GetProfileName(), name) end)
  copyDropdown:SetPoint("TOPLEFT", copyLabel, "BOTTOMLEFT", 0, -4)

  local deleteLabel = ProfileLabel(page, copyLabel, "Delete a Profile", -40)
  page:TipOver(deleteLabel, "Delete a Profile", "Deletes a profile you don't use. Asks first.")
  local deleteDropdown, refreshDelete = Options.Dropdown(panel, PROFILE_CONTROLS_WIDTH, "",
    function() return M.db:OtherProfiles() end, nil,
    function(name) UI.ShowConfirm(prefix .. "_DELETE_PROFILE", name, nil, name) end)
  deleteDropdown:SetPoint("TOPLEFT", deleteLabel, "BOTTOMLEFT", 0, -4)

  -- Reset Profile, last: it's the one that undoes a profile's settings, so it sits away from the everyday controls
  local resetButton = Options.SmallButton(panel, "Reset Profile", 200)
  resetButton:SetPoint("TOPLEFT", deleteLabel, "BOTTOMLEFT", 0, -42)
  resetButton:SetScript("OnClick", function()
    local name = M.db:GetProfileName()
    UI.ShowConfirm(prefix .. "_RESET_PROFILE", name, nil, name)
  end)
  Options.AddTip(resetButton, "Reset Profile", "Puts the active profile back to its defaults. Asks first.", M)
  local sectionEnd = self:Marker(resetButton, 0, -8) -- (under the last control)

  -- Copy From / Delete labels go grey when there's nothing to pick, like Ace3
  local function SetLabelEnabled(label, enabled)
    label:SetTextColor(Options.RGB(enabled and "key" or "dim"))
  end
  self:Loader(function()
    currentText:SetText(("Current Profile: %s%s|r"):format(Options.Code("key"), M.db:GetProfileName()))
    refreshActive()
    refreshCopy()
    refreshDelete()
    local hasOthers = #M.db:OtherProfiles() > 0
    SetLabelEnabled(copyLabel, hasOthers)
    SetLabelEnabled(deleteLabel, hasOthers)
  end)
  return sectionEnd
end

