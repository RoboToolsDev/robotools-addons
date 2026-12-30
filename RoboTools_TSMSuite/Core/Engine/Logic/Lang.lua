--[[
  TSM's custom-string syntax, read into a tree and written back. The grammar is TSM 4.15's own: numbers, money
  (1g50s20c), source names, item arguments (i:123, baseitem), functions, a leading minus and + - * / % ^, where 90%x is
  90 / 100 * x. Color codes and spaces don't count.
  A tree node: { kind = "num" / "money" / "var" / "call" / "op" / "neg", raw = the text as written, value = the number,
    the copper or the name, operator, left, right, args, arg, position = where it starts in the string }
]]

local _, ns = ...
local Core = ns.Core
Core.Logic = Core.Logic or {}
local Lang = {}
Core.Logic.Lang = Lang

--- Settings

-- How strongly each operator binds. Higher goes first
local PRECEDENCE = { ["+"] = 1, ["-"] = 1, ["*"] = 2, ["/"] = 2, ["%"] = 2, ["^"] = 3 }
local NEGATION_PRECEDENCE = 4 -- a leading minus binds tighter than any of them
local COPPER_PER_SILVER, COPPER_PER_GOLD = 100, 10000
-- Every way to write money, the longest first
local MONEY_SHAPES = { { "g", "s", "c" }, { "g", "s" }, { "g", "c" }, { "g" }, { "s", "c" }, { "s" }, { "c" } }

-- TSM's functions and how many arguments each takes. Any other name is a source with an item: dbmarket(i:123)
Lang.FUNCTIONS = {
  check = { 2, 3 },
  iflte = { 3, 4 },
  iflt = { 3, 4 },
  ifgte = { 3, 4 },
  ifgt = { 3, 4 },
  ifeq = { 3, 4 },
  round = { 1, 2 },
  roundup = { 1, 2 },
  rounddown = { 1, 2 },
  min = { 1, math.huge },
  max = { 1, math.huge },
  avg = { 1, math.huge },
  first = { 1, math.huge },
  convert = { 1, 2 },
}
-- TSM's comparisons and the operator each one tests
Lang.COMPARE = { iflte = "<=", iflt = "<", ifgte = ">=", ifgt = ">", ifeq = "==" }
-- A custom source whose name starts with this is a variable. The Flag Editor makes one of every assignment in a cell
Lang.UVAR_PREFIX = "uvar"

--- Names and text

--- Check whether a source name is a variable
---@param name string|nil a source name
---@return boolean
function Lang.IsUvar(name)
  return type(name) == "string" and name:sub(1, #Lang.UVAR_PREFIX) == Lang.UVAR_PREFIX
end

--- Check whether TSM takes a name for a custom source: lowercase letters a to z only. RT Setup's writes don't ask
---@param name any
---@return boolean
function Lang.IsTSMName(name)
  return type(name) == "string" and name:match("^[a-z]+$") ~= nil
end

--- Turn a name as a player types it into one TSM takes, or nil and why. Capitals and underscores are fine to type
---@param name string the name as typed
---@return string|nil tsmName
---@return string|nil reason
function Lang.ConvertToTSMName(name)
  local tsmName = name:lower():gsub("_", "")
  if not Lang.IsTSMName(tsmName) then
    return nil, ('"%s": TSM names can only use letters (a-z)'):format(name)
  end
  return tsmName
end

--- Get the variable a cell's assignment makes: "saleratemin" -> "uvarsaleratemin"
---@param name string the name as typed
---@return string|nil uvarName
---@return string|nil reason
function Lang.GetUvarName(name)
  local tsmName, reason = Lang.ConvertToTSMName(name)
  if not tsmName then
    return nil, reason
  end

  if not Lang.IsUvar(tsmName) then
    tsmName = Lang.UVAR_PREFIX .. tsmName
  end

  return tsmName
end

--- Cut the spaces off both ends
---@param text string
---@return string
function Lang.Trim(text)
  return (text:gsub("^%s+", ""):gsub("%s+$", ""))
end

--- Say how many arguments a TSM function takes: "2", "3 to 4" or "1 or more"
local function GetArgumentCountText(allowedCounts)
  local leastCount, mostCount = allowedCounts[1], allowedCounts[2]
  if leastCount == mostCount then
    return tostring(leastCount)
  end

  if mostCount == math.huge then
    return leastCount .. " or more"
  end

  return leastCount .. " to " .. mostCount
end

--- Tokens

--- Get what one of a money unit is worth in copper: "g", "s" or "c"
local function GetUnitWorth(unit)
  if unit == "g" then
    return COPPER_PER_GOLD
  end

  if unit == "s" then
    return COPPER_PER_SILVER
  end

  return 1
end

--- Read money written one way at a place: where it ends and the copper, or nil when it isn't written that way
local function ReadMoneyShape(text, position, units)
  local cursor, total = position, 0
  for unitIndex, unit in ipairs(units) do
    local pattern = "^%s*(%d+)"
    if unitIndex == 1 then
      pattern = "^(%d+)"
    end

    local first, last, digits = text:find(pattern .. unit, cursor)
    if not first then
      return nil
    end

    total = total + tonumber(digits) * GetUnitWorth(unit)
    cursor = last + 1
  end

  -- A unit can't run on into a name: "1sold" isn't money
  if text:find("^%a", cursor) then
    return nil
  end

  return cursor - 1, total
end

--- Read money ("1g 50s 20c", "20c") at a place in the text: the text, where it ends and the copper, or nil
local function ReadMoney(text, position)
  local bestText, bestEnd, copper
  for _, units in ipairs(MONEY_SHAPES) do
    local moneyEnd, total = ReadMoneyShape(text, position, units)
    if moneyEnd and (not bestEnd or moneyEnd > bestEnd) then
      bestText, bestEnd, copper = text:sub(position, moneyEnd), moneyEnd, total
    end
  end

  return bestText, bestEnd, copper
end

--[[
  The token readers below start at a place in the text and give the token and where it ends, or nil, nil and why it
  isn't one
]]

--- Read a money or number token
local function ReadNumberToken(text, position)
  local money, moneyEnd, copper = ReadMoney(text, position)
  if money then
    return { kind = "money", value = copper, raw = (money:gsub("%s+", "")), position = position }, moneyEnd
  end

  local first, last = text:find("^%d*%.?%d+[eE]%-?%d+", position)
  if not first then
    first, last = text:find("^%d*%.?%d*", position)
  end

  local rawText = text:sub(first, last)
  if not tonumber(rawText) then
    return nil, nil, ('"%s" isn\'t a number'):format(rawText)
  end

  return { kind = "num", value = tonumber(rawText), raw = rawText, position = position }, last
end

--- Read a name token: a function, a source or an item
local function ReadNameToken(text, position)
  local first, last = text:find("^[ip]:[%d:%-]+", position)
  if not first then
    first, last = text:find("^item:[%d:%-]+", position)
  end

  if not first then
    first, last = text:find("^%a+", position)
  end

  local rawText = text:sub(first, last)
  return { kind = "id", value = rawText:lower(), raw = rawText:lower(), position = position }, last
end

--- Read whichever token starts at a place
local function ReadToken(text, position)
  local char = text:sub(position, position)
  if char:match("[%d%.]") then
    return ReadNumberToken(text, position)
  end

  if char:match("[%+%-%*/%%%^]") then
    return { kind = "op", value = char, raw = char, position = position }, position
  end

  if char == "(" or char == ")" or char == "," then
    return { kind = char, raw = char, position = position }, position
  end

  if char:match("%a") then
    return ReadNameToken(text, position)
  end

  return nil, nil, ('TSM doesn\'t allow "%s" here'):format(char)
end

--[[
  Split a TSM string into tokens, or get nil, a message and the position on anything TSM wouldn't take either
  A token: { kind = "num" / "money" / "id" / "op" / "(" / ")" / ",", value, raw, position }
]]
---@param text string|nil a TSM custom string
---@return table[]|nil tokens
---@return string|nil message
---@return number|nil position
function Lang.SplitTokens(text)
  text = (text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):lower() -- TSM lowercases it all too
  local tokens, position, length = {}, 1, #text
  while position <= length do
    if text:sub(position, position):match("%s") then
      position = position + 1
    else
      local token, tokenEnd, reason = ReadToken(text, position)
      if not token then
        return nil, reason, position
      end

      tokens[#tokens + 1] = token
      position = tokenEnd + 1
    end
  end

  return tokens
end

--- Parsing (TSM string -> tree)

--- Check whether a name is an item and not a source
local function IsItemParameter(name)
  return name == "baseitem" or name:match("^[ip]:[%d:%-]+$") ~= nil or name:match("^item:[%d:%-]+$") ~= nil
end

--[[
  The parser's readers take `parser`: { text = the string as given, tokens, index = the next token's }. An error is
  thrown as { message, position }, and Lang.Parse catches it
]]

local function PeekToken(parser)
  return parser.tokens[parser.index]
end

local function SkipToken(parser)
  parser.index = parser.index + 1
end

--- Stop parsing with a message, at a token's place or else just past the text's end
local function RaiseError(parser, message, token)
  local position = #parser.text + 1
  if token then
    position = token.position
  end

  error({ message = message, position = position }, 0)
end

local function RaiseMissingClose(parser, nameToken)
  RaiseError(parser, ("%s( is missing its )"):format(nameToken.value), nameToken)
end

local ReadExpression

--- Read a call's arguments, from after its "(" through its ")"
local function ReadArguments(parser, nameToken)
  local nextToken = PeekToken(parser)
  if nextToken and nextToken.kind == ")" then
    RaiseError(parser, ("%s() needs something inside"):format(nameToken.value), nextToken)
  end

  local arguments = {}
  while true do
    if not PeekToken(parser) then
      RaiseMissingClose(parser, nameToken)
    end

    arguments[#arguments + 1] = ReadExpression(parser, 1)
    local separator = PeekToken(parser)
    if not separator then
      RaiseMissingClose(parser, nameToken)
    end

    if separator.kind == ")" then
      SkipToken(parser)
      return arguments
    end

    if separator.kind ~= "," then
      RaiseError(parser, "expected , or )", separator)
    end

    SkipToken(parser)
  end
end

--- Stop on a call with too many or too few arguments
local function CheckArgumentCount(parser, nameToken, argumentCount)
  local name = nameToken.value
  local allowedCounts = Lang.FUNCTIONS[name]
  if allowedCounts and (argumentCount < allowedCounts[1] or argumentCount > allowedCounts[2]) then
    local message = ("%s() takes %s, not %d"):format(name, GetArgumentCountText(allowedCounts), argumentCount)
    RaiseError(parser, message, nameToken)
  elseif not allowedCounts and argumentCount ~= 1 then
    RaiseError(parser, ("%s() takes one item, like %s(i:123)"):format(name, name), nameToken)
  end
end

--- Read a name: a call when a "(" follows, else a source
local function ReadName(parser, token)
  SkipToken(parser)
  local nextToken = PeekToken(parser)
  if not (nextToken and nextToken.kind == "(") then
    return { kind = "var", value = token.value, raw = token.value, position = token.position }
  end

  SkipToken(parser)
  local node = { kind = "call", value = token.value, raw = token.value, position = token.position }
  node.args = ReadArguments(parser, token)
  CheckArgumentCount(parser, token, #node.args)
  return node
end

--- Read what's inside brackets
local function ReadBrackets(parser, openToken)
  SkipToken(parser)
  local innerNode = ReadExpression(parser, 1)
  if not PeekToken(parser) or PeekToken(parser).kind ~= ")" then
    RaiseError(parser, "a ( is missing its )", openToken)
  end

  SkipToken(parser)
  return innerNode
end

--- Read one value: a number, money, a source, a call, brackets, or one of those after a minus
local function ReadPrimary(parser)
  local token = PeekToken(parser)
  if not token then
    RaiseError(parser, "it ends too early")
  end

  if token.kind == "op" and token.value == "-" then
    SkipToken(parser)
    return { kind = "neg", arg = ReadPrimary(parser), position = token.position }
  end

  if token.kind == "num" or token.kind == "money" then
    SkipToken(parser)
    return { kind = token.kind, value = token.value, raw = token.raw, position = token.position }
  end

  if token.kind == "id" then
    return ReadName(parser, token)
  end

  if token.kind == "(" then
    return ReadBrackets(parser, token)
  end

  RaiseError(parser, ('didn\'t expect "%s" here'):format(token.raw), token)
end

--- Read values joined by operators that bind at least as strongly as minPrecedence
---@param parser table
---@param minPrecedence number
---@return table node
function ReadExpression(parser, minPrecedence)
  local left = ReadPrimary(parser)
  while true do
    local token = PeekToken(parser)
    if not token or token.kind ~= "op" or PRECEDENCE[token.value] < minPrecedence then
      return left
    end

    SkipToken(parser)
    local right = ReadExpression(parser, PRECEDENCE[token.value] + 1) -- left to right, like TSM
    left = { kind = "op", operator = token.value, left = left, right = right, position = token.position }
  end
end

--- Read the whole string as one expression, with nothing left over
local function ReadWholeTree(parser)
  local tree = ReadExpression(parser, 1)
  local extraToken = PeekToken(parser)
  if extraToken then
    RaiseError(parser, ('didn\'t expect "%s" here'):format(extraToken.raw), extraToken)
  end

  return tree
end

--- Read a TSM string into a tree, or get nil, a message and the position in the string
---@param text string a TSM custom string
---@return table|nil tree
---@return string|nil message
---@return number|nil position
function Lang.Parse(text)
  local tokens, tokenError, errorPosition = Lang.SplitTokens(text)
  if not tokens then
    return nil, tokenError, errorPosition
  end

  if #tokens == 0 then
    return nil, "it's empty", 1
  end

  local ok, result = pcall(ReadWholeTree, { text = text, tokens = tokens, index = 1 })
  if not ok then
    if type(result) == "table" then
      return nil, result.message, result.position
    end

    error(result, 0)
  end

  return result
end

--- TSM printer (tree -> TSM's one-line string, no spaces, fewest parentheses)

--- Write a tree's part, in brackets when the operator around it would take it apart. substitute: see Lang.WriteTSM
local function WriteNode(node, substitute, parentPrecedence, isRight)
  local kind = node.kind
  if kind == "num" or kind == "money" then
    return node.raw
  end

  if kind == "var" then
    local replacement = substitute and substitute(node.value)
    if replacement then
      return "(" .. replacement .. ")"
    end
    return node.value
  end

  if kind == "neg" then
    return "-" .. WriteNode(node.arg, substitute, NEGATION_PRECEDENCE)
  end

  if kind == "call" then
    local writtenArguments = {}
    for argumentIndex, argument in ipairs(node.args) do
      writtenArguments[argumentIndex] = WriteNode(argument, substitute, 0)
    end

    return node.value .. "(" .. table.concat(writtenArguments, ",") .. ")"
  end

  local precedence = PRECEDENCE[node.operator]
  local left = WriteNode(node.left, substitute, precedence, false)
  local text = left .. node.operator .. WriteNode(node.right, substitute, precedence, true)
  if precedence < parentPrecedence or (isRight and precedence == parentPrecedence) then
    text = "(" .. text .. ")"
  end

  return text
end

--- Write a tree as TSM's one-line string. substitute(name) can put other text in a source's place (an unsaved edit)
---@param node table a tree (Lang.Parse)
---@param substitute (fun(name: string): string|nil)|nil
---@return string
function Lang.WriteTSM(node, substitute)
  return WriteNode(node, substitute, 0, false)
end

--- Comparing and reading trees

--- Check whether two trees are the same
---@param a table a tree
---@param b table another tree
---@return boolean
function Lang.IsSameTree(a, b)
  if a.kind ~= b.kind or a.value ~= b.value or a.operator ~= b.operator then
    return false
  end

  if a.kind == "op" then
    return Lang.IsSameTree(a.left, b.left) and Lang.IsSameTree(a.right, b.right)
  end

  if a.kind == "neg" then
    return Lang.IsSameTree(a.arg, b.arg)
  end

  if a.kind == "call" then
    if #a.args ~= #b.args then
      return false
    end

    for argumentIndex = 1, #a.args do
      if not Lang.IsSameTree(a.args[argumentIndex], b.args[argumentIndex]) then
        return false
      end
    end
  end

  return true
end

--- List every source name a tree reads, as a set. names = a set to add them to
---@param node table a tree
---@param names table<string, boolean>|nil a set to add to
---@return table<string, boolean>
function Lang.CollectNames(node, names)
  names = names or {}

  local kind = node.kind
  if kind == "var" and not IsItemParameter(node.value) then
    names[node.value] = true
  elseif kind == "op" then
    Lang.CollectNames(node.left, names)
    Lang.CollectNames(node.right, names)
  elseif kind == "neg" then
    Lang.CollectNames(node.arg, names)
  elseif kind == "call" then
    -- Any other name is a source with an item argument
    if not Lang.FUNCTIONS[node.value] then
      names[node.value] = true
    end

    for argumentIndex, argument in ipairs(node.args) do
      -- convert's second argument is an item, not a source
      if not (node.value == "convert" and argumentIndex == 2) then
        Lang.CollectNames(argument, names)
      end
    end
  end

  return names
end

--- Rewrite a tree to compare it, never to print it: check(a, x, y) -> ifgt(a, 0, x, y), n%x -> (n / 100) * x
---@param node table a tree
---@return table
function Lang.Normalize(node)
  local kind = node.kind
  if kind == "neg" then
    return { kind = "neg", arg = Lang.Normalize(node.arg) }
  end

  if kind == "op" then
    local left, right = Lang.Normalize(node.left), Lang.Normalize(node.right)
    if node.operator == "%" and left.kind == "num" then
      local fraction = { kind = "num", value = left.value / 100, raw = "" }
      return { kind = "op", operator = "*", left = fraction, right = right }
    end

    return { kind = "op", operator = node.operator, left = left, right = right }
  end

  if kind == "call" then
    local arguments = {}
    for argumentIndex, argument in ipairs(node.args) do
      arguments[argumentIndex] = Lang.Normalize(argument)
    end

    if node.value == "check" then
      local zero = { kind = "num", value = 0, raw = "0" }
      return { kind = "call", value = "ifgt", args = { arguments[1], zero, arguments[2], arguments[3] } }
    end

    return { kind = "call", value = node.value, args = arguments }
  end

  return { kind = kind, value = node.value, raw = node.raw }
end

-- What RTItemFlags' Python.lua and Compile.lua and the core's Eval.lua take from this file
Lang.parts = {
  GetArgumentCountText = GetArgumentCountText,
  IsItemParameter = IsItemParameter,
  ReadMoney = ReadMoney,
  negationPrecedence = NEGATION_PRECEDENCE,
  copperPerSilver = COPPER_PER_SILVER,
  copperPerGold = COPPER_PER_GOLD,
}
