-- RoboToolsCore, back end: key bindings. Bindings.xml (next to the TOC) lists the actions the game shows in
-- Options > Keybindings, all under one header; a module gives each action its row text and a function to run when
-- the key goes down or up (Keybinds.Register), and asks whether the key is held (Keybinds.IsHeld). Never makes frames
-- of its own beyond the one the bindings call through.

local _, ns = ...
local Core = ns.Core
local Keybinds = {}
Core.Keybinds = Keybinds

Keybinds.HEADER_KEY = "ROBOTOOLS" -- Bindings.xml's header="ROBOTOOLS" (BINDING_HEADER_ROBOTOOLS is its text)

local onChange, owners = {}, {} -- action -> what to run on a press / release, and whose it is (for error messages)
local heldSince = {} -- action -> the time its key went down, while it's held

-- The key bindings only reach the first copy of the Suite (a second copy leaves them alone, like its popups)
local frame
if not Core.otherCopy then
  BINDING_HEADER_ROBOTOOLS = Core.Config.TITLE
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
  if Core.otherCopy then return end
  _G["BINDING_NAME_" .. action] = text
  owners[action], onChange[action] = module, onPressOrRelease
end

-- What Bindings.xml calls with the key's state ("down" or "up")
---@param action string
---@param state string
function Keybinds.Press(action, state)
  heldSince[action] = state == "down" and (GetTime and GetTime() or 0) or nil
  if onChange[action] then
    Core.SafeCall(owners[action], "using a key binding", onChange[action])
  end
end
if frame then frame.Press = Keybinds.Press end

-- Whether a modifier key ("ctrl", "alt" or "shift") is down now. The one place that asks the game, for every
-- module that gives a key choice (RT Tooltip's Show and Stack total keys, RT Group Picker's click).
---@param modifier string "ctrl", "alt" or "shift"
---@return boolean
function Keybinds.ModifierHeld(modifier)
  local isDown = (modifier == "ctrl" and IsControlKeyDown) or (modifier == "alt" and IsAltKeyDown)
    or (modifier == "shift" and IsShiftKeyDown)
  return isDown and isDown() and true or false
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
      if rest then key, stripped = rest, true end
    end
  end
  if key:find("^BUTTON%d") or key:find("^MOUSEWHEEL") then return nil end
  return key
end

-- Whether the action's key is held down right now. A release the game never told us about (a loading screen, the
-- game losing focus) must not leave it held for good: the game is asked about the bound keys too, and a key it
-- says is up ends the hold.
---@param action string
---@return boolean
function Keybinds.IsHeld(action)
  if not heldSince[action] then return false end
  if IsKeyDown and GetBindingKey then
    local checked, anyDown = false, false
    for _, binding in ipairs({ GetBindingKey(action) }) do
      local key = PlainKey(binding)
      if key then
        checked = true
        if IsKeyDown(key) then anyDown = true end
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
  if not GetBindingKey then return nil end
  local texts = {}
  for _, binding in ipairs({ GetBindingKey(action) }) do
    texts[#texts + 1] = GetBindingText and GetBindingText(binding) or binding
  end
  if #texts == 0 then return nil end
  return table.concat(texts, " or ")
end

-- Opens the game's Keybindings page. The game has no way to scroll to our section, so callers tell the player
-- where it is (Config.TITLE). Returns false when it can't open (in combat, or the game has no such page).
---@return boolean opened
function Keybinds.Open()
  if InCombatLockdown and InCombatLockdown() then return false end
  local categoryId = Settings and Settings.KEYBINDINGS_CATEGORY_ID
  if categoryId and Settings.OpenToCategory and pcall(Settings.OpenToCategory, categoryId) then return true end
  if KeyBindingFrame_LoadUI then pcall(KeyBindingFrame_LoadUI) end
  if KeyBindingFrame and ShowUIPanel and pcall(ShowUIPanel, KeyBindingFrame) then return true end
  return false
end

-- A loading screen eats key releases: nothing counts as held after one
if frame then
  Core.RegisterEvent(frame, "PLAYER_LEAVING_WORLD", function()
    for action in pairs(heldSince) do heldSince[action] = nil end
  end, "clearing held keys")
end
