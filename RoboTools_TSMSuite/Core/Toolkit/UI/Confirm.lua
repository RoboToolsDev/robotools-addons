-- The confirm popup, the dim behind it, and where a popup opens. It's our own frame, not the game's StaticPopup

local _, ns = ...
local Core = ns.Core
local Theme = Core.Theme
local UI = Core.UI
local SIZE = Theme.SIZE

--- Settings

local DIM_LEVEL_LIFT = 100 -- frame levels, so the wash sits over everything in the window
local MAX_FRAME_LEVEL = 9000
local DIM_STRATA = "DIALOG" -- above our windows (MEDIUM, the settings window HIGH), under a popup (FULLSCREEN_DIALOG)
local CONFIRM_WIDTH = SIZE.windows.confirm.width
local COPY_WIDTH = SIZE.windows.confirm.copyWidth -- wide enough for a whole web address
local CONFIRM_EDGE = SIZE.edge -- the popup's edge to what's in it
local CONFIRM_GAP = 10 -- between its title, text, box and buttons
local CONFIRM_TITLE_HEIGHT = 16
local DEFAULT_TITLE = "RoboTools"

--- Where a popup opens

--- Check if this is a list of windows (frames, or functions that give one), not one frame
local function IsWindowList(window)
  return type(window) == "table" and window.IsShown == nil and window[1] ~= nil
end

--- Get the shown frames from a frame, a function that gives one, or a list of either
---@param window any
---@return Frame[]
local function GetShownWindows(window)
  local list = { window }
  if IsWindowList(window) then
    list = window
  end

  local shownWindows = {}
  for _, entry in ipairs(list) do
    if type(entry) == "function" then
      entry = entry()
    end

    if type(entry) == "table" and entry.IsShown and entry:IsShown() then
      shownWindows[#shownWindows + 1] = entry
    end
  end

  return shownWindows
end

--- Get the window a popup belongs to: the first shown one, else our settings window, or nil for the screen
---@param window any
---@return Frame|nil
function UI.GetPopupOwner(window)
  local shownWindows = GetShownWindows(window)
  if shownWindows[1] then
    return shownWindows[1]
  end

  local settings = UI.settingsWindow
  if type(settings) == "table" and settings.IsShown and settings:IsShown() then
    return settings
  end

  return nil
end

--- Get a frame's left, right, bottom and top in UIParent's units, or nil when the game can't say
local function FindScaledEdges(frame, parentScale)
  local left = frame.GetLeft and frame:GetLeft()
  local right = frame.GetRight and frame:GetRight()
  local bottom = frame.GetBottom and frame:GetBottom()
  local top = frame.GetTop and frame:GetTop()
  if type(left) ~= "number" or type(right) ~= "number" or type(bottom) ~= "number" or type(top) ~= "number" then
    return nil
  end

  local scale = (tonumber(frame.GetEffectiveScale and frame:GetEffectiveScale()) or parentScale) / parentScale
  return left * scale, right * scale, bottom * scale, top * scale
end

--- Get the middle of the area these windows cover together, in UIParent's units, or nil when the game can't say
---@param frames Frame[]
---@return number|nil x, number|nil y
local function FindMiddle(frames)
  local parentScale = tonumber(UIParent and UIParent.GetEffectiveScale and UIParent:GetEffectiveScale()) or 1
  local left, right, bottom, top

  for _, frame in ipairs(frames) do
    local frameLeft, frameRight, frameBottom, frameTop = FindScaledEdges(frame, parentScale)
    if frameLeft then
      left, right = math.min(left or frameLeft, frameLeft), math.max(right or frameRight, frameRight)
      bottom, top = math.min(bottom or frameBottom, frameBottom), math.max(top or frameTop, frameTop)
    end
  end

  if not left then
    return nil
  end

  return (left + right) / 2, (bottom + top) / 2
end

--- Center a popup on the window it belongs to, on the area a list of windows covers together, or on the screen
---@param frame Frame
---@param window Frame|fun(): Frame|nil|nil
function UI.PlaceOn(frame, window)
  if not (frame and frame.SetPoint) then
    return
  end

  if IsWindowList(window) then
    local x, y = FindMiddle(GetShownWindows(window))
    if x then
      frame:ClearAllPoints()
      frame:SetPoint("CENTER", UIParent, "BOTTOMLEFT", x, y)
      return
    end

    window = nil
  end

  local owner = UI.GetPopupOwner(window)
  frame:ClearAllPoints()
  frame:SetPoint("CENTER", owner or UIParent, "CENTER", 0, 0)
end

--- The dim: a wash over a window a popup asks about. It's a child of UIParent, so it works on the game's frames too

local dims = setmetatable({}, { __mode = "k" }) -- window -> its wash (frame) and how many popups hold it (count)
local popups = {} -- name -> the popup's frame, made the first time it shows

--- Let go of a window's wash, which hides once no popup holds it
---@param window Frame
function UI.HideDim(window)
  local dim = dims[window]
  if not dim then
    return
  end

  dim.count = math.max(0, dim.count - 1)
  if dim.count == 0 then
    dim.frame:Hide()
  end
end

--- Count the popups that hold a window's wash
---@param window Frame
---@return number
function UI.CountDims(window)
  local dim = dims[window]
  return dim and dim.count or 0
end

--- Let go of every window a popup darkened
---@param popup Frame
local function ReleaseDims(popup)
  local windows = popup.dimmedWindows
  if not windows then
    return
  end

  popup.dimmedWindows = nil
  for _, window in ipairs(windows) do UI.HideDim(window) end
end

--- Close the popups that ask about a window, when it hides
local function CloseAskingAbout(window)
  for _, popup in pairs(popups) do
    for _, dimmedWindow in ipairs(popup.dimmedWindows or {}) do
      if dimmedWindow == window then
        popup:Hide()
        ReleaseDims(popup) -- the popup's OnHide does this too, and a second time finds nothing to let go
        break
      end
    end
  end
end

--- Make a window's wash, which takes its popups along when the window hides
local function CreateDim(window)
  local wash = CreateFrame("Frame", nil, UIParent)
  wash:EnableMouse(true)
  wash:SetAllPoints(window)

  wash.fill = wash:CreateTexture(nil, "BACKGROUND")
  wash.fill:SetAllPoints()

  local dim = { frame = wash, count = 0 }
  dims[window] = dim

  if window.HookScript then
    window:HookScript(
      "OnHide",
      Core.Guard(nil, "closing a popup with its window", function()
        CloseAskingAbout(window)
      end)
    )
  end

  return dim
end

--- Darken a window, counted for each popup that asks about it
---@param window Frame
---@return Frame wash
function UI.ShowDim(window)
  local dim = dims[window] or CreateDim(window)
  dim.count = dim.count + 1

  local wash = dim.frame
  wash.fill:SetColorTexture(0, 0, 0, Theme.DIM_ALPHA)
  -- In a strata above our windows, so a click that raises one, or a panel docking, can't lift it over the wash
  wash:SetFrameStrata(DIM_STRATA)
  local level = tonumber(window:GetFrameLevel()) or 1
  wash:SetFrameLevel(math.min(level + DIM_LEVEL_LIFT, MAX_FRAME_LEVEL))
  wash:Show()
  return wash
end

--- Get the windows a popup darkens: every shown one of a list, else the one it belongs to
local function GetWindowsToDim(window)
  if IsWindowList(window) then
    local shownWindows = GetShownWindows(window)
    if shownWindows[1] then
      return shownWindows
    end
  end

  local owner = UI.GetPopupOwner(window)
  if owner then
    return { owner }
  end

  return {}
end

--- The confirm popup

local confirms = {} -- name -> the definition
UI.confirms = confirms

--- Wrap what an answer runs, so an error in it is logged under the popup's module
local function GuardAnswer(options, callback)
  return function(popup, data)
    Core.RunSafely(options.module, options.context or "answering a popup", callback, popup, data)
  end
end

--[[
  Set up a confirm popup, for UI.ShowConfirm to show. onAccept runs inside the click, so it can reload the UI
  text can hold %s for UI.ShowConfirm's text arguments
  options.accept, options.cancel: its buttons' words
  options.title: the line on top, "RoboTools" unless given
  options.window: the window it asks about: a frame, a function that gives one, or a list to center on and darken
    together
  options.dim: false to leave that window bright, for a popup that only tells something
  options.editBox: true for a text box, popup.editBox
  options.copy: true to show data as a text to copy, with an X and no buttons
  options.onCancel(popup, data): runs on a no, or on Esc
  options.isPatient: true for a question that can stay up a long time, so it doesn't count as being busy (UI.IsAsking)
  options.isChoice: true when a no is an answer of its own, so Esc only closes it
  options.devFields(popup): more { name, value } lines for the dev tooltip
  options.module, options.context: for error messages
]]
---@param name string the popup's key (and the global name of its frame)
---@param text string
---@param onAccept fun(popup: Frame, data: any)
---@param options table|nil
---@return table definition
function UI.CreateConfirm(name, text, onAccept, options)
  options = options or {}

  -- A second copy of the Suite leaves the first copy's popups alone
  if Core.otherCopy then
    return {}
  end

  local definition = {
    text = text,
    button1 = options.accept or ACCEPT,
    button2 = options.cancel or CANCEL,
    hasEditBox = (options.editBox or options.copy) or nil,
    copy = options.copy,
    window = options.window,
    dim = options.dim,
    title = options.title or DEFAULT_TITLE,
    module = options.module,
    devFields = options.devFields,
    isChoice = options.isChoice,
    isPatient = options.isPatient,
    OnAccept = GuardAnswer(options, onAccept),
  }

  if options.onCancel then
    definition.OnCancel = GuardAnswer(options, options.onCancel)
  end

  confirms[name] = definition
  return definition
end

--- Answer a popup. Its action runs before anything hides, or the game would block a reload
local function Answer(popup, isAccepted)
  local definition, data = popup.definition, popup.data
  if isAccepted and definition and definition.OnAccept then
    definition.OnAccept(popup, data)
  end

  if not isAccepted and definition and definition.OnCancel then
    definition.OnCancel(popup, data)
  end

  popup:Hide()
  ReleaseDims(popup)
end

--- Add a copy popup's parts: a read-only box and an X. No buttons, since an addon can't copy to the clipboard
local function AddCopyParts(popup, definition, innerWidth)
  popup.editBox:ClearAllPoints()
  popup.editBox:SetPoint("BOTTOMLEFT", popup, "BOTTOMLEFT", CONFIRM_EDGE, CONFIRM_EDGE)

  -- Typing puts the text back, selected
  popup.editBox:SetScript("OnTextChanged", function(box, userInput)
    if not userInput then
      return
    end

    box:SetText(tostring(popup.data or ""))
    box:HighlightText()
  end)

  popup.editBox:SetScript("OnKeyDown", function(_, key)
    if key ~= "C" or not (IsControlKeyDown and IsControlKeyDown()) then
      return
    end

    -- A frame later, once the copy is done
    C_Timer.After(0, function()
      if popup:IsShown() then
        Answer(popup, false)
      end
    end)
  end)

  UI.AddPopupCloseButton(popup, function()
    Answer(popup, false)
  end, definition.module, "closing a popup")

  popup.title:SetWidth(innerWidth - SIZE.button - SIZE.pad)
end

--- Build the dev tooltip's lines for a popup, from what it's asking right now
local function BuildDevFields(popup, definition)
  local shownDefinition = popup.definition or definition
  local dimmedNames = {}
  for _, window in ipairs(popup.dimmedWindows or {}) do
    dimmedNames[#dimmedNames + 1] = UI.GetFrameName(window) or "an unnamed window"
  end

  local buttons = "none (the X closes it)"
  if not shownDefinition.copy then
    buttons = ("%s / %s"):format(tostring(shownDefinition.button1), tostring(shownDefinition.button2))
  end

  local fields = {
    { "Question", popup.body and popup.body:GetText() or "" },
    { "Buttons", buttons },
    { "Dimming", #dimmedNames > 0 and table.concat(dimmedNames, ", ") or "nothing" },
    { "Has a text box", tostring(shownDefinition.hasEditBox and true or false) },
  }

  if type(shownDefinition.devFields) == "function" then
    local moreFields =
      Core.RunSafely(shownDefinition.module, "listing a popup's detail", shownDefinition.devFields, popup)
    if type(moreFields) == "table" then
      for _, field in ipairs(moreFields) do fields[#fields + 1] = field end
    end
  end

  return fields
end

--- Add the popup's title and the text under it
local function AddPopupTexts(popup, definition, innerWidth)
  popup.title = Theme.StyleText(popup:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "popupTitle")
  popup.title:SetPoint("TOPLEFT", popup, "TOPLEFT", CONFIRM_EDGE, -CONFIRM_EDGE)
  popup.title:SetWidth(innerWidth)
  popup.title:SetJustifyH("LEFT")
  popup.title:SetText(definition.title)

  popup.body = Theme.StyleText(popup:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "text")
  popup.body:SetPoint("TOPLEFT", popup.title, "BOTTOMLEFT", 0, -CONFIRM_GAP)
  popup.body:SetWidth(innerWidth)
  popup.body:SetJustifyH("LEFT")
  popup.body:SetJustifyV("TOP")
  -- Wrap inside a word too: a TSM formula with no spaces got cut off with "...", and hid the lines under it
  popup.body:SetNonSpaceWrap(true)
end

--- Add the popup's text box, where Enter answers yes and Esc answers no
local function AddAnswerBox(popup, innerWidth)
  popup.editBox = UI.CreateTextBox(popup, innerWidth)
  popup.editBox:SetPoint("BOTTOMLEFT", popup, "BOTTOMLEFT", CONFIRM_EDGE, CONFIRM_EDGE + SIZE.button + CONFIRM_GAP)
  popup.editBox:SetScript("OnEnterPressed", function() Answer(popup, true) end)

  popup.editBox:SetScript("OnEscapePressed", function()
    Answer(popup, false)
  end)
end

--- Add the yes and no buttons
local function AddAnswerButtons(popup, definition)
  local buttonWidth = UI.GetFooterButtonWidth(CONFIRM_WIDTH)
  popup.accept = UI.CreateButton(popup, buttonWidth)
  popup.accept:SetText(definition.button1)
  popup.accept:SetScript("OnClick", function() Answer(popup, true) end)

  popup.cancel = UI.CreateButton(popup, buttonWidth)
  popup.cancel:SetText(definition.button2)
  popup.cancel:SetScript("OnClick", function() Answer(popup, false) end)
  UI.PlaceFooterRow(popup, popup.accept, popup.cancel)
  UI.SetDevOwner(popup.accept, definition.module) -- for the dev tooltip: the buttons answer for the popup's module
  UI.SetDevOwner(popup.cancel, definition.module)
end

--- Make a popup's frame, hidden. UI.ShowConfirm fills it in
local function CreatePopup(name, definition)
  local popup = CreateFrame("Frame", name, UIParent, UI.BACKDROP_TEMPLATE)
  local width = CONFIRM_WIDTH
  if definition.copy then
    width = COPY_WIDTH
  end

  popup:SetWidth(width)
  popup:SetFrameStrata("FULLSCREEN_DIALOG")
  popup:EnableMouse(true)
  popup:Hide()
  UI.AddPopupBox(popup)

  UI.AddDevInfo(popup, "confirm popup", definition.module, function(self)
    return BuildDevFields(self, definition)
  end, function(self)
    return self.title and self.title:GetText()
  end)

  local innerWidth = width - 2 * CONFIRM_EDGE
  AddPopupTexts(popup, definition, innerWidth)
  if definition.hasEditBox then
    AddAnswerBox(popup, innerWidth)
  end

  AddAnswerButtons(popup, definition)
  if definition.copy then
    AddCopyParts(popup, definition, innerWidth)
  end

  -- Not on the game's Esc list, which would close every window in it at once
  UI.CloseOnEscapeAlone(popup, function(self)
    if self.definition and self.definition.isChoice then
      self:Hide()
      ReleaseDims(self)
    else
      Answer(self, false)
    end
  end)
  popup:SetScript("OnHide", function(self) ReleaseDims(self) end)
  popups[name] = popup
  return popup
end

--- Fit the popup's height to its text and box
local function FitPopup(popup, definition)
  local bodyHeight = tonumber(popup.body:GetStringHeight()) or 0
  local height = 2 * CONFIRM_EDGE + CONFIRM_TITLE_HEIGHT + CONFIRM_GAP + bodyHeight + CONFIRM_GAP + SIZE.button
  if definition.hasEditBox and not definition.copy then
    height = height + CONFIRM_GAP + SIZE.button
  end

  popup:SetHeight(height)
end

--- Darken the windows a popup asks about, and keep them on the popup to let go of
local function CoverAskedWindows(popup, window)
  local windows = GetWindowsToDim(window)
  for _, dimmedWindow in ipairs(windows) do UI.ShowDim(dimmedWindow) end
  popup.dimmedWindows = windows[1] and windows or nil
end

--- Put the cursor in the popup's box, with a text to copy selected
local function PutCursorInBox(popup, definition)
  if popup.editBox then
    popup.editBox:SetFocus()
  end

  if definition.copy then
    popup.editBox:SetCursorPosition(0) -- so the text shows from its start
    popup.editBox:HighlightText()
  end
end

--- Fill in a confirm popup and put it up, making it the first time
local function ShowPopup(name, textArg1, textArg2, data)
  local definition = confirms[name]
  if not definition then
    return
  end

  local popup = popups[name] or CreatePopup(name, definition)

  Theme.Refresh() -- for a theme switched in TSM since the last time
  ReleaseDims(popup) -- shown again while it was up: the dim is taken again below
  popup.definition, popup.data = definition, data

  popup.accept:SetText(definition.button1)
  popup.cancel:SetText(definition.button2)
  popup.body:SetText(definition.text:format(tostring(textArg1 or ""), tostring(textArg2 or "")))

  if popup.editBox then
    local boxText = ""
    if definition.copy then
      boxText = tostring(data or "")
    end

    popup.editBox:SetText(boxText)
  end

  popup.accept:SetShown(not definition.copy) -- the X closes a copy popup
  popup.cancel:SetShown(not definition.copy)
  FitPopup(popup, definition)
  UI.PlaceOn(popup, definition.window)
  if definition.dim ~= false then
    CoverAskedWindows(popup, definition.window)
  end

  popup:Show()
  popup:Raise() -- in front of anything else in its strata
  PutCursorInBox(popup, definition)
end

--- Show a popup from UI.CreateConfirm. The text arguments fill its %s, and data goes to onAccept
---@param name string
---@param textArg1 any|nil
---@param textArg2 any|nil
---@param data any|nil
function UI.ShowConfirm(name, textArg1, textArg2, data)
  local definition = confirms[name]
  Core.RunSafely(
    definition and definition.module,
    "opening a popup on its window",
    ShowPopup,
    name,
    textArg1,
    textArg2,
    data
  )
end

--- Close a confirm popup whose question no longer applies
---@param name string
function UI.HideConfirm(name)
  local popup = popups[name]
  if popup then
    popup:Hide()
    ReleaseDims(popup)
  end
end

--- Check if any confirm popup is up that waits for an answer now
---@return boolean
function UI.IsAsking()
  for name, popup in pairs(popups) do
    if popup:IsShown() and not confirms[name].isPatient then
      return true
    end
  end

  return false
end

--- Check if this confirm popup is up
---@param name string
---@return boolean
function UI.IsConfirmShown(name)
  local popup = popups[name]
  return popup ~= nil and popup:IsShown() and true or false
end
