-- Group Mail Fix: mailbox side panel. One window with a tab per Send button (Mail to AH alt /
-- Mail to DE alt): Items to Send on top (60%), Do Not Send (Ignored items) below (40%), with
-- Grouped items ignored / Ungrouped / Do Not Mail / Vendor sections.
-- Every row has a + or -: - holds an item back, + sends it. Docked to the right of whichever
-- mail window is showing (Blizzard's or TSM's).

local _, ns = ...
local Core, M = ns.Core, ns.MailFix
local UI, Item, Tooltip, Theme = Core.UI, Core.Item, Core.Tooltip, Core.Theme
local KINDS = M.KINDS

local SIZE = Theme.SIZE
local WIN_W, ROW_H = SIZE.panel, SIZE.row
local LIST_W = UI.ListWidth(WIN_W)
local BOTTOM_SHARE = 0.40 -- Do Not Send gets this much of the list space; Items to Send the other 60%
local TOP_CHROME = 112 -- above the lists: tabs, alt line, Send button and the Items to Send header
local watcher -- shown while the mailbox is open; checks which mail window to dock to
local panel, win, body -- the side panel (Core.UI.SidePanel)
local tabs, altText, send, sendList, heldHeader, heldList
local mailOpen = false
M.frames = {}

-- Before mailing a character that isn't yours (M.ShouldConfirmRecipient): Accept sends that one mail (its
-- click is the one click for that mail), Cancel sends nothing
UI.Confirm("ROBOTOOLS_GMF_NOT_YOURS", "The character you're attempting to send Mail to is not an alt on this " ..
  "account. Are you sure you want to send this?\n\nTo: %s", function(_, kind)
    if kind then M.SendBatch(kind) end
  end, { accept = SEND_LABEL or "Send", module = M, context = "sending a mail to a character that isn't yours" })

-- One line per item (stacks added up), in bag order
local function GroupByItem(list)
  local order, byItem = {}, {}
  for _, e in ipairs(list) do
    local g = byItem[e.item]
    if not g then
      g = { item = e.item, link = e.link, count = 0, why = e.why, group = e.group, kinds = e.kinds }
      byItem[e.item] = g
      order[#order + 1] = g
    end
    g.count = g.count + e.count
  end
  return order
end

-- "x27" (every stack added up): shown right-aligned on its own, so a long item name can't push it out of view
local function CountText(g)
  return "x" .. g.count
end

local SECTION_NAMES = { ungrouped = "Ungrouped", dnm = "Do Not Mail", vendor = "Vendor" }

-- Why an item is in Do Not Send, for its tooltip (the section header already says it in short)
local function ReasonText(g)
  local why
  if g.why == "vendor" then
    why = ("Your vendor flag (%s) says to vendor it now."):format(M.GetFlag(M.VENDOR))
  elseif g.why == "dnm" then
    why = ("It's in the Do Not Mail group \"%s\"."):format(g.group or "?")
  elseif g.why == "ungrouped" then
    why = "It's not in any TSM group and \"Skip ungrouped items\" is on."
  else
    why = "You held it back with -."
  end
  if g.kinds and #g.kinds > 0 then why = why .. " Flagged for " .. table.concat(g.kinds, ", ") .. "." end
  return why
end

-- What the row's + / - does, for its tooltip
local function ActionTip(button)
  local row = button.row
  local g, section = row.data, row.section
  if not g or not section then return "" end
  if section.list == "send" then
    if section.key == "grouped" then return "Don't send: move to Grouped items ignored." end
    return "Don't send: move back to " .. (SECTION_NAMES[g.why] or "Do Not Send") .. "."
  end
  if section.key == "grouped" then
    return "Send again: back to Grouped Items under " .. table.concat(g.kinds or {}, " and ") .. "."
  end
  return ("Send with %s: move to Additional Items in this tab."):format(M.OpenKind().label)
end

-- + / - clicked: move every stack of the item, then redraw from the last scan (no rescan)
local function OnAction(button)
  local row = button.row
  local g, section = row.data, row.section
  if not g or not section then return end
  if section.list == "send" then
    M.SetMove(g.item, section.key == "grouped" and "ignored" or nil)
  elseif section.key == "grouped" then
    M.SetMove(g.item, nil) -- back to its own tab(s)
  else
    M.SetMove(g.item, M.OpenKind().key)
  end
  Tooltip.Hide()
  M.Redraw()
end

-- Item tooltip at the cursor; Do Not Send rows add why it's held back
local function RowTooltip(row)
  Tooltip.Show(row, function(tt)
    tt:SetHyperlink(row.data.link)
    local g, section = row.data, row.section
    local r, gr, b = Theme.Color("accent")
    if section.list == "held" then
      tt:AddLine(" ")
      tt:AddLine("Not mailed. " .. ReasonText(g), r, gr, b, true)
    elseif section.key == "additional" then
      tt:AddLine(" ")
      tt:AddLine("Moved in with + from " .. (SECTION_NAMES[g.why] or "Do Not Send") .. ".", r, gr, b, true)
    end
  end, { module = M, context = "showing an item's tooltip" })
end

-- Send button tooltip: what this click mails, plus how many of this kind's stacks are held back with -
local function AddSendPreview(tt, list, held)
  if #list == 0 then
    tt:AddLine("Nothing to send in this tab.", Theme.Color("textDim"))
  else
    local batch, left = M.NextBatch(list)
    tt:AddLine(("This mail (%d of %d stacks):"):format(#list - left, #list), Theme.Color("accent"))
    for _, e in ipairs(batch) do
      local extra = e.stacks > 1 and (" %s(%d stacks)|r"):format(Theme.Code("textDim"), e.stacks) or ""
      tt:AddLine(("%s x%d%s"):format(e.link, e.count, extra), Theme.Color("text"))
    end
    if left > 0 then
      tt:AddLine(("+%d more stacks on the next click(s)"):format(left), Theme.Color("textDim"))
    end
  end
  if held > 0 then
    tt:AddLine(("%d stacks held back in Grouped items ignored"):format(held), Theme.Color("textDim"))
  end
end

-- rowType "send": - button. "held": + button. Both one line (the reason is in the tooltip).
local function MakeRow(rowType, child)
  local row = UI.ListRow(child, LIST_W, ROW_H, { action = true, actionTip = ActionTip, module = M })
  row.action.glyph:SetText(rowType == "held" and "+" or "-")
  row.action:SetScript("OnClick", Core.Guard(M, "moving an item with + or -", OnAction))
  row.onEnter, row.onLeave = RowTooltip, Tooltip.Hide
  return row
end

local function FillRow(row, g)
  row.icon:SetTexture(Item.Icon(g.link))
  row.text:SetText(g.link)
  row.count:SetText(CountText(g))
end

local function Section(list, key, title, items, rowType)
  return { list = list, key = key, title = title, items = GroupByItem(items), rowType = rowType,
    rowHeight = ROW_H, fill = FillRow }
end

-- Do Not Send gets the bottom BOTTOM_SHARE of the list space; Items to Send the rest
local function PlaceSplit()
  local h = body and body:GetHeight()
  if type(h) ~= "number" or h <= 0 then return end
  local bottom = math.floor((h - TOP_CHROME - SIZE.pad) * BOTTOM_SHARE)
  heldHeader:ClearAllPoints()
  heldHeader:SetPoint("BOTTOMLEFT", body, "BOTTOMLEFT", 10, 8 + bottom + 4)
end

-- Redraw from the last bag scan (+ / -, tabs, collapsing)
function M.Redraw()
  if not mailOpen or not panel then return end
  local view = M.View()
  local kind = M.OpenKind()
  local tab = view.send[kind.key]
  local alt = M.GetAlt(kind)
  tabs:Select(kind.key)
  -- A TSM without the guide's custom sources (a new player): say why nothing's listed, not just an empty tab
  local missing = M.MissingFlag(kind)
  local red = Theme.Code("negative")
  if not alt then
    altText:SetText(red .. "No alt set for this realm yet.|r")
  elseif missing then
    altText:SetText(red .. ("No TSM source \"%s\". Quick Setup adds it.|r"):format(missing))
  else
    altText:SetText(Theme.Code("textDim") .. "To|r " .. alt)
  end
  if alt then
    send:SetText(("Send %s (%d)"):format(kind.label, #tab.all))
    send:SetEnabled(not M.pending)
  else -- not set up on this realm + faction yet: the button takes you there
    send:SetText("Set up alts")
    send:SetEnabled(true)
  end
  sendList:Set({
    Section("send", "grouped", "Grouped Items", tab.grouped, "send"),
    Section("send", "additional", "Additional Items", tab.additional, "send"),
  }, "Nothing to send in this tab.")
  -- DE tab: Do Not Send only lists BoE gear (what the DE alt disenchants)
  local function Held(list)
    if not kind.heldBoEOnly then return list end
    local boe = {}
    for _, e in ipairs(list) do
      if e.boe then boe[#boe + 1] = e end
    end
    return boe
  end
  heldList:Set({
    Section("held", "grouped", "Grouped items ignored", Held(view.ignored.grouped), "held"),
    Section("held", "ungrouped", "Ungrouped", Held(view.ignored.ungrouped), "held"),
    Section("held", "dnm", "Do Not Mail", Held(view.ignored.dnm), "held"),
    Section("held", "vendor", "Vendor", Held(view.ignored.vendor), "held"),
  }, kind.heldBoEOnly and "No BoE items are being held back." or "Nothing is being held back.")
  panel:Layout()
end

-- Rescan the bags and redraw (bags, settings or a send changed what's flagged)
function M.Refresh()
  M.Invalidate()
  M.Redraw()
end

local function CreateWindow()
  panel = UI.SidePanel({
    name = "Group Mail Fix",
    module = M,
    width = WIN_W,
    collapsed = function() return M.Panel().collapsed end,
    setCollapsed = function(v) M.Panel().collapsed = v end,
  })
  win, body = panel.win, panel.body

  local tabList = {}
  for _, kind in ipairs(KINDS) do
    tabList[#tabList + 1] = { key = kind.key, label = ("Mail to %s alt"):format(kind.label),
      tip = function() return ("Items for your %s alt (%s)"):format(kind.label, M.GetAlt(kind) or "no alt set") end }
  end
  tabs = UI.TabBar(body, tabList, function(key)
    M.Panel().tab = key
    M.Redraw()
  end, M)
  tabs:SetPoint("TOPLEFT", body, "TOPLEFT", 8, -6)
  tabs:SetPoint("RIGHT", body, "RIGHT", -8, 0) -- lines up with the Send button

  altText = Theme.Text(body:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
  altText:SetPoint("TOPLEFT", tabs, "BOTTOMLEFT", 2, -6)
  altText:SetPoint("RIGHT", body, "RIGHT", -8, 0)
  altText:SetJustifyH("LEFT")
  altText:SetWordWrap(false)

  send = UI.Button(body, WIN_W - 2 * SIZE.pad)
  send:SetPoint("TOPLEFT", body, "TOPLEFT", 8, -50)
  send:SetScript("OnClick", Core.Guard(M, "sending a mail", function()
    local kind = M.OpenKind()
    if not M.GetAlt(kind) then
      M.OpenOptions()
      return
    end
    if M.ShouldConfirmRecipient(kind) then
      StaticPopup_Show("ROBOTOOLS_GMF_NOT_YOURS", M.GetAlt(kind), nil, kind)
      return
    end
    M.SendBatch(kind)
  end))
  send:HookScript("OnEnter", function(self)
    Tooltip.Show(self, function(tt)
      local kind = M.OpenKind()
      local view = M.View()
      tt:AddLine("Send " .. kind.label .. " to " .. (M.GetAlt(kind) or (Theme.Code("negative") .. "no alt set|r")),
        Theme.Color("accent"))
      AddSendPreview(tt, view.send[kind.key].all, M.HeldCount(view, kind))
    end, { module = M, context = "previewing the next mail" })
  end)
  send:HookScript("OnLeave", Tooltip.Hide)

  local sendHeader = Theme.Text(body:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "title")
  sendHeader:SetPoint("TOPLEFT", send, "BOTTOMLEFT", 2, -8)
  sendHeader:SetText("Items to Send")

  heldHeader = Theme.Text(body:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "title")
  heldHeader:SetPoint("BOTTOMLEFT", body, "BOTTOMLEFT", 10, 130) -- until the window has a height
  heldHeader:SetText("Do Not Send (Ignored items)")

  sendList = UI.SectionList(body, LIST_W, MakeRow)
  sendList.scroll:SetPoint("TOPLEFT", sendHeader, "BOTTOMLEFT", -2, -4)
  sendList.scroll:SetPoint("BOTTOMRIGHT", heldHeader, "TOPLEFT", WIN_W - 26, 6)

  heldList = UI.SectionList(body, LIST_W, MakeRow)
  heldList.scroll:SetPoint("TOPLEFT", heldHeader, "BOTTOMLEFT", -2, -4)
  heldList.scroll:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -16, 8)
  -- Sits right under the last held-back item (in the list, so it scrolls with it).
  -- Fixed width + word wrap so it wraps instead of cutting off.
  local note = Theme.Text(heldList.child:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  note:SetWidth(LIST_W - 4)
  note:SetJustifyH("LEFT")
  note:SetWordWrap(true)
  if note.SetMaxLines then note:SetMaxLines(0) end -- 0 = no limit
  note:SetText("Type /robotools opt to change Ignored Item rules")
  heldList.footer = note

  body:HookScript("OnSizeChanged", Core.Guard(M, "laying out its window", PlaceSplit))

  M.frames = { win = win, body = body, tabs = tabs, alt = altText, send = send, sendList = sendList,
    heldHeader = heldHeader, heldList = heldList, note = note, toggle = panel.toggle }
end

-- Dock the panel to whichever mail window is showing, top to bottom, so its height follows
-- the window (the lists scroll). Runs a few times a second while the mailbox is open, since
-- you can switch UIs. currentAnchor = false means "not placed yet" (forces the first placement).
local currentAnchor
local function UpdateAnchor()
  -- Already attached to a window that's still up: nothing to do (Blizzard's wins if both show)
  if currentAnchor and currentAnchor:IsShown()
    and (currentAnchor == MailFrame or not MailFrame:IsShown()) then
    return
  end
  local target = MailFrame:IsShown() and MailFrame or UI.FindTSMWindow("MAILING")
  if target ~= currentAnchor then
    currentAnchor = target
    panel:Dock(target)
  end
end

local function CreatePanel()
  watcher = CreateFrame("Frame", nil, UIParent)
  watcher:SetSize(1, 1)
  watcher:Hide()
  CreateWindow()
  UI.Throttle(watcher, 0.2, UpdateAnchor, M, "docking its window to the mailbox")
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
    currentAnchor = false
    watcher:Show()
    UpdateAnchor() -- TSM's window appears a frame later; the watcher's OnUpdate catches it
    -- bag changes only matter while the mailbox is open
    M:RegisterEvent("BAG_UPDATE_DELAYED", M.Refresh, "updating the mailbox window after your bags changed")
    M.Refresh()
  end, "opening the mailbox window")

  M:RegisterEvent("MAIL_CLOSED", function()
    mailOpen, M.pending = false, false
    M:UnregisterEvent("BAG_UPDATE_DELAYED")
    M.Invalidate()
    if watcher then watcher:Hide() end
    if panel then panel:Dock(nil) end
  end, "closing the mailbox window")

  M:RegisterEvent("MAIL_SEND_SUCCESS", MailDone, "updating after a mail was sent")
  M:RegisterEvent("MAIL_FAILED", MailDone, "updating after a mail failed to send")
end
