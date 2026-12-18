-- RoboToolsCore, back end: the one way to tell whoever asked that something changed, and the game events'
-- handlers. Both promise the same two things: whoever signed up first is told first, and each is told through the
-- error capture (Core.SafeCall, Errors.lua), so one error is saved and said and the ones after it still run.
--
-- Listener lists. A service makes a list with its name and what telling means in plain words ("redrawing after
-- your groups changed"); whoever wants to hear adds a function; the service tells them all. Whatever the service
-- hands Tell goes to every listener as it is: a listener that wants to know what changed reads it there. A
-- service keeps its own On... function and its own name for telling (FileSystem.OnChanged, Theme.Refresh): this
-- file is what they share underneath. test_layout fails on a list written out by hand anywhere else.
--
-- Game events. One frame for the whole core (Core.frame, made in Core.lua, whose script calls TellEvent). An
-- owner (a module, a widget) registers one handler per event; the game event is registered on the frame only
-- while someone listens (ADDON_LOADED and PLAYER_LOGIN always reach it: the core's own start-up needs them).

local _, ns = ...
local Core = ns.Core

local Listeners = {}
Core.Listeners = Listeners

-- ============================================================================
-- Listener lists
-- ============================================================================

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

-- ============================================================================
-- Game events
-- ============================================================================

local LIFECYCLE = { ADDON_LOADED = true, PLAYER_LOGIN = true } -- (the frame always has these: Core.lua's start-up)
-- handlers[event] = { order = { entry, ... } in the order registered, byOwner = { [owner] = entry } };
-- entry = { owner = owner, fn = fn(event, ...), context = "opening the mailbox" }
local handlers = {}

-- context = what the handler does, in plain words, for error messages ("opening the mailbox");
-- defaults to "reacting to EVENT_NAME". An owner that registers the event again keeps its place (its fn and
-- context replaced); one that unregistered and registers again goes last.
---@param owner table the module (or any table) the handler belongs to: one handler per owner per event
---@param event string
---@param fn fun(event: string, ...: any)
---@param context string|nil
function Core.RegisterEvent(owner, event, fn, context)
  local registry = handlers[event]
  if not registry then
    registry = { order = {}, byOwner = {} }
    handlers[event] = registry
  end
  context = context or ("reacting to " .. event)
  local entry = registry.byOwner[owner]
  if entry then
    entry.fn, entry.context = fn, context
    return
  end
  if #registry.order == 0 and not LIFECYCLE[event] then Core.frame:RegisterEvent(event) end
  entry = { owner = owner, fn = fn, context = context }
  registry.order[#registry.order + 1] = entry
  registry.byOwner[owner] = entry
end

---@param owner table
---@param event string
function Core.UnregisterEvent(owner, event)
  local registry = handlers[event]
  local entry = registry and registry.byOwner[owner]
  if not entry then return end
  registry.byOwner[owner] = nil
  local order = registry.order
  for index = #order, 1, -1 do
    if order[index] == entry then
      table.remove(order, index)
      break
    end
  end
  if #order == 0 and not LIFECYCLE[event] then Core.frame:UnregisterEvent(event) end
end

---@param owner table
---@param event string
---@return boolean
function Core.IsRegistered(owner, event)
  return handlers[event] ~= nil and handlers[event].byOwner[owner] ~= nil
end

-- Runs the event's handlers in the order they registered, each guarded (Core.lua's frame script, after its own
-- start-up work). The round is the handlers registered when it starts: one taken off before its turn doesn't
-- run, one registered during the round waits for the next event.
---@param event string
---@param ... any the event's own arguments
function Listeners.TellEvent(event, ...)
  local registry = handlers[event]
  local order = registry and registry.order
  local count = order and #order or 0
  if count == 0 then return end
  local byOwner = registry.byOwner
  if count == 1 then -- (most events: no copy needed)
    local entry = order[1]
    Core.SafeCall(entry.owner, entry.context, entry.fn, event, ...)
    return
  end
  local round = {}
  for index = 1, count do round[index] = order[index] end
  for index = 1, count do
    local entry = round[index]
    if byOwner[entry.owner] == entry then Core.SafeCall(entry.owner, entry.context, entry.fn, event, ...) end
  end
end
