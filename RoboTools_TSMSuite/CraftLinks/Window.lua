-- Craft Links: the side window on TSM's Crafting window. One row per queued craft: hover previews the message,
-- click puts it in the chat box. Everything it shows comes from CraftLinks.lua (the module's logic).

local _, ns = ...
local Core, M, S = ns.Core, ns.CraftLinks, ns.Suite
local UI, Tooltip, Theme = Core.UI, Core.Tooltip, Core.Theme
local SIZE = Theme.SIZE

local COL_W, ROW_H = SIZE.panel, SIZE.row
local LIST_W = UI.ListWidth(COL_W)

local panel, win, body, scroll, child, emptyText, statusText -- panel = the side panel (Core.UI.SidePanel)
local rows = {}
local anchorFrame -- TSM's Crafting window while it's open
local queueSig -- the queue as of the last refresh; a change resets the pending parts and redraws the rows
local labelsDirty = false -- item info arrived while the window shows: redraw the rows once
M.rows = rows

-- The line at the bottom of the window; isError shows it in TSM's red
local function SetWindowStatus(text, isError)
  if not statusText then return end
  text = text or ""
  statusText:SetText(isError and (Theme.Code("negative") .. text .. "|r") or text)
end

-- Preview of what a click puts in the chat box: part 1, plus the part count if it's split.
-- cache holds the built message per mode for one hover, so the redraws while item info pours in
-- (it floods during AH scans) don't rebuild it; only a "loading" result is rebuilt.
local function AddPreview(tt, q, single, cache)
  local mode = single and "1x" or "queued"
  local parts, why = cache[mode], nil
  if not parts then
    parts, why = M.BuildMessage(q, single)
    cache[mode] = parts
  end
  if not parts then
    tt:AddLine(why == "loading" and "Loading item info..." or "No materials found.", Theme.Color("textDim"))
    return
  end
  local r, g, b = Theme.Color("text")
  tt:AddLine(parts[1], r, g, b, true)
  if #parts > 1 then
    tt:AddLine(("(%d parts: click again for each)"):format(#parts), Theme.Color("textDim"))
  end
end

-- Previews what a click would do right now: the queued amount, or 1x while Shift is held.
-- Redrawn when Shift is pressed or released, and when item info arrives.
local function BuildRowTooltip(tt, row)
  local q = row.q
  local single = IsShiftKeyDown()
  local _, _, label = M.CurrentChat()
  tt:AddLine(M.CraftLabel(q) .. " x" .. (single and 1 or q.num)) -- x1 while Shift is held
  local ar, ag, ab = Theme.Color("accent")
  tt:AddLine("Preview of message (" .. (label or "?") .. "):", ar, ag, ab, true)
  AddPreview(tt, q, single, row.preview)
  tt:AddLine(" ")
  local dr, dg, db = Theme.Color("textDim")
  tt:AddLine(single and "Release shift for total queued materials" or "Hold shift for single craft materials",
    dr, dg, db, true)
end

local function GetRow(i)
  if rows[i] then return rows[i] end
  local row = UI.ListRow(child, LIST_W, ROW_H, { inset = 2, highlight = true, module = M })
  row:SetScript("OnClick", Core.Guard(M, "putting a craft's mats in the chat box", function(self)
    if self.q then SetWindowStatus(M.LinkFor(self.q.recipe, IsShiftKeyDown())) end
  end))
  row:SetScript("OnEnter", function(self)
    self.preview = {} -- fresh message on every hover
    Tooltip.Show(self, function(tt) BuildRowTooltip(tt, self) end,
      { modifier = true, items = true, module = M, context = "previewing a craft's message" })
  end)
  row:SetScript("OnLeave", Tooltip.Hide)
  rows[i] = row
  return row
end

local function Layout()
  panel:Layout()
end
M.Layout = function() if panel then Layout() end end

-- One row per queued craft. Checked twice a second while the window shows (TSM has no queue event);
-- the rows are only redrawn when the queue changed, item info arrived, or force is set.
local function Refresh(force)
  if not win then return end
  local queue = M.Queue()
  local sigParts = {}
  for i, q in ipairs(queue) do sigParts[i] = q.recipe .. "=" .. q.num end
  local sig = table.concat(sigParts, ",")
  if sig ~= queueSig then -- queue changed: start any multi-part message over
    queueSig = sig
    M.ResetPending()
    SetWindowStatus("")
  elseif not force and not labelsDirty then
    return
  end
  labelsDirty = false

  local y = 0
  for i, q in ipairs(queue) do
    local row = GetRow(i)
    row.q = q
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", child, "TOPLEFT", 0, -y)
    row.icon:SetTexture(M.CraftIcon(q))
    row.text:SetText(M.CraftLabel(q))
    row.count:SetText("x" .. q.num)
    row:Show()
    y = y + ROW_H
  end
  for i = #queue + 1, #rows do rows[i]:Hide() end
  UI.SetListHeight(scroll, child, y)
  emptyText:SetText(#queue == 0 and "The crafting queue is empty." or "")
  Layout()
end
M.Refresh = function() Refresh(true) end

local function CreateWindow()
  panel = UI.SidePanel({
    name = "Craft Links",
    module = M,
    width = COL_W,
    collapsed = function() return M.db.global.collapsed end,
    setCollapsed = function(v) M.db.global.collapsed = v end,
  })
  win, body = panel.win, panel.body

  local title = Theme.Text(body:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "title")
  title:SetPoint("TOPLEFT", SIZE.pad, -SIZE.pad)
  title:SetText("Craft Links")

  -- Fixed width + word wrap so it wraps instead of cutting off with "..."; the list starts below it
  local hint = Theme.Text(body:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  hint:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -4)
  hint:SetWidth(COL_W - 2 * SIZE.pad)
  hint:SetJustifyH("LEFT")
  hint:SetWordWrap(true)
  if hint.SetMaxLines then hint:SetMaxLines(0) end -- 0 = no limit
  hint:SetText("Left-click: Link mats for the queued amount.\nShift-Left-click: Link mats for single craft.")

  scroll, child = UI.ScrollList(body, LIST_W)
  scroll:SetPoint("TOPLEFT", hint, "BOTTOMLEFT", 0, -SIZE.pad)
  scroll:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -SIZE.gutter, 40)

  emptyText = Theme.Text(body:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  emptyText:SetPoint("TOPLEFT", scroll, "TOPLEFT", 4, -4)

  statusText = Theme.Text(body:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall"), "header")
  statusText:SetPoint("BOTTOMLEFT", SIZE.pad, SIZE.pad)
  statusText:SetPoint("BOTTOMRIGHT", -SIZE.pad, SIZE.pad)
  statusText:SetHeight(28)
  statusText:SetWordWrap(true)
  statusText:SetJustifyH("LEFT")
  statusText:SetJustifyV("BOTTOM")

  UI.Throttle(win, 0.5, function() Refresh(false) end, M, "updating the craft list")
  M.frames = { win = win, body = body, toggle = panel.toggle, status = statusText, empty = emptyText, scroll = scroll }
end

-- TSM's Crafting window opened (true, frame) or closed (false). The window docks to its right edge, top to
-- bottom, so its height follows TSM's window.
local function OnCraftingUI(shown, frame)
  if shown and frame then
    anchorFrame = frame
    panel:Dock(frame)
    -- Item names/links can arrive after the rows are drawn; redraw once they do (only while shown)
    M:RegisterEvent("GET_ITEM_INFO_RECEIVED", function() labelsDirty = true end, "updating craft names")
    Refresh(true)
  else
    anchorFrame = nil
    M:UnregisterEvent("GET_ITEM_INFO_RECEIVED")
    panel:Dock(nil)
    M.ResetPending()
    SetWindowStatus("")
  end
end

-- From M:OnEnable (Options.lua)
function M.EnableWindow()
  CreateWindow()
  M.WatchCraftingWindow(OnCraftingUI)
end

S.AddCommand("collapse", M, "Craft Links: collapse or expand the side window", function()
  if not anchorFrame then
    M:Print("Open TSM's Crafting window first. The Craft Links list sits on its right.")
    return
  end
  M.db.global.collapsed = not M.db.global.collapsed
  Layout()
end)
