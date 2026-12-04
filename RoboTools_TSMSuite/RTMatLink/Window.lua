-- RT Mat Link: the side window on TSM's Crafting window. One row per queued craft: hover previews the message,
-- click puts it in the chat box. Everything it shows comes from RTMatLink.lua (the module's logic).

local _, ns = ...
local Core, M, S = ns.Core, ns.RTMatLink, ns.Suite
local UI, Tooltip, Theme = Core.UI, Core.Tooltip, Core.Theme
local SIZE = Theme.SIZE

local PANEL_WIDTH, ROW_HEIGHT = SIZE.panel, SIZE.row
local LIST_WIDTH = UI.ListWidth(PANEL_WIDTH)
local STATUS_HEIGHT = 28 -- the status line at the bottom: room for two lines
local LIST_BOTTOM = STATUS_HEIGHT + SIZE.pad + 4 -- the list stops this far above the window's bottom edge
local QUEUE_CHECK_SECONDS = 0.5 -- how often the queue is checked for changes while the window shows

local panel, win, body, scroll, child, emptyText, statusText -- panel = the side panel (Core.UI.SidePanel)
local rows = {}
local anchorFrame -- TSM's Crafting window while it's open
-- The queue as of the last refresh, as text ("r:1=3,r:2=1"); a change resets the pending parts and redraws
local queueSignature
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
local function AddPreview(tooltip, craft, single, cache)
  local mode = single and "1x" or "queued"
  local parts, why = cache[mode], nil
  if not parts then
    parts, why = M.BuildMessage(craft, single)
    cache[mode] = parts
  end
  if not parts then
    tooltip:AddLine(why == "loading" and "Loading item info..." or "No materials found.", Theme.Color("textDim"))
    return
  end
  Tooltip.AddWrapped(tooltip, parts[1])
  if #parts > 1 then
    tooltip:AddLine(("(%d parts: click again for each)"):format(#parts), Theme.Color("textDim"))
  end
end

-- Previews what a click would do right now: the queued amount, or 1x while Shift is held.
-- Redrawn when Shift is pressed or released, and when item info arrives.
local function BuildRowTooltip(tooltip, row)
  local craft = row.craft
  local single = IsShiftKeyDown()
  local _, _, chatLabel = M.CurrentChat()
  tooltip:AddLine(M.CraftLabel(craft) .. " x" .. (single and 1 or craft.quantity)) -- x1 while Shift is held
  Tooltip.AddWrapped(tooltip, "Preview of message (" .. (chatLabel or "?") .. "):", "accent")
  AddPreview(tooltip, craft, single, row.preview)
  tooltip:AddLine(" ")
  Tooltip.AddWrapped(tooltip,
    single and "Release shift for total queued materials" or "Hold shift for single craft materials", "textDim")
end

-- The index-th row, made the first time it's needed and reused after
local function CraftRow(index)
  if rows[index] then return rows[index] end
  local row = UI.ListRow(child, LIST_WIDTH, ROW_HEIGHT, { inset = 2, highlight = true, module = M })
  row:SetScript("OnClick", Core.Guard(M, "putting a craft's mats in the chat box", function(self)
    if self.craft then SetWindowStatus(M.LinkFor(self.craft.recipe, IsShiftKeyDown())) end
  end))
  row.onEnter = function(self)
    self.preview = {} -- fresh message on every hover
    Tooltip.Show(self, function(tooltip) BuildRowTooltip(tooltip, self) end,
      { modifier = true, items = true, module = M, context = "previewing a craft's message" })
  end
  row.onLeave = Tooltip.Hide
  rows[index] = row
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
  local signatureParts = {}
  for index, craft in ipairs(queue) do signatureParts[index] = craft.recipe .. "=" .. craft.quantity end
  local signature = table.concat(signatureParts, ",")
  if signature ~= queueSignature then -- queue changed: start any multi-part message over
    queueSignature = signature
    M.ResetPending()
    SetWindowStatus("")
  elseif not force and not labelsDirty then
    return
  end
  labelsDirty = false

  local listHeight = 0
  for index, craft in ipairs(queue) do
    local row = CraftRow(index)
    row.craft = craft
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", child, "TOPLEFT", 0, -listHeight)
    row.icon:SetTexture(M.CraftIcon(craft))
    row.text:SetText(M.CraftLabel(craft))
    row.count:SetText("x" .. craft.quantity)
    row:Show()
    listHeight = listHeight + ROW_HEIGHT
  end
  for index = #queue + 1, #rows do rows[index]:Hide() end
  UI.SetListHeight(scroll, child, listHeight)
  emptyText:SetText(#queue == 0 and "The crafting queue is empty." or "")
  Layout()
end
M.Refresh = function() Refresh(true) end

local function CreateWindow()
  panel = UI.SidePanel({
    name = "RT Mat Link",
    frameName = "RoboTools_RTMatLinkPanel",
    module = M,
    width = PANEL_WIDTH,
    collapsed = function() return M.db.global.collapsed end,
    setCollapsed = function(collapsed) M.db.global.collapsed = collapsed end,
    openOptions = function() M.OpenOptions() end,
  })
  win, body = panel.win, panel.body

  local title = Theme.Text(body:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "title")
  title:SetPoint("TOPLEFT", SIZE.pad, -SIZE.pad)
  title:SetText("RT Mat Link")

  -- Fixed width + word wrap so it wraps instead of cutting off with "..."; the list starts below it
  local hint = Theme.Text(body:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  hint:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -4)
  hint:SetWidth(PANEL_WIDTH - 2 * SIZE.pad)
  hint:SetJustifyH("LEFT")
  hint:SetWordWrap(true)
  if hint.SetMaxLines then hint:SetMaxLines(0) end -- 0 = no limit
  hint:SetText("Left-click: Link mats for the queued amount.\nShift-Left-click: Link mats for single craft.")

  scroll, child = UI.ScrollList(body, LIST_WIDTH)
  scroll:SetPoint("TOPLEFT", hint, "BOTTOMLEFT", 0, -SIZE.pad)
  scroll:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -SIZE.gutter, LIST_BOTTOM)

  emptyText = Theme.Text(body:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  emptyText:SetPoint("TOPLEFT", scroll, "TOPLEFT", 4, -4)

  statusText = Theme.Text(body:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall"), "header")
  statusText:SetPoint("BOTTOMLEFT", SIZE.pad, SIZE.pad)
  statusText:SetPoint("BOTTOMRIGHT", -SIZE.pad, SIZE.pad)
  statusText:SetHeight(STATUS_HEIGHT)
  statusText:SetWordWrap(true)
  statusText:SetJustifyH("LEFT")
  statusText:SetJustifyV("BOTTOM")

  UI.Throttle(win, QUEUE_CHECK_SECONDS, function() Refresh(false) end, M, "updating the craft list")
  -- (the window's parts, for anything outside this file that needs to look at them)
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

-- From M:OnEnable (RTMatLink.lua)
function M.EnableWindow()
  CreateWindow()
  M.WatchCraftingWindow(OnCraftingUI)
end

local function CollapseWindow()
  if not anchorFrame then
    M:Print("Open TSM's Crafting window first. The RT Mat Link list sits on its right.")
    return
  end
  M.db.global.collapsed = not M.db.global.collapsed
  Layout()
end
-- Old name, works but isn't listed: the side window's collapse button does the same
S.AddCommand("collapse", M, "RT Mat Link: collapse or expand the side window", CollapseWindow, true)
