-- RT Setup: its part of the Suite's page (the Preferred settings, the TSM profile pick), its popups and import window

local _, ns = ...
local Core, M, S = ns.Core, ns.RTSetup, ns.Suite
local Options, Theme, UI = Core.Options, Core.Theme, Core.UI

local PROFILE_LIST_WIDTH = 250
local PROFILE_OFF = "Off (each keeps its own)" -- short enough to show whole in the dropdown
local APPLY_WIDTH = 140
local PROFILE_GAP = 8 -- above and below the profile pick, under the two choices

local IMPORT = Theme.SIZE.windows.import
local IMPORT_WIDTH, IMPORT_HEIGHT, IMPORT_MIN_HEIGHT = IMPORT.width, IMPORT.height, IMPORT.minHeight
local IMPORT_BOTTOM = 150 -- room under the paste box for the summary and the buttons
local IMPORT_EDGE = Theme.SIZE.edge -- from the window's edge to the summary
local IMPORT_BUTTON_WIDTH = 100

-- The version line's hover. Each %s is our TSM profile
local INFO_TIP = "The custom sources, groups, operations and settings RoboTools recommends, in one click."
  .. "\n\nBoth choices put them in %s and move every character to it. The profile you're on isn't changed."
  .. "\n\nKeep my TSM groups copies your profile into %s first and adds ours beside your own. "
  .. "Start fresh makes %s with only ours."

-- Ends an Apply's ask. Restore's has its own copy of these words
local RELOADS = "\n\nYour UI will reload."

local OVERWRITE = "Your matching TSM custom sources, groups, operations and settings will be overwritten."

-- Each choice's ask is only the question. What changes is on the page behind it
local KEEP_ASK = 'Copy your TSM profile "%s" to a new one, "%s"?'
local FRESH_ASK = 'Start fresh in a new TSM profile, "%s"?'
-- Either choice, once TSM has that profile
local UPDATE_ASK = 'Update your TSM profile "%s"?'
local BACKUP_GONE = "That backup isn't there anymore." -- deleted, or pushed out by newer ones, while the popup was up

-- Keep my TSM groups comes first, since it's the recommended one
M.CHOICE_LABELS = { [M.MODE_ADD] = "Keep my TSM groups", [M.MODE_FRESH] = "Start fresh" }
M.CHOICE_ORDER = { M.MODE_ADD, M.MODE_FRESH }
local CHOICE_POPUPS = { [M.MODE_ADD] = "ROBOTOOLS_RTSETUP_ADD", [M.MODE_FRESH] = "ROBOTOOLS_RTSETUP_APPLY" }

--- Color codes for the page's text, read as each line is written, so a theme switched in TSM shows

local function GetGoldCode()
  return Options.GetCode("key")
end

local function GetDimCode()
  return Options.GetCode("dim")
end

local function GetGoodCode()
  return Options.GetCode("good")
end

--- The page's words

--- Build the note that a newer version of the Preferred settings is out, or ""
function M.BuildNewerNote()
  local lastApply = M.db.global.applied
  if not (lastApply and M.IsNewerThanApplied()) then
    return ""
  end
  return ("Newer than the version you applied (%s)."):format(tostring(lastApply.date))
end

--- Build the version line, and the TSM profile it was applied to. That's from the last Apply, not the profile pick
function M.BuildInfoText()
  local preferredData = ns.RTSetupData
  if type(preferredData) ~= "table" then
    return ""
  end

  local text = ("Version %s"):format(tostring(preferredData.date))
  local lastApply = M.db.global.applied
  if lastApply and not M.IsNewerThanApplied() then
    local profileText = type(lastApply.profile) == "string" and (" to TSM profile: %s"):format(lastApply.profile) or ""
    text = text .. GetGoodCode() .. " - applied" .. profileText .. "|r"
  end

  return text
end

--- Build what an Apply by this choice would skip, when the installed TSM keeps its data another way, else nil
---@param mode string|nil
local function BuildSkippedNote(mode)
  local preferredData = ns.RTSetupData
  local installedDBVersion = M.GetDBVersion()
  if not (mode and type(preferredData) == "table" and installedDBVersion and preferredData.tsmDBVersion) then
    return nil
  end

  if installedDBVersion == preferredData.tsmDBVersion then
    return nil
  end

  local names = M.GetPreferredSkippedParts(mode)
  if #names > 0 then
    return ("%s skipped (made with TSM %s)."):format(M.BuildSkippedText(names), tostring(preferredData.tsmVersion))
  end
end

--- Build the warning under the version line: a newer version, and what an Apply by this choice would skip
---@param mode string|nil
---@return string
function M.BuildInfoNote(mode)
  local lines = {}
  local newerNote = M.BuildNewerNote()
  if newerNote ~= "" then
    lines[1] = newerNote
  end

  lines[#lines + 1] = BuildSkippedNote(mode)
  return table.concat(lines, "\n")
end

--- Build what Start fresh replaces for every profile, or ""
local function BuildReplacedNote()
  local changes = M.CanUseTSMData() and M.GetPreferredPreview(M.MODE_FRESH)
  if not changes then
    return ""
  end

  local sameNamedKinds, replacedKinds = {}, {}
  if #changes.sources.replaced > 0 then
    sameNamedKinds[1] = "custom sources"
  end

  if M.IsSharedPart("operations") and #changes.operations.replaced > 0 then
    sameNamedKinds[#sameNamedKinds + 1] = "operations"
  end

  if #sameNamedKinds > 0 then
    replacedKinds[1] = "same-named " .. table.concat(sameNamedKinds, " and ")
  end

  -- A brand-new TSM still has its own settings, so nothing of the player's is lost
  if #changes.settings.changed > 0 and not M.IsCleanTSM() then
    replacedKinds[#replacedKinds + 1] = "some TSM settings"
  end

  if #replacedKinds == 0 then
    return ""
  end

  return ("\n\nReplaces your %s for every profile."):format(table.concat(replacedKinds, ", and "))
end

--- Build the ask for a choice, by its plan
local function BuildAskText(mode)
  local applyPlan = M.GetApplyPlan(mode)
  if applyPlan.copyFrom then
    return KEEP_ASK:format(tostring(applyPlan.copyFrom), applyPlan.profile)
  end

  if applyPlan.rules == M.MODE_ADD then
    return UPDATE_ASK:format(applyPlan.profile)
  end

  return FRESH_ASK:format(applyPlan.profile) .. BuildReplacedNote()
end

--- Popups

--- Ask before applying the Preferred settings, or say right away why they can't be
local function AskApply(mode)
  if mode ~= M.MODE_ADD then
    mode = M.MODE_FRESH
  end

  Core.ProfileMatch.Run() -- a TSM profile renamed or deleted with the page open
  local ok, reason = M.CanApply(nil, mode)
  if not ok then
    return M:Print(reason)
  end

  UI.ShowConfirm(CHOICE_POPUPS[mode], BuildAskText(mode), M.BuildWaitingNote())
end

--- Reload, and write inside that reload. A reload asked for after the write can be blocked (Saves.lua)
local function ApplyAndReload(action, label, apply)
  UI.Reload(nil, function()
    if M.WriteInReload(action, label, apply) then
      Core.Sync.MarkSyncing() -- this write is the sync, so the next login takes TSM's groups as they are
    end
  end)
end

--- Make a popup's Accept, which writes inside the reload. getLabel(popup, save) names it if it fails
local function CreateApplyAccept(action, getLabel, apply)
  return function(popup, save)
    ApplyAndReload(action, getLabel(popup, save), function()
      return apply(popup, save)
    end)
  end
end

local function GetPreferredName()
  return M.PREFERRED
end

--- Make the two choices' asks
local function CreateChoicePopups()
  -- The first %s is BuildAskText, the second M.BuildWaitingNote
  UI.CreateConfirm(
    "ROBOTOOLS_RTSETUP_APPLY",
    "%s%s" .. RELOADS,
    CreateApplyAccept("applied", GetPreferredName, function()
      return M.Apply(nil, M.MODE_FRESH)
    end),
    { module = M, context = "starting fresh with the " .. M.PREFERRED }
  )

  UI.CreateConfirm(
    "ROBOTOOLS_RTSETUP_ADD",
    "%s%s" .. RELOADS,
    CreateApplyAccept("applied", GetPreferredName, function()
      return M.Apply(nil, M.MODE_ADD)
    end),
    { module = M, context = "adding the " .. M.PREFERRED .. " to a copy of your TSM profile" }
  )
end

--- Name the imported setup for a report
local function GetImportedName()
  return M.imported and ('"%s"'):format(tostring(M.imported.label)) or "the imported setup"
end

local function ApplyImported()
  if not M.imported then
    return false, "Nothing imported."
  end
  return M.Apply(M.imported)
end

--- Make the ask before an imported setup is applied
local function CreateImportPopup()
  -- The first %s is the setup's name, the second M.BuildWaitingNote
  UI.CreateConfirm(
    "ROBOTOOLS_RTSETUP_APPLY_IMPORT",
    "Apply %s?\n\n" .. OVERWRITE .. "%s" .. RELOADS,
    CreateApplyAccept("applied", GetImportedName, ApplyImported),
    {
      module = M,
      context = "applying an imported TSM setup",
      window = function() return M.importWindow end,
    }
  )
end

local function GetRestoredName(_, save)
  return type(save) == "table" and M.BuildBackupName(save) or "that backup"
end

--- Restore the backup Restore's ask holds
local function RestoreBackup(_, save)
  local index = M.FindSaveIndex(save)
  if not index then
    return false, BACKUP_GONE
  end
  return M.Restore(index)
end

--- Make Restore's ask
local function CreateRestorePopup()
  -- The second %s is BuildRestoreNote (Backups.lua)
  UI.CreateConfirm(
    "ROBOTOOLS_RTSETUP_RESTORE",
    'Restore "%s"?\n\n%s\n\nYour UI will reload.',
    CreateApplyAccept("restored", GetRestoredName, RestoreBackup),
    { module = M, context = "restoring a TSM backup" }
  )
end

--- Show the backups as they are now
local function ReloadPage()
  if M.page then
    M.page:Reload()
  end
end

--- Delete the backup the ask holds
local function OnDeleteConfirmed(_, save)
  local index = M.FindSaveIndex(save)
  if index then
    M.DeleteBackup(index)
  else
    M:Print(BACKUP_GONE)
  end

  ReloadPage()
end

--- Give the backup the name typed in the ask
local function OnRenameConfirmed(popup, save)
  local index = M.FindSaveIndex(save)
  local box = popup and popup.editBox
  if index then
    M.RenameBackup(index, box and box:GetText() or "")
  else
    M:Print(BACKUP_GONE)
  end

  ReloadPage()
end

--- Make the page's popups
local function CreatePopups()
  CreateChoicePopups()
  CreateImportPopup()
  CreateRestorePopup()

  -- These hold the backup itself, not its spot: the list can shift while the popup is up
  local deleteOptions = { accept = DELETE or "Delete", module = M, context = "deleting a TSM backup" }
  UI.CreateConfirm("ROBOTOOLS_RTSETUP_DELETE", 'Delete backup "%s"?', OnDeleteConfirmed, deleteOptions)
  local renameOptions = { editBox = true, module = M, context = "renaming a TSM backup" }
  UI.CreateConfirm("ROBOTOOLS_RTSETUP_RENAME", 'Rename backup "%s":', OnRenameConfirmed, renameOptions)
end

--- The import window

--- Make the line under the paste box: the error, or which setup it is and what it changes
local function CreateImportStatus(window)
  local status = Theme.StyleText(window:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
  status:SetPoint("TOPLEFT", window, "BOTTOMLEFT", IMPORT_EDGE, IMPORT_BOTTOM - Theme.SIZE.pad)
  status:SetPoint("RIGHT", window, "RIGHT", -IMPORT_EDGE, 0)
  status:SetJustifyH("LEFT")
  status:SetJustifyV("TOP")
  return status
end

--- Clear the summary and hide Apply, when the text changes or is about to be read again
local function ClearImportResult(window)
  window.status:SetText("")
  window.apply:Hide()
end

--- Read the pasted string, and show what it is and what it would change
local function ImportPasted(window)
  ClearImportResult(window)
  local ok, reason = M.Import(window.box:GetText())
  if not ok then
    window.status:SetText(Theme.GetCode("negative") .. tostring(reason) .. "|r")
    return
  end

  local importedSetup = M.imported
  window.status:SetText(
    ('Imported: %s"%s"|r %s%s, TSM %s|r\n'):format(
      GetGoldCode(),
      tostring(importedSetup.label),
      GetDimCode(),
      tostring(importedSetup.date),
      tostring(importedSetup.tsmVersion)
    ) .. M.BuildPreviewText(importedSetup)
  )
  window.apply:Show()
  window.apply:SetEnabled(M.HasChanges(importedSetup)) -- greyed out when there's nothing to change
end

--- Ask before applying the imported setup
local function AskApplyImported()
  if not M.imported then
    return
  end

  local ok, reason = M.CanApply(M.imported) -- say no before the ask
  if not ok then
    return M:Print(reason)
  end

  local name = ('%s"%s"|r'):format(GetGoldCode(), tostring(M.imported.label))
  UI.ShowConfirm("ROBOTOOLS_RTSETUP_APPLY_IMPORT", name, M.BuildWaitingNote())
end

--- Make the import window: the paste box, the summary under it, Import and Apply
local function CreateImportWindow()
  local window = UI.CreateTextWindow("RoboTools_RTSetupImportWindow", {
    width = IMPORT_WIDTH,
    height = IMPORT_HEIGHT,
    strata = "DIALOG",
    title = "Import a setup",
    hint = "Paste a setup string, then Import. Nothing changes until you apply it.",
    bottom = IMPORT_BOTTOM,
    minHeight = IMPORT_MIN_HEIGHT,
    module = M,
  })
  M.importWindow = window

  window.status = CreateImportStatus(window)
  window.import = UI.CreateButton(window, IMPORT_BUTTON_WIDTH)
  window.import:SetText("Import")
  window.apply = UI.CreateButton(window, IMPORT_BUTTON_WIDTH)
  window.apply:SetText("Apply")
  window.apply:Hide()
  UI.PlaceFooterRow(window, window.apply, window.import, { grip = true })

  window.import:SetScript(
    "OnClick",
    Core.Guard(M, "importing a setup", function() ImportPasted(window) end)
  )
  window.apply:SetScript("OnClick", Core.Guard(M, "asking before applying an imported setup", AskApplyImported))
  window.box:HookScript("OnTextChanged", function(_, typedByPlayer)
    if typedByPlayer then
      ClearImportResult(window)
    end
  end)
end

--- Open the window where a setup string is pasted. Import reads and previews it, then Apply asks
function M.OpenImportWindow()
  if not M.importWindow then
    CreateImportWindow()
  end

  local window = M.importWindow
  window.box:SetText("")
  ClearImportResult(window)
  window:Show()
  window.box:SetFocus()
  return window
end

--- The profile pick

--- List the profile pick's entries. Off is "", since a dropdown entry's value can't be nil
local function GetProfileEntries()
  local entries = { { text = PROFILE_OFF, value = "" } }
  for _, name in ipairs(M.GetTSMProfiles()) do
    entries[#entries + 1] = { text = name, value = name }
  end

  return entries
end

local function IsAccountProfile(profile)
  return profile == (M.GetAccountProfile() or "")
end

--- Make this the account's TSM profile, move this character to it, and say so
local function PickAccountProfile(page, profile)
  M.SetAccountProfile(profile)
  if profile == "" then
    M:Print("Each character keeps its own TSM profile.")
  else
    -- true: this line already says this character's own switch
    M:Print(('Every character on this account now uses TSM profile "%s".'):format(profile))
    M.KeepAccountProfile(true)
  end

  page:Reload()
end

--- Add "Every character uses", the pick of the account's TSM profile. The section places it at each load
local function AddProfilePick(page)
  local profileLabel = Theme.StyleText(page.panel:CreateFontString(nil, "ARTWORK"), "text")
  profileLabel:SetText("Every character uses")
  page:AddTextTip(profileLabel, nil, "Select the TSM profile all characters should use.")

  local profileDropdown, refreshProfile = Options.CreateDropdown(
    page.panel,
    PROFILE_LIST_WIDTH,
    PROFILE_OFF,
    GetProfileEntries,
    IsAccountProfile,
    Core.Guard(M, "picking the account's TSM profile", function(profile)
      PickAccountProfile(page, profile)
    end)
  )
  profileDropdown:SetPoint("LEFT", profileLabel, "RIGHT", 8, 0)

  -- Shows while this character is on another profile than the pick. The gap clears the dropdown, taller than its label
  local profileNote = page:AddNote(profileLabel, "", nil, -12)
  page.profileLabel, page.profilePick, page.profileNote = profileLabel, profileDropdown, profileNote
  page:AddLoader(refreshProfile)
end

--- Show the pick's new name after its TSM profile was renamed
function M.OnAccountProfileRenamed()
  local page = M.page
  if page and Options.GetShownPageName() == page.outer.name then
    page:Reload()
  end
end

--- Build which TSM profile this character is on, when it isn't the account's pick
local function BuildOtherProfileLine()
  local accountProfile, currentProfile = M.GetAccountProfile(), M.GetProfile()
  if not (accountProfile and currentProfile) or currentProfile == accountProfile then
    return ""
  end
  return ('This character is on TSM profile "%s".'):format(currentProfile)
end

--- The section

--- Add the tour's own box, shown in place of the page's while the tour runs
local function AddTourBox(page, infoNote)
  local setupBox = S.CreateSetupRowFrame("tsm", page.panel, function()
    page:Reload()
  end)

  if setupBox then
    setupBox:SetPoint("TOPLEFT", infoNote, "BOTTOMLEFT", 0, -8)
  end

  page.setupBox = setupBox
  page:AddLoader(function()
    if not setupBox then
      return
    end

    local isShown = S.IsTourRunning() and S.IsSetupRowShown(setupBox)
    setupBox:SetShown(isShown)
    if isShown and setupBox.Refresh then
      setupBox.Refresh()
    end
  end)
end

--- Build the version line's hover: what the two choices do, and the TSM version the settings were made with
local function BuildInfoTip()
  local profile = ('TSM profile "%s"'):format(M.GetTargetProfile())
  local infoTip = INFO_TIP:format(profile, profile, profile)
  local preferredData = ns.RTSetupData
  local madeWithLine = type(preferredData) == "table"
      and ("\n\nMade with TSM %s."):format(tostring(preferredData.tsmVersion))
    or ""
  return infoTip .. madeWithLine
end

--- Get the room the profile pick takes under the two choices
local function GetProfileRoom(page)
  local dropdown, note = page.profilePick, page.profileNote
  local room = PROFILE_GAP + (tonumber(dropdown and dropdown:GetHeight()) or 0) + PROFILE_GAP
  if note and note:IsShown() then
    room = room + (tonumber(note:GetHeight()) or 0)
  end

  return room
end

--- Make the page's box of the two choices. It has its own pick, never the tour's, or the tour's Finish would apply it
local function CreatePageChoiceBox(page)
  return M.CreateChoiceBox(
    page.panel,
    function() return page.pick end,
    function(mode)
      if mode then
        page.pick = mode
      end
      page:Reload()
    end,
    --- The picked one can't be taken back, and the page has its own newer-version note
    function() return false end,
    true,
    function() return GetProfileRoom(page) end
  )
end

--- Make the Apply under the two choices, which opens the picked one's ask
local function CreateApplyButton(page)
  local applyButton = Options.CreateSmallButton(page.panel, "Apply", APPLY_WIDTH)
  applyButton:SetPoint("TOPLEFT", page.choiceBox, "BOTTOMLEFT", 0, -8)
  applyButton:SetScript(
    "OnClick",
    Core.Guard(M, "asking before applying the Preferred settings", function()
      AskApply(page.pick)
    end)
  )
  return applyButton
end

--- Show the warning under the version line, and the line that stands in when there's nothing to do
local function RefreshPreferredNotes(page, isGuided)
  local pickedMode = page.pick
  if isGuided then
    pickedMode = M.GetSetupPick()
  end

  page.infoNote:Set(M.BuildInfoNote(pickedMode), "warn")
  local reason = M.GetCantApplyReason()
  if reason then
    page.appliedNote:Set(reason, "bad")
  else
    page.appliedNote:Set(M.BuildAppliedLine(true, (M.GetPreferredPreview(page.pick))), "good")
  end
end

--- Gray Apply out when the pick would change nothing, and make it glow when it's the one to press
local function RefreshApplyButton(page)
  local canApply = M.HasChanges(nil, page.pick)
  page.applyButton:SetEnabled(canApply)
  -- An older version's setup in another profile is done, so Apply doesn't glow until a newer version is out
  local isAppliedElsewhere = M.WasAppliedElsewhere() and not M.IsNewerThanApplied()
  Options.SetGlow(
    page.applyButton,
    canApply and page.pick == M.GetChoice() and not isAppliedElsewhere and not M.HasOnlyOwnSettingsLeft(page.pick)
  )
end

--- Put the profile pick under the two choices while the box shows, else under the line that replaces them
local function PlaceProfilePick(page, isOffered, isGuided)
  local profileLabel = page.profileLabel
  profileLabel:ClearAllPoints()
  if isOffered then
    local dropdownHeight = tonumber(page.profilePick:GetHeight()) or 0
    profileLabel:SetPoint("LEFT", page.choiceBox.slot, "TOPLEFT", 0, -(PROFILE_GAP + dropdownHeight / 2))
  else
    profileLabel:SetPoint("TOPLEFT", page.appliedNote, "BOTTOMLEFT", 0, -16)
  end

  profileLabel:SetShown(not isGuided)
  page.profilePick:SetShown(not isGuided)
end

--- Redraw the section. While the tour runs, its own box stands in for the page's
local function RefreshPreferredSection(page)
  page.info:SetText(M.BuildInfoText())
  if page.pick ~= M.MODE_ADD and page.pick ~= M.MODE_FRESH then
    page.pick = M.GetChoice()
  end

  local isGuided, isOffered = S.IsTourRunning(), M.IsChoiceOffered()
  RefreshPreferredNotes(page, isGuided)
  page.appliedNote:SetShown(not isGuided and not isOffered)
  page.choiceBox:SetShown(not isGuided and isOffered)
  page.applyButton:SetShown(not isGuided and isOffered)
  page.profileNote:Set(isGuided and "" or BuildOtherProfileLine(), "warn") -- before the box, whose room counts it
  if isOffered then
    page.choiceBox.Refresh()
  end

  RefreshApplyButton(page)
  PlaceProfilePick(page, isOffered, isGuided)
end

--- Put the marker where the section ends under whatever is shown last
local function PlaceSectionEnd(page)
  local sectionEnd = page.preferredEnd
  sectionEnd:ClearAllPoints()
  if S.IsTourRunning() then
    local last = page.setupBox and page.setupBox:IsShown() and page.setupBox or page.infoNote
    sectionEnd:SetPoint("TOPLEFT", last, "BOTTOMLEFT", 0, 0)
  elseif page.applyButton:IsShown() then
    sectionEnd:SetPoint("TOPLEFT", page.applyButton, "BOTTOMLEFT", 0, -8)
  else
    sectionEnd:SetPoint("TOPLEFT", page.profileNote, "BOTTOMLEFT", 0, -8)
  end
end

--- Add the Preferred settings to the Suite's page, and return where they end
local function AddPreferredSection(page, anchor)
  CreatePopups()
  M.page = page
  local versionLine = page:AddText(anchor, "", nil, -8)
  page:AddTextTip(versionLine, M.PREFERRED, BuildInfoTip)
  local infoNote = page:AddNote(versionLine) -- a newer version, or parts an Apply skips
  -- Already applied, or why it can't be
  local appliedNote = page:AddNote(infoNote, "", nil, -8)
  page.info, page.infoNote, page.appliedNote = versionLine, infoNote, appliedNote

  local choiceBox = CreatePageChoiceBox(page)
  choiceBox:SetPoint("TOPLEFT", infoNote, "BOTTOMLEFT", 0, -8)
  page.choiceBox = choiceBox
  page.applyButton = CreateApplyButton(page)
  AddProfilePick(page)

  -- Where the next section starts. Placed at each load, below
  local sectionEnd = page:AddMarker(nil)
  sectionEnd.rtAnchorOnly = true
  page.preferredEnd = sectionEnd
  page:AddLoader(function() RefreshPreferredSection(page) end)

  AddTourBox(page, infoNote)
  -- Added after AddTourBox, whose loader shows or hides the tour's box
  page:AddLoader(function() PlaceSectionEnd(page) end)

  return sectionEnd
end

S.AddPageSection(M, AddPreferredSection)

-- Done once TSM's App Helper is loaded
S.AddGettingStartedStep(M, "Get the TSM Desktop App (App Helper)", M.HasAppHelper, function()
  UI.OpenCopyWindow("TSM Desktop App", M.APP_HELPER_TEXT .. "\n\nhttps://tradeskillmaster.com")
end, 1)
