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
-- hears about every waiting move: TSM.SetWaitingGroups); after the reload one chat line confirms what TSM
-- picked up.
-- With RT Bags open, all of it happens in a sidebar docked beside the bags: your groups, each with its
-- eye (show it as a section in the bags), and an item dragged onto a group goes into it.
-- Files: RTGroupPicker.lua (this: settings, TSM's groups, the moves; no frames), DoNotSell.lua (the DNS flag: add,
-- remove, the DNS mirror, the login sync; no frames), Picker.lua (the waiting moves, the picker), Sidebar.lua (the
-- sidebar and the start-up), Options.lua (its page).

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

-- ============================================================================
-- Saved settings: RoboTools_TSMSuiteDB.modules.RTGroupPicker (account-wide: TSM groups are per TSM
-- profile, not per realm, so no profiles here; the key was GroupPicker until the RT rename, the root migration 2 in
-- Suite.lua moves it)
--   schema = 3 (1: first saved settings; 2: global.sizes key follows the picker's new frame name;
--     3: the hover box and its Hover key setting are gone (the core's RT Dev Tooltip replaced them): drops
--     global.focusKey. Never reuse that key.)
--   global.pending = { [item string as written to TSM] = { to = group path or false (ungrouped),
--     from = group path or false, link = the item's link } }: moves TSM hasn't loaded yet. Checked and
--     cleared at the next login.
--   global.buttonPos: where the waiting-moves bar was dragged to, up to 1.6.8. Not used any more: the bar
--     shows in the middle of the screen, or in the sidebar's foot while that's open.
--   global.panelCollapsed = false while the sidebar beside your bags is open (missing = shut)
--   global.panelSplit = the group tree's share (0 to 1) of the room it shares with the rows under it, where the
--     player dragged the line between them (missing = the rows get all the room they need). Added without a
--     schema bump: nothing old to change, and an older version just ignores it.
--   global.newGroups = { [group path] = rev }: groups made here ("+ New group") that TSM doesn't have yet.
--     They're written to TSM's saved groups as the UI reloads or the game closes, never before (TSM can't
--     take a new group mid-session), and the list is emptied at the next login. rev = how many group moves
--     (below) were waiting when it was made: its path is in the names those moves had given by then.
--   global.groupMoves = { { from = group path, to = new group path }, ... }: groups dragged into another in
--     the sidebar, oldest first, that TSM doesn't have yet. Like new groups they're written as the UI reloads
--     or the game closes (together with the new groups, in the order things happened), and emptied at the next
--     login. Each `from` and `to` is in the names the moves before it gave.
--   global.pending[key].rev: the same count, for an item moved into a group.
--   global.lastMoves = { { from, to }, ... }: the group moves the last reload wrote to TSM, kept so the sidebar
--     can offer to undo them (that's the same moves the other way round, waiting like any other).
--   (The DNS flag's list is the Suite's, Core.DoNotSell, not saved here.)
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
  schema = 3,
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
  },
  profiles = false,
  -- (global.sizes[window name] = { width, height }: the picker's size once it's resized)
  defaults = { global = { pending = {}, newGroups = {}, groupMoves = {}, lastMoves = {}, sizes = {} }, profile = {} },
})
ns.RTGroupPicker = M
M.CLICK_KEYS_TEXT = CLICK_KEYS_TEXT
M.REMOVE_KEYS_TEXT = REMOVE_KEYS_TEXT

M.VERIFY_DELAY = 4 -- seconds after login before checking what TSM picked up (TSM loads its groups first)

-- Picker.lua redraws the waiting moves (its bar, the sidebar's foot) here; called whenever they change
function M.PendingChanged() end

-- After the waiting moves changed: the core hears which ones are waiting (so the bags, the tooltip and the
-- mailbox show each item in its new group already, before TSM has loaded the move), then our own windows
local function WaitingChanged()
  local global = M.db.global
  -- Every path here is shown under the name the waiting group moves give it by now: a path made before a move
  -- (its rev says how many moves there were) goes through the moves after it
  local newPaths = {}
  for path, rev in pairs(global.newGroups) do
    newPaths[#newPaths + 1] = TSM.MovedPath(path, global.groupMoves, tonumber(rev) or 0)
  end
  table.sort(newPaths)
  TSM.SetWaitingGroupMoves(global.groupMoves)
  TSM.SetWaitingGroupPaths(newPaths)
  local moves = {}
  for key, move in pairs(global.pending) do moves[key] = TSM.MovedPath(move.to, global.groupMoves, move.rev or 0) end
  TSM.SetWaitingGroups(moves)
  M.PendingChanged()
end

-- The group an item is in as it's shown now: the path saved for it, under the names the waiting group moves
-- give. (An item put in a group after a move already has the new name; one saved before the move has the old.)
---@param key string the item's key in TSM's items table
---@param savedPath string|nil
---@return string|nil
local function ShownPath(key, savedPath)
  if not savedPath then return nil end
  local move = M.db.global.pending[key]
  return TSM.MovedPath(savedPath, M.db.global.groupMoves, move and move.rev or 0)
end

-- ============================================================================
-- New groups: "+ New group" in the sidebar makes a group inside the group picked in the tree, or at the top
-- level when none is (nothing picked, or an item that's in no group, means the top level, not a hidden default
-- inside DNS; the popup always says where it goes). TSM can't take a new group mid-session,
-- so it waits like a move does: the Suite shows it
-- right away (the core knows: TSM.SetWaitingGroupPaths), and it's written to TSM's saved groups as the UI
-- reloads or the game closes (PLAYER_LOGOUT), starting with its parent group's operations, like a group made
-- on TSM's own Groups page.
-- ============================================================================

local NAME_SEPARATOR = ">" -- typed between a group and one inside it: "Food > Fish"

-- The group a new group goes inside: `parent` when TSM has a group by that path (waiting ones count), else ""
-- (the top level)
---@param parent string|nil
---@return string
function M.NewGroupParent(parent)
  if type(parent) == "string" and #TSM.GroupLevels(parent) > 0 and TSM.GroupExists(parent) then return parent end
  return ""
end

-- A new group inside `parent` (the top level when left out), waiting for the reload. name = its name, or several
-- with > between them for a group inside a group ("Food > Fish"; the ones above it are made too). Returns its
-- path, or nil + why not.
---@param name string
---@param parent string|nil
---@return string|nil path, string|nil why
function M.NewGroup(name, parent)
  local levels = TSM.GroupLevels(M.NewGroupParent(parent))
  local parentDepth = #levels
  for level in (type(name) == "string" and name or ""):gmatch("[^" .. NAME_SEPARATOR .. "]+") do
    level = strtrim(level)
    if level ~= "" then levels[#levels + 1] = level end
  end
  if #levels == parentDepth then return nil, "A group needs a name." end
  local path = table.concat(levels, TSM.GROUP_SEPARATOR)
  -- (TSM's own separator can't be part of a name: it would be read as another level)
  if #TSM.GroupLevels(path) ~= #levels then return nil, "A group's name can't have a ` in it." end
  if TSM.GroupExists(path, true) then return nil, ("There's already a group %s."):format(M.FormatPath(path)) end
  M.db.global.newGroups[path] = #M.db.global.groupMoves -- (its path is in the names the moves so far gave)
  WaitingChanged()
  return path
end

-- How many new groups are waiting for the reload
function M.NewGroupCount()
  local count = 0
  for _ in pairs(M.db.global.newGroups) do count = count + 1 end
  return count
end

-- Whether a group could be moved inside another (or to the top level, toParent = ""), and the path it would
-- have then. Nothing is changed. Returns the new path, or nil + why not.
---@param from string the group's path as shown now
---@param toParent string the group it would go inside, "" for the top level
---@return string|nil path, string|nil why
function M.CheckGroupMove(from, toParent)
  if type(from) ~= "string" or from == "" or not TSM.GroupExists(from) then
    return nil, "That group isn't there any more."
  end
  if type(toParent) ~= "string" or (toParent ~= "" and not TSM.GroupExists(toParent)) then
    return nil, "The group it was going into isn't there any more."
  end
  if toParent == from or toParent:sub(1, #from + 1) == from .. TSM.GROUP_SEPARATOR then
    return nil, "A group can't go inside itself."
  end
  if toParent == TSM.ParentGroup(from) then return nil, "It's already there." end
  local levels = TSM.GroupLevels(from)
  local path = toParent == "" and levels[#levels] or (toParent .. TSM.GROUP_SEPARATOR .. levels[#levels])
  if TSM.GroupExists(path, true) then
    return nil, ("There's already a group %s there."):format(M.FormatPath(path))
  end
  return path
end

-- Moves a group, and everything in it, inside another group (or to the top level, toParent = ""). It waits for
-- the reload like every other change: the Suite shows it right away (the core knows: TSM.SetWaitingGroupMoves),
-- TSM gets it as the UI reloads or the game closes. Returns the group's new path, or nil + why not.
---@param from string the group's path as shown now
---@param toParent string the group it goes inside, "" for the top level
---@return string|nil path, string|nil why
function M.MoveGroup(from, toParent)
  local path, why = M.CheckGroupMove(from, toParent)
  if not path then return nil, why end
  local moves = M.db.global.groupMoves
  moves[#moves + 1] = { from = from, to = path }
  WaitingChanged()
  return path
end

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
---@return number|nil count, string|nil why
function M.UndoLastMoves()
  local last = M.db.global.lastMoves
  if #last == 0 then return nil, "There are no group moves to undo." end
  local count = 0
  for index = #last, 1, -1 do
    local move = last[index]
    local path, why = M.MoveGroup(move.to, TSM.ParentGroup(move.from))
    if not path then
      return count > 0 and count or nil, ("Couldn't undo moving %s: %s"):format(M.FormatPath(move.from), why)
    end
    M.db.global.groupMoves[#M.db.global.groupMoves].undo = true
    count = count + 1
  end
  return count
end

-- Whether the sidebar has group moves to offer to undo
function M.CanUndoMoves()
  return #M.db.global.lastMoves > 0
end

-- Writes what's waiting into TSM's saved groups (the reload or logout is under way: TSM loads them next), in
-- the order it happened: the groups made when there were no moves yet, the first move, the groups made after
-- it, the next move... An item put in a group after a move already has its new path, so that move leaves it.
-- A change that doesn't fit is said in chat and skipped; the rest goes on. The moves written are kept for Undo.
local function WriteGroupChanges()
  local global = M.db.global
  local moves, written, wroteUndo = global.groupMoves, {}, false
  local function WriteNewGroupsMadeAt(rev)
    local paths = {}
    for path, madeAt in pairs(global.newGroups) do
      if (tonumber(madeAt) or 0) == rev then paths[#paths + 1] = path end
    end
    table.sort(paths)
    for _, path in ipairs(paths) do
      local ok, why = TSM.CreateGroup(path)
      if not ok then M:Print(("Couldn't make the group %s: %s"):format(M.FormatPath(path), tostring(why))) end
    end
  end
  WriteNewGroupsMadeAt(0)
  for index, move in ipairs(moves) do
    local newerThanMove = {}
    for key, itemMove in pairs(global.pending) do
      if (itemMove.rev or 0) >= index then newerThanMove[key] = true end
    end
    local ok, why = TSM.MoveGroup(move.from, move.to, newerThanMove)
    if ok then
      if move.undo then wroteUndo = true else written[#written + 1] = { from = move.from, to = move.to } end
    else
      M:Print(("Couldn't move the group %s: %s"):format(M.FormatPath(move.from), tostring(why)))
    end
    WriteNewGroupsMadeAt(index)
  end
  if #moves > 0 then global.lastMoves = wroteUndo and {} or written end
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
function M.CurrentGroup(itemString)
  local items = M.ItemsTable()
  if not items then return TSM.GroupPath(itemString) end
  local key = M.StoredKey(itemString, items)
  return key and ShownPath(key, items[key]) or nil
end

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
function M.PendingCount()
  local count = 0
  for _ in pairs(M.db.global.pending) do count = count + 1 end
  return count
end

-- What the dev tooltip lists for a group's row in the picker's or the sidebar's tree, on top of the tree's own lines:
-- how many items are waiting to move into the group, and whether the group itself is a new one waiting
---@param path string the group's path as shown now
---@return table fields { { name, value }, ... }
function M.GroupDevFields(path)
  local global, waitingInto, isNew = M.db.global, 0, false
  for _, move in pairs(global.pending) do
    local landsIn = move.to and TSM.MovedPath(move.to, global.groupMoves, move.rev or 0)
    if landsIn == path then waitingInto = waitingInto + 1 end
  end
  for newPath, rev in pairs(global.newGroups) do
    if TSM.MovedPath(newPath, global.groupMoves, tonumber(rev) or 0) == path then isNew = true end
  end
  return {
    { "Items waiting to move in", tostring(waitingInto) },
    { "New group waiting for a reload", tostring(isNew) },
  }
end

-- How many group moves are waiting for the reload
function M.GroupMoveCount()
  return #M.db.global.groupMoves
end

-- Everything waiting for a reload: the moves, the new groups and the group moves
function M.WaitingCount()
  return M.PendingCount() + M.NewGroupCount() + M.GroupMoveCount()
end

-- The waiting move for an item, or nil
function M.PendingMove(itemString)
  local items = M.ItemsTable()
  local key = items and M.StoredKey(itemString, items)
  return key and M.db.global.pending[key] or (not key and M.db.global.pending[M.NewKey(itemString)]) or nil
end

-- ============================================================================
-- The move
-- ============================================================================

local warned = false

-- One chat line per session at most when the move can't be done
function M.Warn(message)
  if warned then return end
  warned = true
  M:Print(message)
end

-- Puts the item (TSM item string) in `path`, or takes it out of its group when path is nil. Returns true
-- when it was written. link is kept for the after-reload message.
-- (In the saved moves, `false` stands for "not in a group": a saved table can't hold nil.)
function M.Assign(itemString, path, link)
  local items, why = M.ItemsTable()
  if not items then
    M.Warn(why)
    return false
  end
  if path and not TSM.GroupExists(path) then
    M.Warn(("TSM has no group %s any more. Nothing was changed."):format(M.FormatPath(path)))
    return false
  end
  local key = M.StoredKey(itemString, items)
  local groupBefore = key and items[key] or nil
  if not key then
    if not path then return false end -- not grouped, nothing to take out
    key = M.NewKey(itemString)
  end
  -- (compared as shown: a group a waiting move renamed is the same group under either name)
  if ShownPath(key, groupBefore) == path then return false end
  items[key] = path
  -- Remember where it was before this session's first move, so moving it back cancels the move
  local global = M.db.global
  local pending = global.pending
  local originalGroup = pending[key] and pending[key].from
  if originalGroup == nil then originalGroup = groupBefore or false end
  local originalNow = originalGroup and TSM.MovedPath(originalGroup, global.groupMoves, 0) or false
  if originalNow == (path or false) then
    items[key] = originalGroup or nil -- (back to exactly what TSM has: a group move still waiting renames it)
    pending[key] = nil
  else
    -- rev: how many group moves are waiting now, so `path` is read in the names they gave by then
    pending[key] = { to = path or false, from = originalGroup, link = link, rev = #global.groupMoves }
  end
  WaitingChanged()
  return true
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
  local pending = M.toVerify or {}
  M.toVerify = nil
  if not next(pending) then return end
  local kept, dropped = 0, {} -- how many TSM kept; the links (or item strings) of those it didn't
  for key, move in pairs(pending) do
    local groupNow = TSM.GroupPath(key)
    if (groupNow or false) == move.to then
      kept = kept + 1
    else
      dropped[#dropped + 1] = move.link or key
    end
  end
  if kept > 0 then
    M:Print(("TSM picked up %d group %s."):format(kept, kept == 1 and "move" or "moves"))
  end
  if #dropped > 0 then
    table.sort(dropped)
    M:Print(("TSM didn't keep %d (its group was renamed or deleted before the reload): %s"):format(
      #dropped, table.concat(dropped, ", ")))
  end
end

-- Undoes every waiting move: each item goes back to the group it was in before (or out of groups if it wasn't in
-- one). TSM hasn't loaded them yet, so no reload is needed. An item moved again inside /tsm since is left as /tsm
-- has it. keepDNS = leave the DNS mirror moves waiting (cancelling would leave TSM free to post a DNS item).
-- Returns how many were undone.
function M.CancelPending(keepDNS)
  local items = M.ItemsTable()
  local pending, undone, kept = M.db.global.pending, 0, {}
  for key, move in pairs(items and pending or {}) do
    if keepDNS and M.IsDNSMove(key, move) then
      move.rev = 0 -- (the group moves are cleared below, so it names its group as TSM has it)
      kept[key] = move
    elseif (items[key] or false) == move.to then
      items[key] = move.from or nil
      undone = undone + 1
    end
  end
  M.db.global.pending = kept
  M.db.global.newGroups = {} -- (never written to TSM yet: they're just gone)
  M.db.global.groupMoves = {} -- (the same: TSM never heard of them)
  WaitingChanged()
  return undone
end

-- ============================================================================
-- Start up
-- ============================================================================

function M:OnEnable()
  M.CreateOptions()
  -- New groups from the last session were written to TSM as it ended, and TSM has loaded them by now. This
  -- session's are written the same way, as the UI reloads or the game closes. (Cleared before the UI is made:
  -- the waiting-moves bar counts what's here when it's drawn.)
  M.db.global.newGroups = {}
  M:RegisterEvent("PLAYER_LOGOUT", WriteGroupChanges, "making your new TSM groups and moving your groups")
  local groupMoves = M.db.global.groupMoves
  M.db.global.groupMoves = {} -- (the same for the group moves: TSM has them now)
  if next(M.db.global.pending) then
    -- The moves from before the reload / logout aren't waiting any more (TSM loads them as it starts), so the
    -- waiting-moves bar never comes back with them. TSM loads its groups during login; give it a moment,
    -- then say what it picked up. (A group a group move renamed is in the group it was moved to now.)
    for _, move in pairs(M.db.global.pending) do move.to = TSM.MovedPath(move.to, groupMoves, move.rev or 0) end
    M.toVerify, M.db.global.pending = M.db.global.pending, {}
    C_Timer.After(M.VERIFY_DELAY, Core.Guard(M, "checking the group moves TSM picked up", M.Verify))
  end
  M.EnableDNS()
  M.EnableUI()
  -- (every time: the core and the bar hear that nothing is waiting, group moves and new groups included)
  WaitingChanged()
end
