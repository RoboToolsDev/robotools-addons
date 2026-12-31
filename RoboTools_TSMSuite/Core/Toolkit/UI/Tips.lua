--[[
  Every hover tip in the Suite is made by UI.AddTip, so they all act and look the same. Core.Tooltip is the engine.
  A tip is help (what a thing is, what a click does) or data (the player's own things, a warning). Help follows the
  Suite's "Show help tooltips" setting, and data always shows.
]]

local _, ns = ...
local Core = ns.Core
local Theme = Core.Theme
local UI = Core.UI
local Keybinds = Core.Keybinds
local TIP = Theme.TIP

--- Settings

local KIND_ANCHOR = { preview = "preview" } -- control and item sit beside the owner
-- The help setting's choices, in the dropdown's order (keys of Keybinds.CHOICES)
UI.HELP_TIP_OFFERS = { "off", "always", "shift", "ctrl", "alt" }
local HELP_OFFERED = {}
for _, choice in ipairs(UI.HELP_TIP_OFFERS) do HELP_OFFERED[choice] = true end

--- The engine: draws the game's GameTooltip for a frame, and draws it again when a key or item info changes it

local Tooltip = {}
Core.Tooltip = Tooltip
local shownOwner, shownBuild, shownOptions -- the tip that's up: its frame, what draws it, Show's options
local pendingTip = { token = 0 } -- a tip waiting for its pause. Its token goes up on every cancel
local revealFrame -- the one frame every reveal shows in

--- Get a frame's left, right, top and bottom in screen pixels, or nil when the game can't say yet
local function GetScreenEdges(frame)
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

--- Get the tip's size in screen pixels (0 when the game can't say, or keeps it secret) and its scale
local function GetScreenSize(tooltip)
  local scale = tonumber(tooltip.GetEffectiveScale and Core.GetReadable(tooltip:GetEffectiveScale())) or 1
  local width, height = Core.GetReadable(tooltip:GetWidth()), Core.GetReadable(tooltip:GetHeight())
  return (tonumber(width) or 0) * scale, (tonumber(height) or 0) * scale, scale
end

--- Place the tip right of its target. Too near the screen's right edge it goes left, too near the bottom it goes up
local function PlaceBeside(tooltip, target)
  local width, height, scale = GetScreenSize(tooltip)
  local gap = TIP.gap * scale
  local left, right, top = GetScreenEdges(target)
  local _, screenRight = GetScreenEdges(UIParent)
  local isOnLeft = left and screenRight and right + gap + width > screenRight and left - gap - width >= 0
  local side = "TOP"
  if top and top - height < 0 then
    side = "BOTTOM"
  end

  tooltip:ClearAllPoints()
  if isOnLeft then
    tooltip:SetPoint(side .. "RIGHT", target, side .. "LEFT", -TIP.gap, 0)
  else
    tooltip:SetPoint(side .. "LEFT", target, side .. "RIGHT", TIP.gap, 0)
  end
end

--- Find the window, side panel or popup a frame sits in
local function FindEdgeFrame(frame)
  while frame do
    if frame.rtWindow then
      return frame
    end

    frame = frame.GetParent and frame:GetParent() or nil
  end
end

--- Check if a box's side is joined to another box, which leaves its corners there square
local function IsJoined(frame, side)
  local box = Theme.boxes[frame]
  local square = box and box.square or {}
  local joinedCorners = frame.rtJoined or {}
  return square["TOP" .. side]
    or square["BOTTOM" .. side]
    or joinedCorners["TOP" .. side]
    or joinedCorners["BOTTOM" .. side]
end

--- Place the tip outside its owner's window: on the right, or on the left when the right is docked or has no room
local function PlacePreview(tooltip, owner)
  local edge = FindEdgeFrame(owner)
  if not edge then
    return PlaceBeside(tooltip, owner)
  end

  local width, height, scale = GetScreenSize(tooltip)
  local gap = TIP.gap * scale
  local edgeLeft, edgeRight, edgeTop, edgeBottom = GetScreenEdges(edge)
  local _, screenRight = GetScreenEdges(UIParent)
  local _, _, ownerTop, ownerBottom = GetScreenEdges(owner)
  local hasRoomRight = not (edgeRight and screenRight) or screenRight - edgeRight >= width + gap
  local hasRoomLeft = not edgeLeft or edgeLeft >= width + gap
  local isOnLeft = (IsJoined(edge, "RIGHT") or not hasRoomRight) and hasRoomLeft and not IsJoined(edge, "LEFT")

  local side, offset = "TOP", 0
  if ownerTop and edgeTop then
    offset = (ownerTop - edgeTop) / scale
    if ownerTop - height < 0 then
      side, offset = "BOTTOM", (ownerBottom - edgeBottom) / scale
    end
  end

  tooltip:ClearAllPoints()
  if isOnLeft then
    tooltip:SetPoint(side .. "RIGHT", edge, side .. "LEFT", -TIP.gap, offset)
  else
    tooltip:SetPoint(side .. "LEFT", edge, side .. "RIGHT", TIP.gap, offset)
  end
end

--- Place the tip by options.anchor: outside the window for "preview", beside a given frame, or beside its owner
local function PlaceTooltip(tooltip, owner, anchor)
  if anchor == "preview" then
    PlacePreview(tooltip, owner)
  elseif type(anchor) == "table" then
    PlaceBeside(tooltip, anchor)
  else
    PlaceBeside(tooltip, owner)
  end
end

--- Draw the tip that's up. Returns false when it has no lines, and then nothing shows
local function DrawTooltip()
  local module, context = shownOptions.module, shownOptions.context or "showing a tooltip"
  local isAtCursor = shownOptions.anchor == "cursor"
  local gameAnchor = "ANCHOR_NONE"
  if isAtCursor then
    gameAnchor = "ANCHOR_CURSOR"
  end

  GameTooltip:SetOwner(shownOwner, gameAnchor)
  Core.RunSafely(module, context, shownBuild, GameTooltip)
  if tonumber(GameTooltip:NumLines()) == 0 then
    GameTooltip:Hide()
    return false
  end

  GameTooltip:Show()
  -- Only after Show does the game know how big it is
  if not isAtCursor then
    Core.RunSafely(module, context, PlaceTooltip, GameTooltip, shownOwner, shownOptions.anchor)
  end

  return true
end

local function StopTooltipEvents()
  Core.UnregisterEvent(Tooltip, "MODIFIER_STATE_CHANGED")
  Core.UnregisterEvent(Tooltip, "GET_ITEM_INFO_RECEIVED")
  Core.UnregisterEvent(Tooltip, "GLOBAL_MOUSE_DOWN")
end

--- Stop a tip that waits for its pause, and hide the reveal
local function CancelPending()
  pendingTip.token = pendingTip.token + 1
  pendingTip.owner = nil
  if revealFrame then
    revealFrame:Hide()
  end
end

local RevealAgain -- set below, with the reveal's pause

local function IsUnderMouse(frame)
  return frame.IsMouseOver ~= nil and frame:IsMouseOver() == true
end

-- The hovered frame with help on a held key, if the key was down at the last look, and whose data tip it covered
local helpWatch = { owner = nil, isHeld = false, frameUnder = nil }

--- Stop watching the help key. With an owner, only when it's that frame's watch
---@param owner Frame|nil
local function EndHelpWatch(owner)
  if not helpWatch.owner or (owner and helpWatch.owner ~= owner) then
    return
  end

  helpWatch.owner, helpWatch.frameUnder = nil, nil
  Core.UnregisterEvent(helpWatch, "MODIFIER_STATE_CHANGED")
end

--- Hide our tip on a click anywhere. A cut text still under the mouse spells out again after a new pause
local function OnClickWhileUp()
  -- The game may have handed GameTooltip to someone else
  if shownOwner and not GameTooltip:IsOwned(shownOwner) then
    shownOwner = nil
  end

  if shownOwner or pendingTip.owner or (revealFrame and revealFrame:IsShown()) then
    local hoveredOwner = pendingTip.owner or shownOwner
    Tooltip.Hide()
    if hoveredOwner then
      RevealAgain(hoveredOwner)
    end
  else
    StopTooltipEvents()
  end
end

local function HideOnClick()
  Core.RegisterEvent(Tooltip, "GLOBAL_MOUSE_DOWN", OnClickWhileUp, "hiding a tooltip on a click")
end

--- Draw the tip again after a key or item info changed, unless the game handed GameTooltip to someone else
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

--[[
  Show a tip for a frame. This is the engine: make a tip with UI.AddTip
  build(tooltip): adds the lines. With none, nothing shows
  options.modifier, options.items: true to draw it again on Shift, Ctrl or Alt, and as item info arrives
  options.anchor: "preview", "cursor" or a frame to sit beside, or nil for beside owner
  options.module, options.context: for error messages
]]
---@param owner Frame
---@param build fun(tooltip: GameTooltip)
---@param options table|nil
function Tooltip.Show(owner, build, options)
  shownOwner, shownBuild, shownOptions = owner, build, options or {}
  StopTooltipEvents()
  -- A row's empty tip mustn't stop a waiting reveal, or help that waits for its key
  if not DrawTooltip() then
    shownOwner, shownBuild = nil, nil
    if pendingTip.owner or (revealFrame and revealFrame:IsShown()) then
      HideOnClick()
    end

    return
  end

  CancelPending()
  -- The mouse still on the watched frame means this is the tip of the row under it, so the watch goes on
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

--- Draw a frame's tip again, if it's still up
---@param owner Frame
function Tooltip.Refresh(owner)
  if shownOwner == owner and GameTooltip:IsOwned(owner) and not DrawTooltip() then
    Tooltip.Hide()
  end
end

--- Hide the tooltip, whoever's it is, and any reveal or tip waiting for its pause
function Tooltip.Hide()
  shownOwner, shownBuild = nil, nil
  StopTooltipEvents()
  CancelPending()
  GameTooltip_Hide()
end

--- Add a line that wraps, in a theme color
---@param tooltip GameTooltip
---@param text string
---@param role RoboTools.ColorRole|"positive"|"negative"|"warning"|nil
function Tooltip.AddWrapped(tooltip, text, role)
  local r, g, b = Theme.GetRGB(role or "text")
  tooltip:AddLine(text, r, g, b, true)
end

-- Texts a tip gave our font, each with the game's own to put back, or the next tip on GameTooltip would keep ours
local gameFonts = {}
local areFontsHooked = false

--- Give the restyled texts the game's own fonts back
local function PutFontsBack()
  for fontString, font in pairs(gameFonts) do
    if font then
      fontString:SetFontObject(font)
    end

    gameFonts[fontString] = nil
  end
end

--- Put a theme font and color on one of GameTooltip's texts, until the tooltip clears or hides
local function RestyleText(fontString, role, r, g, b)
  local font = Theme.GetFont(role)
  if not (font and fontString and fontString.SetFontObject and fontString.GetFontObject) then
    return
  end

  if not areFontsHooked then
    areFontsHooked = true
    GameTooltip:HookScript("OnHide", PutFontsBack)
    if GameTooltip.HasScript and GameTooltip:HasScript("OnTooltipCleared") then
      GameTooltip:HookScript("OnTooltipCleared", PutFontsBack)
    end
  end

  if gameFonts[fontString] == nil then
    gameFonts[fontString] = fontString:GetFontObject() or false
  end

  fontString:SetFontObject(font)
  fontString:SetTextColor(r, g, b) -- after the font, which brings its own color
end

--- Add a line with a label and a value. The value's digits are all one width, so values made for columns line up
---@param tooltip GameTooltip
---@param label string
---@param value string
---@param labelRole RoboTools.ColorRole|nil the label's color (default the text color)
function Tooltip.AddColumnLine(tooltip, label, value, labelRole)
  local labelR, labelG, labelB = Theme.GetColor(labelRole or "text")
  local valueR, valueG, valueB = Theme.GetColor("text")
  tooltip:AddDoubleLine(label, value, labelR, labelG, labelB, valueR, valueG, valueB)

  local tooltipName, lineNumber = tooltip.GetName and tooltip:GetName(), tonumber(tooltip:NumLines())
  if not (tooltipName and lineNumber) then
    return
  end

  RestyleText(_G[tooltipName .. "TextLeft" .. lineNumber], "text", labelR, labelG, labelB)
  RestyleText(_G[tooltipName .. "TextRight" .. lineNumber], "number", valueR, valueG, valueB)
end

--- The reveal: a cut line's full text, in our own box right over it

--- Check if a text is cut off. The game's own answer isn't proven in this client, so its width is measured too
---@param text FontString
---@return boolean
function UI.IsCut(text)
  if text.IsTruncated and text:IsTruncated() == true then
    return true
  end

  local neededWidth = tonumber(text.GetUnboundedStringWidth and text:GetUnboundedStringWidth())
  local shownWidth = tonumber(text:GetWidth())
  return neededWidth ~= nil and shownWidth ~= nil and neededWidth > shownWidth + 0.5
end

--- Get the reveal's one box, made at the first reveal
local function GetRevealFrame()
  if revealFrame then
    return revealFrame
  end

  local frame = CreateFrame("Frame", "RoboToolsRevealTip", UIParent, UI.BACKDROP_TEMPLATE)
  frame:SetFrameStrata("TOOLTIP")
  frame:EnableMouse(false) -- the mouse stays on the line under it
  UI.AddMenuBox(frame)
  frame.text = frame:CreateFontString(nil, "OVERLAY")
  frame.text:SetPoint("TOPLEFT", frame, "TOPLEFT", TIP.pad, -TIP.pad)
  frame.text:SetWordWrap(true)
  frame:Hide()
  revealFrame = frame
  return frame
end

--- Give the reveal's label the text's font, color, side and words. Returns the side
local function CopyTextLook(label, text)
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
  return justify
end

--- Show a text's full words over it, in its own font and color, and at its own size on screen
local function ShowReveal(text)
  local frame = GetRevealFrame()
  local label = frame.text
  local justify = CopyTextLook(label, text)

  local fullWidth = tonumber(text.GetUnboundedStringWidth and text:GetUnboundedStringWidth())
  local width = math.min(fullWidth or TIP.maxWidth, TIP.maxWidth)
  label:SetWidth(width)
  local height = tonumber(label:GetStringHeight()) or tonumber(text:GetHeight()) or 0
  frame:SetSize(width + 2 * TIP.pad, height + 2 * TIP.pad)

  local textScale = tonumber(text.GetEffectiveScale and text:GetEffectiveScale())
  local parentScale = tonumber(UIParent.GetEffectiveScale and UIParent:GetEffectiveScale())
  if textScale and parentScale and parentScale > 0 then
    frame:SetScale(textScale / parentScale)
  end

  -- The box's words land right on the text's, so it hangs out by its pad
  local point, offset = "TOP", 0
  if justify == "LEFT" then
    point, offset = "TOPLEFT", -TIP.pad
  elseif justify == "RIGHT" then
    point, offset = "TOPRIGHT", TIP.pad
  end

  frame:ClearAllPoints()
  frame:SetPoint(point, text, point, offset, TIP.pad)
  frame:Show()
  HideOnClick()
end

--- What a tip says

--- Read a value that may be a function of the hovered frame
local function ReadValue(value, owner)
  if type(value) == "function" then
    return value(owner)
  end

  return value
end

--- Get the words a frame shows itself, so a title that repeats them is left out
local function GetOwnText(frame)
  local ownText = frame.GetText and frame:GetText()
  return type(ownText) == "string" and ownText or nil
end

--- Add a tip's lines: title, text, the spec's own and the hint
local function AddTipLines(tooltip, spec, owner)
  local title = ReadValue(spec.title, owner)
  if title and title ~= "" and title ~= GetOwnText(owner) then
    tooltip:AddLine(title, Theme.GetColor("accent"))
  end

  local text = ReadValue(spec.text, owner)
  if text and text ~= "" then
    Tooltip.AddWrapped(tooltip, text)
  end

  if spec.lines then
    spec.lines(tooltip, owner)
  end

  local hint = ReadValue(spec.hint, owner)
  if hint and hint ~= "" then
    Tooltip.AddWrapped(tooltip, hint, "textDim")
  end
end

--- Draw a control, preview or item tip for the hovered frame
local function DrawTip(owner, spec)
  local kind = spec.kind or "control"
  Tooltip.Show(ReadValue(spec.owner, owner) or owner, function(tooltip)
    AddTipLines(tooltip, spec, owner)
  end, {
    module = ReadValue(spec.module, owner),
    context = spec.context,
    anchor = spec.anchor or KIND_ANCHOR[kind],
    modifier = spec.modifier ~= false,
    items = spec.items or (kind == "item"),
  })
end

--- Check if a tip of ours is up, which keeps a reveal away
local function IsTipUp()
  return shownOwner ~= nil and GameTooltip:IsOwned(shownOwner)
end

--- Check if the tip that's up is this frame's
local function IsTipOf(owner, spec)
  return IsTipUp() and (shownOwner == owner or shownOwner == ReadValue(spec.owner, owner))
end

--- Help tips: shown always, never, or while a key is held ("Show help tooltips")

--- Get the saved choice. Suite.lua puts its own function in place of this
---@return string|nil
function UI.GetSavedHelpTipChoice()
  return nil
end

--- Get the help setting's choice that's in effect
---@return string choice one of UI.HELP_TIP_OFFERS (nothing saved, or a value this version doesn't know = always)
function UI.GetHelpTipChoice()
  local choice = UI.GetSavedHelpTipChoice()
  return HELP_OFFERED[choice or ""] and choice or "always"
end

local function IsHelpKeyHeld()
  return Keybinds.IsChoiceHeld(UI.GetHelpTipChoice())
end

--- Check if a tip is help right now. A control's is and the other kinds aren't, unless spec.data says otherwise
local function IsHelp(owner, spec)
  if spec.data == nil then
    return (spec.kind or "control") == "control"
  end

  if type(spec.data) ~= "function" then
    return not spec.data
  end

  return not Core.RunSafely(ReadValue(spec.module, owner), spec.context or "showing a tooltip", spec.data, owner)
end

--- Ask spec.when if the tip may show. Never kept, since it can change while the mouse rests there
local function CanShow(owner, spec)
  return not spec.when
    or Core.RunSafely(ReadValue(spec.module, owner), spec.context or "showing a tooltip", spec.when, owner)
end

local ShowTip -- set below

--- Take down help whose key was let go, and bring back the row's tip or the reveal it covered
local function RestoreCoveredTip(owner)
  Tooltip.Hide()

  local frameUnder = helpWatch.frameUnder
  if frameUnder and IsUnderMouse(frameUnder) then
    local specUnder = frameUnder.rtTip
    if specUnder and not IsHelp(frameUnder, specUnder) and CanShow(frameUnder, specUnder) then
      return DrawTip(frameUnder, specUnder)
    end
  end

  RevealAgain(owner)
end

--- Show the hovered frame's help as the key goes down. As it comes up, bring back what the help covered
local function OnHelpKey()
  local owner, isHeld = helpWatch.owner, IsHelpKeyHeld()
  -- A second Shift key changes nothing
  if not owner or isHeld == helpWatch.isHeld then
    return
  end

  helpWatch.isHeld = isHeld
  local spec = owner.rtTip
  if isHeld then
    -- A button turned off under the mouse never hears it leave, so ask where the mouse is
    if owner.IsMouseOver and owner:IsMouseOver() == false then
      return EndHelpWatch()
    end

    if CanShow(owner, spec) then
      ShowTip(owner, spec)
    end
  elseif IsTipOf(owner, spec) and IsHelp(owner, spec) then
    RestoreCoveredTip(owner)
  end
end

local function WatchHelpKey(owner, frameUnder)
  helpWatch.owner, helpWatch.isHeld, helpWatch.frameUnder = owner, IsHelpKeyHeld(), frameUnder
  Core.RegisterEvent(helpWatch, "MODIFIER_STATE_CHANGED", OnHelpKey, "showing help on a held key")
end

--- Show the hovered frame's tip, or its help when the setting says so
---@param owner Frame
---@param spec table
function ShowTip(owner, spec)
  if not IsHelp(owner, spec) then
    return DrawTip(owner, spec)
  end

  local choice = UI.GetHelpTipChoice()
  local frameUnder = nil
  if IsTipUp() and shownOwner ~= owner and shownOwner.rtTip then
    frameUnder = shownOwner
  end

  if IsHelpKeyHeld() then
    DrawTip(owner, spec)
  end

  -- After the draw, which can end a watch
  if choice ~= "always" and choice ~= "off" then
    WatchHelpKey(owner, frameUnder)
  end
end

--- The mouse coming and going

--- Run show() after a delay, unless something cancels it first
local function RunAfterPause(owner, delay, show)
  -- With no pause, what waits is only stopped if this tip shows (Tooltip.Show)
  if not delay or delay <= 0 then
    return show()
  end

  CancelPending()
  local token = pendingTip.token
  pendingTip.owner = owner -- kept while a reveal is up, so its frame hiding or the mouse leaving takes it away
  HideOnClick()
  C_Timer.After(delay, function()
    if pendingTip.token == token then
      show()
    end
  end)
end

--- Show the full text of spec.reveals over it, if it's cut and no tip of ours is up
local function RevealIfCut(spec, module, context)
  local text = spec.reveals
  -- Asked now, since the text may have changed. UI.IsCut is looked up here so the dev copy's session log can watch it
  if text and text:IsVisible() and not IsTipUp() and Core.RunSafely(module, context, UI.IsCut, text) then
    Core.RunSafely(module, context, ShowReveal, text)
  end
end

--- Show the hovered frame's tip or reveal, after its pause
local function OnTipEnter(owner)
  local spec = owner.rtTip
  if not spec then
    return
  end

  if not CanShow(owner, spec) then
    return
  end

  local module, context = ReadValue(spec.module, owner), spec.context or "showing a tooltip"
  local isReveal = spec.kind == "reveal"
  RunAfterPause(owner, spec.delay or (isReveal and TIP.revealDelay) or 0, function()
    if isReveal then
      return RevealIfCut(spec, module, context)
    end

    ShowTip(owner, spec)
    -- When the tip has nothing to say, or is help that's hidden, a cut text still shows in full after a pause
    if spec.reveals and not IsTipUp() then
      RunAfterPause(owner, TIP.revealDelay, function()
        RevealIfCut(spec, module, context)
      end)
    end
  end)
end

--- Show the hovered frame's cut text in full after a new pause, if the mouse is still on it
---@param owner Frame
function RevealAgain(owner)
  local spec = owner.rtTip
  if not (spec and spec.reveals and owner.IsMouseOver) then
    return
  end

  local module, context = ReadValue(spec.module, owner), spec.context or "showing a tooltip"
  RunAfterPause(owner, TIP.revealDelay, function()
    if not (IsUnderMouse(owner) and CanShow(owner, spec)) then
      return
    end

    RevealIfCut(spec, module, context)
  end)
end

--- Take a frame's tip away as the mouse leaves. A reveal goes alone: the mouse may still be on its row
local function OnTipLeave(owner)
  local spec = owner.rtTip
  if spec and spec.kind == "reveal" then
    if pendingTip.owner == owner then
      CancelPending()
    end

    return
  end

  EndHelpWatch(owner)
  -- Help that isn't up leaves alone what is: the tip of the row under it, or another add-on's
  if spec and not IsHelpKeyHeld() and not IsTipOf(owner, spec) and IsHelp(owner, spec) then
    if pendingTip.owner == owner then
      CancelPending()
    end

    return
  end

  Tooltip.Hide()
end

--- Take a frame's tip away when the frame hides
local function OnTipHide(owner)
  local spec = owner.rtTip
  if pendingTip.owner == owner then
    CancelPending()
  end

  EndHelpWatch(owner)
  local tipOwner = spec and ReadValue(spec.owner, owner) or owner
  if shownOwner and (shownOwner == owner or shownOwner == tipOwner) then
    Tooltip.Hide()
  end
end

--- Get the frame that takes the mouse for a bare text, which can't, and if it was just made
local function GetHoverFrame(text)
  if text.rtTipHover then
    return text.rtTipHover, false
  end

  local hover = CreateFrame("Frame", nil, text:GetParent())
  hover:SetAllPoints(text)
  text.rtTipHover = hover
  return hover, true
end

--- Put a reveal and the frame's other tip together. False when the other tip stays and this one is left out
local function MergeReveal(owner, spec)
  -- The frame's other tip wins: the reveal only shows while that one has nothing to say
  if spec.kind == "reveal" and owner.rtTip and owner.rtTip.kind ~= "reveal" then
    owner.rtTip.reveals = owner.rtTip.reveals or spec.reveals
    return false
  end

  -- A tip set over a reveal keeps that cut text's reveal
  if owner.rtTip and spec.reveals == nil then
    spec.reveals = owner.rtTip.reveals
  end

  return true
end

--- Hook a frame's tip to the mouse, once. A bare text's hover frame hands clicks on
local function HookTip(owner, isText)
  owner:HookScript("OnEnter", OnTipEnter)
  owner:HookScript("OnLeave", OnTipLeave)
  owner:HookScript("OnHide", OnTipHide)
  if isText then
    UI.PassMouseThrough(owner)
  elseif owner.EnableMouse and owner:GetObjectType() == "Frame" then
    owner:EnableMouse(true)
  end
end

--- UI.AddTip: the one way to give something a hover tip

--- Draw a frame's tip again while it's up, for when what it says changed
---@param frame Frame
function UI.RefreshTip(frame)
  Tooltip.Refresh(frame)
end

--[[
  Give a frame a hover tip. On a frame that has one, this swaps its spec
  spec.kind: "control" unless given, right away beside the frame
    "reveal": a cut text in full, right over it after a pause
    "preview": a list of what a click would do, outside the window's edge so the window stays in view
    "item": right away beside the row, and drawn again as item info arrives
  spec.title, spec.text, spec.hint: a gold first line, the text under it, a dim last line. Each can be callback(frame)
  spec.lines(tooltip, frame): adds more lines between text and hint
  spec.reveals: the text a reveal shows, or nil when frame is that text. On another kind, shown when no tip is up
  spec.when(frame): the tip shows only while this is true
  spec.data: if it shows the player's own data, so help tooltips off doesn't hide it. true, false or callback(frame)
    nil: a control's tip is help, and the other kinds show data
  spec.owner: a frame, or callback(frame), to own GameTooltip in frame's place. For the game's item buttons, which hide
    any tooltip they own on an empty slot
  spec.anchor: "preview", "cursor" or a frame to sit beside, in place of the kind's
  spec.delay: seconds before it shows, in place of the kind's
  spec.modifier: false for no redraw on Shift, Ctrl or Alt
  spec.items: true to draw it again as item info arrives
  spec.module, spec.context: for error messages. module can be callback(frame)
]]
---@param frame Frame|FontString
---@param spec table
function UI.AddTip(frame, spec)
  if not frame then
    return
  end

  local isText = frame.GetObjectType and frame:GetObjectType() == "FontString"
  if spec.kind == "reveal" and isText and not spec.reveals then
    spec.reveals = frame
  end

  local owner, isNew = frame, frame.rtTip == nil
  if isText then
    owner, isNew = GetHoverFrame(frame)
  end

  if not owner.HookScript or not MergeReveal(owner, spec) then
    return
  end

  owner.rtTip = spec
  if isNew then
    HookTip(owner, isText)
  end
end
