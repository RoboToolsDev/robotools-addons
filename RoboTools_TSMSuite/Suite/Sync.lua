--[[
  The one sync between TSM and RoboTools. TSM's groups are the truth, and our windows are views of them.
  An edit made in our windows waits for Sync, and RT Group Picker's exit hook writes it (Core.Sync.SetExitWriter).
  With the shared groups on, what waits is what they have and TSM hasn't (SharedGroups/Write.lua), whoever changed it.
]]

local _, ns = ...
local Core = ns.Core
local UI = Core.UI
local TSM = Core.TSM
local S = ns.Suite

local TITLE = "Changes wait for Sync."
local SHARED_TITLE = "You changed your groups." -- when TSM has it all already, so there's only something to cancel
local SETUP_TITLE = "Changes wait for your setup. Type /rts setup."
local LOSS_TITLE = "Changes wait for your answer." -- to the question about the groups that are gone from TSM
local WRITES_ITSELF, FIRST_SYNC = "A reload or logout syncs too.", "Only Sync writes these the first time."
-- On Cancel's hover while it's grayed out. The other account may have nothing to cancel either: it synced already
local CANCEL_THERE = "Nothing to cancel on this account. "
  .. "A new change from %s can be cancelled there, until that account syncs."
local NOTHING_TO_WRITE = "RoboTools and TSM are in sync. Nothing to write."
local BAGS_OPENED = "bags" -- the check point's name
local WATCH_EVERY = 1 -- seconds between two looks at TSM while one of our windows is open

--- What waits for Sync

--- Check whether our Equipment group is there, waiting or in TSM. Only then does a Sync number what it made or moved
local function HasEquipmentGroup()
  return Core.DNSGroup.GetRolePath("equipment") ~= nil
end

--[[
  Count what our groups need repaired on this profile: the ones that are missing, and items in a blank one. The footer,
  Sync and /rts sync all go by this count. It's for every profile, since RT Bags draws a box for each of our groups.
  While the setup is pending it's nothing: the tour's first step writes the groups the way the player picks there.
  Nothing either while the shared groups are on: a repair by itself would cross as the player's change.
]]
local function CountRepairs()
  if S.IsSetupPending() or Core.SharedGroups.GetRefusal() then
    return { add = 0, strays = 0 }
  end

  local DNSGroup = Core.DNSGroup
  return { add = #DNSGroup.GetMissingRoles(), strays = #DNSGroup.GetStrays() }
end

--- Add to the count of a kind of change
local function AddCount(counts, kind, count)
  if count == 0 then
    return
  end

  for _, entry in ipairs(counts) do
    if entry.kind == kind then
      entry.count = entry.count + count
      return
    end
  end

  counts[#counts + 1] = { kind = kind, count = count }
end

--- Count what the shared groups have and TSM hasn't, or nil while they aren't what shows
local function CountSharedSync()
  local waiting = Core.SharedGroups.GetWaiting()
  if not waiting then
    return nil
  end

  local counts = {}
  AddCount(counts, "group", waiting.groups)
  AddCount(counts, "item", waiting.items)
  AddCount(counts, "operation", waiting.operations)
  return counts
end

--- Count what Sync would write, with an entry for each kind that has something
local function CountSync()
  local repair = CountRepairs()
  local newGroups, groupMoves, items =
    TSM.CountWaitingNewGroups(), TSM.CountWaitingGroupMoves(), TSM.CountWaitingItems()
  local dns = math.max(0, TSM.CountWaiting() - newGroups - groupMoves - items)

  local counts = {}
  AddCount(counts, "group", newGroups + groupMoves + repair.add)
  AddCount(counts, "item", items + repair.strays)
  AddCount(counts, "Do Not Sell", dns)
  return counts
end

--- Count our own edits that wait for Sync
---@return integer
function S.CountWaitingChanges()
  return TSM.CountWaiting()
end

--- Write a line for each kind of change
local function WriteCountLines(counts)
  local lines = {}
  for _, entry in ipairs(counts) do
    lines[#lines + 1] = ("%d %s %s"):format(entry.count, entry.kind, entry.count == 1 and "change" or "changes")
  end

  return lines
end

--- Say on which account to cancel what another one changed
local function GetWhyNoCancel()
  local others = {}
  for _, account in ipairs(Core.AccountSync.GetAccounts()) do
    if not account.isThis then
      others[#others + 1] = account
    end
  end

  if #others > 1 then
    return CANCEL_THERE:format("another account")
  end

  local character = others[1] and others[1].character
  return CANCEL_THERE:format(character and character .. "'s account" or "your other account")
end

--- Get what the footer says for the shared groups, or nil when TSM has it all and there's nothing to cancel
local function GetSharedFooter(counts)
  if #counts == 0 then
    local groupCount, itemCount = Core.SharedGroups.CountEdits()
    AddCount(counts, "group", groupCount)
    AddCount(counts, "item", itemCount)
    return #counts > 0 and { title = SHARED_TITLE, lines = WriteCountLines(counts), canSync = false } or nil
  end

  local lines, canSync, isAutomatic = WriteCountLines(counts), Core.SharedGroups.CanWrite()
  if canSync then
    lines[#lines + 1] = isAutomatic and WRITES_ITSELF or FIRST_SYNC
    local whyNoCancel = Core.AccountSync.IsLinked() and GetWhyNoCancel or nil
    return { title = TITLE, lines = lines, canSync = true, whyNoCancel = whyNoCancel }
  end

  return { title = S.IsSetupPending() and SETUP_TITLE or LOSS_TITLE, lines = lines, canSync = false }
end

--- Get what the footer says, or nil when nothing waits and there's nothing to cancel
---@return table|nil
local function GetSyncFooter()
  local sharedCounts = CountSharedSync()
  if sharedCounts and TSM.CountWaiting() == 0 then
    return GetSharedFooter(sharedCounts)
  end

  -- Changes made on another TSM profile can still wait beside the shared ones
  local counts = CountSync()
  for _, entry in ipairs(sharedCounts or {}) do
    AddCount(counts, entry.kind, entry.count)
  end

  local lines = WriteCountLines(counts)
  return #lines > 0 and { title = TITLE, lines = lines, canSync = true } or nil
end

--- Get the footer as one text, for the tests
---@return string|nil
function S.GetSyncLine()
  local footer = GetSyncFooter()
  if not footer then
    return nil
  end
  return footer.title .. "\n" .. table.concat(footer.lines, "\n")
end

--- Sync and Cancel

--- Queue what our groups need: the missing ones, their numbers, the kept items put in and the strays taken out
local function AddRepairs()
  local repair = CountRepairs()
  if repair.add == 0 and repair.strays == 0 then
    return
  end

  local _, reason = Core.DNSGroup.Build()
  if reason then
    S:Print(("Couldn't queue every change: %s"):format(reason))
  end
end

--[[
  Ask for the reload first, then queue the repair in the same click. Queueing redraws RT Group Picker, and the game
  blocks a reload asked for after a frame was shown or hidden. It reloads once the click's code is done, so everything
  is written in that reload.
]]
local function ReloadAndSync()
  Core.Sync.SetReloading(true) -- a reload that keeps what's waiting
  UI.Reload(nil, function()
    -- What waits is written under the name TSM has for the profile now
    Core.ProfileMatch.Run()
    AddRepairs()
    Core.Sync.MarkSyncing(TSM.GetProfileName())
  end)
end

--- Drop the waiting edits, and take back the ones in the shared groups. TSM stays as it is and nothing reloads
local function CancelWaitingEdits()
  -- First, or after a rename in TSM the edits still name the old profile, and no item goes back
  Core.ProfileMatch.Run()

  if TSM.CountWaiting() > 0 or not Core.SharedGroups.GetView() then
    -- Cancel also answers the Do Not Sell edits the upgrade queued, so those aren't queued again
    Core.FileSystem.AnswerDNSUpgrade()
    TSM.CancelWaiting()
  end

  Core.SharedGroups.CancelEdits()
  Core.FileSystem.Refresh()
end

Core.Sync.SetOffer({ sync = ReloadAndSync, cancel = CancelWaitingEdits, footer = GetSyncFooter })

-- With nobody linked any more, the grayed out Cancel goes
Core.AccountSync.Meeting.OnListLearned(Core.Sync.TellFooterChanged)
Core.AccountSync.OnEnded(Core.Sync.TellFooterChanged)

--- Run Sync from chat, for a player who can't see the footer
local function RunSyncCommand()
  -- RT Group Picker writes what waits, and it's part of RT Bags. The shared groups are written without it
  if not Core.SharedGroups.GetView() and not Core.Sync.HasExitWriter() then
    S:Print(
      "Sync needs RT Bags on (the RT Group Picker is part of it). Turn it on under Modules on the RoboTools page."
    )
    return
  end

  -- This reads TSM first, and works out the footer again
  Core.Sync.Check("command")
  if Core.SharedGroups.HasLoss() then
    S.AskAboutLoss()
    return
  end

  local footerState = Core.Sync.GetFooterState()
  if footerState and footerState.canSync then
    Core.Sync.RunSync()
    return
  end

  if footerState then
    S:Print(footerState.title == SHARED_TITLE and NOTHING_TO_WRITE or footerState.title)
    return
  end

  if S.IsSetupPending() and (#Core.DNSGroup.GetMissingRoles() > 0 or #Core.DNSGroup.GetStrays() > 0) then
    S:Print("Your setup isn't finished: the tour adds RoboTools' groups to TSM. Type /rts setup.")
    return
  end

  S:Print(NOTHING_TO_WRITE)
end

S.AddCommand("sync", S, "sync changes with TSM, then reload", RunSyncCommand)

--- Check points

-- What the last check point read from TSM, for the tests and the dev session log. Each one makes a new table
S.lastSyncChanges = {}

local checkedProfile -- the TSM profile the last check point read

--- Take TSM's groups as they are for the new snapshot, with nothing to compare them with
local function SaveNewSnapshot(profile, hasSwitched)
  Core.Sync.Save(profile)
  TSM.PruneKeptOperations(profile)
  Core.FileSystem.PruneJobs(profile)
  S.lastSyncChanges = {}

  -- Our groups that have no job in these settings get it back, so they never read as missing
  if Core.DNSGroup.TakeBack() > 0 or hasSwitched then
    Core.FileSystem.Refresh()
  end

  Core.Sync.TellFooterChanged()
end

--- Move what RoboTools keeps for a group along with a rename made in TSM
local function CarryRenames(changes, profile)
  -- They're listed parents first. The inner groups go first here, while what's kept is still under their old path
  for index = #changes, 1, -1 do
    local change = changes[index]
    if change.what == "renamed" or change.what == "renumbered" then
      Core.FileSystem.CarryAttrs(change.from, change.to)
      TSM.CarryKeptOperations(change.from, change.to, profile)
    end
  end
end

--- Compare TSM's groups with the last snapshot and follow what changed
local function FollowChanges(profile, hasSwitched)
  local changes = Core.Sync.ListDifferences(profile)
  CarryRenames(changes, profile)

  -- After the renames, so a renamed group keeps its own job
  local takenCount = Core.DNSGroup.TakeBack()
  TSM.PruneKeptOperations(profile)
  Core.FileSystem.PruneJobs(profile)
  Core.Sync.Save(profile)
  S.lastSyncChanges = changes
  if #changes > 0 or takenCount > 0 or hasSwitched then
    Core.FileSystem.Refresh()
  end

  Core.Sync.TellFooterChanged()
end

--[[
  Read what changed in TSM since the last snapshot, keep what RoboTools saves in step with it, and redraw our windows.
  Nothing is written into TSM, and nothing asked but where groups went that are gone from it, though not at a login.
  reason: which check point this is
]]
---@param reason string
function S.CheckSync(reason)
  -- First, since everything below reads by the profile's name
  Core.ProfileMatch.Run()

  local profile = TSM.GetProfileName()
  if profile == "" or not TSM.GetRawGroupPaths(profile) then
    return
  end

  local hasSwitched = checkedProfile ~= nil and checkedProfile ~= profile
  checkedProfile = profile
  -- TSM drops waiting items on a switch, so there was one, seen here or not
  hasSwitched = TSM.PutBackDropped() or hasSwitched

  -- What the player changed in TSM is a change of the shared groups, and crosses
  Core.SharedGroups.FollowTSM()
  if reason == BAGS_OPENED and Core.SharedGroups.HasLoss() then
    S.AskAboutLoss()
  end

  -- Do Not Sell comes from what TSM lists for a group, so that's read again
  Core.FileSystem.ClearInferred()
  -- An older build's jobs go to their profiles, and a share that was held back once TSM can read it
  Core.FileSystem.UpgradeJobs(true)

  -- After our own reload TSM's groups are what we wrote, and with no snapshot there's nothing to compare. So save one
  if Core.Sync.TakeSyncing(profile) or not Core.Sync.GetSnapshot(profile) then
    SaveNewSnapshot(profile, hasSwitched)
  else
    FollowChanges(profile, hasSwitched)
  end
end

Core.Sync.OnCheck(S.CheckSync)

--- Follow a renamed or copied TSM profile at login, before any module's settings load
function S:OnSettingsLoaded()
  Core.ProfileMatch.Run()
end

-- Our settings opening is a check point too
Core.Options.OnWindowOpened(function() Core.Sync.Check("settings") end)

--- The watcher: while one of our windows is open, it looks at TSM's groups. Our own waiting edits don't count

local watchState = { elapsed = 0 }

--- Check whether the bags or the settings are open. The groups sidebar only shows docked on the bags
local function IsAnyWindowOpen()
  local bags = UI.GetDockWindow("bags")
  if bags and bags:IsShown() then
    return true
  end

  local settings = UI.settingsWindow
  return settings ~= nil and settings.IsShown ~= nil and settings:IsShown() == true
end

--- Once a second while a window is open, check again when TSM's groups changed since the last look
local function OnWatcherUpdate(_, elapsed)
  watchState.elapsed = watchState.elapsed + (elapsed or 0)
  if watchState.elapsed < WATCH_EVERY then
    return
  end

  watchState.elapsed = 0
  if not IsAnyWindowOpen() then
    watchState.lastGroupsSeen = nil
    return
  end

  -- With the profile's name, since two profiles can have the same groups and items but not the same jobs
  local fingerprint = Core.Sync.CalculateFingerprint()
  local groupsSeen = fingerprint and (TSM.GetProfileName() .. "|" .. fingerprint)
  if watchState.lastGroupsSeen and groupsSeen and groupsSeen ~= watchState.lastGroupsSeen then
    Core.Sync.Check("tsm")
  end

  watchState.lastGroupsSeen = groupsSeen
end

local watchFrame = CreateFrame("Frame")
watchFrame:SetScript(
  "OnUpdate",
  Core.Guard(S, "watching TSM for changes while a RoboTools window is open", OnWatcherUpdate)
)
S.syncWatcher = watchFrame -- for the tests

--[[
  Sync's reload also numbers what it made or moved. The player's own groups are never renamed, and the shared ones only
  by the player: a number is a change there.
]]
UI.OnReload(function()
  if not Core.Sync.IsReloading() then
    return
  end

  if HasEquipmentGroup() and not Core.SharedGroups.GetRefusal() then
    local plan = Core.Order.PlanOrder()
    if #plan.renames > 0 then
      Core.Order.Apply(plan)
    end
  end

  -- The next login takes TSM's groups as the new snapshot
  if TSM.CountWaiting() > 0 then
    Core.Sync.MarkSyncing(TSM.GetProfileName())
  end
end)
