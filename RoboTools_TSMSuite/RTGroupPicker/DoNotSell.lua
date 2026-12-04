-- RT Group Picker: the DNS flag (Do Not Sell), the logic (RTGroupPicker.lua is the module; this is part of it). The
-- list of DNS items is Core.DoNotSell's (saved in the Suite's settings, the truth); this file adds and removes
-- items, writes the mirror into TSM, and reads TSM's DNS group back into the list at login. The mirror is a waiting
-- move like any other (M.Assign: nothing changes in TSM until Confirm & Reload), into the top-level DNS group, so
-- TSM's Auctioning (DNS has an override and no operation) and Mailing skip these items too. Only an item in Base
-- Group (ungrouped) or in a catalog group moves; an item in one of the player's own groups stays where it is.

local _, ns = ...
local Core, M = ns.Core, ns.RTGroupPicker
local TSM, DNSList, Config = Core.TSM, Core.DoNotSell, Core.Config
local DNS = Config.DNS_GROUP

-- Seconds after login before TSM's DNS group is read into the list (a distinct delay, and only scheduled when
-- there is something to read)
M.DNS_SYNC_DELAY = 7

-- Whether a group path is DNS or inside it (any letter case)
---@param path string|nil
---@return boolean
local function InDNS(path)
  for _, level in ipairs(TSM.GroupLevels(path)) do
    if level:lower() == DNS:lower() then return true end
  end
  return false
end

-- Whether adding writes the mirror: TSM's groups are readable and it has the DNS group
---@return boolean
function M.CanMirrorDNS()
  return M.ItemsTable() ~= nil and TSM.GroupExists(DNS)
end

-- Whether an item sitting in this group (nil / "" = Base Group) may be moved into DNS for the mirror: only
-- ungrouped items and catalog groups. Anything in a group of the player's own stays.
---@param path string|nil
---@return boolean
local function MayMove(path)
  return path == nil or path == "" or Core.Catalog.Has(path)
end

-- Puts an item on the DNS list. Its TSM mirror is a waiting move (see the top), only from Base Group or a catalog
-- group; the chat line says what happened to the item in TSM. Returns true when it's on the list now.
---@param itemString string TSM's item string
---@param link string|nil
---@return boolean
function M.AddToDNS(itemString, link)
  if not itemString then return false end
  local name = link or itemString
  if DNSList.IsDNS(itemString) then
    M:Print(("%s is on the %s list already."):format(name, DNS))
    return false
  end
  DNSList.Add(itemString)
  local current = M.CurrentGroup(itemString)
  if InDNS(current) then
    M:Print(("%s is in TSM's %s group already, so TSM skips it too."):format(name, DNS))
  elseif not M.CanMirrorDNS() then
    M:Print(("%s is %s now. TSM has no %s group, so only RoboTools skips it (TSM's own operations still " ..
      "apply)."):format(name, DNS, DNS))
  elseif MayMove(current) then
    M.Assign(itemString, DNS, link)
    M:Print(("%s is %s now. TSM's %s group gets it at the next reload (Confirm & Reload)."):format(name, DNS, DNS))
  else
    M:Print(("%s is %s now. It stays in %s, so TSM's operations for that group still apply."):format(
      name, DNS, M.FormatPath(current)))
  end
  return true
end

-- Takes an item off the DNS list. If it sits in TSM's DNS group (or inside it), it leaves that too, as a waiting
-- move: back to its catalog group when TSM has it, else out of groups (the same home as Ctrl+Alt+right-click),
-- or it would be read back into the list at the next login. An item somewhere else just leaves the list.
-- Returns true when it was on the list.
---@param itemString string TSM's item string
---@param link string|nil
---@return boolean
function M.RemoveFromDNS(itemString, link)
  if not itemString then return false end
  local name = link or itemString
  if not DNSList.Remove(itemString) then
    M:Print(("%s isn't on the %s list."):format(name, DNS))
    return false
  end
  local current = M.CurrentGroup(itemString)
  if InDNS(current) and M.ItemsTable() then
    local home = Core.Catalog.Path(itemString)
    if home and not TSM.GroupExists(home) then home = nil end
    M.Assign(itemString, home, link)
    M:Print(("%s is off the %s list. It goes to %s at the next reload."):format(name, DNS, M.FormatPath(home)))
  else
    M:Print(("%s is off the %s list."):format(name, DNS))
  end
  return true
end

-- Adds or removes, whichever the item needs (the picker's and the sidebar's button)
---@param itemString string
---@param link string|nil
---@return boolean isDNS whether it's on the list now
function M.ToggleDNS(itemString, link)
  if DNSList.IsDNS(itemString) then
    M.RemoveFromDNS(itemString, link)
    return false
  end
  return M.AddToDNS(itemString, link)
end

-- The keys (as TSM's items table has them) of items in the DNS group or a group inside it that aren't on the list
-- yet, sorted. A move still waiting for the reload counts too (the same table).
---@return string[]
function M.DNSNotListed()
  local items = M.ItemsTable()
  local keys = {}
  if not items then return keys end
  for key, path in pairs(items) do
    if type(path) == "string" and InDNS(path) and not DNSList.IsDNS(key) then keys[#keys + 1] = key end
  end
  table.sort(keys)
  return keys
end

-- Reads TSM's DNS group (and the groups inside it) into the list: every item in it is DNS. Those items were already
-- kept, so nothing changes for the player and no ask is needed; one chat line says how many. Nothing is written to
-- TSM. Returns how many were added.
---@return integer
function M.SyncDNS()
  local added = 0
  for _, key in ipairs(M.DNSNotListed()) do
    if DNSList.Add(key, true) then added = added + 1 end
  end
  if added > 0 then
    DNSList.Refresh()
    M:Print(("%d item%s in TSM's %s group %s now on the %s list."):format(added, added == 1 and "" or "s", DNS,
      added == 1 and "is" or "are", DNS))
  end
  return added
end

-- DNS items whose move into TSM's DNS group is still waiting for the reload: until then TSM still has them in their
-- old group and could post them
---@return integer
function M.DNSWaiting()
  local count = 0
  for key, move in pairs(M.db.global.pending) do
    if M.IsDNSMove(key, move) then count = count + 1 end
  end
  return count
end

-- Whether a waiting move is a DNS mirror move: a DNS item on its way into TSM's top-level DNS group
---@param key string the item's key in TSM's items table
---@param move table the waiting move ({ to, from, ... })
---@return boolean
function M.IsDNSMove(key, move)
  return type(move.to) == "string" and move.to:lower() == DNS:lower() and DNSList.IsDNS(key)
end

-- When the auction house opens: one chat line if DNS items aren't in TSM's DNS group yet. Nothing is blocked (the
-- click rules, and the player decides); the waiting-moves bar is up already.
function M.WarnDNSWaiting()
  local count = M.DNSWaiting()
  if count == 0 then return end
  M:Print(("%d %s item%s %s in TSM's %s group yet, TSM could post %s. Confirm & Reload puts %s there."):format(
    count, DNS, count == 1 and "" or "s", count == 1 and "isn't" or "aren't", DNS,
    count == 1 and "it" or "them", count == 1 and "it" or "them"))
end

-- Start up (from M:OnEnable): the auction house warning, and, only when TSM's DNS group has items that aren't on the
-- list yet, the sync a few seconds after login
function M.EnableDNS()
  M:RegisterEvent("AUCTION_HOUSE_SHOW", M.WarnDNSWaiting, "checking for DNS items TSM could still post")
  if #M.DNSNotListed() > 0 then
    C_Timer.After(M.DNS_SYNC_DELAY, Core.Guard(M, "reading TSM's DNS group into the DNS list", M.SyncDNS))
  end
end
