--[[
  RT Tooltip: a block on item tooltips with the TSM sources the player picks, in their order, with readable labels and
  formats. TSM's own tooltip can only list custom sources from A to Z by their lowercase names. A source shown here can
  go off in TSM's tooltip settings, so nothing shows twice.
  Values come through Core.Prices: from TSM's own API, never its internals. The Suite works out the default logic's
  names that TSM doesn't have, so a line still has its value once TSM keeps only the short list RT Setup writes.
  What to do with the item is one line, "Suggest: ...", the core's Suggest for the copy being hovered.
  This file has the settings, the lines and their values, and makes no frames.
]]

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

--[[
  Saved settings, through M.db: account-wide, like TSM's custom sources
  global.show: when the block shows, "always", or only while a key is held, "ctrl", "alt", "shift" or "custom" (the key
    bound to "RT Tooltip: show prices" in the game's Keybindings)
  global.stackKey: the same choices, for pricing the whole stack
  global.heading: the block's heading text, or nil for M.HEADING
  global.headingColor: { r, g, b }, or nil for TSM's accent gold
  global.headingOff: true while the heading is off the tooltip, else nil
  global.lines: { { source, label, format, hideZero, on, color }, ... } in tooltip order, or nil for the defaults below,
    so a release's new defaults reach everyone who hasn't edited their list

  source: any TSM price string (usually one source name), the Suggest ("rt:suggest"), a block of ours (M.BLOCKS), an
    info line (M.INFO_SOURCES), or a header or divider (M.SECTIONS, and there can be many)
  format: "gold", "percent", "number", "flag" (just the label, only when the value is above 0), "trend" (gold with TSM's
    market trend in front, against dbhistorical for prices TSM shows none for), "suggest", "block", "text" (an info
    line), or a header's or divider's own (Sections.lua)
  hideZero: hides the line when the value is 0. A missing value always hides it
  on: shown in the tooltip. An off line keeps its label and format for when it's turned back on
  color: { r, g, b }, or nil for the default: the heading's for a header or a block, green for a flag, each answer's own
    for the Suggest, and TSM's text color for the rest
]]

--- Make one line of the block. hideZero is true unless false is passed, which shows a 0
local function Line(source, label, format, on, hideZero, color)
  return { source = source, label = label, format = format, on = on, hideZero = hideZero ~= false, color = color }
end

-- The default lines' own colors. The player can change any of them on the page. A line with none has its format's
local LINE_COLORS = Core.Config.LINE_COLORS

local Flags, NET_SOURCES = Core.Flags, Core.Config.NET_SOURCES

-- The Suggest's line, whichever answer it has for the copy being hovered (M.SuggestRow), and its one format
local SUGGEST_SOURCE, SUGGEST_FORMAT = "rt:suggest", "suggest"

-- The blocks' names until the player renames them (Blocks.lua has the rest of each)
local BLOCK_LABELS = { ["rt:crafting"] = "Crafting Cost", ["rt:disenchant"] = "Disenchant Value" }

--[[
  The default lines: vendor prices, AH prices, market activity, the Suggest, the blocks (tables, so they come last),
  then the extras, which are off.
  A value TSM has a source of its own for is read from that source (dbminbuyout, dbnumauctions...), never from a custom
  source that only copies it.
]]
local DEFAULT_LINES = {
  Line("vendorbuy", "Vendor Buy", "gold", true, true, LINE_COLORS.vendorBuy),
  Line(NET_SOURCES.vendorSell, "Vendor Sell", "gold", true, true, LINE_COLORS.vendorSell),
  Line("dbminbuyout", "Min Buyout", "gold", true),
  Line("mktavgprice", "Market Avg", "trend", true),
  Line("dbnumauctions", "Current Listings", "number", true),
  Line("dbregionsoldperday", "Avg Sold Per Day", "number", true),
  Line("saleratepct", "Sale Rate", "percent", true),
  Line(SUGGEST_SOURCE, Core.Config.SUGGEST_NAME, SUGGEST_FORMAT, true),
  Line("rt:crafting", BLOCK_LABELS["rt:crafting"], "block", true),
  Line("rt:disenchant", BLOCK_LABELS["rt:disenchant"], "block", true),
  Line("dbmarket", "Market Value", "trend", false),
  Line("predictedsaleprice", "Predicted Sale", "gold", false),
  Line(NET_SOURCES.ahNet, "AH Net", "gold", false),
  Line(NET_SOURCES.deNet, "DE Net", "gold", false),
  Line(NET_SOURCES.vendorNet, "Vendor Net", "gold", false),
  Line("craftvalue", "Craft Value", "gold", false),
  Line("matcostestimate", "Mat Cost", "gold", false),
  Line("minpostprice", "Min Post", "gold", false),
  Line("normalpostprice", "Normal Post", "gold", false),
  Line("maxpostprice", "Max Post", "gold", false),
  Line("dbregionsaleavg", "Region Sale Avg", "gold", false),
}

--- Checks on what a linked account sends, for the settings that cross (crosses, below)

local MAX_TEXT = 1000 -- bytes in a line's source, label or format, and in the heading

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
    --[[
      Shift stopped being a Show key back then, since it prices the whole stack, so whoever had it got Ctrl. It's
      offered again now, and a newer save keeps it.
    ]]
    [2] = function(saved)
      if saved.global and saved.global.show == "shift" then
        saved.global.show = "ctrl"
      end
    end,
    --[[
      The Suggest is one line, not a line per flag. It takes the spot of the first flag that was on, or with all of them
      off the first one's, and it's off too. A list with no flags gets none.
    ]]
    [3] = function(saved)
      local lines = saved.global and saved.global.lines
      if type(lines) ~= "table" then
        return
      end

      local kept, firstSpot, firstSpotOn = {}, nil, nil
      for _, line in ipairs(lines) do
        if Flags.KeyOf(line.source) then
          firstSpot = firstSpot or #kept + 1
          if line.on then
            firstSpotOn = firstSpotOn or #kept + 1
          end
        else
          kept[#kept + 1] = line
        end
      end

      if not firstSpot then
        return
      end

      table.insert(
        kept,
        firstSpotOn or firstSpot,
        { source = "rt:suggest", label = "Suggest", format = "suggest", on = firstSpotOn ~= nil, hideZero = true }
      )
      saved.global.lines = kept
    end,
  },
  profiles = false,
  defaults = { global = { show = "always", stackKey = "shift" }, profile = {} },
  -- What the player's linked accounts share (Core/Engine/AccountSync.lua)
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

--- Check whether a line's source is the Suggest
---@param source string|nil
---@return boolean
function M.IsSuggest(source)
  return strtrim(source or ""):lower() == SUGGEST_SOURCE
end

--- Get the lines in use: the player's own, or the defaults until they edit them
function M.Lines()
  return M.db.global.lines or DEFAULT_LINES
end

--- Copy a color, { r, g, b }, or return nil for none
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

local function SameColor(a, b)
  if a == nil or b == nil then
    return a == b
  end
  return a[1] == b[1] and a[2] == b[2] and a[3] == b[3]
end

M.SameColor = SameColor

--- Check whether two lines show the same thing (everything but on or off)
local function SameLine(a, b)
  return a.source == b.source
    and a.label == b.label
    and a.format == b.format
    and (a.hideZero and true) == (b.hideZero and true)
    and SameColor(a.color, b.color)
end

--- Check whether two lists have the same on lines in the same order, and the same off lines in any order
function M.SameLines(linesA, linesB)
  --- Split a list into its on lines in order, and its off lines by source name (lowercase)
  local function Split(lines)
    local shown, hiddenBySource = {}, {}
    for _, line in ipairs(lines) do
      if line.on then
        shown[#shown + 1] = line
      else
        hiddenBySource[(line.source or ""):lower()] = line
      end
    end

    return shown, hiddenBySource
  end

  local shownA, hiddenA = Split(linesA)
  local shownB, hiddenB = Split(linesB)
  if #shownA ~= #shownB then
    return false
  end

  for index, line in ipairs(shownA) do
    if not SameLine(line, shownB[index]) then
      return false
    end
  end

  for source, line in pairs(hiddenA) do
    if not hiddenB[source] or not SameLine(line, hiddenB[source]) then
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
  M.db.global.lines = not M.SameLines(lines, DEFAULT_LINES) and M.CopyLines(lines) or nil
  M.SettingsChanged()
end

M.FORMATS = { "gold", "trend", "percent", "number", "flag" }

--[[
  Info lines: text about the item itself, not a TSM price: [key] = { label, text(itemString) }.
  Add sources offers them only while debug mode is on. A line that's already added keeps showing.
]]
M.INFO_SOURCES = {}

-- The sources TSM shows a trend for, and what it compares each one to (LibTSMApp Tooltip/Internal/AuctionDB.lua)
local TREND_REFERENCE = {
  dbmarket = "dbhistorical",
  dbregionmarketavg = "dbregionhistorical",
  dbaltmarket = "dbalthistorical",
}

--- Check whether TSM itself shows a trend for a source
function M.TSMHasTrend(source)
  return TREND_REFERENCE[strtrim(source or ""):lower()] ~= nil
end

--- Get the source a Gold + trend line compares to: TSM's own for its three, dbhistorical for any other price
function M.TrendReference(source)
  return TREND_REFERENCE[strtrim(source or ""):lower()] or "dbhistorical"
end

--[[
  The key choices both settings offer, in the order the page lists them: global.show is when the block shows,
  global.stackKey when gold lines price the whole stack.
  Their names and the check for a held key are the core's (Core.Keybinds.CHOICES, ChoiceHeld). "custom" is a key the
  player binds in the game's Keybindings (the actions below, listed in Bindings.xml).
]]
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
M.HEADING = "Pricing Info" -- the block's heading until the player renames it

function M.Heading()
  local heading = M.db.global.heading
  return type(heading) == "string" and heading ~= "" and heading or M.HEADING
end

--- Check whether the tooltip shows the heading (its lines show either way)
function M.IsHeadingOn()
  return not M.db.global.headingOff
end

--- Save what the page's editor has: the heading as a line (M.TopHeader), and the lines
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

-- A built-in source with one of these in its name isn't a price, but a count, a rate or item info
local NUMBER_NAME_PARTS = { "num", "rate", "sold", "quality", "level" }

--- Guess the format a built-in source starts with from its name: a plain number, or gold
local function BuiltInFormat(sourceName)
  for _, part in ipairs(NUMBER_NAME_PARTS) do
    if sourceName:find(part) then
      return "number"
    end
  end

  return "gold"
end

--[[
  List the sources to add: { { key, label, custom, format }, ... }
  label: TSM's description, our own name for the Suggest, a block or an info line, or nil.
  format: the one a new line starts with, unless TSM shows a trend for the source (M.NewLine).
  The Suggest and the blocks come first, then the player's custom sources from A to Z, then TSM's built-in ones from A
  to Z. Debug mode adds the info lines at the end, and sorts all the others by key.
  RoboTools' flags aren't offered: the Suggest line says what they come to for the copy being hovered.
]]
function M.AllSources()
  -- sources starts as the custom ones. The blocks and the built-in ones go in after
  local sources, builtIn = {}, {}
  local listed = {}
  for name, tsmFormat in pairs(TSM.CustomSources()) do
    if not Flags.KeyOf(name) then
      sources[#sources + 1] = { key = name, custom = true, format = TSM_FORMATS[tsmFormat] or "gold" }
    end

    listed[name:lower()] = true
  end

  -- The default logic's names TSM doesn't keep. The Suite has their values, so they can be lines too
  for name, format in pairs(Core.Prices.Formats()) do
    if not listed[name] and not Flags.KeyOf(name) then
      sources[#sources + 1] = { key = name, custom = true, format = TSM_FORMATS[format] or "gold" }
    end
  end

  for _, tsmSource in ipairs(Core.Prices.SourceList()) do
    local key = tsmSource.key:lower()
    builtIn[#builtIn + 1] = { key = key, label = tsmSource.label, custom = false, format = BuiltInFormat(key) }
  end

  local byKey = function(a, b) return a.key < b.key end
  table.sort(sources, byKey)
  table.sort(builtIn, byKey)
  for index, block in ipairs(M.BlockSources()) do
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

-- Readable names for RoboTools' own sources: these, and the default lines' labels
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

--- Get a source's readable name: TSM's description without its "AuctionDB - " part, else our name for it, else its key
function M.SourceName(source)
  if source.label then
    return source.label:match("^.- %- (.+)$") or source.label
  end
  return OUR_SOURCE_NAMES[source.key:lower()] or source.key
end

--- Make a new line for a source, with its readable name. It starts as Gold + trend where TSM shows a trend for it
function M.NewLine(source)
  local label = M.SourceName(source)
  local format = M.TSMHasTrend(source.key) and "trend" or source.format or "gold"
  return Line(source.key, label, format, true)
end

--[[
  Work out TSM's market trend the way its AuctionDB tooltip does: the % the value is above or below the reference,
  rounded half up. Nil when there's no reference to compare to.
]]
function M.Trend(value, reference)
  if type(value) ~= "number" or type(reference) ~= "number" or reference == 0 then
    return nil
  end
  return math.floor((value - reference) * 100 / reference + 0.5)
end

M.INFO_SOURCES["rt:tsmgroup"] = {
  label = "TSM Group",
  text = function(item) return M.GroupText(item) end,
}

--- Values for one item (cached for a second: tooltips refresh often while shown)

local cache = { item = nil, time = 0, lines = nil }

-- [source] = true once TSM said it's valid, until the settings change
local validity = {}

--- Forget the item's values. Call this after the line list or a line changes
function M.SettingsChanged()
  cache.item, cache.lines = nil, nil
  validity = {}

  -- The Suggest is read again too, since a source or a line may have changed
  Core.Suggest.Clear()
end

--- Check whether a source is valid. Only a yes is remembered, so one made in TSM after login shows up without a reload
local function IsValid(source)
  if not validity[source] and Core.Prices.IsValid(source) then
    validity[source] = true
  end
  return validity[source] == true
end

--[[
  Check whether a line's source has values right now (the options page marks lines whose source is gone).
  RoboTools' own always do: the default logic's names, the Suggest, blocks, headers, dividers and info lines. Any other
  does while TSM has it.
]]
function M.SourceExists(source)
  if M.INFO_SOURCES[strtrim(source or ""):lower()] or M.BlockOf(source) or M.SectionOf(source) then
    return true
  end

  if M.IsSuggest(source) or Core.Prices.IsFormula(source) then
    return true
  end

  return Core.Prices.IsValid(source) and true or false
end

--[[
  Get what every line that's on has for the item, in tooltip order: { { line, source, value, reference }, ... }
  A line whose source is gone is left out, and so is one with nothing to say for this item.
  reference is a Gold + trend line's reference value, false when TSM has none for this item.
  Some have something else in place of a value: text for an info line, block for a block's rows (M.ReadBlock), section
  for a header or a divider (M.SECTIONS), and isSuggest for the Suggest, whose words are the copy's, not the item's
  (M.SuggestRow).
  Tooltip.lua turns them into text, and hides the ones that say so, like zero values.
]]
function M.BuildLines(itemString)
  local now = Core.Now()
  if cache.item == itemString and cache.lines and now - cache.time < CACHE_SECONDS then
    return cache.lines
  end

  local priced = {}
  for _, line in ipairs(M.Lines()) do
    local source = strtrim(line.source or "")
    local isSuggest = M.IsSuggest(source)
    if isSuggest and line.on then
      priced[#priced + 1] = { line = line, source = source, isSuggest = true }
    end

    local info = M.INFO_SOURCES[source:lower()]
    if info and line.on then
      local text = info.text(itemString)
      if text then
        priced[#priced + 1] = { line = line, source = source, text = text }
      end
    end

    local kind = M.BlockOf(source)
    local block = kind and line.on and M.ReadBlock(kind, itemString)
    if block then
      priced[#priced + 1] = { line = line, source = source, block = block }
    end

    local section = M.SectionOf(source)
    if section and line.on then
      priced[#priced + 1] = { line = line, source = source, section = section.kind }
    end

    -- The default logic's names always work, since the Suite has a value for the ones TSM doesn't (Core.Prices.Value)
    local isPrice = not (info or kind or section or isSuggest) and source ~= ""
    if line.on and isPrice and (Core.Prices.IsFormula(source) or IsValid(source)) then
      local value, reference = Core.Prices.Value(source, itemString, IsValid), nil
      local referenceSource = line.format == "trend" and M.TrendReference(source)
      if referenceSource and value then
        reference = IsValid(referenceSource) and Core.Prices.Provided(referenceSource, itemString) or false
      end

      if type(value) == "number" then
        priced[#priced + 1] = { line = line, source = source, value = value, reference = reference }
      end
    end
  end

  cache.item, cache.time, cache.lines = itemString, now, priced
  return priced
end

--[[
  Get the core's Suggest for the copy being hovered, the answer RT Bags, RT Mail and RT Group Picker go by too. It knows
  the item, what the player keeps and this copy (soulbound, in a set).
  entry is the core's entry for the bag slot the tooltip shows (Core.Bags.SlotAt), or nil. A bag copy is asked the one
  way for those (Core.Bags.SuggestOf), so the tooltip says what the bags and the mail say.
  Anything else (a link in chat, the auction house, a worn item) goes by the item alone, with isBound for a soulbound
  copy and isWorn for one the player wears, which makes it equipment.
]]
---@param itemString string
---@param link string
---@param entry table|nil
---@param isBound boolean|nil
---@param isWorn boolean|nil
---@return table
function M.SuggestForCopy(itemString, link, entry, isBound, isWorn)
  if entry then
    return (Core.Bags.SuggestOf(entry, itemString))
  end
  return Core.Suggest.For(itemString, Core.Item.SlotFacts(link, nil, nil, isBound, nil, nil, isWorn))
end

--- Get TSM's item string for a link, or nil
function M.ItemString(link)
  return TSM.ItemString(link)
end

--- Get the Group line's text: the item's group ("Sell > Mats", a move waiting for Sync counted), or "Ungrouped"
---@param itemString string
---@return string
function M.GroupText(itemString)
  local path = Core.FileSystem.FolderOf(itemString)
  return path and TSM.FormatGroup(path) or "Ungrouped"
end

--- Start up

--- Build the settings page and put the block on item tooltips
function M:OnEnable()
  M.CreateOptions()
  M.EnableHook()
end
