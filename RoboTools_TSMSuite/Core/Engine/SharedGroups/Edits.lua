--[[
  The player's own edits of the shared groups, and Cancel. An edit goes straight into the tree, and what was there
  before it is noted beside the tree, so Cancel can put that back. TSM/Moves.lua checks an edit first and says why it
  can't be, then calls these. What RoboTools works out by itself never comes here: it isn't the player's change.

  Saved as edits beside the tree (Account.lua), nil when there are none
  madeGroups: { [group ID] = true }, the groups the player made
  groups: { [group ID] = { [field] = { stamp, value, changedAt } } }: value and changedAt are the field and its stamp
    before the first edit, stamp is the last edit's
  items: { [itemString] = "<stamp>=<the item's text before the first edit>" }
  A note only counts while the tree still has its stamp. With another one, another account changed it since: Cancel
  leaves that alone, and the next edit notes what is there by then. Something the player put back by hand keeps its
  note, though there's nothing to cancel: an older edit of another account can still arrive.
]]

local _, ns = ...
local Core = ns.Core
local TSM, Order, SharedGroups = Core.TSM, Core.Order, Core.SharedGroups
local ForgetView = SharedGroups.parts.ForgetView
-- The callers redraw what shows a group after it (FileSystem.lua)
local TellWaitingChanged = TSM.parts.Moves.TellWaitingChanged

local TOP = SharedGroups.TOP

--- Get the saved edits, made when there are none
local function GetEdits(saved)
  saved.edits = saved.edits or { madeGroups = {}, groups = {}, items = {} }
  return saved.edits
end

--- List every group that shows, each one's joined groups too, as { [group ID] = true }
local function ListShownIDs(shown)
  local shownIDs = {}
  for _, group in pairs(shown.groups) do
    for _, memberID in ipairs(group.members) do shownIDs[memberID] = true end
  end

  return shownIDs
end

--- Get the path a group shows under now
local function GetShownPath(groupID)
  local shown = SharedGroups.GetView().shown
  return shown.groups[shown.homes[groupID]].path
end

--- Notes of what was there

--- Check whether the tree still has the edit a note is about. A move can be written down as a cut by any account
local function IsNoteLive(group, field, note)
  local stamp = group.stamps[field]
  return stamp == note.stamp or (field == "parent" and group.parent == TOP and SharedGroups.IsCutOf(stamp, note.stamp))
end

--- Get a field's value before the edits, and its stamp
local function GetFieldBefore(edits, groupID, group, field)
  local note = edits.groups[groupID] and edits.groups[groupID][field]
  if note and IsNoteLive(group, field, note) then
    return note.value, note.changedAt
  end

  return group[field], group.stamps[field]
end

--- Note what a field was before an edit
local function NoteField(edits, groupID, field, note)
  edits.groups[groupID] = edits.groups[groupID] or {}
  edits.groups[groupID][field] = note
end

--- Get an item's text before the edits. For one the tree doesn't know, that of an item in no group
local function GetItemTextBefore(edits, tree, itemString, account)
  local itemText, note = tree.items[itemString], edits.items[itemString]
  if not itemText then
    return SharedGroups.BuildItemText(SharedGroups.BuildStamp(SharedGroups.UNCHANGED, account), TOP)
  end

  if note then
    local noteStamp, textBefore = SharedGroups.SplitItemText(note)
    if noteStamp == SharedGroups.SplitItemText(itemText) then
      return textBefore
    end
  end

  return itemText
end

--- Pick the ID to put something in a shown group with: the one it was in before the edits, when that's this group
local function PickGroupID(shown, shownID, groupBefore)
  local group = shown.groups[shownID]
  for _, memberID in ipairs(group and group.members or {}) do
    if memberID == groupBefore then
      return groupBefore
    end
  end

  return shownID
end

--- What a Cancel puts back

--- Get the parent a group has once the plan is done, or nil for one that isn't in the tree
local function GetPlannedParent(tree, plan, groupID)
  local fields, group = plan.groups[groupID], tree.groups[groupID]
  return fields and fields.parent or (group and group.parent)
end

--- Check whether a group is deleted once the plan is done
local function IsPlannedDeleted(tree, plan, groupID)
  local fields = plan.groups[groupID]
  if fields and fields.deleted ~= nil then
    return fields.deleted
  end

  return tree.groups[groupID].deleted
end

--[[
  A group another account deleted and the player brought back would be deleted again. Not when another account put
  something in it since
]]
local function KeepGroupsInUse(saved, plan)
  local tree, edits, deletedAt = saved.tree, GetEdits(saved), {}
  for groupID, fields in pairs(plan.groups) do
    if fields.deleted then
      deletedAt[groupID] = edits.groups[groupID].deleted.changedAt
    end
  end

  if not next(deletedAt) then
    return
  end

  --- Keep the groups above something when another account put it there
  local function KeepAbove(groupID, stamp)
    if SharedGroups.IsStampOf(stamp, saved.account) then
      return
    end

    local seenIDs = {}
    while groupID and groupID ~= TOP and not seenIDs[groupID] do
      seenIDs[groupID] = true
      if deletedAt[groupID] and stamp > deletedAt[groupID] then
        plan.groups[groupID].deleted = nil
      end

      groupID = GetPlannedParent(tree, plan, groupID)
    end
  end

  for itemString in pairs(tree.items) do
    local stamp, groupID = SharedGroups.SplitItemText(GetItemTextBefore(edits, tree, itemString, saved.account))
    KeepAbove(groupID, stamp)
  end

  for groupID, group in pairs(tree.groups) do
    -- Base Group is in none, and one that is only half here has nothing to say
    if group.stamps.parent and not IsPlannedDeleted(tree, plan, groupID) then
      local parentID, movedAt = GetFieldBefore(edits, groupID, group, "parent")
      local _, shownSince = GetFieldBefore(edits, groupID, group, "deleted")
      KeepAbove(parentID, movedAt)
      -- A rename says it isn't deleted too, and one after the delete above it counts
      KeepAbove(parentID, shownSince)
    end
  end
end

--- List what is still the player's to take back, as { groups = { [group ID] = fields }, items = { [item] = group ID } }
local function PlanUndo(saved)
  local tree, edits, plan = saved.tree, GetEdits(saved), { groups = {}, items = {} }
  for groupID, notes in pairs(edits.groups) do
    local group, fields = tree.groups[groupID], {}
    for field, note in pairs(notes) do
      if note.value ~= group[field] and IsNoteLive(group, field, note) then
        fields[field] = note.value
      end
    end

    plan.groups[groupID] = next(fields) and fields or nil
  end

  for itemString, note in pairs(edits.items) do
    local noteStamp, textBefore = SharedGroups.SplitItemText(note)
    local stamp, groupID = SharedGroups.SplitItemText(tree.items[itemString])
    local _, groupBefore = SharedGroups.SplitItemText(textBefore)
    if noteStamp == stamp and groupBefore ~= groupID then
      plan.items[itemString] = groupBefore
    end
  end

  KeepGroupsInUse(saved, plan)
  return plan
end

--- Check whether a group would be inside itself once the plan is done
local function IsInLoop(tree, plan, groupID)
  local seenIDs, parentID = {}, GetPlannedParent(tree, plan, groupID)
  while parentID and parentID ~= TOP and not seenIDs[parentID] do
    if parentID == groupID then
      return true
    end

    seenIDs[parentID] = true
    parentID = GetPlannedParent(tree, plan, parentID)
  end

  return false
end

--- Leave a move as it is when its old place is inside the group by now, since another account moved that there
local function KeepBlockedMoves(tree, plan)
  local groupIDs = {}
  for groupID, fields in pairs(plan.groups) do
    if fields.parent then
      groupIDs[#groupIDs + 1] = groupID
    end
  end

  table.sort(groupIDs)
  for _, groupID in ipairs(groupIDs) do
    if IsInLoop(tree, plan, groupID) then
      plan.groups[groupID].parent = nil
    end
  end
end

--- Check whether another account ever changed a group, also when the player changed it again since
local function HasOtherAccountsEdit(saved, groupID)
  for _, stamp in pairs(saved.tree.groups[groupID].stamps) do
    if not SharedGroups.IsStampOf(stamp, saved.account) then
      return true
    end
  end

  for _, note in pairs(GetEdits(saved).groups[groupID] or {}) do
    if not SharedGroups.IsStampOf(note.changedAt, saved.account) then
      return true
    end
  end

  return false
end

--- Find the groups that still hold something once the plan is done, or that another account changed
local function FindUsedGroups(saved, plan)
  local tree, madeGroups, usedIDs = saved.tree, GetEdits(saved).madeGroups, {}
  if not next(madeGroups) then
    return usedIDs
  end

  --- Mark a group and every one above it
  local function MarkUsed(groupID)
    while groupID and groupID ~= TOP and not usedIDs[groupID] do
      usedIDs[groupID] = true
      groupID = GetPlannedParent(tree, plan, groupID)
    end
  end

  for itemString, itemText in pairs(tree.items) do
    local _, groupID = SharedGroups.SplitItemText(itemText)
    MarkUsed(plan.items[itemString] or groupID)
  end

  for groupID in pairs(tree.groups) do
    if madeGroups[groupID] then
      if HasOtherAccountsEdit(saved, groupID) then
        MarkUsed(groupID)
      end
    elseif not IsPlannedDeleted(tree, plan, groupID) then
      MarkUsed(GetPlannedParent(tree, plan, groupID))
    end
  end

  return usedIDs
end

--[[
  Have the plan take away the groups the player made. One that another account uses stays, as it was before the player's
  edits of it
]]
local function PlanMadeGroups(saved, plan)
  local usedIDs = FindUsedGroups(saved, plan)
  for groupID in pairs(GetEdits(saved).madeGroups) do
    if not usedIDs[groupID] then
      plan.groups[groupID] = not saved.tree.groups[groupID].deleted and { deleted = true } or nil
    end
  end
end

--- Changing groups

--- Change fields of a shown group, in every group that is joined in it, and note what they were
local function ChangeGroup(view, shownID, fields)
  local saved, shown = view.saved, view.shown
  local tree, edits = saved.tree, GetEdits(saved)
  local stamp = SharedGroups.NewStamp(tree, saved.account)
  for _, memberID in ipairs(shown.groups[shownID].members) do
    local group, memberFields = tree.groups[memberID], {}
    for field, value in pairs(fields) do
      local valueBefore, changedAt = GetFieldBefore(edits, memberID, group, field)
      if field == "parent" then
        value = PickGroupID(shown, value, valueBefore)
      end

      memberFields[field] = value
      NoteField(edits, memberID, field, { stamp = stamp, value = valueBefore, changedAt = changedAt })
    end

    SharedGroups.SetGroup(tree, memberID, memberFields, stamp)
  end

  ForgetView()
end

--- Make a group, and the ones above it that aren't there. Gives the path it shows under
---@param levels string[] its path's levels, from the top. A number in front of a name is taken as its order number
---@return string path
function SharedGroups.AddGroup(levels)
  local view = SharedGroups.GetView()
  local tree, edits = view.saved.tree, GetEdits(view.saved)
  local stamp, parentID = SharedGroups.NewStamp(tree, view.saved.account), TOP
  for _, level in ipairs(levels) do
    local groupID = SharedGroups.FindChild(view.shown, parentID, level)
    if not groupID then
      groupID = SharedGroups.NewGroupID(tree, stamp)
      SharedGroups.SetGroup(tree, groupID, {
        name = Order.GetPlainName(level),
        parent = parentID,
        number = Order.GetNumber(level) or false,
        job = false,
        deleted = false,
        operations = "",
        kept = "",
      }, stamp)
      edits.madeGroups[groupID] = true
    end

    parentID = groupID
  end

  ForgetView()
  TellWaitingChanged()
  return GetShownPath(parentID)
end

--- Give a group another name, another order number or both. Gives the path it shows under now
---@param path string
---@param fullName string the whole last level, with its number
---@return string path
function SharedGroups.RenameGroup(path, fullName)
  local view = SharedGroups.GetView()
  local shownID = view.shown.ids[path]
  local name, number, fields = Order.GetPlainName(fullName), Order.GetNumber(fullName) or false, {}
  if name ~= view.saved.tree.groups[shownID].name then
    fields.name, fields.deleted = name, false
  end

  -- Only its place in the order, so it doesn't bring back a group another account deleted
  if number ~= view.shown.groups[shownID].number then
    fields.number = number
  end

  SharedGroups.KeepCuts(view.saved.tree, view.saved.account)
  ChangeGroup(view, shownID, fields)
  TellWaitingChanged()
  return GetShownPath(shownID)
end

--- Move a group and all in it into another. Gives the path it shows under now
---@param path string
---@param toParent string TSM.BASE_GROUP for the top level
---@return string path
function SharedGroups.MoveGroup(path, toParent)
  local view = SharedGroups.GetView()
  local shownID = view.shown.ids[path]
  SharedGroups.KeepCuts(view.saved.tree, view.saved.account)
  ChangeGroup(view, shownID, { parent = view.shown.ids[toParent] or TOP, deleted = false })
  TellWaitingChanged()
  return GetShownPath(shownID)
end

--[[
  Delete a group. The ones in it go too, and the items go to the group above: that is how it shows, only this group is
  changed
]]
---@param path string
function SharedGroups.DeleteGroup(path)
  local view = SharedGroups.GetView()
  ChangeGroup(view, view.shown.ids[path], { deleted = true })
  TellWaitingChanged()
end

--- Give a group a job, or take it away with false
---@param path string
---@param job string|false
function SharedGroups.SetGroupJob(path, job)
  local view = SharedGroups.GetView()
  ChangeGroup(view, view.shown.ids[path], { job = job })
  TellWaitingChanged()
end

--- Turn Do Not Sell on or off for a group
---@param path string
---@param isOn boolean
function SharedGroups.SetGroupDNS(path, isOn)
  local view = SharedGroups.GetView()
  ChangeGroup(view, view.shown.ids[path], SharedGroups.BuildDNSFields(view, path, isOn))
  TellWaitingChanged()
end

--- Changing an item's group

--- Get what an item is saved under: itself when it has a group of its own, else its base item when that has one
local function GetItemKey(view, itemString)
  if SharedGroups.HasOwnGroup(view, itemString) then
    return itemString
  end

  local baseItem = Core.Item.GetKey(itemString)
  if baseItem and SharedGroups.HasOwnGroup(view, baseItem) then
    return baseItem
  end

  -- In a group that isn't here yet, or in a deleted one on top
  if (SharedGroups.GetItemGroupID(view.saved.tree, itemString) or TOP) ~= TOP then
    return itemString
  end

  return TSM.GetNewItemKey(itemString)
end

--- Put an item in a group, or take it out of its group when path is nil
---@param itemString string
---@param path string|nil
function SharedGroups.MoveItem(itemString, path)
  local view = SharedGroups.GetView()
  local tree, edits = view.saved.tree, GetEdits(view.saved)
  local key = GetItemKey(view, itemString)
  local textBefore = GetItemTextBefore(edits, tree, key, view.saved.account)
  local _, groupBefore = SharedGroups.SplitItemText(textBefore)
  local groupID = PickGroupID(view.shown, path and view.shown.ids[path] or TOP, groupBefore)
  local stamp = SharedGroups.NewStamp(tree, view.saved.account)

  edits.items[key] = SharedGroups.BuildItemText(stamp, textBefore)
  SharedGroups.SetItem(tree, key, groupID, stamp)
  TellWaitingChanged()
end

--- What another account's older edits change in the notes

--[[
  Check whether what arrived was changed by another account between the noted value and the player's edit. The player's
  own older edits come back from the others too: those aren't it
]]
local function IsLateEdit(saved, theirStamp, changedAt, stamp)
  return theirStamp > changedAt and theirStamp < stamp and not SharedGroups.IsStampOf(theirStamp, saved.account)
end

--- Note another account's edits of a group that are older than the player's own, so they lose now but not at a Cancel
local function NoteLateFields(saved, groupID, theirGroup)
  local edits, group = GetEdits(saved), saved.tree.groups[groupID]
  for field, note in pairs(edits.groups[groupID]) do
    local stamp, theirStamp = group.stamps[field], theirGroup.stamps[field]
    if theirStamp and IsNoteLive(group, field, note) and IsLateEdit(saved, theirStamp, note.changedAt, stamp) then
      NoteField(edits, groupID, field, { stamp = stamp, value = theirGroup[field], changedAt = theirStamp })
    end
  end
end

--- The same for an item
local function NoteLateItem(saved, itemString, theirText)
  local tree, edits = saved.tree, GetEdits(saved)
  local theirStamp, stamp = SharedGroups.SplitItemText(theirText), SharedGroups.SplitItemText(tree.items[itemString])
  local noteStamp, textBefore = SharedGroups.SplitItemText(edits.items[itemString])
  local changedAt = SharedGroups.SplitItemText(textBefore)
  if noteStamp == stamp and IsLateEdit(saved, theirStamp, changedAt, stamp) then
    edits.items[itemString] = SharedGroups.BuildItemText(stamp, theirText)
  end
end

--[[
  Merge what came from another account. An edit of theirs from before the player's own loses, but it's what Cancel
  goes back to. Everything that arrives comes through here. The caller tells that the groups changed
]]
---@param theirTree table all of a tree or a part, checked already
---@return boolean isChanged
function SharedGroups.MergeArrived(theirTree)
  local saved = SharedGroups.GetSaved()
  if saved.edits then
    for groupID, theirGroup in pairs(theirTree.groups or {}) do
      if saved.edits.groups[groupID] then
        NoteLateFields(saved, groupID, theirGroup)
      end
    end

    for itemString, theirText in pairs(theirTree.items or {}) do
      if saved.edits.items[itemString] then
        NoteLateItem(saved, itemString, theirText)
      end
    end
  end

  return SharedGroups.Merge(saved.tree, theirTree)
end

--- Counting and Cancel

local function CountEntries(entries)
  local count = 0
  for _ in pairs(entries) do count = count + 1 end
  return count
end

--[[
  Get the stamp to take an edit back with: two seconds after it, so one of another account from after the edit still
  wins when we hear of it later. A cut is one second after a move, so this is past that. What isn't the player's stamp,
  or has to be later than a delete, gets the new one
]]
local function GetUndoStamp(saved, field, value, stamp, newStamp)
  if (field == "deleted" and not value) or not SharedGroups.IsStampOf(stamp, saved.account) then
    return newStamp
  end

  return SharedGroups.BuildStamp(tonumber(stamp:match("^%d+")) + 2, saved.account)
end

--- Put a group's planned fields into a tree
local function SetPlannedFields(saved, tree, groupID, fields, newStamp)
  for field, value in pairs(fields) do
    local stamp = GetUndoStamp(saved, field, value, tree.groups[groupID].stamps[field], newStamp)
    SharedGroups.SetGroup(tree, groupID, { [field] = value }, stamp)
  end
end

--- List the groups that show once the plan is done, without changing the tree
local function ListPlannedIDs(saved, plan, newStamp)
  local tree, plannedTree = saved.tree, SharedGroups.NewTree()
  for groupID, group in pairs(tree.groups) do
    plannedTree.groups[groupID] = group
  end
  for groupID, fields in pairs(plan.groups) do
    plannedTree.groups[groupID] = Core.Copy(tree.groups[groupID])
    SetPlannedFields(saved, plannedTree, groupID, fields, newStamp)
  end

  return ListShownIDs(SharedGroups.CalculateShown(plannedTree))
end

--[[
  Look after the groups that would be out of sight once the plan is done, since another account deleted the one they go
  back into. One that shows now stays in sight. One that doesn't stays where it is: its items show in the group above,
  and its old place may have none. Unless that group goes too
]]
local function KeepInSight(plan, shown, shownIDs, plannedIDs)
  for groupID, fields in pairs(plan.groups) do
    if not plannedIDs[groupID] and not fields.deleted then
      local homeFields = plan.groups[shown.homes[groupID]]
      if shownIDs[groupID] then
        fields.deleted = false
      elseif not (homeFields and homeFields.deleted) then
        fields.parent = nil
      end
    end
  end
end

--[[
  Work out all a Cancel does, and how many groups of that the player sees. newStamp is only looked at here, so a count
  doesn't have to make one
]]
local function PlanCancel(view, newStamp)
  local saved, plan = view.saved, PlanUndo(view.saved)
  local tree, groupCount = saved.tree, 0
  KeepBlockedMoves(tree, plan)
  PlanMadeGroups(saved, plan)
  if not next(plan.groups) then
    return plan, groupCount
  end

  local shownIDs, plannedIDs = ListShownIDs(view.shown), ListPlannedIDs(saved, plan, newStamp)
  KeepInSight(plan, view.shown, shownIDs, plannedIDs)
  -- Again, since a group that now stays where it is can be in the way of another
  KeepBlockedMoves(tree, plan)

  for groupID, fields in pairs(plan.groups) do
    if next(fields) and (shownIDs[groupID] or plannedIDs[groupID]) then
      groupCount = groupCount + 1
    end
  end

  return plan, groupCount
end

--- Count the player's edits that Cancel would take back. One group or item counts once
---@return integer groupCount, integer itemCount
function SharedGroups.CountEdits()
  local view = SharedGroups.GetView()
  if not view or not view.saved.edits then
    return 0, 0
  end

  local saved = view.saved
  local plan, groupCount = PlanCancel(view, SharedGroups.BuildStamp(saved.tree.latestAt + 1, saved.account))
  return groupCount, CountEntries(plan.items)
end

--[[
  Take back the player's edits. What another account changed since stays as it is, and so does a new group that has
  something of theirs in it. It's a change like any other, so it crosses too. The caller redraws what shows a group.
  No KeepCuts before it: when the player's own move is half of a loop, the other account's half counts again
]]
function SharedGroups.CancelEdits()
  local view = SharedGroups.GetView()
  if not view or not view.saved.edits then
    return
  end

  -- What came while the player was busy counts as there: a Cancel goes back to it
  SharedGroups.Crossing.TakeNow()
  view = SharedGroups.GetView()
  local saved, tree = view.saved, view.saved.tree
  local newStamp = SharedGroups.NewStamp(tree, saved.account)
  local plan = PlanCancel(view, newStamp)
  for groupID, fields in pairs(plan.groups) do
    SetPlannedFields(saved, tree, groupID, fields, newStamp)
  end
  for itemString, groupID in pairs(plan.items) do
    local stamp = SharedGroups.SplitItemText(tree.items[itemString])
    SharedGroups.SetItem(tree, itemString, groupID, GetUndoStamp(saved, "item", groupID, stamp, newStamp))
  end

  saved.edits = nil
  ForgetView()
  TellWaitingChanged()
end
