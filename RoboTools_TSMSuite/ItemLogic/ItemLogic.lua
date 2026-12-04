-- Item Logic Editor (RoboTools: TSM Enhancement Suite module): read the logic behind every RoboTools flag
-- as Python, one part per line, with each line's live value for a test item, and write your own sources the same
-- way. The three default flags and everything they read are read-only: a player copies one into a source of their
-- own to change it.
-- Values come from TSM itself (TSM_API.GetCustomPriceValue on each part's own TSM text), so they always match
-- TSM. Writing into TSM (Save, Delete, Undo last save) always asks first, keeps a backup, then reloads.
-- Files: Lang.lua (the language layer), this file (data, values, cells, Run; never makes frames), Window.lua (the
-- window), Options.lua (its settings page).

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM
local Lang = ns.LogicLang

-- ============================================================================
-- Saved settings: RoboTools_TSMSuiteDB.modules.ItemLogic (account-wide, like TSM's custom sources)
--   schema = 1 (1: first saved settings)
--   global.testItem = the last test item's link
--   global.sizes = { [window name] = { width, height } } the window's grip keeps its size here
--   global.undo = { newest first: { label, date, sources = { [name] = { text, format } or { gone = true } } } }
--     what every source a save, delete or undo touched held just before (the backup "Undo last save" puts back)
--   global.report = the chat line to say after the reload that wrote into TSM (said once, then cleared)
-- ============================================================================

local M = Core:NewModule("ItemLogic", {
  title = "Item Logic Editor",
  description = "Read the logic behind every RoboTools flag, and write your own, in Python.",
  schema = 1,
  migrations = {},
  profiles = false,
  defaults = { global = { sizes = {}, undo = {} }, profile = {} },
})
ns.ItemLogic = M

local UVAR_PREFIX = "uvar" -- what TSM-side names of a cell's assignments start with
local FORMAT_KINDS = { gold = true, number = true, pct = true } -- the ways TSM shows a source's value
local COPY_PREFIX = "my" -- a copy of a default is named my<name> (letters only, like every TSM name)
local COPY_SUFFIXES = "abcdefghijklmnopqrstuvwxyz" -- tried one by one when my<name> is taken
local MAX_UNDO = 10 -- backups kept for "Undo last save" (the oldest goes first)

function M.IsUvar(name)
  return type(name) == "string" and name:sub(1, #UVAR_PREFIX) == UVAR_PREFIX
end

-- Every custom source, { [name] = string }
function M.Sources()
  return TSM.CustomSourceStrings()
end

M.drafts = {} -- new sources not saved yet: name -> true, or the cell text it was copied from
M.cells = {} -- this session's edited cell text per source (kept while you switch between sources)

local parsedByText = {} -- source text -> { tree } or { err, pos }

-- The parsed tree for a source's text: { tree } or { err, pos }
function M.Tree(text)
  local entry = parsedByText[text]
  if not entry then
    local tree, err, position = Lang.Parse(text)
    entry = { tree = tree, err = err, position = position }
    parsedByText[text] = entry
  end
  return entry
end

-- Sources that read `name` directly, a-z
function M.UsedBy(name)
  local users = {}
  for other, text in pairs(M.Sources()) do
    local entry = M.Tree(text)
    if other ~= name and entry.tree and Lang.Names(entry.tree)[name] then users[#users + 1] = other end
  end
  table.sort(users)
  return users
end

-- ============================================================================
-- Defaults: the RoboTools flags and everything they read, all the way down (read-only)
-- ============================================================================

-- { [name] = "flag" or "helper" } for every default source TSM has: the three flags (under their new or old
-- name), then every source they read, and those read, and so on.
function M.Defaults()
  local sources = M.Sources()
  local defaults, queue = {}, {}
  for _, flagKey in ipairs(Core.Config.SUGGESTION_ORDER) do
    for _, name in ipairs(TSM.FlagNames(flagKey)) do
      if sources[name] and not defaults[name] then
        defaults[name] = "flag"
        queue[#queue + 1] = name
      end
    end
  end
  local index = 1
  while queue[index] do
    local entry = M.Tree(sources[queue[index]])
    if entry.tree then
      for dependency in pairs(Lang.Names(entry.tree)) do
        if sources[dependency] and not defaults[dependency] then
          defaults[dependency] = "helper"
          queue[#queue + 1] = dependency
        end
      end
    end
    index = index + 1
  end
  return defaults
end

-- Whether a source is a default (read-only: a player copies it instead of changing it)
function M.IsDefault(name)
  return M.Defaults()[name] ~= nil
end

-- The list for the window: { defaults = { flag names in suggestion order, then the helpers a-z },
-- yours = { every other source a-z, then new ones not saved yet } }
function M.Listing()
  local kinds = M.Defaults()
  local flags, helpers, yours = {}, {}, {}
  for name in pairs(M.Sources()) do
    if kinds[name] == "helper" then
      helpers[#helpers + 1] = name
    elseif not kinds[name] then
      yours[#yours + 1] = name
    end
  end
  for name in pairs(M.drafts) do
    if not M.Sources()[name] then yours[#yours + 1] = name end
  end
  for _, flagKey in ipairs(Core.Config.SUGGESTION_ORDER) do
    for _, name in ipairs(TSM.FlagNames(flagKey)) do
      if kinds[name] == "flag" then flags[#flags + 1] = name end
    end
  end
  table.sort(helpers)
  table.sort(yours)
  for _, name in ipairs(helpers) do flags[#flags + 1] = name end
  return { defaults = flags, yours = yours }
end

-- ============================================================================
-- Values
-- ============================================================================

-- With unsaved text (extra = { [name] = TSM text } from a cell being run): fn(name) -> the TSM text to use
-- instead of that source, for every unsaved one and every source that reads one (all the way down), so values
-- and checks see them before they're saved. nil = nothing unsaved.
function M.Subst(extra)
  local pending = {}
  for name, text in pairs(extra or {}) do pending[name] = text end
  if not next(pending) then return nil end
  local sources = M.Sources()
  local memo, visiting = {}, {}
  local function Text(name)
    if memo[name] ~= nil then return memo[name] or nil end
    if visiting[name] then return nil end
    local sourceText = pending[name] or sources[name]
    if not sourceText then return nil end
    visiting[name] = true
    local result = false
    local entry = M.Tree(sourceText)
    if pending[name] then
      result = entry.tree and Lang.ToTSM(entry.tree, Text) or sourceText
    elseif entry.tree then
      for dependency in pairs(Lang.Names(entry.tree)) do
        if (pending[dependency] or sources[dependency]) and Text(dependency) then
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
local NUMBER_SOURCE_WORDS = { "num", "rate", "sold", "quality", "level", "pct", "qty", "count" }
function M.Kind(node, formats)
  local kind = node.kind
  if kind == "money" then return "gold" end
  if kind == "num" then return "number" end
  if kind == "neg" then return M.Kind(node.arg, formats) end
  if kind == "var" then
    local format = formats and formats[node.value]
    if format then return format == "pct" and "pct" or (format == "number" and "number" or "gold") end
    for _, word in ipairs(NUMBER_SOURCE_WORDS) do
      if node.value:find(word, 1, true) then return "number" end
    end
    return "gold"
  end
  if kind == "op" then
    if node.operator == "%" then return M.Kind(node.right, formats) end
    if node.operator == "^" then return "number" end
    if node.operator == "*" or node.operator == "/" then
      if node.left.kind == "num" then return M.Kind(node.right, formats) end
      return M.Kind(node.left, formats)
    end
    return M.Kind(node.left, formats)
  end
  if Lang.IsIf(node) then
    local segments = Lang.Chain(node)
    return M.Kind(segments[1].value, formats)
  end
  if node.value == "convert" then return "gold" end
  if Lang.FUNCTIONS[node.value] then return M.Kind(node.args[1], formats) end
  return M.Kind({ kind = "var", value = node.value }, formats) -- a source with an item argument
end

local function NumberText(number)
  if number == math.floor(number) then return tostring(number) end
  return (("%.2f"):format(number):gsub("0+$", ""):gsub("%.$", ""))
end

-- Every source's TSM format ("gold" / "number" / "pct"), with extra = { [name] = format } on top
function M.Formats(extra)
  local formats = TSM.CustomSources()
  for name, format in pairs(extra or {}) do formats[name] = format end
  return formats
end

-- A source's format: TSM's (gold when TSM has none); for a new one, what its formula gives when tree is passed
-- ("30" -> number), else gold like TSM
function M.FormatOf(name, tree)
  if M.Sources()[name] then return TSM.CustomSources()[name] or "gold" end
  if tree then
    local kind = M.Kind(tree, M.Formats())
    if FORMAT_KINDS[kind] then return kind end
  end
  return "gold"
end

-- A value as text for its kind (gold: 12g 34s, pct: 93%, number: 30), or "-" when there's none
local NO_VALUE_TEXT = "-"
function M.Format(value, kind)
  if type(value) ~= "number" then return NO_VALUE_TEXT end
  if kind == "gold" then return TSM.Money(value) end
  if kind == "pct" then return NumberText(value) .. "%" end
  return NumberText(value)
end

local COMPARE = {
  [">="] = function(a, b) return a >= b end, [">"] = function(a, b) return a > b end,
  ["<="] = function(a, b) return a <= b end, ["<"] = function(a, b) return a < b end,
  ["=="] = function(a, b) return a == b end,
}

-- A source's lines for the window: Lang's Python lines plus, with a test item, each line's value text
-- (empty = true when TSM has no value), for "if" lines the comparison as text and verdict = "yes" / "no" /
-- "none" (a side has no value), and dim = true for branches TSM didn't take.
-- Returns lines, or nil + error + position when the source can't be read.
-- text may also be a tree (a cell's compiled formula); extra = a cell's unsaved text (see M.Subst);
-- rename = how names read (Python.rename); extraFormats = a cell's formats for names TSM doesn't have yet
function M.View(text, itemString, extra, rename, extraFormats)
  local tree
  if type(text) == "table" then
    tree = text
  else
    local entry = M.Tree(text)
    if not entry.tree then return nil, entry.err, entry.position end
    tree = entry.tree
  end
  Lang.Python.rename = rename
  local lines, chains = Lang.Python.Lines(tree)
  Lang.Python.rename = nil
  if not itemString then return lines end
  local substitute = M.Subst(extra)
  local formats = M.Formats(extraFormats)
  local values = {}
  local function ValueOf(node)
    if values[node] == nil then
      values[node] = TSM.PriceValue(Lang.ToTSM(node, substitute), itemString) or false
    end
    return values[node] or nil
  end
  local taken = {}
  local function Taken(owner)
    if taken[owner] ~= nil then return taken[owner] end
    local result = 0 -- nothing taken (TSM gives no value)
    if Lang.IsIf(owner) then
      local segments = chains[owner] or Lang.Chain(owner)
      result = #segments + 1
      for branch, segment in ipairs(segments) do
        local left, right = ValueOf(segment.left), ValueOf(segment.right)
        if not (left and right) then
          result = 0
          break
        end
        if COMPARE[segment.operator](left, right) then
          result = branch
          break
        end
      end
    elseif owner.value == "first" then
      for branch, argument in ipairs(owner.args) do
        if ValueOf(argument) then
          result = branch
          break
        end
      end
    end
    taken[owner] = result
    return result
  end
  for _, line in ipairs(lines) do
    for _, guard in ipairs(line.guards or {}) do
      if Taken(guard.node) ~= guard.branch then
        line.dim = true
        break
      end
    end
    if line.node then
      local value = ValueOf(line.node)
      line.value, line.empty = M.Format(value, M.Kind(line.node, formats)), value == nil
    end
    if line.cond then
      local segment = line.cond.segment
      local left, right = ValueOf(segment.left), ValueOf(segment.right)
      -- Both sides in one kind: a plain number on either side (a rate, a count) wins over gold, since a uvar
      -- without a TSM format shows as gold by default ("30" would read "30c")
      local leftKind, rightKind = M.Kind(segment.left, formats), M.Kind(segment.right, formats)
      local kind = (leftKind ~= "gold" and leftKind) or (rightKind ~= "gold" and rightKind) or "gold"
      if not (left and right) then
        line.verdict = "none"
      else
        line.verdict = COMPARE[segment.operator](left, right) and "yes" or "no"
      end
      line.value = ("%s %s %s"):format(M.Format(left, kind), segment.operator, M.Format(right, kind))
    end
  end
  return lines
end

-- ============================================================================
-- Test item
-- ============================================================================

-- The test item's link and TSM item string, or nil
function M.TestItem()
  local link = M.db.global.testItem
  if type(link) ~= "string" then return nil end
  return link, TSM.ItemString(link)
end

-- Sets the test item (a link; anything else clears it) and redraws the window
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
    for _, source in ipairs(TSM.PriceSources()) do builtIns[source.key:lower()] = true end
  end
  return builtIns
end

-- What a plain name in a cell means: an existing (or new, unsaved) source, a TSM built-in, or the uvar of that
-- name ("saleratemin" -> "uvarsaleratemin"). nil when it's none of those.
function M.Resolve(name)
  local sources = M.Sources()
  if sources[name] or M.drafts[name] or M.BuiltIns()[name] then return name end
  local uvar = UVAR_PREFIX .. name
  if sources[uvar] then return uvar end
end

-- How a name reads in a cell: uvars without their prefix, unless that would mean something else
function M.Rename(name)
  if not M.IsUvar(name) or #name <= #UVAR_PREFIX then return nil end
  local short = name:sub(#UVAR_PREFIX + 1)
  if M.Sources()[short] or M.BuiltIns()[short] or Lang.FUNCTIONS[short] then return nil end
  return short
end

-- Whether a new source can have this name: the TSM name, or nil + why
function M.CheckNewName(name)
  local typed = Lang.Trim(name or "")
  if typed == "" then return nil, "type a name" end
  local tsmName, why = Lang.TSMName(typed)
  if not tsmName then return nil, why end
  if M.Sources()[tsmName] or M.drafts[tsmName] then return nil, ("%s already exists"):format(tsmName) end
  if M.BuiltIns()[tsmName] or Lang.FUNCTIONS[tsmName] then return nil, ("%s is TSM's own name"):format(tsmName) end
  return tsmName
end

-- ============================================================================
-- The notebook: a cell per source (Python), Run
-- ============================================================================

-- The uvars a source reads, all the way down, each before anything that uses it: { { name, tree }, ... }
function M.UvarsOf(name)
  local sources, order, seen = M.Sources(), {}, {}
  local function Visit(current)
    if seen[current] then return end
    seen[current] = true
    local text = sources[current]
    local entry = text and M.Tree(text)
    if not (entry and entry.tree) then return end
    for dependency in pairs(Lang.Names(entry.tree)) do
      if M.IsUvar(dependency) and sources[dependency] then Visit(dependency) end
    end
    if current ~= name then order[#order + 1] = { name = current, tree = entry.tree } end
  end
  Visit(name)
  return order
end

-- The source as a cell: this session's edits, or built from TSM's string (its uvars on top)
function M.Cell(name)
  if M.cells[name] then return M.cells[name] end
  if M.drafts[name] then return type(M.drafts[name]) == "string" and M.drafts[name] or "" end
  local text = M.Sources()[name]
  local entry = text and M.Tree(text)
  if not (entry and entry.tree) then return "# TSM's text (it doesn't read cleanly):\n# " .. tostring(text) .. "\n" end
  return Lang.Python.CellText(entry.tree, M.UvarsOf(name), M.Rename)
end

-- Keeps the cell's text for this session (only when it differs from the source's own)
function M.SetCell(name, text)
  M.cells[name] = nil
  if text ~= M.Cell(name) then M.cells[name] = text end
end

-- Back to what TSM has (a new source goes back to empty, a copy to what it was copied from)
function M.Revert(name)
  M.cells[name] = nil
end

-- Runs a cell: compiles it, checks it with TSM (everything unsaved folded in), and with a test item works
-- out the values. Returns { result, text (the TSM string it saves), format, uvars = { { name, written, tree, text,
-- status = "new" / "changed" / "same", old, usedBy, value, format, line }, ... }, valid, why (TSM's), canSave,
-- whyNot (why it can't be saved: a default, or a change to a default's variable), value, lines } or nil + why +
-- line.
function M.Run(name, cell, itemString)
  local compiled, err, line = Lang.Python.Compile(cell, M.Resolve)
  if not compiled then return nil, err, line end
  local sources = M.Sources()
  local run = { result = compiled.result, text = Lang.ToTSM(compiled.result), uvars = {}, pending = {}, formats = {} }
  for _, uvar in ipairs(compiled.uvars) do
    local text = Lang.ToTSM(uvar.tree)
    local old = sources[uvar.name]
    local users = {}
    for _, other in ipairs(M.UsedBy(uvar.name)) do
      if other ~= name then users[#users + 1] = other end
    end
    local status = not old and "new" or (old ~= text and "changed" or "same")
    local format = M.FormatOf(uvar.name, uvar.tree)
    run.uvars[#run.uvars + 1] = { name = uvar.name, written = uvar.written, tree = uvar.tree, text = text, old = old,
      usedBy = users, status = status, line = uvar.line, format = format }
    run.formats[uvar.name] = format
    if status ~= "same" then run.pending[uvar.name] = text end -- unchanged ones TSM already has
  end
  run.pending[name] = run.text
  run.format = M.FormatOf(name) -- the source itself: Gold unless TSM says otherwise
  run.formats[name] = run.format
  -- TSM checks the formula with every unsaved value in place (a new uvar isn't in TSM yet)
  local substitute = M.Subst(run.pending)
  local expanded = Lang.ToTSM(compiled.result, function(other)
    if other ~= name then return substitute and substitute(other) end
  end)
  local valid, why = TSM.IsPriceValid(expanded)
  run.valid, run.why = valid and true or false, why
  for _, uvar in ipairs(run.uvars) do
    local uvarValid, uvarWhy = TSM.IsPriceValid(Lang.ToTSM(uvar.tree, substitute))
    if not uvarValid then
      run.valid, run.why = false, ("%s: %s"):format(uvar.name, tostring(uvarWhy))
      break
    end
  end
  -- Defaults never change: not the flag itself, and not a variable one of them reads
  if M.IsDefault(name) then
    run.whyNot = ("%s is a default and can't change. Copy it to your own and change that."):format(name)
  else
    for _, uvar in ipairs(run.uvars) do
      if uvar.status == "changed" and M.IsDefault(uvar.name) then
        run.whyNot = ("%s is part of a default flag and can't change. Give your version of it its own name."):format(
          uvar.name)
        break
      end
    end
  end
  run.canSave = run.valid and run.whyNot == nil
  if itemString then
    run.value = TSM.PriceValue(expanded, itemString)
    for _, uvar in ipairs(run.uvars) do uvar.value = TSM.PriceValue(Lang.ToTSM(uvar.tree, substitute), itemString) end
    run.lines = M.View(compiled.result, itemString, run.pending, M.Rename, run.formats)
  else
    run.lines = M.View(compiled.result, nil, nil, M.Rename)
  end
  return run
end

-- Starts a new source (a draft: nothing is written until it's saved). The TSM name, or nil + why.
function M.NewSource(name)
  local tsmName, why = M.CheckNewName(name)
  if not tsmName then return nil, why end
  M.drafts[tsmName] = true
  return tsmName
end

-- Copies a source into a draft of your own, with the same cell: my<name>, or my<name>a, b, ... when that's taken.
-- The new source's name, or nil + why. (Nothing is written until it's saved.)
function M.Copy(name)
  if not (M.Sources()[name] or M.drafts[name]) then return nil, ("%s isn't a source"):format(name) end
  local copyName = M.CheckNewName(COPY_PREFIX .. name)
  local suffix = 0
  while not copyName and suffix < #COPY_SUFFIXES do
    suffix = suffix + 1
    copyName = M.CheckNewName(COPY_PREFIX .. name .. COPY_SUFFIXES:sub(suffix, suffix))
  end
  if not copyName then return nil, "couldn't find a free name for the copy" end
  M.drafts[copyName] = M.Cell(name)
  return copyName
end

-- ============================================================================
-- Writing into TSM: Save, Delete, Undo last save. Each one asks first (the window's popup, saying what changes),
-- keeps a backup of what it replaces, writes, and the window reloads (TSM reads its sources when it loads).
-- ============================================================================

-- What saving a run writes: { { name, text, format, old (nil = new) }, ... } the source first, then each
-- variable that's new or changed. nil + why when it can't be saved.
function M.SavePlan(name, run)
  if type(run) ~= "table" then return nil, "Run it first." end
  if not run.canSave then return nil, run.whyNot or ("TSM won't take it: " .. tostring(run.why)) end
  local sources = M.Sources()
  local writes = {}
  if sources[name] ~= run.text then
    writes[1] = { name = name, text = run.text, format = run.format, old = sources[name], usedBy = M.UsedBy(name) }
  end
  for _, uvar in ipairs(run.uvars) do
    if uvar.status ~= "same" then
      writes[#writes + 1] = { name = uvar.name, text = uvar.text, format = uvar.format, old = uvar.old,
        usedBy = uvar.usedBy }
    end
  end
  if #writes == 0 then return nil, "Nothing to save: TSM has this already." end
  return writes
end

-- The plan in plain words, one line each, for the popup that asks: "mysrc (new)", "uvarmin: 30 -> 50, also
-- changes testsrc"
function M.PlanText(writes)
  local lines = {}
  for _, write in ipairs(writes) do
    local line = write.old and ("%s: %s -> %s"):format(write.name, write.old, write.text)
      or ("%s (new): %s"):format(write.name, write.text)
    if write.usedBy and #write.usedBy > 0 then line = line .. ", also changes " .. table.concat(write.usedBy, ", ") end
    lines[#lines + 1] = line
  end
  return table.concat(lines, "\n")
end

-- Keeps what each named source holds now (text and format, or gone) as the newest backup
local function Backup(label, names)
  local sources, formats = M.Sources(), TSM.CustomSources()
  local kept = {}
  for _, name in ipairs(names) do
    kept[name] = sources[name] and { text = sources[name], format = formats[name] or "gold" } or { gone = true }
  end
  local undo = M.db.global.undo
  table.insert(undo, 1, { label = label, date = date and date("!%Y-%m-%d %H:%M:%S UTC") or "?", sources = kept })
  while #undo > MAX_UNDO do table.remove(undo) end
end

-- Saves a run into TSM (after backing up what it replaces). true, or false + why. The caller reloads.
function M.Save(name, run)
  local writes, why = M.SavePlan(name, run)
  if not writes then return false, why end
  local names = {}
  for _, write in ipairs(writes) do names[#names + 1] = write.name end
  Backup("save " .. name, names)
  -- (every write is checked before any is made, so a refusal leaves TSM as it was)
  for _, write in ipairs(writes) do
    if not write.name:match("^%l+$") then
      table.remove(M.db.global.undo, 1)
      return false, ("%s: TSM names can only use letters."):format(write.name)
    end
  end
  for _, write in ipairs(writes) do
    local ok, whyNot = TSM.SetCustomSource(write.name, write.text, write.format)
    if not ok then
      table.remove(M.db.global.undo, 1) -- (nothing to undo: the first write is refused before anything changes)
      return false, whyNot
    end
  end
  M.drafts[name], M.cells[name] = nil, nil
  M.db.global.report = ("Saved %s to TSM. Undo last save in the Item Logic Editor puts it back."):format(
    table.concat(names, ", "))
  return true
end

-- Whether a source can be deleted: true, or false + why. A new one (not saved) always can; a default never; a
-- source other sources read can't (they'd stop working in TSM)
function M.CanDelete(name)
  if M.drafts[name] and not M.Sources()[name] then return true end
  if not M.Sources()[name] then return false, ("%s isn't a source."):format(tostring(name)) end
  if M.IsDefault(name) then return false, ("%s is a default and can't be deleted."):format(name) end
  local users = M.UsedBy(name)
  if #users > 0 then
    return false, ("%s is read by %s. Change those first."):format(name, table.concat(users, ", "))
  end
  return true
end

-- Whether deleting it needs TSM (and a reload): false for a new one that was never saved
function M.IsSaved(name)
  return M.Sources()[name] ~= nil
end

-- Deletes a source: a new one is just dropped; a saved one is taken out of TSM after a backup (the caller
-- reloads). true, or false + why
function M.Delete(name)
  local ok, why = M.CanDelete(name)
  if not ok then return false, why end
  M.drafts[name], M.cells[name] = nil, nil
  if not M.IsSaved(name) then return true end
  Backup("delete " .. name, { name })
  local removed, whyNot = TSM.RemoveCustomSource(name)
  if not removed then
    table.remove(M.db.global.undo, 1)
    return false, whyNot
  end
  M.db.global.report = ("Deleted %s from TSM. Undo last save in the Item Logic Editor puts it back."):format(name)
  return true
end

-- The newest backup, or nil
function M.LastBackup()
  return M.db.global.undo[1]
end

-- What undoing the newest backup puts back, in plain words (one line per source), or nil when there's none
function M.UndoText()
  local backup = M.LastBackup()
  if not backup then return nil end
  local names, lines = {}, {}
  for name in pairs(backup.sources) do names[#names + 1] = name end
  table.sort(names)
  for _, name in ipairs(names) do
    local kept = backup.sources[name]
    lines[#lines + 1] = kept.gone and (name .. ": removed (it didn't exist before)")
      or (name .. ": back to " .. kept.text)
  end
  return ("Undo \"%s\" (%s):\n%s"):format(backup.label, backup.date, table.concat(lines, "\n"))
end

-- Puts the newest backup back into TSM and drops it (the one before it is next). true, or false + why. The
-- caller reloads.
function M.Undo()
  local backup = M.LastBackup()
  if not backup then return false, "There's nothing to undo." end
  for name, kept in pairs(backup.sources) do
    local ok, why
    if kept.gone then
      ok, why = TSM.RemoveCustomSource(name)
    else
      ok, why = TSM.SetCustomSource(name, kept.text, kept.format)
    end
    if not ok then return false, why end
  end
  table.remove(M.db.global.undo, 1)
  M.db.global.report = ("Undid \"%s\" in TSM."):format(backup.label)
  return true
end

-- After the reload that wrote into TSM: one chat line saying what was done
function M.SayReport()
  local report = M.db.global.report
  if type(report) ~= "string" then return end
  M.db.global.report = nil
  M:Print(report)
end

-- ============================================================================
-- Start up
-- ============================================================================

ns.Suite.AddCommand("logic", M, "Item Logic Editor: open it (/robotools logic <flag> opens on that flag)",
  function(rest)
    M.Open(Lang.Trim(rest or ""):lower())
  end)

-- The source a flag key ("ah") is read by in TSM, for opening the window on it
function M.FlagSource(flagKey)
  return TSM.FlagSource(flagKey)
end

function M:OnEnable()
  M.CreateOptions()
  M.SayReport()
  M.OfferToOthers() -- (Window.lua: the sidebar's Logic button, and following the sidebar's picked item)
  -- Shift-click an item while the window is open: it becomes the test item
  if hooksecurefunc then
    hooksecurefunc("HandleModifiedItemClick", Core.Guard(M, "picking a test item", function(link)
      if M.IsOpen and M.IsOpen() and IsShiftKeyDown and IsShiftKeyDown() then M.SetTestItem(link) end
    end))
  end
end
