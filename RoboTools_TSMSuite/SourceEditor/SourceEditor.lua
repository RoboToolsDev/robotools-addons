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
--   global.report = { what = "saved" / "undone", names = { ... } }: one chat line after the reload, then cleared
-- ============================================================================

local M = Core:NewModule("SourceEditor", {
  title = "Source Editor",
  description = "Read any TSM custom source as Python with live values, and tune your uvars.",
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
  for name in pairs(M.Sources()) do
    if M.IsUvar(name) then uvars[#uvars + 1] = name else others[#others + 1] = name end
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

-- With unsaved uvar edits: fn(name) -> the TSM text to use instead of that source, for an edited uvar and for
-- every source that reads one (all the way down), so values show the edits before they're saved. nil = none.
function M.Subst()
  if not next(M.edits) then return nil end
  local sources = M.Sources()
  local memo, visiting = {}, {}
  local function Text(name)
    if M.edits[name] then return M.edits[name] end
    if memo[name] ~= nil then return memo[name] or nil end
    local src = sources[name]
    if not src or visiting[name] then return nil end
    visiting[name] = true
    local result = false
    local entry = M.Tree(src)
    if entry.tree then
      for dep in pairs(Lang.Names(entry.tree)) do
        if sources[dep] and Text(dep) then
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
function M.View(text, itemString)
  local entry = M.Tree(text)
  if not entry.tree then return nil, entry.err, entry.pos end
  local lines, chains = Lang.Python.Lines(entry.tree)
  if not itemString then return lines end
  local subst = M.Subst()
  local formats = TSM.CustomSources()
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
-- uvars: edit, save (+ reload), undo the last save
-- ============================================================================

-- { { name, saved = text, edit = unsaved text or nil, ok, why, usedBy = { ... } }, ... } a-z
function M.Uvars()
  local sources, out = M.Sources(), {}
  for _, name in ipairs(M.Names().uvars) do
    local edit = M.edits[name]
    local ok, why = true, nil
    if edit then ok, why = M.CheckValue(edit) end
    out[#out + 1] = { name = name, saved = sources[name], edit = edit, ok = ok, why = why, usedBy = M.UsedBy(name) }
  end
  return out
end

-- Whether TSM accepts a value: true, or false + why (in plain words)
function M.CheckValue(text)
  text = Lang.Trim(text or "")
  if text == "" then return false, "empty" end
  local tree, err = Lang.Parse(text)
  if not tree then return false, err end
  local ok, tsmWhy = TSM.IsPriceValid(text)
  if not ok then return false, tsmWhy or "TSM doesn't accept it" end
  return true
end

-- An unsaved value for a uvar (the saved value, or blank, clears it)
function M.SetEdit(name, text)
  text = Lang.Trim(text or ""):lower()
  local saved = M.Sources()[name]
  if text == "" or text == saved then
    M.edits[name] = nil
  else
    M.edits[name] = text
  end
end

function M.HasEdits()
  return next(M.edits) ~= nil
end

-- Saves every unsaved uvar value into TSM. true, or false + why. The caller reloads the UI.
function M.SaveEdits()
  if not M.HasEdits() then return false, "Nothing to save." end
  for name, text in pairs(M.edits) do
    local ok, why = M.CheckValue(text)
    if not ok then return false, ("%s: %s. Nothing was saved."):format(name, tostring(why)) end
  end
  local sources, why = TSM.WritableSources()
  if not sources then return false, why end
  local before, names = {}, {}
  for name, text in pairs(M.edits) do
    before[name] = sources[name]
    sources[name] = text
    names[#names + 1] = ("%s = %s"):format(name, text)
  end
  table.sort(names)
  M.db.global.lastSave = before
  M.db.global.report = { what = "saved", names = names }
  M.edits = {}
  return true
end

-- Puts back the values from before the last Save. true, or false + why. The caller reloads the UI.
function M.UndoLastSave()
  local before = M.db.global.lastSave
  if type(before) ~= "table" or not next(before) then return false, "No save to undo." end
  local sources, why = TSM.WritableSources()
  if not sources then return false, why end
  local names = {}
  for name, text in pairs(before) do
    sources[name] = text
    names[#names + 1] = ("%s = %s"):format(name, tostring(text))
  end
  table.sort(names)
  M.db.global.lastSave = nil
  M.db.global.report = { what = "undone", names = names }
  M.edits = {}
  return true
end

function M.SayReport()
  local r = M.db.global.report
  if type(r) ~= "table" then return end
  M.db.global.report = nil
  local list = type(r.names) == "table" and table.concat(r.names, ", ") or ""
  M:Print((r.what == "undone" and "Undid the last save: %s." or "Saved %s."):format(list))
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
