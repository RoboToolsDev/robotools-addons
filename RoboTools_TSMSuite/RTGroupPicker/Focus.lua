-- RT Group Picker: what you see, part 3 (Picker.lua and Sidebar.lua are the first two): the hover box, and the
-- start-up that wires all three.

local _, ns = ...
local Core, M = ns.Core, ns.RTGroupPicker
local UI, Theme = Core.UI, Core.Theme
local CreateBar, OpensOnLeft = M.pickerParts.CreateBar, M.pickerParts.OpensOnLeft
local OnBagsWindow = M.sidebarParts.OnBagsWindow
local DOCK_NAME, PANEL_MIN_HEIGHT = M.sidebarParts.dockName, M.sidebarParts.panelMinHeight
local OnModifiedClick = M.OnModifiedClick

-- ============================================================================
-- Focus mode: the keys held over a bag or bank item = a small tooltip with only its TSM group. GameTooltip
-- stays up underneath at alpha 0 (so its owner and hide logic keep working) and comes back when the keys are
-- let go. Our tooltip is a plain frame, not a GameTooltip, so other addons' tooltip hooks can't add lines.
-- ============================================================================

-- Whether the hover key (global.focusKey, Ctrl+Alt unless changed) is held now: the core's check for the player's
-- key choice. Shift never counts for a modifier choice (Shift is the stack total key and the compare tooltips'
-- key); a custom key is the player's own pick, so it's trusted as bound.
local function FocusKeysHeld()
  local keys, choice = Core.Keybinds, M.FocusChoice()
  if choice ~= "custom" and keys.ModifierHeld("shift") then return false end
  return keys.ChoiceHeld(choice, M.FOCUS_ACTION)
end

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
  focus.hint:SetText(M.CLICK_KEYS_TEXT .. " to change its group, " .. M.REMOVE_KEYS_TEXT .. " to take it out")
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
  if not FocusKeysHeld() then SetCompareTooltipsHidden(false) end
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
  if not FocusKeysHeld() or M.pickerOpen then
    if focusLink then M.HideFocus() end
    return
  end
  local link = Core.Item.TooltipLink(tooltip)
  if type(link) ~= "string" then
    DebugPrint(M.FocusKeysText() .. " held, but the tooltip has no item link")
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
  elseif not FocusKeysHeld() then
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
  M:Print(debugOn and ("debug on: hold %s over items to see what RT Group Picker decides. /rts dev group again "
    .. "to stop."):format(M.FocusKeysText()) or "debug off.")
end

-- A modifier key went down or up: only act when that changed whether the keys are held
local function OnModifierChanged()
  local keysHeld = FocusKeysHeld()
  if not keysHeld then SetCompareTooltipsHidden(false) end -- (let go: the compare tooltips are the game's again)
  if not (GameTooltip and GameTooltip:IsShown()) then return end
  if keysHeld == (focusLink ~= nil) then return end -- (the box is up exactly while the keys are held)
  if not keysHeld then M.HideFocus() end
  -- Re-run the tooltip: with the keys held we take over, without them the normal tooltip comes back
  if GameTooltip.RefreshData then GameTooltip:RefreshData() end
end

-- ============================================================================
-- Start up (from M:OnEnable in RTGroupPicker.lua)
-- ============================================================================

-- Added at load time, so a turned-off module's command can still say it's off
ns.Suite.AddDevCommand("group", M,
  "RT Group Picker: say in chat why hovering with its keys held shows the group box or not (again = off)",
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
      if FocusKeysHeld() and focusLink then SetCompareTooltipsHidden(true) end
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

-- The hover key's row in the game's Keybindings (Bindings.xml): a custom key going down or up switches the
-- tooltip the same way a modifier key does (only while the module is on: the row shows either way)
Core.Keybinds.Register(M, M.FOCUS_ACTION, "RT Group Picker: show item's group", function()
  if M.enabled then OnModifierChanged() end
end)
