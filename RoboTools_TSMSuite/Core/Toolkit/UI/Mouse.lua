-- The mouse on a window's background and on a small frame with a hover tip, and if the player's hands are full

local _, ns = ...
local Core = ns.Core
local UI = Core.UI

--- Settings

-- A key binding on a mouse button only fires when no frame took the click, so the windows let these through
local SIDE_BUTTONS = { "MiddleButton", "Button4", "Button5" }
-- A right-click that reaches the world cancels a waiting spell. An addon can't: SpellStopTargeting is blocked
local SIDE_AND_RIGHT_BUTTONS = { "MiddleButton", "Button4", "Button5", "RightButton" }
-- Seconds between looks while the right button goes through. With the spell gone, a right-click hits what's behind
local WATCH_SECONDS = 0.1

--- Set-up that waits for combat to end

-- The game blocks SetPropagateMouseClicks, SetPropagateMouseMotion and SetPassThroughButtons on any frame in combat
local waitingForCombatEnd = {} -- each frame made in combat as { frame, setUp }, for when the fight ends

--- Run setUp(frame) now, or when combat ends. True when it ran now
local function SetUpOutOfCombat(frame, setUp)
  if InCombatLockdown and InCombatLockdown() then
    waitingForCombatEnd[#waitingForCombatEnd + 1] = { frame = frame, setUp = setUp }
    return false
  end

  setUp(frame)
  return true
end

-- Registered as the file loads, so never while the core hands the event out
if not Core.otherCopy then
  Core.RegisterEvent(waitingForCombatEnd, "PLAYER_REGEN_ENABLED", function()
    for index = #waitingForCombatEnd, 1, -1 do
      local waitingSetup = waitingForCombatEnd[index]
      waitingForCombatEnd[index] = nil
      waitingSetup.setUp(waitingSetup.frame)
    end
  end, "setting up the mouse on what was made in combat")
end

--- Let a frame take the mouse for its own tip, and hand every click and the hover on to what's under it
local function SetPassThrough(frame)
  frame:EnableMouse(true)
  if frame.SetPropagateMouseClicks then
    frame:SetPropagateMouseClicks(true)
  end

  if frame.SetPropagateMouseMotion then
    frame:SetPropagateMouseMotion(true)
  end
end

--- Let the mouse through a small frame that only wants a hover tip. Call it after the frame's scripts are set
---@param frame Frame
function UI.PassMouseThrough(frame)
  -- In combat the mouse stays off until the fight ends, or the frame would keep every click from its row
  if not SetUpOutOfCombat(frame, SetPassThrough) then
    frame:EnableMouse(false)
  end
end

--- A window's background

local windowFrames = {} -- every frame set up by UI.AddWindowMouse
local isRightPassing = false -- true while the windows let the right button through, never in combat

--- Let the side buttons through a window, and the right one too while a spell waits
local function PassButtons(frame)
  if frame.SetPassThroughButtons then
    frame:SetPassThroughButtons(unpack(isRightPassing and SIDE_AND_RIGHT_BUTTONS or SIDE_BUTTONS))
  end
end

local function SetUpWindow(frame)
  windowFrames[#windowFrames + 1] = frame
  PassButtons(frame)
end

local RefreshRightPass -- set below

--- Check if a spell waits for its target, like Disenchant on the cursor
---@return boolean
function UI.IsSpellWaiting()
  return SpellIsTargeting ~= nil and SpellIsTargeting() and true or false
end

--- Start or stop looking for a waiting spell
local function SetWatching(isOn)
  if not UI.spellWatch then
    if not isOn then
      return
    end

    UI.spellWatch = CreateFrame("Frame", nil, UIParent)
    UI.Throttle(UI.spellWatch, WATCH_SECONDS, function()
      RefreshRightPass()
    end, nil, "looking for a spell that waits for its target")
  end

  UI.spellWatch:SetShown(isOn)
end

--- Let the right button through the windows while a spell waits. As combat starts, it's always taken back
---@param isCombatStarting boolean|nil
function RefreshRightPass(isCombatStarting)
  local shouldPass = not isCombatStarting and UI.IsSpellWaiting()
  if shouldPass == isRightPassing then
    return
  end

  -- The game blocks a change in combat
  if not isCombatStarting and InCombatLockdown and InCombatLockdown() then
    return
  end

  isRightPassing = shouldPass
  for index = 1, #windowFrames do PassButtons(windowFrames[index]) end
  SetWatching(shouldPass)
end

-- A window also looks for itself as the mouse comes onto it, in case the game told nothing
if not Core.otherCopy then
  Core.RegisterEvent(windowFrames, "CURRENT_SPELL_CAST_CHANGED", function()
    RefreshRightPass()
  end, "letting a right-click through the windows while a spell waits for its target")

  Core.RegisterEvent(windowFrames, "PLAYER_REGEN_DISABLED", function()
    RefreshRightPass(true)
  end, "taking the right-click back from the windows for combat")

  Core.RegisterEvent(windowFrames, "PLAYER_REGEN_ENABLED", function()
    RefreshRightPass()
  end, "letting a right-click through the windows after combat")
end

--- Put a held item back on a right-click
local function DropCursor(_, mouseButton)
  if mouseButton == "RightButton" then
    Core.Item.ClearCursor()
  end
end

--[[
  Stop clicks at a window's background, where a right-click puts a held item back. Use it, not EnableMouse(true).
  A cover that must block every click, a menu and a control keep EnableMouse(true): this lets some buttons through.
]]
---@param frame Frame a window, or a mouse-taking strip of one
---@param module RoboTools.Module|nil whose window it is, for error messages
function UI.AddWindowMouse(frame, module)
  frame:EnableMouse(true)
  frame:HookScript("OnMouseUp", Core.Guard(module, "putting a held item back", DropCursor))
  frame:HookScript(
    "OnEnter",
    Core.Guard(module, "looking for a spell that waits for its target", function()
      RefreshRightPass()
    end)
  )
  SetUpOutOfCombat(frame, SetUpWindow)
end

--- The player's hands

local waitingForMouseUp = 0 -- how many UI.RunAfterMouseUp calls still have to run

--[[
  Run something now, or just after a held mouse button is let go. A text box loses its focus on a click's press, and
  a redraw then can move the button under the mouse, so the click never lands.
]]
---@param run fun()
---@param module RoboTools.Module|nil whose code it is, for error messages
---@param context string what it does, for error messages
function UI.RunAfterMouseUp(run, module, context)
  local guardedRun = Core.Guard(module, context, run)
  local function RunWhenUp()
    if IsMouseButtonDown and IsMouseButtonDown() then
      C_Timer.After(0, RunWhenUp)
    else
      -- One frame more: nothing says the release's click comes before that frame's timers
      C_Timer.After(0, function()
        waitingForMouseUp = waitingForMouseUp - 1
        guardedRun()
      end)
    end
  end

  if IsMouseButtonDown and IsMouseButtonDown() and C_Timer then
    waitingForMouseUp = waitingForMouseUp + 1
    C_Timer.After(0, RunWhenUp)
  else
    guardedRun()
  end
end

--- Check if the player is in the middle of something that a change from elsewhere mustn't land under
---@return boolean
function UI.IsPlayerBusy()
  return (InCombatLockdown and InCombatLockdown())
    or (GetCurrentKeyBoardFocus and GetCurrentKeyBoardFocus() ~= nil)
    or (IsMouseButtonDown and IsMouseButtonDown())
    or (GetCursorInfo and GetCursorInfo() ~= nil)
    or waitingForMouseUp > 0
    or UI.IsListOpen()
    or UI.IsAsking()
    or (ColorPickerFrame and ColorPickerFrame:IsShown())
    or false
end
