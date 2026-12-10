-- RT Group Picker: what you see. The waiting moves (the sidebar's foot), the picker popup (M.OpenPicker:
-- no bag click opens it any more) and the sidebar docked beside RT Bags (your folders, drag an item onto one).
-- Everything it shows and changes goes through RTGroupPicker.lua (the module's logic); these files never touch TSM.
-- Files, in load order: Picker.lua (this: the waiting-moves controls, the picker popup), Sidebar.lua (the sidebar, and
-- the start-up). (The hover box that showed an item's group over Ctrl+Alt was replaced by the core's RT Dev Tooltip,
-- Core/UI/DevTooltip.lua.)

local _, ns = ...
local Core, M = ns.Core, ns.RTGroupPicker
local UI, Theme = Core.UI, Core.Theme
local SIZE = Theme.SIZE

-- ============================================================================
-- Waiting changes (ADR 0024): the footer's title, a count per kind and two buttons while RoboTools' own edits wait
-- (or one of its groups needs repairing). Sync = write them into TSM and reload; Cancel = throw them away. They show
-- in one place: the foot of the sidebar while that's open beside your bags, RT Bags' bottom row while it's shut.
-- With the bags closed they don't show at all (alpha call T25 N11: the small bar that floated mid-screen is gone).
-- ============================================================================

-- What this file shares with Sidebar.lua, as fields of the module: M.panel (the sidebar beside the bags, a
-- UI.SidePanel), M.dockTarget (the window it docks on), M.RefreshOpenPanel() (shows the sidebar's groups and item again
-- when it's open), and the flag below
M.isReloading = false -- Sync was clicked: whatever closes on the way must keep the waiting moves
local FOOT_WIDTH, FOOT_HEIGHT = SIZE.panel, 62 -- the footer; its height with a one-line label
local FOOT_EDGE = 10 -- the footer's edge to its label and buttons; also the gap between the two buttons
local FOOT_LABEL_LINE = 14 -- one line of the label: every line past the first makes the footer that much taller
-- The pulse around Sync: how far it reaches past the button, how faint and how bright it gets, and
-- how long one fade takes
local GLOW_SPREAD, GLOW_MIN_ALPHA, GLOW_MAX_ALPHA, GLOW_SECONDS = 3, 0.05, 0.6, 1.2

-- "2 TSM group moves waiting" ("changes" once anything but item moves is among them: a new group, a group move,
-- rename or delete, a Do Not Sell group's operations)
local function WaitingText(count)
  local what = M.PendingCount() < count and "change" or "move"
  return ("%d TSM group %s%s waiting"):format(count, what, count == 1 and "" or "s")
end

-- The label and the two buttons, Sync and Cancel (ADR 0024 point 3), in a bar-sized frame (the
-- sidebar's foot)
local function AddWaitingControls(frame)
  frame.label = Theme.Text(frame:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "title")
  frame.label:SetPoint("TOP", frame, "TOP", 0, -FOOT_EDGE)
  frame.label:SetWidth(FOOT_WIDTH - 2 * FOOT_EDGE)
  frame.label:SetJustifyH("LEFT")
  local buttonWidth = (FOOT_WIDTH - 3 * FOOT_EDGE) / 2 -- two buttons side by side
  frame.confirm = UI.Button(frame, buttonWidth)
  frame.confirm:SetText("Sync")
  frame.confirm:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", FOOT_EDGE, FOOT_EDGE)
  frame.confirm:SetScript("OnClick", Core.Guard(M, "syncing TSM and RoboTools", function() Core.Sync.Sync() end))
  frame.cancel = UI.Button(frame, buttonWidth)
  frame.cancel:SetText("Cancel")
  frame.cancel:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -FOOT_EDGE, FOOT_EDGE)
  frame.cancel:SetScript("OnClick", Core.Guard(M, "cancelling the waiting changes", function()
    Core.Sync.Cancel()
    M.RefreshOpenPanel() -- (the cancelled new groups leave the tree, the item shows its old group)
  end))
  UI.AddTip(frame.confirm, "Sync", "Writes your changes into TSM (backed up first), then reloads your UI. The only " ..
    "time RoboTools changes TSM.", M)
  UI.AddTip(frame.cancel, "Cancel", "Throws your waiting changes away. TSM stays as it is; no reload.", M)
  -- A slow gold pulse around Sync while the foot shows, so a waiting reload isn't missed. It only runs while the
  -- frame is shown.
  local glow = frame:CreateTexture(nil, "BORDER")
  glow:SetPoint("TOPLEFT", frame.confirm, "TOPLEFT", -GLOW_SPREAD, GLOW_SPREAD)
  glow:SetPoint("BOTTOMRIGHT", frame.confirm, "BOTTOMRIGHT", GLOW_SPREAD, -GLOW_SPREAD)
  local function PaintGlow() glow:SetColorTexture(Theme.Color("accent")) end -- (gold, like the header's flash)
  PaintGlow()
  Theme.OnRefresh(PaintGlow)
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

-- A footer frame fitted to its text: the label, then the buttons under it. line = what the footer says
-- (Core.Sync.FooterLine: the title and a count per kind), asked once by the caller; nil = the plain count. Shows the
-- Cancel button only while something waits (a repair alone has nothing to cancel).
local function FitFoot(frame, count, line)
  frame.label:SetText(line or WaitingText(count))
  local labelHeight = tonumber(frame.label:GetStringHeight()) or 0
  frame:SetHeight(math.max(FOOT_HEIGHT, labelHeight + FOOT_HEIGHT - FOOT_LABEL_LINE))
  frame.cancel:SetShown(count > 0)
end

-- The waiting changes show only with the bags (Robot, alpha call T25 N11): the sidebar's foot while it's open, RT
-- Bags' bottom row while it's shut. With the bags closed nothing floats on screen; they show again when the bags open.
local function RefreshWaiting()
  if M.panel then M.panel.RefreshFoot(M.WaitingCount()) end
end
M.PendingChanged = RefreshWaiting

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
local UNGROUP_ROOM = 32 -- the buttons' row under the tree: Ungroup and the DNS button
local OPEN_LEVELS = 0 -- it opens with every group shut: only the top-level groups show (Robot, UAT 1zb r3)
local SCREEN_MARGIN = 40 -- however tall it's dragged, it stays this much shorter than the screen (the list scrolls)

-- The picker frame. While it's open it also carries the item it's for: picker.itemString, picker.link,
-- picker.owner (the item's button) and picker.current (the item's group path now, nil = none).
local picker

-- The item's line across the top: its icon, its name and the close X, and under the name its TSM group
local function AddPickerItemLine()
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
end

-- The row under the tree: Ungroup, across the picker. (No Do Not Sell button: an item gets that from Blizzard or
-- from its group.)
local function AddUngroupButton()
  picker.ungroup = UI.Button(picker, PICKER_WIDTH - 2 * PICKER_EDGE)
  picker.ungroup:SetText("Ungroup")
  picker.ungroup:SetPoint("BOTTOMLEFT", picker, "BOTTOMLEFT", PICKER_EDGE, PICKER_EDGE)
  picker.ungroup:SetScript("OnClick", Core.Guard(M, "taking an item out of its TSM group", function()
    M.PickGroup(nil)
  end))
  -- Sizes the button for the picker's width. Ungroup is always there: on an item in no group it says so in chat
  -- (a missing button read like no way to take an item out)
  function picker.LayoutButtons(width)
    picker.ungroup:SetWidth(width - 2 * PICKER_EDGE)
  end
end

-- The search box and your groups: the core's TSM group tree. The picker is as tall as what the tree shows.
-- (groupToggle: each group's eye, when another part of the Suite offers one: RT Bags' sections)
local function AddPickerTree()
  local tree = UI.GroupTree(picker, { width = PICKER_WIDTH - 2 * PICKER_EDGE, module = M,
    context = "moving an item to a TSM group", openLevels = OPEN_LEVELS, groupToggle = true,
    onOpenTSMGroups = function() M.ClosePicker() end, -- (TSM's window takes over; the picker would sit on it)
    onPick = function(path) M.PickGroup(path) end,
    rowFields = M.GroupDevFields,
    onLayout = function(treeHeight)
      picker.rows, picker.collapsed, picker.filter = picker.list.rows, picker.list.collapsed, picker.list.filter
      picker.LayoutButtons(picker.shownWidth or PICKER_WIDTH)
      picker:SetHeight(SEARCH_TOP + treeHeight + UNGROUP_ROOM + PICKER_EDGE)
    end })
  tree:SetPoint("TOPLEFT", picker, "TOPLEFT", PICKER_EDGE, -SEARCH_TOP)
  -- (the tree and its parts under the picker's own names too: picker.list is the tree)
  picker.list, picker.search, picker.rowPool = tree, tree.search, tree.rowPool
  picker.empty, picker.scroll, picker.child = tree.empty, tree.scroll, tree.child
end

-- The grip: a new width, and the most the group list grows to (the picker stays as tall as what it shows).
-- The Ungroup row counts as always there, so the list's room doesn't jump when the item leaves its group.
local function AddPickerGrip()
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
    picker.list:Resize(width - 2 * PICKER_EDGE, height - frameRoom)
  end
  picker.grip = UI.SavedSizeGrip(picker, PICKER_NAME, { module = M, context = "resizing the group picker",
    sizes = function() return M.db.global.sizes end, apply = picker.ApplySize,
    minWidth = PICKER_MIN_WIDTH, minHeight = frameRoom + UI.GROUP_TREE_MIN_HEIGHT,
    defaultWidth = PICKER_WIDTH, defaultHeight = frameRoom + UI.GROUP_TREE_HEIGHT })
end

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
  AddPickerItemLine()
  AddUngroupButton()
  AddPickerTree()
  AddPickerGrip()

  picker:SetScript("OnHide", function()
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
  local canMove, why = M.CanMoveItems()
  if not canMove then
    M.Warn(why)
    return
  end
  if not picker then CreatePicker() end
  Theme.Refresh() -- picks up a TSM theme switch
  picker.itemString, picker.link, picker.owner = itemString, link, owner
  picker.current = M.CurrentGroup(itemString)
  picker.icon:SetTexture(Core.Item.Icon(itemString))
  picker.title:SetText(link)
  picker.group:SetText(M.GroupLine(itemString, picker.current))
  picker.ApplySize(picker.grip:SavedSize()) -- (at the size it was left at)
  picker.list:Open(picker.current) -- your groups as they are now: the top two levels and the item's branch open
  if not M.AnchorToItem(picker, owner) then
    picker:ClearAllPoints()
    picker:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
  end
  picker:Show()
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
  if path == nil and picker.current == nil then -- (Ungroup on an item in no group: say so, it isn't a missing button)
    M:Print(M.NO_GROUP_LINE:format(picker.link or picker.itemString))
    return
  end
  M.Assign(picker.itemString, path, picker.link)
  picker.current = M.CurrentGroup(picker.itemString)
  picker.group:SetText(M.GroupLine(picker.itemString, picker.current))
  picker.list:SetCurrent(picker.current) -- (its redraw shows or hides Ungroup and fits the height)
end

function M.ClosePicker()
  if picker then picker:Hide() end
  M:UnregisterEvent("GLOBAL_MOUSE_DOWN")
end

-- What Sidebar.lua takes from this file (it lists what it uses at its top, under these names)
M.pickerParts = {
  AddWaitingControls = AddWaitingControls, WaitingText = WaitingText, RefreshWaiting = RefreshWaiting,
  FitFoot = FitFoot, PanelIsOpen = PanelIsOpen, OpensOnLeft = OpensOnLeft,
  footHeight = FOOT_HEIGHT, openLevels = OPEN_LEVELS,
}

