-- RT Group Picker: the first-post popup (ADR 0017), the UI half of Core.DNSGroup. The first time the auction house
-- opens with TSM's window up, it offers to build the DNS group (DNS > Equipment, Quest, Keys) and to move into it the
-- items RoboTools keeps and your own groups with no operation. Yes queues it and does Confirm & Reload in the same
-- click (TSM can only be given new groups by a reload); No is remembered. The logic is in DoNotSell.lua.

local _, ns = ...
local Core, M = ns.Core, ns.RTGroupPicker
local UI = Core.UI

local OFFER_NAME = "ROBOTOOLS_RTGROUPPICKER_DNS_OFFER"

-- What the popup says, with the counts of what would move
---@param counts table Core.DNSGroup.Candidates().counts
---@return string
local function OfferText(counts)
  local groups = counts.groups == 1 and "1 of your groups" or ("%d of your groups"):format(counts.groups)
  local items = counts.items == 1 and "1 item" or ("%d items"):format(counts.items)
  return ("Before you post: RoboTools can keep what it says not to sell out of TSM's reach. It makes a %s group " ..
    "(with Equipment, Quest and Keys inside) that has no TSM operations, and moves %s and %s that have no operation " ..
    "into it. Groups with operations stay where they are. A backup is taken first, then your UI reloads."):format(
    Core.Config.DNS_GROUP, items, groups)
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
end, { accept = "Build it and reload", cancel = "No thanks", module = M, context = "building the DNS group",
  onCancel = function() M.DeclineDNSGroup() end, dim = false })
