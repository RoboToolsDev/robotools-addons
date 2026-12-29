--- RT Mail: the bag scan and sending. One click sends one mail, since the game allows no more, so nothing is chained

local _, ns = ...
local Core, M = ns.Core, ns.RTMail
local TSM, Item = Core.TSM, Core.Item
local MAX_ATTACH = M.MAX_ATTACH

M.pending = false -- true while a mail is on its way

--- Bags + TSM

-- Newer clients have C_Container, older ones the global
local PickupItem = (C_Container and C_Container.PickupContainerItem) or PickupContainerItem

-- What + and - moved in the panel: [itemString] = "ignored", or the key of the tab it goes to. Never saved
local moves = {}

function M.GetMove(itemString)
  return moves[itemString]
end

function M.SetMove(itemString, move)
  moves[itemString] = move
end

local NO_KINDS = {} -- the kinds of an entry no line takes

--- List every stack in the bags that can be mailed. isFresh walks the bags now, for Send
function M.Scan(isFresh)
  local entries, seenItems = {}, {}
  local showJunk = M.db.global.showJunk == true

  -- By slot, since a spare of the same ring that's in no set isn't equipment
  local setSlots = Item.GetEquipmentSetSlots()

  -- The entries share these label lists, so never change one
  local rows, labelsOf = Core.MailTargets.GetRows(), {}
  for _, kind in ipairs(M.GetKinds()) do
    local labels = labelsOf[kind.key] or {}
    labels[#labels + 1] = kind.label
    labelsOf[kind.key] = labels
  end

  -- The core's walk has the keyring too, which is left out
  for _, slotEntry in ipairs(Core.Bags.Read("bags", isFresh).entries) do
    if not slotEntry.isKeyring then
      local bag, slot, link, locked, count =
        slotEntry.bag, slotEntry.slot, slotEntry.link, slotEntry.isLocked, slotEntry.count
      if not slotEntry.isBound then
        local itemString = TSM.GetItemString(link)
        if itemString then
          seenItems[itemString] = true
          if not locked then
            -- Asked the one way a bag copy is (Core.Bags.GetFacts), so the mail says what the bags say
            local facts = Core.Bags.GetFacts(slotEntry, setSlots)
            local record = Core.FileSystem.GetItemRecord(itemString, facts)
            local info = Item.GetInfo(itemString)

            -- An item that binds as you get it can't be mailed, even where the slot doesn't say it's bound
            local mailable = not (info and Item.DoesBindOnPickup(info.bindType))
            if mailable and (showJunk or not Item.IsJunk(itemString, facts.quality)) then
              -- A line with no character mails nothing, but no other line gets its items
              local rowIndex = Core.MailTargets.FindRowForRecord(record)
              local row = rowIndex and rows[rowIndex]
              local flaggedKeys, kinds, reason, group = {}, NO_KINDS, nil, nil
              local isNamed = row ~= nil and (row.name or "") ~= ""

              if isNamed and row.key then
                flaggedKeys[row.key] = true
                kinds = labelsOf[row.key] or NO_KINDS
              elseif record.folder then
                reason, group = "unpicked", TSM.FormatGroup(record.folder)
              else
                reason = "ungrouped"
              end

              entries[#entries + 1] = {
                bag = bag,
                slot = slot,
                link = link,
                count = count or 1,
                item = itemString,
                flagged = flaggedKeys,
                kinds = kinds,
                reason = reason,
                group = group,
                hasBlankLine = row ~= nil and not isNamed,
                boe = info ~= nil and Item.DoesBindOnEquip(info.bindType),
              }
            end
          end
        end
      end
    end
  end

  return entries, seenItems
end

--- Sort the entries into what the panel shows, with the player's + and - moves applied
function M.Sort(entries)
  local view = { send = {}, ignored = { grouped = {}, unpicked = {}, ungrouped = {} } }
  for _, kind in ipairs(M.GetKinds()) do
    view.send[kind.key] = { grouped = {}, additional = {}, all = {} }
  end

  for _, entry in ipairs(entries) do
    local move = moves[entry.item]

    -- No line takes it, so it's held back unless + moved it into a tab
    if entry.reason then
      local tab = move and view.send[move] or nil
      if tab then
        tab.additional[#tab.additional + 1] = entry
        tab.all[#tab.all + 1] = entry
      else
        local heldSection = view.ignored[entry.reason]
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

--- Get fresh prices, so what RT Mail lists and mails agrees with the bags and the tooltip
function M.RefreshPrices()
  Core.Suggest.Refresh()
end

--- List what this kind's Send button has to mail. It always walks the bags now, never the kept scan
function M.Collect(kind)
  local tab = M.Sort((M.Scan(true))).send[kind.key]
  return tab and tab.all or {}
end

-- The last full scan, kept for redraws like + and - or switching tabs. Sending never uses it
local cached

--- Drop the kept scan
function M.DropScan()
  cached = nil
end

--- Sort the kept scan for the panel, or a new one when there's none
function M.GetView()
  if not cached then
    local entries, seenItems = M.Scan()

    -- Items in a mail that's on its way come back if it fails, so their moves are kept
    if not M.pending then
      for item in pairs(moves) do
        if not seenItems[item] then
          moves[item] = nil
        end
      end
    end

    cached = entries
  end

  return M.Sort(cached)
end

--- Sending

--- Open the Send Mail tab of the game's own mail window
local function ShowSendTab()
  if MailFrameTab_OnClick then
    MailFrameTab_OnClick(nil, 2)
  elseif MailFrameTab2 then
    MailFrameTab2:Click()
  end
end

--- Write a mail's subject: "RT Mail" and what its line picks first
local function BuildSubject(kind)
  local row = M.FindKindRow(kind)
  local first = row and row.picks and row.picks[1]
  return first and (M.title .. " " .. Core.MailTargets.GetPickLabel(first)) or M.title
end

-- What chat says once our last mail really went
local sentLine

--- Say in chat that our mail went
function M.SaySent()
  if sentLine then
    M:Print(sentLine)
    sentLine = nil
  end
end

--- Forget our last mail as any mail goes out, so a mail of the player's own is never called ours
function M.ForgetSent()
  sentLine = nil
end

--- Take our mail's items back out of the window, once the player didn't want to send it
function M.TakeBack()
  M.pending = false
  ClearSendMail()
end

--- Send one mail to this kind's character, with as many of its stacks as fit
function M.SendBatch(kind)
  if M.pending then
    return
  end

  local alt = M.GetAlt(kind)
  if not alt then
    M:Print(("Nobody gets this mail on %s yet. Set who gets mail with /rts mail."):format(Core.GetRealmFaction()))
    return
  end

  if alt:lower() == Core.GetPlayerFullName():lower() then
    M:Print("That's you. Pick a different alt.")
    return
  end

  -- TSM's window doesn't need its Send tab open
  if MailFrame:IsShown() then
    ShowSendTab()
  end

  for attachSlot = 1, MAX_ATTACH do
    if GetSendMailItem(attachSlot) then
      M:Print("A mail already has items attached. Send it or clear it first.")
      return
    end
  end

  M.RefreshPrices()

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

  -- The lists are drawn again once the mail is sent or fails
  M.ShowSending()

  -- Gold or COD left in the window must never go along
  SetSendMailMoney(0)
  SetSendMailCOD(0)

  SendMail(alt, BuildSubject(kind), "")

  -- After SendMail, which forgets the line before
  local stacksLeft = #toSend - attached
  sentLine = ("Sent %d to %s.%s"):format(
    attached,
    alt,
    stacksLeft > 0 and (" %d left, click again."):format(stacksLeft) or ""
  )
end

--- List what the next click mails, one line per item, and how many stacks wait for a later click
function M.GetNextBatch(toSend)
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
