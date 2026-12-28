--[[
  RT Mail: the panel beside the mailbox, docked to the right of whichever mail window shows, the game's or TSM's.
  It has a tab per character that gets mail (M.ShownKinds), and two boxes over the Send button. Grouped Items is what
  the tab mails. Ungrouped Items is every item that could be mailed but no tab mails: held back with -, not on any line,
  or in no group.
  - on a row holds the item back. + sends it with the open tab, or puts one that - held back in its own tab again.
  Each box folds and gives its room to the other. While both are open they share it half and half, or where the player
  dragged the line between them.
]]

local _, ns = ...
local Core, M = ns.Core, ns.RTMail
local UI, Item, Tooltip, Theme = Core.UI, Core.Item, Core.Tooltip, Core.Theme

local SIZE = Theme.SIZE
local PANEL_WIDTH, ROW_HEIGHT = SIZE.windows.mailPanel.width, SIZE.row
local BOX_INSET = SIZE.pad -- a box's edge to what's in it, the same as a docked panel's
local BOX_GAP = 10 -- between the two boxes, where the strip to drag is, and between the lower one and the Send button
local BOX_WIDTH = PANEL_WIDTH - 2 * SIZE.pad
local LIST_WIDTH = BOX_WIDTH - 2 * BOX_INSET - SIZE.gutter -- leaves the scrollbar's gutter on the right
local BOXES_TOP = 34 -- the window's top to the first box, with the tabs between
local PANEL_DEFAULT_HEIGHT = SIZE.windows.mailPanel.height -- its height until the window it's docked on says its own

--[[
  The name the core watches the mail window under, for the panel to dock on. The core looks for that window the whole
  time the mailbox is open (UI.WatchDockWindow), since neither the game nor TSM says when one of them shows.
]]
local DOCK_NAME = "mail"
local DOCK_CONTEXT = "docking its window to the mailbox"

local panel, win, body -- the side panel (UI.SidePanel), its window, and the body everything sits in
local tabs, sendButton, sendList, heldList
local sendBox, heldBox, sendHeader, heldHeader
local splitHandle -- the strip between the two boxes, dragged to give one more room
local folded = { send = false, held = false } -- which boxes are folded, until a reload
local mailOpen = false

-- TSM's own mail window takes over a frame or two after the mailbox opens. Past this, it isn't coming
local TSM_STUCK_AFTER_SECONDS = 1.5

--[[
  How long it has to look stuck before chat says so, since a normal close hides the window a moment before the game says
  the mailbox closed.
]]
local TSM_STUCK_FOR_SECONDS = 1

local mailShownAt -- when the mailbox opened (Core.Now)
local stuckSince -- a new table each time it starts to look stuck, nil while it doesn't. The timer checks it's the same
local stuckSaid -- what chat said this visit: nil, "said", or "saidAgain" once the stuck inbox was closed

--[[
  Chat says it, never a popup: once while the game's inbox is up, and again once it's closed, when only a reload helps.
  The first one says "if the mailbox doesn't open", since a stuck one has also been seen to open no window at all.
]]
local STUCK_LINE = "TSM's mail window might be stuck. Type /reload if the mailbox doesn't open."
local STUCK_AGAIN_LINE = "TSM's mail is still stuck, so this mailbox won't open again until you type /reload."

--[[
  The one tab while nobody gets mail on this realm and faction (M.NOBODY): the upper box says so, and the button opens
  the page.
]]
local NOBODY_LINE = "Nobody gets mail on this realm yet."
local SET_WHO_BUTTON = "Set who gets mail"
local NOBODY_TIP = "Pick who gets which groups of items on RT Mail's page."
local EMPTY_TAB = { grouped = {}, additional = {}, all = {} } -- for a tab with no row. Never change it

-- What each list last drew, as one string (ListSignature), so a refresh that changes nothing doesn't redraw it
local drawn = {}

--[[
  Check whether TSM's mail window looks stuck, a bug of TSM's (seen in 4.15.11). One Esc that closes the game's Options
  and TSM's mail window together leaves TSM thinking the mail is still open. At the next mailbox it shows nothing, and
  the game's inbox stays on screen without TSM's switch button. Once that's closed, the mailbox opens nothing at all
  until a reload.
  Only that inbox counts. No mail window at all also happens for a moment on a normal close.
  TSM shows its switch button when the player picked the game's window on purpose, so with the button it isn't stuck.
]]
local function TSMMailStuckLook()
  if not (mailShownAt and Core.Now() - mailShownAt >= TSM_STUCK_AFTER_SECONDS and M.TSMLoaded()) then
    return false
  end
  return MailFrame:IsVisible() and not UI.FindTSMWindow(M.TSMMailOpen()) and not UI.TSMSwitchButton(MailFrame)
end

M.frames = {}

-- Asks before mailing a character that isn't yours (M.ShouldConfirmRecipient). Accept is that mail's one click
local NOT_YOURS_POPUP = "ROBOTOOLS_RTMAIL_NOT_YOURS"
UI.Confirm(
  NOT_YOURS_POPUP,
  "The character you're attempting to send Mail to is not an alt on this "
    .. "account. Are you sure you want to send this?\n\nTo: %s",
  function(_, kind)
    if kind then
      M.SendBatch(kind)
    end
  end,
  {
    accept = SEND_LABEL or "Send",
    module = M,
    context = "sending a mail to a character that isn't yours",
    window = function() return win end,
    dim = false,
  }
)

--[[
  Make one line per item from the scan's one entry per stack, in bag order:
  { { item, link, count, stacks, why, group, kinds }, ... }. count is every stack added up, stacks how many there are.
]]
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
        why = entry.why,
        group = entry.group,
        kinds = entry.kinds,
      }
      lineByItem[entry.item] = line
      lines[#lines + 1] = line
    end

    line.count, line.stacks = line.count + entry.count, line.stacks + 1
  end

  return lines
end

--- Write a line's count ("x27"). It has a text of its own on the right, so a long name can't push it out of view
local function CountText(line)
  return "x" .. line.count
end

--[[
  Ungrouped Items' sections, top to bottom, and their titles. A section's key is its entries' why, except "grouped",
  what the player held back with -, which has no why.
]]
local HELD_SECTIONS = { "grouped", "unpicked", "ungrouped" }
local SECTION_NAMES = { grouped = "Grouped items ignored", unpicked = "Not on any line", ungrouped = "Ungrouped" }

--- Say why an item is in Ungrouped Items, for its tooltip
local function ReasonText(line)
  local reason
  if line.why == "unpicked" then
    reason = ("No line picks its group (%s)."):format(line.group or "?")
  elseif line.why == "ungrouped" then
    reason = "It's in no TSM group, so no line picks it."
  else
    reason = "You held it back with -."
  end

  if line.kinds and #line.kinds > 0 then
    reason = reason .. " Its line mails it to " .. table.concat(line.kinds, ", ") .. "."
  end

  return reason
end

--[[
  Say what a row's + or - does, for its tooltip.
  A row's section says where it is. section.list is "send" (Grouped Items) or "held" (Ungrouped Items). section.key is
  the part of it: "grouped" or "additional" in the first, one of HELD_SECTIONS in the second.
]]
local function ActionTip(button)
  local row = button.row
  local line, section = row.data, row.section
  if not line or not section then
    return ""
  end

  if section.list == "send" then
    if section.key == "grouped" then
      return "Don't send: move to Grouped items ignored."
    end

    return "Don't send: move back to " .. (SECTION_NAMES[line.why] or "Ungrouped Items") .. "."
  end

  if section.key == "grouped" then
    return "Send again: back to Grouped Items under " .. table.concat(line.kinds or {}, " and ") .. "."
  end

  if M.OpenKind().nobody then
    return NOBODY_TIP
  end

  return ("Send with %s: move to Additional Items in this tab."):format(M.OpenKind().label)
end

--- Move every stack of the item as its + or - is clicked, then show the last scan again, with no rescan
local function OnAction(button)
  local row = button.row
  local line, section = row.data, row.section
  if not line or not section then
    return
  end

  if section.list == "send" then
    M.SetMove(line.item, section.key == "grouped" and "ignored" or nil)
  elseif section.key == "grouped" then
    M.SetMove(line.item, nil) -- back to its own tab
  elseif not M.OpenKind().nobody then
    -- Into the open tab. With nobody set there's none to send it with
    M.SetMove(line.item, M.OpenKind().key)
  end

  Tooltip.Hide()
  M.RefreshFromLastScan()
end

--- Fill a row's item tooltip: the item's own lines, then why it isn't mailed or where + moved it in from
local function RowItemLines(tooltip, row)
  local line, section = row.data, row.section
  if not (line and section) then
    return
  end

  tooltip:SetHyperlink(line.link)
  if section.list == "held" then
    tooltip:AddLine(" ")
    Tooltip.AddWrapped(tooltip, "Not mailed. " .. ReasonText(line), "accent")
  elseif section.key == "additional" then
    tooltip:AddLine(" ")
    Tooltip.AddWrapped(
      tooltip,
      "Moved in with + from " .. (SECTION_NAMES[line.why] or "Ungrouped Items") .. ".",
      "accent"
    )
  end
end

--- Make a row for a list: "send" rows have a - button, "held" rows a +
local function CreateRow(rowType, child)
  local row = UI.ListRow(child, LIST_WIDTH, ROW_HEIGHT, { action = true, actionTip = ActionTip, module = M })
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
      { "Mail to", table.concat(line.kinds or {}, " and ") },
      { "Held back because", line.why and tostring(line.why) or "not held" },
    }
  end)

  row.action:SetScript("OnClick", Core.Guard(M, "moving an item with + or -", OnAction))

  UI.AddTip(row, { kind = "item", lines = RowItemLines, module = M, context = "showing an item's tooltip" })

  return row
end

local function FillRow(row, line)
  row.icon:SetTexture(Item.Icon(line.link))
  row.text:SetText(line.link)
  row.count:SetText(CountText(line))
end

--- Make one section of a list, for UI.SectionList (ActionTip says what list and key are)
local function Section(list, key, title, entries, rowType)
  return {
    list = list,
    key = key,
    title = title,
    items = GroupByItem(entries),
    rowType = rowType,
    rowHeight = ROW_HEIGHT,
    fill = FillRow,
  }
end

--- Write everything a list shows as one string, to compare with what it drew last
local function ListSignature(sections, emptyText)
  local parts = { emptyText }
  for _, section in ipairs(sections) do
    parts[#parts + 1] = section.key .. "=" .. section.title
    for _, line in ipairs(section.items) do
      parts[#parts + 1] = table.concat({
        tostring(line.item),
        tostring(line.link),
        tostring(line.count),
        tostring(line.why),
        tostring(line.group),
        table.concat(line.kinds or {}, ","),
      }, "\31")
    end
  end

  return table.concat(parts, "\30")
end

--- Draw a list only when what it shows changed since it last drew
local function DrawList(list, name, sections, emptyText)
  local signature = ListSignature(sections, emptyText)
  if drawn[name] == signature then
    return
  end

  drawn[name] = signature
  list:Set(sections, emptyText)
end

--- Get the room the two boxes share, between the tabs and the Send button, and a folded box's height
local function BoxRoom()
  local bodyHeight = tonumber(body:GetHeight())
  if not bodyHeight or bodyHeight <= 0 then
    bodyHeight = PANEL_DEFAULT_HEIGHT
  end

  local sendRoom = SIZE.pad + SIZE.button + BOX_GAP -- the Send button's row, at the bottom
  return bodyHeight - BOXES_TOP - sendRoom - BOX_GAP, UI.FOLD_HEADER_HEIGHT + BOX_INSET
end

--- Get the least height a box keeps while the line between them is dragged: its header and a couple of rows
local function BoxLeast()
  return (select(2, BoxRoom())) + UI.SPLIT_MIN_ROWS * ROW_HEIGHT
end

--[[
  Lay out the two boxes. Both open, they share the room half and half, or by M.Panel().split, the upper one's share.
  A folded box is only its header, and the other gets the rest.
]]
local function PlaceBoxes()
  if not (body and sendBox) then
    return
  end

  local space, foldedHeight = BoxRoom()
  local sendHeight, heldHeight
  if folded.send and folded.held then
    sendHeight, heldHeight = foldedHeight, foldedHeight
  elseif folded.send then
    sendHeight, heldHeight = foldedHeight, space - foldedHeight
  elseif folded.held then
    sendHeight, heldHeight = space - foldedHeight, foldedHeight
  else
    sendHeight = UI.SplitTop(M.Panel().split, space, BoxLeast(), BoxLeast())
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

  sendList.scroll:SetShown(not folded.send)
  heldList.scroll:SetShown(not folded.held)

  -- The strip to drag sits in the gap between them, only while both are open
  splitHandle:ClearAllPoints()
  splitHandle:SetPoint("TOPLEFT", sendBox, "BOTTOMLEFT", 0, 0)
  splitHandle:SetWidth(BOX_WIDTH)
  splitHandle:SetHeight(BOX_GAP)
  splitHandle:SetShown(not folded.send and not folded.held)
end

--- Make one of the two boxes: its header, which folds it, and its list
local function CreateBox(title, key)
  local box = CreateFrame("Frame", nil, body, UI.BACKDROP_TEMPLATE)
  UI.SectionBox(box)

  local header = UI.FoldHeader(box, {
    title = title,
    folded = folded[key],
    module = M,
    context = "folding the " .. title .. " box",
    onToggle = function(isFolded)
      folded[key] = isFolded
      PlaceBoxes()
    end,
  })
  header:SetPoint("TOPLEFT", box, "TOPLEFT", 0, -2)
  header:SetPoint("TOPRIGHT", box, "TOPRIGHT", 0, -2)

  local list = UI.SectionList(box, LIST_WIDTH, CreateRow)
  list.scroll:SetPoint("TOPLEFT", box, "TOPLEFT", BOX_INSET, -UI.FOLD_HEADER_HEIGHT - 2)
  list.scroll:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -BOX_INSET - SIZE.gutter, BOX_INSET)
  return box, header, list
end

--[[
  List the mailbox tabs: one per character that gets mail (M.ShownKinds), or one that says nobody is set.
  A tab's hover is the character in gold, then the groups that go to them, one a line.
]]
local function TabList()
  local list = {}
  for _, kind in ipairs(M.ShownKinds()) do
    list[#list + 1] = {
      key = kind.key,
      label = M.TabLabel(kind),
      tipIsData = not kind.nobody,
      tip = function()
        if kind.nobody then
          return NOBODY_TIP
        end

        local row = M.RowOf(kind)
        local picks = {}

        for _, pick in ipairs(row and row.picks or {}) do
          picks[#picks + 1] = Core.MailTargets.PickLabel(pick)
        end

        return Theme.Code("accent")
          .. (M.GetAlt(kind) or kind.label)
          .. "|r"
          .. (#picks > 0 and ("\n" .. table.concat(picks, "\n")) or "")
      end,
    }
  end

  return list
end

--- Show the last bag scan again (+ and -, switching tabs). It only scans when none is kept
function M.RefreshFromLastScan()
  if not mailOpen or not panel then
    return
  end

  local view = M.View()
  local kind = M.OpenKind()
  local tab = view.send[kind.key] or EMPTY_TAB
  local alt = M.GetAlt(kind)

  tabs:SetTabs(TabList())
  tabs:Select(kind.key)

  if alt then
    sendButton:SetText(("Send %s (%d)"):format(kind.label, #tab.all))
    sendButton:SetEnabled(not M.pending)
  else
    -- Nobody gets mail here yet, so the button opens the page
    sendButton:SetText(SET_WHO_BUTTON)
    sendButton:SetEnabled(true)
  end

  DrawList(sendList, "send", {
    Section("send", "grouped", "Grouped Items", tab.grouped, "send"),
    Section("send", "additional", "Additional Items", tab.additional, "send"),
  }, alt and "Nothing to send in this tab." or NOBODY_LINE)

  --- List the held back entries this tab shows: all of them, or only Bind on Equip gear on a disenchant-only tab
  local function ShownHeld(entries)
    if not kind.heldBoEOnly then
      return entries
    end

    local boeOnly = {}
    for _, entry in ipairs(entries) do
      if entry.boe then
        boeOnly[#boeOnly + 1] = entry
      end
    end

    return boeOnly
  end

  local held = {}
  for _, key in ipairs(HELD_SECTIONS) do
    held[#held + 1] = Section("held", key, SECTION_NAMES[key], ShownHeld(view.ignored[key]), "held")
  end

  DrawList(
    heldList,
    "held",
    held,
    kind.heldBoEOnly and "No BoE items are being held back." or "Nothing is being held back."
  )
  panel:Layout()
end

--- Scan the bags again and show them
function M.Refresh()
  M.Invalidate()
  M.RefreshFromLastScan()
end

--- Turn the Send button off while a mail is on its way. The lists wait until it's sent or fails, and draw once
function M.ShowSending()
  if sendButton then
    sendButton:SetEnabled(false)
  end
end

--- Make the panel and everything in it
local function CreateWindow()
  panel = UI.SidePanel({
    name = "RT Mail",
    frameName = "RoboTools_RTMailPanel",
    module = M,
    width = PANEL_WIDTH,
    collapsed = function() return M.Panel().collapsed end,
    setCollapsed = function(collapsed) M.Panel().collapsed = collapsed end,
    openOptions = function() M.OpenOptions() end,
  })
  win, body = panel.win, panel.body

  tabs = UI.TabBar(body, TabList(), function(key)
    M.Panel().tab = key
    M.RefreshFromLastScan()
  end, M)

  -- As wide as the Send button
  tabs:SetPoint("TOPLEFT", body, "TOPLEFT", SIZE.pad, -6)
  tabs:SetPoint("RIGHT", body, "RIGHT", -SIZE.pad, 0)

  sendButton = UI.Button(body, PANEL_WIDTH - 2 * SIZE.pad)
  sendButton:SetPoint("BOTTOMLEFT", body, "BOTTOMLEFT", SIZE.pad, SIZE.pad)
  sendButton:SetScript(
    "OnClick",
    Core.Guard(M, "sending a mail", function()
      local kind = M.OpenKind()
      if not M.GetAlt(kind) then
        M.OpenOptions()
        return
      end

      if M.ShouldConfirmRecipient(kind) then
        UI.ShowConfirm(NOT_YOURS_POPUP, M.GetAlt(kind), nil, kind)
        return
      end

      M.SendBatch(kind)
    end)
  )

  -- The two boxes, and the strip between them
  sendBox, sendHeader, sendList = CreateBox("Grouped Items", "send")
  heldBox, heldHeader, heldList = CreateBox("Ungrouped Items", "held")
  splitHandle = UI.SplitHandle(body, {
    module = M,
    context = "resizing the Grouped Items and Ungrouped Items boxes",
    share = function() return M.Panel().split end,
    space = function() return (BoxRoom()) end,
    minTop = BoxLeast,
    minBottom = BoxLeast,
    save = function(share) M.Panel().split = share end,
    apply = PlaceBoxes,
  })
  PlaceBoxes()
  body:HookScript("OnSizeChanged", Core.Guard(M, "laying out its window", PlaceBoxes))

  -- The panel's parts, for anything outside this file that looks at them
  M.frames = {
    win = win,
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

--[[
  Find the mail window the player sees: TSM's while it's up, else the game's while it's really on screen.
  TSM's goes first and the game's has to be visible, since a mailbox broken by that Esc (TSMMailStuckLook) can leave the
  game's flagged as shown when it isn't. Docked to that, the panel would be gone at every mailbox until a reload.
]]
local function VisibleMailWindow()
  local tsmWindow = UI.FindTSMWindow(M.TSMMailOpen())
  if tsmWindow then
    return tsmWindow
  end

  if MailFrame:IsVisible() then
    return MailFrame
  end
end

local STUCK_CONTEXT = "noticing TSM's mail window got stuck"

--- Say in chat that TSM's mail is stuck, if it still looks that way since mark
local function SayIfStillStuck(mark)
  if stuckSince == mark and not stuckSaid and TSMMailStuckLook() then
    stuckSaid = "said"
    M:Print(STUCK_LINE)
  end
end

--[[
  Check for a stuck TSM mail, whenever the mail window changes and once the mailbox has been open a moment.
  It has to look stuck for TSM_STUCK_FOR_SECONDS before chat says so. Closing that inbox says it once more.
]]
local function CheckStuck()
  if not mailOpen then
    return
  end

  if TSMMailStuckLook() then
    if stuckSince then
      return
    end

    local mark = {}
    stuckSince = mark
    C_Timer.After(
      TSM_STUCK_FOR_SECONDS,
      Core.Guard(M, STUCK_CONTEXT, function() SayIfStillStuck(mark) end)
    )
    return
  end

  stuckSince = nil

  -- That inbox was closed, and from now on this mailbox opens nothing
  if stuckSaid == "said" and not MailFrame:IsVisible() then
    stuckSaid = "saidAgain"
    M:Print(STUCK_AGAIN_LINE)
  end
end

--- Dock the panel to the mail window, as tall as it is. The core calls this each time that window changes
local function OnMailWindow(target)
  panel:Dock(target)
  CheckStuck()
end

local function CreatePanel()
  CreateWindow()
  UI.OnDockWindow(DOCK_NAME, Core.Guard(M, DOCK_CONTEXT, OnMailWindow))
end

--- Mailbox events (registered by M:OnEnable, so a turned-off module listens to nothing)

--- Show the bags again once a mail was sent or failed
local function MailDone()
  M.pending = false
  M.Refresh()
end

--- Listen for the mailbox (M:OnEnable calls this, so a module that's off listens to nothing)
function M.EnablePanel()
  M:RegisterEvent("MAIL_SHOW", function()
    if not panel then
      CreatePanel()
    end

    mailOpen = true
    mailShownAt, stuckSince, stuckSaid = Core.Now(), nil, nil

    -- TSM's window shows a frame later, and the core's watch catches it
    UI.WatchDockWindow(DOCK_NAME, VisibleMailWindow, M, DOCK_CONTEXT)
    C_Timer.After(TSM_STUCK_AFTER_SECONDS, Core.Guard(M, STUCK_CONTEXT, CheckStuck))

    -- What the list shows goes by fresh prices
    M.FreshPrices()
    M.Refresh()
  end, "opening the mailbox window")

  M:RegisterEvent("MAIL_CLOSED", function()
    mailOpen, M.pending, mailShownAt, stuckSince, stuckSaid = false, false, nil, nil, nil
    M.Invalidate()
    drawn = {} -- the next mailbox draws both lists, whatever they showed
    UI.StopWatchingDockWindow(DOCK_NAME) -- this hides the panel too
  end, "closing the mailbox window")

  --[[
    Show a change, only while the mailbox is open. While a mail is on its way its items are leaving the bags, so that
    waits and draws once, when it's done.
  ]]
  local function RefreshOrWait()
    if not mailOpen then
      return
    end

    if M.pending then
      M.Invalidate()
    else
      M.Refresh()
    end
  end

  -- The bags changed, or a linked account sent new settings
  Core.Bags.OnChanged(Core.Guard(M, "updating the mailbox window after your bags changed", RefreshOrWait))
  Core.AccountSync.OnArrived(RefreshOrWait)

  M:RegisterEvent("MAIL_SEND_SUCCESS", MailDone, "updating after a mail was sent")
  M:RegisterEvent("MAIL_FAILED", MailDone, "updating after a mail failed to send")
end
