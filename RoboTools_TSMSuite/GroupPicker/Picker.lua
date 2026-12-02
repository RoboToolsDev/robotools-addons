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
  UI.PopupBox(bar)
  bar.label = Theme.Text(bar:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "title")
  bar.label:SetPoint("TOP", bar, "TOP", 0, -10)
  local half = (BAR_W - 30) / 2
  bar.confirm = UI.Button(bar, half)
  bar.confirm:SetText("Confirm & Reload")
  bar.confirm:SetPoint("BOTTOMLEFT", bar, "BOTTOMLEFT", 10, 10)
  bar.confirm:SetScript("OnClick", Core.Guard(M, "reloading for TSM", function() UI.Reload(bar) end))
  bar.cancel = UI.Button(bar, half)
  bar.cancel:SetText("Cancel moves")
  bar.cancel:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", -10, 10)
  bar.cancel:SetScript("OnClick", Core.Guard(M, "cancelling the waiting group moves", function()
    M.CancelPending()
  end))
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
-- The picker: a TSM-style popup by the item. The item on top, then the core's TSM group tree (a search box
-- over your groups, drawn like TSM's own), the item's group checked and its branch in gold, Ungroup at the
-- bottom. Click a group to move the item there; it stays open on the new group. The X or a click outside closes
-- it; so does Esc, together with the bags (the game's normal Esc, so the bags and the game menu work as always);
-- and it goes when the item it opened from does (bags or bank closed).
-- ============================================================================

M.ICONS = UI.ICONS -- TSM's icons come from the core (tinted in the theme)
local PICKER_W = SIZE.panel
local PICKER_EDGE = 10 -- the picker's edge to the item's line, the tree and the Ungroup button
local SEARCH_TOP = 50 -- the search box's top, under the item's name and its group line
local UNGROUP_ROOM = 32 -- the Ungroup button's row, when the item is in a group

local picker

local function CreatePicker()
  local f = CreateFrame("Frame", "RoboToolsGroupPicker", UIParent, UI.BACKDROP_TEMPLATE)
  picker, M.picker = f, f
  f:SetFrameStrata("DIALOG")
  f:SetClampedToScreen(true)
  f:EnableMouse(true)
  f:SetWidth(PICKER_W)
  f:Hide()
  UI.PopupBox(f)

  f.icon = f:CreateTexture(nil, "ARTWORK")
  f.icon:SetSize(18, 18)
  f.icon:SetPoint("TOPLEFT", f, "TOPLEFT", 10, -10)
  f.close = UI.CloseButton(f, function() M.ClosePicker() end, M, "closing the group picker")
  f.close:SetPoint("TOPRIGHT", f, "TOPRIGHT", -SIZE.pad, -SIZE.pad) -- centered on the item's line
  f.title = Theme.Text(f:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "title")
  f.title:SetPoint("LEFT", f.icon, "RIGHT", 6, 0)
  f.title:SetPoint("RIGHT", f.close, "LEFT", -6, 0)
  f.title:SetJustifyH("LEFT")
  f.title:SetWordWrap(false)
  -- Its TSM group, small and dim, under the item's name ("Not in a group" when ungrouped)
  f.group = Theme.Text(f:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  f.group:SetPoint("TOPLEFT", f.title, "BOTTOMLEFT", 0, -3)
  f.group:SetPoint("RIGHT", f, "RIGHT", -10, 0)
  f.group:SetJustifyH("LEFT")
  f.group:SetWordWrap(false)

  f.ungroup = UI.Button(f, PICKER_W - 2 * PICKER_EDGE)
  f.ungroup:SetText("Ungroup")
  f.ungroup:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", PICKER_EDGE, PICKER_EDGE)
  f.ungroup:SetScript("OnClick", Core.Guard(M, "taking an item out of its TSM group", function() M.PickGroup(nil) end))

  -- The search box and your groups: the core's TSM group tree. The picker is as tall as what the tree shows.
  local tree = UI.GroupTree(f, { width = PICKER_W - 2 * PICKER_EDGE, module = M,
    context = "moving an item to a TSM group",
    onPick = function(path) M.PickGroup(path) end,
    onLayout = function(height)
      f.rows, f.collapsed, f.filter = f.list.rows, f.list.collapsed, f.list.filter
      f.ungroup:SetShown(f.current ~= nil)
      f:SetHeight(SEARCH_TOP + height + (f.current and UNGROUP_ROOM or 0) + PICKER_EDGE)
    end })
  tree:SetPoint("TOPLEFT", f, "TOPLEFT", PICKER_EDGE, -SEARCH_TOP)
  -- (its parts under the picker's own names too)
  f.list, f.search, f.rowPool, f.empty, f.scroll, f.child = tree, tree.search, tree.rowPool, tree.empty,
    tree.scroll, tree.child

  f:SetScript("OnHide", function()
    M.menuOpen = false
    M:UnregisterEvent("GLOBAL_MOUSE_DOWN")
  end)
  -- The item it opened from went away (bags closed with B, the bank shut): the picker goes with it.
  -- (OnUpdate only runs while the picker is shown.)
  f:SetScript("OnUpdate", Core.Guard(M, "closing the group picker with its bag", function(self)
    if self.owner and not self.owner:IsVisible() then M.ClosePicker() end
  end))
  -- Esc closes it like any window: the same press closes the bags too (Esc in its search box just leaves the box)
  UI.CloseOnEscape("RoboToolsGroupPicker")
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
  f.itemString, f.link, f.owner = itemString, link, owner
  f.current = M.CurrentGroup(itemString)
  f.icon:SetTexture(Core.Item.Icon(itemString))
  f.title:SetText(link)
  f.group:SetText("TSM group: " .. M.FormatPath(f.current))
  f.list:Open(f.current) -- your groups as they are now, only the item's branch open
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

-- Moves the open picker's item to path (nil = Ungroup). The picker stays open showing the new group, so a
-- misclick is one more click to fix (picking where it was cancels the move); the X, Esc or a click off it close it.
function M.PickGroup(path)
  local f = picker
  if not (f and f:IsShown()) then return end
  M.Assign(f.itemString, path, f.link)
  f.current = M.CurrentGroup(f.itemString)
  f.group:SetText("TSM group: " .. M.FormatPath(f.current))
  f.list:SetCurrent(f.current) -- (its redraw shows or hides Ungroup and fits the height)
end

function M.ClosePicker()
  if picker then picker:Hide() end
  M.menuOpen = false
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
  UI.PopupBox(focus)
  focus:SetScript("OnUpdate", Core.Guard(M, "keeping the group box up", function() M.FocusOnUpdate() end))
  M.focus = focus
end

-- The client refreshes an item tooltip about 5 times a second, hiding and re-showing it on the same owner. The
-- box stays put through those refreshes (no hide, no re-anchor), so it never jitters. Three things do that:
local focusSig -- what the box shows now, so a refresh for the same item and group redraws nothing
local tooltipHid -- GameTooltip hid since the box was last confirmed; if nothing re-shows it this frame, the box goes
-- Where the box was last placed: { link, corner, x, y, at }. The box is pinned to that screen spot (not hung off
-- the item or the normal tooltip, which can move with the cursor), and reused when the same item comes back
-- within REPLACE_AFTER seconds, so the client's refreshes can never move it.
local placed
local REPLACE_AFTER = 1

local function TooltipOwner() return GameTooltip.GetOwner and GameTooltip:GetOwner() or nil end
local function Now() return GetTime and GetTime() or 0 end

-- Turns the box's current anchor into a fixed screen spot (its bottom-left on the screen)
local function PinFocus()
  local x, y = focus.GetLeft and tonumber(focus:GetLeft()), focus.GetBottom and tonumber(focus:GetBottom())
  if not (x and y) then return end
  focus:ClearAllPoints()
  focus:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", x, y)
  return x, y
end

local function PlaceFocus(link)
  if placed and placed.link == link and placed.x and Now() - placed.at < REPLACE_AFTER then
    focus:ClearAllPoints()
    focus:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", placed.x, placed.y)
    focus.corner = placed.corner
    return
  end
  local owner = TooltipOwner()
  focus.corner = M.AnchorToItem(focus, owner)
  if not focus.corner then
    focus:ClearAllPoints()
    focus:SetPoint("BOTTOMRIGHT", GameTooltip, "BOTTOMRIGHT", 0, 0)
  end
  local x, y = PinFocus()
  placed = { link = link, corner = focus.corner, x = x, y = y, at = Now() }
end

-- Fills and shows our tooltip for the item GameTooltip is showing
local function ShowFocus(link)
  local itemString = M.ItemString(link)
  if not itemString then return end
  if not focus then CreateFocus() end
  tooltipHid = false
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
  -- By the item (its corner nearest the item), not where the much taller normal tooltip starts. Placed once
  -- per item: a redraw for the same item (new group, pending note) keeps the spot.
  if not (focus:IsShown() and placed and placed.link == link) then PlaceFocus(link) end
  if placed then placed.at = Now() end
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
local placingTips = false -- (our own SetPoint calls don't re-trigger the hook below)
local hookedTips = {}

-- The game places them again on every tooltip refresh. Hooked into their own SetPoint, ours runs right after
-- the game's, in the same frame, so they never show at the game's spot (no flicker between the two).
local function HookCompareTip(tip)
  if hookedTips[tip] or not hooksecurefunc then return end
  hookedTips[tip] = true
  hooksecurefunc(tip, "SetPoint", Core.Guard(M, "lining the compare tooltips up with the group box", function()
    if not placingTips and focus and focus:IsShown() then M.PlaceCompareTooltips() end
  end))
end

function M.PlaceCompareTooltips()
  if not (focus and focus:IsShown()) then return end
  local corner = focus.corner or "BOTTOMRIGHT" -- the box's corner that sits at the item
  local edge = corner:find("TOP") and "TOP" or "BOTTOM"
  local away = corner:find("RIGHT") and "LEFT" or "RIGHT"
  local toward = away == "LEFT" and "RIGHT" or "LEFT"
  -- Each one hangs off our box only (the second one further out by the first one's width), never off the
  -- other tooltip: the game anchors the pair to each other, so chaining ours would make a loop.
  local shift = COMPARE_GAP
  placingTips = true
  for _, name in ipairs(COMPARE_TOOLTIPS) do
    local tip = _G[name]
    if type(tip) == "table" and tip.IsShown and tip:IsShown() then
      HookCompareTip(tip)
      tip:ClearAllPoints()
      tip:SetPoint(edge .. toward, focus, edge .. away, away == "LEFT" and -shift or shift, 0)
      shift = shift + (tonumber(tip.GetWidth and tip:GetWidth()) or 0) + COMPARE_GAP
    end
  end
  placingTips = false
end

function M.HideFocus()
  focusLink, focusSig, tooltipHid = nil, nil, false
  if placed then placed.at = Now() end -- (the same item back right away goes in the same spot)
  if focus then focus:Hide() end
  if GameTooltip and GameTooltip.SetAlpha then GameTooltip:SetAlpha(1) end
end

M.IsFocusShown = function() return focus ~= nil and focus:IsShown() end

local debug = false -- /robotools dev group: one chat line per hover with the keys held, saying what was decided

local function Debug(msg)
  if debug then M:Print("debug: " .. msg) end
end

-- TooltipDataProcessor post-call for item tooltips: take over while the keys are held on a bag / bank item
local function OnItemTooltip(tooltip, data)
  if tooltip ~= GameTooltip then return end
  if not KeysHeld() or M.menuOpen then
    if focusLink then M.HideFocus() end
    return
  end
  local link
  if TooltipUtil and TooltipUtil.GetDisplayedItem then link = select(2, TooltipUtil.GetDisplayedItem(tooltip)) end
  if not link and tooltip.GetItem then link = select(2, tooltip:GetItem()) end
  if type(link) ~= "string" then
    Debug(M.KEYS_TEXT .. " held, but the tooltip has no item link")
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
-- drop out as soon as it hides (and stays hidden, or comes back on something else) or the keys are let go
-- (in case the key event was missed)
local function FocusOnUpdate()
  local shownLink = GameTooltip.GetItem and select(2, GameTooltip:GetItem())
  if not GameTooltip:IsShown() or tooltipHid or shownLink ~= focusLink then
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
  debug = not debug
  M:Print(debug and ("debug on: hold %s over items to see what Group Picker decides. /robotools dev group again "
    .. "to stop."):format(M.KEYS_TEXT) or "debug off.")
end

-- A modifier key went down or up: only act when that changed whether the keys are held
local function OnModifierChanged()
  if not (GameTooltip and GameTooltip:IsShown()) then return end
  local held = KeysHeld()
  if held == (focusLink ~= nil) then return end
  if not held then M.HideFocus() end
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
      if focusLink then tooltipHid = true end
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
