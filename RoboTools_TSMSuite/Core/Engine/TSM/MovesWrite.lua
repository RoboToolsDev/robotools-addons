-- RoboToolsCore, back end: the waiting group moves, second part (Core/Engine/TSM/Moves.lua is the first: the batch, its
-- reads and the changes). This part writes the batch into TSM, takes it back (Cancel, and the reload or logout that
-- came without Sync) and picks up at login what the last session left. Nothing in here prints: a call
-- that can't do it returns why (the module that asked says it in chat).

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM
local Store, Changed, WaitingTotal = TSM.parts.Moves.Store, TSM.parts.Moves.Changed, TSM.parts.Moves.WaitingTotal
local DNSEdits = TSM.parts.Moves.DNSEdits

-- told with the cancelled group moves' path mapper (TSM.OnWaitingCancelled)
local cancelListeners = Core.Listeners.New("TSM groups", "taking your groups back with the cancelled moves")
local toVerify -- { moves = { [key] = move }, profile } from the last session, until VerifyMoves says what TSM kept
local started = false -- StartMoves ran this session
local cancelledLast = 0 -- from the last session: how many waiting changes its reload or logout cancelled

-- fn(unmove, profile) runs when waiting group moves are cancelled: unmove(path) gives the path a group shown now had
-- before them, profile = the TSM profile the batch was made in (the core's file system takes its group attributes
-- back with it, in that profile)
---@param fn fun(unmove: fun(path: string): string, profile: string|nil)
function TSM.OnWaitingCancelled(fn)
  cancelListeners.Add(fn)
end

-- ============================================================================
-- Writing the waiting changes, and taking them back
-- ============================================================================

-- Writes what's waiting into TSM's saved groups of the batch's profile (the reload or logout is under way: TSM
-- loads them next), in the order it happened: the groups made when there were no moves yet, the first move (or
-- delete), the groups made after it, the next move... An item put in a group after a move already has its new path,
-- so that move leaves it. Last, the waiting Do Not Sell edits (on: the operations come off the group and the groups
-- in it, kept; off: they come back). A group with no edit on it or above it keeps its operations exactly as TSM has
-- them. A change that doesn't fit is skipped and returned as a plain-words line; the rest goes on. (Items were
-- written the moment they were moved: nothing to do for them.) Nothing waiting: nothing is written.
---@return string[] problems
function TSM.WriteGroupChanges()
  local store = Store()
  local problems = {}
  if not store or WaitingTotal(store) == 0 then return problems end
  local profile = store.profile or TSM.Profile()
  store.dnsStash[profile] = type(store.dnsStash[profile]) == "table" and store.dnsStash[profile] or {}
  local stash = store.dnsStash[profile]
  store.dnsGiven[profile] = type(store.dnsGiven[profile]) == "table" and store.dnsGiven[profile] or {}
  local moves = store.groupMoves
  local function WriteNewGroupsMadeAt(rev)
    local paths = {}
    for path, madeAt in pairs(store.newGroups) do
      if (tonumber(madeAt) or 0) == rev then paths[#paths + 1] = path end
    end
    table.sort(paths)
    for _, path in ipairs(paths) do
      local ok, why = TSM.CreateGroup(path, { profile = profile })
      if not ok then
        problems[#problems + 1] = ("Couldn't make the group %s: %s"):format(TSM.FormatGroup(path), tostring(why))
      end
    end
  end
  WriteNewGroupsMadeAt(0)
  for index, move in ipairs(moves) do
    local newerThanMove = {}
    for key, itemMove in pairs(store.pending) do
      if (itemMove.rev or 0) >= index then newerThanMove[key] = true end
    end
    if move.to == false then
      local ok, why = TSM.DeleteGroup(move.from, newerThanMove, profile)
      -- (a deleted group's kept operations go with it: the last step below drops what TSM has no more)
      if not ok then
        problems[#problems + 1] = ("Couldn't delete the group %s: %s"):format(TSM.FormatGroup(move.from),
          tostring(why))
      end
    else
      local ok, why = TSM.MoveGroup(move.from, move.to, newerThanMove, profile)
      if ok then
        local moved = {} -- (kept operations follow their group)
        for path, operations in pairs(stash) do moved[TSM.MovePath(path, move.from, move.to)] = operations end
        store.dnsStash[profile], stash = moved, moved
        local givenMoved = {}
        for path in pairs(store.dnsGiven[profile]) do givenMoved[TSM.MovePath(path, move.from, move.to)] = true end
        store.dnsGiven[profile] = givenMoved
      else
        problems[#problems + 1] = ("Couldn't move the group %s: %s"):format(TSM.FormatGroup(move.from),
          tostring(why))
      end
    end
    WriteNewGroupsMadeAt(index)
  end
  -- Last, the Do Not Sell edits, under the paths the moves above gave their groups (one a delete took is gone)
  local edits, groups = {}, TSM.ProfileTable("groups", profile)
  for path, edit in pairs(DNSEdits(store)) do
    local final = TSM.MovedGroupPath(path, moves, tonumber(edit.rev) or 0)
    if final and groups and type(groups[final]) == "table" then
      edits[final] = edit.on == true
    elseif final then
      problems[#problems + 1] = ("Couldn't change Do Not Sell on %s: the group isn't in TSM anymore."):format(
        TSM.FormatGroup(final))
    end
  end
  local ok, why, notGiven = TSM.SyncGroupOperations(profile, edits, stash, store.dnsGiven[profile])
  if not ok then
    problems[#problems + 1] = ("Couldn't write the Do Not Sell changes: %s"):format(tostring(why))
  end
  for _, path in ipairs(notGiven or {}) do
    -- (its own words, not TSM.WHY_NOTHING_TO_GIVE: that one is the grayed entry's tip)
    problems[#problems + 1] = ("Couldn't take Do Not Sell off %s: nothing above it in TSM has an operation to hand"
      .. " down. Add one to it in TSM."):format(TSM.FormatGroup(path))
  end
  return problems
end

-- Undoes every waiting change: each item goes back to the group it was in before (or out of groups if it wasn't
-- in one), in the profile the batch was made in, whichever profile TSM is on now. TSM hasn't loaded them yet, so
-- no reload is needed. An item moved again inside /tsm since is left as /tsm has it. keep = fn(key, move) that
-- says an item move stays waiting (a move into a Do Not Sell group: cancelling it would leave TSM free to post the
-- item); with keep given, the Do Not Sell changes stay waiting too, for the same reason (the next write makes TSM
-- match). Returns how many item moves were undone.
---@param keep fun(key: string, move: table): boolean|nil
---@return integer
function TSM.CancelWaiting(keep)
  local store = Store()
  if not store then return 0 end
  local profile = store.profile or TSM.Profile() -- (taken now: an emptied batch forgets its profile, Changed below)
  local items = TSM.ProfileTable("groupItems", store.profile)
  local undone, kept, keptGroups = 0, {}, {}
  for key, move in pairs(items and store.pending or {}) do
    if keep and keep(key, move) then
      move.rev = 0 -- (the group moves are cleared below, so it names its group as TSM has it)
      kept[key] = move
      -- (a kept move into a group that's still new keeps that group, and the new groups above it: TSM would
      -- otherwise be handed an item in a group that doesn't exist)
      local path = move.to
      while type(path) == "string" and path ~= "" do
        if store.newGroups[path] ~= nil then keptGroups[path] = 0 end
        path = TSM.ParentGroup(path)
      end
    elseif (items[key] or false) == move.to then
      items[key] = move.from or nil
      undone = undone + 1
    end
  end
  store.pending = kept
  -- (a kept Do Not Sell edit names its group as TSM has it; one on a new group goes with that group. An older
  -- build's edit with no direction, a bare number, stays as it is for the upgrade)
  local moves, keptDNS = store.groupMoves, {}
  local groups = keep and TSM.ProfileTable("groups", store.profile)
  for path, edit in pairs(store.dnsChanges) do
    if type(edit) ~= "table" then
      keptDNS[path] = edit
    elseif groups then
      local tsmPath = TSM.UnmovedPath(path, moves, tonumber(edit.rev) or 0)
      -- (TSM has the group, or it is a new one a kept item move keeps: that item must not land in a group that sells)
      if groups[tsmPath] or keptGroups[path] ~= nil then
        keptDNS[groups[tsmPath] and tsmPath or path] = { on = edit.on == true, rev = 0 }
      end
    end
  end
  store.dnsChanges = keptDNS
  store.newGroups = keptGroups -- (the others were never written to TSM: they're just gone)
  store.groupMoves = {} -- (the same: TSM never heard of them)
  Changed()
  if #moves > 0 then
    local function Unmove(path) return TSM.UnmovedPath(path, moves) end
    cancelListeners.Tell(Unmove, profile)
  end
  return undone
end

-- ============================================================================
-- A TSM profile the player renamed (Core/Engine/ProfileMatch.lua)
-- ============================================================================

-- The item moves waiting in a TSM profile, whichever one TSM is on: { [item key] = { to, from, link, rev } }, {} when
-- the batch isn't that profile's. A read only.
---@param profile string
---@return table<string, table>
function TSM.WaitingMovesIn(profile)
  local store = Store()
  return store and (store.profile or TSM.Profile()) == profile and store.pending or {}
end

-- The path TSM has the group shown at `path` in that profile under, with its waiting renames and moves taken back;
-- nil for a group still waiting to be made. The path itself when nothing waits there, and at login until StartMoves:
-- what the last session left was written or cancelled as it ended.
---@param path string
---@param profile string
---@return string|nil
function TSM.PathBeforeWaiting(path, profile)
  local store = Store()
  if not started or not store or store.profile ~= profile then return path end
  local before = TSM.UnmovedPath(path, store.groupMoves)
  for newPath, rev in pairs(store.newGroups) do
    if TSM.UnmovedPath(newPath, store.groupMoves, tonumber(rev) or 0) == before then return nil end
  end
  return before
end

-- Keeps what waits and the kept operations as they are now: the function returned puts them back
---@return fun() undo
function TSM.KeepWaiting()
  local store, verifying = Store(), toVerify
  local undo, verified = Core.KeepTable(store), verifying and verifying.profile
  return function()
    toVerify = verifying
    if verifying then verifying.profile = verified end
    undo()
    if started then Changed() end
  end
end

-- The batch made in `from` is `to`'s now (the last session's item moves, still to be checked, too)
---@param from string
---@param to string
function TSM.MoveWaiting(from, to)
  if toVerify and toVerify.profile == from then toVerify.profile = to end
  local store = Store()
  if not store or store.profile ~= from then return end
  store.profile = to
  if started then Changed() end
end

-- Forgets a batch made in a deleted profile, before another profile that has its name now would take it. TSM isn't
-- touched: the groups it was made for are gone.
---@param profile string
function TSM.DropWaiting(profile)
  if toVerify and toVerify.profile == profile then toVerify = nil end
  local store = Store()
  if not store or store.profile ~= profile then return end
  for path in pairs(DNSEdits(store)) do store.dnsChanges[path] = nil end
  store.pending, store.newGroups, store.groupMoves, store.profile = {}, {}, {}, nil
  if started then Changed() end
end

-- ============================================================================
-- Login: what the last session left
-- ============================================================================

-- At login the moves of the last session are TSM's (it loads them as it starts): nothing waits any more, and
-- the item moves are kept to be checked once, VerifyMoves. The new groups, group moves, deletes and DNS changes
-- are gone (written as the last session ended). Safe to call more than once: only
-- the first call does it. Returns whether there is a line to say after login (item moves to check, or changes the
-- last exit cancelled).
---@return boolean
function TSM.StartMoves()
  if started then return toVerify ~= nil end
  started = true
  local store = Store()
  if not store then return false end
  local groupMoves = store.groupMoves
  local pending, profile = store.pending, store.profile
  store.pending, store.newGroups, store.groupMoves, store.profile = {}, {}, {}, nil
  -- (written as the last session ended, like the group moves; dnsStash stays, and so does an older build's edit
  -- with no direction, for the upgrade)
  local oldEdits = {}
  for path, edit in pairs(store.dnsChanges) do
    if type(edit) ~= "table" then oldEdits[path] = edit end
  end
  store.dnsChanges = oldEdits
  cancelledLast, store.cancelledOnExit = tonumber(store.cancelledOnExit) or 0, nil
  if next(pending) then
    -- (a group a group move renamed is in the group it was moved to now)
    for _, move in pairs(pending) do move.to = TSM.MovedPath(move.to, groupMoves, move.rev or 0) end
    toVerify = { moves = pending, profile = profile }
  end
  Changed()
  return toVerify ~= nil or cancelledLast > 0 -- (either one has a line to say after login)
end

-- The reload or logout is under way and Sync wasn't clicked: every waiting change is cancelled (keep =
-- TSM.CancelWaiting's: Do Not Sell moves stay) and the count is saved for the next login's one line. Call it from
-- PLAYER_LOGOUT, before the changes are written. Returns how many changes were cancelled.
---@param keep fun(key: string, move: table): boolean|nil
---@return integer
function TSM.CancelWaitingOnExit(keep)
  local store = Store()
  if not store then return 0 end
  local before = WaitingTotal(store)
  TSM.CancelWaiting(keep)
  local cancelled = before - WaitingTotal(store)
  if cancelled > 0 then store.cancelledOnExit = cancelled end
  return cancelled
end

-- How many changes the last session's reload or logout cancelled (0 = none); said once, then forgotten
---@return integer
function TSM.TakeCancelledOnExit()
  local count = cancelledLast
  cancelledLast = 0
  return count
end

-- After the reload: what TSM picked up of the last session's item moves. Returns how many it kept and the links
-- (or item strings) of the ones it didn't, or nothing when there was nothing to check (or TSM is on another profile
-- than the one the moves were made in, where its groups can't say).
---@return integer|nil kept, string[]|nil dropped
function TSM.VerifyMoves()
  local check = toVerify
  toVerify = nil
  if not check or not next(check.moves) then return nil end
  if check.profile and check.profile ~= TSM.Profile() then return nil end
  local kept, dropped = 0, {}
  for key, move in pairs(check.moves) do
    local groupNow = TSM.GroupPath(key)
    if (groupNow or false) == move.to then
      kept = kept + 1
    else
      dropped[#dropped + 1] = move.link or key
    end
  end
  table.sort(dropped)
  return kept, dropped
end
