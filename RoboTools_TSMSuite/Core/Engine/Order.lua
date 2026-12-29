-- RoboToolsCore, back end: the order of TSM's groups. TSM sorts its own group list A to Z and we can't
-- reorder it, so a group's name carries its place: `010 - Equipment`, three digits, gaps of 10,
-- per level, so one move or insert rewrites one name. Everything in the Suite shows and matches the plain name
-- (`Equipment`); only TSM's own windows and the saved path keep the number. This file is the one place that knows
-- the shape, so nothing else parses a name.

local _, ns = ...
local Core = ns.Core

local Order = {}
Core.Order = Order

local PREFIX = "^(%d%d%d) %- (.+)$" -- a number, then " - ", then at least one character of the name
Order.GAP, Order.FIRST, Order.MAX = 10, 10, 999 -- a step between neighbours, the first number, the last one

-- The number in front of one level's name, or nil when it has none ("010 - Equipment" = 10, "Equipment" = nil)
---@param level string one level of a group path
---@return integer|nil
function Order.NumberOf(level)
  local number = type(level) == "string" and level:match(PREFIX)
  return number and tonumber(number) or nil
end

-- One level's name without its number ("010 - Equipment" = "Equipment"). A name with no number comes back as it is,
-- and so does one that is only the prefix ("010 - " is a name of its own, not an empty one).
---@param level string
---@return string
function Order.PlainName(level)
  if type(level) ~= "string" then
    return ""
  end
  local _, plain = level:match(PREFIX)
  return plain or level
end

-- The level's name with `number` in front of its plain name (an old number is replaced, never stacked)
---@param level string
---@param number integer 0 to MAX
---@return string
function Order.WithNumber(level, number)
  return ("%03d - %s"):format(math.max(0, math.min(Order.MAX, math.floor(number))), Order.PlainName(level))
end

-- A whole path without the numbers ("010 - Sell`020 - Mats" = "Sell`Mats")
---@param path string
---@return string
function Order.PlainPath(path)
  if type(path) ~= "string" then
    return ""
  end

  local separator = Core.TSM.GROUP_SEPARATOR -- (asked when called: Core/Engine/TSM/Groups.lua loads after this file)
  local levels = {}
  for level in (path .. separator):gmatch("(.-)" .. separator) do
    levels[#levels + 1] = Order.PlainName(level)
  end

  return table.concat(levels, separator)
end

-- Whether level `a` sorts before level `b`: numbered names first, by number; then the ones with no number, A to Z by
-- plain name (TSM puts digits first too, so this is the order its own list shows). Equal ones fall back to the full
-- name, so the sort is always the same.
---@param a string
---@param b string
---@return boolean
function Order.Compare(a, b)
  local numberA, numberB = Order.NumberOf(a), Order.NumberOf(b)
  if numberA and not numberB then
    return true
  end

  if numberB and not numberA then
    return false
  end

  if numberA and numberB and numberA ~= numberB then
    return numberA < numberB
  end

  local plainA, plainB = Order.PlainName(a):lower(), Order.PlainName(b):lower()
  if plainA ~= plainB then
    return plainA < plainB
  end

  return a < b
end
