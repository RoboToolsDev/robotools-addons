-- RoboToolsCore, front end: options pages, part of Options.lua: what a page shows while the tour walks the settings
-- window (the Suite's guide, Options.SetGuide). A page's units (page.units: its groups and the sections outside one,
-- top to bottom) each get a state from the guide, by their header's text:
--   "current"  the one to look at now: a gold edge that pulses, with the tour's Continue inside it, glowing, in a
--              strip of its own at its foot
--   "done"     looks as usual
--   "ahead"    washed out, and takes no clicks
--   "off"      no part of the tour (Help, a page with no step): washed out the same way
-- The window's side (the page list, the guide bubble with the section's line and Skip tour) is
-- Core/Toolkit/OptionsWindow.lua's. States are set as the page loads (Options.RefreshGuide, from Page:Reload); places
-- once it's laid out (Options.PlaceGuide, from Page:FitHeight). The "do this next" glow around a button
-- (Options.Glow) is here too: the tour owns it while it runs, the pages use it the rest of the time.

local _, ns = ...
local Core = ns.Core
local Options = Core.Options
local SECTION = Options.SECTION

-- The "do this next" glow: how far it reaches past its button, the width of each of its two ends, and its pulse
-- (alpha low to high and back, seconds each way)
local GLOW = { pad = 6, cap = 14, alphaLow = 0.35, alphaHigh = 1, pulse = 0.8 }
Options.GLOW = GLOW -- (the bubble's edge pulses in the same time: Core/Toolkit/OptionsWindow.lua)
local GLOW_ART = "Interface\\Buttons\\UI-Panel-Button-Glow"
-- Across the picture: its left end, its middle and its right end, each from one number to the next
local GLOW_CUTS = { 0, 0.125, 0.603, 0.728 }
local GLOW_FOOT = 0.609375 -- down the picture: where the glow stops

local EDGE_LINE = 2 -- the current unit's gold edge
Options.GUIDE_LINE = EDGE_LINE -- (the bubble's link to the lit unit is as thick: Core/Toolkit/OptionsWindow.lua)
local OVER_CONTENT = 20 -- frame levels above the page's own widgets: the wash and the edge
local CONTINUE_WIDTH = 110 -- the tour's Continue, inside the current unit
local CONTINUE_TEXT, FINISH_TEXT = "Continue", "Finish"
-- the strip the current unit grows at its foot for Continue: the button, and the air between it and the unit's last row
local CONTINUE_ROOM = Options.BUTTON_HEIGHT + SECTION.pad

-- ============================================================================
-- The glow
-- ============================================================================

-- A frame's or a texture's pulse between the glow's two alphas (nil where the client has none); the caller plays it
local function AddPulse(region)
  local pulse = region.CreateAnimationGroup and region:CreateAnimationGroup()
  if not (pulse and pulse.CreateAnimation) then return nil end
  pulse:SetLooping("BOUNCE")
  local fade = pulse:CreateAnimation("Alpha")
  if fade then
    fade:SetFromAlpha(GLOW.alphaLow)
    fade:SetToAlpha(GLOW.alphaHigh)
    fade:SetDuration(GLOW.pulse)
  end
  return pulse
end

-- One of the glow's three parts (1 the left end, 2 the middle, 3 the right end), behind the button's own look
local function GlowPart(button, index)
  local part = button:CreateTexture(nil, "BACKGROUND")
  part:SetTexture(GLOW_ART)
  part:SetTexCoord(GLOW_CUTS[index], GLOW_CUTS[index + 1], 0, GLOW_FOOT)
  part:SetBlendMode("ADD")
  part:SetVertexColor(Options.RGB("key"))
  part.pulse = AddPulse(part)
  return part
end

-- A soft pulsing glow around a button: "do this next" (the Suite page's setup steps that aren't done yet, the tour's
-- Continue, the tour's page in the list). Options.Glow(button, on) turns it on / off; made the first time it's
-- turned on. While the tour runs it owns the one glow (Options.Guide), so the pages' own stay off; guided = true is
-- its own. Three parts: two ends of a set width and a middle that stretches between them, so the glow goes all the
-- way round a button of any width (one stretched picture pulled its right end inside a wide one). button.rtGlow is
-- the middle, its .ends the other two.
---@param button Button
---@param on boolean
---@param guided boolean|nil
function Options.Glow(button, on, guided)
  if on and not guided and Options.Guide() then on = false end
  local glow = button.rtGlow
  if not glow then
    if not on then return end
    local left, right = GlowPart(button, 1), GlowPart(button, 3)
    glow = GlowPart(button, 2)
    left:SetPoint("TOPLEFT", -GLOW.pad, GLOW.pad)
    left:SetPoint("BOTTOMLEFT", -GLOW.pad, -GLOW.pad)
    left:SetWidth(GLOW.cap)
    right:SetPoint("TOPRIGHT", GLOW.pad, GLOW.pad)
    right:SetPoint("BOTTOMRIGHT", GLOW.pad, -GLOW.pad)
    right:SetWidth(GLOW.cap)
    glow:SetPoint("TOPLEFT", left, "TOPRIGHT")
    glow:SetPoint("BOTTOMRIGHT", right, "BOTTOMLEFT")
    glow.ends = { left, right }
    button.rtGlow = glow
  end
  for _, part in ipairs({ glow, glow.ends[1], glow.ends[2] }) do
    part:SetShown(on and true or false)
    if part.pulse then
      if on then part.pulse:Play() else part.pulse:Stop() end
    end
  end
end

-- ============================================================================
-- The guide
-- ============================================================================

-- The guide the window and the pages follow, or nil (no tour running)
local guide

-- The tour starts (a guide) or ends (nil). A guide is a table of functions:
--   PageState(page) and SectionState(page, headerText) -> "current" | "done" | "ahead" | "off"
--   CurrentPage() -> the page the tour is on; IsLast() -> whether Continue is the last one (it reads Finish)
--   Text() -> the lit section's line for the bubble
--   Continue(), Skip() -> the two clicks
-- The window and every open page show the change at once.
---@param newGuide table|nil
function Options.SetGuide(newGuide)
  guide = newGuide
  Options.SetReloadNeeded(Options.reloadNeeded) -- (no Reload UI button while guided)
  if Options.RefreshGuideWindow then Options.RefreshGuideWindow() end
  Options.ReloadOpenPages()
end

-- The guide running now, or nil
---@return table|nil
function Options.Guide()
  return guide
end

-- A page's state in the guide (nil with no guide)
---@param page RoboTools.Page
---@return string|nil
function Options.GuidePageState(page)
  if not guide then return nil end
  return Core.SafeCall(nil, "checking the tour's page", guide.PageState, page)
end

-- Whether a page shows a unit (a group, or a section outside one) under this header: only those can light, so a
-- step's section hidden for now, or one inside a group, is passed over
---@param page RoboTools.Page
---@param name string
---@return boolean
function Options.HasGuideUnit(page, name)
  for _, unit in ipairs(page.units or {}) do
    if unit.header:GetText() == name and unit.header:IsShown() then return true end
  end
  return false
end

-- A unit's state in the guide (nil with no guide)
local function UnitState(page, unit)
  if not guide then return nil end
  return Core.SafeCall(nil, "checking the tour's section", guide.SectionState, page, unit.header:GetText())
end

-- ============================================================================
-- What a unit shows
-- ============================================================================

-- The wash over a unit ahead (or with no step): the window's own fill, see-through, over the unit's widgets, taking
-- every click so nothing under it can be used
local function Wash(page, unit)
  if unit.wash then return unit.wash end
  local wash = CreateFrame("Frame", nil, page.panel)
  wash.rtSectionBox = true -- (not content: FitHeight skips it)
  wash:SetFrameLevel(page.panel:GetFrameLevel() + OVER_CONTENT)
  wash:EnableMouse(true)
  wash.fill = wash:CreateTexture(nil, "BACKGROUND")
  wash.fill:SetAllPoints()
  wash:Hide()
  unit.wash = wash
  return wash
end

-- The pulsing gold edge around the current unit (one per page, moved to whichever unit is current)
local function Edge(page)
  if page.guideEdge then return page.guideEdge end
  local edge = CreateFrame("Frame", nil, page.panel)
  edge.rtSectionBox = true
  edge:SetFrameLevel(page.panel:GetFrameLevel() + OVER_CONTENT)
  edge.lines = {}
  for _, side in ipairs({ "TOP", "BOTTOM", "LEFT", "RIGHT" }) do
    local line = edge:CreateTexture(nil, "OVERLAY")
    local isFlat = side == "TOP" or side == "BOTTOM"
    line:SetPoint(isFlat and (side .. "LEFT") or ("TOP" .. side), edge, isFlat and (side .. "LEFT") or ("TOP" .. side))
    line:SetPoint(isFlat and (side .. "RIGHT") or ("BOTTOM" .. side), edge,
      isFlat and (side .. "RIGHT") or ("BOTTOM" .. side))
    if isFlat then line:SetHeight(EDGE_LINE) else line:SetWidth(EDGE_LINE) end
    edge.lines[#edge.lines + 1] = line
  end
  edge.pulse = AddPulse(edge)
  edge:Hide()
  page.guideEdge = edge
  return edge
end

-- The tour's Continue (Finish on the last step): inside the current unit, at its foot on the right, in the strip the
-- unit grows for it (SetFootRoom), with the gold glow of a "do this next" button (Options.Glow, the tour's own), which
-- pulses with the edge. One per page, moved with the edge. Beside the edge on the panel, never its child: the edge's
-- pulse would fade it. page.guideContinue.
local function ContinueButton(page)
  if page.guideContinue then return page.guideContinue end
  local button = Options.SmallButton(page.panel, CONTINUE_TEXT, CONTINUE_WIDTH)
  button.rtSectionBox = true -- (not content: FitHeight skips it)
  button:SetFrameLevel(page.panel:GetFrameLevel() + OVER_CONTENT + 1)
  button:SetScript("OnClick", Core.Guard(nil, "moving on in the tour", function()
    if guide then guide.Continue() end
  end))
  -- (the page scrolls under it: it stays in view while its unit does)
  button:SetScript("OnUpdate", function() Options.PlaceGuideContinue(page) end)
  button:Hide()
  page.guideContinue = button
  return button
end

-- Continue's place: the current unit's foot, on the right, sliding up with the page while the unit's foot is under
-- the view, never past the unit's top (a unit taller than the window keeps its Continue in reach: there it lies over
-- the unit's own rows until its strip scrolls into view)
---@param page RoboTools.Page
function Options.PlaceGuideContinue(page)
  local button, edge = page.guideContinue, page.guideEdge
  if not (button and edge and button:IsShown()) then return end
  local edgeTop, edgeBottom = edge:GetTop(), edge:GetBottom()
  local viewBottom = page.scroll and page.scroll:GetBottom()
  local rise = SECTION.pad
  if type(edgeTop) == "number" and type(edgeBottom) == "number" and type(viewBottom) == "number" then
    local highest = edgeTop - edgeBottom - Options.BUTTON_HEIGHT - SECTION.pad
    rise = math.max(SECTION.pad, math.min(viewBottom - edgeBottom + SECTION.pad, highest))
  end
  if button.rise == rise then return end
  button.rise = rise
  button:ClearAllPoints()
  button:SetPoint("BOTTOMRIGHT", edge, "BOTTOMRIGHT", -SECTION.pad, rise)
end

-- The unit under `current` on its page: the next one whose header shows (nil = current is the page's last)
local function UnitUnder(page, current)
  local found
  for _, unit in ipairs(page.units) do
    if found and unit.header:IsShown() then return unit end
    if unit == current then found = true end
  end
end

-- Hangs a unit's header where its page put it (unit.place: Page:Header / Page:Group), `drop` lower
local function PlaceHeader(unit, drop)
  local place = unit.place
  unit.header:ClearAllPoints()
  unit.header:SetPoint("TOPLEFT", place.anchor, "BOTTOMLEFT", place.x, place.y - drop)
end

-- Makes the room for Continue at the current unit's foot: the unit under it starts CONTINUE_ROOM lower, so the
-- current one's box (and the edge on it) runs that much further down; the page's last unit grows by as much instead
-- (Options.GuideFootRoom, asked as the page is fitted). A unit under it whose header its page placed itself (no
-- unit.place) stays put: Continue then lies over the current unit's last row. With no current unit, or another one,
-- the unit moved before goes back. page.guideLowered = the unit started lower; page.guideFootRoom = the last unit's
-- extra. Returns whether the page's layout changed (it needs fitting again).
local function SetFootRoom(page, current)
  local under = current and UnitUnder(page, current)
  local lowered = under and under.place and under or nil
  local footRoom = (current and not under) and CONTINUE_ROOM or 0
  local changed = page.guideLowered ~= lowered or (page.guideFootRoom or 0) ~= footRoom
  if page.guideLowered ~= lowered then
    if page.guideLowered then PlaceHeader(page.guideLowered, 0) end
    if lowered then PlaceHeader(lowered, CONTINUE_ROOM) end
    page.guideLowered = lowered
  end
  page.guideFootRoom = footRoom
  return changed
end

-- How much taller the page's last unit is for the tour's Continue (0 with none there): Page:FitHeight lowers the
-- page's foot by it
---@param page RoboTools.Page
---@return number
function Options.GuideFootRoom(page)
  return page.guideFootRoom or 0
end

-- Scrolls the page so the current unit's top is in view (its Continue stays at the view's foot until the unit's own
-- foot is): once for each unit as it lights (after that the scrolling is the player's), and only when the unit isn't
-- in view whole. A unit that starts under the fold would leave Skip tour the only tour button in sight. Asked once
-- the page is laid out and its height set (Page:FitHeight; panelTop = the panel's top on screen, as it measured it).
---@param page RoboTools.Page
---@param panelTop number
function Options.ShowGuideUnit(page, panelTop)
  local current = page.guideCurrent
  if page.guideShown == current then return end
  if not current then
    page.guideShown = nil
    return
  end
  local scroll = page.scroll
  local viewHeight = scroll and scroll:GetHeight()
  if not current.laidOut or type(viewHeight) ~= "number" or viewHeight <= 0 then return end -- (asked again once it is)
  page.guideShown = current
  local scrolled = tonumber(scroll:GetVerticalScroll()) or 0
  local top, bottom = panelTop - (current.top + SECTION.pad), panelTop - current.bottom
  if top >= scrolled and bottom <= scrolled + viewHeight then return end
  local range = math.max(0, (tonumber(scroll.contentHeight) or 0) - viewHeight)
  local target = math.max(0, math.min(top - SECTION.between, range))
  if target == scrolled then return end
  -- (the list first, then its bar's thumb)
  scroll:SetVerticalScroll(target)
  if scroll.ScrollBar then scroll.ScrollBar:SetValue(target) end
end

-- Sets what each unit shows by its state: the wash on, the edge on the current one with Continue inside it (Finish
-- on the tour's last step) and the room for it; with no guide, or on a page the tour isn't on, all of it off. Run as
-- the page loads (Page:Reload, after its rows, before it is fitted), and by the window whenever the tour's place or
-- flow may have changed (a module unticked on the way can make this step the last one). page.units' entries get
-- .guideState; page.guideCurrent is the lit unit. Returns whether the page's layout changed (Continue's room came,
-- went or moved): a caller that doesn't fit the page anyway does it then.
---@param page RoboTools.Page
---@return boolean
function Options.RefreshGuide(page)
  local current
  for _, unit in ipairs(page.units or {}) do
    local state = UnitState(page, unit)
    unit.guideState = state
    local washed = (state == "ahead" or state == "off") and unit.header:IsShown()
    if washed or unit.wash then Wash(page, unit):SetShown(washed) end
    if state == "current" and unit.header:IsShown() then current = unit end
  end
  page.guideCurrent = current
  local changed = false
  if current or page.guideEdge then
    changed = SetFootRoom(page, current)
    local edge = Edge(page)
    edge:SetShown(current ~= nil)
    if edge.pulse then
      if current then edge.pulse:Play() else edge.pulse:Stop() end
    end
    local button = ContinueButton(page)
    button:SetShown(current ~= nil)
    Options.Glow(button, current ~= nil, true)
    button.rise = nil
    Options.PlaceGuideContinue(page)
    if current then
      button:SetText(Core.SafeCall(nil, "checking the tour's last step", guide.IsLast) and FINISH_TEXT
        or CONTINUE_TEXT)
    end
  end
  return changed
end

-- Places the wash and the edge over the units as they are laid out now (Page:FitHeight, after the section boxes;
-- panelTop = the panel's top on screen, as FitHeight measured it), then the window's bubble beside the lit one. The
-- colors are read again each time, so a theme switch follows.
---@param page RoboTools.Page
---@param panelTop number
function Options.PlaceGuide(page, panelTop)
  local function Over(frame, unit)
    local top = unit.top + SECTION.pad - panelTop
    frame:ClearAllPoints()
    frame:SetPoint("TOPLEFT", page.panel, "TOPLEFT", SECTION.side, top)
    frame:SetPoint("BOTTOMRIGHT", page.panel, "TOPRIGHT", -SECTION.side, unit.bottom - panelTop)
  end
  for _, unit in ipairs(page.units or {}) do
    if unit.wash and unit.wash:IsShown() and unit.laidOut then
      Over(unit.wash, unit)
      local r, g, b = Options.RGB("wash")
      unit.wash.fill:SetColorTexture(r, g, b, Core.Theme.DIM_ALPHA)
    end
  end
  local current = page.guideCurrent
  if current and current.laidOut then
    local edge = Edge(page)
    Over(edge, current)
    for _, line in ipairs(edge.lines) do line:SetColorTexture(Options.RGB("key")) end
    if page.guideContinue then
      page.guideContinue.rise = nil
      Options.PlaceGuideContinue(page)
    end
  end
  if Options.PlaceGuideBubble then Options.PlaceGuideBubble() end -- (Core/Toolkit/OptionsWindow.lua)
end
