-- RoboToolsCore, front end: the confirm popup, the dim behind it and where a popup opens (UI widgets, part of
-- UI.lua). Our own frame in the shared look, in place of the game's StaticPopup.

local _, ns = ...
local Core = ns.Core
local Theme = Core.Theme
local UI = Core.UI
local SIZE = Theme.SIZE

-- ============================================================================
-- Where a popup opens
-- ============================================================================

-- Whether `window` is a list of windows (frames, or functions giving one), not one frame
local function IsWindowList(window)
  return type(window) == "table" and window.IsShown == nil and window[1] ~= nil
end

-- The shown frames among `window`: one frame, a function giving one, or a list of either
---@param window any
---@return Frame[]
local function ShownWindows(window)
  local list = IsWindowList(window) and window or { window }
  local shown = {}
  for _, entry in ipairs(list) do
    if type(entry) == "function" then entry = entry() end
    if type(entry) == "table" and entry.IsShown and entry:IsShown() then shown[#shown + 1] = entry end
  end
  return shown
end

-- The window a popup belongs to: `window` (a frame, a function giving one, or a list of those: the first one shown)
-- while it's shown; else our settings window while open (UI.settingsWindow, made by Core/Toolkit/OptionsWindow.lua:
-- every popup raised from a settings page, wherever the player dragged it); else nil (the screen)
---@param window any
---@return Frame|nil
function UI.PopupOwner(window)
  local shown = ShownWindows(window)
  if shown[1] then return shown[1] end
  local settings = UI.settingsWindow
  if type(settings) == "table" and settings.IsShown and settings:IsShown() then return settings end
  return nil
end

-- The middle of the area the shown windows cover together, in UIParent's units, or nil when it can't be told
---@param frames Frame[]
---@return number|nil x, number|nil y
local function MiddleOf(frames)
  local parentScale = tonumber(UIParent and UIParent.GetEffectiveScale and UIParent:GetEffectiveScale()) or 1
  local left, right, bottom, top
  for _, frame in ipairs(frames) do
    local edges = { frame.GetLeft and frame:GetLeft(), frame.GetRight and frame:GetRight(),
      frame.GetBottom and frame:GetBottom(), frame.GetTop and frame:GetTop() }
    if type(edges[1]) == "number" and type(edges[2]) == "number" and type(edges[3]) == "number"
        and type(edges[4]) == "number" then
      local scale = (tonumber(frame.GetEffectiveScale and frame:GetEffectiveScale()) or parentScale) / parentScale
      local frameLeft, frameRight = edges[1] * scale, edges[2] * scale
      local frameBottom, frameTop = edges[3] * scale, edges[4] * scale
      left, right = math.min(left or frameLeft, frameLeft), math.max(right or frameRight, frameRight)
      bottom, top = math.min(bottom or frameBottom, frameBottom), math.max(top or frameTop, frameTop)
    end
  end
  if not left then return nil end
  return (left + right) / 2, (bottom + top) / 2
end

-- Centers a popup on the window it belongs to (UI.PopupOwner), or on the screen when there's none. A list of windows:
-- centered over the area the shown ones cover together.
---@param frame Frame
---@param window Frame|fun(): Frame|nil|nil
function UI.PlaceOn(frame, window)
  if not (frame and frame.SetPoint) then return end
  if IsWindowList(window) then
    -- (a list: centered over every one of them that's shown, so it sits over the windows the player is using)
    local x, y = MiddleOf(ShownWindows(window))
    if x then
      frame:ClearAllPoints()
      frame:SetPoint("CENTER", UIParent, "BOTTOMLEFT", x, y)
      return
    end
    window = nil
  end
  local owner = UI.PopupOwner(window)
  frame:ClearAllPoints()
  frame:SetPoint("CENTER", owner or UIParent, "CENTER", 0, 0)
end

-- ============================================================================
-- The dim: a dark wash over a window while a confirm asks about it. The window looks and acts disabled (the wash
-- eats clicks); the popup stays bright in front. It's counted per window, so two popups on one window keep it
-- until the last one closes. Parented to UIParent and anchored to the window, never a child of it, so it works
-- on a frame of the game's too and follows the window when it's dragged.
-- ============================================================================

local DIM_LEVEL_LIFT = 100 -- how far above the window's own level the wash sits (over every child of it)
local MAX_FRAME_LEVEL = 9000
local DIM_STRATA = "DIALOG" -- above our windows (MEDIUM, the settings window HIGH), under a popup (FULLSCREEN_DIALOG)

local dims = setmetatable({}, { __mode = "k" }) -- window -> { frame = its wash, count = popups holding it }
local popups = {} -- name -> the popup's frame, made the first time it shows
local Release -- (below: lets go of a popup's dim)

-- The popups that are up over a window go when the window hides (no popup asking about a window that's gone)
local function CloseAskingAbout(window)
  for _, popup in pairs(popups) do
    for _, dimmed in ipairs(popup.dimmedWindows or {}) do
      if dimmed == window then
        popup:Hide()
        Release(popup) -- (its OnHide does this too; once is enough, the second finds nothing to let go)
        break
      end
    end
  end
end

-- Darkens a window. Returns the wash.
---@param window Frame
---@return Frame wash
function UI.ShowDim(window)
  local dim = dims[window]
  if not dim then
    local wash = CreateFrame("Frame", nil, UIParent)
    wash:EnableMouse(true)
    wash:SetAllPoints(window)
    wash.fill = wash:CreateTexture(nil, "BACKGROUND")
    wash.fill:SetAllPoints()
    dim = { frame = wash, count = 0 }
    dims[window] = dim
    if window.HookScript then
      window:HookScript("OnHide", Core.Guard(nil, "closing a popup with its window", function()
        CloseAskingAbout(window)
      end))
    end
  end
  dim.count = dim.count + 1
  local wash = dim.frame
  wash.fill:SetColorTexture(0, 0, 0, Theme.DIM_ALPHA)
  -- (a strata of its own above every window of ours, under the popup's: a click on the window, which raises it, or a
  -- side panel docking and restacking, can't lift anything over the wash)
  wash:SetFrameStrata(DIM_STRATA)
  local level = tonumber(window:GetFrameLevel()) or 1
  wash:SetFrameLevel(math.min(level + DIM_LEVEL_LIFT, MAX_FRAME_LEVEL))
  wash:Show()
  return wash
end

-- One popup is done with the window: the wash goes when none is left
---@param window Frame
function UI.HideDim(window)
  local dim = dims[window]
  if not dim then return end
  dim.count = math.max(0, dim.count - 1)
  if dim.count == 0 then dim.frame:Hide() end
end

-- How many popups hold a window's dim (0 = it isn't dimmed)
---@param window Frame
---@return number
function UI.DimCount(window)
  local dim = dims[window]
  return dim and dim.count or 0
end

---@param popup Frame
function Release(popup)
  local windows = popup.dimmedWindows
  if not windows then return end
  popup.dimmedWindows = nil
  for _, window in ipairs(windows) do UI.HideDim(window) end
end

-- The windows a popup darkens: every shown one of a list (a popup can lock RT Bags and the Group Picker
-- together), else the one it belongs to (UI.PopupOwner)
local function WindowsToDim(window)
  local shown = IsWindowList(window) and ShownWindows(window) or {}
  if shown[1] then return shown end
  local owner = UI.PopupOwner(window)
  return owner and { owner } or {}
end

-- ============================================================================
-- Confirm popup, set up once under `name` and shown with UI.ShowConfirm(name, textArg1, textArg2, data).
-- UI.Confirm(name, text, onAccept, opts): text may hold %s (the text args). onAccept(popup, data) runs through
-- the error capture, inside the click (a reload only works from a real click). opts = { accept = its button
-- ("Accept"), cancel = its other button ("Cancel"), editBox = true (a text box: popup.editBox), module = M,
-- context = what accepting does, in plain words ("deleting a backup"), window = the window it's asked from (a
-- frame, or a function that gives one; see UI.PlaceOn), dim = false (a popup that only tells something: the
-- window it's about isn't darkened), title = the line on top ("RoboTools"), devFields = fn(popup) ->
-- { { name, value }, ... } (more lines for the dev tooltip: the detail a player doesn't need in the text),
-- bodyTip = fn(data) -> { line, ... } or nil (a hover over the popup's text that shows these lines beside it: the
-- detail the text can only say in brief, like a formula laid out with its indents),
-- onCancel = fn(popup, data) when it is answered no or closed with Esc, copy = true (a text to copy: the box holds
-- `data`, selected and read-only, no buttons, an X closes it, and Ctrl+C copies and closes it) }. window may
-- also be a list of
-- windows: the popup centers
-- over the shown ones together and darkens every one of them (one lock over both).
-- It opens centered on the window it's asked from and darkens that window, so the eye is already there.
-- Esc closes the popup first; the next Esc closes the window.
-- ============================================================================

local CONFIRM_WIDTH = SIZE.windows.confirm.width
local COPY_WIDTH = SIZE.windows.confirm.copyWidth -- a copy popup: wide enough for a whole web address in its box
local CONFIRM_EDGE = SIZE.edge -- the popup's edge to what's in it
local CONFIRM_GAP = 10 -- between its title, text, box and buttons
local CONFIRM_TITLE_HEIGHT = 16
local DEFAULT_TITLE = "RoboTools"

local confirms = {} -- name -> the definition
UI.confirms = confirms

---@param name string the popup's key (and the global name of its frame)
---@param text string
---@param onAccept fun(popup: Frame, data: any)
---@param opts table|nil
---@return table definition
function UI.Confirm(name, text, onAccept, opts)
  opts = opts or {}
  if Core.otherCopy then return {} end -- (a second copy of the Suite leaves the first copy's popups alone)
  confirms[name] = {
    text = text, button1 = opts.accept or ACCEPT, button2 = opts.cancel or CANCEL,
    hasEditBox = (opts.editBox or opts.copy) or nil, copy = opts.copy, window = opts.window, dim = opts.dim,
    title = opts.title or DEFAULT_TITLE, module = opts.module, devFields = opts.devFields, bodyTip = opts.bodyTip,
    OnAccept = function(popup, data)
      Core.SafeCall(opts.module, opts.context or "answering a popup", onAccept, popup, data)
    end,
    OnCancel = opts.onCancel and function(popup, data)
      Core.SafeCall(opts.module, opts.context or "answering a popup", opts.onCancel, popup, data)
    end or nil,
  }
  return confirms[name]
end

-- Answers a popup: accepting runs its action first (inside the click), then the popup goes
local function Answer(popup, accepted)
  local definition, data = popup.definition, popup.data
  if accepted and definition and definition.OnAccept then definition.OnAccept(popup, data) end
  if not accepted and definition and definition.OnCancel then definition.OnCancel(popup, data) end
  popup:Hide()
  Release(popup)
end

-- A copy popup's parts. Its box is read-only: typing puts the text back, selected, and Ctrl+C closes it a frame
-- later, once the copy is done. No buttons (the game keeps the clipboard to itself, so none could copy): the box
-- sits at the bottom, and the X, Esc or the copy close it
local function AddCopyParts(popup, definition, inner)
  popup.editBox:ClearAllPoints()
  popup.editBox:SetPoint("BOTTOMLEFT", popup, "BOTTOMLEFT", CONFIRM_EDGE, CONFIRM_EDGE)
  popup.editBox:SetScript("OnTextChanged", function(box, userInput)
    if not userInput then return end
    box:SetText(tostring(popup.data or ""))
    box:HighlightText()
  end)
  popup.editBox:SetScript("OnKeyDown", function(_, key)
    if key ~= "C" or not (IsControlKeyDown and IsControlKeyDown()) then return end
    C_Timer.After(0, function() if popup:IsShown() then Answer(popup, false) end end)
  end)
  UI.PopupCloseButton(popup, function() Answer(popup, false) end, definition.module, "closing a popup")
  popup.title:SetWidth(inner - SIZE.button - SIZE.pad)
end

local function CreatePopup(name, definition)
  local popup = CreateFrame("Frame", name, UIParent, UI.BACKDROP_TEMPLATE)
  local width = definition.copy and COPY_WIDTH or CONFIRM_WIDTH
  popup:SetWidth(width)
  popup:SetFrameStrata("FULLSCREEN_DIALOG")
  popup:EnableMouse(true)
  popup:Hide()
  UI.PopupBox(popup)
  UI.AddDevInfo(popup, "confirm popup", definition.module, function(self)
    local shown = self.definition or definition
    local dimmed = {}
    for _, window in ipairs(self.dimmedWindows or {}) do
      dimmed[#dimmed + 1] = UI.FrameName(window) or "an unnamed window"
    end
    local fields = {
      { "Question", self.body and self.body:GetText() or "" },
      { "Buttons", shown.copy and "none (the X closes it)"
        or ("%s / %s"):format(tostring(shown.button1), tostring(shown.button2)) },
      { "Dimming", #dimmed > 0 and table.concat(dimmed, ", ") or "nothing" },
      { "Has a text box", tostring(shown.hasEditBox and true or false) },
    }
    if type(shown.devFields) == "function" then
      local more = Core.SafeCall(shown.module, "listing a popup's detail", shown.devFields, self)
      if type(more) == "table" then
        for _, field in ipairs(more) do fields[#fields + 1] = field end
      end
    end
    return fields
  end, function(self) return self.title and self.title:GetText() end)
  local inner = width - 2 * CONFIRM_EDGE
  popup.title = Theme.Text(popup:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "popupTitle")
  popup.title:SetPoint("TOPLEFT", popup, "TOPLEFT", CONFIRM_EDGE, -CONFIRM_EDGE)
  popup.title:SetWidth(inner)
  popup.title:SetJustifyH("LEFT")
  popup.title:SetText(definition.title)
  popup.body = Theme.Text(popup:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "text")
  popup.body:SetPoint("TOPLEFT", popup.title, "BOTTOMLEFT", 0, -CONFIRM_GAP)
  popup.body:SetWidth(inner)
  popup.body:SetJustifyH("LEFT")
  popup.body:SetJustifyV("TOP")
  -- (a word wider than the popup, like a TSM formula with no spaces in the Flag Editor's Save ask, wraps too: cut
  -- off with "...", it hid the lines under it)
  popup.body:SetNonSpaceWrap(true)
  if definition.bodyTip then
    -- (a frame over the text: a FontString takes no mouse; its lines are worked out as the popup shows)
    popup.bodyHover = CreateFrame("Frame", nil, popup)
    popup.bodyHover:SetPoint("TOPLEFT", popup.body, "TOPLEFT")
    popup.bodyHover:SetPoint("BOTTOMRIGHT", popup.body, "BOTTOMRIGHT")
    UI.AddTip(popup.bodyHover, { kind = "preview", module = definition.module, context = "showing a popup's detail",
      when = function() return popup.tipLines ~= nil end,
      lines = function(tooltip)
        for _, line in ipairs(popup.tipLines or {}) do tooltip:AddLine(line, Theme.Color("text")) end
      end })
  end
  if definition.hasEditBox then
    popup.editBox = UI.TextBox(popup, inner)
    popup.editBox:SetPoint("BOTTOMLEFT", popup, "BOTTOMLEFT", CONFIRM_EDGE, CONFIRM_EDGE + SIZE.button + CONFIRM_GAP)
    popup.editBox:SetScript("OnEnterPressed", function() Answer(popup, true) end)
    popup.editBox:SetScript("OnEscapePressed", function() Answer(popup, false) end)
  end
  local buttonWidth = UI.FooterButtonWidth(CONFIRM_WIDTH)
  popup.accept = UI.Button(popup, buttonWidth)
  popup.accept:SetText(definition.button1)
  popup.accept:SetScript("OnClick", function() Answer(popup, true) end)
  if definition.copy then AddCopyParts(popup, definition, inner) end
  popup.cancel = UI.Button(popup, buttonWidth)
  popup.cancel:SetText(definition.button2)
  popup.cancel:SetScript("OnClick", function() Answer(popup, false) end)
  UI.FooterRow(popup, popup.accept, popup.cancel)
  UI.SetDevOwner(popup.accept, definition.module) -- (the buttons answer for the popup's module in the dev tooltip)
  UI.SetDevOwner(popup.cancel, definition.module)
  -- Esc closes the popup and nothing else (the game's own Esc list closes every window in it at once, so the
  -- popup isn't in that list): any other key goes on to the game. Out of combat only (UI.CloseOnEscapeAlone): in
  -- combat the popup takes no keys, its buttons answer it and Esc is the game's
  UI.CloseOnEscapeAlone(popup, function(self) Answer(self, false) end)
  popup:SetScript("OnHide", function(self) Release(self) end)
  popups[name] = popup
  return popup
end

-- Fits the popup's height to its text (and box), the title above and the buttons below (a copy popup: its box last)
local function Fit(popup, definition)
  local bodyHeight = tonumber(popup.body:GetStringHeight()) or 0
  local height = 2 * CONFIRM_EDGE + CONFIRM_TITLE_HEIGHT + CONFIRM_GAP + bodyHeight + CONFIRM_GAP + SIZE.button
  if definition.hasEditBox and not definition.copy then height = height + CONFIRM_GAP + SIZE.button end
  popup:SetHeight(height)
end

local function Show(name, textArg1, textArg2, data)
  local definition = confirms[name]
  if not definition then return end
  local popup = popups[name] or CreatePopup(name, definition)
  Theme.Refresh() -- picks up a theme switched in TSM since the last time
  Release(popup) -- (shown again while it was up: the dim is taken again below)
  popup.definition, popup.data = definition, data
  popup.accept:SetText(definition.button1)
  popup.cancel:SetText(definition.button2)
  popup.body:SetText(definition.text:format(tostring(textArg1 or ""), tostring(textArg2 or "")))
  popup.tipLines = definition.bodyTip
    and Core.SafeCall(definition.module, "working out a popup's detail", definition.bodyTip, data) or nil
  if popup.editBox then popup.editBox:SetText(definition.copy and tostring(data or "") or "") end
  popup.accept:SetShown(not definition.copy) -- (a text to copy has no buttons: the X closes it)
  popup.cancel:SetShown(not definition.copy)
  Fit(popup, definition)
  UI.PlaceOn(popup, definition.window)
  if definition.dim ~= false then
    local windows = WindowsToDim(definition.window)
    for _, window in ipairs(windows) do UI.ShowDim(window) end
    popup.dimmedWindows = windows[1] and windows or nil
  end
  popup:Show()
  popup:Raise() -- (over the wash, which can sit in the same strata)
  if popup.editBox then popup.editBox:SetFocus() end
  if definition.copy then
    popup.editBox:SetCursorPosition(0) -- (the address shows from its start)
    popup.editBox:HighlightText()
  end
end

-- Shows a confirm popup made by UI.Confirm: text args fill its %s, data goes to onAccept
---@param name string
---@param textArg1 any|nil
---@param textArg2 any|nil
---@param data any|nil
function UI.ShowConfirm(name, textArg1, textArg2, data)
  local definition = confirms[name]
  Core.SafeCall(definition and definition.module, "opening a popup on its window", Show, name, textArg1, textArg2, data)
end

-- Takes a confirm popup down (its question no longer applies), if it's up
---@param name string
function UI.HideConfirm(name)
  local popup = popups[name]
  if popup then
    popup:Hide()
    Release(popup)
  end
end

-- Whether a confirm popup is up
---@param name string
---@return boolean
function UI.ConfirmShown(name)
  local popup = popups[name]
  return popup ~= nil and popup:IsShown() and true or false
end
