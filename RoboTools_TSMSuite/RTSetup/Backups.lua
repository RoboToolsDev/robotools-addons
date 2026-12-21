-- RT Setup: the Backups section of the Suite's page, split off Options.lua by job, a section of its own right above
-- Help (used less often than the sync at the top): the dropdown of your backups ("Before setup - <when>",
-- "Backup 03 - <when>", the one in use marked) with Restore beside it, a line for a backup made with another TSM
-- version, then Back up now and More (a menu under it: Rename, Delete, Export a setup, Import a setup), so the box
-- stays light: three buttons on its face. Restore, Rename and Delete ask first (their popups are Options.lua's).
-- While the tour runs the section is hidden whole and Help moves up under what's above it (HideWhileGuided).
-- Keep the player-facing text short.

local _, ns = ...
local Core, M, S = ns.Core, ns.RTSetup, ns.Suite
local Options, UI = Core.Options, Core.UI

local BACKUP_LIST_WIDTH = 330 -- the backups dropdown (at the section's left edge, its names fill it)
local RESTORE_WIDTH = 70 -- Restore beside it
local BACK_UP_WIDTH, MORE_WIDTH = 140, 90 -- Back up now and More, under them
local BACKUPS = "Backups" -- the section's header
local NO_BACKUPS = "No backups yet." -- (the note while there's none, and why More's Rename and Delete are off)

-- What a setup string and a backup hold, in a tip's few words
local SETUP_PARTS = "your TSM custom sources, groups, operations and settings."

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

local function Saves() return M.Saves() end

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

-- Opens a backup's ask (Restore, Rename, Delete) for the picked one: popup = its name, note(save) = the ask's second
-- line (default: the waiting note)
local function AskAboutBackup(page, popup, note)
  local save = Saves()[page.backupIndex]
  if save then
    UI.ShowConfirm(popup, M.BackupName(save, page.backupIndex), note and note(save) or M.WaitingNote(), save)
  end
end

-- Export a setup: the string in a copy window, or why there's none
local function ExportSetup()
  local text, why = M.Export()
  if not text then
    M:Print(why)
    return
  end
  UI.OpenCopyWindow(("Your TSM setup (%s)"):format(M.Profile() or "TSM"), text)
end

-- More's menu, read at each click: Rename and Delete act on the picked backup (off, saying why, with none), then the
-- two ways to share a setup
local function MoreEntries(page)
  local none = #Saves() == 0
  local function OnBackup(label, popup)
    return { label = label, disabled = none, why = none and NO_BACKUPS or nil,
      onPick = function() AskAboutBackup(page, popup) end }
  end
  return {
    OnBackup("Rename backup", "ROBOTOOLS_RTSETUP_RENAME"),
    OnBackup("Delete backup", "ROBOTOOLS_RTSETUP_DELETE"),
    { label = "Export a setup", onPick = ExportSetup, tip = "Create an export string for sharing.\nShared: " ..
      SETUP_PARTS },
    { label = "Import a setup", onPick = function() M.OpenImportWindow() end,
      tip = "Paste an export string from another user." },
  }
end

-- The "Backups" section: its note (TSM updated since the last backup, or none yet), the dropdown (newest first, the
-- one in use marked) with Restore beside it, a line for a backup made with another TSM version, then Back up now and
-- More. page.backupIndex = which of the saves is picked, page.activeBackup = which one TSM matches now (worked out at
-- each redraw).
local function AddBackupList(page, anchor)
  local header = page:Header(anchor, BACKUPS)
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
  local restoreButton = Options.SmallButton(page.panel, "Restore", RESTORE_WIDTH)
  restoreButton:SetPoint("LEFT", backupDropdown, "RIGHT", 8, 0)
  restoreButton:SetScript("OnClick", Core.Guard(M, "asking about a TSM backup", function()
    -- (a Restore that would be refused says why now, before its ask: after the accept it reloads first)
    if not Saves()[page.backupIndex] then return end
    local ok, why = M.CanRestore(page.backupIndex)
    if not ok then return M:Print(why) end
    AskAboutBackup(page, "ROBOTOOLS_RTSETUP_RESTORE", RestoreNote)
  end))
  local versionLine = Options.Note(page.panel) -- (a warn note: Page:Note's, hung under the dropdown)
  versionLine:SetPoint("TOPLEFT", backupDropdown, "BOTTOMLEFT", 0, -6)
  page.backupLineTip = page:TipOver(versionLine.text, nil, function()
    return WONT_FIT_TIP .. "\n" .. table.concat(page.backupWontFit or {}, "\n")
  end, nil, true)
  local backupButton = Options.SmallButton(page.panel, "Back up now", BACK_UP_WIDTH)
  Options.AddTip(backupButton, nil, "Creates a saved backup of: " .. SETUP_PARTS, M)
  backupButton:SetScript("OnClick", Core.Guard(M, "backing up your TSM setup", function()
    local ok, why = M.Check()
    if not ok then
      M:Print(why)
      return
    end
    local made, whyNot = M.Save()
    if not made then return M:Print(("Couldn't back up your TSM setup: %s."):format(tostring(whyNot))) end
    page.backupIndex = 1 -- (the one just made)
    page:Reload()
  end))
  local moreButton = Options.MenuButton(page.panel, "More", MORE_WIDTH, function() return MoreEntries(page) end, M,
    "using the backups' More menu")
  moreButton:SetPoint("LEFT", backupButton, "RIGHT", 8, 0)
  Options.AddTip(moreButton, nil, "Rename or delete this backup, or share a setup.", M)
  page.backupPick, page.restoreButton, page.backupLine = backupDropdown, restoreButton, versionLine
  page.refreshBackupPick, page.backupButton, page.moreButton = refreshBackupDropdown, backupButton, moreButton
end

-- Redraws the picked backup: the dropdown, Restore and the other-version line, or none of them when there is no
-- backup. Back up now (and More beside it) sits under the last thing shown.
local function RefreshPickedBackup(page)
  local saves = Saves()
  page.backupIndex = math.max(1, math.min(page.backupIndex, #saves))
  local save = saves[page.backupIndex]
  local hasBackup = save ~= nil
  page.backupPick:SetShown(hasBackup)
  page.restoreButton:SetShown(hasBackup)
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

-- While the tour runs, Backups is hidden whole (Restore, Import and the rest write TSM at once), header included, so
-- it has no box, and the section ends right under `above` (what it hangs under), so Help moves up. Runs after
-- RefreshPickedBackup, which shows the backup's own parts by what is picked.
local function HideWhileGuided(page, above)
  local shown = not S.IsGuided()
  for _, region in ipairs({ page.backupLabel, page.savesNote, page.backupButton, page.moreButton }) do
    region:SetShown(shown)
  end
  if not shown then
    for _, region in ipairs({ page.backupPick, page.restoreButton, page.backupLine, page.backupLineTip }) do
      region:Hide()
    end
  end
  page.backupsEnd:ClearAllPoints()
  page.backupsEnd:SetPoint("TOPLEFT", shown and page.backupButton or above, "BOTTOMLEFT", 0, 0)
end

-- Backups, a section of its own under `anchor` (the Suite puts it right above Help). Returns where the section ends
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
      local text = ("TSM updated to %s since your last backup (%s)."):format(tostring(M.TSMVersion()),
        versionAtLastBackup)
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

S.AddPageSection("end", M, AddBackupSection)
