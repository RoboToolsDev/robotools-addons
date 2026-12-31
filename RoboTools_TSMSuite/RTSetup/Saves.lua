-- RT Setup: backups of the player's TSM setup, applying one, and restoring one

local _, ns = ...
local Core, M = ns.Core, ns.RTSetup
local TSM, Backups = Core.TSM, Core.Backups
local SETUP = Backups.SETUP
local GetSetupPart = TSM.GetSetupPart
local PreparePreferredProfile, NoteSkipped = M.setupParts.PreparePreferredProfile, M.setupParts.NoteSkipped
local GetSourcesToRemove = M.setupParts.GetSourcesToRemove

-- Said when the backups' table can't take the old list this session
local WHY_WAITING = "your older backups couldn't move to their own saved table yet"
local CANT_READ_SETUP = "This setup can't be read by this version."
local CANT_READ_SAVE = "That backup can't be read by this version."
local CANT_READ_PREFERRED = "The Preferred settings can't be read by this version."
local SAME_LEVERS = "TSM already uses these levers."
-- What the report says if an error stops the write
local STOPPED = Backups.WHY_STOPPED

--- Backups, kept on the core's setup shelf (Core.Backups)

--- Get the time in UTC, like "2026-12-01 18:13:45 UTC", for a backup's name and a snapshot's date
function M.GetTimestamp()
  return date and (date("!%Y-%m-%d %H:%M:%S") .. " UTC") or "?"
end

--- Copy the allow-listed TSM settings TSM has
local function CaptureSettings(settings)
  for setting in pairs(M.SETTING_NAMES) do
    local value = GetSetupPart(setting)
    if value ~= nil then
      settings[setting] = type(value) == "table" and Core.Copy(value) or value
    end
  end
end

--- Take a snapshot of the current TSM setup. No profile means the one this character is on
function M.Capture(profile)
  local snapshot = {
    format = M.FORMAT,
    date = M.GetTimestamp(),
    tsmVersion = M.GetTSMVersion(),
    tsmDBVersion = M.GetDBVersion(),
    fields = { settings = {} },
  }
  for _, field in ipairs(M.FIELDS) do
    local value = GetSetupPart(field, profile)
    if value ~= nil then
      snapshot.fields[field] = Core.Copy(value)
    end
  end

  CaptureSettings(snapshot.fields.settings)

  local items, name = snapshot.fields.items, profile or M.GetProfile()
  if items and name then
    -- TSM's table has a waiting move already, but nobody confirmed it: put the item back where it was
    for item, move in pairs(TSM.GetWaitingMovesIn(name)) do
      items[item] = move.from or nil
    end
  end

  return snapshot
end

--- Make a new backup for the shelf, or return nil and why. No setting of ours is in it
local function CaptureBackup(kind, options)
  if not TSM.HasSavedData() then
    return nil, "TSM isn't loaded"
  end

  Core.ProfileMatch.Run() -- a TSM profile renamed just now: group data goes by its name
  local save = M.Capture(options.profile)
  save.label = save.date
  save.auto = options.auto and true or nil
  save.kind = kind
  save.profile = options.profile or M.GetProfile()
  if save.profile then
    -- Not in M.Capture, since what that takes goes into share strings too
    save.groupData = Core.ProfileData.Capture(save.profile)
  end

  return save
end

-- The setup shelf. Backups with a kind don't count toward the most it keeps
Backups.AddShelf(SETUP, {
  owner = M,
  ready = function()
    -- On default settings, the older backups may still sit in the ones that couldn't be read
    if M.hasNewerSettings or M.hasBrokenSettings then
      return false, "RT Setup's saved settings couldn't be read"
    end

    if not M.db then
      return false, Core.Config.WHY_NOT_LOADED
    end

    -- A new backup would take a number the waiting ones already have
    if Backups.IsWaiting(M.db.global) then
      return false, WHY_WAITING
    end

    return true
  end,
  max = M.MAX_SAVES,
  --- Every new backup gets a number, one with a kind too
  numbered = function(entry) return entry.label == entry.date end,
  capture = CaptureBackup,
})

--- Move the old list of backups onto the shelf at login. Before the renames, so those backups follow them too
function M:OnSettingsLoaded()
  if not (M.hasNewerSettings or M.hasBrokenSettings) then
    Backups.AdoptWaiting(SETUP, M.db.global)
  end

  M.NoteOurProfile()
  Core.ProfileMatch.OnGone(M.ForgetOurProfile) -- also tells what was found before these settings loaded
  Core.ProfileMatch.OnRenamed(M.FollowRename)
end

--- Get the backups, newest first. It's the shelf's own list: read it, never change it
---@return table[]
function M.GetSaves()
  return Backups.GetList(SETUP)
end

--- Back up now. Returns the backup, or nil and why
function M.CreateBackup(isAutomatic, kind, profile)
  return Backups.Create(SETUP, kind, { auto = isAutomatic, profile = profile })
end

--- Get where a backup sits in the list right now. The list shifts, so a popup holds the backup, not its spot
function M.FindSaveIndex(save)
  return Backups.FindIndex(SETUP, save)
end

function M.DeleteBackup(index)
  Backups.Delete(SETUP, index)
end

function M.RenameBackup(index, label)
  Backups.Rename(SETUP, index, label)
end

--- Get the newest backup's TSM version when TSM was updated since, else nil
function M.FindOutdatedBackupVersion()
  local newestSave = M.GetSaves()[1]
  if newestSave and newestSave.tsmVersion and newestSave.tsmVersion ~= M.GetTSMVersion() then
    return newestSave.tsmVersion
  end
end

--- Format when a backup was made, on the player's own clock. A date that isn't one of our stamps shows as it is
function M.FormatBackupDate(save)
  local stamp = tostring(save.date)
  local year, month, day, hour, minute, second = stamp:match("^(%d+)%-(%d+)%-(%d+) (%d+):(%d+):(%d+) UTC$")
  if not (year and date and time) then
    return stamp
  end

  local fields = {
    year = tonumber(year),
    month = tonumber(month),
    day = tonumber(day),
    hour = tonumber(hour),
    min = tonumber(minute),
    sec = tonumber(second),
  }
  local asIfLocal = time(fields) -- the UTC clock read as a local one
  -- This zone's distance from UTC at that moment, summer time included
  local utcFields = date("!*t", asIfLocal)
  utcFields.isdst = date("*t", asIfLocal).isdst
  return date("%Y-%m-%d %H:%M", asIfLocal + (asIfLocal - time(utcFields)))
end

--- Build a backup's name as the list shows it: its number, or the name it was given, and when it was made
function M.BuildBackupName(save, index)
  local madeWhen = M.FormatBackupDate(save)
  if save.label ~= nil and save.label ~= save.date then
    return ("%s - %s"):format(tostring(save.label), madeWhen)
  end
  return ("Backup %02d - %s"):format(tonumber(save.number) or index or M.FindSaveIndex(save) or 0, madeWhen)
end

--- Find the newest backup that matches TSM right now. It reads all of TSM's setup, so call it once a redraw
function M.FindActiveSaveIndex()
  local saves = M.GetSaves()
  if #saves == 0 or not TSM.HasSavedData() then
    return nil
  end

  local now = M.Capture().fields
  for index, save in ipairs(saves) do
    if type(save.fields) == "table" and M.IsSame(save.fields, now) then
      return index
    end
  end
end

--- Find the TSM profile a backup was made on, when this character is on another one now
---@return string|nil profile
---@return boolean|nil isThere whether TSM still has it
function M.FindOtherBackupProfile(save)
  local profile, currentProfile = type(save) == "table" and save.profile, M.GetProfile()
  if type(profile) == "string" and currentProfile and profile ~= currentProfile then
    return profile, TSM.HasProfile(profile)
  end
end

--- Writing into TSM

--- Write a snapshot into TSM by its plan. merge adds and replaces, without it every part becomes what was saved
local function WriteSnapshot(snapshot, merge, report, profile, mode)
  local writePlan = M.PlanWrite(snapshot, merge, profile, mode)
  M.WritePlan(writePlan, report)
  return writePlan
end

--- Take out the listed old sources that nothing in TSM names, and return the ones that went
local function RemoveListedSources(listedNames, report)
  local removedNames, stillFree = {}, {}
  for _, name in ipairs(GetSourcesToRemove({})) do stillFree[name] = true end

  for _, name in ipairs(listedNames) do
    -- Only if nothing in TSM names it, now that the write is in
    if stillFree[name] then
      local ok, reason = TSM.RemoveCustomSource(name)
      if ok then
        removedNames[#removedNames + 1] = name
      else
        NoteSkipped(report, name, reason)
      end
    end
  end

  return removedNames
end

--- Find the sources TSM holds with another text than ours: the player's own
local function FindKeptSources(sources)
  local currentSources, keptNames = TSM.GetCustomSourceStrings(), {}
  for name, text in pairs(sources) do
    if currentSources[name] ~= nil and currentSources[name] ~= text then
      keptNames[#keptNames + 1] = name
    end
  end

  table.sort(keptNames)
  return keptNames
end

--- Take out our old sources, only the ones the preview named, and record what TSM holds now with its levers
local function FinishShortList(snapshot, report, listedNames)
  local sources = snapshot.fields.sources or {}
  local removedNames = RemoveListedSources(listedNames, report)
  report.removed, report.keptSources = removedNames, FindKeptSources(sources)
  Core.Prices.NoteWritten(sources, snapshot.levers or Core.Levers.GetValues())
end

--- Cancel the group moves that wait for Sync. Left waiting, they'd be written or undone over what we write
local function CancelWaitingMoves()
  Core.ProfileMatch.Run() -- a TSM profile renamed just now: the moves go by its name
  if TSM.CountWaiting() > 0 then
    TSM.CancelWaiting()
  end
end

--- Build the note that the waiting group moves get cancelled, for the asks. Or that linked accounts get the groups too
---@return string
function M.BuildWaitingNote()
  if Core.SharedGroups.GetView() and Core.AccountSync.IsLinked() then
    return "\n\nThe groups change on your linked accounts too."
  end

  local count = TSM.CountWaiting()
  if count == 0 then
    return ""
  end

  return ("\n\nYour %d waiting group move%s %s cancelled first."):format(
    count,
    count == 1 and "" or "s",
    count == 1 and "is" or "are"
  )
end

--[[
  Each write has a check that changes nothing, so the page can say no before its ask.
  After the accept, the reload comes first and the write runs inside it. Cancelling the waiting moves redraws other
  windows, and a reload asked for after that can be blocked.
]]

--- Check that TSM's data is what this version expects, that no shared groups are in the way, and a backup can be kept
local function CanWrite(isPreferred)
  local ok, reason = M.CanUseTSMData()
  if ok then
    ok, reason = M.CanChangeGroups(isPreferred)
  end

  if not ok then
    return false, reason
  end

  local ready, refusal = Backups.IsReady(SETUP)
  if not ready then
    return false, ("RoboTools can't keep a backup right now (%s)."):format(tostring(refusal))
  end

  return true
end

--- Check whether an Apply would go ahead, without changing anything. No snapshot means the Preferred settings
---@return boolean ok, string|nil reason
function M.CanApply(snapshot, mode)
  if not M.UpgradeSnapshot(snapshot or M.GetPreferred()) then
    return false, CANT_READ_SETUP
  end

  local ok, reason = CanWrite(snapshot == nil)
  if not ok then
    return false, reason
  end

  if snapshot == nil then
    local applyPlan = M.GetApplyPlan(mode)
    if applyPlan.rules == M.MODE_ADD then
      -- Our groups have to fit the profile they go into, or the one it's copied from
      local shape, refusal = Core.DNSGroup.PlanBuild(applyPlan.basis)
      if not shape then
        return false, refusal
      end
    end
  end

  return true
end

--- Check whether a Restore would go ahead, without changing anything
---@return boolean ok, string|nil reason
function M.CanRestore(index)
  local save = M.GetSaves()[index]
  if not (save and M.UpgradeSnapshot(save)) then
    return false, CANT_READ_SAVE
  end
  return CanWrite()
end

--- Check whether Update TSM would write anything, without changing anything
---@return boolean ok, string|nil reason
function M.CanWriteLevers()
  local ok, reason = CanWrite()
  if not ok then
    return false, reason
  end

  local leverPlan = M.PlanLeverWrite()
  if not leverPlan then
    return false, CANT_READ_PREFERRED
  end

  if not leverPlan.outOfDate then
    return false, SAME_LEVERS
  end

  return true
end

--- Run a write inside its reload. When it's refused or hits an error, the report says so after the reload
---@param action string
---@param label string|nil
---@param write fun(): boolean, string|nil
---@return boolean
function M.WriteInReload(action, label, write)
  -- Looks replaced on every path, but it stays when write() stops on an error
  M.db.global.report = { what = "refused", did = action, label = label, why = STOPPED }
  local ok, reason = write()
  if ok then
    return true
  end

  M.db.global.report = { what = "refused", did = action, label = label, why = tostring(reason) }
  return false
end

--- Make our profile before the write: a copy of the player's for Keep my TSM groups, empty for Start fresh
local function CreateTargetProfile(applyPlan)
  if applyPlan.copyFrom then
    return Core.DNSGroup.CopyProfile(applyPlan.copyFrom, applyPlan.profile)
  end

  if applyPlan.rules == M.MODE_FRESH then
    return PreparePreferredProfile()
  end

  return true
end

--- Finish an Apply of the Preferred settings: the short list's leftovers, our own groups, and the applied record
local function FinishPreferredApply(snapshot, report, mode, profile, listedNames)
  FinishShortList(snapshot, report, listedNames)
  -- Our own groups go in with the same reload
  local buildResult, refusal = Core.DNSGroup.BuildInto(profile)
  if buildResult then
    report.renamed = buildResult.renamed
  else
    NoteSkipped(report, "RoboTools' groups", refusal)
  end

  M.db.global.applied =
    { date = snapshot.date, at = time and time() or 0, mode = mode, profile = profile, isOurs = true }
  -- This write is that profile's sync, so the first login on it takes its groups as they are
  Core.Sync.MarkSyncing(profile)
end

--- Write an Apply into TSM, once the backup is made. An imported setup has an empty plan and no mode
local function WriteApply(snapshot, applyPlan, mode, label)
  local isPrepared, refusal = CreateTargetProfile(applyPlan)
  if not isPrepared then
    return false, refusal
  end

  local report = {
    what = "applied",
    label = label,
    skipped = {},
    mode = applyPlan.rules,
    profile = applyPlan.profile,
    copied = applyPlan.copyFrom,
  }
  -- What to take out is worked out here, before anything is written
  local writePlan = WriteSnapshot(snapshot, true, report, applyPlan.profile, applyPlan.rules)
  if mode then
    FinishPreferredApply(snapshot, report, mode, applyPlan.profile, writePlan.removed)
  end

  M.SetAccountProfile(applyPlan.profile or M.GetProfile())
  Core.SharedGroups.NoteApply(applyPlan.profile)
  M.db.global.report = report
  return true
end

--[[
  Back up TSM, then write a setup into it. Returns true, or false and why. The caller reloads.
  No snapshot means the Preferred settings, into our TSM profile by the choice's plan (M.GetApplyPlan).
  An imported setup goes into the active profile. Every character then moves to the profile, once.
]]
function M.Apply(snapshot, mode)
  Core.ProfileMatch.Run() -- a TSM profile renamed or deleted just now
  local ok, reason = M.CanApply(snapshot, mode)
  if not ok then
    return false, reason
  end

  local isPreferred = snapshot == nil
  if not isPreferred then
    mode = nil
  elseif mode ~= M.MODE_ADD then
    mode = M.MODE_FRESH
  end

  local applyPlan = isPreferred and M.GetApplyPlan(mode) or {}
  -- The old TSM knobs a player tuned become levers first, so the sources are made from them
  if isPreferred then
    Core.Prices.ImportOldLevers()
  end

  snapshot = M.UpgradeSnapshot(snapshot or M.GetPreferred())
  if not snapshot then
    return false, CANT_READ_SETUP
  end

  local label = M.PREFERRED
  if not isPreferred then
    label = '"' .. tostring(snapshot.label or "?") .. '"'
  end

  CancelWaitingMoves()

  -- Back up the profile that's about to change, which may not be the one this character is on
  local backupProfile
  if isPreferred and not applyPlan.copyFrom and TSM.HasProfile(applyPlan.profile) then
    backupProfile = applyPlan.profile
  end

  local backupOptions = { auto = true, profile = backupProfile, context = "applying a setup to TSM" }
  return Backups.RunWithBackup(SETUP, nil, backupOptions, function()
    return WriteApply(snapshot, applyPlan, mode, label)
  end)
end

--- Write the levers' custom sources into TSM, and nothing else, after a backup. The caller reloads
function M.WriteLevers()
  local ok, reason = M.CanWriteLevers()
  if not ok then
    return false, reason
  end

  local leverPlan = M.PlanLeverWrite()
  CancelWaitingMoves()
  -- Not marked auto: AdoptAccountProfile reads an automatic backup as an Apply's
  return Backups.RunWithBackup(SETUP, nil, { context = "updating TSM with your levers" }, function()
    local report = { what = "updated", skipped = {} }
    local snapshot = { fields = leverPlan.fields, levers = leverPlan.levers }
    WriteSnapshot(snapshot, true, report)
    FinishShortList(snapshot, report, leverPlan.removed)
    -- The write never saw the player's own sources of the same name, so they come from the plan
    if #leverPlan.kept > 0 then
      report.keptSources = leverPlan.kept
    end

    M.db.global.report = report
    return true
  end)
end

-- Looked up on M at each call, so anything that wraps M.WriteLevers sees it
ns.Suite.SetLeverWriter(M, {
  plan = M.PlanLeverWrite,
  check = function() return M.CanWriteLevers() end,
  write = function()
    return M.WriteInReload("updated", nil, function()
      return M.WriteLevers()
    end)
  end,
  waitingNote = M.BuildWaitingNote,
})

--- Put back what RoboTools kept for a backup's groups, only when TSM has those groups again
local function PutBackGroupData(save, groupsBefore, report)
  local profile = M.GetProfile()
  if type(save.groupData) == "table" then
    local isBack, reason = false, "the groups didn't go back"
    if Core.IsSame(TSM.GetProfileTable("groups", profile), save.fields.groups) then
      isBack, reason = Core.ProfileData.PutBack(profile, save.groupData)
    end

    if isBack then
      return
    end

    NoteSkipped(report, "RoboTools' own marks on your groups", reason or STOPPED)
  end

  -- A group whose operations just changed isn't marked as given by us anymore
  TSM.DropChangedGivenMarks(groupsBefore, profile)
end

--- Back up TSM, then put a backup's setup back exactly. Returns true, or false and why. The caller reloads
function M.Restore(index)
  local ok, reason = M.CanRestore(index)
  if not ok then
    return false, reason
  end

  -- Hold the backup, not its spot: the one made first shifts the list
  local save = M.GetSaves()[index]
  local snapshot = M.UpgradeSnapshot(save)
  local label = M.BuildBackupName(save) -- the name the list shows
  CancelWaitingMoves()
  return Backups.RunWithBackup(SETUP, nil, { auto = true, context = "restoring a TSM backup" }, function()
    local report = { what = "restored", label = label, skipped = {} }
    local groupsBefore = Core.Copy(TSM.GetProfileTable("groups"))
    WriteSnapshot(snapshot, false, report)
    PutBackGroupData(save, groupsBefore, report)
    Core.SharedGroups.NoteApply()
    M.db.global.report = report
    return true
  end)
end

--- The report after the reload

--- Build the line for a write that was refused
local function BuildRefusedLine(report)
  local reason = tostring(report.why):gsub("%.$", "")
  if report.did == "restored" then
    return ('Couldn\'t restore "%s": %s.'):format(tostring(report.label), reason)
  elseif report.did == "updated" then
    return ("Couldn't update TSM with your levers: %s."):format(reason)
  end

  return ("Couldn't apply %s: %s."):format(tostring(report.label), reason)
end

--- Build the sentence that says what a write did
local function BuildDoneLine(report)
  if report.what == "restored" then
    return ('Restored "%s".'):format(tostring(report.label))
  elseif report.what == "updated" then
    return "Your levers are now applied in TSM."
  elseif report.copied then
    return ('Copied your TSM profile "%s" to "%s" and added %s to it.'):format(
      tostring(report.copied),
      tostring(report.profile),
      tostring(report.label)
    )
  elseif report.mode == M.MODE_ADD then
    return ('Added %s to your TSM profile "%s".'):format(tostring(report.label), tostring(report.profile))
  end

  return ("Applied %s."):format(tostring(report.label))
end

--- Build the names of our groups that were made beside the player's own
local function BuildRenamedNames(paths)
  local names = {}
  for _, path in ipairs(paths) do
    names[#names + 1] = Core.FileSystem.GetName(tostring(path))
  end

  return table.concat(names, ", ")
end

--- Build "a (why), b (why)" for what a write skipped
local function BuildSkippedList(skippedParts)
  local parts = {}
  for _, skipped in ipairs(skippedParts) do
    local name, reason = skipped[1], skipped[2]
    parts[#parts + 1] = ("%s (%s)"):format(tostring(name), tostring(reason))
  end

  return table.concat(parts, ", ")
end

--- Build the chat line for what the last write did, once: the report is cleared
---@return string|nil
function M.TakeReportLine()
  local report = M.db.global.report
  if type(report) ~= "table" then
    return nil
  end

  M.db.global.report = nil
  if report.what == "refused" then
    return BuildRefusedLine(report)
  end

  local line = BuildDoneLine(report)

  -- Say it, so the (RT) group isn't a surprise
  if type(report.renamed) == "table" and #report.renamed > 0 then
    line = line .. (" Beside your own groups of the same name: %s."):format(BuildRenamedNames(report.renamed))
  end

  if type(report.removed) == "table" and #report.removed > 0 then
    line = line
      .. (" Took out %d old RoboTools custom source%s nothing uses."):format(
        #report.removed,
        #report.removed == 1 and "" or "s"
      )
  end

  if type(report.keptSources) == "table" and #report.keptSources > 0 then
    line = line .. (" Kept your own %s: TSM reads yours there."):format(table.concat(report.keptSources, ", "))
  end

  if type(report.skipped) == "table" and #report.skipped > 0 then
    line = line .. " Skipped: " .. BuildSkippedList(report.skipped) .. "."
  end

  return line
end
