-- The buttons made from UI.CreateButton and beside it: icon, settings, close, glyph and the see-through click catcher

local _, ns = ...
local Core = ns.Core
local Theme = Core.Theme
local UI = Core.UI
local SIZE = Theme.SIZE

--- Settings

-- A labeled settings button: its edge to the text and to the gear, and the text to the gear
local SETTINGS_LABEL_PAD, SETTINGS_LABEL_GAP = 6, 4
local SETTINGS_LABEL_WIDTH = 24 -- when the game can't measure text (tests)
local SETTINGS_BARE_SIZE = 16 -- a bare gear's click area

local FLAG_POLE_WIDTH, FLAG_BANNER_WIDTH, FLAG_BANNER_HEIGHT = 2, 9, 7 -- the drawn flag, in px

--[[
  Icons TSM's sheet doesn't have, drawn from solid shapes. They take SetVertexColor like a sheet icon does.
  rest, hover: the theme role it's tinted in, and the one while the mouse is on it
  draw(frame, createPart): makes the shapes. createPart() gives it a new white texture
]]
local DRAWN_ICONS = {
  flag = {
    rest = "text",
    hover = "accent",
    draw = function(frame, createPart)
      local pole = createPart()
      pole:SetPoint("TOPLEFT", frame, "TOPLEFT", 2, 0)
      pole:SetSize(FLAG_POLE_WIDTH, SIZE.icon)

      local banner = createPart()
      banner:SetPoint("TOPLEFT", frame, "TOPLEFT", 2 + FLAG_POLE_WIDTH, 0)
      banner:SetSize(FLAG_BANNER_WIDTH, FLAG_BANNER_HEIGHT)
    end,
  },
}

--- Buttons

local drawnRoles = setmetatable({}, { __mode = "k" }) -- drawn icon -> its role at rest

--- Make one of the DRAWN_ICONS, with SetVertexColor like a sheet icon's texture
local function CreateDrawnIcon(parent, name)
  local drawnIcon = DRAWN_ICONS[name]
  local frame = CreateFrame("Frame", nil, parent)
  frame:SetSize(SIZE.icon, SIZE.icon)

  local parts = {}
  drawnIcon.draw(frame, function()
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
  drawnRoles[frame] = drawnIcon.rest
  frame:SetVertexColor(Theme.GetColor(drawnIcon.rest))
  return frame
end

Theme.OnRefresh(function()
  for frame, role in pairs(drawnRoles) do
    frame:SetVertexColor(Theme.GetColor(role))
  end
end)

--- Make a square button with one of TSM's icons in the middle, or a drawn one. tip is its tooltip's title
---@param parent Frame
---@param size number
---@param icon string a UI.ICONS name, or a drawn one ("flag")
---@param tip string|nil
---@param tipText string|nil
---@param module RoboTools.Module|nil
---@return Button
function UI.CreateIconButton(parent, size, icon, tip, tipText, module)
  local button = UI.CreateButton(parent, size, size)
  local drawnIcon = DRAWN_ICONS[icon]
  local restRole, hoverRole = "textDim", "text"

  if drawnIcon then
    button.icon = CreateDrawnIcon(button, icon)
    button.icon:SetPoint("CENTER")
    restRole, hoverRole = drawnIcon.rest, drawnIcon.hover
  else
    button.icon = button:CreateTexture(nil, "ARTWORK")
    button.icon:SetPoint("CENTER")
    UI.SetIcon(button.icon, icon, restRole)
  end

  button:HookScript("OnEnter", function(self)
    self.icon:SetVertexColor(Theme.GetColor(hoverRole))
  end)

  button:HookScript("OnLeave", function(self)
    self.icon:SetVertexColor(Theme.GetColor(restRole))
  end)

  if tip then
    UI.AddTip(button, { title = tip, text = tipText, module = module })
  end

  UI.AddDevInfo(button, "icon button", module, function()
    return { { "Icon", tostring(icon) }, { "Tip", tostring(tip or "") } }
  end)

  return button
end

--- Word a settings tip, the same on every gear and in the settings window's page list
---@param name string what it opens, in words ("RT Bags", "TSM Groups")
---@return string
function UI.GetSettingsTip(name)
  return ("Open %s settings."):format(name)
end

--- Add a settings button's gear texture, anchored by the arguments of SetPoint
local function AddGear(button, ...)
  button.icon = button:CreateTexture(nil, "ARTWORK")
  button.icon:SetPoint(...)
  UI.SetIcon(button.icon, "configure", "textDim")
end

--- Make just the gear, no box
local function CreateBareGear(parent, size)
  local button = CreateFrame("Button", nil, parent)
  button:SetSize(size, size)
  AddGear(button, "CENTER")
  return button
end

--- Make a boxed button with the target's name beside the gear, as wide as both need
local function CreateLabeledGear(parent, height, labelText)
  local button = UI.CreateButton(parent, 1, height)
  AddGear(button, "RIGHT", button, "RIGHT", -SETTINGS_LABEL_PAD, 0)

  local name = button:CreateFontString(nil, "OVERLAY")
  Theme.StyleText(name, "settingsLabel")
  name:SetText(labelText)
  name:SetPoint("LEFT", button, "LEFT", SETTINGS_LABEL_PAD, 0)

  local function PaintName() name:SetTextColor(Theme.GetColor("text")) end
  Theme.OnRefresh(PaintName)
  PaintName()
  button.name = name

  local textWidth = tonumber(name.GetStringWidth and name:GetStringWidth()) or 0
  if textWidth <= 0 then
    textWidth = SETTINGS_LABEL_WIDTH
  end

  button:SetWidth(2 * SETTINGS_LABEL_PAD + textWidth + SETTINGS_LABEL_GAP + SIZE.icon)
  return button
end

--- Brighten a settings button's gear while the mouse is on it
local function AddGearHover(button)
  button:HookScript("OnEnter", function(self)
    self.icon:SetVertexColor(Theme.GetColor("text"))
  end)

  button:HookScript("OnLeave", function(self)
    self.icon:SetVertexColor(Theme.GetColor("textDim"))
  end)
end

--[[
  Make a settings button, for RoboTools' own settings or TSM's: "RT" or "TSM" beside a gear, to tell them apart
  options.label: false for a boxed gear with no name
  options.bare: true for just the gear, no box
  options.size, options.height: a gear's size without a name, and the button's height with one
  options.onClick(): runs on a click
  options.opens: what it opens, for its tip ("RT Bags"), or nil for the target's title
  options.module, options.context: for error messages
]]
---@param parent Frame
---@param target string "roboTools" or "tsm"
---@param options table
---@return Button
function UI.CreateSettingsButton(parent, target, options)
  local settingsTarget = Core.Config.SETTINGS_BUTTONS[target]
  local module = options.module
  local button
  if options.bare then
    button = CreateBareGear(parent, options.size or SETTINGS_BARE_SIZE)
  elseif options.label == false then
    button = UI.CreateIconButton(parent, options.size or SIZE.button, "configure")
  else
    button = CreateLabeledGear(parent, options.height, settingsTarget.label)
  end

  -- The boxed gear is an icon button, which tints it already
  if options.bare or options.label ~= false then
    AddGearHover(button)
  end

  button.target = target
  button:SetScript("OnClick", Core.Guard(module, options.context or "opening a settings page", options.onClick))
  local tipText = options.opens and UI.GetSettingsTip(options.opens) or settingsTarget.title
  UI.AddTip(button, { text = tipText, module = module })
  UI.AddDevInfo(button, "settings button", module, function()
    return { { "Opens", tostring(options.opens or settingsTarget.title) }, { "Target", target } }
  end, settingsTarget.title)

  return button
end

--- Make the close X. Only UI/Chrome.lua places it
---@param parent Frame
---@param onClose fun()
---@param module RoboTools.Module|nil
---@param context string|nil
---@return Button
function UI.CreateCloseButton(parent, onClose, module, context)
  local button = UI.CreateIconButton(parent, SIZE.button, "close", nil, nil, module)
  button:SetScript("OnClick", function()
    Core.RunSafely(module, context or "closing its window", onClose)
  end)

  UI.AddDevInfo(button, "close button", module, nil, "Close")
  return button
end

--- Make a small bold text button (+ or -) in TSM's gold. tipText(button) gives its tip
---@param parent Frame
---@param size number
---@param tipText (fun(button: Button): string)|nil
---@param module RoboTools.Module|nil
---@return Button
function UI.CreateGlyphButton(parent, size, tipText, module)
  local button = CreateFrame("Button", nil, parent)
  button:SetSize(size, size)

  button.glyph = Theme.StyleText(button:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge"), "action")
  button.glyph:SetPoint("CENTER", 0, 1)

  button:SetScript("OnEnter", function(self)
    self.glyph:SetTextColor(Theme.GetColor("text"))
  end)

  button:SetScript("OnLeave", function(self)
    Theme.StyleText(self.glyph, "action")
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

--- Make a see-through button that takes a click meant for another frame, like a line in TSM's crafting queue
---@param module RoboTools.Module
---@param context string
---@param onClick fun(catcher: Button, mouseButton: string)
---@param place fun(catcher: Button)
---@return Button
function UI.CreateClickCatcher(module, context, onClick, place)
  local catcher = CreateFrame("Button", nil, UIParent)
  catcher:Hide()
  catcher:SetFrameStrata("FULLSCREEN_DIALOG")
  catcher:EnableMouse(true)
  catcher:RegisterForClicks("AnyUp")
  catcher:SetScript("OnClick", Core.Guard(module, context, onClick))

  local driver = CreateFrame("Frame", nil, UIParent) -- shown while watching
  catcher.driver = driver
  driver:Hide()

  UI.Throttle(driver, 0, function()
    place(catcher)
  end, module, "following the mouse for " .. context)

  function catcher:CoverFrame(frame)
    self:ClearAllPoints()
    self:SetAllPoints(frame)
    self:Show()
  end

  --- Start or stop following the mouse: while it's on, place(catcher) runs every frame
  function catcher:Watch(isWatching)
    driver:SetShown(isWatching)
    if not isWatching then
      self:Hide()
    end
  end

  UI.AddDevInfo(catcher, "click catcher", module, nil, "Shift-click catcher")
  return catcher
end
