-- RT Tooltip (RoboTools: TSM Enhancement Suite module; was Price Tooltip): adds a block to item tooltips with
-- your TSM custom sources, in your order, with readable labels and formats. TSM's own tooltip can only list
-- custom sources a-z by their lowercase names; turn those lines off in TSM's tooltip settings so nothing shows twice.
-- Values only come from TSM_API.GetCustomPriceValue (through Core.TSM), never from TSM's internals.
-- Files: RTTooltip.lua (this: settings, the lines, values and formats; no frames), Tooltip.lua (draws the
-- block on item tooltips), Options.lua (its page).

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
--   global.lines = { { source, label, format, hideZero, on, color }, ... } in tooltip order; nil = the
--     defaults below (so default changes in a release reach everyone who hasn't edited their list)
--     source: any TSM price string (usually one source name)
--     format: "gold" / "percent" / "number" / "flag" (flag: just the label, only when the value is above 0)
--       / "trend" (gold with TSM's market trend in front, like its "Market value and trend" line; other
--       prices get the same trend against dbhistorical)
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

-- The guide's custom sources, grouped: vendor prices, AH prices, market activity, best action, then the
-- extras (off). Each is Line(source, label, format, on, hideZero, color).
local SOURCES, SUGGESTIONS, SUGGEST = Core.Config.SOURCES, Core.Config.SUGGESTIONS, Core.Config.SUGGEST_PREFIX
local DEFAULT_LINES = {
  Line("vendorbuy", "Vendor Buy", "gold", true, true, LINE_COLORS.vendorBuy),
  Line("vendorsell", "Vendor Sell", "gold", true, true, LINE_COLORS.vendorSell),
  Line("dbminbuyout", "Min Buyout", "gold", true),
  Line("mktavgprice", "Market Avg", "trend", true),
  Line("totlistings", "Listings", "number", true, false),
  Line("regiondailysold", "Sold per Day", "number", true),
  Line("saleratepct", "Sale Rate", "percent", true),
  Line(SOURCES.ah, SUGGEST .. SUGGESTIONS.ah, "flag", true, true, LINE_COLORS.ah),
  Line(SOURCES.de, SUGGEST .. SUGGESTIONS.de, "flag", true, true, LINE_COLORS.de),
  Line(SOURCES.vendor, SUGGEST .. SUGGESTIONS.vendor, "flag", true, true, LINE_COLORS.vendor),
  Line("dbmarket", "Market Value", "trend", false),
  Line("predictedsaleprice", "Predicted Sale", "gold", false),
  Line("ahnet", "AH Net", "gold", false),
  Line("denet", "DE Net", "gold", false),
  Line("vendornet", "Vendor Net", "gold", false),
  Line("craftvalue", "Craft Value", "gold", false),
  Line("matcostestimate", "Mat Cost", "gold", false),
  Line("minpostprice", "Min Post", "gold", false),
  Line("normalpostprice", "Normal Post", "gold", false),
  Line("maxpostprice", "Max Post", "gold", false),
  Line("regionsaleprice", "Region Sale Avg", "gold", false),
}

-- The suggestion lines as the defaults have them: shown in a Disenchant line's place (M.LinesForCopy) when the
-- player's own list has no line for that suggestion
local DEFAULT_SUGGESTION_LINES = {}
for _, key in ipairs(Core.Config.SUGGESTION_ORDER) do
  DEFAULT_SUGGESTION_LINES[key] = Line(SOURCES[key], SUGGEST .. SUGGESTIONS[key], "flag", true, true, LINE_COLORS[key])
end

local M = Core:NewModule("RTTooltip", {
  title = "RT Tooltip",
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
})
ns.RTTooltip = M
M.DEFAULT_LINES = DEFAULT_LINES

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
  local sources, builtIn = {}, {} -- sources starts as the custom ones; the built-in ones are added after
  for name, tsmFormat in pairs(TSM.CustomSources()) do
    sources[#sources + 1] = { key = name, custom = true, format = TSM_FORMATS[tsmFormat] or "gold" }
  end
  for _, tsmSource in ipairs(TSM.PriceSources()) do
    local key = tsmSource.key:lower()
    builtIn[#builtIn + 1] = { key = key, label = tsmSource.label, custom = false, format = BuiltInFormat(key) }
  end
  local byKey = function(a, b) return a.key < b.key end
  table.sort(sources, byKey)
  table.sort(builtIn, byKey)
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

-- A new line for a source: TSM's description without its "AuctionDB - " part (or the source's name)
-- as the label, and the source's starting format (Gold + trend for the ones TSM shows a trend for)
function M.NewLine(source)
  local label = source.label and (source.label:match("^.- %- (.+)$") or source.label) or source.key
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
M.INFO_SOURCES["rt:rtgroup"] = { label = "RT Group", text = function(item) return M.CategoryText(item) end }

-- ============================================================================
-- Values for one item (cached for a second: tooltips refresh often while shown)
-- ============================================================================

local cache = { item = nil, time = 0, lines = nil }
local validity = {} -- source -> true once TSM said it's valid, until the settings change

-- Call after the line list or a line changes
function M.SettingsChanged()
  cache.item, cache.lines = nil, nil
  validity = {}
  Core.Verdict.Clear() -- (the verdict is read again too: a source or a line may have changed)
end

-- Only a yes is remembered: a source TSM doesn't have yet is asked about again, so a custom source made in
-- TSM after login shows up without a reload
local function IsValid(source)
  if not validity[source] and TSM.IsPriceValid(source) then validity[source] = true end
  return validity[source] == true
end

-- Whether TSM has this source right now (the options page marks lines whose source is gone)
function M.SourceExists(source)
  if M.INFO_SOURCES[strtrim(source or ""):lower()] then return true end
  local flagKey = TSM.FlagKey(source) -- (a RoboTools flag counts under whichever name TSM has for it)
  if flagKey then source = TSM.FlagSource(flagKey) end
  return TSM.IsPriceValid(source) and true or false
end

-- The item's values for every line that's on and that TSM has: { { line, source, value, reference }, ... } in
-- tooltip order. reference = a Gold + trend line's reference value (false when TSM has none for this item).
-- Tooltip.lua turns them into text (and hides the ones that say so, like zero values).
function M.BuildLines(itemString)
  local now = Core.Now()
  if cache.item == itemString and cache.lines and now - cache.time < CACHE_SECONDS then return cache.lines end
  local priced = {}
  for _, line in ipairs(M.Lines()) do
    local source = strtrim(line.source or "")
    local info = M.INFO_SOURCES[source:lower()]
    if info and line.on then
      local text = info.text(itemString)
      if text then priced[#priced + 1] = { line = line, source = source, text = text } end
    end
    -- (a RoboTools flag's line, saved under its new or its old name, reads the name TSM has for that flag)
    local flagKey = TSM.FlagKey(source)
    if flagKey then source = TSM.FlagSource(flagKey) end
    if line.on and not info and source ~= "" and IsValid(source) then
      local value, reference = TSM.PriceValue(source, itemString), nil
      local referenceSource = line.format == "trend" and M.TrendReference(source)
      if referenceSource and value then
        reference = IsValid(referenceSource) and TSM.PriceValue(referenceSource, itemString) or false
      end
      if type(value) == "number" then
        priced[#priced + 1] = { line = line, source = source, value = value, reference = reference }
      end
    end
  end
  cache.item, cache.time, cache.lines = itemString, now, priced
  return priced
end

-- Which of the guide's flags a priced line is ("ah" / "de" / "vendor"), or nil for any other line
local function FlagKey(entry)
  if entry.line.format ~= "flag" then return nil end
  return TSM.FlagKey(entry.source)
end

-- The player's own flag line for a suggestion (under the flag's new or old name), else the default one
local function SuggestionLine(key)
  for _, line in ipairs(M.Lines()) do
    if line.format == "flag" and TSM.FlagKey(line.source) == key then return line end
  end
  return DEFAULT_SUGGESTION_LINES[key]
end

-- The lines for the copy being hovered, after the core's verdict (Core.Verdict, the one RT Bags, RT Mail and
-- RT Group Picker go by): something you keep (the DNS flag, an equipment set) shows no suggestion at all; a DE flag
-- on something that can't be disenchanted (an enchanting mat) reads Post Auction, or Vendor Item when soulbound; a
-- soulbound DE item on a character without Enchanting reads Vendor Item; a soulbound item never reads Post
-- Auction; a grey item reads Vendor Item (rtjunk). What the verdict takes away goes; what it adds shows in the spot
-- of the first line it took away, else where your own line for it sits, else at the end (your line for it, else
-- the default one). priced = M.BuildLines(...); it's cached, so a changed list is a new one.
-- facts = what the game says about this copy: { inSet, isQuest, isKey }. Returns the lines and the verdict.
function M.LinesForCopy(priced, itemString, isBound, facts)
  facts = facts or {}
  local verdict = Core.Verdict.For({ itemString = itemString, isBound = isBound, inSet = facts.inSet,
    isQuest = facts.isQuest, isKey = facts.isKey })
  local says = verdict.isKept and {} or verdict.says
  local flagged = {}
  for _, entry in ipairs(priced) do
    local key = FlagKey(entry)
    if key and entry.value > 0 then flagged[key] = true end
  end
  -- (a line is only added with nothing taken away for junk: its Vendor never rests on prices, while the verdict's
  -- other flags are the session's kept ones and could be older than these lines)
  local changed = verdict.isJunk and not flagged.vendor
  for key in pairs(flagged) do
    if not says[key] then changed = true end
  end
  if not changed then return priced, verdict end
  local forCopy, spot, ownSpot = {}, nil, nil
  for _, entry in ipairs(priced) do
    local key = FlagKey(entry)
    if key and entry.value > 0 and not says[key] then
      spot = spot or (#forCopy + 1)
    else
      -- (your own line for a flag the verdict adds, unlit: the added line goes there when nothing was taken away)
      if key and says[key] and not flagged[key] then ownSpot = ownSpot or (#forCopy + 1) end
      forCopy[#forCopy + 1] = entry
    end
  end
  spot = spot or ownSpot or (#forCopy + 1)
  for _, key in ipairs(Core.Config.SUGGESTION_ORDER) do
    if says[key] and not flagged[key] then
      table.insert(forCopy, spot, { line = SuggestionLine(key), source = TSM.FlagSource(key), value = 1 })
      spot = spot + 1
    end
  end
  return forCopy, verdict
end

-- TSM's item string for a link (or nil)
function M.ItemString(link)
  return TSM.ItemString(link)
end

-- The Group line's text: the item's folder ("Sell > Mats": a TSM group, the DNS group too, or an RT folder), or
-- "Ungrouped" when it's in none
---@param itemString string
---@return string
function M.GroupText(itemString)
  local path = Core.FileSystem.FolderOf(itemString)
  return path and TSM.FormatGroup(path) or "Ungrouped"
end

-- An item's RT group ("Consumables > Potions"): the catalog's place for it, whatever TSM group it's in. nil when the
-- catalog has no place for it.
---@param itemString string
---@return string|nil
function M.CategoryText(itemString)
  local path = Core.Catalog.Path(itemString)
  return path and Core.Catalog.Label(path) or nil
end

-- ============================================================================
-- Start up
-- ============================================================================

-- Its page (Options.lua) and the block on item tooltips (Tooltip.lua)
function M:OnEnable()
  M.CreateOptions()
  M.EnableHook()
end
