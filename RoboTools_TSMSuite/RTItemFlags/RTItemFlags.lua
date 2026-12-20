-- RT Item Flags (RoboTools: TSM Enhancement Suite module; its window is the Flag Editor): read the logic behind
-- every RoboTools flag as Python, one part per line, with each line's live value for a test item, and write your
-- own sources the same way. The three default flags and everything they read are read-only: a player copies
-- one into a source of their own to change it.
-- Values come from TSM itself (TSM_API.GetCustomPriceValue on each part's own TSM text), so they always match
-- TSM. The default logic's formulas TSM doesn't keep (RT Setup writes only a short list) are typed into that
-- text from the Suite's (Core.Prices), levers as numbers. Writing into TSM (Save, Delete, Undo last save) always
-- asks first, keeps a backup, then reloads.
-- Files, logic (they never make frames): Python.lua and Compile.lua (the language layer, on the core's
-- Logic/Lang.lua), this file (the defaults, values, the test item), Edit.lua (names, cells, Run, saving and undo).
-- Files, UI: Window.lua (what the window shows and does), Frame.lua (its frames), Options.lua (its settings page).

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM
local Lang = ns.Core.Logic.Lang

-- ============================================================================
-- Saved settings: RoboTools_TSMSuiteDB.modules.RTItemFlags (account-wide, like TSM's custom sources; the key was
-- ItemLogic until the module took its RT name, the root migration 3 in Suite.lua moves it. A backup made before
-- then keeps its part under the old key, and a Restore leaves this module as it is: that part held only how the
-- window was left, never the undo list)
--   schema = 3 (1: first saved settings;
--     2: the window's saved size follows its new frame name;
--     3: Undo last save's backups move to their own saved table, Core.Backups' sources shelf: global.undo is set
--     aside as global.backupsToMove = { entries } and the login moves it there; never reuse undo)
--   global.testItem = the last test item's link
--   global.sizes = { [window name] = { width, height } } the window's grip keeps its size here
--   global.backupsToMove = the old undo list, until the login after the upgrade moves it (only while the backups'
--     table can't take it: one a newer version saved)
--   Undo last save's backups (not here since schema 3): the entries of Core.Backups' sources shelf, offered in
--     Edit.lua, newest first, 10 kept: { label, date, sources = { [name] = { text, format } or { gone = true } } },
--     what every source a save or delete touched held just before (the backup "Undo last save" puts back)
--   global.report = the chat line to say after the reload that wrote into TSM (said once, then cleared)
-- ============================================================================

-- What migration 2 renames (frozen: migrations never change): the window's old frame name, which keyed global.sizes
local OLD_SIZE_KEY, SIZE_KEY = "RoboToolsItemLogic", "RoboTools_RTItemFlagsWindow"

local M = Core:NewModule("RTItemFlags", {
  title = "RT Item Flags",
  description = "Read the logic behind every RoboTools flag, and write your own, in Python.",
  schema = 3,
  migrations = {
    -- 2: the window's saved size moves to its new frame name (a size already saved under the new name wins). A new
    -- install has no global table yet.
    [2] = function(saved)
      local sizes = type(saved.global) == "table" and saved.global.sizes
      if type(sizes) ~= "table" or sizes[OLD_SIZE_KEY] == nil then return end
      if sizes[SIZE_KEY] == nil then sizes[SIZE_KEY] = sizes[OLD_SIZE_KEY] end
      sizes[OLD_SIZE_KEY] = nil
    end,
    -- 3: Undo last save's backups leave the main settings for their own saved table. Here the list is only set
    -- aside, as it was, under backupsToMove; the login moves it onto Core.Backups' sources shelf (Edit.lua,
    -- M:OnSettingsLoaded). Never reuse undo. (A backup's own settings part never held it; a new install has none.)
    [3] = function(saved)
      local global = saved.global
      if type(global) ~= "table" then return end
      if global.undo ~= nil then
        global.backupsToMove = { entries = type(global.undo) == "table" and global.undo or {} }
      end
      global.undo = nil
    end,
  },
  profiles = false,
  devOnly = true, -- (not for players yet: only the dev copy runs it, Core.IsHidden)
  defaults = { global = { sizes = {} }, profile = {} },
  -- (Undo last save's older backups, while they still wait to move to their own table, stay through Reset RoboTools
  -- Settings and a Restore, Core/Engine/Reset.lua)
  keepGlobal = { Core.Backups.WAITING_KEY },
  -- (how its window was left, the last test item and the line after a save: a backup's "(Active)" doesn't compare
  -- them, Core/Engine/Reset.lua)
  windowState = { "sizes", "testItem", "report" },
})
ns.RTItemFlags = M

local FORMAT_KINDS = { gold = true, number = true, pct = true } -- the ways TSM shows a source's value

-- The default logic's formulas TSM doesn't keep (RT Setup writes only the short list into TSM; the Suite has the
-- rest, Core.Prices), as TSM text with the levers typed in: { [name] = string }. Then TSM's own custom sources.
local function SuiteOnly()
  local tsmSources, only = TSM.CustomSourceStrings(), {}
  for name, text in pairs(Core.Prices.FormulaTexts()) do
    if not tsmSources[name] then only[name] = text end
  end
  return only, tsmSources
end

-- Every custom source, { [name] = string }: TSM's, and the default logic's that TSM doesn't keep
function M.Sources()
  local only, tsmSources = SuiteOnly()
  local sources = {}
  for name, text in pairs(tsmSources) do sources[name] = text end
  for name, text in pairs(only) do sources[name] = text end
  return sources
end

M.drafts = {} -- new sources not saved yet: name -> true, or the cell text it was copied from
M.cells = {} -- this session's edited cell text per source (kept while you switch between sources)

local parsedByText = {} -- source text -> { tree } or { err, position }

-- The parsed tree for a source's text: { tree }, or { err, position } when it doesn't read (kept per text, so a
-- source is parsed once a session)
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
-- Defaults: the RoboTools flags and everything they read, all the way down, and the rest of the default logic
-- (read-only)
-- ============================================================================

-- { [name] = "flag" or "helper" } for every default source: the three flags (under their new or old name), then
-- every source they read, and those read, and so on, then the default logic's other formulas.
function M.Defaults()
  local sources = M.Sources()
  local defaults, queue = {}, {}
  for _, flagKey in ipairs(Core.Flags.Keys()) do
    for _, name in ipairs(Core.Flags.Names(flagKey)) do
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
  -- (every other name of the default logic too: the Suite's formulas are defaults whether a flag reads them or not)
  for name in pairs(Core.Prices.FormulaTexts()) do
    if sources[name] and not defaults[name] then defaults[name] = "helper" end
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
  local kinds, sources = M.Defaults(), M.Sources()
  local flags, helpers, yours = {}, {}, {}
  for name in pairs(sources) do
    if kinds[name] == "helper" then
      helpers[#helpers + 1] = name
    elseif not kinds[name] then
      yours[#yours + 1] = name
    end
  end
  for name in pairs(M.drafts) do
    if not sources[name] then yours[#yours + 1] = name end
  end
  for _, flagKey in ipairs(Core.Flags.Keys()) do
    for _, name in ipairs(Core.Flags.Names(flagKey)) do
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
-- and checks see them before they're saved. The default logic's formulas TSM doesn't keep are typed in the same way,
-- so TSM can work them out. nil = nothing unsaved and nothing missing.
function M.Subst(extra)
  local pending = SuiteOnly()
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

-- A value as text: whole, or two decimals with no trailing zeros. (The Python view has a NumberText of its own that
-- keeps six: it writes a number into code, this one shows a value.)
local function NumberText(number)
  if number == math.floor(number) then return tostring(number) end
  return (("%.2f"):format(number):gsub("0+$", ""):gsub("%.$", ""))
end

-- Every source's TSM format ("gold" / "number" / "pct"), with extra = { [name] = format } on top
function M.Formats(extra)
  local formats = TSM.CustomSources()
  local suiteFormats = Core.Prices.Formats()
  for name in pairs(SuiteOnly()) do formats[name] = suiteFormats[name] or "gold" end
  for name, format in pairs(extra or {}) do formats[name] = format end
  return formats
end

-- A source's format: TSM's, or the Suite's for a default TSM doesn't keep (gold when there's none); for a new one,
-- what its formula gives when tree is passed ("30" -> number), else gold like TSM
function M.FormatOf(name, tree)
  if M.Sources()[name] then return M.Formats()[name] or "gold" end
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
  if kind == "gold" then return Core.Item.MoneyText(value) end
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
      values[node] = Core.Prices.Provided(Lang.ToTSM(node, substitute), itemString) or false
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

-- Sets the test item (a link; anything else clears it) and refreshes the window
function M.SetTestItem(link)
  if Core.Item.LinkItemID(link) then
    M.db.global.testItem = link
  else
    M.db.global.testItem = nil
  end
  if M.Refresh then M.Refresh() end
end

-- ============================================================================
-- Start up
-- ============================================================================

local function OpenFlagEditor(rest)
  M.Open(Lang.Trim(rest or ""):lower())
end
ns.Suite.AddCommand("flags", M, "RT Item Flags: open the Flag Editor (\"flags <flag>\" opens on that flag)",
  OpenFlagEditor)
ns.Suite.AddCommand("logic", M, "RT Item Flags: the old name of /rts flags", OpenFlagEditor, true)

function M:OnEnable()
  M.CreateOptions()
  M.SayReport()
  M.OfferToOthers() -- (Window.lua: what it follows from other modules through the core)
  -- Shift-click an item while the window is open: it becomes the test item
  if hooksecurefunc then
    hooksecurefunc("HandleModifiedItemClick", Core.Guard(M, "picking a test item", function(link)
      if M.IsOpen and M.IsOpen() and IsShiftKeyDown and IsShiftKeyDown() then M.SetTestItem(link) end
    end))
  end
end
