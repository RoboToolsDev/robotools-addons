-- Icons, the settings inputs (text box, checkbox, slider), the search box, scroll lists and list rows

local _, ns = ...
local Core = ns.Core
local Theme = Core.Theme
local UI = Core.UI
local SIZE = Theme.SIZE

--- Settings

local DEV_TEXT_MAX = 60 -- how much of a box's typed text the dev tooltip shows
UI.CHECKBOX_SIZE = SIZE.icon + 4 -- TSM's check mark sits in it
local SLIDER_HEIGHT, SLIDER_TRACK_HEIGHT = 16, 4 -- the click area, and the line drawn in it
local SLIDER_THUMB_WIDTH, SLIDER_THUMB_HEIGHT = 8, 14
local BOX_TEXT_MARGIN = 6 -- from a box's side to its text, icon or x
local SEARCH_TEXT_START = SIZE.icon + 10 -- the text starts right of the icon and ends left of the x
local SCROLLBAR_WIDTH, SCROLL_STEP = 4, 40 -- px: a thin thumb like TSM's, and one notch of the mouse wheel
local MIN_THUMB_HEIGHT = 20 -- so a long list's thumb is still big enough to grab
local SCROLLBAR_GRAB_MARGIN = 6 -- px either side of the thumb that still take the mouse
local ROW_ICON_SIZE, ROW_ACTION_SIZE = 16, 18 -- a list row's item icon, and its + / - button

--- Icons

local iconRoles = setmetatable({}, { __mode = "k" }) -- texture -> the role it's tinted in

--- Put one of TSM's icons on a texture, tinted in a theme role that follows theme changes
---@param texture Texture
---@param name string a UI.ICONS name
---@param role RoboTools.ColorRole|"positive"|"negative"|"warning"|nil
function UI.SetIcon(texture, name, role)
  local left, right, top, bottom = unpack(UI.ICONS[name])
  local sheet = UI.ICON_SHEET_SIZE
  texture:SetTexture(UI.ICON_FILE)
  texture:SetTexCoord(left / sheet, right / sheet, top / sheet, bottom / sheet)
  texture:SetSize(SIZE.icon, SIZE.icon)
  texture.icon = name
  iconRoles[texture] = role or "text"
  texture:SetVertexColor(Theme.GetRGB(iconRoles[texture]))
end

Theme.OnRefresh(function()
  for texture, role in pairs(iconRoles) do
    texture:SetVertexColor(Theme.GetRGB(role))
  end
end)

--- Inputs for settings, flat in the theme's colors like the buttons

--- Make a box to type in. It only takes the keyboard after a click. Set its OnEscapePressed, or Esc won't leave it
---@param parent Frame
---@param width number|nil
---@param height number|nil
---@param module RoboTools.Module|nil its owner, for the dev tooltip
---@return EditBox
function UI.CreateTextBox(parent, width, height, module)
  local box = CreateFrame("EditBox", nil, parent, UI.BACKDROP_TEMPLATE)
  if width then
    box:SetWidth(width)
  end

  box:SetHeight(height or SIZE.button)
  box:SetAutoFocus(false)
  UI.AddInputBox(box)

  local font = Theme.GetFont("text")
  if font then
    box:SetFontObject(font)
  end

  local function Paint()
    box:SetTextColor(Theme.GetRGB(box.rtTextRole or "text"))
  end

  Theme.OnRefresh(Paint)
  Paint()
  box.rtRepaint = Paint
  box:SetTextInsets(BOX_TEXT_MARGIN, BOX_TEXT_MARGIN, 0, 0)
  UI.AddDevInfo(box, "text box", module, function()
    local typedText = tostring(box:GetText() or "")
    return { { "Typed", typedText:sub(1, DEV_TEXT_MAX) }, { "Has focus", tostring(box:HasFocus() and true or false) } }
  end)

  return box
end

--- Put a dim hint in a text box while it's empty. After your own SetText, box.RefreshHint() sets it right at once
---@param box EditBox
---@param text string
---@param inset number|nil
function UI.SetHint(box, text, inset)
  if not box.hint then
    box.hint = Theme.StyleText(box:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim", { italic = true })
    box.hint:SetJustifyH("LEFT")
    function box.RefreshHint()
      box.hint:SetShown((box:GetText() or "") == "")
    end

    box:HookScript("OnTextChanged", function() box.RefreshHint() end)
  end

  box.hint:ClearAllPoints()
  box.hint:SetPoint("LEFT", box, "LEFT", inset or BOX_TEXT_MARGIN, 0)
  box.hint:SetText(text)
  box.RefreshHint()
end

--- Make a checkbox with TSM's check mark. A click toggles it before OnClick runs
---@param parent Frame
---@param size number|nil defaults to UI.CHECKBOX_SIZE
---@param module RoboTools.Module|nil its owner, for the dev tooltip
---@return CheckButton
function UI.CreateCheckbox(parent, size, module)
  local checkbox = CreateFrame("CheckButton", nil, parent, UI.BACKDROP_TEMPLATE)
  checkbox:SetSize(size or UI.CHECKBOX_SIZE, size or UI.CHECKBOX_SIZE)

  local mark = checkbox:CreateTexture(nil, "ARTWORK")
  mark:SetPoint("CENTER")
  UI.SetIcon(mark, "check", "accent")
  checkbox:SetCheckedTexture(mark) -- the game shows it only while the box is checked
  checkbox.mark = mark

  local function Paint(isHovered)
    local fill = "box"
    if isHovered and checkbox:IsEnabled() then
      fill = "boxHigh"
    end

    UI.AddBox(checkbox, 1, fill, "border")
  end

  checkbox:SetScript("OnEnter", function() Paint(true) end)
  checkbox:SetScript("OnLeave", function() Paint(false) end)
  checkbox:SetScript("OnEnable", function() Paint(false) end)
  checkbox:SetScript("OnDisable", function() Paint(false) end)
  Theme.OnRefresh(function() Paint(false) end)
  Paint(false)
  UI.AddDevInfo(checkbox, "checkbox", module, function()
    return { { "Checked", tostring(checkbox:GetChecked() and true or false) } }
  end)

  return checkbox
end

--- Make a slider in the theme's colors. Values snap to step, on a drag and on the mouse wheel
---@param parent Frame
---@param width number
---@param minValue number
---@param maxValue number
---@param step number
---@param module RoboTools.Module|nil its owner, for the dev tooltip
---@return Slider
function UI.CreateSlider(parent, width, minValue, maxValue, step, module)
  local slider = CreateFrame("Slider", nil, parent)
  slider:SetOrientation("HORIZONTAL")
  slider:SetSize(width, SLIDER_HEIGHT)

  local track = slider:CreateTexture(nil, "BACKGROUND")
  track:SetPoint("LEFT", slider, "LEFT", 0, 0)
  track:SetPoint("RIGHT", slider, "RIGHT", 0, 0)
  track:SetHeight(SLIDER_TRACK_HEIGHT)

  local thumb = slider:CreateTexture(nil, "OVERLAY")
  thumb:SetSize(SLIDER_THUMB_WIDTH, SLIDER_THUMB_HEIGHT)
  slider:SetThumbTexture(thumb)

  local function Paint(isHovered)
    track:SetColorTexture(Theme.GetColor("border"))
    thumb:SetColorTexture(Theme.GetColor(isHovered and "accent" or "outline"))
  end

  slider:SetScript("OnEnter", function() Paint(true) end)
  slider:SetScript("OnLeave", function() Paint(false) end)
  Theme.OnRefresh(function() Paint(false) end)
  Paint(false)
  slider:SetMinMaxValues(minValue, maxValue)
  slider:SetValueStep(step)
  if slider.SetObeyStepOnDrag then
    slider:SetObeyStepOnDrag(true)
  end

  slider:EnableMouseWheel(true)
  slider:SetScript("OnMouseWheel", function(self, wheelDirection) -- 1 = wheel up, -1 = wheel down
    self:SetValue(self:GetValue() + wheelDirection * step)
  end)

  UI.AddDevInfo(slider, "slider", module, function()
    return {
      { "Value", tostring(slider:GetValue()) },
      { "Range", ("%s to %s, step %s"):format(minValue, maxValue, step) },
    }
  end)

  return slider
end

--- Search box

--- Add the x that clears a search box, hidden until there's something to clear
local function CreateClearButton(box)
  local clearButton = CreateFrame("Button", nil, box)
  clearButton:SetSize(SIZE.icon + 2, SIZE.icon + 2)
  clearButton:SetPoint("RIGHT", box, "RIGHT", -BOX_TEXT_MARGIN, 0)

  clearButton.texture = clearButton:CreateTexture(nil, "ARTWORK")
  clearButton.texture:SetPoint("CENTER")
  UI.SetIcon(clearButton.texture, "close", "textDim")
  clearButton:Hide()
  box.clearButton = clearButton
  return clearButton
end

--[[
  Make a search box: TSM's icon, a hint while it's empty, and an x that clears it
  options.hint: "Search" unless given
  options.onChange(text): runs after typing or the x, but not after box:SetSearch(text)
  Set the box's OnEscapePressed yourself, or Esc won't leave it
  options.module, options.context: for error messages
]]
---@param parent Frame
---@param options table|nil
---@return EditBox
function UI.CreateSearchBox(parent, options)
  options = options or {}
  local box = UI.CreateTextBox(parent, nil, SIZE.tsmRow, options.module)
  box:SetTextInsets(SEARCH_TEXT_START, SEARCH_TEXT_START, 0, 0)

  box.icon = box:CreateTexture(nil, "ARTWORK")
  box.icon:SetPoint("LEFT", box, "LEFT", BOX_TEXT_MARGIN, 0)
  UI.SetIcon(box.icon, "search", "textDim")
  local clearButton = CreateClearButton(box)

  --- Show the hint while the box is empty, and the x while it isn't
  local function ShowHintOrClear()
    local isEmpty = (box:GetText() or "") == ""
    box.hint:SetShown(isEmpty)
    clearButton:SetShown(not isEmpty)
  end

  local function OnTextChanged()
    if not options.onChange then
      return
    end
    Core.RunSafely(options.module, options.context or "searching", options.onChange, box:GetText() or "")
  end

  function box:SetSearch(text)
    self:SetText(text or "")
    ShowHintOrClear()
  end

  box:SetScript("OnTextChanged", function(_, typedByPlayer) -- false when our own SetText changed it
    ShowHintOrClear()
    if typedByPlayer then
      OnTextChanged()
    end
  end)

  UI.SetHint(box, options.hint or "Search", SEARCH_TEXT_START) -- after the script above, which would replace the hint's
  box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
  clearButton:SetScript("OnClick", function()
    box:SetSearch("")
    OnTextChanged()
  end)

  UI.AddDevInfo(box, "search box", options.module, function()
    return { { "Typed", tostring(box:GetText() or ""):sub(1, DEV_TEXT_MAX) }, { "Hint", tostring(box.hint:GetText()) } }
  end, options.hint or "Search")

  UI.AddDevInfo(clearButton, "search clear button", options.module, nil, "Clear search")
  return box
end

--- Scroll lists

--- Set the bar's value from the cursor, keeping the spot where the thumb was grabbed under it
---@param bar Slider
---@param grabOffset number
local function FollowCursor(bar, grabOffset)
  local distanceDown = UI.GetCursorBelowTop(bar)
  local _, range = bar:GetMinMaxValues()
  local thumbHeight, barHeight = bar.thumb:GetHeight(), bar:GetHeight()
  if
    not (distanceDown and type(range) == "number" and type(thumbHeight) == "number" and type(barHeight) == "number")
  then
    return
  end

  local track = barHeight - thumbHeight -- how far the thumb's top can travel
  if track <= 0 then
    return
  end

  local share = math.min(math.max((distanceDown - grabOffset) / track, 0), 1)
  bar:SetValue(share * range)
end

--- Start a scrollbar's drag on a press. On the empty bar, the thumb's middle jumps to the cursor
---@param grab Frame the frame over the bar that takes the mouse
---@param bar Slider
function UI.StartScrollDrag(grab, bar)
  local distanceDown = UI.GetCursorBelowTop(bar)
  local _, range = bar:GetMinMaxValues()
  local thumbHeight, barHeight, value = bar.thumb:GetHeight(), bar:GetHeight(), bar:GetValue()

  if
    not (
      distanceDown
      and type(range) == "number"
      and range > 0
      and type(thumbHeight) == "number"
      and type(barHeight) == "number"
      and type(value) == "number"
    )
  then
    return
  end

  local thumbTop = (barHeight - thumbHeight) * value / range
  local grabOffset = distanceDown - thumbTop
  if grabOffset < 0 or grabOffset > thumbHeight then
    grabOffset = thumbHeight / 2
  end

  grab.isDragging = true
  FollowCursor(bar, grabOffset)
  grab.drag:Start(grabOffset)
end

--- End a scrollbar's drag
---@param grab Frame
---@param paint fun(hovered: boolean) the thumb's color, hovered or not
function UI.StopScrollDrag(grab, paint)
  if not grab.isDragging then
    return
  end

  grab.isDragging = nil
  grab.drag:Stop()
  paint(grab:IsMouseOver() and true or false)
end

--- Show the scrollbar when the list is taller than its room, with a thumb as long as the share of it in view
---@param scroll ScrollFrame one made by UI.CreateScrollList
function UI.FitScrollBar(scroll)
  local bar, viewHeight = scroll.ScrollBar, scroll:GetHeight()
  -- Not laid out yet, so OnSizeChanged checks again
  if type(bar) ~= "table" or type(viewHeight) ~= "number" or viewHeight <= 0 then
    return
  end

  local contentHeight = scroll.contentHeight or 0
  local needsScrollBar = contentHeight > viewHeight + 1
  bar:SetShown(needsScrollBar)
  if not needsScrollBar then
    scroll:SetVerticalScroll(0)
    return
  end

  local scrollRange = contentHeight - viewHeight
  bar:SetMinMaxValues(0, scrollRange)
  if bar.thumb then
    bar.thumb:SetHeight(math.max(MIN_THUMB_HEIGHT, viewHeight * viewHeight / contentHeight))
  end

  local scrollOffset = bar:GetValue()
  if type(scrollOffset) == "number" and scrollOffset > scrollRange then
    bar:SetValue(scrollRange)
  end
end

--- Make a list's scrollbar, hidden until it's needed. paintThumb(isHovered) colors its thumb
local function CreateScrollBar(scroll)
  local bar = CreateFrame("Slider", nil, scroll)
  bar:SetOrientation("VERTICAL")
  bar:SetWidth(SCROLLBAR_WIDTH)
  bar:SetPoint("TOPLEFT", scroll, "TOPRIGHT", 4, 0)
  bar:SetPoint("BOTTOMLEFT", scroll, "BOTTOMRIGHT", 4, 0)
  bar:SetValueStep(1)

  local thumb = bar:CreateTexture(nil, "OVERLAY")
  thumb:SetSize(SCROLLBAR_WIDTH, MIN_THUMB_HEIGHT)
  bar:SetThumbTexture(thumb)
  bar.thumb = thumb

  local function PaintThumb(isHovered)
    thumb:SetColorTexture(Theme.GetColor(isHovered and "textDim" or "outline"))
  end

  bar:SetScript("OnValueChanged", function(_, scrollOffset)
    scroll:SetVerticalScroll(scrollOffset)
  end)

  -- A list scrolled in code, like a page that jumps to a section, moves the thumb too
  scroll:SetScript("OnVerticalScroll", function(_, offset)
    if type(offset) == "number" and bar:GetValue() ~= offset then
      bar:SetValue(offset)
    end
  end)

  Theme.OnRefresh(function() PaintThumb(false) end)
  PaintThumb(false)
  bar:Hide()
  scroll.ScrollBar = bar
  return bar, PaintThumb
end

--- Make the frame over the bar that takes the mouse and drags the thumb
local function CreateThumbGrab(bar, paintThumb)
  -- The game's own drag moved the list backwards
  bar:EnableMouse(false)

  local grab = CreateFrame("Frame", nil, bar)
  grab:SetAllPoints(bar)
  grab:SetHitRectInsets(-SCROLLBAR_GRAB_MARGIN, -SCROLLBAR_GRAB_MARGIN, 0, 0) -- easier to grab than 4px
  grab:EnableMouse(true)

  grab.drag = UI.CreateCursorDrag({
    driver = grab,
    onMove = function(grabOffset) FollowCursor(bar, grabOffset) end,
  })

  grab:SetScript("OnEnter", function() paintThumb(true) end)
  grab:SetScript("OnLeave", function()
    if not grab.isDragging then
      paintThumb(false)
    end
  end)

  grab:SetScript("OnMouseDown", function(_, mouseButton)
    if mouseButton == "LeftButton" then
      UI.StartScrollDrag(grab, bar)
    end
  end)

  grab:SetScript("OnMouseUp", function()
    UI.StopScrollDrag(grab, paintThumb)
  end)

  grab:SetScript("OnHide", function() UI.StopScrollDrag(grab, paintThumb) end)

  return grab
end

--- Let the mouse wheel over the list move its scrollbar, while that shows
local function AddWheelScroll(scroll, bar)
  scroll:EnableMouseWheel(true)
  scroll:SetScript("OnMouseWheel", function(_, wheelDirection) -- 1 = wheel up, -1 = wheel down
    if not bar:IsShown() then
      return
    end

    local _, scrollRange = bar:GetMinMaxValues()
    local target = bar:GetValue() - wheelDirection * SCROLL_STEP
    bar:SetValue(math.min(math.max(target, 0), scrollRange or 0))
  end)
end

--- Make a scroll frame and its child for the rows. Leave Theme.SIZE.gutter on its right for the scrollbar
---@param parent Frame
---@param width number
---@param module RoboTools.Module|nil its owner, for the dev tooltip
---@return ScrollFrame scroll, Frame child
function UI.CreateScrollList(parent, width, module)
  local scroll = CreateFrame("ScrollFrame", nil, parent)
  local child = CreateFrame("Frame", nil, scroll)
  child:SetSize(width, 1)
  scroll:SetScrollChild(child)

  local bar, PaintThumb = CreateScrollBar(scroll)
  local grab = CreateThumbGrab(bar, PaintThumb)
  AddWheelScroll(scroll, bar)
  scroll:HookScript("OnSizeChanged", UI.FitScrollBar)
  scroll:HookScript("OnShow", UI.FitScrollBar)

  UI.AddDevInfo(scroll, "scroll list", module, function()
    return {
      { "Scrolled", tostring(scroll:GetVerticalScroll()) },
      { "Content height", tostring(scroll.contentHeight) },
      { "Scrollbar shown", tostring(bar:IsShown() and true or false) },
    }
  end)

  UI.AddDevInfo(grab, "scrollbar", module, nil, "Scrollbar")
  return scroll, child
end

--- Set how tall a list's content is, and show or hide its scrollbar
---@param scroll ScrollFrame
---@param child Frame
---@param height number
function UI.SetListHeight(scroll, child, height)
  child:SetHeight(math.max(height, 1))
  scroll.contentHeight = height
  UI.FitScrollBar(scroll)
end

--- List rows

--- Fill a list row on hover and tell its row.onEnter
local function OnListRowEnter(row)
  if row.hoverFill then
    UI.SetHover(row, true)
  end

  if row.onEnter then
    row.onEnter(row)
  end
end

--- Drop a list row's hover fill and tell its row.onLeave
local function OnListRowLeave(row)
  if row.hoverFill then
    UI.SetHover(row, false)
  end

  if row.onLeave then
    row.onLeave(row)
  end
end

--- Add a list row's icon, and the + / - button left of it when it has one
local function AddIconAndAction(row, options)
  row.icon = row:CreateTexture(nil, "ARTWORK")
  row.icon:SetSize(ROW_ICON_SIZE, ROW_ICON_SIZE)
  if not options.action then
    row.icon:SetPoint("LEFT", options.inset or 0, 0)
    return
  end

  row.action = UI.CreateGlyphButton(row, ROW_ACTION_SIZE, options.actionTip, options.module)
  row.action.row = row
  row.action:SetPoint("LEFT", 0, 0)
  row.icon:SetPoint("LEFT", row.action, "RIGHT", 2, 0)
end

--- Add a list row's count on the right, and its text between the icon and the count
local function AddRowTexts(row, inset)
  row.count = Theme.StyleText(row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "number")
  row.count:SetPoint("RIGHT", row, "RIGHT", -inset, 0)

  row.text = Theme.StyleText(row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
  row.text:SetPoint("LEFT", row.icon, "RIGHT", 4, 0)
  row.text:SetPoint("RIGHT", row.count, "LEFT", -4, 0)
  row.text:SetJustifyH("LEFT")
  row.text:SetWordWrap(false)
end

--[[
  Make a list row: an icon, a text cut to fit, and a count on the right
  options.action, options.actionTip(button): a + or - button on the left (row.action), and its tip
  options.inset: how far in from the edges the icon and the count are
  options.highlight: true for a hover fill
  options.module: for error messages
  For the mouse coming and going, set row.onEnter and row.onLeave: SetScript would drop the hover fill
]]
---@param parent Frame
---@param width number
---@param height number
---@param options table|nil
---@return Button
function UI.CreateListRow(parent, width, height, options)
  options = options or {}
  local row = CreateFrame("Button", nil, parent)
  row:SetSize(width, height)
  if options.highlight then
    UI.AddHoverFill(row)
  end

  row:SetScript("OnEnter", OnListRowEnter)
  row:SetScript("OnLeave", OnListRowLeave)
  AddIconAndAction(row, options)
  AddRowTexts(row, options.inset or 0)

  UI.AddTip(
    row,
    { kind = "reveal", reveals = row.text, module = options.module, context = "showing a row's full text" }
  )
  UI.AddDevInfo(row, "list row", options.module, function()
    return { { "Text", row.text:GetText() or "" }, { "Count", row.count:GetText() or "" } }
  end)

  return row
end
