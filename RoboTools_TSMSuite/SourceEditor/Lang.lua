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

-- One-line Python text for a node. ctx = "if" (a part of a condition), "cond" (compared in an if), or nil;
-- prec / side = the operator it sits under, for the fewest parentheses
function Python.Inline(node, ctx, prec, side)
  local k = node.kind
  if k == "num" or k == "money" then return node.raw end
  if k == "var" then return IsItemParam(node.value) and ('"' .. node.value .. '"') or node.value end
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

Lang.LANGUAGES = { Python }
Lang.Trim = Trim
