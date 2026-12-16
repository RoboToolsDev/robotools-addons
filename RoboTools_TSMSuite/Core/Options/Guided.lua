-- RoboToolsCore, front end: options pages, part of Options.lua: the guided mode a page shows while the setup walks
-- the settings window (the Suite's guide, Options.SetGuide). A page's units (page.units: its groups and the sections
-- outside one, top to bottom) each get a state from the guide, by their header's text:
--   "current"  the one to look at now: a gold edge that pulses, and Continue at its bottom middle (Set up on the last)
--   "done"     looks as usual
--   "ahead"    washed out, and takes no clicks
--   "off"      no part of the setup (Help, a page with no step): washed out the same way
-- The page makes room under the current unit by moving the next unit's header down (Page:Header keeps where it put
-- it, header.rtPlace). The window's side (the page list, the footer's Set up and Cancel) is Core/OptionsWindow.lua's.
-- States are set as the page loads (Options.RefreshGuide, from Page:Reload); places once it's laid out
-- (Options.PlaceGuide, from Page:FitHeight).

local _, ns = ...
local Core = ns.Core
local Options = Core.Options
local SECTION, GLOW = Options.SECTION, Options.GLOW

local CONTINUE_WIDTH = 140
local CONTINUE_PAD = Core.Theme.SIZE.pad -- Continue's air above and below, inside the current unit's box
local CONTINUE_ROOM = Options.BUTTON_HEIGHT + 2 * CONTINUE_PAD -- the room the page makes for it
local EDGE_LINE = 2 -- the current unit's gold edge
local OVER_CONTENT = 20 -- frame levels above the page's own widgets: the wash and the edge
local OVER_WASH = 5 -- and Continue above the wash
local CONTINUE_TEXT, SET_UP_TEXT = "Continue", "Set up"

-- ============================================================================
-- The guide
-- ============================================================================

-- The guide the window and the pages follow, or nil (no guided setup running)
local guide

-- The guided setup starts (a guide) or ends (nil). A guide is a table of functions:
--   PageState(page) and SectionState(page, headerText) -> "current" | "done" | "ahead" | "off"
--   CurrentPage() -> the page the setup is on; IsLast() -> whether Continue is the last one (it reads Set up)
--   Continue(), SetUp(), Cancel() -> the three clicks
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
  return Core.SafeCall(nil, "checking the setup's page", guide.PageState, page)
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
  return Core.SafeCall(nil, "checking the setup's section", guide.SectionState, page, unit.header:GetText())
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

-- Continue (Set up on the last step) at the bottom middle of the current unit (one per page)
local function ContinueButton(page)
  if page.guideContinue then return page.guideContinue end
  local button = Options.SmallButton(page.panel, CONTINUE_TEXT, CONTINUE_WIDTH)
  button.rtSectionBox = true -- (it sits in the room the page made: not content to measure)
  button:SetFrameLevel(page.panel:GetFrameLevel() + OVER_CONTENT + OVER_WASH)
  button:SetScript("OnClick", Core.Guard(nil, "moving on in the setup", function()
    if not guide then return end
    if guide.IsLast() then guide.SetUp() else guide.Continue() end
  end))
  button:Hide()
  page.guideContinue = button
  return button
end

-- Every unit's header back where the page put it
local function PlaceHeadersBack(page)
  page.guideBottomRoom = nil
  for _, unit in ipairs(page.units or {}) do
    local place = unit.header.rtPlace
    if place and unit.header.rtMoved then
      unit.header:ClearAllPoints()
      unit.header:SetPoint("TOPLEFT", place.anchor, "BOTTOMLEFT", place.x, place.y)
      unit.header.rtMoved = nil
    end
  end
end

-- Room for Continue under the current unit: the next unit showing moves down, or the page grows at its foot. A next
-- unit whose header the page places itself (Page:AddSection, no rtPlace) can't be moved: no room then, and Continue
-- sits over the unit's foot.
local function PlaceRoomUnder(page, current)
  local after = false
  for _, unit in ipairs(page.units or {}) do
    if unit == current then
      after = true
    elseif after and unit.header:IsShown() then
      local place = unit.header.rtPlace
      if place then
        unit.header:ClearAllPoints()
        unit.header:SetPoint("TOPLEFT", place.anchor, "BOTTOMLEFT", place.x, place.y - CONTINUE_ROOM)
        unit.header.rtMoved = true
      end
      return
    end
  end
  page.guideBottomRoom = CONTINUE_ROOM
end

-- Sets what each unit shows by its state, as the page loads (Page:Reload, after its rows): the wash on, the edge and
-- Continue on the current one, its room made; with no guide, or on a page the setup isn't on, all of it off.
-- page.units' entries get .guideState.
---@param page RoboTools.Page
function Options.RefreshGuide(page)
  PlaceHeadersBack(page)
  local current
  for _, unit in ipairs(page.units or {}) do
    local state = UnitState(page, unit)
    unit.guideState = state
    local washed = (state == "ahead" or state == "off") and unit.header:IsShown()
    if washed or unit.wash then Wash(page, unit):SetShown(washed) end
    if state == "current" and unit.header:IsShown() then current = unit end
  end
  page.guideCurrent = current
  if current then PlaceRoomUnder(page, current) end
  if current or page.guideEdge then
    local edge = Edge(page)
    edge:SetShown(current ~= nil)
    if edge.pulse then
      if current then edge.pulse:Play() else edge.pulse:Stop() end
    end
  end
  if current or page.guideContinue then
    local button = ContinueButton(page)
    button:SetShown(current ~= nil)
    button:SetText(guide and Core.SafeCall(nil, "checking the setup's last step", guide.IsLast) and SET_UP_TEXT
      or CONTINUE_TEXT)
  end
end

-- Places the wash, the edge and Continue over the units as they are laid out now (Page:FitHeight, after the section
-- boxes; panelTop = the panel's top on screen, as FitHeight measured it). The colors are read again each time, so a
-- theme switch follows.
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
    local button = ContinueButton(page)
    button:ClearAllPoints()
    button:SetPoint("BOTTOM", page.panel, "TOPLEFT", Options.PAGE_WIDTH / 2, current.bottom - panelTop + CONTINUE_PAD)
  end
end
