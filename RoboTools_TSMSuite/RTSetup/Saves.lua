-- RT Setup: saves, applying and restoring, the account's TSM profile (RTSetup.lua is the module; this is part of it).

local _, ns = ...
local Core, M = ns.Core, ns.RTSetup
local TSM = Core.TSM
local TSMDB = TSM.DB
local MergedGroup, PreparePreferredProfile = M.setupParts.MergedGroup, M.setupParts.PreparePreferredProfile

-- ============================================================================
-- Saves: your own setup, kept in the Suite's saved settings
-- ============================================================================

-- Now, in UTC, to the second: "2026-12-01 18:13:45 UTC" (a backup's name and every snapshot's date)
function M.Stamp()
  return date and (date("!%Y-%m-%d %H:%M:%S") .. " UTC") or "?"
end

-- A snapshot of your current TSM setup: the same parts and settings the Preferred settings have
function M.Capture()
  local db = TSMDB() or {}
  local snapshot = { format = M.FORMAT, date = M.Stamp(), tsmVersion = M.TSMVersion(),
    tsmDBVersion = M.DBVersion(), fields = { settings = {} } }
  for _, field in ipairs(M.FIELDS) do
    local key = M.Key(field)
    if key and db[key] ~= nil then snapshot.fields[field] = Core.Copy(db[key]) end
  end
  for setting in pairs(M.SETTING_NAMES) do
    local key = M.Key(setting)
    if key and db[key] ~= nil then
      local value = db[key]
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

-- Saves the current TSM setup, named for when it was made (UTC, to the second; Rename changes it).
-- auto = made before an Apply / Restore (those go first when there are too many).
-- kind = "moves": the backup before the first group move of a batch (Core/TSM/Moves.lua). It's named for that,
-- and the older one of its kind goes (one is kept).
function M.Save(auto, kind)
  local save = M.Capture()
  save.label = kind == M.MOVES_KIND and M.MOVES_LABEL or save.date
  save.auto = auto and true or nil
  save.kind = kind
  save.profile = M.Profile()
  local saves = M.db.global.saves
  for index = #saves, 1, -1 do
    if kind and saves[index].kind == kind then table.remove(saves, index) end
  end
  table.insert(saves, 1, save)
  Trim(saves)
  return save
end

-- Group moves back up the setup first, through the core's one offer (RT Group Picker asks the core, the core asks this)
TSM.SetBackupMaker(function() return M.Save(true, M.MOVES_KIND) end)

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

-- ============================================================================
-- Writing into TSM
-- ============================================================================

-- Notes in the report that something wasn't written, and why (said in chat after the reload). Saved as
-- { name, why }.
local function Skip(report, name, why)
  report.skipped[#report.skipped + 1] = { name, why }
end

-- Writes one value at TSM's key when it fits what's there now (same kind of value). report.skipped gets why not.
local function Put(db, key, value, name, report)
  local current = db[key]
  if current == nil then
    Skip(report, name, "this TSM doesn't have it")
    return false
  end
  if type(current) ~= type(value) then
    Skip(report, name, "this TSM keeps it differently")
    return false
  end
  db[key] = type(value) == "table" and Core.Copy(value) or value
  return true
end

-- Copies a snapshot in. merge = true (Preferred / imported): adds and replaces entries, never removes yours.
-- merge = false (restoring a save): every part becomes exactly what was saved.
-- profile = the TSM profile its per-profile parts go into (the active one when left out).
local function Write(snapshot, merge, report, profile)
  local db = TSMDB()
  local theirs = snapshot.fields
  for _, field in ipairs(M.FIELDS) do
    local value, name = theirs[field], M.FIELD_NAMES[field]
    local key, why = M.Key(field, profile)
    if value == nil then
      -- not in this snapshot: nothing to do
    elseif not key then
      Skip(report, name, why)
    elseif field == "groups" or field == "items" then
      -- (the groups and their items are the core's to write: Core/TSM/Groups.lua)
      local part = field == "items" and "groupItems" or "groups"
      if merge and field == "groups" and type(db[key]) == "table" then
        local myGroups, shippedOperations, merged = db[key], theirs.operations or {}, {}
        for path, group in pairs(value) do merged[path] = MergedGroup(group, myGroups[path], shippedOperations) end
        value = merged
      end
      local written, whyNot = TSM.WriteGroupData(profile, part, value, merge)
      if not written then Skip(report, name, whyNot) end
    elseif not merge or field == "gatheringSources" then
      Put(db, key, value, name, report)
    elseif type(db[key]) ~= "table" then
      Skip(report, name, "this TSM keeps it differently")
    elseif field == "operations" then
      local myOperations = db[key]
      for module, operations in pairs(value) do
        if type(myOperations[module]) ~= "table" then
          Skip(report, module .. " operations", "this TSM doesn't have that module")
        else
          for operationName, operation in pairs(operations) do
            myOperations[module][operationName] = Core.Copy(operation)
          end
        end
      end
    else
      local mine = db[key]
      for entryKey, entry in pairs(value) do
        mine[entryKey] = type(entry) == "table" and Core.Copy(entry) or entry
      end
    end
  end
  -- Only the allow-listed settings are ever written, whatever a snapshot (or an import string) holds
  for setting, value in pairs(theirs.settings or {}) do
    local key = M.SETTING_NAMES[setting] and M.Key(setting)
    if key then Put(db, key, value, M.SettingName(setting), report) end
  end
end

-- Group moves still waiting for a reload (RT Group Picker's) would be written around what Apply and Restore write,
-- and the backup would copy moves nobody confirmed: they're cancelled first. The popup says so before anything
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
--   * The Preferred settings (no snapshot given) go into their own TSM profile (M.PREFERRED_PROFILE, made the
--     first time), so the profile the player is on isn't touched; applying them again only tops that profile up.
--   * An imported setup (snapshot = M.imported) goes into the active profile.
-- Either way every character on the account is then moved to that profile, once. Custom sources and TSM's
-- settings are account-wide, whatever the profile.
function M.Apply(snapshot)
  local isPreferred = snapshot == nil
  local profile = M.TargetProfile(snapshot)
  snapshot = M.UpgradeSnapshot(snapshot or ns.RTSetupData)
  if not snapshot then return false, "That setup can't be read by this version." end
  local ok, why = M.Check()
  if not ok then return false, why end
  local label = isPreferred and M.PREFERRED or ("\"" .. tostring(snapshot.label or "?") .. "\"")
  CancelWaitingMoves()
  M.Save(true)
  if isPreferred then
    local prepared, whyNot = PreparePreferredProfile()
    if not prepared then return false, whyNot end
  end
  local report = { what = "applied", label = label, skipped = {} }
  Write(snapshot, true, report, profile)
  if isPreferred then
    -- (the shape, 1:1 with RT Bags' boxes, goes into the Preferred profile in the same reload: ADR 0022)
    local shaped, whyNot = Core.DNSGroup.BuildInto(profile or M.Profile())
    if not shaped then Skip(report, "RoboTools' groups", whyNot) end
    M.db.global.applied = { date = snapshot.date, at = time and time() or 0 }
  end
  M.SetAccountProfile(profile or M.Profile()) -- every character on the account moves to this profile, once
  M.db.global.report = report
  return true
end

-- Puts a save back exactly, after saving the current setup. Returns true, or false + why. The caller reloads.
function M.Restore(index)
  local save = M.db.global.saves[index]
  local snapshot = save and M.UpgradeSnapshot(save)
  if not snapshot then return false, "That save can't be read by this version." end
  local ok, why = M.Check()
  if not ok then return false, why end
  local label = save.label
  CancelWaitingMoves()
  M.Save(true)
  local report = { what = "restored", label = label, skipped = {} }
  Write(snapshot, false, report)
  M.db.global.report = report
  return true
end

-- After the reload: one line saying what was done, naming anything skipped
function M.SayReport()
  local report = M.db.global.report
  if type(report) ~= "table" then return end
  M.db.global.report = nil
  local line = (report.what == "restored" and "Restored \"%s\"." or "Applied %s."):format(tostring(report.label))
  if type(report.skipped) == "table" and #report.skipped > 0 then
    local parts = {}
    for _, skipped in ipairs(report.skipped) do
      local name, why = skipped[1], skipped[2]
      parts[#parts + 1] = ("%s (%s)"):format(tostring(name), tostring(why))
    end
    line = line .. " Skipped: " .. table.concat(parts, ", ") .. "."
  end
  M:Print(line)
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

-- A setup applied before the account profile existed: take the profile of the newest automatic backup (made
-- by that Apply, in the profile it went into) when TSM still has it. Only when it was never set at all.
function M.AdoptAccountProfile()
  if M.db.global.accountProfile ~= nil or not M.db.global.applied then return end
  local tsmHasProfile = {}
  for _, name in ipairs(TSM.Profiles()) do tsmHasProfile[name] = true end
  for _, save in ipairs(M.db.global.saves) do -- (newest first)
    if save.auto and type(save.profile) == "string" then
      if tsmHasProfile[save.profile] then M.db.global.accountProfile = save.profile end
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
  local exists = false
  for _, name in ipairs(TSM.Profiles()) do
    if name == accountProfile then exists = true break end
  end
  if not exists then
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
  if not quiet then
    M:Print(("Switched TSM to profile \"%s\", same as your other characters."):format(accountProfile))
  end
  return "switched"
end

