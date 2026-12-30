-- RT Setup: the TSM Backups section of the Suite's page

local _, ns = ...
local Core, M, S = ns.Core, ns.RTSetup, ns.Suite
local Options, UI = Core.Options, Core.UI

local BACKUP_LIST_WIDTH = 330 -- the backups dropdown
local RESTORE_WIDTH, RENAME_WIDTH, DELETE_WIDTH = 70, 75, 70 -- beside it
local BACK_UP_WIDTH, MORE_WIDTH = 140, 90 -- under them
local BACKUPS_TITLE = "TSM Backups"
local NO_BACKUPS = "No backups yet."

-- Whether More shows, with Export and Import. Off until players share RoboTools' own settings
M.SHARING_SHOWN = false

-- What a setup string and a backup hold
local SETUP_PARTS = "your TSM custom sources, groups, operations and settings."

local WONT_FIT_TIP = "This TSM keeps these another way, so Restore leaves yours as they are:"

-- What Restore's ask says a backup puts back
local RESTORE_ASK = "Your TSM setup goes back to this backup. Your RoboTools settings stay as they are. Your current "
  .. "setup is backed up first."
-- A backup made on another TSM profile goes into the one in use
local RESTORE_OTHER_PROFILE = '\n\nMade on TSM profile "%s": its groups go back into "%s", the profile you\'re '
  .. 'on now. To restore them there, switch to it in "Every character uses" first.'
local RESTORE_GONE_PROFILE = '\n\nMade on TSM profile "%s", which TSM doesn\'t have anymore: its groups go into '
  .. '"%s", the profile you\'re on now.'

--- Build the line under a backup from another TSM version: what Restore skips, and the whole list of it for the hover
local function BuildOtherVersionLine(save)
  if not (save.tsmVersion and save.tsmVersion ~= M.GetTSMVersion()) then
    return "", {}
  end

  local names = M.GetSkippedParts(save)
  if #names == 0 then
    return "", names
  end

  return ("Other TSM version (%s): %s skipped."):format(tostring(save.tsmVersion), M.BuildSkippedText(names)), names
end

--- Build what Restore's ask says: what goes back, into which profile, and how many group moves it cancels
local function BuildRestoreNote(save)
  local otherProfile, isThere = M.FindOtherBackupProfile(save)
  local otherLine = ""
  if otherProfile then
    local template = isThere and RESTORE_OTHER_PROFILE or RESTORE_GONE_PROFILE
    otherLine = template:format(otherProfile, tostring(M.GetProfile()))
  end

  return RESTORE_ASK .. otherLine .. M.BuildWaitingNote()
end

--- Ask about the picked backup, by the popup's name. buildNote(save) makes the ask's second line
local function AskAboutBackup(page, popupName, buildNote)
  local save = M.GetSaves()[page.backupIndex]
  if not save then
    return
  end

  local note
  if buildNote then
    note = buildNote(save)
  else
    note = M.BuildWaitingNote()
  end

  UI.ShowConfirm(popupName, M.BuildBackupName(save, page.backupIndex), note, save)
end

--- Show the setup as text in a copy window, or say why there's none
local function ExportSetup()
  local text, reason = M.Export()
  if not text then
    M:Print(reason)
    return
  end

  UI.OpenCopyWindow(("Your TSM setup (%s)"):format(M.GetProfile() or "TSM"), text)
end

--- List More's entries, the two ways to share a setup
local function GetMoreEntries()
  return {
    {
      label = "Export a setup",
      onPick = ExportSetup,
      tip = "Create an export string for sharing.\nShared: " .. SETUP_PARTS,
    },
    {
      label = "Import a setup",
      onPick = function() M.OpenImportWindow() end,
      tip = "Paste an export string from another user.",
    },
  }
end

--- List the dropdown's entries, the one that matches TSM right now marked
local function GetBackupEntries(page)
  local entries = {}
  for index, save in ipairs(M.GetSaves()) do
    entries[index] = { text = M.BuildBackupName(save, index), value = index }
  end

  return Options.MarkActive(entries, function(index)
    return index == page.activeBackup
  end)
end

--- Make the dropdown that picks a backup
local function CreateBackupDropdown(page)
  local backupDropdown, refreshBackupDropdown = Options.CreateDropdown(page.panel, BACKUP_LIST_WIDTH, "", function()
    return GetBackupEntries(page)
  end, function(index)
    return index == page.backupIndex
  end, function(index)
    page.PickBackup(index)
  end)

  backupDropdown:SetPoint("TOPLEFT", page.savesNote, "BOTTOMLEFT", 0, -8)
  page.backupPick, page.refreshBackupPick = backupDropdown, refreshBackupDropdown
end

--- Ask to restore the picked backup, or say right away why it can't be
local function AskRestore(page)
  if not M.GetSaves()[page.backupIndex] then
    return
  end

  -- Say no before the ask, since the reload comes right after it
  local ok, reason = M.CanRestore(page.backupIndex)
  if not ok then
    return M:Print(reason)
  end

  AskAboutBackup(page, "ROBOTOOLS_RTSETUP_RESTORE", BuildRestoreNote)
end

--- Make one of the buttons beside the dropdown, right of the region before it
local function CreatePickButton(page, text, width, regionBefore, context, onClick)
  local button = Options.CreateSmallButton(page.panel, text, width)
  button:SetPoint("LEFT", regionBefore, "RIGHT", 8, 0)
  button:SetScript(
    "OnClick",
    Core.Guard(M, context, function() onClick(page) end)
  )
  return button
end

local function AskRename(page)
  AskAboutBackup(page, "ROBOTOOLS_RTSETUP_RENAME")
end

local function AskDelete(page)
  AskAboutBackup(page, "ROBOTOOLS_RTSETUP_DELETE")
end

--- Make Restore, Rename and Delete, in a row beside the dropdown
local function CreatePickButtons(page)
  local restoreButton =
    CreatePickButton(page, "Restore", RESTORE_WIDTH, page.backupPick, "asking about a TSM backup", AskRestore)
  local renameButton =
    CreatePickButton(page, "Rename", RENAME_WIDTH, restoreButton, "asking for a TSM backup's new name", AskRename)
  local deleteButton =
    CreatePickButton(page, "Delete", DELETE_WIDTH, renameButton, "asking to delete a TSM backup", AskDelete)
  page.restoreButton, page.renameButton, page.deleteButton = restoreButton, renameButton, deleteButton
end

--- Make the warning about a backup from another TSM version, with the whole list in its hover
local function CreateVersionNote(page)
  local versionNote = Options.CreateNote(page.panel)
  versionNote:SetPoint("TOPLEFT", page.backupPick, "BOTTOMLEFT", 0, -6)
  page.versionNoteTip = page:AddTextTip(versionNote.text, nil, function()
    return WONT_FIT_TIP .. "\n" .. table.concat(page.backupWontFit or {}, "\n")
  end, nil, true)

  page.versionNote = versionNote
end

--- Back up TSM now, or say in chat why it can't
local function SaveBackupNow(page)
  local ok, reason = M.CanUseTSMData()
  if not ok then
    M:Print(reason)
    return
  end

  local isMade, refusal = M.CreateBackup()
  if not isMade then
    return M:Print(("Couldn't back up your TSM setup: %s."):format(tostring(refusal)))
  end

  page.backupIndex = 1 -- the one just made
  page:Reload()
end

--- Make Back up now, and More beside it
local function CreateBackUpButtons(page)
  local backupButton = Options.CreateSmallButton(page.panel, "Back up now", BACK_UP_WIDTH)
  Options.AddTip(backupButton, nil, "Creates a saved backup of: " .. SETUP_PARTS, M)
  backupButton:SetScript(
    "OnClick",
    Core.Guard(M, "backing up your TSM setup", function()
      SaveBackupNow(page)
    end)
  )
  local moreButton =
    Options.CreateMenuButton(page.panel, "More", MORE_WIDTH, GetMoreEntries, M, "using the backups' More menu")
  moreButton:SetPoint("LEFT", backupButton, "RIGHT", 8, 0)
  page.backupButton, page.moreButton = backupButton, moreButton
end

--- Add the header, the backups dropdown with its buttons, and Back up now
local function AddBackupList(page, anchor)
  local header = page:AddHeader(anchor, BACKUPS_TITLE)
  page.backupLabel = header
  page.savesNote = page:AddNote(header, "", nil, -8)
  page.backupIndex = 1 -- a new backup lands at 1
  CreateBackupDropdown(page)
  CreatePickButtons(page)
  CreateVersionNote(page)
  CreateBackUpButtons(page)
end

--- List what shows only while there's a backup to act on
local function GetPickedParts(page)
  return { page.backupPick, page.restoreButton, page.renameButton, page.deleteButton }
end

--- Redraw the picked backup, and put Back up now under the last thing shown
local function RefreshPickedBackup(page)
  local saves = M.GetSaves()
  page.backupIndex = math.max(1, math.min(page.backupIndex, #saves))
  local save = saves[page.backupIndex]
  local hasBackup = save ~= nil
  for _, region in ipairs(GetPickedParts(page)) do
    region:SetShown(hasBackup)
  end

  local versionText, wontFit = "", {}
  if save then
    versionText, wontFit = BuildOtherVersionLine(save)
  end

  page.backupWontFit = wontFit
  page.versionNote:SetShown(versionText ~= "")
  page.versionNoteTip:SetShown(versionText ~= "")
  page.versionNote:Set(versionText, "warn")
  page.refreshBackupPick()

  local anchorAbove = page.savesNote
  if versionText ~= "" then
    anchorAbove = page.versionNote
  elseif hasBackup then
    anchorAbove = page.backupPick
  end

  page.backupButton:ClearAllPoints()
  page.backupButton:SetPoint("TOPLEFT", anchorAbove, "BOTTOMLEFT", 0, -10)
end

--- Hide the section while the tour runs, since Restore writes TSM at once. Runs after RefreshPickedBackup shows it
local function HideWhileGuided(page, anchorAbove)
  local isShown = not S.IsTourRunning()
  for _, region in ipairs({ page.backupLabel, page.savesNote, page.backupButton }) do
    region:SetShown(isShown)
  end

  page.moreButton:SetShown(isShown and M.SHARING_SHOWN)
  if not isShown then
    for _, region in ipairs(GetPickedParts(page)) do region:Hide() end
    page.versionNote:Hide()
    page.versionNoteTip:Hide()
  end

  page.backupsEnd:ClearAllPoints()
  page.backupsEnd:SetPoint("TOPLEFT", isShown and page.backupButton or anchorAbove, "BOTTOMLEFT", 0, 0)
end

--- Show a warning while TSM changed since the last backup, else a plain line while there's none yet
local function RefreshSavesNote(page)
  local versionAtLastBackup = M.FindOutdatedBackupVersion()
  local noBackupsText = #M.GetSaves() == 0 and NO_BACKUPS or nil
  if not versionAtLastBackup then
    page.savesNote:Set(noBackupsText or "")
    return
  end

  local text = ("TSM updated to %s since your last backup (%s)."):format(
    tostring(M.GetTSMVersion()),
    versionAtLastBackup
  )
  page.savesNote:Set(noBackupsText and (text .. "\n" .. noBackupsText) or text, "warn")
end

--- Add TSM Backups to the Suite's page, and return where it ends
local function AddBackupSection(page, anchor)
  AddBackupList(page, anchor)
  page.backupsEnd = page:AddMarker(page.backupButton)
  page.backupsEnd.rtAnchorOnly = true -- no height of its own, so a hidden section keeps no room

  function page.PickBackup(index)
    page.backupIndex = index
    RefreshPickedBackup(page)
  end

  function page.GetPickedBackup() return page.backupIndex end

  page:AddLoader(function()
    RefreshSavesNote(page)
    page.activeBackup = M.FindActiveSaveIndex()
    RefreshPickedBackup(page)
    HideWhileGuided(page, anchor)
  end)

  return page.backupsEnd
end

S.AddPageSection(M, AddBackupSection)
