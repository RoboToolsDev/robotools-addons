--[[
  The Flag Editor's language layer, third part: a cell of Python to TSM's tree.
  Core's Logic/Lang.lua has the tree and TSM's own strings, Python.lua turns a tree into Python.
  No game calls in here, so it's tested offline.

  A cell is assignments, then the source's value on its last line:
    # comments
    saleratemin = 30
    floor = max(dbminbuyout, vendorsell * 1.1)
    ahprofit if saleratepct >= saleratemin else floor
  Every assignment becomes a uvar, with the uvar prefix added when it's missing.

  It reads numbers, TSM money (1g50s), names, calls, "i:123" item arguments, + - * / **, unary minus, parentheses
  (lines inside them join) and "x if a OP b else y" (OP: >= > <= < == !=, and else None for no else).
  Anything TSM can't do is refused with its line number.
]]

local _, ns = ...
local Lang = ns.Core.Logic.Lang
local Python = Lang.Python
local ArgumentCountText, IsItemParam, Money = Lang.parts.ArgumentCountText, Lang.parts.IsItemParam, Lang.parts.Money

-- TSM's function for each Python comparison: [">="] = "ifgte"
local PYTHON_COMPARE = {}
for functionName, operator in pairs(Lang.COMPARE) do
  PYTHON_COMPARE[operator] = functionName
end

--[[
  Split a cell's text into tokens, { kind, value, raw, line }, or throw { message, line } on anything not supported.
  kind: "nl", "num", "money", "str", "name", "if", "else", "None", "op", "=", "(", ")" or ","
]]
local function PythonTokens(text)
  local tokens, position, line, depth, length = {}, 1, 1, 0, #text
  local function Add(kind, value, raw)
    tokens[#tokens + 1] = { kind = kind, value = value, raw = raw or value, line = line }
  end

  local function Fail(message) error({ message = message, line = line }, 0) end

  while position <= length do
    local char = text:sub(position, position)
    if char == "\n" then
      if depth == 0 then
        Add("nl", "\n")
      end

      line, position = line + 1, position + 1
    elseif char:match("%s") then
      position = position + 1
    elseif char == "#" then
      -- A comment runs to the end of its line
      position = text:find("\n", position, true) or (length + 1)
    elseif char == "\\" and text:sub(position + 1, position + 1) == "\n" then
      -- A backslash carries the line on
      line, position = line + 1, position + 2
    elseif char:match("[%d%.]") then
      local money, moneyEnd, copper = Money(text, position)
      if money then
        Add("money", copper, (money:gsub("%s+", "")))
        position = moneyEnd + 1
      else
        local first, last = text:find("^%d*%.?%d+[eE][%-+]?%d+", position)
        if not first then
          first, last = text:find("^%d*%.?%d*", position)
        end

        local raw = text:sub(first, last)
        if not tonumber(raw) then
          Fail(('"%s" isn\'t a number'):format(raw))
        end

        Add("num", tonumber(raw), raw)
        position = last + 1
      end
    elseif char == '"' or char == "'" then
      local closing = text:find(char, position + 1, true)
      if not closing then
        Fail("a text in quotes isn't closed")
      end

      Add("str", text:sub(position + 1, closing - 1))
      position = closing + 1
    elseif char:match("[%a_]") then
      local first, last = text:find("^[%a_][%w_]*", position)
      local word = text:sub(first, last)
      if word == "and" or word == "or" or word == "not" then
        Fail(('TSM has no "%s": nest the conditions instead'):format(word))
      elseif word == "if" or word == "else" or word == "None" then
        Add(word, word)
      elseif word == "elif" or word == "return" or word == "def" or word == "for" or word == "while" then
        Fail(('"%s" isn\'t supported: write it as x if a >= b else y'):format(word))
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
        if depth < 0 then
          Fail("a ) without its (")
        end

        Add(char, char)
        position = position + 1
      elseif char == "%" then
        Fail("% is Python's remainder, which TSM doesn't have. For a percent, multiply: 0.9 * x")
      elseif char == ":" then
        Fail("if: blocks aren't supported: write it as x if a >= b else y")
      else
        Fail(('"%s" isn\'t supported here'):format(char))
      end
    end
  end

  if depth > 0 then
    Fail("a ( is missing its )")
  end

  Add("nl", "\n")
  return tokens
end

--[[
  The compiler reads the tokens with one function per rule of the grammar, each named for its rule:
    statements  = { assignment | blank line } condition { blank line }
    assignment  = name "=" condition
    condition   = sum [ "if" sum OP sum "else" ( "None" | condition ) ]
    sum         = product { ("+" | "-") product }
    product     = unary { ("*" | "/") unary }
    unary       = "-" unary | power
    power       = atom [ "**" unary ]
    atom        = number | money | name | call | "(" condition ")"
    call        = name "(" argument { "," argument } ")"
    argument    = "i:123" in quotes | baseitem | condition
  Inside parentheses a line break is only a space: the tokenizer leaves it out.

  Every rule takes the parser, reads its tokens and moves parser.index on, or throws { message, line }.
  From Condition down a rule returns a tree node. Assignment adds a uvar to the result, Statements returns the result.

  The parser holds:
    tokens, and index, the next one
    line: where the statement being read is, for an error with no token of its own
    resolve: Python.Compile's
    assigned: { [name, as a TSM name] = its uvar }, for the names assigned earlier in the cell
    defining: { plain, uvar }, while an assignment's right side is read
]]

local function Peek(parser, ahead)
  return parser.tokens[parser.index + (ahead or 0)]
end

local function Fail(parser, message, token)
  error({ message = message, line = token and token.line or parser.line }, 0)
end

--- Take the next token, which has to be of this kind, or fail with the message
local function Expect(parser, kind, message)
  local token = Peek(parser)
  if not token or token.kind ~= kind then
    Fail(parser, message, token)
  end

  parser.index = parser.index + 1
  return token
end

--- Fail when anything more follows on this line
local function ExpectLineEnd(parser)
  local token = Peek(parser)
  if token and token.kind ~= "nl" then
    Fail(parser, ('didn\'t expect "%s" here'):format(token.raw), token)
  end
end

--- Check whether a token is one of these operators
local function IsOperator(token, first, second)
  return token ~= nil and token.kind == "op" and (token.value == first or token.value == second)
end

--- Find the TSM name that a name in the cell stands for
local function SourceName(parser, token)
  local tsmName, why = Lang.TSMName(token.value)
  if not tsmName then
    Fail(parser, why, token)
  end

  local defining = parser.defining
  if defining and (tsmName == defining.plain or tsmName == defining.uvar) then
    Fail(parser, ("%s can't use itself"):format(token.value), token)
  end

  if parser.assigned[tsmName] then
    return parser.assigned[tsmName]
  end

  local resolved = parser.resolve and parser.resolve(tsmName)
  if not resolved then
    Fail(
      parser,
      ('"%s" isn\'t a TSM source or a uvar (assign it first: %s = ...)'):format(token.value, token.value),
      token
    )
  end

  return resolved
end

-- The grammar loops back: an argument or a parenthesis holds a whole condition, and a power's exponent is a unary
local Condition, Unary

--- Read one argument of a call: an item in quotes ("i:123"), baseitem, or any formula
local function Argument(parser)
  local token = Peek(parser)
  if token and token.kind == "str" then
    parser.index = parser.index + 1
    local itemName = token.value:lower()
    if not IsItemParam(itemName) then
      Fail(parser, ('"%s" isn\'t an item like "i:123"'):format(token.value), token)
    end

    return { kind = "var", value = itemName, raw = itemName }
  elseif token and token.kind == "name" and token.value:lower() == "baseitem" then
    parser.index = parser.index + 1
    return { kind = "var", value = "baseitem", raw = "baseitem" }
  end

  return Condition(parser)
end

--[[
  Read a call from just after its "(", where nameToken is the name before it.
  It's one of TSM's functions with as many arguments as that allows, or a source with one item argument.
]]
local function Call(parser, nameToken)
  local functionName = nameToken.value:lower()
  local node = { kind = "call", value = functionName, raw = functionName, args = {} }
  if Peek(parser) and Peek(parser).kind == ")" then
    Fail(parser, ("%s() needs something inside"):format(functionName), nameToken)
  end

  while true do
    node.args[#node.args + 1] = Argument(parser)
    local separator = Peek(parser)
    if separator and separator.kind == ")" then
      parser.index = parser.index + 1
      break
    end

    Expect(parser, ",", ("%s( is missing its )"):format(functionName))
  end

  local allowed = Lang.FUNCTIONS[functionName]
  local argumentCount = #node.args
  if allowed and (argumentCount < allowed[1] or argumentCount > allowed[2]) then
    Fail(parser, ("%s() takes %s, not %d"):format(functionName, ArgumentCountText(allowed), argumentCount), nameToken)
  elseif not allowed then
    local source = SourceName(parser, nameToken)
    if argumentCount ~= 1 then
      Fail(parser, ('%s() takes one item, like %s("i:123")'):format(nameToken.value, nameToken.value), nameToken)
    end

    node.value, node.raw = source, source
  end

  return node
end

local function Atom(parser)
  local token = Peek(parser)
  if not token or token.kind == "nl" then
    Fail(parser, "the line ends too early", token)
  end

  parser.index = parser.index + 1
  if token.kind == "num" or token.kind == "money" then
    return { kind = token.kind, value = token.value, raw = token.raw }
  elseif token.kind == "(" then
    local inner = Condition(parser)
    Expect(parser, ")", "a ( is missing its )")
    return inner
  elseif token.kind == "name" then
    local nextToken = Peek(parser)
    if nextToken and nextToken.kind == "(" then
      parser.index = parser.index + 1
      return Call(parser, token)
    end

    return { kind = "var", value = SourceName(parser, token), raw = token.value }
  elseif token.kind == "None" then
    Fail(parser, "None only works as the else of a condition: x if a >= b else None", token)
  end

  Fail(parser, ('didn\'t expect "%s" here'):format(token.raw), token)
end

local function Power(parser)
  local base = Atom(parser)
  if IsOperator(Peek(parser), "**") then
    parser.index = parser.index + 1
    -- Python reads powers from right to left
    return { kind = "op", operator = "^", left = base, right = Unary(parser) }
  end

  return base
end

function Unary(parser)
  if IsOperator(Peek(parser), "-") then
    parser.index = parser.index + 1
    return { kind = "neg", arg = Unary(parser) }
  end
  return Power(parser)
end

local function Product(parser)
  local left = Unary(parser)
  while IsOperator(Peek(parser), "*", "/") do
    local operator = Peek(parser).value
    parser.index = parser.index + 1
    left = { kind = "op", operator = operator, left = left, right = Unary(parser) }
  end

  return left
end

local function Sum(parser)
  local left = Product(parser)
  while IsOperator(Peek(parser), "+", "-") do
    local operator = Peek(parser).value
    parser.index = parser.index + 1
    left = { kind = "op", operator = operator, left = left, right = Product(parser) }
  end

  return left
end

--- Check whether a token compares two things. TSM has no !=, so Condition writes it as == with the results swapped
local function IsComparison(token)
  return token ~= nil and token.kind == "op" and (PYTHON_COMPARE[token.value] ~= nil or token.value == "!=")
end

--- Read a condition ("x if a >= b else y" becomes TSM's ifgte(a, b, x, y)), or only its sum when there's no if
function Condition(parser)
  local value = Sum(parser)
  local token = Peek(parser)
  if IsComparison(token) then
    Fail(parser, "a comparison on its own isn't a value: use it in x if a >= b else y", token)
  end

  if not (token and token.kind == "if") then
    return value
  end

  parser.index = parser.index + 1
  local left = Sum(parser)
  local comparison = Peek(parser)
  if not IsComparison(comparison) then
    Fail(parser, "compare two things after if: x if a >= b else y (TSM needs >=, >, <=, < or ==)", comparison)
  end

  parser.index = parser.index + 1
  local right = Sum(parser)
  local following = Peek(parser)
  if following and following.kind == "op" and PYTHON_COMPARE[following.value] then
    Fail(parser, "one comparison per if (TSM can't chain a < b < c)", following)
  end

  Expect(parser, "else", "an if needs its else (else None if there isn't one)")
  local elseNode
  if Peek(parser) and Peek(parser).kind == "None" then
    parser.index = parser.index + 1
  else
    elseNode = Condition(parser)
  end

  if comparison.value == "!=" then
    if not elseNode then
      Fail(parser, "!= with else None can't be written in TSM: use == and swap the two sides", comparison)
    end

    return { kind = "call", value = "ifeq", raw = "ifeq", args = { left, right, elseNode, value } }
  end

  local functionName = PYTHON_COMPARE[comparison.value]
  return { kind = "call", value = functionName, raw = functionName, args = { left, right, value, elseNode } }
end

--- Read an assignment, "name = formula", from its name on, and add the formula to the result as a uvar
local function Assignment(parser, result, nameToken)
  parser.index = parser.index + 2
  local uvar, why = Lang.UvarName(nameToken.value)
  if not uvar then
    Fail(parser, why, nameToken)
  end

  local plainName = (Lang.TSMName(nameToken.value))
  parser.defining = { plain = plainName, uvar = uvar }
  local tree = Condition(parser)
  parser.defining = nil
  ExpectLineEnd(parser)

  for _, earlier in ipairs(result.uvars) do
    if earlier.name == uvar then
      Fail(parser, ("%s is assigned twice"):format(nameToken.value), nameToken)
    end
  end

  if Lang.Names(tree)[uvar] then
    Fail(parser, ("%s can't use itself"):format(nameToken.value), nameToken)
  end

  parser.assigned[plainName] = uvar
  parser.assigned[uvar] = uvar
  result.uvars[#result.uvars + 1] = { name = uvar, written = nameToken.value, tree = tree, line = nameToken.line }
end

--- Read the whole cell: assignments, then the source's value on the last line that has anything on it
local function Statements(parser)
  local result = { uvars = {} }
  while Peek(parser) do
    local token = Peek(parser)
    parser.line = token.line
    if token.kind == "nl" then
      parser.index = parser.index + 1
    elseif result.result then
      Fail(parser, "the source's value has to be the last line", token)
    elseif token.kind == "name" and Peek(parser, 1) and Peek(parser, 1).kind == "=" then
      Assignment(parser, result, token)
    else
      result.resultLine = token.line
      result.result = Condition(parser)
      ExpectLineEnd(parser)
    end
  end

  if not result.result then
    Fail(parser, "the last line should be the source's value (a formula, not an assignment)")
  end

  return result
end

local function CompileCell(text, resolve)
  return Statements({ tokens = PythonTokens(text or ""), index = 1, line = 1, resolve = resolve, assigned = {} })
end

--[[
  Compile a cell to { result, uvars, resultLine }, or return nil, the message and its line.
  result: TSM's tree. uvars: { { name, written, tree, line }, ... } in cell order. written: the name as the cell has it.
  resolve(name) gives the TSM name a plain name means (a source, a built-in or "uvar" .. name), or nil when unknown.
]]
function Python.Compile(text, resolve)
  local ok, compiled = pcall(CompileCell, text, resolve)
  if not ok then
    if type(compiled) == "table" then
      return nil, compiled.message, compiled.line
    end

    error(compiled, 0)
  end

  return compiled
end
