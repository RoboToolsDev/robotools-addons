-- Group Mail Fix: bag scan + sending. One click = one mail (Blizzard rule: nothing chained).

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

local BIND_ON_EQUIP = (Enum and Enum.ItemBind and Enum.ItemBind.OnEquip) or 2

-- Bind on Equip (from the item's info, which the client has for anything in your bags)
local function IsBoE(link)
  local info = (C_Item and C_Item.GetItemInfo) or GetItemInfo
  return info ~= nil and select(14, info(link)) == BIND_ON_EQUIP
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

-- Moves made with + / - in the mailbox panel, per item (every stack of it moves):
--   moves[itemString] = "ignored"    a grouped item sent to Do Not Send with -
--   moves[itemString] = "ah" / "de"  a held-back item (Ungrouped / Do Not Mail) moved into that tab with +
-- Memory only, never saved: moves last across mailbox visits until you log out or /reload.
-- A move for an item that left the bags is dropped on the next full scan.
local moves = {}

function M.GetMove(itemString)
  return moves[itemString]
end

function M.SetMove(itemString, move)
  moves[itemString] = move
end

-- Every unbound, unlocked bag slot that a mail flag or the vendor flag marks, in one pass over the bags:
--   { bag, slot, link, count, item, flagged = { ah = true, ... }, kinds = { "AH", ... }, why, group, boe }
--   (boe = Bind on Equip, only filled in for Ungrouped items)
--   why = nil (passes the group rules), "vendor" (the vendor flag marks it: that wins over the mail
--   flags), "dnm" (group = the Do Not Mail group it matched) or "ungrouped".
-- Second return: seen[itemString] = true for every unbound item in the bags, locked ones too.
function M.Scan()
  local entries, seen, flags, profile = {}, {}, {}, M.db.profile
  for _, kind in ipairs(M.KINDS) do flags[kind.key] = M.GetFlag(kind) end
  local vendorFlag = M.GetFlag(M.VENDOR) -- "" = off
  for bag = 0, LastBag() do
    for slot = 1, (GetNumSlots(bag) or 0) do
      local link, locked, bound, count = GetSlotInfo(bag, slot)
      if link and not bound then
        local itemString = TSM.ItemString(link)
        if itemString then
          seen[itemString] = true
          if not locked then
            local flagged, kinds = {}, {}
            for _, kind in ipairs(M.KINDS) do
              if IsFlagged(itemString, flags[kind.key]) then
                flagged[kind.key] = true
                kinds[#kinds + 1] = kind.label
              end
            end
            local vendor = vendorFlag ~= "" and IsFlagged(itemString, vendorFlag)
            if vendor or #kinds > 0 then
              local why, group
              if vendor then
                why = "vendor" -- stays in the bags to be vendored, unless moved into a tab with +
              else -- group rules only checked for flagged items
                local passes, w, g = PassesGroupRules(itemString, profile)
                if not passes then why, group = w, g end
              end
              entries[#entries + 1] = { bag, slot, link = link, count = count or 1, item = itemString,
                flagged = flagged, kinds = kinds, why = why, group = group,
                boe = why == "ungrouped" and IsBoE(link) or nil } -- only the Ungrouped section needs it
            end
          end
        end
      end
    end
  end
  return entries, seen
end

-- What the panel shows, with the + / - moves applied (all lists in bag order, one entry per stack):
--   view.send[key] = { grouped = {...}, additional = {...} (moved in with +), all = both together }
--   view.ignored = { grouped = {...} (sent away with -), ungrouped = {...}, dnm = {...}, vendor = {...} }
function M.Sort(entries)
  local view = { send = {}, ignored = { grouped = {}, ungrouped = {}, dnm = {}, vendor = {} } }
  for _, kind in ipairs(M.KINDS) do view.send[kind.key] = { grouped = {}, additional = {}, all = {} } end
  for _, e in ipairs(entries) do
    local move = moves[e.item]
    if e.why then -- held back by the rules, unless moved into a tab with +
      local tab = move and view.send[move]
      if tab then
        tab.additional[#tab.additional + 1] = e
        tab.all[#tab.all + 1] = e
      else
        local list = view.ignored[e.why]
        list[#list + 1] = e
      end
    elseif move == "ignored" then
      view.ignored.grouped[#view.ignored.grouped + 1] = e
    else
      for key in pairs(e.flagged) do
        local tab = view.send[key]
        tab.grouped[#tab.grouped + 1] = e
        tab.all[#tab.all + 1] = e
      end
    end
  end
  return view
end

-- What a click on this kind's Send button mails: its tab's Items to Send.
-- Always a fresh scan.
function M.Collect(kind)
  return M.Sort((M.Scan())).send[kind.key].all
end

-- The last full scan, reused by redraws that don't change the bags or the rules (+ / -, tabs,
-- collapsing, the Send button preview). M.Invalidate() = rescan next time: on bag changes,
-- mailbox open, sends, and any settings change. Sending never uses it.
local cached

function M.Invalidate()
  cached = nil
end

function M.View()
  if not cached then
    local entries, seen = M.Scan()
    if not M.pending then -- items sitting in an unsent mail come back if it fails, so keep their moves
      for item in pairs(moves) do
        if not seen[item] then moves[item] = nil end
      end
    end
    cached = entries
  end
  return M.Sort(cached)
end

-- Stacks of this kind's items sent to Grouped items ignored with -
function M.HeldCount(view, kind)
  local n = 0
  for _, e in ipairs(view.ignored.grouped) do
    if e.flagged[kind.key] then n = n + 1 end
  end
  return n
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
    M:Print(("No %s alt set in profile \"%s\". /robotools opt to set one."):format(kind.label, M.db:GetProfileName()))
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

  local list = M.Collect(kind)
  if #list == 0 then
    M:Print("Nothing to send for " .. kind.label .. ".")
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

-- What the next click mails (first MAX_ATTACH stacks), grouped by item
local function AddBatchLines(tt, list)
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
end

-- Send button tooltip: this mail, plus how many of this kind's stacks are held back with -
function M.AddSendPreview(tt, list, held)
  if #list == 0 then
    tt:AddLine("Nothing to send in this tab.", 0.7, 0.7, 0.7)
  else
    AddBatchLines(tt, list)
  end
  if held > 0 then
    tt:AddLine(("%d stacks held back in Grouped items ignored"):format(held), 0.7, 0.7, 0.7)
  end
end
