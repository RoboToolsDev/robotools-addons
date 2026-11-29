-- TSM Group Mail Fix: mailbox side panel. One window with a tab per Send button (Mail to AH alt /
-- Mail to DE alt): Items to Send on top (~70%), Do Not Send (Ignored items) below (~30%).
-- Every row has a + or -: - holds an item back, + sends it. Docked to the right of whichever
-- mail window is showing (Blizzard's or TSM's).

local _, ns = ...
local Core, M = ns.Core, ns.MailFix
local UI, Item, Tooltip = Core.UI, Core.Item, Core.Tooltip
local KINDS = M.KINDS

local WIN_W, STRIP_W, ROW_H, HELD_ROW_H = 280, 24, 20, 30
local LIST_W = WIN_W - 44 -- room for the scrollbar
local BOTTOM_SHARE = 0.3 -- Do Not Send gets this much of the list space
local bar, win, body -- bar holds the window and follows whichever mail UI is showing
local tabs, altText, send, sendList, heldHeader, heldList, toggle
local mailOpen = false
M.frames = {}

-- One line per item (stacks added up), in bag order
local function GroupByItem(list)
  local order, byItem = {}, {}
  for _, e in ipairs(list) do
    local g = byItem[e.item]
    if not g then
      g = { item = e.item, link = e.link, count = 0, stacks = 0, why = e.why, group = e.group, kinds = e.kinds }
      byItem[e.item] = g
      order[#order + 1] = g
    end
    g.count = g.count + e.count
    g.stacks = g.stacks + 1
  end
  return order
end

-- "x27 (2 stacks)": shown right-aligned on its own, so a long item name can't push it out of view
local function CountText(g)
  local stacks = g.stacks > 1 and (" |cff888888(%d stacks)|r"):format(g.stacks) or ""
  return ("x%d%s"):format(g.count, stacks)
end

local SECTION_NAMES = { ungrouped = "Ungrouped", dnm = "Do Not Mail" }

-- Why an item is in Do Not Send. Short for the list, long for its tooltip.
local function ReasonText(g, long)
  local kinds = table.concat(g.kinds or {}, ", ")
  if long then
    local why
    if g.why == "dnm" then
      why = ("It's in the Do Not Mail group \"%s\"."):format(g.group or "?")
    elseif g.why == "ungrouped" then
      why = "It's not in any TSM group and \"Skip ungrouped items\" is on."
    else
      why = "You held it back with -."
    end
    return why .. " Flagged for " .. kinds .. "."
  end
  local why = g.why == "dnm" and ("Do Not Mail (%s)"):format(g.group or "?")
    or g.why == "ungrouped" and "Ungrouped" or "Held back"
  return why .. " - " .. kinds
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
    if section.list == "held" then
      tt:AddLine(" ")
      tt:AddLine("Not mailed. " .. ReasonText(g, true), 1, 0.82, 0, true)
    elseif section.key == "additional" then
      tt:AddLine(" ")
      tt:AddLine("Moved in with + from " .. (SECTION_NAMES[g.why] or "Do Not Send") .. ".", 1, 0.82, 0, true)
    end
  end)
end

-- rowType "send": - button, one line. "held": + button, a reason line under the name.
local function MakeRow(rowType, child)
  local held = rowType == "held"
  local row = UI.ListRow(child, LIST_W, held and HELD_ROW_H or ROW_H, { action = true, top = held, actionTip = ActionTip })
  row.action.glyph:SetText(held and "+" or "-")
  row.action:SetScript("OnClick", OnAction)
  if held then
    row.reason = row:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    row.reason:SetPoint("TOPLEFT", row.text, "BOTTOMLEFT", 0, -3)
    row.reason:SetPoint("RIGHT", row, "RIGHT", 0, 0)
    row.reason:SetJustifyH("LEFT")
    row.reason:SetWordWrap(false)
  end
  row:SetScript("OnEnter", RowTooltip)
  row:SetScript("OnLeave", Tooltip.Hide)
  return row
end

local function FillRow(row, g)
  row.icon:SetTexture(Item.Icon(g.link))
  row.text:SetText(g.link)
  row.count:SetText(CountText(g))
  if row.reason then row.reason:SetText(ReasonText(g)) end
end

local function Section(list, key, title, items, rowType, rowHeight)
  return { list = list, key = key, title = title, items = GroupByItem(items), rowType = rowType,
    rowHeight = rowHeight, fill = FillRow }
end

-- Do Not Send gets the bottom ~30% of the list space; Items to Send the rest
local function PlaceSplit()
  local h = body and body:GetHeight()
  if type(h) ~= "number" or h <= 0 then return end
  local top = 112 -- tabs, alt line, Send button and the Items to Send header
  local bottom = math.floor((h - top - 8) * BOTTOM_SHARE)
  heldHeader:ClearAllPoints()
  heldHeader:SetPoint("BOTTOMLEFT", body, "BOTTOMLEFT", 10, 8 + bottom + 4)
end

-- Collapsed = a thin strip with just the > button. Also applies the opacity setting.
local function Layout()
  if not bar then return end
  local panel = M.Panel()
  UI.ApplyCollapsed(win, body, toggle, panel.collapsed, WIN_W, STRIP_W)
  if win.SetBackdropColor then win:SetBackdropColor(0, 0, 0, panel.opacity) end
  bar:SetWidth(panel.collapsed and STRIP_W or WIN_W)
end
M.Layout = Layout

-- Redraw from the last bag scan (+ / -, tabs, collapsing)
function M.Redraw()
  if not mailOpen or not bar then return end
  local view = M.View()
  local kind = M.OpenKind()
  local tab = view.send[kind.key]
  local alt = M.GetAlt(kind)
  tabs:Select(kind.key)
  altText:SetText(alt and ("|cff888888To|r " .. alt) or "|cffff6666No alt set: /gmf opt|r")
  send:SetText(("Send %s (%d)"):format(kind.label, #tab.all))
  send:SetEnabled(not M.pending and alt ~= nil)
  sendList:Set({
    Section("send", "grouped", "Grouped Items", tab.grouped, "send", ROW_H),
    Section("send", "additional", "Additional Items", tab.additional, "send", ROW_H),
  }, "Nothing to send in this tab.")
  heldList:Set({
    Section("held", "grouped", "Grouped items ignored", view.ignored.grouped, "held", HELD_ROW_H),
    Section("held", "ungrouped", "Ungrouped", view.ignored.ungrouped, "held", HELD_ROW_H),
    Section("held", "dnm", "Do Not Mail", view.ignored.dnm, "held", HELD_ROW_H),
  }, "Nothing is being held back.")
  Layout()
end

-- Rescan the bags and redraw (bags, settings or a send changed what's flagged)
function M.Refresh()
  M.Invalidate()
  M.Redraw()
end

local function CreateWindow()
  win = CreateFrame("Frame", nil, bar, UI.BACKDROP_TEMPLATE)
  win:SetPoint("TOPLEFT")
  win:SetPoint("BOTTOMLEFT")
  UI.Box(win, M.Panel().opacity)
  win:EnableMouse(true) -- don't click through to the world
  win:Hide()
  body = CreateFrame("Frame", nil, win) -- everything but the collapse button
  body:SetAllPoints()

  local tabList = {}
  for _, kind in ipairs(KINDS) do
    tabList[#tabList + 1] = { key = kind.key, label = ("Mail to %s alt"):format(kind.label),
      tip = function() return ("Items for your %s alt (%s)"):format(kind.label, M.GetAlt(kind) or "no alt set") end }
  end
  tabs = UI.TabBar(body, tabList, function(key)
    M.Panel().tab = key
    M.Redraw()
  end)
  tabs:SetPoint("TOPLEFT", body, "TOPLEFT", 8, -6)
  tabs:SetPoint("RIGHT", body, "RIGHT", -26, 0) -- room for the collapse button

  altText = body:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  altText:SetPoint("TOPLEFT", tabs, "BOTTOMLEFT", 2, -6)
  altText:SetPoint("RIGHT", body, "RIGHT", -8, 0)
  altText:SetJustifyH("LEFT")
  altText:SetWordWrap(false)

  send = CreateFrame("Button", nil, body, "UIPanelButtonTemplate")
  send:SetSize(WIN_W - 16, 22)
  send:SetPoint("TOPLEFT", body, "TOPLEFT", 8, -50)
  send:SetScript("OnClick", function() M.SendBatch(M.OpenKind()) end)
  send:SetScript("OnEnter", function(self)
    Tooltip.Show(self, function(tt)
      local kind = M.OpenKind()
      local view = M.View()
      tt:AddLine("Send " .. kind.label .. " to " .. (M.GetAlt(kind) or "|cffff6666no alt set|r"))
      M.AddSendPreview(tt, view.send[kind.key].all, M.HeldCount(view, kind))
    end)
  end)
  send:SetScript("OnLeave", Tooltip.Hide)

  local sendHeader = body:CreateFontString(nil, "ARTWORK", "GameFontNormal")
  sendHeader:SetPoint("TOPLEFT", send, "BOTTOMLEFT", 2, -8)
  sendHeader:SetText("Items to Send")

  heldHeader = body:CreateFontString(nil, "ARTWORK", "GameFontNormal")
  heldHeader:SetPoint("BOTTOMLEFT", body, "BOTTOMLEFT", 10, 130) -- until the window has a height
  heldHeader:SetText("Do Not Send (Ignored items)")

  sendList = UI.SectionList(body, LIST_W, MakeRow)
  sendList.scroll:SetPoint("TOPLEFT", sendHeader, "BOTTOMLEFT", -2, -4)
  sendList.scroll:SetPoint("BOTTOMRIGHT", heldHeader, "TOPLEFT", WIN_W - 38, 6)

  heldList = UI.SectionList(body, LIST_W, MakeRow)
  heldList.scroll:SetPoint("TOPLEFT", heldHeader, "BOTTOMLEFT", -2, -4)
  heldList.scroll:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -28, 8)
  -- Sits right under the last held-back item (in the list, so it scrolls with it).
  -- Fixed width + word wrap so it wraps instead of cutting off.
  local note = heldList.child:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  note:SetWidth(LIST_W - 4)
  note:SetJustifyH("LEFT")
  note:SetWordWrap(true)
  if note.SetMaxLines then note:SetMaxLines(0) end -- 0 = no limit
  note:SetText("Type /gmf opt to change Ignored Item rules")
  heldList.footer = note

  body:HookScript("OnSizeChanged", PlaceSplit)

  toggle = UI.CollapseToggle(win,
    function() return M.Panel().collapsed and "Expand Mail Fix Panel" or "Collapse Mail Fix Panel" end,
    function()
      M.Panel().collapsed = not M.Panel().collapsed
      M.Redraw()
    end)

  M.frames = { win = win, body = body, tabs = tabs, alt = altText, send = send, sendList = sendList,
    heldList = heldList, note = note, toggle = toggle }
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
    if target then UI.DockRight(bar, target) end
    win:SetShown(target ~= nil)
  end
end

local function CreatePanel()
  bar = CreateFrame("Frame", nil, UIParent)
  bar:SetSize(WIN_W, 400)
  bar:Hide()
  CreateWindow()
  UI.Throttle(bar, 0.2, UpdateAnchor)
end

-- ============================================================================
-- Mailbox events
-- ============================================================================

M:RegisterEvent("MAIL_SHOW", function()
  if not bar then CreatePanel() end
  mailOpen = true -- + / - moves stay until /reload (session only, see M.SetMove)
  currentAnchor = false
  bar:Show()
  UpdateAnchor() -- TSM's window appears a frame later; the bar's OnUpdate catches it
  M:RegisterEvent("BAG_UPDATE_DELAYED", M.Refresh) -- bag changes only matter while the mailbox is open
  M.Refresh()
end)

M:RegisterEvent("MAIL_CLOSED", function()
  mailOpen, M.pending = false, false
  M:UnregisterEvent("BAG_UPDATE_DELAYED")
  M.Invalidate()
  if bar then bar:Hide() end
end)

local function MailDone()
  M.pending = false
  M.Refresh()
end
M:RegisterEvent("MAIL_SEND_SUCCESS", MailDone)
M:RegisterEvent("MAIL_FAILED", MailDone)
