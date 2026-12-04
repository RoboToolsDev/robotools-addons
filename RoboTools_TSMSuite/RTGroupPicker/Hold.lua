-- RT Group Picker: RT Hold Item, the logic (RTGroupPicker.lua is the module; this is part of it). The list
-- of held items is Core.Hold's (saved in the Suite's settings, the truth); this file holds and releases items,
-- writes the mirror into TSM, and brings in what's already in TSM's DNS group. The mirror is a waiting move like
-- any other (M.Assign: nothing changes in TSM until Confirm & Reload), into the top-level DNS group, so TSM's
-- Auctioning (DNS has an override and no operation) and Mailing skip held items too. Release puts the item back
-- in the group it was in when it was held.

local _, ns = ...
local Core, M = ns.Core, ns.RTGroupPicker
local TSM, Hold, Config = Core.TSM, Core.Hold, Core.Config
local DNS = Config.DNS_GROUP

-- The ask about the DNS group's items stops after it was shown this many times; it comes a few seconds after login
M.HOLD_IMPORT_ASKS = 2
M.HOLD_IMPORT_DELAY = 7

-- Whether a group path is DNS or inside it (any letter case)
---@param path string|nil
---@return boolean
local function InDNS(path)
  for _, level in ipairs(TSM.GroupLevels(path)) do
    if level:lower() == DNS:lower() then return true end
  end
  return false
end

-- Whether holding writes the mirror: TSM's groups are readable and it has the DNS group
---@return boolean
function M.CanMirrorHold()
  return M.ItemsTable() ~= nil and TSM.GroupExists(DNS)
end

-- Holds an item. It's put in TSM's DNS group as a waiting move (unless it's in DNS already, or TSM has no DNS
-- group: then only the Suite holds it, and the chat line says so). Returns true when it's held now.
---@param itemString string TSM's item string
---@param link string|nil
---@return boolean
function M.HoldItem(itemString, link)
  if not itemString then return false end
  local name = link or itemString
  if Hold.IsHeld(itemString) then
    M:Print(("%s is already held."):format(name))
    return false
  end
  local current = M.CurrentGroup(itemString)
  Hold.Add(itemString, current)
  if InDNS(current) then
    M:Print(("Held %s. It's in TSM's %s group already, so TSM skips it too."):format(name, DNS))
  elseif M.CanMirrorHold() then
    M.Assign(itemString, DNS, link)
    M:Print(("Held %s. TSM's %s group gets it at the next reload (Confirm & Reload)."):format(name, DNS))
  else
    M:Print(("Held %s. TSM has no %s group, so only RoboTools holds it (TSM's own operations still apply)."):format(
      name, DNS))
  end
  return true
end

-- Releases an item. If the mirror is where it sits (the top-level DNS group), it goes back to the group it was
-- in (or out of groups), as a waiting move; an item that's somewhere else now, or was in DNS to begin with,
-- stays put. Returns true when it was held.
---@param itemString string TSM's item string
---@param link string|nil
---@return boolean
function M.ReleaseHold(itemString, link)
  if not itemString then return false end
  local name = link or itemString
  local record = Hold.Remove(itemString)
  if not record then
    M:Print(("%s isn't held."):format(name))
    return false
  end
  local home = type(record.from) == "string" and record.from or nil
  if home and not TSM.GroupExists(home) then home = nil end
  local current = M.CurrentGroup(itemString)
  if current and current:lower() == DNS:lower() and (home or "") ~= current then
    M.Assign(itemString, home, link)
    M:Print(("Released %s. It goes back to %s at the next reload."):format(name, M.FormatPath(home)))
  elseif InDNS(current) then
    M:Print(("Released %s. It's still in TSM's %s group (Ungroup takes it out)."):format(name, DNS))
  else
    M:Print(("Released %s."):format(name))
  end
  return true
end

-- Hold or release, whichever the item needs (the sidebar's and the picker's button)
---@param itemString string
---@param link string|nil
---@return boolean held whether it's held now
function M.ToggleHold(itemString, link)
  if Hold.IsHeld(itemString) then
    M.ReleaseHold(itemString, link)
    return false
  end
  return M.HoldItem(itemString, link)
end

-- The keys (as TSM's items table has them) of items in the DNS group or a group inside it that aren't held yet,
-- sorted. Only what TSM has loaded: a move still waiting for the reload counts too (the same table).
---@return string[]
function M.DNSItems()
  local items = M.ItemsTable()
  local keys = {}
  if not items then return keys end
  for key, path in pairs(items) do
    if type(path) == "string" and InDNS(path) and not Hold.IsHeld(key) then keys[#keys + 1] = key end
  end
  table.sort(keys)
  return keys
end

-- Holds every item in TSM's DNS group and its subgroups (they flatten into the one list; the TSM groups stay as
-- they are). Nothing is written to TSM. Returns how many were added.
---@return integer
function M.ImportDNS()
  local items = M.ItemsTable()
  local added = 0
  for _, key in ipairs(M.DNSItems()) do
    if Hold.Add(key, items[key]) then added = added + 1 end
  end
  return added
end

-- Held items whose move into DNS is still waiting for the reload: until then TSM still has them in their old
-- group and could post them
---@return integer
function M.HeldNotInDNS()
  local count = 0
  for key, move in pairs(M.db.global.pending) do
    if type(move.to) == "string" and move.to:lower() == DNS:lower() and Hold.IsHeld(key) then count = count + 1 end
  end
  return count
end

-- When the auction house opens: one chat line if held items aren't in DNS yet. Nothing is blocked (the click
-- rules, and the player decides); the waiting-moves bar is up already.
function M.WarnHeldWaiting()
  local count = M.HeldNotInDNS()
  if count == 0 then return end
  M:Print(("%d held item%s %s in %s yet, TSM could post %s. Confirm & Reload puts %s there."):format(
    count, count == 1 and "" or "s", count == 1 and "isn't" or "aren't", DNS,
    count == 1 and "it" or "them", count == 1 and "it" or "them"))
end

-- How many times the DNS-items ask was shown (saved in the module's account-wide settings)
---@return integer
function M.HoldImportAsks()
  return tonumber(M.db.global.holdImportAsks) or 0
end

-- Whether the login ask about the DNS group's items is due: it has items, and it was shown less than twice (a
-- Confirm ends it: the items are held by then). `/rts hold import` asks any time.
---@return boolean
function M.HoldImportDue()
  return M.HoldImportAsks() < M.HOLD_IMPORT_ASKS and #M.DNSItems() > 0
end

function M.CountHoldImportAsk()
  M.db.global.holdImportAsks = M.HoldImportAsks() + 1
end

-- Start up (from M:OnEnable): the auction house warning, and, only when the DNS group has items that aren't held
-- (and the ask was shown less than twice), the ask about them a few seconds after login
function M.EnableHold()
  M:RegisterEvent("AUCTION_HOUSE_SHOW", M.WarnHeldWaiting, "checking for held items TSM could still post")
  if M.HoldImportDue() then
    C_Timer.After(M.HOLD_IMPORT_DELAY, Core.Guard(M, "asking about the items in your DNS group", M.AskHoldImport))
  end
end
