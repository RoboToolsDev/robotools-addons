-- The Suite, part of Suite.lua: the one sync between TSM and RoboTools. It works like a file system: TSM's groups
-- are the disk, RoboTools' windows are views of them, and TSM wins.
--
-- - An edit made in TSM is saved. A check point (login, the bags opening, the settings window opening, and the
--   watcher while any RoboTools window is open) reads what TSM changed since the last snapshot (Core.Sync.Diff: its
--   groups, and which items each one holds), lets a renamed group keep its attributes, saves the new snapshot and
--   redraws the views. Nothing is asked.
-- - Only RoboTools' own edits wait (a move, new group, rename, delete or Do Not Sell made in a RoboTools window). While
--   one does, or one of RoboTools' groups needs repairing (missing, or a blank one holding items), the RT Group
--   Picker's footer (RT Bags' bottom row with the Picker shut) shows "Changes wait for Sync.", a count per
--   kind, and two buttons:
--   - Sync: the reload is asked for inside the click, then (UI.Reload's prepare) the repair is queued with the waiting
--     edits; they're written in that reload (each batch backs up first). The only reload the Suite causes and the only
--     TSM write. A waiting edit whose group TSM renamed or deleted since is skipped and named in chat.
--   - Cancel: the waiting edits are thrown away. No reload, TSM untouched.
--   - No answer (a /reload, log out or quit): the same as Cancel (the RT Group Picker's exit hook).
--   - /rts sync: the same Sync from chat.
--   While the setup is pending, no repair is offered: the tour's first step builds the shape. RoboTools' own edits
--   still wait.
-- RT Setup's Apply and restore write through the same Sync mark (Core.Sync.MarkSyncing), so their reload reads as ours.
--
-- The RT Group Picker's exit hook is what writes the waiting changes into TSM; it offers itself through the core
-- (Core.Sync.SetExitWriter), and /rts sync asks the core whether it is on. The Suite never reaches into a module.

local _, ns = ...
local Core = ns.Core
local UI = Core.UI
local TSM = Core.TSM
local S = ns.Suite

local TITLE = "Changes wait for Sync." -- (kitchen T62, N44)

-- Whether RoboTools' groups are in TSM on this profile (Equipment is there): only then does a Sync reload number what
-- it made or moved
local function IsManaged()
  return Core.DNSGroup.PathOf("equipment") ~= nil
end

-- What the shape needs repairing on this profile: { add = RoboTools' groups missing, strays = items in a blank
-- one }. Offered on every profile, not only where Equipment is there: RT Bags draws a box for each of the shape's
-- groups, so one TSM hasn't got (a profile set up on 2.0, a fresh one, Equipment deleted in TSM) is out of sync,
-- and without the offer it would show gray boxes and no Sync. Except while the setup is pending: the tour's
-- first step writes the shape the way the player picks it there, so nothing is counted, queued or written until that
-- step is done or the tour is turned down or skipped.
-- This is the one count behind the footer's line, Sync's write and /rts sync, so all three wait together.
local function Repair()
  if S.SetupPending() then
    return { add = 0, strays = 0 }
  end
  local DNSGroup = Core.DNSGroup
  return { add = #DNSGroup.Missing(), strays = #DNSGroup.Strays() }
end

-- What Sync writes, counted by kind, one entry per kind: groups (made, renamed, moved or deleted here, and the
-- shape's missing groups), items (moved here, and the ones taken out of a blank group) and Do Not Sell set or
-- cleared here. Kinds with nothing are left out. Returns { { kind, count }, ... }.
local function SyncCounts()
  local repair = Repair()
  local newGroups, groupMoves, items = TSM.WaitingNewGroupCount(), TSM.WaitingGroupMoveCount(), TSM.WaitingItemCount()
  local dns = math.max(0, TSM.WaitingCount() - newGroups - groupMoves - items)
  local counts = {}
  local groups = newGroups + groupMoves + repair.add
  if groups > 0 then
    counts[#counts + 1] = { kind = "group", count = groups }
  end

  if items + repair.strays > 0 then
    counts[#counts + 1] = { kind = "item", count = items + repair.strays }
  end

  if dns > 0 then
    counts[#counts + 1] = { kind = "Do Not Sell", count = dns }
  end

  return counts
end

-- How many of RoboTools' edits wait for Sync (a reload of the settings page's, like Reset's, cancels them)
---@return integer
function S.WaitingChanges()
  return TSM.WaitingCount()
end

-- What the footer says: { title, lines = one per kind ("2 group changes") }; nil while nothing waits and nothing
-- needs repairing. Core.Sync asks it once per redraw and hands it to every footer.
---@return table|nil
local function SyncFooter()
  local lines = {}
  for _, entry in ipairs(SyncCounts()) do
    lines[#lines + 1] = ("%d %s %s"):format(entry.count, entry.kind, entry.count == 1 and "change" or "changes")
  end

  if #lines == 0 then
    return nil
  end

  return { title = TITLE, lines = lines }
end

-- The same as text: the title, then the lines (the tests read it)
---@return string|nil
function S.SyncLine()
  local said = SyncFooter()
  return said and (said.title .. "\n" .. table.concat(said.lines, "\n")) or nil
end

-- Sync: the reload is asked for FIRST, inside the click, and the repair is queued right after (UI.Reload's prepare):
-- the game reloads once this click's code is done, so everything is written in that reload. Queueing first redrew the
-- Group Picker, and the game blocks a reload asked for after a frame was shown or hidden in the same click.
local function DoSync()
  Core.Sync.SetReloading(true) -- (a reload that keeps what's waiting)
  UI.Reload(nil, function()
    Core.ProfileMatch.Run() -- (what waits is written under the name TSM has the profile under now)
    local repair = Repair()
    if repair.add > 0 or repair.strays > 0 then
      -- (the shape's missing groups, their numbers, the kept items moved in and the strays taken out, in one go)
      local _, why = Core.DNSGroup.Build()
      if why then
        S:Print(("Couldn't queue every change: %s"):format(why))
      end
    end

    Core.Sync.MarkSyncing(TSM.ProfileName())
  end)
end

-- Cancel: RoboTools' waiting edits go, TSM is untouched and nothing reloads; the views show TSM again. It is also the
-- player's answer to a Do Not Sell edit the upgrade from an earlier version queued: that one isn't queued again.
local function DoCancel()
  Core.ProfileMatch.Run() -- (a profile renamed a moment ago: its items are under the new name)
  Core.FileSystem.AnswerDNSUpgrade()
  TSM.CancelWaiting()
  Core.FileSystem.Refresh()
end

Core.Sync.Offer({ sync = DoSync, cancel = DoCancel, footer = SyncFooter })

-- /rts sync: the footer's Sync from chat, for a player who can't see the footer. Reads TSM first (a check point),
-- then the same Sync: backup, write, reload. Nothing to write: says so, no reload.
local function SyncCommand()
  if not Core.Sync.HasExitWriter() then -- (the RT Group Picker's exit hook writes what waits)
    S:Print(
      "Sync needs RT Bags on (the RT Group Picker is part of it). Turn it on under Modules on the RoboTools " .. "page."
    )
    return
  end

  Core.Sync.Check("command")
  if not Core.Sync.FooterState() then -- (what that check point's redraw worked out)
    if S.SetupPending() and (#Core.DNSGroup.Missing() > 0 or #Core.DNSGroup.Strays() > 0) then
      S:Print("Your setup isn't finished: the tour adds RoboTools' groups to TSM. Type /rts setup.")
      return
    end

    S:Print("RoboTools and TSM are in sync. Nothing to write.")
    return
  end

  Core.Sync.Sync()
end

S.AddCommand("sync", S, "sync changes with TSM, then reload", SyncCommand)

-- What the last check point read from TSM ({} when it read nothing). Nothing in the addon shows it: the tests read
-- it to see what a check found.
S.lastSyncChanges = {}
local checkedProfile -- (the TSM profile the last check point read)

-- A check point: reads what changed in TSM since the last snapshot. A renamed group keeps its attributes and the
-- operations RoboTools kept for it, the new snapshot is saved, the views redraw (after any change: an item put in,
-- moved or taken out of a group in TSM is one, so it shows in its new section with its new Suggest), and the footers
-- look again (a repair may be due, or done). Nothing is asked. After one of our own reloads (Sync, RT Setup's Apply
-- or restore) TSM's groups are what we wrote: the new snapshot, nothing to read. Either way, what RoboTools keeps for
-- a group that is gone from TSM, or that got operations there, is dropped (TSM.PruneKept), and one of RoboTools'
-- default groups these settings hold no job for gets it back (Core.DNSGroup.TakeBack: nothing written into TSM).
-- The jobs of a group gone from TSM go too (Core.FileSystem.PruneJobs). TSM switched to another profile since the
-- last check point (a live switch: TSM's own, or RT Setup's): the views redraw, its groups and jobs are another set.
-- Before all of that, a TSM profile the player renamed or duplicated gets what RoboTools saves for it
-- (Core.ProfileMatch): everything below reads by the profile's name.
---@param reason string where it was called from ("login", "bags")
function S.CheckSync(reason)
  Core.ProfileMatch.Run()
  local profile = TSM.ProfileName()
  if profile == "" or not TSM.RawGroupPaths(profile) then
    return
  end

  local switched = checkedProfile ~= nil and checkedProfile ~= profile
  checkedProfile = profile
  Core.FileSystem.ClearInferred() -- (what TSM lists for a group is read again: Do Not Sell comes from it)
  Core.FileSystem.UpgradeJobs(true) -- (an earlier build's jobs go to their profiles, a held share once TSM can read it)
  if Core.Sync.TakeSyncing(profile) or not Core.Sync.Snapshot(profile) then
    Core.Sync.Save(profile)
    TSM.PruneKept(profile)
    Core.FileSystem.PruneJobs(profile)
    S.lastSyncChanges = {}
    -- (RoboTools' groups these settings hold no job for get theirs back, so they never read as missing)
    if Core.DNSGroup.TakeBack() > 0 or switched then
      Core.FileSystem.Refresh()
    end

    Core.Sync.FooterChanged()
    return
  end

  local changes = Core.Sync.Diff(profile)
  for _, change in ipairs(changes) do
    if change.what == "renamed" or change.what == "renumbered" then
      Core.FileSystem.CarryAttrs(change.from, change.to)
      TSM.CarryKept(change.from, change.to, profile)
    end
  end

  local taken = Core.DNSGroup.TakeBack() -- (after the renames are carried: a renamed group keeps its own job)
  TSM.PruneKept(profile)
  Core.FileSystem.PruneJobs(profile)
  Core.Sync.Save(profile)
  S.lastSyncChanges = changes
  if #changes > 0 or taken > 0 or switched then
    Core.FileSystem.Refresh()
  end

  Core.Sync.FooterChanged()
end

Core.Sync.OnCheck(S.CheckSync)

-- The first thing at login once the Suite's settings are there, before a module's settings load and read by the TSM
-- profile's name: the profiles renamed or duplicated since the last check point
function S:OnSettingsLoaded()
  Core.ProfileMatch.Run()
end

-- (the settings window opening is a check point too: a change made in TSM's settings shows up here)
Core.Options.OnWindowOpened(function() Core.Sync.Check("settings") end)

-- Live views: while any RoboTools window is open (RT Bags, the Group Picker, the settings window), the Suite
-- reads TSM's fingerprint once a second (Core.Sync.Fingerprint); a change is a check point at once. RoboTools' own
-- edits don't trip it: they wait for Sync, and the fingerprint reads an item moved here as where TSM last had it.
local WATCH_EVERY = 1
local watch = { elapsed = 0 }

-- (the groups sidebar needs no look of its own: it only shows docked on the open bags)
local function AnyWindowOpen()
  local bags = UI.DockWindow("bags")
  if bags and bags:IsShown() then
    return true
  end

  local settings = UI.settingsWindow
  return settings ~= nil and settings.IsShown ~= nil and settings:IsShown() == true
end

local watcher = CreateFrame("Frame")
watcher:SetScript(
  "OnUpdate",
  Core.Guard(S, "watching TSM for changes while a RoboTools window is open", function(_, elapsed)
    watch.elapsed = watch.elapsed + (elapsed or 0)
    if watch.elapsed < WATCH_EVERY then
      return
    end

    watch.elapsed = 0
    if not AnyWindowOpen() then
      watch.last = nil
      return
    end

    -- (the profile's name too: two profiles with the same groups and items read alike, but their jobs differ)
    local fingerprint = Core.Sync.Fingerprint()
    local now = fingerprint and (TSM.ProfileName() .. "|" .. fingerprint)
    if watch.last and now and now ~= watch.last then
      Core.Sync.Check("tsm")
    end

    watch.last = now
  end)
)
S.syncWatcher = watcher -- (tests tick it)

-- A reload that keeps the waiting edits (Sync) writes them to TSM: it numbers what it made or moved in the same reload
-- (a group made here goes last; the player's own groups are never renamed), and the next login takes TSM's
-- groups as the new snapshot
UI.OnReload(function()
  if not Core.Sync.IsReloading() then
    return
  end

  if IsManaged() then
    local plan = Core.Order.Plan()
    if #plan.renames > 0 then
      Core.Order.Apply(plan)
    end
  end

  if TSM.WaitingCount() > 0 then
    Core.Sync.MarkSyncing(TSM.ProfileName())
  end
end)
