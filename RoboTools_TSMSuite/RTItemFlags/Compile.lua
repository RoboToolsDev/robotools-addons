--[[
  The Flag Editor: reads a cell of Python back to TSM's tree (Core's Logic/Lang.lua). No game calls, so it's tested
  offline. A cell is assignments, which become uvars, then the source's value on its last line. Anything TSM can't do is
  refused with its line number.
]]

local _, ns = ...
local Lang = ns.Core.Logic.Lang
local Python = Lang.Python
local GetArgumentCountText, IsItemParameter, ReadMoney =
  Lang.parts.GetArgumentCountText, Lang.parts.IsItemParameter, Lang.parts.ReadMoney

-- TSM's function for each Python comparison
local PYTHON_COMPARE = {}
for functionName, operator in pairs(Lang.COMPARE) do
  PYTHON_COMPARE[operator] = functionName
end

--- Splitting the text into tokens

--- Add a token on the line the scanner is on
local function AddToken(scanner, kind, value, rawText)
  scanner.tokens[#scanner.tokens + 1] = { kind = kind, value = value, raw = rawText or value, line = scanner.line }
end

local function RaiseScanError(scanner, message)
  error({ message = message, line = scanner.line }, 0)
end

--- Read money or a number
local function ReadNumberToken(scanner)
  local text, position = scanner.text, scanner.position
  -- Money ends with its line: "5s" with "1c" under it are two amounts
  local lineText = text:match("^[^\n]*", position)
  local money, moneyLength, copper = ReadMoney(lineText, 1)
  if money then
    AddToken(scanner, "money", copper, (money:gsub("%s+", "")))
    scanner.position = position + moneyLength
    return
  end

  local first, last = text:find("^%d*%.?%d+[eE][%-+]?%d+", position)
  if not first then
    first, last = text:find("^%d*%.?%d*", position)
  end

  local rawText = text:sub(first, last)
  if not tonumber(rawText) then
    RaiseScanError(scanner, ('"%s" isn\'t a number'):format(rawText))
  end

  AddToken(scanner, "num", tonumber(rawText), rawText)
  scanner.position = last + 1
end

--- Read a text in quotes, which is how an item is written
local function ReadQuoteToken(scanner, quote)
  local text, position = scanner.text, scanner.position
  local closingAt = text:find(quote, position + 1, true)
  if not closingAt then
    RaiseScanError(scanner, "a text in quotes isn't closed")
  end

  AddToken(scanner, "str", text:sub(position + 1, closingAt - 1))
  scanner.position = closingAt + 1
end

--- Read a name or one of Python's words, refusing the ones TSM has nothing for
local function ReadWordToken(scanner)
  local first, last = scanner.text:find("^[%a_][%w_]*", scanner.position)
  local word = scanner.text:sub(first, last)
  if word == "and" or word == "or" or word == "not" then
    RaiseScanError(scanner, ('TSM has no "%s": nest the conditions instead'):format(word))
  elseif word == "if" or word == "else" or word == "None" then
    AddToken(scanner, word, word)
  elseif word == "elif" or word == "return" or word == "def" or word == "for" or word == "while" then
    RaiseScanError(scanner, ('"%s" isn\'t supported: write it as x if a >= b else y'):format(word))
  else
    AddToken(scanner, "name", word)
  end

  scanner.position = last + 1
end

--- Read a bracket or a comma, keeping count of the open parentheses
local function ReadBracketToken(scanner, char)
  if char == "(" then
    scanner.depth = scanner.depth + 1
  elseif char == ")" then
    scanner.depth = scanner.depth - 1
  end

  if scanner.depth < 0 then
    RaiseScanError(scanner, "a ) without its (")
  end

  AddToken(scanner, char, char)
  scanner.position = scanner.position + 1
end

--- Read an operator, "=", a bracket or a comma, or say why the character can't be there
local function ReadSymbolToken(scanner, char)
  local twoChars = scanner.text:sub(scanner.position, scanner.position + 1)
  if twoChars == "**" or twoChars == ">=" or twoChars == "<=" or twoChars == "==" or twoChars == "!=" then
    AddToken(scanner, "op", twoChars)
    scanner.position = scanner.position + 2
  elseif char:match("[%+%-%*/<>]") then
    AddToken(scanner, "op", char)
    scanner.position = scanner.position + 1
  elseif char == "=" then
    AddToken(scanner, "=", char)
    scanner.position = scanner.position + 1
  elseif char == "(" or char == ")" or char == "," then
    ReadBracketToken(scanner, char)
  elseif char == "%" then
    RaiseScanError(scanner, "% is Python's remainder, which TSM doesn't have. For a percent, multiply: 0.9 * x")
  elseif char == ":" then
    RaiseScanError(scanner, "if: blocks aren't supported: write it as x if a >= b else y")
  else
    RaiseScanError(scanner, ('"%s" isn\'t supported here'):format(char))
  end
end

--- Read whatever starts where the scanner is, and move it past that
local function ReadNextToken(scanner)
  local text, position = scanner.text, scanner.position
  local char = text:sub(position, position)
  if char == "\n" then
    -- A new line inside parentheses doesn't end anything
    if scanner.depth == 0 then
      AddToken(scanner, "nl", "\n")
    end

    scanner.line, scanner.position = scanner.line + 1, position + 1
  elseif char:match("%s") then
    scanner.position = position + 1
  elseif char == "#" then
    scanner.position = text:find("\n", position, true) or (#text + 1)
  elseif char == "\\" and text:sub(position + 1, position + 1) == "\n" then
    -- A backslash carries the line on
    scanner.line, scanner.position = scanner.line + 1, position + 2
  elseif char:match("[%d%.]") then
    ReadNumberToken(scanner)
  elseif char == '"' or char == "'" then
    ReadQuoteToken(scanner, char)
  elseif char:match("[%a_]") then
    ReadWordToken(scanner)
  else
    ReadSymbolToken(scanner, char)
  end
end

--- Split a cell's text into tokens, { kind, value, raw, line }
local function SplitPythonTokens(text)
  local scanner = { text = text, tokens = {}, position = 1, line = 1, depth = 0 }
  while scanner.position <= #text do ReadNextToken(scanner) end

  if scanner.depth > 0 then
    RaiseScanError(scanner, "a ( is missing its )")
  end

  AddToken(scanner, "nl", "\n")
  return scanner.tokens
end

--[[
  The grammar, one function per rule, each named for its rule:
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
]]

local function PeekToken(parser, ahead)
  return parser.tokens[parser.index + (ahead or 0)]
end

local function RaiseError(parser, message, token)
  error({ message = message, line = token and token.line or parser.line }, 0)
end

--- Take the next token, which has to be of this kind
local function ExpectToken(parser, kind, message)
  local token = PeekToken(parser)
  if not token or token.kind ~= kind then
    RaiseError(parser, message, token)
  end

  parser.index = parser.index + 1
  return token
end

--- Fail when anything more follows on this line
local function ExpectLineEnd(parser)
  local token = PeekToken(parser)
  if token and token.kind ~= "nl" then
    RaiseError(parser, ('didn\'t expect "%s" here'):format(token.raw), token)
  end
end

local function IsOperator(token, firstOperator, secondOperator)
  return token ~= nil and token.kind == "op" and (token.value == firstOperator or token.value == secondOperator)
end

--- Read the TSM name that a name in the cell stands for
local function ReadSourceName(parser, token)
  local tsmName, reason = Lang.ConvertToTSMName(token.value)
  if not tsmName then
    RaiseError(parser, reason, token)
  end

  local defining = parser.defining
  if defining and (tsmName == defining.plain or tsmName == defining.uvar) then
    RaiseError(parser, ("%s can't use itself"):format(token.value), token)
  end

  if parser.assigned[tsmName] then
    return parser.assigned[tsmName]
  end

  local resolved = parser.resolve and parser.resolve(tsmName)
  if not resolved then
    RaiseError(
      parser,
      ('"%s" isn\'t a TSM source or a uvar (assign it first: %s = ...)'):format(token.value, token.value),
      token
    )
  end

  return resolved
end

-- Set further down, since the grammar loops back to them
local ReadCondition, ReadUnary

--- Read one argument of a call
local function ReadArgument(parser)
  local token = PeekToken(parser)
  if token and token.kind == "str" then
    parser.index = parser.index + 1
    local itemName = token.value:lower()
    if not IsItemParameter(itemName) then
      RaiseError(parser, ('"%s" isn\'t an item like "i:123"'):format(token.value), token)
    end

    return { kind = "var", value = itemName, raw = itemName }
  elseif token and token.kind == "name" and token.value:lower() == "baseitem" then
    parser.index = parser.index + 1
    return { kind = "var", value = "baseitem", raw = "baseitem" }
  end

  return ReadCondition(parser)
end

--- Read a call's arguments and its ")"
local function ReadArguments(parser, functionName, nameToken)
  if PeekToken(parser) and PeekToken(parser).kind == ")" then
    RaiseError(parser, ("%s() needs something inside"):format(functionName), nameToken)
  end

  local arguments = {}
  while true do
    arguments[#arguments + 1] = ReadArgument(parser)
    local separator = PeekToken(parser)
    if separator and separator.kind == ")" then
      parser.index = parser.index + 1
      return arguments
    end

    ExpectToken(parser, ",", ("%s( is missing its )"):format(functionName))
  end
end

--- Read a call from just after its "(". A name that isn't TSM's function is a source with an item
local function ReadCall(parser, nameToken)
  local functionName = nameToken.value:lower()
  local node = { kind = "call", value = functionName, raw = functionName }
  node.args = ReadArguments(parser, functionName, nameToken)

  local allowedCounts = Lang.FUNCTIONS[functionName]
  local argumentCount = #node.args
  if not allowedCounts then
    local source = ReadSourceName(parser, nameToken)
    if argumentCount ~= 1 then
      RaiseError(parser, ('%s() takes one item, like %s("i:123")'):format(nameToken.value, nameToken.value), nameToken)
    end

    node.value, node.raw = source, source
  else
    local leastCount, mostCount = allowedCounts[1], allowedCounts[2]
    if argumentCount < leastCount or argumentCount > mostCount then
      local countText = GetArgumentCountText(allowedCounts)
      RaiseError(parser, ("%s() takes %s, not %d"):format(functionName, countText, argumentCount), nameToken)
    end
  end

  return node
end

--- Read one value: a number, money, a name, a call or something in parentheses
local function ReadAtom(parser)
  local token = PeekToken(parser)
  if not token or token.kind == "nl" then
    RaiseError(parser, "the line ends too early", token)
  end

  parser.index = parser.index + 1
  if token.kind == "num" or token.kind == "money" then
    return { kind = token.kind, value = token.value, raw = token.raw }
  elseif token.kind == "(" then
    local innerNode = ReadCondition(parser)
    ExpectToken(parser, ")", "a ( is missing its )")
    return innerNode
  elseif token.kind == "name" then
    local nextToken = PeekToken(parser)
    if nextToken and nextToken.kind == "(" then
      parser.index = parser.index + 1
      return ReadCall(parser, token)
    end

    return { kind = "var", value = ReadSourceName(parser, token), raw = token.value }
  elseif token.kind == "None" then
    RaiseError(parser, "None only works as the else of a condition: x if a >= b else None", token)
  end

  RaiseError(parser, ('didn\'t expect "%s" here'):format(token.raw), token)
end

--- Read a value and the power it's raised to
local function ReadPower(parser)
  local baseNode = ReadAtom(parser)
  if IsOperator(PeekToken(parser), "**") then
    parser.index = parser.index + 1
    -- Python reads powers from right to left
    return { kind = "op", operator = "^", left = baseNode, right = ReadUnary(parser) }
  end

  return baseNode
end

--- Read a leading minus, or else a power
function ReadUnary(parser)
  if IsOperator(PeekToken(parser), "-") then
    parser.index = parser.index + 1
    return { kind = "neg", arg = ReadUnary(parser) }
  end
  return ReadPower(parser)
end

--- Read values multiplied or divided, left to right
local function ReadProduct(parser)
  local left = ReadUnary(parser)
  while IsOperator(PeekToken(parser), "*", "/") do
    local operator = PeekToken(parser).value
    parser.index = parser.index + 1
    left = { kind = "op", operator = operator, left = left, right = ReadUnary(parser) }
  end

  return left
end

--- Read products added or subtracted, left to right
local function ReadSum(parser)
  local left = ReadProduct(parser)
  while IsOperator(PeekToken(parser), "+", "-") do
    local operator = PeekToken(parser).value
    parser.index = parser.index + 1
    left = { kind = "op", operator = operator, left = left, right = ReadProduct(parser) }
  end

  return left
end

--- Check whether a token compares two things. TSM has no !=, so ReadCondition writes it as == with the results swapped
local function IsComparison(token)
  return token ~= nil and token.kind == "op" and (PYTHON_COMPARE[token.value] ~= nil or token.value == "!=")
end

--- Read what comes after else: nil for None
local function ReadElse(parser)
  ExpectToken(parser, "else", "an if needs its else (else None if there isn't one)")
  if PeekToken(parser) and PeekToken(parser).kind == "None" then
    parser.index = parser.index + 1
    return nil
  end

  return ReadCondition(parser)
end

--- Read a condition: "x if a >= b else y" becomes TSM's ifgte(a, b, x, y)
function ReadCondition(parser)
  local value = ReadSum(parser)
  local token = PeekToken(parser)
  if IsComparison(token) then
    RaiseError(parser, "a comparison on its own isn't a value: use it in x if a >= b else y", token)
  end

  if not (token and token.kind == "if") then
    return value
  end

  parser.index = parser.index + 1
  local left = ReadSum(parser)
  local comparison = PeekToken(parser)
  if not IsComparison(comparison) then
    RaiseError(parser, "compare two things after if: x if a >= b else y (TSM needs >=, >, <=, < or ==)", comparison)
  end

  parser.index = parser.index + 1
  local right = ReadSum(parser)
  local nextToken = PeekToken(parser)
  if nextToken and nextToken.kind == "op" and PYTHON_COMPARE[nextToken.value] then
    RaiseError(parser, "one comparison per if (TSM can't chain a < b < c)", nextToken)
  end

  local elseNode = ReadElse(parser)
  if comparison.value == "!=" then
    if not elseNode then
      RaiseError(parser, "!= with else None can't be written in TSM: use == and swap the two sides", comparison)
    end

    return { kind = "call", value = "ifeq", raw = "ifeq", args = { left, right, elseNode, value } }
  end

  local functionName = PYTHON_COMPARE[comparison.value]
  return { kind = "call", value = functionName, raw = functionName, args = { left, right, value, elseNode } }
end

--- Read an assignment, and add its formula to the result as a uvar
local function ReadAssignment(parser, result, nameToken)
  parser.index = parser.index + 2
  local uvar, reason = Lang.GetUvarName(nameToken.value)
  if not uvar then
    RaiseError(parser, reason, nameToken)
  end

  local plainName = (Lang.ConvertToTSMName(nameToken.value))
  parser.defining = { plain = plainName, uvar = uvar }
  local tree = ReadCondition(parser)
  parser.defining = nil
  ExpectLineEnd(parser)

  for _, earlierUvar in ipairs(result.uvars) do
    if earlierUvar.name == uvar then
      RaiseError(parser, ("%s is assigned twice"):format(nameToken.value), nameToken)
    end
  end

  if Lang.CollectNames(tree)[uvar] then
    RaiseError(parser, ("%s can't use itself"):format(nameToken.value), nameToken)
  end

  parser.assigned[plainName] = uvar
  parser.assigned[uvar] = uvar
  result.uvars[#result.uvars + 1] = { name = uvar, written = nameToken.value, tree = tree, line = nameToken.line }
end

--- Read the source's value, on the cell's last line
local function ReadResultLine(parser, result, token)
  result.resultLine = token.line
  result.result = ReadCondition(parser)
  ExpectLineEnd(parser)
end

--- Read the whole cell
local function ReadStatements(parser)
  local result = { uvars = {} }
  while PeekToken(parser) do
    local token = PeekToken(parser)
    parser.line = token.line

    if token.kind == "nl" then
      parser.index = parser.index + 1
    elseif result.result then
      RaiseError(parser, "the source's value has to be the last line", token)
    elseif token.kind == "name" and PeekToken(parser, 1) and PeekToken(parser, 1).kind == "=" then
      ReadAssignment(parser, result, token)
    else
      ReadResultLine(parser, result, token)
    end
  end

  if not result.result then
    RaiseError(parser, "the last line should be the source's value (a formula, not an assignment)")
  end

  return result
end

--- Read a cell's text into its formulas, raising on anything TSM can't do
local function CompileCell(text, resolve)
  return ReadStatements({
    tokens = SplitPythonTokens(text or ""),
    index = 1,
    line = 1,
    resolve = resolve,
    assigned = {},
  })
end

--- Compile a cell to { result, uvars, resultLine }, or return nil, the message and its line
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
