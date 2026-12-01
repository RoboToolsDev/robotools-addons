-- Source Editor: the language layer. Pure Lua (no game calls), so it's tested offline.
--   TSM custom source string  <->  syntax tree  <->  a language (Python first; more can plug in later)
-- The grammar follows TSM 4.15's own (LibTSMTypes CustomString): numbers, money (1g50s20c), source names,
-- item arguments (i:123, item:123, baseitem), functions, + - * / % ^ (in that order of strength, left to
-- right; "90%x" means 90 / 100 * x), and a leading minus. Color codes and spaces are ignored.
--
-- Tree nodes: { kind = "num" / "money" / "var" / "call" / "op" / "neg", raw (the text as written),
--   value (copper for money, the number for num, the name for var / call), op, left, right, args, arg, pos }

local _, ns = ...
local Lang = {}
ns.SourceLang = Lang

-- Functions TSM knows, with the argument counts it allows (anything else used as a function is a price
-- source with one item argument, like dbmarket(i:123))
Lang.FUNCTIONS = {
  check = { 2, 3 }, iflte = { 3, 4 }, iflt = { 3, 4 }, ifgte = { 3, 4 }, ifgt = { 3, 4 }, ifeq = { 3, 4 },
  round = { 1, 2 }, roundup = { 1, 2 }, rounddown = { 1, 2 }, min = { 1, math.huge }, max = { 1, math.huge },
  avg = { 1, math.huge }, first = { 1, math.huge }, convert = { 1, 2 },
}
-- Comparisons: TSM name -> the operator it tests
Lang.COMPARE = { iflte = "<=", iflt = "<", ifgte = ">=", ifgt = ">", ifeq = "==" }
local PREC = { ["+"] = 1, ["-"] = 1, ["*"] = 2, ["/"] = 2, ["%"] = 2, ["^"] = 3 }

local function Trim(s)
  return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

-- ============================================================================
-- Tokens
-- ============================================================================

-- Money like 1g, 1g50s, 1g 50s 20c, 50s20c, 20c: returns the text and the copper value, or nil
local function Money(text, pos)
  local best, bestEnd, copper
  for _, units in ipairs({ { "g", "s", "c" }, { "g", "s" }, { "g", "c" }, { "g" }, { "s", "c" }, { "s" }, { "c" } }) do
    local p, total, ok = pos, 0, true
    for i, unit in ipairs(units) do
      local s, e, digits = text:find((i == 1 and "^(%d+)" or "^%s*(%d+)") .. unit, p)
      if not s then ok = false break end
      total = total + tonumber(digits) * (unit == "g" and 10000 or unit == "s" and 100 or 1)
      p = e + 1
    end
    -- a unit letter must not run on into a name (e.g. "1sold" isn't money)
    if ok and not text:find("^%a", p) and (not bestEnd or p - 1 > bestEnd) then
      best, bestEnd, copper = text:sub(pos, p - 1), p - 1, total
    end
  end
  return best, bestEnd, copper
end

-- Splits a TSM string into tokens: { t = "num" / "money" / "id" / "op" / "(" / ")" / ",", v, raw, pos }.
-- Returns nil + message + position on anything TSM wouldn't accept either.
function Lang.Tokenize(text)
  text = (text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):lower() -- TSM lowercases it all too
  local tokens, pos, len = {}, 1, #text
  while pos <= len do
    local c = text:sub(pos, pos)
    if c:match("%s") then
      pos = pos + 1
    elseif c:match("[%d%.]") then
      local money, moneyEnd, copper = Money(text, pos)
      if money then
        tokens[#tokens + 1] = { t = "money", v = copper, raw = (money:gsub("%s+", "")), pos = pos }
        pos = moneyEnd + 1
      else
        local s, e = text:find("^%d*%.?%d+[eE]%-?%d+", pos)
        if not s then s, e = text:find("^%d*%.?%d*", pos) end
        local raw = text:sub(s, e)
        if not tonumber(raw) then return nil, ("\"%s\" isn't a number"):format(raw), pos end
        tokens[#tokens + 1] = { t = "num", v = tonumber(raw), raw = raw, pos = pos }
        pos = e + 1
      end
    elseif c:match("[%+%-%*/%%%^]") then
      tokens[#tokens + 1] = { t = "op", v = c, raw = c, pos = pos }
      pos = pos + 1
    elseif c == "(" or c == ")" or c == "," then
      tokens[#tokens + 1] = { t = c, raw = c, pos = pos }
      pos = pos + 1
    elseif c:match("%a") then
      local s, e = text:find("^[ip]:[%d:%-]+", pos)
      if not s then s, e = text:find("^item:[%d:%-]+", pos) end
      if not s then s, e = text:find("^%a+", pos) end
      local raw = text:sub(s, e)
      tokens[#tokens + 1] = { t = "id", v = raw:lower(), raw = raw:lower(), pos = pos }
      pos = e + 1
    else
      return nil, ("TSM doesn't allow \"%s\" here"):format(c), pos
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
  local tokens, err, errPos = Lang.Tokenize(text)
  if not tokens then return nil, err, errPos end
  if #tokens == 0 then return nil, "it's empty", 1 end
  local i = 1
  local function Peek() return tokens[i] end
  local function Fail(msg, tok) error({ msg = msg, pos = tok and tok.pos or (#text + 1) }, 0) end
  local Expr
  local function Primary()
    local tok = Peek()
    if not tok then Fail("it ends too early") end
    if tok.t == "op" and tok.v == "-" then
      i = i + 1
      return { kind = "neg", arg = Primary(), pos = tok.pos }
    elseif tok.t == "num" or tok.t == "money" then
      i = i + 1
      return { kind = tok.t, value = tok.v, raw = tok.raw, pos = tok.pos }
    elseif tok.t == "id" then
      i = i + 1
      local nextTok = Peek()
      if nextTok and nextTok.t == "(" then
        i = i + 1
        local node = { kind = "call", value = tok.v, raw = tok.v, args = {}, pos = tok.pos }
        if Peek() and Peek().t == ")" then Fail(("%s() needs something inside"):format(tok.v), Peek()) end
        while true do
          if not Peek() then Fail(("%s( is missing its )"):format(tok.v), tok) end
          node.args[#node.args + 1] = Expr(1)
          local sep = Peek()
          if not sep then Fail(("%s( is missing its )"):format(tok.v), tok) end
          if sep.t == ")" then i = i + 1 break end
          if sep.t ~= "," then Fail("expected , or )", sep) end
          i = i + 1
        end
        local info = Lang.FUNCTIONS[tok.v]
        local n = #node.args
        if info and (n < info[1] or n > info[2]) then
          Fail(("%s() takes %s, not %d"):format(tok.v, info[1] == info[2] and info[1] or
            (info[2] == math.huge and (info[1] .. " or more") or (info[1] .. " to " .. info[2])), n), tok)
        elseif not info and n ~= 1 then
          Fail(("%s() takes one item, like %s(i:123)"):format(tok.v, tok.v), tok)
        end
        return node
      end
      return { kind = "var", value = tok.v, raw = tok.v, pos = tok.pos }
    elseif tok.t == "(" then
      i = i + 1
      local inner = Expr(1)
      if not Peek() or Peek().t ~= ")" then Fail("a ( is missing its )", tok) end
      i = i + 1
      return inner
    end
    Fail(("didn't expect \"%s\" here"):format(tok.raw), tok)
  end
  function Expr(minPrec)
    local left = Primary()
    while true do
      local tok = Peek()
      if not tok or tok.t ~= "op" or PREC[tok.v] < minPrec then break end
      i = i + 1
      local right = Expr(PREC[tok.v] + 1) -- left to right, like TSM
      left = { kind = "op", op = tok.v, left = left, right = right, pos = tok.pos }
    end
    return left
  end
  local ok, result = pcall(function()
    local tree = Expr(1)
    if Peek() then Fail(("didn't expect \"%s\" here"):format(Peek().raw), Peek()) end
    return tree
  end)
  if not ok then
    if type(result) == "table" then return nil, result.msg, result.pos end
    error(result, 0)
  end
  return result
end

-- ============================================================================
-- TSM printer (tree -> TSM's one-line string, no spaces, fewest parentheses)
-- ============================================================================

-- subst(name) may return a replacement string for a source name (Source Editor's unsaved uvar edits)
function Lang.ToTSM(node, subst)
  local function P(n, parentPrec, isRight)
    local k = n.kind
    if k == "num" or k == "money" then return n.raw end
    if k == "var" then
      local r = subst and subst(n.value)
      return r and ("(" .. r .. ")") or n.value
    end
    if k == "neg" then
      local inner = P(n.arg, 4)
      return "-" .. inner
    end
    if k == "call" then
      local parts = {}
      for j, a in ipairs(n.args) do parts[j] = P(a, 0) end
      return n.value .. "(" .. table.concat(parts, ",") .. ")"
    end
    local prec = PREC[n.op]
    local s = P(n.left, prec, false) .. n.op .. P(n.right, prec, true)
    if prec < parentPrec or (isRight and prec == parentPrec) then s = "(" .. s .. ")" end
    return s
  end
  return P(node, 0, false)
end

-- Same tree? (for round-trip tests and "did the source change")
function Lang.Same(a, b)
  if a.kind ~= b.kind or a.value ~= b.value or a.op ~= b.op then return false end
  if a.kind == "op" then return Lang.Same(a.left, b.left) and Lang.Same(a.right, b.right) end
  if a.kind == "neg" then return Lang.Same(a.arg, b.arg) end
  if a.kind == "call" then
    if #a.args ~= #b.args then return false end
    for j = 1, #a.args do
      if not Lang.Same(a.args[j], b.args[j]) then return false end
    end
  end
  return true
end

-- Every source name the tree reads (not item arguments), as a set
function Lang.Names(node, out)
  out = out or {}
  local k = node.kind
  if k == "var" and not IsItemParam(node.value) then out[node.value] = true end
  if k == "op" then Lang.Names(node.left, out) Lang.Names(node.right, out) end
  if k == "neg" then Lang.Names(node.arg, out) end
  if k == "call" then
    if not Lang.FUNCTIONS[node.value] then out[node.value] = true end -- a source with an item argument
    for j, a in ipairs(node.args) do
      if not (node.value == "convert" and j == 2) then Lang.Names(a, out) end
    end
  end
  return out
end

-- ============================================================================
-- Python view (tree -> lines). Conditions read as Python: ifgte(a, b, x, y) is "x if a >= b else y",
-- check(a, x, y) is "x if a > 0 else y". TSM's money literals stay (1c); 90%x shows as 0.9 * x.
-- ============================================================================

local Python = { name = "Python", width = 72 }
Lang.Python = Python

-- The comparison chain of an if-function: { { left, op, right, value }, ... }, else node (or nil)
-- ifgte(a, b1, x1, b2, x2, ..., z): a >= b1 -> x1, a >= b2 -> x2, else z (TSM's collapsed form)
function Lang.Chain(node)
  local name = node.value
  local args = node.args
  if name == "check" then
    return { { left = args[1], op = ">", right = { kind = "num", value = 0, raw = "0" }, value = args[2] } }, args[3]
  end
  local op = Lang.COMPARE[name]
  local segs = { { left = args[1], op = op, right = args[2], value = args[3] } }
  local j = 4
  while args[j + 1] do
    segs[#segs + 1] = { left = args[1], op = op, right = args[j], value = args[j + 1] }
    j = j + 2
  end
  return segs, args[j]
end

local function IsIf(node)
  return node.kind == "call" and (Lang.COMPARE[node.value] ~= nil or node.value == "check")
end
Lang.IsIf = IsIf

local function Num(raw)
  local s = ("%.6f"):format(raw):gsub("0+$", ""):gsub("%.$", "")
  return s
end

-- Python operator strength: a conditional is weakest, then + -, then * / (percent becomes * or / 100 *), then **
local PY_PREC = { ["+"] = 1, ["-"] = 1, ["*"] = 2, ["/"] = 2, ["%"] = 2, ["^"] = 3 }

-- Python.rename(name) -> the name to show (the notebook shows uvars without their "uvar" prefix); nil = as is
Python.rename = nil
local function ShowName(name)
  return Python.rename and Python.rename(name) or name
end

-- One-line Python text for a node. ctx = "if" (a part of a condition), "cond" (compared in an if), or nil;
-- prec / side = the operator it sits under, for the fewest parentheses
function Python.Inline(node, ctx, prec, side)
  local k = node.kind
  if k == "num" or k == "money" then return node.raw end
  if k == "var" then return IsItemParam(node.value) and ('"' .. node.value .. '"') or ShowName(node.value) end
  if k == "neg" then
    return "-" .. Python.Inline(node.arg, "op", 4, "right")
  end
  if k == "op" then
    local p = PY_PREC[node.op]
    local s
    if node.op == "%" then
      if node.left.kind == "num" then
        s = Num(node.left.value / 100) .. " * " .. Python.Inline(node.right, "op", 2, "right")
      else
        s = Python.Inline(node.left, "op", 2, "left") .. " / 100 * " .. Python.Inline(node.right, "op", 2, "right")
      end
    else
      local op = node.op == "^" and "**" or node.op
      s = Python.Inline(node.left, "op", p, "left") .. " " .. op .. " " .. Python.Inline(node.right, "op", p, "right")
    end
    -- TSM works left to right at every level; Python's ** goes right to left, so its left side needs them
    local needs = prec and (p < prec or (p == prec and (side == "right" or (node.op == "^" and side == "left"))))
    return needs and ("(" .. s .. ")") or s
  end
  if IsIf(node) then
    local segs, elseNode = Lang.Chain(node)
    local parts = {}
    for _, seg in ipairs(segs) do
      parts[#parts + 1] = ("%s if %s %s %s else"):format(Python.Inline(seg.value, "if"), Python.Inline(seg.left, "cond"),
        seg.op, Python.Inline(seg.right, "cond"))
    end
    local s = table.concat(parts, " ") .. " " .. (elseNode and Python.Inline(elseNode, "if") or "None")
    return (prec or ctx == "if" or ctx == "cond") and ("(" .. s .. ")") or s
  end
  local args = {}
  for j, a in ipairs(node.args) do args[j] = Python.Inline(a) end
  return node.value .. "(" .. table.concat(args, ", ") .. ")"
end

-- The node as lines: { text, depth, node (whose value shows on the line), cond (a comparison segment),
-- guards = { { node = if/first node, branch = n }, ... } (the line only counts when those branches are taken) }
-- Second return: chains[ifNode] = every comparison segment shown under that node, flattened chains included,
-- in branch order (branch n = segment n; the else is #segments + 1)
function Python.Lines(root)
  local lines, chains = {}, {}
  local function Add(text, depth, node, guards, cond)
    lines[#lines + 1] = { text = text, depth = depth, node = node, guards = guards, cond = cond }
    return lines[#lines]
  end
  local function With(guards, g)
    local out = {}
    for j, x in ipairs(guards) do out[j] = x end
    out[#out + 1] = g
    return out
  end
  local Emit
  -- ctx = "if" for a condition's value: a condition there needs its own parentheses, or Python would read
  -- "x if a else None if b else None" differently than TSM means it
  function Emit(node, depth, prefix, suffix, guards, ctx)
    local inline = prefix .. Python.Inline(node, ctx) .. suffix
    if #inline + depth * 2 <= Python.width or (node.kind ~= "call" and node.kind ~= "op") then
      Add(inline, depth, node, guards)
      return
    end
    if IsIf(node) then
      Add(prefix .. "(", depth, node, guards)
      local current, branch = node, 0
      local fits = function(n, extra) return #Python.Inline(n) + #extra + (depth + 1) * 2 <= Python.width end
      local all = {}
      chains[node] = all
      while true do
        local segs, elseNode = Lang.Chain(current)
        for j, seg in ipairs(segs) do
          all[#all + 1] = seg
          branch = branch + 1
          Emit(seg.value, depth + 1, "", "", With(guards, { node = node, branch = branch }), "if")
          Add(("if %s %s %s"):format(Python.Inline(seg.left, "cond"), seg.op, Python.Inline(seg.right, "cond")),
            depth + 1, nil, guards, { seg = seg, owner = node, branch = branch })
          if j < #segs then Add("else", depth + 1, nil, guards) end
        end
        if elseNode and IsIf(elseNode) and not fits(elseNode, "else ") then
          Add("else", depth + 1, nil, guards)
          current = elseNode -- flatten "else x if ... else ..." chains
        else
          branch = branch + 1
          local g = With(guards, { node = node, branch = branch, isElse = true })
          if not elseNode then
            Add("else None", depth + 1, nil, g)
          elseif fits(elseNode, "else ") then
            Add("else " .. Python.Inline(elseNode), depth + 1, elseNode, g)
          else
            Add("else", depth + 1, nil, guards)
            Emit(elseNode, depth + 1, "", "", g)
          end
          break
        end
      end
      Add(")" .. suffix, depth, nil, guards)
    elseif node.kind == "call" then
      Add(prefix .. node.value .. "(", depth, node, guards)
      for j, a in ipairs(node.args) do
        local g = node.value == "first" and With(guards, { node = node, branch = j }) or guards
        Emit(a, depth + 1, "", j < #node.args and "," or "", g)
      end
      Add(")" .. suffix, depth, nil, guards)
    else -- a long math expression: one side per line
      Add(prefix .. "(", depth, node, guards)
      local op = node.op == "^" and "**" or node.op
      if node.op == "%" then
        Emit(node.left, depth + 1, "", "", guards)
        Emit(node.right, depth + 1, "/ 100 * ", "", guards)
      else
        Emit(node.left, depth + 1, "", "", guards)
        Emit(node.right, depth + 1, op .. " ", "", guards)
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

local PY_COMPARE = { [">="] = "ifgte", [">"] = "ifgt", ["<="] = "iflte", ["<"] = "iflt", ["=="] = "ifeq" }

-- Python names as TSM names: lowercase letters only (underscores dropped). nil + why when it can't be one.
function Lang.TSMName(name)
  local n = name:lower():gsub("_", "")
  if not n:match("^[a-z]+$") then
    return nil, ("\"%s\": TSM names can only use letters (a-z)"):format(name)
  end
  return n
end

-- The uvar a cell assignment makes: "saleratemin" -> "uvarsaleratemin" (already "uvar..." stays)
function Lang.UvarName(name)
  local n, why = Lang.TSMName(name)
  if not n then return nil, why end
  if n:sub(1, 4) ~= "uvar" then n = "uvar" .. n end
  return n
end

local function PyTokens(text)
  local tokens, pos, line, depth, len = {}, 1, 1, 0, #text
  local function Add(t, v, raw) tokens[#tokens + 1] = { t = t, v = v, raw = raw or v, line = line } end
  local function Fail(msg) error({ msg = msg, line = line }, 0) end
  while pos <= len do
    local c = text:sub(pos, pos)
    if c == "\n" then
      if depth == 0 then Add("nl", "\n") end
      line, pos = line + 1, pos + 1
    elseif c:match("%s") then
      pos = pos + 1
    elseif c == "#" then
      local e = text:find("\n", pos, true) or (len + 1)
      pos = e
    elseif c == "\\" and text:sub(pos + 1, pos + 1) == "\n" then
      line, pos = line + 1, pos + 2 -- explicit line continuation
    elseif c:match("[%d%.]") then
      local money, moneyEnd, copper = Money(text, pos)
      if money then
        Add("money", copper, (money:gsub("%s+", "")))
        pos = moneyEnd + 1
      else
        local s, e = text:find("^%d*%.?%d+[eE][%-+]?%d+", pos)
        if not s then s, e = text:find("^%d*%.?%d*", pos) end
        local raw = text:sub(s, e)
        if not tonumber(raw) then Fail(("\"%s\" isn't a number"):format(raw)) end
        Add("num", tonumber(raw), raw)
        pos = e + 1
      end
    elseif c == '"' or c == "'" then
      local e = text:find(c, pos + 1, true)
      if not e then Fail("a text in quotes isn't closed") end
      Add("str", text:sub(pos + 1, e - 1))
      pos = e + 1
    elseif c:match("[%a_]") then
      local s, e = text:find("^[%a_][%w_]*", pos)
      local word = text:sub(s, e)
      if word == "and" or word == "or" or word == "not" then
        Fail(("TSM has no \"%s\": nest the conditions instead"):format(word))
      elseif word == "if" or word == "else" or word == "None" then
        Add(word, word)
      elseif word == "elif" or word == "return" or word == "def" or word == "for" or word == "while" then
        Fail(("\"%s\" isn't supported: write it as x if a >= b else y"):format(word))
      else
        Add("name", word)
      end
      pos = e + 1
    else
      local two = text:sub(pos, pos + 1)
      if two == "**" or two == ">=" or two == "<=" or two == "==" or two == "!=" then
        Add("op", two)
        pos = pos + 2
      elseif c:match("[%+%-%*/<>]") then
        Add("op", c)
        pos = pos + 1
      elseif c == "=" then
        Add("=", c)
        pos = pos + 1
      elseif c == "(" or c == ")" or c == "," then
        depth = depth + (c == "(" and 1 or c == ")" and -1 or 0)
        if depth < 0 then Fail("a ) without its (") end
        Add(c, c)
        pos = pos + 1
      elseif c == "%" then
        Fail("% is Python's remainder, which TSM doesn't have. For a percent, multiply: 0.9 * x")
      elseif c == ":" then
        Fail("if: blocks aren't supported: write it as x if a >= b else y")
      else
        Fail(("\"%s\" isn't supported here"):format(c))
      end
    end
  end
  if depth > 0 then Fail("a ( is missing its )") end
  Add("nl", "\n")
  return tokens
end

-- Compiles a cell. resolve(name) -> the TSM name a plain name means (an existing source, a built-in, or
-- "uvar" .. name), or nil when it's unknown. Returns { result = TSM tree, uvars = { { name, py, tree,
-- line }, ... } in cell order, resultLine }, or nil + message + line.
function Python.Compile(text, resolve)
  local ok, out = pcall(function()
    local tokens = PyTokens(text or "")
    local i = 1
    local function Peek(k) return tokens[i + (k or 0)] end
    local line = 1
    local function Fail(msg, tok) error({ msg = msg, line = tok and tok.line or line }, 0) end
    local function Expect(t, msg)
      local tok = Peek()
      if not tok or tok.t ~= t then Fail(msg, tok) end
      i = i + 1
      return tok
    end
    local assigned = {} -- python name (normalized) -> uvar name, for names assigned earlier in the cell
    local defining -- { py = normalized name, uvar = its uvar } while reading an assignment's right side
    local function Name(tok)
      local n, why = Lang.TSMName(tok.v)
      if not n then Fail(why, tok) end
      if defining and (n == defining.py or n == defining.uvar) then Fail(("%s can't use itself"):format(tok.v), tok) end
      if assigned[n] then return assigned[n] end
      local r = resolve and resolve(n)
      if not r then
        Fail(("\"%s\" isn't a TSM source or a uvar (assign it first: %s = ...)"):format(tok.v, tok.v), tok)
      end
      return r
    end
    local Cond
    local function Atom()
      local tok = Peek()
      if not tok or tok.t == "nl" then Fail("the line ends too early", tok) end
      i = i + 1
      if tok.t == "num" or tok.t == "money" then
        return { kind = tok.t, value = tok.v, raw = tok.raw }
      elseif tok.t == "(" then
        local inner = Cond()
        Expect(")", "a ( is missing its )")
        return inner
      elseif tok.t == "name" then
        local nextTok = Peek()
        if nextTok and nextTok.t == "(" then
          i = i + 1
          local fname = tok.v:lower()
          local node = { kind = "call", value = fname, raw = fname, args = {} }
          if Peek() and Peek().t == ")" then Fail(("%s() needs something inside"):format(fname), tok) end
          while true do
            local a = Peek()
            if a and a.t == "str" then
              i = i + 1
              if not IsItemParam(a.v:lower()) then Fail(("\"%s\" isn't an item like \"i:123\""):format(a.v), a) end
              node.args[#node.args + 1] = { kind = "var", value = a.v:lower(), raw = a.v:lower() }
            elseif a and a.t == "name" and a.v:lower() == "baseitem" then
              i = i + 1
              node.args[#node.args + 1] = { kind = "var", value = "baseitem", raw = "baseitem" }
            else
              node.args[#node.args + 1] = Cond()
            end
            local sep = Peek()
            if sep and sep.t == ")" then i = i + 1 break end
            Expect(",", ("%s( is missing its )"):format(fname))
          end
          local info = Lang.FUNCTIONS[fname]
          local n = #node.args
          if info and (n < info[1] or n > info[2]) then
            Fail(("%s() takes %s, not %d"):format(fname, info[1] == info[2] and info[1] or
              (info[2] == math.huge and (info[1] .. " or more") or (info[1] .. " to " .. info[2])), n), tok)
          elseif not info then
            local src = Name(tok)
            if n ~= 1 then Fail(("%s() takes one item, like %s(\"i:123\")"):format(tok.v, tok.v), tok) end
            node.value, node.raw = src, src
          end
          return node
        end
        return { kind = "var", value = Name(tok), raw = tok.v }
      elseif tok.t == "None" then
        Fail("None only works as the else of a condition: x if a >= b else None", tok)
      end
      Fail(("didn't expect \"%s\" here"):format(tok.raw), tok)
    end
    local Unary
    local function Power()
      local base = Atom()
      local tok = Peek()
      if tok and tok.t == "op" and tok.v == "**" then
        i = i + 1
        return { kind = "op", op = "^", left = base, right = Unary() } -- Python: right to left
      end
      return base
    end
    function Unary()
      local tok = Peek()
      if tok and tok.t == "op" and tok.v == "-" then
        i = i + 1
        return { kind = "neg", arg = Unary() }
      end
      return Power()
    end
    local function Term()
      local left = Unary()
      while Peek() and Peek().t == "op" and (Peek().v == "*" or Peek().v == "/") do
        local op = Peek().v
        i = i + 1
        left = { kind = "op", op = op, left = left, right = Unary() }
      end
      return left
    end
    local function Arith()
      local left = Term()
      while Peek() and Peek().t == "op" and (Peek().v == "+" or Peek().v == "-") do
        local op = Peek().v
        i = i + 1
        left = { kind = "op", op = op, left = left, right = Term() }
      end
      return left
    end
    function Cond()
      local value = Arith()
      local tok = Peek()
      if tok and tok.t == "op" and (PY_COMPARE[tok.v] or tok.v == "!=") then
        Fail("a comparison on its own isn't a value: use it in x if a >= b else y", tok)
      end
      if not (tok and tok.t == "if") then return value end
      i = i + 1
      local left = Arith()
      local cmp = Peek()
      if not (cmp and cmp.t == "op" and (PY_COMPARE[cmp.v] or cmp.v == "!=")) then
        Fail("compare two things after if: x if a >= b else y (TSM needs >=, >, <=, < or ==)", cmp)
      end
      i = i + 1
      local right = Arith()
      if Peek() and Peek().t == "op" and PY_COMPARE[Peek().v] then
        Fail("one comparison per if (TSM can't chain a < b < c)", Peek())
      end
      Expect("else", "an if needs its else (else None if there isn't one)")
      local elseNode
      if Peek() and Peek().t == "None" then
        i = i + 1
      else
        elseNode = Cond()
      end
      if cmp.v == "!=" then
        if not elseNode then Fail("!= with else None can't be written in TSM: use == and swap the two sides", cmp) end
        return { kind = "call", value = "ifeq", raw = "ifeq", args = { left, right, elseNode, value } }
      end
      local fname = PY_COMPARE[cmp.v]
      return { kind = "call", value = fname, raw = fname, args = { left, right, value, elseNode } }
    end
    -- Statements
    local result = { uvars = {} }
    while Peek() do
      local tok = Peek()
      line = tok.line
      if tok.t == "nl" then
        i = i + 1
      elseif result.result then
        Fail("the source's value has to be the last line", tok)
      elseif tok.t == "name" and Peek(1) and Peek(1).t == "=" then
        i = i + 2
        local uvar, why = Lang.UvarName(tok.v)
        if not uvar then Fail(why, tok) end
        defining = { py = (Lang.TSMName(tok.v)), uvar = uvar }
        local tree = Cond()
        defining = nil
        if Peek() and Peek().t ~= "nl" then Fail(("didn't expect \"%s\" here"):format(Peek().raw), Peek()) end
        local py = (Lang.TSMName(tok.v))
        for _, u in ipairs(result.uvars) do
          if u.name == uvar then Fail(("%s is assigned twice"):format(tok.v), tok) end
        end
        if Lang.Names(tree)[uvar] then Fail(("%s can't use itself"):format(tok.v), tok) end
        assigned[py] = uvar
        assigned[uvar] = uvar
        result.uvars[#result.uvars + 1] = { name = uvar, py = tok.v, tree = tree, line = tok.line }
      else
        result.resultLine = tok.line
        result.result = Cond()
        if Peek() and Peek().t ~= "nl" then Fail(("didn't expect \"%s\" here"):format(Peek().raw), Peek()) end
      end
    end
    if not result.result then Fail("the last line should be the source's value (a formula, not an assignment)") end
    return result
  end)
  if not ok then
    if type(out) == "table" then return nil, out.msg, out.line end
    error(out, 0)
  end
  return out
end

-- A source as a notebook cell: its uvars as assignments on top (in the order given: each before anything
-- that uses it), a blank line, then its formula over as many lines as it needs. rename(name) -> how a name
-- reads in the cell (uvars without their prefix, when that's unambiguous).
function Python.CellText(result, uvars, rename)
  Python.rename = rename
  local ok, text = pcall(function()
    local out = {}
    if #uvars > 0 then
      out[#out + 1] = "# uvars: shared with every source that uses them"
      for _, u in ipairs(uvars) do out[#out + 1] = ShowName(u.name) .. " = " .. Python.Inline(u.tree) end
      out[#out + 1] = ""
    end
    for _, l in ipairs((Python.Lines(result))) do out[#out + 1] = ("    "):rep(l.depth) .. l.text end
    return table.concat(out, "\n")
  end)
  Python.rename = nil
  if not ok then error(text, 0) end
  return text
end

-- Normal form for comparing trees: check(a, x, y) -> ifgt(a, 0, x, y), n%x -> (n / 100) * x
function Lang.Normalize(node)
  local k = node.kind
  if k == "neg" then return { kind = "neg", arg = Lang.Normalize(node.arg) } end
  if k == "op" then
    local l, r = Lang.Normalize(node.left), Lang.Normalize(node.right)
    if node.op == "%" and l.kind == "num" then
      return { kind = "op", op = "*", left = { kind = "num", value = l.value / 100, raw = "" }, right = r }
    end
    return { kind = "op", op = node.op, left = l, right = r }
  end
  if k == "call" then
    local args = {}
    for j, a in ipairs(node.args) do args[j] = Lang.Normalize(a) end
    if node.value == "check" then
      return { kind = "call", value = "ifgt", args = { args[1], { kind = "num", value = 0, raw = "0" }, args[2], args[3] } }
    end
    return { kind = "call", value = node.value, args = args }
  end
  return { kind = k, value = node.value, raw = node.raw }
end

Lang.LANGUAGES = { Python }
Lang.Trim = Trim
