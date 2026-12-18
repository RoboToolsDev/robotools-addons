-- RoboToolsCore, back end: the one way to tell whoever asked that something changed. A service makes a list
-- with its name and what telling means in plain words ("redrawing after your groups changed"); whoever wants to
-- hear adds a function; the service tells them all. Each listener runs in the order it signed up, each through
-- the error capture (Core.SafeCall, Errors.lua), so one listener's error is saved and said and the ones after
-- it still run. Whatever the service hands Tell goes to every listener as it is: a listener that wants to know
-- what changed reads it there.
--
-- A service keeps its own On... function and its own name for telling (FileSystem.OnChanged, Theme.Refresh):
-- this file is what they share underneath. test_layout fails on a list written out by hand anywhere else.

local _, ns = ...
local Core = ns.Core

local Listeners = {}
Core.Listeners = Listeners

-- A new list. owner = the module or a label the error log names ("TSM groups"; nil = the Suite's own name);
-- context = what telling them does, in plain words, for the error line ("redrawing after your groups changed").
-- list.Add(fn) signs fn up; list.Tell(...) calls every listener with what it is given. A listener added while
-- the list is telling is told in that same round, last (the lists were told this way before this file).
---@param owner table|string|nil
---@param context string
---@return { Add: fun(fn: function), Tell: fun(...: any) } list
function Listeners.New(owner, context)
  local list, listeners = {}, {}

  ---@param fn function
  function list.Add(fn)
    listeners[#listeners + 1] = fn
  end

  -- (Core.SafeCall is looked up each time: Errors.lua, which defines it, loads after this file)
  function list.Tell(...)
    for _, fn in ipairs(listeners) do Core.SafeCall(owner, context, fn, ...) end
  end

  return list
end
