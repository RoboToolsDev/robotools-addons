-- RT Setup: its parts of the Suite's page (it has no page of its own), all in the "TSM Sync and Backups" group:
-- RoboTools Preferred TSM Settings (the TSM profile every character uses, then the two choices, Keep my TSM groups
-- and Start fresh, with what each changes); Share a setup: Export and Import (each in its own window); Saved backups (a
-- dropdown of your backups, "Backup 01 - <when>" with the one in use marked, Restore / Rename / Delete beside it,
-- Back up at the bottom). Apply and Restore ask first, then reload the UI. Also here: the Getting started step for
-- TSM's App Helper. While the tour is on the Suite's step, the Preferred settings show the setup's TSM box
-- (Panel.lua's row: the two choices as a pick of one) in place of the controls that write TSM, and Share and Saved
-- backups are hidden (AddSetupFace, HideWhileGuided). What an Apply would change, in words (M.PreviewText), is
-- Preview.lua's.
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
local BACKUP_LIST_WIDTH = 330 -- the backups dropdown (at the section's left edge, its names fill it)
local BACKUP_BUTTON_WIDTH = 70 -- Restore / Rename / Delete beside it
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

-- Version line for the Preferred settings, with " - applied" when this version is the one applied
function M.InfoText()
  local preferred = ns.RTSetupData
  if type(preferred) ~= "table" then return "" end
  local text = ("Version %s (TSM %s)"):format(tostring(preferred.date), tostring(preferred.tsmVersion))
  if M.db.global.applied and not M.NewerThanApplied() then text = text .. Good() .. " - applied|r" end
  return text
end

-- The warn note under the version line (Page:Note): a newer version than the one applied, and settings made with
-- another TSM version. "" when there's neither.
function M.InfoNote()
  local lines = {}
  if NewerNote() ~= "" then lines[#lines + 1] = NewerNote() end
  local preferred = ns.RTSetupData
  local installedDBVersion = M.DBVersion()
  if type(preferred) == "table" and installedDBVersion and preferred.tsmDBVersion
    and installedDBVersion ~= preferred.tsmDBVersion then
    lines[#lines + 1] = "Made with another TSM version: anything that doesn't fit is skipped."
  end
  return table.concat(lines, "\n")
end

-- The line under the backups dropdown, only for a backup made with another TSM version that has something this TSM
-- can't take ("" otherwise: the dropdown's name already says which backup and when). It names what a Restore skips
-- ("operations skipped", not "parts"); the full list is in its hover. Also returns that list.
local WONT_FIT_SHOWN = 2 -- names on the line itself; the rest read "and N more"
local WONT_FIT_TIP = "This TSM keeps these another way, so Restore leaves yours as they are:"
local function OtherVersionLine(save)
  if not (save.tsmVersion and save.tsmVersion ~= M.TSMVersion()) then return "", {} end
  local names = M.WontFit(save)
  if #names == 0 then return "", names end
  local shown = {}
  for index = 1, math.min(#names, WONT_FIT_SHOWN) do shown[index] = names[index] end
  local what = table.concat(shown, ", ")
  if #names > WONT_FIT_SHOWN then what = ("%s and %d more"):format(what, #names - WONT_FIT_SHOWN) end
  return ("Other TSM version (%s): %s skipped."):format(tostring(save.tsmVersion), what), names
end

-- (the last line of every ask that reloads, after any note the ask adds)
local RELOADS = "\n\nYour UI will reload."

local OVERWRITE = "Your matching TSM custom sources, groups, operations and settings will be overwritten. Your " ..
  "current setup is backed up first."

-- What each choice of the Preferred settings asks: it says what will happen before anything does, and
-- names the profile it writes, M.PREFERRED_PROFILE ("RoboTools"). Three asks, by the choice's plan (M.ApplyPlan).
-- Picking the old profile again undoes the groups and operations; custom sources (and Start fresh's TSM settings)
-- are one set for every profile, so the asks say so.
-- (what the player-wins rules still take over: RoboTools' own sources, a stock Base Group Auctioning; %s = "the
-- copy's" or "its")
local SHARED_SOURCES = "\n\nOnly RoboTools' own custom sources are updated and its old unused ones taken out (every " ..
  "profile shares them), and %s Base Group gets RoboTools' Auctioning operation if it still has TSM's default " ..
  "one. Your setup is backed up " ..
  "first."
local BESIDE = "a group of yours with the same name as one of ours gets ours beside it, as \"<Name> " ..
  Core.Config.RT_TAG .. "\"."
local GO_BACK = "pick it again in \"Every character uses\" on this page to go back."
-- Keep my TSM groups, the first time (the two %s are the profile this character is on)
local KEEP_ASK = ("Keep my TSM groups?\n\nThis copies your TSM profile \"%%s\" to a new one named \"%s\", adds " ..
  "RoboTools' recommended pricing and posting rules and the groups your bags show to the copy, and switches every " ..
  "character to it. In the copy your groups, items and operations stay as they are; " .. BESIDE ..
  "\n\nYour profile \"%%s\" isn't changed: " .. GO_BACK .. SHARED_SOURCES:format("the copy's")):format(
  M.PREFERRED_PROFILE)
-- Start fresh, the first time (the profile gets the groups your bags show, and the items RoboTools keeps move into
-- theirs)
local FRESH_ASK = ("Start fresh?\n\nThis makes a TSM profile named \"%s\" with only RoboTools' recommended pricing " ..
  "and posting rules and the groups your bags show, moves the items RoboTools keeps into Equipment, Quest and Keys, " ..
  "and switches every character to it.\n\nThe profile you're on now keeps its groups and operations: " .. GO_BACK ..
  "\n\nCustom sources and TSM settings with the same names are replaced (every profile shares them), and " ..
  "RoboTools' old custom sources that nothing uses are taken out, after a backup."):format(M.PREFERRED_PROFILE)
-- Either choice once TSM has that profile (a rerun): only what is missing there, by the player-wins rules
local UPDATE_ASK = ("Update your TSM profile \"%s\"?\n\nTSM already has a profile named \"%s\", so this only adds " ..
  "what it is missing of RoboTools' recommended pricing and posting rules and groups, and switches every character " ..
  "to it. Nothing in it is renamed, moved or replaced; " .. BESIDE .. SHARED_SOURCES:format("its")):format(
  M.PREFERRED_PROFILE, M.PREFERRED_PROFILE)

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
local function AskApply(mode)
  mode = mode == M.MODE_ADD and M.MODE_ADD or M.MODE_FRESH
  UI.ShowConfirm(CHOICE_POPUPS[mode], AskText(mode), DoNotSellNote(mode) .. M.WaitingNote())
end

-- Applies (backup first, M.Apply) and reloads when it worked, else says why. Runs inside a click (a confirm's
-- Accept): the reload is asked for right after the apply, and this file hides nothing first (see
-- UI.Reload). The apply itself cancels any waiting group changes, and that redraws their footers in other windows.
local function ApplyAndReload(apply)
  local ok, why = apply()
  if ok then
    Core.Sync.MarkSyncing() -- (this write is the sync: the next login takes TSM's groups as they are)
    UI.Reload()
  else
    M:Print(why)
  end
end

local GONE = "That backup isn't there anymore." -- (deleted, or pushed out by newer ones, while a popup asked)

local function CreatePopups()
  local Confirm = UI.Confirm
  -- Runs apply(popup, data); reloads when it worked, else says why. The reload comes straight away with
  -- nothing hidden first: this runs inside the confirm popup's Accept (see UI.Reload).
  local function ApplyThen(apply)
    return function(popup, data)
      ApplyAndReload(function() return apply(popup, data) end)
    end
  end
  -- (each choice's ask: the first %s is its text by its plan, AskText, the second its notes: the groups held Do Not
  -- Sell and M.WaitingNote(), the group changes Apply cancels, or nothing)
  Confirm("ROBOTOOLS_RTSETUP_APPLY", "%s%s" .. RELOADS,
    ApplyThen(function() return M.Apply(nil, M.MODE_FRESH) end),
    { module = M, context = "starting fresh with the " .. M.PREFERRED })
  Confirm("ROBOTOOLS_RTSETUP_ADD", "%s%s" .. RELOADS,
    ApplyThen(function() return M.Apply(nil, M.MODE_ADD) end),
    { module = M, context = "adding the " .. M.PREFERRED .. " to a copy of your TSM profile" })
  -- (the first %s is the setup's quoted name, in gold like the import window's summary)
  Confirm("ROBOTOOLS_RTSETUP_APPLY_IMPORT", "Apply %s?\n\n" .. OVERWRITE .. "%s" .. RELOADS,
    ApplyThen(function()
      if not M.imported then return false, "Nothing imported." end
      return M.Apply(M.imported)
    end), { module = M, context = "applying an imported TSM setup", window = function() return M.importWin end })
  -- (the second %s is RestoreNote(save): what this backup puts back, then the waiting note)
  Confirm("ROBOTOOLS_RTSETUP_RESTORE", "Restore \"%s\"?\n\n%s\n\nYour UI will reload.",
    ApplyThen(function(_, save)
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

-- RT Setup lives on the Suite's page (no page of its own), in its "TSM Sync and Backups" group: the Preferred
-- settings (the TSM profile pick first), then "Share a setup" and "Saved backups". M.page is the Suite's page.

-- The TSM profile pick, the first row of the Preferred settings (also the way back after either choice): the profile
-- every character on the account uses (Apply sets it; picking one here switches you now). Returns its label, which
-- the Preferred settings' text sits under.
local function AddProfilePick(page, anchor)
  local profileLabel = Theme.Text(page.panel:CreateFontString(nil, "ARTWORK"), "text")
  profileLabel:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -16)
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
  page.profileLabel, page.profilePick = profileLabel, profileDropdown
  page:Loader(refreshProfile)
  return profileLabel
end

-- The tour's face of the section: while the tour is on the Suite's step, the controls that write TSM at once (the
-- profile pick, Keep my TSM groups and Start fresh, `live`) are hidden and the setup's TSM box (Panel.lua's row,
-- drawn here with S.SetupRowFrame: held until the step's Continue) sits under the version line and its note, which
-- stay, so the lit section is never empty (the box folds away when neither choice has anything to do).
-- page.setupBox = the box.
local function AddSetupFace(page, anchor, profileLabel, info, infoNote, live)
  local setupBox = S.SetupRowFrame("tsm", page.panel, function() page:Reload() end)
  if setupBox then setupBox:SetPoint("TOPLEFT", infoNote, "BOTTOMLEFT", 0, -8) end
  page.setupBox = setupBox
  page:Loader(function()
    local guided = S.OnSuiteStep()
    for _, region in ipairs(live) do region:SetShown(not guided) end
    -- (the version line moves up under the header while the profile pick is hidden)
    info:ClearAllPoints()
    if guided then
      info:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -8)
    else
      info:SetPoint("TOPLEFT", profileLabel, "BOTTOMLEFT", 0, -16)
    end
    if not setupBox then return end
    local shown = guided and S.SetupRowShown(setupBox)
    setupBox:SetShown(shown)
    if shown and setupBox.Refresh then setupBox.Refresh() end
  end)
end

-- RoboTools Preferred TSM Settings: both choices as buttons on the face (a dropdown hid the recommended
-- one), Keep my TSM groups first and wider, Start fresh beside it; each opens its own ask. What Keep changes is on
-- the face; Start fresh's preview is its button's tip. Until TSM has the "RoboTools" profile both always have
-- something to do (each makes it); once it does, both only add what it is missing, so they say and do the same and
-- the face's one text is both's. The one last applied (else Keep) glows while it has something to do; when it has
-- nothing, nothing glows: a setup that's applied is finished, and the other choice stays a plain button. Nor does one
-- glow for a setup an older version applied into another profile (M.AppliedElsewhere) until a newer version is out.
local ADD_WIDTH, FRESH_WIDTH = 200, 140
local function AddPreferredSection(page, anchor)
  CreatePopups()
  M.page = page
  local profileLabel = AddProfilePick(page, anchor)
  -- (-16: room for the profile dropdown beside the label, which is taller than it)
  local info = page:Text(profileLabel, "", nil, -16)
  page:TipOver(info, M.PREFERRED, ("The custom sources, groups, operations and settings RoboTools recommends, in " ..
    "one click. Both choices put them in a TSM profile named \"%s\" and move every character to it; the profile " ..
    "you're on isn't changed. Keep my TSM groups copies your profile into it first and adds ours beside your own. " ..
    "Start fresh makes it with only ours. Your setup is backed up first."):format(M.PREFERRED_PROFILE))
  local infoNote = page:Note(info) -- (newer than applied, another TSM version: folded away when there's neither)
  local preview = page:Text(infoNote, "", nil, -8)
  local addButton = Options.SmallButton(page.panel, M.CHOICE_LABELS[M.MODE_ADD], ADD_WIDTH)
  addButton:SetPoint("TOPLEFT", preview, "BOTTOMLEFT", 0, -8)
  addButton:SetScript("OnClick", Core.Guard(M, "asking before keeping your TSM groups with the Preferred settings",
    function() AskApply(M.MODE_ADD) end))
  local freshButton = Options.SmallButton(page.panel, M.CHOICE_LABELS[M.MODE_FRESH], FRESH_WIDTH)
  freshButton:SetPoint("LEFT", addButton, "RIGHT", 8, 0)
  freshButton:SetScript("OnClick", Core.Guard(M, "asking before starting fresh with the Preferred settings",
    function() AskApply(M.MODE_FRESH) end))
  UI.AddTip(freshButton, { kind = "preview", module = M, context = "previewing Start fresh",
    title = ("In the TSM profile \"%s\""):format(M.PREFERRED_PROFILE),
    text = function() return M.PreviewText(nil, false, M.MODE_FRESH) end })
  page.addButton, page.freshButton, page.info, page.preview = addButton, freshButton, info, preview
  page.infoNote = infoNote
  page:Loader(function()
    info:SetText(M.InfoText())
    infoNote:Set(M.InfoNote(), "warn")
    local can = { [M.MODE_ADD] = M.HasChanges(nil, M.MODE_ADD), [M.MODE_FRESH] = M.HasChanges(nil, M.MODE_FRESH) }
    -- (Keep's preview. A greyed button shows no tip, and Start fresh is only ever greyed once TSM has the profile,
    -- where its preview is this same text: "Already applied", and where to switch to it)
    preview:SetText(M.PreviewText(nil, false, M.MODE_ADD))
    addButton:SetEnabled(can[M.MODE_ADD])
    freshButton:SetEnabled(can[M.MODE_FRESH])
    -- (a glow says "do this first", like a setup step still to do: on one button at most, and only the choice
    -- already made, else Keep; the other choice glowing after a setup made it look unfinished, v2.2.1-alpha)
    local first = M.Choice()
    local stands = M.AppliedElsewhere() and not M.NewerThanApplied()
    local glowing = can[first] and not stands and first or nil
    Options.Glow(addButton, glowing == M.MODE_ADD)
    Options.Glow(freshButton, glowing == M.MODE_FRESH)
  end)
  AddSetupFace(page, anchor, profileLabel, info, infoNote, { profileLabel, page.profilePick, preview, addButton,
    freshButton })
  return addButton
end

-- What a setup string and a backup hold, in a tip's few words
local SETUP_PARTS = "your TSM custom sources, groups, operations and settings."

-- The "Share a setup" section: Export and Import, each in a window of its own (nothing about them stays on the
-- page). Returns the Export button, which the backups sit under.
local function AddShareButtons(page, anchor)
  local header = page:Header(anchor, "Share a setup")
  page.shareLabel = header
  local exportButton = Options.SmallButton(page.panel, "Export my setup", 160)
  exportButton:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, -8)
  Options.AddTip(exportButton, nil, "Create an export string for sharing.\nShared: " .. SETUP_PARTS, M)
  exportButton:SetScript("OnClick", Core.Guard(M, "exporting your TSM setup", function()
    local text, why = M.Export()
    if not text then
      M:Print(why)
      return
    end
    UI.OpenCopyWindow(("Your TSM setup (%s)"):format(M.Profile() or "TSM"), text)
  end))
  local importButton = Options.SmallButton(page.panel, "Import a setup", 160)
  importButton:SetPoint("LEFT", exportButton, "RIGHT", 8, 0)
  importButton:SetScript("OnClick", Core.Guard(M, "opening the import box", function() M.OpenImportWindow() end))
  Options.AddTip(importButton, nil, "Paste an export string from another user.", M)
  page.exportButton, page.importButton = exportButton, importButton
  return exportButton
end

local function Saves() return M.db.global.saves end

-- What Restore's ask says a backup puts back: the TSM setup and the RoboTools settings, or only the TSM setup for
-- one made before backups held settings; then the group changes it cancels, if any
local RESTORE_BOTH = "Your TSM setup and RoboTools settings go back to this backup. Your current setup is backed "
  .. "up first."
local RESTORE_TSM_ONLY = "Your TSM setup goes back to this backup. It was made before backups held RoboTools "
  .. "settings, so those stay as they are. Your current setup is backed up first."
-- (a backup made on another TSM profile, like the one before a Start fresh, goes back into the one in use: said)
local RESTORE_OTHER_PROFILE = "\n\nMade on TSM profile \"%s\": its groups go back into \"%s\", the profile you're " ..
  "on now. To restore them there, switch to it in \"Every character uses\" first."
local function RestoreNote(save)
  local otherProfile = M.BackupFromOtherProfile(save)
  local otherLine = otherProfile and RESTORE_OTHER_PROFILE:format(otherProfile, tostring(M.Profile())) or ""
  return (M.HoldsSettings(save) and RESTORE_BOTH or RESTORE_TSM_ONLY) .. otherLine .. M.WaitingNote()
end

-- Restore / Rename / Delete: each asks first (its popup), then acts on the picked backup. note(save) = the ask's
-- second line (default: the waiting note)
local BACKUP_ACTIONS = {
  { key = "restore", label = "Restore", popup = "ROBOTOOLS_RTSETUP_RESTORE", note = RestoreNote },
  { key = "rename", label = "Rename", popup = "ROBOTOOLS_RTSETUP_RENAME" },
  { key = "delete", label = "Delete", popup = "ROBOTOOLS_RTSETUP_DELETE" },
}

-- The "Saved backups" section: its note (TSM updated since the last backup, or none yet), the dropdown (newest
-- first, the one in use marked) with Restore / Rename / Delete beside it, a line for a backup made with another
-- TSM version, and "Back up my setup now" at the bottom. page.backupIndex = which of the saves is picked,
-- page.activeBackup = which one TSM matches now (worked out at each redraw).
local function AddBackupList(page, anchor)
  -- (-24: room for the Export button above)
  local header = page:Header(anchor, "Saved backups", -24)
  page.backupLabel = header
  page.savesNote = page:Note(header, "", nil, -8)
  page.backupIndex = 1 -- (a new backup lands at 1)
  local backupDropdown, refreshBackupDropdown = Options.Dropdown(page.panel, BACKUP_LIST_WIDTH, "",
    function()
      local entries = {}
      for index, save in ipairs(Saves()) do entries[index] = { text = M.BackupName(save, index), value = index } end
      return Options.MarkActive(entries, function(index) return index == page.activeBackup end)
    end,
    function(index) return index == page.backupIndex end,
    function(index) page.PickBackup(index) end)
  backupDropdown:SetPoint("TOPLEFT", page.savesNote, "BOTTOMLEFT", 0, -8)
  local actionButtons, leftNeighbor = {}, backupDropdown -- (each button sits right of the one before it)
  for _, action in ipairs(BACKUP_ACTIONS) do
    local button = Options.SmallButton(page.panel, action.label, BACKUP_BUTTON_WIDTH)
    button:SetPoint("LEFT", leftNeighbor, "RIGHT", leftNeighbor == backupDropdown and 8 or 4, 0)
    button:SetScript("OnClick", Core.Guard(M, "asking about a TSM backup", function()
      local save = Saves()[page.backupIndex]
      if save then
        local note = action.note and action.note(save) or M.WaitingNote()
        UI.ShowConfirm(action.popup, M.BackupName(save, page.backupIndex), note, save)
      end
    end))
    actionButtons[action.key], leftNeighbor = button, button
  end
  local versionLine = Options.Note(page.panel) -- (a warn note: Page:Note's, hung under the dropdown)
  versionLine:SetPoint("TOPLEFT", backupDropdown, "BOTTOMLEFT", 0, -6)
  page.backupLineTip = page:TipOver(versionLine.text, nil, function()
    return WONT_FIT_TIP .. "\n" .. table.concat(page.backupWontFit or {}, "\n")
  end)
  local backupButton = Options.SmallButton(page.panel, "Back up my setup now", 200)
  Options.AddTip(backupButton, nil, "Creates a saved backup of: " .. SETUP_PARTS, M)
  backupButton:SetScript("OnClick", Core.Guard(M, "backing up your TSM setup", function()
    local ok, why = M.Check()
    if not ok then
      M:Print(why)
      return
    end
    M.Save()
    page.backupIndex = 1 -- (the one just made)
    page:Reload()
  end))
  page.backupPick, page.backupButtons, page.backupLine = backupDropdown, actionButtons, versionLine
  page.refreshBackupPick, page.backupButton = refreshBackupDropdown, backupButton
end

-- Redraws the picked backup: the dropdown, the three buttons and the other-version line, or none of them when there
-- is no backup. Back up sits under the last thing shown.
local function RefreshPickedBackup(page)
  local saves = Saves()
  page.backupIndex = math.max(1, math.min(page.backupIndex, #saves))
  local save = saves[page.backupIndex]
  local hasBackup = save ~= nil
  page.backupPick:SetShown(hasBackup)
  for _, button in pairs(page.backupButtons) do button:SetShown(hasBackup) end
  local versionLine, wontFit = "", {}
  if save then versionLine, wontFit = OtherVersionLine(save) end
  page.backupWontFit = wontFit
  page.backupLine:SetShown(versionLine ~= "")
  page.backupLineTip:SetShown(versionLine ~= "")
  page.backupLine:Set(versionLine, "warn")
  page.refreshBackupPick()
  local above = versionLine ~= "" and page.backupLine or (hasBackup and page.backupPick or page.savesNote)
  page.backupButton:ClearAllPoints()
  page.backupButton:SetPoint("TOPLEFT", above, "BOTTOMLEFT", 0, -10)
end

-- While the tour is on the Suite's step, Share a setup and Saved backups are hidden whole (Import and Restore write
-- TSM at once), and the group ends under the setup's face of the Preferred settings (AddSetupFace), so what follows
-- moves up. Runs after RefreshPickedBackup, which shows the backup's own parts by what is picked.
local function HideWhileGuided(page)
  local shown = not S.OnSuiteStep()
  for _, region in ipairs({ page.shareLabel, page.exportButton, page.importButton, page.backupLabel, page.savesNote,
    page.backupButton }) do
    region:SetShown(shown)
  end
  if not shown then
    for _, region in ipairs({ page.backupPick, page.backupLine, page.backupLineTip }) do region:Hide() end
    for _, button in pairs(page.backupButtons) do button:Hide() end
  end
  local last = page.backupButton
  if not shown then last = page.setupBox and page.setupBox:IsShown() and page.setupBox or page.infoNote end
  page.backupsEnd:ClearAllPoints()
  page.backupsEnd:SetPoint("TOPLEFT", last, "BOTTOMLEFT", 0, 0)
end

-- After the Preferred settings, in the same group: Share a setup (Export and Import), then Saved backups. Returns
-- where the section ends (under Back up).
local function AddShareAndBackupSections(page, anchor)
  local exportButton = AddShareButtons(page, anchor)
  AddBackupList(page, exportButton)
  page.backupsEnd = page:Marker(page.backupButton)
  function page.PickBackup(index)
    page.backupIndex = index
    RefreshPickedBackup(page)
  end
  function page.PickedBackup() return page.backupIndex end
  page:Loader(function()
    -- (a warn note while TSM changed since the last backup, else a plain line while there's none yet)
    local versionAtLastBackup = M.TSMChangedSince()
    local none = #Saves() == 0 and "No backups yet." or nil
    if versionAtLastBackup then
      local text = ("TSM updated since your last backup (was %s). Check your setup."):format(versionAtLastBackup)
      page.savesNote:Set(none and (text .. "\n" .. none) or text, "warn")
    else
      page.savesNote:Set(none or "")
    end
    page.activeBackup = M.ActiveSaveIndex()
    RefreshPickedBackup(page)
    HideWhileGuided(page)
  end)
  return page.backupsEnd
end

S.AddPageSection("start", M, AddPreferredSection)

-- Getting started step on the Suite page: done once TSM's App Helper is loaded. The button shows where to get it,
-- in a window you can copy from.
S.AddGettingStartedStep(M, "Get the TSM Desktop App (App Helper)", M.HasAppHelper, function()
  UI.OpenCopyWindow("TSM Desktop App", M.APP_HELPER_TEXT .. "\n\nhttps://tradeskillmaster.com")
end, 1)
S.AddPageSection("main", M, AddShareAndBackupSections)
