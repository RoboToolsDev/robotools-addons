--[[
  The Flag Editor: writes TSM's tree (Core's Logic/Lang.lua) as Python. No game calls, so it's tested offline. ifgte(a,
  b, x, y) reads "x if a >= b else y", check(a, x, y) reads "x if a > 0 else y".
]]

local _, ns = ...
local Lang = ns.Core.Logic.Lang
local IsItemParameter, NEGATION_PRECEDENCE = Lang.parts.IsItemParameter, Lang.parts.negationPrecedence

-- How tightly each operator binds in Python, the higher the tighter
local PYTHON_PRECEDENCE = { ["+"] = 1, ["-"] = 1, ["*"] = 2, ["/"] = 2, ["%"] = 2, ["^"] = 3 }
local PERCENT_PRECEDENCE = PYTHON_PRECEDENCE["%"]
-- TSM's operators that Python writes another way
local PYTHON_OPERATOR = { ["^"] = "**", ["%"] = "/ 100 *" }
local LINE_INDENT_WIDTH = 2 -- what one level of depth takes off a view line's room
local CELL_INDENT = "    "
local MOST_DECIMALS = 20 -- in a number we write
local ROUNDING_SLACK = 1e-14 -- how far off a number can be, for its size, from a division alone

-- width: how long a line of the view can get before it's broken into several
local Python = { width = 72 }
Lang.Python = Python

--- List an if-function's comparisons, { { left, operator, right, value }, ... }, and its else node
function Lang.GetChain(node)
  local functionName, arguments = node.value, node.args
  if functionName == "check" then
    local checked, valueNode, elseNode = arguments[1], arguments[2], arguments[3]
    local zero = { kind = "num", value = 0, raw = "0" }
    return { { left = checked, operator = ">", right = zero, value = valueNode } }, elseNode
  end

  local operator = Lang.COMPARE[functionName]
  local left, firstRight, firstValue = arguments[1], arguments[2], arguments[3]
  local segments = { { left = left, operator = operator, right = firstRight, value = firstValue } }
  local argIndex = 4
  while arguments[argIndex + 1] do
    segments[#segments + 1] =
      { left = left, operator = operator, right = arguments[argIndex], value = arguments[argIndex + 1] }
    argIndex = argIndex + 2
  end

  return segments, arguments[argIndex]
end

local function IsIf(node)
  return node.kind == "call" and (Lang.COMPARE[node.value] ~= nil or node.value == "check")
end

Lang.IsIf = IsIf

--- Write a number as text, with as many decimals as it takes to read the same number back
local function GetNumberText(number)
  local text
  for decimals = 0, MOST_DECIMALS do
    text = ("%." .. decimals .. "f"):format(number)
    if math.abs(tonumber(text) - number) <= math.abs(number) * ROUNDING_SLACK then
      break
    end
  end

  return text
end

-- callback(name) gives a name's short form, nil shows names as they are
Python.findShortName = nil

--- Get the name a cell shows: the short one when there is one
local function GetShownName(name)
  local shortName = nil
  if Python.findShortName then
    shortName = Python.findShortName(name)
  end

  return shortName or name
end

--- Write a leading minus
local function WriteNegation(node, precedence, side)
  local text = "-" .. Python.WriteInline(node.arg, "op", NEGATION_PRECEDENCE, "right")
  -- TSM reads -x^2 as (-x)^2, Python as -(x^2)
  if precedence == PYTHON_PRECEDENCE["^"] and side == "left" then
    return "(" .. text .. ")"
  end

  return text
end

--- Write TSM's n%x as the multiplication it stands for
local function WritePercent(node)
  local rightText = Python.WriteInline(node.right, "op", PERCENT_PRECEDENCE, "right")
  if node.left.kind == "num" then
    return GetNumberText(node.left.value / 100) .. " * " .. rightText
  end

  return Python.WriteInline(node.left, "op", PERCENT_PRECEDENCE, "left") .. " / 100 * " .. rightText
end

--- Write two sides and their operator, in parentheses when what's around it binds tighter
local function WriteOperation(node, precedence, side)
  local ownPrecedence = PYTHON_PRECEDENCE[node.operator]
  local text
  if node.operator == "%" then
    text = WritePercent(node)
  else
    local operator = PYTHON_OPERATOR[node.operator] or node.operator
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

--- Write one comparison's "if" part
local function WriteComparison(segment)
  return ("if %s %s %s"):format(
    Python.WriteInline(segment.left, "comparison"),
    segment.operator,
    Python.WriteInline(segment.right, "comparison")
  )
end

--- Write an if-function as "x if a >= b else y"
local function WriteCondition(node, context, precedence)
  local segments, elseNode = Lang.GetChain(node)
  local parts = {}
  for _, segment in ipairs(segments) do
    local valueText = Python.WriteInline(segment.value, "if")
    parts[#parts + 1] = valueText .. " " .. WriteComparison(segment) .. " else"
  end

  local text = table.concat(parts, " ") .. " " .. (elseNode and Python.WriteInline(elseNode, "if") or "None")
  return (precedence or context == "if" or context == "comparison") and ("(" .. text .. ")") or text
end

--- Write any other function with its arguments
local function WriteCall(node)
  local argumentTexts = {}
  for argIndex, argument in ipairs(node.args) do
    argumentTexts[argIndex] = Python.WriteInline(argument)
  end

  return node.value .. "(" .. table.concat(argumentTexts, ", ") .. ")"
end

--- Write a node as one line of Python, with the fewest parentheses
function Python.WriteInline(node, context, precedence, side)
  local kind = node.kind
  if kind == "num" or kind == "money" then
    return node.raw
  end

  if kind == "var" then
    return IsItemParameter(node.value) and ('"' .. node.value .. '"') or GetShownName(node.value)
  end

  if kind == "neg" then
    return WriteNegation(node, precedence, side)
  end

  if kind == "op" then
    return WriteOperation(node, precedence, side)
  end

  if IsIf(node) then
    return WriteCondition(node, context, precedence)
  end

  return WriteCall(node)
end

--- Add one line of the view, which is being written into view = { lines, chains }
local function AddLine(view, text, depth, node, guards, comparison)
  view.lines[#view.lines + 1] = { text = text, depth = depth, node = node, guards = guards, comparison = comparison }
end

--- Copy a line's guards, the branches it sits in, with one more
local function CopyGuardsWith(guards, guard)
  local extendedGuards = {}
  for guardIndex, existingGuard in ipairs(guards) do
    extendedGuards[guardIndex] = existingGuard
  end
  extendedGuards[#extendedGuards + 1] = guard
  return extendedGuards
end

local function DoesFitLine(text, depth)
  return #text + depth * LINE_INDENT_WIDTH <= Python.width
end

-- Set further down, since a node's parts are nodes again
local AddNodeLines

--- Add each comparison of one if-function: its value, then its "if" line
local function AddSegmentLines(view, owner, segments, depth, guards)
  local allSegments = view.chains[owner]
  for segmentIndex, segment in ipairs(segments) do
    allSegments[#allSegments + 1] = segment
    local branch = #allSegments
    AddNodeLines(view, segment.value, depth, "", "", CopyGuardsWith(guards, { node = owner, branch = branch }), "if")
    AddLine(view, WriteComparison(segment), depth, nil, guards, { segment = segment, owner = owner, branch = branch })

    if segmentIndex < #segments then
      AddLine(view, "else", depth, nil, guards)
    end
  end
end

--- Add what an if-function gives when none of its comparisons is true
local function AddElseLines(view, elseNode, depth, guards, elseGuards)
  if not elseNode then
    AddLine(view, "else None", depth, nil, elseGuards)
    return
  end

  local inline = "else " .. Python.WriteInline(elseNode)
  if DoesFitLine(inline, depth) then
    AddLine(view, inline, depth, elseNode, elseGuards)
    return
  end

  AddLine(view, "else", depth, nil, guards)
  AddNodeLines(view, elseNode, depth, "", "", elseGuards)
end

--- Add a long condition, one part per line. An "else x if ..." goes on in the same parentheses
local function AddConditionLines(view, node, depth, prefix, suffix, guards)
  AddLine(view, prefix .. "(", depth, node, guards)

  local allSegments = {}
  view.chains[node] = allSegments
  local currentNode = node
  while true do
    local segments, elseNode = Lang.GetChain(currentNode)
    AddSegmentLines(view, node, segments, depth + 1, guards)

    local goesOn = elseNode and IsIf(elseNode) and not DoesFitLine("else " .. Python.WriteInline(elseNode), depth + 1)
    if not goesOn then
      local elseGuards = CopyGuardsWith(guards, { node = node, branch = #allSegments + 1, isElse = true })
      AddElseLines(view, elseNode, depth + 1, guards, elseGuards)
      break
    end

    AddLine(view, "else", depth + 1, nil, guards)
    currentNode = elseNode
  end

  AddLine(view, ")" .. suffix, depth, nil, guards)
end

--- Add a long call, one argument per line. Each of first()'s arguments is a branch
local function AddCallLines(view, node, depth, prefix, suffix, guards)
  AddLine(view, prefix .. node.value .. "(", depth, node, guards)
  for argIndex, argument in ipairs(node.args) do
    local argumentGuards = node.value == "first" and CopyGuardsWith(guards, { node = node, branch = argIndex })
      or guards
    AddNodeLines(view, argument, depth + 1, "", argIndex < #node.args and "," or "", argumentGuards)
  end

  AddLine(view, ")" .. suffix, depth, nil, guards)
end

--- Add a long math expression, one side per line
local function AddOperationLines(view, node, depth, prefix, suffix, guards)
  AddLine(view, prefix .. "(", depth, node, guards)

  local operator = PYTHON_OPERATOR[node.operator] or node.operator
  local ownPrecedence = PYTHON_PRECEDENCE[node.operator]
  AddNodeLines(view, node.left, depth + 1, "", "", guards, "op", ownPrecedence, "left")
  AddNodeLines(view, node.right, depth + 1, operator .. " ", "", guards, "op", ownPrecedence, "right")

  AddLine(view, ")" .. suffix, depth, nil, guards)
end

--[[
  Add a node's lines: one when it fits. The rest is where it sits (context, precedence, side), which
  Python.WriteInline needs to know when it takes parentheses
]]
function AddNodeLines(view, node, depth, prefix, suffix, guards, ...)
  local inline = prefix .. Python.WriteInline(node, ...) .. suffix
  if DoesFitLine(inline, depth) or (node.kind ~= "call" and node.kind ~= "op") then
    AddLine(view, inline, depth, node, guards)
    return
  end

  if IsIf(node) then
    AddConditionLines(view, node, depth, prefix, suffix, guards)
  elseif node.kind == "call" then
    AddCallLines(view, node, depth, prefix, suffix, guards)
  else
    AddOperationLines(view, node, depth, prefix, suffix, guards)
  end
end

--- Break a node into lines, { text, depth, node, comparison, guards }, and give each long condition's comparisons
function Python.WriteLines(root)
  local view = { lines = {}, chains = {} }
  AddNodeLines(view, root, 0, "", "", {})
  return view.lines, view.chains
end

--- Put a cell's text together, with the names as Python.findShortName gives them
local function BuildCellText(result, uvars)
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
end

--- Write a source as a notebook cell: its uvars as assignments, then its formula
function Python.WriteCellText(result, uvars, findShortName)
  -- The short names are dropped again even when writing fails
  Python.findShortName = findShortName
  local ok, text = pcall(BuildCellText, result, uvars)
  Python.findShortName = nil

  if not ok then
    error(text, 0)
  end

  return text
end
