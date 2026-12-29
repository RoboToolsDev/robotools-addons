-- RT Setup: saves, applying and restoring, the account's TSM profile (RTSetup.lua is the module; this is part of it).

local _, ns = ...
local Core, M = ns.Core, ns.RTSetup
local TSM, Backups = Core.TSM, Core.Backups
local SETUP = Backups.SETUP
local SetupPart = TSM.SetupPart
local PreparePreferredProfile, Skip = M.setupParts.PreparePreferredProfile, M.setupParts.Skip
local SourcesToRemove = M.setupParts.SourcesToRemove

-- ============================================================================
-- Saves: your own setup, kept on the core's setup shelf (Core.Backups; this file offers the shelf: what a backup
-- holds, how many are kept, and when it's ready; the service keeps the list in the backups' own saved table)
-- ============================================================================

-- (why the shelf isn't ready while the old list waits: only when the backups' table can't take it this session)
local WHY_WAITING = "your older backups couldn't move to their own saved table yet"

--- Now, in UTC, to the second: "2026-12-01 18:13:45 UTC" (a backup's name and every snapshot's date)
function M.Stamp()
  return date and (date("!%Y-%m-%d %H:%M:%S") .. " UTC") or "?"
end

-- A snapshot of your current TSM setup: the same parts and settings the Preferred settings have. An item whose move
-- waits for Sync is in TSM's table already, so it's put back where TSM last had it: nobody confirmed that move yet.
-- profile = the TSM profile to read (left out: the one this character is on)
function M.Capture(profile)
  local snapshot = {
    format = M.FORMAT,
    date = M.Stamp(),
    tsmVersion = M.TSMVersion(),
    tsmDBVersion = M.DBVersion(),
    fields = { settings = {} },
  }
  for _, field in ipairs(M.FIELDS) do
    local value = SetupPart(field, profile)
    if value ~= nil then
      snapshot.fields[field] = Core.Copy(value)
    end
  end

  for setting in pairs(M.SETTING_NAMES) do
    local value = SetupPart(setting)
    if value ~= nil then
      snapshot.fields.settings[setting] = type(value) == "table" and Core.Copy(value) or value
    end
  end

  local items, name = snapshot.fields.items, profile or M.Profile()
  if items and name then
    for item, move in pairs(TSM.WaitingMovesIn(name)) do
      items[item] = move.from or nil
    end
  end

  return snapshot
end

-- A new backup for the setup shelf's capture: the current TSM setup, and what RoboTools keeps for that profile's groups
-- (Core.ProfileData), so a Restore puts both back together. No setting of ours is in it: those save as they change.
-- Every new backup is named the same way, whatever made it (Back up now, an Apply, Restore, Update TSM, group moves):
-- its number for good and when it was made, "Backup 04 - <when>" (Rename changes it). An older one named for what it
-- came before ("Before setup") keeps that name. Refused (nil + why) when TSM isn't loaded (nothing to copy). opts:
--   auto = made before an Apply / Restore (those go first when there are too many).
--   profile = the TSM profile backed up when it isn't the one this character is on (an Apply that writes another
--     profile TSM already has: the backup holds what is about to change).
-- kind = M.MOVES_KIND (the backup before the first group move of a batch, Core/Engine/TSM/Moves.lua): only how it's
-- kept and counted, never its name.
local function CaptureBackup(kind, opts)
  if not TSM.HasSavedData() then
    return nil, "TSM isn't loaded"
  end

  Core.ProfileMatch.Run() -- (a TSM profile renamed a moment ago: what is kept for its groups goes by its name)
  local save = M.Capture(opts.profile)
  save.label = save.date
  save.auto = opts.auto and true or nil
  save.kind = kind
  save.profile = opts.profile or M.Profile()
  if save.profile then
    save.groupData = Core.ProfileData.Capture(save.profile)
  end

  return save
end

-- The setup shelf: 5 counted (M.MAX_SAVES), plus one "Before group moves" outside the count. Kept in the backups' own
-- saved table (Core.Backups). Not ready while RT Setup runs on defaults (its saved settings are from a newer version or
-- failed to upgrade: older backups may still wait in them), nor while its older backups still wait to move in (a new
-- one would take a number they already have).
Backups.AddShelf(SETUP, {
  owner = M,
  ready = function()
    if M.newerSettings or M.brokenSettings then
      return false, "RT Setup's saved settings couldn't be read"
    end

    if not M.db then
      return false, Core.Config.WHY_NOT_LOADED
    end

    if Backups.Waiting(M.db.global) then
      return false, WHY_WAITING
    end

    return true
  end,
  max = M.MAX_SAVES,
  numbered = function(entry)
    return entry.label == entry.date
  end, -- (every new backup, a kind's included)

  capture = CaptureBackup,
})

-- At login, before anything reads the backups: the list RT Setup's upgrade (schema 5) set aside moves onto the
-- shelf, numbers and names as they were. While it can't (the backups' table is a newer version's), it stays set
-- aside and the shelf isn't ready. Before the renames are told, so a backup that just moved in follows them too.
function M:OnSettingsLoaded()
  if not (M.newerSettings or M.brokenSettings) then
    Backups.AdoptWaiting(SETUP, M.db.global)
  end

  M.NoteOurs()
  Core.ProfileMatch.OnGone(M.ForgetOurs) -- (what was found before these settings loaded is told now)
  Core.ProfileMatch.OnRenamed(M.FollowRename)
end

-- The backups, newest first (the shelf's own list: read it, never change it)
---@return table[]
function M.Saves()
  return Backups.List(SETUP)
end

-- Backs up now and puts it on the shelf (Back up now, and the tests): auto, kind and profile as CaptureBackup's.
-- Returns the save, or nil + why.
function M.Save(auto, kind, profile)
  return Backups.Make(SETUP, kind, { auto = auto, profile = profile })
end

-- Where a save sits in the list right now, or nil once it's gone. The list shifts as backups are made and
-- deleted, so anything that asks first (a popup) holds on to the save itself and looks its spot up after.
function M.SaveIndex(save)
  return Backups.Index(SETUP, save)
end

function M.Delete(index)
  Backups.Delete(SETUP, index)
end

function M.Rename(index, label)
  Backups.Rename(SETUP, index, label)
end

--- The newest save's TSM version when it differs from the installed one (TSM was updated since), else nil
function M.TSMChangedSince()
  local newest = M.Saves()[1]
  if newest and newest.tsmVersion and newest.tsmVersion ~= M.TSMVersion() then
    return newest.tsmVersion
  end
end

-- When a save was made, on the player's own clock, to the minute: "2026-12-13 14:06". A save's date is a UTC stamp
-- (M.Stamp); one that doesn't read as one is shown as it is.
function M.BackupWhen(save)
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
  local asIfLocal = time(fields) -- (the UTC clock read as a local one)
  -- (this zone's distance from UTC at that moment, summer time included)
  local utcFields = date("!*t", asIfLocal)
  utcFields.isdst = date("*t", asIfLocal).isdst
  return date("%Y-%m-%d %H:%M", asIfLocal + (asIfLocal - time(utcFields)))
end

-- A save's name as the backups list shows it: "Backup 03 - <when>" by the number it got when it was made (it never
-- moves; every backup made now has one), or the name the player gave it (Rename), or an older one's name for what
-- it came before ("Before group moves", "Before restore"), with its time. index = its spot, only for a save with no
-- number (none since RT Setup schema 2).
function M.BackupName(save, index)
  local when = M.BackupWhen(save)
  if save.label ~= nil and save.label ~= save.date then
    return ("%s - %s"):format(tostring(save.label), when)
  end
  return ("Backup %02d - %s"):format(tonumber(save.number) or index or M.SaveIndex(save) or 0, when)
end

-- Which save is the one in use ("(Active)"): the newest whose TSM setup is the same as a capture of TSM as it is. nil
-- when none is. Reads TSM once; call it on a redraw, not per row.
function M.ActiveSaveIndex()
  local saves = M.Saves()
  if #saves == 0 or not TSM.HasSavedData() then
    return nil
  end

  local now = M.Capture().fields
  for index, save in ipairs(saves) do
    if type(save.fields) == "table" and M.Same(save.fields, now) then
      return index
    end
  end
end

--- Writing into TSM

-- Copies a snapshot in by its plan (Plan.lua's M.Plan, the one home of which part goes where and how it merges, and
-- what the preview counts; M.WritePlan runs it through the core's writes). merge = true (Preferred / imported):
-- adds and replaces entries, never removes yours. merge = false (restoring a save): every part becomes exactly what
-- was saved. profile = the TSM profile its per-profile parts go into (the active one when left out). mode =
-- M.MODE_ADD: only what the player-wins rules write, merging. Returns the plan it ran.
local function Write(snapshot, merge, report, profile, mode)
  local plan = M.Plan(snapshot, merge, profile, mode)
  M.WritePlan(plan, report)
  return plan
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
      if ok then
        removed[#removed + 1] = name
      else
        Skip(report, name, whyNot)
      end
    end
  end

  local now, kept = TSM.CustomSourceStrings(), {}
  for name, text in pairs(sources) do
    if now[name] ~= nil and now[name] ~= text then
      kept[#kept + 1] = name
    end
  end

  table.sort(kept)
  report.removed, report.keptSources = removed, kept
  Core.Prices.NoteWritten(sources, snapshot.levers or Core.Levers.Values())
end

-- Group changes still waiting for Sync (made in a RoboTools window) would be written around what Apply and Restore
-- write, and the backup would copy changes nobody confirmed: they're cancelled first. The popup says so before anything
-- happens (M.WaitingNote: "" when nothing waits).
local function CancelWaitingMoves()
  Core.ProfileMatch.Run() -- (a TSM profile renamed a moment ago: what waits and what is written next go by its name)
  if TSM.WaitingCount() > 0 then
    TSM.CancelWaiting()
  end
end

---@return string
function M.WaitingNote()
  local count = TSM.WaitingCount()
  if count == 0 then
    return ""
  end

  return ("\n\nYour %d waiting group move%s %s cancelled first."):format(
    count,
    count == 1 and "" or "s",
    count == 1 and "is" or "are"
  )
end

-- ============================================================================
-- Before the ask, and inside the reload. Each write below has a check that changes nothing (M.CanApply, M.CanRestore,
-- M.CanWriteLevers): the page asks it before it opens the ask, so a refusal is said at once, and the
-- write asks it again first. After the accept the reload is asked for first and the write runs in it
-- (M.WriteInReload, from UI.Reload's prepare): cancelling the waiting moves redraws footers in other windows, and a
-- reload asked for after that can be blocked. What stops a write there is said after the reload.
-- ============================================================================

local CANT_READ_SETUP = "This setup can't be read by this version."
local CANT_READ_SAVE = "That save can't be read by this version."
local CANT_READ_PREFERRED = "The Preferred settings can't be read by this version."
local SAME_LEVERS = "TSM already uses these levers."
-- (the report kept while a write in a reload runs: it stays only when the write stopped on an error the core caught)
local STOPPED = Backups.WHY_STOPPED

-- What every write below needs before anything else: TSM's data where this version expects it, and somewhere to keep
-- the backup made first. Changes nothing. true, or false + why.
local function CanWrite()
  local ok, why = M.Check()
  if not ok then
    return false, why
  end

  local ready, whyNot = Backups.Ready(SETUP)
  if not ready then
    return false, ("RoboTools can't keep a backup right now (%s)."):format(tostring(whyNot))
  end

  return true
end

-- Whether an Apply of this setup would go ahead: snapshot = a shared setup, or nil for the Preferred settings by the
-- choice mode (as M.Apply's). Changes nothing. Returns true, or false + why.
---@return boolean ok, string|nil why
function M.CanApply(snapshot, mode)
  if not M.UpgradeSnapshot(snapshot or M.Preferred()) then
    return false, CANT_READ_SETUP
  end

  local ok, why = CanWrite()
  if not ok then
    return false, why
  end

  if snapshot == nil then
    local plan = M.ApplyPlan(mode == M.MODE_ADD and M.MODE_ADD or M.MODE_FRESH)
    if plan.rules == M.MODE_ADD then
      -- (the shape has to fit the profile it meets: the copy's source while the copy isn't made yet)
      local shape, whyNot = Core.DNSGroup.PlanInto(plan.basis)
      if not shape then
        return false, whyNot
      end
    end
  end

  return true
end

-- Whether a Restore of the backup at index would go ahead. Changes nothing. Returns true, or false + why.
---@return boolean ok, string|nil why
function M.CanRestore(index)
  local save = M.Saves()[index]
  if not (save and M.UpgradeSnapshot(save)) then
    return false, CANT_READ_SAVE
  end
  return CanWrite()
end

-- Whether the Levers page's Update TSM would write anything. Changes nothing. Returns true, or false + why.
---@return boolean ok, string|nil why
function M.CanWriteLevers()
  local ok, why = CanWrite()
  if not ok then
    return false, why
  end

  local plan = M.PlanLeverWrite()
  if not plan then
    return false, CANT_READ_PREFERRED
  end

  if not plan.outOfDate then
    return false, SAME_LEVERS
  end

  return true
end

-- Runs a write inside its reload (UI.Reload's prepare, after the accept): write() -> true, or false + why (M.Apply,
-- M.Restore, M.WriteLevers; each leaves its own report when it worked). When it refuses, or stops on an error the
-- core caught, the report says so after the reload: did = "applied" / "restored" / "updated" (what couldn't be done),
-- label = what (as the report's). Returns whether it worked.
---@param did string
---@param label string|nil
---@param write fun(): boolean, string|nil
---@return boolean
function M.WriteInReload(did, label, write)
  M.db.global.report = { what = "refused", did = did, label = label, why = STOPPED }
  local ok, why = write()
  if ok then
    return true
  end

  M.db.global.report = { what = "refused", did = did, label = label, why = tostring(why) }
  return false
end

-- Copies a setup in, after backing yours up. Returns true, or false + why. The caller reloads the UI.
--   * The Preferred settings (no snapshot given) go into their own TSM profile, M.TargetProfile, by the player's
--     choice and its plan (M.ApplyPlan); the profile the player is on isn't touched:
--     - Keep my TSM groups (mode = M.MODE_ADD): the profile this character is on is copied into it first
--       (Core.DNSGroup.CopyProfile), then ours are added to the copy by the player-wins rules (the player's groups,
--       items, same-named operations and sources, TSM settings and a changed gathering order stay theirs, but for
--       TSM's own tooltip blocks RT Tooltip shows instead and a Destroying filter still TSM's own), with RoboTools'
--       groups written beside theirs.
--     - Start fresh (mode left out or M.MODE_FRESH): the profile is made empty and gets only ours.
--     - Once TSM has that profile (a rerun), either choice only adds to it, by the player-wins rules.
--   * An imported setup (snapshot = M.imported) goes into the active profile.
-- Every character on the account then moves to that profile, once. Custom sources and TSM's settings are
-- account-wide, whatever the profile. The backup joins the shelf only once the write went in (Core.Backups.Before):
-- a refusal after it was taken leaves every backup as it was.
function M.Apply(snapshot, mode)
  Core.ProfileMatch.Run() -- (a TSM profile renamed or deleted a moment ago: the plan goes by what is there)
  -- (asked before anything is backed up or written)
  local ok, why = M.CanApply(snapshot, mode)
  if not ok then
    return false, why
  end

  local isPreferred = snapshot == nil
  mode = isPreferred and (mode == M.MODE_ADD and M.MODE_ADD or M.MODE_FRESH) or nil
  local plan = isPreferred and M.ApplyPlan(mode) or {}
  local profile, rules = plan.profile, plan.rules
  -- (the old TSM knobs a player tuned are read into the levers first, so the short list is made from them)
  if isPreferred then
    Core.Prices.ImportOldLevers()
  end

  snapshot = M.UpgradeSnapshot(snapshot or M.Preferred())
  if not snapshot then
    return false, CANT_READ_SETUP
  end

  local label = isPreferred and M.PREFERRED or ('"' .. tostring(snapshot.label or "?") .. '"')
  CancelWaitingMoves()
  -- (the backup holds what is about to change: the profile written when TSM already has it, which may not be the
  -- one this character is on; else the one this character is on, the player's own, which nothing below writes)
  local existing = isPreferred and not plan.copyFrom and TSM.HasProfile(profile)
  return Backups.Before(
    SETUP,
    nil,
    { auto = true, profile = existing and profile or nil, context = "applying a setup to TSM" },
    function()
      if isPreferred and (plan.copyFrom or rules == M.MODE_FRESH) then
        local prepared, whyNot
        if plan.copyFrom then
          prepared, whyNot = Core.DNSGroup.CopyProfile(plan.copyFrom, profile)
        else
          prepared, whyNot = PreparePreferredProfile()
        end

        if not prepared then
          return false, whyNot
        end
      end

      local report =
        { what = "applied", label = label, skipped = {}, mode = rules, profile = profile, copied = plan.copyFrom }
      -- (the plan is worked out after the copy, which holds what its source held, so it is the one the preview
      -- counted on the copy's source; the old sources it lists to take out are worked out before anything is written)
      local written = Write(snapshot, true, report, profile, rules)
      if isPreferred then
        WriteShortListAfter(snapshot, report, written.removed)
        -- (RoboTools' own groups, one per box of RT Bags, go into that profile in the same reload)
        local shaped, whyNot = Core.DNSGroup.BuildInto(profile)
        if shaped then
          report.renamed = shaped.renamed
        else
          Skip(report, "RoboTools' groups", whyNot)
        end

        M.db.global.applied =
          { date = snapshot.date, at = time and time() or 0, mode = mode, profile = profile, isOurs = true }
        -- (this write is that profile's sync: the first login on it takes its groups as they are)
        Core.Sync.MarkSyncing(profile)
      end

      -- (every character on the account moves to this profile, once)
      M.SetAccountProfile(profile or M.Profile())
      M.db.global.report = report
      return true
    end
  )
end

-- The levers page's Update TSM, its one write (a lever change waits for it, so the Suggest and TSM's strings switch
-- together): after a backup ("Before Update TSM", not automatic: login's AdoptAccountProfile reads those as an
-- Apply's), the short list made from the levers as the player set them, by its plan (M.PlanLeverWrite: Add's rules
-- for sources, RoboTools' old ones nothing reads taken out, the write recorded with its levers). Nothing else of TSM
-- is touched: no groups, operations, settings or profile. Returns true, or false + why. The caller reloads.
function M.WriteLevers()
  local ok, why = M.CanWriteLevers()
  if not ok then
    return false, why
  end

  local plan = M.PlanLeverWrite()
  CancelWaitingMoves()
  return Backups.Before(SETUP, nil, { context = "updating TSM with your levers" }, function()
    local report = { what = "updated", skipped = {} }
    local snapshot = { fields = plan.fields, levers = plan.levers }
    Write(snapshot, true, report)
    WriteShortListAfter(snapshot, report, plan.removed)
    -- (the player's same-named sources weren't written at all, so the write can't see them: the plan names them)
    if #plan.kept > 0 then
      report.keptSources = plan.kept
    end

    M.db.global.report = report
    return true
  end)
end

-- (the levers page is the Suite's: it asks for the plan and the write through this offer. The write is looked up
-- on M when it's called, like every other call into the module, so anything that wraps M.WriteLevers sees it)
-- The check comes before its ask; the write runs inside the reload, so what stops it is said after the reload.
ns.Suite.SetLeverWriter(M, {
  plan = M.PlanLeverWrite,
  check = function() return M.CanWriteLevers() end,
  write = function()
    return M.WriteInReload("updated", nil, function()
      return M.WriteLevers()
    end)
  end,
  waitingNote = M.WaitingNote,
})

-- After a Restore's TSM write: what the backup kept of RoboTools' own for its groups goes back with them, into the
-- profile written (the one in use, whichever the backup came from). Only when that profile has the backup's groups now:
-- jobs for groups that didn't go back would sit on the wrong ones. When it stays out, or the backup is from before they
-- held it, what is there stays, but for the "RoboTools gave it these" mark of a group whose operations just changed.
-- groupsBefore = a copy of the profile's groups before the write.
local function PutBackGroupData(save, groupsBefore, report)
  local profile = M.Profile()
  if type(save.groupData) == "table" then
    local isBack, why = false, "the groups didn't go back"
    if Core.Same(TSM.ProfileTable("groups", profile), save.fields.groups) then
      isBack, why = Core.ProfileData.PutBack(profile, save.groupData)
    end

    if isBack then
      return
    end

    Skip(report, "RoboTools' own marks on your groups", why or STOPPED)
  end

  TSM.DropChangedGiven(groupsBefore, profile)
end

-- Puts a save's TSM setup back exactly, after saving the current one, and with it what RoboTools kept for its groups.
-- No setting of ours changes (one made by an older version may hold some under `roboTools`: never read). Returns true,
-- or false + why. The caller reloads. (The save is held, not its spot: the backup made first shifts the list.)
function M.Restore(index)
  local ok, why = M.CanRestore(index)
  if not ok then
    return false, why
  end

  local save = M.Saves()[index]
  local snapshot = M.UpgradeSnapshot(save)
  local label = M.BackupName(save) -- (the chat line after the reload names it as the list does)
  CancelWaitingMoves()
  return Backups.Before(SETUP, nil, { auto = true, context = "restoring a TSM backup" }, function()
    local report = { what = "restored", label = label, skipped = {} }
    local groupsBefore = Core.Copy(TSM.ProfileTable("groups"))
    Write(snapshot, false, report)
    PutBackGroupData(save, groupsBefore, report)
    M.db.global.report = report
    return true
  end)
end

-- The TSM profile a backup was made on when it isn't the one this character is on now, else nil: Restore writes
-- into the profile in use, so its ask can say so (an Add's backup holds the player's own profile)
---@return string|nil profile
---@return boolean|nil isThere whether TSM still has it
function M.BackupFromOtherProfile(save)
  local profile, current = type(save) == "table" and save.profile, M.Profile()
  if type(profile) == "string" and current and profile ~= current then
    return profile, TSM.HasProfile(profile)
  end
end

-- After the reload: one line saying what was done, naming anything skipped (a login line, or the setup's line when
-- the tour's reload did the Apply). Taken once: the report is cleared. nil when there's nothing to say.
---@return string|nil
function M.TakeReportLine()
  local report = M.db.global.report
  if type(report) ~= "table" then
    return nil
  end

  M.db.global.report = nil
  local line
  if report.what == "refused" then
    -- (a write the reload was asked for first that didn't go through, M.WriteInReload: why, as one sentence)
    local why = tostring(report.why):gsub("%.$", "")
    if report.did == "restored" then
      return ('Couldn\'t restore "%s": %s.'):format(tostring(report.label), why)
    elseif report.did == "updated" then
      return ("Couldn't update TSM with your levers: %s."):format(why)
    end

    return ("Couldn't apply %s: %s."):format(tostring(report.label), why)
  elseif report.what == "restored" then
    line = ('Restored "%s".'):format(tostring(report.label))
  elseif report.what == "updated" then
    line = "Your levers are now applied in TSM."
  elseif report.copied then
    line = ('Copied your TSM profile "%s" to "%s" and added %s to it.'):format(
      tostring(report.copied),
      tostring(report.profile),
      tostring(report.label)
    )
  elseif report.mode == M.MODE_ADD then
    line = ('Added %s to your TSM profile "%s".'):format(tostring(report.label), tostring(report.profile))
  else
    line = ("Applied %s."):format(tostring(report.label))
  end

  -- (ours made beside a group of the player's with the same name: said, so the (RT) one isn't a surprise)
  if type(report.renamed) == "table" and #report.renamed > 0 then
    local names = {}
    for _, path in ipairs(report.renamed) do
      names[#names + 1] = Core.FileSystem.Name(tostring(path))
    end

    line = line .. (" Beside your own groups of the same name: %s."):format(table.concat(names, ", "))
  end

  -- (RoboTools' old custom sources that nothing reads went; a same-named one of the player's stayed theirs)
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
    local parts = {}
    for _, skipped in ipairs(report.skipped) do
      local name, why = skipped[1], skipped[2]
      parts[#parts + 1] = ("%s (%s)"):format(tostring(name), tostring(why))
    end

    line = line .. " Skipped: " .. table.concat(parts, ", ") .. "."
  end

  return line
end
