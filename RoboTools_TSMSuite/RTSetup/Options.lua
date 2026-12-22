-- RT Setup: its parts of the Suite's page (it has no page of its own). In the "TSM Sync" group:
-- RoboTools Preferred TSM Settings, which mirrors the tour's TSM step: the version line, then the tour's own
-- box (Panel.lua's M.ChoiceBox: Keep my TSM groups or Start fresh as a pick of one, with what it changes) and one
-- Apply while either choice has something to do, else the one line that says so; then the TSM profile every
-- character uses. The Backups section, low on the page, is Backups.lua's. Apply and Restore ask first, then reload
-- the UI; the asks (popups) for both live here, with the import window. Also here: the Getting started step for
-- TSM's App Helper.
-- While the tour runs (it holds the TSM pick until its Finish), the tour's own row takes the box's place and the
-- controls that write TSM hide (AddSetupFace). What an Apply would change, in words (M.PreviewText), is Preview.lua's.
-- Keep the player-facing text short.

local _, ns = ...
local Core, M, S = ns.Core, ns.RTSetup, ns.Suite
local Options, Theme, UI = Core.Options, Core.Theme, Core.UI
local Plural = M.Plural -- (Preview.lua's)

-- Color codes for the page's text (close each with "|r"): gold = the word to notice, dim = less important,
-- good = done (a state line of its own is a Page:Note instead). Read as each line is written, like every page, so a
-- theme switched in TSM shows here too
local function Gold() return Options.Code("key") end
local function Dim() return Options.Code("dim") end
local function Good() return Options.Code("good") end -- (green: nothing left to do)
local PROFILE_LIST_WIDTH = 250 -- the account's TSM profile dropdown
local PROFILE_OFF = "Off (each keeps its own)" -- (short enough to show whole in the dropdown, kitchen C42)

-- A newer version of the Preferred settings is out than the one applied: the words that say so, for a warn note
-- (Page:Note) under the Suite page's version line, and on the setup's TSM box, which is ticked for that reason
-- (Panel.lua). "" when it isn't.
function M.NewerNote()
  local applied = M.db.global.applied
  if not (applied and M.NewerThanApplied()) then return "" end
  return ("Newer than the version you applied (%s)."):format(tostring(applied.date))
end
local NewerNote = M.NewerNote

-- Version line for the Preferred settings, with " - applied to TSM profile: <profile>" when this version is the one
-- applied (the record is one per account and names the profile it went to, never the "Every character uses" pick:
-- on another pick the line stays true, and M.AppliedLine says where to switch). The TSM version they were made with
-- is in the line's hover, and in the note under it only when it explains something (three TSM versions on one page
-- read like a mismatch).
function M.InfoText()
  local preferred = ns.RTSetupData
  if type(preferred) ~= "table" then return "" end
  local text = ("Version %s"):format(tostring(preferred.date))
  local applied = M.db.global.applied
  if applied and not M.NewerThanApplied() then
    local where = type(applied.profile) == "string" and (" to TSM profile: %s"):format(applied.profile) or ""
    text = text .. Good() .. " - applied" .. where .. "|r"
  end
  return text
end

-- The warn note under the version line (Page:Note): a newer version than the one applied, and settings made with
-- another TSM version (named there: it explains the skip). "" when there's neither.
function M.InfoNote()
  local lines = {}
  if NewerNote() ~= "" then lines[#lines + 1] = NewerNote() end
  local preferred = ns.RTSetupData
  local installedDBVersion = M.DBVersion()
  if type(preferred) == "table" and installedDBVersion and preferred.tsmDBVersion
    and installedDBVersion ~= preferred.tsmDBVersion then
    lines[#lines + 1] = ("Made with TSM %s: anything this TSM keeps another way is skipped."):format(
      tostring(preferred.tsmVersion))
  end
  return table.concat(lines, "\n")
end

-- (the last line of every ask that reloads, after any note the ask adds)
local RELOADS = "\n\nYour UI will reload."

local OVERWRITE = "Your matching TSM custom sources, groups, operations and settings will be overwritten."

-- What each choice of the Preferred settings asks: it says what will happen before anything does, and
-- names the profile it writes, M.PREFERRED_PROFILE ("RoboTools"). Three asks, by the choice's plan (M.ApplyPlan).
-- Picking the old profile again undoes the groups and operations; custom sources and TSM's
-- settings (Start fresh's, and TSM's own tooltip blocks that either choice turns off) are one set for every profile,
-- so the asks say so.
-- (each ask is short, and still names everything it changes before Accept: what it makes, where every character
-- goes, the way back, what every profile shares, Base Group. The groups held Do Not Sell and the waiting moves come
-- after, DoNotSellNote. The backup still always happens, but no ask says so.)
-- (what the player-wins rules still take over: RoboTools' own sources, a stock Base Group Auctioning; %s = "the
-- copy's" or "its")
local SHARED_SOURCES = "\n\nCustom sources are shared by every profile: only RoboTools' own are updated or taken " ..
  "out. If %s Base Group still has TSM's default Auctioning operation, it gets ours."
local BESIDE = "A group with the same name as one of ours gets ours beside it, as \"<Name> " ..
  Core.Config.RT_TAG .. "\"."
local GO_BACK = "pick it again in RoboTools' \"Every character uses\" or in TSM's profiles to go back."
-- Keep my TSM groups, the first time (the two %s are the profile this character is on)
local KEEP_ASK = ("Keep my TSM groups?\n\nCopies your TSM profile \"%%s\" to a new one, \"%s\", adds RoboTools' " ..
  "pricing and posting rules and groups to the copy, and moves every character to it. " .. BESIDE ..
  "\n\n\"%%s\" isn't changed: " .. GO_BACK .. SHARED_SOURCES:format("the copy's")):format(M.PREFERRED_PROFILE)
-- Start fresh, the first time: it replaces what every profile shares, so that stays in the ask
local FRESH_ASK = ("Start fresh?\n\nMakes a new TSM profile, \"%s\", with only RoboTools' pricing and posting " ..
  "rules and groups, and moves every character to it.\n\nThe profile you're on keeps its groups: " .. GO_BACK ..
  "\n\nEvery profile shares custom sources and TSM settings: ours replace same-named ones, and RoboTools' old " ..
  "unused ones are taken out."):format(M.PREFERRED_PROFILE)
-- Either choice once TSM has that profile (a rerun): only what is missing there, by the player-wins rules
local UPDATE_ASK = ("Update your TSM profile \"%s\"?\n\nAdds only what it's missing of RoboTools' pricing and " ..
  "posting rules and groups, and moves every character to it. Nothing in it is renamed, moved or replaced. " ..
  BESIDE .. SHARED_SOURCES:format("its")):format(M.PREFERRED_PROFILE)

-- The ask for a choice (mode), by its plan
local function AskText(mode)
  local plan = M.ApplyPlan(mode)
  if plan.copyFrom then return KEEP_ASK:format(tostring(plan.copyFrom), tostring(plan.copyFrom)) end
  return plan.rules == M.MODE_ADD and UPDATE_ASK or FRESH_ASK
end

-- The two choices, Keep my TSM groups first (the recommended one): their names on this page's buttons and the setup
-- box's picks (Panel.lua), and each one's ask
M.CHOICE_LABELS = { [M.MODE_ADD] = "Keep my TSM groups", [M.MODE_FRESH] = "Start fresh" }
M.CHOICE_ORDER = { M.MODE_ADD, M.MODE_FRESH }
local CHOICE_POPUPS = { [M.MODE_ADD] = "ROBOTOOLS_RTSETUP_ADD", [M.MODE_FRESH] = "ROBOTOOLS_RTSETUP_APPLY" }

-- The ask names the player's groups the player-wins rules keep Do Not Sell (Compare.lua's AddedFields): "" when
-- there are none, or the choice doesn't write by them (Start fresh's own empty profile)
local function DoNotSellNote(mode)
  local changes = M.Check() and M.PreferredPreview(mode)
  local count = changes and changes.doNotSell or 0
  if count == 0 then return "" end
  return ("\n\n%s of yours %s no operations, so %s set to stay Do Not Sell when Base Group gets ours."):format(
    Plural(count, "group"), count == 1 and "has" or "have", count == 1 and "it is" or "they are")
end

-- Opens the ask for the Preferred settings' Apply by the choice (mode)
-- (a choice that would be refused says why now, before its ask: after the accept it reloads first)
local function AskApply(mode)
  mode = mode == M.MODE_ADD and M.MODE_ADD or M.MODE_FRESH
  local ok, why = M.CanApply(nil, mode)
  if not ok then return M:Print(why) end
  local blocksOff = M.BlocksOffNote(mode)
  UI.ShowConfirm(CHOICE_POPUPS[mode], AskText(mode),
    (blocksOff ~= "" and "\n\n" .. blocksOff or "") .. DoNotSellNote(mode) .. M.WaitingNote())
end

-- An ask's Accept (inside the confirm's click): the reload is asked for first, then the write runs in it (UI.Reload's
-- prepare): the write cancels any waiting group changes, which redraws their footers in other
-- windows, and a reload asked for after that can be blocked. What stops the write there is said after the reload
-- (M.WriteInReload); the check before the ask (M.CanApply, M.CanRestore) makes that rare. did and label as
-- M.WriteInReload's; apply() -> true, or false + why.
local function ApplyAndReload(did, label, apply)
  UI.Reload(nil, function()
    if M.WriteInReload(did, label, apply) then
      Core.Sync.MarkSyncing() -- (this write is the sync: the next login takes TSM's groups as they are)
    end
  end)
end

local GONE = "That backup isn't there anymore." -- (deleted, or pushed out by newer ones, while a popup asked)

local function CreatePopups()
  local Confirm = UI.Confirm
  -- Reloads, then runs apply(popup, data) in that reload: ApplyAndReload, with nothing hidden first (this runs
  -- inside the confirm popup's Accept, see UI.Reload). label(popup, data) = what the line after says it couldn't do.
  local function ApplyThen(did, label, apply)
    return function(popup, data)
      ApplyAndReload(did, label(popup, data), function() return apply(popup, data) end)
    end
  end
  local function Preferred() return M.PREFERRED end
  -- (each choice's ask: the first %s is its text by its plan, AskText, the second its notes: TSM's blocks that go off
  -- (M.BlocksOffNote), the groups held Do Not Sell and M.WaitingNote(), the group changes Apply cancels, or nothing)
  Confirm("ROBOTOOLS_RTSETUP_APPLY", "%s%s" .. RELOADS,
    ApplyThen("applied", Preferred, function() return M.Apply(nil, M.MODE_FRESH) end),
    { module = M, context = "starting fresh with the " .. M.PREFERRED })
  Confirm("ROBOTOOLS_RTSETUP_ADD", "%s%s" .. RELOADS,
    ApplyThen("applied", Preferred, function() return M.Apply(nil, M.MODE_ADD) end),
    { module = M, context = "adding the " .. M.PREFERRED .. " to a copy of your TSM profile" })
  -- (the first %s is the setup's quoted name, in gold like the import window's summary)
  Confirm("ROBOTOOLS_RTSETUP_APPLY_IMPORT", "Apply %s?\n\n" .. OVERWRITE .. "%s" .. RELOADS,
    ApplyThen("applied", function()
      return M.imported and ("\"%s\""):format(tostring(M.imported.label)) or "the imported setup"
    end, function()
      if not M.imported then return false, "Nothing imported." end
      return M.Apply(M.imported)
    end), { module = M, context = "applying an imported TSM setup", window = function() return M.importWin end })
  -- (the second %s is RestoreNote(save): what this backup puts back, then the waiting note)
  Confirm("ROBOTOOLS_RTSETUP_RESTORE", "Restore \"%s\"?\n\n%s\n\nYour UI will reload.",
    ApplyThen("restored", function(_, save)
      return type(save) == "table" and M.BackupName(save) or "that backup"
    end, function(_, save)
      local index = M.SaveIndex(save)
      if not index then return false, GONE end
      return M.Restore(index)
    end), { module = M, context = "restoring a TSM backup" })
  -- (each popup holds the backup itself, not its spot in the list: the list can shift while the popup is up)
  Confirm("ROBOTOOLS_RTSETUP_DELETE", "Delete backup \"%s\"?", function(_, save)
    local index = M.SaveIndex(save)
    if index then M.Delete(index) else M:Print(GONE) end
    if M.page then M.page:Reload() end
  end, { accept = DELETE or "Delete", module = M, context = "deleting a TSM backup" })
  Confirm("ROBOTOOLS_RTSETUP_RENAME", "Rename backup \"%s\":", function(popup, save)
    local index = M.SaveIndex(save)
    local box = popup and popup.editBox
    if index then M.Rename(index, box and box:GetText() or "") else M:Print(GONE) end
    if M.page then M.page:Reload() end
  end, { editBox = true, module = M, context = "renaming a TSM backup" })
end

-- The import popup (its own window, not on the settings page): paste a string, Import reads it and shows
-- which setup it is and what applying it changes, then Apply (asks first, then reloads). Changing the pasted
-- text puts it back to Import.
local IMPORT = Theme.SIZE.windows.import -- its sizes; the shortest its grip makes it keeps a few lines of paste box
local IMPORT_WIDTH, IMPORT_HEIGHT, IMPORT_MIN_HEIGHT = IMPORT.width, IMPORT.height, IMPORT.minHeight
local IMPORT_BOTTOM = 150 -- room under the paste box for the summary and the buttons
local IMPORT_EDGE = Theme.SIZE.edge -- the window's edge to the summary (a text window's own margin)
local IMPORT_BUTTON_WIDTH = 100
function M.OpenImportWindow()
  if not M.importWin then
    local win = UI.TextWindow("RoboTools_RTSetupImportWindow", { width = IMPORT_WIDTH, height = IMPORT_HEIGHT,
      strata = "DIALOG", title = "Import a setup",
      hint = "Paste a setup string, then Import. Nothing changes until you apply it.",
      bottom = IMPORT_BOTTOM, minHeight = IMPORT_MIN_HEIGHT, module = M })
    M.importWin = win
    local pasteBox = win.box
    -- The summary under the paste box: the error, or which setup it is and what applying it changes
    win.status = Theme.Text(win:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
    win.status:SetPoint("TOPLEFT", win, "BOTTOMLEFT", IMPORT_EDGE, IMPORT_BOTTOM - Theme.SIZE.pad)
    win.status:SetPoint("RIGHT", win, "RIGHT", -IMPORT_EDGE, 0)
    win.status:SetJustifyH("LEFT")
    win.status:SetJustifyV("TOP")
    -- (one footer row: Apply, the main action, on the left once Import has read a setup; Import on the right)
    win.import = UI.Button(win, IMPORT_BUTTON_WIDTH)
    win.import:SetText("Import")
    win.apply = UI.Button(win, IMPORT_BUTTON_WIDTH)
    win.apply:SetText("Apply")
    win.apply:Hide()
    UI.FooterRow(win, win.apply, win.import, { grip = true })
    local function BackToImport()
      win.status:SetText("")
      win.apply:Hide()
    end
    win.import:SetScript("OnClick", Core.Guard(M, "importing a setup", function()
      BackToImport()
      local ok, why = M.Import(pasteBox:GetText())
      if not ok then
        win.status:SetText(Theme.Code("negative") .. tostring(why) .. "|r")
        return
      end
      local imported = M.imported
      win.status:SetText(("Imported: %s\"%s\"|r %s%s, TSM %s|r\n"):format(Gold(), tostring(imported.label), Dim(),
        tostring(imported.date), tostring(imported.tsmVersion)) .. M.PreviewText(imported))
      win.apply:Show()
      win.apply:SetEnabled(M.HasChanges(imported)) -- ("Nothing to change" always means greyed out)
    end))
    win.apply:SetScript("OnClick", Core.Guard(M, "asking before applying an imported setup", function()
      if M.imported then
        local ok, why = M.CanApply(M.imported) -- (refused: said now, before the ask)
        if not ok then return M:Print(why) end
        UI.ShowConfirm("ROBOTOOLS_RTSETUP_APPLY_IMPORT", ("%s\"%s\"|r"):format(Gold(), tostring(M.imported.label)),
          M.WaitingNote())
      end
    end))
    pasteBox:HookScript("OnTextChanged", function(_, typedByPlayer) if typedByPlayer then BackToImport() end end)
  end
  local win = M.importWin
  win.box:SetText("")
  win.status:SetText("")
  win.apply:Hide()
  win:Show()
  win.box:SetFocus()
  return win
end

-- RT Setup lives on the Suite's page (no page of its own): the Preferred settings in its "TSM Sync" group, and
-- "Backups" low on the page (Backups.lua). M.page is the Suite's page.

-- The TSM profile pick: right under the two choices while there is something to apply (in the box's room for it,
-- so what the pick changes and Apply come after it), else under the line that says there's nothing to change (also
-- the way back after either choice): the profile every character on the account uses (Apply sets it; picking one
-- here switches you now). Placed by the section's loader. Returns its label.
local function AddProfilePick(page)
  local profileLabel = Theme.Text(page.panel:CreateFontString(nil, "ARTWORK"), "text")
  profileLabel:SetText("Every character uses")
  page:TipOver(profileLabel, nil, "Select the TSM profile all characters should use.")
  -- (the dropdown hands back "" for Off: a dropdown entry's value can't be nil)
  local profileDropdown, refreshProfile = Options.Dropdown(page.panel, PROFILE_LIST_WIDTH, PROFILE_OFF,
    function()
      local entries = { { text = PROFILE_OFF, value = "" } }
      for _, name in ipairs(M.TSMProfiles()) do entries[#entries + 1] = { text = name, value = name } end
      return entries
    end,
    function(profile) return profile == (M.AccountProfile() or "") end,
    Core.Guard(M, "picking the account's TSM profile", function(profile)
      M.SetAccountProfile(profile)
      if profile == "" then
        M:Print("Each character keeps its own TSM profile.")
      else
        -- (one line: this character's own switch is said by this one, not by a second)
        M:Print(("Every character on this account now uses TSM profile \"%s\"."):format(profile))
        M.KeepAccountProfile(true)
      end
      page:Reload()
    end))
  profileDropdown:SetPoint("LEFT", profileLabel, "RIGHT", 8, 0)
  -- (a warn note under it while this character is on another profile than the account's pick: the player moved it in
  -- TSM after the pick, which moves each character once; folded away otherwise. Clears the dropdown, which is
  -- taller than its label.)
  local profileNote = page:Note(profileLabel, "", nil, -12)
  page.profileLabel, page.profilePick, page.profileNote = profileLabel, profileDropdown, profileNote
  page:Loader(refreshProfile)
  return profileLabel, profileNote
end

-- The profile note's words: "" unless the account has a pick and this character is on another profile
local function OtherProfileLine()
  local accountProfile, current = M.AccountProfile(), M.Profile()
  if not (accountProfile and current) or current == accountProfile then return "" end
  return ("This character is on TSM profile \"%s\"."):format(current)
end

-- The tour's face of the section: while the tour runs, the setup's TSM box (Panel.lua's row, drawn here with
-- S.SetupRowFrame: held until the tour's Finish) sits under the version line and its note, which stay, so the lit
-- section is never empty (the box folds away when neither choice has anything to do); the page's own box, Apply,
-- the line under them and the profile pick hide (AddPreferredSection). page.setupBox = the tour's box.
local function AddSetupFace(page, infoNote)
  local setupBox = S.SetupRowFrame("tsm", page.panel, function() page:Reload() end)
  if setupBox then setupBox:SetPoint("TOPLEFT", infoNote, "BOTTOMLEFT", 0, -8) end
  page.setupBox = setupBox
  page:Loader(function()
    if not setupBox then return end
    local shown = S.IsGuided() and S.SetupRowShown(setupBox)
    setupBox:SetShown(shown)
    if shown and setupBox.Refresh then setupBox.Refresh() end
  end)
end

-- RoboTools Preferred TSM Settings outside the tour mirror the tour's TSM step: the version
-- line and its note, then, while either choice has something to do (M.ChoiceOffered), the tour's box with the page's
-- own pick (page.pick: never the tour's draft, so nothing picked here rides into a tour's Finish; it starts on the
-- choice last made, else Keep) and one Apply that opens that choice's ask; with nothing to do, the one line that says
-- so ("Already applied. Nothing to change.", or where to switch). Then "Every character uses". Apply glows while the
-- pick is the choice last made (else Keep) and has something to do, never for a setup an older version applied into
-- another profile (M.AppliedElsewhere) until a newer version is out: a setup that's applied is finished.
local APPLY_WIDTH = 140
local PROFILE_GAP = 8 -- above and below the profile pick, where it sits under the two choices
local function AddPreferredSection(page, anchor)
  CreatePopups()
  M.page = page
  local info = page:Text(anchor, "", nil, -8)
  -- (a paragraph per thought, and the profile named as a TSM profile each time)
  local profile = ("TSM profile \"%s\""):format(M.PREFERRED_PROFILE)
  local infoTip = "The custom sources, groups, operations and settings RoboTools recommends, in one click." ..
    "\n\nBoth choices put them in " .. profile .. " and move every character to it. The profile you're on isn't " ..
    "changed." ..
    "\n\nKeep my TSM groups copies your profile into " .. profile .. " first and adds ours beside your own. Start " ..
    "fresh makes " .. profile .. " with only ours."
  page:TipOver(info, M.PREFERRED, function()
    local preferred = ns.RTSetupData
    local made = type(preferred) == "table" and ("\n\nMade with TSM %s."):format(tostring(preferred.tsmVersion)) or ""
    return infoTip .. made
  end)
  local infoNote = page:Note(info) -- (newer than applied, another TSM version: folded away when there's neither)
  -- (the note while there's nothing to do: a good one, Already applied; a bad one, why it can't be applied at all)
  local preview = page:Note(infoNote, "", nil, -8)
  -- (the room the profile pick takes under the two choices: its dropdown, and its note when that shows)
  local function ProfileRoom()
    local dropdown, note = page.profilePick, page.profileNote
    local room = PROFILE_GAP + (tonumber(dropdown and dropdown:GetHeight()) or 0) + PROFILE_GAP
    if note and note:IsShown() then room = room + (tonumber(note:GetHeight()) or 0) end
    return room
  end
  local choiceBox = M.ChoiceBox(page.panel, function() return page.pick end, function(mode)
    if mode then page.pick = mode end
    page:Reload()
  end, function() return false end, true, ProfileRoom)
  choiceBox:SetPoint("TOPLEFT", infoNote, "BOTTOMLEFT", 0, -8)
  local applyButton = Options.SmallButton(page.panel, "Apply", APPLY_WIDTH)
  applyButton:SetPoint("TOPLEFT", choiceBox, "BOTTOMLEFT", 0, -8)
  applyButton:SetScript("OnClick", Core.Guard(M, "asking before applying the Preferred settings",
    function() AskApply(page.pick) end))
  local profileLabel, profileNote = AddProfilePick(page)
  -- (what the next section hangs under: the profile pick, with room for its dropdown, taller than the label, or the
  -- note under it; a folded note sits right at the label's foot. Placed at each load, below: while the tour runs
  -- the pick hides and the section ends under the tour's face of it)
  local sectionEnd = page:Marker(nil)
  sectionEnd.rtAnchorOnly = true
  page.preferredEnd = sectionEnd
  page.choiceBox, page.applyButton, page.info, page.preview = choiceBox, applyButton, info, preview
  page.infoNote = infoNote
  page:Loader(function()
    info:SetText(M.InfoText())
    infoNote:Set(M.InfoNote(), "warn")
    if page.pick ~= M.MODE_ADD and page.pick ~= M.MODE_FRESH then page.pick = M.Choice() end
    local guided, offered = S.IsGuided(), M.ChoiceOffered()
    local why = M.CantApplyWhy()
    if why then preview:Set(why, "bad") else preview:Set(M.AppliedLine(true), "good") end
    preview:SetShown(not guided and not offered)
    choiceBox:SetShown(not guided and offered)
    applyButton:SetShown(not guided and offered)
    profileNote:Set(guided and "" or OtherProfileLine(), "warn") -- (before the box: its room counts the note)
    if offered then choiceBox.Refresh() end
    local can = M.HasChanges(nil, page.pick)
    applyButton:SetEnabled(can)
    local stands = M.AppliedElsewhere() and not M.NewerThanApplied()
    Options.Glow(applyButton, can and page.pick == M.Choice() and not stands and not M.OnlyBlocksChange(page.pick))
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
  -- (after the setup face's own load, which shows or hides the tour's box)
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

S.AddPageSection("start", M, AddPreferredSection)

-- Getting started step on the Suite page: done once TSM's App Helper is loaded. The button shows where to get it,
-- in a window you can copy from.
S.AddGettingStartedStep(M, "Get the TSM Desktop App (App Helper)", M.HasAppHelper, function()
  UI.OpenCopyWindow("TSM Desktop App", M.APP_HELPER_TEXT .. "\n\nhttps://tradeskillmaster.com")
end, 1)
