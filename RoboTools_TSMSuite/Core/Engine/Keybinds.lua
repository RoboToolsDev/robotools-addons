-- RoboToolsCore, back end: key bindings. Bindings.xml (next to the TOC) lists the actions the game shows in
-- Options > Keybindings, all under one header; a module gives each action its row text and a function to run when
-- the key goes down or up (Keybinds.Register), and asks whether the key is held (Keybinds.IsHeld). Never makes frames
-- of its own beyond the one the bindings call through.

local _, ns = ...
local Core = ns.Core
local Keybinds = {}
Core.Keybinds = Keybinds

Keybinds.HEADER_KEY = "ROBOTOOLS" -- Bindings.xml's header="ROBOTOOLS" (BINDING_HEADER_ROBOTOOLS is its text)
-- The game also lists the header as a row of its own when Keybindings is searched (found in game), and reads
-- that row's name from BINDING_NAME_HEADER_<key>: without it the row shows the raw "HEADER_ROBOTOOLS".

local onChange, owners = {}, {} -- action -> what to run on a press / release, and whose it is (for error messages)
local rowTexts = {} -- action -> its row's text in Keybindings
local heldSince = {} -- action -> the time its key went down, while it's held

-- The key bindings only reach the first copy of the Suite (a second copy leaves them alone, like its popups)
local frame
if not Core.otherCopy then
  BINDING_HEADER_ROBOTOOLS = Core.Config.TITLE
  BINDING_NAME_HEADER_ROBOTOOLS = Core.Config.TITLE
  frame = CreateFrame("Frame", "RoboToolsKeybinds")
end

-- A module's key binding: `action` is its Bindings.xml name, `text` the row's name in Keybindings, onChange() runs
-- when its key goes down or up (check Keybinds.IsHeld there). Called when the module's file loads, so the row
-- reads right even with the module turned off.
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

-- The action's row text in Keybindings ("RT Tooltip: show prices"), for help that tells the player which row to bind
---@param action string
---@return string
function Keybinds.RowText(action)
  return rowTexts[action] or action
end

-- What Bindings.xml calls with the key's state ("down" or "up")
---@param action string
---@param state string
function Keybinds.Press(action, state)
  heldSince[action] = state == "down" and Core.Now() or nil
  if onChange[action] then
    Core.SafeCall(owners[action], "using a key binding", onChange[action])
  end
end

if frame then
  frame.Press = Keybinds.Press
end

-- Whether a modifier key ("ctrl", "alt" or "shift") is down now. The one place that asks the game, for every
-- module that gives a key choice (RT Tooltip's Show and Stack total keys, RT Group Picker's click).
---@param modifier string "ctrl", "alt" or "shift"
---@return boolean
function Keybinds.ModifierHeld(modifier)
  local isDown = (modifier == "ctrl" and IsControlKeyDown)
    or (modifier == "alt" and IsAltKeyDown)
    or (modifier == "shift" and IsShiftKeyDown)
  return isDown and isDown() and true or false
end

-- ============================================================================
-- Key choices: the list a setting offers when it holds "which key does this" (RT Tooltip's Show and Stack total,
-- RT Group Picker's hover key). The names, the check and the help text live here once; each setting only says
-- which of the choices it offers (Options.KeyChoiceRow draws the dropdown).
-- ============================================================================

-- Every key choice and its name for players. The saved value is the key: "custom" is a key the player binds in the
-- game's Keybindings (the action the setting names, listed in Bindings.xml).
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

-- The key choices as short help text ("Ctrl+Alt"), for a choice that's a fixed key
local CHOICE_KEYS = { ctrl = "Ctrl", alt = "Alt", shift = "Shift", ctrlAlt = "Ctrl+Alt" }

-- Whether a choice's key is down now: always is, ctrl / alt / shift / ctrlAlt while those keys are held, custom
-- while the binding `action` is held. Off is not, nor anything else (a value from a newer version).
---@param choice string a key of Keybinds.CHOICES
---@param action string|nil the Bindings.xml action a custom choice means (nil: the setting offers no custom key)
---@return boolean
function Keybinds.ChoiceHeld(choice, action)
  if choice == "always" then
    return true
  end

  if choice == "ctrl" or choice == "alt" or choice == "shift" then
    return Keybinds.ModifierHeld(choice)
  end

  if choice == "ctrlAlt" then
    return Keybinds.ModifierHeld("ctrl") and Keybinds.ModifierHeld("alt")
  end

  if choice == "custom" and action then
    return Keybinds.IsHeld(action)
  end

  return false
end

-- A choice's key as help text: "Ctrl+Alt", or the key bound in Keybindings for Custom ("your custom key" while
-- none is bound)
---@param choice string a key of Keybinds.CHOICES
---@param action string the Bindings.xml action a custom choice means
---@return string
function Keybinds.ChoiceText(choice, action)
  if choice == "custom" then
    return Keybinds.KeyText(action) or "your custom key"
  end
  return CHOICE_KEYS[choice] or Keybinds.CHOICES[choice] or tostring(choice)
end

-- Each setting that holds a key choice, by its label: { module, read }. The core uses it to tell a player when two
-- settings share a key, so no module reads another module's settings.
local uses = {}
local useOrder = {}

-- A setting holds a key choice: `label` names it for the "Same key as <label>" note, read() gives its saved choice
-- (nil while its settings aren't loaded). Called when the module's file loads; calling again with the same label
-- replaces it.
---@param module RoboTools.Module
---@param label string
---@param read fun(): string|nil
function Keybinds.UseChoice(module, label, read)
  if not uses[label] then
    useOrder[#useOrder + 1] = label
  end
  uses[label] = { module = module, read = read }
end

-- The label of another setting that holds the same fixed key as `choice` (Ctrl, Alt, Shift or Ctrl+Alt), or nil.
-- `ownLabel` is the asking setting's own. A turned-off module's settings don't count; neither do Always (not a
-- key) and Custom (the game gives a bound key to one action only).
---@param choice string|nil
---@param ownLabel string
---@return string|nil
function Keybinds.SameKey(choice, ownLabel)
  if not CHOICE_KEYS[choice or ""] then
    return nil
  end

  for _, label in ipairs(useOrder) do
    local use = uses[label]
    if label ~= ownLabel and use.module.enabled ~= false then
      local ok, other = pcall(use.read)
      if ok and other == choice then
        return label
      end
    end
  end

  return nil
end

-- A binding's key without its modifiers ("SHIFT-F" -> "F"), as IsKeyDown names it; nil for a mouse button
-- or the wheel (IsKeyDown can't tell, so those are trusted as pressed)
local MODIFIERS = { "ALT", "CTRL", "SHIFT", "META" }
---@param binding string
---@return string|nil
local function PlainKey(binding)
  local key, stripped = binding, true
  while stripped do
    stripped = false
    for _, modifier in ipairs(MODIFIERS) do
      local rest = key:match("^" .. modifier .. "%-(.+)$")
      if rest then
        key, stripped = rest, true
      end
    end
  end

  if key:find("^BUTTON%d") or key:find("^MOUSEWHEEL") then
    return nil
  end

  return key
end

-- Whether the action's key is held down right now. A release the game never told us about (a loading screen, the
-- game losing focus) must not leave it held for good: the game is asked about the bound keys too, and a key it
-- says is up ends the hold.
---@param action string
---@return boolean
function Keybinds.IsHeld(action)
  if not heldSince[action] then
    return false
  end

  if IsKeyDown and GetBindingKey then
    local checked, anyDown = false, false
    for _, binding in ipairs({ GetBindingKey(action) }) do
      local key = PlainKey(binding)
      if key then
        checked = true
        if IsKeyDown(key) then
          anyDown = true
        end
      end
    end

    if checked and not anyDown then
      heldSince[action] = nil
      return false
    end
  end

  return true
end

-- The action's key as the game writes it ("F", "Shift-F"; two keys joined with " or "), nil while nothing is bound
---@param action string
---@return string|nil
function Keybinds.KeyText(action)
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

-- Opens the game's Keybindings page. The game has no way to scroll to our section, so callers tell the player
-- where it is (Config.TITLE). Returns false when it can't open (in combat, or the game has no such page).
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

-- A loading screen eats key releases: nothing counts as held after one
if frame then
  Core.RegisterEvent(frame, "PLAYER_LEAVING_WORLD", function()
    for action in pairs(heldSince) do heldSince[action] = nil end
  end, "clearing held keys")
end
