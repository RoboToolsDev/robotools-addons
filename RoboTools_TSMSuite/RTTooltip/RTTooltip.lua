--[[
  RT Tooltip: a block on item tooltips with the TSM sources the player picks, in their order. This file has the
  settings, the lines and their values, and makes no frames.
]]

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

--[[
  Saved settings, account-wide
  global.show: "always", or the key that shows the block: "ctrl", "alt", "shift" or "custom" (one the player binds)
  global.stackKey: the same choices, for pricing the whole stack
  global.heading: the block's heading text, or nil for M.HEADING
  global.headingColor: { r, g, b }, or nil for TSM's accent gold
  global.headingOff: true while the heading is off the tooltip
  global.lines: { { source, label, format, hideZero, on, color }, ... } in tooltip order, or nil for the defaults
  source: a TSM price string, "rt:suggest", or a key of M.BLOCKS, M.INFO_SOURCES or M.SECTIONS
  format: "gold", "percent", "number", "flag", "trend", "suggest", "block", "text", or a section's own (Sections.lua)
  hideZero: hides the line when the value is 0
  color: { r, g, b }, or nil for the format's own
]]

--- Make one line of the block. hideZero is true unless false is passed
local function BuildLine(source, label, format, on, hideZero, color)
  return { source = source, label = label, format = format, on = on, hideZero = hideZero ~= false, color = color }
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

--- Checks on what a linked account sends (crosses, below)

local MAX_TEXT = 1000 -- bytes

local function IsText(value)
  return Core.AccountSync.IsText(value, MAX_TEXT)
end

local function IsKeyChoice(value)
  return type(value) == "string" and Core.Keybinds.CHOICES[value] ~= nil
end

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

local function AreLines(lines)
  if type(lines) ~= "table" then
    return false
  end

  for index, line in pairs(lines) do
    if
      type(index) ~= "number"
      or index < 1
      or index > #lines
      or type(line) ~= "table"
      or not IsText(line.source)
      or not IsText(line.format)
      or (line.label ~= nil and not IsText(line.label))
      or (line.color ~= nil and not IsColor(line.color))
    then
      return false
    end
  end

  return true
end

local M = Core:NewModule("RTTooltip", {
  title = "RT Tooltip",
  order = 3, -- after RT Group Picker in every module list
  description = "Adds your choice of TSM prices to item tooltips.",
  schema = 3,
  migrations = {
    -- Shift wasn't a Show key for a while, so whoever had it got Ctrl. A newer save can have it again
    [2] = function(saved)
      if saved.global and saved.global.show == "shift" then
        saved.global.show = "ctrl"
      end
    end,
    -- One Suggest line, no longer a line per flag. It takes the spot of the first flag that was on
    [3] = function(saved)
      local lines = saved.global and saved.global.lines
      if type(lines) ~= "table" then
        return
      end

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

      if not firstSpot then
        return
      end

      table.insert(
        keptLines,
        firstSpotOn or firstSpot,
        { source = "rt:suggest", label = "Suggest", format = "suggest", on = firstSpotOn ~= nil, hideZero = true }
      )
      saved.global.lines = keptLines
    end,
  },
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

--- Check whether two lists have the same on lines in the same order, and the same off lines in any order
function M.HasSameLines(linesA, linesB)
  --- Split a list into its on lines in order, and its off lines by source name
  local function Split(lines)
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

  local shownA, hiddenA = Split(linesA)
  local shownB, hiddenB = Split(linesB)
  if #shownA ~= #shownB then
    return false
  end

  for index, line in ipairs(shownA) do
    if not IsSameLine(line, shownB[index]) then
      return false
    end
  end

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

--- Save a list of lines. One that matches the defaults is saved as nil, so later default changes reach it
function M.SaveLines(lines)
  M.db.global.lines = not M.HasSameLines(lines, DEFAULT_LINES) and M.CopyLines(lines) or nil
  M.OnSettingsChanged()
end

M.FORMATS = { "gold", "trend", "percent", "number", "flag" }

-- Info lines: text about the item itself, [key] = { label, text(itemString) }. Only offered while debug mode is on
M.INFO_SOURCES = {}

-- The sources TSM shows a trend for, and what it compares each one to (LibTSMApp Tooltip/Internal/AuctionDB.lua)
local TREND_REFERENCE = {
  dbmarket = "dbhistorical",
  dbregionmarketavg = "dbregionhistorical",
  dbaltmarket = "dbalthistorical",
}

--- Check whether TSM itself shows a trend for a source
function M.HasTSMTrend(source)
  return TREND_REFERENCE[strtrim(source or ""):lower()] ~= nil
end

--- Get the source a Gold + trend line compares to
function M.GetTrendReference(source)
  return TREND_REFERENCE[strtrim(source or ""):lower()] or "dbhistorical"
end

-- The key choices both settings offer, in the order the page lists them
M.KEY_OFFERS = { "always", "ctrl", "alt", "shift", "custom" }
M.KEY_OFFERED = {}
for _, choice in ipairs(M.KEY_OFFERS) do M.KEY_OFFERED[choice] = true end

M.SHOW_ACTION = "ROBOTOOLS_RTTOOLTIP_SHOW" -- the "RT Tooltip: show prices" binding
M.STACK_ACTION = "ROBOTOOLS_RTTOOLTIP_STACK" -- the "RT Tooltip: stack total" binding

-- What the core's same-key note calls each setting
M.SHOW_LABEL, M.STACK_LABEL = "RT Tooltip: Show", "RT Tooltip: Stack total"
Core.Keybinds.UseChoice(M, M.SHOW_LABEL, function()
  return M.db and M.db.global.show
end)

Core.Keybinds.UseChoice(M, M.STACK_LABEL, function()
  return M.db and M.db.global.stackKey
end)

local CACHE_SECONDS = 1 -- an item's values are reused this long, since tooltips redraw several times a second
M.HEADING = "Pricing Info" -- until the player renames it

function M.GetHeading()
  local heading = M.db.global.heading
  return type(heading) == "string" and heading ~= "" and heading or M.HEADING
end

--- Check whether the tooltip shows the heading
function M.IsHeadingOn()
  return not M.db.global.headingOff
end

--- Save what the page's editor has: the heading as a line (M.BuildTopHeader), and the lines
function M.SaveLook(top, lines)
  local saved, heading = M.db.global, top.label
  saved.heading = (heading and heading ~= "" and heading ~= M.HEADING) and heading or nil
  saved.headingColor = CopyColor(top.color)
  saved.headingOff = not top.on or nil
  M.SaveLines(lines)
end

--- Sources for the options page

-- This module's format for each format TSM has for a custom source
local TSM_FORMATS = { gold = "gold", number = "number", pct = "percent" }

-- A built-in source with one of these in its name isn't a price
local NUMBER_NAME_PARTS = { "num", "rate", "sold", "quality", "level" }

--- Guess the format a built-in source starts with from its name
local function GuessBuiltInFormat(sourceName)
  for _, part in ipairs(NUMBER_NAME_PARTS) do
    if sourceName:find(part) then
      return "number"
    end
  end

  return "gold"
end

--- List the sources a player can add to the tooltip
function M.GetAllSources()
  local sources, builtIn = {}, {}
  local listedNames = {}
  for name, tsmFormat in pairs(TSM.GetCustomSources()) do
    if not Flags.GetSourceKey(name) then
      sources[#sources + 1] = { key = name, custom = true, format = TSM_FORMATS[tsmFormat] or "gold" }
    end

    listedNames[name:lower()] = true
  end

  -- The default logic's names TSM doesn't keep. The Suite has their values, so they can be lines too
  for name, format in pairs(Core.Prices.GetFormats()) do
    if not listedNames[name] and not Flags.GetSourceKey(name) then
      sources[#sources + 1] = { key = name, custom = true, format = TSM_FORMATS[format] or "gold" }
    end
  end

  for _, tsmSource in ipairs(Core.Prices.GetSourceList()) do
    local key = tsmSource.key:lower()
    builtIn[#builtIn + 1] = { key = key, label = tsmSource.label, custom = false, format = GuessBuiltInFormat(key) }
  end

  local byKey = function(a, b) return a.key < b.key end
  table.sort(sources, byKey)
  table.sort(builtIn, byKey)
  for index, block in ipairs(M.GetBlockSources()) do
    table.insert(sources, index, block)
  end

  table.insert(
    sources,
    1,
    { key = SUGGEST_SOURCE, label = Core.Config.SUGGEST_NAME, custom = false, format = SUGGEST_FORMAT }
  )

  for _, source in ipairs(builtIn) do sources[#sources + 1] = source end
  if Core.IsDebugOn() then
    for key, info in pairs(M.INFO_SOURCES) do
      sources[#sources + 1] =
        { key = key, label = "Debug - " .. info.label, custom = false, format = "text", info = true }
    end

    table.sort(sources, function(a, b)
      if a.info ~= b.info then
        return b.info == true
      end
      return a.key < b.key
    end)
  end

  return sources
end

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

M.INFO_SOURCES["rt:tsmgroup"] = {
  label = "TSM Group",
  text = function(item) return M.GetGroupText(item) end,
}

--- Values for one item

local lastRead = { item = nil, time = 0, lines = nil }

-- [source] = true once TSM said it's valid
local validity = {}

--- Forget the item's values. Call this after the line list or a line changes
function M.OnSettingsChanged()
  lastRead.item, lastRead.lines = nil, nil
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

--- Get what every line that's on has for the item, in tooltip order
function M.BuildLines(itemString)
  local now = Core.GetNow()
  if lastRead.item == itemString and lastRead.lines and now - lastRead.time < CACHE_SECONDS then
    return lastRead.lines
  end

  local lineEntries = {}
  for _, line in ipairs(M.GetLines()) do
    local source = strtrim(line.source or "")
    local isSuggest = M.IsSuggest(source)
    if isSuggest and line.on then
      lineEntries[#lineEntries + 1] = { line = line, source = source, isSuggest = true }
    end

    local info = M.INFO_SOURCES[source:lower()]
    if info and line.on then
      local text = info.text(itemString)
      if text then
        lineEntries[#lineEntries + 1] = { line = line, source = source, text = text }
      end
    end

    local kind = M.GetSourceBlock(source)
    local block = kind and line.on and M.ReadBlock(kind, itemString)
    if block then
      lineEntries[#lineEntries + 1] = { line = line, source = source, block = block }
    end

    local section = M.GetSourceSection(source)
    if section and line.on then
      lineEntries[#lineEntries + 1] = { line = line, source = source, section = section.kind }
    end

    -- The default logic's names always work, since the Suite has a value for the ones TSM doesn't
    local isPrice = not (info or kind or section or isSuggest) and source ~= ""
    if line.on and isPrice and (Core.Prices.IsFormula(source) or IsValid(source)) then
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
  end

  lastRead.item, lastRead.time, lastRead.lines = itemString, now, lineEntries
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
  local path = Core.FileSystem.GetItemFolder(itemString)
  return path and TSM.FormatGroup(path) or "Ungrouped"
end

--- Start up

--- Build the settings page and put the block on item tooltips
function M:OnEnable()
  M.CreateOptions()
  M.EnableHook()
end
