--[[
  Writes the short list as strings for TSM: each lever as its number, and each formula that isn't on the list typed in
  where it's read, the way TSM reads a named source (rounded, 0 or below as nothing), so the value stays the same.
]]

local _, ns = ...
local Core = ns.Core
local Logic = Core.Logic
local Lang, Eval, Formulas = Logic.Lang, Logic.Eval, Logic.Formulas
local Generate = {}
Logic.Generate = Generate

local parsedTrees = {} -- formula name -> its tree, no levers typed in yet

--- Get a formula's tree, parsed once
local function GetTree(name)
  local tree = parsedTrees[name]
  if not tree then
    tree = assert(Lang.Parse(Formulas.SOURCES[name]))
    parsedTrees[name] = tree
  end

  return tree
end

local function CreateCallNode(name, arguments)
  return { kind = "call", value = name, raw = name, args = arguments }
end

--- Wrap a formula for typing it into another one, by its shape (Formulas.SHAPES)
local function WrapFormula(name, tree)
  local shape = Formulas.SHAPES[name]
  if shape == "flag" or shape == "whole" then
    return tree
  end

  if shape == "round" then
    return CreateCallNode("round", { tree })
  end

  return CreateCallNode("check", { CreateCallNode("round", { tree }), CreateCallNode("round", { tree }) })
end

--- Find the number node for math on numbers alone, as TSM folds it: (100-10)/100*dbmarket -> 0.9*dbmarket
local function FindFoldedNode(tree)
  if tree.kind ~= "op" and tree.kind ~= "neg" then
    return nil
  end

  -- Below 0, endless and not a number stay as written
  local constant = Eval.CalculateConstant(tree)
  if constant and constant >= 0 and constant < math.huge then
    return { kind = "num", value = constant, raw = Eval.WriteNumber(constant) }
  end

  return nil
end

--- Type every formula that isn't in `keptNames` into a tree
local function ExpandFormulas(tree, keptNames, levers)
  local foldedNode = FindFoldedNode(tree)
  if foldedNode then
    return foldedNode
  end

  local kind = tree.kind
  if kind == "var" then
    local name = tree.value
    if Formulas.SOURCES[name] and not keptNames[name] then
      local boundTree = Eval.BindLevers(GetTree(name), levers)
      return WrapFormula(name, ExpandFormulas(boundTree, keptNames, levers))
    end

    return tree
  end

  if kind == "neg" then
    return { kind = "neg", arg = ExpandFormulas(tree.arg, keptNames, levers) }
  end

  if kind == "op" then
    return {
      kind = "op",
      operator = tree.operator,
      left = ExpandFormulas(tree.left, keptNames, levers),
      right = ExpandFormulas(tree.right, keptNames, levers),
    }
  end

  if kind == "call" then
    local arguments = {}
    for index, argument in ipairs(tree.args) do
      arguments[index] = ExpandFormulas(argument, keptNames, levers)
    end

    return CreateCallNode(tree.value, arguments)
  end

  return tree
end

local function GetShortListSet()
  local keptNames = {}
  for _, name in ipairs(Formulas.SHORT_LIST) do keptNames[name] = true end
  return keptNames
end

--- Write one formula as a TSM string. It doesn't have to be on the short list
---@param name string a formula's name (Formulas.SOURCES)
---@param levers table<string, number> lever name -> value, always handed over (Levers.GetValues(), or (true) defaults)
---@return string
function Generate.WriteSource(name, levers)
  assert(Formulas.SOURCES[name], "unknown formula: " .. tostring(name))
  assert(type(levers) == "table", "Generate.WriteSource needs the levers")
  local boundTree = Eval.BindLevers(GetTree(name), levers)
  return Lang.WriteTSM(ExpandFormulas(boundTree, GetShortListSet(), levers))
end

--- Write the short list as TSM strings, by name
---@param levers table<string, number> lever name -> value (always handed over, as for Generate.WriteSource)
---@return table<string, string>
function Generate.WriteShortList(levers)
  local strings = {}
  for _, name in ipairs(Formulas.SHORT_LIST) do
    strings[name] = Generate.WriteSource(name, levers)
  end
  return strings
end
