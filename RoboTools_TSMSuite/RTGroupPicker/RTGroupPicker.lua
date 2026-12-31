--[[
  RT Group Picker: the TSM groups in a sidebar beside RT Bags, where items and groups are dragged to move them. TSM
  reads its groups only when it loads, so every change waits: Sync writes it and reloads, and any other exit cancels it,
  all but the Do Not Sell changes (DoNotSell.lua).
]]

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

--[[
  Saved settings, account-wide
  global.panelCollapsed: false while the sidebar beside the bags is open
  Old keys, never to be used again: global.focusKey, pending, newGroups, groupMoves, lastMoves, buttonPos, panelSplit
]]

-- The picker window's frame name before and after migration 2 (frozen: a migration never changes)
local OLD_PICKER_NAME, NEW_PICKER_NAME = "RoboToolsGroupPicker", "RoboTools_RTGroupPickerWindow"
local NEW_GROUP_NAME = "New group" -- what a new group's name box starts with
local GROUP_ICON = "Interface\\Icons\\INV_Misc_Bag_07" -- a group with no job of its own
local WARN_REPEAT_SECONDS = 10 -- the same chat line isn't said again this soon

local M = Core:NewModule("RTGroupPicker", {
  title = "RT Group Picker",
  order = 2, -- right after RT Bags in every module list
  partOf = "RTBags", -- listed under RT Bags, off with it
  description = "RT Group Picker allows you to drag items from your bags into your TSM groups.",
  schema = 5,
  migrations = {
    -- The picker's saved size moves to its new frame name
    [2] = function(saved)
      local sizes = type(saved.global) == "table" and saved.global.sizes
      if type(sizes) ~= "table" or sizes[OLD_PICKER_NAME] == nil then
        return
      end

      if sizes[NEW_PICKER_NAME] == nil then
        sizes[NEW_PICKER_NAME] = sizes[OLD_PICKER_NAME]
      end

      sizes[OLD_PICKER_NAME] = nil
    end,
    -- The hover box is gone, and so is its Hover key
    [3] = function(saved)
      if type(saved.global) == "table" then
        saved.global.focusKey = nil
      end
    end,
    -- The waiting moves are in the Suite's settings now
    [4] = function(saved)
      if type(saved.global) ~= "table" then
        return
      end
      saved.global.pending, saved.global.newGroups = nil, nil
      saved.global.groupMoves, saved.global.lastMoves = nil, nil
    end,
    -- The picker popup is gone, and it was the only window with a saved size
    [5] = function(saved)
      if type(saved.global) == "table" then
        saved.global.sizes = nil
      end
    end,
  },
  profiles = false,
  defaults = { global = {}, profile = {} },
})
ns.RTGroupPicker = M

--- Show the waiting changes again. Picker.lua puts its own function here
function M.OnPendingChanged() end

--- New groups and group moves, which wait for Sync like an item's move (Core/Engine/TSM/Moves.lua)

--- Get the group a new group goes inside, "" for the top level
M.GetNewGroupParent = TSM.GetNewGroupParent

M.CountNewGroups = TSM.CountWaitingNewGroups

--- Get a path's new one after a group moved (path, from, to)
M.GetPathAfterMove = TSM.GetPathAfterMove

--- List the groups a group is inside, nearest first
---@param path string
---@return string[]
function M.GetGroupsAbove(path)
  local parentPaths = {}
  local parent = TSM.GetParentGroup(path)
  while parent ~= "" do
    parentPaths[#parentPaths + 1] = parent
    parent = TSM.GetParentGroup(parent)
  end

  return parentPaths
end

--- List the group at path and every group under it
---@param path string
---@return string[]
function M.GetGroupsUnder(path)
  local foundPaths = {}
  for _, groupPath in ipairs(Core.FileSystem.GetGroupPaths()) do
    if Core.FileSystem.IsUnder(groupPath, path) then
      foundPaths[#foundPaths + 1] = groupPath
    end
  end

  return foundPaths
end

--- Write what's waiting into TSM's saved groups, which TSM loads next
local function WriteGroupChanges()
  for _, problem in ipairs(TSM.WriteGroupChanges()) do M:Print(problem) end
end

--- Write what's waiting as the UI unloads. Any exit but Sync's cancels it first, all but the Do Not Sell changes
local function OnLogout()
  if not Core.Sync.IsReloading() then
    M.CancelOnExit()
  end
  WriteGroupChanges()
end

-- OnLogout writes the changes, so the core asks whether it's on before a Sync from chat reloads
Core.Sync.SetExitWriter(function() return M.enabled and true or false end)

--- TSM's group data

--- Get TSM's item string for a link
function M.GetItemString(link)
  return TSM.GetItemString(link)
end

--- Check whether items can be moved: TSM is loaded and has a profile
---@return boolean canMove, string|nil reason
function M.CanMoveItems()
  local items, reason = TSM.GetProfileTable("groupItems")
  return items ~= nil, reason
end

--- Get the item's group right now, waiting moves counted
function M.GetCurrentGroup(itemString)
  return TSM.GetCurrentGroup(itemString)
end

--- Write a group's path as players read it: "Sell`Mats" is "Sell > Mats"
function M.FormatPath(path)
  if not path then
    return "Ungrouped"
  end
  return TSM.FormatGroup(path)
end

--- Count the item moves waiting for the reload
M.CountWaitingItems = TSM.CountWaitingItems

--- List what the dev tooltip says about a group's row
---@param path string the group's path as shown now
---@return table fields { { name, value }, ... }
function M.GetGroupDevFields(path)
  return {
    { "Items waiting to move in", tostring(TSM.CountWaitingInto(path)) },
    { "New group waiting for a reload", tostring(TSM.IsGroupWaiting(path)) },
  }
end

M.CountGroupMoves = TSM.CountWaitingGroupMoves

--- Count everything waiting for the reload
M.CountWaiting = TSM.CountWaiting

M.GetPendingMove = TSM.GetWaitingMove

--- Moving an item

M.NO_GROUP_LINE = "%s is in no group already."

local lastWarning, lastWarningAt = nil, 0

--- Say in chat why a move can't be done, but not the same line twice within a few seconds
function M.Warn(message)
  local now = GetTime and GetTime() or 0
  if message == lastWarning and now - lastWarningAt < WARN_REPEAT_SECONDS then
    return
  end

  lastWarning, lastWarningAt = message, now
  M:Print(message)
end

--[[
  Move an item into the group at path, or out of every group when path is nil. Also returns true when it was refused,
  which chat has said
]]
function M.AssignItem(itemString, path, link)
  -- Equipment takes only gear and Keys only keys. Not in FileSystem.Move: RoboTools' own moves must skip this
  local refusal = Core.DNSGroup.GetItemRefusal(itemString, path, link)
  if refusal then
    M:Print(refusal)
    return false, true
  end

  local isChanged, reason = Core.FileSystem.Move(itemString, path, link)
  if reason then
    M.Warn(reason)
    return false, true
  end

  return isChanged
end

--- Take an item out of its group, into none
---@param itemString string TSM's item string
---@param link string|nil the item's link, for the chat line and the after-reload message
---@return boolean
function M.TakeOut(itemString, link)
  if not M.CanMoveItems() then
    -- This says why it can't
    M.AssignItem(itemString, nil, link)
    return false
  end

  if M.GetCurrentGroup(itemString) == nil then
    M:Print(("%s is already ungrouped."):format(link or itemString))
    return false
  end

  return (M.AssignItem(itemString, nil, link))
end

--- The sidebar's tree

--- List the items in the bags as one text, whatever slots they sit in
local function GetCarriedText()
  local items, seenLinks = {}, {}
  for _, entry in ipairs(Core.Bags.ReadSlots("bags").entries) do
    if entry.link and not seenLinks[entry.link] then
      seenLinks[entry.link] = true
      items[#items + 1] = entry.link
    end
  end

  table.sort(items)
  return table.concat(items, "\n")
end

-- What the bags held when the tree was last built
local lastCarried

--- Build the tree the sidebar shows: the groups, and in each its items that are in the bags or waiting to move there
---@return table[] nodes
function M.BuildFileTree()
  local nodes = Core.FileSystem.BuildTree(true)
  M.loadingItems = nodes.loading
  lastCarried = GetCarriedText()
  return nodes
end

--- Check whether the bags hold other items than when the tree was built
---@return boolean
function M.HaveCarriedItemsChanged()
  return GetCarriedText() ~= lastCarried
end

--[[
  Properties: what its window shows of a group or an item, { name, icon, rows, boxes }. A box is { key, label, isOn,
  canSet, reason, tip, note, set, module }, where canSet = false grays it, reason says why and set(isOn) does it.
]]

--- Write where a group's Do Not Sell comes from when it isn't its own
local function BuildDNSNote(path, isDNS, from, offFrom)
  if offFrom and offFrom ~= path then
    return ("off from %s"):format(M.FormatPath(offFrom))
  end

  if offFrom then
    if Core.FileSystem.IsDNSGroup(Core.FileSystem.GetParent(path)) then
      return "sells inside a Do Not Sell group"
    end
    return nil
  end

  if isDNS and from ~= path then
    return ("from %s"):format(M.FormatPath(from))
  end
end

--- Write a group's item count, split into its own and its subgroups'
local function BuildItemCountWords(node)
  local ownCount, totalCount = node.ownItemCount or 0, node.itemCount or 0
  if #(node.children or {}) == 0 then
    return tostring(totalCount)
  end
  return ("%d (%d here, %d in subgroups)"):format(totalCount, ownCount, totalCount - ownCount)
end

--- Write whether TSM has a group as it's shown
local function BuildSyncedWords(node)
  if node.ownSynced == false then
    return "No, a change waits for Sync"
  end
  return node.synced == false and "No, a subgroup's change waits" or "Yes"
end

--- Get the icon of a group's job, or the plain one
local function GetGroupIcon(groupType)
  if groupType ~= "own" and groupType ~= "dns" then
    local typeInfo = Core.FileSystem.GetGroupTypeInfo(groupType)
    if typeInfo and typeInfo.icon then
      return typeInfo.icon
    end
  end

  return GROUP_ICON
end

--- Build a group's Do Not Sell box
local function BuildDNSBox(path)
  local isDNS, from, offFrom = Core.FileSystem.IsDNSGroup(path)
  local canSet, reason = M.CanSetGroupDNS(path, not isDNS)
  return {
    key = "dns",
    label = "Do Not Sell",
    isOn = isDNS and true or false,
    canSet = canSet and true or false,
    reason = reason,
    note = BuildDNSNote(path, isDNS, from, offFrom),
    set = function(isOn) M.SetGroupDNS(path, isOn) end,
  }
end

--- Get a group's Properties
---@param path string
---@return table|nil
function M.GetGroupProperties(path)
  local FileSystem = Core.FileSystem
  local node = FileSystem.GetTreeNode(path)
  if not node then
    return nil
  end

  local dnsBox = BuildDNSBox(path)
  local parent = FileSystem.GetParent(path)
  return {
    name = FileSystem.GetName(path),
    icon = GetGroupIcon(node.groupType),
    rows = {
      { "Location", parent == "" and "Top level" or M.FormatPath(parent) },
      { "Items", BuildItemCountWords(node) },
      { "Synced with TSM", BuildSyncedWords(node) },
    },
    boxes = { dnsBox },
  }
end

--- Write an item's Do Not Sell in words. It comes from Blizzard or from its group, never from the item
local function BuildItemDNSWords(record)
  if not record.isDNS then
    return "No"
  end

  if record.dnsFrom == Core.FileSystem.DNS_BLIZZARD then
    return "Yes, it can't be sold or moved"
  end

  return ("Yes, from %s"):format(M.FormatPath(record.dnsFrom))
end

--- Build the Equipment box, grayed on for an item in one of Blizzard's equipment sets
local function BuildEquipmentBox(itemString, link, name)
  local flag = M.LIST_FLAGS.equipment
  local isMarked = flag.has(itemString)
  local box = {
    key = "equipment",
    label = flag.name,
    isOn = isMarked,
    canSet = true,
    set = function(isOn)
      if flag.has(itemString) ~= isOn then
        flag.toggle(itemString, link)
      end
    end,
  }

  if Core.Item.IsInEquipmentSet(Core.Item.GetItemID(itemString)) then
    box.isOn, box.canSet, box.note = true, false, "in an equipment set"
    box.reason = "It's in one of your equipment sets, so RoboTools keeps it. Take it out of the set to change this."
  elseif not isMarked and not Core.Item.IsWearable(itemString) then
    box.canSet, box.reason = false, Core.DNSGroup.GetNotWearableLine(name, itemString)
  elseif flag.inGroup(itemString) then
    box.tip = "Off takes it out of the Equipment group, into no group."
  end

  return box
end

--- Get an item's Properties
---@param itemString string
---@param link string|nil its link, for the chat lines
---@return table
function M.GetItemProperties(itemString, link)
  local itemID = Core.Item.GetItemID(itemString)
  local record = Core.FileSystem.GetItemRecord(itemString, itemID and Core.Item.GetSlotFacts(itemID) or nil)
  local name = record.info.name or itemString

  return {
    name = name,
    icon = Core.Item.GetIcon(itemString),
    rows = {
      { "TSM group", M.FormatPath(record.folder) },
      { "Item ID", tostring(itemID or record.key or itemString) },
      { Core.Config.SUGGEST_NAME, Core.Suggest.GetSuggestText(record.suggest or {}) },
      { "Do Not Sell", BuildItemDNSWords(record) },
      { "Synced with TSM", M.GetPendingMove(itemString) and "No, a move waits for Sync" or "Yes" },
    },
    boxes = { BuildEquipmentBox(itemString, link, name) },
  }
end

--- Groups, for the sidebar's menu and its drags

--- Pick the name a new group's box starts with: the first of "New group", "New group 2"... not taken inside parent
---@param parent string|nil
---@return string
function M.GetNewGroupName(parent)
  local takenNames = {}
  for _, path in ipairs(Core.FileSystem.GetGroupPaths()) do
    if Core.FileSystem.GetParent(path) == (parent or "") then
      takenNames[Core.Order.GetPlainName(Core.FileSystem.GetName(path)):lower()] = true
    end
  end

  local name, count = NEW_GROUP_NAME, 1
  while takenNames[name:lower()] do
    count = count + 1
    name = ("%s %d"):format(NEW_GROUP_NAME, count)
  end

  return name
end

--- Make a group inside parent
function M.CreateGroup(name, parent)
  local path, reason = Core.FileSystem.CreateGroup(name, parent)
  if not path then
    M:Print(reason)
  end
  return path
end

--- Rename a group, saying in chat why when it can't
function M.RenameGroup(path, name)
  local newPath, reason = Core.FileSystem.RenameGroup(path, name)
  if not newPath then
    M:Print(reason)
  end
  return newPath
end

--- Move a group inside another
function M.MoveGroupInto(path, toParent)
  local newPath, reason = Core.FileSystem.MoveGroupInto(path, toParent)
  if not newPath then
    M:Print(reason)
  end
  return newPath
end

--- Check where a group would go inside another: its new path, or nil
function M.CheckMoveGroupInto(path, toParent)
  return (Core.FileSystem.CheckMoveGroupInto(path, toParent))
end

--- Move a group right above or below one beside it. A group's place is the number its name starts with, so this renames
function M.PlaceGroup(path, besidePath, isBelow)
  local queuedCount, reason, renames = Core.Order.Move(path, besidePath, isBelow)
  if reason then
    M:Print(reason)
  end

  if queuedCount > 0 and renames then
    return renames
  end
  return {}
end

--- Check whether a group could go next to besidePath
function M.CanPlaceGroup(path, besidePath, isBelow)
  return (Core.Order.CanMove(path, besidePath, isBelow))
end

--- Delete a group and the groups in it. Their items go up a level
function M.DeleteGroup(path)
  local isDeleted, reason = Core.FileSystem.DeleteGroup(path)
  if not isDeleted then
    M:Print(reason)
  end
  return isDeleted
end

--- Check whether a group is Do Not Sell once the waiting edits are written
function M.IsGroupDNS(path)
  return (Core.FileSystem.IsDNSGroup(path))
end

--- Check whether a group's Do Not Sell can be turned on or off
function M.CanSetGroupDNS(path, isOn)
  return Core.FileSystem.CanSetDNS(path, isOn and true or false)
end

--- Turn a group's Do Not Sell on or off, for its whole branch. TSM's operations come off or back at Sync
function M.SetGroupDNS(path, isOn)
  local isSet, reason = Core.FileSystem.SetDNS(path, isOn and true or false)
  if not isSet then
    M:Print(reason)
    return false
  end

  -- TSM hears of it at Sync, unless this only took a waiting edit back
  local isShared = Core.SharedGroups.GetView() ~= nil
  local isWaiting = TSM.GetDNSEdit(path) ~= nil or (isShared and not Core.FileSystem.IsSynced(path))
  M:Print(
    ("%s is %s%s."):format(
      M.FormatPath(path),
      isOn and "Do Not Sell" or "no longer Do Not Sell",
      isWaiting and " once you Sync" or ""
    )
  )
  return true
end

--- Login lines and cancelling

--- List the login lines: how many changes a plain reload cancelled, and what TSM picked up
---@return table lines
function M.GetLoginLines()
  local lines = {}
  local cancelledCount = TSM.TakeCancelledOnExit()
  if cancelledCount > 0 then
    lines[#lines + 1] = ("Your reload came without Sync, so %d waiting group %s %s cancelled."):format(
      cancelledCount,
      cancelledCount == 1 and "change" or "changes",
      cancelledCount == 1 and "was" or "were"
    )
  end

  local keptCount, droppedMoves = TSM.VerifyMoves()
  if not keptCount then
    return lines
  end

  if keptCount > 0 then
    lines[#lines + 1] = ("TSM picked up %d group %s."):format(keptCount, keptCount == 1 and "move" or "moves")
  end

  if #droppedMoves > 0 then
    lines[#lines + 1] = ("TSM didn't keep %d (its group was renamed or deleted before the reload): %s"):format(
      #droppedMoves,
      table.concat(droppedMoves, ", ")
    )
  end

  return lines
end

--- Cancel what waits. keepDNS leaves the Do Not Sell changes, since without them TSM is free to post the item
function M.CancelPending(keepDNS)
  return TSM.CancelWaiting(keepDNS and M.IsDNSMove or nil)
end

--- Cancel what waits, all but the Do Not Sell changes, and save how many for the next login's line
function M.CancelOnExit()
  return TSM.CancelWaitingOnExit(M.IsDNSMove)
end

--- Start up

--- Add the login line for RoboTools folders that just became waiting TSM groups
local function AddUpgradeLoginLine(upgradedCount)
  ns.Suite.AddLoginLine(M, "saying your RoboTools folders are TSM groups now", function()
    return (
      "Your RoboTools folders are TSM groups now: %d %s waiting. Open Groups on your bags, then "
      .. "Sync, to write them into TSM."
    ):format(upgradedCount, upgradedCount == 1 and "change is" or "changes are")
  end)
end

--- Start the module: its page, the exit hook, what TSM picked up and the sidebar
function M:OnEnable()
  M.CreateOptions()
  TSM.OnWaitingChanged(function() M.OnPendingChanged() end)

  -- Sync's reload writes the changes. Any other exit cancels them first, all but the Do Not Sell ones
  M:RegisterEvent("PLAYER_LOGOUT", OnLogout, "making your new TSM groups and moving your groups")

  -- TSM loaded the last session's moves as it started, so a login line says what it picked up
  if TSM.StartMoves() then
    ns.Suite.AddLoginLine(M, "checking the group moves TSM picked up", M.GetLoginLines)
  end

  -- A DNS tree that was waiting is built now (the reload was Sync) or forgotten (it was cancelled)
  Core.DNSGroup.ReconcileBuild()

  -- An earlier build's RoboTools-only folders become waiting new groups
  local upgradedCount = Core.FileSystem.UpgradeOldFolders()
  if upgradedCount > 0 then
    AddUpgradeLoginLine(upgradedCount)
  end

  M.EnableDNS()
  M.EnableUI()

  M.OnPendingChanged()
end
