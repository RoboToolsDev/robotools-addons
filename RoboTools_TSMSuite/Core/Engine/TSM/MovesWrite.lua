--[[
  The waiting group moves, second part (Moves.lua is the first): writing the batch into TSM, cancelling it, and what the
  last session left at login. Nothing in here prints. A call that can't do it returns why.
]]

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM
local GetStore, TellWaitingChanged, CountWaitingTotal =
  TSM.parts.Moves.GetStore, TSM.parts.Moves.TellWaitingChanged, TSM.parts.Moves.CountWaitingTotal
local GetShownEntryPath = TSM.parts.Moves.GetShownEntryPath

local cancelListeners = Core.Listeners.NewList("TSM groups", "taking your groups back with the cancelled moves")
local movesToVerify -- the last session's item moves, { moves, profile }, until VerifyMoves checks them
local isStarted = false -- whether StartMoves ran
local cancelledLastCount = 0 -- how many changes the last session's reload or logout cancelled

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
  Put waiting items back in TSM's saved table where TSM dropped them. It does that on a profile switch, when it
  doesn't have the item's new group, and when the old group is deleted there. An item the player took out by hand can
  look the same and comes back too, which beats losing one. Returns whether there were any.
]]
---@return boolean
function TSM.PutBackDropped()
  local store = GetStore()
  if not isStarted or not store or CountWaitingTotal(store) == 0 then
    return false
  end

  local items = TSM.GetProfileTable("groupItems", store.profile)
  local groups = TSM.GetProfileTable("groups", store.profile)
  local isAnyPutBack = false
  for key, move in pairs(items and groups and store.pending or {}) do
    -- With both groups in TSM, only the player can have taken the item out
    local isGroupGone = groups[move.to] == nil or (move.from and groups[move.from] == nil)
    if move.to and items[key] == nil and isGroupGone then
      items[key], isAnyPutBack = move.to, true
    end
  end

  return isAnyPutBack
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
  for _, newGroup in ipairs(store.newGroups) do
    if newGroup.rev == moveCount then
      paths[#paths + 1] = newGroup.path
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
    TSM.CarryKeptOperations(move.from, move.to, profile)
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
  for _, edit in ipairs(store.dnsChanges) do
    local finalPath = GetShownEntryPath(store, edit)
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
  local ok, reason, pathsNotGiven = TSM.ApplyDNSEdits(profile, edits, store.dnsStash[profile], store.dnsGiven[profile])
  if not ok then
    problems[#problems + 1] = ("Couldn't write the Do Not Sell changes: %s"):format(tostring(reason))
  end

  for _, path in ipairs(pathsNotGiven or {}) do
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

--- List the groups the kept item moves go into, and the ones above those, as { [path] = true }
local function ListNeededGroups(store)
  local isNeeded = {}
  for _, move in pairs(store.pending) do
    local path = move.to
    while type(path) == "string" and path ~= TSM.BASE_GROUP do
      isNeeded[path] = true
      path = TSM.GetParentGroup(path)
    end
  end

  return isNeeded
end

--[[
  List the new groups a kept item move goes into. Without them TSM would get an item in a group that doesn't exist.
  isShared: the paths where TSM has a group of its own by then, the renamed or deleted one whose name was used again
]]
local function ListKeptNewGroups(store, groups, isNeeded)
  local keptGroups, isKept, isShared = {}, {}, {}
  for _, newGroup in ipairs(store.newGroups) do
    local tsmPath = TSM.GetUnmovedPath(newGroup.path, store.groupMoves, newGroup.rev)
    if isNeeded[tsmPath] and groups and groups[tsmPath] then
      isShared[tsmPath] = true
    elseif isNeeded[tsmPath] and not isKept[tsmPath] then
      keptGroups[#keptGroups + 1], isKept[tsmPath] = { path = tsmPath, rev = 0 }, true
    end
  end

  return keptGroups, isShared
end

--[[
  Check whether a Do Not Sell edit stays after a Cancel. The group it was made on can be gone then, with another one
  at its path, so an "off" that isn't this group's own would make that one sell.
]]
local function ShouldKeepDNSEdit(store, edit, tsmPath, groups, isNeeded, isShared)
  if edit.isNew then
    -- Only while a kept item goes in there: it must not land in a group that sells
    return edit.on and isNeeded[tsmPath] == true
  end

  if edit.on then
    return groups[tsmPath] ~= nil
  end

  -- Not for a deleted group, which didn't show as selling, or where a new group's items go now
  local isDeleted = GetShownEntryPath(store, edit) == nil
  return groups[tsmPath] ~= nil and not isDeleted and not isShared[tsmPath]
end

--[[
  Get the Do Not Sell edits that stay after a Cancel, under the paths TSM has. Without `groups`, only an older
  build's edits stay.
]]
local function GetKeptDNSEdits(store, groups, isNeeded, isShared)
  local keptDNS, keptEdits = GetOldDNSEdits(store), {}
  for _, edit in ipairs(groups and store.dnsChanges or {}) do
    local tsmPath = TSM.GetUnmovedPath(edit.path, store.groupMoves, edit.rev)
    if ShouldKeepDNSEdit(store, edit, tsmPath, groups, isNeeded, isShared) then
      local keptEdit = keptEdits[tsmPath]
      if keptEdit then
        -- Two groups that go back to one path: "on" wins, so nothing in it sells
        keptEdit.on = keptEdit.on or edit.on
      else
        -- On TSM's own group from here on, when it has one there: that's the group the windows show it on
        keptEdits[tsmPath] = { path = tsmPath, on = edit.on, rev = 0, isNew = groups[tsmPath] == nil }
        keptDNS[#keptDNS + 1] = keptEdits[tsmPath]
      end
    end
  end

  return keptDNS
end

--- Drop the group moves, and all but the new groups the kept item moves go into. What stays gets the paths TSM has
local function DropGroupChanges(store, groups)
  local isNeeded = ListNeededGroups(store)
  local keptGroups, isShared = ListKeptNewGroups(store, groups, isNeeded)
  local keptDNS = GetKeptDNSEdits(store, groups, isNeeded, isShared)
  store.dnsChanges, store.newGroups, store.groupMoves = keptDNS, keptGroups, {}
end

--- Take back the item moves shouldKeep doesn't want. Gives how many were undone, and the moves that stay
local function CancelItemMoves(store, items, groups, shouldKeep)
  local undoneCount, keptMoves = 0, {}
  for key, move in pairs(items and store.pending or {}) do
    if shouldKeep(key, move) then
      -- The group moves are dropped after this, so the item goes under the path TSM has for the group it shows in
      local shownPath = TSM.GetMoveTarget(move)
      local tsmPath = shownPath and TSM.GetUnmovedPath(shownPath, store.groupMoves)
        or TSM.GetUnmovedPath(move.to, store.groupMoves, move.rev or 0)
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

--[[
  Find the nearest group above a kept move's that's still Do Not Sell. Nil when there is none, or it's the one the item
  came from.
]]
local function FindGroupAbove(key, move, shouldKeep)
  local path = TSM.GetParentGroup(move.to)
  while path ~= TSM.BASE_GROUP do
    if shouldKeep(key, { to = path, from = move.from, rev = 0 }) then
      return path ~= move.from and path or nil
    end

    path = TSM.GetParentGroup(path)
  end
end

--[[
  Look again at the kept moves shouldKeep no longer wants. One goes to the nearest group above that's Do Not Sell, else
  it's taken back. Gives how many were undone, and whether any changed.
]]
local function CancelUnkeptMoves(items, groups, keptMoves, shouldKeep)
  local undoneCount, isAnyChanged = 0, false
  for key, move in pairs(keptMoves) do
    if not shouldKeep(key, move) then
      isAnyChanged = true
      local groupAbove = items[key] == move.to and FindGroupAbove(key, move, shouldKeep)
      if groupAbove then
        items[key], move.to = groupAbove, groupAbove
      else
        undoneCount = undoneCount + TakeBackItemMove(items, groups, key, move)
        keptMoves[key] = nil
      end
    end
  end

  return undoneCount, isAnyChanged
end

--[[
  Cancel the waiting changes in the profile they were made in, whichever TSM is on now. Needs no reload, since TSM
  hasn't loaded them. An item moved again in /tsm since stays where /tsm put it. Gives how many item moves were undone.
  keep: callback(key, move), true for an item move that stays waiting. For a move into a Do Not Sell group, since TSM
  could post the item if it went back. With keep given, the Do Not Sell edits stay too.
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

  --- Ask keep in the batch's own profile, since TSM can be on another one by now
  local function ShouldKeep(key, move)
    return keep ~= nil and TSM.ReadInProfile(profile, keep, key, move)
  end

  local undoneCount, keptMoves = CancelItemMoves(store, items, groups, ShouldKeep)
  store.pending = keptMoves
  -- Without keep, no groups are handed over, so the Do Not Sell edits go too
  DropGroupChanges(store, keep and groups)
  TellWaitingChanged()

  -- Ask again without the group moves: a group that was only Do Not Sell where it was moved to sells again
  local lateCount, isAnyChanged = CancelUnkeptMoves(items, groups, keptMoves, ShouldKeep)
  if isAnyChanged then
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

  for _, newGroup in ipairs(store.newGroups) do
    if GetShownEntryPath(store, newGroup) == path then
      return nil
    end
  end

  return TSM.GetUnmovedPath(path, store.groupMoves)
end

--- Take a copy of what waits and of the kept operations. Gives a function that puts them back
---@return fun() undo
function TSM.CreateWaitingUndo()
  local store, movesToVerifyBefore = GetStore(), movesToVerify
  local undo, profileBefore = Core.CreateTableUndo(store), movesToVerifyBefore and movesToVerifyBefore.profile
  return function()
    movesToVerify = movesToVerifyBefore
    if movesToVerifyBefore then
      movesToVerifyBefore.profile = profileBefore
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
  if movesToVerify and movesToVerify.profile == from then
    movesToVerify.profile = to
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
  if movesToVerify and movesToVerify.profile == profile then
    movesToVerify = nil
  end

  local store = GetStore()
  if not store or store.profile ~= profile then
    return
  end

  store.dnsChanges = GetOldDNSEdits(store)
  store.pending, store.newGroups, store.groupMoves, store.profile = {}, {}, {}, nil
  if isStarted then
    TellWaitingChanged()
  end
end

--- Login: what the last session left

--[[
  Close the last session's batch at login. TSM has it by now, so nothing waits, and the item moves are kept for
  VerifyMoves. Only the first call does it. True when chat has something to say. A later call is true only while item
  moves are left to check.
]]
---@return boolean
function TSM.StartMoves()
  if isStarted then
    return movesToVerify ~= nil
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
  cancelledLastCount, store.cancelledOnExit = tonumber(store.cancelledOnExit) or 0, nil

  if next(pendingMoves) then
    -- An item in a group that moved is under the group's new path now. In a deleted top one, it's in no group
    for _, move in pairs(pendingMoves) do
      move.to = TSM.GetMovedPath(move.to, groupMoves, move.rev or 0) or false
    end

    movesToVerify = { moves = pendingMoves, profile = profile }
  end

  TellWaitingChanged()
  return movesToVerify ~= nil or cancelledLastCount > 0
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
  local count = cancelledLastCount
  cancelledLastCount = 0
  return count
end

--- Check after the reload what TSM took of the last item moves. Nil with nothing to check, or on another profile
---@return integer|nil kept, string[]|nil dropped
function TSM.VerifyMoves()
  local uncheckedMoves = movesToVerify
  movesToVerify = nil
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
