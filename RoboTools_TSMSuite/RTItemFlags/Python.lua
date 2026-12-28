--[[
  The Flag Editor's language layer, second part: TSM's tree to lines of Python, and a source as a notebook cell.
  Core's Logic/Lang.lua has the tree and TSM's own strings, Compile.lua reads Python back.
  No game calls in here, so it's tested offline.

  ifgte(a, b, x, y) reads "x if a >= b else y", check(a, x, y) reads "x if a > 0 else y", and 90%x reads 0.9 * x.
  TSM's money stays as TSM writes it (1c).
]]

local _, ns = ...
local Lang = ns.Core.Logic.Lang
local IsItemParam, NEGATION_PRECEDENCE = Lang.parts.IsItemParam, Lang.parts.negationPrecedence

-- width: the longest line the view writes before it breaks one into several
local Python = { width = 72 }
Lang.Python = Python

--[[
  List an if-function's comparisons, { { left, operator, right, value }, ... }, and its else node or nil.
  A chain can be folded into one call: ifgte(a, b1, x1, b2, x2, z) is a >= b1 -> x1, a >= b2 -> x2, else z.
  TSM does that inside. A source's text never has one, since Lang.Parse takes 4 arguments at most.
]]
function Lang.Chain(node)
  local name, args = node.value, node.args
  if name == "check" then
    local zero = { kind = "num", value = 0, raw = "0" }
    return { { left = args[1], operator = ">", right = zero, value = args[2] } }, args[3]
  end

  local operator = Lang.COMPARE[name]
  local segments = { { left = args[1], operator = operator, right = args[2], value = args[3] } }
  local argIndex = 4
  while args[argIndex + 1] do
    segments[#segments + 1] =
      { left = args[1], operator = operator, right = args[argIndex], value = args[argIndex + 1] }
    argIndex = argIndex + 2
  end

  return segments, args[argIndex]
end

local function IsIf(node)
  return node.kind == "call" and (Lang.COMPARE[node.value] ~= nil or node.value == "check")
end

Lang.IsIf = IsIf

--- Write a number as text with no trailing zeros: 0.9, 12, 0.025
local function NumberText(number)
  return (("%.6f"):format(number):gsub("0+$", ""):gsub("%.$", ""))
end

-- How tightly each operator binds in Python, the higher the tighter. A percent is written as * or / 100 *
local PYTHON_PRECEDENCE = { ["+"] = 1, ["-"] = 1, ["*"] = 2, ["/"] = 2, ["%"] = 2, ["^"] = 3 }
local PERCENT_PRECEDENCE = PYTHON_PRECEDENCE["%"]

-- fn(name) gives the name to show: a cell shows uvars without their prefix. With nil, names show as they are
Python.rename = nil

local function ShownName(name)
  return Python.rename and Python.rename(name) or name
end

--[[
  Write a node as one line of Python.
  context: "if" for a part of a condition, "cond" for a side of its comparison, "op" under an operator, or nil.
  precedence, side: the operator it sits under and on which side, for the fewest parentheses.
]]
function Python.Inline(node, context, precedence, side)
  local kind = node.kind
  if kind == "num" or kind == "money" then
    return node.raw
  end

  if kind == "var" then
    return IsItemParam(node.value) and ('"' .. node.value .. '"') or ShownName(node.value)
  end

  if kind == "neg" then
    return "-" .. Python.Inline(node.arg, "op", NEGATION_PRECEDENCE, "right")
  end

  if kind == "op" then
    local ownPrecedence = PYTHON_PRECEDENCE[node.operator]
    local text
    if node.operator == "%" then
      local rightText = Python.Inline(node.right, "op", PERCENT_PRECEDENCE, "right")
      if node.left.kind == "num" then
        text = NumberText(node.left.value / 100) .. " * " .. rightText
      else
        text = Python.Inline(node.left, "op", PERCENT_PRECEDENCE, "left") .. " / 100 * " .. rightText
      end
    else
      local operator = node.operator == "^" and "**" or node.operator
      text = Python.Inline(node.left, "op", ownPrecedence, "left")
        .. " "
        .. operator
        .. " "
        .. Python.Inline(node.right, "op", ownPrecedence, "right")
    end

    -- TSM works left to right at every level. Python's ** goes right to left, so its left side needs parentheses
    local needsParentheses = precedence
      and (
        ownPrecedence < precedence
        or (ownPrecedence == precedence and (side == "right" or (node.operator == "^" and side == "left")))
      )
    return needsParentheses and ("(" .. text .. ")") or text
  end

  if IsIf(node) then
    local segments, elseNode = Lang.Chain(node)
    local parts = {}
    for _, segment in ipairs(segments) do
      parts[#parts + 1] = ("%s if %s %s %s else"):format(
        Python.Inline(segment.value, "if"),
        Python.Inline(segment.left, "cond"),
        segment.operator,
        Python.Inline(segment.right, "cond")
      )
    end

    local text = table.concat(parts, " ") .. " " .. (elseNode and Python.Inline(elseNode, "if") or "None")
    return (precedence or context == "if" or context == "cond") and ("(" .. text .. ")") or text
  end

  local args = {}
  for argIndex, argument in ipairs(node.args) do
    args[argIndex] = Python.Inline(argument)
  end

  return node.value .. "(" .. table.concat(args, ", ") .. ")"
end

--[[
  Break a node into lines: { text, depth, node, cond, guards }.
  node: the part whose value shows on the line. cond: a comparison, { segment, owner, branch }.
  guards: { { node, branch }, ... }. The line only counts when each of those (an if or a first) takes that branch.

  Also returns chains[ifNode]: every comparison shown under that node, in branch order, flattened chains included.
  Branch n is comparison n, and the else is one past the last.
]]
function Python.Lines(root)
  local lines, chains = {}, {}
  local function Add(text, depth, node, guards, cond)
    lines[#lines + 1] = { text = text, depth = depth, node = node, guards = guards, cond = cond }
    return lines[#lines]
  end

  --- Copy the guards and add one
  local function With(guards, guard)
    local extended = {}
    for guardIndex, existing in ipairs(guards) do
      extended[guardIndex] = existing
    end

    extended[#extended + 1] = guard
    return extended
  end

  local Emit
  --[[
    Add a node's lines. context is "if" for a condition's value: a condition in there needs its own parentheses, or
    Python reads "x if a else None if b else None" differently than TSM means it.
  ]]
  function Emit(node, depth, prefix, suffix, guards, context)
    local inline = prefix .. Python.Inline(node, context) .. suffix
    if #inline + depth * 2 <= Python.width or (node.kind ~= "call" and node.kind ~= "op") then
      Add(inline, depth, node, guards)
      return
    end

    if IsIf(node) then
      Add(prefix .. "(", depth, node, guards)
      local current, branch = node, 0
      local function Fits(part, extra)
        return #Python.Inline(part) + #extra + (depth + 1) * 2 <= Python.width
      end

      local allSegments = {}
      chains[node] = allSegments
      while true do
        local segments, elseNode = Lang.Chain(current)
        for segmentIndex, segment in ipairs(segments) do
          allSegments[#allSegments + 1] = segment
          branch = branch + 1
          Emit(segment.value, depth + 1, "", "", With(guards, { node = node, branch = branch }), "if")
          Add(
            ("if %s %s %s"):format(
              Python.Inline(segment.left, "cond"),
              segment.operator,
              Python.Inline(segment.right, "cond")
            ),
            depth + 1,
            nil,
            guards,
            { segment = segment, owner = node, branch = branch }
          )

          if segmentIndex < #segments then
            Add("else", depth + 1, nil, guards)
          end
        end

        if elseNode and IsIf(elseNode) and not Fits(elseNode, "else ") then
          Add("else", depth + 1, nil, guards)
          -- An "else x if ..." goes on in the same parentheses
          current = elseNode
        else
          branch = branch + 1
          local elseGuards = With(guards, { node = node, branch = branch, isElse = true })
          if not elseNode then
            Add("else None", depth + 1, nil, elseGuards)
          elseif Fits(elseNode, "else ") then
            Add("else " .. Python.Inline(elseNode), depth + 1, elseNode, elseGuards)
          else
            Add("else", depth + 1, nil, guards)
            Emit(elseNode, depth + 1, "", "", elseGuards)
          end

          break
        end
      end

      Add(")" .. suffix, depth, nil, guards)
    elseif node.kind == "call" then
      Add(prefix .. node.value .. "(", depth, node, guards)
      for argIndex, argument in ipairs(node.args) do
        local argumentGuards = node.value == "first" and With(guards, { node = node, branch = argIndex }) or guards
        Emit(argument, depth + 1, "", argIndex < #node.args and "," or "", argumentGuards)
      end

      Add(")" .. suffix, depth, nil, guards)
    else
      -- A long math expression gets one side per line
      Add(prefix .. "(", depth, node, guards)
      local operator = node.operator == "^" and "**" or node.operator
      if node.operator == "%" then
        Emit(node.left, depth + 1, "", "", guards)
        Emit(node.right, depth + 1, "/ 100 * ", "", guards)
      else
        Emit(node.left, depth + 1, "", "", guards)
        Emit(node.right, depth + 1, operator .. " ", "", guards)
      end

      Add(")" .. suffix, depth, nil, guards)
    end
  end

  Emit(root, 0, "", "", {})
  return lines, chains
end

-- One level of a formula's lines in a cell: Python's four spaces
local CELL_INDENT = "    "

--[[
  Write a source as a notebook cell: its uvars as assignments, a blank line, then its formula over as many lines as it
  needs. The uvars come in the order given, each before anything that uses it.
  rename(name) gives how a name reads in the cell: uvars without their prefix, when that's clear.
]]
function Python.CellText(result, uvars, rename)
  Python.rename = rename
  local ok, text = pcall(function()
    local cellLines = {}
    if #uvars > 0 then
      cellLines[#cellLines + 1] = "# user variables"
      for _, uvar in ipairs(uvars) do
        cellLines[#cellLines + 1] = ShownName(uvar.name) .. " = " .. Python.Inline(uvar.tree)
      end

      cellLines[#cellLines + 1] = ""
    end

    for _, line in ipairs((Python.Lines(result))) do
      cellLines[#cellLines + 1] = CELL_INDENT:rep(line.depth) .. line.text
    end

    return table.concat(cellLines, "\n")
  end)
  Python.rename = nil

  if not ok then
    error(text, 0)
  end

  return text
end
