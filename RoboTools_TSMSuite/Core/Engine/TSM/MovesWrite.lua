--[[
  The waiting group moves, second part (Moves.lua is the first): writing the batch into TSM, cancelling it, and what the
  last session left at login. Nothing in here prints. A call that can't do it returns why.
]]

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM
local GetStore, TellWaitingChanged, CountWaitingTotal =
  TSM.parts.Moves.GetStore, TSM.parts.Moves.TellWaitingChanged, TSM.parts.Moves.CountWaitingTotal
local GetDNSEdits = TSM.parts.Moves.GetDNSEdits

local cancelListeners = Core.Listeners.NewList("TSM groups", "taking your groups back with the cancelled moves")
local toVerify -- the last session's item moves, { moves, profile }, until VerifyMoves checks them
local isStarted = false -- whether StartMoves ran
local cancelledLast = 0 -- how many changes the last session's reload or logout cancelled

--[[
  Run callback(unmove, profile) when waiting group moves are cancelled, to take back what else is kept by group path.
  unmove(path) gives the path a group had before the moves, and profile is the one they were made in.
]]
---@param callback fun(unmove: fun(path: string): string, profile: string|nil)
function TSM.OnWaitingCancelled(callback)
  cancelListeners.Add(callback)
end

--- Writing the waiting changes, and taking them back

--[[
  Put waiting items back in TSM's saved table where TSM took them out: on a profile switch it reads its groups again,
  and drops an item whose group it doesn't have. It also takes out the items of a group deleted there, by their old
  group. One the player took out by hand can look the same, and comes back too: that beats losing one. Returns whether
  there were any
]]
---@return boolean
function TSM.PutBackDropped()
  local store = GetStore()
  if not isStarted or not store or CountWaitingTotal(store) == 0 then
    return false
  end

  local items = TSM.GetProfileTable("groupItems", store.profile)
  local groups = TSM.GetProfileTable("groups", store.profile)
  local isAny = false
  for key, move in pairs(items and groups and store.pending or {}) do
    -- With both groups in TSM, only the player can have taken the item out
    local isGroupGone = groups[move.to] == nil or (move.from and groups[move.from] == nil)
    if move.to and items[key] == nil and isGroupGone then
      items[key], isAny = move.to, true
    end
  end

  return isAny
end

--- Put waiting items back in their old group when TSM renamed or deleted the new one: it drops an item without a group
---@param writtenMoves table[] the group moves that went in
local function PutBackUnplaced(store, profile, writtenMoves)
  local items, groups = TSM.GetProfileTable("groupItems", profile), TSM.GetProfileTable("groups", profile)
  for key, move in pairs(items and groups and store.pending or {}) do
    if items[key] and not groups[items[key]] then
      -- Renamed the same way in both, it's there. Deleted in both, the item is out, as our windows showed
      local newPath = move.to and TSM.GetMovedPath(move.to, store.groupMoves, move.rev or 0)
      local oldPath = newPath and move.from and TSM.GetMovedPath(move.from, writtenMoves)

      if newPath and groups[newPath] then
        items[key] = newPath
      elseif oldPath and groups[oldPath] then
        items[key] = oldPath
      else
        items[key] = nil
      end
    end
  end
end

--- Make the new groups that were asked for when this many group moves were waiting
local function WriteNewGroups(store, profile, moveCount, problems)
  local paths = {}
  for path, madeAt in pairs(store.newGroups) do
    if (tonumber(madeAt) or 0) == moveCount then
      paths[#paths + 1] = path
    end
  end

  table.sort(paths)
  for _, path in ipairs(paths) do
    local ok, reason = TSM.CreateGroup(path, { profile = profile })
    if not ok then
      problems[#problems + 1] = ("Couldn't make the group %s: %s"):format(TSM.FormatGroup(path), tostring(reason))
    end
  end
end

--- Find the items moved after a group move, which have their new path already. Not ones TSM put elsewhere since
local function FindNewerItems(pendingMoves, items, moveIndex)
  local newerItems = {}
  for key, itemMove in pairs(pendingMoves) do
    if (itemMove.rev or 0) >= moveIndex and (items[key] or false) == itemMove.to then
      newerItems[key] = true
    end
  end

  return newerItems
end

--- Write one group move or delete into TSM. Kept operations follow a moved group. False when it didn't fit
local function WriteGroupMove(profile, move, keepItems, problems)
  if move.to == false then
    -- A deleted group's kept operations are dropped later, in ApplyDNSEdits
    local ok, reason = TSM.DeleteGroup(move.from, keepItems, profile)
    if not ok then
      problems[#problems + 1] = ("Couldn't delete the group %s: %s"):format(
        TSM.FormatGroup(move.from),
        tostring(reason)
      )
    end

    return ok
  end

  local ok, reason = TSM.MoveGroup(move.from, move.to, keepItems, profile)
  if ok then
    TSM.CarryKept(move.from, move.to, profile)
  else
    problems[#problems + 1] = ("Couldn't move the group %s: %s"):format(TSM.FormatGroup(move.from), tostring(reason))
  end

  return ok
end

--- Write the group moves in order, the new groups between them. Gives the moves that went in
local function WriteGroupMoves(store, profile, problems)
  local items, writtenMoves = TSM.GetProfileTable("groupItems", profile) or {}, {}
  WriteNewGroups(store, profile, 0, problems)

  for index, move in ipairs(store.groupMoves) do
    local newerItems = FindNewerItems(store.pending, items, index)
    if WriteGroupMove(profile, move, newerItems, problems) then
      writtenMoves[#writtenMoves + 1] = move
    end

    WriteNewGroups(store, profile, index, problems)
  end

  return writtenMoves
end

--- Find the Do Not Sell edits under their groups' new paths. One whose group TSM doesn't have adds a problem line
local function FindFinalEdits(store, profile, problems)
  local edits, groups = {}, TSM.GetProfileTable("groups", profile)
  for path, edit in pairs(GetDNSEdits(store)) do
    local finalPath = TSM.GetMovedGroupPath(path, store.groupMoves, tonumber(edit.rev) or 0)
    if finalPath and groups and type(groups[finalPath]) == "table" then
      edits[finalPath] = edit.on == true
    elseif finalPath then
      problems[#problems + 1] = ("Couldn't change Do Not Sell on %s: the group isn't in TSM anymore."):format(
        TSM.FormatGroup(finalPath)
      )
    end
  end

  return edits
end

--- Write the Do Not Sell edits into TSM
local function WriteDNSEdits(store, profile, problems)
  local edits = FindFinalEdits(store, profile, problems)
  local ok, reason, notGiven = TSM.ApplyDNSEdits(profile, edits, store.dnsStash[profile], store.dnsGiven[profile])
  if not ok then
    problems[#problems + 1] = ("Couldn't write the Do Not Sell changes: %s"):format(tostring(reason))
  end

  for _, path in ipairs(notGiven or {}) do
    problems[#problems + 1] = (
      "Couldn't take Do Not Sell off %s: nothing above it in TSM has an operation to hand"
      .. " down. Add one to it in TSM."
    ):format(TSM.FormatGroup(path))
  end
end

--[[
  Write the batch into TSM's saved groups, as the UI reloads or the game closes (TSM loads them next). It goes in the
  order it happened, new groups between the moves, and the Do Not Sell edits last. A change that doesn't fit is skipped
  and comes back as a line to say. The items are in TSM's table already.
]]
---@return string[] problems
function TSM.WriteGroupChanges()
  local store = GetStore()
  local problems = {}
  if not store or CountWaitingTotal(store) == 0 then
    return problems
  end

  TSM.PutBackDropped()
  local profile = store.profile or TSM.GetProfile()
  store.dnsStash[profile] = type(store.dnsStash[profile]) == "table" and store.dnsStash[profile] or {}
  store.dnsGiven[profile] = type(store.dnsGiven[profile]) == "table" and store.dnsGiven[profile] or {}

  local writtenMoves = WriteGroupMoves(store, profile, problems)
  PutBackUnplaced(store, profile, writtenMoves)

  -- Last, since they go under the paths the moves gave
  WriteDNSEdits(store, profile, problems)
  return problems
end

--- Take an item move back. Returns 1, or 0 when the item was moved again in /tsm since
local function TakeBackItemMove(items, groups, key, move)
  if (items[key] or false) ~= move.to then
    return 0
  end

  -- The old group can be deleted in TSM by now
  items[key] = groups and groups[move.from] and move.from or nil
  return 1
end

--- Find the new groups a kept item move goes into. Without them TSM would get an item in a group that doesn't exist
local function FindKeptNewGroups(store)
  local newGroupPaths, keptGroups = {}, {}
  for path, moveCount in pairs(store.newGroups) do
    newGroupPaths[TSM.GetUnmovedPath(path, store.groupMoves, tonumber(moveCount) or 0)] = true
  end

  for _, move in pairs(store.pending) do
    local path = move.to
    while type(path) == "string" and path ~= "" do
      if newGroupPaths[path] then
        keptGroups[path] = 0
      end

      path = TSM.GetParentGroup(path)
    end
  end

  return keptGroups
end

--- Get the Do Not Sell edits that stay after a Cancel, under the paths TSM has. None without groups but older builds'
local function GetKeptDNSEdits(store, groups, keptGroups)
  local keptDNS = {}
  for path, edit in pairs(store.dnsChanges) do
    if type(edit) ~= "table" then
      keptDNS[path] = edit -- an older build's, for the upgrade
    elseif groups then
      -- An edit on a new group stays only if a kept item goes in there: it must not land in a group that sells
      local tsmPath = TSM.GetUnmovedPath(path, store.groupMoves, tonumber(edit.rev) or 0)
      if groups[tsmPath] or keptGroups[tsmPath] then
        keptDNS[tsmPath] = { on = edit.on == true, rev = 0 }
      end
    end
  end

  return keptDNS
end

--- Drop the group moves, and all but the new groups the kept item moves go into. What stays gets the paths TSM has
local function DropGroupChanges(store, groups)
  local keptGroups = FindKeptNewGroups(store)
  local keptDNS = GetKeptDNSEdits(store, groups, keptGroups)
  store.dnsChanges, store.newGroups, store.groupMoves = keptDNS, keptGroups, {}
end

--- Take back the item moves keep doesn't want. Gives how many were undone, and the moves that stay
local function CancelItemMoves(store, items, groups, keep)
  local undoneCount, keptMoves = 0, {}
  for key, move in pairs(items and store.pending or {}) do
    if keep and keep(key, move) then
      -- The group moves are dropped after this, so the item goes under the path TSM has
      local tsmPath = TSM.GetUnmovedPath(move.to, store.groupMoves, move.rev or 0)
      if items[key] == move.to then
        items[key] = tsmPath
      end

      move.to, move.rev = tsmPath, 0
      keptMoves[key] = move
    else
      undoneCount = undoneCount + TakeBackItemMove(items, groups, key, move)
    end
  end

  return undoneCount, keptMoves
end

--- Take back the kept moves keep no longer wants. Gives how many were undone, and whether any was dropped
local function CancelUnkeptMoves(items, groups, keptMoves, keep)
  local undoneCount, isAnyDropped = 0, false
  for key, move in pairs(keptMoves) do
    if not keep(key, move) then
      undoneCount, isAnyDropped = undoneCount + TakeBackItemMove(items, groups, key, move), true
      keptMoves[key] = nil
    end
  end

  return undoneCount, isAnyDropped
end

--[[
  Cancel the waiting changes in the profile they were made in, whichever TSM is on now. Needs no reload, since TSM
  hasn't loaded them. An item moved again in /tsm since stays where /tsm put it. Gives how many item moves were undone.
  keep: callback(key, move), true for an item move that stays waiting. For a move into a Do Not Sell group, since TSM
  could post the item if it went back. With keep given, the Do Not Sell edits stay too
]]
---@param keep fun(key: string, move: table): boolean|nil
---@return integer
function TSM.CancelWaiting(keep)
  local store = GetStore()
  if not store then
    return 0
  end

  TSM.PutBackDropped()

  -- Read now, since TellWaitingChanged() below clears the profile of an emptied batch
  local profile = store.profile or TSM.GetProfile()
  local items = TSM.GetProfileTable("groupItems", store.profile)
  local groups = TSM.GetProfileTable("groups", store.profile)
  local moves = store.groupMoves

  local undoneCount, keptMoves = CancelItemMoves(store, items, groups, keep)
  store.pending = keptMoves
  DropGroupChanges(store, keep and groups)
  TellWaitingChanged()

  -- Ask again without the group moves: a group that was only Do Not Sell where it was moved to sells again
  local lateCount, isAnyDropped = CancelUnkeptMoves(items, groups, keptMoves, keep)
  if isAnyDropped then
    DropGroupChanges(store, keep and groups)
    TellWaitingChanged()
  end

  if #moves > 0 then
    local function GetUnmovedPath(path)
      return TSM.GetUnmovedPath(path, moves)
    end
    cancelListeners.Tell(GetUnmovedPath, profile)
  end

  return undoneCount + lateCount
end

--- A TSM profile the player renamed (Core/Engine/ProfileMatch.lua)

--- Get the item moves waiting in a TSM profile, whichever one TSM is on. Only read them
---@param profile string
---@return table<string, table>
function TSM.GetWaitingMovesIn(profile)
  local store = GetStore()
  return store and (store.profile or TSM.GetProfile()) == profile and store.pending or {}
end

--[[
  Get the path TSM has a group under in a profile, without the waiting renames and moves. Nil for a new group.
  Until StartMoves runs it's the path itself: what the last session left was written or cancelled as it ended.
]]
---@param path string
---@param profile string
---@return string|nil
function TSM.GetPathBeforeWaiting(path, profile)
  local store = GetStore()
  if not isStarted or not store or store.profile ~= profile then
    return path
  end

  local pathBefore = TSM.GetUnmovedPath(path, store.groupMoves)
  for newPath, moveCount in pairs(store.newGroups) do
    if TSM.GetUnmovedPath(newPath, store.groupMoves, tonumber(moveCount) or 0) == pathBefore then
      return nil
    end
  end

  return pathBefore
end

--- Take a copy of what waits and of the kept operations. Gives a function that puts them back
---@return fun() undo
function TSM.CreateWaitingUndo()
  local store, verifying = GetStore(), toVerify
  local undo, verifiedProfile = Core.CreateTableUndo(store), verifying and verifying.profile
  return function()
    toVerify = verifying
    if verifying then
      verifying.profile = verifiedProfile
    end

    undo()
    if isStarted then
      TellWaitingChanged()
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

  local store = GetStore()
  if not store or store.profile ~= from then
    return
  end

  store.profile = to
  if isStarted then
    TellWaitingChanged()
  end
end

--- Forget the batch of a deleted profile, before a new profile with its name takes it. TSM isn't touched
---@param profile string
function TSM.DropWaiting(profile)
  if toVerify and toVerify.profile == profile then
    toVerify = nil
  end

  local store = GetStore()
  if not store or store.profile ~= profile then
    return
  end

  for path in pairs(GetDNSEdits(store)) do store.dnsChanges[path] = nil end
  store.pending, store.newGroups, store.groupMoves, store.profile = {}, {}, {}, nil
  if isStarted then
    TellWaitingChanged()
  end
end

--- Login: what the last session left

--- Get the Do Not Sell edits an older build left, which are bare numbers
local function GetOldDNSEdits(store)
  local oldEdits = {}
  for path, edit in pairs(store.dnsChanges) do
    if type(edit) ~= "table" then
      oldEdits[path] = edit
    end
  end

  return oldEdits
end

--[[
  Close the last session's batch at login. TSM has it by now, so nothing waits, and the item moves are kept for
  VerifyMoves. Only the first call does it. True when chat has something to say. A later call only counts item moves
  that are still to check.
]]
---@return boolean
function TSM.StartMoves()
  if isStarted then
    return toVerify ~= nil
  end

  isStarted = true
  local store = GetStore()
  if not store then
    return false
  end

  local groupMoves = store.groupMoves
  local pendingMoves, profile = store.pending, store.profile
  store.pending, store.newGroups, store.groupMoves, store.profile = {}, {}, {}, nil

  -- dnsStash and dnsGiven stay, since they outlive the batch. So does an older build's bare number, for the upgrade
  store.dnsChanges = GetOldDNSEdits(store)
  cancelledLast, store.cancelledOnExit = tonumber(store.cancelledOnExit) or 0, nil

  if next(pendingMoves) then
    -- An item in a group that moved is under the group's new path now
    for _, move in pairs(pendingMoves) do
      move.to = TSM.GetMovedPath(move.to, groupMoves, move.rev or 0)
    end

    toVerify = { moves = pendingMoves, profile = profile }
  end

  TellWaitingChanged()
  return toVerify ~= nil or cancelledLast > 0
end

--[[
  Cancel the waiting changes on a reload or logout without Sync, and save the count for the next login's line. Call it
  from PLAYER_LOGOUT, before the changes are written. keep is TSM.CancelWaiting's.
]]
---@param keep fun(key: string, move: table): boolean|nil
---@return integer
function TSM.CancelWaitingOnExit(keep)
  local store = GetStore()
  if not store then
    return 0
  end

  local countBefore = CountWaitingTotal(store)
  TSM.CancelWaiting(keep)
  local cancelledCount = countBefore - CountWaitingTotal(store)
  if cancelledCount > 0 then
    store.cancelledOnExit = cancelledCount
  end

  return cancelledCount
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
  local uncheckedMoves = toVerify
  toVerify = nil
  if not uncheckedMoves or not next(uncheckedMoves.moves) then
    return nil
  end

  if uncheckedMoves.profile and uncheckedMoves.profile ~= TSM.GetProfile() then
    return nil
  end

  local keptCount, droppedMoves = 0, {}
  for key, move in pairs(uncheckedMoves.moves) do
    local groupNow = TSM.GetGroupPath(key)
    if (groupNow or false) == move.to then
      keptCount = keptCount + 1
    else
      droppedMoves[#droppedMoves + 1] = move.link or key
    end
  end

  table.sort(droppedMoves)
  return keptCount, droppedMoves
end
