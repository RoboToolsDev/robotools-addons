--- RT Mail: the bag scan and sending. One click sends one mail, since the game allows no more, so nothing is chained

local _, ns = ...
local Core, M = ns.Core, ns.RTMail
local TSM, Item = Core.TSM, Core.Item
local MAX_ATTACH = M.MAX_ATTACH

M.pending = false -- true while a mail is on its way, until it's sent, it fails or the mailbox closes

--- Bags + TSM

-- Newer clients have C_Container, older ones the global. What the slots hold comes from the core (Core.Bags.Read)
local PickupItem = (C_Container and C_Container.PickupContainerItem) or PickupContainerItem

--[[
  What the player moved with + and - in the mailbox panel, every stack of the item at once: [itemString] = where to
  "ignored": an item a line takes, held back with -
  a tab's key ("ah", "t3"...): an item no line takes, moved into that tab with +
  Never saved. A move lasts across mailbox visits until a reload, and goes when a full scan finds the item gone.
]]
local moves = {}

function M.GetMove(itemString)
  return moves[itemString]
end

function M.SetMove(itemString, move)
  moves[itemString] = move
end

local NO_KINDS = {} -- the kinds of an entry no line takes

--[[
  List every stack in the bags that can be mailed: not bound, not locked, and not grey while "Show junk items" is off
  (global.showJunk). Only the lines' picks decide what mails: nothing the Suggest says (Keep, Vendor, Do Not Sell) holds
  a picked item back.

  An entry is one stack: { bag, slot, link, count, item, flagged, kinds, why, group, boe }
  item: its TSM item string
  flagged: { [the line's key] = true } for the one line that takes it, empty when none does
  kinds: { that line's label }
  why: nil when a line takes it, else "unpicked", or "ungrouped" when it's in no group
  group: an unpicked item's group, as players read it
  boe: whether it's Bind on Equip, for what a disenchant-only tab holds back

  Also returns seen: [itemString] = true for every item that isn't bound, locked ones too.
  fresh walks the bags now, for Send. Without it the core's last walk is used, and only what changed is read again.
]]
function M.Scan(fresh)
  local entries, seen = {}, {}
  local showJunk = M.db.global.showJunk == true

  -- By slot, since a spare of the same ring that's in no set isn't equipment
  local setSlots = Item.EquipmentSetSlots()

  -- The lines, and each one's label by its key, read once. The entries share these label lists, so never change one
  local rows, labelsOf = Core.MailTargets.Rows(), {}
  for _, kind in ipairs(M.Kinds()) do
    local labels = labelsOf[kind.key] or {}
    labels[#labels + 1] = kind.label
    labelsOf[kind.key] = labels
  end

  -- The core's walk has the reagent bag, like TSM's own scan, and the keyring, which is left out
  for _, slotEntry in ipairs(Core.Bags.Read("bags", fresh).entries) do
    if not slotEntry.isKeyring then
      local bag, slot, link, locked, count =
        slotEntry.bag, slotEntry.slot, slotEntry.link, slotEntry.isLocked, slotEntry.count
      if not slotEntry.isBound then
        local itemString = TSM.ItemString(link)
        if itemString then
          seen[itemString] = true
          if not locked then
            --[[
              The item's record, read once: its folder and its Suggest, with this slot's facts (Core.Bags.FactsOf, the
              one way a bag copy is asked). Its flags are the ones the session kept, as in every window. The mailbox
              opening and Send get fresh prices first (M.FreshPrices).
            ]]
            local facts = Core.Bags.FactsOf(slotEntry, setSlots)
            local record = Core.FileSystem.Stat(itemString, facts)
            local info = Item.Info(itemString)

            --[[
              An item that binds as you get it can never be mailed, even where the slot doesn't say it's bound.
              Grey goes by quality, not by the Suggest: the switch is about every grey item, and to the Suggest a grey
              item the player keeps isn't junk.
            ]]
            local mailable = not (info and Item.BindsOnPickup(info.bindType))
            if mailable and (showJunk or not Item.IsJunk(itemString, facts.quality)) then
              --[[
                One line per item, the one with the more specific pick (Core.MailTargets). An item the player keeps goes
                only to a line that picks its group. A line with no character mails nothing, since it has no tab, but
                no other line gets its items.
              ]]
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

              entries[#entries + 1] = {
                bag = bag,
                slot = slot,
                link = link,
                count = count or 1,
                item = itemString,
                flagged = flagged,
                kinds = kinds,
                why = why,
                group = group,
                boe = info ~= nil and Item.BindsOnEquip(info.bindType),
              }
            end
          end
        end
      end
    end
  end

  return entries, seen
end

--[[
  Sort the entries into what the panel shows, with the player's + and - moves applied. Every list is in bag order.
  view.send[key]: a tab's { grouped, additional, all }. additional is what + moved in, and all is both together
  view.ignored: { grouped, unpicked, ungrouped }. grouped is what - held back, the others go by an entry's why.
]]
function M.Sort(entries)
  local view = { send = {}, ignored = { grouped = {}, unpicked = {}, ungrouped = {} } }
  for _, kind in ipairs(M.Kinds()) do
    view.send[kind.key] = { grouped = {}, additional = {}, all = {} }
  end

  for _, entry in ipairs(entries) do
    local move = moves[entry.item]

    -- No line takes it, so it's held back unless + moved it into a tab
    if entry.why then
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

--[[
  Get fresh prices, for the mailbox opening and Send. The core reads the flags again for every window, so what RT Mail
  lists and mails agrees with the bags and the tooltip. A rescan in between uses the flags the session kept.
]]
function M.FreshPrices()
  Core.Suggest.Refresh()
end

--[[
  List what this kind's Send button has to mail, over as many clicks as it takes: its tab's items, or none for a kind
  with no row (M.NOBODY).
  It always walks the bags now, never the kept scan.
]]
function M.Collect(kind)
  local tab = M.Sort((M.Scan(true))).send[kind.key]
  return tab and tab.all or {}
end

--[[
  The last full scan, kept for redraws that change neither the bags nor the settings, like + and - or switching tabs
  (M.RefreshFromLastScan). Sending never uses it.
]]
local cached

--- Drop the kept scan, so the next look at the bags is a new one
function M.Invalidate()
  cached = nil
end

--- Sort the kept scan for the panel, or a new one when there's none
function M.View()
  if not cached then
    local entries, seen = M.Scan()

    -- Items in a mail that's on its way come back if it fails, so their moves are kept
    if not M.pending then
      for item in pairs(moves) do
        if not seen[item] then
          moves[item] = nil
        end
      end
    end

    cached = entries
  end

  return M.Sort(cached)
end

--- Sending

--- Open the Send Mail tab, the second one, of the game's own mail window
local function ShowSendTab()
  if MailFrameTab_OnClick then
    MailFrameTab_OnClick(nil, 2)
  elseif MailFrameTab2 then
    MailFrameTab2:Click()
  end
end

--- Write a mail's subject: "RT Mail" and what its line picks first ("RT Mail AH"), so whoever gets it sees what it is
local function Subject(kind)
  local row = M.RowOf(kind)
  local first = row and row.picks and row.picks[1]
  return first and (M.title .. " " .. Core.MailTargets.PickLabel(first)) or M.title
end

--- Send one mail to this kind's character, with as many of its stacks as fit
function M.SendBatch(kind)
  if M.pending then
    return
  end

  local alt = M.GetAlt(kind)
  if not alt then
    M:Print(("Nobody gets this mail on %s yet. Set who gets mail with /rts mail."):format(Core.RealmFaction()))
    return
  end

  if alt:lower() == Core.PlayerFullName():lower() then
    M:Print("That's you. Pick a different alt.")
    return
  end

  -- Only the game's own window needs its Send tab open. TSM's doesn't
  if MailFrame:IsShown() then
    ShowSendTab()
  end

  for attachSlot = 1, MAX_ATTACH do
    if GetSendMailItem(attachSlot) then
      M:Print("A mail already has items attached. Send it or clear it first.")
      return
    end
  end

  -- What it mails goes by fresh prices
  M.FreshPrices()

  local toSend = M.Collect(kind)
  if #toSend == 0 then
    M:Print("Nothing to send to " .. alt .. ".")
    return
  end

  local attached = 0
  for _, entry in ipairs(toSend) do
    if attached >= MAX_ATTACH then
      break
    end

    ClearCursor()
    PickupItem(entry.bag, entry.slot)
    ClickSendMailItemButton(attached + 1)
    if CursorHasItem() then
      ClearCursor() -- it can't be mailed, so it's skipped
    else
      attached = attached + 1
    end
  end

  if attached == 0 then
    return
  end

  M.pending = true

  -- Only the Send button changes now. The lists are drawn again once the mail is sent or fails
  M.ShowSending()

  -- Gold or COD left in the window must never go along (TSM clears them before it sends too)
  SetSendMailMoney(0)
  SetSendMailCOD(0)

  SendMail(alt, Subject(kind), "")

  local stacksLeft = #toSend - attached
  M:Print(
    ("Sent %d to %s.%s"):format(attached, alt, stacksLeft > 0 and (" %d left, click again."):format(stacksLeft) or "")
  )
end

--[[
  List what the next click mails, one line per item in bag order: { { link, count, stacks }, ... }. count is all its
  stacks added up, stacks how many there are. Also returns how many stacks wait for a later click.
]]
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
