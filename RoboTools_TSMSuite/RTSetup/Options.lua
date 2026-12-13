-- RT Setup: its parts of the Suite's page (it has no page of its own). RoboTools Preferred TSM Settings
-- (what Apply changes, then Apply) under Getting started; then TSM profile (the one every character uses), and
-- Share and backups (export / import a setup, each in its own window; a dropdown of your backups with Restore /
-- Rename / Delete). Apply and Restore ask first, then reload the UI. Also here: the Getting started step for
-- TSM's App Helper, and the setup panel's "Use RoboTools' TSM settings" row.
-- Keep the player-facing text short.

local _, ns = ...
local Core, M, S = ns.Core, ns.RTSetup, ns.Suite
local Options, Theme, UI = Core.Options, Core.Theme, Core.UI

-- Color codes for the page's text (close each with "|r"): gold = the word to notice, dim = less important,
-- warn = check this, error = a problem
local GOLD, DIM, WARN, ERROR_RED = Options.Code("key"), Options.Code("dim"), Options.Code("warn"), Options.Code("bad")
local GOOD = Options.Code("good") -- (green: nothing left to do)
local MAX_NAMES = 3 -- replaced names shown inline before "+N more"
local BACKUP_LIST_WIDTH = 250 -- the backups dropdown (after its "Saved backups" label)
local BACKUP_BUTTON_WIDTH = 70 -- Restore / Rename / Delete beside it
local PROFILE_LIST_WIDTH = 250 -- the account's TSM profile dropdown
local PROFILE_OFF = "Off (each character keeps its own)"

-- "1 group" / "3 groups" (many = the plural when it isn't just the word + s)
local function Plural(count, one, many)
  return ("%d %s"):format(count, count == 1 and one or (many or one .. "s"))
end

-- The first MAX_NAMES names, then "+N more"
local function Names(names)
  local shown = {}
  for index = 1, math.min(#names, MAX_NAMES) do shown[index] = names[index] end
  local text = table.concat(shown, ", ")
  if #names > MAX_NAMES then text = text .. (" +%d more"):format(#names - MAX_NAMES) end
  return text
end

-- What applying a setup changes, as a short list: the Preferred settings (no snapshot given) or an imported
-- one. short (the welcome page's box): each line names what it changes, the ones every profile shares say so,
-- the profile move is one line (left out when every character is on that profile already), and the restore line
-- comes last
function M.PreviewText(snapshot, short)
  local setup = M.UpgradeSnapshot(snapshot or ns.RTSetupData)
  if not setup then return ERROR_RED .. "This setup can't be read by this version.|r" end
  local ok, why = M.Check()
  if not ok then return ERROR_RED .. why .. "|r" end
  local isPreferred = snapshot == nil
  local changes = M.Preview(setup, M.TargetProfile(snapshot))
  if changes.total == 0 then
    -- (the Preferred settings sit in a profile of their own: with the account on another one, Apply is grey
    -- because that profile is already full, not because nothing's wrong, so say where to switch to it)
    if isPreferred and (M.AccountProfile() or M.Profile()) ~= M.PREFERRED_PROFILE then
      return GOOD .. ("Already applied: the \"%s\" profile has them. To use it, pick it under TSM profile below.|r")
        :format(M.PREFERRED_PROFILE)
    end
    return GOOD .. "Already applied. Nothing to change.|r"
  end
  -- A brand-new TSM has nothing of the player's to replace: no counts, just what it does
  if isPreferred and M.IsCleanTSM() then
    return "This sets up TSM with RoboTools' recommended custom sources, groups, operations and settings."
  end
  local lines = { GOLD .. "Will change:|r" }
  -- "- 3 groups (detail)", left out when the count is 0
  local function AddLine(count, what, detail)
    if count == 0 then return end
    lines[#lines + 1] = "- " .. Plural(count, what) .. (detail and (DIM .. " (" .. detail .. ")|r") or "")
  end
  -- "2 replace yours: a, b" for a list of replaced names (nil when there are none)
  local function ReplacedDetail(replaced)
    if #replaced == 0 then return nil end
    return ("%d replace%s yours: %s"):format(#replaced, #replaced == 1 and "s" or "", Names(replaced))
  end
  local sources, groups, items, operations = changes.sources, changes.groups, changes.items, changes.operations
  -- (short: custom sources and TSM settings are one set for every profile, so their lines say so)
  local shared = short and " for every profile" or ""
  local function SharedLine(count, one, detail)
    if count == 0 then return end
    lines[#lines + 1] = "- " .. Plural(count, one) .. shared .. (detail and (DIM .. " (" .. detail .. ")|r") or "")
  end
  SharedLine(sources.new + #sources.replaced, "custom source", ReplacedDetail(sources.replaced))
  AddLine(groups.new, "new group")
  AddLine(groups.changed, "group", "operations replaced")
  AddLine(items.new + items.moved, "grouped item", items.moved > 0 and (items.moved .. " move") or nil)
  -- (operations are one set for every profile too when TSM stores them globally)
  local OperationsLine = short and M.IsSharedPart("operations") and SharedLine or AddLine
  OperationsLine(operations.new + #operations.replaced, "operation", ReplacedDetail(operations.replaced))
  if short then
    -- (named: the shared settings, then the gathering order on a line of its own, since TSM keeps it per profile)
    local settingNames = M.SettingNames(changes)
    SharedLine(#settingNames, "setting", #settingNames > 0 and Names(settingNames) or nil)
    AddLine(changes.gathering and 1 or 0, "setting", "gathering order")
  else
    -- (the gathering order and the source formats each count as one setting)
    AddLine(#changes.settings.changed + (changes.gathering and 1 or 0) + (changes.formats > 0 and 1 or 0), "setting")
  end
  if short then
    if M.AccountProfile() ~= M.PREFERRED_PROFILE then
      lines[#lines + 1] = ("- Every character moves to the \"%s\" profile"):format(M.PREFERRED_PROFILE)
    end
    lines[#lines + 1] = DIM .. "Restore anytime in RoboTools settings.|r"
  elseif isPreferred then
    -- (its groups and operations go into a TSM profile of their own; the player's stays as it is)
    lines[#lines + 1] = DIM .. ("The groups and operations go into a TSM profile of their own, \"%s\", and " ..
      "every character moves to it. Your old profile keeps its groups. Your other sources stay."):format(
      M.PREFERRED_PROFILE) .. "|r"
  else
    lines[#lines + 1] = DIM .. "Your other sources, groups and operations stay.|r"
  end
  return table.concat(lines, "\n")
end

-- A newer version of the Preferred settings is out than the one applied: the line that says so (the Suite page's
-- version line, and the welcome page's TSM box, which is ticked for that reason). "" when it isn't.
local function NewerNote()
  local applied = M.db.global.applied
  if not (applied and M.NewerThanApplied()) then return "" end
  return GOLD .. ("Newer than the version you applied (%s).|r"):format(tostring(applied.date))
end

-- Version line for the Preferred settings, plus notes when applied before or TSM differs
function M.InfoText()
  local preferred = ns.RTSetupData
  if type(preferred) ~= "table" then return "" end
  local text = ("Version %s (TSM %s)"):format(tostring(preferred.date), tostring(preferred.tsmVersion))
  local applied = M.db.global.applied
  if applied then
    if M.NewerThanApplied() then
      text = text .. "\n" .. NewerNote()
    else
      text = text .. GOOD .. " - applied|r"
    end
  end
  local installedDBVersion = M.DBVersion()
  if installedDBVersion and preferred.tsmDBVersion and installedDBVersion ~= preferred.tsmDBVersion then
    text = text .. "\n" .. WARN .. "Made with another TSM version: anything that doesn't fit is skipped.|r"
  end
  return text
end

-- A backup's line: its name, date and TSM version. nameAlreadyShown = the line under the backups dropdown,
-- which already names it: "Current: <date>, TSM <version>".
local function BackupLine(save, nameAlreadyShown)
  local date, tsmVersion = tostring(save.date), tostring(save.tsmVersion)
  local text = nameAlreadyShown and ("Current: %s%s, TSM %s|r"):format(DIM, date, tsmVersion)
    or ("%s  %s%s, TSM %s|r"):format(tostring(save.label), DIM, date, tsmVersion)
  if save.tsmVersion and save.tsmVersion ~= M.TSMVersion() then
    text = text .. "\n" .. WARN .. "Other TSM version: parts that don't fit are skipped.|r"
  end
  return text
end

local OVERWRITE = "Your matching TSM custom sources, groups, operations and settings will be overwritten. Your " ..
  "current setup is backed up first.\n\nYour UI will reload."
-- The end of what Apply asks about the Preferred settings: the lists other modules keep (RT Mail's Do Not Mail
-- groups) that name a group the Preferred profile won't have, as they'll drop it ("\n\n" + one line each, or
-- nothing). The real drop happens by itself after the reload, when TSM is on that profile (Core.GroupRefs).
function M.DropText()
  local setup = M.UpgradeSnapshot(ns.RTSetupData)
  if not setup or not M.Check() then return "" end
  local lines = {}
  for _, entry in ipairs(Core.GroupRefs.Missing(M.GroupPathsAfter(setup, M.TargetProfile()))) do
    -- (the old top-level DNS group isn't one of the groups the Preferred profile gets: a list naming it isn't told
    -- it's "lost")
    local names = {}
    for _, name in ipairs(entry.names) do
      if name:lower() ~= Core.Config.DNS_GROUP:lower() then names[#names + 1] = name end
    end
    if #names > 0 then
      lines[#lines + 1] = ("%s will drop: %s (TSM won't have a group by that name)."):format(entry.label, Names(names))
    end
  end
  return #lines > 0 and ("\n\n" .. table.concat(lines, "\n")) or ""
end

-- What the Preferred settings' Apply asks: it says what will happen before anything does
-- (the profile gets the groups your bags show, and the items RoboTools keeps move into theirs)
local PREFERRED_ASK = ("This makes a TSM profile named \"%s\" with RoboTools' recommended pricing and posting " ..
  "rules and the " ..
  "groups your bags show, moves the items RoboTools keeps into Equipment, Quest and Keys, and switches every " ..
  "character to it.\n\nThe profile you're on now keeps its groups and operations: pick it again under TSM profile " ..
  "on this page to go back.\n\nCustom sources and TSM settings with the same names are replaced (every profile " ..
  "shares them), after a backup.\n\nYour UI will reload."):format(M.PREFERRED_PROFILE)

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
  -- (the %s is M.DropText(): what other modules' group lists lose, or nothing)
  Confirm("ROBOTOOLS_RTSETUP_APPLY", "Apply " .. M.PREFERRED .. "?\n\n" .. PREFERRED_ASK .. "%s%s",
    ApplyThen(function() return M.Apply() end),
    { module = M, context = "applying the " .. M.PREFERRED })
  Confirm("ROBOTOOLS_RTSETUP_APPLY_IMPORT", "Apply \"%s\"?\n\n" .. OVERWRITE .. "%s",
    ApplyThen(function()
      if not M.imported then return false, "Nothing imported." end
      return M.Apply(M.imported)
    end), { module = M, context = "applying an imported TSM setup", window = function() return M.importWin end })
  Confirm("ROBOTOOLS_RTSETUP_RESTORE", "Restore \"%s\"?\n\nYour TSM setup will be overwritten with this backup. Your "
    .. "current setup is backed up first.%s\n\nYour UI will reload.",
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
local IMPORT_WIDTH, IMPORT_HEIGHT = 560, 440
local IMPORT_BOTTOM = 150 -- room under the paste box for the summary and the buttons
local IMPORT_MIN_HEIGHT = 320 -- the shortest its grip makes it: the paste box keeps a few lines
local IMPORT_EDGE = 12 -- the window's edge to the summary and the buttons (a text window's own margin)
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
    win.status:SetPoint("TOPLEFT", win, "BOTTOMLEFT", IMPORT_EDGE, IMPORT_BOTTOM - 8)
    win.status:SetPoint("RIGHT", win, "RIGHT", -(IMPORT_BUTTON_WIDTH + 30), 0) -- (stops short of the buttons)
    win.status:SetJustifyH("LEFT")
    win.status:SetJustifyV("TOP")
    win.import = UI.Button(win, IMPORT_BUTTON_WIDTH)
    win.import:SetText("Import")
    win.import:SetPoint("BOTTOMRIGHT", -IMPORT_EDGE, IMPORT_EDGE)
    win.apply = UI.Button(win, IMPORT_BUTTON_WIDTH)
    win.apply:SetText("Apply")
    win.apply:SetPoint("BOTTOM", win.import, "TOP", 0, 6)
    win.apply:Hide()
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
      win.status:SetText(("Imported: %s\"%s\"|r %s%s, TSM %s|r\n"):format(GOLD, tostring(imported.label), DIM,
        tostring(imported.date), tostring(imported.tsmVersion)) .. M.PreviewText(imported))
      win.apply:Show()
      win.apply:SetEnabled(M.HasChanges(imported)) -- ("Nothing to change" always means greyed out)
    end))
    win.apply:SetScript("OnClick", Core.Guard(M, "asking before applying an imported setup", function()
      if M.imported then
        UI.ShowConfirm("ROBOTOOLS_RTSETUP_APPLY_IMPORT", tostring(M.imported.label), M.WaitingNote())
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

-- RT Setup lives on the Suite's page (no page of its own): the Preferred settings under Getting started, then
-- "TSM profile" and "Share and backups". M.page is the Suite's page.

-- Getting started: RoboTools Preferred TSM Settings (what Apply changes, then Apply)
local function AddPreferredSection(page, anchor)
  CreatePopups()
  M.page = page
  local info = page:Text(anchor, "", nil, -8)
  page:TipOver(info, M.PREFERRED, ("The custom sources, groups, operations and settings " ..
    "RoboTools recommends, in one click. The groups and operations go into a TSM profile of their own, \"%s\", " ..
    "and every character moves to it; the profile you're on now keeps its groups. Custom sources and TSM settings " ..
    "are shared by every profile. Your setup is backed up first."):format(M.PREFERRED_PROFILE))
  local preview = page:Text(info, "", nil, -6)
  local applyButton = Options.SmallButton(page.panel, "Apply " .. M.PREFERRED, 290)
  applyButton:SetPoint("TOPLEFT", preview, "BOTTOMLEFT", 0, -8)
  applyButton:SetScript("OnClick", Core.Guard(M, "asking before applying the Preferred settings", function()
    UI.ShowConfirm("ROBOTOOLS_RTSETUP_APPLY", M.DropText(), M.WaitingNote())
  end))
  page.applyButton, page.info, page.preview = applyButton, info, preview
  page:Loader(function()
    info:SetText(M.InfoText())
    preview:SetText(M.PreviewText())
    local hasChanges = M.HasChanges()
    applyButton:SetEnabled(hasChanges)
    -- (glows while there's something to apply, like a setup step still to do)
    Options.Glow(applyButton, hasChanges)
  end)
  return applyButton
end

-- The Suite page's "TSM profile" section: the profile every character on the account uses (Apply sets it; picking
-- one here switches you now). Returns its label, which the next section sits under.
local function AddProfileSection(page, anchor)
  anchor = page:Header(anchor, "TSM profile")
  local profileLabel = Theme.Text(page.panel:CreateFontString(nil, "ARTWORK"), "text")
  profileLabel:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -16)
  profileLabel:SetText("Every character uses")
  page:TipOver(profileLabel, nil,"Every character on your account switches to this TSM profile once, " ..
    "the next time it logs in, so they all see the same groups and operations.\n" ..
    "A profile you pick in TSM after that stays. Pick here again to move everyone back.\n" ..
    "Off: each character keeps its own.\nAuctionDB prices still follow the realm you're on.")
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

-- "Share and backups", first part: Export and Import, each in a window of its own (nothing about them stays on the
-- page). Returns the Export button, which the backups sit under.
local function AddShareButtons(page, anchor)
  -- (-24: room for the profile dropdown above, which is taller than its label)
  anchor = page:Header(anchor, "Share and backups", -24)
  local exportButton = Options.SmallButton(page.panel, "Export my setup", 160)
  exportButton:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -8)
  Options.AddTip(exportButton, "Export my setup", "Your TSM setup as a string to copy and send to a friend.", M)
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
  Options.AddTip(importButton, "Import a setup", "Paste a setup string from a friend. You see what it changes " ..
    "before applying.", M)
  page.exportButton, page.importButton = exportButton, importButton
  return exportButton
end

local function Saves() return M.db.global.saves end

-- The backups share the section with Export and Import. First their note (TSM updated since the last backup, or
-- none yet) and "Back up my setup now". Returns the button.
local function AddBackupButton(page, exportButton)
  local backupsNote = page:Text(exportButton, "", nil, -14)
  page.savesNote = backupsNote
  local backupButton = Options.SmallButton(page.panel, "Back up my setup now", 200)
  backupButton:SetPoint("TOPLEFT", backupsNote, "BOTTOMLEFT", 0, -8)
  Options.AddTip(backupButton, "Back up my setup now", ("Saves your TSM setup as it is now.\n" ..
    "Apply and Restore back it up on their own too. Keeps the last %d."):format(M.MAX_SAVES), M)
  backupButton:SetScript("OnClick", Core.Guard(M, "backing up your TSM setup", function()
    local ok, why = M.Check()
    if not ok then
      M:Print(why)
      return
    end
    M.Save()
    page:Reload()
  end))
  page.backupButton = backupButton
  return backupButton
end

-- Restore / Rename / Delete: each asks first (its popup), then acts on the picked backup
local BACKUP_ACTIONS = {
  { key = "restore", label = "Restore", popup = "ROBOTOOLS_RTSETUP_RESTORE" },
  { key = "rename", label = "Rename", popup = "ROBOTOOLS_RTSETUP_RENAME" },
  { key = "delete", label = "Delete", popup = "ROBOTOOLS_RTSETUP_DELETE" },
}

-- The backups: pick one in the dropdown (newest first), then Restore / Rename / Delete act on it. Its full line
-- (name, date, TSM version) shows underneath. page.backupIndex = which of the saves is picked.
local function AddBackupList(page, backupButton)
  page.backupIndex = 1 -- (a new backup lands at 1)
  local backupDropdown, refreshBackupDropdown = Options.Dropdown(page.panel, BACKUP_LIST_WIDTH, "",
    function()
      local entries = {}
      for index, save in ipairs(Saves()) do
        -- (a backup is named for its time; a renamed one shows its time too)
        local text = tostring(save.label)
        if save.label ~= save.date then text = ("%s  (%s)"):format(text, tostring(save.date)) end
        entries[index] = { text = text, value = index }
      end
      return entries
    end,
    function(index) return index == page.backupIndex end,
    function(index) page.PickBackup(index) end)
  -- (labelled, so it's clear the dropdown holds your saved backups to restore)
  local backupLabel = Theme.Text(page.panel:CreateFontString(nil, "ARTWORK"), "text")
  backupLabel:SetPoint("TOPLEFT", backupButton, "BOTTOMLEFT", 0, -16)
  backupLabel:SetText("Saved backups")
  backupDropdown:SetPoint("LEFT", backupLabel, "RIGHT", 8, 0)
  page.backupLabel = backupLabel
  local actionButtons, leftNeighbor = {}, backupDropdown -- (each button sits right of the one before it)
  for _, action in ipairs(BACKUP_ACTIONS) do
    local button = Options.SmallButton(page.panel, action.label, BACKUP_BUTTON_WIDTH)
    button:SetPoint("LEFT", leftNeighbor, "RIGHT", leftNeighbor == backupDropdown and 8 or 4, 0)
    button:SetScript("OnClick", Core.Guard(M, "asking about a TSM backup", function()
      local save = Saves()[page.backupIndex]
      if save then UI.ShowConfirm(action.popup, tostring(save.label), M.WaitingNote(), save) end
    end))
    actionButtons[action.key], leftNeighbor = button, button
  end
  local pickedLine = Theme.Text(page.panel:CreateFontString(nil, "ARTWORK"), "text")
  pickedLine:SetPoint("TOPLEFT", backupButton, "BOTTOMLEFT", 0, -42) -- (under the dropdown's row)
  pickedLine:SetWidth(600)
  pickedLine:SetJustifyH("LEFT")
  page.backupPick, page.backupButtons, page.backupLine = backupDropdown, actionButtons, pickedLine
  page.refreshBackupPick = refreshBackupDropdown
end

-- Redraws the picked backup: the dropdown, its label, the three buttons and the line under them, or none of them
-- when there is no backup. page.backupsEnd (where the section ends) goes under the last thing shown.
local function RefreshPickedBackup(page)
  local saves = Saves()
  page.backupIndex = math.max(1, math.min(page.backupIndex, #saves))
  local save = saves[page.backupIndex]
  local hasBackup = save ~= nil
  page.backupPick:SetShown(hasBackup)
  page.backupLabel:SetShown(hasBackup)
  for _, button in pairs(page.backupButtons) do button:SetShown(hasBackup) end
  page.backupLine:SetShown(hasBackup)
  page.backupLine:SetText(save and BackupLine(save, true) or "")
  page.refreshBackupPick()
  page.backupsEnd:ClearAllPoints()
  page.backupsEnd:SetPoint("TOPLEFT", save and page.backupLine or page.backupButton, "BOTTOMLEFT", 0, 0)
end

-- After the Preferred settings on the Suite's page: TSM profile (one for every character), then Share and backups
-- (export / import a setup, each in its own window, and the backups under them). Returns where the section ends.
local function AddShareAndBackupSections(page, anchor)
  local profileLabel = AddProfileSection(page, anchor)
  local exportButton = AddShareButtons(page, profileLabel)
  local backupButton = AddBackupButton(page, exportButton)
  AddBackupList(page, backupButton)
  page.backupsEnd = page:Marker()
  function page.PickBackup(index)
    page.backupIndex = index
    RefreshPickedBackup(page)
  end
  function page.PickedBackup() return page.backupIndex end
  backupButton:HookScript("OnClick", function() page.PickBackup(1) end) -- (the one just made)
  page:Loader(function()
    local lines = {}
    local versionAtLastBackup = M.TSMChangedSince()
    if versionAtLastBackup then
      lines[#lines + 1] = WARN .. ("TSM updated since your last backup (was %s). Check your setup.|r")
        :format(versionAtLastBackup)
    end
    if #Saves() == 0 then lines[#lines + 1] = "No backups yet." end
    page.savesNote:SetText(table.concat(lines, "\n"))
    RefreshPickedBackup(page)
  end)
  return page.backupsEnd
end

S.AddPageSection("start", M, AddPreferredSection)

-- Getting started step on the Suite page: done once TSM's App Helper is loaded. The button shows where to get it,
-- in a window you can copy from.
S.AddSetupStep(M, "Get the TSM Desktop App (App Helper)", M.HasAppHelper, function()
  UI.OpenCopyWindow("TSM Desktop App", M.APP_HELPER_TEXT .. "\n\nhttps://tradeskillmaster.com")
end, 1)
S.AddPageSection("main", M, AddShareAndBackupSections)

-- ============================================================================
-- The setup panel's row (/rts setup), after the modules: "Use RoboTools' TSM settings", the Apply above in the
-- setup's one click. Ticked, Set up backs up, applies and reloads with the rest; unticked, nothing is written to TSM.
-- What it changes is on the panel's face, under the box (the player agrees first): the counts when the player's TSM
-- isn't brand new, each naming what it changes and the shared ones saying every profile has them, the move of every
-- character to the profile, where to restore the backup, and what other modules' lists drop. Folded away when TSM
-- isn't there or already holds them. Its value is the box (true / false); the last pick is kept
-- (global.useTSMSettings).
-- ============================================================================

local SETUP_TEXT_WIDTH = 520 -- the box's text and what it changes, on the panel
local SETUP_SECTION = "Your TSM setup" -- (the welcome page's section; the Suite page's group has the same name)
local SETUP_BOX_LABEL = "Use RoboTools' TSM settings (backed up first)"
local UNTICKED_LINE = "Your TSM stays as it is. Without these settings most items get No Suggestion until you " ..
  "add your own."
local UNTICKED_AFTER_LINE = "Your TSM was left as it is, so most items get No Suggestion until you add your own " ..
  "settings (/rts setup to use RoboTools')."

-- What the box does, as the welcome page shows it under the box: short on a brand-new TSM (the long one read as too
-- much), the box's tip has the long form; on a TSM with the player's own things in it, the counts
local function SetupChangeText()
  local newer = NewerNote() -- (why the box is ticked on a rerun)
  if newer ~= "" then newer = newer .. "\n" end
  if M.IsCleanTSM() then
    return newer .. ("Puts all your characters on a new TSM profile, \"%s\", with our price sources, groups " ..
      "and settings."):format(M.PREFERRED_PROFILE) .. M.DropText() .. M.WaitingNote()
  end
  return newer .. M.PreviewText(nil, true) .. M.DropText() .. M.WaitingNote()
end
local SETUP_BOX_TIP = ("Makes a TSM profile, \"%s\", with RoboTools' recommended custom sources, groups, operations " ..
  "and settings, and moves every character to it. Your TSM is backed up first."):format(M.PREFERRED_PROFILE)

-- The box as the panel opens: ticked for a new player's setup; on a rerun only when a
-- newer version of the Preferred settings is out than the one applied, so a rerun never re-applies them over the
-- player's own TSM changes unless they tick it (never applied, Not now included: unticked). Nothing is saved for it.
local function TSMPickAtStart()
  return S.SetupPending() or M.NewerThanApplied()
end

S.AddSetupRow(M, { key = "tsm", order = 10, section = SETUP_SECTION,
  fill = TSMPickAtStart,
  plan = function(value)
    local use = value and true or false
    if use and M.CanApplyPreferred() then return { reload = true } end
    if use ~= TSMPickAtStart() then return {} end -- (only the line after the reload to say)
  end,
  -- What it says goes in the setup's one line after the reload: what the Apply did (its report, taken here so it
  -- isn't said again as a login line), why it couldn't, or that TSM was left as it is (only for someone who never
  -- applied them: one who did still has a Suggest to go on)
  apply = function(value)
    local use = value and true or false
    if not use then return M.db.global.applied == nil and UNTICKED_AFTER_LINE or nil end
    if not M.CanApplyPreferred() then return end
    local ok, why = M.Apply()
    if not ok then return why end
    Core.Sync.MarkSyncing() -- (this write is the sync: the next login takes TSM's groups as they are)
    return M.TakeReportLine()
  end,
  shown = M.CanApplyPreferred,
  build = function(parent, get, set)
    local frame = CreateFrame("Frame", nil, parent)
    frame:SetSize(SETUP_TEXT_WIDTH, Options.CHECKBOX_ROW)
    local checkbox = UI.Checkbox(frame, nil, M)
    UI.SetDevName(checkbox, "Set up " .. SETUP_BOX_LABEL)
    checkbox:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    local label = Theme.Text(frame:CreateFontString(nil, "ARTWORK"), "text")
    label:SetPoint("LEFT", checkbox, "RIGHT", 6, 0)
    label:SetText(SETUP_BOX_LABEL)
    Options.AddTip(checkbox, nil, SETUP_BOX_TIP, M, label)
    local changes = Theme.Text(frame:CreateFontString(nil, "ARTWORK"), "text")
    changes:SetPoint("TOPLEFT", checkbox, "BOTTOMLEFT", Options.CHECKBOX_ROW + 6, -4)
    changes:SetWidth(SETUP_TEXT_WIDTH - Options.CHECKBOX_ROW - 6)
    changes:SetJustifyH("LEFT")
    checkbox:SetScript("OnClick", Core.Guard(M, "picking the TSM settings in the setup", function(self)
      set(self:GetChecked() and true or false)
    end))
    function frame.Refresh()
      local use = get() and true or false
      checkbox:SetChecked(use)
      changes:SetText(use and SetupChangeText() or (DIM .. UNTICKED_LINE .. "|r"))
      frame:SetHeight(Options.CHECKBOX_ROW + 4 + (tonumber(changes:GetStringHeight()) or 0))
    end
    frame.box, frame.changes = checkbox, changes
    return frame
  end,
})
