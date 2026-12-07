-- RT Group Picker: the first-post popup (ADR 0017), the UI half of Core.DNSGroup. The first time the auction house
-- opens with TSM's window up, it offers to build the kept-item groups (Equipment, Quest, Keys and one per kind of
-- item, like Consumable) and to move into them the items RoboTools keeps that sit in no group. Your own groups stay
-- where they are. Yes queues it and does Confirm & Reload in the same click (TSM can only be given new groups by a
-- reload); No is remembered. The logic is in DoNotSell.lua.

local _, ns = ...
local Core, M = ns.Core, ns.RTGroupPicker
local UI = Core.UI

local OFFER_NAME = "ROBOTOOLS_RTGROUPPICKER_DNS_OFFER"

-- What the popup says, with the counts of what would move
---@param counts table Core.DNSGroup.Candidates().counts
---@return string
local function OfferText(counts)
  local groups = counts.groups == 1 and "1 group" or ("%d groups"):format(counts.groups)
  local items = counts.items == 1 and "1 item" or ("%d items"):format(counts.items)
  return ("RoboTools will set up %s for the items it keeps, sorted the way the game sorts them: Equipment, Quest, " ..
    "Keys, and one for each other kind (like Consumable). It moves %s currently in your bags from Base Group into " ..
    "them.\n\nTSM won't post anything in these groups. Your own groups stay where they are, and your groups here " ..
    "and in TSM stay in sync.\n\nA backup is taken first, then your UI reloads."):format(groups, items)
end

-- Shows the offer
---@param counts table
function M.ShowDNSOffer(counts)
  UI.ShowConfirm(OFFER_NAME, OfferText(counts))
end

UI.Confirm(OFFER_NAME, "%s", function()
  -- (a click: the reload only works from one)
  if M.BuildDNSGroup() then
    M.isReloading = true
    UI.Reload()
  end
end, { accept = "Set it up and reload", cancel = "No thanks", module = M, context = "building the kept-item groups",
  onCancel = function() M.DeclineDNSGroup() end, dim = false })
