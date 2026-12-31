--[[
  The levers: every number in the default logic that is our choice. The Suggest and the strings written into TSM both
  take it from here. A number the game sets, like the auction house's 5% cut, isn't a lever. They're whole numbers, and
  account-wide like TSM's custom sources.
]]

local _, ns = ...
local Core = ns.Core
local Levers = {}
Core.Levers = Levers

-- A formula writes a lever as this and its name: "rtvarhighvalue"
Levers.PREFIX = "rtvar"

local GOLD = 10000

-- The levers page's sections, in its order
Levers.SECTIONS = {
  { key = "demand", title = "When the AH Counts" },
  { key = "trend", title = "Price Trend" },
  { key = "expected", title = "Expected Sale Price" },
  { key = "post", title = "Post Prices" },
  { key = "cost", title = "What a Post Costs" },
  { key = "material", title = "What a Material Costs" },
}

--[[
  The levers, in the levers page's order
  title, line: what players read. section: its key in SECTIONS
  kind: "money" (copper), "percent" (a whole percent) or "number"
  old: the TSM custom source the knob was before, read into the lever once. TSM reads one below 1 as missing, so its min
    is 1
  shipped: the number the old custom sources had typed in, where the default moved since
]]
Levers.LIST = {
  {
    name = "highvalue",
    title = "High-value line",
    section = "demand",
    default = 5 * GOLD,
    min = 1,
    max = 100000 * GOLD,
    kind = "money",
    old = "uvarhighvalue",
    line = "Items worth at least this need only the high-value sale rate to count for the AH.",
  },
  {
    name = "highsaleratemin",
    title = "High-value sale rate",
    section = "demand",
    default = 5,
    min = 1,
    max = 100,
    kind = "percent",
    old = "uvarhighsaleratemin",
    line = "The sale rate a high-value item needs to count for the AH.",
  },
  {
    name = "saleratemin",
    title = "Sale rate",
    section = "demand",
    default = 20,
    min = 1,
    max = 100,
    kind = "percent",
    old = "uvarsaleratemin",
    line = "The sale rate any other item needs to count for the AH.",
  },
  {
    name = "dailysoldmin",
    title = "Sold per day",
    section = "demand",
    default = 25,
    min = 1,
    max = 100000,
    kind = "number",
    old = "uvardailysoldmin",
    line = "How many must sell a day in the region, together with that sale rate.",
  },
  {
    name = "vendorbar",
    title = "AH over vendor",
    section = "demand",
    default = 120,
    min = 100,
    max = 1000,
    kind = "percent",
    line = "The AH must beat this share of the vendor price before posting wins over vendoring.",
  },
  {
    name = "movepct",
    title = "Rising or crashing",
    section = "trend",
    default = 10,
    min = 1,
    max = 99,
    kind = "percent",
    old = "uvarmovepct",
    line = "How far the recent price must sit from the market value to count as rising or crashing.",
  },
  {
    name = "hardmovepct",
    title = "Rising or crashing hard",
    section = "trend",
    default = 25,
    min = 1,
    max = 99,
    kind = "percent",
    old = "uvarhardmovepct",
    line = "How far it must sit to count as rising or crashing hard.",
  },
  {
    name = "recentweight",
    title = "Recent price weight",
    section = "trend",
    default = 2,
    min = 0,
    max = 10,
    kind = "number",
    line = "How many times the recent price counts against the market value in the average price.",
  },
  {
    name = "listweight",
    title = "Lean on lowest buyout",
    section = "expected",
    default = 100,
    min = 1,
    max = 100,
    kind = "percent",
    shipped = 67,
    line = "How much the expected sale price leans on today's lowest buyout instead of the region's sale average.",
  },
  {
    name = "swingweight",
    title = "Lean while swinging",
    section = "expected",
    default = 100,
    min = 1,
    max = 100,
    kind = "percent",
    shipped = 90,
    line = "That lean while the price is rising or crashing hard.",
  },
  {
    name = "buyoutcap",
    title = "Lowest buyout cap",
    section = "expected",
    default = 120,
    min = 100,
    max = 1000,
    kind = "percent",
    line = "A lowest buyout above this share of the average price is read at this share.",
  },
  {
    name = "buyoutfloor",
    title = "Lowest buyout floor",
    section = "expected",
    default = 80,
    min = 1,
    max = 100,
    kind = "percent",
    line = "A lowest buyout below this share of the average price is read at this share, unless prices are crashing.",
  },
  {
    name = "crashfloor",
    title = "Min Buyout / Mkt Avg Floor",
    section = "expected",
    default = 50,
    min = 1,
    max = 100,
    kind = "percent",
    line = "Puts a floor on an item's min buyout in the event an item's current min buyout is below this % of the "
      .. "market avg.",
  },
  {
    name = "minposthardrising",
    title = "Min post, rising hard",
    section = "post",
    default = 90,
    min = 1,
    max = 1000,
    kind = "percent",
    line = "The minimum post price as a share of the expected sale price while it rises hard.",
  },
  {
    name = "minpostrising",
    title = "Min post, rising",
    section = "post",
    default = 85,
    min = 1,
    max = 1000,
    kind = "percent",
    line = "The minimum post price while it rises.",
  },
  {
    name = "minpoststeady",
    title = "Min post, steady",
    section = "post",
    default = 75,
    min = 1,
    max = 1000,
    kind = "percent",
    line = "The minimum post price while it holds steady.",
  },
  {
    name = "minpostcrashing",
    title = "Min post, crashing",
    section = "post",
    default = 65,
    min = 1,
    max = 1000,
    kind = "percent",
    line = "The minimum post price while it crashes.",
  },
  {
    name = "minposthardcrashing",
    title = "Min post, crashing hard",
    section = "post",
    default = 55,
    min = 1,
    max = 1000,
    kind = "percent",
    line = "The minimum post price while it crashes hard.",
  },
  {
    name = "normalpost",
    title = "Normal post",
    section = "post",
    default = 150,
    min = 100,
    max = 10000,
    kind = "percent",
    line = "The normal post price as a share of the minimum post price.",
  },
  {
    name = "maxpost",
    title = "Max post",
    section = "post",
    default = 300,
    min = 100,
    max = 10000,
    kind = "percent",
    line = "The maximum post price as a share of the minimum post price.",
  },
  {
    name = "posthours",
    title = "Auction hours",
    section = "cost",
    default = 2,
    min = 1,
    max = 48,
    kind = "number",
    old = "uvarposthours",
    line = "How long an auction runs, in hours, for the deposit it may lose.",
  },
  {
    name = "maxexpires",
    title = "Most expires",
    section = "cost",
    default = 20,
    min = 1,
    max = 1000,
    kind = "number",
    old = "uvarmaxexpires",
    line = "The most times an auction is counted as expiring before it sells.",
  },
  {
    name = "reposthours",
    title = "Repost hours per miss",
    section = "cost",
    default = 12,
    min = 1,
    max = 168,
    kind = "number",
    line = "How many hours of reposting each missed sale is counted as, for the deposit it may lose.",
  },
  {
    name = "depositsalerate",
    title = "Lowest deposit sale rate",
    section = "cost",
    default = 5,
    min = 1,
    max = 100,
    kind = "percent",
    line = "The lowest sale rate the deposit it may lose is worked out from, so an item that never sells has an end.",
  },
  {
    name = "craftfloor",
    title = "Crafting cost floor",
    section = "material",
    default = 50,
    min = 1,
    max = 100,
    kind = "percent",
    line = "A crafting cost under this share of the AH price isn't counted, like a craft on a cooldown: the material "
      .. "costs its AH price, or a vendor's when that's lower.",
  },
}

local leversByName = {}
for _, lever in ipairs(Levers.LIST) do leversByName[lever.name] = lever end

local getStore -- callback() -> { [name] = value }, only what the player changed

--- Reading and saving

--- Find a lever by its name
---@param name string
---@return table|nil
function Levers.FindLever(name)
  return leversByName[name]
end

--- Get what a formula calls a lever: "highvalue" -> "rtvarhighvalue"
---@param name string a lever's name
---@return string
function Levers.GetPlaceholder(name)
  return Levers.PREFIX .. name
end

--- Find the lever a formula's source name stands for, or nil when it isn't one
---@param sourceName string
---@return string|nil
function Levers.FindPlaceholderLeverName(sourceName)
  if type(sourceName) ~= "string" or sourceName:sub(1, #Levers.PREFIX) ~= Levers.PREFIX then
    return nil
  end
  local name = sourceName:sub(#Levers.PREFIX + 1)
  return leversByName[name] and name or nil
end

--- Check whether a value can be a lever's: a whole number between its bounds
---@param name string
---@param value any
---@return boolean ok
---@return string|nil reason
function Levers.Check(name, value)
  local lever = leversByName[name]
  if not lever then
    return false, ("There is no lever named %s."):format(tostring(name))
  end

  if type(value) ~= "number" or value ~= math.floor(value) then
    return false, "It has to be a whole number."
  end

  if value < lever.min or value > lever.max then
    return false, ("It has to be between %d and %d."):format(lever.min, lever.max)
  end

  return true
end

--- Set where the player's values are kept. Without it every lever is its default
---@param callback fun(): table|nil
function Levers.UseStore(callback)
  getStore = callback
end

--- Get what the player set a lever to, or its default. A saved value the lever no longer takes counts as not set
---@param name string
---@return number
function Levers.Get(name)
  local lever = leversByName[name]
  if not lever then
    error("unknown lever: " .. tostring(name), 2)
  end

  local savedValues = getStore and getStore()
  local value = savedValues and savedValues[name]
  if value ~= nil and Levers.Check(name, value) then
    return value
  end

  return lever.default
end

--[[
  Save a lever. The Suite uses it at once while Prices.GetLeversFrom says "wanted" or "unmatched", else after the next
  write into TSM
]]
---@param name string
---@param value number
---@return boolean ok
---@return string|nil reason
function Levers.Set(name, value)
  local ok, reason = Levers.Check(name, value)
  if not ok then
    return false, reason
  end

  local savedValues = getStore and getStore()
  if type(savedValues) ~= "table" then
    return false, "RoboTools' settings aren't loaded yet."
  end

  -- The default is saved as nothing, so a later RoboTools can move it
  if value == leversByName[name].default then
    savedValues[name] = nil
  else
    savedValues[name] = value
  end

  -- The Suggests kept so far came from the old value
  if Core.Suggest then
    Core.Suggest.Refresh()
  end

  return true
end

--- Get every lever's value by name. isDefaultsOnly = as if the player set none
---@param isDefaultsOnly boolean|nil
---@return table<string, number>
function Levers.GetValues(isDefaultsOnly)
  local values = {}
  for _, lever in ipairs(Levers.LIST) do
    if isDefaultsOnly then
      values[lever.name] = lever.default
    else
      values[lever.name] = Levers.Get(lever.name)
    end
  end
  return values
end

--- Get every lever's value as the old custom sources had it, which TSM's old strings were made from
---@return table<string, number>
function Levers.GetShippedValues()
  local values = {}
  for _, lever in ipairs(Levers.LIST) do
    values[lever.name] = lever.shipped or lever.default
  end
  return values
end

--- As text

--- Write a lever's value as players read it: "5g", "120%" or a plain number
---@param name string
---@param value number
---@return string
function Levers.GetValueText(name, value)
  local lever = leversByName[name]
  if not lever or type(value) ~= "number" then
    return tostring(value)
  end

  if lever.kind == "money" then
    return Core.Logic.Eval.WriteNumber(value, true)
  end

  if lever.kind == "percent" then
    return ("%d%%"):format(value)
  end

  return ("%d"):format(value)
end

--- Read typed text as a value of one kind of lever, or nil and what to type instead
local function ParseValueOfKind(kind, text)
  if kind == "money" then
    local Logic = Core.Logic
    local tree = Logic.Lang.Parse(text)
    local copper = tree and Logic.Eval.CalculateConstant(tree)
    if not copper then
      return nil, "Type an amount like 5g or 5g 20s."
    end

    return copper
  end

  -- The sign is only how it reads: "120%" is 120 here, never TSM's 1.2
  if kind == "percent" then
    text = text:gsub("%s*%%$", "")
  end

  local number = tonumber(text)
  if not number then
    return nil, "Type a whole number."
  end

  return number
end

--- Read what a player typed for a lever: "5g 20s" or copper alone, "120" or "120%", or a number
---@param name string
---@param text string
---@return number|nil value
---@return string|nil reason
function Levers.Parse(name, text)
  local lever = leversByName[name]
  if not lever then
    return nil, ("There is no lever named %s."):format(tostring(name))
  end

  text = type(text) == "string" and text:match("^%s*(.-)%s*$") or ""
  if text == "" then
    return nil, "Type a value."
  end

  local value, parseReason = ParseValueOfKind(lever.kind, text)
  if not value then
    return nil, parseReason
  end

  local ok, reason = Levers.Check(name, value)
  if ok then
    return value
  end

  -- A player reads the bounds the way they type them
  if reason:find("between", 1, true) then
    local minText, maxText = Levers.GetValueText(name, lever.min), Levers.GetValueText(name, lever.max)
    reason = ("It has to be from %s to %s."):format(minText, maxText)
  end

  return nil, reason
end
