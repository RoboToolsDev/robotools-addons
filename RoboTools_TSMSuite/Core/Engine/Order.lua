--[[
  The order of TSM's groups. TSM sorts its own list A to Z and we can't reorder it, so a group's name carries its place:
  "010 - Equipment", three digits, gaps of 10 on each level, so one move or insert rewrites one name. The Suite shows
  and matches the plain name, but TSM and most group paths we save keep the number (RT Bags' don't). Only this file
  knows the shape, so nothing else parses a name.
]]

local _, ns = ...
local Core = ns.Core

local Order = {}
Core.Order = Order

local PREFIX = "^(%d%d%d) %- (.+)$" -- a number, " - ", then at least one character of the name
Order.GAP, Order.FIRST, Order.MAX = 10, 10, 999 -- the step between neighbours, the first number, the last one

--- Get the number in front of one level's name, or nil when it has none
---@param level string one level of a group path
---@return integer|nil
function Order.GetNumber(level)
  local number = type(level) == "string" and level:match(PREFIX)
  return number and tonumber(number) or nil
end

--- Get one level's name without its number. "010 - " alone is a name of its own, not an empty one
---@param level string
---@return string
function Order.GetPlainName(level)
  if type(level) ~= "string" then
    return ""
  end
  local _, plainLevel = level:match(PREFIX)
  return plainLevel or level
end

--- Build a level from its plain name and its number. The name stays whole, also one that starts like a number
---@param plainName string
---@param number integer 0 to MAX
---@return string
function Order.BuildLevel(plainName, number)
  return ("%03d - %s"):format(math.max(0, math.min(Order.MAX, math.floor(number))), plainName)
end

--- Put a number in front of a level's plain name. An old number is replaced, never stacked
---@param level string
---@param number integer 0 to MAX
---@return string
function Order.AddNumber(level, number)
  return Order.BuildLevel(Order.GetPlainName(level), number)
end

--- Get a whole path without the numbers ("Sell`Mats" for "010 - Sell`020 - Mats")
---@param path string
---@return string
function Order.GetPlainPath(path)
  if type(path) ~= "string" then
    return ""
  end

  local separator = Core.TSM.GROUP_SEPARATOR -- asked here: Core/Engine/TSM/Groups.lua loads after this file
  local levels = {}
  for level in (path .. separator):gmatch("(.-)" .. separator) do
    levels[#levels + 1] = Order.GetPlainName(level)
  end

  return table.concat(levels, separator)
end

--- Check whether level a sorts before level b: numbered ones first, then A to Z, the order TSM's own list shows
---@param a string
---@param b string
---@return boolean
function Order.IsBefore(a, b)
  local numberA, numberB = Order.GetNumber(a), Order.GetNumber(b)
  if numberA and not numberB then
    return true
  end

  if numberB and not numberA then
    return false
  end

  if numberA and numberB and numberA ~= numberB then
    return numberA < numberB
  end

  local plainA, plainB = Order.GetPlainName(a):lower(), Order.GetPlainName(b):lower()
  if plainA ~= plainB then
    return plainA < plainB
  end

  -- The full name last, so the sort is always the same
  return a < b
end
