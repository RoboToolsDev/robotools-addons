--[[
  The key bindings. Bindings.xml lists the actions the game shows in Options > Keybindings. A module gives each one its
  row text and what to run when its key goes down or up (Register), and asks whether the key is held (IsHeld).
]]

local _, ns = ...
local Core = ns.Core
local Keybinds = {}
Core.Keybinds = Keybinds

Keybinds.HEADER_KEY = "ROBOTOOLS" -- header="ROBOTOOLS" in Bindings.xml. BINDING_HEADER_ROBOTOOLS is its text
-- Searching Keybindings also lists the header as a row of its own, "HEADER_ROBOTOOLS" without BINDING_NAME_HEADER_<key>

local onChange, owners = {}, {} -- action -> what to run on a press or a release, and the module it's from
local rowTexts = {} -- action -> its row's text in Keybindings
local heldSince = {} -- action -> when its key went down, while it's held
local isOnKeyboard = {} -- action -> true when that was a keyboard key, which can be checked again

-- A second copy of the Suite leaves the bindings alone
local frame
if not Core.otherCopy then
  BINDING_HEADER_ROBOTOOLS = Core.Config.TITLE
  BINDING_NAME_HEADER_ROBOTOOLS = Core.Config.TITLE
  frame = CreateFrame("Frame", "RoboToolsKeybinds")
end

--[[
  Set up a module's key binding. Call it as the module's file loads, so its row reads right even with the module off
  action: its name in Bindings.xml. text: its row in Keybindings
  onPressOrRelease(): its key went down or up. Ask Keybinds.IsHeld which
]]
---@param module RoboTools.Module
---@param action string
---@param text string
---@param onPressOrRelease fun()|nil
function Keybinds.Register(module, action, text, onPressOrRelease)
  if Core.otherCopy then
    return
  end
  _G["BINDING_NAME_" .. action] = text
  owners[action], onChange[action], rowTexts[action] = module, onPressOrRelease, text
end

--- Get an action's row text in Keybindings, to tell the player which one to bind
---@param action string
---@return string
function Keybinds.GetRowText(action)
  return rowTexts[action] or action
end

local MODIFIERS = { "ALT", "CTRL", "SHIFT", "META" }

--- Get a binding's key without its modifiers ("SHIFT-F" -> "F"). nil for the mouse, which IsKeyDown can't see
---@param binding string
---@return string|nil
local function GetPlainKey(binding)
  local key, stripped = binding, true
  while stripped do
    stripped = false
    for _, modifier in ipairs(MODIFIERS) do
      local baseKey = key:match("^" .. modifier .. "%-(.+)$")
      if baseKey then
        key, stripped = baseKey, true
      end
    end
  end

  if key:find("^BUTTON%d") or key:find("^MOUSEWHEEL") then
    return nil
  end

  return key
end

--- Check whether a keyboard key bound to an action is down now
---@param action string
---@return boolean
local function IsKeyboardKeyDown(action)
  if not (IsKeyDown and GetBindingKey) then
    return false
  end

  for _, binding in ipairs({ GetBindingKey(action) }) do
    local key = GetPlainKey(binding)
    if key and IsKeyDown(key) then
      return true
    end
  end

  return false
end

--- Take a key press or release from Bindings.xml. state = "down" or "up"
---@param action string
---@param state string
function Keybinds.Press(action, state)
  heldSince[action] = state == "down" and Core.GetNow() or nil
  isOnKeyboard[action] = state == "down" and IsKeyboardKeyDown(action)
  if onChange[action] then
    Core.RunSafely(owners[action], "using a key binding", onChange[action])
  end
end

if frame then
  frame.Press = Keybinds.Press
end

--- Check whether Ctrl, Alt or Shift is down now. The one place that asks for a key choice, so every module agrees
---@param modifier string "ctrl", "alt" or "shift"
---@return boolean
function Keybinds.IsModifierHeld(modifier)
  local isDown = (modifier == "ctrl" and IsControlKeyDown)
    or (modifier == "alt" and IsAltKeyDown)
    or (modifier == "shift" and IsShiftKeyDown)
  return isDown and isDown() and true or false
end

--- Key choices: what a setting offers when it holds "which key does this", like RT Tooltip's Show prices.

-- The saved value is the key of this table. "custom" = a key the player binds in Keybindings, for the setting's action
Keybinds.CHOICES = {
  off = "Off",
  always = "Always",
  ctrl = "While Ctrl is held",
  alt = "While Alt is held",
  shift = "While Shift is held",
  ctrlAlt = "While Ctrl+Alt is held",
  custom = "Custom key",
}
-- The order a dropdown lists them in
Keybinds.CHOICE_ORDER = { "off", "always", "ctrl", "alt", "shift", "ctrlAlt", "custom" }

-- The choices that are a fixed key, as help text
local CHOICE_KEYS = { ctrl = "Ctrl", alt = "Alt", shift = "Shift", ctrlAlt = "Ctrl+Alt" }

--- Check whether a choice's key is down now. A value from a newer version counts as off
---@param choice string a key of Keybinds.CHOICES
---@param action string|nil the Bindings.xml action a custom choice means (nil: the setting offers no custom key)
---@return boolean
function Keybinds.IsChoiceHeld(choice, action)
  if choice == "always" then
    return true
  end

  if choice == "ctrl" or choice == "alt" or choice == "shift" then
    return Keybinds.IsModifierHeld(choice)
  end

  if choice == "ctrlAlt" then
    return Keybinds.IsModifierHeld("ctrl") and Keybinds.IsModifierHeld("alt")
  end

  if choice == "custom" and action then
    return Keybinds.IsHeld(action)
  end

  return false
end

--- Write a choice's key as help text: "Ctrl+Alt", or what the player bound for a custom one
---@param choice string a key of Keybinds.CHOICES
---@param action string the Bindings.xml action a custom choice means
---@return string
function Keybinds.GetChoiceText(choice, action)
  if choice == "custom" then
    return Keybinds.GetKeyText(action) or "your custom key"
  end
  return CHOICE_KEYS[choice] or Keybinds.CHOICES[choice] or tostring(choice)
end

-- The settings that hold a key choice, by label: { module, read }. So no module reads another one's settings
local uses = {}
local useOrder = {}

--- Set up a setting that holds a key choice, as its module's file loads. label = its name in "Same key as <label>"
---@param module RoboTools.Module
---@param label string
---@param read fun(): string|nil
function Keybinds.UseChoice(module, label, read)
  if not uses[label] then
    useOrder[#useOrder + 1] = label
  end
  uses[label] = { module = module, read = read }
end

--- Find another setting on the same fixed key. Always isn't a key, and the game gives a custom one to one action only
---@param choice string|nil
---@param ownLabel string
---@return string|nil
function Keybinds.FindSameKey(choice, ownLabel)
  if not CHOICE_KEYS[choice or ""] then
    return nil
  end

  for _, label in ipairs(useOrder) do
    local use = uses[label]
    if label ~= ownLabel and use.module.enabled ~= false then
      local ok, otherChoice = pcall(use.read)
      if ok and otherChoice == choice then
        return label
      end
    end
  end

  return nil
end

--- Check whether an action's key is held down now
---@param action string
---@return boolean
function Keybinds.IsHeld(action)
  if not heldSince[action] then
    return false
  end

  -- A release can get lost (a loading screen, the window losing focus), so the keys are checked too. The mouse can't be
  if isOnKeyboard[action] and not IsKeyboardKeyDown(action) then
    heldSince[action] = nil
    return false
  end

  return true
end

--- Get an action's key as the game writes it, two of them joined with " or ", or nil while nothing is bound
---@param action string
---@return string|nil
function Keybinds.GetKeyText(action)
  if not GetBindingKey then
    return nil
  end

  local texts = {}
  for _, binding in ipairs({ GetBindingKey(action) }) do
    texts[#texts + 1] = GetBindingText and GetBindingText(binding) or binding
  end

  if #texts == 0 then
    return nil
  end

  return table.concat(texts, " or ")
end

--- Open the game's Keybindings page. It can't scroll to our section, so tell the player where it is. Not in combat
---@return boolean opened
function Keybinds.Open()
  if InCombatLockdown and InCombatLockdown() then
    return false
  end

  local categoryId = Settings and Settings.KEYBINDINGS_CATEGORY_ID
  if categoryId and Settings.OpenToCategory and pcall(Settings.OpenToCategory, categoryId) then
    return true
  end

  if KeyBindingFrame_LoadUI then
    pcall(KeyBindingFrame_LoadUI)
  end

  if KeyBindingFrame and ShowUIPanel and pcall(ShowUIPanel, KeyBindingFrame) then
    return true
  end

  return false
end

-- A loading screen eats key releases, so nothing counts as held after one
if frame then
  Core.RegisterEvent(frame, "PLAYER_LEAVING_WORLD", function()
    for action in pairs(heldSince) do heldSince[action] = nil end
  end, "clearing held keys")
end
