-- TSM Group Mail Fix: bag scan + sending. One click = one mail (Blizzard rule: nothing chained).

local _, ns = ...
local Core, M = ns.Core, ns.MailFix
local TSM = Core.TSM
local MAX_ATTACH = M.MAX_ATTACH

M.pending = false -- a mail is on its way; Send buttons wait for MAIL_SEND_SUCCESS / MAIL_FAILED

-- ============================================================================
-- Bags + TSM
-- ============================================================================

-- Container API: C_Container on newer clients, old globals as fallback
local GetNumSlots = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
local PickupItem = (C_Container and C_Container.PickupContainerItem) or PickupContainerItem

local function GetSlotInfo(bag, slot)
  if C_Container and C_Container.GetContainerItemInfo then
    local info = C_Container.GetContainerItemInfo(bag, slot)
    if info then return info.hyperlink, info.isLocked, info.isBound, info.stackCount end
    return
  end
  local _, count, locked, _, _, _, link, _, _, _, isBound = GetContainerItemInfo(bag, slot)
  return link, locked, isBound, count
end

-- False, "dnm", group if the item is in a Do Not Mail group (or a subgroup of one);
-- false, "ungrouped" if it's in no group while "Skip ungrouped items" is on.
local function PassesGroupRules(itemString, profile)
  local path = TSM.GroupPath(itemString)
  if not path then
    if profile.skipUngrouped then return false, "ungrouped" end
    return true
  end
  for _, level in ipairs(TSM.GroupLevels(path)) do
    for _, dnm in ipairs(profile.dnmGroups) do
      if level == dnm then return false, "dnm", dnm end
    end
  end
  return true
end

local function IsFlagged(itemString, flag)
  local value = TSM.PriceValue(flag, itemString)
  return value ~= nil and value >= 1
end

-- Bags 0-4 plus the reagent bag on clients that have one (same as TSM's Container.lua on Forever)
local function LastBag()
  local reagent = Constants and Constants.InventoryConstants
    and Constants.InventoryConstants.NumReagentBagSlots or 0
  return NUM_BAG_SLOTS + reagent
end

-- Items unticked in the mailbox lists: unticked[kind.key][itemString] = true.
-- Memory only, never saved: an unticked item stays unticked across mailbox visits
-- until you log out or /reload.
local unticked = {}

function M.IsTicked(kind, itemString)
  return not (unticked[kind.key] and unticked[kind.key][itemString])
end

function M.SetTicked(kind, itemString, on)
  unticked[kind.key] = unticked[kind.key] or {}
  unticked[kind.key][itemString] = (not on) or nil
end

-- Every unbound, unlocked bag slot flagged for one of the given kinds, in one pass over the bags.
--   lists[kind.key] = { {bag, slot, link, count, item, ticked}, ... }  (passes the group rules)
--   ignored = { {bag, slot, link, count, item, why, group, kinds}, ... }  flagged but held back:
--     why = "dnm" (group = the Do Not Mail group it matched) or "ungrouped";
--     kinds = labels it's flagged for ({"AH"}, {"AH", "DE"}). One entry per slot.
function M.Scan(kinds)
  local lists, ignored, flags, profile = {}, {}, {}, M.db.profile
  for _, kind in ipairs(kinds) do
    lists[kind.key], flags[kind.key] = {}, M.GetFlag(kind)
  end
  for bag = 0, LastBag() do
    for slot = 1, (GetNumSlots(bag) or 0) do
      local link, locked, bound, count = GetSlotInfo(bag, slot)
      if link and not locked and not bound then
        local itemString = TSM.ItemString(link)
        if itemString then
          local passes, why, group, held -- group rules only checked once, and only for flagged items
          for _, kind in ipairs(kinds) do
            if IsFlagged(itemString, flags[kind.key]) then
              if passes == nil then passes, why, group = PassesGroupRules(itemString, profile) end
              if passes then
                local list = lists[kind.key]
                list[#list + 1] = { bag, slot, link = link, count = count or 1, item = itemString,
                  ticked = M.IsTicked(kind, itemString) }
              else
                if not held then
                  held = { bag, slot, link = link, count = count or 1, item = itemString,
                    why = why, group = group, kinds = {} }
                  ignored[#ignored + 1] = held
                end
                held.kinds[#held.kinds + 1] = kind.label
              end
            end
          end
        end
      end
    end
  end
  return lists, ignored
end

function M.Ticked(list)
  local out = {}
  for _, e in ipairs(list) do
    if e.ticked then out[#out + 1] = e end
  end
  return out
end

-- What a click on this kind's button would mail (ticked items only), plus the full flagged list.
-- Always a fresh scan: this is what SendBatch mails.
function M.Collect(kind)
  local all = M.Scan({ kind })[kind.key]
  return M.Ticked(all), all
end

-- The last full scan, reused by redraws that don't change the bags or the rules (ticking,
-- Select all, collapsing, the Send button preview). M.Invalidate() = rescan next time: on bag
-- changes, mailbox open, sends, and any settings change. Sending never uses it.
local cached

function M.Invalidate()
  cached = nil
end

function M.ScanAll()
  if not cached then
    local lists, ignored = M.Scan(M.KINDS)
    cached = { lists = lists, ignored = ignored }
  end
  for _, kind in ipairs(M.KINDS) do -- ticks change without a rescan
    for _, e in ipairs(cached.lists[kind.key]) do e.ticked = M.IsTicked(kind, e.item) end
  end
  return cached.lists, cached.ignored
end

-- Collect from the last scan, for previews and Select all
function M.CachedCollect(kind)
  local all = (M.ScanAll())[kind.key]
  return M.Ticked(all), all
end

-- ============================================================================
-- Sending
-- ============================================================================

local function ShowSendTab()
  if MailFrameTab_OnClick then
    MailFrameTab_OnClick(nil, 2)
  elseif MailFrameTab2 then
    MailFrameTab2:Click()
  end
end

function M.SendBatch(kind)
  if M.pending then return end
  local alt = M.GetAlt(kind)
  if not alt then
    M:Print(("No %s alt set in profile \"%s\". /gmf opt to set one."):format(kind.label, M.db:GetProfileName()))
    return
  end
  if alt:lower() == Core.PlayerFullName():lower() then
    M:Print("That's you. Pick a different alt.")
    return
  end

  if MailFrame:IsShown() then ShowSendTab() end -- TSM's mail UI doesn't need Blizzard's Send tab
  for i = 1, MAX_ATTACH do
    if GetSendMailItem(i) then
      M:Print("A mail already has items attached. Send it or clear it first.")
      return
    end
  end

  local list, all = M.Collect(kind)
  if #list == 0 then
    M:Print(#all > 0 and ("Nothing ticked for " .. kind.label .. ".") or ("Nothing flagged for " .. kind.label .. "."))
    return
  end

  local attached = 0
  for i = 1, #list do
    if attached >= MAX_ATTACH then break end
    ClearCursor()
    PickupItem(list[i][1], list[i][2])
    ClickSendMailItemButton(attached + 1)
    if CursorHasItem() then
      ClearCursor() -- couldn't be mailed, skip it
    else
      attached = attached + 1
    end
  end
  if attached == 0 then return end

  M.pending = true
  M.Refresh()
  -- Never send gold or COD by accident (TSM does the same before its sends)
  SetSendMailMoney(0)
  SetSendMailCOD(0)
  SendMail(alt, "TSM " .. kind.label, "")
  local left = #list - attached
  M:Print(("Sent %d to %s.%s"):format(attached, alt,
    left > 0 and (" %d left, click again."):format(left) or ""))
end

-- Tooltip list of what the next click mails (first MAX_ATTACH stacks), grouped by item
function M.AddSendPreview(tt, list, all)
  local skipped = #all - #list
  if #list == 0 then
    tt:AddLine(skipped > 0 and "Everything flagged is unticked." or "Nothing flagged in your bags.", 0.7, 0.7, 0.7)
    return
  end
  local batch = math.min(#list, MAX_ATTACH)
  local order, totals, stacks = {}, {}, {}
  for i = 1, batch do
    local link = list[i].link
    if not totals[link] then order[#order + 1] = link end
    totals[link] = (totals[link] or 0) + list[i].count
    stacks[link] = (stacks[link] or 0) + 1
  end
  tt:AddLine(("This mail (%d of %d stacks):"):format(batch, #list), 1, 0.82, 0)
  for _, link in ipairs(order) do
    local extra = stacks[link] > 1 and (" |cff888888(%d stacks)|r"):format(stacks[link]) or ""
    tt:AddLine(("%s x%d%s"):format(link, totals[link], extra), 1, 1, 1)
  end
  local left = #list - batch
  if left > 0 then
    tt:AddLine(("+%d more stacks on the next click(s)"):format(left), 0.7, 0.7, 0.7)
  end
  if skipped > 0 then
    tt:AddLine(("%d unticked stacks stay in your bags"):format(skipped), 0.7, 0.7, 0.7)
  end
end
