-- RT Group Picker (RoboTools: TSM Enhancement Suite module; was Group Picker): your groups beside RT Bags, like a
-- file browser (Robot 2026-12-06): drag an item from the bags onto a group to move it, drag a group onto another,
-- right-click a group for New group / Rename / Delete / Do Not Sell. The groups are the core's file system
-- (Core/FileSystem.lua: TSM's groups, every change waiting for Confirm & Reload). No click on a bag item does
-- anything of ours any more (the Alt+right-click and Ctrl+Alt+right-click hooks are gone): a right-click in the
-- bags only uses the item.
--
-- How the move works: TSM_API can read groups but not change them, so the move is written where TSM keeps
-- them, TSM's group items table (item string -> group path; Core/TSM.lua knows the key). TSM holds that same
-- table (LibTSMTypes Group.Load), so TSM saves our change, but its in-memory copy only re-reads it on load:
-- TSM sees the move after one /reload. Until then the waiting moves are counted on screen (Confirm & Reload, or
-- Cancel moves to undo them), and the rest of the Suite already shows each item in its new group (the core
-- hears about every waiting move); after the reload one chat line confirms what TSM picked up.
-- The waiting moves themselves live in the core (Core/TSM/Moves.lua: the store, the backup before the first
-- move, the TSM profile each batch belongs to, writing, cancelling). This file is the module's thin callers over
-- it, plus the chat lines. Only Confirm & Reload keeps the waiting moves (Robot 2026-12-06, ADR 0011): a plain
-- /reload, a logout or a quit cancels them (the DNS mirror moves stay) and the next login says how many.
-- With RT Bags open, all of it happens in a sidebar docked beside the bags: your groups, each with its
-- eye (show it as a section in the bags), and an item dragged onto a group goes into it.
-- Files: RTGroupPicker.lua (this: settings, the callers into the core's moves; no frames), DoNotSell.lua (the DNS
-- flag: add, remove, the DNS mirror, the login sync; no frames), Picker.lua (the waiting moves, the picker),
-- Sidebar.lua (the sidebar and the start-up), Options.lua (its page).

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

-- ============================================================================
-- Saved settings: RoboTools_TSMSuiteDB.modules.RTGroupPicker (account-wide: TSM groups are per TSM
-- profile, not per realm, so no profiles here; the key was GroupPicker until the RT rename, the root migration 2 in
-- Suite.lua moves it)
--   schema = 4 (1: first saved settings; 2: global.sizes key follows the picker's new frame name;
--     3: the hover box and its Hover key setting are gone (the core's RT Dev Tooltip replaced them): drops
--     global.focusKey. Never reuse that key;
--     4: the waiting moves moved to the Suite's settings (global.moves, Core/TSM/Moves.lua): drops global.pending,
--     global.newGroups, global.groupMoves and global.lastMoves. Never reuse those keys.)
--   global.buttonPos: where the waiting-moves bar was dragged to, up to 1.6.8. Not used any more: the bar
--     shows in the middle of the screen, or in the sidebar's foot while that's open.
--   global.panelCollapsed = false while the sidebar beside your bags is open (missing = shut)
--   global.panelSplit: where the line between the groups and the rows under them was dragged to. Not used any
--     more: the sidebar has no rows under its groups (it was added without a schema bump; never reuse the key).
--   (The DNS flag's list is the Suite's, Core.DoNotSell, not saved here. The waiting moves, new groups, group
--   moves and the Undo offer are the Suite's too: Core/TSM/Moves.lua.)
-- ============================================================================

-- What migration 2 renames (frozen: migrations never change): the picker window's old and new frame names
local OLD_PICKER_NAME, NEW_PICKER_NAME = "RoboToolsGroupPicker", "RoboTools_RTGroupPickerWindow"
local NEW_GROUP_NAME = "New group" -- what a new group's name box starts with (then "New group 2", ...)

local M = Core:NewModule("RTGroupPicker", {
  title = "RT Group Picker",
  partOf = "RTBags", -- (it docks on RT Bags: listed under it, off with it; Robot after UAT 1zb r8)
  description = "Your folders beside RT Bags, like a file browser: drag an item from your bags onto a folder to " ..
    "move it there; right-click a folder for New folder, Rename, Delete and Do Not Sell.\nOff: no folders sidebar.",
  schema = 4,
  migrations = {
    -- 2: the RT rename renamed the picker's frame, and global.sizes is keyed by frame name: move its saved size
    -- over (a size already saved under the new name wins; the old key is cleared either way)
    [2] = function(saved)
      local sizes = type(saved.global) == "table" and saved.global.sizes
      if type(sizes) ~= "table" or sizes[OLD_PICKER_NAME] == nil then return end
      if sizes[NEW_PICKER_NAME] == nil then sizes[NEW_PICKER_NAME] = sizes[OLD_PICKER_NAME] end
      sizes[OLD_PICKER_NAME] = nil
    end,
    -- 3: the Hover key setting is gone with the hover box: its saved key goes too
    [3] = function(saved)
      if type(saved.global) == "table" then saved.global.focusKey = nil end
    end,
    -- 4: the waiting moves live in the core now (the Suite's settings): the old copies go. Item moves had been
    -- written into TSM already; at most the after-reload line and one Undo offer are lost.
    [4] = function(saved)
      if type(saved.global) ~= "table" then return end
      saved.global.pending, saved.global.newGroups = nil, nil
      saved.global.groupMoves, saved.global.lastMoves = nil, nil
    end,
  },
  profiles = false,
  -- (global.sizes[window name] = { width, height }: the picker's size once it's resized)
  defaults = { global = { sizes = {} }, profile = {} },
})
ns.RTGroupPicker = M

M.VERIFY_DELAY = 4 -- seconds after login before checking what TSM picked up (TSM loads its groups first)

-- Picker.lua redraws the waiting moves (its bar, the sidebar's foot) here; called whenever they change
function M.PendingChanged() end

-- ============================================================================
-- New groups and group moves: the sidebar's menus make a group inside the group right-clicked (New subgroup), or
-- at the top level (the empty room's New group; never a hidden default inside DNS: the popup always says where it
-- goes). TSM can't take a new group mid-session, so it waits
-- like a move does: the Suite shows it right away, and it's written to TSM's saved groups as the UI reloads or the
-- game closes (PLAYER_LOGOUT), starting with its parent group's operations, like a group made on TSM's own Groups
-- page. All of it is the core's (Core/TSM/Moves.lua); these are the module's names for it.
-- ============================================================================

-- The group a new group goes inside: `parent` when TSM has a group by that path (waiting ones count), else ""
-- (the top level)
M.NewGroupParent = TSM.NewGroupParent

-- A new group inside `parent` (the top level when left out), waiting for the reload. name = its name, or several
-- with > between them for a group inside a group ("Food > Fish"; the ones above it are made too). Returns its
-- path, or nil + why not.
M.NewGroup = TSM.AddWaitingGroup

-- How many new groups are waiting for the reload
M.NewGroupCount = TSM.WaitingNewGroupCount

-- Whether a group could be moved inside another (or to the top level, toParent = ""), and the path it would
-- have then. Nothing is changed. Returns the new path, or nil + why not.
M.CheckGroupMove = TSM.CheckGroupMove

-- Moves a group, and everything in it, inside another group (or to the top level, toParent = ""). It waits for
-- the reload like every other change. Returns the group's new path, or nil + why not.
M.MoveGroup = TSM.MoveWaitingGroup

-- A path after a group move: where `path` is once the group `from` has gone to `to` (the UI keeps what it holds
-- on to, like its picked group and the groups' eyes, in step with it)
M.MovedGroupPath = TSM.MovePath

-- The groups a group is inside, nearest first ("Sell`Mats`Cloth" -> "Sell`Mats", "Sell"; none for a top-level one)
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

-- The folder at `path` and every folder under it (RT folders and TSM groups), as shown now
---@param path string
---@return string[]
function M.GroupsUnder(path)
  local found = {}
  for _, groupPath in ipairs(Core.FileSystem.FolderPaths()) do
    if type(groupPath) == "string" and M.MovedGroupPath(groupPath, path, "") ~= groupPath then
      found[#found + 1] = groupPath
    end
  end
  return found
end

-- The group moves the last reload wrote, undone: the same moves the other way round, last one first, waiting
-- like any other. Returns how many, or nil + why not.
M.UndoLastMoves = TSM.UndoLastMoves

-- Whether the sidebar has group moves to offer to undo
M.CanUndoMoves = TSM.CanUndoMoves

-- Writes what's waiting into TSM's saved groups (the reload or logout is under way: TSM loads them next). A change
-- that doesn't fit is said in chat and skipped; the rest goes on.
local function WriteGroupChanges()
  for _, problem in ipairs(TSM.WriteGroupChanges()) do M:Print(problem) end
end

-- The reload or logout is under way. Only Confirm & Reload (M.isReloading) keeps the waiting changes: any other
-- reload, /reload, logout or quit cancels them first (the DNS mirror moves stay), and the next login says how many.
local function OnLogout()
  if not M.isReloading then M.CancelOnExit() end
  WriteGroupChanges()
end

-- ============================================================================
-- TSM's group data (read through TSM_API where it can, the items table directly for the write)
-- ============================================================================

-- TSM's item string for a link (or nil)
function M.ItemString(link)
  return TSM.ItemString(link)
end

-- TSM's items table for the active profile, or nil + why not (said in plain words)
function M.ItemsTable()
  return TSM.ProfileTable("groupItems")
end

-- "i:9292" from "i:9292::1:12750" (pets: "p:123")
M.BaseString = TSM.BaseItemString

-- The key an item is grouped under in TSM's table: its own string, or its base item's (TSM groups every
-- variant of a base item that's grouped). nil when it isn't grouped.
M.StoredKey = TSM.StoredItemKey

-- The key a new (ungrouped) item gets, the way TSM's Groups page adds items (the core knows the rule)
M.NewKey = TSM.NewItemKey

-- The item's group right now (moves TSM hasn't loaded yet count: they're in the same table)
function M.CurrentGroup(itemString)
  return TSM.CurrentGroup(itemString)
end

-- "Sell > Mats" from "Sell`Mats"
function M.FormatPath(path)
  if not path then return "Ungrouped" end
  return TSM.FormatGroup(path)
end

-- The line under an item that says where it is: "TSM group: Sell > Mats", plus "in an equipment set" for an item
-- in one of your equipment sets (it counts as Equipment everywhere in the Suite, grouped or not) and "DNS" for a
-- Do Not Sell one (Blizzard's default, or in a Do Not Sell group: ADR 0014)
function M.GroupLine(itemString, path)
  local line = "TSM group: " .. M.FormatPath(path)
  local itemID = type(itemString) == "string" and itemString:match("^i:(%d+)")
  if itemID and Core.Item.IsInEquipmentSet(tonumber(itemID)) then line = line .. ", in an equipment set" end
  if Core.FileSystem.IsDNS(itemString) then line = line .. ", " .. Core.Config.DNS_NAME end
  return line
end

-- Number of moves waiting for a reload
M.PendingCount = TSM.WaitingItemCount

-- What the dev tooltip lists for a group's row in the picker's or the sidebar's tree, on top of the tree's own lines:
-- how many items are waiting to move into the group, and whether the group itself is a new one waiting
---@param path string the group's path as shown now
---@return table fields { { name, value }, ... }
function M.GroupDevFields(path)
  return {
    { "Items waiting to move in", tostring(TSM.WaitingInto(path)) },
    { "New group waiting for a reload", tostring(TSM.IsGroupWaiting(path)) },
  }
end

-- How many group moves are waiting for the reload
M.GroupMoveCount = TSM.WaitingGroupMoveCount

-- Everything waiting for a reload: the moves, the new groups and the group moves
M.WaitingCount = TSM.WaitingCount

-- The waiting move for an item, or nil
M.PendingMove = TSM.WaitingMove

-- ============================================================================
-- The move
-- ============================================================================

local lastWarning, lastWarningAt = nil, 0
local WARN_REPEAT_SECONDS = 10

-- A move that can't be done says why in chat. The same line isn't repeated within a few seconds (a second click
-- on the same refusal), but a different reason always speaks: UAT 1p step 10b got no line because an earlier
-- one had used up the session's only one.
function M.Warn(message)
  local now = GetTime and GetTime() or 0
  if message == lastWarning and now - lastWarningAt < WARN_REPEAT_SECONDS then return end
  lastWarning, lastWarningAt = message, now
  M:Print(message)
end

-- Puts the item (TSM item string) in the folder at `path` (an RT folder or a TSM group), or takes it out of every
-- folder when path is nil: the core's file system does it (Core.FileSystem.Move). Returns true when it changed;
-- when it can't be done (no items table, a deleted folder, no backup, another profile's batch waiting) it says why
-- in chat. link is kept for the after-reload message. A TSM change is a waiting move, backed up first.
-- A second return, true: the group refused the item (Equipment, Keys: Core.DNSGroup.RefuseItem), so the sidebar
-- doesn't show it there.
function M.Assign(itemString, path, link)
  -- (Equipment takes only gear and Keys only keys, whichever way the item came: a drop, a click with it in hand, a
  -- drag of its row, the picker popup; RoboTools' own moves, like the shape's build, go straight to the file system)
  local refused = Core.DNSGroup.RefuseItem(itemString, path, link)
  if refused then
    M:Print(refused)
    return false, true
  end
  local changed, why = Core.FileSystem.Move(itemString, path, link)
  if why then M.Warn(why) end
  return changed
end

-- Takes an item out of the group it's in, to ungrouped (ADR 0021: no catalog group to fall back to).
-- It's the same waiting move as the sidebar's Take out of group (a reload writes it, Cancel and Undo work), so
-- there's no chat line for the move itself; an item that's already there gets one line saying so.
-- Returns true when something was done.
---@param itemString string TSM's item string
---@param link string|nil the item's link, for the chat line and the after-reload message
---@return boolean
function M.TakeOut(itemString, link)
  if not M.ItemsTable() then
    M.Assign(itemString, nil, link) -- (says why it can't, once)
    return false
  end
  if M.CurrentGroup(itemString) == nil then
    M:Print(("%s is already ungrouped."):format(link or itemString))
    return false
  end
  return M.Assign(itemString, nil, link)
end

-- ============================================================================
-- Groups (the core's file system, Core/FileSystem.lua): the sidebar's right-click menu and its drags. Each waits
-- for Confirm & Reload, says why in chat when it can't, and returns what the core returned.
-- ============================================================================

-- The tree the sidebar shows: your groups with their columns, and in each only the items whose move waits for Resync
-- and reload (Robot 2026-12-08: the rows are there to confirm moves before the sync; once TSM has them they go,
-- and the Items column still counts what a group holds). Core.FileSystem.Tree's shape. keepItem: the item the
-- sidebar is working on shows in its group even once TSM has it, so its right-click menu (Take out of group,
-- Equipment, Properties) is always one click away (Robot after UAT 1zb r7).
---@param keepItem string|nil an item string
function M.FileTree(keepItem)
  local function Waiting(nodes)
    local kept = {}
    for _, node in ipairs(nodes) do
      if not node.isFile or node.synced == false or (keepItem and node.itemString == keepItem) then
        if not node.isFile then node.children = Waiting(node.children or {}) end
        kept[#kept + 1] = node
      end
    end
    return kept
  end
  return Waiting(Core.FileSystem.Tree(true))
end

-- Do Not Sell in words, for Properties: whose setting it is (Blizzard's default, its own, or a group's above it)
local function DNSWords(isDNS, from, ownPath, offFrom)
  if offFrom then
    return offFrom == ownPath and "No (its own: sells inside a Do Not Sell group)"
      or ("No (from %s)"):format(M.FormatPath(offFrom))
  end
  if not isDNS then return "No" end
  if from == Core.FileSystem.DNS_BLIZZARD then return "Yes (Blizzard: it can't be sold or moved)" end
  return from == ownPath and "Yes (its own)" or ("Yes (from %s)"):format(M.FormatPath(from))
end

-- A group's Properties, one "Name: value" line each. inBags = the bags' switch in words (the sidebar reads it).
---@param path string
---@param inBags string|nil
---@return string
function M.GroupProperties(path, inBags)
  local FileSystem = Core.FileSystem
  local dns, from, offFrom = FileSystem.DNSSetting(path)
  local lines = {
    "Name: " .. FileSystem.Name(path),
    "Path: " .. M.FormatPath(path),
    "Do Not Sell: " .. DNSWords(dns, from, path, offFrom),
    "In bags: " .. (inBags or "RT Bags is off"),
    ("Items: %d (in this group, not its subgroups)"):format(TSM.GroupItemCounts()[path] or 0),
    "Synced with TSM: " .. (FileSystem.IsSynced(path) and "Yes" or "No, a change waits for Resync and reload"),
  }
  return table.concat(lines, "\n")
end

-- An item's Properties: its RoboTools record (Core.FileSystem.Stat), one "Name: value" line each
---@param itemString string
---@return string
function M.ItemProperties(itemString)
  local record = Core.FileSystem.Stat(itemString)
  local answer = record.suggest or {}
  local suggest = answer.isKept and Core.Suggest.KeptText(answer.sub)
    or Core.Config.SUGGESTIONS[answer.kind or ""] or Core.Config.NO_SUGGESTION
  local lines = {
    "Name: " .. (record.info.name or itemString),
    "Item: " .. tostring(record.key or itemString),
    "TSM group: " .. M.FormatPath(record.folder),
    "Do Not Sell: " .. DNSWords(record.isDNS, record.dnsFrom, nil),
    "Equipment: " .. (record.isEquipment and "Yes" or "No"),
    "Suggest: " .. suggest,
    "Synced with TSM: " .. (M.PendingMove(itemString) and "No, a move waits for Resync and reload" or "Yes"),
  }
  return table.concat(lines, "\n")
end

-- The name a new group's box starts with (Robot, UAT 1zb r8 N18): "New group", then "New group 2", "New group 3"...,
-- the first one not taken inside `parent` ("" = the top level; the numbers in front don't count). The player can type
-- any name over it, and rename it later like any group.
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

-- Makes a group inside `parent` ("" = the top level), waiting for the reload. Returns its path, or nil.
function M.NewFolder(name, parent)
  local path, why = Core.FileSystem.NewFolder(name, parent)
  if not path then M:Print(why) end
  return path
end

-- Renames a folder. Returns its new path, or nil.
function M.RenameFolder(path, name)
  local newPath, why = Core.FileSystem.RenameFolder(path, name)
  if not newPath then M:Print(why) end
  return newPath
end

-- Moves a folder inside another ("" = the top level). Returns its new path, or nil.
function M.MoveFolder(path, toParent)
  local newPath, why = Core.FileSystem.MoveFolder(path, toParent)
  if not newPath then M:Print(why) end
  return newPath
end

-- Whether a folder could go inside another (the sidebar lights the places it can). Returns the new path, or nil.
function M.CheckMoveFolder(path, toParent)
  return (Core.FileSystem.CheckMoveFolder(path, toParent))
end

-- Moves a group next to one beside it (below = right after it): its new place is its number in TSM (ADR 0020), and it
-- waits for the reload like any move. Says why in chat when it can't. Returns the renames it queued ({ from, to }).
function M.PlaceFolder(path, beside, below)
  local queued, why, renames = Core.Order.Move(path, beside, below)
  if why then M:Print(why) end
  return queued > 0 and renames or {}
end

-- Whether a group could go next to `beside` (the sidebar draws the line only where it can)
function M.CanPlaceFolder(path, beside, below)
  return (Core.Order.CanMove(path, beside, below))
end

-- Deletes a group and the groups in it (their items go up a level), waiting for the reload. Returns true when it did.
function M.DeleteFolder(path)
  local deleted, why = Core.FileSystem.DeleteFolder(path)
  if not deleted then M:Print(why) end
  return deleted
end

-- Whether a group is Do Not Sell by its setting, its own or a group's above it (the deepest one that answers wins,
-- FileSystem.DNSSetting)
function M.IsFolderDNS(path)
  return (Core.FileSystem.DNSSetting(path))
end

-- Turns Do Not Sell on or off for a group: everything in it (and in the groups under it) is kept, and TSM's
-- operations come off it at Confirm & Reload (off: they come back). The same answer as the group above saves no
-- setting of its own; off inside a Do Not Sell group is saved as off and gets TSM operations of its own (ADR 0021).
-- Says so.
function M.SetFolderDNS(path, on)
  local FileSystem = Core.FileSystem
  local above = FileSystem.DNSSetting(FileSystem.Parent(path)) and true or false
  local value = on and true or false
  if value == above then value = nil end
  local done, why = FileSystem.SetFolderAttr(path, FileSystem.DNS_ATTR, value)
  if not done then
    M:Print(why)
    return false
  end
  -- (one short line, Robot UAT 1zb r5 N19: what happens to its operations is in Properties and the dev tooltip)
  M:Print(("%s is %s."):format(M.FormatPath(path), on and "Do Not Sell now" or "no longer Do Not Sell"))
  return true
end

-- After the reload: one line saying what TSM picked up
function M.Verify()
  local cancelled = TSM.TakeCancelledOnExit()
  if cancelled > 0 then
    M:Print(("Your reload came without Resync and reload, so %d waiting group %s %s cancelled."):format(
      cancelled, cancelled == 1 and "change" or "changes", cancelled == 1 and "was" or "were"))
  end
  local kept, dropped = TSM.VerifyMoves()
  if not kept then return end
  if kept > 0 then
    M:Print(("TSM picked up %d group %s."):format(kept, kept == 1 and "move" or "moves"))
  end
  if #dropped > 0 then
    M:Print(("TSM didn't keep %d (its group was renamed or deleted before the reload): %s"):format(
      #dropped, table.concat(dropped, ", ")))
  end
end

-- Undoes every waiting move: each item goes back to the group it was in before (or out of groups if it wasn't in
-- one), in the TSM profile the moves were made in. TSM hasn't loaded them yet, so no reload is needed. An item
-- moved again inside /tsm since is left as /tsm has it. keepDNS = leave the DNS mirror moves waiting (cancelling
-- would leave TSM free to post a DNS item). Returns how many were undone.
function M.CancelPending(keepDNS)
  return TSM.CancelWaiting(keepDNS and M.IsDNSMove or nil)
end

-- A reload or logout without Confirm & Reload: cancels every waiting change but the DNS mirror, and saves how many
-- for the next login's line (M.Verify). Returns how many changes were cancelled.
function M.CancelOnExit()
  return TSM.CancelWaitingOnExit(M.IsDNSMove)
end

-- ============================================================================
-- Start up
-- ============================================================================

function M:OnEnable()
  M.CreateOptions()
  -- (the bar and the sidebar's foot redraw whenever the core says the waiting changes changed)
  TSM.OnWaitingChanged(function() M.PendingChanged() end)
  -- New groups from the last session were written to TSM as it ended, and TSM has loaded them by now. This
  -- session's are written the same way, as the UI reloads or the game closes.
  M:RegisterEvent("PLAYER_LOGOUT", OnLogout, "making your new TSM groups and moving your groups")
  -- The moves from before the reload / logout aren't waiting any more (TSM loads them as it starts), so the
  -- waiting-moves bar never comes back with them. TSM loads its groups during login; give it a moment, then say
  -- what it picked up.
  if TSM.StartMoves() then
    C_Timer.After(M.VERIFY_DELAY, Core.Guard(M, "checking the group moves TSM picked up", M.Verify))
  end
  -- A DNS tree that was waiting is built now (the reload was Confirm & Reload) or forgotten (it was cancelled)
  Core.DNSGroup.Reconcile()
  -- An earlier build's RoboTools-only folders become waiting new groups (one kind of group, Robot 2026-12-06)
  -- ...and the old hand-set DNS list's items go into TSM's DNS group (ADR 0014)
  local upgraded, dnsMoved = Core.FileSystem.Upgrade()
  M.quietUpgrade = (upgraded > 0 or dnsMoved > 0) or nil -- (an upgrade's moves wait without the floating bar)
  if upgraded > 0 then
    M:Print(("Your RoboTools folders are TSM groups now: %d %s waiting. Open Groups on your bags, then " ..
      "Resync and reload, to write them into TSM."):format(
      upgraded, upgraded == 1 and "change is" or "changes are"))
  end
  if dnsMoved > 0 then
    M:Print(("Do Not Sell is set on groups now: %d item%s you marked DNS by hand %s moving into TSM's %s group, so " ..
      "%s stay%s DNS. Open Groups on your bags, then Resync and reload, to write it into TSM."):format(dnsMoved,
      dnsMoved == 1 and "" or "s", dnsMoved == 1 and "is" or "are",
      Core.Config.DNS_GROUP, dnsMoved == 1 and "it" or "they",
      dnsMoved == 1 and "s" or ""))
  end
  M.EnableDNS()
  M.EnableUI()
  M.PendingChanged() -- (every time: the bar hears that nothing is waiting, group moves and new groups included)
end
