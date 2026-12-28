--[[
  RT Item Flags: the logic behind every RoboTools flag, shown as Python, and the player's own sources written the
  same way. Its window is the Flag Editor.
  Values come from TSM itself, so they always match it. The defaults are read-only: a player copies one to change it.
  This file has the settings, the defaults, the values and the test item, and makes no frames.
]]

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM
local Lang = ns.Core.Logic.Lang

--[[
  Saved settings, through M.db: account-wide, like TSM's custom sources
  global.testItem: the last test item's link
  global.sizes: { [window name] = { width, height } }, kept by the window's grip
  global.report: the chat line to say after the reload that wrote into TSM, said once
  global.backupsToMove: the old undo list, until a login can move it to Core.Backups' sources shelf
  global.undo: that list's name before schema 3. Never reuse it
]]

-- The window's frame name before and after migration 2 (frozen: a migration never changes)
local OLD_SIZE_KEY, SIZE_KEY = "RoboToolsItemLogic", "RoboTools_RTItemFlagsWindow"

local M = Core:NewModule("RTItemFlags", {
  title = "RT Item Flags",
  description = "Read the logic behind every RoboTools flag, and write your own, in Python.",
  schema = 3,
  migrations = {
    -- The window's saved size moves to its new frame name, unless one is there. A new install has no global yet
    [2] = function(saved)
      local sizes = type(saved.global) == "table" and saved.global.sizes
      if type(sizes) ~= "table" or sizes[OLD_SIZE_KEY] == nil then
        return
      end

      if sizes[SIZE_KEY] == nil then
        sizes[SIZE_KEY] = sizes[OLD_SIZE_KEY]
      end

      sizes[OLD_SIZE_KEY] = nil
    end,
    -- Undo last save's backups are set aside until a login moves them to Core.Backups (M:OnSettingsLoaded, Edit.lua)
    [3] = function(saved)
      local global = saved.global
      if type(global) ~= "table" then
        return
      end

      if global.undo ~= nil then
        global.backupsToMove = { entries = type(global.undo) == "table" and global.undo or {} }
      end

      global.undo = nil
    end,
  },
  profiles = false,
  devOnly = true, -- only the dev copy runs it for now (Core.IsHidden)
  defaults = { global = { sizes = {} }, profile = {} },
  -- Undo last save's older backups stay through a settings reset while they wait to move (Core/Engine/Reset.lua)
  keepGlobal = { Core.Backups.WAITING_KEY },
})
ns.RTItemFlags = M

-- The ways TSM shows a source's value
local FORMAT_KINDS = { gold = true, number = true, pct = true }

--[[
  Get the default logic's formulas TSM doesn't keep, as TSM text with the levers typed in: { [name] = text }.
  RT Setup writes only a short list into TSM, and the Suite has the rest (Core.Prices). Also returns TSM's own sources.
]]
local function SuiteOnly()
  local tsmSources, only = TSM.CustomSourceStrings(), {}
  for name, text in pairs(Core.Prices.FormulaTexts()) do
    if not tsmSources[name] then
      only[name] = text
    end
  end

  return only, tsmSources
end

--- Get every custom source, { [name] = text }: TSM's, and the default logic's that TSM doesn't keep
function M.Sources()
  local only, tsmSources = SuiteOnly()
  local sources = {}
  for name, text in pairs(tsmSources) do sources[name] = text end
  for name, text in pairs(only) do sources[name] = text end
  return sources
end

-- New sources not saved yet: [name] = true, or the cell text it was copied from
M.drafts = {}

-- This session's edited cell text per source, kept while the player switches between sources
M.cells = {}

-- [source text] = { tree } or { err, position }
local parsedByText = {}

--- Parse a source's text, once a session: { tree }, or { err, position } when it doesn't read
function M.Tree(text)
  local entry = parsedByText[text]
  if not entry then
    local tree, err, position = Lang.Parse(text)
    entry = { tree = tree, err = err, position = position }
    parsedByText[text] = entry
  end

  return entry
end

--- List the sources that read this one directly, from A to Z
function M.UsedBy(name)
  local users = {}
  for other, text in pairs(M.Sources()) do
    local entry = M.Tree(text)
    if other ~= name and entry.tree and Lang.Names(entry.tree)[name] then
      users[#users + 1] = other
    end
  end

  table.sort(users)
  return users
end

--- Defaults: the RoboTools flags, everything they read all the way down, and the rest of the default logic

--- Find every default source: { [name] = "flag" or "helper" }
function M.Defaults()
  local sources = M.Sources()
  local defaults, queue = {}, {}

  -- The flags, under their new or old names
  for _, flagKey in ipairs(Core.Flags.Keys()) do
    for _, name in ipairs(Core.Flags.Names(flagKey)) do
      if sources[name] and not defaults[name] then
        defaults[name] = "flag"
        queue[#queue + 1] = name
      end
    end
  end

  -- Every source they read, what those read, and so on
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

  -- The default logic's other formulas, whether a flag reads them or not
  for name in pairs(Core.Prices.FormulaTexts()) do
    if sources[name] and not defaults[name] then
      defaults[name] = "helper"
    end
  end

  return defaults
end

--- Check whether a source is a default, which is read-only
function M.IsDefault(name)
  return M.Defaults()[name] ~= nil
end

--[[
  List the window's sources: { defaults, yours }.
  defaults: the flags in suggestion order, then the helpers from A to Z. yours: the rest from A to Z, new ones included.
]]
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
    if not sources[name] then
      yours[#yours + 1] = name
    end
  end

  for _, flagKey in ipairs(Core.Flags.Keys()) do
    for _, name in ipairs(Core.Flags.Names(flagKey)) do
      if kinds[name] == "flag" then
        flags[#flags + 1] = name
      end
    end
  end

  table.sort(helpers)
  table.sort(yours)

  for _, name in ipairs(helpers) do flags[#flags + 1] = name end
  return { defaults = flags, yours = yours }
end

--- Values

--[[
  Get fn(name), which gives the TSM text to use in place of a source, or nil to leave that source as it is.
  With nothing to replace at all, there's no fn: this returns nil.
  It covers unsaved text (extra = { [name] = TSM text }), the default formulas TSM doesn't keep, and every source that
  reads one of those, all the way down. So TSM can work out values before anything is saved.
]]
function M.Subst(extra)
  local pending = SuiteOnly()
  for name, text in pairs(extra or {}) do pending[name] = text end
  if not next(pending) then
    return nil
  end

  local sources = M.Sources()
  local memo, visiting = {}, {}
  local function Text(name)
    if memo[name] ~= nil then
      return memo[name] or nil
    end

    if visiting[name] then
      return nil
    end

    local sourceText = pending[name] or sources[name]
    if not sourceText then
      return nil
    end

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

-- A source with one of these in its name shows as a number when it has no TSM format
local NUMBER_SOURCE_WORDS = { "num", "rate", "sold", "quality", "level", "pct", "qty", "count" }

--- Work out what kind of value a part gives, for showing it: "gold", "pct" or "number"
function M.Kind(node, formats)
  local kind = node.kind
  if kind == "money" then
    return "gold"
  end

  if kind == "num" then
    return "number"
  end

  if kind == "neg" then
    return M.Kind(node.arg, formats)
  end

  if kind == "var" then
    local format = formats and formats[node.value]
    if format then
      return format == "pct" and "pct" or (format == "number" and "number" or "gold")
    end

    for _, word in ipairs(NUMBER_SOURCE_WORDS) do
      if node.value:find(word, 1, true) then
        return "number"
      end
    end

    return "gold"
  end

  if kind == "op" then
    if node.operator == "%" then
      return M.Kind(node.right, formats)
    end

    if node.operator == "^" then
      return "number"
    end

    if node.operator == "*" or node.operator == "/" then
      if node.left.kind == "num" then
        return M.Kind(node.right, formats)
      end

      return M.Kind(node.left, formats)
    end

    return M.Kind(node.left, formats)
  end

  if Lang.IsIf(node) then
    local segments = Lang.Chain(node)
    return M.Kind(segments[1].value, formats)
  end

  if node.value == "convert" then
    return "gold"
  end

  if Lang.FUNCTIONS[node.value] then
    return M.Kind(node.args[1], formats)
  end

  -- A source with an item argument
  return M.Kind({ kind = "var", value = node.value }, formats)
end

--- Write a value as text: whole, or two decimals with no trailing zeros (Python.lua's own keeps six, for code)
local function NumberText(number)
  if number == math.floor(number) then
    return tostring(number)
  end
  return (("%.2f"):format(number):gsub("0+$", ""):gsub("%.$", ""))
end

--- Get every source's TSM format ("gold", "number" or "pct"), with extra = { [name] = format } on top
function M.Formats(extra)
  local formats = TSM.CustomSources()
  local suiteFormats = Core.Prices.Formats()
  for name in pairs(SuiteOnly()) do
    formats[name] = suiteFormats[name] or "gold"
  end

  for name, format in pairs(extra or {}) do formats[name] = format end
  return formats
end

--[[
  Get a source's format: TSM's, or the Suite's for a default TSM doesn't keep, and gold when it has none.
  A new source takes what its formula gives when its tree is passed ("30" is a number), else gold like TSM.
]]
function M.FormatOf(name, tree)
  if M.Sources()[name] then
    return M.Formats()[name] or "gold"
  end

  if tree then
    local kind = M.Kind(tree, M.Formats())
    if FORMAT_KINDS[kind] then
      return kind
    end
  end

  return "gold"
end

local NO_VALUE_TEXT = "-"

--- Write a value as text for its kind: 12g 34s, 93% or 30, and "-" when there's none
function M.Format(value, kind)
  if type(value) ~= "number" then
    return NO_VALUE_TEXT
  end

  if kind == "gold" then
    return Core.Item.MoneyText(value)
  end

  if kind == "pct" then
    return NumberText(value) .. "%"
  end

  return NumberText(value)
end

local COMPARE = {
  [">="] = function(a, b) return a >= b end,
  [">"] = function(a, b) return a > b end,
  ["<="] = function(a, b) return a <= b end,
  ["<"] = function(a, b) return a < b end,
  ["=="] = function(a, b) return a == b end,
}

--[[
  Build a source's lines for the window, or return nil, the error and its position when it can't be read.
  text: the source's text, or a cell's compiled tree. extra: a cell's unsaved text (M.Subst).
  rename: how names read (Python.rename). extraFormats: a cell's formats for names TSM doesn't have yet.

  With a test item, a line that shows a part (its node) also gets value (as text), and empty = true when TSM has none.
  An "if" line gets its comparison as the value, and verdict = "yes", "no" or "none" (a side has no value).
  A line in a branch TSM didn't take gets dim = true.
]]
function M.View(text, itemString, extra, rename, extraFormats)
  local tree
  if type(text) == "table" then
    tree = text
  else
    local entry = M.Tree(text)
    if not entry.tree then
      return nil, entry.err, entry.position
    end

    tree = entry.tree
  end

  Lang.Python.rename = rename
  local lines, chains = Lang.Python.Lines(tree)
  Lang.Python.rename = nil

  if not itemString then
    return lines
  end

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
    if taken[owner] ~= nil then
      return taken[owner]
    end

    -- 0 means nothing taken, so TSM gives no value
    local result = 0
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

      -- A plain number on either side wins over gold: a uvar with no TSM format shows as gold, so 30 would read "30c"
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

--- Test item

--- Get the test item's link and its TSM item string, or nil
function M.TestItem()
  local link = M.db.global.testItem
  if type(link) ~= "string" then
    return nil
  end
  return link, TSM.ItemString(link)
end

--- Set the test item, or clear it when link isn't an item's, and refresh the window
function M.SetTestItem(link)
  if Core.Item.LinkItemID(link) then
    M.db.global.testItem = link
  else
    M.db.global.testItem = nil
  end

  if M.Refresh then
    M.Refresh()
  end
end

--- Start up

local function OpenFlagEditor(rest)
  M.Open(Lang.Trim(rest or ""):lower())
end

ns.Suite.AddCommand(
  "flags",
  M,
  'RT Item Flags: open the Flag Editor ("flags <flag>" opens on that flag)',
  OpenFlagEditor
)
ns.Suite.AddCommand("logic", M, "RT Item Flags: the old name of /rts flags", OpenFlagEditor, true)

function M:OnEnable()
  M.CreateOptions()
  M.SayReport()
  M.OfferToOthers()

  -- Shift-click an item while the window is open, and it becomes the test item
  if hooksecurefunc then
    hooksecurefunc(
      "HandleModifiedItemClick",
      Core.Guard(M, "picking a test item", function(link)
        if M.IsOpen and M.IsOpen() and IsShiftKeyDown and IsShiftKeyDown() then
          M.SetTestItem(link)
        end
      end)
    )
  end
end
