-- RT Group Picker (RoboTools: TSM Enhancement Suite module; was Group Picker): Alt+right-click an item (or drag
-- it onto the sidebar) and pick its TSM group from a menu of your group tree. (Alt+left-click never reached the Suite
-- in game, so Alt+right-click is the one key: Robot's call.) The Ctrl+Alt hover box that used to show an item's group
-- is the core's RT Dev Tooltip now (Core/UI/DevTooltip.lua).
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
--   global.panelSplit = the group tree's share (0 to 1) of the room it shares with the rows under it, where the
--     player dragged the line between them (missing = the rows get all the room they need). Added without a
--     schema bump: nothing old to change, and an older version just ignores it.
--   (The DNS flag's list is the Suite's, Core.DoNotSell, not saved here. The waiting moves, new groups, group
--   moves and the Undo offer are the Suite's too: Core/TSM/Moves.lua.)
-- ============================================================================

-- The keys: the click that opens the menu on a bag or bank item, and the one that takes it out of its group (named
-- once in Core/Config.lua for every text that mentions them; Sidebar.lua checks them, ClickKind).
local CLICK_KEYS_TEXT = Core.Config.PICKER_CLICK_KEYS
local REMOVE_KEYS_TEXT = Core.Config.PICKER_REMOVE_KEYS

-- What migration 2 renames (frozen: migrations never change): the picker window's old and new frame names
local OLD_PICKER_NAME, NEW_PICKER_NAME = "RoboToolsGroupPicker", "RoboTools_RTGroupPickerWindow"

local M = Core:NewModule("RTGroupPicker", {
  title = "RT Group Picker",
  description = CLICK_KEYS_TEXT .. " a bag item to put it in a TSM group, " .. REMOVE_KEYS_TEXT ..
    " to take it out.\nOff: those clicks do nothing on your items.",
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
M.CLICK_KEYS_TEXT = CLICK_KEYS_TEXT
M.REMOVE_KEYS_TEXT = REMOVE_KEYS_TEXT

M.VERIFY_DELAY = 4 -- seconds after login before checking what TSM picked up (TSM loads its groups first)

-- Picker.lua redraws the waiting moves (its bar, the sidebar's foot) here; called whenever they change
function M.PendingChanged() end

-- ============================================================================
-- New groups and group moves: "+ New group" in the sidebar makes a group inside the group picked in the tree, or
-- at the top level when none is (nothing picked, or an item that's in no group, means the top level, not a hidden
-- default inside DNS; the popup always says where it goes). TSM can't take a new group mid-session, so it waits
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

-- The group at `path` and every group under it, as shown now
---@param path string
---@return string[]
function M.GroupsUnder(path)
  local found = {}
  for _, groupPath in ipairs(TSM.GroupPaths()) do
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

-- The item's group right now, including moves TSM hasn't loaded yet (they're in the same table)
M.CurrentGroup = TSM.CurrentGroup

-- "Sell > Mats" from "Sell`Mats"
function M.FormatPath(path)
  if not path then return "Ungrouped" end
  return TSM.FormatGroup(path)
end

-- The line under an item that says where it is: "TSM group: Sell > Mats", plus "in an equipment set" for an
-- item in one of your equipment sets (it counts as Equipment everywhere in the Suite, grouped or not) and "DNS"
-- for one on the DNS flag's list
function M.GroupLine(itemString, path)
  local line = "TSM group: " .. M.FormatPath(path)
  local itemID = type(itemString) == "string" and itemString:match("^i:(%d+)")
  if itemID and Core.Item.IsInEquipmentSet(tonumber(itemID)) then line = line .. ", in an equipment set" end
  if Core.DoNotSell.IsDNS(itemString) then line = line .. ", " .. Core.Config.DNS_NAME end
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

-- Puts the item (TSM item string) in `path`, or takes it out of its group when path is nil. Returns true
-- when it was written; when it can't be done (no items table, a deleted group, no backup, another profile's
-- batch waiting) it says why in chat. link is kept for the after-reload message. The first move of a batch is
-- backed up first.
function M.Assign(itemString, path, link)
  local changed, why = TSM.AssignGroup(itemString, path, link)
  if why then M.Warn(why) end
  return changed
end

-- Takes an item out of the group it's in (Ctrl+Alt+right-click): back to its catalog group when TSM has that
-- group, else out of groups. It's the same waiting move as the sidebar's Ungroup (a reload writes it, Cancel and
-- Undo work), so there's no chat line for the move itself; an item that's already there gets one line saying so.
-- An item on the DNS list is taken off it the way Remove from DNS does (that says what happened). Returns true
-- when something was done.
---@param itemString string TSM's item string
---@param link string|nil the item's link, for the chat line and the after-reload message
---@return boolean
function M.TakeOut(itemString, link)
  if not M.ItemsTable() then
    M.Assign(itemString, nil, link) -- (says why it can't, once)
    return false
  end
  -- A DNS item: the same as Remove from DNS (off the list, and out of TSM's DNS group to its catalog group or
  -- ungrouped), so the list and TSM's DNS group never drift apart. It says so in one line.
  if Core.DoNotSell.IsDNS(itemString) then
    M.RemoveFromDNS(itemString, link)
    return true
  end
  local home = Core.Catalog.Path(itemString)
  if home and not TSM.GroupExists(home) then home = nil end
  if M.CurrentGroup(itemString) == home then
    M:Print(("%s is already %s."):format(link or itemString, home and ("in " .. M.FormatPath(home)) or "ungrouped"))
    return false
  end
  return M.Assign(itemString, home, link)
end

-- After the reload: one line saying what TSM picked up
function M.Verify()
  local cancelled = TSM.TakeCancelledOnExit()
  if cancelled > 0 then
    M:Print(("Your reload came without Confirm & Reload, so %d waiting group %s %s cancelled."):format(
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
  M.EnableDNS()
  M.EnableUI()
  M.PendingChanged() -- (every time: the bar hears that nothing is waiting, group moves and new groups included)
end
