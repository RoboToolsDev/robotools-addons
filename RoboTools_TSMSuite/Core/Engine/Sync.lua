--[[
  Keeps RoboTools and TSM in step. TSM's groups are the truth and RoboTools' windows show them. An edit made in TSM just
  counts: a snapshot of the groups is compared with TSM's now (Sync.ListDifferences), so a renamed group keeps its job
  and settings. Only RoboTools' own edits wait, for the player's Sync (written with a backup, one reload) or Cancel.
]]

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM
local Order = Core.Order
local GetProfileName = TSM.GetProfileName

local Sync = {}
Core.Sync = Sync

-- The kinds of thing two sources can disagree on
Sync.KINDS = { "groupNames", "membership", "itemFlags", "prices" }
Sync.TSM_SOURCE, Sync.ROBOTOOLS_SOURCE = "tsm", "robotools"

-- Keep the sums small enough to stay exact. Saved signatures depend on both, so never change them
local ITEM_NUMBER_LIMIT, SUM_LIMIT = 99991, 2147483647
local SYNCING_PREFIX, DECLINED_PREFIX = "syncing:", "declined:"
-- What the store keeps for one profile is under its name, behind one of these
local PROFILE_PREFIXES = { "", SYNCING_PREFIX, DECLINED_PREFIX }

-- Splits a path into its parent and its last level
local SEPARATOR = TSM.GROUP_SEPARATOR
local PARENT_AND_LAST = "^(.*)" .. SEPARATOR .. "([^" .. SEPARATOR .. "]*)$"

local getStore -- callback() -> the saved table, or nil
local sources = {} -- name -> { priority, kinds = { [kind] = true } }

--- Set where the snapshots are saved
---@param get fun(): table|nil
function Core.UseSyncStore(get)
  getStore = get
end

--[[
  Get what is saved, or nil until the Suite's settings load:
  [TSM profile] = its snapshot (Sync.Capture)
  ["syncing:" .. profile] = true while one of our own reloads is under way
  ["declined:" .. profile] = an older build's, cleared by Sync.Save
]]
local function GetStore()
  return getStore and getStore()
end

Sync.parts = { GetStore = GetStore } -- for ProfileData.CreateUndo, which can put the whole table back if a run broke

--- Sign up a source and the kinds it can decide, left out = all of them. The higher priority wins
---@param name string
---@param definition { priority: number, kinds: string[]|nil }
function Sync.RegisterSource(name, definition)
  local kinds = {}
  for _, kind in ipairs(definition.kinds or Sync.KINDS) do
    kinds[kind] = true
  end
  sources[name] = { priority = tonumber(definition.priority) or 0, kinds = kinds }
end

Sync.RegisterSource(Sync.TSM_SOURCE, { priority = 100 }) -- TSM is the truth for now
Sync.RegisterSource(Sync.ROBOTOOLS_SOURCE, { priority = 10 }) -- RoboTools' own saves

--- Get which of these sources decides this kind of thing: the highest priority, the first when they tie
---@param kind string one of Sync.KINDS
---@param sourceNames string[] the sources that changed it
---@return string|nil winner
function Sync.PickWinner(kind, sourceNames)
  local winner, bestPriority
  for _, name in ipairs(sourceNames) do
    local source = sources[name]
    if source and source.kinds[kind] and (bestPriority == nil or source.priority > bestPriority) then
      winner, bestPriority = name, source.priority
    end
  end

  return winner
end

--- The snapshot

--- Get a number for an item, to add up into a signature. Saved signatures depend on it, so it can never change
local function GetItemNumber(itemString)
  return tonumber(tostring(itemString):match("%d+")) or #tostring(itemString)
end

--[[
  Run callback(itemString, path) for every item in a group in TSM. A move that waits for Sync is already in TSM's table,
  so an item with one counts in the group it came from, or our own edits would read as TSM's. waitingIn = the profile
  whose waiting moves count, when it isn't this one.
]]
local function ForEachItemInTSM(profile, callback, waitingIn)
  local items = TSM.GetProfileTable("groupItems", profile)
  if type(items) ~= "table" then
    return false
  end

  local waitingMoves = TSM.GetWaitingMovesIn(waitingIn or GetProfileName(profile))
  for itemString, path in pairs(items) do
    local move = waitingMoves[itemString]
    if move then
      path = move.from
    end

    if path then
      callback(itemString, path)
    end
  end

  -- One that was taken out of its group here isn't in TSM's table anymore
  for itemString, move in pairs(waitingMoves) do
    if move.from and items[itemString] == nil then
      callback(itemString, move.from)
    end
  end

  return true
end

--- Give each group in a snapshot the signature of its own items. forEachItem(callback) runs callback(itemString, path)
local function AddSignatures(snapshot, forEachItem)
  local counts, sums = {}, {}
  forEachItem(function(itemString, path)
    if snapshot.paths[path] then
      counts[path] = (counts[path] or 0) + 1
      sums[path] = ((sums[path] or 0) + GetItemNumber(itemString) % ITEM_NUMBER_LIMIT) % SUM_LIMIT
    end
  end)

  for path, count in pairs(counts) do
    snapshot.signature[path] = count .. ":" .. sums[path]
  end
end

--[[
  Read what TSM's groups are now, or nil and why
  paths: { [path] = true }, as TSM has them, numbers and all
  own: the groups with operations of their own. none: the ones that list no operation at all, which means Do Not Sell
  signature: each group's own items as "count:sum", the same for the same items
  waitingIn = the profile whose waiting moves count: a profile renamed in TSM still has them under its old name
]]
---@param profile string|nil
---@param waitingIn string|nil the profile whose waiting item moves are taken back (this one when left out)
---@return table|nil snapshot { paths, own, none = { [path] = true }, signature = { [path] = string } }
---@return string|nil reason
function Sync.Capture(profile, waitingIn)
  local paths, reason = TSM.GetRawGroupPaths(profile)
  if not paths then
    return nil, reason
  end

  local snapshot = { paths = {}, own = {}, none = {}, signature = {} }
  for _, path in ipairs(paths) do
    snapshot.paths[path] = true
    if TSM.HasOwnOperations(path, profile) == true then
      snapshot.own[path] = true
    end

    if TSM.HasOperations(path, profile) == false then
      snapshot.none[path] = true
    end
  end

  AddSignatures(snapshot, function(callback)
    ForEachItemInTSM(profile, callback, waitingIn)
  end)
  return snapshot
end

--- Create a snapshot of groups and items that were read before, with only what Sync.MatchGroups needs
---@param groups table<string, any> by path
---@param items table<string, string> itemString -> path
---@return table snapshot { paths, signature }
function Sync.CreateSnapshot(groups, items)
  local snapshot = { paths = {}, signature = {} }
  for path in pairs(groups) do
    if path ~= TSM.BASE_GROUP then
      snapshot.paths[path] = true
    end
  end

  AddSignatures(snapshot, function(callback)
    for itemString, path in pairs(items) do callback(itemString, path) end
  end)
  return snapshot
end

--[[
  Get a short text that changes with TSM's groups, which of them are Do Not Sell, and which group an item is in. Not
  with other operation changes, nor with our own waiting moves. The watcher asks every second, so keep it cheap.
]]
---@param profile string|nil
---@return string|nil
function Sync.CalculateFingerprint(profile)
  local paths = TSM.GetRawGroupPaths(profile)
  if not paths then
    return nil
  end

  local pathHash, count, sum, noOperationsHash = {}, 0, 0, 0
  for index, path in ipairs(paths) do
    pathHash[path] = index + 1
    if TSM.HasOperations(path, profile) == false then
      noOperationsHash = (noOperationsHash + (index + 1) * 31) % SUM_LIMIT
    end
  end

  local isRead = ForEachItemInTSM(profile, function(itemString, path)
    count = count + 1
    sum = (sum + (GetItemNumber(itemString) % ITEM_NUMBER_LIMIT) * (pathHash[path] or 1)) % SUM_LIMIT
  end)

  if not isRead then
    return nil
  end

  return table.concat(paths, "/") .. "|" .. count .. "|" .. sum .. "|" .. noOperationsHash
end

--- Get the snapshot saved for a TSM profile
---@param profile string|nil
---@return table|nil
function Sync.GetSnapshot(profile)
  local store = GetStore()
  return store and store[GetProfileName(profile)] or nil
end

--- Save what TSM's groups are now as the snapshot. Call Sync.ListDifferences before: this throws the old one away
---@param profile string|nil
---@return boolean saved, string|nil reason
function Sync.Save(profile)
  local store = GetStore()
  if not store then
    return false, "The Suite's settings aren't loaded."
  end

  local snapshot, reason = Sync.Capture(profile)
  if not snapshot then
    return false, reason
  end

  local key = GetProfileName(profile)
  store[key] = snapshot
  store[DECLINED_PREFIX .. key] = nil -- an older build's
  Core.ProfileMatch.DropBase(key)
  return true
end

--- Save a kept snapshot as this profile's, after a restore wrote the groups it was taken of
---@param profile string
---@param snapshot table
function Sync.PutSnapshot(profile, snapshot)
  local store = GetStore()
  if not store then
    return
  end

  store[profile] = Core.Copy(snapshot)
  Core.ProfileMatch.DropBase(profile)
end

--- List the TSM profiles there is a snapshot of
---@return string[]
function Sync.GetSnapshotProfiles()
  local names = {}
  for key, saved in pairs(GetStore() or {}) do
    -- The marks beside the snapshots are just true
    if type(saved) == "table" then
      names[#names + 1] = key
    end
  end

  return names
end

--- Move what is saved for a TSM profile to its new name, after the player renamed it in TSM
---@param from string
---@param to string
function Sync.MoveProfile(from, to)
  local store = GetStore()
  if not store then
    return
  end

  for _, prefix in ipairs(PROFILE_PREFIXES) do
    store[prefix .. to], store[prefix .. from] = store[prefix .. from], nil
  end
end

--- Forget what a deleted TSM profile left under a name another one has now
---@param profile string
function Sync.ForgetProfile(profile)
  local store = GetStore()
  if not store then
    return
  end

  for _, prefix in ipairs(PROFILE_PREFIXES) do
    store[prefix .. profile] = nil
  end
end

--- Our own reload

-- A write of ours is reloading: TSM has it at the next login, and nothing of it counts as a change made in TSM
local markedNow = {} -- [TSM profile] = true: marked this session, so TSM hasn't loaded that write yet

--- Mark a profile right before a reload that writes to TSM: Sync, or RT Setup's Apply or restore
---@param profile string|nil
function Sync.MarkSyncing(profile)
  local store = GetStore()
  if not store then
    return
  end

  local key = GetProfileName(profile)
  store[SYNCING_PREFIX .. key], markedNow[key] = true, true
  Core.ProfileMatch.DropBase(key)
end

--- Check whether that mark is up, without taking it
---@param profile string
---@return boolean isUp
---@return boolean isDone the write was an earlier session's: TSM has it now, and the profile wasn't in use since
function Sync.IsSyncing(profile)
  local store = GetStore()
  local isUp = store ~= nil and store[SYNCING_PREFIX .. profile] == true
  return isUp, isUp and not markedNow[profile]
end

--- Take the mark at login: true once
---@param profile string|nil
---@return boolean synced
function Sync.TakeSyncing(profile)
  local store = GetStore()
  local key = SYNCING_PREFIX .. GetProfileName(profile)
  if not (store and store[key]) then
    return false
  end

  store[key] = nil
  return true
end

-- Sync asked for this reload, so what closes on the way (the bags, the exit hook) keeps what waits. Never saved
local isReloading = false

---@param isOn boolean
function Sync.SetReloading(isOn)
  isReloading = isOn == true
end

---@return boolean
function Sync.IsReloading()
  return isReloading
end

-- What waits reaches TSM only through a module's exit hook, so Sync from chat asks whether one is on before it reloads
local exitWriter -- callback() -> boolean

--- Set the module that writes on exit, one at a time. nil = none
---@param callback (fun(): boolean)|nil
function Sync.SetExitWriter(callback)
  exitWriter = callback
end

---@return boolean
function Sync.HasExitWriter()
  return exitWriter ~= nil and exitWriter() == true
end

--- Sync and Cancel: the Suite offers them, the footers show them

local offer = {} -- { sync = callback, cancel = callback, footer = callback() -> the footer's words or nil }
local footerListeners = Core.Listeners.NewList("Sync", "showing what waits for Sync")
--[[
  What every footer shows. isDirty = work it out at the next read. busyCount = inside Sync, Cancel or a check: redraw
  after it.
]]
local footer = { isDirty = true, state = nil, busyCount = 0 }

--- Have every footer look again
local function RefreshFooters()
  footer.isDirty = true
  if footer.busyCount == 0 then
    footerListeners.Tell()
  end
end

--- Run callback and redraw the footers once when it's done, however many waiting changes it made
local function RunWithOneRefresh(callback, ...)
  footer.busyCount = footer.busyCount + 1
  local ok, reason = pcall(callback, ...)
  footer.busyCount = footer.busyCount - 1
  RefreshFooters()
  if not ok then
    error(reason, 0)
  end
end

--[[
  The file system tells after a renamed group's job went with it: before that the group would still read as missing. It
  also signed up for a Cancel before this file did (it loads first), so the jobs are back when this redraws.
]]
TSM.OnWaitingChanged(RefreshFooters)
TSM.OnWaitingCancelled(RefreshFooters)
Core.FileSystem.OnChanged(RefreshFooters)

--- Set what Sync and Cancel do and what the footer says. The Suite calls it once
---@param definition { sync: fun(), cancel: fun(), footer: fun(): table|nil }
function Sync.SetOffer(definition)
  offer = definition or {}
  RefreshFooters()
end

--- Write what waits to TSM, backup first, and reload. Call it first thing in a click or a chat command (UI.Reload)
function Sync.RunSync()
  if offer.sync then
    RunWithOneRefresh(Core.RunSafely, "Sync", "syncing TSM and RoboTools", offer.sync)
  end
end

--- Throw our waiting edits away. TSM isn't touched, nothing reloads, and a repair of our groups still waits
function Sync.Cancel()
  if offer.cancel then
    RunWithOneRefresh(Core.RunSafely, "Sync", "cancelling RoboTools' waiting changes", offer.cancel)
  end
end

--- Check whether a RoboTools edit waits
---@return boolean
function Sync.HasWaiting()
  return TSM.CountWaiting() > 0 or Core.SharedGroups.HasWaiting()
end

--- Ask the Suite what the footer says, or count what waits when it can't say. nil = nothing waits and nothing to repair
local function AskFooter()
  local footerWords = offer.footer and Core.RunSafely("Sync", "saying what Sync writes", offer.footer)
  local waitingCount = TSM.CountWaiting()
  local sharedGroupCount, sharedItemCount = Core.SharedGroups.CountEdits()
  if type(footerWords) ~= "table" then
    if waitingCount == 0 then
      return nil
    end

    footerWords = {
      title = ("%d TSM group %s waiting"):format(waitingCount, waitingCount == 1 and "change" or "changes"),
      lines = {},
    }
  end

  local canCancel = waitingCount + sharedGroupCount + sharedItemCount > 0
  return {
    title = tostring(footerWords.title or ""),
    lines = type(footerWords.lines) == "table" and footerWords.lines or {},
    canCancel = canCancel,
    canSync = footerWords.canSync ~= false,
    whyNoCancel = not canCancel and footerWords.whyNoCancel or nil,
  }
end

--[[
  Get what the footers show, or nil = in sync, no footer: { title, lines = { "2 group changes" }, canCancel, canSync }.
  canSync is false when there's only something to cancel, or while nothing may be written yet.
  whyNoCancel() is what a grayed out Cancel says, when none of what waits can be cancelled on this account but maybe
  on a linked one. Without it there's no Cancel
]]
---@return table|nil
function Sync.GetFooterState()
  if footer.isDirty then
    footer.state, footer.isDirty = AskFooter(), false
  end

  return footer.state
end

--- Get the footer's text asked fresh, for the tests and the dev copy's session log
---@return string|nil
function Sync.GetFooterText()
  local state = AskFooter()
  if not state then
    return nil
  end

  local text = { state.title }
  for _, line in ipairs(state.lines) do text[#text + 1] = line end
  return table.concat(text, "\n")
end

--- Run callback() whenever the footers redraw. It reads Sync.GetFooterState
---@param callback fun()
function Sync.OnFooterChanged(callback)
  footerListeners.Add(callback)
end

--- Tell the footers to look again, after a check read TSM
function Sync.TellFooterChanged()
  RefreshFooters()
end

--- Check points: the bags opened, a login

local checkListeners = Core.Listeners.NewList("Sync", "checking whether TSM and RoboTools agree")

--- Run callback(reason) at every check point
---@param callback fun(reason: string)
function Sync.OnCheck(callback)
  checkListeners.Add(callback)
end

--- Run every check. The footers redraw after it, whatever the checks did
---@param reason string
function Sync.Check(reason)
  RunWithOneRefresh(checkListeners.Tell, reason)
end

--- What TSM changed

--- Split a path into its parent and its last level
local function SplitPath(path)
  local parent, last = path:match(PARENT_AND_LAST)
  if parent then
    return parent, last
  end
  return TSM.BASE_GROUP, path
end

--- Get a path without its numbers, so a new number alone is still the same path
local function GetComparePath(path)
  return Order.GetPlainPath(path):lower()
end

--- Get the path a group had in the old snapshot, or nil when it wasn't there. renamed = the { from, to } matched so far
local function FindPathBefore(oldSnapshot, renamed, path)
  if oldSnapshot.paths[path] then
    return path
  end

  -- The deepest rename knows best: a group inside a renamed one can have a new name too
  local pathBefore, deepest = nil, 0
  for _, rename in ipairs(renamed) do
    local oldPath = TSM.GetPathAfterMove(path, rename.to, rename.from)
    if oldPath ~= path and oldSnapshot.paths[oldPath] and #rename.to > deepest then
      pathBefore, deepest = oldPath, #rename.to
    end
  end

  return pathBefore
end

--- List the groups whose own operations came or went, or that went from some operation to none or back
local function ListOperationChanges(oldSnapshot, currentSnapshot, renamed)
  local oldOwn = type(oldSnapshot.own) == "table" and oldSnapshot.own or {}
  -- nil = an older build's snapshot: not compared
  local oldNone = type(oldSnapshot.none) == "table" and oldSnapshot.none or nil

  local changedPaths = {}
  for path in pairs(currentSnapshot.paths) do
    local oldPath = FindPathBefore(oldSnapshot, renamed, path)
    if oldPath then
      local isOwnChanged = (currentSnapshot.own[path] == true) ~= (oldOwn[oldPath] == true)
      local isNoneChanged = oldNone ~= nil and (currentSnapshot.none[path] == true) ~= (oldNone[oldPath] == true)
      if isOwnChanged or isNoneChanged then
        changedPaths[#changedPaths + 1] = path
      end
    end
  end

  table.sort(changedPaths)
  return changedPaths
end

--- List the groups whose own items changed, or none when an older build saved the snapshot without signatures
local function ListItemChanges(oldSnapshot, currentSnapshot, renamed)
  local changedPaths = {}
  if type(oldSnapshot.signature) ~= "table" then
    return changedPaths
  end

  for path in pairs(currentSnapshot.paths) do
    local oldPath = FindPathBefore(oldSnapshot, renamed, path)
    if oldPath and oldSnapshot.signature[oldPath] ~= currentSnapshot.signature[path] then
      changedPaths[#changedPaths + 1] = path
    end
  end

  table.sort(changedPaths)
  return changedPaths
end

--- List the paths of one set that the other doesn't have
local function ListPathsNotIn(paths, otherPaths)
  local missingPaths = {}
  for path in pairs(paths) do
    if not otherPaths[path] then
      missingPaths[#missingPaths + 1] = path
    end
  end

  return missingPaths
end

--- Get a path as it reads after the renames matched so far
local function FollowRenames(path, renamed)
  -- They're listed parents first, so the last one that fits is the closest to the path
  for index = #renamed, 1, -1 do
    local rename = renamed[index]
    local movedPath = TSM.GetPathAfterMove(path, rename.from, rename.to)
    if movedPath ~= path then
      return movedPath
    end
  end

  return path
end

Sync.FollowRenames = FollowRenames -- for SharedGroups/FromTSM.lua

--- Find the first new group that nothing matched yet and that passes the test
local function FindMatch(matching, test)
  for _, to in ipairs(matching.addedPaths) do
    if not matching.takenPaths[to] and test(to) then
      return to
    end
  end
end

--[[
  Find what a group that's gone is called now: the same path with a new number, else the group with its number under the
  same parent, else the one with its items. Gives the path, or nil, and what happened to it.
]]
local function FindNewPath(from, matching)
  local newPath = FindMatch(matching, function(candidate)
    return GetComparePath(candidate) == GetComparePath(from)
  end)
  if newPath then
    return newPath, "renumbered"
  end

  local parent, last = SplitPath(from)
  local number = Order.GetNumber(last)
  if number then
    newPath = FindMatch(matching, function(candidate)
      local candidateParent, candidateLast = SplitPath(candidate)
      return FollowRenames(parent, matching.renamed) == candidateParent and Order.GetNumber(candidateLast) == number
    end)
  end

  local signature = matching.oldSignatures[from]
  if not newPath and signature then
    newPath = FindMatch(matching, function(candidate)
      return matching.newSignatures[candidate] == signature
    end)
  end

  if newPath then
    return newPath, "renamed"
  end

  return nil
end

--- Add what became of a group that's gone: renamed or renumbered to a new one, else deleted
local function AddGoneChange(changes, from, matching)
  local to, changeWord = FindNewPath(from, matching)
  if not to then
    changes[#changes + 1] = { side = Sync.TSM_SOURCE, what = "deleted", from = from }
    return
  end

  matching.takenPaths[to] = true
  matching.renamed[#matching.renamed + 1] = { from = from, to = to }
  changes[#changes + 1] = { side = Sync.TSM_SOURCE, what = changeWord, from = from, to = to }
end

--[[
  Match the groups that are gone with the new ones. Gives the renamed, renumbered and deleted changes, and the matching:
  addedPaths, takenPaths (the new ones that are spoken for), renamed ({ from, to }), oldSignatures and newSignatures
]]
local function MatchGroups(oldSnapshot, currentSnapshot)
  local removedPaths = ListPathsNotIn(oldSnapshot.paths, currentSnapshot.paths)
  local matching = {
    addedPaths = ListPathsNotIn(currentSnapshot.paths, oldSnapshot.paths),
    takenPaths = {},
    renamed = {},
    oldSignatures = type(oldSnapshot.signature) == "table" and oldSnapshot.signature or {},
    newSignatures = currentSnapshot.signature,
  }

  -- Parents first, so a renamed group's own groups are matched through it
  table.sort(removedPaths, TSM.IsHigherGroup)
  table.sort(matching.addedPaths)

  local changes = {}
  for _, from in ipairs(removedPaths) do
    local carriedPath = FollowRenames(from, matching.renamed)
    if carriedPath ~= from and currentSnapshot.paths[carriedPath] and not matching.takenPaths[carriedPath] then
      -- Inside a group that was renamed or moved in TSM: it came along
      matching.takenPaths[carriedPath] = true
    else
      AddGoneChange(changes, from, matching)
    end
  end

  return changes, matching
end

Sync.MatchGroups = MatchGroups -- for SharedGroups/FromTSM.lua, with two of Sync.CreateSnapshot's

--[[
  List what changed in TSM since the last snapshot, as { side = "tsm", what, from, to, gained }
  "added", "deleted"
  "renumbered": only the number changed
  "renamed": the same group by its number, else by its items. The groups in it come along and aren't listed
  "operations": own operations came (gained = true) or went, or it went from some operation to none or back, which turns
    Do Not Sell on or off
  "items": the group `from`, by its name now, has other items. Nothing to carry, the windows just redraw
]]
---@param profile string|nil
---@return table[] changes
---@return string|nil reason
function Sync.ListDifferences(profile)
  local oldSnapshot = Sync.GetSnapshot(profile)
  local currentSnapshot, reason = Sync.Capture(profile)
  if not currentSnapshot then
    return {}, reason
  end

  -- No snapshot yet, or one that can't be read
  if not oldSnapshot or type(oldSnapshot.paths) ~= "table" then
    return {}
  end

  local changes, matching = MatchGroups(oldSnapshot, currentSnapshot)
  for _, to in ipairs(matching.addedPaths) do
    if not matching.takenPaths[to] then
      changes[#changes + 1] = { side = Sync.TSM_SOURCE, what = "added", to = to }
    end
  end

  for _, path in ipairs(ListOperationChanges(oldSnapshot, currentSnapshot, matching.renamed)) do
    changes[#changes + 1] =
      { side = Sync.TSM_SOURCE, what = "operations", from = path, gained = currentSnapshot.own[path] == true }
  end

  for _, path in ipairs(ListItemChanges(oldSnapshot, currentSnapshot, matching.renamed)) do
    changes[#changes + 1] = { side = Sync.TSM_SOURCE, what = "items", from = path }
  end

  return changes
end
