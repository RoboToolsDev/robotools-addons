-- RT Setup: saves, applying and restoring, the account's TSM profile (RTSetup.lua is the module; this is part of it).

local _, ns = ...
local Core, M = ns.Core, ns.RTSetup
local TSM = Core.TSM
local SetupKey, SetupPart = TSM.SetupKey, TSM.SetupPart
local MergedGroup, PreparePreferredProfile = M.setupParts.MergedGroup, M.setupParts.PreparePreferredProfile
local AddedFields, SourcesToRemove = M.setupParts.AddedFields, M.setupParts.SourcesToRemove

-- ============================================================================
-- Saves: your own setup, kept in the Suite's saved settings
-- ============================================================================

-- Now, in UTC, to the second: "2026-12-01 18:13:45 UTC" (a backup's name and every snapshot's date)
function M.Stamp()
  return date and (date("!%Y-%m-%d %H:%M:%S") .. " UTC") or "?"
end

-- A snapshot of your current TSM setup: the same parts and settings the Preferred settings have
-- profile = the TSM profile to read (left out: the one this character is on)
function M.Capture(profile)
  local snapshot = { format = M.FORMAT, date = M.Stamp(), tsmVersion = M.TSMVersion(),
    tsmDBVersion = M.DBVersion(), fields = { settings = {} } }
  for _, field in ipairs(M.FIELDS) do
    local value = SetupPart(field, profile)
    if value ~= nil then snapshot.fields[field] = Core.Copy(value) end
  end
  for setting in pairs(M.SETTING_NAMES) do
    local value = SetupPart(setting)
    if value ~= nil then
      snapshot.fields.settings[setting] = type(value) == "table" and Core.Copy(value) or value
    end
  end
  return snapshot
end

-- Too many saves: the oldest automatic one goes first, else the oldest. Never the newest (index 1): that's
-- the one just made, and an Apply / Restore counts on it being there. A save of a kind (the one made before
-- group moves) doesn't count: there is only ever one of it, so it never pushes an Apply or Restore backup out.
local function Trim(saves)
  local function Counted()
    local count = 0
    for _, save in ipairs(saves) do
      if not save.kind then count = count + 1 end
    end
    return count
  end
  while Counted() > M.MAX_SAVES do
    local oldestAutomatic, oldest
    for index = #saves, 1, -1 do
      local save = saves[index]
      if not save.kind then
        oldest = oldest or index
        if index >= 2 and save.auto and not oldestAutomatic then oldestAutomatic = index end
      end
    end
    table.remove(saves, oldestAutomatic or oldest)
  end
end

-- Saves the current TSM setup and every module's RoboTools settings, named for when it was made (UTC, to
-- the second; Rename changes it). A plain backup gets the next number, for good ("Backup 04").
-- auto = made before an Apply / Restore (those go first when there are too many).
-- kind = M.MOVES_KIND (the backup before the first group move of a batch, Core/Engine/TSM/Moves.lua) or M.RESET_KIND
-- (the one before Reset RoboTools Settings, Core/Engine/Reset.lua). It's named for that, and one of each kind is kept:
-- the older backup before group moves goes, the older "Before reset" stays as an ordinary backup.
-- label = a name of its own instead of a number (Restore's "Before restore", an Apply's "Before setup" or "Before
-- import"); it's an ordinary backup otherwise.
-- profile = the TSM profile backed up when it isn't the one this character is on (an Apply that writes another
-- profile TSM already has: the backup holds what is about to change).
function M.Save(auto, kind, label, profile)
  local save = M.Capture(profile)
  save.label = M.KIND_LABELS[kind] or label or save.date
  save.auto = auto and true or nil
  save.kind = kind
  if M.IsPlainSave(save) then
    local global = M.db.global
    global.backupNumber = (tonumber(global.backupNumber) or 0) + 1
    save.number = global.backupNumber
  end
  save.profile = profile or M.Profile()
  save.roboTools = Core.CaptureSettings()
  local saves = M.db.global.saves
  for index = #saves, 1, -1 do
    local older = saves[index]
    if kind and older.kind == kind then
      -- (an older "Before reset" may hold the player's real settings, and the new one only what was set since the
      -- last reset: it stays, as a backup that counts toward MAX_SAVES, named as it was; not automatic, which
      -- login's AdoptAccountProfile reads as an Apply's)
      if kind == M.RESET_KIND then older.kind = nil else table.remove(saves, index) end
    end
  end
  table.insert(saves, 1, save)
  Trim(saves)
  return save
end

-- Whether a save of that kind is kept now
local function HasKind(kind)
  for _, save in ipairs(M.db.global.saves) do
    if save.kind == kind then return true end
  end
  return false
end

-- A backup of a kind, for the core's offers below. Refused (false + why) when it would be half a backup: RT Setup
-- running on defaults (its saved settings are from a newer version or failed to upgrade, so its list of backups is
-- a throwaway one that is never saved), or TSM not loaded (nothing to copy). auto as M.Save's.
local function CreateBackup(kind, auto)
  if M.newerSettings or M.brokenSettings then return false, "RT Setup's saved settings couldn't be read" end
  if not TSM.HasSavedData() then return false, "TSM isn't loaded" end
  return M.Save(auto, kind)
end

-- Group moves back up the setup first, through the core's one offer (the first waiting change of a batch asks the
-- core, the core asks this)
TSM.SetBackupMaker(function() return CreateBackup(M.MOVES_KIND, true) end)
-- ...and so does Reset RoboTools Settings. With every setting a new install's already, the last "Before reset"
-- stays: it holds the player's real settings, and a new one would only hold defaults. (Not auto: login's
-- AdoptAccountProfile reads the newest automatic backup as the one an Apply made.)
Core.SetResetBackupMaker(function(atDefaults)
  if atDefaults and HasKind(M.RESET_KIND) then return true end
  return CreateBackup(M.RESET_KIND)
end)

-- Where a save sits in the list right now, or nil once it's gone. The list shifts as backups are made and
-- deleted, so anything that asks first (a popup) holds on to the save itself and looks its spot up after.
function M.SaveIndex(save)
  for index, existing in ipairs(M.db.global.saves) do
    if existing == save then return index end
  end
end

function M.Delete(index)
  table.remove(M.db.global.saves, index)
end

function M.Rename(index, label)
  local save = M.db.global.saves[index]
  label = strtrim(label or "")
  if save and label ~= "" then save.label = label end
end

-- The newest save's TSM version when it differs from the installed one (TSM was updated since), else nil
function M.TSMChangedSince()
  local newest = M.db.global.saves[1]
  if newest and newest.tsmVersion and newest.tsmVersion ~= M.TSMVersion() then return newest.tsmVersion end
end

-- When a save was made, on the player's own clock, to the minute: "2026-12-13 14:06". A save's date is a UTC stamp
-- (M.Stamp); one that doesn't read as one is shown as it is.
function M.BackupWhen(save)
  local stamp = tostring(save.date)
  local year, month, day, hour, minute, second = stamp:match("^(%d+)%-(%d+)%-(%d+) (%d+):(%d+):(%d+) UTC$")
  if not (year and date and time) then return stamp end
  local fields = { year = tonumber(year), month = tonumber(month), day = tonumber(day), hour = tonumber(hour),
    min = tonumber(minute), sec = tonumber(second) }
  local asIfLocal = time(fields) -- (the UTC clock read as a local one)
  -- (this zone's distance from UTC at that moment, summer time included)
  local utcFields = date("!*t", asIfLocal)
  utcFields.isdst = date("*t", asIfLocal).isdst
  return date("%Y-%m-%d %H:%M", asIfLocal + (asIfLocal - time(utcFields)))
end

-- A save's name as the backups list shows it: "Backup 03 - <when>" by the number it got when it was made (it never
-- moves), or the name the player gave it (Rename), its kind's name ("Before group moves") or Restore's
-- "Before restore", with its time. index = its spot, only for a save with no number (none since RT Setup schema 2).
function M.BackupName(save, index)
  local when = M.BackupWhen(save)
  if save.label ~= nil and save.label ~= save.date then return ("%s - %s"):format(tostring(save.label), when) end
  return ("Backup %02d - %s"):format(tonumber(save.number) or index or M.SaveIndex(save) or 0, when)
end

-- Which save is the one in use ("(Active)"): the newest that a Restore would change nothing with, its TSM setup the
-- same as a capture of TSM as it is and its RoboTools settings the same as now (Core.SettingsMatch: right
-- after Reset, "Before reset" matched on TSM alone). A backup from before backups held settings compares TSM only.
-- nil when none matches. Reads TSM once; call it on a redraw, not per row.
function M.ActiveSaveIndex()
  local saves = M.db.global.saves
  if #saves == 0 or not TSM.HasSavedData() then return nil end
  local now = M.Capture().fields
  for index, save in ipairs(saves) do
    if type(save.fields) == "table" and M.Same(save.fields, now)
      and (type(save.roboTools) ~= "table" or Core.SettingsMatch(save.roboTools)) then
      return index
    end
  end
end

-- ============================================================================
-- Writing into TSM
-- ============================================================================

-- Notes in the report that something wasn't written, and why (said in chat after the reload). Saved as
-- { name, why }.
local function Skip(report, name, why)
  report.skipped[#report.skipped + 1] = { name, why }
end

-- Notes in the report that a write was refused. TSM.WriteSaved and TSM.WriteGroupData answer true, or false + why
-- in plain words (mostly: a key this TSM doesn't have, or one it keeps as another kind of value).
local function NoteWrite(report, name, written, whyNot)
  if not written then Skip(report, name, whyNot) end
end

-- Copies a snapshot in. merge = true (Preferred / imported): adds and replaces entries, never removes yours.
-- merge = false (restoring a save): every part becomes exactly what was saved.
-- profile = the TSM profile its per-profile parts go into (the active one when left out). mode = M.MODE_ADD: only
-- what the player-wins rules write (Compare.lua's AddedFields), merging.
-- This file says which part goes where and how it merges; the writes into TSM's saved data are the core's.
local function Write(snapshot, merge, report, profile, mode)
  local theirs = mode == M.MODE_ADD and AddedFields(snapshot.fields, profile) or snapshot.fields
  for _, field in ipairs(M.FIELDS) do
    local value, name = theirs[field], M.FIELD_NAMES[field]
    local key, why = SetupKey(field, profile)
    if value == nil then
      -- not in this snapshot: nothing to do
    elseif not key then
      Skip(report, name, why)
    elseif field == "groups" or field == "items" then
      local part = field == "items" and "groupItems" or "groups"
      local myGroups = merge and field == "groups" and SetupPart(field, profile)
      if type(myGroups) == "table" then
        -- (what the setup ships, not what Add keeps of it: a group takes a kind the setup has operations for)
        local shippedOperations, merged = snapshot.fields.operations or {}, {}
        for path, group in pairs(value) do merged[path] = MergedGroup(group, myGroups[path], shippedOperations) end
        value = merged
      end
      NoteWrite(report, name, TSM.WriteGroupData(profile, part, value, merge))
    elseif merge and field == "operations" then
      local skippedModules, whyNot = TSM.MergeOperations(key, value)
      if not skippedModules then Skip(report, name, whyNot) end
      for _, module in ipairs(skippedModules or {}) do
        Skip(report, module .. " operations", "this TSM doesn't have that module")
      end
    else
      -- (the gathering order is one list: it is replaced whole even when the rest merges)
      NoteWrite(report, name, TSM.WriteSaved(key, value, merge and field ~= "gatheringSources"))
    end
  end
  -- Add's hold: the player's groups that list no operation stay Do Not Sell (AddedFields says which)
  if theirs.doNotSell then
    local paths = {}
    for path in pairs(theirs.doNotSell) do paths[#paths + 1] = path end
    NoteWrite(report, "your Do Not Sell groups", TSM.SetNoOperations(paths, profile))
  end
  -- Only the allow-listed settings are ever written, whatever a snapshot (or an import string) holds
  for setting, value in pairs(theirs.settings or {}) do
    local key = M.SETTING_NAMES[setting] and SetupKey(setting)
    if key then NoteWrite(report, M.SettingName(setting), TSM.WriteSaved(key, value)) end
  end
end

-- After the Preferred settings' sources are written (by Write, as any setup's): RoboTools' old sources that nothing
-- reads any more are taken out: `listed` = the ones the preview named (Compare.lua's SourcesToRemove, worked out
-- before the write), each only if what TSM holds now still names it nowhere, so never one the preview didn't list.
-- The player's same-named sources Add left are noted (TSM reads theirs there), and what TSM now holds of the short
-- list is recorded with the levers it was made from (Core.Prices.NoteWritten), so the Suite works its values out
-- with those. The report says what went and what stayed.
local function WriteShortListAfter(snapshot, report, listed)
  local sources = snapshot.fields.sources or {}
  local removed, stillFree = {}, {}
  for _, name in ipairs(SourcesToRemove({})) do stillFree[name] = true end
  for _, name in ipairs(listed) do
    if stillFree[name] then
      local ok, whyNot = TSM.RemoveCustomSource(name)
      if ok then removed[#removed + 1] = name else Skip(report, name, whyNot) end
    end
  end
  local now, kept = TSM.CustomSourceStrings(), {}
  for name, text in pairs(sources) do
    if now[name] ~= nil and now[name] ~= text then kept[#kept + 1] = name end
  end
  table.sort(kept)
  report.removed, report.keptSources = removed, kept
  Core.Prices.NoteWritten(sources, snapshot.levers or Core.Levers.Values())
end

-- Group changes still waiting for Sync (made in a RoboTools window) would be written around what Apply and Restore
-- write, and the backup would copy changes nobody confirmed: they're cancelled first. The popup says so before anything
-- happens (M.WaitingNote: "" when nothing waits).
local function CancelWaitingMoves()
  if TSM.WaitingCount() > 0 then TSM.CancelWaiting() end
end

---@return string
function M.WaitingNote()
  local count = TSM.WaitingCount()
  if count == 0 then return "" end
  return ("\n\nYour %d waiting group move%s %s cancelled first."):format(count, count == 1 and "" or "s",
    count == 1 and "is" or "are")
end

-- Copies a setup in, after backing yours up. Returns true, or false + why. The caller reloads the UI.
--   * The Preferred settings (no snapshot given) go into their own TSM profile, M.PREFERRED_PROFILE, by the player's
--     choice and its plan (M.ApplyPlan); the profile the player is on isn't touched:
--     - Keep my TSM groups (mode = M.MODE_ADD): the profile this character is on is copied into it first
--       (Core.DNSGroup.CopyProfile), then ours are added to the copy by the player-wins rules (the player's groups,
--       items, same-named operations and sources, TSM settings and a changed gathering order stay theirs), with
--       RoboTools' groups written beside theirs.
--     - Start fresh (mode left out or M.MODE_FRESH): the profile is made empty and gets only ours.
--     - Once TSM has that profile (a rerun), either choice only adds to it, by the player-wins rules.
--   * An imported setup (snapshot = M.imported) goes into the active profile.
-- Every character on the account then moves to that profile, once. Custom sources and TSM's settings are
-- account-wide, whatever the profile.
function M.Apply(snapshot, mode)
  local isPreferred = snapshot == nil
  mode = isPreferred and (mode == M.MODE_ADD and M.MODE_ADD or M.MODE_FRESH) or nil
  local plan = isPreferred and M.ApplyPlan(mode) or {}
  local profile, rules = plan.profile, plan.rules
  local isAdd = rules == M.MODE_ADD
  -- (the old TSM knobs a player tuned are read into the levers first, so the short list is made from them)
  if isPreferred then Core.Prices.ImportOldLevers() end
  snapshot = M.UpgradeSnapshot(snapshot or M.Preferred())
  if not snapshot then return false, "That setup can't be read by this version." end
  local ok, why = M.Check()
  if not ok then return false, why end
  if isAdd then
    -- (asked before anything is backed up or written: the shape has to fit the profile it meets, the copy's source
    -- while the copy isn't made yet)
    local shape, whyNot = Core.DNSGroup.PlanInto(plan.basis)
    if not shape then return false, whyNot end
  end
  local label = isPreferred and M.PREFERRED or ("\"" .. tostring(snapshot.label or "?") .. "\"")
  CancelWaitingMoves()
  -- (the backup holds what is about to change: the profile written when TSM already has it, which may not be the
  -- one this character is on; else the one this character is on, the player's own, which nothing below writes)
  local existing = isPreferred and not plan.copyFrom and TSM.HasProfile(profile)
  M.Save(true, nil, isPreferred and M.SETUP_LABEL or M.IMPORT_LABEL, existing and profile or nil)
  if isPreferred and (plan.copyFrom or rules == M.MODE_FRESH) then
    local prepared, whyNot
    if plan.copyFrom then
      prepared, whyNot = Core.DNSGroup.CopyProfile(plan.copyFrom, profile)
    else
      prepared, whyNot = PreparePreferredProfile()
    end
    if not prepared then return false, whyNot end
  end
  local report = { what = "applied", label = label, skipped = {}, mode = rules, profile = profile,
    copied = plan.copyFrom }
  -- (the old sources to take out, by the preview's own rule, before anything of the setup is written; after the
  -- copy, which holds what its source held)
  local listed = isPreferred
    and SourcesToRemove(isAdd and AddedFields(snapshot.fields, profile) or snapshot.fields, profile) or {}
  Write(snapshot, true, report, profile, rules)
  if isPreferred then
    WriteShortListAfter(snapshot, report, listed)
    -- (RoboTools' own groups, one per box of RT Bags, go into that profile in the same reload)
    local shaped, whyNot = Core.DNSGroup.BuildInto(profile)
    if shaped then report.renamed = shaped.renamed else Skip(report, "RoboTools' groups", whyNot) end
    M.db.global.applied = { date = snapshot.date, at = time and time() or 0, mode = mode, profile = profile }
    -- (this write is that profile's sync: the first login on it takes its groups as they are)
    Core.Sync.MarkSyncing(profile)
  end
  -- (every character on the account moves to this profile, once)
  M.SetAccountProfile(profile or M.Profile())
  M.db.global.report = report
  return true
end

-- The levers page's Update TSM, its one write (a lever change waits for it, so the Suggest and TSM's strings switch
-- together): after a backup ("Before Update TSM", not automatic: login's AdoptAccountProfile reads those as an
-- Apply's), the short list made from the levers as the player set them, by its plan (M.PlanLeverWrite: Add's rules
-- for sources, RoboTools' old ones nothing reads taken out, the write recorded with its levers). Nothing else of TSM
-- is touched: no groups, operations, settings or profile. Returns true, or false + why. The caller reloads.
function M.WriteLevers()
  local ok, why = M.Check()
  if not ok then return false, why end
  local plan = M.PlanLeverWrite()
  if not plan then return false, "The Preferred settings can't be read by this version." end
  if not plan.outOfDate then return false, "TSM already uses these levers." end
  CancelWaitingMoves()
  M.Save(false, nil, Core.Config.BEFORE_UPDATE)
  local report = { what = "updated", skipped = {} }
  local snapshot = { fields = plan.fields, levers = plan.levers }
  Write(snapshot, true, report)
  WriteShortListAfter(snapshot, report, plan.removed)
  -- (the player's same-named sources weren't written at all, so the write can't see them: the plan names them)
  if #plan.kept > 0 then report.keptSources = plan.kept end
  M.db.global.report = report
  return true
end
-- (the levers page is the Suite's: it asks for the plan and the write through this offer. The write is looked up
-- on M when it's called, like every other call into the module, so anything that wraps M.WriteLevers sees it)
ns.Suite.SetLeverWriter(M, { plan = M.PlanLeverWrite, write = function() return M.WriteLevers() end,
  waitingNote = M.WaitingNote })

-- Puts a save back exactly, after saving the current setup: its TSM setup, then its RoboTools settings when it holds
-- them (one from before holds TSM only, and the settings stay as they are). Returns true, or false + why.
-- The caller reloads. (The save is held, not its spot: the backup made first shifts the list.)
function M.Restore(index)
  local save = M.db.global.saves[index]
  local snapshot = save and M.UpgradeSnapshot(save)
  if not snapshot then return false, "That save can't be read by this version." end
  local ok, why = M.Check()
  if not ok then return false, why end
  local label = M.BackupName(save) -- (the chat line after the reload names it as the list does)
  CancelWaitingMoves()
  M.Save(true, nil, M.RESTORE_LABEL)
  local report = { what = "restored", label = label, skipped = {} }
  Write(snapshot, false, report)
  if type(save.roboTools) == "table" then
    local _, skipped = Core.PutBackSettings(save.roboTools)
    for _, title in ipairs(skipped) do Skip(report, title .. " settings", "from a newer version, or unreadable") end
  end
  M.db.global.report = report -- (last: kept through the put back too)
  return true
end

-- What a Restore of this save would skip here, worked out without writing (Write's own rules for a restore: a part
-- this TSM has no key for, or keeps as another kind of value), as the report names them; {} when everything fits.
-- The backups list says it under a backup made with another TSM version (naming what, not "parts").
---@return string[]
function M.WontFit(save)
  local snapshot, names = M.UpgradeSnapshot(save), {}
  if not (snapshot and TSM.HasSavedData()) then return names end
  local function Check(name, part, value)
    local mine = SetupPart(part) -- (nil too when this TSM has no key for it)
    if value ~= nil and (mine == nil or type(mine) ~= type(value)) then names[#names + 1] = name end
  end
  for _, field in ipairs(M.FIELDS) do Check(M.FIELD_NAMES[field], field, snapshot.fields[field]) end
  local settings = {}
  for setting in pairs(snapshot.fields.settings or {}) do
    if M.SETTING_NAMES[setting] then settings[#settings + 1] = setting end
  end
  table.sort(settings)
  for _, setting in ipairs(settings) do
    Check(M.SettingName(setting), setting, snapshot.fields.settings[setting])
  end
  return names
end

-- Whether a save holds RoboTools settings too (made since backups hold them), for the Restore ask
---@return boolean
function M.HoldsSettings(save)
  return type(save) == "table" and type(save.roboTools) == "table"
end

-- The TSM profile a backup was made on when it isn't the one this character is on now, else nil: Restore writes
-- into the profile in use, so its ask can say so (an Add's backup holds the player's own profile)
---@return string|nil
function M.BackupFromOtherProfile(save)
  local profile, current = type(save) == "table" and save.profile, M.Profile()
  if type(profile) == "string" and current and profile ~= current then return profile end
end

-- After the reload: one line saying what was done, naming anything skipped (a login line, or the setup's line when
-- the tour's reload did the Apply). Taken once: the report is cleared. nil when there's nothing to say.
---@return string|nil
function M.TakeReportLine()
  local report = M.db.global.report
  if type(report) ~= "table" then return nil end
  M.db.global.report = nil
  local line
  if report.what == "restored" then
    line = ("Restored \"%s\"."):format(tostring(report.label))
  elseif report.what == "updated" then
    line = "Your levers are now applied in TSM."
  elseif report.copied then
    line = ("Copied your TSM profile \"%s\" to \"%s\" and added %s to it."):format(tostring(report.copied),
      tostring(report.profile), tostring(report.label))
  elseif report.mode == M.MODE_ADD then
    line = ("Added %s to your TSM profile \"%s\"."):format(tostring(report.label), tostring(report.profile))
  else
    line = ("Applied %s."):format(tostring(report.label))
  end
  -- (ours made beside a group of the player's with the same name: said, so the (RT) one isn't a surprise)
  if type(report.renamed) == "table" and #report.renamed > 0 then
    local names = {}
    for _, path in ipairs(report.renamed) do names[#names + 1] = Core.FileSystem.Name(tostring(path)) end
    line = line .. (" Beside your own groups of the same name: %s."):format(table.concat(names, ", "))
  end
  -- (RoboTools' old custom sources that nothing reads went; a same-named one of the player's stayed theirs)
  if type(report.removed) == "table" and #report.removed > 0 then
    line = line .. (" Took out %d old RoboTools custom source%s nothing uses."):format(#report.removed,
      #report.removed == 1 and "" or "s")
  end
  if type(report.keptSources) == "table" and #report.keptSources > 0 then
    line = line .. (" Kept your own %s: TSM reads yours there."):format(table.concat(report.keptSources, ", "))
  end
  if type(report.skipped) == "table" and #report.skipped > 0 then
    local parts = {}
    for _, skipped in ipairs(report.skipped) do
      local name, why = skipped[1], skipped[2]
      parts[#parts + 1] = ("%s (%s)"):format(tostring(name), tostring(why))
    end
    line = line .. " Skipped: " .. table.concat(parts, ", ") .. "."
  end
  return line
end

-- ============================================================================
-- One TSM profile for the whole account. TSM keeps groups and operations per profile and lets each
-- character pick its own, so a character on another profile sees other groups (an RT Group Picker move on a main
-- didn't show on a bank alt). Price sources aren't affected: AuctionDB follows the realm you're on.
-- ============================================================================

-- Every TSM profile's name, for the page's dropdown
M.TSMProfiles = TSM.Profiles

-- The TSM profile every character on the account uses, or nil when each keeps its own
function M.AccountProfile()
  local name = M.db.global.accountProfile
  return type(name) == "string" and name ~= "" and name or nil
end

-- Which pick of the account profile this is (see global.profilePick)
local function ProfilePick()
  return tonumber(M.db.global.profilePick) or 1
end

-- character key -> the pick it was last put on the account profile for
local function PicksApplied()
  local global = M.db.global
  if type(global.pickApplied) ~= "table" then global.pickApplied = {} end
  return global.pickApplied
end

-- Sets it (nil or "" = each character keeps its own, remembered as picked so login never fills it in). A
-- profile is a new pick: every character moves to it once, the next time it logs in.
function M.SetAccountProfile(name)
  local profile = type(name) == "string" and name ~= "" and name or false
  M.db.global.accountProfile = profile
  if profile then M.db.global.profilePick = ProfilePick() + 1 end
end

-- Whether TSM still has a profile by that name (one can be renamed or deleted in TSM at any time): the core's
local TSMHasProfile = TSM.HasProfile

-- A setup applied before the account profile existed: take the profile of the newest automatic backup (made
-- by that Apply, in the profile it went into) when TSM still has it. Only when it was never set at all.
-- Never after an Add to my profile (2.2's, which moved nobody; every Apply sets the account profile itself now):
-- its backup holds the player's own profile, and taking that would move every character onto it.
function M.AdoptAccountProfile()
  local applied = M.db.global.applied
  if M.db.global.accountProfile ~= nil or not applied then return end
  if type(applied) == "table" and applied.mode == M.MODE_ADD then return end
  for _, save in ipairs(M.db.global.saves) do -- (newest first)
    if save.auto and type(save.profile) == "string" then
      if TSMHasProfile(save.profile) then M.db.global.accountProfile = save.profile end
      return
    end
  end
end

-- Puts this character on the account's TSM profile when it's on another one, saying so in one line. Once per
-- pick: a character already moved over for this pick stays on whatever profile the player picked in TSM since.
-- Returns what happened: "off" / "same" / "kept" (the player's own pick in TSM) / "switched" / "missing" (the
-- profile was renamed or deleted) / "failed". quiet = the caller says it in its own line (a switch that worked
-- isn't announced here; one that didn't still is).
---@param quiet boolean|nil
function M.KeepAccountProfile(quiet)
  local accountProfile = M.AccountProfile()
  if not accountProfile then return "off" end
  local current = M.Profile()
  if not current then return "failed" end -- (TSM isn't loaded)
  local character, pick, picksApplied = Core.CharacterKey(), ProfilePick(), PicksApplied()
  if current == accountProfile then
    picksApplied[character] = pick
    return "same"
  end
  if (tonumber(picksApplied[character]) or 0) >= pick then return "kept" end
  if not TSMHasProfile(accountProfile) then
    M:Print(("TSM profile \"%s\" isn't there anymore, so this character stays on \"%s\". Pick one under "
      .. "TSM profile on the RoboTools: TSM Enhancement Suite page."):format(accountProfile, current))
    return "missing"
  end
  local ok, why = TSM.SetProfile(accountProfile)
  if not ok then
    M:Print(("Couldn't switch TSM to profile \"%s\": %s"):format(accountProfile, tostring(why)))
    return "failed"
  end
  picksApplied[character] = pick
  if not quiet then M:Print(M.SwitchedLine()) end
  return "switched"
end

-- The line for a character moved over to the account's TSM profile
---@return string
function M.SwitchedLine()
  return ("Switched TSM to profile \"%s\", same as your other characters."):format(tostring(M.AccountProfile()))
end

