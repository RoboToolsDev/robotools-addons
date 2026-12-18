-- RoboToolsCore, front end: options pages, part of Options.lua: the Ace3-style profile section (Page:ProfileSection),
-- split off Options/Rows.lua. The profiles are M.db's: the Suite's, shared by every module.

local _, ns = ...
local Core = ns.Core
local UI, Options = Core.UI, Core.Options
local Page, Safe = Options.Page, Options.Safe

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
-- control, help in tooltips. Top to bottom: New, Set active (the profile in use reads Options.ACTIVE, so no line
-- repeats it), Copy From, Delete, and Reset Profile last. Copy, Delete and Reset ask first.
-- Starts its own boxed section ("Profile"), like every setting.
---@param anchor RoboTools.Anchor
---@return RoboTools.Anchor
function Page:ProfileSection(anchor)
  local page, M, panel = self, self.M, self.panel
  local prefix = self.opts.popupPrefix or ("ROBOTOOLS_" .. M.name:upper())
  AddProfileConfirms(page, prefix)

  local profileHeader = self:Header(anchor, "Profile")
  local newLabel = ProfileLabel(page, profileHeader, "New", -12)
  page:TipOver(newLabel, nil, "Type the new profile name.")
  AddNewProfileBox(page, newLabel)

  local activeLabel = ProfileLabel(page, newLabel, "Set active profile", -30)
  page:TipOver(activeLabel, nil, ("Select from available profiles. %s is your active profile."):format(Options.ACTIVE))
  local function IsActive(name) return name == M.db:GetProfileName() end
  local activeDropdown, refreshActive = Options.Dropdown(panel, PROFILE_CONTROLS_WIDTH, "",
    function() return Options.MarkActive(M.db:ListProfiles(), IsActive) end, IsActive,
    function(name)
      Safe(page, "switching profiles", function()
        M.db:UseProfile(name)
        ProfileChanged(page)
      end)
    end)
  activeDropdown:SetPoint("TOPLEFT", activeLabel, "BOTTOMLEFT", 0, -4)
  page.activeProfileDropdown = activeDropdown

  local copyLabel = ProfileLabel(page, activeLabel, "Copy From", -40)
  page:TipOver(copyLabel, nil, "Copy another profile's settings into your active profile.")
  local copyDropdown, refreshCopy = Options.Dropdown(panel, PROFILE_CONTROLS_WIDTH, "",
    function() return M.db:OtherProfiles() end, nil,
    function(name) UI.ShowConfirm(prefix .. "_COPY_PROFILE", name, M.db:GetProfileName(), name) end)
  copyDropdown:SetPoint("TOPLEFT", copyLabel, "BOTTOMLEFT", 0, -4)

  local deleteLabel = ProfileLabel(page, copyLabel, "Delete a Profile", -40)
  page:TipOver(deleteLabel, nil, "Select a profile to delete.")
  local deleteDropdown, refreshDelete = Options.Dropdown(panel, PROFILE_CONTROLS_WIDTH, "",
    function() return M.db:OtherProfiles() end, nil,
    function(name) UI.ShowConfirm(prefix .. "_DELETE_PROFILE", name, nil, name) end)
  deleteDropdown:SetPoint("TOPLEFT", deleteLabel, "BOTTOMLEFT", 0, -4)
  page.profileLabels = { new = newLabel, active = activeLabel, copy = copyLabel, delete = deleteLabel }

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
    refreshActive()
    refreshCopy()
    refreshDelete()
    local hasOthers = #M.db:OtherProfiles() > 0
    SetLabelEnabled(copyLabel, hasOthers)
    SetLabelEnabled(deleteLabel, hasOthers)
  end)
  return sectionEnd
end
