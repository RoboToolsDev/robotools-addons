-- RoboToolsCore, front end: hover tips (UI widgets, part of UI.lua). Every hover tip in the Suite is made by
-- UI.AddTip(frame, spec), so they all act and look the same; Core.Tooltip is the engine under it (the game's
-- GameTooltip). A spec's kind sets where a tip goes and how soon it shows:
--   control (buttons, icons, toggles, settings rows): right away, beside the element, on its other side when the
--     screen edge is near;
--   reveal (text cut off with "..."): after a short pause (Theme.TIP.revealDelay), the full text right over the cut
--     one, so it reads as the line growing; only when the text really is cut;
--   preview (a list of what a click would do: Send, the gold total, the waiting changes): right away, outside the
--     window's edge, so the window stays in view;
--   item (an item row): right away, beside the row, with the game's item lines (it redraws as item info arrives).
-- A click anywhere hides a tip; holding or letting go of Shift, Ctrl or Alt redraws it.
-- A tip is either help (what a thing is, what a click does, why it's grayed out) or data (the player's own things now,
-- a warning). Help follows the Suite's "Show help tooltips" setting (UI.HelpTips); data always shows.

local _, ns = ...
local Core = ns.Core
local Theme = Core.Theme
local UI = Core.UI
local Keybinds = Core.Keybinds
local TIP = Theme.TIP

-- ============================================================================
-- The engine. Tooltip.Show(owner, build, opts) draws GameTooltip for owner and remembers it, so it can redraw
-- while owner still owns it: on Shift / Ctrl / Alt changes (opts.modifier) and when item info arrives (opts.items).
-- Those events, and the click that hides it, are only listened to while a tip is up.
-- ============================================================================

local Tooltip = {}
Core.Tooltip = Tooltip
local shownOwner, shownBuild, shownOptions -- the tip that's up: its frame, what draws it, Show's opts
local pending = { token = 0 } -- a tip waiting for its pause: its token goes up on every cancel
local revealFrame -- the one frame every reveal shows in (made the first time one shows)

-- A frame's edges in screen pixels (left, right, top, bottom), or nothing where the game can't say yet (a frame not
-- laid out, or headless)
local function ScreenEdges(frame)
  if not (frame and frame.GetLeft) then
    return nil
  end

  local scale = tonumber(frame.GetEffectiveScale and frame:GetEffectiveScale()) or 1
  local left, right = tonumber(frame:GetLeft()), tonumber(frame:GetRight())
  local top, bottom = tonumber(frame:GetTop()), tonumber(frame:GetBottom())
  if not (left and right and top and bottom) then
    return nil
  end

  return left * scale, right * scale, top * scale, bottom * scale
end

--- The tip's own size in screen pixels (0 where the game can't say, or keeps it secret) and its scale
local function ScreenSize(tooltip)
  local scale = tonumber(tooltip.GetEffectiveScale and tooltip:GetEffectiveScale()) or 1
  local width, height = Core.Readable(tooltip:GetWidth()), Core.Readable(tooltip:GetHeight())
  return (tonumber(width) or 0) * scale, (tonumber(height) or 0) * scale, scale
end

-- Beside target: right of it, or left where the screen's right edge is too near and the left side has room. Its
-- top lines up with target's top, or its bottom with target's bottom where the screen's bottom is too near.
local function PlaceBeside(tooltip, target)
  local width, height, scale = ScreenSize(tooltip)
  local gap = TIP.gap * scale
  local left, right, top = ScreenEdges(target)
  local _, screenRight = ScreenEdges(UIParent)
  local onLeft = left and screenRight and right + gap + width > screenRight and left - gap - width >= 0
  local side = (top and top - height < 0) and "BOTTOM" or "TOP"
  tooltip:ClearAllPoints()
  if onLeft then
    tooltip:SetPoint(side .. "RIGHT", target, side .. "LEFT", -TIP.gap, 0)
  else
    tooltip:SetPoint(side .. "LEFT", target, side .. "RIGHT", TIP.gap, 0)
  end
end

-- The window a frame sits in: the nearest frame up its parents marked rtWindow (every window, side panel and popup
-- box marks itself)
local function EdgeFrame(frame)
  while frame do
    if frame.rtWindow then
      return frame
    end

    frame = frame.GetParent and frame:GetParent() or nil
  end
end

--- Whether a box's side is joined to another box (a docked side panel): its corners on that side are square
local function IsJoined(frame, side)
  local box = Theme.boxes[frame]
  local square = box and box.square or {}
  local joined = frame.rtJoined or {}
  return square["TOP" .. side] or square["BOTTOM" .. side] or joined["TOP" .. side] or joined["BOTTOM" .. side]
end

-- Outside the window owner sits in, level with owner: on the window's right, or its left where something is
-- docked on the right or the screen has no room there. A frame in no window gets the control place.
local function PlacePreview(tooltip, owner)
  local edge = EdgeFrame(owner)
  if not edge then
    return PlaceBeside(tooltip, owner)
  end

  local width, height, scale = ScreenSize(tooltip)
  local gap = TIP.gap * scale
  local edgeLeft, edgeRight, edgeTop, edgeBottom = ScreenEdges(edge)
  local _, screenRight = ScreenEdges(UIParent)
  local _, _, ownerTop, ownerBottom = ScreenEdges(owner)
  local roomRight = not (edgeRight and screenRight) or screenRight - edgeRight >= width + gap
  local roomLeft = not edgeLeft or edgeLeft >= width + gap
  local onLeft = (IsJoined(edge, "RIGHT") or not roomRight) and roomLeft and not IsJoined(edge, "LEFT")
  local side, offset = "TOP", 0
  if ownerTop and edgeTop then
    offset = (ownerTop - edgeTop) / scale
    if ownerTop - height < 0 then
      side, offset = "BOTTOM", (ownerBottom - edgeBottom) / scale
    end
  end

  tooltip:ClearAllPoints()
  if onLeft then
    tooltip:SetPoint(side .. "RIGHT", edge, side .. "LEFT", -TIP.gap, offset)
  else
    tooltip:SetPoint(side .. "LEFT", edge, side .. "RIGHT", TIP.gap, offset)
  end
end

--- Puts the tip where opts.anchor says: "preview", a frame (beside that frame), or beside the owner (the default)
local function Place(tooltip, owner, anchor)
  if anchor == "preview" then
    return PlacePreview(tooltip, owner)
  end
  PlaceBeside(tooltip, type(anchor) == "table" and anchor or owner)
end

--- Draws the tip that's up. False when it has no lines: then nothing shows.
local function DrawTooltip()
  local module, context = shownOptions.module, shownOptions.context or "showing a tooltip"
  local atCursor = shownOptions.anchor == "cursor"
  GameTooltip:SetOwner(shownOwner, atCursor and "ANCHOR_CURSOR" or "ANCHOR_NONE")
  Core.SafeCall(module, context, shownBuild, GameTooltip)
  if tonumber(GameTooltip:NumLines()) == 0 then
    GameTooltip:Hide()
    return false
  end

  GameTooltip:Show()
  -- (placed after Show: only then does the game know how big it is)
  if not atCursor then
    Core.SafeCall(module, context, Place, GameTooltip, shownOwner, shownOptions.anchor)
  end

  return true
end

local function StopTooltipEvents()
  Core.UnregisterEvent(Tooltip, "MODIFIER_STATE_CHANGED")
  Core.UnregisterEvent(Tooltip, "GET_ITEM_INFO_RECEIVED")
  Core.UnregisterEvent(Tooltip, "GLOBAL_MOUSE_DOWN")
end

--- Stops a tip that waits for its pause, and takes a reveal away
local function CancelPending()
  pending.token = pending.token + 1
  pending.owner = nil
  if revealFrame then
    revealFrame:Hide()
  end
end

local RevealAgain -- (set below, with the reveal's pause)

local function IsUnderMouse(frame)
  return frame.IsMouseOver ~= nil and frame:IsMouseOver() == true
end

-- The hovered element whose help comes and goes with a held key (Help tips, below), whether the key was held at the
-- last look, and the frame whose data tip its help took the place of (a mark on a row). It outlives the tip that's up.
local helpWatch = { owner = nil, isHeld = false, under = nil }

-- Ends the watch (owner given: only when it's that frame's)
---@param owner Frame|nil
local function EndHelpWatch(owner)
  if not helpWatch.owner or (owner and helpWatch.owner ~= owner) then
    return
  end
  helpWatch.owner, helpWatch.under = nil, nil
  Core.UnregisterEvent(helpWatch, "MODIFIER_STATE_CHANGED")
end

-- A click anywhere hides the tip that's up (ours only: the game may have handed GameTooltip to someone else), and
-- stops a reveal still waiting for its pause. With the mouse still on a frame whose text is cut, that text spells out
-- again on a new pause (else a click on a row would take its cut name away for as long as the mouse stays).
local function OnClickWhileUp()
  if shownOwner and not GameTooltip:IsOwned(shownOwner) then
    shownOwner = nil
  end

  if shownOwner or pending.owner or (revealFrame and revealFrame:IsShown()) then
    local hovered = pending.owner or shownOwner
    Tooltip.Hide()
    if hovered then
      RevealAgain(hovered)
    end
  else
    StopTooltipEvents()
  end
end

local function HideOnClick()
  Core.RegisterEvent(Tooltip, "GLOBAL_MOUSE_DOWN", OnClickWhileUp, "hiding a tooltip on a click")
end

local function OnTooltipEvent()
  if not shownOwner then
    return
  end

  if not GameTooltip:IsOwned(shownOwner) then
    shownOwner, shownBuild = nil, nil
    StopTooltipEvents()
    return
  end

  if not DrawTooltip() then
    Tooltip.Hide()
  end
end

-- build(tooltip) adds the lines; a tip with no lines shows nothing. opts = { modifier = true, items = true,
-- module = M (for error messages), context = "previewing a craft's message" (default "showing a tooltip"),
-- anchor = "preview" | "cursor" | a frame to sit beside (default: beside owner) }.
-- Every tip of ours is made by UI.AddTip; this is the engine under it.
---@param owner Frame
---@param build fun(tooltip: GameTooltip)
---@param opts table|nil
function Tooltip.Show(owner, build, opts)
  shownOwner, shownBuild, shownOptions = owner, build, opts or {}
  StopTooltipEvents()
  -- (a tip with nothing to say leaves a waiting reveal alone, and help waiting for its key: a row's empty tip doesn't
  -- stop its cut name's, or its marks'. It listens for no Shift / Ctrl / Alt either: the help watch does)
  if not DrawTooltip() then
    shownOwner, shownBuild = nil, nil
    if pending.owner or (revealFrame and revealFrame:IsShown()) then
      HideOnClick()
    end

    return
  end

  CancelPending()
  -- (the mouse still on the watched element: it's a mark, and this is the tip of the row under it)
  if helpWatch.owner and not IsUnderMouse(helpWatch.owner) then
    EndHelpWatch()
  end

  if shownOptions.modifier then
    Core.RegisterEvent(Tooltip, "MODIFIER_STATE_CHANGED", OnTooltipEvent)
  end

  if shownOptions.items then
    Core.RegisterEvent(Tooltip, "GET_ITEM_INFO_RECEIVED", OnTooltipEvent)
  end

  HideOnClick()
end

-- Redraw now (after a click changed what it says), if owner's tooltip is still up
---@param owner Frame
function Tooltip.Refresh(owner)
  if shownOwner == owner and GameTooltip:IsOwned(owner) and not DrawTooltip() then
    Tooltip.Hide()
  end
end

--- Hides the tooltip, whoever's it is, and any reveal or tip still waiting for its pause
function Tooltip.Hide()
  shownOwner, shownBuild = nil, nil
  StopTooltipEvents()
  CancelPending()
  GameTooltip_Hide()
end

-- A tooltip line that wraps when it's long, in a theme color (default the text color). A short line that
-- never wraps can go straight to tooltip:AddLine(text, Theme.Color(role)).
---@param tooltip GameTooltip
---@param text string
---@param role RoboTools.ColorRole|"positive"|"negative"|"warning"|nil
function Tooltip.AddWrapped(tooltip, text, role)
  local r, g, b = Theme.RGB(role or "text")
  tooltip:AddLine(text, r, g, b, true)
end

-- Lines a tip set its own font on (Tooltip.AddColumnLine): FontString -> the game's font object, put back as soon as
-- the tooltip clears or hides, so the next tip on GameTooltip (an item's, another add-on's) has the game's fonts
local restyled = {}
local fontsHooked = false

local function PutFontsBack()
  for fontString, font in pairs(restyled) do
    if font then
      fontString:SetFontObject(font)
    end

    restyled[fontString] = nil
  end
end

local function Restyle(fontString, role, r, g, b)
  local font = Theme.Font(role)
  if not (font and fontString and fontString.SetFontObject and fontString.GetFontObject) then
    return
  end

  if not fontsHooked then
    fontsHooked = true
    GameTooltip:HookScript("OnHide", PutFontsBack)
    if GameTooltip.HasScript and GameTooltip:HasScript("OnTooltipCleared") then
      GameTooltip:HookScript("OnTooltipCleared", PutFontsBack)
    end
  end

  if restyled[fontString] == nil then
    restyled[fontString] = fontString:GetFontObject() or false
  end

  fontString:SetFontObject(font)
  fontString:SetTextColor(r, g, b) -- (after the font: a font object brings its own color)
end

-- A line of a table tip (RT Bags' gold): the label on the left in the text font, the value on the right in Theme's
-- number font, whose digits are all one width, so values made for columns (Core.Item.MoneyColumns) line up. Both
-- sides one size (kitchen T62, N23); the tooltip is as wide as its longest line, so the two never meet.
---@param tooltip GameTooltip
---@param label string
---@param value string
---@param labelRole RoboTools.ColorRole|nil the label's color (default the text color)
function Tooltip.AddColumnLine(tooltip, label, value, labelRole)
  local labelR, labelG, labelB = Theme.Color(labelRole or "text")
  local valueR, valueG, valueB = Theme.Color("text")
  tooltip:AddDoubleLine(label, value, labelR, labelG, labelB, valueR, valueG, valueB)
  local name, line = tooltip.GetName and tooltip:GetName(), tonumber(tooltip:NumLines())
  if not (name and line) then
    return
  end

  Restyle(_G[name .. "TextLeft" .. line], "text", labelR, labelG, labelB)
  Restyle(_G[name .. "TextRight" .. line], "number", valueR, valueG, valueB)
end

--- The reveal: the full text of a cut line, in our own box right over it, in its own font and color

-- Whether text is cut off ("..."): the game says so, or the text needs more room than it has (either one is enough:
-- the game's own answer isn't proven in this client). Where neither can tell, it counts as not cut (so nothing shows).
-- (UI.IsCut: a tip that's always up on a row, which keeps the reveal away, carries the full text itself)
---@param text FontString
---@return boolean
function UI.IsCut(text)
  if text.IsTruncated and text:IsTruncated() == true then
    return true
  end

  local needed = tonumber(text.GetUnboundedStringWidth and text:GetUnboundedStringWidth())
  local has = tonumber(text:GetWidth())
  return needed ~= nil and has ~= nil and needed > has + 0.5
end

local function RevealFrame()
  if revealFrame then
    return revealFrame
  end

  local frame = CreateFrame("Frame", "RoboToolsRevealTip", UIParent, UI.BACKDROP_TEMPLATE)
  frame:SetFrameStrata("TOOLTIP")
  frame:EnableMouse(false) -- (the mouse stays on the line under it)
  UI.MenuBox(frame)
  frame.text = frame:CreateFontString(nil, "OVERLAY")
  frame.text:SetPoint("TOPLEFT", frame, "TOPLEFT", TIP.pad, -TIP.pad)
  frame.text:SetWordWrap(true)
  frame:Hide()
  revealFrame = frame
  return frame
end

-- Shows text's full words over it: lined up on its justify side, as wide as they need up to Theme.TIP.maxWidth
-- (then they wrap), at the text's own size on screen
local function ShowReveal(text)
  local frame = RevealFrame()
  local label = frame.text
  local font, size, flags = text:GetFont()
  if type(font) == "string" then
    label:SetFont(font, size, flags)
  end

  label:SetTextColor(text:GetTextColor())
  local justify = text.GetJustifyH and text:GetJustifyH()
  if justify ~= "RIGHT" and justify ~= "CENTER" then
    justify = "LEFT"
  end

  label:SetJustifyH(justify)
  label:SetText(text:GetText())
  local width =
    math.min(tonumber(text.GetUnboundedStringWidth and text:GetUnboundedStringWidth()) or TIP.maxWidth, TIP.maxWidth)
  label:SetWidth(width)
  local height = tonumber(label:GetStringHeight()) or tonumber(text:GetHeight()) or 0
  frame:SetSize(width + 2 * TIP.pad, height + 2 * TIP.pad)
  local textScale = tonumber(text.GetEffectiveScale and text:GetEffectiveScale())
  local parentScale = tonumber(UIParent.GetEffectiveScale and UIParent:GetEffectiveScale())
  if textScale and parentScale and parentScale > 0 then
    frame:SetScale(textScale / parentScale)
  end

  local point = "TOP" .. (justify == "CENTER" and "" or justify)
  local offset = (justify == "LEFT" and -TIP.pad) or (justify == "RIGHT" and TIP.pad) or 0
  frame:ClearAllPoints()
  frame:SetPoint(point, text, point, offset, TIP.pad)
  frame:Show()
  HideOnClick()
end

--- UI.AddTip: the one way to give something a hover tip

local KIND_ANCHOR = { preview = "preview" } -- (control and item: nil, beside the owner)

--- A value that may be a function of the hovered frame
local function Read(value, owner)
  if type(value) == "function" then
    return value(owner)
  end
  return value
end

--- The words a frame shows itself (a button's text), so a title that only repeats them is left out
local function OwnText(frame)
  local own = frame.GetText and frame:GetText()
  return type(own) == "string" and own or nil
end

local function BuildLines(tooltip, spec, owner)
  local title = Read(spec.title, owner)
  if title and title ~= "" and title ~= OwnText(owner) then
    tooltip:AddLine(title, Theme.Color("accent"))
  end

  local text = Read(spec.text, owner)
  if text and text ~= "" then
    Tooltip.AddWrapped(tooltip, text)
  end

  if spec.lines then
    spec.lines(tooltip, owner)
  end

  local hint = Read(spec.hint, owner)
  if hint and hint ~= "" then
    Tooltip.AddWrapped(tooltip, hint, "textDim")
  end
end

--- Draws a control, preview or item tip for the hovered frame
local function DrawTip(owner, spec)
  local kind = spec.kind or "control"
  Tooltip.Show(Read(spec.owner, owner) or owner, function(tooltip)
    BuildLines(tooltip, spec, owner)
  end, {
    module = Read(spec.module, owner),
    context = spec.context,
    anchor = spec.anchor or KIND_ANCHOR[kind],
    modifier = spec.modifier ~= false,
    items = spec.items or (kind == "item"),
  })
end

--- Whether a GameTooltip of ours is up: a control or item tip on the row under a cut line wins over its reveal
local function IsTipUp()
  return shownOwner ~= nil and GameTooltip:IsOwned(shownOwner)
end

--- Whether the tip that's up is this frame's
local function IsTipOf(owner, spec)
  return IsTipUp() and (shownOwner == owner or shownOwner == Read(spec.owner, owner))
end

--- Help tips: shown always, never, or while a key is held (the Suite's "Show help tooltips" setting)

-- What the setting offers, in the order the dropdown lists them (keys of Keybinds.CHOICES)
UI.HELP_TIP_OFFERS = { "off", "always", "shift", "ctrl", "alt" }
local HELP_OFFERED = {}
for _, choice in ipairs(UI.HELP_TIP_OFFERS) do HELP_OFFERED[choice] = true end

-- The saved choice (Suite.lua hands this over)
---@return string|nil
function UI.HelpTips()
  return nil
end

---@return string choice one of UI.HELP_TIP_OFFERS (nothing saved, or a value this version doesn't know = always)
function UI.HelpTipChoice()
  local choice = UI.HelpTips()
  return HELP_OFFERED[choice or ""] and choice or "always"
end

local function HelpShows()
  return Keybinds.ChoiceHeld(UI.HelpTipChoice())
end

--- Whether a tip is help right now: a control's is, the other kinds show data; spec.data says otherwise
local function IsHelp(owner, spec)
  if spec.data == nil then
    return (spec.kind or "control") == "control"
  end

  if type(spec.data) ~= "function" then
    return not spec.data
  end

  return not Core.SafeCall(Read(spec.module, owner), spec.context or "showing a tooltip", spec.data, owner)
end

--- What the frame's spec.when says (none: always). Asked each time: it may change while the mouse rests there.
local function MayShow(owner, spec)
  return not spec.when or Core.SafeCall(Read(spec.module, owner), spec.context or "showing a tooltip", spec.when, owner)
end

local ShowTip -- (below: the key going down shows the tip as a hover does)

-- The key went down: the hovered element's help shows. It came up: the help goes (only ours: a tip someone else put
-- up since stays), and the data tip it took the place of comes back, or the element's cut text may spell out again.
-- A second Shift key changes nothing.
local function OnHelpKey()
  local owner, isHeld = helpWatch.owner, HelpShows()
  if not owner or isHeld == helpWatch.isHeld then
    return
  end

  helpWatch.isHeld = isHeld
  local spec = owner.rtTip
  if isHeld then
    -- (a button turned off under the mouse never hears it leave, so the mouse's place is asked)
    if owner.IsMouseOver and owner:IsMouseOver() == false then
      return EndHelpWatch()
    end

    if MayShow(owner, spec) then
      ShowTip(owner, spec)
    end
  elseif IsTipOf(owner, spec) and IsHelp(owner, spec) then
    Tooltip.Hide()
    local under = helpWatch.under
    local row = under and IsUnderMouse(under) and under.rtTip
    if row and not IsHelp(under, row) and MayShow(under, row) then
      return DrawTip(under, row)
    end

    RevealAgain(owner)
  end
end

local function WatchHelpKey(owner, under)
  helpWatch.owner, helpWatch.isHeld, helpWatch.under = owner, HelpShows(), under
  Core.RegisterEvent(helpWatch, "MODIFIER_STATE_CHANGED", OnHelpKey, "showing help on a held key")
end

-- Shows the hovered frame's tip; a help tip only as the setting says
---@param owner Frame
---@param spec table
function ShowTip(owner, spec)
  if not IsHelp(owner, spec) then
    return DrawTip(owner, spec)
  end

  local choice = UI.HelpTipChoice()
  local under = IsTipUp() and shownOwner ~= owner and shownOwner.rtTip and shownOwner or nil
  if HelpShows() then
    DrawTip(owner, spec)
  end

  if choice ~= "always" and choice ~= "off" then
    WatchHelpKey(owner, under)
  end -- (after the draw: it ends a watch)
end

--- Runs show() after delay seconds, unless something cancels it first (leaving, another tip, a click, hiding)
local function AfterPause(owner, delay, show)
  -- (a tip with no pause stops what waits only if it shows: Tooltip.Show cancels it then)
  if not delay or delay <= 0 then
    return show()
  end

  CancelPending()
  local token = pending.token
  pending.owner = owner -- (kept while a reveal is up too, so its frame hiding or the mouse leaving takes it away)
  HideOnClick()
  C_Timer.After(delay, function()
    if pending.token == token then
      show()
    end
  end)
end

--- The full text of spec.reveals over it, if it's cut and no tip of ours is up
local function RevealIfCut(spec, module, context)
  local text = spec.reveals
  -- (cut or not is asked when the pause ends: the text may have changed while the mouse rested. UI.IsCut is looked
  -- up at the call, like every call the dev copy's session log watches)
  if text and text:IsVisible() and not IsTipUp() and Core.SafeCall(module, context, UI.IsCut, text) then
    Core.SafeCall(module, context, ShowReveal, text)
  end
end

local function OnTipEnter(owner)
  local spec = owner.rtTip
  if not spec then
    return
  end

  if not MayShow(owner, spec) then
    return
  end

  local module, context = Read(spec.module, owner), spec.context or "showing a tooltip"
  local isReveal = spec.kind == "reveal"
  AfterPause(owner, spec.delay or (isReveal and TIP.revealDelay) or 0, function()
    if isReveal then
      return RevealIfCut(spec, module, context)
    end

    ShowTip(owner, spec)
    -- (a tip with nothing to say right now, or help that's hidden, on an element whose text is cut: that text shows in
    -- full after the reveal's pause, as a reveal would)
    if spec.reveals and not IsTipUp() then
      AfterPause(owner, TIP.revealDelay, function()
        RevealIfCut(spec, module, context)
      end)
    end
  end)
end

--- After a click: the hovered frame's cut text in full on a new pause, if the mouse is still on it
RevealAgain = function(owner)
  local spec = owner.rtTip
  if not (spec and spec.reveals and owner.IsMouseOver) then
    return
  end

  local module, context = Read(spec.module, owner), spec.context or "showing a tooltip"
  AfterPause(owner, TIP.revealDelay, function()
    if not (IsUnderMouse(owner) and MayShow(owner, spec)) then
      return
    end
    RevealIfCut(spec, module, context)
  end)
end

--- Leaving a reveal's text takes only the reveal away: the mouse may still be on its row, whose own tip stays
local function OnTipLeave(owner)
  local spec = owner.rtTip
  if spec and spec.kind == "reveal" then
    if pending.owner == owner then
      CancelPending()
    end

    return
  end

  EndHelpWatch(owner)
  -- (help that isn't up leaves alone what is: the tip of the row under a mark, another add-on's)
  if spec and not HelpShows() and not IsTipOf(owner, spec) and IsHelp(owner, spec) then
    if pending.owner == owner then
      CancelPending()
    end

    return
  end

  Tooltip.Hide()
end

-- (the frame going away while its tip is up, or waits, takes the tip with it)
local function OnTipHide(owner)
  local spec = owner.rtTip
  if pending.owner == owner then
    CancelPending()
  end

  EndHelpWatch(owner)
  local tipOwner = spec and Read(spec.owner, owner) or owner
  if shownOwner and (shownOwner == owner or shownOwner == tipOwner) then
    Tooltip.Hide()
  end
end

-- A bare text can't take the mouse: a small frame over it does, and hands every click and the hover on to what's
-- under it (a list row keeps its own highlight)
local function HoverFrame(text)
  if text.rtTipHover then
    return text.rtTipHover, false
  end

  local hover = CreateFrame("Frame", nil, text:GetParent())
  hover:SetAllPoints(text)
  text.rtTipHover = hover
  return hover, true
end

--- Redraw a frame's tip while it's up, when what it says changed under the mouse
---@param frame Frame
function UI.RefreshTip(frame)
  Tooltip.Refresh(frame)
end

-- A hover tip on frame (a FontString too, for a reveal). spec = {
--   kind = "control" (default) | "reveal" | "preview" | "item",
--   title = the gold first line, text = the line under it (wraps), hint = a dim last line (what the clicks do); each
--     may be fn(frame), read each time it shows. A title that is only the frame's own text is left out.
--   lines = fn(tooltip, frame): more lines, drawn between text and hint (an item's, a list's),
--   reveals = the FontString a reveal shows in full (default: frame itself, when it's a FontString); on another
--     kind, the frame's own cut text, shown in full after the reveal's pause whenever the tip has nothing to say
--     (a row or tab whose tip shows only sometimes: one spec, so the tip wins whenever it shows),
--   when = fn(frame): it shows only while this is true,
--   data = true, false or fn(frame) giving one: whether it shows the player's own data, so it stays when help tooltips
--     are off (default: a control's tip is help, the other kinds show data),
--   owner = the frame (or fn(frame) giving the frame) that owns GameTooltip in frame's place: a small child frame on
--     the game's item buttons, which hide any tooltip they own on an empty slot,
--   anchor = "preview" | "cursor" | a frame to sit beside, in place of what the kind says,
--   delay = seconds before it shows, in place of what the kind says,
--   modifier = false: no redraw when Shift, Ctrl or Alt changes, items = true: redraw as item info arrives,
--   module = M (or fn(frame) giving it: a shared menu's rows), context = what it shows, in plain words (for error
--     messages) }.
-- A tip with no lines shows nothing. Calling it again on the same frame swaps the spec (keeping the old one's
-- reveals unless the new one names its own). A control tip wins over a reveal (its first line carries the full text): a
-- reveal asked for where a control tip is already set only shows while that tip doesn't, and so does one on a cut line
-- whose row has its own tip.
---@param frame Frame|FontString
---@param spec table
function UI.AddTip(frame, spec)
  if not frame then
    return
  end

  local isText = frame.GetObjectType and frame:GetObjectType() == "FontString"
  if spec.kind == "reveal" then
    spec.reveals = spec.reveals or (isText and frame) or nil
  end

  local owner, isNew = frame, frame.rtTip == nil
  if isText then
    owner, isNew = HoverFrame(frame)
  end

  if not owner.HookScript then
    return
  end

  if spec.kind == "reveal" and owner.rtTip and owner.rtTip.kind ~= "reveal" then
    owner.rtTip.reveals = owner.rtTip.reveals or spec.reveals
    return
  end

  -- (a tip set over a reveal Core gave the frame, like an item tip on a list row, keeps that cut text's reveal)
  if owner.rtTip and spec.reveals == nil then
    spec.reveals = owner.rtTip.reveals
  end

  owner.rtTip = spec
  if not isNew then
    return
  end

  owner:HookScript("OnEnter", OnTipEnter)
  owner:HookScript("OnLeave", OnTipLeave)
  owner:HookScript("OnHide", OnTipHide)
  if isText then
    UI.PassMouseThrough(owner)
  elseif owner.EnableMouse and owner:GetObjectType() == "Frame" then
    owner:EnableMouse(true)
  end
end
