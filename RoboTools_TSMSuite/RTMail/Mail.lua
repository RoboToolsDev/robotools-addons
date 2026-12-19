-- RT Mail: bag scan + sending. One click = one mail (Blizzard rule: nothing chained).

local _, ns = ...
local Core, M = ns.Core, ns.RTMail
local TSM, Item = Core.TSM, Core.Item
local MAX_ATTACH = M.MAX_ATTACH

M.pending = false -- a mail is on its way; Send buttons wait for MAIL_SEND_SUCCESS / MAIL_FAILED

-- ============================================================================
-- Bags + TSM
-- ============================================================================

-- Container API: C_Container on newer clients, old globals as fallback (what the slots hold is the core's walk,
-- Core.Bags.Read)
local PickupItem = (C_Container and C_Container.PickupContainerItem) or PickupContainerItem

-- Moves made with + / - in the mailbox panel, per item (every stack of it moves):
--   moves[itemString] = "ignored"    a grouped item sent to Do Not Send with -
--   moves[itemString] = a tab's key  an item no line takes (Not on any line, Ungrouped) moved into that tab with +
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

local NO_KINDS = {} -- the `kinds` of an entry no line takes

-- Every unbound, unlocked bag stack, in one pass over the bags. The lines' picks alone decide what mails:
-- nothing the Suggest says (Keep, Vendor, Do Not Sell) holds a picked item back. Items the game binds on pickup are
-- never listed, and grey items are left out while "Show junk items" is off (global.showJunk). One entry per stack:
--   { bag, slot, link, count, item = its TSM item string, flagged = { ah = true } (the one line that takes it, by
--     the line's key; empty when none does), kinds = { "Bankalt" } (that line's label), why, group, boe }
--   why = nil (a line takes it: that tab's Items to Send), "unpicked" (in a group no line picks: group = the group as
--   players read it) or "ungrouped" (in no group). Both go to the bottom list, where + sends one with the open tab.
--   (boe = Bind on Equip, from the core's item info, for a disenchant-only tab's Do Not Send)
-- Second return: seen[itemString] = true for every unbound item in the bags, locked ones too.
-- fresh = true walks the bags now (Send); else the core's snapshot, walked again only where the bags changed.
function M.Scan(fresh)
  local entries, seen = {}, {}
  local showJunk = M.db.global.showJunk == true
  local setSlots = Item.EquipmentSetSlots() -- (by slot: a spare of the same ring that's in no set is no Equipment)
  -- The lines, and each line's label by its key, read once: neither changes during a scan. (The lists are shared by
  -- the entries: read them, don't change them.)
  local rows, labelsOf = Core.MailTargets.Rows(), {}
  for _, kind in ipairs(M.Kinds()) do
    local labels = labelsOf[kind.key] or {}
    labels[#labels + 1] = kind.label
    labelsOf[kind.key] = labels
  end
  -- (the core's walk: the reagent bag included, same as TSM's own bag scan; the keyring left out)
  for _, slotEntry in ipairs(Core.Bags.Read("bags", fresh).entries) do
    if not slotEntry.isKeyring then
      local bag, slot, link, locked, count = slotEntry.bag, slotEntry.slot, slotEntry.link, slotEntry.isLocked,
        slotEntry.count
      if not slotEntry.isBound then
        local itemString = TSM.ItemString(link)
        if itemString then
          seen[itemString] = true
          if not locked then
            -- The item's record, read once (Core.FileSystem.Stat): its folder and its Suggest, over the slot's facts
            -- (Core.Bags.FactsOf, the one way a bag copy is asked). Bound items never get here. The flags are the
            -- session's kept ones, as in every window: the mailbox opening and Send ask for fresh prices first
            -- (M.FreshPrices).
            local facts = Core.Bags.FactsOf(slotEntry, setSlots)
            local record = Core.FileSystem.Stat(itemString, facts)
            local info = Item.Info(itemString)
            -- Blizzard first: an item the game binds the moment you have it (bind on pickup, a quest item) can never
            -- be mailed, even where the slot doesn't say bound. Grey items by their quality, kept or not (a kept
            -- item's Suggest isn't junk, but the switch is about grey items).
            local mailable = not (info and Item.BindsOnPickup(info.bindType))
            if mailable and (showJunk or not Item.IsJunk(itemString, facts.quality)) then
              -- Which line takes it (Core.MailTargets): the more specific pick wins, one line per item; a kept item
              -- (Do Not Sell, equipment, a quest item, a key) is taken only by a pick of its group. A line with
              -- nobody on it takes nothing (it has no tab to send from).
              local rowIndex = Core.MailTargets.ForRecord(record)
              local row = rowIndex and rows[rowIndex]
              local flagged, kinds, why, group = {}, NO_KINDS, nil, nil
              if row and row.key and (row.name or "") ~= "" then
                flagged[row.key] = true
                kinds = labelsOf[row.key] or NO_KINDS
              elseif record.folder then
                why, group = "unpicked", TSM.FormatGroup(record.folder)
              else
                why = "ungrouped"
              end
              entries[#entries + 1] = { bag = bag, slot = slot, link = link, count = count or 1,
                item = itemString, flagged = flagged, kinds = kinds, why = why, group = group,
                boe = info ~= nil and Item.BindsOnEquip(info.bindType) }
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
--   view.ignored = { grouped = {...} (a line's items held back with -), and one list per reason no line takes an
--   entry (its `why`): unpicked, ungrouped }
function M.Sort(entries)
  local view = { send = {}, ignored = { grouped = {}, unpicked = {}, ungrouped = {} } }
  for _, kind in ipairs(M.Kinds()) do view.send[kind.key] = { grouped = {}, additional = {}, all = {} } end
  for _, entry in ipairs(entries) do
    local move = moves[entry.item]
    if entry.why then -- no line takes it, unless moved into a tab with +
      local tab = move and view.send[move] or nil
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

-- New prices before the mailbox lists or mails anything: the mailbox opening and Send have the core read the flags
-- again for every window (Core.Suggest.Refresh), so what RT Mail lists and mails comes from fresh prices
-- and the bags and the tooltip agree with it. In between, a rescan uses the session's kept flags, as every window does.
function M.FreshPrices()
  Core.Suggest.Refresh()
end

-- What a click on this kind's Send button mails: its tab's Items to Send (none for a kind with no row, like the tab
-- shown while nobody gets mail). Always a fresh scan, the bags walked now.
function M.Collect(kind)
  local tab = M.Sort((M.Scan(true))).send[kind.key]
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

-- A mail's subject: "TSM" and what its line picks first ("TSM AH", "TSM Potions"), so the one who gets it sees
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

  M.FreshPrices() -- (what it mails comes from new prices)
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
  -- (only the Send button changes now: the lists are drawn again once the mail is done, MAIL_SEND_SUCCESS or
  -- MAIL_FAILED)
  M.ShowSending()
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