--[[
  The Flag Editor: writes TSM's tree (Core's Logic/Lang.lua) as Python. No game calls, so it's tested offline. ifgte(a,
  b, x, y) reads "x if a >= b else y", check(a, x, y) reads "x if a > 0 else y".
]]

local _, ns = ...
local Lang = ns.Core.Logic.Lang
local IsItemParam, NEGATION_PRECEDENCE = Lang.parts.IsItemParam, Lang.parts.negationPrecedence

-- the longest line the view writes before it breaks one into several
local Python = { width = 72 }
Lang.Python = Python

--- List an if-function's comparisons, { { left, operator, right, value }, ... }, and its else node
function Lang.GetChain(node)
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

--- Write a number as text with no trailing zeros
local function GetNumberText(number)
  return (("%.6f"):format(number):gsub("0+$", ""):gsub("%.$", ""))
end

-- How tightly each operator binds in Python, the higher the tighter
local PYTHON_PRECEDENCE = { ["+"] = 1, ["-"] = 1, ["*"] = 2, ["/"] = 2, ["%"] = 2, ["^"] = 3 }
local PERCENT_PRECEDENCE = PYTHON_PRECEDENCE["%"]

-- callback(name) gives the name to show, nil shows names as they are
Python.rename = nil

local function GetShownName(name)
  return Python.rename and Python.rename(name) or name
end

--- Write a node as one line of Python, with the fewest parentheses
function Python.WriteInline(node, context, precedence, side)
  local kind = node.kind
  if kind == "num" or kind == "money" then
    return node.raw
  end

  if kind == "var" then
    return IsItemParam(node.value) and ('"' .. node.value .. '"') or GetShownName(node.value)
  end

  if kind == "neg" then
    local text = "-" .. Python.WriteInline(node.arg, "op", NEGATION_PRECEDENCE, "right")
    -- TSM reads -x^2 as (-x)^2, Python as -(x^2)
    return precedence == PYTHON_PRECEDENCE["^"] and side == "left" and ("(" .. text .. ")") or text
  end

  if kind == "op" then
    local ownPrecedence = PYTHON_PRECEDENCE[node.operator]
    local text
    if node.operator == "%" then
      local rightText = Python.WriteInline(node.right, "op", PERCENT_PRECEDENCE, "right")
      if node.left.kind == "num" then
        text = GetNumberText(node.left.value / 100) .. " * " .. rightText
      else
        text = Python.WriteInline(node.left, "op", PERCENT_PRECEDENCE, "left") .. " / 100 * " .. rightText
      end
    else
      local operator = node.operator == "^" and "**" or node.operator
      text = Python.WriteInline(node.left, "op", ownPrecedence, "left")
        .. " "
        .. operator
        .. " "
        .. Python.WriteInline(node.right, "op", ownPrecedence, "right")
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
    local segments, elseNode = Lang.GetChain(node)
    local parts = {}
    for _, segment in ipairs(segments) do
      parts[#parts + 1] = ("%s if %s %s %s else"):format(
        Python.WriteInline(segment.value, "if"),
        Python.WriteInline(segment.left, "cond"),
        segment.operator,
        Python.WriteInline(segment.right, "cond")
      )
    end

    local text = table.concat(parts, " ") .. " " .. (elseNode and Python.WriteInline(elseNode, "if") or "None")
    return (precedence or context == "if" or context == "cond") and ("(" .. text .. ")") or text
  end

  local args = {}
  for argIndex, argument in ipairs(node.args) do
    args[argIndex] = Python.WriteInline(argument)
  end

  return node.value .. "(" .. table.concat(args, ", ") .. ")"
end

--- Break a node into lines: { text, depth, node, cond, guards }
function Python.WriteLines(root)
  local lines, chains = {}, {}
  local function Add(text, depth, node, guards, cond)
    lines[#lines + 1] = { text = text, depth = depth, node = node, guards = guards, cond = cond }
    return lines[#lines]
  end

  local function AddGuard(guards, guard)
    local extended = {}
    for guardIndex, existingGuard in ipairs(guards) do
      extended[guardIndex] = existingGuard
    end
    extended[#extended + 1] = guard
    return extended
  end

  local Emit
  --- Add a node's lines. The rest is where it sits, which Python.WriteInline needs to know when it takes parentheses
  function Emit(node, depth, prefix, suffix, guards, ...)
    local inline = prefix .. Python.WriteInline(node, ...) .. suffix
    if #inline + depth * 2 <= Python.width or (node.kind ~= "call" and node.kind ~= "op") then
      Add(inline, depth, node, guards)
      return
    end

    if IsIf(node) then
      Add(prefix .. "(", depth, node, guards)
      local currentNode, branch = node, 0
      local function DoesFit(part, extraText)
        return #Python.WriteInline(part) + #extraText + (depth + 1) * 2 <= Python.width
      end

      local allSegments = {}
      chains[node] = allSegments
      while true do
        local segments, elseNode = Lang.GetChain(currentNode)
        for segmentIndex, segment in ipairs(segments) do
          allSegments[#allSegments + 1] = segment
          branch = branch + 1
          Emit(segment.value, depth + 1, "", "", AddGuard(guards, { node = node, branch = branch }), "if")
          Add(
            ("if %s %s %s"):format(
              Python.WriteInline(segment.left, "cond"),
              segment.operator,
              Python.WriteInline(segment.right, "cond")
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

        if elseNode and IsIf(elseNode) and not DoesFit(elseNode, "else ") then
          Add("else", depth + 1, nil, guards)
          -- An "else x if ..." goes on in the same parentheses
          currentNode = elseNode
        else
          branch = branch + 1
          local elseGuards = AddGuard(guards, { node = node, branch = branch, isElse = true })
          if not elseNode then
            Add("else None", depth + 1, nil, elseGuards)
          elseif DoesFit(elseNode, "else ") then
            Add("else " .. Python.WriteInline(elseNode), depth + 1, elseNode, elseGuards)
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
        local argumentGuards = node.value == "first" and AddGuard(guards, { node = node, branch = argIndex }) or guards
        Emit(argument, depth + 1, "", argIndex < #node.args and "," or "", argumentGuards)
      end

      Add(")" .. suffix, depth, nil, guards)
    else
      -- A long math expression gets one side per line
      Add(prefix .. "(", depth, node, guards)
      local operator = node.operator == "^" and "**" or node.operator == "%" and "/ 100 *" or node.operator
      local ownPrecedence = PYTHON_PRECEDENCE[node.operator]
      Emit(node.left, depth + 1, "", "", guards, "op", ownPrecedence, "left")
      Emit(node.right, depth + 1, operator .. " ", "", guards, "op", ownPrecedence, "right")

      Add(")" .. suffix, depth, nil, guards)
    end
  end

  Emit(root, 0, "", "", {})
  return lines, chains
end

local CELL_INDENT = "    "

--- Write a source as a notebook cell: its uvars as assignments, then its formula
function Python.WriteCellText(result, uvars, rename)
  Python.rename = rename
  local ok, text = pcall(function()
    local cellLines = {}
    if #uvars > 0 then
      cellLines[#cellLines + 1] = "# user variables"
      for _, uvar in ipairs(uvars) do
        cellLines[#cellLines + 1] = GetShownName(uvar.name) .. " = " .. Python.WriteInline(uvar.tree)
      end

      cellLines[#cellLines + 1] = ""
    end

    for _, line in ipairs((Python.WriteLines(result))) do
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
