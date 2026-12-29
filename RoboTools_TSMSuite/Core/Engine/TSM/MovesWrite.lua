--[[
  The waiting group moves, second part (Moves.lua is the first): writing the batch into TSM, cancelling it, and what the
  last session left at login. Nothing in here prints. A call that can't do it returns why.
]]

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM
local Store, Changed, WaitingTotal = TSM.parts.Moves.Store, TSM.parts.Moves.Changed, TSM.parts.Moves.WaitingTotal
local DNSEdits = TSM.parts.Moves.DNSEdits

local cancelListeners = Core.Listeners.New("TSM groups", "taking your groups back with the cancelled moves")
local toVerify -- the last session's item moves, { moves, profile }, until VerifyMoves checks them
local started = false -- whether StartMoves ran
local cancelledLast = 0 -- how many changes the last session's reload or logout cancelled

--[[
  Run fn(unmove, profile) when waiting group moves are cancelled, to take back what else is kept by group path.
  unmove(path) gives the path a group had before the moves, and profile is the one they were made in.
]]
---@param fn fun(unmove: fun(path: string): string, profile: string|nil)
function TSM.OnWaitingCancelled(fn)
  cancelListeners.Add(fn)
end

--- Writing the waiting changes, and taking them back

--[[
  Write the batch into TSM's saved groups, as the UI reloads or the game closes (TSM loads them next). It goes in the
  order it happened, new groups between the moves, and the Do Not Sell edits last. A change that doesn't fit is skipped
  and comes back as a line to say. The items are in TSM's table already.
]]
---@return string[] problems
function TSM.WriteGroupChanges()
  local store = Store()
  local problems = {}
  if not store or WaitingTotal(store) == 0 then
    return problems
  end

  local profile = store.profile or TSM.Profile()
  store.dnsStash[profile] = type(store.dnsStash[profile]) == "table" and store.dnsStash[profile] or {}
  local stash = store.dnsStash[profile]
  store.dnsGiven[profile] = type(store.dnsGiven[profile]) == "table" and store.dnsGiven[profile] or {}
  local moves = store.groupMoves
  local function WriteNewGroupsMadeAt(rev)
    local paths = {}
    for path, madeAt in pairs(store.newGroups) do
      if (tonumber(madeAt) or 0) == rev then
        paths[#paths + 1] = path
      end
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
    -- An item moved after this has its new path already, so this move leaves it alone
    local newerThanMove = {}
    for key, itemMove in pairs(store.pending) do
      if (itemMove.rev or 0) >= index then
        newerThanMove[key] = true
      end
    end

    if move.to == false then
      local ok, why = TSM.DeleteGroup(move.from, newerThanMove, profile)
      -- A deleted group's kept operations are dropped below, in SyncGroupOperations
      if not ok then
        problems[#problems + 1] = ("Couldn't delete the group %s: %s"):format(TSM.FormatGroup(move.from), tostring(why))
      end
    else
      local ok, why = TSM.MoveGroup(move.from, move.to, newerThanMove, profile)
      if ok then
        -- Kept operations follow their group
        local moved = {}
        for path, operations in pairs(stash) do
          moved[TSM.MovePath(path, move.from, move.to)] = operations
        end

        store.dnsStash[profile], stash = moved, moved
        local givenMoved = {}
        for path in pairs(store.dnsGiven[profile]) do
          givenMoved[TSM.MovePath(path, move.from, move.to)] = true
        end

        store.dnsGiven[profile] = givenMoved
      else
        problems[#problems + 1] = ("Couldn't move the group %s: %s"):format(TSM.FormatGroup(move.from), tostring(why))
      end
    end

    WriteNewGroupsMadeAt(index)
  end

  -- Last, the Do Not Sell edits, under the paths the moves gave their groups
  local edits, groups = {}, TSM.ProfileTable("groups", profile)
  for path, edit in pairs(DNSEdits(store)) do
    local final = TSM.MovedGroupPath(path, moves, tonumber(edit.rev) or 0)
    if final and groups and type(groups[final]) == "table" then
      edits[final] = edit.on == true
    elseif final then
      problems[#problems + 1] = ("Couldn't change Do Not Sell on %s: the group isn't in TSM anymore."):format(
        TSM.FormatGroup(final)
      )
    end
  end

  local ok, why, notGiven = TSM.SyncGroupOperations(profile, edits, stash, store.dnsGiven[profile])
  if not ok then
    problems[#problems + 1] = ("Couldn't write the Do Not Sell changes: %s"):format(tostring(why))
  end

  for _, path in ipairs(notGiven or {}) do
    problems[#problems + 1] = (
      "Couldn't take Do Not Sell off %s: nothing above it in TSM has an operation to hand"
      .. " down. Add one to it in TSM."
    ):format(TSM.FormatGroup(path))
  end

  return problems
end

--[[
  Cancel the waiting changes in the profile they were made in, whichever TSM is on now. Needs no reload, since TSM
  hasn't loaded them. An item moved again in /tsm since stays where /tsm put it. Gives how many item moves were undone.
  keep: fn(key, move), true for an item move that stays waiting. For a move into a Do Not Sell group, since TSM could
  post the item if it went back. With keep given, the Do Not Sell edits stay too
]]
---@param keep fun(key: string, move: table): boolean|nil
---@return integer
function TSM.CancelWaiting(keep)
  local store = Store()
  if not store then
    return 0
  end

  -- Read now, since Changed() below clears the profile of an emptied batch
  local profile = store.profile or TSM.Profile()
  local items = TSM.ProfileTable("groupItems", store.profile)
  local undone, kept, keptGroups = 0, {}, {}
  for key, move in pairs(items and store.pending or {}) do
    if keep and keep(key, move) then
      -- The group moves are dropped below, so rev starts over. A path that a waiting rename gave isn't turned back here
      move.rev = 0
      kept[key] = move
      -- Keep the new groups it goes into too, or TSM gets an item in a group that doesn't exist
      local path = move.to
      while type(path) == "string" and path ~= "" do
        if store.newGroups[path] ~= nil then
          keptGroups[path] = 0
        end

        path = TSM.ParentGroup(path)
      end
    elseif (items[key] or false) == move.to then
      items[key] = move.from or nil
      undone = undone + 1
    end
  end

  store.pending = kept
  -- An older build's bare number stays for the upgrade. A real edit stays only with keep, under the path TSM has
  local moves, keptDNS = store.groupMoves, {}
  local groups = keep and TSM.ProfileTable("groups", store.profile)
  for path, edit in pairs(store.dnsChanges) do
    if type(edit) ~= "table" then
      keptDNS[path] = edit
    elseif groups then
      local tsmPath = TSM.UnmovedPath(path, moves, tonumber(edit.rev) or 0)
      -- An edit on a new group stays only if a kept item goes in there: it must not land in a group that sells
      if groups[tsmPath] or keptGroups[path] ~= nil then
        keptDNS[groups[tsmPath] and tsmPath or path] = { on = edit.on == true, rev = 0 }
      end
    end
  end

  store.dnsChanges = keptDNS
  store.newGroups = keptGroups -- TSM never had the others
  store.groupMoves = {}
  Changed()
  if #moves > 0 then
    local function Unmove(path) return TSM.UnmovedPath(path, moves) end
    cancelListeners.Tell(Unmove, profile)
  end

  return undone
end

--- A TSM profile the player renamed (Core/Engine/ProfileMatch.lua)

--- Get the item moves waiting in a TSM profile, whichever one TSM is on. Only read them
---@param profile string
---@return table<string, table>
function TSM.WaitingMovesIn(profile)
  local store = Store()
  return store and (store.profile or TSM.Profile()) == profile and store.pending or {}
end

--[[
  Get the path TSM has a group under in a profile, without the waiting renames and moves. Nil for a new group.
  Until StartMoves runs it's the path itself: what the last session left was written or cancelled as it ended.
]]
---@param path string
---@param profile string
---@return string|nil
function TSM.PathBeforeWaiting(path, profile)
  local store = Store()
  if not started or not store or store.profile ~= profile then
    return path
  end

  local before = TSM.UnmovedPath(path, store.groupMoves)
  for newPath, rev in pairs(store.newGroups) do
    if TSM.UnmovedPath(newPath, store.groupMoves, tonumber(rev) or 0) == before then
      return nil
    end
  end

  return before
end

--- Take a copy of what waits and of the kept operations. Gives a function that puts them back
---@return fun() undo
function TSM.KeepWaiting()
  local store, verifying = Store(), toVerify
  local undo, verified = Core.KeepTable(store), verifying and verifying.profile
  return function()
    toVerify = verifying
    if verifying then
      verifying.profile = verified
    end

    undo()
    if started then
      Changed()
    end
  end
end

--- Hand the batch made in one profile to another, the last session's unchecked item moves too
---@param from string
---@param to string
function TSM.MoveWaiting(from, to)
  if toVerify and toVerify.profile == from then
    toVerify.profile = to
  end

  local store = Store()
  if not store or store.profile ~= from then
    return
  end

  store.profile = to
  if started then
    Changed()
  end
end

--- Forget the batch of a deleted profile, before a new profile with its name takes it. TSM isn't touched
---@param profile string
function TSM.DropWaiting(profile)
  if toVerify and toVerify.profile == profile then
    toVerify = nil
  end

  local store = Store()
  if not store or store.profile ~= profile then
    return
  end

  for path in pairs(DNSEdits(store)) do store.dnsChanges[path] = nil end
  store.pending, store.newGroups, store.groupMoves, store.profile = {}, {}, {}, nil
  if started then
    Changed()
  end
end

--- Login: what the last session left

--[[
  Close the last session's batch at login. TSM has it by now, so nothing waits, and the item moves are kept for
  VerifyMoves. Only the first call does it, and gives true when there's something to say in chat. A later one leaves
  cancelled changes out.
]]
---@return boolean
function TSM.StartMoves()
  if started then
    return toVerify ~= nil
  end

  started = true
  local store = Store()
  if not store then
    return false
  end

  local groupMoves = store.groupMoves
  local pending, profile = store.pending, store.profile
  store.pending, store.newGroups, store.groupMoves, store.profile = {}, {}, {}, nil
  -- dnsStash and dnsGiven stay, since they outlive the batch. So does an older build's bare number, for the upgrade
  local oldEdits = {}
  for path, edit in pairs(store.dnsChanges) do
    if type(edit) ~= "table" then
      oldEdits[path] = edit
    end
  end

  store.dnsChanges = oldEdits
  cancelledLast, store.cancelledOnExit = tonumber(store.cancelledOnExit) or 0, nil
  if next(pending) then
    -- An item in a group that moved is under the group's new path now
    for _, move in pairs(pending) do
      move.to = TSM.MovedPath(move.to, groupMoves, move.rev or 0)
    end

    toVerify = { moves = pending, profile = profile }
  end

  Changed()
  return toVerify ~= nil or cancelledLast > 0
end

--[[
  Cancel the waiting changes on a reload or logout without Sync, and save the count for the next login's line. Call it
  from PLAYER_LOGOUT, before the changes are written. keep is TSM.CancelWaiting's.
]]
---@param keep fun(key: string, move: table): boolean|nil
---@return integer
function TSM.CancelWaitingOnExit(keep)
  local store = Store()
  if not store then
    return 0
  end

  local before = WaitingTotal(store)
  TSM.CancelWaiting(keep)
  local cancelled = before - WaitingTotal(store)
  if cancelled > 0 then
    store.cancelledOnExit = cancelled
  end

  return cancelled
end

--- Get how many changes the last reload or logout cancelled. It's said once, so this forgets it
---@return integer
function TSM.TakeCancelledOnExit()
  local count = cancelledLast
  cancelledLast = 0
  return count
end

--- Check after the reload what TSM took of the last item moves. Nil with nothing to check, or on another profile
---@return integer|nil kept, string[]|nil dropped
function TSM.VerifyMoves()
  local check = toVerify
  toVerify = nil
  if not check or not next(check.moves) then
    return nil
  end

  if check.profile and check.profile ~= TSM.Profile() then
    return nil
  end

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
