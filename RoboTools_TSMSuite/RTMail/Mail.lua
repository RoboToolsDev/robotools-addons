-- RT Mail: bag scan + sending. One click = one mail (Blizzard rule: nothing chained).

local _, ns = ...
local Core, M = ns.Core, ns.RTMail
local TSM, Item = Core.TSM, Core.Item
local MAX_ATTACH = M.MAX_ATTACH

M.pending = false -- a mail is on its way; Send buttons wait for MAIL_SEND_SUCCESS / MAIL_FAILED

-- ============================================================================
-- Bags + TSM
-- ============================================================================

-- Container API: C_Container on newer clients, old globals as fallback
local GetNumSlots = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
local PickupItem = (C_Container and C_Container.PickupContainerItem) or PickupContainerItem

-- What a bag slot holds: its link, whether it's locked, whether it's soulbound, its stack size (nothing when
-- it's empty)
local function SlotInfo(bag, slot)
  if C_Container and C_Container.GetContainerItemInfo then
    local info = C_Container.GetContainerItemInfo(bag, slot)
    if info then return info.hyperlink, info.isLocked, info.isBound, info.stackCount end
    return
  end
  local _, count, locked, _, _, _, link, _, _, _, isBound = GetContainerItemInfo(bag, slot)
  return link, locked, isBound, count
end

-- False, "dnm", group if the item is in a Do Not Mail group (or a subgroup of one);
-- false, "ungrouped" if it's in no group while "Skip ungrouped items" is on. path = the item's group (its record's
-- folder), nil when it's in none.
local function PassesGroupRules(path, profile)
  if not path then
    if profile.skipUngrouped then return false, "ungrouped" end
    return true
  end
  for _, level in ipairs(TSM.PlainLevels(path)) do
    for _, doNotMailGroup in ipairs(profile.dnmGroups) do
      if level == doNotMailGroup then return false, "dnm", doNotMailGroup end
    end
  end
  return true
end

local BIND_ON_EQUIP = (Enum and Enum.ItemBind and Enum.ItemBind.OnEquip) or 2
local BIND_TYPE_RETURN = 14 -- the game's GetItemInfo gives an item's bind type as its 14th return

-- Bind on Equip, "BoE" (from the item's info, which the client has for anything in your bags)
local function IsBoE(link)
  local getItemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
  return getItemInfo ~= nil and select(BIND_TYPE_RETURN, getItemInfo(link)) == BIND_ON_EQUIP
end

-- Moves made with + / - in the mailbox panel, per item (every stack of it moves):
--   moves[itemString] = "ignored"    a grouped item sent to Do Not Send with -
--   moves[itemString] = a tab's key  a held-back item (Ungrouped, Do Not Mail...) moved into that tab with +
--                                    ("ah", "de", "t3"...: its row's key)
-- Memory only, never saved: moves last across mailbox visits until you log out or /reload.
-- A move for an item that left the bags is dropped on the next full scan.
local moves = {}

function M.GetMove(itemString)
  return moves[itemString]
end

function M.SetMove(itemString, move)
  moves[itemString] = move
end

local NO_KINDS = {} -- the `kinds` of an entry no row claims (only the vendor flag marks it)

-- Every unbound, unlocked bag slot that a row's pick or the vendor flag claims, in one pass over the bags.
-- One entry per stack:
--   { bag, slot, link, count, item = its TSM item string, flagged = { ah = true } (the one row that gets it, by
--     the row's key; empty when only the vendor flag marks it), kinds = { "AH" } (that row's label), why, group,
--     boe }
--   (boe = Bind on Equip, for a disenchant-only tab's Do Not Send)
--   why = nil (passes the group rules), "vendor" (the vendor flag marks it: that wins over the mail
--   flags), "set" (equipment: in one of your equipment sets, or marked Equipment), "keep" (a quest item or a key),
--   "dnm" (group = the Do Not Mail group it matched), "ungrouped" or "dns" (it is Do Not Sell: checked first, and
--   it never moves with +).
-- Second return: seen[itemString] = true for every unbound item in the bags, locked ones too.
function M.Scan()
  local entries, seen, profile = {}, {}, M.db.profile
  local setSlots = Item.EquipmentSetSlots() -- (by slot: a spare of the same ring that's in no set still mails)
  local vendorHold = M.VendorHold() -- (off: a vendor flag doesn't hold anything back)
  -- The rows, and each row's label by its key, read once: neither changes during a scan. (The lists are shared by
  -- the entries: read them, don't change them.)
  local rows, labelsOf = Core.MailTargets.Rows(), {}
  for _, kind in ipairs(M.Kinds()) do
    local labels = labelsOf[kind.key] or {}
    labels[#labels + 1] = kind.label
    labelsOf[kind.key] = labels
  end
  for bag = 0, Item.LastBag() do -- the reagent bag included (same as TSM's own bag scan)
    for slot = 1, (GetNumSlots(bag) or 0) do
      local link, locked, bound, count = SlotInfo(bag, slot)
      if link and not bound then
        local itemString = TSM.ItemString(link)
        if itemString then
          seen[itemString] = true
          if not locked then
            -- The item's record, read once (Core.FileSystem.Stat): its Suggest decides what the item is. Keep (DNS,
            -- an equipment set) beats every flag, and the core's rule turns a DE flag on something that can't be
            -- disenchanted into AH (the Banker's tab). Bound items never get here, so isBound is false. Asked
            -- fresh: a scan is a click's worth of work.
            local facts = Item.SlotFacts(link, bag, slot, false, setSlots)
            facts.fresh = true
            local record = Core.FileSystem.Stat(itemString, facts)
            local suggest = record.suggest
            local says = suggest.says
            -- Which row gets it (Core.MailTargets): the more specific pick wins, one row per item. Asked even for
            -- a held-back item, so it still shows in that tab's Do Not Send.
            local flagged, kinds = {}, NO_KINDS
            local rowIndex = Core.MailTargets.ForRecord(record, true)
            local row = rowIndex and rows[rowIndex]
            if row and row.key then
              flagged[row.key] = true
              kinds = labelsOf[row.key] or NO_KINDS
            end
            local toVendor = vendorHold and says.vendor
            -- (grey items are a Blizzard attribute, not mail: they never show here, Do Not Send included)
            if (toVendor or #kinds > 0) and not suggest.isJunk then
              local why, group
              if suggest.isDNS then
                why = "dns" -- Do Not Sell: never mailed, whatever the flags say, and not movable with +
              elseif suggest.why == Core.Suggest.WHY_EQUIPMENT then
                why = "set" -- equipment (a set, or marked Equipment): kept like DNS (unless moved with +)
              elseif suggest.isKept then
                why = "keep" -- a quest item or a key: kept like DNS (unless moved with +)
              elseif toVendor then
                why = "vendor" -- stays in the bags to be vendored, unless moved into a tab with +
              else -- group rules only checked for flagged items
                local passes, reason, matchedGroup = PassesGroupRules(record.folder, profile)
                if not passes then why, group = reason, matchedGroup end
              end
              entries[#entries + 1] = { bag = bag, slot = slot, link = link, count = count or 1,
                item = itemString, flagged = flagged, kinds = kinds, why = why, group = group, boe = IsBoE(link) }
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
--   view.ignored = { grouped = {...} (sent away with -), and one list per reason an entry is held back (its `why`):
--   ungrouped, set, keep, dnm, vendor, dns }
function M.Sort(entries)
  local view = { send = {}, ignored = { grouped = {}, ungrouped = {}, set = {}, keep = {}, dnm = {}, vendor = {},
    dns = {} } }
  for _, kind in ipairs(M.Kinds()) do view.send[kind.key] = { grouped = {}, additional = {}, all = {} } end
  for _, entry in ipairs(entries) do
    local move = moves[entry.item]
    if entry.why then -- held back by the rules, unless moved into a tab with + (a DNS item never moves)
      local tab = entry.why ~= "dns" and move and view.send[move] or nil
      if tab then
        tab.additional[#tab.additional + 1] = entry
        tab.all[#tab.all + 1] = entry
      else
        local heldSection = view.ignored[entry.why]
        heldSection[#heldSection + 1] = entry
      end
    elseif move == "ignored" then
      view.ignored.grouped[#view.ignored.grouped + 1] = entry
    else
      for key in pairs(entry.flagged) do
        local tab = view.send[key]
        tab.grouped[#tab.grouped + 1] = entry
        tab.all[#tab.all + 1] = entry
      end
    end
  end
  return view
end

-- What a click on this kind's Send button mails: its tab's Items to Send (none for a kind with no row, like the tab
-- shown while nobody gets mail). Always a fresh scan.
function M.Collect(kind)
  local tab = M.Sort((M.Scan())).send[kind.key]
  return tab and tab.all or {}
end

-- The last full scan, reused by refreshes that don't change the bags or the rules (+ / -, tabs,
-- collapsing, the Send button preview: M.RefreshFromLastScan). M.Invalidate() = rescan next time: on bag
-- changes, mailbox open, sends, and any settings change (M.Refresh). Sending never uses it.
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
  local stacks = 0
  for _, entry in ipairs(view.ignored.grouped) do
    if entry.flagged[kind.key] then stacks = stacks + 1 end
  end
  return stacks
end

-- ============================================================================
-- Sending
-- ============================================================================

-- Blizzard's mail window, on its Send Mail tab (its second tab)
local function ShowSendTab()
  if MailFrameTab_OnClick then
    MailFrameTab_OnClick(nil, 2)
  elseif MailFrameTab2 then
    MailFrameTab2:Click()
  end
end

-- A mail's subject: "TSM" and what its line picks first ("TSM Auction", "TSM Potions"), so the one who gets it sees
-- what it is
local function Subject(kind)
  local row = M.RowOf(kind)
  local first = row and row.picks and row.picks[1]
  return first and ("TSM " .. Core.MailTargets.PickLabel(first)) or "TSM mail"
end

function M.SendBatch(kind)
  if M.pending then return end
  local alt = M.GetAlt(kind)
  if not alt then
    M:Print(("Nobody gets this mail in profile \"%s\" yet. Set who gets mail with /rts mail."):format(
      M.db:GetProfileName()))
    return
  end
  if alt:lower() == Core.PlayerFullName():lower() then
    M:Print("That's you. Pick a different alt.")
    return
  end

  if MailFrame:IsShown() then ShowSendTab() end -- TSM's mail UI doesn't need Blizzard's Send tab
  for attachSlot = 1, MAX_ATTACH do
    if GetSendMailItem(attachSlot) then
      M:Print("A mail already has items attached. Send it or clear it first.")
      return
    end
  end

  local toSend = M.Collect(kind) -- one entry per stack (see M.Scan)
  if #toSend == 0 then
    M:Print("Nothing to send to " .. alt .. ".")
    return
  end

  local attached = 0
  for _, entry in ipairs(toSend) do
    if attached >= MAX_ATTACH then break end
    ClearCursor()
    PickupItem(entry.bag, entry.slot)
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
  SendMail(alt, Subject(kind), "")
  local stacksLeft = #toSend - attached
  M:Print(("Sent %d to %s.%s"):format(attached, alt,
    stacksLeft > 0 and (" %d left, click again."):format(stacksLeft) or ""))
end

-- What the next click mails (the first MAX_ATTACH stacks of toSend), one line per item in bag order:
-- { { link, count = all its stacks added up, stacks = how many stacks }, ... }, then how many stacks wait
-- for later clicks
function M.NextBatch(toSend)
  local batchSize = math.min(#toSend, MAX_ATTACH)
  local lines, lineByLink = {}, {}
  for index = 1, batchSize do
    local entry = toSend[index]
    local line = lineByLink[entry.link]
    if not line then
      line = { link = entry.link, count = 0, stacks = 0 }
      lineByLink[entry.link] = line
      lines[#lines + 1] = line
    end
    line.count, line.stacks = line.count + entry.count, line.stacks + 1
  end
  return lines, #toSend - batchSize
end