-- The text popup, and the text window

local _, ns = ...
local Core = ns.Core
local Theme = Core.Theme
local UI = Core.UI
local SIZE = Theme.SIZE

--- Settings

local TEXT_POPUP_WIDTH, TEXT_POPUP_HEIGHT = SIZE.windows.textPopup.width, SIZE.windows.textPopup.height
local TEXT_POPUP_EDGE = SIZE.edge -- from the popup's edge to what's in it
local TEXT_WINDOW = SIZE.windows.textWindow -- unless options gives its own
local TEXT_WINDOW_WIDTH, TEXT_WINDOW_HEIGHT = TEXT_WINDOW.width, TEXT_WINDOW.height
local TEXT_WINDOW_MIN_WIDTH, TEXT_WINDOW_MIN_HEIGHT = TEXT_WINDOW.minWidth, TEXT_WINDOW.minHeight
local TEXT_EDGE = SIZE.edge -- from the window's edge to what's in it
local TEXT_HINT_HEIGHT = 14 -- the first row under the title strip
local TEXT_BOX_TOP = UI.WINDOW_BODY_TOP + TEXT_HINT_HEIGHT + SIZE.pad -- under the hint line

--- Text popup: asks for one line of text, like a name

--- Put the cursor in a box with its text selected
local function SelectBoxText(box)
  box:SetFocus()
  box:HighlightText()
end

--- Add the popup's title and its text box
local function AddPopupBody(dialog, options)
  dialog.title = Theme.StyleText(dialog:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "popupTitle")
  dialog.title:SetPoint("TOPLEFT", dialog, "TOPLEFT", TEXT_POPUP_EDGE, -TEXT_POPUP_EDGE)
  dialog.title:SetPoint("RIGHT", dialog.close, "LEFT", -SIZE.pad, 0)
  dialog.title:SetJustifyH("LEFT")

  local box = UI.CreateTextBox(dialog, nil, SIZE.tsmRow, options.module)
  box:SetTextInsets(8, 8, 0, 0)
  box:SetPoint("BOTTOMLEFT", dialog, "BOTTOMLEFT", TEXT_POPUP_EDGE, TEXT_POPUP_EDGE + SIZE.button + 8)
  box:SetPoint("RIGHT", dialog, "RIGHT", -TEXT_POPUP_EDGE, 0)
  dialog.box = box
end

--- Add the OK and Cancel buttons, and let Enter and Esc in the box do the same
local function AddPopupButtons(dialog, options)
  local box = dialog.box

  local function Accept()
    local text, onAccept = box:GetText() or "", dialog.onAccept
    dialog:Hide()
    if onAccept then
      Core.RunSafely(options.module, options.context or "answering a popup", onAccept, text)
    end
  end

  local buttonWidth = UI.GetFooterButtonWidth(TEXT_POPUP_WIDTH)
  dialog.accept = UI.CreateButton(dialog, buttonWidth)
  dialog.accept:SetText(options.accept or "OK")
  dialog.accept:SetScript("OnClick", Accept)

  dialog.cancel = UI.CreateButton(dialog, buttonWidth)
  dialog.cancel:SetText(CANCEL or "Cancel")
  dialog.cancel:SetScript("OnClick", function() dialog:Hide() end)
  UI.PlaceFooterRow(dialog, dialog.accept, dialog.cancel)

  box:SetScript("OnEnterPressed", Accept)
  box:SetScript("OnEscapePressed", function() dialog:Hide() end)
end

--- Give a text popup its dialog:Ask, which shows it
local function AddAsk(dialog, options)
  local box = dialog.box

  --- Ask for a text. Enter or the first button hands it to onAccept, and Esc or Cancel just closes it
  ---@param title string
  ---@param text string|nil what the box starts with
  ---@param onAccept fun(text: string)
  function dialog:Ask(title, text, onAccept)
    Theme.Refresh() -- for a theme switched in TSM since the last time
    self.onAccept = onAccept
    self.title:SetText(title)
    box:SetText(text or "")
    UI.PlaceOn(self, options.window)
    self:Show()
    self:Raise()
    SelectBoxText(box)

    -- Again a frame later: the click that opened this can hand the focus back to what it was on
    if C_Timer and C_Timer.After then
      C_Timer.After(0, function()
        if self:IsShown() and not box:HasFocus() then
          SelectBoxText(box)
        end
      end)
    end
  end
end

--[[
  Make a text popup. dialog:Ask() shows it
  options.accept: its first button's word, "OK" unless given
  options.window: the window it's asked from, to center on
  options.module, options.context: for error messages
]]
---@param name string the popup's global name (Esc closes windows by name)
---@param options table|nil
---@return Frame dialog
function UI.CreateTextPopup(name, options)
  options = options or {}
  local dialog = CreateFrame("Frame", name, UIParent, UI.BACKDROP_TEMPLATE)
  dialog:SetSize(TEXT_POPUP_WIDTH, TEXT_POPUP_HEIGHT)
  dialog:SetFrameStrata("FULLSCREEN_DIALOG")
  dialog:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
  UI.AddWindowMouse(dialog, options.module)
  dialog:Hide()
  UI.AddPopupBox(dialog)
  UI.CloseOnEscape(name)

  UI.AddDevInfo(dialog, "text popup", options.module, function(self)
    return { { "Typed so far", self.box and self.box:GetText() or "" } }
  end, function(self)
    return self.title and self.title:GetText()
  end)

  UI.AddPopupCloseButton(dialog, function()
    dialog:Hide()
  end, options.module, "closing a popup")

  AddPopupBody(dialog, options)
  AddPopupButtons(dialog, options)
  AddAsk(dialog, options)
  return dialog
end

--- Text window: a movable window with a hint line and a big text box

--- Keep the cursor in view while typing. cursorY is its top edge, counted down from 0 at the top of the text
local function ScrollToCursor(scroll, cursorY, cursorHeight)
  local bar, viewHeight = scroll.ScrollBar, scroll:GetHeight()
  if not (bar:IsShown() and type(cursorY) == "number" and type(viewHeight) == "number") then
    return
  end

  local cursorTop, cursorBottom = -cursorY, -cursorY + (cursorHeight or 0)
  local scrollOffset = scroll:GetVerticalScroll()
  if cursorTop < scrollOffset then
    bar:SetValue(cursorTop)
  elseif cursorBottom > scrollOffset + viewHeight then
    bar:SetValue(cursorBottom - viewHeight)
  end
end

--- Set what the text box does as the player types, moves the cursor or presses Esc
local function AddBoxScripts(window, box, scroll, options)
  -- The box sets its own height as its text grows, and only the scrollbar follows
  box:SetScript("OnSizeChanged", function(self)
    scroll.contentHeight = self:GetHeight() or 0
    UI.FitScrollBar(scroll)
  end)

  box:SetScript("OnCursorChanged", function(_, _, cursorY, _, cursorHeight)
    ScrollToCursor(scroll, cursorY, cursorHeight)
  end)

  box:SetScript("OnEscapePressed", function() window:Hide() end)
  if options.readOnly then
    box:SetScript("OnTextChanged", function(self, isTypedByPlayer)
      if isTypedByPlayer then
        self:SetText(window.text or "")
      end
    end)
  end
end

--- Add the window's big text box
local function AddTextBox(window, options, width)
  local textFrame = CreateFrame("Frame", nil, window, UI.BACKDROP_TEMPLATE)
  local boxTop = UI.WINDOW_BODY_TOP
  if options.hint then
    boxTop = TEXT_BOX_TOP
  end

  textFrame:SetPoint("TOPLEFT", window, "TOPLEFT", TEXT_EDGE, -boxTop)
  textFrame:SetPoint("BOTTOMRIGHT", window, "BOTTOMRIGHT", -TEXT_EDGE, options.bottom or TEXT_EDGE)
  UI.AddInputBox(textFrame)

  local textWidth = UI.GetListWidth(width - 2 * TEXT_EDGE) -- without the padding and the scrollbar
  local scroll = UI.CreateScrollList(textFrame, textWidth)
  scroll:SetPoint("TOPLEFT", textFrame, "TOPLEFT", SIZE.pad, -6)
  scroll:SetPoint("BOTTOMRIGHT", textFrame, "BOTTOMRIGHT", -SIZE.gutter, 6)

  -- A multi-line box only draws its text as the scroll frame's own child. In a holder frame it stays blank
  local box = CreateFrame("EditBox", nil, scroll)
  box:SetMultiLine(true)
  box:SetAutoFocus(false)
  box:SetMaxLetters(0)
  box:SetWidth(textWidth)
  scroll:SetScrollChild(box)

  local font = Theme.GetFont("text")
  if font then
    box:SetFontObject(font)
  end

  local function Paint() box:SetTextColor(Theme.GetColor("text")) end
  Theme.OnRefresh(Paint)
  Paint()
  AddBoxScripts(window, box, scroll, options)

  -- A click anywhere in the frame puts the cursor in the box
  textFrame:EnableMouse(true)
  textFrame:SetScript("OnMouseDown", function() box:SetFocus() end)
  window.box, window.scroll = box, scroll
end

--- Tag the window for the dev tooltip
local function AddTextWindowTag(window, options)
  UI.AddDevInfo(window, "text window", options.module, function(self)
    local savedWidth, savedHeight
    if self.grip then
      savedWidth, savedHeight = self.grip:GetSavedSize()
    end

    return {
      { "Read only", tostring(options.readOnly and true or false) },
      { "Size it opens at", savedWidth and UI.GetSizeText(savedWidth, savedHeight) or "unknown" },
    }
  end, function(self)
    return self.title and self.title:GetText()
  end)
end

--- Add the dim hint line under the title strip
local function AddHint(window, options)
  window.hint = Theme.StyleText(window:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  window.hint:SetPoint("TOPLEFT", window, "TOPLEFT", TEXT_EDGE, -UI.WINDOW_BODY_TOP)
  window.hint:SetPoint("RIGHT", window, "RIGHT", -TEXT_EDGE, 0)
  window.hint:SetJustifyH("LEFT")
  window.hint:SetText(options.hint or "")
end

--[[
  Make a text window. window.box is its text box
  options.title, options.hint: its name, and the line over the text box or nil for none
  options.readOnly: true to put window.text back when the player types
  options.width, options.height, options.minWidth, options.minHeight: SIZE.windows.textWindow's unless given
  options.bottom: the room under the text box, for buttons
  options.strata: "FULLSCREEN_DIALOG" unless given
  options.module: for error messages
]]
---@param name string the window's global name
---@param options table
---@return Frame window
function UI.CreateTextWindow(name, options)
  local width, height = options.width or TEXT_WINDOW_WIDTH, options.height or TEXT_WINDOW_HEIGHT
  local window

  --- Size the window and its text box
  local function ApplySize(newWidth, newHeight)
    window:SetSize(newWidth, newHeight)
    window.box:SetWidth(UI.GetListWidth(newWidth - 2 * TEXT_EDGE))
  end

  window = UI.CreateWindow(name, {
    width = width,
    height = height,
    module = options.module,
    toplevel = true,
    shown = true,
    strata = options.strata or "FULLSCREEN_DIALOG", -- above the options it's opened from
    box = "popup",
    behind = function(self) AddTextWindowTag(self, options) end,
    chrome = { title = options.title, module = options.module, context = "closing a text window" },
    build = function(self)
      AddHint(self, options)
      AddTextBox(self, options, width)
    end,
    grip = {
      module = options.module,
      context = "resizing a text window",
      minWidth = options.minWidth or TEXT_WINDOW_MIN_WIDTH,
      minHeight = options.minHeight or TEXT_WINDOW_MIN_HEIGHT,
      defaultWidth = width,
      defaultHeight = height,
      apply = ApplySize,
    },
  })

  window:HookScript("OnShow", function()
    ApplySize(window.grip:GetSavedSize())
  end)

  -- And now, since a new frame counts as shown already and its first Show() runs no OnShow
  ApplySize(window.grip:GetSavedSize())
  return window
end

local copyWindow

--- Open a window with a text to copy, like the error report
---@param title string
---@param text string
---@return Frame window
function UI.OpenCopyWindow(title, text)
  if not copyWindow then
    copyWindow = UI.CreateTextWindow("RoboToolsCopyWindow", { hint = "Ctrl+A then Ctrl+C to copy", readOnly = true })
  end

  copyWindow.text = text
  copyWindow.title:SetText(title)
  copyWindow.box:SetText(text)
  copyWindow:Show()
  copyWindow:Raise()
  SelectBoxText(copyWindow.box)
  return copyWindow
end
