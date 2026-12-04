-- Group Picker: what you see. The waiting moves (a bar, or the sidebar's foot), the picker (Ctrl+Alt+right-click
-- an item), the sidebar docked beside RoboTools Bags (your groups, drag an item onto one), and the small group
-- box while Ctrl+Alt is held over a bag or bank item. Everything it shows and changes goes through
-- GroupPicker.lua (the module's logic); this file never touches TSM.

local _, ns = ...
local Core, M = ns.Core, ns.GroupPicker
local UI, Theme = Core.UI, Core.Theme
local SIZE = Theme.SIZE

-- ============================================================================
-- Waiting moves: a count and two buttons while moves are waiting. Confirm & Reload = /reload so TSM picks them
-- up; Cancel moves = undo them all. They show in one of two places, never both: the foot of the sidebar while
-- that's open beside your bags, else a small bar in the middle of the screen (so a reload is never forgotten
-- once the bags are closed). The bar can be dragged aside; it's in the middle again the next time it shows.
-- ============================================================================

local bar
local panel -- the sidebar beside the bags (a UI.SidePanel; made in CreatePanel, below)
local RedrawOpenPanel -- redraws the sidebar's groups and item when it's open (set with the sidebar, below)
local isReloading = false -- Confirm & Reload was clicked: whatever closes on the way must keep the waiting moves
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
    isReloading = true
    UI.Reload(reloadFrame)
  end))
  frame.cancel = UI.Button(frame, buttonWidth)
  frame.cancel:SetText("Cancel moves")
  frame.cancel:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -BAR_EDGE, BAR_EDGE)
  frame.cancel:SetScript("OnClick", Core.Guard(M, "cancelling the waiting group moves", function()
    M.CancelPending()
    RedrawOpenPanel() -- (the cancelled new groups leave the tree, the item shows its old group)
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

-- The window the sidebar docks on (RoboTools Bags', while it's open; nil = none)
local dockTarget

-- Whether the sidebar is open beside the bags right now (so the waiting moves show in its foot)
local function PanelIsOpen()
  return dockTarget ~= nil and not M.IsPanelCollapsed()
end

-- Which side of the bags the sidebar goes on: the left where the screen has room for it (the bags sit on the
-- right of the screen unless they were moved), else the right
local function OpensOnLeft()
  local left = dockTarget and tonumber(dockTarget.GetLeft and dockTarget:GetLeft())
  return left == nil or left >= SIZE.panel -- (the sidebar's width)
end

local function RefreshBar()
  local count = M.WaitingCount()
  if panel then panel.RefreshFoot(count) end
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

local PICKER_NAME = "RoboToolsGroupPicker" -- the picker's global frame name (Esc closes windows by name)
local PICKER_WIDTH = SIZE.panel
local PICKER_MIN_WIDTH = 200 -- the narrowest its grip makes it (the item's name and the X still fit)
local PICKER_EDGE = 10 -- the picker's edge to the item's line, the tree and the Ungroup button
local PICKER_ICON_SIZE = 18 -- the item's icon, top left
local PICKER_GEAR_SIZE = 20 -- the settings gear, left of the X
local SEARCH_TOP = 50 -- the search box's top, under the item's name and its group line
local UNGROUP_ROOM = 32 -- the Ungroup button's row, when the item is in a group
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
  -- The settings gear, left of the X (like RoboTools Bags' top row): Group Picker's page
  picker.settings = UI.IconButton(picker, PICKER_GEAR_SIZE, "configure", "Settings", "Open Group Picker's settings.", M)
  picker.settings:SetPoint("RIGHT", picker.close, "LEFT", -4, 0)
  picker.settings:SetScript("OnClick", Core.Guard(M, "opening Group Picker's settings", function()
    M.ClosePicker()
    M.OpenOptions()
  end))
  picker.title = Theme.Text(picker:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "title")
  picker.title:SetPoint("LEFT", picker.icon, "RIGHT", 6, 0)
  picker.title:SetPoint("RIGHT", picker.settings, "LEFT", -6, 0)
  picker.title:SetJustifyH("LEFT")
  picker.title:SetWordWrap(false)
  -- Its TSM group, small and dim, under the item's name ("Not in a group" when ungrouped)
  picker.group = Theme.Text(picker:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  picker.group:SetPoint("TOPLEFT", picker.title, "BOTTOMLEFT", 0, -3)
  picker.group:SetPoint("RIGHT", picker, "RIGHT", -PICKER_EDGE, 0)
  picker.group:SetJustifyH("LEFT")
  picker.group:SetWordWrap(false)

  picker.ungroup = UI.Button(picker, PICKER_WIDTH - 2 * PICKER_EDGE)
  picker.ungroup:SetText("Ungroup")
  picker.ungroup:SetPoint("BOTTOMLEFT", picker, "BOTTOMLEFT", PICKER_EDGE, PICKER_EDGE)
  picker.ungroup:SetScript("OnClick", Core.Guard(M, "taking an item out of its TSM group", function()
    M.PickGroup(nil)
  end))

  -- The search box and your groups: the core's TSM group tree. The picker is as tall as what the tree shows.
  -- (groupToggle: each group's eye, when another part of the Suite offers one: RoboTools Bags' sections)
  local tree = UI.GroupTree(picker, { width = PICKER_WIDTH - 2 * PICKER_EDGE, module = M,
    context = "moving an item to a TSM group", openLevels = OPEN_LEVELS, groupToggle = true,
    onOpenTSMGroups = function() M.ClosePicker() end, -- (TSM's window takes over; the picker would sit on it)
    onPick = function(path) M.PickGroup(path) end,
    onLayout = function(treeHeight)
      picker.rows, picker.collapsed, picker.filter = picker.list.rows, picker.list.collapsed, picker.list.filter
      picker.ungroup:SetShown(picker.current ~= nil)
      picker:SetHeight(SEARCH_TOP + treeHeight + (picker.current and UNGROUP_ROOM or 0) + PICKER_EDGE)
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
    picker.ungroup:SetWidth(width - 2 * PICKER_EDGE)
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

function M.ClosePicker()
  if picker then picker:Hide() end
  M.pickerOpen = false
  M:UnregisterEvent("GLOBAL_MOUSE_DOWN")
end

-- ============================================================================
-- The sidebar: your TSM groups beside your bags. A side panel (the core's, like Mail Fix's and Craft Links')
-- docked on RoboTools Bags' window while that's open. The bags offer their window through the core
-- (UI.OnDockWindow), so the two modules never call each other. It sits flush against the bags, and only shows
-- once the bags' Groups button opens it (that button, or its own arrow, shuts it again).
-- Open: the core's group tree with each group's eye (which groups show as sections in the bags). Items get
-- their group here: drag one from the bags onto a group (or click the item, then the group), or
-- Ctrl+Alt+right-click it and click a group. Ungroup, under the tree, takes an item out of its group the same
-- ways. The waiting moves sit in its foot.
-- Under the groups: the parts of the bags that aren't groups (Suggest and its flags, Quest, Keys, Other), as
-- rows another module offers through the core (UI.sectionList: RoboTools Bags'). Each has the same eye, and a
-- right-click renames it, so everything the bags show is named and switched in this one place.
-- Where there's no bags window to dock on (another bag addon, RoboTools Bags off), the picker above is used.
-- While it's docked the panel also carries the item it's working on: panel.itemString, panel.link and
-- panel.current (that item's group path now, nil = none).
-- ============================================================================

local DOCK_NAME = "bags" -- the window it docks on, as RoboTools Bags names it for the core
local PANEL_WIDTH = SIZE.panel
local PANEL_EDGE = 10 -- the sidebar's edge to what's in it
local PANEL_ICON_SIZE, PANEL_ICON_GAP = 18, 6 -- the picked item's icon, left in the title strip, and its gap
-- The tree's top: right under the title strip, so its search row is level with the bags' search row
local PANEL_TREE_TOP = SIZE.windowTitle
-- The least the tree keeps: its search box, the note under it and a few rows
local PANEL_TREE_LEAST = UI.GROUP_TREE_MIN_HEIGHT + UI.GROUP_TREE_NOTE_ROOM
local PANEL_UNGROUP_ROOM = 32 -- the Ungroup button's row, under the tree (and the Undo button's, while it shows)
local PANEL_START_HEIGHT = 400 -- its height until the window it's docked on says its own
local PANEL_TITLE, PANEL_HINT = "TSM Groups", "Drag an item onto a group."
local PANEL_FLASH_ALPHA, PANEL_FLASH_SECONDS = 0.5, 0.8 -- the flash behind the title strip when a new item lands
local LIST_TITLE_HEIGHT, LIST_GAP = 18, 10 -- the section list's heading, and the room above it (the draggable strip)
local LIST_INDENT = 13 -- a row under another (a flag under Suggest), like a subgroup in the tree
local TEXT_POPUP_NAME = "RoboToolsGroupsTextPopup" -- the popup that asks for a name (Esc closes windows by name)
-- The least height the sidebar needs: its title strip, a few groups, the section list, the buttons and the
-- waiting moves. On bags shorter than that (a new character's) it keeps this height instead of the bags'.
local PANEL_MIN_HEIGHT = 470

-- Shut until the player opens it with the Groups button (saved: false = open)
function M.IsPanelCollapsed()
  return M.db.global.panelCollapsed ~= false
end

-- Asks for one line of text (a section's new name, a new group's name) in the core's own small popup, made the
-- first time it's needed. onAccept(text) gets what was typed.
local function AskText(title, text, onAccept)
  if not M.textPopup then
    M.textPopup = UI.TextPopup(TEXT_POPUP_NAME, { module = M, context = "taking a name typed in the sidebar",
      window = function() return panel and panel.win end })
  end
  M.textPopup:Ask(title, text, onAccept)
end

-- Renaming a row of the section list (an empty name puts the row's own name back)
local function AskSectionName(key, label)
  AskText(("Name for %s in your bags"):format(label), label, function(name)
    local sectionList = UI.sectionList
    if not sectionList then return end
    Core.SafeCall(sectionList.module, "renaming a section of your bags", sectionList.rename, key, name)
    if panel and panel.RefreshSectionList then panel.RefreshSectionList() end
  end)
end

-- The group "+ New group" makes its group inside: the item's group while the sidebar is on an item, else the
-- group picked in the tree with a click, else none ("", the top level: an item in no group, or in an equipment
-- set only, has no group to go inside)
local function NewGroupParent()
  local picked = panel and ((panel.itemString and panel.current) or panel.selected)
  return M.NewGroupParent(picked)
end

-- "+ New group": asks for its name the same way, saying where it goes
local function AskNewGroupName()
  local parent = NewGroupParent()
  local title = parent == "" and "New group at the top level" or ("New group inside %s"):format(M.FormatPath(parent))
  AskText(title, "", function(name) M.CreateNewGroup(name, parent) end)
end

-- The title strip (the item it's working on, with its icon, or the sidebar's name) and the note under the search
-- box (that item's group, or what the sidebar is for)
local function RefreshPanelItem()
  local hasItem = panel.itemString ~= nil
  panel.current = hasItem and M.CurrentGroup(panel.itemString) or nil
  if hasItem then panel.selected = nil end -- (an item picked: its own group is what a new group goes in)
  panel.icon:SetShown(hasItem)
  if hasItem then panel.icon:SetTexture(Core.Item.Icon(panel.itemString)) end
  -- (centered like the bags' name; with the icon on the left, the same room is kept on the right)
  local edgeRoom = PANEL_EDGE + (hasItem and (PANEL_ICON_SIZE + PANEL_ICON_GAP) or 0)
  UI.PlaceWindowTitle(panel.title, panel.body, edgeRoom, edgeRoom)
  panel.title:SetText(hasItem and panel.link or PANEL_TITLE)
  panel.note:SetText(hasItem and M.GroupLine(panel.itemString, panel.current) or PANEL_HINT)
end

-- The room the group tree and the section list share (the line between them is LIST_GAP of it), and the least
-- each keeps while that line is dragged: the tree its search box and a few rows, the list its heading and two rows
local splitSpace = 0
local function ListLeast() return LIST_TITLE_HEIGHT + UI.SPLIT_MIN_ROWS * SIZE.tsmRow end

-- How tall the section list is: all of it (its heading and every row) until the player drags the line, then
-- wherever they put it (empty room under the rows is fine, like the mail boxes); never so tall the tree is under
-- its least
local function ListHeight()
  local list = panel.sectionList
  if not list:IsShown() then return 0 end
  local wanted = list.height
  local share = M.db.global.panelSplit
  local height = share and (splitSpace - UI.SplitTop(share, splitSpace, PANEL_TREE_LEAST, ListLeast()))
    or wanted
  return math.max(math.min(height, splitSpace - PANEL_TREE_LEAST), math.min(ListLeast(), wanted))
end

-- Fits the tree between the lines on top and what's under it: the section list (scrolling when the player gave
-- it less room than its rows need), the Ungroup row and, while it shows, the waiting moves' foot
local function LayoutPanel()
  local height = tonumber(panel.win.GetHeight and panel.win:GetHeight()) or 0
  if height <= 0 then height = PANEL_START_HEIGHT end
  local footRoom = panel.foot:IsShown() and BAR_HEIGHT or 0
  local undoRoom = panel.undo:IsShown() and PANEL_UNGROUP_ROOM or 0 -- (its row sits right above the foot)
  panel.undo:ClearAllPoints()
  panel.undo:SetPoint("BOTTOMLEFT", panel.body, "BOTTOMLEFT", PANEL_EDGE, PANEL_EDGE + footRoom)
  panel.ungroup:ClearAllPoints()
  panel.ungroup:SetPoint("BOTTOMLEFT", panel.body, "BOTTOMLEFT", PANEL_EDGE, PANEL_EDGE + footRoom + undoRoom)
  local room = height - PANEL_TREE_TOP - PANEL_UNGROUP_ROOM - undoRoom - footRoom - PANEL_EDGE
  splitSpace = room - LIST_GAP
  local listHeight = ListHeight()
  panel.sectionList.givenHeight = listHeight
  panel.sectionList:ClearAllPoints()
  panel.sectionList:SetPoint("BOTTOMLEFT", panel.ungroup, "TOPLEFT", 0, LIST_GAP)
  panel.sectionList:SetHeight(math.max(listHeight, 1))
  local scroll = panel.sectionList.scroll
  UI.SetListHeight(scroll, panel.sectionList.child, scroll.contentHeight or 0) -- (the scrollbar, for the new room)
  -- (the line sits in the gap right above the list)
  if panel.split then
    panel.split:ClearAllPoints()
    panel.split:SetPoint("BOTTOMLEFT", panel.sectionList, "TOPLEFT", 0, 0)
    panel.split:SetWidth(PANEL_WIDTH - 2 * PANEL_EDGE)
    panel.split:SetHeight(LIST_GAP)
    panel.split:SetShown(panel.sectionList:IsShown())
  end
  panel.tree:Resize(PANEL_WIDTH - 2 * PANEL_EDGE, room - (listHeight > 0 and (listHeight + LIST_GAP) or 0))
end

-- A short flash behind the two top lines: the sidebar is on another item now (it fades out on its own, and
-- nothing keeps running once it's gone)
local function FlashPanelItem()
  local flash = panel.flash
  flash.secondsLeft = PANEL_FLASH_SECONDS
  flash.fill:SetAlpha(PANEL_FLASH_ALPHA)
  flash.fill:Show()
  flash:Show() -- (its OnUpdate, which fades the fill, only runs while it's shown)
end

-- Moves an item to path (nil = out of its group) from the sidebar, which then shows that item and its new group
local function PanelAssign(itemString, link, path)
  if not itemString then return end
  local isNewItem = itemString ~= panel.itemString
  M.Assign(itemString, path, link)
  panel.itemString, panel.link = itemString, link
  UI.SetPickedItem(link) -- (anything that follows the picked item, like the Item Logic Editor's test item)
  RefreshPanelItem()
  panel.tree:SetCurrent(panel.current)
  if isNewItem then FlashPanelItem() end
end

-- A group dragged onto another group, or onto the top level (toParent = ""): it waits for the reload like a move
-- (its groups keep their eyes), and the sidebar shows where it went.
local function PanelMoveGroup(from, toParent)
  -- Every group in it keeps its eye (the bags' switch for it, when RoboTools Bags offers one): read before the
  -- move, put on the new paths after it
  local toggle = UI.groupToggle
  local eyes = {}
  if toggle then
    for _, path in ipairs(M.GroupsUnder(from)) do
      eyes[path] = Core.SafeCall(toggle.module, "checking a group's switch", toggle.isOn, path) and true or false
    end
  end
  -- Which groups the tree has shut: the same ones are shut after it (the moved branch's keep theirs)
  local shut = {}
  for path, isShut in pairs(panel.tree.collapsed) do shut[path] = isShut end
  local newPath, why = M.MoveGroup(from, toParent)
  if not newPath then
    M:Print(why)
    return
  end
  for path, wasOn in pairs(eyes) do
    local movedPath = M.MovedGroupPath(path, from, newPath)
    Core.SafeCall(toggle.module, "keeping a moved group's switch", function()
      if (toggle.isOn(movedPath) and true or false) ~= wasOn then toggle.set(movedPath, wasOn) end
    end)
  end
  if panel.selected then panel.selected = M.MovedGroupPath(panel.selected, from, newPath) end
  RefreshPanelItem()
  panel.tree:Open(newPath) -- (your groups again)
  local collapsed = {}
  for path, isShut in pairs(shut) do collapsed[M.MovedGroupPath(path, from, newPath)] = isShut end
  -- (the groups it landed in are open, so it's there to see)
  for _, parent in ipairs(M.GroupsAbove(newPath)) do collapsed[parent] = nil end
  panel.tree.collapsed = collapsed
  panel.tree:SetCurrent(panel.current or panel.selected)
  LayoutPanel()
end

-- The sidebar was just opened: your groups as they are now (the item's branch open), and the section list
local function OpenPanelTree()
  RefreshPanelItem()
  panel.RefreshFoot(M.WaitingCount())
  panel.sectionList.Refresh()
  panel.tree:Open(panel.current or panel.selected)
  LayoutPanel()
end

RedrawOpenPanel = function()
  if panel and PanelIsOpen() then OpenPanelTree() end
end

-- "+ New group": makes a group inside `parent` (the top level when left out; it waits for the reload, like a move) and,
-- when the sidebar is on an item, puts that item in it. Its eye is on, so it shows in the bags wherever it is.
-- Says why in chat when the name won't do. Returns the new group's path, or nil.
function M.CreateNewGroup(name, parent)
  local path, why = M.NewGroup(name, parent)
  if not path then
    M:Print(why)
    return nil
  end
  local toggle = UI.groupToggle
  if toggle then
    Core.SafeCall(toggle.module, "showing a new group in your bags", function()
      if not toggle.isOn(path) then toggle.set(path, true) end
    end)
  end
  if panel and PanelIsOpen() then
    panel.tree:Open(path) -- (your groups again, the new one's branch open)
    if panel.itemString then
      PanelAssign(panel.itemString, panel.link, path)
    else
      panel.tree:SetCurrent(nil)
    end
    LayoutPanel()
  end
  return path
end

-- The section list: a heading, then one row per part of the bags that isn't a group (as UI.sectionList gives
-- them), each with the group tree's eye and its name. A right-click on a row renames it.
local LIST_SCROLLBAR_ROOM = 10 -- the list's right edge, for the thin scrollbar (like the group tree's)
local LOGIC_BUTTON_WIDTH = 42 -- the Logic button on a flag's row
local ROW_TIP_GAP = 4 -- between the sidebar's edge and a row's tooltip

-- Where a row's tooltip goes: off the sidebar, on the side away from the bags, level with the row, so it never
-- covers the rows or their thin scrollbar (a tooltip at the cursor did)
local function PlaceBesidePanel(tooltip, row)
  tooltip:ClearAllPoints()
  tooltip:SetPoint("TOPLEFT", row, "TOPRIGHT", ROW_TIP_GAP, 0)
  local win = panel and panel.win
  if not win then return end
  local rowLeft, rowRight = tonumber(row:GetLeft()), tonumber(row:GetRight())
  local winLeft, winRight = tonumber(win:GetLeft()), tonumber(win:GetRight())
  if not (rowLeft and rowRight and winLeft and winRight) then return end
  tooltip:ClearAllPoints()
  if panel.onLeft then -- (the sidebar is on the bags' left: the tooltip goes further left)
    tooltip:SetPoint("TOPRIGHT", row, "TOPLEFT", -(rowLeft - winLeft) - ROW_TIP_GAP, 0)
  else
    tooltip:SetPoint("TOPLEFT", row, "TOPRIGHT", (winRight - rowRight) + ROW_TIP_GAP, 0)
  end
end

local function CreateSectionList(body)
  local list = CreateFrame("Frame", nil, body)
  local rowHeight, listWidth = SIZE.tsmRow, PANEL_WIDTH - 2 * PANEL_EDGE
  local width = listWidth - LIST_SCROLLBAR_ROOM -- (a row)
  list:SetWidth(listWidth)
  -- list.height = what the heading and every row need; list:SetHeight is what it's given (the player can drag
  -- the line above it: less room, and the rows scroll)
  list.rowPool, list.height = {}, 0
  list.title = Theme.Text(list:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  list.title:SetPoint("TOPLEFT", list, "TOPLEFT", 0, 0)
  list.scroll, list.child = UI.ScrollList(list, width)
  list.scroll:SetPoint("TOPLEFT", list, "TOPLEFT", 0, -LIST_TITLE_HEIGHT)
  list.scroll:SetPoint("BOTTOMRIGHT", list, "BOTTOMRIGHT", -LIST_SCROLLBAR_ROOM, 0)
  local function RowButton(index)
    local row = list.rowPool[index]
    if row then return row end
    row = CreateFrame("Button", nil, list.child)
    row:SetSize(width, rowHeight)
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp") -- (either button renames it; the eye is its own button)
    UI.HoverFill(row)
    row.toggle = CreateFrame("Button", nil, row)
    row.toggle:SetSize(UI.EYE_SIZE, UI.EYE_SIZE)
    row.toggle.row = row
    row.toggle.icon = row.toggle:CreateTexture(nil, "ARTWORK")
    row.toggle.icon:SetPoint("CENTER")
    -- A flag's row (AH, Disenchant, Vendor) also opens the logic behind it, where something offers that (the
    -- Item Logic Editor, through the core)
    row.logic = UI.Button(row, LOGIC_BUTTON_WIDTH, rowHeight - 4)
    row.logic:SetText("Logic")
    row.logic:SetPoint("RIGHT", row, "RIGHT", -2, 0)
    row.logic.row = row
    row.logic:SetScript("OnClick", Core.Guard(M, "opening a flag's logic", function(self)
      local editor = UI.logicEditor
      if not (editor and self.row.flagKey) then return end
      Core.SafeCall(editor.module, "opening a flag's logic", editor.open, self.row.flagKey)
    end))
    UI.AddTip(row.logic, "Logic", "Opens the Item Logic Editor on this flag: what decides it, line by line, with " ..
      "the values for the item you picked here.", M, nil, PlaceBesidePanel)
    row.text = Theme.Text(row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
    row.text:SetPoint("LEFT", row.toggle, "RIGHT", 6, 0)
    row.text:SetPoint("RIGHT", row.logic, "LEFT", -4, 0)
    row.text:SetJustifyH("LEFT")
    row.text:SetWordWrap(false)
    row:SetScript("OnEnter", function(self) UI.SetHover(self, true) end)
    row:SetScript("OnLeave", function(self) UI.SetHover(self, false) end)
    row:SetScript("OnClick", Core.Guard(M, "asking for a section's name", function(self)
      AskSectionName(self.key, self.label)
    end))
    row.toggle:SetScript("OnClick", Core.Guard(M, "showing or hiding a section of your bags", function(self)
      local sectionList = UI.sectionList
      if not sectionList then return end
      Core.SafeCall(sectionList.module, "showing or hiding a section of your bags", sectionList.set,
        self.row.key, not self.row.isOn)
      list.Refresh()
    end))
    UI.AddTip(row, "Show in your bags", "The eye turns this on or off in RoboTools Bags.\nClick its name to " ..
      "rename it.", M, nil, PlaceBesidePanel)
    list.rowPool[index] = row
    return row
  end
  function list.Refresh()
    local sectionList = UI.sectionList
    local rows = sectionList and Core.SafeCall(sectionList.module, "listing your bags' sections", sectionList.rows)
      or {}
    list.title:SetText(sectionList and sectionList.title or "")
    for index, shown in ipairs(rows) do -- shown = { key, label, depth, isOn }
      local row = RowButton(index)
      row.key, row.label, row.isOn = shown.key, shown.label, shown.isOn and true or false
      row.flagKey = shown.flagKey
      row.logic:SetShown(shown.flagKey ~= nil and UI.logicEditor ~= nil)
      row.toggle:ClearAllPoints()
      row.toggle:SetPoint("LEFT", row, "LEFT", 4 + (shown.depth or 0) * LIST_INDENT, 0)
      UI.PaintEye(row.toggle.icon, row.isOn)
      row.text:SetText(shown.label)
      row:ClearAllPoints()
      row:SetPoint("TOPLEFT", list.child, "TOPLEFT", 0, -(index - 1) * rowHeight)
      row:Show()
    end
    for index = #rows + 1, #list.rowPool do list.rowPool[index]:Hide() end
    list.height = #rows > 0 and (LIST_TITLE_HEIGHT + #rows * rowHeight) or 0
    UI.SetListHeight(list.scroll, list.child, #rows * rowHeight)
    list:SetHeight(math.max(list.givenHeight or list.height, 1))
    list:SetShown(#rows > 0)
  end
  return list
end

local function CreatePanel()
  -- (no arrow tab or gear of its own: the bags' Groups button opens and shuts it, and shut it isn't shown)
  panel = UI.SidePanel({ name = "Groups", module = M, width = PANEL_WIDTH, flush = true, hideToggle = true,
    minHeight = PANEL_MIN_HEIGHT,
    collapsed = M.IsPanelCollapsed,
    setCollapsed = function(collapsed) M.db.global.panelCollapsed = collapsed and true or false end,
    onToggle = function() M.PanelChanged() end })
  M.panel = panel
  local body = panel.body
  -- (behind the title strip: flashes when the sidebar lands on another item)
  -- (the fill is the body's own, so it sits behind the text; the small frame only times its fade)
  panel.flash = CreateFrame("Frame", nil, body)
  panel.flash:SetSize(1, 1)
  panel.flash:SetPoint("TOPLEFT", body, "TOPLEFT", 0, 0)
  panel.flash.fill = body:CreateTexture(nil, "BACKGROUND")
  panel.flash.fill:SetPoint("TOPLEFT", body, "TOPLEFT", 4, -4)
  panel.flash.fill:SetPoint("BOTTOMRIGHT", body, "TOPRIGHT", -4, -(PANEL_TREE_TOP - 4))
  local function PaintFlash() panel.flash.fill:SetColorTexture(Theme.Color("accent")) end
  PaintFlash()
  Theme.OnRefresh(PaintFlash)
  panel.flash:SetScript("OnUpdate", Core.Guard(M, "fading the sidebar's flash", function(self, sinceLastFrame)
    self.secondsLeft = (self.secondsLeft or 0) - (tonumber(sinceLastFrame) or PANEL_FLASH_SECONDS)
    if self.secondsLeft <= 0 then
      self.fill:Hide()
      self:Hide()
    else
      self.fill:SetAlpha(PANEL_FLASH_ALPHA * self.secondsLeft / PANEL_FLASH_SECONDS)
    end
  end))
  panel.flash.fill:Hide()
  panel.flash:Hide()
  panel.sectionList = CreateSectionList(body)
  panel.RefreshSectionList = panel.sectionList.Refresh
  -- The line between the groups and the rows under them: drag it to give one more room (the rows scroll when
  -- they get less than they need), right-click for all the rows showing again
  panel.split = UI.SplitHandle(body, { module = M, context = "resizing the groups and the rows under them",
    share = function() return splitSpace > 0 and (splitSpace - ListHeight()) / splitSpace or 0.5 end,
    space = function() return splitSpace end,
    minTop = PANEL_TREE_LEAST, minBottom = ListLeast,
    save = function(share) M.db.global.panelSplit = share end,
    apply = LayoutPanel })
  panel.icon = body:CreateTexture(nil, "ARTWORK")
  panel.icon:SetSize(PANEL_ICON_SIZE, PANEL_ICON_SIZE)
  panel.icon:SetPoint("LEFT", body, "TOPLEFT", PANEL_EDGE, -UI.WINDOW_TITLE_MIDDLE)
  -- (the same name style and spot as the bags' own, so the two windows' names sit on one line)
  panel.title = Theme.Text(body:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "windowName")

  panel.tree = UI.GroupTree(body, { width = PANEL_WIDTH - 2 * PANEL_EDGE, module = M,
    context = "moving an item to a TSM group", openLevels = OPEN_LEVELS, groupToggle = true, note = true,
    -- A click on a group moves the item the sidebar is working on (a click on the group it's in takes it
    -- out of it). With no item, it picks the group + New group goes inside (gold; a second click lets go of it).
    onPick = function(path)
      if not panel.itemString then
        panel.selected = panel.selected ~= path and path or nil
        panel.tree:SetCurrent(panel.selected)
        return
      end
      if path == panel.current then path = nil end
      PanelAssign(panel.itemString, panel.link, path)
    end,
    -- (the checkmark is only for the group the item is in; a group picked for + New group is just gold)
    isChecked = function(path) return panel.current ~= nil and path == panel.current end,
    -- A group dragged onto another (or onto the search box: the top level) goes inside it, and waits for the reload
    onMoveGroup = PanelMoveGroup,
    canMoveGroup = function(from, toParent) return M.CheckGroupMove(from, toParent) ~= nil end,
    onDrop = function(path, link) PanelAssign(M.ItemString(link), link, path) end })
  panel.tree:SetPoint("TOPLEFT", body, "TOPLEFT", PANEL_EDGE, -PANEL_TREE_TOP)
  panel.note = panel.tree.note -- (the item's group, or the hint: under the search box, out of the title strip)

  -- Under the tree, side by side: Ungroup and + New group
  local halfWidth = (PANEL_WIDTH - 3 * PANEL_EDGE) / 2
  panel.newGroup = UI.Button(body, halfWidth)
  panel.newGroup:SetText("+ New group")
  panel.newGroup:SetScript("OnClick", Core.Guard(M, "asking for a new group's name", AskNewGroupName))
  UI.AddTip(panel.newGroup, "+ New group", ("Makes a new TSM group inside the one you clicked in the list (or the " ..
    "item's own group), else inside %s. Type Food > Fish for a group inside a group. With an item picked, the " ..
    "item goes into it. TSM gets the group at the next reload, like a move."):format(Core.Config.DNS_GROUP), M)
  -- Ungroup: takes the item in hand (dropped or clicked onto it) out of its group, else the item it's working on
  panel.ungroup = UI.Button(body, halfWidth)
  panel.newGroup:SetPoint("LEFT", panel.ungroup, "RIGHT", PANEL_EDGE, 0)
  panel.ungroup:SetText("Ungroup")
  local ungroup = Core.Guard(M, "taking an item out of its TSM group", function()
    local link = Core.Item.CursorLink()
    if link then
      Core.Item.ClearCursor()
      PanelAssign(M.ItemString(link), link, nil)
    elseif panel.itemString then
      PanelAssign(panel.itemString, panel.link, nil)
    end
  end)
  panel.ungroup:SetScript("OnClick", ungroup)
  panel.ungroup:SetScript("OnReceiveDrag", ungroup)
  UI.AddTip(panel.ungroup, "Ungroup", "Drop an item here to take it out of its TSM group.", M)
  -- Undo last group moves: shows only after a reload moved groups, and while no group move is waiting
  panel.undo = UI.Button(body, PANEL_WIDTH - 2 * PANEL_EDGE)
  panel.undo:SetText("Undo last group moves")
  panel.undo:SetScript("OnClick", Core.Guard(M, "undoing the last group moves", function()
    local count, why = M.UndoLastMoves()
    if why then M:Print(why) end
    if count then
      panel.tree:Open(panel.current or panel.selected)
      LayoutPanel()
    end
  end))
  UI.AddTip(panel.undo, "Undo last group moves", "Puts the groups the last reload moved back where they were. " ..
    "TSM gets that at the next reload, like any other move.", M)
  panel.undo:Hide()

  -- The waiting moves, at the very bottom while there are any
  panel.foot = CreateFrame("Frame", nil, body)
  panel.foot:SetPoint("BOTTOMLEFT", body, "BOTTOMLEFT", 0, 0)
  panel.foot:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", 0, 0)
  panel.foot:SetHeight(BAR_HEIGHT)
  panel.foot:Hide()
  AddWaitingControls(panel.foot, nil)
  function panel.RefreshFoot(count)
    panel.foot.label:SetText(WaitingText(count))
    local shouldShow = count > 0
    local shouldShowUndo = M.CanUndoMoves() and M.GroupMoveCount() == 0
    local changed = shouldShow ~= (panel.foot:IsShown() and true or false)
      or shouldShowUndo ~= (panel.undo:IsShown() and true or false)
    panel.foot:SetShown(shouldShow)
    panel.undo:SetShown(shouldShowUndo)
    if changed then LayoutPanel() end
  end
  -- (it follows the height of the window it's docked on)
  panel.win:SetScript("OnSizeChanged", Core.Guard(M, "fitting the groups sidebar", function()
    if panel.target and not M.IsPanelCollapsed() then LayoutPanel() end
  end))
end

-- Shows the sidebar or puts it away, after the bags opened or closed or the player opened or shut it. It's
-- there only while the bags are open and the player has it open; shut, nothing of it shows (the bags' Groups
-- button brings it back). It goes flush on the bags' left where the screen has room for it (the bags sit on
-- the right of the screen unless they were moved), else on their right.
function M.PanelChanged()
  if PanelIsOpen() then
    if not panel then CreatePanel() end
    panel:Dock(dockTarget, OpensOnLeft())
    OpenPanelTree()
  elseif panel then
    panel:Dock(nil)
  end
  RefreshBar() -- (the waiting moves change places with it)
end

-- RoboTools Bags' window opened (win) or closed (nil). Closing the bags (Esc too) with changes still waiting
-- cancels them, one chat line saying so: no floating confirm box is left in the middle of the screen (bundle 1c).
local function OnBagsWindow(win)
  local wasClosed = win == nil and dockTarget ~= nil
  if win then isReloading = false end -- (a reload the game refused doesn't keep the moves safe for ever)
  dockTarget = win
  if not win and panel then panel.itemString, panel.link, panel.selected = nil, nil, nil end
  if wasClosed and not isReloading and M.WaitingCount() > 0 then
    local waiting = WaitingText(M.WaitingCount()) -- ("2 TSM group changes waiting", said before they're gone)
    M.CancelPending()
    M:Print(("Bags closed: %s cancelled."):format((waiting:gsub(" waiting$", ""))))
  end
  M.PanelChanged()
end

-- Opens the sidebar, or shuts it (the Groups button on the bags)
function M.TogglePanel()
  if not dockTarget then return end
  M.db.global.panelCollapsed = not M.IsPanelCollapsed()
  M.PanelChanged()
end

-- The keys + right-click on an item while the bags are open: the sidebar opens on that item. Returns false
-- where there's no bags window for it (the picker opens then).
function M.ShowInPanel(link)
  if not dockTarget then return false end
  local itemString = M.ItemString(link)
  if not itemString then return false end
  local items, why = M.ItemsTable()
  if not items then
    M.Warn(why)
    return true
  end
  M.HideFocus()
  M.db.global.panelCollapsed = false
  if not panel then CreatePanel() end
  local isNewItem = itemString ~= panel.itemString
  panel.itemString, panel.link = itemString, link
  UI.SetPickedItem(link)
  M.PanelChanged()
  if isNewItem then FlashPanelItem() end
  return true
end

-- The Group Picker's keys (M.KEYS_TEXT names them): Ctrl and Alt held, Shift not (Shift-click splits stacks).
-- The one place that says which keys; the hover box and the click both ask this.
local function KeysHeld()
  return IsControlKeyDown ~= nil and IsControlKeyDown() and IsAltKeyDown ~= nil and IsAltKeyDown()
    and not (IsShiftKeyDown and IsShiftKeyDown()) and true or false
end

-- The keys + right button only; plain clicks and other modifiers are left alone
local function OnModifiedClick(link)
  if type(link) ~= "string" or not link:match("item:%d+") then return end
  if not KeysHeld() then return end
  if not (GetMouseButtonClicked and GetMouseButtonClicked() == "RightButton") then return end
  M.OpenPicker(link, MouseFocus())
end
M.OnModifiedClick = OnModifiedClick

-- ============================================================================
-- Focus mode: the keys held over a bag or bank item = a small tooltip with only its TSM group. GameTooltip
-- stays up underneath at alpha 0 (so its owner and hide logic keep working) and comes back when the keys are
-- let go. Our tooltip is a plain frame, not a GameTooltip, so other addons' tooltip hooks can't add lines.
-- ============================================================================

local focus -- our frame: the small group box
local focusLink -- the link of the item it's showing, nil while it's hidden
local FOCUS_EDGE = 10 -- the box's edge to its icon and text
local FOCUS_ICON_SIZE = 16
local FOCUS_MIN_WIDTH = 180
local FOCUS_SIDE_ROOM = 42 -- added to the widest line: both edges, plus the icon's room beside the name
local FOCUS_HEIGHT, FOCUS_HEIGHT_WITH_NOTE = 82, 100 -- four lines, or five with the "Was ..." note

local function CreateFocus()
  focus = CreateFrame("Frame", nil, UIParent, UI.BACKDROP_TEMPLATE)
  focus:SetFrameStrata("TOOLTIP")
  focus:SetSize(FOCUS_MIN_WIDTH, FOCUS_HEIGHT) -- (ShowFocus sizes it to its text)
  focus:Hide()
  focus.icon = focus:CreateTexture(nil, "ARTWORK")
  focus.icon:SetSize(FOCUS_ICON_SIZE, FOCUS_ICON_SIZE)
  focus.icon:SetPoint("TOPLEFT", FOCUS_EDGE, -FOCUS_EDGE)
  focus.name = Theme.Text(focus:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "title")
  focus.name:SetPoint("LEFT", focus.icon, "RIGHT", 6, 0)
  focus.name:SetJustifyH("LEFT")
  focus.group = Theme.Text(focus:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
  focus.group:SetPoint("TOPLEFT", focus.icon, "BOTTOMLEFT", 0, -8)
  focus.group:SetJustifyH("LEFT")
  -- (what the guide's TSM sources suggest for it: they price every item, grouped or not)
  focus.suggestion = Theme.Text(focus:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
  focus.suggestion:SetPoint("TOPLEFT", focus.group, "BOTTOMLEFT", 0, -4)
  focus.suggestion:SetJustifyH("LEFT")
  focus.note = Theme.Text(focus:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  focus.note:SetPoint("TOPLEFT", focus.suggestion, "BOTTOMLEFT", 0, -4)
  focus.note:SetJustifyH("LEFT")
  focus.hint = Theme.Text(focus:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  focus.hint:SetJustifyH("LEFT")
  UI.PopupBox(focus)
  focus:SetScript("OnUpdate", Core.Guard(M, "keeping the group box up", function() M.FocusOnUpdate() end))
  M.focus = focus
end

-- The client refreshes an item tooltip about 5 times a second, hiding and re-showing it on the same owner. The
-- box stays put through those refreshes (no hide, no re-anchor), so it never jitters. Three things do that:
-- What the box shows now, as text (item + group + pending move), so a refresh for the same redraws nothing
local focusSignature
-- GameTooltip hid since the box was last confirmed; if nothing re-shows it this frame, the box goes
local tooltipWasHidden
-- Where the box was last placed: { link, corner, x, y, at = when }. The box is pinned to that screen spot (not
-- hung off the item or the normal tooltip, which can move with the cursor), and reused when the same item
-- comes back within SAME_SPOT_SECONDS, so the client's refreshes can never move it.
local lastPlacement
local SAME_SPOT_SECONDS = 1

local function TooltipOwner() return GameTooltip.GetOwner and GameTooltip:GetOwner() or nil end
local Now = Core.Now

-- The game's "currently equipped" comparison tooltips (they show on gear with Shift, or always with the
-- game's auto-compare setting). They hang off the normal tooltip, which is invisible under our box, so they'd
-- float somewhere off by themselves. While the keys are held they go under a hidden frame of ours (their parent,
-- nothing else: the game's own Show / SetAlpha calls on them then change nothing, where an alpha of ours lost to
-- its refreshes and flashed, bundle 1b step 4). Their anchors are never touched: the game anchors the pair to
-- each other and to the tooltip, and the one time we moved them it refused its own next placement ("anchor
-- family connection", bundle 1 step 18). Put back under their own parent once the keys are let go.
local COMPARE_TOOLTIPS = { "ShoppingTooltip1", "ShoppingTooltip2" }
local compareHider -- the hidden frame
local compareParents = {} -- name -> the parent a compare tooltip had before, while it's under the hidden frame

-- (It asks the tooltip where it hangs now, never its own notes: the game puts a compare tooltip back under
-- UIParent each time it places the pair, and a note saying "already hidden" let that one show, bundle 1c step 4.)
local function SetCompareTooltipsHidden(hidden)
  for _, name in ipairs(COMPARE_TOOLTIPS) do
    local compareTooltip = _G[name]
    if type(compareTooltip) == "table" and compareTooltip.SetParent then
      local isUnderHider = compareHider ~= nil and compareTooltip:GetParent() == compareHider
      if hidden and not isUnderHider then
        if not compareHider then
          compareHider = CreateFrame("Frame", nil, UIParent)
          compareHider:Hide()
        end
        -- (the parent to give back: the game's own, not the hider, if a note of ours is still there)
        local parent = compareTooltip:GetParent()
        compareParents[name] = parent ~= compareHider and parent or compareParents[name] or UIParent
        compareTooltip:SetParent(compareHider)
      elseif not hidden and compareParents[name] then
        if isUnderHider then compareTooltip:SetParent(compareParents[name]) end
        compareParents[name] = nil
      end
    end
  end
end

-- Turns the box's current anchor into a fixed screen spot (its bottom-left on the screen). focus.isPinned says
-- it hangs off the screen alone, not off the item or the normal tooltip, so nothing the game anchors can
-- loop back to it.
local function PinFocus()
  local x, y = focus.GetLeft and tonumber(focus:GetLeft()), focus.GetBottom and tonumber(focus:GetBottom())
  if not (x and y) then return end
  focus:ClearAllPoints()
  focus:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", x, y)
  focus.isPinned = true
  return x, y
end

local function PlaceFocus(link)
  local last = lastPlacement
  if last and last.link == link and last.x and Now() - last.at < SAME_SPOT_SECONDS then
    focus:ClearAllPoints()
    focus:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", last.x, last.y)
    focus.corner, focus.isPinned = last.corner, true
    return
  end
  focus.isPinned = false
  local owner = TooltipOwner()
  focus.corner = M.AnchorToItem(focus, owner)
  if not focus.corner then
    focus:ClearAllPoints()
    focus:SetPoint("BOTTOMRIGHT", GameTooltip, "BOTTOMRIGHT", 0, 0)
  end
  local x, y = PinFocus()
  lastPlacement = { link = link, corner = focus.corner, x = x, y = y, at = Now() }
end

-- Fills and shows our tooltip for the item GameTooltip is showing (isBound: that copy is soulbound)
local function ShowFocus(link, isBound)
  local itemString = M.ItemString(link)
  if not itemString then return end
  if not focus then CreateFocus() end
  tooltipWasHidden = false
  local current = M.CurrentGroup(itemString)
  local move = M.PendingMove(itemString)
  local suggestion = M.Suggestion(itemString, isBound)
  GameTooltip:SetAlpha(0)
  -- (joined with a character no link or group name contains)
  local signature = table.concat({ link, tostring(current), tostring(move and move.from), suggestion }, "\001")
  if focus:IsShown() and focusSignature == signature then return end -- same item, same group: nothing to redraw
  if not focus:IsShown() then Theme.Refresh() end -- picks up a TSM theme switch, once per hover
  focusLink, focusSignature = link, signature
  focus.icon:SetTexture(Core.Item.Icon(itemString))
  focus.name:SetText(link) -- a link shows as the item's name in its quality color
  focus.group:SetText(M.GroupLine(itemString, current))
  focus.suggestion:SetText(Core.Config.SUGGEST_PREFIX .. suggestion)
  if move then
    focus.note:SetText(("Was %s. TSM picks this up after a reload."):format(M.FormatPath(move.from or nil)))
  else
    focus.note:SetText("")
  end
  focus.hint:ClearAllPoints()
  focus.hint:SetPoint("TOPLEFT", move and focus.note or focus.suggestion, "BOTTOMLEFT", 0, -6)
  focus.hint:SetText("Right-click to change its group")
  local function TextWidth(fontString) return tonumber(fontString:GetStringWidth()) or 0 end
  local widestLine = math.max(TextWidth(focus.name), TextWidth(focus.group), TextWidth(focus.suggestion),
    TextWidth(focus.note), TextWidth(focus.hint))
  focus:SetSize(math.max(FOCUS_MIN_WIDTH, widestLine + FOCUS_SIDE_ROOM),
    move and FOCUS_HEIGHT_WITH_NOTE or FOCUS_HEIGHT)
  -- By the item (its corner nearest the item), not where the much taller normal tooltip starts. Placed once
  -- per item: a redraw for the same item (new group, pending note) keeps the spot.
  if not (focus:IsShown() and lastPlacement and lastPlacement.link == link) then PlaceFocus(link) end
  if lastPlacement then lastPlacement.at = Now() end
  focus:Show()
  GameTooltip:SetAlpha(0)
  SetCompareTooltipsHidden(true)
end

function M.HideFocus()
  focusLink, focusSignature, tooltipWasHidden = nil, nil, false
  if lastPlacement then lastPlacement.at = Now() end -- (the same item back right away goes in the same spot)
  if focus then focus:Hide() end
  if GameTooltip and GameTooltip.SetAlpha then GameTooltip:SetAlpha(1) end
  -- (the game's refreshes drop the box for a moment with the keys still held: the compare tooltips wait for the
  -- keys to be let go, so they don't flash in between)
  if not KeysHeld() then SetCompareTooltipsHidden(false) end
end

function M.IsFocusShown()
  return focus ~= nil and focus:IsShown()
end

-- /robotools dev group: one chat line per hover with the keys held, saying what was decided
local debugOn = false

local function DebugPrint(message)
  if debugOn then M:Print("debug: " .. message) end
end

-- TooltipDataProcessor post-call for item tooltips: take over while the keys are held on a bag / bank item
local function OnItemTooltip(tooltip, data)
  if tooltip ~= GameTooltip then return end
  if not KeysHeld() or M.pickerOpen then
    if focusLink then M.HideFocus() end
    return
  end
  local link = Core.Item.TooltipLink(tooltip)
  if type(link) ~= "string" then
    DebugPrint(M.KEYS_TEXT .. " held, but the tooltip has no item link")
    return
  end
  local isBagItem, why = M.BagItemCheck(tooltip, data, link)
  DebugPrint(("%s: %s -> %s"):format(link, why, isBagItem and "showing the group" or "normal tooltip"))
  if not isBagItem then
    if focusLink then M.HideFocus() end
    return
  end
  ShowFocus(link, Core.Item.TooltipIsBound(data))
end
M.OnItemTooltip = OnItemTooltip

-- While our box is up: keep the normal tooltip invisible (in case anything sets its alpha back), and
-- drop out as soon as it hides (and stays hidden, or comes back on something else) or the keys are let go
-- (in case the key event was missed)
local function FocusOnUpdate()
  local shownLink = GameTooltip.GetItem and select(2, GameTooltip:GetItem())
  if not GameTooltip:IsShown() or tooltipWasHidden or shownLink ~= focusLink then
    M.HideFocus()
  elseif not KeysHeld() then
    M.HideFocus()
    if GameTooltip.RefreshData then GameTooltip:RefreshData() end
  else
    if GameTooltip.GetAlpha and (tonumber(GameTooltip:GetAlpha()) or 0) > 0 then GameTooltip:SetAlpha(0) end
    SetCompareTooltipsHidden(true)
  end
end
M.FocusOnUpdate = FocusOnUpdate

function M.ToggleDebug()
  debugOn = not debugOn
  M:Print(debugOn and ("debug on: hold %s over items to see what Group Picker decides. /robotools dev group again "
    .. "to stop."):format(M.KEYS_TEXT) or "debug off.")
end

-- A modifier key went down or up: only act when that changed whether the keys are held
local function OnModifierChanged()
  local keysHeld = KeysHeld()
  if not keysHeld then SetCompareTooltipsHidden(false) end -- (let go: the compare tooltips are the game's again)
  if not (GameTooltip and GameTooltip:IsShown()) then return end
  if keysHeld == (focusLink ~= nil) then return end -- (the box is up exactly while the keys are held)
  if not keysHeld then M.HideFocus() end
  -- Re-run the tooltip: with the keys held we take over, without them the normal tooltip comes back
  if GameTooltip.RefreshData then GameTooltip:RefreshData() end
end

-- ============================================================================
-- Start up (from M:OnEnable in GroupPicker.lua)
-- ============================================================================

-- Added at load time, so a turned-off module's command can still say it's off
ns.Suite.AddDevCommand("group", M,
  "Group Picker: say in chat why hovering with its keys held shows the group box or not (again = off)",
  function() M.ToggleDebug() end)

function M.EnableUI()
  CreateBar()
  -- The sidebar beside the bags: the bags' Groups button opens it, and it docks whenever their window opens
  -- (isOpen: the player's open / shut, saved, so it's right even while the bags are still opening)
  UI.SetGroupPanel({ toggle = M.TogglePanel, isOpen = function() return not M.IsPanelCollapsed() end,
    isOnLeft = OpensOnLeft, minHeight = PANEL_MIN_HEIGHT, module = M })
  UI.OnDockWindow(DOCK_NAME, Core.Guard(M, "docking the groups sidebar on your bags", OnBagsWindow))
  if hooksecurefunc then
    hooksecurefunc("HandleModifiedItemClick", Core.Guard(M, "opening the group menu", OnModifiedClick))
  end
  local onTooltip = Core.Guard(M, "showing an item's TSM group", OnItemTooltip)
  if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, onTooltip)
  end
  if GameTooltip and GameTooltip.HookScript then
    -- (Not hidden right away: the client's refreshes hide and re-show it in the same frame. The box's
    -- OnUpdate hides it next frame unless the same item came back.)
    GameTooltip:HookScript("OnHide", Core.Guard(M, "hiding an item's TSM group", function()
      if focusLink then tooltipWasHidden = true end
    end))
    -- The client redraws an item tooltip several times a second, which can make it visible again. Hooked
    -- into the tooltip's own OnShow / OnUpdate, it's hidden again in the same frame, before it's drawn.
    local keepHidden = Core.Guard(M, "keeping the normal tooltip hidden", function()
      if focusLink and (tonumber(GameTooltip:GetAlpha()) or 0) > 0 then GameTooltip:SetAlpha(0) end
    end)
    GameTooltip:HookScript("OnShow", keepHidden)
    GameTooltip:HookScript("OnUpdate", keepHidden)
    -- (the compare tooltips the same way, by their OnShow only: it never touches their anchors)
    local keepCompareHidden = Core.Guard(M, "keeping the compare tooltips hidden", function()
      if KeysHeld() and focusLink then SetCompareTooltipsHidden(true) end
    end)
    for _, name in ipairs(COMPARE_TOOLTIPS) do
      local compareTooltip = _G[name]
      if type(compareTooltip) == "table" and compareTooltip.HookScript then
        compareTooltip:HookScript("OnShow", keepCompareHidden)
      end
    end
  end
  M:RegisterEvent("MODIFIER_STATE_CHANGED", OnModifierChanged, "switching the item tooltip for its keys")
end
