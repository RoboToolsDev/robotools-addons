--[[
  The one way to tell whoever asked that something changed, and the game events' handlers. Whoever signed up first is
  told first, each through the error capture (Core.RunSafely), so after one error the others still run. test_layout
  fails on a listener list written out by hand anywhere else.
]]

local _, ns = ...
local Core = ns.Core

local Listeners = {}
Core.Listeners = Listeners

-- The frame always has these, for Core.lua's start-up
local LIFECYCLE_EVENTS = { ADDON_LOADED = true, PLAYER_LOGIN = true }
-- [event] = { order = { entry, ... }, byOwner = { [owner] = entry } }, entry = { owner, callback, context }
local handlers = {}

--- Listener lists

--[[
  Make a listener list. context = what telling does, in plain words for the error line ("redrawing after your groups
  changed"). Add(callback) signs callback up, Tell(...) calls every one with what it's given. One added while the list
  is telling is told in that same round, last
]]
---@param owner table|string|nil
---@param context string
---@return { Add: fun(callback: function), Tell: fun(...: any) } list
function Listeners.NewList(owner, context)
  local list, listeners = {}, {}

  ---@param callback function
  function list.Add(callback) listeners[#listeners + 1] = callback end

  function list.Tell(...)
    -- Looked up each time: Errors.lua, which makes Core.RunSafely, loads after this file
    for _, callback in ipairs(listeners) do
      Core.RunSafely(owner, context, callback, ...)
    end
  end

  return list
end

--- Game events

--[[
  Register an owner's handler for an event, one each. context = what it does, in plain words for the error line
  ("opening the mailbox"). Registering again replaces it and keeps its place, but after unregistering it goes last
]]
---@param owner table the module (or any table) the handler belongs to: one handler per owner per event
---@param event string
---@param callback fun(event: string, ...: any)
---@param context string|nil
function Core.RegisterEvent(owner, event, callback, context)
  local registry = handlers[event]
  if not registry then
    registry = { order = {}, byOwner = {} }
    handlers[event] = registry
  end

  context = context or ("reacting to " .. event)
  local entry = registry.byOwner[owner]
  if entry then
    entry.callback, entry.context = callback, context
    return
  end

  if #registry.order == 0 and not LIFECYCLE_EVENTS[event] then
    Core.frame:RegisterEvent(event)
  end

  entry = { owner = owner, callback = callback, context = context }
  registry.order[#registry.order + 1] = entry
  registry.byOwner[owner] = entry
end

---@param owner table
---@param event string
function Core.UnregisterEvent(owner, event)
  local registry = handlers[event]
  local entry = registry and registry.byOwner[owner]
  if not entry then
    return
  end

  registry.byOwner[owner] = nil
  local order = registry.order
  for index = #order, 1, -1 do
    if order[index] == entry then
      table.remove(order, index)
      break
    end
  end

  if #order == 0 and not LIFECYCLE_EVENTS[event] then
    Core.frame:UnregisterEvent(event)
  end
end

---@param owner table
---@param event string
---@return boolean
function Core.IsRegistered(owner, event)
  return handlers[event] ~= nil and handlers[event].byOwner[owner] ~= nil
end

--- Run an event's handlers in the order they registered. Core.lua's frame script calls this after its own start-up
---@param event string
---@param ... any the event's own arguments
function Listeners.TellEvent(event, ...)
  local registry = handlers[event]
  local order = registry and registry.order
  local count = order and #order or 0
  if count == 0 then
    return
  end

  local byOwner = registry.byOwner
  -- Most events have one handler: no copy needed
  if count == 1 then
    local entry = order[1]
    Core.RunSafely(entry.owner, entry.context, entry.callback, event, ...)
    return
  end

  -- The round is fixed when it starts: one taken off before its turn doesn't run, one registered meanwhile waits
  local currentRound = {}
  for index = 1, count do currentRound[index] = order[index] end
  for index = 1, count do
    local entry = currentRound[index]
    if byOwner[entry.owner] == entry then
      Core.RunSafely(entry.owner, entry.context, entry.callback, event, ...)
    end
  end
end
