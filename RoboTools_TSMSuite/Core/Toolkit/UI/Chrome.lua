-- RoboToolsCore, front end: a window's chrome, the parts every window of ours places the same way (UI widgets, part
-- of UI.lua). The look's home is docs/brief/ui-design.md, "Window anatomy".
--
-- A standalone window: the title strip across its top (SIZE.windowTitle tall, where it's dragged from), its name
-- centered in it, the close X centered in the strip SIZE.pad from the right edge, and the gear SIZE.gap left of the
-- X. Its first row (a search box, a hint line) starts right under the strip, at UI.WINDOW_BODY_TOP; its sides are
-- SIZE.edge in. A popup (a confirm, the text popup) is a message, not a window: no strip, its title top-left and
-- its X in the top-right corner, SIZE.pad in. A footer row has the main action on the left and the other button on
-- the right, clear of the resize grip's corner. No window places these parts itself; test_layout checks.

local _, ns = ...
local Core = ns.Core
local Theme = Core.Theme
local UI = Core.UI
local SIZE = Theme.SIZE

UI.WINDOW_BODY_TOP = SIZE.windowTitle -- a window's first row starts this far down, right under its strip
local STRIP_BUTTON_TOP = (SIZE.windowTitle - SIZE.button) / 2 -- the X and the gear, centered in the strip
local GRIP_ROOM = SIZE.icon -- the resize grip's corner, kept clear by a footer's right button

-- The chrome of a standalone window. opts = {
--   title = its name (windowName, centered; set it later with win.title:SetText),
--   ownTitle = true when the window puts its own title in the strip's left end (UI.PlaceStripLeft), no name here,
--   onClose = fn() (default: hide the window), module = M, context = what closing does, in plain words,
--   gear = the settings button's opts (UI.SettingsButton, plus target = "roboTools" or "tsm") or nil = none }.
-- Makes win.titleStrip, win.close, win.settings (with a gear) and win.title (unless ownTitle).
---@param win Frame
---@param opts table
---@return Frame win
function UI.WindowChrome(win, opts)
  local module = opts.module
  win.titleStrip = CreateFrame("Frame", nil, win) -- (no mouse of its own: a drag on it moves the window)
  win.titleStrip:SetPoint("TOPLEFT", win, "TOPLEFT", 0, 0)
  win.titleStrip:SetPoint("TOPRIGHT", win, "TOPRIGHT", 0, 0)
  win.titleStrip:SetHeight(SIZE.windowTitle)
  win.close = UI.CloseButton(win, opts.onClose or function() win:Hide() end, module, opts.context)
  win.close:SetPoint("TOPRIGHT", win, "TOPRIGHT", -SIZE.pad, -STRIP_BUTTON_TOP)
  local buttonsRoom = SIZE.pad + SIZE.button -- the strip's right end the buttons take
  if opts.gear then
    local gear = {}
    for key, value in pairs(opts.gear) do gear[key] = value end
    gear.module, gear.height = gear.module or module, SIZE.button
    win.settings = UI.SettingsButton(win, gear.target or "roboTools", gear)
    win.settings:SetPoint("RIGHT", win.close, "LEFT", -SIZE.gap, 0)
    buttonsRoom = buttonsRoom + SIZE.gap + (tonumber(win.settings:GetWidth()) or SIZE.button)
  end
  if not opts.ownTitle then
    win.title = Theme.Text(win:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "windowName")
    -- (the same room both sides, so the name sits in the window's middle)
    UI.PlaceWindowTitle(win.title, win, buttonsRoom, buttonsRoom)
    win.title:SetText(opts.title or "")
  end
  return win
end

-- Puts something at the left end of a window's title strip (the Group Picker's item icon), SIZE.edge in, on the
-- strip's middle line
---@param region Region
---@param win Frame
function UI.PlaceStripLeft(region, win)
  region:ClearAllPoints()
  region:SetPoint("LEFT", win, "TOPLEFT", SIZE.edge, -SIZE.windowTitle / 2)
end

-- A popup's close X, in its top-right corner, SIZE.pad in (a popup's title sits top-left, SIZE.edge in). onClose()
-- runs on a click; module and context name it in error messages.
---@param popup Frame
---@param onClose fun()
---@param module RoboTools.Module|nil
---@param context string|nil
---@return Button
function UI.PopupCloseButton(popup, onClose, module, context)
  local close = UI.CloseButton(popup, onClose, module, context)
  close:SetPoint("TOPRIGHT", popup, "TOPRIGHT", -SIZE.pad, -SIZE.pad)
  popup.close = close
  return close
end

-- A footer row: main (Sync, Apply, OK) in the bottom-left corner, other (Cancel) in the bottom-right, both edge in
-- from the sides and the bottom (default SIZE.edge; a docked panel's SIZE.pad). opts.grip = true keeps the resize
-- grip's corner clear. Either button may be nil.
---@param frame Frame
---@param main Button|nil
---@param other Button|nil
---@param opts table|nil
function UI.FooterRow(frame, main, other, opts)
  opts = opts or {}
  local edge = opts.edge or SIZE.edge
  if main then
    main:ClearAllPoints()
    main:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", edge, edge)
  end
  if other then
    other:ClearAllPoints()
    other:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -(edge + (opts.grip and GRIP_ROOM or 0)), edge)
  end
end

-- How wide each of a footer's two buttons is when they share the row evenly: frame width less the edges and a gap
---@param width number the frame's width
---@param edge number|nil the footer's edge (default SIZE.edge)
---@return number
function UI.FooterButtonWidth(width, edge)
  edge = edge or SIZE.edge
  return (width - 2 * edge - SIZE.section) / 2
end
