--[[
  The settings pages: what a page shows while the tour runs, and the "do this next" glow around a button.
  The guide gives each of a page's units (a group, or a section outside one) a state: "current" has a gold edge and
  Continue, "done" looks as usual, and "ahead" and "off" are washed out and take no clicks.
]]

local _, ns = ...
local Core = ns.Core
local Options = Core.Options
local UI, Theme = Core.UI, Core.Theme
local SECTION = Options.SECTION

-- The glow: how far it reaches past its button, the width of each end, and its pulse
local GLOW = { pad = 6, cap = 14, pulse = Theme.GLOW.seconds }
Options.GLOW = GLOW -- the bubble's edge pulses in the same time
local GLOW_ART = "Interface\\Buttons\\UI-Panel-Button-Glow"
-- Across the picture: where its left end, middle and right end start and stop
local GLOW_CUTS = { 0, 0.125, 0.603, 0.728 }
local GLOW_FOOT = 0.609375 -- down the picture: where the glow stops

local EDGE_LINE = Theme.GLOW.line -- the current unit's gold edge
Options.GUIDE_LINE = EDGE_LINE -- the bubble's link is as thick
local OVER_CONTENT = 20 -- frame levels above the page's own widgets: the wash and the edge
local CONTINUE_WIDTH = 110 -- the tour's Continue, inside the current unit
local CONTINUE_TEXT, FINISH_TEXT = "Continue", "Finish"
-- The strip the current unit grows at its foot for Continue
local CONTINUE_ROOM = Options.BUTTON_HEIGHT + SECTION.pad

local guide -- nil while no tour runs

--- The glow

--- Make one of the glow's parts: 1 is the left end, 2 the middle, 3 the right end
local function CreateGlowPart(button, index)
  local part = button:CreateTexture(nil, "BACKGROUND")
  part:SetTexture(GLOW_ART)
  part:SetTexCoord(GLOW_CUTS[index], GLOW_CUTS[index + 1], 0, GLOW_FOOT)
  part:SetBlendMode("ADD")
  part:SetVertexColor(Options.GetRGB("key"))
  part.pulse = UI.AddPulse(part, Theme.GLOW.alphaLow, Theme.GLOW.alphaHigh, Theme.GLOW.seconds)
  return part
end

--- Give a button its glow, in three parts
local function CreateGlow(button)
  -- The middle stretches between two fixed ends. One stretched picture pulled its right end inside a wide button
  local left, right = CreateGlowPart(button, 1), CreateGlowPart(button, 3)
  local glow = CreateGlowPart(button, 2)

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
  return glow
end

--- Turn the glow around a button on or off. While the tour runs, only its own (isFromGuide) can go on
---@param button Button
---@param isOn boolean
---@param isFromGuide boolean|nil
function Options.SetGlow(button, isOn, isFromGuide)
  if isOn and not isFromGuide and Options.GetGuide() then
    isOn = false
  end

  local glow = button.rtGlow
  if not glow then
    if not isOn then
      return
    end
    glow = CreateGlow(button)
  end

  for _, part in ipairs({ glow, glow.ends[1], glow.ends[2] }) do
    part:SetShown(isOn and true or false)
    if part.pulse then
      if isOn then
        part.pulse:Play()
      else
        part.pulse:Stop()
      end
    end
  end
end

--- The guide

--[[
  Start the tour with a guide, or end it with nil. The window and every open page show the change at once
  GetPageState(page), GetSectionState(page, headerText): "current", "done", "ahead" or "off"
  GetCurrentPage(): the page the tour is on
  IsLast(): true when Continue is the last one, so it reads Finish
  GetText(): the lit section's line for the bubble
  Continue(), Skip(): the two clicks
]]
---@param newGuide table|nil
function Options.SetGuide(newGuide)
  guide = newGuide
  Options.SetReloadNeeded(Options.isReloadNeeded) -- no Reload UI button while guided
  if Options.RefreshGuideWindow then
    Options.RefreshGuideWindow()
  end

  Options.ReloadOpenPages()
end

--- Get the running tour's guide
---@return table|nil
function Options.GetGuide()
  return guide
end

--- Get a page's state in the tour
---@param page RoboTools.Page
---@return string|nil
function Options.GetGuidePageState(page)
  if not guide then
    return nil
  end
  return Core.RunSafely(nil, "checking the tour's page", guide.GetPageState, page)
end

--- Check if a page shows a unit under this header. Only units can light, so the tour skips any other section
---@param page RoboTools.Page
---@param name string
---@return boolean
function Options.HasGuideUnit(page, name)
  for _, unit in ipairs(page.units or {}) do
    if unit.header:GetText() == name and unit.header:IsShown() then
      return true
    end
  end

  return false
end

--- Get a unit's state in the tour
local function GetUnitState(page, unit)
  if not guide then
    return nil
  end
  return Core.RunSafely(nil, "checking the tour's section", guide.GetSectionState, page, unit.header:GetText())
end

--- What a unit shows

--- Get a unit's wash: a see-through cover that takes every click, so nothing under it can be used
local function GetWash(page, unit)
  if unit.wash then
    return unit.wash
  end

  local wash = CreateFrame("Frame", nil, page.panel)
  wash.rtSectionBox = true -- so FitHeight skips it
  wash:SetFrameLevel(page.panel:GetFrameLevel() + OVER_CONTENT)
  wash:EnableMouse(true)
  wash.fill = wash:CreateTexture(nil, "BACKGROUND")
  wash.fill:SetAllPoints()
  wash:Hide()
  unit.wash = wash
  return wash
end

--- Get the pulsing gold edge, one per page, moved to whichever unit is current
local function GetEdge(page)
  if page.guideEdge then
    return page.guideEdge
  end

  local edge = CreateFrame("Frame", nil, page.panel)
  edge.rtSectionBox = true
  edge:SetFrameLevel(page.panel:GetFrameLevel() + OVER_CONTENT)
  UI.AddGlowEdge(edge)
  edge:Hide()
  page.guideEdge = edge
  return edge
end

--- Get the tour's Continue, one per page. It's beside the edge, not in it: the edge's pulse would fade it
local function GetContinueButton(page)
  if page.guideContinue then
    return page.guideContinue
  end

  local button = Options.CreateSmallButton(page.panel, CONTINUE_TEXT, CONTINUE_WIDTH)
  button.rtSectionBox = true -- so FitHeight skips it
  button:SetFrameLevel(page.panel:GetFrameLevel() + OVER_CONTENT + 1)

  local function Continue()
    if guide then
      guide.Continue()
    end
  end
  button:SetScript("OnClick", Core.Guard(nil, "moving on in the tour", Continue))

  -- The page scrolls under it, so it's placed again every frame
  button:SetScript("OnUpdate", function() Options.PlaceGuideContinue(page) end)
  button:Hide()
  page.guideContinue = button
  return button
end

--- Put Continue at the current unit's foot, or as low as the view reaches, so it's in reach in a tall unit too
---@param page RoboTools.Page
function Options.PlaceGuideContinue(page)
  local button, edge = page.guideContinue, page.guideEdge
  if not (button and edge and button:IsShown()) then
    return
  end

  local edgeTop, edgeBottom = edge:GetTop(), edge:GetBottom()
  local viewBottom = page.scroll and page.scroll:GetBottom()
  local rise = SECTION.pad
  if type(edgeTop) == "number" and type(edgeBottom) == "number" and type(viewBottom) == "number" then
    local highest = edgeTop - edgeBottom - Options.BUTTON_HEIGHT - SECTION.pad
    rise = math.max(SECTION.pad, math.min(viewBottom - edgeBottom + SECTION.pad, highest))
  end

  if button.rise == rise then
    return
  end

  button.rise = rise
  button:ClearAllPoints()
  button:SetPoint("BOTTOMRIGHT", edge, "BOTTOMRIGHT", -SECTION.pad, rise)
end

--- Find the next unit down whose header shows, or nil under the page's last one
local function FindNextUnit(page, currentUnit)
  local isFound
  for _, unit in ipairs(page.units) do
    if isFound and unit.header:IsShown() then
      return unit
    end

    if unit == currentUnit then
      isFound = true
    end
  end
end

--- Hang a unit's header where its page put it, lower by drop
local function PlaceHeader(unit, drop)
  local place = unit.place
  unit.header:ClearAllPoints()
  unit.header:SetPoint("TOPLEFT", place.anchor, "BOTTOMLEFT", place.x, place.y - drop)
end

--- Make room for Continue: start the unit below lower, or grow the page's last one. True when anything changed
local function SetFootRoom(page, currentUnit)
  local unitUnder = currentUnit and FindNextUnit(page, currentUnit)
  -- A header its page placed itself stays put, and Continue lies over the current unit's last row
  local loweredUnit
  if unitUnder and unitUnder.place then
    loweredUnit = unitUnder
  end

  local footRoom = (currentUnit and not unitUnder) and CONTINUE_ROOM or 0
  local isChanged = page.guideLoweredUnit ~= loweredUnit or (page.guideFootRoom or 0) ~= footRoom
  if page.guideLoweredUnit ~= loweredUnit then
    if page.guideLoweredUnit then
      PlaceHeader(page.guideLoweredUnit, 0)
    end

    if loweredUnit then
      PlaceHeader(loweredUnit, CONTINUE_ROOM)
    end

    page.guideLoweredUnit = loweredUnit
  end

  page.guideFootRoom = footRoom
  return isChanged
end

--- Get how much taller the page's last unit is, for Continue
---@param page RoboTools.Page
---@return number
function Options.GetGuideFootRoom(page)
  return page.guideFootRoom or 0
end

--- Scroll to the current unit once, as it lights. After that the scrolling is the player's
---@param page RoboTools.Page
---@param panelTop number
function Options.ShowGuideUnit(page, panelTop)
  local currentUnit = page.guideCurrentUnit
  if page.guideShownUnit == currentUnit then
    return
  end

  if not currentUnit then
    page.guideShownUnit = nil
    return
  end

  local scroll = page.scroll
  local viewHeight = scroll and scroll:GetHeight()
  -- Not laid out yet: this is asked again once it is
  if not currentUnit.isLaidOut or type(viewHeight) ~= "number" or viewHeight <= 0 then
    return
  end

  page.guideShownUnit = currentUnit
  page:ScrollToShow(panelTop - (currentUnit.top + SECTION.pad), panelTop - currentUnit.bottom)
end

--- Wash the units the tour isn't open on. Returns the current unit, or nil when it isn't on this page
local function RefreshUnitStates(page)
  local currentUnit
  for _, unit in ipairs(page.units or {}) do
    local state = GetUnitState(page, unit)
    unit.guideState = state
    local isWashed = (state == "ahead" or state == "off") and unit.header:IsShown()
    if isWashed or unit.wash then
      GetWash(page, unit):SetShown(isWashed)
    end

    if state == "current" and unit.header:IsShown() then
      currentUnit = unit
    end
  end

  return currentUnit
end

--- Put the gold edge and Continue on the current unit, or hide them. True when the page needs fitting again
local function RefreshEdge(page, currentUnit)
  local isChanged = SetFootRoom(page, currentUnit)
  local edge = GetEdge(page)
  edge:SetShown(currentUnit ~= nil)
  if edge.pulse then
    if currentUnit then
      edge.pulse:Play()
    else
      edge.pulse:Stop()
    end
  end

  local button = GetContinueButton(page)
  button:SetShown(currentUnit ~= nil)
  Options.SetGlow(button, currentUnit ~= nil, true)
  button.rise = nil
  Options.PlaceGuideContinue(page)

  if currentUnit then
    local isLast = Core.RunSafely(nil, "checking the tour's last step", guide.IsLast)
    button:SetText(isLast and FINISH_TEXT or CONTINUE_TEXT)
  end

  return isChanged
end

--- Show each unit by its state, with Continue in the current one. True when the page needs fitting again
---@param page RoboTools.Page
---@return boolean
function Options.RefreshGuide(page)
  local currentUnit = RefreshUnitStates(page)
  page.guideCurrentUnit = currentUnit

  -- A page the tour never lit has no edge to hide
  if not (currentUnit or page.guideEdge) then
    return false
  end
  return RefreshEdge(page, currentUnit)
end

--- Lay a frame over a unit's box. panelTop is a screen height
local function PlaceOverUnit(page, frame, unit, panelTop)
  local top = unit.top + SECTION.pad - panelTop
  frame:ClearAllPoints()
  frame:SetPoint("TOPLEFT", page.panel, "TOPLEFT", SECTION.side, top)
  frame:SetPoint("BOTTOMRIGHT", page.panel, "TOPRIGHT", -SECTION.side, unit.bottom - panelTop)
end

--- Place the wash, the edge and the bubble by where the units are now. panelTop is a screen height
---@param page RoboTools.Page
---@param panelTop number
function Options.PlaceGuide(page, panelTop)
  for _, unit in ipairs(page.units or {}) do
    if unit.wash and unit.wash:IsShown() and unit.isLaidOut then
      PlaceOverUnit(page, unit.wash, unit, panelTop)
      -- Read each time, so it follows a theme switch
      local r, g, b = Options.GetRGB("wash")
      unit.wash.fill:SetColorTexture(r, g, b, Core.Theme.DIM_ALPHA)
    end
  end

  local currentUnit = page.guideCurrentUnit
  if currentUnit and currentUnit.isLaidOut then
    local edge = GetEdge(page)
    PlaceOverUnit(page, edge, currentUnit, panelTop)
    edge:PaintEdge()
    if page.guideContinue then
      page.guideContinue.rise = nil
      Options.PlaceGuideContinue(page)
    end
  end

  if Options.PlaceGuideBubble then
    Options.PlaceGuideBubble()
  end
end
