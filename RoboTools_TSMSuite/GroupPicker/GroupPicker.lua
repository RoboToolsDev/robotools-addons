-- Group Picker (RoboTools TSM Suite module): Ctrl+Alt+right-click an item and pick its TSM group from a menu
-- of your group tree. While Ctrl+Alt is held over a bag or bank item, its tooltip shows only the group
-- (focus mode). (Not Alt: other addons take Alt+right-click on bag items, like OneForAll's junk list.)
--
-- How the move works: TSM_API can read groups but not change them, so the move is written where TSM keeps
-- them, TSM's group items table (item string -> group path; Core/TSM.lua knows the key). TSM holds that same
-- table (LibTSMTypes Group.Load), so TSM saves our change, but its in-memory copy only re-reads it on load:
-- TSM sees the move after one /reload. Until then a small bar counts the waiting moves (Confirm & Reload, or
-- Cancel moves to undo them); after the reload one chat line confirms what TSM picked up.
-- Files: GroupPicker.lua (this: settings, TSM's groups, the moves; no frames), Picker.lua (the bar, the picker,
-- the group box), Options.lua (its page).

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

-- ============================================================================
-- Saved settings: RoboTools_TSMSuiteDB.modules.GroupPicker (account-wide: TSM groups are per TSM
-- profile, not per realm, so no profiles here)
--   schema = 1 (1: first saved settings)
--   global.pending = { [item string as written to TSM] = { to = group path or false (ungrouped),
--     from = group path or false, link = the item's link } }: moves TSM hasn't loaded yet. Checked and
--     cleared at the next login.
--   global.buttonPos = { point, x, y }: where the waiting-moves bar was dragged to (nil = top of the screen)
-- ============================================================================

-- The keys to hold: over a bag or bank item to see its group, and with a right-click to change it. Named once
-- here for every text that mentions them; Picker.lua checks the keys themselves (KeysHeld).
local KEYS_TEXT = "Ctrl+Alt"

local M = Core:NewModule("GroupPicker", {
  title = "Group Picker",
  description = KEYS_TEXT .. "+right-click a bag item to put it in a TSM group. Turned off, " .. KEYS_TEXT ..
    "+right-click and the group box on hover do nothing.",
  schema = 1,
  migrations = {},
  profiles = false,
  -- (global.sizes[window name] = { width, height }: the picker's size once it's resized)
  defaults = { global = { pending = {}, sizes = {} }, profile = {} },
})
ns.GroupPicker = M
M.KEYS_TEXT = KEYS_TEXT

M.VERIFY_DELAY = 4 -- seconds after login before checking what TSM picked up (TSM loads its groups first)

-- Picker.lua redraws the waiting-moves bar here; called whenever the waiting moves change
function M.PendingChanged() end

-- ============================================================================
-- TSM's group data (read through TSM_API where it can, the items table directly for the write)
-- ============================================================================

-- TSM's item string for a link (or nil)
function M.ItemString(link)
  return TSM.ItemString(link)
end

-- TSM's items table for the active profile, or nil + why not (said in plain words)
function M.ItemsTable()
  local db = TSM.DB()
  if not db then return nil, "TradeSkillMaster isn't loaded." end
  local key = TSM.ProfileKey(TSM.KEYS.groupItems)
  if not key then return nil, "TSM didn't say which profile is active." end
  local items = db[key]
  if type(items) ~= "table" then
    return nil, ("TSM's saved groups aren't where this version expects them (built for TSM %s). "
      .. "Nothing was changed."):format(TSM.BUILT_FOR)
  end
  return items
end

-- "i:9292" from "i:9292::1:12750" (pets: "p:123")
function M.BaseString(itemString)
  return type(itemString) == "string" and itemString:match("^([ip]:%d+)") or nil
end

-- The key an item is grouped under in TSM's table: its own string, or its base item's (TSM groups every
-- variant of a base item that's grouped). nil when it isn't grouped.
function M.StoredKey(itemString, items)
  if items[itemString] then return itemString end
  local base = M.BaseString(itemString)
  if base and items[base] then return base end
end

-- The key a new (ungrouped) item gets, the way TSM's Groups page adds items: its "Ungrouped item mode"
-- (TSM > Groups > Items). "specific" keeps the variant; "base" and "level" use the base item (on
-- Forever an item's level string is its base string).
function M.NewKey(itemString)
  local mode = TSM.Global("ungroupedMode") or "specific"
  if mode == "base" or mode == "level" then return M.BaseString(itemString) or itemString end
  return itemString
end

-- The item's group right now, including moves TSM hasn't loaded yet (they're in the same table)
function M.CurrentGroup(itemString)
  local items = M.ItemsTable()
  if not items then return TSM.GroupPath(itemString) end
  local key = M.StoredKey(itemString, items)
  return key and items[key] or nil
end

-- Whether TSM has a group with this path
local function GroupExists(path)
  for _, existing in ipairs(TSM.GroupPaths()) do
    if existing == path then return true end
  end
  return false
end

-- "Sell > Mats" from "Sell`Mats"
function M.FormatPath(path)
  if not path then return "Ungrouped" end
  return TSM.FormatGroup(path)
end

-- What the guide's TSM sources suggest for an item, in words: "Post Auction", "Disenchant / Vendor Item"
-- (when more than one says 1), or "No Suggestion". Grouped or not, every item gets priced by them.
-- isBound = the hovered copy is soulbound: then Disenchant reads Vendor Item on a character without
-- Enchanting (Core.Item.VendorInsteadOfDisenchant, the rule RoboTools Bags sorts by).
function M.Suggestion(itemString, isBound)
  local Config, says = Core.Config, {}
  for _, key in ipairs(Config.SUGGESTION_ORDER) do
    local value = TSM.PriceValue(Config.SOURCES[key], itemString)
    says[key] = type(value) == "number" and value >= 1
  end
  if says.de and Core.Item.VendorInsteadOfDisenchant(isBound) then says.de, says.vendor = false, true end
  local said = {}
  for _, key in ipairs(Config.SUGGESTION_ORDER) do
    if says[key] then said[#said + 1] = Config.SUGGESTIONS[key] end
  end
  return #said > 0 and table.concat(said, " / ") or Config.NO_SUGGESTION
end

-- Number of moves waiting for a reload
function M.PendingCount()
  local count = 0
  for _ in pairs(M.db.global.pending) do count = count + 1 end
  return count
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
  if path and not GroupExists(path) then
    M.Warn(("TSM has no group %s any more. Nothing was changed."):format(M.FormatPath(path)))
    return false
  end
  local key = M.StoredKey(itemString, items)
  local groupBefore = key and items[key] or nil
  if not key then
    if not path then return false end -- not grouped, nothing to take out
    key = M.NewKey(itemString)
  end
  if groupBefore == path then return false end
  items[key] = path
  -- Remember where it was before this session's first move, so moving it back cancels the move
  local pending = M.db.global.pending
  local originalGroup = pending[key] and pending[key].from
  if originalGroup == nil then originalGroup = groupBefore or false end
  if originalGroup == (path or false) then
    pending[key] = nil
  else
    pending[key] = { to = path or false, from = originalGroup, link = link }
  end
  M.PendingChanged()
  return true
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

-- Undoes every waiting move: each item goes back to the group it was in before (or out of groups if it
-- wasn't in one). TSM hasn't loaded them yet, so no reload is needed. An item moved again inside /tsm
-- since is left as /tsm has it. Returns how many were undone.
function M.CancelPending()
  local items = M.ItemsTable()
  local pending, undone = M.db.global.pending, 0
  if items then
    for key, move in pairs(pending) do
      if (items[key] or false) == move.to then
        items[key] = move.from or nil
        undone = undone + 1
      end
    end
  end
  M.db.global.pending = {}
  M.PendingChanged()
  return undone
end

-- ============================================================================
-- Which item a tooltip shows: is it in your bags or bank?
-- ============================================================================

local function ItemID(link)
  return type(link) == "string" and link:match("item:(%d+)") or nil
end

-- The bag and slot a button stands for: Blizzard's bag buttons have GetBagID; Baganator's and older ones
-- sit in a frame whose ID is the bag
local function ButtonBagSlot(owner)
  if type(owner) ~= "table" or not owner.GetID then return end
  local bag
  if owner.GetBagID then bag = owner:GetBagID() end
  if bag == nil and owner.GetParent then
    local parent = owner:GetParent()
    bag = type(parent) == "table" and parent.GetID and parent:GetID() or nil
  end
  local slot = owner:GetID()
  if type(bag) == "number" and type(slot) == "number" then return bag, slot end
end

-- Whether the tooltip shows an item in your bags or bank, and how we could tell (for /robotools dev group).
-- Clients differ in what they hand tooltips, so three ways: the item's GUID, the tooltip's getter, or the
-- button under it being a bag / bank slot that holds this very item.
function M.BagItemCheck(tooltip, data, link)
  if Core.Item.TooltipBagLocation(data) then return true, "item GUID is in a bag slot" end
  local filledBy = Core.Item.TooltipSource(tooltip) -- (which game function filled the tooltip)
  if filledBy and filledBy.getterName == "GetBagItem" then return true, "tooltip getter is GetBagItem" end
  local owner = tooltip.GetOwner and tooltip:GetOwner()
  local ok, bag, slot = pcall(ButtonBagSlot, owner)
  if ok and bag and C_Container and C_Container.GetContainerItemLink then
    local slotLink = C_Container.GetContainerItemLink(bag, slot)
    if slotLink and ItemID(slotLink) == ItemID(link) then
      return true, ("the button is bag %d slot %d"):format(bag, slot)
    end
    return false, ("the button is bag %d slot %d, which holds %s"):format(bag, slot, tostring(slotLink))
  end
  return false, ("not a bag item (getter %s, no GUID match, owner isn't a bag slot)"):format(
    filledBy and tostring(filledBy.getterName) or "unknown")
end

-- ============================================================================
-- Start up
-- ============================================================================

function M:OnEnable()
  M.CreateOptions()
  M.EnableUI()
  if next(M.db.global.pending) then
    -- The moves from before the reload / logout aren't waiting any more (TSM loads them as it starts), so the
    -- waiting-moves bar never comes back with them. TSM loads its groups during login; give it a moment,
    -- then say what it picked up.
    M.toVerify, M.db.global.pending = M.db.global.pending, {}
    M.PendingChanged()
    C_Timer.After(M.VERIFY_DELAY, Core.Guard(M, "checking the group moves TSM picked up", M.Verify))
  end
end
