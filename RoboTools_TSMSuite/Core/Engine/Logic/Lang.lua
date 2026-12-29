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

-- How strongly each operator binds. Higher goes first
local PRECEDENCE = { ["+"] = 1, ["-"] = 1, ["*"] = 2, ["/"] = 2, ["%"] = 2, ["^"] = 3 }
local NEGATION_PRECEDENCE = 4 -- a leading minus binds tighter than any of them
local COPPER_PER_SILVER, COPPER_PER_GOLD = 100, 10000

local function Trim(text)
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

-- Every way to write money, the longest first
local MONEY_SHAPES = { { "g", "s", "c" }, { "g", "s" }, { "g", "c" }, { "g" }, { "s", "c" }, { "s" }, { "c" } }

--- Read money ("1g 50s 20c", "20c") at a place in the text: the text, where it ends and the copper, or nil
local function ReadMoney(text, position)
  local bestText, bestEnd, copper
  for _, units in ipairs(MONEY_SHAPES) do
    local cursor, total, isMatch = position, 0, true
    for unitIndex, unit in ipairs(units) do
      local first, last, digits = text:find((unitIndex == 1 and "^(%d+)" or "^%s*(%d+)") .. unit, cursor)
      if not first then
        isMatch = false
        break
      end

      total = total + tonumber(digits) * (unit == "g" and COPPER_PER_GOLD or unit == "s" and COPPER_PER_SILVER or 1)
      cursor = last + 1
    end

    -- A unit can't run on into a name: "1sold" isn't money
    if isMatch and not text:find("^%a", cursor) and (not bestEnd or cursor - 1 > bestEnd) then
      bestText, bestEnd, copper = text:sub(position, cursor - 1), cursor - 1, total
    end
  end

  return bestText, bestEnd, copper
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
    local char = text:sub(position, position)
    if char:match("%s") then
      position = position + 1
    elseif char:match("[%d%.]") then
      local money, moneyEnd, copper = ReadMoney(text, position)
      if money then
        tokens[#tokens + 1] = { kind = "money", value = copper, raw = (money:gsub("%s+", "")), position = position }
        position = moneyEnd + 1
      else
        local first, last = text:find("^%d*%.?%d+[eE]%-?%d+", position)
        if not first then
          first, last = text:find("^%d*%.?%d*", position)
        end

        local rawText = text:sub(first, last)
        if not tonumber(rawText) then
          return nil, ('"%s" isn\'t a number'):format(rawText), position
        end

        tokens[#tokens + 1] = { kind = "num", value = tonumber(rawText), raw = rawText, position = position }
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
      if not first then
        first, last = text:find("^item:[%d:%-]+", position)
      end

      if not first then
        first, last = text:find("^%a+", position)
      end

      local rawText = text:sub(first, last)
      tokens[#tokens + 1] = { kind = "id", value = rawText:lower(), raw = rawText:lower(), position = position }
      position = last + 1
    else
      return nil, ('TSM doesn\'t allow "%s" here'):format(char), position
    end
  end

  return tokens
end

--- Parsing (TSM string -> tree)

--- Check whether a name is an item and not a source
local function IsItemParam(name)
  return name == "baseitem" or name:match("^[ip]:[%d:%-]+$") ~= nil or name:match("^item:[%d:%-]+$") ~= nil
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

  local index = 1
  local function PeekToken() return tokens[index] end
  local function RaiseError(message, token)
    error({ message = message, position = token and token.position or (#text + 1) }, 0)
  end

  local ReadExpression
  local function ReadPrimary()
    local token = PeekToken()
    if not token then
      RaiseError("it ends too early")
    end

    if token.kind == "op" and token.value == "-" then
      index = index + 1
      return { kind = "neg", arg = ReadPrimary(), position = token.position }
    elseif token.kind == "num" or token.kind == "money" then
      index = index + 1
      return { kind = token.kind, value = token.value, raw = token.raw, position = token.position }
    elseif token.kind == "id" then
      index = index + 1
      local nextToken = PeekToken()
      if nextToken and nextToken.kind == "(" then
        index = index + 1
        local node = { kind = "call", value = token.value, raw = token.value, args = {}, position = token.position }
        if PeekToken() and PeekToken().kind == ")" then
          RaiseError(("%s() needs something inside"):format(token.value), PeekToken())
        end

        while true do
          if not PeekToken() then
            RaiseError(("%s( is missing its )"):format(token.value), token)
          end

          node.args[#node.args + 1] = ReadExpression(1)
          local separator = PeekToken()
          if not separator then
            RaiseError(("%s( is missing its )"):format(token.value), token)
          end

          if separator.kind == ")" then
            index = index + 1
            break
          end

          if separator.kind ~= "," then
            RaiseError("expected , or )", separator)
          end

          index = index + 1
        end

        local allowedCounts = Lang.FUNCTIONS[token.value]
        local argumentCount = #node.args
        if allowedCounts and (argumentCount < allowedCounts[1] or argumentCount > allowedCounts[2]) then
          RaiseError(
            ("%s() takes %s, not %d"):format(token.value, GetArgumentCountText(allowedCounts), argumentCount),
            token
          )
        elseif not allowedCounts and argumentCount ~= 1 then
          RaiseError(("%s() takes one item, like %s(i:123)"):format(token.value, token.value), token)
        end

        return node
      end

      return { kind = "var", value = token.value, raw = token.value, position = token.position }
    elseif token.kind == "(" then
      index = index + 1
      local innerNode = ReadExpression(1)
      if not PeekToken() or PeekToken().kind ~= ")" then
        RaiseError("a ( is missing its )", token)
      end

      index = index + 1
      return innerNode
    end

    RaiseError(('didn\'t expect "%s" here'):format(token.raw), token)
  end

  function ReadExpression(minPrecedence)
    local left = ReadPrimary()
    while true do
      local token = PeekToken()
      if not token or token.kind ~= "op" or PRECEDENCE[token.value] < minPrecedence then
        break
      end

      index = index + 1
      local right = ReadExpression(PRECEDENCE[token.value] + 1) -- left to right, like TSM
      left = { kind = "op", operator = token.value, left = left, right = right, position = token.position }
    end

    return left
  end

  local ok, result = pcall(function()
    local tree = ReadExpression(1)
    if PeekToken() then
      RaiseError(('didn\'t expect "%s" here'):format(PeekToken().raw), PeekToken())
    end
    return tree
  end)

  if not ok then
    if type(result) == "table" then
      return nil, result.message, result.position
    end

    error(result, 0)
  end

  return result
end

--- TSM printer (tree -> TSM's one-line string, no spaces, fewest parentheses)

--- Write a tree as TSM's one-line string. substitute(name) can put other text in a source's place (an unsaved edit)
---@param node table a tree (Lang.Parse)
---@param substitute (fun(name: string): string|nil)|nil
---@return string
function Lang.WriteTSM(node, substitute)
  local function Print(part, parentPrecedence, isRight)
    local kind = part.kind
    if kind == "num" or kind == "money" then
      return part.raw
    end

    if kind == "var" then
      local replacement = substitute and substitute(part.value)
      return replacement and ("(" .. replacement .. ")") or part.value
    end

    if kind == "neg" then
      return "-" .. Print(part.arg, NEGATION_PRECEDENCE)
    end

    if kind == "call" then
      local printedArguments = {}
      for argIndex, argument in ipairs(part.args) do
        printedArguments[argIndex] = Print(argument, 0)
      end

      return part.value .. "(" .. table.concat(printedArguments, ",") .. ")"
    end

    local precedence = PRECEDENCE[part.operator]
    local text = Print(part.left, precedence, false) .. part.operator .. Print(part.right, precedence, true)
    if precedence < parentPrecedence or (isRight and precedence == parentPrecedence) then
      text = "(" .. text .. ")"
    end

    return text
  end

  return Print(node, 0, false)
end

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

    for argIndex = 1, #a.args do
      if not Lang.IsSameTree(a.args[argIndex], b.args[argIndex]) then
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
  if kind == "var" and not IsItemParam(node.value) then
    names[node.value] = true
  end

  if kind == "op" then
    Lang.CollectNames(node.left, names)
    Lang.CollectNames(node.right, names)
  end

  if kind == "neg" then
    Lang.CollectNames(node.arg, names)
  end

  if kind == "call" then
    -- Any other name is a source with an item argument
    if not Lang.FUNCTIONS[node.value] then
      names[node.value] = true
    end

    for argIndex, argument in ipairs(node.args) do
      -- convert's second argument is an item, not a source
      if not (node.value == "convert" and argIndex == 2) then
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
    local args = {}
    for argIndex, argument in ipairs(node.args) do
      args[argIndex] = Lang.Normalize(argument)
    end

    if node.value == "check" then
      local zero = { kind = "num", value = 0, raw = "0" }
      return { kind = "call", value = "ifgt", args = { args[1], zero, args[2], args[3] } }
    end

    return { kind = "call", value = node.value, args = args }
  end

  return { kind = kind, value = node.value, raw = node.raw }
end

Lang.Trim = Trim

-- What RTItemFlags' Python.lua and Compile.lua and the core's Eval.lua take from this file
Lang.parts = {
  GetArgumentCountText = GetArgumentCountText,
  IsItemParam = IsItemParam,
  ReadMoney = ReadMoney,
  negationPrecedence = NEGATION_PRECEDENCE,
  COPPER_PER_SILVER = COPPER_PER_SILVER,
  COPPER_PER_GOLD = COPPER_PER_GOLD,
}
