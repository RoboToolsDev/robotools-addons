-- Group Picker (RoboTools TSM Suite module): Alt+right-click an item and pick its TSM group from a menu of
-- your group tree. While Alt is held over a bag or bank item, its tooltip shows only the group (focus mode).
--
-- How the move works: TSM_API can read groups but not change them, so the move is written where TSM keeps
-- them, TradeSkillMasterDB["p@<profile>@userData@items"] (item string -> group path). TSM holds that same
-- table (LibTSMTypes Group.Load), so TSM saves our change, but its in-memory copy only re-reads it on load:
-- TSM sees the move after one /reload. Until then a small bar counts the waiting moves (Confirm & Reload, or
-- Cancel moves to undo them); after the
-- reload one chat line confirms what TSM picked up. Options page: GroupPicker/Options.lua.

local _, ns = ...
local Core = ns.Core
local TSM, UI, Theme = Core.TSM, Core.UI, Core.Theme

-- ============================================================================
-- Saved settings: RoboTools_TSMSuiteDB.modules.GroupPicker (account-wide: TSM groups are per TSM
-- profile, not per realm, so no profiles here)
--   schema = 1 (1: first saved settings)
--   global.pending = { [item string as written to TSM] = { to = group path or false (ungrouped),
--     from = group path or false, link = the item's link } }: moves TSM hasn't loaded yet. Checked and
--     cleared at the next login.
--   global.buttonPos = { point, x, y }: where the waiting-moves bar was dragged to (nil = top of the screen)
-- ============================================================================

local M = Core:NewModule("GroupPicker", {
  title = "Group Picker",
  description = "Alt+right-click an item to put it in a TSM group, straight from your bags.",
  schema = 1,
  migrations = {},
  profiles = false,
  defaults = { global = { pending = {} }, profile = {} },
})
ns.GroupPicker = M

local SEP = "`" -- TSM's group path separator
local MODE_KEY = "g@ @userData@ungroupedItemMode"
M.VERIFY_DELAY = 4 -- seconds after login before checking what TSM picked up (after Mail Fix's 3s setup)

-- ============================================================================
-- TSM's group data (read through TSM_API where it can, the items table directly for the write)
-- ============================================================================

-- TSM's items table for the active profile, or nil + why not (said in plain words)
function M.ItemsTable()
  if type(TradeSkillMasterDB) ~= "table" or not (TSM_API and TSM_API.GetActiveProfile) then
    return nil, "TradeSkillMaster isn't loaded."
  end
  local ok, profile = pcall(TSM_API.GetActiveProfile)
  if not ok or type(profile) ~= "string" then
    return nil, "TSM didn't say which profile is active."
  end
  local items = TradeSkillMasterDB["p@" .. profile .. "@userData@items"]
  if type(items) ~= "table" then
    return nil, "TSM's saved groups aren't where this version expects them (built for TSM 4.15). Nothing was changed."
  end
  return items
end

-- "i:9292" from "i:9292::1:12750" (pets: "p:123")
function M.BaseString(itemString)
  return type(itemString) == "string" and itemString:match("^([ip]:%d+)") or nil
end

-- The key an item is grouped under in TSM's table: its own string, or its base item's (TSM groups every
-- variant of a base item that's grouped). nil when it isn't grouped.
function M.StoredKey(itemString, items)
  if items[itemString] then return itemString end
  local base = M.BaseString(itemString)
  if base and items[base] then return base end
end

-- The key a new (ungrouped) item gets, the way TSM's Groups page adds items: its "Ungrouped item mode"
-- (TSM > Groups > Items). "specific" keeps the variant; "base" and "level" use the base item (on
-- Forever an item's level string is its base string).
function M.NewKey(itemString)
  local mode = type(TradeSkillMasterDB) == "table" and TradeSkillMasterDB[MODE_KEY] or "specific"
  if mode == "base" or mode == "level" then return M.BaseString(itemString) or itemString end
  return itemString
end

-- The item's group right now, including moves TSM hasn't loaded yet (they're in the same table)
function M.CurrentGroup(itemString)
  local items = M.ItemsTable()
  if not items then return TSM.GroupPath(itemString) end
  local key = M.StoredKey(itemString, items)
  return key and items[key] or nil
end

-- Every group path TSM has, as a set
local function GroupSet()
  local set = {}
  for _, path in ipairs(TSM.GroupPaths()) do
    if type(path) == "string" then set[path] = true end
  end
  return set
end

-- "Sell > Mats" from "Sell`Mats"
function M.FormatPath(path)
  if not path then return "Not in a group" end
  return table.concat(TSM.GroupLevels(path), " > ")
end

-- Number of moves waiting for a reload
function M.PendingCount()
  local n = 0
  for _ in pairs(M.db.global.pending) do n = n + 1 end
  return n
end

-- ============================================================================
-- The move
-- ============================================================================

local warned = false

-- One chat line per session at most when the move can't be done
local function Warn(msg)
  if warned then return end
  warned = true
  M:Print(msg)
end

-- Puts the item (TSM item string) in `path`, or takes it out of its group when path is nil. Returns true
-- when it was written. link is kept for the after-reload message.
function M.Assign(itemString, path, link)
  local items, why = M.ItemsTable()
  if not items then
    Warn(why)
    return false
  end
  if path and not GroupSet()[path] then
    Warn(("TSM has no group %s any more. Nothing was changed."):format(M.FormatPath(path)))
    return false
  end
  local key = M.StoredKey(itemString, items)
  local old = key and items[key] or nil
  if not key then
    if not path then return false end -- not grouped, nothing to take out
    key = M.NewKey(itemString)
  end
  if old == path then return false end
  items[key] = path
  -- Remember where it was before this session's first move, so moving it back cancels the move
  local pending = M.db.global.pending
  local first = pending[key] and pending[key].from
  if first == nil then first = old or false end
  if first == (path or false) then
    pending[key] = nil
  else
    pending[key] = { to = path or false, from = first, link = link }
  end
  M.UpdateBar()
  return true
end

-- ============================================================================
-- After the reload: one line saying what TSM picked up
-- ============================================================================

function M.Verify()
  local pending = M.db.global.pending
  if not next(pending) then return end
  local kept, dropped = 0, {}
  for key, move in pairs(pending) do
    local now = TSM.GroupPath(key)
    if (now or false) == move.to then
      kept = kept + 1
    else
      dropped[#dropped + 1] = move.link or key
    end
  end
  M.db.global.pending = {}
  M.UpdateBar()
  if kept > 0 then
    M:Print(("TSM picked up %d group %s."):format(kept, kept == 1 and "move" or "moves"))
  end
  if #dropped > 0 then
    table.sort(dropped)
    M:Print(("TSM didn't keep %d (its group was renamed or deleted before the reload): %s"):format(
      #dropped, table.concat(dropped, ", ")))
  end
end

-- Undoes every waiting move: each item goes back to the group it was in before (or out of groups if it
-- wasn't in one). TSM hasn't loaded them yet, so no reload is needed. An item moved again inside /tsm
-- since is left as /tsm has it. Returns how many were undone.
function M.CancelPending()
  local items = M.ItemsTable()
  local pending, n = M.db.global.pending, 0
  if items then
    for key, move in pairs(pending) do
      if (items[key] or false) == move.to then
        items[key] = move.from or nil
        n = n + 1
      end
    end
  end
  M.db.global.pending = {}
  M.UpdateBar()
  return n
end

-- ============================================================================
-- Waiting-moves bar: shows while moves are waiting. Confirm & Reload = /reload so TSM picks them up;
-- Cancel moves = undo them all. Drag it by its background to move it.
-- ============================================================================

local bar
local BAR_W, BAR_H = 280, 62

function M.UpdateBar()
  if not bar then return end
  local n = M.PendingCount()
  bar.label:SetText(("%d TSM group %s waiting"):format(n, n == 1 and "move" or "moves"))
  bar:SetShown(n > 0)
end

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
  bar.confirm = UI.Button(bar, half, 22)
  bar.confirm:SetText("Confirm & Reload")
  bar.confirm:SetPoint("BOTTOMLEFT", bar, "BOTTOMLEFT", 10, 10)
  bar.confirm:SetScript("OnClick", Core.Guard(M, "reloading for TSM", function() ReloadUI() end))
  bar.cancel = UI.Button(bar, half, 22)
  bar.cancel:SetText("Cancel moves")
  bar.cancel:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", -10, 10)
  bar.cancel:SetScript("OnClick", Core.Guard(M, "cancelling the waiting group moves", function() M.CancelPending() end))
  local function Tip(btn, lines)
    btn:HookScript("OnEnter", function(self)
      Core.Tooltip.Show(self, function(tt)
        for i, l in ipairs(lines()) do
          if i == 1 then tt:AddLine(l) else tt:AddLine(l, 1, 1, 1, true) end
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
  M.UpdateBar()
end

-- ============================================================================
-- Your TSM group tree
-- ============================================================================

-- { name, path, children = { ... } } nodes for every group, a-z at every level
function M.GroupTree()
  local root, byPath = { children = {} }, {}
  local paths = {}
  for path in pairs(GroupSet()) do paths[#paths + 1] = path end
  table.sort(paths, function(a, b) return a:lower() < b:lower() end)
  local function Node(path)
    if byPath[path] then return byPath[path] end
    local levels = TSM.GroupLevels(path)
    local node = { name = levels[#levels] or path, path = path, children = {} }
    byPath[path] = node
    local parentPath = #levels > 1 and table.concat(levels, SEP, 1, #levels - 1) or nil
    local parent = parentPath and Node(parentPath) or root
    parent.children[#parent.children + 1] = node
    return node
  end
  for _, path in ipairs(paths) do Node(path) end
  local function Sort(node)
    table.sort(node.children, function(a, b) return a.name:lower() < b.name:lower() end)
    for _, child in ipairs(node.children) do Sort(child) end
  end
  Sort(root)
  return root.children
end

-- true when path is node's own group or one of its subgroups
local function Contains(node, path)
  return path ~= nil and (path == node.path or path:sub(1, #node.path + 1) == node.path .. SEP)
end

-- The rows the picker shows: the tree without collapsed groups' subgroups, indented by depth; or, while
-- searching, every group whose name matches, flat with its full path (like TSM's own group tree).
-- { { node, depth, label }, ... }
function M.VisibleRows(tree, collapsed, filter)
  local rows = {}
  filter = strtrim(filter or ""):lower()
  local function Walk(nodes, depth)
    for _, node in ipairs(nodes) do
      if filter ~= "" then
        if node.name:lower():find(filter, 1, true) then
          rows[#rows + 1] = { node = node, depth = 0, label = M.FormatPath(node.path) }
        end
        Walk(node.children, depth + 1)
      else
        rows[#rows + 1] = { node = node, depth = depth, label = node.name }
        if not collapsed[node.path] then Walk(node.children, depth + 1) end
      end
    end
  end
  Walk(tree, 0)
  return rows
end

-- Groups that start collapsed: every one with subgroups, except the branch holding the item's group
function M.StartCollapsed(tree, current)
  local collapsed = {}
  local function Walk(nodes)
    for _, node in ipairs(nodes) do
      if #node.children > 0 then
        if not Contains(node, current) then collapsed[node.path] = true end
        Walk(node.children)
      end
    end
  end
  Walk(tree)
  return collapsed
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

-- TSM's icon sheet (LibTSMApp Config/TexturePacks.lua, 14x14 icons): used from TSM's folder, never copied
local ICON_FILE = "Interface\\Addons\\TradeSkillMaster\\Media\\IconPack.tga"
local ICONS = {
  caretDown = { 40, 54, 160, 174 }, caretRight = { 40, 54, 176, 190 }, check = { 40, 54, 208, 222 },
  close = { 56, 70, 144, 158 }, search = { 236, 250, 72, 86 },
}
M.ICONS = ICONS
local ROW_H, INDENT, EXPANDER_W = 24, 13, 16 -- TSM's GroupTree
local PICKER_W, LIST_MAX = 280, 14 * ROW_H

local function SetIcon(tex, name, role)
  local c = ICONS[name]
  tex:SetTexture(ICON_FILE)
  tex:SetTexCoord(c[1] / 256, c[2] / 256, c[3] / 256, c[4] / 256)
  tex:SetSize(14, 14)
  tex:SetVertexColor(Theme.Color(role or "text"))
  tex.icon = name
end

local picker

local function PickerRow(i)
  local row = picker.rowPool[i]
  if row then return row end
  row = CreateFrame("Button", nil, picker.child)
  row:SetSize(PICKER_W - 30, ROW_H)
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
  f.close:SetSize(14, 14)
  f.close:SetPoint("TOPRIGHT", f, "TOPRIGHT", -10, -12)
  f.close.tex = f.close:CreateTexture(nil, "ARTWORK")
  f.close.tex:SetPoint("CENTER")
  SetIcon(f.close.tex, "close", "textDim")
  f.close:SetScript("OnEnter", function(self) self.tex:SetVertexColor(Theme.Color("text")) end)
  f.close:SetScript("OnLeave", function(self) self.tex:SetVertexColor(Theme.Color("textDim")) end)
  f.close:SetScript("OnClick", function() M.ClosePicker() end)
  f.title = Theme.Text(f:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "title")
  f.title:SetPoint("LEFT", f.icon, "RIGHT", 6, 0)
  f.title:SetPoint("RIGHT", f.close, "LEFT", -6, 0)
  f.title:SetJustifyH("LEFT")
  f.title:SetWordWrap(false)

  -- Search, like TSM's: a rounded box with its search icon
  local search = CreateFrame("EditBox", nil, f, UI.BACKDROP_TEMPLATE)
  f.search = search
  search:SetHeight(24)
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
  search:SetScript("OnEscapePressed", function() M.ClosePicker() end)
  search:SetScript("OnEnterPressed", Core.Guard(M, "picking the first matching group", function()
    local first = f.rows and f.rows[1]
    if first then M.PickGroup(first.node.path) end
  end))

  -- The tree
  f.scroll, f.child = UI.ScrollList(f, PICKER_W - 30)
  f.scroll:SetPoint("TOPLEFT", search, "BOTTOMLEFT", 0, -6)
  f.scroll:SetWidth(PICKER_W - 30) -- leaves room on the right for the scrollbar
  f.empty = Theme.Text(f.child:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  f.empty:SetPoint("TOPLEFT", f.child, "TOPLEFT", 4, -6)
  f.empty:SetWidth(PICKER_W - 40)
  f.empty:SetJustifyH("LEFT")

  f.ungroup = UI.Button(f, PICKER_W - 20, 22)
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
    Theme.Text(row.text, Contains(r.node, f.current) and "header" or "text")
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
  f:SetHeight(36 + 24 + 6 + listH + (f.current and 32 or 0) + 10)
end

function M.OpenPicker(link, owner)
  local itemString = TSM.ItemString(link)
  if not itemString then return end
  local items, why = M.ItemsTable()
  if not items then
    Warn(why)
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

local function ItemID(link)
  return type(link) == "string" and link:match("item:(%d+)") or nil
end

-- The bag and slot a button stands for: Blizzard's bag buttons have GetBagID; Baganator's and older ones
-- sit in a frame whose ID is the bag
local function ButtonBagSlot(owner)
  if type(owner) ~= "table" or not owner.GetID then return end
  local bag
  if owner.GetBagID then bag = owner:GetBagID() end
  if bag == nil and owner.GetParent then
    local parent = owner:GetParent()
    bag = type(parent) == "table" and parent.GetID and parent:GetID() or nil
  end
  local slot = owner:GetID()
  if type(bag) == "number" and type(slot) == "number" then return bag, slot end
end

-- Whether the tooltip shows an item in your bags or bank, and how we could tell (for /robotools groupdebug).
-- Clients differ in what they hand tooltips, so three ways: the item's GUID, the tooltip's getter, or the
-- button under it being a bag / bank slot that holds this very item.
local function BagItemCheck(tooltip, data, link)
  if type(data) == "table" and data.guid and C_Item and C_Item.GetItemLocation then
    local loc = C_Item.GetItemLocation(data.guid)
    if loc and loc.IsBagAndSlot and loc:IsBagAndSlot() then return true, "item GUID is in a bag slot" end
  end
  local info = tooltip.processingInfo
  if type(info) ~= "table" and tooltip.GetPrimaryTooltipInfo then info = tooltip:GetPrimaryTooltipInfo() end
  if type(info) == "table" and info.getterName == "GetBagItem" then return true, "tooltip getter is GetBagItem" end
  local owner = tooltip.GetOwner and tooltip:GetOwner()
  local ok, bag, slot = pcall(ButtonBagSlot, owner)
  if ok and bag and C_Container and C_Container.GetContainerItemLink then
    local held = C_Container.GetContainerItemLink(bag, slot)
    if held and ItemID(held) == ItemID(link) then
      return true, ("the button is bag %d slot %d"):format(bag, slot)
    end
    return false, ("the button is bag %d slot %d, which holds %s"):format(bag, slot, tostring(held))
  end
  return false, ("not a bag item (getter %s, no GUID match, owner isn't a bag slot)"):format(
    type(info) == "table" and tostring(info.getterName) or "unknown")
end
M.BagItemCheck = BagItemCheck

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
  local itemString = TSM.ItemString(link)
  if not itemString then return end
  if not focus then CreateFocus() end
  local current = M.CurrentGroup(itemString)
  local items = M.ItemsTable()
  local key = items and M.StoredKey(itemString, items)
  local move = key and M.db.global.pending[key]
    or (not key and M.db.global.pending[M.NewKey(itemString)]) or nil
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

local debug = false -- /robotools groupdebug: one chat line per Alt-hover saying what was decided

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
  local isBag, why = BagItemCheck(tooltip, data, link)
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
  M:Print(debug and "debug on: Alt-hover items to see what Group Picker decides. /robotools groupdebug again to stop."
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
-- Start up
-- ============================================================================

-- Added at load time, so a turned-off module's command can still say it's off
ns.Suite.AddCommand("groupdebug", M, "Group Picker: say in chat why Alt-hover shows the group box or not (again = off)",
  function() M.ToggleDebug() end)

function M:OnEnable()
  M.CreateOptions()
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
  if next(M.db.global.pending) then
    -- TSM loads its groups during login; give it a moment, then say what it picked up
    C_Timer.After(M.VERIFY_DELAY, Core.Guard(M, "checking the group moves TSM picked up", M.Verify))
  end
end
