-- RoboToolsCore, front end: options pages, part of Options.lua: what a page shows while the tour walks the settings
-- window (the Suite's guide, Options.SetGuide). A page's units (page.units: its groups and the sections outside one,
-- top to bottom) each get a state from the guide, by their header's text:
--   "current"  the one to look at now: a gold edge that pulses, with the tour's Continue inside it at its top right
--   "done"     looks as usual
--   "ahead"    washed out, and takes no clicks
--   "off"      no part of the tour (Help, a page with no step): washed out the same way
-- The window's side (the page list, the guide bubble with the section's line and Skip tour) is
-- Core/OptionsWindow.lua's. States are set as the page loads (Options.RefreshGuide, from Page:Reload); places once
-- it's laid out (Options.PlaceGuide, from Page:FitHeight).

local _, ns = ...
local Core = ns.Core
local Options = Core.Options
local SECTION, GLOW = Options.SECTION, Options.GLOW

local EDGE_LINE = 2 -- the current unit's gold edge
Options.GUIDE_LINE = EDGE_LINE -- (the bubble's link to the lit unit is as thick: Core/OptionsWindow.lua)
local OVER_CONTENT = 20 -- frame levels above the page's own widgets: the wash and the edge
local CONTINUE_WIDTH = 110 -- the tour's Continue, inside the current unit
local CONTINUE_TEXT, FINISH_TEXT = "Continue", "Finish"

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
  local pulse = edge.CreateAnimationGroup and edge:CreateAnimationGroup()
  if pulse and pulse.CreateAnimation then
    pulse:SetLooping("BOUNCE")
    local fade = pulse:CreateAnimation("Alpha")
    if fade then
      fade:SetFromAlpha(GLOW.alphaLow)
      fade:SetToAlpha(GLOW.alphaHigh)
      fade:SetDuration(GLOW.pulse)
    end
    edge.pulse = pulse
  end
  edge:Hide()
  page.guideEdge = edge
  return edge
end

-- The tour's Continue (Finish on the last step): inside the current unit, at its top right, over the unit's own
-- widgets (one per page, moved with the edge). Beside the edge on the panel, never its child: the edge's pulse would
-- fade it. page.guideContinue.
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

-- Continue's place: the current unit's top right, sliding down with the page while the unit's top is scrolled out of
-- view, never past the unit's foot (a unit taller than the window keeps its Continue in reach)
---@param page RoboTools.Page
function Options.PlaceGuideContinue(page)
  local button, edge = page.guideContinue, page.guideEdge
  if not (button and edge and button:IsShown()) then return end
  local edgeTop, edgeBottom, viewTop = edge:GetTop(), edge:GetBottom(), page.scroll and page.scroll:GetTop()
  local drop = SECTION.pad
  if type(edgeTop) == "number" and type(edgeBottom) == "number" and type(viewTop) == "number" then
    local deepest = edgeTop - edgeBottom - Options.BUTTON_HEIGHT - SECTION.pad
    drop = math.max(SECTION.pad, math.min(edgeTop - viewTop + SECTION.pad, deepest))
  end
  if button.drop == drop then return end
  button.drop = drop
  button:ClearAllPoints()
  button:SetPoint("TOPRIGHT", edge, "TOPRIGHT", -SECTION.pad, -drop)
end

-- Scrolls the page so the current unit's top, and the Continue in it, is in view: once for each unit as it lights
-- (after that the scrolling is the player's), and only when the unit isn't in view whole. A unit that starts under
-- the fold would leave Skip tour the only tour button in sight. Asked once the page is laid out and its height set
-- (Page:FitHeight; panelTop = the panel's top on screen, as it measured it).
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
-- on the tour's last step); with no guide, or on a page the tour isn't on, all of it off. Run as the page loads
-- (Page:Reload, after its rows), and by the window whenever the tour's place or flow may have changed (a module
-- unticked on the way can make this step the last one). page.units' entries get .guideState; page.guideCurrent is
-- the lit unit.
---@param page RoboTools.Page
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
  if current or page.guideEdge then
    local edge = Edge(page)
    edge:SetShown(current ~= nil)
    if edge.pulse then
      if current then edge.pulse:Play() else edge.pulse:Stop() end
    end
    local button = ContinueButton(page)
    button:SetShown(current ~= nil)
    button.drop = nil
    Options.PlaceGuideContinue(page)
    if current then
      button:SetText(Core.SafeCall(nil, "checking the tour's last step", guide.IsLast) and FINISH_TEXT
        or CONTINUE_TEXT)
    end
  end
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
      page.guideContinue.drop = nil
      Options.PlaceGuideContinue(page)
    end
  end
  if Options.PlaceGuideBubble then Options.PlaceGuideBubble() end -- (Core/OptionsWindow.lua)
end
