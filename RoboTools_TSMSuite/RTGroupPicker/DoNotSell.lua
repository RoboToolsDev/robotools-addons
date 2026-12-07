-- RT Group Picker: Do Not Sell, the logic (RTGroupPicker.lua is the module; this is part of it). An item is DNS by
-- Blizzard's default or by its group (Core.FileSystem.DNSFrom, ADR 0014); nothing here sets it on an item. A group's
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
  return type(move.to) == "string" and FileSystem.InheritedAttr(move.to, FileSystem.DNS_ATTR) ~= nil
end

-- Items whose move into a DNS group is still waiting for the reload: until then TSM still has them in their old
-- group and could post them
---@return integer
function M.DNSWaiting()
  local count = 0
  for key, move in pairs(TSM.WaitingMoves()) do
    if M.IsDNSMove(key, move) then count = count + 1 end
  end
  return count
end

-- When the auction house opens: one chat line if items on their way into a DNS group aren't there yet. Nothing is
-- blocked (the click rules, and the player decides); the waiting-moves bar is up already.
function M.WarnDNSWaiting()
  local count = M.DNSWaiting()
  if count == 0 then return end
  M:Print(("%d %s item%s %s in %s group yet, TSM could post %s. Confirm & Reload puts %s there."):format(
    count, Core.Config.DNS_NAME, count == 1 and "" or "s", count == 1 and "isn't" or "aren't",
    count == 1 and "its" or "their", count == 1 and "it" or "them", count == 1 and "it" or "them"))
end

-- The player said Yes to the DNS tree (FirstPost.lua): queues it (Core.DNSGroup.Build: backup first, everything
-- waits for Confirm & Reload) and says what it moved. Returns true when the tree is queued, false when it wasn't
-- (and says why).
---@return boolean
function M.BuildDNSGroup()
  local counts, why = Core.DNSGroup.Build()
  if not counts then
    M:Print(why or "The DNS group couldn't be made. Nothing else was changed.")
    return false
  end
  M:Print(("The %s group is queued: %d item%s and %d of your group%s go inside it. Reloading so TSM gets it."):format(
    Core.Config.DNS_NAME, counts["items"], counts["items"] == 1 and "" or "s", counts.groups,
    counts.groups == 1 and "" or "s"))
  return true
end

-- The player said No to the DNS tree: never asked again
function M.DeclineDNSGroup()
  Core.DNSGroup.Decline()
  M:Print(("No %s group made. Base Group's operations apply as before, and you won't be asked again."):format(
    Core.Config.DNS_NAME))
end

-- Seconds after the auction house opens that the offer looks again for TSM's own window (TSM puts it up a moment
-- after the game's event)
local OFFER_RETRY_SECONDS = { 1, 3 }

-- The first time the auction house opens with TSM's window up (before anything is posted): offers the DNS tree once,
-- when it's due. Said on an event, answered by the player's own click. attempt = which look this is (1 = right away).
---@param attempt integer|nil
function M.OfferDNSGroup(attempt)
  attempt = attempt or 1
  if not Core.DNSGroup.ShouldOffer() then return end
  if TSM.IsUIVisible("AUCTION") then
    M.ShowDNSOffer(Core.DNSGroup.Candidates().counts)
    return
  end
  local wait = OFFER_RETRY_SECONDS[attempt]
  if wait then
    C_Timer.After(wait, Core.Guard(M, "offering the DNS group", function() M.OfferDNSGroup(attempt + 1) end))
  end
end

-- Start up (from M:OnEnable): the auction house warning, and the first-post offer
function M.EnableDNS()
  M:RegisterEvent("AUCTION_HOUSE_SHOW", function()
    M.WarnDNSWaiting()
    -- (next frame, then again a little later if TSM's window isn't up yet)
    C_Timer.After(0, Core.Guard(M, "offering the DNS group", function() M.OfferDNSGroup(1) end))
  end, "checking for DNS items TSM could still post")
end
