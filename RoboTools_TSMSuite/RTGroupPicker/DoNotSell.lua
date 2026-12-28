--[[
  RT Group Picker: Do Not Sell. An item gets it from Blizzard or from its group (Core.FileSystem.DNSFrom), never from
  here, and M.SetFolderDNS sets a group's.
  This file keeps the waiting moves into a Do Not Sell group safe. Closing the bags or a plain reload leaves them
  waiting, since cancelling would leave TSM free to post the item. Opening the auction house while some wait says so.
]]

local _, ns = ...
local Core, M = ns.Core, ns.RTGroupPicker
local TSM, FileSystem = Core.TSM, Core.FileSystem

--- Check whether a waiting move takes an item into a Do Not Sell group (by the group itself or one above it)
---@param key string the item's key in TSM's items table
---@param move table the waiting move ({ to, from, ... })
---@return boolean
function M.IsDNSMove(key, move)
  return type(move.to) == "string" and (FileSystem.IsDNSGroup(move.to))
end

--- Count the items on their way into a DNS group. TSM has them in their old group until the reload, and could post them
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

--- Say in chat, at the auction house, which DNS items aren't in their group yet. Nothing is blocked: the player decides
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

--- Start the auction house warning (M:OnEnable calls this)
function M.EnableDNS()
  M:RegisterEvent("AUCTION_HOUSE_SHOW", function()
    M.WarnDNSWaiting()
  end, "checking for DNS items TSM could still post")
end
