-- RoboToolsCore, back end: works a TSM custom string out in Lua, by TSM's own rules, so the Suite gets the value TSM
-- would. Pure Lua: the prices come in through a function the caller hands over (Core/Engine/TSM.lua's reads
-- in the game, fixtures in the tests); nothing here calls TSM or the game.
-- TSM's rules, read from its custom-string code (4.15) and held by the tests against that code itself:
--   * a source that is missing is nothing, and so is any sum with nothing in it;
--   * a named custom source is rounded to whole copper, and 0 or below reads as nothing; a TSM price source is used
--     as it comes (a 0 is a 0); below 0 is nothing;
--   * iflt / iflte / ifgt / ifgte / ifeq (and check(a, x, y) = ifgt(a, 0, x, y)): nothing when either side of the test
--     is nothing, or when the branch taken is nothing or missing (no else);
--   * first takes the first argument that is something; min, max and avg skip what is nothing;
--   * round / rounddown / roundup to a step (1 when left out), the last two with TSM's small nudge;
--   * TSM's optimizer folds constants first: anything times a constant 0 is 0 (even nothing), 0 divided by anything
--     is 0, anything to the power 0 is 1, and the same expression minus or divided by itself is 0 or 1;
--   * the end result is rounded with floor(x + 0.5) and is nothing when below 0, endless or not a number.
-- Not copied: TSM's reordering of constants inside longer sums (a half-copper tie can round the other way), and item
-- arguments (dbmarket(i:123), convert): no formula of ours uses them, so they read as nothing.

local _, ns = ...
local Core = ns.Core
local Lang, Levers = Core.Logic.Lang, Core.Levers
local COPPER_PER_SILVER, COPPER_PER_GOLD = Lang.parts.COPPER_PER_SILVER, Lang.parts.COPPER_PER_GOLD
local Eval = {}
Core.Logic.Eval = Eval

local MAX_DEPTH = 100 -- TSM's own guard against a source that reads itself
local ROUND_NUDGE = 0.001

local COMPARE = {
  iflt = function(a, b) return a < b end,
  iflte = function(a, b) return a <= b end,
  ifgt = function(a, b) return a > b end,
  ifgte = function(a, b) return a >= b end,
  ifeq = function(a, b) return a == b end,
}

--- The value of a part made only of numbers (no source in it), or nil
local function Constant(node)
  local kind = node.kind
  if kind == "num" or kind == "money" then
    return node.value
  end

  if kind == "neg" then
    local value = Constant(node.arg)
    return value and -value
  end

  if kind == "op" then
    local left, right = Constant(node.left), Constant(node.right)
    if not (left and right) then
      return nil
    end

    local operator = node.operator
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

  return nil
end

local Raw

--- An operator: TSM's constant folds first, then plain math (nothing in, nothing out)
local function Operation(node, price)
  local operator, leftConstant, rightConstant = node.operator, Constant(node.left), Constant(node.right)
  if leftConstant and rightConstant then
    return Constant(node)
  end

  -- (TSM reads a % b as a / 100 * b before it folds)
  if (operator == "*" or operator == "%") and (leftConstant == 0 or rightConstant == 0) then
    return 0
  end

  if operator == "/" and leftConstant == 0 then
    return 0
  end

  if operator == "^" and rightConstant == 0 then
    return 1
  end

  if not leftConstant and not rightConstant and Lang.Same(node.left, node.right) then
    if operator == "-" then
      return 0
    end

    if operator == "/" then
      return 1
    end
  end

  local left = Raw(node.left, price)
  if left == nil then
    return nil
  end

  local right = Raw(node.right, price)
  if right == nil then
    return nil
  end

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

local function Round(name, args, price)
  local value = Raw(args[1], price)
  local step = args[2] and Raw(args[2], price) or 1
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

local function Call(node, price)
  local name, args = node.value, node.args
  if name == "check" then
    name, args = "ifgt", { args[1], { kind = "num", value = 0 }, args[2], args[3] }
  end

  local test = COMPARE[name]
  if test then
    local left = Raw(args[1], price)
    if left == nil then
      return nil
    end

    local right = Raw(args[2], price)
    if right == nil then
      return nil
    end

    local branch = test(left, right) and args[3] or args[4]
    return branch and Raw(branch, price)
  end

  if name == "first" then
    for _, argument in ipairs(args) do
      local value = Raw(argument, price)
      if value ~= nil then
        return value
      end
    end

    return nil
  end

  if name == "min" or name == "max" then
    local best
    for _, argument in ipairs(args) do
      local value = Raw(argument, price)
      if value ~= nil and (best == nil or (name == "min" and value < best) or (name == "max" and value > best)) then
        best = value
      end
    end

    return best
  end

  if name == "avg" then
    local total, count = 0, 0
    for _, argument in ipairs(args) do
      local value = Raw(argument, price)
      if value ~= nil then
        total, count = total + value, count + 1
      end
    end

    return count > 0 and total / count or nil
  end

  if name == "round" or name == "rounddown" or name == "roundup" then
    return Round(name, args, price)
  end

  return nil -- a source with an item argument, or convert(): not read here
end

---@param node table a tree
---@param price fun(name: string): number|nil
---@return number|nil
function Raw(node, price)
  local kind = node.kind
  if kind == "num" or kind == "money" then
    return node.value
  end

  if kind == "var" then
    return price(node.value)
  end

  if kind == "neg" then
    local value = Raw(node.arg, price)
    return value and -value
  end

  if kind == "op" then
    return Operation(node, price)
  end

  return Call(node, price)
end

---A tree's value before TSM's last rounding (nil = nothing)
---@param tree table a tree (Lang.Parse)
---@param price fun(name: string): number|nil a source's value, nil when it has none
---@return number|nil
function Eval.Raw(tree, price)
  return Raw(tree, price)
end

---What TSM makes of a string's raw value: whole copper, nothing below 0, endless or not a number
---@param raw number|nil
---@return number|nil
function Eval.Result(raw)
  if raw == nil or raw ~= raw or raw == math.huge or raw == -math.huge then
    return nil
  end
  raw = math.floor(raw + 0.5)
  return raw >= 0 and raw or nil
end

---The value TSM gives a string (a 0 included)
---@param tree table a tree (Lang.Parse)
---@param price fun(name: string): number|nil
---@return number|nil
function Eval.Value(tree, price)
  return Eval.Result(Raw(tree, price))
end

---A number as TSM text: whole copper as money when `asMoney` ("5g", "1g50s", "20c"), else plain digits
---@param value number
---@param asMoney boolean|nil
---@return string
function Eval.NumberText(value, asMoney)
  if asMoney and value >= 1 and value == math.floor(value) then
    local gold = math.floor(value / COPPER_PER_GOLD)
    local silver = math.floor((value % COPPER_PER_GOLD) / COPPER_PER_SILVER)
    local copper = value % COPPER_PER_SILVER
    return (gold > 0 and gold .. "g" or "")
      .. (silver > 0 and silver .. "s" or "")
      .. (copper > 0 and copper .. "c" or "")
  end

  if value == math.floor(value) and math.abs(value) < 2 ^ 53 then
    return ("%d"):format(value)
  end

  -- the shortest text that reads back as the very same number, never in exponent form
  for digits = 1, 17 do
    local text = ("%." .. digits .. "g"):format(value)
    if not text:find("e") and tonumber(text) == value then
      return text
    end
  end

  return (("%.17f"):format(value):gsub("0+$", ""))
end

---The value of a part made only of numbers (no source in it), or nil: what TSM's optimizer folds before it runs
---@param node table a tree
---@return number|nil
function Eval.Constant(node)
  return Constant(node)
end

---A copy of a tree with every lever ("rtvar<name>") typed in as its number
---@param tree table a tree (Lang.Parse)
---@param levers table<string, number> lever name -> value (Levers.Values)
---@return table
function Eval.Bind(tree, levers)
  local kind = tree.kind
  if kind == "var" then
    local lever = Levers.FromPlaceholder(tree.value)
    if not lever then
      return tree
    end

    local value = levers[lever]
    local asMoney = Levers.Info(lever).kind == "money"
    return { kind = asMoney and "money" or "num", value = value, raw = Eval.NumberText(value, asMoney) }
  end

  if kind == "neg" then
    return { kind = "neg", arg = Eval.Bind(tree.arg, levers) }
  end

  if kind == "op" then
    return {
      kind = "op",
      operator = tree.operator,
      left = Eval.Bind(tree.left, levers),
      right = Eval.Bind(tree.right, levers),
    }
  end

  if kind == "call" then
    local args = {}
    for index, argument in ipairs(tree.args) do
      args[index] = Eval.Bind(argument, levers)
    end

    return { kind = "call", value = tree.value, raw = tree.raw, args = args }
  end

  return tree
end

---Reads sources the way TSM does for one item: a name in `sources` is a custom source (worked out, rounded, 0 =
---nothing), any other name is asked of `builtIn` (a TSM price source: as it comes, below 0 = nothing). Levers are
---typed in from `levers`, always handed over (the values TSM's strings were written with, so the Suite and TSM
---agree). Each name is worked out once per reader. `trees` = a table the caller keeps for one set of sources and
---levers (name -> its tree with the levers typed in, filled as names are first read), so a reader per item doesn't
---parse every formula again; left out, the reader keeps its own.
---@param sources table<string, string> custom source name -> TSM string
---@param builtIn fun(name: string): number|nil
---@param levers table<string, number> lever name -> value
---@param trees table<string, table>|nil
---@return fun(name: string): number|nil read
function Eval.Reader(sources, builtIn, levers, trees)
  assert(type(levers) == "table", "Eval.Reader needs the levers")
  local values, depth = {}, 0
  trees = trees or {}
  local read
  read = function(name)
    local known = values[name]
    if known ~= nil then
      return known or nil
    end

    local value
    local text = sources[name]
    if text then
      if depth >= MAX_DEPTH then
        return nil
      end

      local tree = trees[name]
      if not tree then
        tree = assert(Lang.Parse(text))
        tree = Eval.Bind(tree, levers)
        trees[name] = tree
      end

      depth = depth + 1
      value = Eval.Value(tree, read)
      depth = depth - 1
      if value == 0 then
        value = nil
      end
    else
      value = builtIn(name)
      if value ~= nil and value < 0 then
        value = nil
      end
    end

    values[name] = value == nil and false or value
    return value
  end

  return read
end
