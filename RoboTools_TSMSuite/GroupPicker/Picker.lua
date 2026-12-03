-- Group Picker: what you see. The waiting-moves bar, the picker (Ctrl+Alt+right-click an item), and the small
-- group box while Ctrl+Alt is held over a bag or bank item. Everything it shows and changes goes through
-- GroupPicker.lua (the module's logic); this file never touches TSM.

local _, ns = ...
local Core, M = ns.Core, ns.GroupPicker
local UI, Theme = Core.UI, Core.Theme
local SIZE = Theme.SIZE

-- ============================================================================
-- Waiting-moves bar: shows while moves are waiting. Confirm & Reload = /reload so TSM picks them up;
-- Cancel moves = undo them all. Drag it by its background to move it.
-- ============================================================================

local bar
local BAR_WIDTH, BAR_HEIGHT = SIZE.panel, 62
local BAR_EDGE = 10 -- the bar's edge to its label and buttons; also the gap between the two buttons
local BAR_START_TOP = 110 -- how far under the top of the screen the bar sits until it's dragged somewhere

local function UpdateBar()
  if not bar then return end
  local count = M.PendingCount()
  bar.label:SetText(("%d TSM group %s waiting"):format(count, count == 1 and "move" or "moves"))
  bar:SetShown(count > 0)
end
M.PendingChanged = UpdateBar

-- Where it was dragged to (saved as { point, x, y }), or the top of the screen
local function PlaceBar()
  local savedSpot = M.db.global.buttonPos
  bar:ClearAllPoints()
  if type(savedSpot) == "table" and type(savedSpot[1]) == "string" then
    local point, x, y = savedSpot[1], savedSpot[2], savedSpot[3]
    bar:SetPoint(point, UIParent, point, tonumber(x) or 0, tonumber(y) or 0)
  else
    bar:SetPoint("TOP", UIParent, "TOP", 0, -BAR_START_TOP)
  end
end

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
  bar:SetScript("OnDragStop", Core.Guard(M, "moving the waiting-moves bar", function(self)
    self:StopMovingOrSizing()
    local point, _, _, x, y = self:GetPoint(1)
    M.db.global.buttonPos = { point, x, y }
  end))
  UI.PopupBox(bar)
  bar.label = Theme.Text(bar:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "title")
  bar.label:SetPoint("TOP", bar, "TOP", 0, -BAR_EDGE)
  local buttonWidth = (BAR_WIDTH - 3 * BAR_EDGE) / 2 -- two buttons side by side
  bar.confirm = UI.Button(bar, buttonWidth)
  bar.confirm:SetText("Confirm & Reload")
  bar.confirm:SetPoint("BOTTOMLEFT", bar, "BOTTOMLEFT", BAR_EDGE, BAR_EDGE)
  bar.confirm:SetScript("OnClick", Core.Guard(M, "reloading for TSM", function() UI.Reload(bar) end))
  bar.cancel = UI.Button(bar, buttonWidth)
  bar.cancel:SetText("Cancel moves")
  bar.cancel:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", -BAR_EDGE, BAR_EDGE)
  bar.cancel:SetScript("OnClick", Core.Guard(M, "cancelling the waiting group moves", function()
    M.CancelPending()
  end))
  -- A button's hover tooltip: a gold title, then what it does
  local function AddTip(button, title, text)
    button:HookScript("OnEnter", function(self)
      Core.Tooltip.Show(self, function(tooltip)
        tooltip:AddLine(title, Theme.Color("accent"))
        Core.Tooltip.AddWrapped(tooltip, text)
      end, { module = M })
    end)
    button:HookScript("OnLeave", function() Core.Tooltip.Hide() end)
  end
  AddTip(bar.confirm, "Confirm & Reload", "Reloads your UI so TSM picks up the moves. Until then TSM still uses "
    .. "the old groups (mailing, posting); reload before renaming or deleting groups in /tsm.")
  AddTip(bar.cancel, "Cancel moves", "Puts every waiting item back in the group it was in. No reload needed: "
    .. "TSM never loaded them.")
  PlaceBar()
  UpdateBar()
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
    if M.optionsPage then M.optionsPage:Open() end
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
  picker.applySize = function(width, height)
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
    sizes = function() return M.db.global.sizes end, apply = picker.applySize,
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

-- Opens the picker for an item link, by the button it was clicked on (owner)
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
  picker.itemString, picker.link, picker.owner = itemString, link, owner
  picker.current = M.CurrentGroup(itemString)
  picker.icon:SetTexture(Core.Item.Icon(itemString))
  picker.title:SetText(link)
  picker.group:SetText("TSM group: " .. M.FormatPath(picker.current))
  picker.applySize(picker.grip:SavedSize()) -- (at the size it was left at)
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
  M.Assign(picker.itemString, path, picker.link)
  picker.current = M.CurrentGroup(picker.itemString)
  picker.group:SetText("TSM group: " .. M.FormatPath(picker.current))
  picker.list:SetCurrent(picker.current) -- (its redraw shows or hides Ungroup and fits the height)
end

function M.ClosePicker()
  if picker then picker:Hide() end
  M.pickerOpen = false
  M:UnregisterEvent("GLOBAL_MOUSE_DOWN")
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

-- Turns the box's current anchor into a fixed screen spot (its bottom-left on the screen). focus.isPinned says
-- it hangs off the screen alone, not off the item or the normal tooltip: only then can the compare tooltips
-- hang off it (anything else could loop back to them, which the game refuses: "anchor family connection").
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
  focus.group:SetText("TSM group: " .. M.FormatPath(current))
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
  M.PlaceCompareTooltips()
end

-- The game's "currently equipped" comparison tooltips (they show on gear with Shift, or always with the
-- game's auto-compare setting). They hang off the normal tooltip, which is hidden under our box and sits
-- somewhere else, so while our box is up they line up against it instead: on its side away from the item,
-- along the same edge. The game re-places them whenever the tooltip refreshes, so this runs every frame the
-- box is up.
local COMPARE_GAP = 2
local COMPARE_TOOLTIPS = { "ShoppingTooltip1", "ShoppingTooltip2" }
local placingCompareTooltips = false -- (our own SetPoint calls don't re-trigger the hook below)
local hookedCompareTooltips = {}

-- The game places them again on every tooltip refresh. Hooked into their own SetPoint, ours runs right after
-- the game's, in the same frame, so they never show at the game's spot (no flicker between the two).
local function HookCompareTooltip(compareTooltip)
  if hookedCompareTooltips[compareTooltip] or not hooksecurefunc then return end
  hookedCompareTooltips[compareTooltip] = true
  hooksecurefunc(compareTooltip, "SetPoint",
    Core.Guard(M, "lining the compare tooltips up with the group box", function()
      if not placingCompareTooltips and focus and focus:IsShown() then M.PlaceCompareTooltips() end
    end))
end

function M.PlaceCompareTooltips()
  -- (not pinned yet: they stay where the game put them this time; the next refresh tries again)
  if not (focus and focus:IsShown() and focus.isPinned) then return end
  local itemCorner = focus.corner or "BOTTOMRIGHT" -- the box's corner that sits at the item
  local sharedEdge = itemCorner:find("TOP") and "TOP" or "BOTTOM" -- they line up along the box's top or bottom
  local awaySide = itemCorner:find("RIGHT") and "LEFT" or "RIGHT" -- the box's side facing away from the item
  local towardSide = awaySide == "LEFT" and "RIGHT" or "LEFT"
  -- Each one hangs off our box only (the second one further out by the first one's width), never off the
  -- other tooltip: the game anchors the pair to each other, so chaining ours would make a loop.
  local distance = COMPARE_GAP -- how far out from the box the next one starts
  placingCompareTooltips = true
  for _, name in ipairs(COMPARE_TOOLTIPS) do
    local compareTooltip = _G[name]
    if type(compareTooltip) == "table" and compareTooltip.IsShown and compareTooltip:IsShown() then
      HookCompareTooltip(compareTooltip)
      -- (where it was, in case the game refuses the new spot: another addon may hang frames off it too)
      local point, relativeTo, relativePoint, offsetX, offsetY = compareTooltip:GetPoint(1)
      compareTooltip:ClearAllPoints()
      local placed = pcall(compareTooltip.SetPoint, compareTooltip, sharedEdge .. towardSide, focus,
        sharedEdge .. awaySide, awaySide == "LEFT" and -distance or distance, 0)
      if not placed and point then
        compareTooltip:ClearAllPoints()
        pcall(compareTooltip.SetPoint, compareTooltip, point, relativeTo, relativePoint, offsetX, offsetY)
      end
      distance = distance + (tonumber(compareTooltip.GetWidth and compareTooltip:GetWidth()) or 0) + COMPARE_GAP
    end
  end
  placingCompareTooltips = false
end

function M.HideFocus()
  focusLink, focusSignature, tooltipWasHidden = nil, nil, false
  if lastPlacement then lastPlacement.at = Now() end -- (the same item back right away goes in the same spot)
  if focus then focus:Hide() end
  if GameTooltip and GameTooltip.SetAlpha then GameTooltip:SetAlpha(1) end
end

M.IsFocusShown = function() return focus ~= nil and focus:IsShown() end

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
    M.PlaceCompareTooltips()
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
  if not (GameTooltip and GameTooltip:IsShown()) then return end
  local keysHeld = KeysHeld()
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
  end
  M:RegisterEvent("MODIFIER_STATE_CHANGED", OnModifierChanged, "switching the item tooltip for its keys")
end
