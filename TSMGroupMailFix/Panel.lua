-- TSM Group Mail Fix: mailbox side panel. One column per Send button, then Ignored Items.
-- Docked to the right of whichever mail window is showing (Blizzard's or TSM's).

local _, ns = ...
local Core, M = ns.Core, ns.MailFix
local UI, Item, Tooltip = Core.UI, Core.Item, Core.Tooltip
local KINDS = M.KINDS

local COL_W, STRIP_W, COL_GAP, ROW_H, IGN_ROW_H = 260, 44, 2, 20, 30 -- strip fits "DNS >"
local bar, content -- bar holds the side panel and follows whichever mail UI is showing; content holds the columns
local mailOpen = false
local columns, columnOrder = {}, {} -- columns[key]: KINDS keys, then "ignored"
M.columns = columns

-- One line per item (stacks added up), in bag order
local function GroupByItem(list)
  local order, byItem = {}, {}
  for _, e in ipairs(list) do
    local g = byItem[e.item]
    if not g then
      g = { item = e.item, link = e.link, count = 0, stacks = 0, ticked = e.ticked,
        why = e.why, group = e.group, kinds = e.kinds }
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

-- Why an ignored item isn't mailed. Short for the list, long for its tooltip.
local function ReasonText(g, long)
  local kinds = table.concat(g.kinds or {}, ", ")
  if long then
    local why = g.why == "dnm" and ("It's in the Do Not Mail group \"%s\"."):format(g.group or "?")
      or "It's not in any TSM group and \"Skip ungrouped items\" is on."
    return why .. " Flagged for " .. kinds .. "."
  end
  local why = g.why == "dnm" and ("Do Not Mail (%s)"):format(g.group or "?") or "Ungrouped"
  return why .. " - " .. kinds
end

-- One list row. Send columns get a tick box; Ignored Items gets a reason line instead.
local function ListRow(col, i)
  local row = col.rows[i]
  if row then return row end
  local ignored = col.kind == nil
  row = UI.ListRow(col.child, COL_W - 40, ignored and IGN_ROW_H or ROW_H, { check = not ignored, top = ignored })
  if ignored then
    row.reason = row:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    row.reason:SetPoint("TOPLEFT", row.text, "BOTTOMLEFT", 0, -3)
    row.reason:SetPoint("RIGHT", row, "RIGHT", 0, 0)
    row.reason:SetJustifyH("LEFT")
    row.reason:SetWordWrap(false)
  else
    row.check:SetScript("OnClick", function(self)
      M.SetTicked(col.kind, row.data.item, self:GetChecked() and true or false)
      M.Redraw()
    end)
    row:SetScript("OnClick", function() row.check:Click() end)
  end
  row:SetScript("OnEnter", function(self)
    Tooltip.Show(self, function(tt)
      tt:SetHyperlink(self.data.link)
      if ignored then
        tt:AddLine(" ")
        tt:AddLine("Not mailed. " .. ReasonText(self.data, true), 1, 0.82, 0, true)
      end
    end)
  end)
  row:SetScript("OnLeave", Tooltip.Hide)
  col.rows[i] = row
  return row
end

-- Lays out a column's rows; fill(row, item) sets each row's contents
local function FillList(col, items, emptyText, fill)
  local y, rowH = 0, col.kind and ROW_H or IGN_ROW_H
  for i, g in ipairs(items) do
    local row = ListRow(col, i)
    row.data = g
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", col.child, "TOPLEFT", 0, -y)
    fill(row, g)
    row:Show()
    y = y + rowH
  end
  for i = #items + 1, #col.rows do col.rows[i]:Hide() end
  UI.SetListHeight(col.scroll, col.child, y)
  col.empty:SetText(#items == 0 and emptyText or "")
end

local function UpdateSendColumn(col, list)
  local kind, alt = col.kind, M.GetAlt(col.kind)
  local items, allTicked = GroupByItem(list), true
  local numTicked = #M.Ticked(list) -- stacks, for the button count
  col.title:SetText(("Mail to %s alt %s"):format(kind.label,
    alt and ("|cff888888(" .. alt .. ")|r") or "|cffff6666(no alt set)|r"))
  FillList(col, items, "Nothing flagged in your bags.", function(row, g)
    row.check:SetChecked(g.ticked)
    row.icon:SetTexture(Item.Icon(g.link))
    row.text:SetText(g.link)
    row.count:SetText(CountText(g))
    row.text:SetAlpha(g.ticked and 1 or 0.45)
    row.count:SetAlpha(g.ticked and 1 or 0.45)
    if not g.ticked then allTicked = false end
  end)
  col.allBox:SetChecked(#items > 0 and allTicked)
  col.allBox:SetShown(#items > 0) -- no Select all on an empty list
  col.allText:SetShown(#items > 0)
  col.send:SetText(("Send %s (%d)"):format(kind.label, numTicked))
  col.send:SetEnabled(not M.pending and alt ~= nil)
end

local function UpdateIgnoredColumn(col, ignored)
  local items = GroupByItem(ignored)
  FillList(col, items, "Nothing flagged is being held back.", function(row, g)
    row.icon:SetTexture(Item.Icon(g.link))
    row.text:SetText(g.link)
    row.count:SetText(CountText(g))
    row.reason:SetText(ReasonText(g))
  end)
  -- The /gmf opt note goes right after the last item, or under "Nothing flagged..." when empty
  col.note:ClearAllPoints()
  if #items > 0 then
    local y = #items * IGN_ROW_H + 4
    col.note:SetPoint("TOPLEFT", col.child, "TOPLEFT", 2, -y)
    UI.SetListHeight(col.scroll, col.child, y + 24) -- room for the note (2 lines if it wraps)
  else
    col.note:SetPoint("TOPLEFT", col.empty, "BOTTOMLEFT", 0, -6)
  end
end

-- Columns left to right; collapsed ones shrink to a strip ("AH >"). Also applies the opacity setting.
local function Layout()
  if not bar then return end
  local opacity = M.Panel().opacity
  local x = 0
  for _, key in ipairs(columnOrder) do
    local col = columns[key]
    local collapsed = M.IsCollapsed(key)
    col:ClearAllPoints()
    col:SetPoint("TOPLEFT", content, "TOPLEFT", x, 0)
    col:SetPoint("BOTTOMLEFT", content, "BOTTOMLEFT", x, 0)
    UI.ApplyCollapsed(col, col.body, col.toggle, collapsed, COL_W, STRIP_W, col.short)
    if col.SetBackdropColor then col:SetBackdropColor(0, 0, 0, opacity) end
    x = x + (collapsed and STRIP_W or COL_W) + COL_GAP
  end
  bar:SetWidth(x - COL_GAP)
end
M.Layout = Layout

-- Redraw from the last bag scan (ticks, Select all, collapsing)
function M.Redraw()
  if not mailOpen or not bar then return end
  local lists, ignored = M.ScanAll()
  for _, kind in ipairs(KINDS) do UpdateSendColumn(columns[kind.key], lists[kind.key]) end
  UpdateIgnoredColumn(columns.ignored, ignored)
  Layout()
end

-- Rescan the bags and redraw (bags, settings or a send changed what's flagged)
function M.Refresh()
  M.Invalidate()
  M.Redraw()
end

-- A column: backdrop, title and a </> collapse button. Collapsed, it's a thin strip with
-- just the button. Everything shown while expanded lives in col.body.
local function NewColumn(key)
  local col = CreateFrame("Frame", nil, content, UI.BACKDROP_TEMPLATE)
  col.key = key
  UI.Box(col, M.Panel().opacity)
  col:EnableMouse(true) -- don't click through to the world
  col.body = CreateFrame("Frame", nil, col)
  col.body:SetAllPoints()
  col.title = col.body:CreateFontString(nil, "ARTWORK", "GameFontNormal")
  col.title:SetPoint("TOPLEFT", 8, -8)
  col.title:SetPoint("RIGHT", col, "RIGHT", -26, 0)
  col.title:SetJustifyH("LEFT")
  col.title:SetWordWrap(false)

  col.toggle = UI.CollapseToggle(col,
    function() return (M.IsCollapsed(key) and "Expand %s Panel" or "Collapse %s Panel"):format(col.name or "?") end,
    function()
      M.Panel().collapsed[key] = not M.IsCollapsed(key)
      M.Redraw()
    end)

  columns[key] = col
  columnOrder[#columnOrder + 1] = key
  return col
end

-- Scrolling list area inside a column, from `top` down to `bottom` px above the column's bottom
local function AddScrollList(col, top, bottom)
  local scroll, child = UI.ScrollList(col.body, COL_W - 40)
  scroll:SetPoint("TOPLEFT", col.body, "TOPLEFT", 8, top)
  scroll:SetPoint("BOTTOMRIGHT", col.body, "BOTTOMRIGHT", -28, bottom)
  col.scroll, col.child, col.rows = scroll, child, {}
  -- "Nothing flagged..." sits at the same height in every column (where Select all would be),
  -- not at the top of each list, since the lists start at different heights
  col.empty = col.body:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  col.empty:SetPoint("TOPLEFT", col.body, "TOPLEFT", 10, -60)
  col.empty:SetPoint("RIGHT", scroll, "RIGHT", 0, 0)
  col.empty:SetJustifyH("LEFT")
end

local function CreateSendColumn(kind)
  local col = NewColumn(kind.key)
  col.kind, col.name, col.short = kind, ("Mail to %s alt"):format(kind.label), kind.label

  local send = CreateFrame("Button", nil, col.body, "UIPanelButtonTemplate")
  send:SetSize(COL_W - 16, 22)
  send:SetPoint("TOPLEFT", 8, -28)
  send:SetScript("OnClick", function() M.SendBatch(kind) end)
  send:SetScript("OnEnter", function(self)
    Tooltip.Show(self, function(tt)
      tt:AddLine("Send " .. kind.label .. " to " .. (M.GetAlt(kind) or "|cffff6666no alt set|r"))
      M.AddSendPreview(tt, M.CachedCollect(kind))
    end)
  end)
  send:SetScript("OnLeave", Tooltip.Hide)
  col.send = send

  -- Ticks or unticks everything in this column
  local allBox = CreateFrame("CheckButton", nil, col.body, "UICheckButtonTemplate")
  allBox:SetSize(22, 22)
  allBox:SetPoint("TOPLEFT", 6, -54)
  local allText = col.body:CreateFontString(nil, "ARTWORK", "GameFontNormal")
  allText:SetPoint("LEFT", allBox, "RIGHT", 2, 0)
  allText:SetText("Select all")
  col.allText = allText
  allBox:SetScript("OnClick", function(self)
    local on = self:GetChecked() and true or false
    local _, all = M.CachedCollect(kind)
    for _, e in ipairs(all) do M.SetTicked(kind, e.item, on) end
    M.Redraw()
  end)
  col.allBox = allBox

  AddScrollList(col, -80, 8)
end

local function CreateIgnoredColumn()
  local col = NewColumn("ignored")
  col.name, col.short = "Ignored Items", "DNS"
  col.title:SetText(col.name)
  AddScrollList(col, -30, 8)
  -- Sits right under the last item (in the list, so it scrolls with it); placed by UpdateIgnoredColumn.
  -- Fixed width + word wrap so it wraps instead of cutting off.
  local note = col.child:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
  note:SetWidth(COL_W - 40)
  note:SetJustifyH("LEFT")
  note:SetWordWrap(true)
  if note.SetMaxLines then note:SetMaxLines(0) end -- 0 = no limit
  note:SetText("Type /gmf opt to change Ignored Item rules")
  col.note = note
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
    content:SetShown(target ~= nil)
  end
end

local function CreatePanel()
  bar = CreateFrame("Frame", nil, UIParent)
  bar:SetSize(COL_W, 400)
  bar:Hide()
  content = CreateFrame("Frame", nil, bar)
  content:SetAllPoints()
  content:Hide()
  UI.Throttle(bar, 0.2, UpdateAnchor)
  for _, kind in ipairs(KINDS) do CreateSendColumn(kind) end
  CreateIgnoredColumn()
end

-- ============================================================================
-- Mailbox events
-- ============================================================================

M:RegisterEvent("MAIL_SHOW", function()
  if not bar then CreatePanel() end
  mailOpen = true -- unticked items stay unticked (session only, see M.SetTicked)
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
