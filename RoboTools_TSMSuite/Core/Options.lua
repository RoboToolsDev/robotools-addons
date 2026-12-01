-- RoboToolsCore, part 4 of 4: options pages (Options > AddOns) and the Ace3-style profile section.
--
-- A page scrolls, with a Save bar pinned at the bottom that's disabled until something changes. On a
-- page with a Save bar, boxes and checkboxes save on Save (Enter saves one box, Esc undoes typing).
-- Pages without one (noSave) save checkboxes, sliders and profile changes instantly. Pages are built from rows that each have Load() (show the saved value) and optionally
-- IsDirty() / Commit(). A page with opts.parent shows as a child (+) under that page in the AddOns list.

local _, ns = ...
local Core = ns.Core
local UI = Core.UI
local ADDON_NAME = Core.ADDON_NAME

local Options = {}
Core.Options = Options
local Page = {}
Page.__index = Page

-- Every save / click on a page runs through Core.SafeCall, named for the page's module
local function Safe(page, context, fn, ...)
  return Core.SafeCall(page.M, context, fn, ...)
end

function Options.SmallButton(parent, text, width)
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetSize(width, 22)
  b:SetText(text)
  return b
end

-- Opens the game's color picker on color = { r, g, b }; onPick({ r, g, b }) runs as it changes, and
-- again with the starting color if it's cancelled. Modern picker where the client has it, else the old one.
function Options.PickColor(color, onPick)
  local cp = ColorPickerFrame
  if not cp then return end
  local r, g, b = color[1], color[2], color[3]
  local function Current() return { cp:GetColorRGB() } end
  local function Cancel() onPick({ r, g, b }) end
  if cp.SetupColorPickerAndShow then
    cp:SetupColorPickerAndShow({ r = r, g = g, b = b, hasOpacity = false,
      swatchFunc = function() onPick(Current()) end, cancelFunc = Cancel })
  else
    cp.hasOpacity, cp.previousValues = false, { r = r, g = g, b = b }
    cp.func, cp.cancelFunc = function() onPick(Current()) end, Cancel
    cp:SetColorRGB(r, g, b)
    cp:Hide()
    cp:Show()
  end
end

-- A small color square: click opens the color picker, right-click goes back to the default.
-- getColor() = { r, g, b } to show; setColor({ r, g, b }) or setColor(nil) for the default. Call
-- swatch.Update() after the color changes some other way. M = the module, for error messages.
function Options.ColorSwatch(parent, M, getColor, setColor)
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(18, 18)
  local border = b:CreateTexture(nil, "BACKGROUND")
  border:SetAllPoints()
  border:SetColorTexture(0.7, 0.7, 0.7)
  local fill = b:CreateTexture(nil, "ARTWORK")
  fill:SetPoint("TOPLEFT", 2, -2)
  fill:SetPoint("BOTTOMRIGHT", -2, 2)
  b.fill = fill
  function b.Update()
    local c = getColor()
    fill:SetColorTexture(c[1], c[2], c[3])
  end
  b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  b:SetScript("OnClick", Core.Guard(M, "picking a color", function(_, button)
    if button == "RightButton" then
      setColor(nil)
      b.Update()
      return
    end
    Options.PickColor(getColor(), Core.Guard(M, "picking a color", function(c)
      setColor(c)
      b.Update()
    end))
  end))
  b:SetScript("OnEnter", function(self)
    Core.Tooltip.Show(self, function(tt) tt:AddLine("Click: pick a color. Right-click: default color.", 1, 1, 1) end,
      { module = M })
  end)
  b:SetScript("OnLeave", function() Core.Tooltip.Hide() end)
  return b
end

-- opts.title (default M.title), opts.parent (a page: this one shows under it), opts.noSave (no Save bar),
-- opts.onChange() runs after a setting changes (e.g. redraw the module's UI),
-- opts.profileText = { copy = ..., reset = ... } overrides the confirm popups' wording,
-- opts.popupPrefix names the popups (<prefix>_COPY_PROFILE etc.), unique per module.
function Options.NewPage(M, opts)
  opts = opts or {}
  local outer = CreateFrame("Frame")
  outer.name = opts.title or M.title
  local scroll = CreateFrame("ScrollFrame", nil, outer, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", 0, -4)
  scroll:SetPoint("BOTTOMRIGHT", -28, opts.noSave and 8 or 40) -- room for the Save bar
  local panel = CreateFrame("Frame", nil, scroll)
  panel:SetSize(650, 1000)
  scroll:SetScrollChild(panel)

  local page = setmetatable({ M = M, outer = outer, scroll = scroll, panel = panel, rows = {}, opts = opts }, Page)
  page.onChange = opts.onChange or function() end

  local GetMeta = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
  local title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
  title:SetPoint("TOPLEFT", 16, -16)
  title:SetText(outer.name .. "  |cff888888v" .. (GetMeta(ADDON_NAME, "Version") or "?") .. "|r")
  page.title = title

  if not opts.noSave then
    local saveBtn = Options.SmallButton(outer, "Save", 90)
    saveBtn:SetPoint("BOTTOMRIGHT", outer, "BOTTOMRIGHT", -16, 10)
    saveBtn:Disable()
    local saveState = outer:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
    saveState:SetPoint("RIGHT", saveBtn, "LEFT", -8, 0)
    page.saveBtn, page.saveState, page.justSaved = saveBtn, saveState, false
    saveBtn:SetScript("OnClick", function()
      Safe(page, "saving its options", function()
        for _, row in ipairs(page.rows) do
          if row.Commit then row.Commit() end
        end
      end)
      page.justSaved = true
      page:Reload() -- also refreshes the Save state, now showing "Saved"
      Safe(page, "applying its options", page.onChange)
      C_Timer.After(3, function() -- "Saved" fades back to nothing
        page.justSaved = false
        page:UpdateSaveState()
      end)
    end)
  end

  -- Fills in the saved values each time the page opens. Frames start shown, so hide it now, or the
  -- first open isn't a hidden -> shown change and OnShow wouldn't run (the page would open empty).
  outer:SetScript("OnShow", function()
    page:Reload()
    -- Size the scroll area to the content once it's laid out (next frame), so a long page never cuts off
    if C_Timer then C_Timer.After(0, function() Safe(page, "laying out its options", page.FitHeight, page) end) end
  end)
  outer:Hide()
  return page
end

-- Makes the scrolling panel as tall as what's on it (the lowest shown text, button or row, plus a margin)
function Page:FitHeight()
  local panel = self.panel
  local top = panel:GetTop()
  if type(top) ~= "number" then return end
  local lowest = top
  local function Check(r)
    if r.IsShown and r:IsShown() and r.GetBottom then
      local b = r:GetBottom()
      if type(b) == "number" and b < lowest then lowest = b end
    end
  end
  for _, r in ipairs({ panel:GetRegions() }) do Check(r) end
  for _, c in ipairs({ panel:GetChildren() }) do Check(c) end
  panel:SetHeight(math.max(top - lowest + 30, 100))
end

-- Fills every row with its saved value
function Page:Reload()
  for _, row in ipairs(self.rows) do Safe(self, "showing its options", row.Load) end
  self:UpdateSaveState()
end

function Page:UpdateSaveState()
  if not self.saveBtn then return end
  local dirty = false
  for _, row in ipairs(self.rows) do
    if row.IsDirty and row.IsDirty() then dirty = true end
  end
  self.saveBtn:SetEnabled(dirty)
  if dirty then
    self.justSaved = false
    self.saveState:SetText("Unsaved changes")
    self.saveState:SetTextColor(1, 0.6, 0.1)
  elseif self.justSaved then
    self.saveState:SetText("Saved")
    self.saveState:SetTextColor(0.4, 1, 0.4)
  else
    self.saveState:SetText("")
  end
end

-- Adds a row (anything with Load()); returns anchor so calls chain
function Page:Add(anchor, row)
  self.rows[#self.rows + 1] = row
  return anchor
end

-- A row that only refreshes something when the page loads
function Page:Loader(load)
  self.rows[#self.rows + 1] = { Load = load }
end

-- Text under anchor. font defaults to small white, y to -8, width to 600.
function Page:Text(anchor, text, font, y, width)
  local fs = self.panel:CreateFontString(nil, "ARTWORK", font or "GameFontHighlightSmall")
  fs:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, y or -8)
  fs:SetWidth(width or 600)
  fs:SetJustifyH("LEFT")
  fs:SetText(text or "")
  return fs
end

function Page:Header(anchor, text, gap)
  local fs = self.panel:CreateFontString(nil, "ARTWORK", "GameFontNormal")
  fs:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, gap or -22)
  fs:SetText(text)
  return fs
end

function Page:Note(anchor, text)
  return self:Text(anchor, text, "GameFontDisableSmall")
end

-- Green "OK" or a red error next to a box
function Options.SetCheckStatus(fs, ok, text)
  fs:SetText(text or "")
  if ok then fs:SetTextColor(0.4, 1, 0.4) else fs:SetTextColor(1, 0.4, 0.4) end
end

-- Label + edit box + status text (check(statusFontString) fills it). Returns the label, for anchoring.
function Page:EditRow(anchor, label, getter, setter, check)
  local panel, page = self.panel, self
  local text = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
  text:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -14)
  text:SetWidth(170)
  text:SetJustifyH("LEFT")
  text:SetText(label)

  local box = CreateFrame("EditBox", nil, panel, "InputBoxTemplate")
  box:SetSize(180, 20)
  box:SetPoint("LEFT", text, "RIGHT", 8, 0)
  box:SetAutoFocus(false)

  local status = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
  status:SetPoint("LEFT", box, "RIGHT", 10, 0)
  status:SetWidth(240)
  status:SetJustifyH("LEFT")

  local row = {}
  function row.Load()
    box:SetText(getter() or "")
    box:SetCursorPosition(0)
    if check then check(status) end
  end
  function row.IsDirty()
    return strtrim(box:GetText() or "") ~= strtrim(getter() or "")
  end
  function row.Commit()
    if row.IsDirty() then Safe(page, "saving " .. label, setter, box:GetText()) end
    row.Load()
  end
  box:SetScript("OnEnterPressed", function(b)
    row.Commit()
    b:ClearFocus()
    Safe(page, "applying " .. label, page.onChange)
    page:UpdateSaveState()
  end)
  box:SetScript("OnEscapePressed", function(b)
    row.Load()
    b:ClearFocus()
    page:UpdateSaveState()
  end)
  box:SetScript("OnTextChanged", function() page:UpdateSaveState() end)
  return self:Add(text, row)
end

-- Checkbox. On a page with a Save bar it saves with Save, like the boxes (one save rule per page);
-- otherwise it saves on click. after() runs once it's saved (default: the page's onChange).
-- Returns the row's holder frame (for anchoring); the checkbox is holder.check.
function Page:CheckRow(anchor, label, getter, setter, after)
  local panel = self.panel
  after = after or self.onChange
  local holder = CreateFrame("Frame", nil, panel)
  holder:SetSize(26, 26)
  holder:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -8)
  local cb = CreateFrame("CheckButton", nil, holder, "UICheckButtonTemplate")
  cb:SetSize(26, 26)
  cb:SetPoint("TOPLEFT", -4, 0)
  holder.check = cb
  local text = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
  text:SetPoint("LEFT", cb, "RIGHT", 4, 0)
  text:SetText(label)
  holder.label = text
  local page = self
  local function Load() cb:SetChecked(getter()) end
  if page.saveBtn then
    cb:SetScript("OnClick", function() page:UpdateSaveState() end)
    local row = { Load = Load }
    function row.IsDirty() return (cb:GetChecked() and true or false) ~= (getter() and true or false) end
    function row.Commit()
      if row.IsDirty() then Safe(page, "saving " .. label, setter, cb:GetChecked() and true or false) end
    end
    return self:Add(holder, row)
  end
  cb:SetScript("OnClick", function(b)
    local on = b:GetChecked() and true or false
    Safe(page, "saving " .. label, function()
      setter(on)
      after()
    end)
  end)
  return self:Add(holder, { Load = Load })
end

-- Label + slider + percent text, saving as it moves. Built by hand (no template) so it looks the
-- same on every client. after() runs on each step (default: the page's onChange).
function Page:SliderRow(anchor, label, minV, maxV, step, getter, setter, after)
  local panel = self.panel
  after = after or self.onChange
  local text = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
  text:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -16)
  text:SetWidth(170)
  text:SetJustifyH("LEFT")
  text:SetText(label)

  local slider = CreateFrame("Slider", nil, panel, UI.BACKDROP_TEMPLATE)
  slider:SetOrientation("HORIZONTAL")
  slider:SetSize(180, 17)
  slider:SetPoint("LEFT", text, "RIGHT", 8, 0)
  if slider.SetBackdrop then
    slider:SetBackdrop({
      bgFile = "Interface\\Buttons\\UI-SliderBar-Background",
      edgeFile = "Interface\\Buttons\\UI-SliderBar-Border",
      tile = true, tileSize = 8, edgeSize = 8,
      insets = { left = 3, right = 3, top = 6, bottom = 6 },
    })
  end
  slider:SetThumbTexture("Interface\\Buttons\\UI-SliderBar-Button-Horizontal")
  slider:SetMinMaxValues(minV, maxV)
  slider:SetValueStep(step)
  if slider.SetObeyStepOnDrag then slider:SetObeyStepOnDrag(true) end
  slider:EnableMouseWheel(true)

  local value = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
  value:SetPoint("LEFT", slider, "RIGHT", 10, 0)

  local loading, page = false, self
  slider:SetScript("OnValueChanged", function(_, v)
    v = math.floor(v / step + 0.5) * step
    value:SetText(("%d%%"):format(math.floor(v * 100 + 0.5)))
    if loading then return end
    Safe(page, "saving " .. label, function()
      setter(v)
      after()
    end)
  end)
  slider:SetScript("OnMouseWheel", function(s, delta)
    s:SetValue(s:GetValue() + delta * step)
  end)
  return self:Add(text, { Load = function()
    loading = true
    slider:SetValue(getter())
    value:SetText(("%d%%"):format(math.floor(getter() * 100 + 0.5)))
    loading = false
  end })
end

-- Dropdown of profile names. With isSelected it's a pick-one list that shows the
-- choice (Set active profile); without, a pick-to-act menu (Copy From, Delete).
-- Uses the modern dropdown where the client has it, else the old UIDropDownMenu.
-- Returns the frame, an update function and the x offset to line it up with labels.
local dropdownCount = 0
function Options.ProfileDropdown(parent, width, placeholder, getList, isSelected, onPick)
  local ok, dd = pcall(CreateFrame, "DropdownButton", nil, parent, "WowStyle1DropdownTemplate")
  if ok and dd and dd.SetupMenu then
    dd:SetWidth(width)
    if dd.SetDefaultText then dd:SetDefaultText(placeholder) end
    dd:SetupMenu(function(_, root)
      for _, name in ipairs(getList()) do
        if isSelected then
          root:CreateRadio(name, function() return isSelected(name) end, function() onPick(name) end)
        else
          root:CreateButton(name, function() onPick(name) end)
        end
      end
    end)
    return dd, function()
      dd:GenerateMenu()
      dd:SetEnabled(#getList() > 0)
    end, 0
  end
  dropdownCount = dropdownCount + 1
  dd = CreateFrame("Frame", ADDON_NAME .. "Dropdown" .. dropdownCount, parent, "UIDropDownMenuTemplate")
  UIDropDownMenu_SetWidth(dd, width - 30)
  UIDropDownMenu_Initialize(dd, function(_, level)
    for _, name in ipairs(getList()) do
      local info = UIDropDownMenu_CreateInfo()
      info.text = name
      info.notCheckable = not isSelected
      info.checked = isSelected and isSelected(name) or nil
      info.func = function() onPick(name); CloseDropDownMenus() end
      UIDropDownMenu_AddButton(info, level)
    end
  end)
  return dd, function()
    local text = placeholder
    if isSelected then
      for _, name in ipairs(getList()) do if isSelected(name) then text = name end end
    end
    UIDropDownMenu_SetText(dd, text)
    if #getList() > 0 then UIDropDownMenu_EnableDropDown(dd) else UIDropDownMenu_DisableDropDown(dd) end
  end, -16
end

-- The profile section, laid out like the Ace3 profile panel most addons use: one column,
-- a short description above each control. Reset / New / Set active / Copy From / Delete,
-- with confirm popups, all driven by M.db (the Suite's: profiles are shared by every module).
-- intro = an extra sentence for the description; noHeader = the page is just this (its title says Profiles).
function Page:ProfileSection(anchor, intro, noHeader)
  local page, M, panel = self, self.M, self.panel
  local db = function() return M.db end
  local prefix = self.opts.popupPrefix or ("ROBOTOOLS_" .. M.name:upper())
  local texts = self.opts.profileText or {}
  local function Done()
    page:Reload()
    page.onChange()
  end

  StaticPopupDialogs[prefix .. "_COPY_PROFILE"] = {
    text = texts.copy or "Copy every setting from \"%s\" into \"%s\"? This replaces its settings.",
    button1 = ACCEPT,
    button2 = CANCEL,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    OnAccept = function(_, source)
      Safe(page, "copying a profile", function()
        local target = db():GetProfileName()
        db():CopyProfile(source)
        M:Print(("Copied \"%s\" into \"%s\"."):format(source, target))
        Done()
      end)
    end,
  }
  StaticPopupDialogs[prefix .. "_RESET_PROFILE"] = {
    text = texts.reset or "Reset profile \"%s\" to the defaults?",
    button1 = OKAY or "Okay",
    button2 = CANCEL,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    OnAccept = function(_, name)
      Safe(page, "resetting a profile", function()
        db():ResetProfile(name)
        M:Print(("Reset profile \"%s\" to the defaults."):format(name))
        Done()
      end)
    end,
  }
  StaticPopupDialogs[prefix .. "_DELETE_PROFILE"] = {
    text = "Delete profile \"%s\"? Anything using it goes back to its own realm - faction profile.",
    button1 = DELETE or "Delete",
    button2 = CANCEL,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    OnAccept = function(_, name)
      Safe(page, "deleting a profile", function()
        if db():DeleteProfile(name) then
          M:Print("Deleted profile \"" .. name .. "\". Now using \"" .. db():GetProfileName() .. "\".")
        end
        Done()
      end)
    end,
  }

  local profHeader = noHeader and anchor or self:Header(anchor, "Profile")
  local WIDTH = 400

  local function Label(a, text, y)
    local fs = panel:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    fs:SetPoint("TOPLEFT", a, "BOTTOMLEFT", 0, y or -8)
    fs:SetText(text)
    return fs
  end

  -- Intro, then Reset Profile with the current profile beside it
  local profNote = self:Text(profHeader, "", nil, -8)
  local resetBtn = Options.SmallButton(panel, "Reset Profile", 200)
  resetBtn:SetPoint("TOPLEFT", profNote, "BOTTOMLEFT", 0, -8)
  resetBtn:SetScript("OnClick", function()
    local name = db():GetProfileName()
    StaticPopup_Show(prefix .. "_RESET_PROFILE", name, nil, name)
  end)
  local curText = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
  curText:SetPoint("LEFT", resetBtn, "RIGHT", 8, 0)

  -- New, or pick an existing profile
  local pickDesc = self:Text(resetBtn, "Type a name and press Enter to make a new profile, or pick a saved one.",
    nil, -14)
  local newLabel = Label(pickDesc, "New")
  local newBox = CreateFrame("EditBox", nil, panel, "InputBoxTemplate")
  newBox:SetSize(WIDTH, 20)
  newBox:SetAutoFocus(false)
  newBox:SetPoint("TOPLEFT", newLabel, "BOTTOMLEFT", 6, -4)
  newBox:SetScript("OnEnterPressed", function(b)
    local name = strtrim(b:GetText() or "")
    b:SetText("")
    b:ClearFocus()
    if name == "" then return end
    Safe(page, "switching profiles", function()
      if db():HasProfile(name) then
        M:Print("Switched to existing profile \"" .. name .. "\".")
      else
        M:Print("Created profile \"" .. name .. "\". " .. Core.RealmFaction() .. " now uses it.")
      end
      db():UseProfile(name)
      Done()
    end)
  end)
  newBox:SetScript("OnEscapePressed", function(b) b:SetText(""); b:ClearFocus() end)
  page.newProfileBox = newBox

  local activeLabel = Label(newLabel, "Set active profile", -34)
  local activeDD, activeUpdate, ddX = Options.ProfileDropdown(panel, WIDTH, "",
    function() return db():ListProfiles() end,
    function(name) return name == db():GetProfileName() end,
    function(name) Safe(page, "switching profiles", function() db():UseProfile(name); Done() end) end)
  activeDD:SetPoint("TOPLEFT", activeLabel, "BOTTOMLEFT", ddX, -4)

  -- Copy From
  local copyDesc = self:Text(activeLabel, "Copy another profile's settings into this one.", nil, -40)
  local copyLabel = Label(copyDesc, "Copy From")
  local copyDD, copyUpdate = Options.ProfileDropdown(panel, WIDTH, "", function() return db():OtherProfiles() end, nil,
    function(name) StaticPopup_Show(prefix .. "_COPY_PROFILE", name, db():GetProfileName(), name) end)
  copyDD:SetPoint("TOPLEFT", copyLabel, "BOTTOMLEFT", ddX, -4)

  -- Delete a Profile
  local delDesc = self:Text(copyLabel, "Delete profiles you don't use.", nil, -40)
  local delLabel = Label(delDesc, "Delete a Profile")
  local delDD, delUpdate = Options.ProfileDropdown(panel, WIDTH, "", function() return db():OtherProfiles() end, nil,
    function(name) StaticPopup_Show(prefix .. "_DELETE_PROFILE", name, nil, name) end)
  delDD:SetPoint("TOPLEFT", delLabel, "BOTTOMLEFT", ddX, -4)

  local spacer = CreateFrame("Frame", nil, panel)
  spacer:SetSize(1, 1)
  spacer:SetPoint("TOPLEFT", delLabel, "BOTTOMLEFT", 0, -30)

  -- Copy From / Delete labels go grey when there's nothing to pick, like Ace3
  local function Grey(fs, enabled)
    if enabled then fs:SetTextColor(1, 0.82, 0) else fs:SetTextColor(0.5, 0.5, 0.5) end
  end

  self:Loader(function()
    curText:SetText(("Current Profile: |cffffd100%s|r"):format(db():GetProfileName()))
    profNote:SetText(("Each realm and faction gets its own profile, shared by your characters there (you're on %s)."):
      format(Core.RealmFaction()) .. (intro and (" " .. intro) or ""))
    activeUpdate()
    copyUpdate()
    delUpdate()
    local others = #db():OtherProfiles() > 0
    Grey(copyLabel, others)
    Grey(delLabel, others)
  end)
  return spacer
end

-- Adds the page to Options > AddOns: top level, or as a child (+) under opts.parent
function Page:Register()
  local parent = self.opts.parent
  if Settings and Settings.RegisterCanvasLayoutCategory then
    if parent and parent.category and Settings.RegisterCanvasLayoutSubcategory then
      self.category = Settings.RegisterCanvasLayoutSubcategory(parent.category, self.outer, self.outer.name)
    else
      self.category = Settings.RegisterCanvasLayoutCategory(self.outer, self.outer.name)
      Settings.RegisterAddOnCategory(self.category)
    end
  elseif InterfaceOptions_AddCategory then
    if parent then self.outer.parent = parent.outer.name end
    InterfaceOptions_AddCategory(self.outer)
  end
end

function Page:Open()
  if self.category and Settings and Settings.OpenToCategory then
    Settings.OpenToCategory(self.category:GetID())
    -- Some clients open the parent for a child page's ID; select the child directly then
    local sp = SettingsPanel
    if self.opts.parent and sp and sp.GetCurrentCategory and sp.SelectCategory then
      pcall(function()
        if sp:GetCurrentCategory() ~= self.category then sp:SelectCategory(self.category) end
      end)
    end
  elseif InterfaceOptionsFrame_OpenToCategory then
    InterfaceOptionsFrame_OpenToCategory(self.outer)
    InterfaceOptionsFrame_OpenToCategory(self.outer) -- old client bug: first call can land on the wrong page
  end
end
