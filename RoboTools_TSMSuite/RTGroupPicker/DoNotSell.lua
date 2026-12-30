--[[
  RT Group Picker: the waiting moves into a Do Not Sell group. Closing the bags or a plain reload doesn't cancel them,
  since that would leave TSM free to post the item.
]]

local _, ns = ...
local Core, M = ns.Core, ns.RTGroupPicker
local TSM, FileSystem = Core.TSM, Core.FileSystem

--[[
  Check whether a waiting move takes an item into a Do Not Sell group, by the group's name now or when the move was
  made
]]
---@param key string the item's key in TSM's items table
---@param move table the waiting move ({ to, from, ... })
---@return boolean
function M.IsDNSMove(key, move)
  local isDNSNow = FileSystem.IsDNSGroup(TSM.GetMoveTarget(move))
  if isDNSNow then
    return true
  end

  -- Its group can be renamed, moved or deleted since, but another one with that name by now says nothing about it
  local isNameReused = TSM.GetWaitingMoves()[key] ~= nil and TSM.DoesGroupExist(move.to)
  return not isNameReused and (FileSystem.IsDNSGroup(move.to))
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

  local line = "%d %s items aren't in their group yet, TSM could post them. Sync puts them there."
  if count == 1 then
    line = "%d %s item isn't in its group yet, TSM could post it. Sync puts it there."
  end
  M:Print(line:format(count, Core.Config.DNS_NAME))
end

--- Start the auction house warning
function M.EnableDNS()
  M:RegisterEvent("AUCTION_HOUSE_SHOW", function()
    M.WarnDNSWaiting()
  end, "checking for DNS items TSM could still post")
end
