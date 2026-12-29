-- RoboToolsCore, back end: writes the TSM strings for the short list (Formulas.SHORT_LIST) from the core's formulas.
-- Every lever is typed in as its number, and every formula that isn't on the short list is typed in where it is
-- read, the way TSM would read it as a named source: rounded to whole copper, 0 or below read as nothing
-- (check(round(x), round(x))), unless its shape says that can't matter (Formulas.SHAPES). So each string gives what
-- the old named sources gave; the tests hold that in TSM's own code.
-- Pure Lua, no game calls; RT Setup's Apply and the levers page's Update TSM write what this returns.

local _, ns = ...
local Core = ns.Core
local Logic = Core.Logic
local Lang, Eval, Formulas = Logic.Lang, Logic.Eval, Logic.Formulas
local Generate = {}
Logic.Generate = Generate

local parsed = {} -- formula name -> its tree, levers not yet typed in

local function Tree(name)
  local tree = parsed[name]
  if not tree then
    tree = assert(Lang.Parse(Formulas.SOURCES[name]))
    parsed[name] = tree
  end

  return tree
end

local function CallNode(name, args)
  return { kind = "call", value = name, raw = name, args = args }
end

--- A formula as it is typed into another, by its shape
local function AsTypedIn(name, tree)
  local shape = Formulas.SHAPES[name]
  if shape == "flag" or shape == "whole" then
    return tree
  end

  if shape == "round" then
    return CallNode("round", { tree })
  end

  return CallNode("check", { CallNode("round", { tree }), CallNode("round", { tree }) })
end

local function Expand(tree, named, levers)
  local kind = tree.kind
  -- math on numbers alone is typed as its result, as TSM folds it ((100-10)/100*dbmarket -> 0.9*dbmarket)
  if kind == "op" or kind == "neg" then
    local constant = Eval.Constant(tree)
    if constant and constant >= 0 and constant == constant and constant ~= math.huge then
      return { kind = "num", value = constant, raw = Eval.NumberText(constant) }
    end
  end

  if kind == "var" then
    local name = tree.value
    if Formulas.SOURCES[name] and not named[name] then
      return AsTypedIn(name, Expand(Eval.Bind(Tree(name), levers), named, levers))
    end

    return tree
  end

  if kind == "neg" then
    return { kind = "neg", arg = Expand(tree.arg, named, levers) }
  end

  if kind == "op" then
    return {
      kind = "op",
      operator = tree.operator,
      left = Expand(tree.left, named, levers),
      right = Expand(tree.right, named, levers),
    }
  end

  if kind == "call" then
    local args = {}
    for index, argument in ipairs(tree.args) do
      args[index] = Expand(argument, named, levers)
    end

    return CallNode(tree.value, args)
  end

  return tree
end

local function NamedSet()
  local named = {}
  for _, name in ipairs(Formulas.SHORT_LIST) do named[name] = true end
  return named
end

---One formula as a TSM string: levers typed in, every formula not on the short list typed in where it is read
---(any formula can be asked for, on the list or not: a formula off the list then reads only short-list names and
---TSM's own sources)
---@param name string a formula's name (Formulas.SOURCES)
---@param levers table<string, number> lever name -> value, always handed over (Levers.Values(), or (true) defaults)
---@return string
function Generate.Source(name, levers)
  assert(Formulas.SOURCES[name], "unknown formula: " .. tostring(name))
  assert(type(levers) == "table", "Generate.Source needs the levers")
  return Lang.ToTSM(Expand(Eval.Bind(Tree(name), levers), NamedSet(), levers))
end

---The short list as TSM strings, by name
---@param levers table<string, number> lever name -> value (always handed over, as for Generate.Source)
---@return table<string, string>
function Generate.ShortList(levers)
  local strings = {}
  for _, name in ipairs(Formulas.SHORT_LIST) do
    strings[name] = Generate.Source(name, levers)
  end
  return strings
end
