--[[
  The settings pages: their colors, buttons and section boxes, and a page itself. The files in Options/ add its rows.
  Each call that adds a row (page:AddHeader, page:AddCheckRow) takes what to sit under and returns what the next one
  goes under. A row has Load(), which shows the saved value.
]]

local _, ns = ...
local Core = ns.Core
local UI = Core.UI

local Options = {}
Core.Options = Options

---@alias RoboTools.Anchor Frame|FontString what the next thing on a page goes under

---@class RoboTools.Page
---@field M RoboTools.Module the module whose page it is
---@field outer Frame what the settings window shows for this page
---@field panel Frame the scrolling panel everything sits on
---@field rows table[] every row with a Load()
---@field options table what Options.NewPage was given
local Page = {}
Page.__index = Page
Options.Page = Page -- the files in Options/ add its methods

-- Words every page shares. A second copy anywhere fails test_layout
Options.ACTIVE = "(Active)" -- marks the entry in use in a dropdown
Options.LOOK_AND_FEEL = "Look and Feel" -- the look section, on the Suite's page and RT Bags'
Options.HOW_TO_USE = "How to use:" -- a module page's how-to title

-- Colors by role. Each names a Theme color, so the pages follow the player's TSM theme
Options.COLORS = {
  key = "accent", -- gold: headers, the word to notice, drop markers
  value = "text", -- white: values, hovered handles
  dim = "textDim", -- grey: less important, turned off
  good = "positive", -- green: OK, done
  warn = "warning", -- amber: check this
  bad = "negative", -- red: a problem
  section = "box", -- a section box's fill, at SECTION.fillAlpha
  sectionEdge = "border", -- its outline
  wash = "background", -- the tour's wash over a section ahead
}

local BUTTON_HEIGHT = 22 -- a settings-page button
local SWATCH_SIZE = 18 -- a color square
local MENU_CARET_INSET = 6 -- from the button's right end

local PAGE_WIDTH = 650 -- the scrolling panel every page's content sits on
local PAGE_START_HEIGHT = 1000 -- until the page first opens and Page:FitHeight measures what's on it
local PAGE_BOTTOM_ROOM = 40 -- under the page's scroll area, for the Reload UI button
local PAGE_BOTTOM_MARGIN, PAGE_MIN_HEIGHT = 30, 100 -- under the lowest thing on a page; a near-empty page

local PICK_ARROW_SIZE = 18 -- the arrow's click area
local PICK_ROW_HEIGHT, PICK_MAX_ROWS, PICK_EDGE = 20, 15, 4 -- the list's rows, the most it shows, its edge
local PICK_HINT_GAP, PICK_HINT_INSET = 4, 6 -- above the list's hint line; its text in from the edge

-- The box around each header and what's under it
local SECTION = {
  pad = 8, -- box edge to the header above it / the last thing in it
  between = 8, -- one box to the next
  side = 6, -- box edge to the page's left and right
  space = 14, -- extra room a header leaves above itself for the two box edges
  line = 1, -- outline thickness
  fillAlpha = 0.6,
  edgeAlpha = 0.6,
}

-- The bigger box around sections that belong together (Page:StartGroup), with its sections indented
local GROUP = {
  indent = 10, -- its sections' boxes and content, in from the group's box
  pad = 8, -- its box's bottom edge below its last section's box
  space = 6, -- extra room above a group's header
  edgeAlpha = 0.9, -- a stronger outline than a section's
  dividerAlpha = 0.35, -- the thin line between two of its sections
}
Options.SECTION, Options.GROUP = SECTION, GROUP -- Options/Rows.lua lays out by them too
Options.BUTTON_HEIGHT = BUTTON_HEIGHT
Options.PAGE_WIDTH = PAGE_WIDTH -- the settings window is never narrower than this plus its page list
Options.PAGE_FOOTER = PAGE_BOTTOM_ROOM -- a page's own fixed buttons can sit there too
Options.PAGE_BOTTOM_MARGIN = PAGE_BOTTOM_MARGIN -- for Page:GetRoomBelow

--- Name a checkbox's tip by what a click would do now
---@param thingName string
---@param isOn boolean|nil
---@return string
function Options.BuildToggleTitle(thingName, isOn)
  return (isOn and "Disable " or "Enable ") .. thingName
end

--- Get the first line of a module's description, or "" when it has none
---@param M RoboTools.Module
---@return string
function Options.GetDescriptionLine(M)
  return (tostring(M.spec.description or ""):match("^[^\n]*"))
end

--- Put (Active) after the entry in use. Only the shown text changes, never the value a pick hands back
---@param list (string|{ text: string, value: any })[]
---@param isActive fun(value: any): boolean
---@return { text: string, value: any }[]
function Options.MarkActive(list, isActive)
  local markedEntries = {}
  for index, entry in ipairs(list) do
    local text, value = entry, entry
    if type(entry) == "table" then
      text, value = entry.text, entry.value
    end

    markedEntries[index] = { text = isActive(value) and (text .. " " .. Options.ACTIVE) or text, value = value }
  end

  return markedEntries
end

--- Get a role's color as r, g, b, each 0 to 1
---@param role string an Options.COLORS key
---@return number r, number g, number b
function Options.GetRGB(role)
  return Core.Theme.GetRGB(Options.COLORS[role])
end

--- Get the code that starts a role's color in a text. Close it with "|r"
---@param role string an Options.COLORS key
---@return string
function Options.GetCode(role)
  return Core.Theme.GetCode(Options.COLORS[role])
end

--- Run a page's save or click through the error capture, named for the page's module
---@param page RoboTools.Page
---@param context string what it does, in plain words
---@param callback function
---@param ... any what callback is given
---@return any
function Options.RunSafely(page, context, callback, ...)
  return Core.RunSafely(page.M, context, callback, ...)
end

--- Make a button at the settings pages' height
---@param parent Frame
---@param text string
---@param width number
---@return Button
function Options.CreateSmallButton(parent, text, width)
  local button = UI.CreateButton(parent, width, BUTTON_HEIGHT)
  button:SetText(text)
  return button
end

--- Make a button that opens a small menu under it. getEntries() is read at each click
---@param parent Frame
---@param text string
---@param width number
---@param getEntries fun(): table[]
---@param module RoboTools.Module
---@param context string
---@return Button
function Options.CreateMenuButton(parent, text, width, getEntries, module, context)
  local button = Options.CreateSmallButton(parent, text, width)
  button.caret = button:CreateTexture(nil, "ARTWORK")
  button.caret:SetPoint("RIGHT", button, "RIGHT", -MENU_CARET_INSET, 0)
  UI.SetIcon(button.caret, "caretDown", "textDim")

  button:SetScript(
    "OnClick",
    Core.Guard(module, context, function(self)
      -- A second click closes the button's own menu
      local openMenu = UI.menu
      if openMenu and openMenu:IsShown() and openMenu.owner == self then
        openMenu:Hide()
        return
      end

      UI.OpenMenu(self, getEntries(), module, context, nil, true)
    end)
  )
  return button
end

--- Open the game's color picker. onPick runs at each change, and with the first color and true on cancel
---@param color number[] { r, g, b }, each 0 to 1
---@param onPick fun(color: number[], isCancelled: boolean|nil)
function Options.PickColor(color, onPick)
  local picker = ColorPickerFrame
  if not picker then
    return
  end

  local r, g, b = color[1], color[2], color[3]
  local function OnColorChanged() onPick({ picker:GetColorRGB() }) end
  local function OnCancelled() onPick({ r, g, b }, true) end

  if picker.SetupColorPickerAndShow then
    picker:SetupColorPickerAndShow({
      r = r,
      g = g,
      b = b,
      hasOpacity = false,
      swatchFunc = OnColorChanged,
      cancelFunc = OnCancelled,
    })
    return
  end

  -- An older client's picker
  picker.hasOpacity, picker.previousValues = false, { r = r, g = g, b = b }
  picker.func, picker.cancelFunc = OnColorChanged, OnCancelled
  picker:SetColorRGB(r, g, b)

  -- An open picker only takes a new setup when it's shown again
  picker:Hide()
  picker:Show()
end

--- Make the square itself: its grey border, and the fill that shows the color
local function CreateSwatchSquare(parent)
  local swatch = CreateFrame("Button", nil, parent)
  swatch:SetSize(SWATCH_SIZE, SWATCH_SIZE)

  local border = swatch:CreateTexture(nil, "BACKGROUND")
  border:SetAllPoints()
  border:SetColorTexture(Options.GetRGB("dim"))

  local fill = swatch:CreateTexture(nil, "ARTWORK")
  fill:SetPoint("TOPLEFT", 2, -2)
  fill:SetPoint("BOTTOMRIGHT", -2, 2)
  swatch.fill = fill
  return swatch
end

--- Make a color square: a click picks, a right-click goes back to the default with setColor(nil)
---@param parent Frame
---@param M RoboTools.Module
---@param getColor fun(): number[], boolean|nil
---@param setColor fun(color: number[]|nil)
---@return Button swatch
function Options.CreateColorSwatch(parent, M, getColor, setColor)
  local pickID = 0 -- which opening of the picker may still set this swatch's color
  local swatch = CreateSwatchSquare(parent)

  --- Show the color again, for when it changed some other way
  function swatch.Refresh()
    local color = getColor()
    swatch.fill:SetColorTexture(color[1], color[2], color[3])
  end

  --- Stop an open picker from setting this swatch, for a list row reused for another entry
  function swatch.Detach() pickID = pickID + 1 end

  swatch:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  swatch:SetScript(
    "OnClick",
    Core.Guard(M, "picking a color", function(_, mouseButton)
      swatch.Detach() -- a picker left open from an earlier click no longer counts
      if mouseButton == "RightButton" then
        setColor(nil)
        swatch.Refresh()
        return
      end

      local thisPick = pickID
      -- getColor's second value is true while the color is the default
      local startColor, wasDefault = getColor()
      Options.PickColor(
        startColor,
        Core.Guard(M, "picking a color", function(pickedColor, isCancelled)
          if thisPick ~= pickID then
            return
          end

          -- Cancelled on the default: it stays the default
          if isCancelled and wasDefault then
            pickedColor = nil
          end

          setColor(pickedColor)
          swatch.Refresh()
        end)
      )
    end)
  )

  UI.AddTip(swatch, {
    text = "Select a color. Right-click to reset to default color.",
    module = M,
    context = "showing a color swatch's tip",
  })

  return swatch
end

Options.pages = {} -- every page made, in order

--- The Reload UI button at the bottom of every page, for a change that needs a reload

Options.isReloadNeeded = false

UI.CreateConfirm("ROBOTOOLS_RELOAD_UI", "Reload UI now?", function()
  UI.Reload()
end, { context = "reloading the UI" })

--- Say if a change waits for a reload, which shows the Reload UI button on every page
---@param isNeeded boolean
function Options.SetReloadNeeded(isNeeded)
  Options.isReloadNeeded = isNeeded and true or false
  -- The tour does its own reload, so the button stays off meanwhile
  local isShown = Options.isReloadNeeded and not (Options.GetGuide and Options.GetGuide())
  for _, page in ipairs(Options.pages) do
    if page.reloadButton then
      page.reloadButton:SetShown(isShown)
    end
  end
end

-- Set by the Suite: Options.CreateEnableRow(page) adds a module page's Enable checkbox and Reset button
Options.CreateEnableRow = nil

--- The pick arrow inside a text box, and the list of choices it opens

--- Make the list under the box, with its hint line when there is one
local function CreatePickMenu(box, hint)
  local menu = CreateFrame("Frame", nil, UIParent, UI.BACKDROP_TEMPLATE) -- on UIParent, so a page never cuts it off
  -- Above the game's own settings window too
  menu:SetFrameStrata("FULLSCREEN_DIALOG")
  menu:SetPoint("TOPLEFT", box, "BOTTOMLEFT", -PICK_EDGE, -2)
  menu:SetPoint("TOPRIGHT", box, "BOTTOMRIGHT", 0, -2)
  menu:EnableMouse(true)
  menu:Hide()
  UI.AddMenuBox(menu)
  menu.rows = {}

  if hint then
    menu.hint = Core.Theme.StyleText(menu:CreateFontString(nil, "ARTWORK"), "dim")
    menu.hint:SetJustifyH("LEFT")
    menu.hint:SetJustifyV("TOP")
    menu.hint:SetWordWrap(true)
    menu.hint:SetText(hint)
  end

  return menu
end

--- Get a row of the list, made the first time it's needed
local function GetPickRow(menu, index, module, onPick)
  local pickRow = menu.rows[index]
  if pickRow then
    return pickRow
  end

  pickRow = CreateFrame("Button", nil, menu)
  pickRow:SetHeight(PICK_ROW_HEIGHT)

  local rowTop = -PICK_EDGE - (index - 1) * PICK_ROW_HEIGHT
  pickRow:SetPoint("TOPLEFT", menu, "TOPLEFT", PICK_EDGE, rowTop)
  pickRow:SetPoint("TOPRIGHT", menu, "TOPRIGHT", -PICK_EDGE, rowTop)
  UI.AddHoverFill(pickRow)

  pickRow.text = Core.Theme.StyleText(pickRow:CreateFontString(nil, "ARTWORK"), "text")
  pickRow.text:SetPoint("LEFT", pickRow, "LEFT", 6, 0)

  pickRow:SetScript("OnEnter", function(self) UI.SetHover(self, true) end)
  pickRow:SetScript("OnLeave", function(self) UI.SetHover(self, false) end)
  pickRow:SetScript("OnClick", function(self)
    menu:Hide()
    Core.RunSafely(module, "picking a name", onPick, self.choice)
  end)

  UI.AddDevInfo(pickRow, "pick row", module, function(self)
    return { { "Choice", tostring(self.choice) } }
  end)

  menu.rows[index] = pickRow
  return pickRow
end

--- Put the hint under the rows shown. Returns the height it adds to the list
local function PlacePickHint(menu, box, shownCount)
  local top = -PICK_EDGE - shownCount * PICK_ROW_HEIGHT - PICK_HINT_GAP
  -- Its width is set by hand: a hint measured before the list was laid out got cut off with dots
  local hintWidth = (tonumber(box:GetWidth()) or 0) + PICK_EDGE - 2 * (PICK_EDGE + PICK_HINT_INSET)
  menu.hint:ClearAllPoints()
  menu.hint:SetPoint("TOPLEFT", menu, "TOPLEFT", PICK_EDGE + PICK_HINT_INSET, top)
  if hintWidth > 0 then
    menu.hint:SetWidth(hintWidth)
  end

  local hintHeight = tonumber(menu.hint:GetStringHeight()) or 0
  menu.hint:SetHeight(hintHeight)
  return PICK_HINT_GAP + hintHeight
end

--- Fill the list with the choices there are now and show it, unless it would be empty
local function OpenPickList(menu, box, getChoices, module, onPick)
  local list = Core.RunSafely(module, "listing the choices", getChoices) or {}
  local shownCount = math.min(#list, PICK_MAX_ROWS)
  if shownCount == 0 and not menu.hint then
    return
  end

  for index = 1, shownCount do
    local pickRow = GetPickRow(menu, index, module, onPick)
    pickRow.choice = list[index]
    pickRow.text:SetText(list[index])
    pickRow:Show()
  end

  for index = shownCount + 1, #menu.rows do menu.rows[index]:Hide() end
  UI.FitFloatList(menu, box)

  local height = shownCount * PICK_ROW_HEIGHT + 2 * PICK_EDGE
  if menu.hint then
    height = height + PlacePickHint(menu, box, shownCount)
  end

  menu:SetHeight(height)
  menu:Show()
end

--- Make the arrow button at the box's right end
local function CreateArrowButton(box)
  local arrow = CreateFrame("Button", nil, box)
  arrow:SetSize(PICK_ARROW_SIZE, PICK_ARROW_SIZE)
  arrow:SetPoint("RIGHT", box, "RIGHT", -2, 0)
  arrow.icon = arrow:CreateTexture(nil, "ARTWORK")
  arrow.icon:SetPoint("CENTER")
  UI.SetIcon(arrow.icon, "caretDown", "textDim")
  return arrow
end

--[[
  Add an arrow inside a text box. A click on it lists the choices under the box.
  hint: a line under the choices. With one, the list opens even when there are no choices
]]
---@param box Frame the text box it sits in
---@param getChoices fun(): string[]
---@param onPick fun(name: string)
---@param module RoboTools.Module
---@param hint string|nil
---@return Button arrow
function Options.AddPickArrow(box, getChoices, onPick, module, hint)
  local arrow = CreateArrowButton(box)
  local menu = CreatePickMenu(box, hint)
  arrow.menu = menu

  arrow:SetScript("OnClick", function()
    if menu:IsShown() then
      menu:Hide()
    else
      OpenPickList(menu, box, getChoices, module, onPick)
    end
  end)

  arrow:SetScript("OnEnter", function(self)
    self.icon:SetVertexColor(Options.GetRGB("value"))
  end)

  arrow:SetScript("OnLeave", function(self)
    UI.SetIcon(self.icon, "caretDown", "textDim")
  end)

  UI.HideOnClickAway(menu, arrow, "closing a pick list")
  arrow:SetScript("OnHide", function() menu:Hide() end)
  UI.AddDevInfo(arrow, "pick arrow", module, function()
    return { { "List open", tostring(menu:IsShown() and true or false) } }
  end, "Pick arrow")

  return arrow
end

--- A page

--- Make what the settings window shows for a page, with its scrolling panel
local function CreatePageFrames(pageName)
  local outerFrame = CreateFrame("Frame")
  outerFrame.name = pageName
  local scroll, panel = UI.CreateScrollList(outerFrame, PAGE_WIDTH)

  -- Centered together with its scrollbar, so a wider window leaves equal room on both sides
  local centerShift = -Core.Theme.SIZE.gutter / 2
  scroll:SetPoint("TOP", outerFrame, "TOP", centerShift, -4)
  scroll:SetPoint("BOTTOM", outerFrame, "BOTTOM", centerShift, PAGE_BOTTOM_ROOM)
  scroll:SetWidth(PAGE_WIDTH)
  UI.SetListHeight(scroll, panel, PAGE_START_HEIGHT)
  return outerFrame, scroll, panel
end

--- Add the page's name and our version at its top
local function AddPageTitle(page)
  local title = Core.Theme.StyleText(page.panel:CreateFontString(nil, "ARTWORK"), "headline")
  title:SetPoint("TOPLEFT", 16, -16)
  title:SetText(page.outer.name .. "  " .. Options.GetCode("dim") .. "v" .. Core.GetVersion() .. "|r")
  page.title = title
end

--- Add the Reload UI button under the page, hidden until a change needs it
local function AddReloadButton(page)
  local outerFrame, M = page.outer, page.M
  local reloadButton = Options.CreateSmallButton(outerFrame, "Reload UI", 120)
  reloadButton:SetPoint("BOTTOMRIGHT", outerFrame, "BOTTOMRIGHT", -16, 10)
  reloadButton:SetScript("OnClick", function()
    UI.ShowConfirm("ROBOTOOLS_RELOAD_UI")
  end)

  Options.AddTip(reloadButton, "Reload UI", "Some changes on these pages take effect after a reload.", M)
  reloadButton:SetShown(Options.isReloadNeeded)
  page.reloadButton = reloadButton
end

--[[
  Make a settings page
  options.title: its name, or nil for the module's
  options.shortTitle: a shorter name for the page list
  options.parent: the page it's listed after, or nil for the Suite's own
  options.onChange(): runs after a text box saves or its button is clicked, and a checkbox or slider with no onSaved()
  options.noEnable: no Enable checkbox and no Reset button
  options.noReset: no Reset button beside the Enable checkbox
  options.noReload: no Reload UI button
]]
---@param M RoboTools.Module
---@param options table|nil
---@return RoboTools.Page
function Options.NewPage(M, options)
  options = options or {}
  local outerFrame, scroll, panel = CreatePageFrames(options.title or M.title)

  local page =
    setmetatable({ M = M, outer = outerFrame, scroll = scroll, panel = panel, rows = {}, options = options }, Page)
  page.onChange = options.onChange or function() end

  AddPageTitle(page)
  if not options.noReload then
    AddReloadButton(page)
  end

  Options.pages[#Options.pages + 1] = page

  if Options.CreateEnableRow and not options.noEnable then
    Options.CreateEnableRow(page)
  end

  -- Frames start shown. Hidden now, the first open is a real show, so OnShow runs and fills in the saved values
  outerFrame:SetScript("OnShow", function() page:Reload() end)

  outerFrame:Hide()
  return page
end

--- Check if something on a page counts toward its height: shown, and no section box or bare anchor
---@param content table a region or child frame of the page's panel
---@return boolean
function Options.DoesCountForHeight(content)
  return not content.rtSectionBox
    and not content.rtAnchorOnly
    and content.IsShown ~= nil
    and content:IsShown()
    and content.GetBottom ~= nil
end

--- Get the screen height of the lowest of these that counts, or lowest when none is under it
local function FindLowestBottom(contents, lowest)
  for _, content in ipairs(contents) do
    if Options.DoesCountForHeight(content) then
      local bottom = content:GetBottom()
      if type(bottom) == "number" and bottom < lowest then
        lowest = bottom
      end
    end
  end

  return lowest
end

--- Make the scrolling panel as tall as what's on it, and draw the section boxes
function Page:FitHeight()
  local panel = self.panel
  local top = panel:GetTop()
  if type(top) ~= "number" then
    return
  end

  -- A part that sizes itself to the room left (Page:GetRoomBelow) goes first
  if self.beforeFit then
    self.beforeFit()
  end

  -- The screen height of the lowest thing showing: its texts and textures, then its buttons, boxes and lists
  local lowest = FindLowestBottom({ panel:GetRegions() }, top)
  lowest = FindLowestBottom({ panel:GetChildren() }, lowest)

  -- Room for the tour's Continue under the last section
  if Options.GetGuideFootRoom then
    lowest = lowest - Options.GetGuideFootRoom(self)
  end

  self:LayoutSections(top, lowest)
  if Options.PlaceGuide then
    Options.PlaceGuide(self, top)
  end

  UI.SetListHeight(self.scroll, panel, math.max(top - lowest + PAGE_BOTTOM_MARGIN, PAGE_MIN_HEIGHT))
  -- After the height is set, since a scroll stops at it: bring the tour's lit section into view
  if Options.ShowGuideUnit then
    Options.ShowGuideUnit(self, top)
  end
end

--- Section boxes

--- Paint one part of a section's box in its own color
local function PaintPart(texture)
  local r, g, b = Options.GetRGB(texture.rtRole)
  texture:SetColorTexture(r, g, b, texture.rtAlpha)
end

--- Make a section's box, drawn on the panel itself so it stays under the page's text and widgets
---@param panel Frame the page's scrolling panel
---@param edgeAlpha number|nil
---@return table box
function Options.CreateSectionBox(panel, edgeAlpha)
  local box = { parts = {} }
  local function CreatePart(layer, role, alpha)
    local texture = panel:CreateTexture(nil, layer)
    texture.rtRole, texture.rtAlpha = role, alpha
    PaintPart(texture)
    texture.rtSectionBox = true -- so FitHeight skips it
    texture:Hide()
    box.parts[#box.parts + 1] = texture
    return texture
  end

  box.fill = CreatePart("BACKGROUND", "section", SECTION.fillAlpha)
  for _, side in ipairs({ "TOP", "BOTTOM", "LEFT", "RIGHT" }) do
    local edge = CreatePart("BORDER", "sectionEdge", edgeAlpha or SECTION.edgeAlpha)
    -- A flat edge runs left to right, an upright one top to bottom
    local isFlat = side == "TOP" or side == "BOTTOM"
    local startCorner = isFlat and (side .. "LEFT") or ("TOP" .. side)
    local endCorner = isFlat and (side .. "RIGHT") or ("BOTTOM" .. side)

    edge:SetPoint(startCorner, box.fill, startCorner)
    edge:SetPoint(endCorner, box.fill, endCorner)
    if isFlat then
      edge:SetHeight(SECTION.line)
    else
      edge:SetWidth(SECTION.line)
    end
  end

  function box:SetShown(isShown)
    for _, part in ipairs(self.parts) do part:SetShown(isShown) end
  end

  -- In a group, a thin line above the section replaces its box
  box.divider = panel:CreateTexture(nil, "BORDER")
  box.divider.rtRole, box.divider.rtAlpha = "sectionEdge", GROUP.dividerAlpha
  PaintPart(box.divider)
  box.divider:SetHeight(SECTION.line)
  box.divider.rtSectionBox = true
  box.divider:Hide()
  return box
end

--- Paint a section's whole box, the line a group uses in its place too
local function PaintBox(box)
  for _, part in ipairs(box.parts) do PaintPart(part) end
  PaintPart(box.divider)
end

-- A theme switch repaints every page's boxes
Core.Theme.OnRefresh(function()
  for _, page in ipairs(Options.pages) do
    for _, group in ipairs(page.groups or {}) do PaintBox(group.box) end
    for _, section in ipairs(page.sections or {}) do PaintBox(section.box) end
  end
end)

--- Note where a section's header is. One that doesn't show has no box either
local function AddShownSection(section, shownSections)
  local top = section.header:IsShown() and section.header:GetTop()
  section.isLaidOut = type(top) == "number" -- Options/Guided.lua reads it, with top and bottom
  if type(top) == "number" then
    section.top = top
    shownSections[#shownSections + 1] = section
  else
    section.box:SetShown(false)
    section.box.divider:Hide()
  end
end

--- Get every section and group whose header shows, top to bottom, a group just before its first section
local function GetShownSections(page)
  local shownSections = {}
  for _, group in ipairs(page.groups or {}) do
    AddShownSection(group, shownSections)
  end
  for _, section in ipairs(page.sections or {}) do
    AddShownSection(section, shownSections)
  end

  table.sort(shownSections, function(a, b)
    if a.top ~= b.top then
      return a.top > b.top
    end
    return a.isGroup and not b.isGroup
  end)

  return shownSections
end

--- Get where the box before this section has to stop
local function GetBottomAbove(section)
  return section.top + SECTION.pad + SECTION.between
end

--- Get where a group's box stops: it runs down to the first thing that isn't its own
local function GetGroupBottom(shownSections, index, lowest)
  local group = shownSections[index]
  for laterIndex = index + 1, #shownSections do
    if shownSections[laterIndex].group ~= group then
      return GetBottomAbove(shownSections[laterIndex])
    end
  end

  return lowest - SECTION.pad - GROUP.pad
end

--- Get where a section's box stops, as a screen height
local function GetSectionBottom(shownSections, index, lowest)
  local section, nextSection = shownSections[index], shownSections[index + 1]
  if not nextSection then
    return lowest - SECTION.pad
  end

  -- A group's last section stops short of the group's bottom edge
  if section.group and nextSection.group ~= section.group then
    return GetBottomAbove(nextSection) + GROUP.pad
  end
  return GetBottomAbove(nextSection)
end

--- Draw a section's box, or in a group the line above it in the box's place
local function PlaceSectionBox(panel, section, previousSection, panelTop)
  local side = SECTION.side + (section.group and GROUP.indent or 0)
  local top = section.top + SECTION.pad - panelTop
  local box = section.box
  if section.group then
    -- No line above the group's first section
    box:SetShown(false)
    local isFirstInGroup = previousSection == nil or previousSection.group ~= section.group

    box.divider:ClearAllPoints()
    box.divider:SetPoint("TOPLEFT", panel, "TOPLEFT", side, top)
    box.divider:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -side, top)
    box.divider:SetShown(not isFirstInGroup)
    return
  end

  box.divider:Hide()

  box.fill:ClearAllPoints()
  box.fill:SetPoint("TOPLEFT", panel, "TOPLEFT", side, top)
  box.fill:SetPoint("BOTTOMRIGHT", panel, "TOPRIGHT", -side, section.bottom - panelTop)
  box:SetShown(true)
end

--- Place each box from its header down to the next one. Both arguments are screen heights
---@param panelTop number
---@param lowest number
function Page:LayoutSections(panelTop, lowest)
  local shownSections = GetShownSections(self)
  for index, section in ipairs(shownSections) do
    if section.isGroup then
      section.bottom = GetGroupBottom(shownSections, index, lowest)
    else
      section.bottom = GetSectionBottom(shownSections, index, lowest)
    end

    PlaceSectionBox(self.panel, section, shownSections[index - 1], panelTop)
  end
end
