--- RT Mail: the bag scan and sending. One click sends one mail, since the game allows no more, so nothing is chained

local _, ns = ...
local Core, M = ns.Core, ns.RTMail
local TSM, Item = Core.TSM, Core.Item
local MAX_ATTACH = M.MAX_ATTACH

local SEND_MAIL_TAB = 2 -- the mail window's tabs are Inbox, then Send Mail
local NO_LABELS = {} -- the tab labels of an entry no line takes

M.isPending = false -- true while a mail is on its way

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

--- List each line's tab labels by its key. The entries share these lists, so never change one
local function ListTabLabels()
  local labelsByKey = {}
  for _, kind in ipairs(M.GetKinds()) do
    local labels = labelsByKey[kind.key] or {}
    labels[#labels + 1] = kind.label
    labelsByKey[kind.key] = labels
  end

  return labelsByKey
end

--- Note on an entry which line takes its item, or why none does
local function SetEntryLine(entry, record, scan)
  -- A line with no character mails nothing, but no other line gets its items
  local lineIndex = Core.MailTargets.FindRowForRecord(record)
  local line = lineIndex and scan.lines[lineIndex]
  local isNamed = line ~= nil and (line.name or "") ~= ""
  entry.tabKeys, entry.tabLabels = {}, NO_LABELS

  if isNamed and line.key then
    entry.tabKeys[line.key] = true
    entry.tabLabels = scan.labelsByKey[line.key] or NO_LABELS
  elseif record.folder then
    entry.reason, entry.group = "unpicked", TSM.FormatGroup(record.folder)
  else
    entry.reason = "ungrouped"
  end

  entry.hasBlankLine = line ~= nil and not isNamed
end

--- Add a bag slot's stack to the scan, if it can and should be mailed
local function AddStack(slotEntry, scan)
  -- The core's walk has the keyring too, which is left out
  if slotEntry.isKeyring or slotEntry.isBound then
    return
  end

  local itemString = TSM.GetItemString(slotEntry.link)
  if not itemString then
    return
  end

  scan.seenItems[itemString] = true
  if slotEntry.isLocked then
    return
  end

  -- Asked the one way a bag copy is (Core.Bags.GetFacts), so the mail says what the bags say
  local facts = Core.Bags.GetFacts(slotEntry, scan.setSlots)
  local record = Core.FileSystem.GetItemRecord(itemString, facts)
  local itemInfo = Item.GetInfo(itemString)

  -- An item that binds as you get it can't be mailed, even where the slot doesn't say it's bound
  if itemInfo and Item.DoesBindOnPickup(itemInfo.bindType) then
    return
  end

  if not scan.showJunk and Item.IsJunk(itemString, facts.quality) then
    return
  end

  local entry = {
    bag = slotEntry.bag,
    slot = slotEntry.slot,
    link = slotEntry.link,
    count = slotEntry.count or 1,
    item = itemString,
  }
  SetEntryLine(entry, record, scan)
  entry.isBoE = itemInfo ~= nil and Item.DoesBindOnEquip(itemInfo.bindType)

  scan.entries[#scan.entries + 1] = entry
end

--- List every stack in the bags that can be mailed. isFresh walks the bags now, for Send
function M.Scan(isFresh)
  local scan = { entries = {}, seenItems = {}, showJunk = M.db.global.showJunk == true }

  -- By slot, since a spare of the same ring that's in no set isn't equipment
  scan.setSlots = Item.GetEquipmentSetSlots()
  scan.lines = Core.MailTargets.GetRows()
  scan.labelsByKey = ListTabLabels()

  for _, slotEntry in ipairs(Core.Bags.ReadSlots("bags", isFresh).entries) do
    AddStack(slotEntry, scan)
  end

  return scan.entries, scan.seenItems
end

--- Put an entry in one part of a tab, and in the tab's list of all it mails
local function AddToTab(tab, part, entry)
  tab[part][#tab[part] + 1] = entry
  tab.all[#tab.all + 1] = entry
end

--- Put one entry where the panel shows it
local function SortEntry(view, entry)
  local move = moves[entry.item]

  -- No line takes it, so it's held back unless + moved it into a tab
  if entry.reason then
    local tab = move and view.send[move] or nil
    if tab then
      AddToTab(tab, "additional", entry)
    else
      local heldSection = view.ignored[entry.reason]
      heldSection[#heldSection + 1] = entry
    end

    return
  end

  if move == "ignored" then
    view.ignored.grouped[#view.ignored.grouped + 1] = entry
    return
  end

  for key in pairs(entry.tabKeys) do
    AddToTab(view.send[key], "grouped", entry)
  end
end

--- Sort the entries into what the panel shows, with the player's + and - moves applied
function M.BuildView(entries)
  local view = { send = {}, ignored = { grouped = {}, unpicked = {}, ungrouped = {} } }
  for _, kind in ipairs(M.GetKinds()) do
    view.send[kind.key] = { grouped = {}, additional = {}, all = {} }
  end

  for _, entry in ipairs(entries) do SortEntry(view, entry) end

  return view
end

--- Get fresh prices, so what RT Mail lists and mails agrees with the bags and the tooltip
function M.RefreshPrices()
  Core.Suggest.Refresh()
end

--- List what this kind's Send button has to mail. It always walks the bags now, never the kept scan
function M.Collect(kind)
  local tab = M.BuildView((M.Scan(true))).send[kind.key]
  return tab and tab.all or {}
end

-- The last full scan, kept for redraws like + and - or switching tabs. Sending never uses it
local cachedEntries

--- Drop the kept scan
function M.DropScan()
  cachedEntries = nil
end

--- Drop the + and - moves of items that have left the bags
local function ForgetUnseenMoves(seenItems)
  for item in pairs(moves) do
    if not seenItems[item] then
      moves[item] = nil
    end
  end
end

--- Sort the kept scan for the panel, or a new one when there's none
function M.GetView()
  if not cachedEntries then
    local entries, seenItems = M.Scan()

    -- Items in a mail that's on its way come back if it fails, so their moves are kept
    if not M.isPending then
      ForgetUnseenMoves(seenItems)
    end

    cachedEntries = entries
  end

  return M.BuildView(cachedEntries)
end

--- Sending

--- Open the Send Mail tab of the game's own mail window
local function OpenSendTab()
  if MailFrameTab_OnClick then
    MailFrameTab_OnClick(nil, SEND_MAIL_TAB)
  elseif MailFrameTab2 then
    MailFrameTab2:Click()
  end
end

--- Write a mail's subject: "RT Mail" and what its line picks first
local function BuildSubject(kind)
  local line = M.FindKindLine(kind)
  local firstPick = line and line.picks and line.picks[1]
  if not firstPick then
    return M.title
  end

  return M.title .. " " .. Core.MailTargets.GetPickLabel(firstPick)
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

--- Forget our last mail, so nothing else is ever called ours
function M.ForgetSent()
  sentLine = nil
end

--- Take our mail's items back out of the window, once the player didn't want to send it
function M.TakeBack()
  M.isPending = false

  -- First, because the game seems to call an emptied mail window a sent mail too
  M.ForgetSent()
  ClearSendMail()
end

--- Get who this kind's mail goes to, or say in chat why it can't go
local function FindRecipient(kind)
  local alt = M.GetAlt(kind)
  if not alt then
    M:Print(("Nobody gets this mail on %s yet. Set who gets mail with /rts mail."):format(Core.GetRealmFaction()))
    return
  end

  if alt:lower() == Core.GetPlayerFullName():lower() then
    M:Print("That's you. Pick a different alt.")
    return
  end

  return alt
end

--- Check whether the mail window already holds an item
local function HasAttachedItem()
  for attachSlot = 1, MAX_ATTACH do
    if GetSendMailItem(attachSlot) then
      return true
    end
  end

  return false
end

--[[
  Attach as many of the stacks as one mail fits. Counts them, the ones the game wouldn't take, and the ones that didn't
  stay: TSM's Send page moves each one to its own list and empties the mail
]]
local function AddAttachments(toSend)
  local attached, refused, taken = 0, 0, 0
  for _, entry in ipairs(toSend) do
    if attached + taken >= MAX_ATTACH then
      break
    end

    ClearCursor()
    PickupItem(entry.bag, entry.slot)
    ClickSendMailItemButton(attached + 1)
    if CursorHasItem() then
      ClearCursor() -- it can't be mailed, so it's skipped
      refused = refused + 1
    elseif GetSendMailItem(attached + 1) then
      attached = attached + 1
    else
      taken = taken + 1
    end
  end

  return attached, refused, taken
end

--- Write what chat says once a mail went
local function BuildSentLine(alt, attached, stacksLeft)
  local leftText = ""
  if stacksLeft > 0 then
    leftText = (" %d left, click again."):format(stacksLeft)
  end

  return ("Sent %d to %s.%s"):format(attached, alt, leftText)
end

--- Send one mail to this kind's character, with as many of its stacks as fit
function M.SendBatch(kind)
  if M.isPending then
    return
  end

  local alt = FindRecipient(kind)
  if not alt then
    return
  end

  -- TSM's window doesn't need its Send tab open
  if MailFrame:IsShown() then
    OpenSendTab()
  end

  if HasAttachedItem() then
    M:Print("A mail already has items attached. Send it or clear it first.")
    return
  end

  M.RefreshPrices()

  local toSend = M.Collect(kind)
  if #toSend == 0 then
    M:Print("Nothing to send to " .. alt .. ".")
    return
  end

  local attached, refused, taken = AddAttachments(toSend)
  if not HasAttachedItem() then
    if taken > 0 then
      local text = "Nothing was mailed: TSM's Send page took the items. Click Inbox in TSM's window, then Send %s."
      M:Print(text:format(alt))
    else
      M:Print("The game won't let any of these be mailed.")
    end
    return
  end

  M.isPending = true

  -- The lists are drawn again once the mail is sent or fails
  M.ShowSending()

  -- Gold or COD left in the window must never go along
  SetSendMailMoney(0)
  SetSendMailCOD(0)

  SendMail(alt, BuildSubject(kind), "")

  -- After SendMail, which forgets the line before
  sentLine = BuildSentLine(alt, attached, #toSend - attached - refused)
end
