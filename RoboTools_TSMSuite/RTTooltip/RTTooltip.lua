--[[
  RT Tooltip: lines on item tooltips with the TSM sources the player picks, in their order. This file has the
  settings, the lines and their values, and makes no frames.
]]

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

--[[
  Saved settings, account-wide
  global.show: "always", or the key that shows our lines: "ctrl", "alt", "shift" or "custom" (one the player binds)
  global.stackKey: the same choices, for pricing the whole stack
  global.heading: the tooltip heading's text, or nil for M.HEADING
  global.headingColor: { r, g, b }, or nil for TSM's accent gold
  global.headingOff: true while the heading is off the tooltip
  global.lines: { { source, label, format, hideZero, on, color }, ... } in tooltip order, or nil for the defaults
  source: a TSM price string, "rt:suggest", or a key of M.BLOCKS, M.INFO_SOURCES or M.SECTIONS
  format: "gold", "percent", "number", "flag", "trend", "suggest", "block", "text", or a section's own (Sections.lua)
  hideZero: hides the line when the value is 0
  color: { r, g, b }, or nil for the format's own
]]

--- Make one line for the tooltip. hideZero is true unless false is passed
local function BuildLine(source, label, format, isOn, hideZero, color)
  return { source = source, label = label, format = format, on = isOn, hideZero = hideZero ~= false, color = color }
end

local LINE_COLORS = Core.Config.LINE_COLORS

local Flags, NET_SOURCES = Core.Flags, Core.Config.NET_SOURCES

local SUGGEST_SOURCE, SUGGEST_FORMAT = "rt:suggest", "suggest"

-- The blocks' names until the player renames them
local BLOCK_LABELS = { ["rt:crafting"] = "Crafting Cost", ["rt:disenchant"] = "Disenchant Value" }

-- The default lines. A value TSM has a source of its own for is read from that one, never from a custom copy of it
local DEFAULT_LINES = {
  BuildLine("vendorbuy", "Vendor Buy", "gold", true, true, LINE_COLORS.vendorBuy),
  BuildLine(NET_SOURCES.vendorSell, "Vendor Sell", "gold", true, true, LINE_COLORS.vendorSell),
  BuildLine("dbminbuyout", "Min Buyout", "gold", true),
  BuildLine("mktavgprice", "Market Avg", "trend", true),
  BuildLine("dbnumauctions", "Current Listings", "number", true),
  BuildLine("dbregionsoldperday", "Avg Sold Per Day", "number", true),
  BuildLine("saleratepct", "Sale Rate", "percent", true),
  BuildLine(SUGGEST_SOURCE, Core.Config.SUGGEST_NAME, SUGGEST_FORMAT, true),
  BuildLine("rt:crafting", BLOCK_LABELS["rt:crafting"], "block", true),
  BuildLine("rt:disenchant", BLOCK_LABELS["rt:disenchant"], "block", true),
  BuildLine("dbmarket", "Market Value", "trend", false),
  BuildLine("predictedsaleprice", "Predicted Sale", "gold", false),
  BuildLine(NET_SOURCES.ahNet, "AH Net", "gold", false),
  BuildLine(NET_SOURCES.deNet, "DE Net", "gold", false),
  BuildLine(NET_SOURCES.vendorNet, "Vendor Net", "gold", false),
  BuildLine("craftvalue", "Craft Value", "gold", false),
  BuildLine("matcostestimate", "Mat Cost", "gold", false),
  BuildLine("minpostprice", "Min Post", "gold", false),
  BuildLine("normalpostprice", "Normal Post", "gold", false),
  BuildLine("maxpostprice", "Max Post", "gold", false),
  BuildLine("dbregionsaleavg", "Region Sale Avg", "gold", false),
}

-- Readable names for RoboTools' own sources
local OUR_SOURCE_NAMES = {
  ahprofit = "AH Profit",
  crashing = "Crashing",
  defloor = "DE Floor",
  depositloss = "Deposit Loss",
  hardcrashing = "Hard Crashing",
  hardrising = "Hard Rising",
  listweight = "List Weight",
  minbuyoutcorrected = "Min Buyout (Corrected)",
  rising = "Rising",
  [NET_SOURCES.vendorFloor] = "Vendor Floor",
}
for _, line in ipairs(DEFAULT_LINES) do
  OUR_SOURCE_NAMES[line.source] = line.label
end

local MAX_TEXT = 1000 -- bytes, the longest text a linked account may send

-- The sources TSM shows a trend for, and what it compares each one to (LibTSMApp Tooltip/Internal/AuctionDB.lua)
local TREND_REFERENCE = {
  dbmarket = "dbhistorical",
  dbregionmarketavg = "dbregionhistorical",
  dbaltmarket = "dbalthistorical",
}

-- An item's values are reused this long, since tooltips redraw several times a second
local CACHE_SECONDS = 1

-- This module's format for each format TSM has for a custom source
local TSM_FORMATS = { gold = "gold", number = "number", pct = "percent" }

-- A built-in source with one of these in its name isn't a price
local NUMBER_NAME_PARTS = { "num", "rate", "sold", "quality", "level" }

--- Checks on what a linked account sends (crosses, below)

local function IsText(value)
  return Core.AccountSync.IsText(value, MAX_TEXT)
end

local function IsKeyChoice(value)
  return type(value) == "string" and Core.Keybinds.CHOICES[value] ~= nil
end

--- Check for a color a linked account sends: { r, g, b }, each 0 to 1
local function IsColor(value)
  if type(value) ~= "table" then
    return false
  end

  for index = 1, 3 do
    local part = value[index]
    if type(part) ~= "number" or part < 0 or part > 1 then
      return false
    end
  end

  return true
end

--- Check one tooltip line that a linked account sends
local function IsSentLine(line)
  return type(line) == "table"
    and IsText(line.source)
    and IsText(line.format)
    and (line.label == nil or IsText(line.label))
    and (line.color == nil or IsColor(line.color))
end

--- Check the list of lines a linked account sends
local function AreLines(lines)
  if type(lines) ~= "table" then
    return false
  end

  for index, line in pairs(lines) do
    if type(index) ~= "number" or index < 1 or index > #lines or not IsSentLine(line) then
      return false
    end
  end

  return true
end

--- Migrations

--- Change a saved Shift to Ctrl: it wasn't a Show key for a while. A newer save can have it again
local function MoveShowOffShift(saved)
  if saved.global and saved.global.show == "shift" then
    saved.global.show = "ctrl"
  end
end

--[[
  Take the flag lines out of a saved list. Returns the other lines, the spot the Suggest takes (that of the first flag
  that was on, or of the first flag, or nil with no flag lines) and whether a flag was on
]]
local function SplitOffFlagLines(lines)
  local keptLines, firstSpot, firstSpotOn = {}, nil, nil
  for _, line in ipairs(lines) do
    if Flags.GetSourceKey(line.source) then
      firstSpot = firstSpot or #keptLines + 1
      if line.on then
        firstSpotOn = firstSpotOn or #keptLines + 1
      end
    else
      keptLines[#keptLines + 1] = line
    end
  end

  return keptLines, firstSpotOn or firstSpot, firstSpotOn ~= nil
end

--- Replace the flag lines with one Suggest line
local function MergeFlagLines(saved)
  local lines = saved.global and saved.global.lines
  if type(lines) ~= "table" then
    return
  end

  local keptLines, spot, isOn = SplitOffFlagLines(lines)
  if not spot then
    return
  end

  local suggestLine = { source = "rt:suggest", label = "Suggest", format = "suggest", on = isOn, hideZero = true }
  table.insert(keptLines, spot, suggestLine)
  saved.global.lines = keptLines
end

local M = Core:NewModule("RTTooltip", {
  title = "RT Tooltip",
  order = 3, -- after RT Group Picker in every module list
  description = "Adds your choice of TSM prices to item tooltips.",
  schema = 3,
  migrations = { [2] = MoveShowOffShift, [3] = MergeFlagLines },

  profiles = false,
  defaults = { global = { show = "always", stackKey = "shift" }, profile = {} },
  -- What the player's linked accounts share
  crosses = {
    { "global.show", check = IsKeyChoice },
    { "global.stackKey", check = IsKeyChoice },
    { "global.lines", check = AreLines },
    { "global.heading", check = IsText },
    { "global.headingColor", check = IsColor },
    {
      "global.headingOff",
      check = function(value) return value == true end,
    },
  },
  -- The page's Reset button says this when it asks
  resetNote = "Your tooltip lines, headers and their order go back to RoboTools' own.",
})
ns.RTTooltip = M
M.DEFAULT_LINES, M.BLOCK_LABELS = DEFAULT_LINES, BLOCK_LABELS
M.SUGGEST_FORMAT = SUGGEST_FORMAT
M.HEADING = "Pricing Info" -- until the player renames it
M.FORMATS = { "gold", "trend", "percent", "number", "flag" }

-- Info lines: text about the item itself, [key] = { label, text(itemString) }. Only offered while debug mode is on
M.INFO_SOURCES = {}

-- The key choices both settings offer, in the order the page lists them
M.KEY_OFFERS = { "always", "ctrl", "alt", "shift", "custom" }
M.KEY_OFFERED = {}
for _, choice in ipairs(M.KEY_OFFERS) do M.KEY_OFFERED[choice] = true end

M.SHOW_ACTION = "ROBOTOOLS_RTTOOLTIP_SHOW" -- the "RT Tooltip: show prices" binding
M.STACK_ACTION = "ROBOTOOLS_RTTOOLTIP_STACK" -- the "RT Tooltip: stack total" binding

-- What the core's same-key note calls each setting
M.SHOW_LABEL, M.STACK_LABEL = "RT Tooltip: Show", "RT Tooltip: Stack total"

---@param source string|nil
---@return boolean
function M.IsSuggest(source)
  return strtrim(source or ""):lower() == SUGGEST_SOURCE
end

--- Get the lines in use: the player's own, or the defaults until they edit them
function M.GetLines()
  return M.db.global.lines or DEFAULT_LINES
end

local function CopyColor(color)
  return type(color) == "table" and { color[1], color[2], color[3] } or nil
end

M.CopyColor = CopyColor

--- Copy a line, with on and hideZero as true or false
local function CopyLine(line)
  return {
    source = line.source,
    label = line.label,
    format = line.format,
    on = line.on and true or false,
    hideZero = line.hideZero and true or false,
    color = CopyColor(line.color),
  }
end

--- Copy a list of lines, so it's safe to edit
function M.CopyLines(lines)
  local copy = {}
  for index, line in ipairs(lines) do copy[index] = CopyLine(line) end
  return copy
end

local function IsSameColor(a, b)
  if a == nil or b == nil then
    return a == b
  end
  return a[1] == b[1] and a[2] == b[2] and a[3] == b[3]
end

M.IsSameColor = IsSameColor

--- Check whether two lines show the same thing, on or off aside
local function IsSameLine(a, b)
  return a.source == b.source
    and a.label == b.label
    and a.format == b.format
    and (a.hideZero and true) == (b.hideZero and true)
    and IsSameColor(a.color, b.color)
end

--- Split a list into its on lines in order, and its off lines by source name
local function SplitByShown(lines)
  local shownLines, hiddenBySource = {}, {}
  for _, line in ipairs(lines) do
    if line.on then
      shownLines[#shownLines + 1] = line
    else
      hiddenBySource[(line.source or ""):lower()] = line
    end
  end

  return shownLines, hiddenBySource
end

--- Check whether two sets of off lines are the same, by source name
local function HasSameHiddenLines(hiddenA, hiddenB)
  for source, line in pairs(hiddenA) do
    if not hiddenB[source] or not IsSameLine(line, hiddenB[source]) then
      return false
    end
  end

  for source in pairs(hiddenB) do
    if not hiddenA[source] then
      return false
    end
  end

  return true
end

--- Check whether two lists have the same on lines in the same order, and the same off lines in any order
function M.HasSameLines(linesA, linesB)
  local shownA, hiddenA = SplitByShown(linesA)
  local shownB, hiddenB = SplitByShown(linesB)
  if #shownA ~= #shownB then
    return false
  end

  for index, line in ipairs(shownA) do
    if not IsSameLine(line, shownB[index]) then
      return false
    end
  end

  return HasSameHiddenLines(hiddenA, hiddenB)
end

--- Save a list of lines. One that matches the defaults is saved as nil, so later default changes reach it
function M.SaveLines(lines)
  M.db.global.lines = not M.HasSameLines(lines, DEFAULT_LINES) and M.CopyLines(lines) or nil
  M.OnSettingsChanged()
end

--- Check whether TSM itself shows a trend for a source
function M.HasTSMTrend(source)
  return TREND_REFERENCE[strtrim(source or ""):lower()] ~= nil
end

--- Get the source a Gold + trend line compares to
function M.GetTrendReference(source)
  return TREND_REFERENCE[strtrim(source or ""):lower()] or "dbhistorical"
end

-- Tell the core which keys these settings hold, for its "Same key as" note
Core.Keybinds.UseChoice(M, M.SHOW_LABEL, function()
  return M.db and M.db.global.show
end)

Core.Keybinds.UseChoice(M, M.STACK_LABEL, function()
  return M.db and M.db.global.stackKey
end)

function M.GetHeading()
  local heading = M.db.global.heading
  return type(heading) == "string" and heading ~= "" and heading or M.HEADING
end

--- Check whether the tooltip shows the heading
function M.IsHeadingOn()
  return not M.db.global.headingOff
end

--- Save what the page's editor has: the heading as a line (M.BuildHeadingLine), and the lines
function M.SaveLook(headingLine, lines)
  local saved, heading = M.db.global, headingLine.label
  saved.heading = (heading and heading ~= "" and heading ~= M.HEADING) and heading or nil
  saved.headingColor = CopyColor(headingLine.color)
  saved.headingOff = not headingLine.on or nil
  M.SaveLines(lines)
end

--- Sources for the options page

--- Guess the format a built-in source starts with from its name
local function GuessBuiltInFormat(sourceName)
  for _, part in ipairs(NUMBER_NAME_PARTS) do
    if sourceName:find(part) then
      return "number"
    end
  end

  return "gold"
end

--- Get TSM's custom sources, and the default logic's names TSM doesn't keep: the Suite has their values too
local function GetCustomEntries()
  local entries, listedNames = {}, {}
  for name, tsmFormat in pairs(TSM.GetCustomSources()) do
    if not Flags.GetSourceKey(name) then
      entries[#entries + 1] = { key = name, custom = true, format = TSM_FORMATS[tsmFormat] or "gold" }
    end

    listedNames[name:lower()] = true
  end

  for name, format in pairs(Core.Prices.GetFormats()) do
    if not listedNames[name] and not Flags.GetSourceKey(name) then
      entries[#entries + 1] = { key = name, custom = true, format = TSM_FORMATS[format] or "gold" }
    end
  end

  return entries
end

--- Get TSM's built-in sources
local function GetBuiltInEntries()
  local entries = {}
  for _, tsmSource in ipairs(Core.Prices.GetSourceList()) do
    local key = tsmSource.key:lower()
    entries[#entries + 1] = { key = key, label = tsmSource.label, custom = false, format = GuessBuiltInFormat(key) }
  end

  return entries
end

local function IsKeyBefore(a, b)
  return a.key < b.key
end

--- Check whether a goes before b: debug info lines last, then by key
local function IsBeforeWithInfoLast(a, b)
  if a.info ~= b.info then
    return b.info == true
  end
  return a.key < b.key
end

--- Add the debug info lines, and sort again with them last
local function AddInfoEntries(sources)
  for key, infoSource in pairs(M.INFO_SOURCES) do
    sources[#sources + 1] =
      { key = key, label = "Debug - " .. infoSource.label, custom = false, format = "text", info = true }
  end

  table.sort(sources, IsBeforeWithInfoLast)
end

--- List the sources a player can add to the tooltip
function M.GetAllSources()
  local sources = GetCustomEntries()
  local builtIn = GetBuiltInEntries()
  table.sort(sources, IsKeyBefore)
  table.sort(builtIn, IsKeyBefore)

  -- The Suggest goes first, then the blocks, the custom sources and TSM's built-in ones
  for index, block in ipairs(M.GetBlockSources()) do
    table.insert(sources, index, block)
  end

  local suggest = { key = SUGGEST_SOURCE, label = Core.Config.SUGGEST_NAME, custom = false, format = SUGGEST_FORMAT }
  table.insert(sources, 1, suggest)
  for _, source in ipairs(builtIn) do sources[#sources + 1] = source end

  if Core.IsDebugOn() then
    AddInfoEntries(sources)
  end

  return sources
end

--- Get a source's readable name
function M.GetSourceName(source)
  if source.label then
    return source.label:match("^.- %- (.+)$") or source.label
  end
  return OUR_SOURCE_NAMES[source.key:lower()] or source.key
end

--- Make a new line for a source, with its readable name
function M.NewLine(source)
  local label = M.GetSourceName(source)
  local format = M.HasTSMTrend(source.key) and "trend" or source.format or "gold"
  return BuildLine(source.key, label, format, true)
end

--- Work out TSM's market trend the way its AuctionDB tooltip does: the % above or below the reference, rounded half up
function M.CalculateTrend(value, reference)
  if type(value) ~= "number" or type(reference) ~= "number" or reference == 0 then
    return nil
  end
  return math.floor((value - reference) * 100 / reference + 0.5)
end

--- Values for one item

local lastRead = { item = nil, time = 0, lineEntries = nil }

-- [source] = true once TSM said it's valid
local validity = {}

--- Forget the item's values. Call this after the line list or a line changes
function M.OnSettingsChanged()
  lastRead.item, lastRead.lineEntries = nil, nil
  validity = {}

  Core.Suggest.Clear()
end

--- Check whether a source is valid. Only a yes is remembered, so one made in TSM after login shows up without a reload
local function IsValid(source)
  if not validity[source] and Core.Prices.IsValid(source) then
    validity[source] = true
  end
  return validity[source] == true
end

--- Check whether a line's source has values right now
function M.DoesSourceExist(source)
  if M.INFO_SOURCES[strtrim(source or ""):lower()] or M.GetSourceBlock(source) or M.GetSourceSection(source) then
    return true
  end

  if M.IsSuggest(source) or Core.Prices.IsFormula(source) then
    return true
  end

  return Core.Prices.IsValid(source) and true or false
end

--- Add a price line's value to the list, with what a trend compares it to
local function AddPriceEntry(lineEntries, line, source, itemString)
  local value, reference = Core.Prices.GetValue(source, itemString, IsValid), nil
  local referenceSource = line.format == "trend" and M.GetTrendReference(source)
  if referenceSource and value then
    -- false, never nil: FormatValue shows a dash for false, and only the price for nil
    reference = IsValid(referenceSource) and Core.Prices.GetProvidedValue(referenceSource, itemString) or false
  end

  if type(value) == "number" then
    lineEntries[#lineEntries + 1] = { line = line, source = source, value = value, reference = reference }
  end
end

--- Add what one line has for the item to the list. A line that's off has nothing
local function AddLineEntries(lineEntries, line, itemString)
  if not line.on then
    return
  end

  local source = strtrim(line.source or "")
  local isSuggest = M.IsSuggest(source)
  if isSuggest then
    lineEntries[#lineEntries + 1] = { line = line, source = source, isSuggest = true }
  end

  local infoSource = M.INFO_SOURCES[source:lower()]
  if infoSource then
    local text = infoSource.text(itemString)
    if text then
      lineEntries[#lineEntries + 1] = { line = line, source = source, text = text }
    end
  end

  local blockKind = M.GetSourceBlock(source)
  local block = blockKind and M.ReadBlock(blockKind, itemString)
  if block then
    lineEntries[#lineEntries + 1] = { line = line, source = source, block = block }
  end

  local section = M.GetSourceSection(source)
  if section then
    lineEntries[#lineEntries + 1] = { line = line, source = source, section = section.kind }
  end

  -- The default logic's names always work, since the Suite has a value for the ones TSM doesn't
  local isPrice = not (infoSource or blockKind or section or isSuggest) and source ~= ""
  if isPrice and (Core.Prices.IsFormula(source) or IsValid(source)) then
    AddPriceEntry(lineEntries, line, source, itemString)
  end
end

--- Get what every line that's on has for the item, in tooltip order
function M.BuildLineEntries(itemString)
  local now = Core.GetNow()
  if lastRead.item == itemString and lastRead.lineEntries and now - lastRead.time < CACHE_SECONDS then
    return lastRead.lineEntries
  end

  local lineEntries = {}
  for _, line in ipairs(M.GetLines()) do
    AddLineEntries(lineEntries, line, itemString)
  end

  lastRead.item, lastRead.time, lastRead.lineEntries = itemString, now, lineEntries
  return lineEntries
end

--- Get the core's Suggest for the copy being hovered. A bag copy is asked through its slot, so the bags say the same
---@param itemString string
---@param link string
---@param entry table|nil
---@param isBound boolean|nil
---@param isWorn boolean|nil
---@return table
function M.GetSuggestForCopy(itemString, link, entry, isBound, isWorn)
  if entry then
    return (Core.Bags.GetSuggest(entry, itemString))
  end
  return Core.Suggest.GetItemSuggest(itemString, Core.Item.GetSlotFacts(link, nil, nil, isBound, nil, nil, isWorn))
end

--- Get TSM's item string for a link
function M.GetItemString(link)
  return TSM.GetItemString(link)
end

--- Get the Group line's text: the item's group ("Sell > Mats"), or "Ungrouped"
---@param itemString string
---@return string
function M.GetGroupText(itemString)
  local path = Core.FileSystem.GetItemGroup(itemString)
  return path and TSM.FormatGroup(path) or "Ungrouped"
end

M.INFO_SOURCES["rt:tsmgroup"] = {
  label = "TSM Group",
  text = function(itemString) return M.GetGroupText(itemString) end,
}

--- Start up

--- Build the settings page and put our lines on item tooltips
function M:OnEnable()
  M.CreateOptions()
  M.EnableHook()
end
