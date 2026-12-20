-- RT Mail: mailbox side panel. One window with a tab per character that gets mail (M.ShownKinds): Items to Send on
-- top and Do Not Send (Ignored items) below, each in its own box that folds (they share the room half and half, or
-- where the line between them was dragged; a folded one gives its room to the other), the Send button at the
-- bottom. Do Not Send holds every other item you can mail: Grouped items ignored / Not on any line /
-- Ungrouped. Every row has a + or -: - holds an item back, + sends it with the open tab. Docked to the right of
-- whichever mail window is showing (Blizzard's or TSM's).

local _, ns = ...
local Core, M = ns.Core, ns.RTMail
local UI, Item, Tooltip, Theme = Core.UI, Core.Item, Core.Tooltip, Core.Theme

local SIZE = Theme.SIZE
local PANEL_WIDTH, ROW_HEIGHT = SIZE.windows.mailPanel.width, SIZE.row
local BOX_INSET = SIZE.pad -- a box's edge to what's in it (a docked panel's)
local BOX_GAP = 10 -- between the two boxes (the draggable strip lives there), and the lower one and the Send button
local BOX_WIDTH = PANEL_WIDTH - 2 * SIZE.pad
local LIST_WIDTH = BOX_WIDTH - 2 * BOX_INSET - SIZE.gutter -- (the scrollbar's gutter on the list's right)
local BOXES_TOP = 50 -- the boxes start this far under the window's top (below the tabs and the alt line)
local PANEL_DEFAULT_HEIGHT = SIZE.windows.mailPanel.height -- its height until the window it's docked on says its own
-- The mail window it docks on, under this name: the core watches for it while the mailbox is open
-- (UI.WatchDockWindow), since neither TSM nor the game says when TSM's or Blizzard's shows
local DOCK_NAME = "mail"
local DOCK_CONTEXT = "docking its window to the mailbox"
local panel, win, body -- the side panel (Core.UI.SidePanel)
local tabs, altText, sendButton, sendList, heldList
local sendBox, heldBox, sendHeader, heldHeader
local splitHandle -- the strip between the two boxes: drag it to give one more room
local folded = { send = false, held = false } -- which of the two boxes is folded (this session only)
local mailOpen = false
-- TSM swaps its own mail window in a frame or two after the mailbox opens; past this, it isn't coming
local TSM_STUCK_AFTER_SECONDS = 1.5
-- How long the stuck look has to last before we say so (a normal close hides the window a moment before the
-- game says the mailbox closed)
local TSM_STUCK_FOR_SECONDS = 1
local mailShownAt -- when the mailbox opened (Core.Now)
local stuckSince -- a mark made when the stuck look started (nil = not stuck right now): its timer says it only if
-- the look held the whole time, with no new mark
-- This visit's stuck inbox: nil = none seen, "said" = chat said so while it was up, "saidAgain" = and again once
-- it was closed
local stuckSaid
-- What chat says about it (never a popup: nothing of ours pops up on its own): while Blizzard's inbox is up, and
-- once it's closed, since from then on that mailbox opens nothing and the reload has to be obvious. The first
-- line names no window: in the game the stuck mailbox has also been seen to open none at all.
local STUCK_LINE = "TSM's mail window might be stuck. Type /reload if the mailbox doesn't open."
local STUCK_AGAIN_LINE = "TSM's mail is still stuck, so this mailbox won't open again until you type /reload."
-- The one tab shown while nobody gets mail on this realm + faction (M.NOBODY): no lists, a button to the page
local NOBODY_LINE = "Nobody gets mail on this realm yet."
local SET_WHO_BUTTON = "Set who gets mail"
local NOBODY_TIP = "Pick who gets which groups of items on RT Mail's page."
local EMPTY_TAB = { grouped = {}, additional = {}, all = {} } -- (a tab with no row: read only)
-- What each list last drew, as one string (ListSignature): a list is drawn again only when what it shows changed, so a
-- refresh that changes nothing never redraws it (one Send click, one redraw)
local drawn = {}

-- TSM's mail window got stuck (a TSM bug, robotools-addons#5, TSM 4.15.11): one Esc that closes the game's
-- Options and TSM's mail window together leaves TSM thinking the mail is still open. At the next mailbox it
-- shows nothing: Blizzard's inbox is left on screen with no TSM switch button, and once that's closed the
-- mailbox opens nothing at all, until a reload. Only that inbox counts as the sign (no mail window at all
-- also happens for a moment on normal closes and Esc, so it never does). Told apart from a player who picked
-- Blizzard's window on purpose by that switch button, which TSM shows then.
local function TSMMailStuckLook()
  if not (mailShownAt and Core.Now() - mailShownAt >= TSM_STUCK_AFTER_SECONDS and M.TSMLoaded()) then
    return false
  end
  return MailFrame:IsVisible() and not UI.FindTSMWindow(M.TSMMailOpen()) and not UI.TSMSwitchButton(MailFrame)
end
M.frames = {}

-- Before mailing a character that isn't yours (M.ShouldConfirmRecipient): Accept sends that one mail (its
-- click is the one click for that mail), Cancel sends nothing
local NOT_YOURS_POPUP = "ROBOTOOLS_RTMAIL_NOT_YOURS"
UI.Confirm(NOT_YOURS_POPUP, "The character you're attempting to send Mail to is not an alt on this " ..
  "account. Are you sure you want to send this?\n\nTo: %s", function(_, kind)
    if kind then M.SendBatch(kind) end
  end, { accept = SEND_LABEL or "Send", module = M, context = "sending a mail to a character that isn't yours",
    window = function() return win end, dim = false })

-- The scan gives one entry per stack; the lists show one line per item:
-- { item, link, count = every stack added up, stacks = how many stacks, why, group, kinds }, in bag order
local function GroupByItem(entries)
  local lines, lineByItem = {}, {}
  for _, entry in ipairs(entries) do
    local line = lineByItem[entry.item]
    if not line then
      line = { item = entry.item, link = entry.link, count = 0, stacks = 0, why = entry.why, group = entry.group,
        kinds = entry.kinds }
      lineByItem[entry.item] = line
      lines[#lines + 1] = line
    end
    line.count, line.stacks = line.count + entry.count, line.stacks + 1
  end
  return lines
end

-- "x27" (every stack added up): shown right-aligned on its own, so a long item name can't push it out of view
local function CountText(line)
  return "x" .. line.count
end

-- Do Not Send's sections, top to bottom, and the name each one shows. An entry no line takes has its `why` as its
-- section's key; "grouped" holds a line's items the player held back with - (those entries have no `why`).
local HELD_SECTIONS = { "grouped", "unpicked", "ungrouped" }
local SECTION_NAMES = { grouped = "Grouped items ignored", unpicked = "Not on any line", ungrouped = "Ungrouped" }

-- Why an item is in Do Not Send, for its tooltip (the section header already says it in short)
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

-- A row's section says where it is: section.list = "send" (Items to Send) or "held" (Do Not Send), and
-- section.key = which part of that list ("grouped" or "additional" in Items to Send; a HELD_SECTIONS key in Do Not
-- Send).

-- What the row's + / - does, for its tooltip
local function ActionTip(button)
  local row = button.row
  local line, section = row.data, row.section
  if not line or not section then return "" end
  if section.list == "send" then
    if section.key == "grouped" then return "Don't send: move to Grouped items ignored." end
    return "Don't send: move back to " .. (SECTION_NAMES[line.why] or "Do Not Send") .. "."
  end
  if section.key == "grouped" then
    return "Send again: back to Grouped Items under " .. table.concat(line.kinds or {}, " and ") .. "."
  end
  if M.OpenKind().nobody then return NOBODY_TIP end
  return ("Send with %s: move to Additional Items in this tab."):format(M.OpenKind().label)
end

-- + / - clicked: move every stack of the item, then show the last scan again (no rescan)
local function OnAction(button)
  local row = button.row
  local line, section = row.data, row.section
  if not line or not section then return end
  if section.list == "send" then
    M.SetMove(line.item, section.key == "grouped" and "ignored" or nil)
  elseif section.key == "grouped" then
    M.SetMove(line.item, nil) -- back to its own tab(s)
  elseif not M.OpenKind().nobody then -- (with nobody set there's no tab to send it with)
    M.SetMove(line.item, M.OpenKind().key)
  end
  Tooltip.Hide()
  M.RefreshFromLastScan()
end

-- A row's item tip (beside the row, like a bag slot's): the item's own lines; Do Not Send rows add why it's held back
local function RowItemLines(tooltip, row)
  local line, section = row.data, row.section
  if not (line and section) then return end
  tooltip:SetHyperlink(line.link)
  if section.list == "held" then
    tooltip:AddLine(" ")
    Tooltip.AddWrapped(tooltip, "Not mailed. " .. ReasonText(line), "accent")
  elseif section.key == "additional" then
    tooltip:AddLine(" ")
    Tooltip.AddWrapped(tooltip, "Moved in with + from " .. (SECTION_NAMES[line.why] or "Do Not Send") .. ".",
      "accent")
  end
end

-- Send button tooltip: what this click mails (toSend = every stack waiting in the tab), plus how many of
-- this kind's stacks are held back with -
local function AddSendPreview(tooltip, toSend, heldStacks)
  if #toSend == 0 then
    tooltip:AddLine("Nothing to send in this tab.", Theme.Color("textDim"))
  else
    local batch, stacksLeft = M.NextBatch(toSend)
    tooltip:AddLine(("This mail (%d of %d stacks):"):format(#toSend - stacksLeft, #toSend), Theme.Color("accent"))
    for _, line in ipairs(batch) do
      local stacksNote = line.stacks > 1 and (" %s(%d stacks)|r"):format(Theme.Code("textDim"), line.stacks) or ""
      tooltip:AddLine(("%s x%d%s"):format(line.link, line.count, stacksNote), Theme.Color("text"))
    end
    if stacksLeft > 0 then
      tooltip:AddLine(("+%d more stacks on the next click(s)"):format(stacksLeft), Theme.Color("textDim"))
    end
  end
  if heldStacks > 0 then
    tooltip:AddLine(("%d stacks held back in Grouped items ignored"):format(heldStacks), Theme.Color("textDim"))
  end
end

-- rowType "send": - button. "held": + button. Both one line (the reason is in the tooltip).
local function CreateRow(rowType, child)
  local row = UI.ListRow(child, LIST_WIDTH, ROW_HEIGHT, { action = true, actionTip = ActionTip, module = M })
  row.action.glyph:SetText(rowType == "held" and "+" or "-")
  UI.AddDevFields(row, function(self)
    local line, section = self.data, self.section
    if not line then return {} end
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

-- One section of a list (see the note above ActionTip), for UI.SectionList
local function Section(list, key, title, entries, rowType)
  return { list = list, key = key, title = title, items = GroupByItem(entries), rowType = rowType,
    rowHeight = ROW_HEIGHT, fill = FillRow }
end

-- Everything a list shows (its sections, their lines, the empty text), as one string to compare with what it drew
local function ListSignature(sections, emptyText)
  local parts = { emptyText }
  for _, section in ipairs(sections) do
    parts[#parts + 1] = section.key .. "=" .. section.title
    for _, line in ipairs(section.items) do
      parts[#parts + 1] = table.concat({ tostring(line.item), tostring(line.link), tostring(line.count),
        tostring(line.why), tostring(line.group), table.concat(line.kinds or {}, ",") }, "\31")
    end
  end
  return table.concat(parts, "\30")
end

-- Draws a list (sendList or heldList) only when what it shows changed since it last drew
local function DrawList(list, name, sections, emptyText)
  local signature = ListSignature(sections, emptyText)
  if drawn[name] == signature then return end
  drawn[name] = signature
  list:Set(sections, emptyText)
end

-- The room the two boxes share between the alt line and the Send button, and a folded box's height (its header)
local function BoxRoom()
  local bodyHeight = tonumber(body:GetHeight())
  if not bodyHeight or bodyHeight <= 0 then bodyHeight = PANEL_DEFAULT_HEIGHT end
  local sendRoom = SIZE.pad + SIZE.button + BOX_GAP -- the Send button's row, at the bottom
  return bodyHeight - BOXES_TOP - sendRoom - BOX_GAP, UI.FOLD_HEADER_HEIGHT + BOX_INSET
end

-- The least an open box keeps while the line between them is dragged: its header and a couple of rows
local function BoxLeast()
  return (select(2, BoxRoom())) + UI.SPLIT_MIN_ROWS * ROW_HEIGHT
end

-- The two boxes share the room between the alt line and the Send button: half and half, or where the player
-- dragged the line between them (M.Panel().split, the upper box's share). A folded box is just its header; the
-- other one gets the rest.
local function PlaceBoxes()
  if not (body and sendBox) then return end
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
  -- The handle sits in the gap between them, there while both are open
  splitHandle:ClearAllPoints()
  splitHandle:SetPoint("TOPLEFT", sendBox, "BOTTOMLEFT", 0, 0)
  splitHandle:SetWidth(BOX_WIDTH)
  splitHandle:SetHeight(BOX_GAP)
  splitHandle:SetShown(not folded.send and not folded.held)
end

-- One of the two boxes: its look, its header (the name and the fold arrow) and the list under it
local function CreateBox(title, key)
  local box = CreateFrame("Frame", nil, body, UI.BACKDROP_TEMPLATE)
  UI.SectionBox(box)
  local header = UI.FoldHeader(box, { title = title, folded = folded[key], module = M,
    context = "folding the " .. title .. " box", onToggle = function(isFolded)
      folded[key] = isFolded
      PlaceBoxes()
    end })
  header:SetPoint("TOPLEFT", box, "TOPLEFT", 0, -2)
  header:SetPoint("TOPRIGHT", box, "TOPRIGHT", 0, -2)
  local list = UI.SectionList(box, LIST_WIDTH, CreateRow)
  list.scroll:SetPoint("TOPLEFT", box, "TOPLEFT", BOX_INSET, -UI.FOLD_HEADER_HEIGHT - 2)
  list.scroll:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -BOX_INSET - SIZE.gutter, BOX_INSET)
  return box, header, list
end

-- The mailbox tabs: one per row that has someone set (M.ShownKinds), named for the character and its first pick
-- ("Bankalt: Potions"), or one "Nobody set" tab. Its tooltip lists everything the row gets.
local function TabList()
  local list = {}
  for _, kind in ipairs(M.ShownKinds()) do
    list[#list + 1] = { key = kind.key, label = M.TabLabel(kind),
      tip = function()
        if kind.nobody then return NOBODY_TIP end
        local row = M.RowOf(kind)
        local picks = {}
        for _, pick in ipairs(row and row.picks or {}) do picks[#picks + 1] = Core.MailTargets.PickLabel(pick) end
        return ("Items for %s.%s"):format(M.GetAlt(kind) or "nobody yet",
          #picks > 0 and ("\nGets: " .. table.concat(picks, ", ") .. ".") or "")
      end }
  end
  return list
end

-- Shows the last bag scan again, without rescanning (after + / -, a tab switch, collapsing)
function M.RefreshFromLastScan()
  if not mailOpen or not panel then return end
  local view = M.View()
  local kind = M.OpenKind()
  local tab = view.send[kind.key] or EMPTY_TAB
  local alt = M.GetAlt(kind)
  -- (one tab per row of someone who gets mail, named for the character and its first pick: M.ShownKinds)
  tabs:SetTabs(TabList())
  tabs:Select(kind.key)
  if not alt then
    altText:SetText(Theme.Code("textDim") .. NOBODY_LINE .. "|r")
  else
    altText:SetText(Theme.Code("textDim") .. "To|r " .. alt)
  end
  if alt then
    sendButton:SetText(("Send %s (%d)"):format(kind.label, #tab.all))
    sendButton:SetEnabled(not M.pending)
  else -- nobody gets mail on this realm + faction yet: the button takes you to the page
    sendButton:SetText(SET_WHO_BUTTON)
    sendButton:SetEnabled(true)
  end
  DrawList(sendList, "send", {
    Section("send", "grouped", "Grouped Items", tab.grouped, "send"),
    Section("send", "additional", "Additional Items", tab.additional, "send"),
  }, "Nothing to send in this tab.")
  -- What this tab's Do Not Send lists of some held-back entries: all of them, or on a disenchant-only tab only
  -- the Bind on Equip gear (what a disenchanter disenchants)
  local function ShownHeld(entries)
    if not kind.heldBoEOnly then return entries end
    local boeOnly = {}
    for _, entry in ipairs(entries) do
      if entry.boe then boeOnly[#boeOnly + 1] = entry end
    end
    return boeOnly
  end
  local held = {}
  for _, key in ipairs(HELD_SECTIONS) do
    held[#held + 1] = Section("held", key, SECTION_NAMES[key], ShownHeld(view.ignored[key]), "held")
  end
  DrawList(heldList, "held", held,
    kind.heldBoEOnly and "No BoE items are being held back." or "Nothing is being held back.")
  panel:Layout()
end

-- Rescans the bags and shows them (bags, settings or a send changed what's flagged)
function M.Refresh()
  M.Invalidate()
  M.RefreshFromLastScan()
end

-- A Send click put a mail on its way (M.pending): only the button changes until it's done; the lists stay as they are
-- until MAIL_SEND_SUCCESS or MAIL_FAILED draws them once
function M.ShowSending()
  if sendButton then sendButton:SetEnabled(false) end
end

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
  tabs:SetPoint("TOPLEFT", body, "TOPLEFT", SIZE.pad, -6)
  tabs:SetPoint("RIGHT", body, "RIGHT", -SIZE.pad, 0) -- lines up with the Send button

  altText = Theme.Text(body:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
  altText:SetPoint("TOPLEFT", tabs, "BOTTOMLEFT", 2, -6)
  altText:SetPoint("RIGHT", body, "RIGHT", -SIZE.pad, 0)
  altText:SetJustifyH("LEFT")
  altText:SetWordWrap(false)
  UI.AddTip(altText, { kind = "reveal", module = M, context = "showing who the mail goes to in full" })

  sendButton = UI.Button(body, PANEL_WIDTH - 2 * SIZE.pad)
  sendButton:SetPoint("BOTTOMLEFT", body, "BOTTOMLEFT", SIZE.pad, SIZE.pad) -- (at the bottom, under both boxes)
  sendButton:SetScript("OnClick", Core.Guard(M, "sending a mail", function()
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
  end))
  UI.AddTip(sendButton, { kind = "preview", module = M, context = "previewing the next mail", lines = function(tooltip)
    local kind = M.OpenKind()
    if not M.GetAlt(kind) then
      tooltip:AddLine(NOBODY_TIP, Theme.Color("accent"))
      return
    end
    local view = M.View()
    tooltip:AddLine("Send to " .. M.GetAlt(kind), Theme.Color("accent"))
    AddSendPreview(tooltip, (view.send[kind.key] or EMPTY_TAB).all, M.HeldCount(view, kind))
  end })

  -- The two boxes, each folding on its header, sharing the room above the Send button
  sendBox, sendHeader, sendList = CreateBox("Items to Send", "send")
  heldBox, heldHeader, heldList = CreateBox("Do Not Send (Ignored items)", "held")
  splitHandle = UI.SplitHandle(body, { module = M, context = "resizing the Items to Send and Do Not Send boxes",
    share = function() return M.Panel().split end,
    space = function() return (BoxRoom()) end,
    minTop = BoxLeast, minBottom = BoxLeast,
    save = function(share) M.Panel().split = share end,
    apply = PlaceBoxes })
  PlaceBoxes()
  body:HookScript("OnSizeChanged", Core.Guard(M, "laying out its window", PlaceBoxes))

  -- (the window's parts, for anything outside this file that needs to look at them)
  M.frames = { win = win, body = body, tabs = tabs, alt = altText, send = sendButton, sendList = sendList,
    sendBox = sendBox, sendHeader = sendHeader, heldBox = heldBox, heldHeader = heldHeader, heldList = heldList,
    split = splitHandle, toggle = panel.toggle }
end

-- The mail window the player can see: TSM's while it's up, else Blizzard's while it's really on screen.
-- Blizzard's can be left flagged shown out of sight (a mailbox broken by one Esc that closed the Suite's
-- settings and the mail together, robotools-addons#5): docked to that, the panel vanished at every mailbox
-- until /reload. TSM's goes first, so that can't happen.
local function VisibleMailWindow()
  local tsmWindow = UI.FindTSMWindow(M.TSMMailOpen())
  if tsmWindow then return tsmWindow end
  if MailFrame:IsVisible() then return MailFrame end
end

-- Whether TSM's mail got stuck, looked at whenever the mail window changes (the core's dock watcher) and once the
-- mailbox has been open TSM_STUCK_AFTER_SECONDS. The stuck look has to hold TSM_STUCK_FOR_SECONDS (a timer looks
-- again) before chat says so; once said, the inbox closing says it once more.
local STUCK_CONTEXT = "noticing TSM's mail window got stuck"
local function SayIfStillStuck(mark)
  if stuckSince == mark and not stuckSaid and TSMMailStuckLook() then
    stuckSaid = "said"
    M:Print(STUCK_LINE)
  end
end
local function CheckStuck()
  if not mailOpen then return end
  if TSMMailStuckLook() then
    if stuckSince then return end
    local mark = {}
    stuckSince = mark
    C_Timer.After(TSM_STUCK_FOR_SECONDS, Core.Guard(M, STUCK_CONTEXT, function() SayIfStillStuck(mark) end))
    return
  end
  stuckSince = nil
  -- That stuck inbox was closed: from now on this mailbox opens nothing, so say it once more
  if stuckSaid == "said" and not MailFrame:IsVisible() then
    stuckSaid = "saidAgain"
    M:Print(STUCK_AGAIN_LINE)
  end
end

-- Dock the panel to the mail window you can see, top to bottom, so its height follows the window (the lists
-- scroll); the core tells it each time that window changes, since you can switch UIs
local function OnMailWindow(target)
  panel:Dock(target)
  CheckStuck()
end

local function CreatePanel()
  CreateWindow()
  UI.OnDockWindow(DOCK_NAME, Core.Guard(M, DOCK_CONTEXT, OnMailWindow))
end

-- ============================================================================
-- Mailbox events (registered by M:OnEnable, so a turned-off module listens to nothing)
-- ============================================================================

local function MailDone()
  M.pending = false
  M.Refresh()
end

function M.EnablePanel()
  M:RegisterEvent("MAIL_SHOW", function()
    if not panel then CreatePanel() end
    mailOpen = true -- + / - moves stay until /reload (session only, see M.SetMove)
    mailShownAt, stuckSince, stuckSaid = Core.Now(), nil, nil
    -- (TSM's window appears a frame later: the core's watcher catches it)
    UI.WatchDockWindow(DOCK_NAME, VisibleMailWindow, M, DOCK_CONTEXT)
    C_Timer.After(TSM_STUCK_AFTER_SECONDS, Core.Guard(M, STUCK_CONTEXT, CheckStuck))
    M.FreshPrices() -- (what the list shows comes from new prices, and every window agrees with it)
    M.Refresh()
  end, "opening the mailbox window")

  M:RegisterEvent("MAIL_CLOSED", function()
    mailOpen, M.pending, mailShownAt, stuckSince, stuckSaid = false, false, nil, nil, nil
    M.Invalidate()
    drawn = {} -- (the next mailbox draws both lists, whatever they showed)
    UI.StopWatchingDockWindow(DOCK_NAME) -- (the panel hears nil and hides)
  end, "closing the mailbox window")

  -- The bags changed (the core's one Bags.OnChanged, so the bags and this list read one walk). Only while the
  -- mailbox is open; while a mail is on its way its items leave the bags: rescan later, draw once when it's done.
  Core.Bags.OnChanged(Core.Guard(M, "updating the mailbox window after your bags changed", function()
    if not mailOpen then return end
    if M.pending then M.Invalidate() else M.Refresh() end
  end))

  M:RegisterEvent("MAIL_SEND_SUCCESS", MailDone, "updating after a mail was sent")
  M:RegisterEvent("MAIL_FAILED", MailDone, "updating after a mail failed to send")
end
