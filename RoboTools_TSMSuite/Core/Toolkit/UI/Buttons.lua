-- RoboToolsCore, front end: the button widgets built on UI.Button: the icon button (TSM's icons and drawn ones),
-- the settings buttons, the close X, the small + / - glyph button and the see-through click catcher (UI widgets,
-- part of UI.lua).

local _, ns = ...
local Core = ns.Core
local Theme = Core.Theme
local UI = Core.UI
local SIZE = Theme.SIZE

-- Icons TSM's sheet doesn't have, drawn from solid shapes: a frame SIZE.icon square that takes SetVertexColor like
-- a sheet icon's texture, so an icon button tints it the same way. draw(frame, part) makes the shapes (part() = a
-- new white texture); rest = the theme role it sits in (white-ish "text" for the flag, which stands out from the
-- dim gears), hover = the role while the mouse is on it.
local FLAG_POLE_WIDTH, FLAG_BANNER_WIDTH, FLAG_BANNER_HEIGHT = 2, 9, 7
local DRAWN_ICONS = {
  flag = {
    rest = "text",
    hover = "accent",
    draw = function(frame, part)
      local pole = part()
      pole:SetPoint("TOPLEFT", frame, "TOPLEFT", 2, 0)
      pole:SetSize(FLAG_POLE_WIDTH, SIZE.icon)
      local banner = part()
      banner:SetPoint("TOPLEFT", frame, "TOPLEFT", 2 + FLAG_POLE_WIDTH, 0)
      banner:SetSize(FLAG_BANNER_WIDTH, FLAG_BANNER_HEIGHT)
    end,
  },
}
local drawnRoles = setmetatable({}, { __mode = "k" }) -- drawn icon frame -> the role it's tinted in at rest

local function DrawnIcon(parent, name)
  local def = DRAWN_ICONS[name]
  local frame = CreateFrame("Frame", nil, parent)
  frame:SetSize(SIZE.icon, SIZE.icon)
  local parts = {}
  def.draw(frame, function()
    local part = frame:CreateTexture(nil, "ARTWORK")
    part:SetColorTexture(1, 1, 1, 1)
    parts[#parts + 1] = part
    return part
  end)

  function frame:SetVertexColor(red, green, blue, alpha)
    for _, part in ipairs(parts) do
      part:SetColorTexture(red, green, blue, alpha or 1)
    end
  end

  frame.icon = name
  drawnRoles[frame] = def.rest
  frame:SetVertexColor(Theme.Color(def.rest))
  return frame
end

Theme.OnRefresh(function()
  for frame, role in pairs(drawnRoles) do
    frame:SetVertexColor(Theme.Color(role))
  end
end)

-- A square box button with one of TSM's icons in the middle (like the X on TSM's windows), or a drawn one
-- ("flag"). tip = its tooltip title, tipText = a line under it. module = M, for error messages.
---@param parent Frame
---@param size number
---@param icon string a UI.ICONS name, or a drawn one ("flag")
---@param tip string|nil
---@param tipText string|nil
---@param module RoboTools.Module|nil
---@return Button
function UI.IconButton(parent, size, icon, tip, tipText, module)
  local button = UI.Button(parent, size, size)
  local drawn = DRAWN_ICONS[icon]
  local restRole, hoverRole = "textDim", "text"
  if drawn then
    button.icon = DrawnIcon(button, icon)
    button.icon:SetPoint("CENTER")
    restRole, hoverRole = drawn.rest, drawn.hover
  else
    button.icon = button:CreateTexture(nil, "ARTWORK")
    button.icon:SetPoint("CENTER")
    UI.SetIcon(button.icon, icon, restRole)
  end

  button:HookScript("OnEnter", function(self)
    self.icon:SetVertexColor(Theme.Color(hoverRole))
  end)

  button:HookScript("OnLeave", function(self)
    self.icon:SetVertexColor(Theme.Color(restRole))
  end)

  if tip then
    UI.AddTip(button, { title = tip, text = tipText, module = module })
  end

  UI.AddDevInfo(button, "icon button", module, function()
    return { { "Icon", tostring(icon) }, { "Tip", tostring(tip or "") } }
  end)

  return button
end

-- A labeled settings button: its edge to the text and to the gear, and the text to the gear
local SETTINGS_LABEL_PAD, SETTINGS_LABEL_GAP = 6, 4
local SETTINGS_LABEL_WIDTH = 24 -- the label's width where the game can't measure text (tests)
local SETTINGS_BARE_SIZE = 16 -- a bare gear's click area

-- "Open <name> settings.": every settings gear's hover and the settings window's page list say it the same way
---@param name string what it opens, in words ("RT Bags", "TSM Groups")
---@return string
function UI.OpenSettingsTip(name)
  return ("Open %s settings."):format(name)
end

-- The one settings button, for RoboTools' own settings ("roboTools") or TSM's ("tsm"), as Config.SETTINGS_BUTTONS
-- names them. Three looks:
--   default: a boxed button, the label ("RT" / "TSM") left of the gear, as wide as they need; where more than one
--     settings button shows, so you can tell them apart;
--   opts.label = false: a boxed square with just the gear (opts.size, a button's height by default);
--   opts.bare = true: just the gear, no box (opts.size, 16), for a side panel's tab.
-- opts = { onClick = fn() (through the error capture), opens = the settings it opens, in words ("RT Bags"; its
--   tooltip is then the one line "Open RT Bags settings.", like the page list's), module = M, context, height, size }.
-- With no opens, the tooltip is the target's title ("RoboTools settings").
---@param parent Frame
---@param target string "roboTools" or "tsm"
---@param opts table
---@return Button
function UI.SettingsButton(parent, target, opts)
  local entry = Core.Config.SETTINGS_BUTTONS[target]
  local module = opts.module
  local button
  if opts.bare then
    local size = opts.size or SETTINGS_BARE_SIZE
    button = CreateFrame("Button", nil, parent)
    button:SetSize(size, size)
    button.icon = button:CreateTexture(nil, "ARTWORK")
    button.icon:SetPoint("CENTER")
    UI.SetIcon(button.icon, "configure", "textDim")
  elseif opts.label == false then
    button = UI.IconButton(parent, opts.size or SIZE.button, "configure")
  else
    button = UI.Button(parent, 1, opts.height)
    button.icon = button:CreateTexture(nil, "ARTWORK")
    button.icon:SetPoint("RIGHT", button, "RIGHT", -SETTINGS_LABEL_PAD, 0)
    UI.SetIcon(button.icon, "configure", "textDim")
    local name = button:CreateFontString(nil, "OVERLAY")
    Theme.Text(name, "settingsLabel")
    name:SetText(entry.label)
    name:SetPoint("LEFT", button, "LEFT", SETTINGS_LABEL_PAD, 0)
    local function PaintName() name:SetTextColor(Theme.Color("text")) end
    Theme.OnRefresh(PaintName)
    PaintName()
    button.name = name
    -- (as wide as the label and the gear need; where the game can't measure text, a standard label width)
    local textWidth = tonumber(name.GetStringWidth and name:GetStringWidth()) or 0
    if textWidth <= 0 then
      textWidth = SETTINGS_LABEL_WIDTH
    end

    button:SetWidth(2 * SETTINGS_LABEL_PAD + textWidth + SETTINGS_LABEL_GAP + SIZE.icon)
  end

  if opts.bare or opts.label ~= false then
    -- (the boxed square's icon button already tints its gear)
    button:HookScript("OnEnter", function(self)
      self.icon:SetVertexColor(Theme.Color("text"))
    end)

    button:HookScript("OnLeave", function(self)
      self.icon:SetVertexColor(Theme.Color("textDim"))
    end)
  end

  button.target = target
  button:SetScript("OnClick", Core.Guard(module, opts.context or "opening a settings page", opts.onClick))
  local tipText = opts.opens and UI.OpenSettingsTip(opts.opens) or entry.title
  UI.AddTip(button, { text = tipText, module = module })
  UI.AddDevInfo(button, "settings button", module, function()
    return { { "Opens", tostring(opts.opens or entry.title) }, { "Target", target } }
  end, entry.title)

  return button
end

-- The close X, the same on every window: TSM's X in a boxed button, SIZE.button square. onClose() runs on a click
-- (through the error capture; module = M and context = "closing your bags" name it in error messages). Only the
-- chrome places it (UI.WindowChrome, UI.PopupCloseButton in UI/Chrome.lua).
---@param parent Frame
---@param onClose fun()
---@param module RoboTools.Module|nil
---@param context string|nil
---@return Button
function UI.CloseButton(parent, onClose, module, context)
  local button = UI.IconButton(parent, SIZE.button, "close", nil, nil, module)
  button:SetScript("OnClick", function()
    Core.SafeCall(module, context or "closing its window", onClose)
  end)

  UI.AddDevInfo(button, "close button", module, nil, "Close")
  return button
end

-- Small bold text button (+, -) in TSM's gold and font, white while hovered. tipText(button) gives its
-- tooltip. module = M, for error messages.
---@param parent Frame
---@param size number
---@param tipText (fun(button: Button): string)|nil
---@param module RoboTools.Module|nil
---@return Button
function UI.GlyphButton(parent, size, tipText, module)
  local button = CreateFrame("Button", nil, parent)
  button:SetSize(size, size)
  button.glyph = Theme.Text(button:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge"), "action")
  button.glyph:SetPoint("CENTER", 0, 1)
  button:SetScript("OnEnter", function(self)
    self.glyph:SetTextColor(Theme.Color("text"))
  end)

  button:SetScript("OnLeave", function(self)
    Theme.Text(self.glyph, "action")
  end)

  if tipText then
    UI.AddTip(button, { text = tipText, module = module })
  end

  UI.AddDevInfo(button, "glyph button", module, function()
    return { { "Glyph", tostring(button.glyph:GetText() or "") } }
  end, function()
    return tipText and tipText(button) or button.glyph:GetText()
  end)

  return button
end

-- A see-through button that takes a click meant for someone else's frame (RT Mat Link: a TSM queue line, whose
-- own click would start the craft). Nothing shows: it only takes the mouse. catcher:Cover(frame) puts it on top of
-- that frame, catcher:Hide() takes it away. catcher:Watch(true) runs place(catcher) every frame until
-- catcher:Watch(false), so place can follow the mouse; onClick(catcher, mouseButton) runs on a click. Both go
-- through the error capture (module = M, context = what a click does).
---@param module RoboTools.Module
---@param context string
---@param onClick fun(catcher: Button, mouseButton: string)
---@param place fun(catcher: Button)
---@return Button
function UI.ClickCatcher(module, context, onClick, place)
  local catcher = CreateFrame("Button", nil, UIParent)
  catcher:Hide()
  catcher:SetFrameStrata("FULLSCREEN_DIALOG")
  catcher:EnableMouse(true)
  catcher:RegisterForClicks("AnyUp")
  catcher:SetScript("OnClick", Core.Guard(module, context, onClick))
  local driver = CreateFrame("Frame", nil, UIParent) -- shown = watching
  catcher.driver = driver
  driver:Hide()
  UI.Throttle(driver, 0, function()
    place(catcher)
  end, module, "following the mouse for " .. context)

  function catcher:Cover(frame)
    self:ClearAllPoints()
    self:SetAllPoints(frame)
    self:Show()
  end

  function catcher:Watch(on)
    driver:SetShown(on)
    if not on then
      self:Hide()
    end
  end

  UI.AddDevInfo(catcher, "click catcher", module, nil, "Shift-click catcher")
  return catcher
end
