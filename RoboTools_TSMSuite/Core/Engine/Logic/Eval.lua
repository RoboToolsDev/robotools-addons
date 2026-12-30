--[[
  Works a TSM custom string out in Lua by TSM's own rules, so the Suite gets the value TSM would. The rules are from TSM
  4.15's code, and the tests hold this against that code. Two things aren't copied: how TSM reorders constants in longer
  sums (half a copper can round the other way), and sources with an item argument or convert(), which read as nothing.
]]

local _, ns = ...
local Core = ns.Core
local Lang, Levers = Core.Logic.Lang, Core.Levers
local COPPER_PER_SILVER, COPPER_PER_GOLD = Lang.parts.copperPerSilver, Lang.parts.copperPerGold
local Eval = {}
Core.Logic.Eval = Eval

local MAX_DEPTH = 100 -- TSM's own guard against a source that reads itself
local ROUND_NUDGE = 0.001 -- how far TSM nudges a rounddown or a roundup

local COMPARE = {
  iflt = function(a, b) return a < b end,
  iflte = function(a, b) return a <= b end,
  ifgt = function(a, b) return a > b end,
  ifgte = function(a, b) return a >= b end,
  ifeq = function(a, b) return a == b end,
}

--- The math

--- Do an operator's math. Any other operator than these five is ^
local function ApplyOperator(operator, left, right)
  if operator == "+" then
    return left + right
  end

  if operator == "-" then
    return left - right
  end

  if operator == "*" then
    return left * right
  end

  if operator == "/" then
    return left / right
  end

  if operator == "%" then
    return left / 100 * right
  end

  return left ^ right
end

--- Work out a part made only of numbers, or nil when there's a source in it
local function CalculateConstant(node)
  local kind = node.kind
  if kind == "num" or kind == "money" then
    return node.value
  end

  if kind == "neg" then
    local value = CalculateConstant(node.arg)
    return value and -value
  end

  if kind == "op" then
    local left, right = CalculateConstant(node.left), CalculateConstant(node.right)
    if not (left and right) then
      return nil
    end
    return ApplyOperator(node.operator, left, right)
  end

  return nil
end

--- Find what TSM folds an operator to before it reads any source, or nil when the sources have to be read
local function FindFoldedValue(node)
  local operator = node.operator
  local leftConstant, rightConstant = CalculateConstant(node.left), CalculateConstant(node.right)
  if leftConstant and rightConstant then
    return ApplyOperator(operator, leftConstant, rightConstant)
  end

  -- TSM reads a % b as a / 100 * b before it folds
  if (operator == "*" or operator == "%") and (leftConstant == 0 or rightConstant == 0) then
    return 0
  end

  if operator == "/" and leftConstant == 0 then
    return 0
  end

  if operator == "^" and rightConstant == 0 then
    return 1
  end

  -- The same thing minus or divided by itself is 0 or 1 to TSM, even when it has no value
  if not leftConstant and not rightConstant and Lang.IsSameTree(node.left, node.right) then
    if operator == "-" then
      return 0
    end

    if operator == "/" then
      return 1
    end
  end

  return nil
end

local CalculateRaw

--- Work out an operator. TSM folds constants first: 0 times nothing is 0. After that, nothing in = nothing out
local function CalculateOperation(node, readPrice)
  local foldedValue = FindFoldedValue(node)
  if foldedValue ~= nil then
    return foldedValue
  end

  local left = CalculateRaw(node.left, readPrice)
  if left == nil then
    return nil
  end

  local right = CalculateRaw(node.right, readPrice)
  if right == nil then
    return nil
  end

  return ApplyOperator(node.operator, left, right)
end

--- Work out round, rounddown or roundup, to a step of 1 when it's left out
local function CalculateRounded(name, arguments, readPrice)
  local value = CalculateRaw(arguments[1], readPrice)
  local step = arguments[2] and CalculateRaw(arguments[2], readPrice) or 1
  if value == nil or step == nil then
    return nil
  end

  if name == "round" then
    return math.floor(value / step + 0.5) * step
  end

  if name == "rounddown" then
    return math.floor(value / step + ROUND_NUDGE / step) * step
  end

  return math.ceil(value / step - ROUND_NUDGE / step) * step
end

--- Work out a comparison: nothing when either side of the test is, or when the branch it takes is missing
local function CalculateComparison(passesTest, arguments, readPrice)
  local left = CalculateRaw(arguments[1], readPrice)
  if left == nil then
    return nil
  end

  local right = CalculateRaw(arguments[2], readPrice)
  if right == nil then
    return nil
  end

  local branch = arguments[4]
  if passesTest(left, right) then
    branch = arguments[3]
  end

  if branch then
    return CalculateRaw(branch, readPrice)
  end
  return nil
end

--- Find the first value that isn't missing
local function FindFirstValue(arguments, readPrice)
  for _, argument in ipairs(arguments) do
    local value = CalculateRaw(argument, readPrice)
    if value ~= nil then
      return value
    end
  end

  return nil
end

--- Find the value that beats the others, skipping the missing ones. isBetter = COMPARE.iflt for min, ifgt for max
local function FindBestValue(isBetter, arguments, readPrice)
  local bestValue
  for _, argument in ipairs(arguments) do
    local value = CalculateRaw(argument, readPrice)
    if value ~= nil and (bestValue == nil or isBetter(value, bestValue)) then
      bestValue = value
    end
  end

  return bestValue
end

--- Average the values that aren't missing
local function CalculateAverage(arguments, readPrice)
  local total, count = 0, 0
  for _, argument in ipairs(arguments) do
    local value = CalculateRaw(argument, readPrice)
    if value ~= nil then
      total, count = total + value, count + 1
    end
  end

  if count == 0 then
    return nil
  end
  return total / count
end

--- Work out a function, or nothing for one that isn't read here: a source with an item argument, or convert()
local function CalculateCall(node, readPrice)
  local name, arguments = node.value, node.args
  -- check(a, x, y) is ifgt(a, 0, x, y)
  if name == "check" then
    name, arguments = "ifgt", { arguments[1], { kind = "num", value = 0 }, arguments[2], arguments[3] }
  end

  local passesTest = COMPARE[name]
  if passesTest then
    return CalculateComparison(passesTest, arguments, readPrice)
  end

  if name == "first" then
    return FindFirstValue(arguments, readPrice)
  end

  if name == "min" then
    return FindBestValue(COMPARE.iflt, arguments, readPrice)
  end

  if name == "max" then
    return FindBestValue(COMPARE.ifgt, arguments, readPrice)
  end

  if name == "avg" then
    return CalculateAverage(arguments, readPrice)
  end

  if name == "round" or name == "rounddown" or name == "roundup" then
    return CalculateRounded(name, arguments, readPrice)
  end

  return nil
end

--- Work out any part of a tree, before TSM's last rounding. nil = nothing
---@param node table a tree
---@param readPrice fun(name: string): number|nil
---@return number|nil
function CalculateRaw(node, readPrice)
  local kind = node.kind
  if kind == "num" or kind == "money" then
    return node.value
  end

  if kind == "var" then
    return readPrice(node.value)
  end

  if kind == "neg" then
    local value = CalculateRaw(node.arg, readPrice)
    return value and -value
  end

  if kind == "op" then
    return CalculateOperation(node, readPrice)
  end

  return CalculateCall(node, readPrice)
end

--- Work out a tree without TSM's last rounding. nil = nothing
---@param tree table a tree (Lang.Parse)
---@param readPrice fun(name: string): number|nil a source's value, nil when it has none
---@return number|nil
function Eval.CalculateRaw(tree, readPrice)
  return CalculateRaw(tree, readPrice)
end

--- Round a value the way TSM ends a string: whole copper, and nothing when it's below 0, endless or not a number
---@param value number|nil
---@return number|nil
function Eval.RoundResult(value)
  if value == nil or value ~= value or value == math.huge or value == -math.huge then
    return nil
  end

  value = math.floor(value + 0.5)
  if value < 0 then
    return nil
  end
  return value
end

--- Work out what TSM gives for a string, 0 included
---@param tree table a tree (Lang.Parse)
---@param readPrice fun(name: string): number|nil
---@return number|nil
function Eval.CalculateValue(tree, readPrice)
  return Eval.RoundResult(CalculateRaw(tree, readPrice))
end

--- Writing numbers

--- Write one coin of an amount ("5g"), or nothing when there's none of it
local function WriteCoin(amount, unit)
  if amount > 0 then
    return amount .. unit
  end
  return ""
end

--- Write whole copper as money: "5g", "1g50s", "20c"
local function WriteMoney(value)
  local gold = math.floor(value / COPPER_PER_GOLD)
  local silver = math.floor((value % COPPER_PER_GOLD) / COPPER_PER_SILVER)
  local copper = value % COPPER_PER_SILVER
  return WriteCoin(gold, "g") .. WriteCoin(silver, "s") .. WriteCoin(copper, "c")
end

--- Write a number as TSM text. asMoney = whole copper as money
---@param value number
---@param asMoney boolean|nil
---@return string
function Eval.WriteNumber(value, asMoney)
  if asMoney and value >= 1 and value == math.floor(value) then
    return WriteMoney(value)
  end

  if value == math.floor(value) and math.abs(value) < 2 ^ 53 then
    return ("%d"):format(value)
  end

  -- The shortest text that reads back as the very same number, never in exponent form
  for digits = 1, 17 do
    local text = ("%." .. digits .. "g"):format(value)
    if not text:find("e") and tonumber(text) == value then
      return text
    end
  end

  return (("%.17f"):format(value):gsub("0+$", ""))
end

--- Work out a part made only of numbers, which TSM folds before it runs, or nil when there's a source in it
---@param node table a tree
---@return number|nil
function Eval.CalculateConstant(node)
  return CalculateConstant(node)
end

--- Levers and sources

--- Create the number node a lever is typed in as
local function CreateLeverNode(leverName, value)
  local asMoney = Levers.FindLever(leverName).kind == "money"
  local kind = "num"
  if asMoney then
    kind = "money"
  end

  return { kind = kind, value = value, raw = Eval.WriteNumber(value, asMoney) }
end

--- Copy a tree with every lever ("rtvar<name>") typed in as its number
---@param tree table a tree (Lang.Parse)
---@param levers table<string, number> lever name -> value (Levers.GetValues)
---@return table
function Eval.BindLevers(tree, levers)
  local kind = tree.kind
  if kind == "var" then
    local leverName = Levers.FindPlaceholderLeverName(tree.value)
    if not leverName then
      return tree
    end
    return CreateLeverNode(leverName, levers[leverName])
  end

  if kind == "neg" then
    return { kind = "neg", arg = Eval.BindLevers(tree.arg, levers) }
  end

  if kind == "op" then
    return {
      kind = "op",
      operator = tree.operator,
      left = Eval.BindLevers(tree.left, levers),
      right = Eval.BindLevers(tree.right, levers),
    }
  end

  if kind == "call" then
    local arguments = {}
    for index, argument in ipairs(tree.args) do
      arguments[index] = Eval.BindLevers(argument, levers)
    end

    return { kind = "call", value = tree.value, raw = tree.raw, args = arguments }
  end

  return tree
end

--- Get a custom source's tree with the levers typed in, parsed once into sourceTrees
local function GetSourceTree(name, text, levers, sourceTrees)
  local tree = sourceTrees[name]
  if not tree then
    tree = assert(Lang.Parse(text))
    tree = Eval.BindLevers(tree, levers)
    sourceTrees[name] = tree
  end

  return tree
end

--[[
  Create a read function for one item's sources, as TSM reads them. A name in `sources` is a custom source: worked out,
  rounded, 0 = nothing. Any other name goes to `readBuiltIn`, TSM's own prices: as it comes, only below 0 = nothing
  levers: the values TSM's strings were written with, so the Suite and TSM agree
  sourceTrees: a table the caller keeps for the same sources and levers, so a new item doesn't parse every formula again
]]
---@param sources table<string, string> custom source name -> TSM string
---@param readBuiltIn fun(name: string): number|nil
---@param levers table<string, number> lever name -> value
---@param sourceTrees table<string, table>|nil
---@return fun(name: string): number|nil read
function Eval.CreateReader(sources, readBuiltIn, levers, sourceTrees)
  assert(type(levers) == "table", "Eval.CreateReader needs the levers")
  local values, depth = {}, 0
  sourceTrees = sourceTrees or {}

  local read
  read = function(name)
    local knownValue = values[name]
    if knownValue ~= nil then
      return knownValue
    end

    local value
    local text = sources[name]
    if text then
      if depth >= MAX_DEPTH then
        return nil
      end

      local tree = GetSourceTree(name, text, levers, sourceTrees)
      depth = depth + 1
      value = Eval.CalculateValue(tree, read)
      depth = depth - 1
      if value == 0 then
        value = nil
      end
    else
      value = readBuiltIn(name)
      if value ~= nil and value < 0 then
        value = nil
      end
    end

    values[name] = value -- a missing one isn't kept, so it's read again
    return value
  end

  return read
end
