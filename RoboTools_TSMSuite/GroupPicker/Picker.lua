-- Group Picker: what you see. The waiting-moves bar, the picker (Alt+right-click an item), and the small group
-- box while Alt is held over a bag or bank item. Everything it shows and changes goes through GroupPicker.lua
-- (the module's logic); this file never touches TSM.

local _, ns = ...
local Core, M = ns.Core, ns.GroupPicker
local UI, Theme = Core.UI, Core.Theme
local SIZE = Theme.SIZE

-- ============================================================================
-- Waiting-moves bar: shows while moves are waiting. Confirm & Reload = /reload so TSM picks them up;
-- Cancel moves = undo them all. Drag it by its background to move it.
-- ============================================================================

local bar
local BAR_W, BAR_H = SIZE.panel, 62

local function UpdateBar()
  if not bar then return end
  local n = M.PendingCount()
  bar.label:SetText(("%d TSM group %s waiting"):format(n, n == 1 and "move" or "moves"))
  bar:SetShown(n > 0)
end
M.PendingChanged = UpdateBar

local function PlaceBar()
  local pos = M.db.global.buttonPos
  bar:ClearAllPoints()
  if type(pos) == "table" and type(pos[1]) == "string" then
    bar:SetPoint(pos[1], UIParent, pos[1], tonumber(pos[2]) or 0, tonumber(pos[3]) or 0)
  else
    bar:SetPoint("TOP", UIParent, "TOP", 0, -110)
  end
end

local function CreateBar()
  bar = CreateFrame("Frame", nil, UIParent, UI.BACKDROP_TEMPLATE)
  M.bar = bar
  bar:SetSize(BAR_W, BAR_H)
  bar:SetFrameStrata("HIGH")
  bar:EnableMouse(true)
  bar:SetMovable(true)
  bar:SetClampedToScreen(true)
  bar:RegisterForDrag("LeftButton")
  bar:SetScript("OnDragStart", bar.StartMoving)
  bar:SetScript("OnDragStop", Core.Guard(M, "moving the waiting-moves bar", function(self)
    self:StopMovingOrSizing()
    local point, _, _, x, y = self:GetPoint(1)
    M.db.global.buttonPos = { point, x, y }
  end))
  UI.Box(bar, 0.95, "bg", "border", 6)
  bar.label = Theme.Text(bar:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "title")
  bar.label:SetPoint("TOP", bar, "TOP", 0, -10)
  local half = (BAR_W - 30) / 2
  bar.confirm = UI.Button(bar, half)
  bar.confirm:SetText("Confirm & Reload")
  bar.confirm:SetPoint("BOTTOMLEFT", bar, "BOTTOMLEFT", 10, 10)
  bar.confirm:SetScript("OnClick", Core.Guard(M, "reloading for TSM", function() ReloadUI() end))
  bar.cancel = UI.Button(bar, half)
  bar.cancel:SetText("Cancel moves")
  bar.cancel:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", -10, 10)
  bar.cancel:SetScript("OnClick", Core.Guard(M, "cancelling the waiting group moves", function() M.CancelPending() end))
  local function Tip(btn, lines)
    btn:HookScript("OnEnter", function(self)
      Core.Tooltip.Show(self, function(tt)
        local r, g, b = Theme.Color("text")
        for i, l in ipairs(lines()) do
          if i == 1 then tt:AddLine(l, Theme.Color("accent")) else tt:AddLine(l, r, g, b, true) end
        end
      end, { module = M })
    end)
    btn:HookScript("OnLeave", function() Core.Tooltip.Hide() end)
  end
  Tip(bar.confirm, function()
    return { "Confirm & Reload", "Reloads your UI so TSM picks up the moves. Until then TSM still uses the old "
      .. "groups (mailing, posting); reload before renaming or deleting groups in /tsm." }
  end)
  Tip(bar.cancel, function()
    return { "Cancel moves", "Puts every waiting item back in the group it was in. No reload needed: TSM never "
      .. "loaded them." }
  end)
  PlaceBar()
  UpdateBar()
end

local function MouseFocus()
  if GetMouseFoci then
    local foci = GetMouseFoci()
    return foci and foci[1]
  end
  return GetMouseFocus and GetMouseFocus()
end

-- ============================================================================
-- Placing our boxes by the item: pinned by the corner nearest the item and growing away from it, so they
-- never cover it (an item on the right of the screen, like your bags: our bottom-right corner at its
-- top-left, growing up and left). Returns the corner used, or nil when the item's spot isn't known.
-- ============================================================================

local function Num(v) return type(v) == "number" and v or nil end

function M.AnchorToItem(f, owner)
  if type(owner) ~= "table" or not owner.GetCenter then return end
  local x, y = owner:GetCenter()
  x, y = Num(x), Num(y)
  if not (x and y) then return end
  local scale = Num(owner.GetEffectiveScale and owner:GetEffectiveScale()) or 1
  local uiScale = Num(UIParent.GetEffectiveScale and UIParent:GetEffectiveScale()) or 1
  local w, h = Num(GetScreenWidth and GetScreenWidth()), Num(GetScreenHeight and GetScreenHeight())
  local right, top = true, false
  if w and h then
    right = x * scale / uiScale > w / 2
    top = y * scale / uiScale > h / 2
  end
  local corner = (top and "TOP" or "BOTTOM") .. (right and "RIGHT" or "LEFT")
  local itemCorner = (top and "BOTTOM" or "TOP") .. (right and "LEFT" or "RIGHT")
  f:ClearAllPoints()
  f:SetPoint(corner, owner, itemCorner, 0, 0)
  return corner
end

-- ============================================================================
-- The picker: a TSM-style popup by the item. The item on top, a search box, your TSM group tree drawn like
-- TSM's own (24px rows, 13px indents, its carets and checkmark), the item's group checked and its branch in
-- gold, Ungroup at the bottom. Click a group to move the item there. Esc, the X or a click outside closes it.
-- ============================================================================

M.ICONS = UI.ICONS -- TSM's icons come from the core (tinted in the theme)
local SetIcon = UI.SetIcon
local ROW_H, INDENT, EXPANDER_W = SIZE.tsmRow, 13, 16 -- TSM's GroupTree
local PICKER_W, LIST_MAX = SIZE.panel, 14 * SIZE.tsmRow
local LIST_W = PICKER_W - 30 -- the tree, with room on the right for the scrollbar

local picker

local function PickerRow(i)
  local row = picker.rowPool[i]
  if row then return row end
  row = CreateFrame("Button", nil, picker.child)
  row:SetSize(LIST_W, ROW_H)
  row.hl = row:CreateTexture(nil, "BACKGROUND")
  row.hl:SetAllPoints()
  row.hl:Hide()
  row.expander = CreateFrame("Button", nil, row)
  row.expander:SetSize(EXPANDER_W, ROW_H)
  row.expander.row = row
  row.expander.tex = row.expander:CreateTexture(nil, "ARTWORK")
  row.expander.tex:SetPoint("CENTER")
  row.check = row:CreateTexture(nil, "ARTWORK")
  row.check:SetPoint("RIGHT", row, "RIGHT", -6, 0)
  SetIcon(row.check, "check", "accent")
  row.text = Theme.Text(row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
  row.text:SetJustifyH("LEFT")
  row.text:SetWordWrap(false)
  row:SetScript("OnEnter", function(self)
    self.hl:SetColorTexture(Theme.Color("boxHigh"))
    self.hl:Show()
  end)
  row:SetScript("OnLeave", function(self) self.hl:Hide() end)
  row:SetScript("OnClick", Core.Guard(M, "moving an item to a TSM group", function(self)
    M.PickGroup(self.node.path)
  end))
  row.expander:SetScript("OnClick", Core.Guard(M, "opening a group in the picker", function(self)
    local path = self.row.node.path
    picker.collapsed[path] = not picker.collapsed[path] or nil
    M.RefreshPicker()
  end))
  picker.rowPool[i] = row
  return row
end

local function CreatePicker()
  local f = CreateFrame("Frame", "RoboToolsGroupPicker", UIParent, UI.BACKDROP_TEMPLATE)
  picker, M.picker = f, f
  f:SetFrameStrata("DIALOG")
  f:SetClampedToScreen(true)
  f:EnableMouse(true)
  f:SetWidth(PICKER_W)
  f:Hide()
  f.rowPool = {}
  UI.Box(f, 0.97, "bg", "border", 6)
  if UISpecialFrames then table.insert(UISpecialFrames, "RoboToolsGroupPicker") end -- Esc closes it

  f.icon = f:CreateTexture(nil, "ARTWORK")
  f.icon:SetSize(18, 18)
  f.icon:SetPoint("TOPLEFT", f, "TOPLEFT", 10, -10)
  f.close = CreateFrame("Button", nil, f)
  f.close:SetSize(SIZE.icon, SIZE.icon)
  f.close:SetPoint("TOPRIGHT", f, "TOPRIGHT", -10, -12)
  f.close.tex = f.close:CreateTexture(nil, "ARTWORK")
  f.close.tex:SetPoint("CENTER")
  SetIcon(f.close.tex, "close", "textDim")
  f.close:SetScript("OnEnter", function(self) self.tex:SetVertexColor(Theme.Color("text")) end)
  f.close:SetScript("OnLeave", function(self) self.tex:SetVertexColor(Theme.Color("textDim")) end)
  f.close:SetScript("OnClick", Core.Guard(M, "closing the group picker", function() M.ClosePicker() end))
  f.title = Theme.Text(f:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "title")
  f.title:SetPoint("LEFT", f.icon, "RIGHT", 6, 0)
  f.title:SetPoint("RIGHT", f.close, "LEFT", -6, 0)
  f.title:SetJustifyH("LEFT")
  f.title:SetWordWrap(false)

  -- Search, like TSM's: a rounded box with its search icon
  local search = CreateFrame("EditBox", nil, f, UI.BACKDROP_TEMPLATE)
  f.search = search
  search:SetHeight(SIZE.tsmRow)
  search:SetPoint("TOPLEFT", f, "TOPLEFT", 10, -36)
  search:SetPoint("TOPRIGHT", f, "TOPRIGHT", -10, -36)
  search:SetAutoFocus(false) -- typing only goes here after you click it, so movement keys keep working
  UI.Box(search, 1, "box", "border", 4)
  local font = Theme.Font("text")
  if font then search:SetFontObject(font) end
  search:SetTextColor(Theme.Color("text"))
  search:SetTextInsets(24, 8, 0, 0)
  search.icon = search:CreateTexture(nil, "ARTWORK")
  search.icon:SetPoint("LEFT", search, "LEFT", 6, 0)
  SetIcon(search.icon, "search", "textDim")
  search.hint = Theme.Text(search:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  search.hint:SetPoint("LEFT", search, "LEFT", 24, 0)
  search.hint:SetText("Search groups")
  search:SetScript("OnTextChanged", Core.Guard(M, "searching your groups", function(self)
    local text = self:GetText() or ""
    self.hint:SetShown(text == "")
    f.filter = text
    M.RefreshPicker()
  end))
  search:SetScript("OnEscapePressed", Core.Guard(M, "closing the group picker", function() M.ClosePicker() end))
  search:SetScript("OnEnterPressed", Core.Guard(M, "picking the first matching group", function()
    local first = f.rows and f.rows[1]
    if first then M.PickGroup(first.node.path) end
  end))

  -- The tree
  f.scroll, f.child = UI.ScrollList(f, LIST_W)
  f.scroll:SetPoint("TOPLEFT", search, "BOTTOMLEFT", 0, -6)
  f.scroll:SetWidth(LIST_W) -- leaves room on the right for the scrollbar
  f.empty = Theme.Text(f.child:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  f.empty:SetPoint("TOPLEFT", f.child, "TOPLEFT", 4, -6)
  f.empty:SetWidth(PICKER_W - 40)
  f.empty:SetJustifyH("LEFT")

  f.ungroup = UI.Button(f, PICKER_W - 20)
  f.ungroup:SetText("Ungroup")
  f.ungroup:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 10, 10)
  f.ungroup:SetScript("OnClick", Core.Guard(M, "taking an item out of its TSM group", function() M.PickGroup(nil) end))

  f:SetScript("OnHide", function()
    M.menuOpen = false
    M:UnregisterEvent("GLOBAL_MOUSE_DOWN")
  end)
end

-- Redraws the tree for the current search and open / closed groups
function M.RefreshPicker()
  local f = picker
  local rows = M.VisibleRows(f.tree, f.collapsed, f.filter)
  f.rows = rows
  local searching = strtrim(f.filter or "") ~= ""
  for i, r in ipairs(rows) do
    local row = PickerRow(i)
    row.node = r.node
    local indent = 4 + r.depth * INDENT
    local hasKids = #r.node.children > 0 and not searching
    row.expander:ClearAllPoints()
    row.expander:SetPoint("LEFT", row, "LEFT", indent, 0)
    row.expander:SetShown(hasKids)
    if hasKids then SetIcon(row.expander.tex, f.collapsed[r.node.path] and "caretRight" or "caretDown", "textDim") end
    row.text:ClearAllPoints()
    row.text:SetPoint("LEFT", row, "LEFT", indent + EXPANDER_W + 2, 0)
    row.text:SetPoint("RIGHT", row.check, "LEFT", -4, 0)
    row.text:SetText(r.label)
    local isCurrent = r.node.path == f.current
    -- The item's group and the groups above it in gold (TSM's accent), the rest in its text color
    Theme.Text(row.text, M.Contains(r.node, f.current) and "header" or "text")
    row.check:SetShown(isCurrent)
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", f.child, "TOPLEFT", 0, -(i - 1) * ROW_H)
    row:Show()
  end
  for i = #rows + 1, #f.rowPool do f.rowPool[i]:Hide() end
  local empty = ""
  if #rows == 0 then
    empty = #f.tree == 0 and "No TSM groups yet. Make some in /tsm > Groups." or "No groups match."
  end
  f.empty:SetText(empty)
  local listH = math.min(math.max(#rows, 1) * ROW_H, LIST_MAX)
  f.scroll:SetHeight(listH)
  UI.SetListHeight(f.scroll, f.child, #rows * ROW_H)
  f.ungroup:SetShown(f.current ~= nil)
  f:SetHeight(36 + SIZE.tsmRow + 6 + listH + (f.current and 32 or 0) + 10)
end

function M.OpenPicker(link, owner)
  local itemString = M.ItemString(link)
  if not itemString then return end
  local items, why = M.ItemsTable()
  if not items then
    M.Warn(why)
    return
  end
  if not picker then CreatePicker() end
  M.HideFocus()
  Theme.Refresh() -- picks up a TSM theme switch
  local f = picker
  f.itemString, f.link = itemString, link
  f.current = M.CurrentGroup(itemString)
  f.tree = M.GroupTree()
  f.collapsed = M.StartCollapsed(f.tree, f.current)
  f.filter = ""
  f.search:SetText("")
  f.search.hint:Show()
  f.icon:SetTexture(Core.Item.Icon(itemString))
  f.title:SetText(link)
  M.RefreshPicker()
  if not M.AnchorToItem(f, owner) then
    f:ClearAllPoints()
    f:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
  end
  f:Show()
  M.menuOpen = true
  -- A click anywhere else closes it (the click that opened it was already down before it showed)
  M:RegisterEvent("GLOBAL_MOUSE_DOWN", function()
    if f:IsShown() and not f:IsMouseOver() then M.ClosePicker() end
  end, "closing the group picker")
end

-- Moves the open picker's item to path (nil = Ungroup) and closes the picker
function M.PickGroup(path)
  local f = picker
  if not (f and f:IsShown()) then return end
  M.Assign(f.itemString, path, f.link)
  M.ClosePicker()
end

function M.ClosePicker()
  if picker then picker:Hide() end
  M.menuOpen = false
  M:UnregisterEvent("GLOBAL_MOUSE_DOWN")
end

-- Alt + right button only; plain clicks and other modifiers are left alone
local function OnModifiedClick(link)
  if type(link) ~= "string" or not link:match("item:%d+") then return end
  if not (IsAltKeyDown and IsAltKeyDown()) then return end
  if (IsShiftKeyDown and IsShiftKeyDown()) or (IsControlKeyDown and IsControlKeyDown()) then return end
  if not (GetMouseButtonClicked and GetMouseButtonClicked() == "RightButton") then return end
  M.OpenPicker(link, MouseFocus())
end
M.OnModifiedClick = OnModifiedClick

-- ============================================================================
-- Focus mode: Alt held over a bag or bank item = a small tooltip with only its TSM group. GameTooltip
-- stays up underneath at alpha 0 (so its owner and hide logic keep working) and comes back when Alt is
-- let go. Our tooltip is a plain frame, not a GameTooltip, so other addons' tooltip hooks can't add lines.
-- ============================================================================

local focus -- our frame
local focusLink

local function CreateFocus()
  focus = CreateFrame("Frame", nil, UIParent, UI.BACKDROP_TEMPLATE)
  focus:SetFrameStrata("TOOLTIP")
  focus:SetSize(220, 70)
  focus:Hide()
  focus.icon = focus:CreateTexture(nil, "ARTWORK")
  focus.icon:SetSize(16, 16)
  focus.icon:SetPoint("TOPLEFT", 10, -10)
  focus.name = Theme.Text(focus:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "title")
  focus.name:SetPoint("LEFT", focus.icon, "RIGHT", 6, 0)
  focus.name:SetJustifyH("LEFT")
  focus.group = Theme.Text(focus:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
  focus.group:SetPoint("TOPLEFT", focus.icon, "BOTTOMLEFT", 0, -8)
  focus.group:SetJustifyH("LEFT")
  focus.note = Theme.Text(focus:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  focus.note:SetPoint("TOPLEFT", focus.group, "BOTTOMLEFT", 0, -4)
  focus.note:SetJustifyH("LEFT")
  focus.hint = Theme.Text(focus:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  focus.hint:SetJustifyH("LEFT")
  UI.Box(focus, 0.95, "bg", "border", 6)
  focus:SetScript("OnUpdate", Core.Guard(M, "keeping the group box up", function() M.FocusOnUpdate() end))
  M.focus = focus
end

local focusSig -- what the box shows now, so the client's tooltip refreshes (~5 a second) don't redo it

-- Fills and shows our tooltip for the item GameTooltip is showing
local function ShowFocus(link)
  local itemString = M.ItemString(link)
  if not itemString then return end
  if not focus then CreateFocus() end
  local current = M.CurrentGroup(itemString)
  local move = M.PendingMove(itemString)
  GameTooltip:SetAlpha(0)
  local sig = table.concat({ link, tostring(current), tostring(move and move.from) }, "\001")
  if focus:IsShown() and focusSig == sig then return end -- same item, same group: nothing to redraw
  if not focus:IsShown() then Theme.Refresh() end -- picks up a TSM theme switch, once per hover
  focusLink, focusSig = link, sig
  focus.icon:SetTexture(Core.Item.Icon(itemString))
  focus.name:SetText(link) -- a link shows as the item's name in its quality color
  focus.group:SetText("TSM group: " .. M.FormatPath(current))
  if move then
    focus.note:SetText(("Was %s. TSM picks this up after a reload."):format(M.FormatPath(move.from or nil)))
  else
    focus.note:SetText("")
  end
  focus.hint:ClearAllPoints()
  focus.hint:SetPoint("TOPLEFT", move and focus.note or focus.group, "BOTTOMLEFT", 0, -6)
  focus.hint:SetText("Right-click to change its group")
  local function Width(fs) return tonumber(fs:GetStringWidth()) or 0 end
  local w = math.max(Width(focus.name), Width(focus.group), Width(focus.note), Width(focus.hint))
  focus:SetSize(math.max(180, w + 42), move and 84 or 66)
  -- By the item (its corner nearest the item), not where the much taller normal tooltip starts
  if not M.AnchorToItem(focus, GameTooltip.GetOwner and GameTooltip:GetOwner()) then
    focus:ClearAllPoints()
    focus:SetPoint("BOTTOMRIGHT", GameTooltip, "BOTTOMRIGHT", 0, 0)
  end
  focus:Show()
  GameTooltip:SetAlpha(0)
end

function M.HideFocus()
  focusLink, focusSig = nil, nil
  if focus then focus:Hide() end
  if GameTooltip and GameTooltip.SetAlpha then GameTooltip:SetAlpha(1) end
end

M.IsFocusShown = function() return focus ~= nil and focus:IsShown() end

local debug = false -- /robotools dev group: one chat line per Alt-hover saying what was decided

local function Debug(msg)
  if debug then M:Print("debug: " .. msg) end
end

-- TooltipDataProcessor post-call for item tooltips: take over while Alt is held on a bag / bank item
local function OnItemTooltip(tooltip, data)
  if tooltip ~= GameTooltip then return end
  local alt = IsAltKeyDown and IsAltKeyDown()
  if not alt or M.menuOpen then
    if focusLink then M.HideFocus() end
    return
  end
  local link
  if TooltipUtil and TooltipUtil.GetDisplayedItem then link = select(2, TooltipUtil.GetDisplayedItem(tooltip)) end
  if not link and tooltip.GetItem then link = select(2, tooltip:GetItem()) end
  if type(link) ~= "string" then
    Debug("Alt held, but the tooltip has no item link")
    return
  end
  local isBag, why = M.BagItemCheck(tooltip, data, link)
  Debug(("%s: %s -> %s"):format(link, why, isBag and "showing the group" or "normal tooltip"))
  if not isBag then
    if focusLink then M.HideFocus() end
    return
  end
  ShowFocus(link)
end
M.OnItemTooltip = OnItemTooltip

-- While our box is up: keep the normal tooltip invisible (in case anything sets its alpha back), and
-- drop out as soon as it hides or Alt is let go (in case the key event was missed)
local function FocusOnUpdate()
  if not GameTooltip:IsShown() then
    M.HideFocus()
  elseif not (IsAltKeyDown and IsAltKeyDown()) then
    M.HideFocus()
    if GameTooltip.RefreshData then GameTooltip:RefreshData() end
  elseif GameTooltip.GetAlpha and (tonumber(GameTooltip:GetAlpha()) or 0) > 0 then
    GameTooltip:SetAlpha(0)
  end
end
M.FocusOnUpdate = FocusOnUpdate

function M.ToggleDebug()
  debug = not debug
  M:Print(debug and "debug on: Alt-hover items to see what Group Picker decides. /robotools dev group again to stop."
    or "debug off.")
end

local function OnModifierChanged(_, key)
  if type(key) ~= "string" or not key:find("ALT") then return end
  if not (GameTooltip and GameTooltip:IsShown()) then return end
  if not (IsAltKeyDown and IsAltKeyDown()) then M.HideFocus() end
  -- Re-run the tooltip: with Alt down we take over, without it the normal tooltip comes back
  if GameTooltip.RefreshData then GameTooltip:RefreshData() end
end

-- ============================================================================
-- Start up (from M:OnEnable in GroupPicker.lua)
-- ============================================================================

-- Added at load time, so a turned-off module's command can still say it's off
ns.Suite.AddDevCommand("group", M, "Group Picker: say in chat why Alt-hover shows the group box or not (again = off)",
  function() M.ToggleDebug() end)

function M.EnableUI()
  CreateBar()
  if hooksecurefunc then
    hooksecurefunc("HandleModifiedItemClick", Core.Guard(M, "opening the group menu", OnModifiedClick))
  end
  local onTooltip = Core.Guard(M, "showing an item's TSM group", OnItemTooltip)
  if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, onTooltip)
  end
  if GameTooltip and GameTooltip.HookScript then
    GameTooltip:HookScript("OnHide", Core.Guard(M, "hiding an item's TSM group", function() M.HideFocus() end))
    -- The client redraws an item tooltip several times a second, which can make it visible again. Hooked
    -- into the tooltip's own OnShow / OnUpdate, it's hidden again in the same frame, before it's drawn.
    local keepHidden = Core.Guard(M, "keeping the normal tooltip hidden", function()
      if focusLink and (tonumber(GameTooltip:GetAlpha()) or 0) > 0 then GameTooltip:SetAlpha(0) end
    end)
    GameTooltip:HookScript("OnShow", keepHidden)
    GameTooltip:HookScript("OnUpdate", keepHidden)
  end
  M:RegisterEvent("MODIFIER_STATE_CHANGED", OnModifierChanged, "switching the item tooltip for Alt")
end
