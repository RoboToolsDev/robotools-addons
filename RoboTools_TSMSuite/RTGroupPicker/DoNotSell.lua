-- RT Group Picker: Do Not Sell, the logic (RTGroupPicker.lua is the module; this is part of it). An item is DNS by
-- Blizzard's default or by its group (Core.FileSystem.DNSFrom); nothing here sets it on an item. A group's
-- Do Not Sell is M.SetFolderDNS (RTGroupPicker.lua). This file keeps the waiting moves into a DNS group safe:
-- closing the bags or a plain reload leaves them waiting (cancelling them would leave TSM free to post the item),
-- and opening the auction house with some still waiting says so.

local _, ns = ...
local Core, M = ns.Core, ns.RTGroupPicker
local TSM, FileSystem = Core.TSM, Core.FileSystem

-- Whether a waiting move is a DNS move: an item on its way into a Do Not Sell group (its own or one above it)
---@param key string the item's key in TSM's items table
---@param move table the waiting move ({ to, from, ... })
---@return boolean
function M.IsDNSMove(key, move)
  return type(move.to) == "string" and (FileSystem.IsDNSGroup(move.to))
end

-- Items whose move into a DNS group is still waiting for the reload: until then TSM still has them in their old
-- group and could post them
---@return integer
function M.DNSWaiting()
  local count = 0
  for key, move in pairs(TSM.WaitingMoves()) do
    if M.IsDNSMove(key, move) then
      count = count + 1
    end
  end

  return count
end

-- When the auction house opens: one chat line if items on their way into a DNS group aren't there yet. Nothing is
-- blocked (the click rules, and the player decides); the bags' footer has Sync when they open.
function M.WarnDNSWaiting()
  local count = M.DNSWaiting()
  if count == 0 then
    return
  end

  M:Print(
    ("%d %s item%s %s in %s group yet, TSM could post %s. Sync puts %s there."):format(
      count,
      Core.Config.DNS_NAME,
      count == 1 and "" or "s",
      count == 1 and "isn't" or "aren't",
      count == 1 and "its" or "their",
      count == 1 and "it" or "them",
      count == 1 and "it" or "them"
    )
  )
end

-- Start up (from M:OnEnable): the auction house warning. (RoboTools' own groups are built by the setup, or by Sync
-- when one is missing: nothing is offered at the auction house.)
function M.EnableDNS()
  M:RegisterEvent("AUCTION_HOUSE_SHOW", function()
    M.WarnDNSWaiting()
  end, "checking for DNS items TSM could still post")
end
