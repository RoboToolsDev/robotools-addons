-- RoboToolsCore, front end: the text popup and the text window (UI widgets, part of UI.lua).

local _, ns = ...
local Core = ns.Core
local Theme = Core.Theme
local UI = Core.UI
local SIZE = Theme.SIZE

-- ============================================================================
-- Text popup: a small popup in the shared look that asks for one line of text (a name), in place of the game's
-- own text popup. UI.TextPopup(name, opts) makes one:
--   opts = { accept = its first button ("OK"), module = M, context = what accepting does, for error messages,
--     window = the window it's asked from (UI.PlaceOn) }
-- dialog:Ask(title, text, onAccept): shows it centered on that window with that title over the box and `text`
-- in it, selected (typing replaces it). Enter or the first button hands what was typed to onAccept(text); Esc
-- or Cancel closes it with nothing done. dialog.title / .box / .accept / .cancel are its parts.
-- ============================================================================

local TEXT_POPUP_WIDTH, TEXT_POPUP_HEIGHT = 320, 112
local TEXT_POPUP_EDGE = 12 -- the popup's edge to what's in it; also the gap between its two buttons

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
  end, function(self) return self.title and self.title:GetText() end)
  dialog.title = Theme.Text(dialog:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "title")
  dialog.title:SetPoint("TOPLEFT", dialog, "TOPLEFT", TEXT_POPUP_EDGE, -TEXT_POPUP_EDGE)
  dialog.title:SetPoint("RIGHT", dialog, "RIGHT", -TEXT_POPUP_EDGE, 0)
  dialog.title:SetJustifyH("LEFT")
  local box = UI.TextBox(dialog, nil, SIZE.tsmRow, opts.module)
  box:SetTextInsets(8, 8, 0, 0)
  box:SetPoint("BOTTOMLEFT", dialog, "BOTTOMLEFT", TEXT_POPUP_EDGE, TEXT_POPUP_EDGE + SIZE.button + 8)
  box:SetPoint("RIGHT", dialog, "RIGHT", -TEXT_POPUP_EDGE, 0)
  dialog.box = box
  local function Accept()
    local text, onAccept = box:GetText() or "", dialog.onAccept
    dialog:Hide()
    if onAccept then Core.SafeCall(opts.module, opts.context or "answering a popup", onAccept, text) end
  end
  local buttonWidth = (TEXT_POPUP_WIDTH - 3 * TEXT_POPUP_EDGE) / 2
  dialog.accept = UI.Button(dialog, buttonWidth)
  dialog.accept:SetText(opts.accept or "OK")
  dialog.accept:SetPoint("BOTTOMLEFT", dialog, "BOTTOMLEFT", TEXT_POPUP_EDGE, TEXT_POPUP_EDGE)
  dialog.accept:SetScript("OnClick", Accept)
  dialog.cancel = UI.Button(dialog, buttonWidth)
  dialog.cancel:SetText(CANCEL or "Cancel")
  dialog.cancel:SetPoint("BOTTOMRIGHT", dialog, "BOTTOMRIGHT", -TEXT_POPUP_EDGE, TEXT_POPUP_EDGE)
  dialog.cancel:SetScript("OnClick", function() dialog:Hide() end)
  box:SetScript("OnEnterPressed", Accept)
  box:SetScript("OnEscapePressed", function() dialog:Hide() end)

  ---@param title string
  ---@param text string|nil what the box starts with
  ---@param onAccept fun(text: string)
  function dialog:Ask(title, text, onAccept)
    Theme.Refresh() -- picks up a theme switched in TSM since the last time
    self.onAccept = onAccept
    self.title:SetText(title)
    box:SetText(text or "")
    UI.PlaceOn(self, opts.window)
    self:Show()
    self:Raise()
    box:SetFocus()
    box:HighlightText()
    -- Again a moment later: the click that opened this can hand the focus back to what it was on, and the
    -- name should be typeable right away (Enter takes it)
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

-- ============================================================================
-- Text window: a movable TSM-style window with a title, a hint line, the TSM close X, a big text box
-- (TSM's font, a thin scrollbar) and the resize grip (its size kept under its name). UI.TextWindow(name, opts)
-- makes one (Esc closes it):
--   opts = { width (620), height (420), title, hint, readOnly = true (typing puts win.text back),
--   bottom = room left under the text box for buttons (12), strata ("FULLSCREEN_DIALOG"), module = M,
--   minWidth / minHeight = the smallest a drag makes it (360 x 240) }
-- win.box is the text box, win.title / win.hint the lines on top, win.grip the grip.
-- UI.OpenCopyWindow(title, text): read-only text to select and copy (the error report, a setup export).
-- ============================================================================

local TEXT_WINDOW_WIDTH, TEXT_WINDOW_HEIGHT = 620, 420 -- unless opts.width / opts.height say otherwise
local TEXT_WINDOW_MIN_WIDTH, TEXT_WINDOW_MIN_HEIGHT = 360, 240 -- unless opts.minWidth / opts.minHeight say otherwise
local TEXT_EDGE = 12 -- a text window's margin: its edge to the title, the text box and the buttons
local TEXT_BOX_TOP = 54 -- the text box starts this far down, under the title and hint lines

-- Keeps the cursor of a text window's box in view while typing. cursorY = the cursor's top edge, counted down from
-- the top of the text (0 or negative).
local function ScrollToCursor(scroll, cursorY, cursorHeight)
  local bar, viewHeight = scroll.ScrollBar, scroll:GetHeight()
  if not (bar:IsShown() and type(cursorY) == "number" and type(viewHeight) == "number") then return end
  local cursorTop, cursorBottom = -cursorY, -cursorY + (cursorHeight or 0)
  local scrolled = scroll:GetVerticalScroll()
  if cursorTop < scrolled then
    bar:SetValue(cursorTop)
  elseif cursorBottom > scrolled + viewHeight then
    bar:SetValue(cursorBottom - viewHeight)
  end
end

-- A text window's big text box (win.box), in an input-style box: it scrolls with the wheel or the thin bar
-- (win.scroll). width = the window's.
local function AddTextBox(win, opts, width)
  local textFrame = CreateFrame("Frame", nil, win, UI.BACKDROP_TEMPLATE)
  textFrame:SetPoint("TOPLEFT", win, "TOPLEFT", TEXT_EDGE, -TEXT_BOX_TOP)
  textFrame:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", -TEXT_EDGE, opts.bottom or TEXT_EDGE)
  UI.InputBox(textFrame)
  local textWidth = UI.ListWidth(width - 2 * TEXT_EDGE) -- the box, minus its padding and the scrollbar
  local scroll = UI.ScrollList(textFrame, textWidth)
  scroll:SetPoint("TOPLEFT", textFrame, "TOPLEFT", SIZE.pad, -6)
  scroll:SetPoint("BOTTOMRIGHT", textFrame, "BOTTOMRIGHT", -SIZE.gutter, 6)
  -- The text box itself is what scrolls (the scroll frame's child, like the game's own scrolling text boxes):
  -- a multi-line box only draws and grows with its text there. Inside another holder frame it stays blank.
  local box = CreateFrame("EditBox", nil, scroll)
  box:SetMultiLine(true)
  box:SetAutoFocus(false)
  box:SetMaxLetters(0)
  box:SetWidth(textWidth)
  scroll:SetScrollChild(box)
  local font = Theme.Font("text")
  if font then box:SetFontObject(font) end
  local function Paint() box:SetTextColor(Theme.Color("text")) end
  Theme.OnRefresh(Paint)
  Paint()
  -- A multi-line box grows with its text: the list follows, and keeps the cursor in view while typing
  box:SetScript("OnSizeChanged", function(self)
    -- (its height is the box's own business: only the scrollbar follows)
    scroll.contentHeight = self:GetHeight() or 0
    UI.FitScrollBar(scroll)
  end)
  box:SetScript("OnCursorChanged", function(_, _, cursorY, _, cursorHeight)
    ScrollToCursor(scroll, cursorY, cursorHeight)
  end)
  box:SetScript("OnEscapePressed", function() win:Hide() end)
  if opts.readOnly then
    box:SetScript("OnTextChanged", function(self, typedByPlayer)
      if typedByPlayer then self:SetText(win.text or "") end
    end)
  end
  -- A click anywhere in the box puts the cursor in it
  textFrame:EnableMouse(true)
  textFrame:SetScript("OnMouseDown", function() box:SetFocus() end)
  win.box, win.scroll = box, scroll
end

---@param name string the window's global name
---@param opts table
---@return Frame win
function UI.TextWindow(name, opts)
  local width = opts.width or TEXT_WINDOW_WIDTH
  local win = CreateFrame("Frame", name, UIParent, UI.BACKDROP_TEMPLATE)
  win:SetSize(width, opts.height or TEXT_WINDOW_HEIGHT)
  win:SetPoint("CENTER")
  win:SetFrameStrata(opts.strata or "FULLSCREEN_DIALOG") -- above the options it's opened from
  win:SetToplevel(true)
  win:SetClampedToScreen(true)
  UI.AddWindowMouse(win, opts.module)
  win:SetMovable(true)
  win:RegisterForDrag("LeftButton")
  win:SetScript("OnDragStart", win.StartMoving)
  win:SetScript("OnDragStop", win.StopMovingOrSizing)
  UI.PopupBox(win)
  UI.CloseOnEscape(name)
  UI.AddDevInfo(win, "text window", opts.module, function(self)
    local savedWidth, savedHeight
    if self.grip then savedWidth, savedHeight = self.grip:SavedSize() end
    return {
      { "Read only", tostring(opts.readOnly and true or false) },
      { "Size it opens at", savedWidth and UI.SizeText(savedWidth, savedHeight) or "unknown" },
    }
  end, function(self) return self.title and self.title:GetText() end)

  win.close = UI.CloseButton(win, function() win:Hide() end, opts.module)
  win.close:SetPoint("TOPRIGHT", win, "TOPRIGHT", -SIZE.pad, -SIZE.pad)
  win.title = Theme.Text(win:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "title")
  win.title:SetPoint("TOPLEFT", win, "TOPLEFT", TEXT_EDGE, -TEXT_EDGE)
  win.title:SetPoint("RIGHT", win.close, "LEFT", -SIZE.pad, 0)
  win.title:SetJustifyH("LEFT")
  win.title:SetWordWrap(false)
  win.title:SetText(opts.title or "")
  win.hint = Theme.Text(win:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  win.hint:SetPoint("TOPLEFT", win.title, "BOTTOMLEFT", 0, -6)
  win.hint:SetText(opts.hint or "")

  AddTextBox(win, opts, width)

  -- The grip: the window and its text box take the new size; it opens at the size it was left at
  local function ApplySize(newWidth, newHeight)
    win:SetSize(newWidth, newHeight)
    win.box:SetWidth(UI.ListWidth(newWidth - 2 * TEXT_EDGE))
  end
  win.grip = UI.SavedSizeGrip(win, name, { module = opts.module, context = "resizing a text window",
    minWidth = opts.minWidth or TEXT_WINDOW_MIN_WIDTH, minHeight = opts.minHeight or TEXT_WINDOW_MIN_HEIGHT,
    defaultWidth = width, defaultHeight = opts.height or TEXT_WINDOW_HEIGHT, apply = ApplySize })
  win:HookScript("OnShow", function() ApplySize(win.grip:SavedSize()) end)
  -- (and now: a new frame counts as shown already, so the caller's first Show() runs no OnShow)
  ApplySize(win.grip:SavedSize())
  return win
end

local copyWindow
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

