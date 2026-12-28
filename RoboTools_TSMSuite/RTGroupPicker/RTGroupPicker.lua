--[[
  RT Group Picker: the TSM groups in a sidebar beside RT Bags, like a file browser. Items from the bags and whole groups
  are dragged onto a group to move them, and a group's right-click has the rest.
  No click on a bag item does anything of ours: a right-click in the bags only uses the item.

  The groups are the core's (Core/Engine/FileSystem.lua), and so is how a change gets to TSM
  (Core/Engine/TSM/Moves.lua).
  TSM reads its groups only when it loads, so a change waits: the Suite shows it at once, Sync writes it and reloads,
  and Cancel throws it away. A plain /reload, a logout or a quit cancels it too, and the next login says how many. Do
  Not Sell changes aren't cancelled (DoNotSell.lua), except on a new group that's cancelled itself.
  This file has the settings, the calls into the core and the chat lines, and makes no frames.
]]

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

--[[
  Saved settings, through M.db: account-wide, since TSM's groups go by TSM profile, not by realm
  global.panelCollapsed: false while the sidebar beside the bags is open, nothing saved means shut
  Old keys, never to be used again: global.focusKey, pending, newGroups, groupMoves, lastMoves, buttonPos, panelSplit
  global.sizes is gone too, but a window here that gets a size grip may start it again, under its own frame name.
]]

-- The picker window's frame name before and after migration 2 (frozen: a migration never changes)
local OLD_PICKER_NAME, NEW_PICKER_NAME = "RoboToolsGroupPicker", "RoboTools_RTGroupPickerWindow"
local NEW_GROUP_NAME = "New group" -- what a new group's name box starts with (then "New group 2", ...)

local M = Core:NewModule("RTGroupPicker", {
  title = "RT Group Picker",
  order = 2, -- right after RT Bags in every module list
  partOf = "RTBags", -- it docks on RT Bags: listed under it, off with it
  -- Shown on its page, in the setup and in its tips
  description = "RT Group Picker allows you to drag items from your bags into your TSM groups.",
  schema = 5,
  migrations = {
    -- The picker's saved size moves to its new frame name, unless one is there already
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
    -- The hover box is gone, and its Hover key setting goes with it
    [3] = function(saved)
      if type(saved.global) == "table" then
        saved.global.focusKey = nil
      end
    end,
    -- The waiting moves are in the Suite's settings now, so the old copies go. TSM has the old item moves already
    [4] = function(saved)
      if type(saved.global) ~= "table" then
        return
      end
      saved.global.pending, saved.global.newGroups = nil, nil
      saved.global.groupMoves, saved.global.lastMoves = nil, nil
    end,
    -- The picker popup is gone, and it was this module's only window with a saved size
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

--- Show the waiting changes again. Picker.lua puts its own function here, and it's called whenever they change
function M.PendingChanged() end

--[[
  New groups and group moves. TSM can't take one while the game runs, so it waits like an item's move does: the Suite
  shows it right away, and Sync's reload writes it into TSM's saved groups (OnLogout, below).
  A new group starts with its parent group's operations, like one made on TSM's own Groups page.
  All of it is the core's (Core/Engine/TSM/Moves.lua), and these are the module's names for it.
]]

--- Get the group a new group goes inside: parent when TSM has it (waiting ones count), else "", the top level
M.NewGroupParent = TSM.NewGroupParent

--[[
  Make a new group inside parent (the top level when left out), waiting for the reload. Returns its path, or nil and
  why.
  A name with > in it is a group inside a group ("Food > Fish"), and the ones above it are made too.
]]
M.NewGroup = TSM.AddWaitingGroup

--- Count the new groups waiting for the reload
M.NewGroupCount = TSM.WaitingNewGroupCount

--- Move a group and all in it into another ("" is the top level), at the reload. Returns its new path, or nil and why
M.MoveGroup = TSM.MoveWaitingGroup

--- Get a path's new one after a group moved (path, from, to), so the UI keeps its picked group and its eyes in step
M.MovedGroupPath = TSM.MovePath

--- List the groups a group is inside, nearest first: "Sell`Mats`Cloth" gives "Sell`Mats", then "Sell"
---@param path string
---@return string[]
function M.GroupsAbove(path)
  local above = {}
  local parent = TSM.ParentGroup(path)
  while parent ~= "" do
    above[#above + 1] = parent
    parent = TSM.ParentGroup(parent)
  end

  return above
end

--- List the group at path and every group under it, as shown now
---@param path string
---@return string[]
function M.GroupsUnder(path)
  local found = {}
  for _, groupPath in ipairs(Core.FileSystem.FolderPaths()) do
    if Core.FileSystem.IsUnder(groupPath, path) then
      found[#found + 1] = groupPath
    end
  end

  return found
end

--- Write what's waiting into TSM's saved groups, which TSM loads next. A change that doesn't fit only gets a chat line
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

-- OnLogout is what writes the changes, so the core asks whether it's on before Sync from chat reloads
Core.Sync.SetExitWriter(function() return M.enabled and true or false end)

--- TSM's group data, as the core hands it out

--- Get TSM's item string for a link, or nil
function M.ItemString(link)
  return TSM.ItemString(link)
end

--- Check whether items can be moved: TSM is loaded and has a profile. Returns true, or false and why in plain words
---@return boolean canMove, string|nil why
function M.CanMoveItems()
  local items, why = TSM.ProfileTable("groupItems")
  return items ~= nil, why
end

--- Get the item's group right now, counting moves TSM hasn't loaded yet
function M.CurrentGroup(itemString)
  return TSM.CurrentGroup(itemString)
end

--- Write a group's path as players read it: "Sell`Mats" is "Sell > Mats"
function M.FormatPath(path)
  if not path then
    return "Ungrouped"
  end
  return TSM.FormatGroup(path)
end

--- Count the item moves waiting for the reload
M.PendingCount = TSM.WaitingItemCount

--- List what the dev tooltip says about a group's row in the sidebar's tree, on top of the tree's own lines
---@param path string the group's path as shown now
---@return table fields { { name, value }, ... }
function M.GroupDevFields(path)
  return {
    { "Items waiting to move in", tostring(TSM.WaitingInto(path)) },
    { "New group waiting for a reload", tostring(TSM.IsGroupWaiting(path)) },
  }
end

--- Count the group moves waiting for the reload
M.GroupMoveCount = TSM.WaitingGroupMoveCount

--- Count everything waiting for the reload: item moves, new groups, group moves and Do Not Sell changes
M.WaitingCount = TSM.WaitingCount

--- Get the waiting move for an item, or nil
M.PendingMove = TSM.WaitingMove

--- Moving an item

-- Said when an item is taken out of a group it isn't in, so it never reads like a click that did nothing
M.NO_GROUP_LINE = "%s is in no group already."

local lastWarning, lastWarningAt = nil, 0
local WARN_REPEAT_SECONDS = 10

--- Say in chat why a move can't be done. The same line isn't repeated within a few seconds, another one always shows
function M.Warn(message)
  local now = GetTime and GetTime() or 0
  if message == lastWarning and now - lastWarningAt < WARN_REPEAT_SECONDS then
    return
  end

  lastWarning, lastWarningAt = message, now
  M:Print(message)
end

--[[
  Move an item into the group at path, or out of every group when path is nil: a waiting move, backed up first.
  Returns true when it changed. When it's refused, chat says why and it returns false and true, so the sidebar doesn't
  show it as landed. link is kept for the message after the reload.
]]
function M.Assign(itemString, path, link)
  -- Equipment takes only gear and Keys only keys, whichever way the item came. RoboTools' own moves skip this
  local refused = Core.DNSGroup.RefuseItem(itemString, path, link)
  if refused then
    M:Print(refused)
    return false, true
  end

  local changed, why = Core.FileSystem.Move(itemString, path, link)
  if why then
    M.Warn(why)
    return false, true
  end

  return changed
end

--[[
  Take an item out of its group, into none. Returns true when something was done.
  It's a waiting move like the others, so it gets no chat line. An item that's in no group already, or a move that can't
  be made, gets one that says so.
]]
---@param itemString string TSM's item string
---@param link string|nil the item's link, for the chat line and the after-reload message
---@return boolean
function M.TakeOut(itemString, link)
  if not M.CanMoveItems() then
    -- This says why it can't
    M.Assign(itemString, nil, link)
    return false
  end

  if M.CurrentGroup(itemString) == nil then
    M:Print(("%s is already ungrouped."):format(link or itemString))
    return false
  end

  return (M.Assign(itemString, nil, link))
end

--[[
  Groups, for the sidebar's right-click menu and its drags. The core's file system calls a group a folder, and these
  keep its names. A change waits for Sync, and chat says why when it can't be made.
]]

--- List the items in the bags as one text, whatever order or slots they sit in
local function CarriedNow()
  local items, seen = {}, {}
  for _, entry in ipairs(Core.Bags.Read("bags").entries) do
    if entry.link and not seen[entry.link] then
      seen[entry.link] = true
      items[#items + 1] = entry.link
    end
  end

  table.sort(items)
  return table.concat(items, "\n")
end

-- What the bags held when the tree was last built
local lastCarried

--[[
  Build the tree the sidebar shows, in Core.FileSystem.Tree's shape: the groups, and in each its items that are in the
  bags. An item moving to a group is listed there until Sync, in the bags or not, with a gray sync mark, so it has its
  menu and can be dragged. Gray junk and items in no group are left out.
  A group is folded or open as it is in the bags. One the bags have no fold for starts shut, unless the picked group or
  a waiting item is in it (TSM.CollapsedGroups). The tree draws only the rows in view, so a big profile stays cheap.
  M.namesLoading: { [item ID] = true } for its items with no name yet, or nil. The sidebar draws it again once one
  comes.
]]
---@return table[] nodes
function M.FileTree()
  local nodes = Core.FileSystem.Tree(true)
  M.namesLoading = nodes.loading
  lastCarried = CarriedNow()
  return nodes
end

--- Check whether the bags hold other items than when the tree was built. A Sort or a growing stack changes nothing
---@return boolean
function M.CarriedChanged()
  return CarriedNow() ~= lastCarried
end

--[[
  Properties: what the window (Properties.lua) shows of a group or an item: { name, icon, rows, boxes }.
  rows: the facts, { { label, value }, ... }
  boxes: what the player can set, { { key, label, on, can, why, tip, note, set }, ... }. can = false grays a box, and
  why is the reason in plain words. tip is its hover, note a few words beside it.
  set(on) does it, the same way as its menu entry.
  module: whose box it is, when that's another module (RT Bags' eye).
]]

local GROUP_ICON = "Interface\\Icons\\INV_Misc_Bag_07" -- a group with no job of its own

--[[
  Write where a group's Do Not Sell comes from when it isn't its own, or nil when there's nothing to add.
  offFrom is the group whose waiting Remove Do Not Sell answered (FileSystem.IsDNSGroup).
]]
local function DNSNote(path, isDNS, from, offFrom)
  if offFrom then
    if offFrom ~= path then
      return ("off from %s"):format(M.FormatPath(offFrom))
    end

    return Core.FileSystem.IsDNSGroup(Core.FileSystem.Parent(path)) and "sells inside a Do Not Sell group" or nil
  end

  return isDNS and from ~= path and ("from %s"):format(M.FormatPath(from)) or nil
end

--- Write a group's item count: its whole branch, split into its own and its subgroups' when it has subgroups
local function ItemCountWords(node)
  local own, all = node.ownItemCount or 0, node.itemCount or 0
  if #(node.children or {}) == 0 then
    return tostring(all)
  end
  return ("%d (%d here, %d in subgroups)"):format(all, own, all - own)
end

--- Write whether TSM has a group as it's shown, and whose change waits when it doesn't
local function SyncedWords(node)
  if node.ownSynced == false then
    return "No, a change waits for Sync"
  end
  return node.synced == false and "No, a subgroup's change waits" or "Yes"
end

--- Get a group's Properties, or nil when there's no such group
---@param path string
---@return table|nil
function M.GroupProperties(path)
  local FileSystem = Core.FileSystem
  local node = FileSystem.TreeNode(path)
  if not node then
    return nil
  end

  local isDNS, from, offFrom = FileSystem.IsDNSGroup(path)
  local can, why = M.CanSetFolderDNS(path, not isDNS)
  local parent = FileSystem.Parent(path)
  local typeInfo = node.groupType ~= "own" and node.groupType ~= "dns" and FileSystem.GroupTypeInfo(node.groupType)
  return {
    name = FileSystem.Name(path),
    icon = typeInfo and typeInfo.icon or GROUP_ICON,
    rows = {
      { "Location", parent == "" and "Top level" or M.FormatPath(parent) },
      { "Items", ItemCountWords(node) },
      { "Synced with TSM", SyncedWords(node) },
    },
    boxes = {
      {
        key = "dns",
        label = "Do Not Sell",
        on = isDNS and true or false,
        can = can and true or false,
        why = why,
        note = DNSNote(path, isDNS, from, offFrom),
        set = function(on) M.SetFolderDNS(path, on) end,
      },
    },
  }
end

--- Write an item's Do Not Sell in words. It comes from Blizzard or from its group, never from the item
local function ItemDNSWords(record)
  if not record.isDNS then
    return "No"
  end

  if record.dnsFrom == Core.FileSystem.DNS_BLIZZARD then
    return "Yes, it can't be sold or moved"
  end

  return ("Yes, from %s"):format(M.FormatPath(record.dnsFrom))
end

--- Build the Equipment box, grayed on for an item in one of Blizzard's equipment sets, off for one that can't be worn
local function EquipmentBox(itemString, link, name)
  local flag = M.LIST_FLAGS.equipment
  local isMarked = flag.has(itemString)
  local box = {
    key = "equipment",
    label = flag.name,
    on = isMarked,
    can = true,
    set = function(on)
      if flag.has(itemString) ~= on then
        flag.toggle(itemString, link)
      end
    end,
  }
  if Core.Item.IsInEquipmentSet(Core.Item.ItemID(itemString)) then
    box.on, box.can, box.note = true, false, "in an equipment set"
    box.why = "It's in one of your equipment sets, so RoboTools keeps it. Take it out of the set to change this."
  elseif not isMarked and not Core.Item.IsWearable(itemString) then
    box.can, box.why = false, Core.DNSGroup.NotWearableLine(name, itemString)
  elseif flag.inGroup(itemString) then
    box.tip = "Off takes it out of the Equipment group, into no group."
  end

  return box
end

--- Get an item's Properties, looked up by the item, not a bag slot, so one in an equipment set reads Equipment
---@param itemString string
---@param link string|nil its link, for the chat lines
---@return table
function M.ItemProperties(itemString, link)
  local itemID = Core.Item.ItemID(itemString)
  local record = Core.FileSystem.Stat(itemString, itemID and Core.Item.SlotFacts(itemID) or nil)
  local name = record.info.name or itemString
  return {
    name = name,
    icon = Core.Item.Icon(itemString),
    rows = {
      { "TSM group", M.FormatPath(record.folder) },
      { "Item ID", tostring(itemID or record.key or itemString) },
      { Core.Config.SUGGEST_NAME, Core.Suggest.Text(record.suggest or {}) },
      { "Do Not Sell", ItemDNSWords(record) },
      { "Synced with TSM", M.PendingMove(itemString) and "No, a move waits for Sync" or "Yes" },
    },
    boxes = { EquipmentBox(itemString, link, name) },
  }
end

--[[
  Pick the name a new group's box starts with, so OK alone makes a group: "New group", "New group 2", "New group 3"...
  It's the first one not taken inside parent ("" is the top level). The numbers in front of names don't count.
]]
---@param parent string|nil
---@return string
function M.NewGroupName(parent)
  local taken = {}
  for _, path in ipairs(Core.FileSystem.FolderPaths()) do
    if Core.FileSystem.Parent(path) == (parent or "") then
      taken[Core.Order.PlainName(Core.FileSystem.Name(path)):lower()] = true
    end
  end

  local name, count = NEW_GROUP_NAME, 1
  while taken[name:lower()] do
    count = count + 1
    name = ("%s %d"):format(NEW_GROUP_NAME, count)
  end

  return name
end

--- Make a group inside parent ("" is the top level). Returns its path, or nil
function M.NewFolder(name, parent)
  local path, why = Core.FileSystem.NewFolder(name, parent)
  if not path then
    M:Print(why)
  end
  return path
end

--- Rename a group. Returns its new path, or nil
function M.RenameFolder(path, name)
  local newPath, why = Core.FileSystem.RenameFolder(path, name)
  if not newPath then
    M:Print(why)
  end
  return newPath
end

--- Move a group inside another ("" is the top level). Returns its new path, or nil
function M.MoveFolder(path, toParent)
  local newPath, why = Core.FileSystem.MoveFolder(path, toParent)
  if not newPath then
    M:Print(why)
  end
  return newPath
end

--- Check where a group would go inside another: its new path, or nil. The sidebar lights the places it can go
function M.CheckMoveFolder(path, toParent)
  return (Core.FileSystem.CheckMoveFolder(path, toParent))
end

--[[
  Move a group right above or below one beside it. A group's place is the number its name starts with, so this renames.
  Returns the renames it queued, { { from, to }, ... }, or an empty list.
]]
function M.PlaceFolder(path, beside, below)
  local queued, why, renames = Core.Order.Move(path, beside, below)
  if why then
    M:Print(why)
  end
  return queued > 0 and renames or {}
end

--- Check whether a group could go next to beside. The sidebar draws its line only where it can
function M.CanPlaceFolder(path, beside, below)
  return (Core.Order.CanMove(path, beside, below))
end

--- Delete a group and the groups in it. Their items go up a level. Returns true when it did
function M.DeleteFolder(path)
  local deleted, why = Core.FileSystem.DeleteFolder(path)
  if not deleted then
    M:Print(why)
  end
  return deleted
end

--- Check whether a group is Do Not Sell as the windows show it: what TSM will say once the waiting edits are written
function M.IsFolderDNS(path)
  return (Core.FileSystem.IsDNSGroup(path))
end

--- Check whether a group's Do Not Sell can be turned on or off, changing nothing. Returns true, or false and why
function M.CanSetFolderDNS(path, on)
  return Core.FileSystem.CanSetDNS(path, on and true or false)
end

--[[
  Turn a group's Do Not Sell on or off: it shows at once and waits for Sync. Chat says so, or why not.
  On: everything in it and in the groups under it is kept, and TSM's operations come off at Sync.
  Off: the operations come back, for the whole branch.
  Asking for what the group would read without its waiting edit takes that edit back.
]]
function M.SetFolderDNS(path, on)
  local done, why = Core.FileSystem.SetDNS(path, on and true or false)
  if not done then
    M:Print(why)
    return false
  end

  -- TSM hears of it at Sync, so the line says so, unless this only took a waiting edit back
  local waits = TSM.DNSEdit(path) ~= nil
  M:Print(
    ("%s is %s%s."):format(
      M.FormatPath(path),
      on and "Do Not Sell" or "no longer Do Not Sell",
      waits and " once you Sync" or ""
    )
  )
  return true
end

--- List the login lines: how many changes a plain reload cancelled, and what TSM picked up
---@return table lines
function M.Verify()
  local lines = {}
  local cancelled = TSM.TakeCancelledOnExit()
  if cancelled > 0 then
    lines[#lines + 1] = ("Your reload came without Sync, so %d waiting group %s %s cancelled."):format(
      cancelled,
      cancelled == 1 and "change" or "changes",
      cancelled == 1 and "was" or "were"
    )
  end

  local kept, dropped = TSM.VerifyMoves()
  if not kept then
    return lines
  end

  if kept > 0 then
    lines[#lines + 1] = ("TSM picked up %d group %s."):format(kept, kept == 1 and "move" or "moves")
  end

  if #dropped > 0 then
    lines[#lines + 1] = ("TSM didn't keep %d (its group was renamed or deleted before the reload): %s"):format(
      #dropped,
      table.concat(dropped, ", ")
    )
  end

  return lines
end

--[[
  Cancel what waits: each item goes back to the group it was in before, in the TSM profile the moves were made in.
  TSM hasn't loaded them yet, so this needs no reload. An item moved again inside /tsm since is left as /tsm has it.
  keepDNS leaves the Do Not Sell changes waiting, since cancelling them would leave TSM free to post the item.
  Returns how many item moves were undone.
]]
function M.CancelPending(keepDNS)
  return TSM.CancelWaiting(keepDNS and M.IsDNSMove or nil)
end

--- Cancel what waits, all but the Do Not Sell changes, and save how many for the next login's line. Returns how many
function M.CancelOnExit()
  return TSM.CancelWaitingOnExit(M.IsDNSMove)
end

--- Start up

function M:OnEnable()
  M.CreateOptions()
  -- The open sidebar draws its tree again whenever what's waiting changes
  TSM.OnWaitingChanged(function() M.PendingChanged() end)

  -- Sync's reload writes the changes. Any other exit cancels them first, all but the Do Not Sell ones
  M:RegisterEvent("PLAYER_LOGOUT", OnLogout, "making your new TSM groups and moving your groups")

  -- TSM loaded the last session's moves as it started, so they aren't waiting. A login line says what it picked up
  local S = ns.Suite
  if TSM.StartMoves() then
    S.AddLoginLine(M, "checking the group moves TSM picked up", M.Verify)
  end

  -- A DNS tree that was waiting is built now (the reload was Sync) or forgotten (it was cancelled)
  Core.DNSGroup.Reconcile()

  -- An earlier build's RoboTools-only folders become waiting new groups
  local upgraded = Core.FileSystem.Upgrade()
  if upgraded > 0 then
    S.AddLoginLine(M, "saying your RoboTools folders are TSM groups now", function()
      return (
        "Your RoboTools folders are TSM groups now: %d %s waiting. Open Groups on your bags, then "
        .. "Sync, to write them into TSM."
      ):format(upgraded, upgraded == 1 and "change is" or "changes are")
    end)
  end

  M.EnableDNS()
  M.EnableUI()

  -- For a sidebar that's open already
  M.PendingChanged()
end
