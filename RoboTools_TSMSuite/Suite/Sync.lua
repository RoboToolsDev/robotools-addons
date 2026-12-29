--[[
  The one sync between TSM and RoboTools. TSM's groups are the truth, and our windows are views of them.
  An edit made in TSM just counts. A check point (login, the bags or the settings opening, the watcher below) reads it
  and redraws our windows.
  An edit made in one of our windows waits, and so does a repair of our groups. Sync writes them in one reload, after a
  backup. Cancel drops every edit, but a repair still waits. Closing the bags, any other reload, a logout or a quit
  drops the edits too, all but the Do Not Sell ones. An edit whose group TSM renamed or deleted since is skipped and
  named in chat.
  RT Group Picker's exit hook does the write (Core.Sync.SetExitWriter).
]]

local _, ns = ...
local Core = ns.Core
local UI = Core.UI
local TSM = Core.TSM
local S = ns.Suite

local TITLE = "Changes wait for Sync."

--- Check whether our groups are in TSM on this profile. Only then does a Sync number what it made or moved
local function IsManaged()
  return Core.DNSGroup.PathOf("equipment") ~= nil
end

--[[
  Count what our groups need repaired on this profile: the ones that are missing, and items in a blank one. The footer,
  Sync and /rts sync all go by this count. It's for every profile, since RT Bags draws a box for each of our groups.
  While the setup is pending it's nothing: the tour's first step writes the groups the way the player picks there.
]]
local function Repair()
  if S.SetupPending() then
    return { add = 0, strays = 0 }
  end
  local DNSGroup = Core.DNSGroup
  return { add = #DNSGroup.Missing(), strays = #DNSGroup.Strays() }
end

--- Count what Sync would write, with an entry for each kind that has something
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

--- Count our own edits that wait for Sync
---@return integer
function S.WaitingChanges()
  return TSM.WaitingCount()
end

--- Get what the footer says, or nil when nothing waits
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

--- Get the footer as one text, for the tests
---@return string|nil
function S.SyncLine()
  local said = SyncFooter()
  return said and (said.title .. "\n" .. table.concat(said.lines, "\n")) or nil
end

--[[
  Ask for the reload first, then queue the repair in the same click. Queueing redraws RT Group Picker, and the game
  blocks a reload asked for after a frame was shown or hidden. It reloads once the click's code is done, so everything
  is written in that reload.
]]
local function DoSync()
  Core.Sync.SetReloading(true) -- a reload that keeps what's waiting
  UI.Reload(nil, function()
    -- What waits is written under the name TSM has for the profile now
    Core.ProfileMatch.Run()

    local repair = Repair()
    if repair.add > 0 or repair.strays > 0 then
      -- In one go: the missing groups, their numbers, the kept items put in and the strays taken out
      local _, why = Core.DNSGroup.Build()
      if why then
        S:Print(("Couldn't queue every change: %s"):format(why))
      end
    end

    Core.Sync.MarkSyncing(TSM.ProfileName())
  end)
end

--- Drop the waiting edits. TSM stays as it is and nothing reloads
local function DoCancel()
  -- First, or after a rename in TSM the edits still name the old profile, and no item goes back
  Core.ProfileMatch.Run()

  -- Cancel also answers the Do Not Sell edits the upgrade queued, so those aren't queued again
  Core.FileSystem.AnswerDNSUpgrade()
  TSM.CancelWaiting()
  Core.FileSystem.Refresh()
end

Core.Sync.Offer({ sync = DoSync, cancel = DoCancel, footer = SyncFooter })

--- Run Sync from chat, for a player who can't see the footer
local function SyncCommand()
  -- RT Group Picker writes what waits, and it's part of RT Bags
  if not Core.Sync.HasExitWriter() then
    S:Print(
      "Sync needs RT Bags on (the RT Group Picker is part of it). Turn it on under Modules on the RoboTools " .. "page."
    )
    return
  end

  -- This reads TSM first, and works out the footer again
  Core.Sync.Check("command")
  if not Core.Sync.FooterState() then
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

-- What the last check point read from TSM, for the tests and the dev session log. Each one makes a new table
S.lastSyncChanges = {}

local checkedProfile -- the TSM profile the last check point read

--[[
  Read what changed in TSM since the last snapshot, keep what RoboTools saves in step with it, and redraw our windows.
  Nothing is asked, and nothing is written into TSM.
]]
---@param reason string where it was called from ("login", "bags")
function S.CheckSync(reason)
  -- First, since everything below reads by the profile's name
  Core.ProfileMatch.Run()

  local profile = TSM.ProfileName()
  if profile == "" or not TSM.RawGroupPaths(profile) then
    return
  end

  local switched = checkedProfile ~= nil and checkedProfile ~= profile
  checkedProfile = profile
  -- TSM only drops waiting items on a switch, so there was one, seen here or not
  switched = TSM.PutBackDropped() or switched

  -- Do Not Sell comes from what TSM lists for a group, so that's read again
  Core.FileSystem.ClearInferred()
  -- An older build's jobs go to their profiles, and a share that was held back once TSM can read it
  Core.FileSystem.UpgradeJobs(true)

  -- After our own reload TSM's groups are what we wrote, and with no snapshot there's nothing to compare. So save one
  if Core.Sync.TakeSyncing(profile) or not Core.Sync.Snapshot(profile) then
    Core.Sync.Save(profile)
    TSM.PruneKept(profile)
    Core.FileSystem.PruneJobs(profile)
    S.lastSyncChanges = {}
    -- Our groups that have no job in these settings get it back, so they never read as missing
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

  -- After the renames, so a renamed group keeps its own job
  local taken = Core.DNSGroup.TakeBack()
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

--- Follow a renamed or copied TSM profile at login, before any module's settings load
function S:OnSettingsLoaded()
  Core.ProfileMatch.Run()
end

-- Our settings opening is a check point too
Core.Options.OnWindowOpened(function() Core.Sync.Check("settings") end)

-- While one of our windows is open, this looks at TSM's groups once a second. Our own waiting edits don't count
local WATCH_EVERY = 1
local watch = { elapsed = 0 }

--- Check whether the bags or the settings are open. The groups sidebar only shows docked on the bags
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

    -- With the profile's name, since two profiles can have the same groups and items but not the same jobs
    local fingerprint = Core.Sync.Fingerprint()
    local now = fingerprint and (TSM.ProfileName() .. "|" .. fingerprint)
    if watch.last and now and now ~= watch.last then
      Core.Sync.Check("tsm")
    end

    watch.last = now
  end)
)
S.syncWatcher = watcher -- for the tests

-- Sync's reload also numbers what it made or moved. The player's own groups are never renamed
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

  -- The next login takes TSM's groups as the new snapshot
  if TSM.WaitingCount() > 0 then
    Core.Sync.MarkSyncing(TSM.ProfileName())
  end
end)
