-- RT Setup: its part of the Suite's page (the Preferred settings, the TSM profile pick), its popups and import window

local _, ns = ...
local Core, M, S = ns.Core, ns.RTSetup, ns.Suite
local Options, Theme, UI = Core.Options, Core.Theme, Core.UI

--- Color codes for the page's text, read as each line is written, so a theme switched in TSM shows
local function Gold()
  return Options.Code("key")
end

local function Dim()
  return Options.Code("dim")
end

local function Good()
  return Options.Code("good")
end

local PROFILE_LIST_WIDTH = 250
local PROFILE_OFF = "Off (each keeps its own)" -- short enough to show whole in the dropdown

--- Write that a newer version of the Preferred settings is out, or ""
function M.NewerNote()
  local applied = M.db.global.applied
  if not (applied and M.NewerThanApplied()) then
    return ""
  end
  return ("Newer than the version you applied (%s)."):format(tostring(applied.date))
end

local NewerNote = M.NewerNote

--- Write the version line, and the TSM profile it was applied to. That's from the last Apply, not the profile pick
function M.InfoText()
  local preferred = ns.RTSetupData
  if type(preferred) ~= "table" then
    return ""
  end

  local text = ("Version %s"):format(tostring(preferred.date))
  local applied = M.db.global.applied
  if applied and not M.NewerThanApplied() then
    local where = type(applied.profile) == "string" and (" to TSM profile: %s"):format(applied.profile) or ""
    text = text .. Good() .. " - applied" .. where .. "|r"
  end

  return text
end

--- Write the warning under the version line: a newer version, and what an Apply by this choice would skip
---@param mode string|nil
---@return string
function M.InfoNote(mode)
  local lines = {}
  if NewerNote() ~= "" then
    lines[#lines + 1] = NewerNote()
  end

  local preferred = ns.RTSetupData
  local installedDBVersion = M.DBVersion()
  if
    mode
    and type(preferred) == "table"
    and installedDBVersion
    and preferred.tsmDBVersion
    and installedDBVersion ~= preferred.tsmDBVersion
  then
    local names = M.PreferredWontFit(mode)
    if #names > 0 then
      lines[#lines + 1] = ("%s skipped (made with TSM %s)."):format(
        M.SkippedNames(names),
        tostring(preferred.tsmVersion)
      )
    end
  end

  return table.concat(lines, "\n")
end

-- Ends an Apply's ask. Restore's has its own copy of these words
local RELOADS = "\n\nYour UI will reload."

local OVERWRITE = "Your matching TSM custom sources, groups, operations and settings will be overwritten."

-- Each choice's ask is only the question. What changes is on the page behind it
local KEEP_ASK = 'Copy your TSM profile "%s" to a new one, "%s"?'
local FRESH_ASK = 'Start fresh in a new TSM profile, "%s"?'
-- Either choice, once TSM has that profile
local UPDATE_ASK = 'Update your TSM profile "%s"?'

--- Write what Start fresh replaces for every profile, or ""
local function ReplacedNote()
  local changes = M.Check() and M.PreferredPreview(M.MODE_FRESH)
  if not changes then
    return ""
  end

  local named, what = {}, {}
  if #changes.sources.replaced > 0 then
    named[1] = "custom sources"
  end

  if M.IsSharedPart("operations") and #changes.operations.replaced > 0 then
    named[#named + 1] = "operations"
  end

  if #named > 0 then
    what[1] = "same-named " .. table.concat(named, " and ")
  end

  -- A brand-new TSM still has its own settings, so nothing of the player's is lost
  if #changes.settings.changed > 0 and not M.IsCleanTSM() then
    what[#what + 1] = "some TSM settings"
  end

  if #what == 0 then
    return ""
  end

  return ("\n\nReplaces your %s for every profile."):format(table.concat(what, ", and "))
end

--- Write the ask for a choice, by its plan
local function AskText(mode)
  local plan = M.ApplyPlan(mode)
  if plan.copyFrom then
    return KEEP_ASK:format(tostring(plan.copyFrom), plan.profile)
  end

  if plan.rules == M.MODE_ADD then
    return UPDATE_ASK:format(plan.profile)
  end

  return FRESH_ASK:format(plan.profile) .. ReplacedNote()
end

-- Keep my TSM groups comes first, since it's the recommended one
M.CHOICE_LABELS = { [M.MODE_ADD] = "Keep my TSM groups", [M.MODE_FRESH] = "Start fresh" }
M.CHOICE_ORDER = { M.MODE_ADD, M.MODE_FRESH }
local CHOICE_POPUPS = { [M.MODE_ADD] = "ROBOTOOLS_RTSETUP_ADD", [M.MODE_FRESH] = "ROBOTOOLS_RTSETUP_APPLY" }

--- Ask before applying the Preferred settings, or say right away why they can't be
local function AskApply(mode)
  mode = mode == M.MODE_ADD and M.MODE_ADD or M.MODE_FRESH
  Core.ProfileMatch.Run() -- a TSM profile renamed or deleted with the page open
  local ok, why = M.CanApply(nil, mode)
  if not ok then
    return M:Print(why)
  end

  UI.ShowConfirm(CHOICE_POPUPS[mode], AskText(mode), M.WaitingNote())
end

--- Reload, and write inside that reload. A reload asked for after the write can be blocked (Saves.lua)
local function ApplyAndReload(did, label, apply)
  UI.Reload(nil, function()
    if M.WriteInReload(did, label, apply) then
      Core.Sync.MarkSyncing() -- this write is the sync, so the next login takes TSM's groups as they are
    end
  end)
end

local GONE = "That backup isn't there anymore." -- deleted, or pushed out by newer ones, while the popup was up

--- Make the page's popups
local function CreatePopups()
  local Confirm = UI.Confirm
  --- Make a popup's Accept, which writes inside the reload. label(popup, data) names it if it fails
  local function ApplyThen(did, label, apply)
    return function(popup, data)
      ApplyAndReload(did, label(popup, data), function()
        return apply(popup, data)
      end)
    end
  end

  local function Preferred() return M.PREFERRED end
  -- The first %s is AskText, the second M.WaitingNote
  Confirm(
    "ROBOTOOLS_RTSETUP_APPLY",
    "%s%s" .. RELOADS,
    ApplyThen("applied", Preferred, function()
      return M.Apply(nil, M.MODE_FRESH)
    end),
    { module = M, context = "starting fresh with the " .. M.PREFERRED }
  )
  Confirm(
    "ROBOTOOLS_RTSETUP_ADD",
    "%s%s" .. RELOADS,
    ApplyThen("applied", Preferred, function()
      return M.Apply(nil, M.MODE_ADD)
    end),
    { module = M, context = "adding the " .. M.PREFERRED .. " to a copy of your TSM profile" }
  )
  -- The first %s is the setup's name, the second M.WaitingNote
  Confirm(
    "ROBOTOOLS_RTSETUP_APPLY_IMPORT",
    "Apply %s?\n\n" .. OVERWRITE .. "%s" .. RELOADS,
    ApplyThen("applied", function()
      return M.imported and ('"%s"'):format(tostring(M.imported.label)) or "the imported setup"
    end, function()
      if not M.imported then
        return false, "Nothing imported."
      end
      return M.Apply(M.imported)
    end),
    {
      module = M,
      context = "applying an imported TSM setup",
      window = function() return M.importWin end,
    }
  )
  -- The second %s is RestoreNote (Backups.lua)
  Confirm(
    "ROBOTOOLS_RTSETUP_RESTORE",
    'Restore "%s"?\n\n%s\n\nYour UI will reload.',
    ApplyThen("restored", function(_, save)
      return type(save) == "table" and M.BackupName(save) or "that backup"
    end, function(_, save)
      local index = M.SaveIndex(save)
      if not index then
        return false, GONE
      end
      return M.Restore(index)
    end),
    { module = M, context = "restoring a TSM backup" }
  )
  -- These hold the backup itself, not its spot: the list can shift while the popup is up
  Confirm("ROBOTOOLS_RTSETUP_DELETE", 'Delete backup "%s"?', function(_, save)
    local index = M.SaveIndex(save)
    if index then
      M.Delete(index)
    else
      M:Print(GONE)
    end

    if M.page then
      M.page:Reload()
    end
  end, { accept = DELETE or "Delete", module = M, context = "deleting a TSM backup" })

  Confirm("ROBOTOOLS_RTSETUP_RENAME", 'Rename backup "%s":', function(popup, save)
    local index = M.SaveIndex(save)
    local box = popup and popup.editBox
    if index then
      M.Rename(index, box and box:GetText() or "")
    else
      M:Print(GONE)
    end

    if M.page then
      M.page:Reload()
    end
  end, { editBox = true, module = M, context = "renaming a TSM backup" })
end

local IMPORT = Theme.SIZE.windows.import
local IMPORT_WIDTH, IMPORT_HEIGHT, IMPORT_MIN_HEIGHT = IMPORT.width, IMPORT.height, IMPORT.minHeight
local IMPORT_BOTTOM = 150 -- room under the paste box for the summary and the buttons
local IMPORT_EDGE = Theme.SIZE.edge -- from the window's edge to the summary
local IMPORT_BUTTON_WIDTH = 100

--- Open the window where a setup string is pasted. Import reads and previews it, then Apply asks
function M.OpenImportWindow()
  if not M.importWin then
    local win = UI.TextWindow("RoboTools_RTSetupImportWindow", {
      width = IMPORT_WIDTH,
      height = IMPORT_HEIGHT,
      strata = "DIALOG",
      title = "Import a setup",
      hint = "Paste a setup string, then Import. Nothing changes until you apply it.",
      bottom = IMPORT_BOTTOM,
      minHeight = IMPORT_MIN_HEIGHT,
      module = M,
    })
    M.importWin = win
    local pasteBox = win.box
    -- The error, or which setup it is and what it changes
    win.status = Theme.Text(win:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
    win.status:SetPoint("TOPLEFT", win, "BOTTOMLEFT", IMPORT_EDGE, IMPORT_BOTTOM - Theme.SIZE.pad)
    win.status:SetPoint("RIGHT", win, "RIGHT", -IMPORT_EDGE, 0)
    win.status:SetJustifyH("LEFT")
    win.status:SetJustifyV("TOP")
    win.import = UI.Button(win, IMPORT_BUTTON_WIDTH)
    win.import:SetText("Import")
    win.apply = UI.Button(win, IMPORT_BUTTON_WIDTH)
    win.apply:SetText("Apply")
    win.apply:Hide()
    UI.FooterRow(win, win.apply, win.import, { grip = true })
    --- Clear the summary and hide Apply, when the text changes or is about to be read again
    local function BackToImport()
      win.status:SetText("")
      win.apply:Hide()
    end

    win.import:SetScript(
      "OnClick",
      Core.Guard(M, "importing a setup", function()
        BackToImport()
        local ok, why = M.Import(pasteBox:GetText())
        if not ok then
          win.status:SetText(Theme.Code("negative") .. tostring(why) .. "|r")
          return
        end

        local imported = M.imported
        win.status:SetText(
          ('Imported: %s"%s"|r %s%s, TSM %s|r\n'):format(
            Gold(),
            tostring(imported.label),
            Dim(),
            tostring(imported.date),
            tostring(imported.tsmVersion)
          ) .. M.PreviewText(imported)
        )
        win.apply:Show()
        win.apply:SetEnabled(M.HasChanges(imported)) -- greyed out when there's nothing to change
      end)
    )
    win.apply:SetScript(
      "OnClick",
      Core.Guard(M, "asking before applying an imported setup", function()
        if M.imported then
          local ok, why = M.CanApply(M.imported) -- say no before the ask
          if not ok then
            return M:Print(why)
          end

          UI.ShowConfirm(
            "ROBOTOOLS_RTSETUP_APPLY_IMPORT",
            ('%s"%s"|r'):format(Gold(), tostring(M.imported.label)),
            M.WaitingNote()
          )
        end
      end)
    )
    pasteBox:HookScript("OnTextChanged", function(_, typedByPlayer)
      if typedByPlayer then
        BackToImport()
      end
    end)
  end

  local win = M.importWin
  win.box:SetText("")
  win.status:SetText("")
  win.apply:Hide()
  win:Show()
  win.box:SetFocus()
  return win
end

--- Add "Every character uses", the pick of the account's TSM profile. The section places it at each load
local function AddProfilePick(page)
  local profileLabel = Theme.Text(page.panel:CreateFontString(nil, "ARTWORK"), "text")
  profileLabel:SetText("Every character uses")
  page:TipOver(profileLabel, nil, "Select the TSM profile all characters should use.")
  -- Off is "", since a dropdown entry's value can't be nil
  local profileDropdown, refreshProfile = Options.Dropdown(
    page.panel,
    PROFILE_LIST_WIDTH,
    PROFILE_OFF,
    function()
      local entries = { { text = PROFILE_OFF, value = "" } }
      for _, name in ipairs(M.TSMProfiles()) do
        entries[#entries + 1] = { text = name, value = name }
      end
      return entries
    end,
    function(profile) return profile == (M.AccountProfile() or "") end,
    Core.Guard(M, "picking the account's TSM profile", function(profile)
      M.SetAccountProfile(profile)
      if profile == "" then
        M:Print("Each character keeps its own TSM profile.")
      else
        -- true: this line already says this character's own switch
        M:Print(('Every character on this account now uses TSM profile "%s".'):format(profile))
        M.KeepAccountProfile(true)
      end

      page:Reload()
    end)
  )
  profileDropdown:SetPoint("LEFT", profileLabel, "RIGHT", 8, 0)
  -- Shows while this character is on another profile than the pick. The gap clears the dropdown, taller than its label
  local profileNote = page:Note(profileLabel, "", nil, -12)
  page.profileLabel, page.profilePick, page.profileNote = profileLabel, profileDropdown, profileNote
  page:Loader(refreshProfile)
  return profileLabel, profileNote
end

--- Show the pick's new name after its TSM profile was renamed
function M.AccountProfileRenamed()
  local page = M.page
  if page and Options.ShownPageName() == page.outer.name then
    page:Reload()
  end
end

--- Write which TSM profile this character is on, when it isn't the account's pick
local function OtherProfileLine()
  local accountProfile, current = M.AccountProfile(), M.Profile()
  if not (accountProfile and current) or current == accountProfile then
    return ""
  end
  return ('This character is on TSM profile "%s".'):format(current)
end

--- Add the tour's own box, shown in place of the page's while the tour runs
local function AddSetupFace(page, infoNote)
  local setupBox = S.SetupRowFrame("tsm", page.panel, function()
    page:Reload()
  end)

  if setupBox then
    setupBox:SetPoint("TOPLEFT", infoNote, "BOTTOMLEFT", 0, -8)
  end

  page.setupBox = setupBox
  page:Loader(function()
    if not setupBox then
      return
    end

    local shown = S.IsGuided() and S.SetupRowShown(setupBox)
    setupBox:SetShown(shown)
    if shown and setupBox.Refresh then
      setupBox.Refresh()
    end
  end)
end

local APPLY_WIDTH = 140
local PROFILE_GAP = 8 -- above and below the profile pick, under the two choices

--- Add the Preferred settings to the Suite's page, and return where they end
local function AddPreferredSection(page, anchor)
  CreatePopups()
  M.page = page
  local info = page:Text(anchor, "", nil, -8)
  page:TipOver(info, M.PREFERRED, function()
    local profile = ('TSM profile "%s"'):format(M.TargetProfile())
    local infoTip = "The custom sources, groups, operations and settings RoboTools recommends, in one click."
      .. "\n\nBoth choices put them in "
      .. profile
      .. " and move every character to it. The profile you're on isn't "
      .. "changed."
      .. "\n\nKeep my TSM groups copies your profile into "
      .. profile
      .. " first and adds ours beside your own. Start "
      .. "fresh makes "
      .. profile
      .. " with only ours."
    local preferred = ns.RTSetupData
    local made = type(preferred) == "table" and ("\n\nMade with TSM %s."):format(tostring(preferred.tsmVersion)) or ""
    return infoTip .. made
  end)

  local infoNote = page:Note(info) -- a newer version, or parts an Apply skips
  -- Already applied, or why it can't be
  local preview = page:Note(infoNote, "", nil, -8)
  --- Get the room the profile pick takes under the two choices
  local function ProfileRoom()
    local dropdown, note = page.profilePick, page.profileNote
    local room = PROFILE_GAP + (tonumber(dropdown and dropdown:GetHeight()) or 0) + PROFILE_GAP
    if note and note:IsShown() then
      room = room + (tonumber(note:GetHeight()) or 0)
    end

    return room
  end

  -- The page's own pick, never the tour's, or the tour's Finish would apply it
  local choiceBox = M.ChoiceBox(page.panel, function()
    return page.pick
  end, function(mode)
    if mode then
      page.pick = mode
    end
    page:Reload()
  end, function()
    return false
  end, true, ProfileRoom)

  choiceBox:SetPoint("TOPLEFT", infoNote, "BOTTOMLEFT", 0, -8)
  local applyButton = Options.SmallButton(page.panel, "Apply", APPLY_WIDTH)
  applyButton:SetPoint("TOPLEFT", choiceBox, "BOTTOMLEFT", 0, -8)
  applyButton:SetScript(
    "OnClick",
    Core.Guard(M, "asking before applying the Preferred settings", function()
      AskApply(page.pick)
    end)
  )
  local profileLabel, profileNote = AddProfilePick(page)
  -- Where the next section starts. Placed at each load, below
  local sectionEnd = page:Marker(nil)
  sectionEnd.rtAnchorOnly = true
  page.preferredEnd = sectionEnd
  page.choiceBox, page.applyButton, page.info, page.preview = choiceBox, applyButton, info, preview
  page.infoNote = infoNote
  page:Loader(function()
    info:SetText(M.InfoText())
    if page.pick ~= M.MODE_ADD and page.pick ~= M.MODE_FRESH then
      page.pick = M.Choice()
    end

    local guided, offered = S.IsGuided(), M.ChoiceOffered()
    local picked = page.pick
    if guided then
      picked = M.SetupPick()
    end

    infoNote:Set(M.InfoNote(picked), "warn")
    local why = M.CantApplyWhy()
    if why then
      preview:Set(why, "bad")
    else
      preview:Set(M.AppliedLine(true, (M.PreferredPreview(page.pick))), "good")
    end

    preview:SetShown(not guided and not offered)
    choiceBox:SetShown(not guided and offered)
    applyButton:SetShown(not guided and offered)
    profileNote:Set(guided and "" or OtherProfileLine(), "warn") -- before the box, whose room counts this note
    if offered then
      choiceBox.Refresh()
    end

    local can = M.HasChanges(nil, page.pick)
    applyButton:SetEnabled(can)
    -- An older version's setup in another profile is done, so Apply doesn't glow until a newer version is out
    local stands = M.AppliedElsewhere() and not M.NewerThanApplied()
    Options.Glow(applyButton, can and page.pick == M.Choice() and not stands and not M.OnlyOwnSettingsChange(page.pick))
    profileLabel:ClearAllPoints()
    if offered then
      local dropdownHeight = tonumber(page.profilePick:GetHeight()) or 0
      profileLabel:SetPoint("LEFT", choiceBox.slot, "TOPLEFT", 0, -(PROFILE_GAP + dropdownHeight / 2))
    else
      profileLabel:SetPoint("TOPLEFT", preview, "BOTTOMLEFT", 0, -16)
    end

    profileLabel:SetShown(not guided)
    page.profilePick:SetShown(not guided)
  end)

  AddSetupFace(page, infoNote)
  -- Added after AddSetupFace, whose loader shows or hides the tour's box
  page:Loader(function()
    sectionEnd:ClearAllPoints()
    if S.IsGuided() then
      local last = page.setupBox and page.setupBox:IsShown() and page.setupBox or infoNote
      sectionEnd:SetPoint("TOPLEFT", last, "BOTTOMLEFT", 0, 0)
    elseif page.applyButton:IsShown() then
      sectionEnd:SetPoint("TOPLEFT", page.applyButton, "BOTTOMLEFT", 0, -8)
    else
      sectionEnd:SetPoint("TOPLEFT", profileNote, "BOTTOMLEFT", 0, -8)
    end
  end)

  return sectionEnd
end

S.AddPageSection(M, AddPreferredSection)

-- Done once TSM's App Helper is loaded
S.AddGettingStartedStep(M, "Get the TSM Desktop App (App Helper)", M.HasAppHelper, function()
  UI.OpenCopyWindow("TSM Desktop App", M.APP_HELPER_TEXT .. "\n\nhttps://tradeskillmaster.com")
end, 1)
