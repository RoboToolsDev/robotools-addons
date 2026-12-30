--[[
  RT Mail: the panel beside the mailbox, docked to the right of whichever mail window shows, the game's or TSM's.
  Grouped Items is what the open tab mails, Ungrouped Items what could be mailed but no tab mails.
]]

local _, ns = ...
local Core, M = ns.Core, ns.RTMail
local UI, Item, Tooltip, Theme = Core.UI, Core.Item, Core.Tooltip, Core.Theme

local SIZE = Theme.SIZE
local PANEL_WIDTH, ROW_HEIGHT = SIZE.windows.mailPanel.width, SIZE.row
local BOX_INSET = SIZE.pad -- a box's edge to what's in it
local BOX_GAP = 10 -- between the two boxes, and between the lower one and the Send button
local BOX_WIDTH = PANEL_WIDTH - 2 * SIZE.pad
local LIST_WIDTH = BOX_WIDTH - 2 * BOX_INSET - SIZE.gutter -- leaves room for the scrollbar
local BOXES_TOP = 34 -- the window's top to the first box
local PANEL_DEFAULT_HEIGHT = SIZE.windows.mailPanel.height -- until the window it's docked on says its own

-- The core keeps looking for this window, since neither the game nor TSM says when it shows (UI.WatchDockWindow)
local DOCK_NAME = "mail"
local DOCK_CONTEXT = "docking its window to the mailbox"

-- TSM's own mail window takes over a frame or two after the mailbox opens. Past this, it isn't coming
local TSM_STUCK_AFTER_SECONDS = 1.5

-- A normal close hides the window a moment before the game says the mailbox closed, so it has to look stuck this long
local TSM_STUCK_FOR_SECONDS = 1

local STUCK_CONTEXT = "noticing TSM's mail window got stuck"

local ANSWER_SECONDS = 1 -- after the game's question closes, how long to wait for word of the mail
local ANSWER_CONTEXT = "updating after the game asked about a mail"
local ASKED_EVENT = "SECURE_TRANSFER_CONFIRM_SEND_MAIL" -- the game asks if you know who gets the mail

-- Never a popup. The second one is for once that inbox is closed, when only a reload helps
local STUCK_LINE = "TSM's mail window might be stuck. Type /reload if the mailbox doesn't open."
local STUCK_AGAIN_LINE = "TSM's mail is still stuck, so this mailbox won't open again until you type /reload."

-- The one tab while nobody gets mail on this realm and faction (M.NOBODY)
local NOBODY_LINE = "Nobody gets mail on this realm yet."
local SET_WHO_BUTTON = "Set who gets mail"
local NOBODY_TIP = "Pick who gets which groups of items on RT Mail's page."
local EMPTY_TAB = { grouped = {}, additional = {}, all = {} } -- for a tab with no line. Never change it

-- Ungrouped Items' sections, top to bottom. "grouped" is what the player held back with -
local HELD_SECTIONS = { "grouped", "unpicked", "ungrouped" }
local SECTION_NAMES = { grouped = "Grouped items ignored", unpicked = "Not on any line", ungrouped = "Ungrouped" }

-- Asks before mailing a character that isn't yours. Accept is that mail's one click
local NOT_YOURS_POPUP = "ROBOTOOLS_RTMAIL_NOT_YOURS"

-- Between the fields of a line, and between lines, in what a list is compared by
local FIELD_SEPARATOR, LINE_SEPARATOR = "\31", "\30"

local panel, window, body
local tabs, sendButton, sendList, heldList
local sendBox, heldBox, sendHeader, heldHeader
local splitHandle -- dragged to give one box more room
local foldedBoxes = { send = false, held = false } -- which boxes are folded, kept until a reload
local isMailOpen = false
local question -- the game's question about our mail: { isOpen }, nil once we know what became of the mail

local mailShownAt
local stuckMark -- a new table each time it starts to look stuck, so the timer can check it's the same one
local stuckSaid -- what chat said this visit: nil, "said", or "saidAgain" once the stuck inbox was closed

-- What each list last drew, so a refresh that changes nothing doesn't redraw it
local drawnSignatures = {}

M.frames = {}

--- Ask before mailing a kind's character. The question keeps the name it shows
local function AskAboutStranger(kind)
  local alt = M.GetAlt(kind)
  UI.ShowConfirm(NOT_YOURS_POPUP, alt, nil, { kind = kind, alt = alt })
end

--- Mail the character the question named. Its line can go to somebody else by now, and then nothing is sent
local function OnStrangerAccepted(_, asked)
  if M.GetAlt(asked.kind) == asked.alt then
    M.SendBatch(asked.kind)
    return
  end

  if not M.ShouldConfirmRecipient(asked.kind) then
    M:Print(
      ("Nothing was sent: that line doesn't go to %s anymore. Check the name on the Send button first."):format(
        asked.alt
      )
    )
    return
  end

  -- A frame later, since the popup hides once it's answered
  C_Timer.After(
    0,
    Core.Guard(M, "asking again before a mail to a new name", function()
      if isMailOpen and M.ShouldConfirmRecipient(asked.kind) then
        AskAboutStranger(asked.kind)
      end
    end)
  )
end

UI.CreateConfirm(
  NOT_YOURS_POPUP,
  "The character you're attempting to send Mail to is not an alt on this "
    .. "account. Are you sure you want to send this?\n\nTo: %s",
  OnStrangerAccepted,
  {
    accept = SEND_LABEL or "Send",
    module = M,
    context = "sending a mail to a character that isn't yours",
    window = function() return window end,
    dim = false,
  }
)

--- The lists

--- Make one line per item from the scan's one entry per stack
local function GroupByItem(entries)
  local lines, lineByItem = {}, {}
  for _, entry in ipairs(entries) do
    local line = lineByItem[entry.item]
    if not line then
      line = {
        item = entry.item,
        link = entry.link,
        count = 0,
        stacks = 0,
        reason = entry.reason,
        group = entry.group,
        hasBlankLine = entry.hasBlankLine,
        tabLabels = entry.tabLabels,
      }
      lineByItem[entry.item] = line
      lines[#lines + 1] = line
    end

    line.count, line.stacks = line.count + entry.count, line.stacks + 1
  end

  return lines
end

--- Write a line's count, a text of its own so a long name can't push it out of view
local function BuildCountText(line)
  return "x" .. line.count
end

--- Say why an item is in Ungrouped Items, for its tooltip
local function BuildReasonText(line)
  local reason
  if line.reason and line.hasBlankLine then
    reason = "The line that picks it has no character yet."
  elseif line.reason == "unpicked" then
    reason = ("No line picks its group (%s)."):format(line.group or "?")
  elseif line.reason == "ungrouped" then
    reason = "It's in no TSM group, so no line picks it."
  else
    reason = "You held it back with -."
  end

  if line.tabLabels and #line.tabLabels > 0 then
    reason = reason .. " Its line mails it to " .. table.concat(line.tabLabels, ", ") .. "."
  end

  return reason
end

--- Say what a row's + or - does, for its tooltip
local function BuildActionTip(button)
  local row = button.row
  local line, section = row.data, row.section
  if not line or not section then
    return ""
  end

  if section.list == "send" then
    if section.key == "grouped" then
      return "Don't send: move to Grouped items ignored."
    end

    return "Don't send: move back to " .. (SECTION_NAMES[line.reason] or "Ungrouped Items") .. "."
  end

  if section.key == "grouped" then
    return "Send again: back to Grouped Items under " .. table.concat(line.tabLabels or {}, " and ") .. "."
  end

  if M.GetOpenKind().isNobody then
    return NOBODY_TIP
  end

  return ("Send with %s: move to Additional Items in this tab."):format(M.GetOpenKind().label)
end

--- Move every stack of the item as its + or - is clicked
local function OnActionClicked(button)
  local row = button.row
  local line, section = row.data, row.section
  if not line or not section then
    return
  end

  if section.list == "send" then
    M.SetMove(line.item, section.key == "grouped" and "ignored" or nil)
  elseif section.key == "grouped" then
    M.SetMove(line.item, nil) -- back to its own tab
  elseif not M.GetOpenKind().isNobody then
    -- With nobody set there's no tab to send it with
    M.SetMove(line.item, M.GetOpenKind().key)
  end

  Tooltip.Hide()
  M.RefreshFromLastScan()
end

--- Fill a row's item tooltip
local function FillRowTooltip(tooltip, row)
  local line, section = row.data, row.section
  if not (line and section) then
    return
  end

  tooltip:SetHyperlink(line.link)
  if section.list == "held" then
    tooltip:AddLine(" ")
    Tooltip.AddWrapped(tooltip, "Not mailed. " .. BuildReasonText(line), "accent")
  elseif section.key == "additional" then
    tooltip:AddLine(" ")
    Tooltip.AddWrapped(
      tooltip,
      "Moved in with + from " .. (SECTION_NAMES[line.reason] or "Ungrouped Items") .. ".",
      "accent"
    )
  end
end

--- Make a row for a list: "send" rows have a - button, "held" rows a +
local function CreateRow(rowType, child)
  local row = UI.CreateListRow(child, LIST_WIDTH, ROW_HEIGHT, { action = true, actionTip = BuildActionTip, module = M })
  row.action.glyph:SetText(rowType == "held" and "+" or "-")

  UI.AddDevFields(row, function(self)
    local line, section = self.data, self.section
    if not line then
      return {}
    end

    return {
      { "List", section and section.list or rowType },
      { "Section", section and section.key or "unknown" },
      { "Item", tostring(line.link) },
      { "Items / stacks", ("%s / %s"):format(tostring(line.count), tostring(line.stacks)) },
      { "Mail to", table.concat(line.tabLabels or {}, " and ") },
      { "Held back because", line.reason and tostring(line.reason) or "not held" },
    }
  end)

  row.action:SetScript("OnClick", Core.Guard(M, "moving an item with + or -", OnActionClicked))

  UI.AddTip(row, { kind = "item", lines = FillRowTooltip, module = M, context = "showing an item's tooltip" })

  return row
end

local function FillRow(row, line)
  row.icon:SetTexture(Item.GetIcon(line.link))
  row.text:SetText(line.link)
  row.count:SetText(BuildCountText(line))
end

--- Make one section of a list, for UI.CreateSectionList
local function BuildSection(list, key, title, entries)
  return {
    list = list,
    key = key,
    title = title,
    items = GroupByItem(entries),
    rowType = list,
    rowHeight = ROW_HEIGHT,
    fill = FillRow,
  }
end

--- Write everything one line shows as a string
local function BuildLineSignature(line)
  return table.concat({
    tostring(line.item),
    tostring(line.link),
    tostring(line.count),
    tostring(line.reason),
    tostring(line.group),
    tostring(line.hasBlankLine),
    table.concat(line.tabLabels or {}, ","),
  }, FIELD_SEPARATOR)
end

--- Write everything a list shows as one string, to compare with what it drew last
local function BuildListSignature(sections, emptyText)
  local parts = { emptyText }
  for _, section in ipairs(sections) do
    parts[#parts + 1] = section.key .. "=" .. section.title
    for _, line in ipairs(section.items) do
      parts[#parts + 1] = BuildLineSignature(line)
    end
  end

  return table.concat(parts, LINE_SEPARATOR)
end

--- Draw a list only when what it shows changed
local function DrawList(list, name, sections, emptyText)
  local signature = BuildListSignature(sections, emptyText)
  if drawnSignatures[name] == signature then
    return
  end

  drawnSignatures[name] = signature
  list:Set(sections, emptyText)
end

--- The two boxes

--- Get the room the two boxes share, and a folded box's height
local function GetBoxRoom()
  local bodyHeight = tonumber(body:GetHeight())
  if not bodyHeight or bodyHeight <= 0 then
    bodyHeight = PANEL_DEFAULT_HEIGHT
  end

  local sendRoom = SIZE.pad + SIZE.button + BOX_GAP -- the Send button's row
  return bodyHeight - BOXES_TOP - sendRoom - BOX_GAP, UI.FOLD_HEADER_HEIGHT + BOX_INSET
end

--- Get the least height a box keeps while the line between them is dragged
local function GetLeastBoxHeight()
  return (select(2, GetBoxRoom())) + UI.SPLIT_MIN_ROWS * ROW_HEIGHT
end

--- Lay out the two boxes: half and half, or by M.GetPanelSettings().split. A folded one is only its header
local function PlaceBoxes()
  if not (body and sendBox) then
    return
  end

  local space, foldedHeight = GetBoxRoom()
  local sendHeight, heldHeight
  if foldedBoxes.send and foldedBoxes.held then
    sendHeight, heldHeight = foldedHeight, foldedHeight
  elseif foldedBoxes.send then
    sendHeight, heldHeight = foldedHeight, space - foldedHeight
  elseif foldedBoxes.held then
    sendHeight, heldHeight = space - foldedHeight, foldedHeight
  else
    sendHeight = UI.CalculateSplitTop(M.GetPanelSettings().split, space, GetLeastBoxHeight(), GetLeastBoxHeight())
    heldHeight = space - sendHeight
  end

  sendBox:ClearAllPoints()
  sendBox:SetPoint("TOPLEFT", body, "TOPLEFT", SIZE.pad, -BOXES_TOP)
  sendBox:SetWidth(BOX_WIDTH)
  sendBox:SetHeight(math.max(sendHeight, foldedHeight))

  heldBox:ClearAllPoints()
  heldBox:SetPoint("TOPLEFT", sendBox, "BOTTOMLEFT", 0, -BOX_GAP)
  heldBox:SetWidth(BOX_WIDTH)
  heldBox:SetHeight(math.max(heldHeight, foldedHeight))

  sendList.scroll:SetShown(not foldedBoxes.send)
  heldList.scroll:SetShown(not foldedBoxes.held)

  -- The strip to drag sits in the gap between them, only while both are open
  splitHandle:ClearAllPoints()
  splitHandle:SetPoint("TOPLEFT", sendBox, "BOTTOMLEFT", 0, 0)
  splitHandle:SetWidth(BOX_WIDTH)
  splitHandle:SetHeight(BOX_GAP)
  splitHandle:SetShown(not foldedBoxes.send and not foldedBoxes.held)
end

--- Make one of the two boxes: its header, which folds it, and its list
local function CreateBox(title, key)
  local box = CreateFrame("Frame", nil, body, UI.BACKDROP_TEMPLATE)
  UI.AddSectionBox(box)

  local header = UI.CreateFoldHeader(box, {
    title = title,
    folded = foldedBoxes[key],
    module = M,
    context = "folding the " .. title .. " box",
    onToggle = function(isFolded)
      foldedBoxes[key] = isFolded
      PlaceBoxes()
    end,
  })
  header:SetPoint("TOPLEFT", box, "TOPLEFT", 0, -2)
  header:SetPoint("TOPRIGHT", box, "TOPRIGHT", 0, -2)

  local list = UI.CreateSectionList(box, LIST_WIDTH, CreateRow)
  list.scroll:SetPoint("TOPLEFT", box, "TOPLEFT", BOX_INSET, -UI.FOLD_HEADER_HEIGHT - 2)
  list.scroll:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -BOX_INSET - SIZE.gutter, BOX_INSET)
  return box, header, list
end

--- What the open tab shows, and the Send button

--- Write a tab's hover: its character, then the groups going to them
local function BuildTabTip(kind)
  if kind.isNobody then
    return NOBODY_TIP
  end

  local line = M.FindKindLine(kind)
  local picks = {}
  for _, pick in ipairs(line and line.picks or {}) do
    picks[#picks + 1] = Core.MailTargets.GetPickLabel(pick)
  end

  local tip = Theme.GetCode("accent") .. (M.GetAlt(kind) or kind.label) .. "|r"
  if #picks > 0 then
    tip = tip .. "\n" .. table.concat(picks, "\n")
  end

  return tip
end

--- List the mailbox tabs: one per character that gets mail, or one that says nobody is set
local function GetTabList()
  local list = {}
  for _, kind in ipairs(M.GetShownKinds()) do
    list[#list + 1] = {
      key = kind.key,
      label = M.GetTabLabel(kind),
      tipIsData = not kind.isNobody,
      tip = function() return BuildTabTip(kind) end,
    }
  end

  return list
end

--- Show what the Send button says for the open tab, and whether it can be clicked
local function RefreshSendButton(kind, stackCount)
  if M.GetAlt(kind) then
    sendButton:SetText(("Send %s (%d)"):format(kind.label, stackCount))
    sendButton:SetEnabled(not M.isPending)
    return
  end

  -- Nobody gets mail here yet, so the button opens the page
  sendButton:SetText(SET_WHO_BUTTON)
  sendButton:SetEnabled(true)
end

--- List the held back entries a tab shows: only Bind on Equip gear on a disenchant-only tab
local function ListShownHeldEntries(entries, isHeldBoEOnly)
  if not isHeldBoEOnly then
    return entries
  end

  local boeOnly = {}
  for _, entry in ipairs(entries) do
    if entry.isBoE then
      boeOnly[#boeOnly + 1] = entry
    end
  end

  return boeOnly
end

--- Draw Ungrouped Items for the open tab
local function DrawHeldList(view, kind)
  local heldSections = {}
  for _, key in ipairs(HELD_SECTIONS) do
    local entries = ListShownHeldEntries(view.ignored[key], kind.isHeldBoEOnly)
    heldSections[#heldSections + 1] = BuildSection("held", key, SECTION_NAMES[key], entries)
  end

  DrawList(
    heldList,
    "held",
    heldSections,
    kind.isHeldBoEOnly and "No BoE items are being held back." or "Nothing is being held back."
  )
end

--- Show the last bag scan again (+ and -, switching tabs)
function M.RefreshFromLastScan()
  if not isMailOpen or not panel then
    return
  end

  local view = M.GetView()
  local kind = M.GetOpenKind()
  local tab = view.send[kind.key] or EMPTY_TAB
  local alt = M.GetAlt(kind)

  tabs:SetTabs(GetTabList())
  tabs:Select(kind.key)
  RefreshSendButton(kind, #tab.all)

  DrawList(sendList, "send", {
    BuildSection("send", "grouped", "Grouped Items", tab.grouped),
    BuildSection("send", "additional", "Additional Items", tab.additional),
  }, alt and "Nothing to send in this tab." or NOBODY_LINE)
  DrawHeldList(view, kind)

  panel:Layout()
end

--- Scan the bags again and show them
function M.Refresh()
  M.DropScan()
  M.RefreshFromLastScan()
end

--- Turn the Send button off while a mail is on its way
function M.ShowSending()
  question = nil
  if sendButton then
    sendButton:SetEnabled(false)
  end
end

--- Send the open tab's mail, asking first for a stranger. With nobody set, open the page
local function OnSendClicked()
  local kind = M.GetOpenKind()
  if not M.GetAlt(kind) then
    M.OpenOptions()
    return
  end

  if M.ShouldConfirmRecipient(kind) then
    AskAboutStranger(kind)
    return
  end

  M.SendBatch(kind)
end

--- Making the panel

--- Make the tab bar across the top
local function CreateTabs()
  tabs = UI.CreateTabBar(body, GetTabList(), function(key)
    M.GetPanelSettings().tab = key
    M.RefreshFromLastScan()
  end, M)

  -- As wide as the Send button
  tabs:SetPoint("TOPLEFT", body, "TOPLEFT", SIZE.pad, -6)
  tabs:SetPoint("RIGHT", body, "RIGHT", -SIZE.pad, 0)
end

local function CreateSendButton()
  sendButton = UI.CreateButton(body, PANEL_WIDTH - 2 * SIZE.pad)
  sendButton:SetPoint("BOTTOMLEFT", body, "BOTTOMLEFT", SIZE.pad, SIZE.pad)
  sendButton:SetScript("OnClick", Core.Guard(M, "sending a mail", OnSendClicked))
end

--- Make the two boxes and the line between them that drags
local function CreateBoxes()
  sendBox, sendHeader, sendList = CreateBox("Grouped Items", "send")
  heldBox, heldHeader, heldList = CreateBox("Ungrouped Items", "held")

  splitHandle = UI.CreateSplitHandle(body, {
    module = M,
    context = "resizing the Grouped Items and Ungrouped Items boxes",
    share = function() return M.GetPanelSettings().split end,
    space = function() return (GetBoxRoom()) end,
    minTop = GetLeastBoxHeight,
    minBottom = GetLeastBoxHeight,
    save = function(share) M.GetPanelSettings().split = share end,
    apply = PlaceBoxes,
  })
  PlaceBoxes()
  body:HookScript("OnSizeChanged", Core.Guard(M, "laying out its window", PlaceBoxes))
end

--- Make the panel and everything in it
local function CreatePanel()
  panel = UI.CreateSidePanel({
    name = "RT Mail",
    frameName = "RoboTools_RTMailPanel",
    module = M,
    width = PANEL_WIDTH,
    collapsed = function() return M.GetPanelSettings().collapsed end,
    setCollapsed = function(isCollapsed)
      M.GetPanelSettings().collapsed = isCollapsed
    end,
    openOptions = function() M.OpenOptions() end,
  })

  window, body = panel.window, panel.body

  CreateTabs()
  CreateSendButton()
  CreateBoxes()

  -- The panel's parts, for anything outside this file that looks at them
  M.frames = {
    window = window,
    body = body,
    tabs = tabs,
    send = sendButton,
    sendList = sendList,
    sendBox = sendBox,
    sendHeader = sendHeader,
    heldBox = heldBox,
    heldHeader = heldHeader,
    heldList = heldList,
    split = splitHandle,
    toggle = panel.toggle,
  }
end

--- Finding the mail window, docking to it, and noticing when TSM's is stuck

--- Find the mail window the player sees. After a stuck TSM mail the game's can say it's shown when it isn't
local function FindMailWindow()
  local tsmWindow = UI.FindTSMWindow(M.IsTSMMailOpen())
  if tsmWindow then
    return tsmWindow
  end

  if MailFrame:IsVisible() then
    return MailFrame
  end
end

--[[
  Check whether TSM's mail window looks stuck, a bug of TSM's (seen in 4.15.11): one Esc that closes the game's Options
  and TSM's mail window together leaves TSM thinking the mail is still open. The next mailbox shows the game's inbox
  without TSM's switch button, and once that's closed nothing opens until a reload. Only that inbox counts, since a
  normal close has no mail window for a moment too.
]]
local function DoesTSMMailLookStuck()
  if not (mailShownAt and Core.GetNow() - mailShownAt >= TSM_STUCK_AFTER_SECONDS and M.IsTSMLoaded()) then
    return false
  end
  return MailFrame:IsVisible() and not UI.FindTSMWindow(M.IsTSMMailOpen()) and not UI.FindTSMSwitchButton(MailFrame)
end

--- Say in chat that TSM's mail is stuck, if it still looks that way since mark
local function SayIfTSMMailStillStuck(mark)
  if stuckMark == mark and not stuckSaid and DoesTSMMailLookStuck() then
    stuckSaid = "said"
    M:Print(STUCK_LINE)
  end
end

--- Check for a stuck TSM mail
local function CheckTSMMailStuck()
  if not isMailOpen then
    return
  end

  if DoesTSMMailLookStuck() then
    if stuckMark then
      return
    end

    local mark = {}
    stuckMark = mark
    C_Timer.After(
      TSM_STUCK_FOR_SECONDS,
      Core.Guard(M, STUCK_CONTEXT, function() SayIfTSMMailStillStuck(mark) end)
    )
    return
  end

  stuckMark = nil

  -- That inbox was closed, and from now on this mailbox opens nothing
  if stuckSaid == "said" and not MailFrame:IsVisible() then
    stuckSaid = "saidAgain"
    M:Print(STUCK_AGAIN_LINE)
  end
end

--- Dock the panel to the mail window, as tall as it is
local function OnDockChanged(target)
  panel:Dock(target)
  CheckTSMMailStuck()
end

--- Mailbox events

--- Show the bags again once a mail was sent or failed
local function OnMailDone()
  -- Ours can't be done while the game still asks, so this is another mail
  if question and question.isOpen then
    return
  end

  M.isPending = false
  M.ForgetSent()
  M.Refresh()
end

--- Note that the game asks about a mail of ours
local function OnMailAsked()
  if M.isPending then
    question = { isOpen = true }
  else
    question = nil
  end
end

--- Wait a moment after the game's question closed. No word of the mail by then means Cancel, which has no event
local function WaitForMail(askedQuestion)
  C_Timer.After(
    ANSWER_SECONDS,
    Core.Guard(M, ANSWER_CONTEXT, function()
      if question ~= askedQuestion then
        return
      end

      -- The game is still busy with a mail, maybe ours
      if C_Mail.IsCommandPending() then
        WaitForMail(askedQuestion)
        return
      end

      question = nil
      M.TakeBack()
      M.RefreshFromLastScan()
    end)
  )
end

local function OnMailAnswered()
  if question and question.isOpen then
    question.isOpen = false
    WaitForMail(question)
  end
end

--- Make the panel the first time, then dock and fill it
local function OnMailboxOpened()
  if not panel then
    CreatePanel()
    UI.OnDockWindow(DOCK_NAME, Core.Guard(M, DOCK_CONTEXT, OnDockChanged))
  end

  isMailOpen = true
  mailShownAt, stuckMark, stuckSaid = Core.GetNow(), nil, nil

  -- TSM's window shows a frame later, and the core's watch catches it
  UI.WatchDockWindow(DOCK_NAME, FindMailWindow, M, DOCK_CONTEXT)
  C_Timer.After(TSM_STUCK_AFTER_SECONDS, Core.Guard(M, STUCK_CONTEXT, CheckTSMMailStuck))

  M.RefreshPrices()
  M.Refresh()
end

--- Forget this visit and put the panel away
local function OnMailboxClosed()
  -- No yes, or no mail on its way: it never goes
  if question and (question.isOpen or not C_Mail.IsCommandPending()) then
    M.ForgetSent()
  end

  isMailOpen, M.isPending, mailShownAt, stuckMark, stuckSaid = false, false, nil, nil, nil
  question = nil
  UI.HideConfirm(NOT_YOURS_POPUP)
  M.DropScan()
  drawnSignatures = {} -- the next mailbox draws both lists
  UI.StopWatchingDockWindow(DOCK_NAME) -- this hides the panel too
end

--[[
  Draw the bags again, but not while a mail is on its way: its items are leaving the bags, so that draws once, when
  it's done
]]
local function RefreshUnlessPending()
  if not isMailOpen then
    return
  end

  if M.isPending then
    M.DropScan()
  else
    M.Refresh()
  end
end

local function OnMailSent()
  -- Ours can't have gone while the game still asks
  if question and question.isOpen then
    return
  end

  question = nil
  M.SaySent()
  OnMailDone()
end

--- Listen for the game asking about a stranger, and for that question closing
local function ListenForQuestion()
  -- Not every client asks. One that does turns its own Send button back on as the question closes
  local canAsk = C_EventUtils and C_EventUtils.IsEventValid and C_EventUtils.IsEventValid(ASKED_EVENT)
  if canAsk and SendMailFrame_EnableSendMailButton then
    M:RegisterEvent(ASKED_EVENT, OnMailAsked, "noticing the game ask about a mail")
    hooksecurefunc("SendMailFrame_EnableSendMailButton", Core.Guard(M, ANSWER_CONTEXT, OnMailAnswered))
  end
end

--- Listen for the mailbox
function M.EnablePanel()
  M:RegisterEvent("MAIL_SHOW", OnMailboxOpened, "opening the mailbox window")
  M:RegisterEvent("MAIL_CLOSED", OnMailboxClosed, "closing the mailbox window")

  -- The bags changed, or a linked account sent new settings
  Core.Bags.OnChanged(Core.Guard(M, "updating the mailbox window after your bags changed", RefreshUnlessPending))
  Core.AccountSync.OnSettingsArrived(RefreshUnlessPending)

  M:RegisterEvent("MAIL_SEND_SUCCESS", OnMailSent, "updating after a mail was sent")
  M:RegisterEvent("MAIL_FAILED", OnMailDone, "updating after a mail failed to send")

  if hooksecurefunc then
    hooksecurefunc("SendMail", Core.Guard(M, "noticing a mail go out", M.ForgetSent))
  end

  ListenForQuestion()
end
