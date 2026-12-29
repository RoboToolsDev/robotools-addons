-- The text popup, and the text window

local _, ns = ...
local Core = ns.Core
local Theme = Core.Theme
local UI = Core.UI
local SIZE = Theme.SIZE

--- Text popup: asks for one line of text, like a name

local TEXT_POPUP_WIDTH, TEXT_POPUP_HEIGHT = SIZE.windows.textPopup.width, SIZE.windows.textPopup.height
local TEXT_POPUP_EDGE = SIZE.edge -- to what's in it

--[[
  Make a text popup. dialog:Ask() shows it
  opts.accept: its first button's word, "OK" unless given
  opts.window: the window it's asked from, to center on
  opts.module, opts.context: for error messages
]]
---@param name string the popup's global name (Esc closes windows by name)
---@param opts table|nil
---@return Frame dialog
function UI.TextPopup(name, opts)
  opts = opts or {}
  local dialog = CreateFrame("Frame", name, UIParent, UI.BACKDROP_TEMPLATE)
  dialog:SetSize(TEXT_POPUP_WIDTH, TEXT_POPUP_HEIGHT)
  dialog:SetFrameStrata("FULLSCREEN_DIALOG")
  dialog:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
  UI.AddWindowMouse(dialog, opts.module)
  dialog:Hide()
  UI.PopupBox(dialog)
  UI.CloseOnEscape(name)

  UI.AddDevInfo(dialog, "text popup", opts.module, function(self)
    return { { "Typed so far", self.box and self.box:GetText() or "" } }
  end, function(self)
    return self.title and self.title:GetText()
  end)

  UI.PopupCloseButton(dialog, function()
    dialog:Hide()
  end, opts.module, "closing a popup")

  dialog.title = Theme.Text(dialog:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "popupTitle")
  dialog.title:SetPoint("TOPLEFT", dialog, "TOPLEFT", TEXT_POPUP_EDGE, -TEXT_POPUP_EDGE)
  dialog.title:SetPoint("RIGHT", dialog.close, "LEFT", -SIZE.pad, 0)
  dialog.title:SetJustifyH("LEFT")

  local box = UI.TextBox(dialog, nil, SIZE.tsmRow, opts.module)
  box:SetTextInsets(8, 8, 0, 0)
  box:SetPoint("BOTTOMLEFT", dialog, "BOTTOMLEFT", TEXT_POPUP_EDGE, TEXT_POPUP_EDGE + SIZE.button + 8)
  box:SetPoint("RIGHT", dialog, "RIGHT", -TEXT_POPUP_EDGE, 0)
  dialog.box = box

  local function Accept()
    local text, onAccept = box:GetText() or "", dialog.onAccept
    dialog:Hide()
    if onAccept then
      Core.SafeCall(opts.module, opts.context or "answering a popup", onAccept, text)
    end
  end

  local buttonWidth = UI.FooterButtonWidth(TEXT_POPUP_WIDTH)
  dialog.accept = UI.Button(dialog, buttonWidth)
  dialog.accept:SetText(opts.accept or "OK")
  dialog.accept:SetScript("OnClick", Accept)
  dialog.cancel = UI.Button(dialog, buttonWidth)
  dialog.cancel:SetText(CANCEL or "Cancel")
  dialog.cancel:SetScript("OnClick", function() dialog:Hide() end)
  UI.FooterRow(dialog, dialog.accept, dialog.cancel)
  box:SetScript("OnEnterPressed", Accept)
  box:SetScript("OnEscapePressed", function() dialog:Hide() end)

  --- Ask for a text. Enter or the first button hands it to onAccept, and Esc or Cancel just closes it
  ---@param title string
  ---@param text string|nil what the box starts with
  ---@param onAccept fun(text: string)
  function dialog:Ask(title, text, onAccept)
    Theme.Refresh() -- for a theme switched in TSM since the last time
    self.onAccept = onAccept
    self.title:SetText(title)
    box:SetText(text or "")
    UI.PlaceOn(self, opts.window)
    self:Show()
    self:Raise()
    box:SetFocus()
    box:HighlightText()
    -- Again a frame later: the click that opened this can hand the focus back to what it was on
    if C_Timer and C_Timer.After then
      C_Timer.After(0, function()
        if self:IsShown() and not box:HasFocus() then
          box:SetFocus()
          box:HighlightText()
        end
      end)
    end
  end

  return dialog
end

--- Text window: a movable window with a hint line and a big text box

local TEXT_WINDOW = SIZE.windows.textWindow -- unless opts gives its own
local TEXT_WINDOW_WIDTH, TEXT_WINDOW_HEIGHT = TEXT_WINDOW.width, TEXT_WINDOW.height
local TEXT_WINDOW_MIN_WIDTH, TEXT_WINDOW_MIN_HEIGHT = TEXT_WINDOW.minWidth, TEXT_WINDOW.minHeight
local TEXT_EDGE = SIZE.edge -- to everything in it
local TEXT_HINT_HEIGHT = 14 -- the first row under the title strip
local TEXT_BOX_TOP = UI.WINDOW_BODY_TOP + TEXT_HINT_HEIGHT + SIZE.pad -- under the hint line

--- Keep the cursor in view while typing. cursorY is its top edge, counted down from 0 at the top of the text
local function ScrollToCursor(scroll, cursorY, cursorHeight)
  local bar, viewHeight = scroll.ScrollBar, scroll:GetHeight()
  if not (bar:IsShown() and type(cursorY) == "number" and type(viewHeight) == "number") then
    return
  end

  local cursorTop, cursorBottom = -cursorY, -cursorY + (cursorHeight or 0)
  local scrolled = scroll:GetVerticalScroll()
  if cursorTop < scrolled then
    bar:SetValue(cursorTop)
  elseif cursorBottom > scrolled + viewHeight then
    bar:SetValue(cursorBottom - viewHeight)
  end
end

--- Add the window's big text box
local function AddTextBox(win, opts, width)
  local textFrame = CreateFrame("Frame", nil, win, UI.BACKDROP_TEMPLATE)
  textFrame:SetPoint("TOPLEFT", win, "TOPLEFT", TEXT_EDGE, -(opts.hint and TEXT_BOX_TOP or UI.WINDOW_BODY_TOP))
  textFrame:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", -TEXT_EDGE, opts.bottom or TEXT_EDGE)
  UI.InputBox(textFrame)
  local textWidth = UI.ListWidth(width - 2 * TEXT_EDGE) -- without the padding and the scrollbar
  local scroll = UI.ScrollList(textFrame, textWidth)
  scroll:SetPoint("TOPLEFT", textFrame, "TOPLEFT", SIZE.pad, -6)
  scroll:SetPoint("BOTTOMRIGHT", textFrame, "BOTTOMRIGHT", -SIZE.gutter, 6)
  -- A multi-line box only draws its text as the scroll frame's own child. In a holder frame it stays blank
  local box = CreateFrame("EditBox", nil, scroll)
  box:SetMultiLine(true)
  box:SetAutoFocus(false)
  box:SetMaxLetters(0)
  box:SetWidth(textWidth)
  scroll:SetScrollChild(box)

  local font = Theme.Font("text")
  if font then
    box:SetFontObject(font)
  end

  local function Paint() box:SetTextColor(Theme.Color("text")) end
  Theme.OnRefresh(Paint)
  Paint()
  -- The box sets its own height as its text grows, and only the scrollbar follows
  box:SetScript("OnSizeChanged", function(self)
    scroll.contentHeight = self:GetHeight() or 0
    UI.FitScrollBar(scroll)
  end)

  box:SetScript("OnCursorChanged", function(_, _, cursorY, _, cursorHeight)
    ScrollToCursor(scroll, cursorY, cursorHeight)
  end)

  box:SetScript("OnEscapePressed", function() win:Hide() end)
  if opts.readOnly then
    box:SetScript("OnTextChanged", function(self, typedByPlayer)
      if typedByPlayer then
        self:SetText(win.text or "")
      end
    end)
  end

  -- A click anywhere in the frame puts the cursor in the box
  textFrame:EnableMouse(true)
  textFrame:SetScript("OnMouseDown", function() box:SetFocus() end)
  win.box, win.scroll = box, scroll
end

--- Tag the window for the dev tooltip
local function AddTextWindowTag(win, opts)
  UI.AddDevInfo(win, "text window", opts.module, function(self)
    local savedWidth, savedHeight
    if self.grip then
      savedWidth, savedHeight = self.grip:SavedSize()
    end

    return {
      { "Read only", tostring(opts.readOnly and true or false) },
      { "Size it opens at", savedWidth and UI.SizeText(savedWidth, savedHeight) or "unknown" },
    }
  end, function(self)
    return self.title and self.title:GetText()
  end)
end

--- Add the dim hint line under the title strip
local function AddHint(win, opts)
  win.hint = Theme.Text(win:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  win.hint:SetPoint("TOPLEFT", win, "TOPLEFT", TEXT_EDGE, -UI.WINDOW_BODY_TOP)
  win.hint:SetPoint("RIGHT", win, "RIGHT", -TEXT_EDGE, 0)
  win.hint:SetJustifyH("LEFT")
  win.hint:SetText(opts.hint or "")
end

--[[
  Make a text window. win.box is its text box
  opts.title, opts.hint: its name, and the line over the text box or nil for none
  opts.readOnly: true to put win.text back when the player types
  opts.width, opts.height, opts.minWidth, opts.minHeight: SIZE.windows.textWindow's unless given
  opts.bottom: the room under the text box, for buttons
  opts.strata: "FULLSCREEN_DIALOG" unless given
  opts.module: for error messages
]]
---@param name string the window's global name
---@param opts table
---@return Frame win
function UI.TextWindow(name, opts)
  local width, height = opts.width or TEXT_WINDOW_WIDTH, opts.height or TEXT_WINDOW_HEIGHT
  local win
  --- Size the window and its text box
  local function ApplySize(newWidth, newHeight)
    win:SetSize(newWidth, newHeight)
    win.box:SetWidth(UI.ListWidth(newWidth - 2 * TEXT_EDGE))
  end

  win = UI.Window(name, {
    width = width,
    height = height,
    module = opts.module,
    toplevel = true,
    shown = true,
    strata = opts.strata or "FULLSCREEN_DIALOG", -- above the options it's opened from
    box = "popup",
    behind = function(self) AddTextWindowTag(self, opts) end,
    chrome = { title = opts.title, module = opts.module, context = "closing a text window" },
    build = function(self)
      AddHint(self, opts)
      AddTextBox(self, opts, width)
    end,
    grip = {
      module = opts.module,
      context = "resizing a text window",
      minWidth = opts.minWidth or TEXT_WINDOW_MIN_WIDTH,
      minHeight = opts.minHeight or TEXT_WINDOW_MIN_HEIGHT,
      defaultWidth = width,
      defaultHeight = height,
      apply = ApplySize,
    },
  })
  win:HookScript("OnShow", function() ApplySize(win.grip:SavedSize()) end)
  -- And now, since a new frame counts as shown already and its first Show() runs no OnShow
  ApplySize(win.grip:SavedSize())
  return win
end

local copyWindow
--- Open a window with a text to copy, like the error report
---@param title string
---@param text string
---@return Frame win
function UI.OpenCopyWindow(title, text)
  if not copyWindow then
    copyWindow = UI.TextWindow("RoboToolsCopyWindow", { hint = "Ctrl+A then Ctrl+C to copy", readOnly = true })
  end

  copyWindow.text = text
  copyWindow.title:SetText(title)
  copyWindow.box:SetText(text)
  copyWindow:Show()
  copyWindow:Raise()
  copyWindow.box:SetFocus()
  copyWindow.box:HighlightText()
  return copyWindow
end
