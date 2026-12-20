-- RoboToolsCore, back end: the logic's language, TSM's own custom-string syntax. Pure Lua (no game calls), so it's
-- tested offline. The core's formulas are written in it (Logic/Formulas.lua), worked out by Logic/Eval.lua and
-- written for TSM by Logic/Generate.lua; the Flag Editor shows and reads it as Python (RTItemFlags/Python.lua,
-- RTItemFlags/Compile.lua).
--   TSM custom source string  <->  syntax tree
-- The grammar follows TSM 4.15's own (LibTSMTypes CustomString): numbers, money (1g50s20c), source names,
-- item arguments (i:123, item:123, baseitem), functions, + - * / % ^ (in that order of strength, left to
-- right; "90%x" means 90 / 100 * x), and a leading minus. Color codes and spaces are ignored.
--
-- Tree nodes: { kind = "num" / "money" / "var" / "call" / "op" / "neg", raw (the text as written),
--   value (copper for money, the number for num, the name for var / call), operator, left, right, args, arg,
--   position (where it starts in the string) }

local _, ns = ...
local Core = ns.Core
Core.Logic = Core.Logic or {}
local Lang = {}
Core.Logic.Lang = Lang

-- Functions TSM knows, with the argument counts it allows (anything else used as a function is a price
-- source with one item argument, like dbmarket(i:123))
Lang.FUNCTIONS = {
  check = { 2, 3 }, iflte = { 3, 4 }, iflt = { 3, 4 }, ifgte = { 3, 4 }, ifgt = { 3, 4 }, ifeq = { 3, 4 },
  round = { 1, 2 }, roundup = { 1, 2 }, rounddown = { 1, 2 }, min = { 1, math.huge }, max = { 1, math.huge },
  avg = { 1, math.huge }, first = { 1, math.huge }, convert = { 1, 2 },
}
-- Comparisons: TSM name -> the operator it tests
Lang.COMPARE = { iflte = "<=", iflt = "<", ifgte = ">=", ifgt = ">", ifeq = "==" }
-- A variable: a custom source whose name starts with this ("uvarsaleratemin"). Every assignment in a cell becomes
-- one, and a cell shows it without the prefix where that can't be mistaken for something else.
Lang.UVAR_PREFIX = "uvar"

-- Whether a name is a variable (it starts with the prefix)
---@param name string|nil a source name
---@return boolean
function Lang.IsUvar(name)
  return type(name) == "string" and name:sub(1, #Lang.UVAR_PREFIX) == Lang.UVAR_PREFIX
end

-- Whether a name is one TSM takes for a custom source: lowercase letters a to z only. The one home of that rule:
-- the cell's names (Lang.TSMName) and every write into TSM (TSM.SetCustomSource, TSM.CanWriteCustomSources) ask it.
---@param name any
---@return boolean
function Lang.IsTSMName(name)
  return type(name) == "string" and name:match("^[a-z]+$") ~= nil
end

-- A name as a player types it, as a TSM name: lowercase letters only (underscores dropped). nil + why when it
-- can't be one.
---@param name string the name as typed
---@return string|nil tsmName
---@return string|nil why
function Lang.TSMName(name)
  local tsmName = name:lower():gsub("_", "")
  if not Lang.IsTSMName(tsmName) then
    return nil, ("\"%s\": TSM names can only use letters (a-z)"):format(name)
  end
  return tsmName
end

-- The uvar a cell assignment makes: "saleratemin" -> "uvarsaleratemin" (already "uvar..." stays)
---@param name string the name as typed
---@return string|nil uvarName
---@return string|nil why
function Lang.UvarName(name)
  local tsmName, why = Lang.TSMName(name)
  if not tsmName then return nil, why end
  if not Lang.IsUvar(tsmName) then tsmName = Lang.UVAR_PREFIX .. tsmName end
  return tsmName
end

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
---@param text string|nil a TSM custom string
---@return table[]|nil tokens
---@return string|nil message
---@return number|nil position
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

-- tree, or nil + message + position (character in the string)
---@param text string a TSM custom string
---@return table|nil tree
---@return string|nil message
---@return number|nil position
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
---@param node table a tree (Lang.Parse)
---@param substitute (fun(name: string): string|nil)|nil
---@return string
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
---@param a table a tree
---@param b table another tree
---@return boolean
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
---@param node table a tree
---@param names table<string, boolean>|nil a set to add to
---@return table<string, boolean>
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

-- Normal form for comparing trees: check(a, x, y) -> ifgt(a, 0, x, y), n%x -> (n / 100) * x
---@param node table a tree
---@return table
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

Lang.Trim = Trim

-- What the Flag Editor's two language files (RTItemFlags/Python.lua, the Python view; RTItemFlags/Compile.lua, reading
-- Python back) and the core's evaluator and generator take from this one; each lists what it uses at its top, under
-- these names
Lang.parts = {
  ArgumentCountText = ArgumentCountText, IsItemParam = IsItemParam, Money = Money,
  negationPrecedence = NEGATION_PRECEDENCE, COPPER_PER_SILVER = COPPER_PER_SILVER, COPPER_PER_GOLD = COPPER_PER_GOLD,
}
