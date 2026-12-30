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

local FORMAT_KINDS = { gold = true, number = true, pct = true }
-- A source with one of these in its name shows as a number when it has no TSM format
local NUMBER_SOURCE_WORDS = { "num", "rate", "sold", "quality", "level", "pct", "qty", "count" }
local NO_VALUE_TEXT = "-"
local COMPARE = {
  [">="] = function(a, b) return a >= b end,
  [">"] = function(a, b) return a > b end,
  ["<="] = function(a, b) return a <= b end,
  ["<"] = function(a, b) return a < b end,
  ["=="] = function(a, b) return a == b end,
}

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

--- Get the default logic's formulas that TSM doesn't keep, { [name] = text }, and TSM's own sources
local function GetSuiteOnlySources()
  local tsmSources, suiteOnlySources = TSM.GetCustomSourceStrings(), {}
  for name, text in pairs(Core.Prices.GetFormulaTexts()) do
    if not tsmSources[name] then
      suiteOnlySources[name] = text
    end
  end

  return suiteOnlySources, tsmSources
end

--- Get every custom source, { [name] = text }, TSM's and the default logic's
function M.GetSources()
  local suiteOnlySources, tsmSources = GetSuiteOnlySources()
  local sources = {}
  for name, text in pairs(tsmSources) do sources[name] = text end
  for name, text in pairs(suiteOnlySources) do sources[name] = text end
  return sources
end

-- New sources not saved yet: [name] = true, or the cell text it was copied from
M.drafts = {}

-- This session's edited cell text per source
M.cells = {}

-- [source text] = { tree } or { reason, position }
local parsedByText = {}

--- Parse a source's text: { tree }, or { reason, position } when it doesn't read
function M.ParseTree(text)
  local entry = parsedByText[text]
  if not entry then
    local tree, reason, position = Lang.Parse(text)
    entry = { tree = tree, reason = reason, position = position }
    parsedByText[text] = entry
  end

  return entry
end

--- List the sources that read this one directly
function M.GetSourceReaders(name)
  local readers = {}
  for otherName, text in pairs(M.GetSources()) do
    local entry = M.ParseTree(text)
    if otherName ~= name and entry.tree and Lang.CollectNames(entry.tree)[name] then
      readers[#readers + 1] = otherName
    end
  end

  table.sort(readers)
  return readers
end

--- Defaults

--- Add every flag's own source, under each name it goes by, to the defaults and the queue
local function AddFlagSources(defaults, queue, sources)
  for _, flagKey in ipairs(Core.Flags.GetKeys()) do
    for _, name in ipairs(Core.Flags.GetNames(flagKey)) do
      if sources[name] and not defaults[name] then
        defaults[name] = "flag"
        queue[#queue + 1] = name
      end
    end
  end
end

--- Add the sources one of the defaults reads
local function AddReadSources(defaults, queue, sources, name)
  local entry = M.ParseTree(sources[name])
  if not entry.tree then
    return
  end

  for dependency in pairs(Lang.CollectNames(entry.tree)) do
    if sources[dependency] and not defaults[dependency] then
      defaults[dependency] = "helper"
      queue[#queue + 1] = dependency
    end
  end
end

--- Find every default source: { [name] = "flag" or "helper" }
function M.GetDefaults()
  local sources = M.GetSources()
  local defaults, queue = {}, {}
  AddFlagSources(defaults, queue, sources)

  -- Every source they read, what those read, and so on
  local index = 1
  while queue[index] do
    AddReadSources(defaults, queue, sources, queue[index])
    index = index + 1
  end

  -- The default logic's other formulas
  for name in pairs(Core.Prices.GetFormulaTexts()) do
    if sources[name] and not defaults[name] then
      defaults[name] = "helper"
    end
  end

  return defaults
end

function M.IsDefault(name)
  return M.GetDefaults()[name] ~= nil
end

--- List the window's sources: { defaults, yours }
function M.GetListing()
  local kinds, sources = M.GetDefaults(), M.GetSources()
  local defaultNames, helpers, yourSources = {}, {}, {}
  for name in pairs(sources) do
    if kinds[name] == "helper" then
      helpers[#helpers + 1] = name
    elseif not kinds[name] then
      yourSources[#yourSources + 1] = name
    end
  end

  for name in pairs(M.drafts) do
    if not sources[name] then
      yourSources[#yourSources + 1] = name
    end
  end

  for _, flagKey in ipairs(Core.Flags.GetKeys()) do
    for _, name in ipairs(Core.Flags.GetNames(flagKey)) do
      if kinds[name] == "flag" then
        defaultNames[#defaultNames + 1] = name
      end
    end
  end

  table.sort(helpers)
  table.sort(yourSources)

  for _, name in ipairs(helpers) do defaultNames[#defaultNames + 1] = name end
  return { defaults = defaultNames, yours = yourSources }
end

--- Values

--- Check whether a tree reads a source whose text has to be put in
local function DoesReadSubstituted(tree, pendingSources, sources, getSubstituteText)
  for dependency in pairs(Lang.CollectNames(tree)) do
    if (pendingSources[dependency] or sources[dependency]) and getSubstituteText(dependency) then
      return true
    end
  end

  return false
end

--[[
  Create callback(name), which gives the TSM text to put in for a source: one TSM lacks or has older text of, or one
  that reads such a source. It's nil when nothing needs putting in
]]
function M.CreateSubstitute(extraSources)
  local pendingSources = GetSuiteOnlySources()
  for name, text in pairs(extraSources or {}) do pendingSources[name] = text end
  if not next(pendingSources) then
    return nil
  end

  local sources = M.GetSources()
  -- false for a source that needs nothing put in
  local textByName, visiting = {}, {}
  local function GetSubstituteText(name)
    if textByName[name] ~= nil then
      return textByName[name] or nil
    end

    -- Sources that read each other would go round for ever
    if visiting[name] then
      return nil
    end

    local sourceText = pendingSources[name] or sources[name]
    if not sourceText then
      return nil
    end

    visiting[name] = true
    local substituteText = false
    local tree = M.ParseTree(sourceText).tree
    if pendingSources[name] then
      substituteText = sourceText
      if tree then
        substituteText = Lang.WriteTSM(tree, GetSubstituteText)
      end
    elseif tree and DoesReadSubstituted(tree, pendingSources, sources, GetSubstituteText) then
      substituteText = Lang.WriteTSM(tree, GetSubstituteText)
    end

    visiting[name] = nil
    textByName[name] = substituteText
    return substituteText or nil
  end

  return GetSubstituteText
end

--- Work out a source's kind from its TSM format, else from the words in its name
local function GetSourceKind(name, formats)
  local format = formats and formats[name]
  if format then
    return FORMAT_KINDS[format] and format or "gold"
  end

  for _, word in ipairs(NUMBER_SOURCE_WORDS) do
    if name:find(word, 1, true) then
      return "number"
    end
  end

  return "gold"
end

--- Work out what kind of value two sides and their operator give
local function GetOperationKind(node, formats)
  if node.operator == "%" then
    return M.GetValueKind(node.right, formats)
  end

  if node.operator == "^" then
    return "number"
  end

  -- In 2 * dbmarket the plain number only scales the other side
  if (node.operator == "*" or node.operator == "/") and node.left.kind == "num" then
    return M.GetValueKind(node.right, formats)
  end

  return M.GetValueKind(node.left, formats)
end

--- Work out what kind of value a part gives: "gold", "pct" or "number"
function M.GetValueKind(node, formats)
  local kind = node.kind
  if kind == "money" then
    return "gold"
  end

  if kind == "num" then
    return "number"
  end

  if kind == "neg" then
    return M.GetValueKind(node.arg, formats)
  end

  if kind == "var" then
    return GetSourceKind(node.value, formats)
  end

  if kind == "op" then
    return GetOperationKind(node, formats)
  end

  if Lang.IsIf(node) then
    local segments = Lang.GetChain(node)
    return M.GetValueKind(segments[1].value, formats)
  end

  if node.value == "convert" then
    return "gold"
  end

  if Lang.FUNCTIONS[node.value] then
    return M.GetValueKind(node.args[1], formats)
  end

  return GetSourceKind(node.value, formats)
end

--- Write a number whole, or with up to two decimals
local function WriteNumber(number)
  if number == math.floor(number) then
    return tostring(number)
  end
  return (("%.2f"):format(number):gsub("0+$", ""):gsub("%.$", ""))
end

--- Get every source's TSM format, with extraFormats on top
function M.GetFormats(extraFormats)
  local formats = TSM.GetCustomSources()
  local suiteFormats = Core.Prices.GetFormats()
  for name in pairs(GetSuiteOnlySources()) do
    formats[name] = suiteFormats[name] or "gold"
  end

  for name, format in pairs(extraFormats or {}) do formats[name] = format end
  return formats
end

--- Get a source's format. A new one's comes from tree, its formula, when given, and gold is the fallback
function M.GetFormat(name, tree)
  if M.GetSources()[name] then
    return M.GetFormats()[name] or "gold"
  end

  if tree then
    local kind = M.GetValueKind(tree, M.GetFormats())
    if FORMAT_KINDS[kind] then
      return kind
    end
  end

  return "gold"
end

--- Write a value as text for its kind
function M.FormatValue(value, kind)
  if type(value) ~= "number" then
    return NO_VALUE_TEXT
  end

  if kind == "gold" then
    return Core.Item.GetMoneyText(value)
  end

  if kind == "pct" then
    return WriteNumber(value) .. "%"
  end

  return WriteNumber(value)
end

--[[
  The values for one test item, worked out as the lines ask for them. reader = { itemString, substitute, formats,
  chains, values = { [node] = value or false }, takenBranches = { [node] = branch } }
]]

--- Get a node's value for the test item, asking the price provider once
local function GetNodeValue(reader, node)
  if reader.values[node] == nil then
    local text = Lang.WriteTSM(node, reader.substitute)
    reader.values[node] = Core.Prices.GetProvidedValue(text, reader.itemString) or false
  end

  return reader.values[node] or nil
end

--- Find which comparison is true first: one past the last for else, 0 when a side has no value
local function FindTakenSegment(reader, segments)
  for branch, segment in ipairs(segments) do
    local left, right = GetNodeValue(reader, segment.left), GetNodeValue(reader, segment.right)
    if not (left and right) then
      return 0
    end

    if COMPARE[segment.operator](left, right) then
      return branch
    end
  end

  return #segments + 1
end

--- Find which of first()'s arguments TSM takes, the first with a value, or 0
local function FindTakenArgument(reader, arguments)
  for branch, argument in ipairs(arguments) do
    if GetNodeValue(reader, argument) then
      return branch
    end
  end

  return 0
end

--- Find the branch TSM takes in a condition or first(). 0 means nothing taken, so TSM gives no value
local function FindTakenBranch(reader, owner)
  if reader.takenBranches[owner] ~= nil then
    return reader.takenBranches[owner]
  end

  local takenBranch = 0
  if Lang.IsIf(owner) then
    takenBranch = FindTakenSegment(reader, reader.chains[owner] or Lang.GetChain(owner))
  elseif owner.value == "first" then
    takenBranch = FindTakenArgument(reader, owner.args)
  end

  reader.takenBranches[owner] = takenBranch
  return takenBranch
end

--- Dim a line that sits in a branch TSM didn't take
local function MarkDimLine(reader, line)
  for _, guard in ipairs(line.guards or {}) do
    if FindTakenBranch(reader, guard.node) ~= guard.branch then
      line.isDim = true
      return
    end
  end
end

--- Give an "if" line its two values and whether it's true
local function AddComparisonResult(reader, line)
  local segment = line.comparison.segment
  local left, right = GetNodeValue(reader, segment.left), GetNodeValue(reader, segment.right)

  -- A plain number wins over gold: a uvar with no TSM format shows as gold, so 30 would read "30c"
  local kind = M.GetValueKind(segment.left, reader.formats)
  if kind == "gold" then
    kind = M.GetValueKind(segment.right, reader.formats)
  end

  if not (left and right) then
    line.comparisonResult = "none"
  else
    local isTrue = COMPARE[segment.operator](left, right)
    line.comparisonResult = isTrue and "yes" or "no"
  end

  line.value = ("%s %s %s"):format(M.FormatValue(left, kind), segment.operator, M.FormatValue(right, kind))
end

--- Give a line its dimming, its value and whether its comparison is true
local function AddLineValues(reader, line)
  MarkDimLine(reader, line)

  if line.node then
    local value = GetNodeValue(reader, line.node)
    line.value = M.FormatValue(value, M.GetValueKind(line.node, reader.formats))
    line.hasNoValue = value == nil
  end

  if line.comparison then
    AddComparisonResult(reader, line)
  end
end

--- Build a source's lines for the window, from its text or its tree, each with its value for the test item
function M.BuildView(textOrTree, itemString, extraSources, findShortName, extraFormats)
  local tree = textOrTree
  if type(textOrTree) ~= "table" then
    local entry = M.ParseTree(textOrTree)
    if not entry.tree then
      return nil, entry.reason, entry.position
    end

    tree = entry.tree
  end

  Lang.Python.findShortName = findShortName
  local lines, chains = Lang.Python.WriteLines(tree)
  Lang.Python.findShortName = nil

  if not itemString then
    return lines
  end

  local reader = {
    itemString = itemString,
    substitute = M.CreateSubstitute(extraSources),
    formats = M.GetFormats(extraFormats),
    chains = chains,
    values = {},
    takenBranches = {},
  }
  for _, line in ipairs(lines) do AddLineValues(reader, line) end

  return lines
end

--- Test item

--- Get the test item's link and its TSM item string
function M.GetTestItem()
  local link = M.db.global.testItem
  if type(link) ~= "string" then
    return nil
  end
  return link, TSM.GetItemString(link)
end

--- Set the test item, or clear it when link isn't an item's
function M.SetTestItem(link)
  if Core.Item.GetLinkItemID(link) then
    M.db.global.testItem = link
  else
    M.db.global.testItem = nil
  end

  if M.Refresh then
    M.Refresh()
  end
end

--- Start up

local function OpenFlagEditor(typedName)
  M.Open(Lang.Trim(typedName or ""):lower())
end

ns.Suite.AddCommand(
  "flags",
  M,
  'RT Item Flags: open the Flag Editor ("flags <flag>" opens on that flag)',
  OpenFlagEditor
)
ns.Suite.AddCommand("logic", M, "RT Item Flags: the old name of /rts flags", OpenFlagEditor, true)

--- Start the module: its settings page, the chat line a reload left, and the test item's two pickers
function M:OnEnable()
  M.CreateOptions()
  M.SayReport()
  M.FollowPickedItem()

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
