--[[
  RT Item Flags: the logic behind every RoboTools flag, shown as Python in the Flag Editor, and the player's own
  sources. The defaults are read-only: a player copies one to change it.
]]

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM
local Lang = ns.Core.Logic.Lang

--[[
  Saved settings, account-wide
  global.testItem: the last test item's link
  global.sizes: { [window name] = { width, height } }
  global.report: the chat line to say after the reload that wrote into TSM
  global.backupsToMove: the old undo list, until a login can move it to Core.Backups
  global.undo: that list's name before schema 3. Never reuse it
]]

-- The window's frame name before and after migration 2 (frozen: a migration never changes)
local OLD_SIZE_KEY, SIZE_KEY = "RoboToolsItemLogic", "RoboTools_RTItemFlagsWindow"

local M = Core:NewModule("RTItemFlags", {
  title = "RT Item Flags",
  description = "Read the logic behind every RoboTools flag, and write your own, in Python.",
  schema = 3,
  migrations = {
    -- The window's saved size moves to its new frame name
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
    -- The old undo list is set aside until a login moves it to Core.Backups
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
  devOnly = true, -- only the dev copy runs it for now
  defaults = { global = { sizes = {} }, profile = {} },
  -- The old undo list stays through a settings reset while it waits to move
  keepGlobal = { Core.Backups.WAITING_KEY },
})
ns.RTItemFlags = M

local FORMAT_KINDS = { gold = true, number = true, pct = true }

--- Get the default logic's formulas that TSM doesn't keep, { [name] = text }, and TSM's own sources
local function SuiteOnly()
  local tsmSources, only = TSM.CustomSourceStrings(), {}
  for name, text in pairs(Core.Prices.FormulaTexts()) do
    if not tsmSources[name] then
      only[name] = text
    end
  end

  return only, tsmSources
end

--- Get every custom source, { [name] = text }, TSM's and the default logic's
function M.Sources()
  local only, tsmSources = SuiteOnly()
  local sources = {}
  for name, text in pairs(tsmSources) do sources[name] = text end
  for name, text in pairs(only) do sources[name] = text end
  return sources
end

-- New sources not saved yet: [name] = true, or the cell text it was copied from
M.drafts = {}

-- This session's edited cell text per source
M.cells = {}

-- [source text] = { tree } or { err, position }
local parsedByText = {}

--- Parse a source's text: { tree }, or { err, position } when it doesn't read
function M.Tree(text)
  local entry = parsedByText[text]
  if not entry then
    local tree, err, position = Lang.Parse(text)
    entry = { tree = tree, err = err, position = position }
    parsedByText[text] = entry
  end

  return entry
end

--- List the sources that read this one directly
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

--- Defaults

--- Find every default source: { [name] = "flag" or "helper" }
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

  -- The default logic's other formulas
  for name in pairs(Core.Prices.FormulaTexts()) do
    if sources[name] and not defaults[name] then
      defaults[name] = "helper"
    end
  end

  return defaults
end

function M.IsDefault(name)
  return M.Defaults()[name] ~= nil
end

--- List the window's sources: { defaults, yours }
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

--- Get fn(name), the TSM text to put in for a source TSM lacks, has older text of, or that reads one of those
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

--- Work out what kind of value a part gives: "gold", "pct" or "number"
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

  return M.Kind({ kind = "var", value = node.value }, formats)
end

--- Write a number whole, or with up to two decimals
local function NumberText(number)
  if number == math.floor(number) then
    return tostring(number)
  end
  return (("%.2f"):format(number):gsub("0+$", ""):gsub("%.$", ""))
end

--- Get every source's TSM format, with extra on top
function M.Formats(extra)
  local formats = TSM.CustomSources()
  local suiteFormats = Core.Prices.Formats()
  for name in pairs(SuiteOnly()) do
    formats[name] = suiteFormats[name] or "gold"
  end

  for name, format in pairs(extra or {}) do formats[name] = format end
  return formats
end

--- Get a source's format. A new one's comes from tree, its formula, when given, and gold is the fallback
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

--- Write a value as text for its kind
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

--- Build a source's lines for the window, each with its value for the test item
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

      -- A plain number wins over gold: a uvar with no TSM format shows as gold, so 30 would read "30c"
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

--- Get the test item's link and its TSM item string
function M.TestItem()
  local link = M.db.global.testItem
  if type(link) ~= "string" then
    return nil
  end
  return link, TSM.ItemString(link)
end

--- Set the test item, or clear it when link isn't an item's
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
