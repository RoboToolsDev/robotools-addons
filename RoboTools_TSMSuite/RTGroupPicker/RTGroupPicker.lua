-- RT Group Picker (RoboTools: TSM Enhancement Suite module; was Group Picker): your TSM groups beside RT Bags, like
-- a file browser: drag an item from the bags onto a group to move it, drag a group onto another, right-click a
-- group for New subgroup / Rename / Delete / Do Not Sell. The groups are the core's file system
-- (Core/Engine/FileSystem.lua: TSM's groups, every change waiting for Sync). No click on a bag item does anything of
-- ours: a right-click in the bags only uses the item.
--
-- How a change gets to TSM is the core's (Core/Engine/TSM/Moves.lua: the waiting changes, the backup before the first
-- one, the TSM profile a batch belongs to, writing, cancelling). TSM only reads its groups when it loads, so a
-- change waits: it is counted in the sidebar's footer (Sync writes it and reloads, Cancel throws it away), the rest
-- of the Suite shows it already, and after the reload one chat line says what TSM picked up. This file is the
-- module's thin callers over the core, plus the chat lines. Only Sync keeps what waits: a plain /reload, a logout
-- or a quit cancels it (moves into a Do Not Sell group stay, DoNotSell.lua) and the next login says how many.
-- With RT Bags open, all of it happens in a sidebar docked beside the bags: your groups, each with its eye (show
-- it as a section in the bags), and an item dragged onto a group goes into it.
-- Files, in load order: RTGroupPicker.lua (this: settings, the callers into the core, the chat lines; no frames),
-- DoNotSell.lua (the waiting moves into a Do Not Sell group; no frames), ListFlags.lua (Equipment set by hand; no
-- frames), Picker.lua (the footer's controls), Sidebar.lua (the sidebar and the start-up),
-- Options.lua (its page).

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

-- ============================================================================
-- Saved settings: RoboTools_TSMSuiteDB.modules.RTGroupPicker (account-wide: TSM groups are per TSM
-- profile, not per realm, so no profiles here; the key was GroupPicker until the RT rename, the root migration 2 in
-- Suite.lua moves it)
--   schema = 5 (1: first saved settings; 2: global.sizes key follows the picker's new frame name;
--     3: the hover box and its Hover key setting are gone (the core's RT Dev Tooltip replaced them): drops
--     global.focusKey. Never reuse that key;
--     4: the waiting moves are the Suite's now (global.moves, Core/Engine/TSM/Moves.lua): drops global.pending,
--     global.newGroups, global.groupMoves and global.lastMoves. Never reuse those keys;
--     5: the picker popup is gone, and its size was all global.sizes ever held: drops global.sizes (a
--     window of this module's that gets a size grip later starts the table again, under its own frame name).)
--   global.buttonPos: where the waiting-moves bar was dragged to, up to 1.6.8. Not used any more: the waiting
--     changes show in the sidebar's footer.
--   global.panelCollapsed = false while the sidebar beside your bags is open (missing = shut)
--   global.panelSplit: where the line between the groups and the rows under them was dragged to. Not used any
--     more: the sidebar has no rows under its groups (it was added without a schema bump; never reuse the key).
--   (The waiting moves, new groups and group moves are the Suite's: Core/Engine/TSM/Moves.lua.)
-- ============================================================================

-- What migration 2 renames (frozen: migrations never change): the picker window's old and new frame names
local OLD_PICKER_NAME, NEW_PICKER_NAME = "RoboToolsGroupPicker", "RoboTools_RTGroupPickerWindow"
local NEW_GROUP_NAME = "New group" -- what a new group's name box starts with (then "New group 2", ...)

local M = Core:NewModule("RTGroupPicker", {
  title = "RT Group Picker",
  order = 2, -- (every module list: right after RT Bags)
  partOf = "RTBags", -- (it docks on RT Bags: listed under it, off with it)
  -- (its one line: on its page, in the setup and in its tips)
  description = "RT Group Picker allows you to drag items from your bags into your TSM groups.",
  schema = 5,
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
    -- 5: the saved window sizes go: the picker popup was the module's one sized window (the sidebar has no size of
    -- its own), and it went. Only this table is touched (it also runs on a backup's own settings part).
    [5] = function(saved)
      if type(saved.global) == "table" then saved.global.sizes = nil end
    end,
  },
  profiles = false,
  defaults = { global = {}, profile = {} },
  -- (only how a window was left, not a setting: a backup's "(Active)" doesn't compare it, Core/Engine/Reset.lua)
  windowState = { "panelCollapsed" },
})
ns.RTGroupPicker = M


-- Picker.lua redraws the waiting changes (the sidebar's footer) here; called whenever they change
function M.PendingChanged() end

-- ============================================================================
-- New groups and group moves: the sidebar's menus make a group inside the group right-clicked (New subgroup), or
-- at the top level (the empty room's New group; never a hidden default inside DNS: the popup always says where it
-- goes). TSM can't take a new group mid-session, so it waits
-- like a move does: the Suite shows it right away, and it's written to TSM's saved groups as the UI reloads or the
-- game closes (PLAYER_LOGOUT), starting with its parent group's operations, like a group made on TSM's own Groups
-- page. All of it is the core's (Core/Engine/TSM/Moves.lua); these are the module's names for it.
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

-- The group at `path` and every group under it, as shown now
---@param path string
---@return string[]
function M.GroupsUnder(path)
  local found = {}
  for _, groupPath in ipairs(Core.FileSystem.FolderPaths()) do
    if Core.FileSystem.IsUnder(groupPath, path) then found[#found + 1] = groupPath end
  end
  return found
end

-- Writes what's waiting into TSM's saved groups (the reload or logout is under way: TSM loads them next). A change
-- that doesn't fit is said in chat and skipped; the rest goes on.
local function WriteGroupChanges()
  for _, problem in ipairs(TSM.WriteGroupChanges()) do M:Print(problem) end
end

-- The reload or logout is under way. Only Sync (Core.Sync.IsReloading) keeps the waiting changes: any other reload,
-- /reload, logout or quit cancels them first (moves into a Do Not Sell group stay), and the next login says how many.
local function OnLogout()
  if not Core.Sync.IsReloading() then M.CancelOnExit() end
  WriteGroupChanges()
end
-- (this hook is what writes what waits: the core asks whether it is on before Sync from chat reloads)
Core.Sync.SetExitWriter(function() return M.enabled and true or false end)

-- ============================================================================
-- TSM's group data, as the core hands it out (Core/Engine/TSM.lua and Core/Engine/TSM/)
-- ============================================================================

-- TSM's item string for a link (or nil)
function M.ItemString(link)
  return TSM.ItemString(link)
end

-- Whether TSM's group data is there to move items in (TSM is loaded and a profile is active): true, or false + why
-- not, in plain words
---@return boolean canMove, string|nil why
function M.CanMoveItems()
  local items, why = TSM.ProfileTable("groupItems")
  return items ~= nil, why
end

-- The item's group right now (moves TSM hasn't loaded yet count: they're in the same table)
function M.CurrentGroup(itemString)
  return TSM.CurrentGroup(itemString)
end

-- "Sell > Mats" from "Sell`Mats"
function M.FormatPath(path)
  if not path then return "Ungrouped" end
  return TSM.FormatGroup(path)
end

-- Number of moves waiting for a reload
M.PendingCount = TSM.WaitingItemCount

-- What the dev tooltip lists for a group's row in the sidebar's tree, on top of the tree's own lines:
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

-- What the sidebar says when an item is taken out of a group it isn't in (so it never reads like a
-- click that did nothing); %s = the item's link
M.NO_GROUP_LINE = "%s is in no group already."

local lastWarning, lastWarningAt = nil, 0
local WARN_REPEAT_SECONDS = 10

-- A move that can't be done says why in chat. The same line isn't repeated within a few seconds (a second click
-- on the same refusal), but a different reason always speaks: one line per session left a later refusal with
-- nothing said.
function M.Warn(message)
  local now = GetTime and GetTime() or 0
  if message == lastWarning and now - lastWarningAt < WARN_REPEAT_SECONDS then return end
  lastWarning, lastWarningAt = message, now
  M:Print(message)
end

-- Puts the item (TSM item string) in the group at `path`, or takes it out of every group when path is nil: the
-- core's file system does it (Core.FileSystem.Move). Returns true when it changed; when it can't be done (TSM's
-- data isn't there, a deleted group, no backup, another profile's batch waiting) it says why in chat. link is kept
-- for the after-reload message. The change is a waiting move, backed up first.
-- A second return, true: it was refused (by the group: Core.DNSGroup.RefuseItem, or by the file system), so the sidebar
-- doesn't show it as landed.
function M.Assign(itemString, path, link)
  -- (Equipment takes only gear and Keys only keys, whichever way the item came: a drop, a click with it in hand, a
  -- drag of its row; RoboTools' own moves, like the shape's build, go straight to the file system)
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

-- Takes an item out of the group it's in, to ungrouped (there is no catch-all group to fall back to).
-- It's the same waiting move as the sidebar's Take out of group (Sync writes it, Cancel throws it away), so
-- there's no chat line for the move itself; an item that's already there gets one line saying so.
-- Returns true when something was done.
---@param itemString string TSM's item string
---@param link string|nil the item's link, for the chat line and the after-reload message
---@return boolean
function M.TakeOut(itemString, link)
  if not M.CanMoveItems() then
    M.Assign(itemString, nil, link) -- (says why it can't, once)
    return false
  end
  if M.CurrentGroup(itemString) == nil then
    M:Print(("%s is already ungrouped."):format(link or itemString))
    return false
  end
  return (M.Assign(itemString, nil, link))
end

-- ============================================================================
-- Groups (the core's file system, Core/Engine/FileSystem.lua): the sidebar's right-click menu and its drags. Each waits
-- for Sync, says why in chat when it can't, and returns what the core returned.
-- ============================================================================

-- The items in your bags as one text, whatever order or slots they sit in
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
local lastCarried -- ...when the tree was last worked out

-- The tree the sidebar shows: your groups with their columns, and in each its items that are in your bags, synced or
-- waiting for Sync (a waiting one carries the gray sync mark), so every item's right-click menu (Take out of group,
-- Equipment, Properties) is there and its line can be dragged. Core.FileSystem.Tree's shape. A group that lists
-- items starts shut (TSM.CollapsedGroups); the tree draws only the rows in view, so a big profile stays cheap.
-- M.namesLoading = the items in it with no name yet ({ [item ID] = true }, or nil): the sidebar draws it again once the
-- game has one.
---@return table[] nodes
function M.FileTree()
  local nodes = Core.FileSystem.Tree(true)
  M.namesLoading = nodes.loading
  lastCarried = CarriedNow()
  return nodes
end

-- Whether the items in your bags are others than when the tree was worked out. Moving things around (a Sort is many bag
-- updates) or a stack growing changes nothing it lists, so the sidebar doesn't work it all out again for those.
---@return boolean
function M.CarriedChanged()
  return CarriedNow() ~= lastCarried
end

-- ============================================================================
-- Properties: what the window (Properties.lua) shows of a group or an item, as data: { name, icon, rows = { { label,
-- value }, ... } the facts, boxes = { { key, label, on, can, why, tip, note, set }, ... } what the player can set.
-- can = false grays a box, why = the reason in plain words; tip = its hover; note = a few words beside it; set(on)
-- does it (waiting for Sync, like the menus).
-- ============================================================================

local GROUP_ICON = "Interface\\Icons\\INV_Misc_Bag_07" -- a group with no job of its own

-- Where a group's Do Not Sell comes from, when it isn't the group's own: a group above it (FileSystem.IsDNSGroup;
-- offFrom = the group whose waiting Remove Do Not Sell answered). nil when there's nothing to add.
local function DNSNote(path, isDNS, from, offFrom)
  if offFrom then
    if offFrom ~= path then return ("off from %s"):format(M.FormatPath(offFrom)) end
    return Core.FileSystem.IsDNSGroup(Core.FileSystem.Parent(path)) and "sells inside a Do Not Sell group" or nil
  end
  return isDNS and from ~= path and ("from %s"):format(M.FormatPath(from)) or nil
end

-- A group's items: its whole branch, split into its own and its subgroups' when it has subgroups
local function ItemCountWords(node)
  local own, all = node.ownItemCount or 0, node.itemCount or 0
  if #(node.children or {}) == 0 then return tostring(all) end
  return ("%d (%d here, %d in subgroups)"):format(all, own, all - own)
end

-- Whether TSM has a group as shown: the sync mark's answer, and whose change waits
local function SyncedWords(node)
  if node.ownSynced == false then return "No, a change waits for Sync" end
  return node.synced == false and "No, a subgroup's change waits" or "Yes"
end

-- A group's Properties, or nil when there is no such group
---@param path string
---@return table|nil
function M.GroupProperties(path)
  local FileSystem = Core.FileSystem
  local node = FileSystem.TreeNode(path)
  if not node then return nil end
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
      { key = "dns", label = "Do Not Sell", on = isDNS and true or false, can = can and true or false, why = why,
        note = DNSNote(path, isDNS, from, offFrom), set = function(on) M.SetFolderDNS(path, on) end },
    },
  }
end

-- An item's Do Not Sell in words: it comes from Blizzard or from its group, never set on the item
local function ItemDNSWords(record)
  if not record.isDNS then return "No" end
  if record.dnsFrom == Core.FileSystem.DNS_BLIZZARD then return "Yes, it can't be sold or moved" end
  return ("Yes, from %s"):format(M.FormatPath(record.dnsFrom))
end

-- The Equipment box: M.LIST_FLAGS' toggle, grayed where it can't change anything (one of Blizzard's equipment sets
-- keeps it on, an item that can't be worn never is)
local function EquipmentBox(itemString, link, name)
  local flag = M.LIST_FLAGS.equipment
  local isMarked = flag.has(itemString)
  local box = { key = "equipment", label = flag.name, on = isMarked, can = true,
    set = function(on)
      if flag.has(itemString) ~= on then flag.toggle(itemString, link) end
    end }
  if Core.Item.IsInEquipmentSet(Core.Item.ItemID(itemString)) then
    box.on, box.can, box.note = true, false, "in an equipment set"
    box.why = "It's in one of your equipment sets, so RoboTools keeps it. Take it out of the set to change this."
  elseif not isMarked and not Core.Item.IsWearable(itemString) then
    box.can, box.why = false, Core.DNSGroup.NotWearableLine(name)
  elseif flag.inGroup(itemString) then
    box.tip = "Off takes it out of the Equipment group, into no group."
  end
  return box
end

-- An item's Properties: its RoboTools record (Core.FileSystem.Stat), asked with the item's facts, by the item (no bag
-- slot here), so an item in one of your equipment sets reads Equipment like in its tooltip outside your bags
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

-- The name a new group's box starts with, so OK alone makes a group: "New group", then "New group 2", "New group 3"...,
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

-- (The file system calls a group a folder: these callers keep its names.)
-- Makes a group inside `parent` ("" = the top level), waiting for the reload. Returns its path, or nil.
function M.NewFolder(name, parent)
  local path, why = Core.FileSystem.NewFolder(name, parent)
  if not path then M:Print(why) end
  return path
end

-- Renames a group. Returns its new path, or nil.
function M.RenameFolder(path, name)
  local newPath, why = Core.FileSystem.RenameFolder(path, name)
  if not newPath then M:Print(why) end
  return newPath
end

-- Moves a group inside another ("" = the top level). Returns its new path, or nil.
function M.MoveFolder(path, toParent)
  local newPath, why = Core.FileSystem.MoveFolder(path, toParent)
  if not newPath then M:Print(why) end
  return newPath
end

-- Whether a group could go inside another (the sidebar lights the places it can). Returns the new path, or nil.
function M.CheckMoveFolder(path, toParent)
  return (Core.FileSystem.CheckMoveFolder(path, toParent))
end

-- Moves a group next to one beside it (below = right after it): its new place is its number in TSM (a group's
-- place among its neighbours is the number its name starts with), and it waits for the reload like any move. Says
-- why in chat when it can't. Returns the renames it queued ({ from, to }).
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

-- Whether a group is Do Not Sell as the windows show it: what TSM will say once the waiting edits are written
-- (FileSystem.IsDNSGroup: TSM lists no operation for it, or a waiting edit on it or above it answers)
function M.IsFolderDNS(path)
  return (Core.FileSystem.IsDNSGroup(path))
end

-- Whether Do Not Sell could be turned on or off for a group, with nothing changed and nothing said (the menu grays
-- "Remove Do Not Sell" and shows why). Returns true, or false + why not (FileSystem.CanSetDNS).
function M.CanSetFolderDNS(path, on)
  return Core.FileSystem.CanSetDNS(path, on and true or false)
end

-- Turns Do Not Sell on or off for a group: an edit that waits for Sync, shown at once (FileSystem.SetDNS). On:
-- everything in it and in the groups under it is kept, and TSM's operations come off at Sync. Off: they come back,
-- for the whole branch. Asking for what the group reads anyway takes its waiting edit back. Says so, or why not.
function M.SetFolderDNS(path, on)
  local done, why = Core.FileSystem.SetDNS(path, on and true or false)
  if not done then
    M:Print(why)
    return false
  end
  -- (one short line: what happens to its operations is in Properties and the dev tooltip. TSM hears of it at Sync, so
  -- the line says so, unless this only took a waiting edit back)
  local waits = TSM.DNSEdit(path) ~= nil
  M:Print(("%s is %s%s."):format(M.FormatPath(path), on and "Do Not Sell" or "no longer Do Not Sell",
    waits and " once you Sync" or ""))
  return true
end

-- After the reload: what TSM picked up, and what a plain reload cancelled (login lines: the Suite says them)
---@return table lines
function M.Verify()
  local lines = {}
  local cancelled = TSM.TakeCancelledOnExit()
  if cancelled > 0 then
    lines[#lines + 1] = ("Your reload came without Sync, so %d waiting group %s %s cancelled."):format(
      cancelled, cancelled == 1 and "change" or "changes", cancelled == 1 and "was" or "were")
  end
  local kept, dropped = TSM.VerifyMoves()
  if not kept then return lines end
  if kept > 0 then
    lines[#lines + 1] = ("TSM picked up %d group %s."):format(kept, kept == 1 and "move" or "moves")
  end
  if #dropped > 0 then
    lines[#lines + 1] = ("TSM didn't keep %d (its group was renamed or deleted before the reload): %s"):format(
      #dropped, table.concat(dropped, ", "))
  end
  return lines
end

-- Undoes every waiting move: each item goes back to the group it was in before (or out of groups if it wasn't in
-- one), in the TSM profile the moves were made in. TSM hasn't loaded them yet, so no reload is needed. An item
-- moved again inside /tsm since is left as /tsm has it. keepDNS = leave the moves into a Do Not Sell group waiting
-- (cancelling would leave TSM free to post a DNS item). Returns how many were undone.
function M.CancelPending(keepDNS)
  return TSM.CancelWaiting(keepDNS and M.IsDNSMove or nil)
end

-- A reload or logout without Sync: cancels every waiting change but the moves into a Do Not Sell group, and saves
-- how many for the next login's line (M.Verify). Returns how many changes were cancelled.
function M.CancelOnExit()
  return TSM.CancelWaitingOnExit(M.IsDNSMove)
end

-- ============================================================================
-- Start up
-- ============================================================================

function M:OnEnable()
  M.CreateOptions()
  -- (the sidebar's footer redraws whenever the core says the waiting changes changed)
  TSM.OnWaitingChanged(function() M.PendingChanged() end)
  -- New groups from the last session were written to TSM as it ended, and TSM has loaded them by now. This
  -- session's are written the same way, as the UI reloads or the game closes.
  M:RegisterEvent("PLAYER_LOGOUT", OnLogout, "making your new TSM groups and moving your groups")
  -- The moves from before the reload / logout aren't waiting any more (TSM loads them as it starts), so the
  -- footer never comes back with them. TSM loads its groups during login; the check runs with the login lines (a
  -- few seconds in, said by the Suite), and says what it picked up.
  local S = ns.Suite
  if TSM.StartMoves() then S.AddLoginLine(M, "checking the group moves TSM picked up", M.Verify) end
  -- A DNS tree that was waiting is built now (the reload was Sync) or forgotten (it was cancelled)
  Core.DNSGroup.Reconcile()
  -- An earlier build's RoboTools-only folders become waiting new groups (there is one kind of group now, TSM's)
  local upgraded = Core.FileSystem.Upgrade()
  if upgraded > 0 then
    S.AddLoginLine(M, "saying your RoboTools folders are TSM groups now", function()
      return ("Your RoboTools folders are TSM groups now: %d %s waiting. Open Groups on your bags, then " ..
        "Sync, to write them into TSM."):format(upgraded, upgraded == 1 and "change is" or "changes are")
    end)
  end
  M.EnableDNS()
  M.EnableUI()
  M.PendingChanged() -- (every time: the foot hears that nothing is waiting, group moves and new groups included)
end
