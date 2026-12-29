-- RoboToolsCore, front end: what the mouse does on a frame's own space: a window's background (clicks stop at it,
-- a right-click puts a held item back, the other buttons go on to the game's key bindings) and a small frame
-- that only wants its own hover tip; and whether the player's hands are full (UI widgets, part of UI.lua).

local _, ns = ...
local Core = ns.Core
local UI = Core.UI

-- The game blocks SetPropagateMouseClicks, SetPropagateMouseMotion and SetPassThroughButtons in combat, on any
-- frame ("Interface action failed because of an AddOn"). So a frame made in a fight is set up when the fight ends.
local waitingForCombatEnd = {} -- { frame = , setUp = } for each frame made in combat

--- Runs setUp(frame) now, or when combat ends. True when it ran now.
local function SetUpOutOfCombat(frame, setUp)
  if InCombatLockdown and InCombatLockdown() then
    waitingForCombatEnd[#waitingForCombatEnd + 1] = { frame = frame, setUp = setUp }
    return false
  end

  setUp(frame)
  return true
end

-- (registered as the file loads, not with the first frame: never while the core hands the event out)
if not Core.otherCopy then
  Core.RegisterEvent(waitingForCombatEnd, "PLAYER_REGEN_ENABLED", function()
    for index = #waitingForCombatEnd, 1, -1 do
      local waiting = waitingForCombatEnd[index]
      waitingForCombatEnd[index] = nil
      waiting.setUp(waiting.frame)
    end
  end, "setting up the mouse on what was made in combat")
end

-- UI.PassMouseThrough(frame): for a small frame that sits on a row only for a hover tip of its own (a group row's
-- type icon). It takes the mouse for that tip and hands every click and the hover on to the row under it. A frame
-- made in combat leaves the mouse alone until combat ends (the row under it gets everything, only the frame's own
-- tip waits): each row first made mid-fight threw both blocked calls and its icon kept the mouse to itself until a
-- reload. Call it after the frame's scripts are set, so the mouse stays off behind them.
local function SetPassThrough(frame)
  frame:EnableMouse(true)
  if frame.SetPropagateMouseClicks then
    frame:SetPropagateMouseClicks(true)
  end

  if frame.SetPropagateMouseMotion then
    frame:SetPropagateMouseMotion(true)
  end
end

---@param frame Frame
function UI.PassMouseThrough(frame)
  if not SetUpOutOfCombat(frame, SetPassThrough) then
    frame:EnableMouse(false)
  end
end

-- UI.AddWindowMouse(frame, module): the mouse on a window's own background, in place of a bare EnableMouse(true).
-- Every window, side panel and the empty strips inside them call it, so they all answer the mouse the same way:
--   * a left-click stops at the window: nothing behind it is clicked, and the window can be dragged;
--   * a right-click on its empty space puts a picked-up item back in its slot, like a right-click on the world;
--   * the middle and side buttons go on through the window, so a key binding on one still fires over it (the game
--     runs a mouse-button binding only when no frame took the click);
--   * while a spell waits for its target (Disenchant on the cursor), the right button goes through too, so the
--     right-click lands on the world and the game cancels the spell, as it does there. The window can't cancel it
--     itself: the game keeps SpellStopTargeting for its own code, and an addon that calls it only gets "Interface
--     action failed because of an AddOn".
-- On a client without SetPassThroughButtons every button stops at the window, as before. In combat nothing can
-- change (see above): the right button is taken back as combat starts and a spell that waits in a fight stays.
-- A cover that is there to block every click (the wash behind a popup, the bags' cover while a Sort runs), a menu
-- and a control keep the bare EnableMouse(true).
local SIDE_BUTTONS = { "MiddleButton", "Button4", "Button5" }
local SIDE_AND_RIGHT_BUTTONS = { "MiddleButton", "Button4", "Button5", "RightButton" }
local windowFrames = {} -- every frame set up by UI.AddWindowMouse
local rightPasses = false -- a spell waits for its target, so the windows let the right button through

local function PassButtons(frame)
  if frame.SetPassThroughButtons then
    frame:SetPassThroughButtons(unpack(rightPasses and SIDE_AND_RIGHT_BUTTONS or SIDE_BUTTONS))
  end
end

local function SetUpWindow(frame)
  windowFrames[#windowFrames + 1] = frame
  PassButtons(frame)
end

local RefreshRightPass

-- UI.SpellWaits(): true while a spell waits for its target (Disenchant on the cursor). The one read of it: the
-- windows' right button (below) and a right-click that would open a menu of ours (the group list's own) ask here.
---@return boolean
function UI.SpellWaits()
  return SpellIsTargeting ~= nil and SpellIsTargeting() and true or false
end

-- While the right button passes through, the waiting spell is looked for again every WATCH_SECONDS, so the button
-- is taken back that soon after the spell is cast or cancelled, whatever the game tells or doesn't: a right-click
-- that goes through a window with nothing waiting would act on what is behind it. (UI.spellWatch: shown = looking.)
local WATCH_SECONDS = 0.1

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

-- Reads whether a spell waits for its target and, when that changed, tells every window. combatStarts = this is
-- PLAYER_REGEN_DISABLED, the last moment a change is allowed: the right button is taken back whatever waits, so no
-- right-click can reach the world through a window for the length of a fight.
---@param combatStarts boolean|nil
function RefreshRightPass(combatStarts)
  local passes = not combatStarts and UI.SpellWaits()
  if passes == rightPasses then
    return
  end

  if not combatStarts and InCombatLockdown and InCombatLockdown() then
    return
  end

  rightPasses = passes
  for index = 1, #windowFrames do PassButtons(windowFrames[index]) end
  SetWatching(passes)
end

-- (the game tells of a spell that starts or stops waiting with CURRENT_SPELL_CAST_CHANGED; a window also looks for
-- itself as the mouse comes onto its empty space, in case the game told nothing)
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

local function DropCursor(_, mouseButton)
  if mouseButton == "RightButton" then
    Core.Item.ClearCursor()
  end
end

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

-- UI.AfterMouseUp(run): runs `run` now, or, while a mouse button is held, a frame after it is let go (one frame
-- more than the release: nothing documents that the release's click comes before the timers of its frame). For a
-- redraw a text box's focus lost sets off: the box loses its focus on a click's press, and a redraw then can move the
-- button under the mouse before the release, so the click never lands (a new mail line moved the button
-- under it down by one line). `run` goes through the core's error capture.
local waitingForMouseUp = 0 -- how many of these still have to run

---@param run fun()
---@param module RoboTools.Module|nil whose code it is, for error messages
---@param context string what it does, for error messages
function UI.AfterMouseUp(run, module, context)
  local guarded = Core.Guard(module, context, run)
  local function WhenUp()
    if IsMouseButtonDown and IsMouseButtonDown() then
      C_Timer.After(0, WhenUp)
    else
      C_Timer.After(0, function()
        waitingForMouseUp = waitingForMouseUp - 1
        guarded()
      end)
    end
  end

  if IsMouseButtonDown and IsMouseButtonDown() and C_Timer then
    waitingForMouseUp = waitingForMouseUp + 1
    C_Timer.After(0, WhenUp)
  else
    guarded()
  end
end

-- Whether the player is in the middle of something a change from elsewhere mustn't land under: in a fight, typing
-- (anywhere, the chat too), holding a mouse button (every drag of ours) or an item, a click of theirs not worked
-- through yet (UI.AfterMouseUp), one of our lists or popups open (its choices and its words are about what was there
-- when it opened), or picking a color. Settings from another account wait for it (Core.AccountSync.UseBusyCheck).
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
