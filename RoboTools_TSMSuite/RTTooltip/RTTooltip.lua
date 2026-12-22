-- RT Tooltip (RoboTools: TSM Enhancement Suite module; was Price Tooltip): adds a block to item tooltips with
-- your TSM custom sources, in your order, with readable labels and formats. TSM's own tooltip can only list
-- custom sources a-z by their lowercase names; turn those lines off in TSM's tooltip settings so nothing shows twice.
-- Values come from the price provider (TSM's own API today) through Core.Prices, never from TSM's internals, and the
-- default logic's own names (the flags, the nets, their helpers) from the Suite (Core.Prices too), so a line still has
-- its value once TSM keeps only the short list RT Setup writes.
-- Files: RTTooltip.lua (this: settings, the lines and their values; no frames), Origins.lua (where each source comes
-- from), Blocks.lua (the Crafting and Disenchant blocks: what they hold, never while TSM shows its own), Sections.lua
-- (the player's own headers and dividers), Tooltip.lua (turns the values into text and draws the block on item
-- tooltips), Options.lua (its page: your lines), AddList.lua (the page's table of sources to add), Drag.lua (dragging
-- the page's rows), ShowKeys.lua (the page's top: Visibility Settings and the head of Tooltip Settings; the source
-- hovers).

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

-- ============================================================================
-- Saved settings, through M.db (RoboTools_TSMSuiteDB.modules.RTTooltip; the key was PriceTooltip until the RT
-- rename, the root migration 2 in Suite.lua moves it). Account-wide: TSM custom sources are account-wide too, so
-- there are no per realm + faction profiles.
--   schema = 2 (1: 1.1.0 first saved settings; 2: Show loses "shift", since Shift already means "price the
--     whole stack": a saved "shift" becomes "ctrl")
--   global.show = "always" / "ctrl" / "alt" / "shift" / "custom" (only while that key is held; custom = the key
--     bound to "RT Tooltip: show prices" in the game's Keybindings; "shift" is a Show key again, the schema 2
--     migration below only ever moved a saved "shift" from before 1.1.0)
--   global.stackKey = the same choices, for pricing the whole stack (default "shift", as it always was); a key
--     the defaults fill in, so no schema bump
--   global.heading = the block's heading text; nil = M.HEADING
--   global.headingColor = { r, g, b }; nil = TSM's accent gold
--   global.headingOff = true: the heading is off the tooltip; nil = it shows (as it always did, so no schema bump)
--   global.lines = { { source, label, format, hideZero, on, color }, ... } in tooltip order; nil = the
--     defaults below (so default changes in a release reach everyone who hasn't edited their list)
--     source: any TSM price string (usually one source name), a block of ours (M.BLOCKS: "rt:crafting"), or
--       a header or divider (M.SECTIONS: "rt:header"; there can be many)
--     format: "gold" / "percent" / "number" / "flag" (flag: just the label, only when the value is above 0)
--       / "trend" (gold with TSM's market trend in front, like its "Market value and trend" line; other
--       prices get the same trend against dbhistorical) / "block" (a block's only one) / a header's or
--       divider's own (Sections.lua)
--     hideZero: hide the line when the value is 0 (a missing value always hides it)
--     on: shown in the tooltip (off lines keep their label and format for when they're turned back on)
--     color: { r, g, b } for the line; nil = TSM's text color (green for flags)
-- ============================================================================

-- One line of the block. on = shown in the tooltip; hideZero defaults to true (pass false to show a 0).
local function Line(source, label, format, on, hideZero, color)
  return { source = source, label = label, format = format, on = on, hideZero = hideZero ~= false, color = color }
end

-- The default lines' own colors (the player can change any of them on the page; nil = TSM's text color)
local LINE_COLORS = Core.Config.LINE_COLORS

local Flags, SUGGEST = Core.Flags, Core.Config.SUGGEST_PREFIX
local NET_SOURCES = Core.Config.NET_SOURCES

-- A suggestion's line as the defaults have it: the flag's source, "Suggest: <what>", in that flag's color
local function DefaultSuggestionLine(key)
  local row = Flags.Row(key)
  return Line(row.source, SUGGEST .. row.suggestion, "flag", true, true, row.color)
end

-- The blocks' names until the player renames them (Blocks.lua has the rest of each)
local BLOCK_LABELS = { ["rt:crafting"] = "Crafting Cost", ["rt:disenchant"] = "Disenchant Value" }

-- The guide's sources, grouped: vendor prices, AH prices, market activity, best action (a line per flag, in the flags'
-- one order: Vendor, Disenchant, AH), the blocks (tables, so they come last), then the extras (off). A value TSM has a
-- source of its own for is read from that source (dbminbuyout, dbnumauctions...), never from a custom source that only
-- copies it. Each is Line(source, label, format, on, hideZero, color).
local DEFAULT_LINES = {
  Line("vendorbuy", "Vendor Buy", "gold", true, true, LINE_COLORS.vendorBuy),
  Line(NET_SOURCES.vendorSell, "Vendor Sell", "gold", true, true, LINE_COLORS.vendorSell),
  Line("dbminbuyout", "Min Buyout", "gold", true),
  Line("mktavgprice", "Market Avg", "trend", true),
  Line("dbnumauctions", "Current Listings", "number", true),
  Line("dbregionsoldperday", "Avg Sold Per Day", "number", true),
  Line("saleratepct", "Sale Rate", "percent", true),
}
for _, key in ipairs(Flags.Keys()) do DEFAULT_LINES[#DEFAULT_LINES + 1] = DefaultSuggestionLine(key) end
for _, line in ipairs({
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
}) do DEFAULT_LINES[#DEFAULT_LINES + 1] = line end

-- The suggestion lines as the defaults have them, made the first time each is asked for: what M.LinesForCopy adds
-- for a suggestion when the player's own list has no line for it
local DEFAULT_SUGGESTION_LINES = {}

local M = Core:NewModule("RTTooltip", {
  title = "RT Tooltip",
  order = 3, -- (every module list: after RT Group Picker)
  description = "Adds your choice of TSM prices to item tooltips.",
  schema = 2,
  migrations = {
    -- 2: Shift is no longer a Show key (it prices the whole stack). Whoever had it keeps a held key: Ctrl.
    [2] = function(saved)
      if saved.global and saved.global.show == "shift" then saved.global.show = "ctrl" end
    end,
  },
  profiles = false,
  defaults = { global = { show = "always", stackKey = "shift" }, profile = {} },
  -- (its page's Reset button says this in its ask)
  resetNote = "Your tooltip lines, headers and their order go back to RoboTools' own.",
})
ns.RTTooltip = M
M.DEFAULT_LINES, M.BLOCK_LABELS = DEFAULT_LINES, BLOCK_LABELS

-- The line list in use: the player's own, or the defaults until they edit it
function M.Lines()
  return M.db.global.lines or DEFAULT_LINES
end

-- A copy of a color ({ r, g, b }), or nil for no color
local function CopyColor(color)
  return type(color) == "table" and { color[1], color[2], color[3] } or nil
end
M.CopyColor = CopyColor

local function CopyLine(line)
  return { source = line.source, label = line.label, format = line.format, on = line.on and true or false,
    hideZero = line.hideZero and true or false, color = CopyColor(line.color) }
end

-- A copy of a line list, safe to edit
function M.CopyLines(lines)
  local copy = {}
  for index, line in ipairs(lines) do copy[index] = CopyLine(line) end
  return copy
end

local function SameColor(a, b)
  if a == nil or b == nil then return a == b end
  return a[1] == b[1] and a[2] == b[2] and a[3] == b[3]
end
M.SameColor = SameColor

-- Whether two lines show the same thing (everything but on / off)
local function SameLine(a, b)
  return a.source == b.source and a.label == b.label and a.format == b.format
    and (a.hideZero and true) == (b.hideZero and true) and SameColor(a.color, b.color)
end

-- Whether two line lists give the same tooltip and remember the same off lines: the on lines in order, the
-- off ones in any order
function M.SameLines(linesA, linesB)
  -- A list's on lines in order, and its off lines by source name (lowercase)
  local function Split(lines)
    local shown, hiddenBySource = {}, {}
    for _, line in ipairs(lines) do
      if line.on then shown[#shown + 1] = line else hiddenBySource[(line.source or ""):lower()] = line end
    end
    return shown, hiddenBySource
  end
  local shownA, hiddenA = Split(linesA)
  local shownB, hiddenB = Split(linesB)
  if #shownA ~= #shownB then return false end
  for index, line in ipairs(shownA) do
    if not SameLine(line, shownB[index]) then return false end
  end
  for source, line in pairs(hiddenA) do
    if not hiddenB[source] or not SameLine(line, hiddenB[source]) then return false end
  end
  for source in pairs(hiddenB) do
    if not hiddenA[source] then return false end
  end
  return true
end

-- Saves a line list; one that matches the defaults is stored as nil (so later default changes reach it)
function M.SaveLines(lines)
  M.db.global.lines = not M.SameLines(lines, DEFAULT_LINES) and M.CopyLines(lines) or nil
  M.SettingsChanged()
end

M.FORMATS = { "gold", "trend", "percent", "number", "flag" }

-- Info lines: text about the item itself, not a TSM price. Offered under Add sources only while debug mode is on
-- (a player adds one, it's off until then); a line already added keeps showing. key -> { label, text(itemString) }.
M.INFO_SOURCES = {}

-- Sources TSM shows a trend for, and what it compares them to (LibTSMApp Tooltip/Internal/AuctionDB.lua)
local TREND_REFERENCE = {
  dbmarket = "dbhistorical",
  dbregionmarketavg = "dbregionhistorical",
  dbaltmarket = "dbalthistorical",
}

-- true for the sources TSM itself shows a trend for
function M.TSMHasTrend(source)
  return TREND_REFERENCE[strtrim(source or ""):lower()] ~= nil
end

-- The source a Gold + trend line compares against: TSM's own pair for its three, dbhistorical for any
-- other price (e.g. a custom market average), with the same math as TSM's
function M.TrendReference(source)
  return TREND_REFERENCE[strtrim(source or ""):lower()] or "dbhistorical"
end

-- The key choices both settings offer (global.show: when the block shows, global.stackKey: when gold lines price
-- the whole stack), in the order the page lists them. Their names and the check for a held key are the core's
-- (Core.Keybinds.CHOICES, ChoiceHeld). "custom" is a key the player binds in the game's Keybindings (the actions
-- below, listed in Bindings.xml).
M.KEY_OFFERS = { "always", "ctrl", "alt", "shift", "custom" }
M.KEY_OFFERED = {}
for _, choice in ipairs(M.KEY_OFFERS) do M.KEY_OFFERED[choice] = true end
M.SHOW_ACTION = "ROBOTOOLS_RTTOOLTIP_SHOW" -- the "RT Tooltip: show prices" binding
M.STACK_ACTION = "ROBOTOOLS_RTTOOLTIP_STACK" -- the "RT Tooltip: stack total" binding
-- What the core's same-key note calls each setting
M.SHOW_LABEL, M.STACK_LABEL = "RT Tooltip: Show", "RT Tooltip: Stack total"
Core.Keybinds.UseChoice(M, M.SHOW_LABEL, function() return M.db and M.db.global.show end)
Core.Keybinds.UseChoice(M, M.STACK_LABEL, function() return M.db and M.db.global.stackKey end)

local CACHE_SECONDS = 1 -- an item's values are reused this long (tooltips redraw several times a second)
M.HEADING = "Pricing Info" -- the block's heading until the player renames it

function M.Heading()
  local heading = M.db.global.heading
  return type(heading) == "string" and heading ~= "" and heading or M.HEADING
end

-- Whether the tooltip shows the heading (its lines show either way)
function M.IsHeadingOn() return not M.db.global.headingOff end

-- Saves the heading (top = it as a line: M.TopHeader) and the lines (the page's editor)
function M.SaveLook(top, lines)
  local saved, heading = M.db.global, top.label
  saved.heading = (heading and heading ~= "" and heading ~= M.HEADING) and heading or nil
  saved.headingColor = CopyColor(top.color)
  saved.headingOff = not top.on or nil
  M.SaveLines(lines)
end

-- ============================================================================
-- Sources for the options page: every TSM price source, yours first
-- ============================================================================

-- TSM's name for a custom source's format -> this module's format
local TSM_FORMATS = { gold = "gold", number = "number", pct = "percent" }

-- A built-in source's starting format, guessed from its name: the ones that aren't prices (counts, rates,
-- item info) start as plain numbers
local NUMBER_NAME_PARTS = { "num", "rate", "sold", "quality", "level" }
local function BuiltInFormat(sourceName)
  for _, part in ipairs(NUMBER_NAME_PARTS) do
    if sourceName:find(part) then return "number" end
  end
  return "gold"
end

-- { { key, label = TSM's description or nil, custom = true/false, format = a starting format }, ... }:
-- your custom sources a-z, then TSM's built-in ones a-z
function M.AllSources()
  local sources, builtIn = {}, {} -- sources starts as the custom ones; the blocks and the built-in ones come after
  local listed = {}
  for name, tsmFormat in pairs(TSM.CustomSources()) do
    sources[#sources + 1] = { key = name, custom = true, format = TSM_FORMATS[tsmFormat] or "gold" }
    listed[name:lower()] = true
  end
  -- (the default logic's names TSM doesn't keep: the Suite has their values, so they can be lines too)
  for name, format in pairs(Core.Prices.Formats()) do
    if not listed[name] then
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
  for index, block in ipairs(M.BlockSources()) do table.insert(sources, index, block) end
  for _, source in ipairs(builtIn) do sources[#sources + 1] = source end
  if Core.IsDebugOn() then
    for key, info in pairs(M.INFO_SOURCES) do
      sources[#sources + 1] = { key = key, label = "Debug - " .. info.label, custom = false, format = "text",
        info = true }
    end
    table.sort(sources, function(a, b)
      if a.info ~= b.info then return b.info == true end
      return a.key < b.key
    end)
  end
  return sources
end

-- Readable names for RoboTools' own sources: these, and the default lines' labels
local OUR_SOURCE_NAMES = {
  ahprofit = "AH Profit", crashing = "Crashing", defloor = "DE Floor", depositloss = "Deposit Loss",
  hardcrashing = "Hard Crashing", hardrising = "Hard Rising", listweight = "List Weight",
  minbuyoutcorrected = "Min Buyout (Corrected)", rising = "Rising",
  [NET_SOURCES.vendorFloor] = "Vendor Floor",
}
for _, line in ipairs(DEFAULT_LINES) do OUR_SOURCE_NAMES[line.source] = line.label end

-- A source's readable name: TSM's description without its "AuctionDB - " part, ours for one of our own, or the
-- source's own name with neither
function M.SourceName(source)
  if source.label then return source.label:match("^.- %- (.+)$") or source.label end
  return OUR_SOURCE_NAMES[source.key:lower()] or source.key
end

-- A new line for a source: its readable name as the label, and the source's starting format (Gold + trend for the ones
-- TSM shows a trend for). A flag's is its Suggest line, as in the defaults.
function M.NewLine(source)
  local flagKey = Flags.KeyOf(source.key)
  if flagKey then
    local line = DefaultSuggestionLine(flagKey)
    line.source, line.color = source.key, CopyColor(line.color)
    return line
  end
  local label = M.SourceName(source)
  local format = M.TSMHasTrend(source.key) and "trend" or source.format or "gold"
  return Line(source.key, label, format, true)
end

-- TSM's market trend, the same way its AuctionDB tooltip works it out: the % the value is above (or
-- below) the reference, rounded half up. nil when there's no reference to compare to.
function M.Trend(value, reference)
  if type(value) ~= "number" or type(reference) ~= "number" or reference == 0 then return nil end
  return math.floor((value - reference) * 100 / reference + 0.5)
end

M.INFO_SOURCES["rt:tsmgroup"] = { label = "TSM Group", text = function(item) return M.GroupText(item) end }

-- ============================================================================
-- Values for one item (cached for a second: tooltips refresh often while shown)
-- ============================================================================

local cache = { item = nil, time = 0, lines = nil }
local validity = {} -- source -> true once TSM said it's valid, until the settings change

-- Call after the line list or a line changes
function M.SettingsChanged()
  cache.item, cache.lines = nil, nil
  validity = {}
  Core.Suggest.Clear() -- (the Suggest is read again too: a source or a line may have changed)
end

-- Only a yes is remembered: a source TSM doesn't have yet is asked about again, so a custom source made in
-- TSM after login shows up without a reload
local function IsValid(source)
  if not validity[source] and Core.Prices.IsValid(source) then validity[source] = true end
  return validity[source] == true
end

-- Whether a line's source has values right now (the options page marks lines whose source is gone): one of the
-- default logic's names always does (the Suite works it out, under a flag's new or old name), any other while TSM
-- has it
function M.SourceExists(source)
  if M.INFO_SOURCES[strtrim(source or ""):lower()] or M.BlockOf(source) or M.SectionOf(source) then return true end
  if Flags.KeyOf(source) or Core.Prices.IsFormula(source) then return true end
  return Core.Prices.IsValid(source) and true or false
end

-- The item's values for every line that's on and that TSM has: { { line, source, value, reference }, ... } in
-- tooltip order. reference = a Gold + trend line's reference value (false when TSM has none for this item); block = a
-- block's rows instead of a value (M.ReadBlock); section = it's a header or a divider, which has no value (M.SECTIONS).
-- The list's suggestAt = where its flag lines start, lit or not: only in one split up by headers, dividers or blocks,
-- where a Suggest line that is added belongs there and not at the end. Its hasSuggestLines = whether any flag line is
-- on, lit or not.
-- Tooltip.lua turns them into text (and hides the ones that say so, like zero values).
function M.BuildLines(itemString)
  local now = Core.Now()
  if cache.item == itemString and cache.lines and now - cache.time < CACHE_SECONDS then return cache.lines end
  local priced, isSplitUp = {}, false
  for _, line in ipairs(M.Lines()) do
    local source = strtrim(line.source or "")
    -- (a Suggest line, not any line shown as a flag)
    if line.on and Flags.KeyOf(source) then
      priced.suggestAt, priced.hasSuggestLines = priced.suggestAt or #priced + 1, true
    end
    local info = M.INFO_SOURCES[source:lower()]
    if info and line.on then
      local text = info.text(itemString)
      if text then priced[#priced + 1] = { line = line, source = source, text = text } end
    end
    local kind = M.BlockOf(source)
    if kind and line.on then isSplitUp = true end
    local block = kind and line.on and M.ReadBlock(kind, itemString)
    if block then priced[#priced + 1] = { line = line, source = source, block = block } end
    local section = M.SectionOf(source)
    if section and line.on then
      priced[#priced + 1], isSplitUp = { line = line, source = source, section = section.kind }, true
    end
    -- (a RoboTools flag's line, saved under its new or its old name, reads the flag; it and the default logic's
    -- other names have the Suite's value whether TSM has them or not: Core.Prices.Value)
    local flagKey = Flags.KeyOf(source)
    if flagKey then source = Flags.Source(flagKey) end
    local fromSuite = flagKey or Core.Prices.IsFormula(source)
    if line.on and not (info or kind or section) and source ~= "" and (fromSuite or IsValid(source)) then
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
  if not isSplitUp then priced.suggestAt = nil end
  cache.item, cache.time, cache.lines = itemString, now, priced
  return priced
end

-- Which flag row a priced line is (its key), or nil for any other line
local function EntryFlagKey(entry)
  if entry.line.format ~= "flag" then return nil end
  return Flags.KeyOf(entry.source)
end

-- The player's own flag line for a suggestion (under the flag's new or old name), else the default one
local function SuggestionLine(key)
  for _, line in ipairs(M.Lines()) do
    if line.format == "flag" and Flags.KeyOf(line.source) == key then return line end
  end
  DEFAULT_SUGGESTION_LINES[key] = DEFAULT_SUGGESTION_LINES[key] or DefaultSuggestionLine(key)
  return DEFAULT_SUGGESTION_LINES[key]
end

-- The core's Suggest for the copy being hovered. A copy in a bag slot is asked the one way for a bag copy
-- (Core.Bags.SuggestOf over the slot's entry), so the tooltip says what RT Bags and RT Mail say; anything else (a link
-- in chat, the auction house, a worn item) by the item alone. entry = the core's entry for the bag slot the tooltip
-- shows (Core.Bags.SlotAt), or nil; isBound, isWorn = whether a copy outside the bags is soulbound, and whether you're
-- wearing it (then it's equipment).
---@param itemString string
---@param link string
---@param entry table|nil
---@param isBound boolean|nil
---@param isWorn boolean|nil
---@return table
function M.SuggestForCopy(itemString, link, entry, isBound, isWorn)
  if entry then return (Core.Bags.SuggestOf(entry, itemString)) end
  return Core.Suggest.For(itemString, Core.Item.SlotFacts(link, nil, nil, isBound, nil, nil, isWorn))
end

-- The lines for the copy being hovered, after the core's Suggest (Core.Suggest.For: the answer RT Bags, RT Mail and
-- RT Group Picker go by, and the one home of its rules). TSM's flags only know the item. The Suggest also knows what
-- you keep (a Do Not Sell group, equipment, a key, a quest item), junk, and this copy (soulbound, in an equipment
-- set), so a flag line TSM lit can be wrong here. Something you keep shows none of the flag lines. What the Suggest
-- takes away goes; what it adds shows in the spot of the first line it took away, else where your own line for it
-- sits, else at the end (your line for it, else the default one). priced = M.BuildLines(...); it's cached, so a
-- changed list is a new one.
-- suggest = the copy's Suggest (M.SuggestForCopy). Returns the lines, with suggestAt as M.BuildLines
-- has it, or the first line taken away from something you keep (its one Suggest line goes there).
function M.LinesForCopy(priced, suggest)
  local says = suggest.isKept and {} or suggest.says
  local flagged = {}
  for _, entry in ipairs(priced) do
    local key = EntryFlagKey(entry)
    if key and entry.value > 0 then flagged[key] = true end
  end
  -- (a line is only added with nothing taken away for junk: its Vendor never rests on prices, while the Suggest's
  -- other flags are the session's kept ones and could be older than these lines)
  local changed = suggest.isJunk and not flagged[Flags.JunkKey()]
  for key in pairs(flagged) do
    if not says[key] then changed = true end
  end
  if not changed then return priced end
  local forCopy, spot, ownSpot = {}, nil, nil
  for index, entry in ipairs(priced) do
    if index == priced.suggestAt then forCopy.suggestAt = #forCopy + 1 end
    local key = EntryFlagKey(entry)
    if key and entry.value > 0 and not says[key] then
      spot = spot or (#forCopy + 1)
    else
      -- (your own line for a flag the Suggest adds, unlit: the added line goes there when nothing was taken away)
      if key and says[key] and not flagged[key] then ownSpot = ownSpot or (#forCopy + 1) end
      forCopy[#forCopy + 1] = entry
    end
  end
  if priced.suggestAt then forCopy.suggestAt = suggest.isKept and spot or forCopy.suggestAt or #forCopy + 1 end
  spot = spot or ownSpot or forCopy.suggestAt or (#forCopy + 1)
  for _, key in ipairs(Flags.Keys()) do
    if says[key] and not flagged[key] then
      table.insert(forCopy, spot, { line = SuggestionLine(key), source = Flags.Source(key), value = 1 })
      spot = spot + 1
    end
  end
  return forCopy
end

-- TSM's item string for a link (or nil)
function M.ItemString(link)
  return TSM.ItemString(link)
end

-- The Group line's text: the item's group as the core's file system has it ("Sell > Mats", a move still waiting for
-- Sync counted), or "Ungrouped" when it's in none
---@param itemString string
---@return string
function M.GroupText(itemString)
  local path = Core.FileSystem.FolderOf(itemString)
  return path and TSM.FormatGroup(path) or "Ungrouped"
end

-- ============================================================================
-- Start up
-- ============================================================================

-- Its page (Options.lua) and the block on item tooltips (Tooltip.lua)
function M:OnEnable()
  M.CreateOptions()
  M.EnableHook()
end
