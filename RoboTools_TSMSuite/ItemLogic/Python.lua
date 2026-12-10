-- Flag Editor: the language layer, second half (Lang.lua is the first: tokens, parser, TSM strings): the
-- Python view and reading Python back. Pure Lua (no game calls), so it's tested offline.

local _, ns = ...
local Lang = ns.LogicLang
local ArgumentCountText, IsItemParam, Money = Lang.parts.ArgumentCountText, Lang.parts.IsItemParam, Lang.parts.Money
local NEGATION_PRECEDENCE = Lang.parts.negationPrecedence

-- ============================================================================
-- Python view (tree -> lines). Conditions read as Python: ifgte(a, b, x, y) is "x if a >= b else y",
-- check(a, x, y) is "x if a > 0 else y". TSM's money literals stay (1c); 90%x shows as 0.9 * x.
-- ============================================================================

local Python = { width = 72 } -- (width: the longest line the view writes before it breaks one into several)
Lang.Python = Python

-- The comparison chain of an if-function: { { left, operator, right, value }, ... }, else node (or nil)
-- ifgte(a, b1, x1, b2, x2, ..., z): a >= b1 -> x1, a >= b2 -> x2, else z (TSM's collapsed form)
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
    segments[#segments + 1] = { left = args[1], operator = operator, right = args[argIndex],
      value = args[argIndex + 1] }
    argIndex = argIndex + 2
  end
  return segments, args[argIndex]
end

local function IsIf(node)
  return node.kind == "call" and (Lang.COMPARE[node.value] ~= nil or node.value == "check")
end
Lang.IsIf = IsIf

-- A number as text with no trailing zeros: 0.9, 12, 0.025
local function NumberText(number)
  return (("%.6f"):format(number):gsub("0+$", ""):gsub("%.$", ""))
end

-- Python operator strength: a conditional is weakest, then + -, then * / (percent becomes * or / 100 *), then **
local PYTHON_PRECEDENCE = { ["+"] = 1, ["-"] = 1, ["*"] = 2, ["/"] = 2, ["%"] = 2, ["^"] = 3 }
local PERCENT_PRECEDENCE = PYTHON_PRECEDENCE["%"]

-- Python.rename(name) -> the name to show (the notebook shows uvars without their "uvar" prefix); nil = as is
Python.rename = nil
local function ShownName(name)
  return Python.rename and Python.rename(name) or name
end

-- One-line Python text for a node. context = "if" (a part of a condition), "cond" (compared in an if), or nil;
-- precedence / side = the operator it sits under, for the fewest parentheses
function Python.Inline(node, context, precedence, side)
  local kind = node.kind
  if kind == "num" or kind == "money" then return node.raw end
  if kind == "var" then return IsItemParam(node.value) and ('"' .. node.value .. '"') or ShownName(node.value) end
  if kind == "neg" then return "-" .. Python.Inline(node.arg, "op", NEGATION_PRECEDENCE, "right") end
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
      text = Python.Inline(node.left, "op", ownPrecedence, "left") .. " " .. operator .. " "
        .. Python.Inline(node.right, "op", ownPrecedence, "right")
    end
    -- TSM works left to right at every level; Python's ** goes right to left, so its left side needs them
    local needsParentheses = precedence and (ownPrecedence < precedence or (ownPrecedence == precedence
      and (side == "right" or (node.operator == "^" and side == "left"))))
    return needsParentheses and ("(" .. text .. ")") or text
  end
  if IsIf(node) then
    local segments, elseNode = Lang.Chain(node)
    local parts = {}
    for _, segment in ipairs(segments) do
      parts[#parts + 1] = ("%s if %s %s %s else"):format(Python.Inline(segment.value, "if"),
        Python.Inline(segment.left, "cond"), segment.operator, Python.Inline(segment.right, "cond"))
    end
    local text = table.concat(parts, " ") .. " " .. (elseNode and Python.Inline(elseNode, "if") or "None")
    return (precedence or context == "if" or context == "cond") and ("(" .. text .. ")") or text
  end
  local args = {}
  for argIndex, argument in ipairs(node.args) do args[argIndex] = Python.Inline(argument) end
  return node.value .. "(" .. table.concat(args, ", ") .. ")"
end

-- The node as lines: { text, depth, node (whose value shows on the line), cond (a comparison: { segment, owner,
-- branch }), guards = { { node = if/first node, branch = n }, ... } (the line only counts when those branches
-- are taken) }
-- Second return: chains[ifNode] = every comparison segment shown under that node, flattened chains included,
-- in branch order (branch n = segment n; the else is #segments + 1)
function Python.Lines(root)
  local lines, chains = {}, {}
  local function Add(text, depth, node, guards, cond)
    lines[#lines + 1] = { text = text, depth = depth, node = node, guards = guards, cond = cond }
    return lines[#lines]
  end
  -- The guards plus one more
  local function With(guards, guard)
    local extended = {}
    for guardIndex, existing in ipairs(guards) do extended[guardIndex] = existing end
    extended[#extended + 1] = guard
    return extended
  end
  local Emit
  -- context = "if" for a condition's value: a condition there needs its own parentheses, or Python would read
  -- "x if a else None if b else None" differently than TSM means it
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
          Add(("if %s %s %s"):format(Python.Inline(segment.left, "cond"), segment.operator,
            Python.Inline(segment.right, "cond")), depth + 1, nil, guards,
            { segment = segment, owner = node, branch = branch })
          if segmentIndex < #segments then Add("else", depth + 1, nil, guards) end
        end
        if elseNode and IsIf(elseNode) and not Fits(elseNode, "else ") then
          Add("else", depth + 1, nil, guards)
          current = elseNode -- flatten "else x if ... else ..." chains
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
    else -- a long math expression: one side per line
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

-- ============================================================================
-- Python cell -> TSM (the notebook). A cell is assignments, then the source's value on its last line:
--   # comments
--   saleratemin = 30                        every assignment becomes a uvar (uvar prefix added if missing)
--   floor = max(dbminbuyout, vendorsell * 1.1)
--   ahprofit if saleratepct >= saleratemin else floor
-- Supported: numbers, TSM money (1g50s), "i:123" item arguments, names, calls, + - * / ** and unary minus,
-- "x if a OP b else y" (OP: >= > <= < == !=; else None = no else), parentheses (lines inside them join).
-- Anything TSM can't do is refused with its line number.
-- ============================================================================

local PYTHON_COMPARE = {} -- a Python comparison -> TSM's function for it (">=" -> "ifgte")
for functionName, operator in pairs(Lang.COMPARE) do PYTHON_COMPARE[operator] = functionName end

-- Python names as TSM names: lowercase letters only (underscores dropped). nil + why when it can't be one.
function Lang.TSMName(name)
  local tsmName = name:lower():gsub("_", "")
  if not tsmName:match("^[a-z]+$") then
    return nil, ("\"%s\": TSM names can only use letters (a-z)"):format(name)
  end
  return tsmName
end

-- The uvar a cell assignment makes: "saleratemin" -> "uvarsaleratemin" (already "uvar..." stays)
function Lang.UvarName(name)
  local tsmName, why = Lang.TSMName(name)
  if not tsmName then return nil, why end
  if not Lang.IsUvar(tsmName) then tsmName = Lang.UVAR_PREFIX .. tsmName end
  return tsmName
end

-- Splits a cell's text into tokens: { kind = "nl" / "num" / "money" / "str" / "name" / "if" / "else" / "None" /
-- "op" / "=" / "(" / ")" / ",", value, raw, line }. Throws { message, line } on anything not supported.
local function PythonTokens(text)
  local tokens, position, line, depth, length = {}, 1, 1, 0, #text
  local function Add(kind, value, raw)
    tokens[#tokens + 1] = { kind = kind, value = value, raw = raw or value, line = line }
  end
  local function Fail(message) error({ message = message, line = line }, 0) end
  while position <= length do
    local char = text:sub(position, position)
    if char == "\n" then
      if depth == 0 then Add("nl", "\n") end
      line, position = line + 1, position + 1
    elseif char:match("%s") then
      position = position + 1
    elseif char == "#" then
      position = text:find("\n", position, true) or (length + 1) -- (a comment runs to the end of its line)
    elseif char == "\\" and text:sub(position + 1, position + 1) == "\n" then
      line, position = line + 1, position + 2 -- explicit line continuation
    elseif char:match("[%d%.]") then
      local money, moneyEnd, copper = Money(text, position)
      if money then
        Add("money", copper, (money:gsub("%s+", "")))
        position = moneyEnd + 1
      else
        local first, last = text:find("^%d*%.?%d+[eE][%-+]?%d+", position)
        if not first then first, last = text:find("^%d*%.?%d*", position) end
        local raw = text:sub(first, last)
        if not tonumber(raw) then Fail(("\"%s\" isn't a number"):format(raw)) end
        Add("num", tonumber(raw), raw)
        position = last + 1
      end
    elseif char == '"' or char == "'" then
      local closing = text:find(char, position + 1, true)
      if not closing then Fail("a text in quotes isn't closed") end
      Add("str", text:sub(position + 1, closing - 1))
      position = closing + 1
    elseif char:match("[%a_]") then
      local first, last = text:find("^[%a_][%w_]*", position)
      local word = text:sub(first, last)
      if word == "and" or word == "or" or word == "not" then
        Fail(("TSM has no \"%s\": nest the conditions instead"):format(word))
      elseif word == "if" or word == "else" or word == "None" then
        Add(word, word)
      elseif word == "elif" or word == "return" or word == "def" or word == "for" or word == "while" then
        Fail(("\"%s\" isn't supported: write it as x if a >= b else y"):format(word))
      else
        Add("name", word)
      end
      position = last + 1
    else
      local twoChars = text:sub(position, position + 1)
      if twoChars == "**" or twoChars == ">=" or twoChars == "<=" or twoChars == "==" or twoChars == "!=" then
        Add("op", twoChars)
        position = position + 2
      elseif char:match("[%+%-%*/<>]") then
        Add("op", char)
        position = position + 1
      elseif char == "=" then
        Add("=", char)
        position = position + 1
      elseif char == "(" or char == ")" or char == "," then
        depth = depth + (char == "(" and 1 or char == ")" and -1 or 0)
        if depth < 0 then Fail("a ) without its (") end
        Add(char, char)
        position = position + 1
      elseif char == "%" then
        Fail("% is Python's remainder, which TSM doesn't have. For a percent, multiply: 0.9 * x")
      elseif char == ":" then
        Fail("if: blocks aren't supported: write it as x if a >= b else y")
      else
        Fail(("\"%s\" isn't supported here"):format(char))
      end
    end
  end
  if depth > 0 then Fail("a ( is missing its )") end
  Add("nl", "\n")
  return tokens
end

-- Compiles a cell. resolve(name) -> the TSM name a plain name means (an existing source, a built-in, or
-- "uvar" .. name), or nil when it's unknown. Returns { result = TSM tree, uvars = { { name, written (the name
-- as the cell has it), tree, line }, ... } in cell order, resultLine }, or nil + message + line.
function Python.Compile(text, resolve)
  local ok, compiled = pcall(function()
    local tokens = PythonTokens(text or "")
    local index = 1
    local function Peek(ahead) return tokens[index + (ahead or 0)] end
    local line = 1
    local function Fail(message, token) error({ message = message, line = token and token.line or line }, 0) end
    local function Expect(kind, message)
      local token = Peek()
      if not token or token.kind ~= kind then Fail(message, token) end
      index = index + 1
      return token
    end
    local assigned = {} -- python name (normalized) -> uvar name, for names assigned earlier in the cell
    local defining -- { plain = normalized name, uvar = its uvar } while reading an assignment's right side
    -- The TSM name a name in the cell stands for
    local function Name(token)
      local tsmName, why = Lang.TSMName(token.value)
      if not tsmName then Fail(why, token) end
      if defining and (tsmName == defining.plain or tsmName == defining.uvar) then
        Fail(("%s can't use itself"):format(token.value), token)
      end
      if assigned[tsmName] then return assigned[tsmName] end
      local resolved = resolve and resolve(tsmName)
      if not resolved then
        Fail(("\"%s\" isn't a TSM source or a uvar (assign it first: %s = ...)"):format(token.value, token.value),
          token)
      end
      return resolved
    end
    local Condition
    local function Atom()
      local token = Peek()
      if not token or token.kind == "nl" then Fail("the line ends too early", token) end
      index = index + 1
      if token.kind == "num" or token.kind == "money" then
        return { kind = token.kind, value = token.value, raw = token.raw }
      elseif token.kind == "(" then
        local inner = Condition()
        Expect(")", "a ( is missing its )")
        return inner
      elseif token.kind == "name" then
        local nextToken = Peek()
        if nextToken and nextToken.kind == "(" then
          index = index + 1
          local functionName = token.value:lower()
          local node = { kind = "call", value = functionName, raw = functionName, args = {} }
          if Peek() and Peek().kind == ")" then Fail(("%s() needs something inside"):format(functionName), token) end
          while true do
            local argument = Peek()
            if argument and argument.kind == "str" then
              index = index + 1
              local itemName = argument.value:lower()
              if not IsItemParam(itemName) then
                Fail(("\"%s\" isn't an item like \"i:123\""):format(argument.value), argument)
              end
              node.args[#node.args + 1] = { kind = "var", value = itemName, raw = itemName }
            elseif argument and argument.kind == "name" and argument.value:lower() == "baseitem" then
              index = index + 1
              node.args[#node.args + 1] = { kind = "var", value = "baseitem", raw = "baseitem" }
            else
              node.args[#node.args + 1] = Condition()
            end
            local separator = Peek()
            if separator and separator.kind == ")" then
              index = index + 1
              break
            end
            Expect(",", ("%s( is missing its )"):format(functionName))
          end
          local allowed = Lang.FUNCTIONS[functionName]
          local argumentCount = #node.args
          if allowed and (argumentCount < allowed[1] or argumentCount > allowed[2]) then
            Fail(("%s() takes %s, not %d"):format(functionName, ArgumentCountText(allowed), argumentCount), token)
          elseif not allowed then
            local source = Name(token)
            if argumentCount ~= 1 then
              Fail(("%s() takes one item, like %s(\"i:123\")"):format(token.value, token.value), token)
            end
            node.value, node.raw = source, source
          end
          return node
        end
        return { kind = "var", value = Name(token), raw = token.value }
      elseif token.kind == "None" then
        Fail("None only works as the else of a condition: x if a >= b else None", token)
      end
      Fail(("didn't expect \"%s\" here"):format(token.raw), token)
    end
    local Unary
    local function Power()
      local base = Atom()
      local token = Peek()
      if token and token.kind == "op" and token.value == "**" then
        index = index + 1
        return { kind = "op", operator = "^", left = base, right = Unary() } -- Python: right to left
      end
      return base
    end
    function Unary()
      local token = Peek()
      if token and token.kind == "op" and token.value == "-" then
        index = index + 1
        return { kind = "neg", arg = Unary() }
      end
      return Power()
    end
    local function Term()
      local left = Unary()
      while Peek() and Peek().kind == "op" and (Peek().value == "*" or Peek().value == "/") do
        local operator = Peek().value
        index = index + 1
        left = { kind = "op", operator = operator, left = left, right = Unary() }
      end
      return left
    end
    local function Arithmetic()
      local left = Term()
      while Peek() and Peek().kind == "op" and (Peek().value == "+" or Peek().value == "-") do
        local operator = Peek().value
        index = index + 1
        left = { kind = "op", operator = operator, left = left, right = Term() }
      end
      return left
    end
    function Condition()
      local value = Arithmetic()
      local token = Peek()
      if token and token.kind == "op" and (PYTHON_COMPARE[token.value] or token.value == "!=") then
        Fail("a comparison on its own isn't a value: use it in x if a >= b else y", token)
      end
      if not (token and token.kind == "if") then return value end
      index = index + 1
      local left = Arithmetic()
      local comparison = Peek()
      if not (comparison and comparison.kind == "op"
        and (PYTHON_COMPARE[comparison.value] or comparison.value == "!=")) then
        Fail("compare two things after if: x if a >= b else y (TSM needs >=, >, <=, < or ==)", comparison)
      end
      index = index + 1
      local right = Arithmetic()
      if Peek() and Peek().kind == "op" and PYTHON_COMPARE[Peek().value] then
        Fail("one comparison per if (TSM can't chain a < b < c)", Peek())
      end
      Expect("else", "an if needs its else (else None if there isn't one)")
      local elseNode
      if Peek() and Peek().kind == "None" then
        index = index + 1
      else
        elseNode = Condition()
      end
      if comparison.value == "!=" then
        if not elseNode then
          Fail("!= with else None can't be written in TSM: use == and swap the two sides", comparison)
        end
        return { kind = "call", value = "ifeq", raw = "ifeq", args = { left, right, elseNode, value } }
      end
      local functionName = PYTHON_COMPARE[comparison.value]
      return { kind = "call", value = functionName, raw = functionName, args = { left, right, value, elseNode } }
    end
    -- Statements
    local result = { uvars = {} }
    while Peek() do
      local token = Peek()
      line = token.line
      if token.kind == "nl" then
        index = index + 1
      elseif result.result then
        Fail("the source's value has to be the last line", token)
      elseif token.kind == "name" and Peek(1) and Peek(1).kind == "=" then
        index = index + 2
        local uvar, why = Lang.UvarName(token.value)
        if not uvar then Fail(why, token) end
        local plainName = (Lang.TSMName(token.value))
        defining = { plain = plainName, uvar = uvar }
        local tree = Condition()
        defining = nil
        if Peek() and Peek().kind ~= "nl" then Fail(("didn't expect \"%s\" here"):format(Peek().raw), Peek()) end
        for _, earlier in ipairs(result.uvars) do
          if earlier.name == uvar then Fail(("%s is assigned twice"):format(token.value), token) end
        end
        if Lang.Names(tree)[uvar] then Fail(("%s can't use itself"):format(token.value), token) end
        assigned[plainName] = uvar
        assigned[uvar] = uvar
        result.uvars[#result.uvars + 1] = { name = uvar, written = token.value, tree = tree, line = token.line }
      else
        result.resultLine = token.line
        result.result = Condition()
        if Peek() and Peek().kind ~= "nl" then Fail(("didn't expect \"%s\" here"):format(Peek().raw), Peek()) end
      end
    end
    if not result.result then Fail("the last line should be the source's value (a formula, not an assignment)") end
    return result
  end)
  if not ok then
    if type(compiled) == "table" then return nil, compiled.message, compiled.line end
    error(compiled, 0)
  end
  return compiled
end

-- A source as a notebook cell: its uvars as assignments on top (in the order given: each before anything
-- that uses it), a blank line, then its formula over as many lines as it needs. rename(name) -> how a name
-- reads in the cell (uvars without their prefix, when that's unambiguous).
local CELL_INDENT = "    " -- one level of a formula's lines in a cell (Python's four spaces)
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
  if not ok then error(text, 0) end
  return text
end

