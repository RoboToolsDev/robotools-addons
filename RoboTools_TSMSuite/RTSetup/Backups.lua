-- RT Setup: the TSM Backups section of the Suite's page, split off Options.lua by job: the second section of the TSM
-- Sync group, under the Preferred settings, since every backup is one of TSM's setup. The dropdown of your backups
-- ("Before setup - <when>", "Backup 03 - <when>", the one in use marked) with what acts on the picked one beside it
-- (Restore, Rename, Delete), a line for a backup made with another TSM version, then Back up now. More (a menu under
-- it: Export a setup, Import a setup) sits beside that only while M.SHARING_SHOWN. Restore, Rename and Delete ask
-- first (their popups are Options.lua's). While the tour runs the section is hidden whole and the group ends under
-- the Preferred settings (HideWhileGuided).
-- Keep the player-facing text short.

local _, ns = ...
local Core, M, S = ns.Core, ns.RTSetup, ns.Suite
local Options, UI = Core.Options, Core.UI

local BACKUP_LIST_WIDTH = 330 -- the backups dropdown (at the section's left edge, its names fill it)
local RESTORE_WIDTH, RENAME_WIDTH, DELETE_WIDTH = 70, 75, 70 -- its buttons, in one row beside it
local BACK_UP_WIDTH, MORE_WIDTH = 140, 90 -- Back up now (and More, while it's shown), under them
local BACKUPS = "TSM Backups" -- the section's header
local NO_BACKUPS = "No backups yet." -- (the note while there's none)

-- Whether More is shown, with Export a setup and Import a setup. Off: TSM shares its own setups. The two stay built
-- and tested for when players share RoboTools' own settings.
M.SHARING_SHOWN = false

-- What a setup string and a backup hold, in a tip's few words
local SETUP_PARTS = "your TSM custom sources, groups, operations and settings."

-- The line under the backups dropdown, only for a backup made with another TSM version that has something this TSM
-- can't take ("" otherwise: the dropdown's name already says which backup and when). It names what a Restore skips
-- ("operations skipped", not "parts"); the full list is in its hover. Also returns that list.
local WONT_FIT_TIP = "This TSM keeps these another way, so Restore leaves yours as they are:"
local function OtherVersionLine(save)
  if not (save.tsmVersion and save.tsmVersion ~= M.TSMVersion()) then
    return "", {}
  end

  local names = M.WontFit(save)
  if #names == 0 then
    return "", names
  end

  return ("Other TSM version (%s): %s skipped."):format(tostring(save.tsmVersion), M.SkippedNames(names)), names
end

local function Saves()
  return M.Saves()
end

-- What Restore's ask says a backup puts back, then the group changes it cancels, if any
local RESTORE_ASK = "Your TSM setup goes back to this backup. Your RoboTools settings stay as they are. Your current "
  .. "setup is backed up first."
-- (a backup made on another TSM profile, like the one before a Start fresh, goes back into the one in use: said)
local RESTORE_OTHER_PROFILE = '\n\nMade on TSM profile "%s": its groups go back into "%s", the profile you\'re '
  .. 'on now. To restore them there, switch to it in "Every character uses" first.'
local RESTORE_GONE_PROFILE = '\n\nMade on TSM profile "%s", which TSM doesn\'t have anymore: its groups go into '
  .. '"%s", the profile you\'re on now.'
local function RestoreNote(save)
  local otherProfile, isThere = M.BackupFromOtherProfile(save)
  local otherLine = otherProfile
      and (isThere and RESTORE_OTHER_PROFILE or RESTORE_GONE_PROFILE):format(otherProfile, tostring(M.Profile()))
    or ""
  return RESTORE_ASK .. otherLine .. M.WaitingNote()
end

-- Opens a backup's ask (Restore, Rename, Delete) for the picked one: popup = its name, note(save) = the ask's second
-- line (default: the waiting note)
local function AskAboutBackup(page, popup, note)
  local save = Saves()[page.backupIndex]
  if save then
    UI.ShowConfirm(popup, M.BackupName(save, page.backupIndex), note and note(save) or M.WaitingNote(), save)
  end
end

--- Export a setup: the string in a copy window, or why there's none
local function ExportSetup()
  local text, why = M.Export()
  if not text then
    M:Print(why)
    return
  end

  UI.OpenCopyWindow(("Your TSM setup (%s)"):format(M.Profile() or "TSM"), text)
end

--- More's menu: the two ways to share a setup
local function MoreEntries()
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

-- The "TSM Backups" section: its note (TSM updated since the last backup, or none yet), the dropdown (newest first, the
-- one in use marked) with Restore, Rename and Delete beside it, a line for a backup made with another TSM version,
-- then Back up now (and More, while it's shown). page.backupIndex = which of the saves is picked, page.activeBackup =
-- which one TSM matches now (worked out at each redraw).
local function AddBackupList(page, anchor)
  local header = page:Header(anchor, BACKUPS)
  page.backupLabel = header
  page.savesNote = page:Note(header, "", nil, -8)
  page.backupIndex = 1 -- (a new backup lands at 1)
  local backupDropdown, refreshBackupDropdown = Options.Dropdown(page.panel, BACKUP_LIST_WIDTH, "", function()
    local entries = {}
    for index, save in ipairs(Saves()) do
      entries[index] = { text = M.BackupName(save, index), value = index }
    end

    return Options.MarkActive(entries, function(index)
      return index == page.activeBackup
    end)
  end, function(index)
    return index == page.backupIndex
  end, function(index)
    page.PickBackup(index)
  end)

  backupDropdown:SetPoint("TOPLEFT", page.savesNote, "BOTTOMLEFT", 0, -8)
  local restoreButton = Options.SmallButton(page.panel, "Restore", RESTORE_WIDTH)
  restoreButton:SetPoint("LEFT", backupDropdown, "RIGHT", 8, 0)
  restoreButton:SetScript(
    "OnClick",
    Core.Guard(M, "asking about a TSM backup", function()
      -- (a Restore that would be refused says why now, before its ask: after the accept it reloads first)
      if not Saves()[page.backupIndex] then
        return
      end

      local ok, why = M.CanRestore(page.backupIndex)
      if not ok then
        return M:Print(why)
      end

      AskAboutBackup(page, "ROBOTOOLS_RTSETUP_RESTORE", RestoreNote)
    end)
  )
  local renameButton = Options.SmallButton(page.panel, "Rename", RENAME_WIDTH)
  renameButton:SetPoint("LEFT", restoreButton, "RIGHT", 8, 0)
  renameButton:SetScript(
    "OnClick",
    Core.Guard(M, "asking for a TSM backup's new name", function()
      AskAboutBackup(page, "ROBOTOOLS_RTSETUP_RENAME")
    end)
  )
  local deleteButton = Options.SmallButton(page.panel, "Delete", DELETE_WIDTH)
  deleteButton:SetPoint("LEFT", renameButton, "RIGHT", 8, 0)
  deleteButton:SetScript(
    "OnClick",
    Core.Guard(M, "asking to delete a TSM backup", function()
      AskAboutBackup(page, "ROBOTOOLS_RTSETUP_DELETE")
    end)
  )
  local versionLine = Options.Note(page.panel) -- (a warn note: Page:Note's, hung under the dropdown)
  versionLine:SetPoint("TOPLEFT", backupDropdown, "BOTTOMLEFT", 0, -6)
  page.backupLineTip = page:TipOver(versionLine.text, nil, function()
    return WONT_FIT_TIP .. "\n" .. table.concat(page.backupWontFit or {}, "\n")
  end, nil, true)

  local backupButton = Options.SmallButton(page.panel, "Back up now", BACK_UP_WIDTH)
  Options.AddTip(backupButton, nil, "Creates a saved backup of: " .. SETUP_PARTS, M)
  backupButton:SetScript(
    "OnClick",
    Core.Guard(M, "backing up your TSM setup", function()
      local ok, why = M.Check()
      if not ok then
        M:Print(why)
        return
      end

      local made, whyNot = M.Save()
      if not made then
        return M:Print(("Couldn't back up your TSM setup: %s."):format(tostring(whyNot)))
      end

      page.backupIndex = 1 -- (the one just made)
      page:Reload()
    end)
  )
  local moreButton = Options.MenuButton(page.panel, "More", MORE_WIDTH, MoreEntries, M, "using the backups' More menu")
  moreButton:SetPoint("LEFT", backupButton, "RIGHT", 8, 0)
  page.backupPick, page.backupLine = backupDropdown, versionLine
  page.restoreButton, page.renameButton, page.deleteButton = restoreButton, renameButton, deleteButton
  page.refreshBackupPick, page.backupButton, page.moreButton = refreshBackupDropdown, backupButton, moreButton
end

--- What shows only while there's a backup to act on
local function PickedParts(page)
  return { page.backupPick, page.restoreButton, page.renameButton, page.deleteButton }
end

-- Redraws the picked backup: the dropdown, its buttons and the other-version line, or none of them when there is no
-- backup. Back up now sits under the last thing shown.
local function RefreshPickedBackup(page)
  local saves = Saves()
  page.backupIndex = math.max(1, math.min(page.backupIndex, #saves))
  local save = saves[page.backupIndex]
  local hasBackup = save ~= nil
  for _, region in ipairs(PickedParts(page)) do region:SetShown(hasBackup) end
  local versionLine, wontFit = "", {}
  if save then
    versionLine, wontFit = OtherVersionLine(save)
  end

  page.backupWontFit = wontFit
  page.backupLine:SetShown(versionLine ~= "")
  page.backupLineTip:SetShown(versionLine ~= "")
  page.backupLine:Set(versionLine, "warn")
  page.refreshBackupPick()
  local above = versionLine ~= "" and page.backupLine or (hasBackup and page.backupPick or page.savesNote)
  page.backupButton:ClearAllPoints()
  page.backupButton:SetPoint("TOPLEFT", above, "BOTTOMLEFT", 0, -10)
end

-- While the tour runs, TSM Backups is hidden whole (Restore writes TSM at once), header included, so it has no box,
-- and it ends right under `above` (what it hangs under), so what comes after moves up. Runs after
-- RefreshPickedBackup, which shows the backup's own parts by what is picked.
local function HideWhileGuided(page, above)
  local shown = not S.IsGuided()
  for _, region in ipairs({ page.backupLabel, page.savesNote, page.backupButton }) do
    region:SetShown(shown)
  end

  page.moreButton:SetShown(shown and M.SHARING_SHOWN)
  if not shown then
    for _, region in ipairs(PickedParts(page)) do region:Hide() end
    page.backupLine:Hide()
    page.backupLineTip:Hide()
  end

  page.backupsEnd:ClearAllPoints()
  page.backupsEnd:SetPoint("TOPLEFT", shown and page.backupButton or above, "BOTTOMLEFT", 0, 0)
end

-- TSM Backups, a section of its own under `anchor` (the Preferred settings' end). Returns where the section ends
-- (under Back up now, or under `anchor` while the tour hides it).
local function AddBackupSection(page, anchor)
  AddBackupList(page, anchor)
  page.backupsEnd = page:Marker(page.backupButton)
  page.backupsEnd.rtAnchorOnly = true -- (no height of its own: hidden, the section keeps no room)
  function page.PickBackup(index)
    page.backupIndex = index
    RefreshPickedBackup(page)
  end

  function page.PickedBackup() return page.backupIndex end
  page:Loader(function()
    -- (a warn note while TSM changed since the last backup, else a plain line while there's none yet; it names the
    -- TSM installed now first)
    local versionAtLastBackup = M.TSMChangedSince()
    local none = #Saves() == 0 and NO_BACKUPS or nil
    if versionAtLastBackup then
      local text = ("TSM updated to %s since your last backup (%s)."):format(
        tostring(M.TSMVersion()),
        versionAtLastBackup
      )
      page.savesNote:Set(none and (text .. "\n" .. none) or text, "warn")
    else
      page.savesNote:Set(none or "")
    end

    page.activeBackup = M.ActiveSaveIndex()
    RefreshPickedBackup(page)
    HideWhileGuided(page, anchor)
  end)

  return page.backupsEnd
end

S.AddPageSection(M, AddBackupSection)
