--[[
  RT Group Picker: the waiting moves into a Do Not Sell group. Closing the bags or a plain reload doesn't cancel them,
  since that would leave TSM free to post the item.
]]

local _, ns = ...
local Core, M = ns.Core, ns.RTGroupPicker
local TSM, FileSystem = Core.TSM, Core.FileSystem

--- Check whether a waiting move takes an item into a Do Not Sell group, by the group's path back then or now
---@param key string the item's key in TSM's items table
---@param move table the waiting move ({ to, from, ... })
---@return boolean
function M.IsDNSMove(key, move)
  local wasDNS = FileSystem.IsDNSGroup(move.to)
  return wasDNS or (FileSystem.IsDNSGroup(TSM.GetMoveTarget(move)))
end

--- Count the items on their way into a Do Not Sell group. TSM could still post them until the reload
---@return integer
function M.CountDNSWaiting()
  local count = 0
  for key, move in pairs(TSM.GetWaitingMoves()) do
    if M.IsDNSMove(key, move) then
      count = count + 1
    end
  end

  return count
end

--- Say in chat, at the auction house, how many Do Not Sell items aren't in their group yet
function M.WarnDNSWaiting()
  local count = M.CountDNSWaiting()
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

--- Start the auction house warning
function M.EnableDNS()
  M:RegisterEvent("AUCTION_HOUSE_SHOW", function()
    M.WarnDNSWaiting()
  end, "checking for DNS items TSM could still post")
end
