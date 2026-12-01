-- Source Editor (RoboTools TSM Suite module), phase 1: read any TSM custom source as Python, with each line's
-- live value for a test item (and which branch won), and tune your uvars in one place.
-- Values come from TSM itself (TSM_API.GetCustomPriceValue on each part's own TSM text), so they always match
-- TSM. Unsaved uvar values are folded into what's evaluated, so you see their effect before saving.
-- Saving writes TSM's custom source list directly (TSM_API can't), then the UI reloads so TSM loads it.
-- Files: Lang.lua (the language layer), this file (data + values + uvars), Window.lua (the window),
-- Options.lua (its page).

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM
local Lang = ns.SourceLang

-- ============================================================================
-- Saved settings: RoboTools_TSMSuiteDB.modules.SourceEditor (account-wide, like TSM's custom sources)
--   schema = 1 (1: first saved settings)
--   global.testItem = the last test item's link
--   global.lastSave = { [uvar] = its value before the last Save } (for Undo last save)
--   global.lastFormats = { [name] = its TSM format before the last Save, or false } (Undo; absent on older saves)
--   global.report = { what = "saved" / "undone", names = { ... } }: one chat line after the reload, then cleared
-- ============================================================================

local M = Core:NewModule("SourceEditor", {
  title = "Source Editor",
  description = "Write and test TSM custom sources in Python, and manage your uvars.",
  schema = 1,
  migrations = {},
  profiles = false,
  defaults = { global = {}, profile = {} },
})
ns.SourceEditor = M
M.REPORT_DELAY = 6

M.edits = {} -- unsaved uvar values this session: name -> text

function M.IsUvar(name)
  return type(name) == "string" and name:sub(1, 4) == "uvar"
end

-- Every custom source, { [name] = string }
function M.Sources()
  return TSM.CustomSourceStrings()
end

-- Source names a-z, uvars first: { uvars = { ... }, others = { ... } }
function M.Names()
  local uvars, others = {}, {}
  local sources = M.Sources()
  for name in pairs(sources) do
    if M.IsUvar(name) then uvars[#uvars + 1] = name else others[#others + 1] = name end
  end
  for name in pairs(M.drafts or {}) do -- new sources not saved yet
    if not sources[name] then others[#others + 1] = name end
  end
  table.sort(uvars)
  table.sort(others)
  return { uvars = uvars, others = others }
end

local parsedByText = {} -- source text -> { tree } or { err, pos }

-- The parsed tree for a source's text: { tree } or { err, pos }
function M.Tree(text)
  local entry = parsedByText[text]
  if not entry then
    local tree, err, pos = Lang.Parse(text)
    entry = { tree = tree, err = err, pos = pos }
    parsedByText[text] = entry
  end
  return entry
end

-- Sources that read `name` directly, a-z
function M.UsedBy(name)
  local out = {}
  for other, text in pairs(M.Sources()) do
    local entry = M.Tree(text)
    if other ~= name and entry.tree and Lang.Names(entry.tree)[name] then out[#out + 1] = other end
  end
  table.sort(out)
  return out
end

-- ============================================================================
-- Values
-- ============================================================================

-- With unsaved values (uvar panel edits, plus extra = { [name] = TSM text } from a cell being run):
-- fn(name) -> the TSM text to use instead of that source, for every unsaved one and every source that reads
-- one (all the way down), so values and checks see them before they're saved. nil = nothing unsaved.
function M.Subst(extra)
  local pending = {}
  for k, v in pairs(M.edits) do pending[k] = v end
  for k, v in pairs(extra or {}) do pending[k] = v end
  if not next(pending) then return nil end
  local sources = M.Sources()
  local memo, visiting = {}, {}
  local function Text(name)
    if memo[name] ~= nil then return memo[name] or nil end
    if visiting[name] then return nil end
    local src = pending[name] or sources[name]
    if not src then return nil end
    visiting[name] = true
    local result = false
    local entry = M.Tree(src)
    if pending[name] then
      result = entry.tree and Lang.ToTSM(entry.tree, Text) or src
    elseif entry.tree then
      for dep in pairs(Lang.Names(entry.tree)) do
        if (pending[dep] or sources[dep]) and Text(dep) then
          result = Lang.ToTSM(entry.tree, Text)
          break
        end
      end
    end
    visiting[name] = nil
    memo[name] = result
    return result or nil
  end
  return Text
end

-- What kind of value a part gives, for showing it: "gold", "pct" or "number"
local BUILT_IN_NUMBER = { "num", "rate", "sold", "quality", "level", "pct", "qty", "count" }
function M.Kind(node, formats)
  local k = node.kind
  if k == "money" then return "gold" end
  if k == "num" then return "number" end
  if k == "neg" then return M.Kind(node.arg, formats) end
  if k == "var" then
    local f = formats and formats[node.value]
    if f then return f == "pct" and "pct" or (f == "number" and "number" or "gold") end
    for _, word in ipairs(BUILT_IN_NUMBER) do
      if node.value:find(word, 1, true) then return "number" end
    end
    return "gold"
  end
  if k == "op" then
    if node.op == "%" then return M.Kind(node.right, formats) end
    if node.op == "^" then return "number" end
    if node.op == "*" or node.op == "/" then
      if node.left.kind == "num" then return M.Kind(node.right, formats) end
      return M.Kind(node.left, formats)
    end
    return M.Kind(node.left, formats)
  end
  if Lang.IsIf(node) then
    local segs = Lang.Chain(node)
    return M.Kind(segs[1].value, formats)
  end
  if node.value == "convert" then return "gold" end
  if Lang.FUNCTIONS[node.value] then return M.Kind(node.args[1], formats) end
  return M.Kind({ kind = "var", value = node.value }, formats) -- a source with an item argument
end

local function Num(v)
  if v == math.floor(v) then return tostring(v) end
  return (("%.2f"):format(v):gsub("0+$", ""):gsub("%.$", ""))
end

-- ============================================================================
-- Result formats: how TSM shows a source ("gold" / "number" / "pct")
-- ============================================================================

M.formats = {} -- unsaved format picks this session: name -> format

-- Every source's format with unsaved picks (and extra = { [name] = format }) on top
function M.Formats(extra)
  local out = TSM.CustomSources()
  for k, v in pairs(M.formats) do out[k] = v end
  for k, v in pairs(extra or {}) do out[k] = v end
  return out
end

-- A source's format: the unsaved pick, else TSM's (gold when TSM has none), else for a new one what its
-- formula gives when tree is passed (only for new uvars: "30" -> number), else gold like TSM
function M.FormatOf(name, tree)
  if M.formats[name] then return M.formats[name] end
  if M.Sources()[name] then return TSM.CustomSources()[name] or "gold" end
  if tree then
    local kind = M.Kind(tree, M.Formats())
    if TSM.FORMATS[kind] then return kind end
  end
  return "gold"
end

-- Picks a source's format (saved with its next Save). false + why for anything but TSM's three.
function M.SetFormat(name, format)
  if not TSM.FORMATS[format] then return false, "pick gold, number or pct" end
  M.formats[name] = format
  return true
end

function M.Format(value, kind)
  if type(value) ~= "number" then return "|cff888888-|r" end
  if kind == "gold" then return TSM.Money(value) end
  if kind == "pct" then return Num(value) .. "%" end
  return Num(value)
end

local COMPARE = {
  [">="] = function(a, b) return a >= b end, [">"] = function(a, b) return a > b end,
  ["<="] = function(a, b) return a <= b end, ["<"] = function(a, b) return a < b end,
  ["=="] = function(a, b) return a == b end,
}

-- A source's lines for the window: Lang's Python lines plus, with a test item, each line's value text, its
-- comparison text for "if" lines, and dim = true for branches TSM didn't take.
-- Returns lines, or nil + error + position when the source can't be read.
-- text may also be a tree (a cell's compiled formula); extra = a cell's unsaved values (see M.Subst);
-- rename = how names read (Python.rename); extraFormats = a cell's formats for names TSM doesn't have yet
function M.View(text, itemString, extra, rename, extraFormats)
  local tree
  if type(text) == "table" then
    tree = text
  else
    local entry = M.Tree(text)
    if not entry.tree then return nil, entry.err, entry.pos end
    tree = entry.tree
  end
  Lang.Python.rename = rename
  local lines, chains = Lang.Python.Lines(tree)
  Lang.Python.rename = nil
  if not itemString then return lines end
  local subst = M.Subst(extra)
  local formats = M.Formats(extraFormats)
  local values = {}
  local function V(node)
    if values[node] == nil then
      values[node] = TSM.PriceValue(Lang.ToTSM(node, subst), itemString) or false
    end
    return values[node] or nil
  end
  local taken = {}
  local function Taken(owner)
    if taken[owner] ~= nil then return taken[owner] end
    local result = 0 -- nothing taken (TSM gives no value)
    if Lang.IsIf(owner) then
      local segs = chains[owner] or Lang.Chain(owner)
      result = #segs + 1
      for j, seg in ipairs(segs) do
        local l, r = V(seg.left), V(seg.right)
        if not (l and r) then result = 0 break end
        if COMPARE[seg.op](l, r) then result = j break end
      end
    elseif owner.value == "first" then
      for j, arg in ipairs(owner.args) do
        if V(arg) then result = j break end
      end
    end
    taken[owner] = result
    return result
  end
  for _, line in ipairs(lines) do
    for _, g in ipairs(line.guards or {}) do
      if Taken(g.node) ~= g.branch then line.dim = true break end
    end
    if line.node then line.value = M.Format(V(line.node), M.Kind(line.node, formats)) end
    if line.cond then
      local seg = line.cond.seg
      local l, r = V(seg.left), V(seg.right)
      -- Both sides in one kind: a plain number on either side (a rate, a count) wins over gold, since a uvar
      -- without a TSM format shows as gold by default ("30" would read "30c")
      local kl, kr = M.Kind(seg.left, formats), M.Kind(seg.right, formats)
      local kind = (kl ~= "gold" and kl) or (kr ~= "gold" and kr) or "gold"
      local result
      if not (l and r) then
        result = "|cff888888no value|r"
      elseif COMPARE[seg.op](l, r) then
        result = "|cff4ff720yes|r"
      else
        result = "|cffff6060no|r"
      end
      line.value = ("%s %s %s: %s"):format(M.Format(l, kind), seg.op, M.Format(r, kind), result)
    end
  end
  return lines
end

-- ============================================================================
-- Test item
-- ============================================================================

function M.TestItem()
  local link = M.db.global.testItem
  if type(link) ~= "string" then return nil end
  return link, TSM.ItemString(link)
end

function M.SetTestItem(link)
  if type(link) == "string" and link:match("item:%d+") then
    M.db.global.testItem = link
  else
    M.db.global.testItem = nil
  end
  if M.Redraw then M.Redraw() end
end

-- ============================================================================
-- Names
-- ============================================================================

local builtIns -- TSM's built-in price source names, as a set (read once a session)
function M.BuiltIns()
  if not builtIns then
    builtIns = {}
    for _, s in ipairs(TSM.PriceSources()) do builtIns[s.key:lower()] = true end
  end
  return builtIns
end

-- What a plain name in a cell means: an existing (or new, unsaved) source, a TSM built-in, or the uvar of that
-- name ("saleratemin" -> "uvarsaleratemin"). nil when it's none of those.
function M.Resolve(name)
  local sources = M.Sources()
  if sources[name] or M.drafts[name] or M.edits[name] or M.BuiltIns()[name] then return name end
  local uvar = "uvar" .. name
  if sources[uvar] or M.edits[uvar] then return uvar end
end

-- How a name reads in a cell: uvars without their prefix, unless that would mean something else
function M.Rename(name)
  if name:sub(1, 4) ~= "uvar" or #name <= 4 then return nil end
  local short = name:sub(5)
  if M.Sources()[short] or M.BuiltIns()[short] or Lang.FUNCTIONS[short] then return nil end
  return short
end

-- Whether a new source can have this name: the TSM name, or nil + why
function M.CheckNewName(name)
  local n, why = Lang.TSMName(Lang.Trim(name or ""))
  if not n then return nil, why end
  if n == "" then return nil, "type a name" end
  if M.Sources()[n] or M.drafts[n] then return nil, ("%s already exists"):format(n) end
  if M.BuiltIns()[n] or Lang.FUNCTIONS[n] then return nil, ("%s is TSM's own name"):format(n) end
  return n
end

-- ============================================================================
-- The notebook: a cell per source (Python), Run, Save, Delete, New
-- ============================================================================

M.drafts = {} -- new sources not saved yet: name -> true
M.cells = {} -- this session's cell text per source (kept while you switch between sources)

-- The uvars a source reads, all the way down, each before anything that uses it: { { name, tree }, ... }
function M.UvarsOf(name)
  local sources, order, seen = M.Sources(), {}, {}
  local function Visit(n)
    if seen[n] then return end
    seen[n] = true
    local text = M.edits[n] or sources[n]
    local entry = text and M.Tree(text)
    if not (entry and entry.tree) then return end
    for dep in pairs(Lang.Names(entry.tree)) do
      if M.IsUvar(dep) and (sources[dep] or M.edits[dep]) then Visit(dep) end
    end
    if n ~= name then order[#order + 1] = { name = n, tree = entry.tree } end
  end
  Visit(name)
  return order
end

-- The source as a cell: this session's edits, or built from TSM's string (its uvars on top)
function M.Cell(name)
  if M.cells[name] then return M.cells[name] end
  if M.drafts[name] then return "# " .. name .. ": write its formula on the last line\n" end
  local text = M.Sources()[name]
  local entry = text and M.Tree(text)
  if not (entry and entry.tree) then return "# TSM's text (it doesn't read cleanly):\n# " .. tostring(text) .. "\n" end
  return Lang.Python.CellText(entry.tree, M.UvarsOf(name), M.Rename)
end

function M.SetCell(name, text)
  M.cells[name] = text
end

-- Back to what's saved in TSM (a new source goes back to empty)
function M.Revert(name)
  M.cells[name], M.formats[name] = nil, nil
end

-- Runs a cell: compiles it, checks it with TSM (everything unsaved folded in), and with a test item works
-- out the values. Returns { result, text (the TSM string it saves), format, uvars = { { name, py, text,
-- status = "new" / "changed" / "same", old, usedBy, value, format }, ... }, valid, why, value, lines } or
-- nil + why + line.
function M.Run(name, cell, itemString)
  local compiled, err, line = Lang.Python.Compile(cell, M.Resolve)
  if not compiled then return nil, err, line end
  local sources = M.Sources()
  local run = { result = compiled.result, text = Lang.ToTSM(compiled.result), uvars = {}, pending = {}, formats = {} }
  for _, u in ipairs(compiled.uvars) do
    local text = Lang.ToTSM(u.tree)
    local old = M.edits[u.name] or sources[u.name]
    local users = {}
    for _, other in ipairs(M.UsedBy(u.name)) do
      if other ~= name then users[#users + 1] = other end
    end
    local status = not old and "new" or (old ~= text and "changed" or "same")
    local format = M.FormatOf(u.name, u.tree)
    run.uvars[#run.uvars + 1] = { name = u.name, py = u.py, tree = u.tree, text = text, old = old, usedBy = users,
      status = status, line = u.line, format = format }
    run.formats[u.name] = format
    if status ~= "same" then run.pending[u.name] = text end -- unchanged ones TSM already has
  end
  run.pending[name] = run.text
  run.format = M.FormatOf(name) -- the source itself: Gold unless picked, like TSM
  run.formats[name] = run.format
  -- TSM checks the formula with every unsaved value in place (a new uvar isn't in TSM yet)
  local subst = M.Subst(run.pending)
  local expanded = Lang.ToTSM(compiled.result, function(n) if n ~= name then return subst and subst(n) end end)
  local ok, why = TSM.IsPriceValid(expanded)
  run.valid, run.why = ok and true or false, why
  for _, u in ipairs(run.uvars) do
    local uok, uwhy = TSM.IsPriceValid(Lang.ToTSM(u.tree, subst))
    if not uok then run.valid, run.why = false, ("%s: %s"):format(u.name, tostring(uwhy)) break end
  end
  if itemString then
    run.value = TSM.PriceValue(expanded, itemString)
    for _, u in ipairs(run.uvars) do u.value = TSM.PriceValue(Lang.ToTSM(u.tree, subst), itemString) end
    run.lines = M.View(compiled.result, itemString, run.pending, M.Rename, run.formats)
  else
    run.lines = M.View(compiled.result, nil, nil, M.Rename)
  end
  return run
end

-- TSM's source list and format table, for writing: both, or nil + why (then nothing is written)
local function Writable()
  local sources, why = TSM.WritableSources()
  if not sources then return nil, why end
  local formats, fwhy = TSM.WritableFormats()
  if not formats then return nil, fwhy end
  return sources, formats
end

-- Writes { [name] = text or false (delete) } and { [name] = format } into TSM, remembering what was there
-- for Undo. A deleted source loses its format too.
local function Write(changes, formatChanges, report)
  local sources, formats = Writable()
  if not sources then return false, formats end
  local before, beforeFormats = {}, {}
  for name, text in pairs(changes) do
    before[name] = sources[name] or false
    beforeFormats[name] = formats[name] or false
    sources[name] = text or nil
    if not text then formats[name] = nil end
  end
  for name, format in pairs(formatChanges or {}) do
    if TSM.FORMATS[format] and changes[name] then formats[name] = format end
  end
  M.db.global.lastSave = before
  M.db.global.lastFormats = beforeFormats
  M.db.global.report = report
  return true
end

-- Saves a run cell: the source and every uvar it assigns. true, or false + why. The caller reloads the UI.
function M.Save(name, run)
  if not run then return false, "Run it first." end
  if not run.valid then return false, ("TSM won't take it: %s. Nothing was saved."):format(tostring(run.why)) end
  local changes, names = { [name] = run.text }, { name }
  local formats = { [name] = run.format or M.FormatOf(name) }
  for _, u in ipairs(run.uvars) do
    if u.status ~= "same" then
      changes[u.name] = u.text
      names[#names + 1] = ("%s = %s"):format(u.name, u.text)
      if u.status == "new" then formats[u.name] = u.format end -- existing uvars keep theirs
    end
  end
  local ok, why = Write(changes, formats, { what = "saved", names = names })
  if not ok then return false, why end
  M.drafts[name], M.cells[name], M.formats[name] = nil, nil, nil
  for u in pairs(changes) do M.edits[u] = nil end
  return true
end

-- Deletes a source (or uvar). true, or false + why. The caller reloads the UI.
function M.Delete(name)
  if M.drafts[name] and not M.Sources()[name] then
    M.drafts[name], M.cells[name], M.formats[name] = nil, nil, nil
    return true, "draft"
  end
  local ok, why = Write({ [name] = false }, nil, { what = "deleted", names = { name } })
  if not ok then return false, why end
  M.cells[name], M.edits[name], M.formats[name] = nil, nil, nil
  return true
end

-- Starts a new source (saved once its cell runs and you Save). The TSM name, or nil + why.
function M.NewSource(name)
  local n, why = M.CheckNewName(name)
  if not n then return nil, why end
  M.drafts[n] = true
  return n
end

-- ============================================================================
-- The uvar panel: change, add, delete (saved together with Save & Reload)
-- ============================================================================

-- { { name, saved = text or nil (new), edit = unsaved text or nil, ok, why, usedBy = { ... } }, ... } a-z,
-- unsaved new ones included
function M.Uvars()
  local sources, out, seen = M.Sources(), {}, {}
  local names = M.Names().uvars
  for name in pairs(M.edits) do
    if M.IsUvar(name) and not sources[name] then names[#names + 1] = name end
  end
  table.sort(names)
  for _, name in ipairs(names) do
    if not seen[name] then
      seen[name] = true
      local edit = M.edits[name]
      local ok, why = true, nil
      if edit then ok, why = M.CheckValue(edit) end
      out[#out + 1] = { name = name, saved = sources[name], edit = edit, ok = ok, why = why, usedBy = M.UsedBy(name) }
    end
  end
  return out
end

-- Whether TSM accepts a value: true, or false + why (in plain words). Other unsaved values are folded in.
function M.CheckValue(text)
  text = Lang.Trim(text or "")
  if text == "" then return false, "empty" end
  local tree, err = Lang.Parse(text)
  if not tree then return false, err end
  local subst = M.Subst()
  local ok, tsmWhy = TSM.IsPriceValid(Lang.ToTSM(tree, subst))
  if not ok then return false, tsmWhy or "TSM doesn't accept it" end
  return true
end

-- An unsaved value for a uvar (the saved value, or blank on an existing one, clears it)
function M.SetEdit(name, text)
  text = Lang.Trim(text or ""):lower()
  local saved = M.Sources()[name]
  if (text == "" and saved) or text == saved then
    M.edits[name] = nil
  else
    M.edits[name] = text ~= "" and text or nil
  end
end

-- Adds a new uvar (unsaved until Save & Reload). The uvar name, or nil + why.
function M.AddUvar(name, value)
  local n, why = Lang.UvarName(Lang.Trim(name or ""))
  if not n then return nil, why end
  if n == "uvar" then return nil, "type a name" end
  if M.Sources()[n] or M.edits[n] then return nil, ("%s already exists"):format(n) end
  local ok, vwhy = M.CheckValue(value)
  if not ok then return nil, vwhy end
  M.edits[n] = Lang.Trim(value):lower()
  return n
end

function M.HasEdits()
  return next(M.edits) ~= nil
end

-- Saves every unsaved uvar value (changed and new) into TSM. true, or false + why. The caller reloads the UI.
function M.SaveEdits()
  if not M.HasEdits() then return false, "Nothing to save." end
  local changes, names, formats = {}, {}, {}
  local sources = M.Sources()
  for name, text in pairs(M.edits) do
    local ok, why = M.CheckValue(text)
    if not ok then return false, ("%s: %s. Nothing was saved."):format(name, tostring(why)) end
    changes[name] = text
    names[#names + 1] = ("%s = %s"):format(name, text)
    if not sources[name] then formats[name] = M.FormatOf(name, M.Tree(text).tree) end -- new: "5" -> number
  end
  table.sort(names)
  local ok, why = Write(changes, formats, { what = "saved", names = names })
  if not ok then return false, why end
  M.edits = {}
  return true
end

-- Puts back everything from before the last save or delete (new ones are removed again). true, or false +
-- why. The caller reloads the UI.
function M.UndoLastSave()
  local before = M.db.global.lastSave
  if type(before) ~= "table" or not next(before) then return false, "No save to undo." end
  local sources, formats = Writable()
  if not sources then return false, formats end
  local names = {}
  for name, text in pairs(before) do
    sources[name] = text or nil
    names[#names + 1] = text and ("%s = %s"):format(name, tostring(text)) or (name .. " removed")
  end
  local beforeFormats = M.db.global.lastFormats
  if type(beforeFormats) == "table" then
    for name, format in pairs(beforeFormats) do
      formats[name] = (TSM.FORMATS[format] and sources[name]) and format or nil
    end
  end
  table.sort(names)
  M.db.global.lastSave, M.db.global.lastFormats = nil, nil
  M.db.global.report = { what = "undone", names = names }
  M.edits = {}
  return true
end

function M.SayReport()
  local r = M.db.global.report
  if type(r) ~= "table" then return end
  M.db.global.report = nil
  local list = type(r.names) == "table" and table.concat(r.names, ", ") or ""
  local fmt = r.what == "undone" and "Undid the last save: %s." or (r.what == "deleted" and "Deleted %s." or "Saved %s.")
  M:Print(fmt:format(list))
end

-- ============================================================================
-- Start up
-- ============================================================================

ns.Suite.AddCommand("sources", M, "Source Editor: open it", function() M.Open() end)

function M:OnEnable()
  M.CreateOptions()
  -- Shift-click an item while the window is open: it becomes the test item
  if hooksecurefunc then
    hooksecurefunc("HandleModifiedItemClick", Core.Guard(M, "picking a test item", function(link)
      if M.IsOpen and M.IsOpen() and IsShiftKeyDown and IsShiftKeyDown() then M.SetTestItem(link) end
    end))
  end
  if M.db.global.report then
    C_Timer.After(M.REPORT_DELAY, Core.Guard(M, "saying what Source Editor saved", M.SayReport))
  end
end
