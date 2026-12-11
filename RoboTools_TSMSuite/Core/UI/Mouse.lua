-- RoboToolsCore, front end: what the mouse does on a frame's own space: a window's background (clicks stop at it,
-- a right-click puts a held item back, the other buttons go on to the game's key bindings) and a small frame
-- that only wants its own hover tip (UI widgets, part of UI.lua).

local _, ns = ...
local Core = ns.Core
local UI = Core.UI

-- The game blocks SetPropagateMouseClicks, SetPropagateMouseMotion and SetPassThroughButtons in combat, on any
-- frame ("Interface action failed because of an AddOn"). So a frame made in a fight is set up when the fight ends.
local waitingForCombatEnd = {} -- { frame = , setUp = } for each frame made in combat

-- Runs setUp(frame) now, or when combat ends. True when it ran now.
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
  if frame.SetPropagateMouseClicks then frame:SetPropagateMouseClicks(true) end
  if frame.SetPropagateMouseMotion then frame:SetPropagateMouseMotion(true) end
end

---@param frame Frame
function UI.PassMouseThrough(frame)
  if not SetUpOutOfCombat(frame, SetPassThrough) then frame:EnableMouse(false) end
end

-- UI.AddWindowMouse(frame, module): the mouse on a window's own background, in place of a bare EnableMouse(true).
-- Every window, side panel and the empty strips inside them call it, so they all answer the mouse the same way:
--   * a left-click stops at the window: nothing behind it is clicked, and the window can be dragged;
--   * a right-click on its empty space puts a picked-up item back in its slot, like a right-click on the world.
--     (A spell waiting for its target, like Disenchant, stays: the game keeps SpellStopTargeting for its own code,
--     and an addon that calls it only gets "Interface action failed because of an AddOn".)
--   * the middle and side buttons go on through the window, so a key binding on one still fires over it (the game
--     runs a mouse-button binding only when no frame took the click). On a client without SetPassThroughButtons
--     they stop at the window, as before.
-- A cover that is there to block every click (the wash behind a popup, the bags' cover while a Sort runs), a menu
-- and a control keep the bare EnableMouse(true).
local PASS_THROUGH_BUTTONS = { "MiddleButton", "Button4", "Button5" }

local function PassSideButtons(frame)
  if frame.SetPassThroughButtons then frame:SetPassThroughButtons(unpack(PASS_THROUGH_BUTTONS)) end
end

local function DropCursor(_, mouseButton)
  if mouseButton == "RightButton" then Core.Item.ClearCursor() end
end

---@param frame Frame a window, or a mouse-taking strip of one
---@param module RoboTools.Module|nil whose window it is, for error messages
function UI.AddWindowMouse(frame, module)
  frame:EnableMouse(true)
  frame:HookScript("OnMouseUp", Core.Guard(module, "putting a held item back", DropCursor))
  SetUpOutOfCombat(frame, PassSideButtons)
end
