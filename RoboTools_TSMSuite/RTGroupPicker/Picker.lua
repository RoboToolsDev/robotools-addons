-- RT Group Picker: what you see. The waiting moves (a bar, or the sidebar's foot), the picker (Alt+click
-- an item), the sidebar docked beside RT Bags (your groups, drag an item onto one), and the small group
-- box while Ctrl+Alt is held over a bag or bank item. Everything it shows and changes goes through
-- RTGroupPicker.lua (the module's logic); these files never touch TSM.
-- Files, in load order: Picker.lua (this: the waiting-moves bar, the picker popup), Sidebar.lua (the sidebar),
-- Focus.lua (the hover box, and the start-up).

local _, ns = ...
local Core, M = ns.Core, ns.RTGroupPicker
local UI, Theme = Core.UI, Core.Theme
local SIZE = Theme.SIZE

-- ============================================================================
-- Waiting moves: a count and two buttons while moves are waiting. Confirm & Reload = /reload so TSM picks them
-- up; Cancel moves = undo them all. They show in one of two places, never both: the foot of the sidebar while
-- that's open beside your bags, else a small bar in the middle of the screen (so a reload is never forgotten
-- once the bags are closed). The bar can be dragged aside; it's in the middle again the next time it shows.
-- ============================================================================

local bar
-- What this file shares with Sidebar.lua, as fields of the module: M.panel (the sidebar beside the bags, a
-- UI.SidePanel), M.dockTarget (the window it docks on), M.RefreshOpenPanel() (shows the sidebar's groups and item again
-- when it's open), and the flag below
M.isReloading = false -- Confirm & Reload was clicked: whatever closes on the way must keep the waiting moves
local BAR_WIDTH, BAR_HEIGHT = SIZE.panel, 62
local BAR_EDGE = 10 -- the bar's edge to its label and buttons; also the gap between the two buttons
-- The pulse around Confirm & Reload: how far it reaches past the button, how faint and how bright it gets, and
-- how long one fade takes
local GLOW_SPREAD, GLOW_MIN_ALPHA, GLOW_MAX_ALPHA, GLOW_SECONDS = 3, 0.05, 0.6, 1.2

-- "2 TSM group moves waiting" ("changes" once a new group, or a group move, is among them)
local function WaitingText(count)
  local what = (M.NewGroupCount() > 0 or M.GroupMoveCount() > 0) and "change" or "move"
  return ("%d TSM group %s%s waiting"):format(count, what, count == 1 and "" or "s")
end

-- The label and the two buttons, in a bar-sized frame (the bar itself, and the sidebar's foot). pulseWhole =
-- the pulse goes around the whole frame (the bar), not just Confirm & Reload.
local function AddWaitingControls(frame, reloadFrame, pulseWhole)
  frame.label = Theme.Text(frame:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "title")
  frame.label:SetPoint("TOP", frame, "TOP", 0, -BAR_EDGE)
  local buttonWidth = (BAR_WIDTH - 3 * BAR_EDGE) / 2 -- two buttons side by side
  frame.confirm = UI.Button(frame, buttonWidth)
  frame.confirm:SetText("Confirm & Reload")
  frame.confirm:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", BAR_EDGE, BAR_EDGE)
  -- (reloadFrame = the bar: one of our own frames the reload may hide on its way; the sidebar's foot gives none)
  frame.confirm:SetScript("OnClick", Core.Guard(M, "reloading for TSM", function()
    M.isReloading = true
    UI.Reload(reloadFrame)
  end))
  frame.cancel = UI.Button(frame, buttonWidth)
  frame.cancel:SetText("Cancel moves")
  frame.cancel:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -BAR_EDGE, BAR_EDGE)
  frame.cancel:SetScript("OnClick", Core.Guard(M, "cancelling the waiting group moves", function()
    M.CancelPending()
    M.RefreshOpenPanel() -- (the cancelled new groups leave the tree, the item shows its old group)
  end))
  UI.AddTip(frame.confirm, "Confirm & Reload", "Reloads your UI so TSM picks up the moves. Until then TSM still "
    .. "uses the old groups (mailing, posting); reload before renaming or deleting groups in /tsm.", M)
  UI.AddTip(frame.cancel, "Cancel moves", "Puts every waiting item back in the group it was in. No reload needed: "
    .. "TSM never loaded them.", M)
  -- A slow gold pulse while it shows, so a waiting reload isn't missed: around Confirm & Reload in the sidebar's
  -- foot; around the whole bar mid-screen (a rounded ring just behind it, so its edge glows). It only runs while
  -- the frame is shown.
  local glow
  if pulseWhole then
    glow = CreateFrame("Frame", nil, frame:GetParent(), UI.BACKDROP_TEMPLATE)
    glow:SetPoint("TOPLEFT", frame, "TOPLEFT", -GLOW_SPREAD, GLOW_SPREAD)
    glow:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", GLOW_SPREAD, -GLOW_SPREAD)
    glow:SetFrameStrata(frame:GetFrameStrata())
    glow:SetFrameLevel(math.max(frame:GetFrameLevel() - 1, 0))
    UI.Box(glow, 1, "accent", false, SIZE.windowRadius + GLOW_SPREAD) -- (gold, like the header's flash)
    glow:SetShown(frame:IsShown())
    frame:HookScript("OnShow", function() glow:Show() end)
    frame:HookScript("OnHide", function() glow:Hide() end)
  else
    glow = frame:CreateTexture(nil, "BORDER")
    glow:SetPoint("TOPLEFT", frame.confirm, "TOPLEFT", -GLOW_SPREAD, GLOW_SPREAD)
    glow:SetPoint("BOTTOMRIGHT", frame.confirm, "BOTTOMRIGHT", GLOW_SPREAD, -GLOW_SPREAD)
    local function PaintGlow() glow:SetColorTexture(Theme.Color("accent")) end -- (gold, like the header's flash)
    PaintGlow()
    Theme.OnRefresh(PaintGlow)
  end
  frame.glow = glow
  local pulse = glow.CreateAnimationGroup and glow:CreateAnimationGroup()
  if pulse and pulse.CreateAnimation then
    pulse:SetLooping("BOUNCE")
    local fade = pulse:CreateAnimation("Alpha")
    fade:SetFromAlpha(GLOW_MIN_ALPHA)
    fade:SetToAlpha(GLOW_MAX_ALPHA)
    fade:SetDuration(GLOW_SECONDS)
    fade:SetSmoothing("IN_OUT")
    frame.pulse = pulse
    frame:HookScript("OnShow", function() pulse:Play() end)
    frame:HookScript("OnHide", function() pulse:Stop() end)
  end
end

-- (M.dockTarget: the window the sidebar docks on, RT Bags' while it's open; nil = none)

-- Whether the sidebar is open beside the bags right now (so the waiting moves show in its foot)
local function PanelIsOpen()
  return M.dockTarget ~= nil and not M.IsPanelCollapsed()
end

-- Which side of the bags the sidebar goes on: the left where the screen has room for it (the bags sit on the
-- right of the screen unless they were moved), else the right
local function OpensOnLeft()
  local dockTarget = M.dockTarget
  local left = dockTarget and tonumber(dockTarget.GetLeft and dockTarget:GetLeft())
  return left == nil or left >= SIZE.panel -- (the sidebar's width)
end

local function RefreshBar()
  local count = M.WaitingCount()
  if M.panel then M.panel.RefreshFoot(count) end
  if not bar then return end
  bar.label:SetText(WaitingText(count))
  local shouldShow = count > 0 and not PanelIsOpen()
  if shouldShow and not bar:IsShown() then -- (in the middle of the screen each time it comes up)
    bar:ClearAllPoints()
    bar:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
  end
  bar:SetShown(shouldShow)
end
M.PendingChanged = RefreshBar

local function CreateBar()
  bar = CreateFrame("Frame", nil, UIParent, UI.BACKDROP_TEMPLATE)
  M.bar = bar
  bar:SetSize(BAR_WIDTH, BAR_HEIGHT)
  bar:SetFrameStrata("HIGH")
  bar:EnableMouse(true)
  bar:SetMovable(true)
  bar:SetClampedToScreen(true)
  bar:RegisterForDrag("LeftButton")
  bar:SetScript("OnDragStart", bar.StartMoving)
  bar:SetScript("OnDragStop", bar.StopMovingOrSizing)
  bar:Hide()
  UI.PopupBox(bar)
  AddWaitingControls(bar, bar, true)
  RefreshBar()
end

-- The frame under the mouse (newer clients can have several: the top one)
local function MouseFocus()
  if GetMouseFoci then
    local frames = GetMouseFoci()
    return frames and frames[1]
  end
  return GetMouseFocus and GetMouseFocus()
end

-- ============================================================================
-- Placing our boxes by the item: pinned by the corner nearest the item and growing away from it, so they
-- never cover it (an item on the right of the screen, like your bags: our bottom-right corner at its
-- top-left, growing up and left). Returns the corner used, or nil when the item's spot isn't known.
-- ============================================================================

-- value if it's a number, else nil
local function AsNumber(value) return type(value) == "number" and value or nil end

-- frame = our box; owner = the item's button
function M.AnchorToItem(frame, owner)
  if type(owner) ~= "table" or not owner.GetCenter then return end
  local x, y = owner:GetCenter()
  x, y = AsNumber(x), AsNumber(y)
  if not (x and y) then return end
  local itemScale = AsNumber(owner.GetEffectiveScale and owner:GetEffectiveScale()) or 1
  local screenScale = AsNumber(UIParent.GetEffectiveScale and UIParent:GetEffectiveScale()) or 1
  local screenWidth = AsNumber(GetScreenWidth and GetScreenWidth())
  local screenHeight = AsNumber(GetScreenHeight and GetScreenHeight())
  local itemOnRight, itemOnTop = true, false -- which half of the screen the item is in (bags: bottom right)
  if screenWidth and screenHeight then
    itemOnRight = x * itemScale / screenScale > screenWidth / 2
    itemOnTop = y * itemScale / screenScale > screenHeight / 2
  end
  local ourCorner = (itemOnTop and "TOP" or "BOTTOM") .. (itemOnRight and "RIGHT" or "LEFT")
  local itemCorner = (itemOnTop and "BOTTOM" or "TOP") .. (itemOnRight and "LEFT" or "RIGHT")
  frame:ClearAllPoints()
  frame:SetPoint(ourCorner, owner, itemCorner, 0, 0)
  return ourCorner
end

-- ============================================================================
-- The picker: a TSM-style popup by the item. The item on top, then the core's TSM group tree (a search box
-- over your groups, drawn like TSM's own; the top two levels open), the item's group checked and its branch
-- in gold, Ungroup at the bottom. Never taller than the screen: the list scrolls. Click a group to move the
-- item there; it stays open on the new group. The X or a click outside closes it; so does Esc, together with
-- the bags (the game's normal Esc, so the bags and the game menu work as always); and it goes when the item it
-- opened from does (bags or bank closed).
-- ============================================================================

local PICKER_NAME = "RoboTools_RTGroupPickerWindow" -- the picker's global frame name (Esc closes windows by name)
local PICKER_WIDTH = SIZE.panel
local PICKER_MIN_WIDTH = 200 -- the narrowest its grip makes it (the item's name and the X still fit)
local PICKER_EDGE = 10 -- the picker's edge to the item's line, the tree and the Ungroup button
local PICKER_ICON_SIZE = 18 -- the item's icon, top left
local SEARCH_TOP = 50 -- the search box's top, under the item's name and its group line
local UNGROUP_ROOM = 32 -- the buttons' row under the tree: Hold, and Ungroup beside it when the item is in a group
local OPEN_LEVELS = 2 -- it opens with the top-level groups and their subgroups open (deeper ones shut)
local SCREEN_MARGIN = 40 -- however tall it's dragged, it stays this much shorter than the screen (the list scrolls)

-- The picker frame. While it's open it also carries the item it's for: picker.itemString, picker.link,
-- picker.owner (the item's button) and picker.current (the item's group path now, nil = none).
local picker

local function CreatePicker()
  picker = CreateFrame("Frame", PICKER_NAME, UIParent, UI.BACKDROP_TEMPLATE)
  M.picker = picker
  picker:SetFrameStrata("DIALOG")
  picker:SetClampedToScreen(true)
  picker:EnableMouse(true)
  -- Drag it anywhere by its edges or top line (it opens by the item again next time)
  picker:SetMovable(true)
  picker:RegisterForDrag("LeftButton")
  picker:SetScript("OnDragStart", picker.StartMoving)
  picker:SetScript("OnDragStop", picker.StopMovingOrSizing)
  picker:SetWidth(PICKER_WIDTH)
  picker:Hide()
  UI.PopupBox(picker)

  picker.icon = picker:CreateTexture(nil, "ARTWORK")
  picker.icon:SetSize(PICKER_ICON_SIZE, PICKER_ICON_SIZE)
  picker.icon:SetPoint("TOPLEFT", picker, "TOPLEFT", PICKER_EDGE, -PICKER_EDGE)
  picker.close = UI.CloseButton(picker, function() M.ClosePicker() end, M, "closing the group picker")
  picker.close:SetPoint("TOPRIGHT", picker, "TOPRIGHT", -SIZE.pad, -SIZE.pad) -- centered on the item's line
  -- (no settings button here: the only one the picker shows is the group list's TSM one)
  picker.title = Theme.Text(picker:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "title")
  picker.title:SetPoint("LEFT", picker.icon, "RIGHT", 6, 0)
  picker.title:SetPoint("RIGHT", picker.close, "LEFT", -6, 0)
  picker.title:SetJustifyH("LEFT")
  picker.title:SetWordWrap(false)
  -- Its TSM group, small and dim, under the item's name ("Not in a group" when ungrouped)
  picker.group = Theme.Text(picker:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  picker.group:SetPoint("TOPLEFT", picker.title, "BOTTOMLEFT", 0, -3)
  picker.group:SetPoint("RIGHT", picker, "RIGHT", -PICKER_EDGE, 0)
  picker.group:SetJustifyH("LEFT")
  picker.group:SetWordWrap(false)

  -- The buttons' row: Hold / Release hold (RT Hold Item), with Ungroup beside it when the item is in a group
  picker.ungroup = UI.Button(picker, PICKER_WIDTH - 2 * PICKER_EDGE)
  picker.ungroup:SetText("Ungroup")
  picker.ungroup:SetPoint("BOTTOMLEFT", picker, "BOTTOMLEFT", PICKER_EDGE, PICKER_EDGE)
  picker.ungroup:SetScript("OnClick", Core.Guard(M, "taking an item out of its TSM group", function()
    M.PickGroup(nil)
  end))
  picker.hold = UI.Button(picker, PICKER_WIDTH - 2 * PICKER_EDGE)
  picker.hold:SetPoint("BOTTOMRIGHT", picker, "BOTTOMRIGHT", -PICKER_EDGE, PICKER_EDGE)
  picker.hold:SetScript("OnClick", Core.Guard(M, "holding an item", function() M.PickHold() end))
  UI.AddTip(picker.hold, Core.Config.HOLD_NAME, "A held item is kept: never mailed, never suggested for the AH, " ..
    "the vendor or disenchanting, and shown first in your bags. Click again to release it.", M)
  -- Sizes the two buttons for the picker's width: side by side with Ungroup, else Hold alone across
  function picker.LayoutButtons(width)
    local inner = width - 2 * PICKER_EDGE
    picker.ungroup:SetShown(picker.current ~= nil)
    if picker.current then
      local half = (inner - PICKER_EDGE) / 2
      picker.ungroup:SetWidth(half)
      picker.hold:SetWidth(half)
    else
      picker.hold:SetWidth(inner)
    end
  end
  -- Hold or Release hold, for the item it's open on
  function picker.RefreshHold()
    picker.hold:SetText(Core.Hold.IsHeld(picker.itemString) and "Release hold" or "Hold item")
  end

  -- The search box and your groups: the core's TSM group tree. The picker is as tall as what the tree shows.
  -- (groupToggle: each group's eye, when another part of the Suite offers one: RT Bags' sections)
  local tree = UI.GroupTree(picker, { width = PICKER_WIDTH - 2 * PICKER_EDGE, module = M,
    context = "moving an item to a TSM group", openLevels = OPEN_LEVELS, groupToggle = true,
    onOpenTSMGroups = function() M.ClosePicker() end, -- (TSM's window takes over; the picker would sit on it)
    onPick = function(path) M.PickGroup(path) end,
    onLayout = function(treeHeight)
      picker.rows, picker.collapsed, picker.filter = picker.list.rows, picker.list.collapsed, picker.list.filter
      picker.LayoutButtons(picker.shownWidth or PICKER_WIDTH)
      picker:SetHeight(SEARCH_TOP + treeHeight + UNGROUP_ROOM + PICKER_EDGE)
    end })
  tree:SetPoint("TOPLEFT", picker, "TOPLEFT", PICKER_EDGE, -SEARCH_TOP)
  -- (the tree and its parts under the picker's own names too: picker.list is the tree)
  picker.list, picker.search, picker.rowPool = tree, tree.search, tree.rowPool
  picker.empty, picker.scroll, picker.child = tree.empty, tree.scroll, tree.child

  -- The grip: a new width, and the most the group list grows to (the picker stays as tall as what it shows).
  -- The Ungroup row counts as always there, so the list's room doesn't jump when the item leaves its group.
  local frameRoom = SEARCH_TOP + UNGROUP_ROOM + PICKER_EDGE -- the picker's height around its tree
  function picker.ApplySize(width, height)
    -- (never taller than the screen: more groups than fit scroll inside it)
    local screenHeight = UIParent.GetHeight and UIParent:GetHeight()
    if type(screenHeight) == "number" and screenHeight > 0 then
      height = math.min(height, screenHeight - SCREEN_MARGIN)
    end
    picker:SetWidth(width)
    picker.shownWidth = width
    picker.LayoutButtons(width)
    tree:Resize(width - 2 * PICKER_EDGE, height - frameRoom)
  end
  picker.grip = UI.SavedSizeGrip(picker, PICKER_NAME, { module = M, context = "resizing the group picker",
    sizes = function() return M.db.global.sizes end, apply = picker.ApplySize,
    minWidth = PICKER_MIN_WIDTH, minHeight = frameRoom + UI.GROUP_TREE_MIN_HEIGHT,
    defaultWidth = PICKER_WIDTH, defaultHeight = frameRoom + UI.GROUP_TREE_HEIGHT })

  picker:SetScript("OnHide", function()
    M.pickerOpen = false
    M:UnregisterEvent("GLOBAL_MOUSE_DOWN")
  end)
  -- The item it opened from went away (bags closed with B, the bank shut): the picker goes with it.
  -- (OnUpdate only runs while the picker is shown.)
  picker:SetScript("OnUpdate", Core.Guard(M, "closing the group picker with its bag", function(self)
    if self.owner and not self.owner:IsVisible() then M.ClosePicker() end
  end))
  -- Esc closes it like any window: the same press closes the bags too (Esc in its search box just leaves the box)
  UI.CloseOnEscape(PICKER_NAME)
end

-- Opens the picker for an item link, by the button it was clicked on (owner). With the sidebar docked beside
-- the bags, the item goes there instead (one place for groups).
function M.OpenPicker(link, owner)
  if M.ShowInPanel(link) then return end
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
  picker.itemString, picker.link, picker.owner = itemString, link, owner
  picker.current = M.CurrentGroup(itemString)
  picker.icon:SetTexture(Core.Item.Icon(itemString))
  picker.title:SetText(link)
  picker.group:SetText(M.GroupLine(itemString, picker.current))
  picker.RefreshHold()
  picker.ApplySize(picker.grip:SavedSize()) -- (at the size it was left at)
  picker.list:Open(picker.current) -- your groups as they are now: the top two levels and the item's branch open
  if not M.AnchorToItem(picker, owner) then
    picker:ClearAllPoints()
    picker:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
  end
  picker:Show()
  M.pickerOpen = true
  -- A click anywhere else closes it (the click that opened it was already down before it showed)
  M:RegisterEvent("GLOBAL_MOUSE_DOWN", function()
    if picker:IsShown() and not picker:IsMouseOver() then M.ClosePicker() end
  end, "closing the group picker")
end

-- Moves the open picker's item to path (nil = Ungroup). The picker stays open showing the new group, so a
-- misclick is one more click to fix (picking where it was cancels the move); the X, Esc or a click off it close it.
function M.PickGroup(path)
  if not (picker and picker:IsShown()) then return end
  if path ~= nil and path == picker.current then path = nil end -- (a click on the group it's in takes it out)
  M.Assign(picker.itemString, path, picker.link)
  picker.current = M.CurrentGroup(picker.itemString)
  picker.group:SetText(M.GroupLine(picker.itemString, picker.current))
  picker.list:SetCurrent(picker.current) -- (its redraw shows or hides Ungroup and fits the height)
end

-- Holds the open picker's item, or releases it. The picker stays open showing the new state (the mirror is a
-- waiting move, so its group line and the waiting-moves bar change too).
function M.PickHold()
  if not (picker and picker:IsShown()) then return end
  M.ToggleHold(picker.itemString, picker.link)
  picker.current = M.CurrentGroup(picker.itemString)
  picker.group:SetText(M.GroupLine(picker.itemString, picker.current))
  picker.RefreshHold()
  picker.list:SetCurrent(picker.current)
end

function M.ClosePicker()
  if picker then picker:Hide() end
  M.pickerOpen = false
  M:UnregisterEvent("GLOBAL_MOUSE_DOWN")
end

-- ============================================================================
-- RT Hold Item's ask: the items already in TSM's DNS group become Held (the TSM group stays as it is, nothing
-- there changes; only the Suite's own list gains items). Asked at login while it's due, `/rts hold import` any time.
-- ============================================================================

local DNS = Core.Config.DNS_GROUP
UI.Confirm("ROBOTOOLS_RTGROUPPICKER_HOLD_IMPORT", ("%%s items in your %s group will become Held. %s stays in " ..
  "TSM, nothing there changes."):format(DNS, DNS), function()
  local added = M.ImportDNS()
  M.db.global.holdImportAsks = M.HOLD_IMPORT_ASKS -- (done: no more asks)
  M:Print(("Held %d item%s from TSM's %s group."):format(added, added == 1 and "" or "s", DNS))
end, { module = M, context = "holding the items in your DNS group", accept = "Hold them", cancel = "Not now",
  dim = false })

-- Asks (or says there's nothing to ask about when it was run by hand)
---@param byHand boolean|nil
function M.AskHoldImport(byHand)
  local count = #M.DNSItems()
  if count == 0 then
    if byHand then M:Print(("Nothing to hold: every item in your %s group is held already."):format(DNS)) end
    return
  end
  if not byHand then M.CountHoldImportAsk() end
  UI.ShowConfirm("ROBOTOOLS_RTGROUPPICKER_HOLD_IMPORT", count)
end

-- /rts hold: "import" brings in the DNS group's items, "list" says how many are held
local function HoldCommand(rest)
  if (rest or ""):match("^%s*import") then
    M.AskHoldImport(true)
  else
    local count = Core.Hold.Count()
    M:Print(("%d item%s held. \"/rts hold import\" holds the items in your %s group."):format(
      count, count == 1 and " is" or "s are", DNS))
  end
end
ns.Suite.AddCommand("hold", M, "RT Hold Item: how many items are held (\"hold import\" holds your DNS group's " ..
  "items)", HoldCommand)

-- What Sidebar.lua and Focus.lua take from this file (each lists what it uses at its top, under these names)
M.pickerParts = {
  AddWaitingControls = AddWaitingControls, WaitingText = WaitingText, RefreshBar = RefreshBar,
  PanelIsOpen = PanelIsOpen, OpensOnLeft = OpensOnLeft, MouseFocus = MouseFocus, CreateBar = CreateBar,
  barHeight = BAR_HEIGHT, openLevels = OPEN_LEVELS,
}

