-- Item Logic Editor: the language layer. Pure Lua (no game calls), so it's tested offline.
--   TSM custom source string  <->  syntax tree  <->  a language (Python first; more can plug in later)
-- The grammar follows TSM 4.15's own (LibTSMTypes CustomString): numbers, money (1g50s20c), source names,
-- item arguments (i:123, item:123, baseitem), functions, + - * / % ^ (in that order of strength, left to
-- right; "90%x" means 90 / 100 * x), and a leading minus. Color codes and spaces are ignored.
--
-- Tree nodes: { kind = "num" / "money" / "var" / "call" / "op" / "neg", raw (the text as written),
--   value (copper for money, the number for num, the name for var / call), operator, left, right, args, arg,
--   position (where it starts in the string) }

local _, ns = ...
local Lang = {}
ns.LogicLang = Lang

-- Functions TSM knows, with the argument counts it allows (anything else used as a function is a price
-- source with one item argument, like dbmarket(i:123))
Lang.FUNCTIONS = {
  check = { 2, 3 }, iflte = { 3, 4 }, iflt = { 3, 4 }, ifgte = { 3, 4 }, ifgt = { 3, 4 }, ifeq = { 3, 4 },
  round = { 1, 2 }, roundup = { 1, 2 }, rounddown = { 1, 2 }, min = { 1, math.huge }, max = { 1, math.huge },
  avg = { 1, math.huge }, first = { 1, math.huge }, convert = { 1, 2 },
}
-- Comparisons: TSM name -> the operator it tests
Lang.COMPARE = { iflte = "<=", iflt = "<", ifgte = ">=", ifgt = ">", ifeq = "==" }
-- How strongly each operator binds (higher = first)
local PRECEDENCE = { ["+"] = 1, ["-"] = 1, ["*"] = 2, ["/"] = 2, ["%"] = 2, ["^"] = 3 }
local NEGATION_PRECEDENCE = 4 -- a leading minus binds tighter than any of them
local COPPER_PER_SILVER, COPPER_PER_GOLD = 100, 10000

local function Trim(text)
  return (text:gsub("^%s+", ""):gsub("%s+$", ""))
end

-- "takes 3 to 4" / "takes 2" / "takes 1 or more": how many arguments a TSM function allows, in words
local function ArgumentCountText(allowed)
  local least, most = allowed[1], allowed[2]
  if least == most then return tostring(least) end
  if most == math.huge then return least .. " or more" end
  return least .. " to " .. most
end

-- ============================================================================
-- Tokens
-- ============================================================================

-- The ways money can be written, longest first: 1g50s20c, 1g50s, 1g20c, 1g, 50s20c, 50s, 20c
local MONEY_SHAPES = { { "g", "s", "c" }, { "g", "s" }, { "g", "c" }, { "g" }, { "s", "c" }, { "s" }, { "c" } }

-- Money like 1g, 1g50s, 1g 50s 20c, 50s20c, 20c: returns the text, where it ends, and the copper value, or nil
local function Money(text, position)
  local best, bestEnd, copper
  for _, units in ipairs(MONEY_SHAPES) do
    local cursor, total, matches = position, 0, true
    for unitIndex, unit in ipairs(units) do
      local first, last, digits = text:find((unitIndex == 1 and "^(%d+)" or "^%s*(%d+)") .. unit, cursor)
      if not first then
        matches = false
        break
      end
      total = total + tonumber(digits) * (unit == "g" and COPPER_PER_GOLD or unit == "s" and COPPER_PER_SILVER or 1)
      cursor = last + 1
    end
    -- a unit letter must not run on into a name (e.g. "1sold" isn't money)
    if matches and not text:find("^%a", cursor) and (not bestEnd or cursor - 1 > bestEnd) then
      best, bestEnd, copper = text:sub(position, cursor - 1), cursor - 1, total
    end
  end
  return best, bestEnd, copper
end

-- Splits a TSM string into tokens: { kind = "num" / "money" / "id" / "op" / "(" / ")" / ",", value, raw,
-- position }. Returns nil + message + position on anything TSM wouldn't accept either.
function Lang.Tokenize(text)
  text = (text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):lower() -- TSM lowercases it all too
  local tokens, position, length = {}, 1, #text
  while position <= length do
    local char = text:sub(position, position)
    if char:match("%s") then
      position = position + 1
    elseif char:match("[%d%.]") then
      local money, moneyEnd, copper = Money(text, position)
      if money then
        tokens[#tokens + 1] = { kind = "money", value = copper, raw = (money:gsub("%s+", "")), position = position }
        position = moneyEnd + 1
      else
        local first, last = text:find("^%d*%.?%d+[eE]%-?%d+", position)
        if not first then first, last = text:find("^%d*%.?%d*", position) end
        local raw = text:sub(first, last)
        if not tonumber(raw) then return nil, ("\"%s\" isn't a number"):format(raw), position end
        tokens[#tokens + 1] = { kind = "num", value = tonumber(raw), raw = raw, position = position }
        position = last + 1
      end
    elseif char:match("[%+%-%*/%%%^]") then
      tokens[#tokens + 1] = { kind = "op", value = char, raw = char, position = position }
      position = position + 1
    elseif char == "(" or char == ")" or char == "," then
      tokens[#tokens + 1] = { kind = char, raw = char, position = position }
      position = position + 1
    elseif char:match("%a") then
      local first, last = text:find("^[ip]:[%d:%-]+", position)
      if not first then first, last = text:find("^item:[%d:%-]+", position) end
      if not first then first, last = text:find("^%a+", position) end
      local raw = text:sub(first, last)
      tokens[#tokens + 1] = { kind = "id", value = raw:lower(), raw = raw:lower(), position = position }
      position = last + 1
    else
      return nil, ("TSM doesn't allow \"%s\" here"):format(char), position
    end
  end
  return tokens
end

-- ============================================================================
-- Parsing (TSM string -> tree)
-- ============================================================================

local function IsItemParam(name)
  return name == "baseitem" or name:match("^[ip]:[%d:%-]+$") ~= nil or name:match("^item:[%d:%-]+$") ~= nil
end
Lang.IsItemParam = IsItemParam

-- tree, or nil + message + position (character in the string)
function Lang.Parse(text)
  local tokens, tokenError, errorPosition = Lang.Tokenize(text)
  if not tokens then return nil, tokenError, errorPosition end
  if #tokens == 0 then return nil, "it's empty", 1 end
  local index = 1
  local function Peek() return tokens[index] end
  local function Fail(message, token)
    error({ message = message, position = token and token.position or (#text + 1) }, 0)
  end
  local Expression
  local function Primary()
    local token = Peek()
    if not token then Fail("it ends too early") end
    if token.kind == "op" and token.value == "-" then
      index = index + 1
      return { kind = "neg", arg = Primary(), position = token.position }
    elseif token.kind == "num" or token.kind == "money" then
      index = index + 1
      return { kind = token.kind, value = token.value, raw = token.raw, position = token.position }
    elseif token.kind == "id" then
      index = index + 1
      local nextToken = Peek()
      if nextToken and nextToken.kind == "(" then
        index = index + 1
        local node = { kind = "call", value = token.value, raw = token.value, args = {}, position = token.position }
        if Peek() and Peek().kind == ")" then Fail(("%s() needs something inside"):format(token.value), Peek()) end
        while true do
          if not Peek() then Fail(("%s( is missing its )"):format(token.value), token) end
          node.args[#node.args + 1] = Expression(1)
          local separator = Peek()
          if not separator then Fail(("%s( is missing its )"):format(token.value), token) end
          if separator.kind == ")" then
            index = index + 1
            break
          end
          if separator.kind ~= "," then Fail("expected , or )", separator) end
          index = index + 1
        end
        local allowed = Lang.FUNCTIONS[token.value]
        local argumentCount = #node.args
        if allowed and (argumentCount < allowed[1] or argumentCount > allowed[2]) then
          Fail(("%s() takes %s, not %d"):format(token.value, ArgumentCountText(allowed), argumentCount), token)
        elseif not allowed and argumentCount ~= 1 then
          Fail(("%s() takes one item, like %s(i:123)"):format(token.value, token.value), token)
        end
        return node
      end
      return { kind = "var", value = token.value, raw = token.value, position = token.position }
    elseif token.kind == "(" then
      index = index + 1
      local inner = Expression(1)
      if not Peek() or Peek().kind ~= ")" then Fail("a ( is missing its )", token) end
      index = index + 1
      return inner
    end
    Fail(("didn't expect \"%s\" here"):format(token.raw), token)
  end
  function Expression(minPrecedence)
    local left = Primary()
    while true do
      local token = Peek()
      if not token or token.kind ~= "op" or PRECEDENCE[token.value] < minPrecedence then break end
      index = index + 1
      local right = Expression(PRECEDENCE[token.value] + 1) -- left to right, like TSM
      left = { kind = "op", operator = token.value, left = left, right = right, position = token.position }
    end
    return left
  end
  local ok, result = pcall(function()
    local tree = Expression(1)
    if Peek() then Fail(("didn't expect \"%s\" here"):format(Peek().raw), Peek()) end
    return tree
  end)
  if not ok then
    if type(result) == "table" then return nil, result.message, result.position end
    error(result, 0)
  end
  return result
end

-- ============================================================================
-- TSM printer (tree -> TSM's one-line string, no spaces, fewest parentheses)
-- ============================================================================

-- substitute(name) may return a replacement string for a source name (the editor's unsaved uvar edits)
function Lang.ToTSM(node, substitute)
  local function Print(part, parentPrecedence, isRight)
    local kind = part.kind
    if kind == "num" or kind == "money" then return part.raw end
    if kind == "var" then
      local replacement = substitute and substitute(part.value)
      return replacement and ("(" .. replacement .. ")") or part.value
    end
    if kind == "neg" then return "-" .. Print(part.arg, NEGATION_PRECEDENCE) end
    if kind == "call" then
      local printed = {}
      for argIndex, argument in ipairs(part.args) do printed[argIndex] = Print(argument, 0) end
      return part.value .. "(" .. table.concat(printed, ",") .. ")"
    end
    local precedence = PRECEDENCE[part.operator]
    local text = Print(part.left, precedence, false) .. part.operator .. Print(part.right, precedence, true)
    if precedence < parentPrecedence or (isRight and precedence == parentPrecedence) then text = "(" .. text .. ")" end
    return text
  end
  return Print(node, 0, false)
end

-- Same tree? (for round-trip tests and "did the source change")
function Lang.Same(a, b)
  if a.kind ~= b.kind or a.value ~= b.value or a.operator ~= b.operator then return false end
  if a.kind == "op" then return Lang.Same(a.left, b.left) and Lang.Same(a.right, b.right) end
  if a.kind == "neg" then return Lang.Same(a.arg, b.arg) end
  if a.kind == "call" then
    if #a.args ~= #b.args then return false end
    for argIndex = 1, #a.args do
      if not Lang.Same(a.args[argIndex], b.args[argIndex]) then return false end
    end
  end
  return true
end

-- Every source name the tree reads (not item arguments), as a set
function Lang.Names(node, names)
  names = names or {}
  local kind = node.kind
  if kind == "var" and not IsItemParam(node.value) then names[node.value] = true end
  if kind == "op" then
    Lang.Names(node.left, names)
    Lang.Names(node.right, names)
  end
  if kind == "neg" then Lang.Names(node.arg, names) end
  if kind == "call" then
    if not Lang.FUNCTIONS[node.value] then names[node.value] = true end -- a source with an item argument
    for argIndex, argument in ipairs(node.args) do
      -- (convert's second argument is an item, not a source)
      if not (node.value == "convert" and argIndex == 2) then Lang.Names(argument, names) end
    end
  end
  return names
end

-- ============================================================================
-- Python view (tree -> lines). Conditions read as Python: ifgte(a, b, x, y) is "x if a >= b else y",
-- check(a, x, y) is "x if a > 0 else y". TSM's money literals stay (1c); 90%x shows as 0.9 * x.
-- ============================================================================

local Python = { name = "Python", width = 72 }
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

local PYTHON_COMPARE = { [">="] = "ifgte", [">"] = "ifgt", ["<="] = "iflte", ["<"] = "iflt", ["=="] = "ifeq" }
local UVAR_PREFIX = "uvar" -- what TSM-side names of a cell's assignments start with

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
  if tsmName:sub(1, #UVAR_PREFIX) ~= UVAR_PREFIX then tsmName = UVAR_PREFIX .. tsmName end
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

-- Normal form for comparing trees: check(a, x, y) -> ifgt(a, 0, x, y), n%x -> (n / 100) * x
function Lang.Normalize(node)
  local kind = node.kind
  if kind == "neg" then return { kind = "neg", arg = Lang.Normalize(node.arg) } end
  if kind == "op" then
    local left, right = Lang.Normalize(node.left), Lang.Normalize(node.right)
    if node.operator == "%" and left.kind == "num" then
      local fraction = { kind = "num", value = left.value / 100, raw = "" }
      return { kind = "op", operator = "*", left = fraction, right = right }
    end
    return { kind = "op", operator = node.operator, left = left, right = right }
  end
  if kind == "call" then
    local args = {}
    for argIndex, argument in ipairs(node.args) do args[argIndex] = Lang.Normalize(argument) end
    if node.value == "check" then
      local zero = { kind = "num", value = 0, raw = "0" }
      return { kind = "call", value = "ifgt", args = { args[1], zero, args[2], args[3] } }
    end
    return { kind = "call", value = node.value, args = args }
  end
  return { kind = kind, value = node.value, raw = node.raw }
end

Lang.LANGUAGES = { Python }
Lang.Trim = Trim
