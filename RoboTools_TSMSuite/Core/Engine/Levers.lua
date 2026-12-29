-- RoboToolsCore, back end: the levers, every number in the default logic that is our choice (the old TSM knobs and
-- the rest), in one registry. The formulas name a lever as "rtvar<name>" (Logic/Formulas.lua); the Suite's math
-- and the strings written for TSM both take its value from here, never the other way round. A number the game sets
-- (the auction house's 5% cut, the deposit rate) and the 1c "nothing" markers are not levers.
-- Account-wide, like TSM's custom sources. Every lever is a whole number between its bounds: an old knob below 1
-- would read as missing in TSM, so those start at 1. Saved values come through a store the Suite hands over
-- (`Levers.UseStore`); without one every lever is its default. Pure Lua, no game calls.

local _, ns = ...
local Core = ns.Core
local Levers = {}
Core.Levers = Levers

-- What a lever is named as inside a formula: "rtvar" .. name
Levers.PREFIX = "rtvar"

local GOLD = 10000

-- The levers page's sections, in its order: key -> the header players read
Levers.SECTIONS = {
  { key = "demand", title = "When the AH Counts" },
  { key = "trend", title = "Price Trend" },
  { key = "expected", title = "Expected Sale Price" },
  { key = "post", title = "Post Prices" },
  { key = "cost", title = "What a Post Costs" },
  { key = "material", title = "What a Material Costs" },
}

-- The levers, in the order the levers page lists them. title = what players read, section = its SECTIONS key,
-- kind: "money" (copper), "percent" (a whole percent), "number". old = the TSM custom source the knob was before
-- (read into the levers once, by RT Setup). shipped = the number the old custom sources typed in, where the default
-- moved since (`Levers.Shipped`).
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

local byName = {}
for _, lever in ipairs(Levers.LIST) do byName[lever.name] = lever end

local store -- fn() -> { [name] = value } of the values a player changed, or nil

---The lever by its name, or nil
---@param name string
---@return table|nil
function Levers.Info(name)
  return byName[name]
end

---What a formula calls a lever: "highvalue" -> "rtvarhighvalue"
---@param name string a lever's name
---@return string
function Levers.Placeholder(name)
  return Levers.PREFIX .. name
end

---The lever a formula's source name stands for, or nil when it isn't one
---@param sourceName string
---@return string|nil
function Levers.FromPlaceholder(sourceName)
  if type(sourceName) ~= "string" or sourceName:sub(1, #Levers.PREFIX) ~= Levers.PREFIX then
    return nil
  end
  local name = sourceName:sub(#Levers.PREFIX + 1)
  return byName[name] and name or nil
end

---Whether a value can be a lever's: a whole number between its bounds. false + why when not.
---@param name string
---@param value any
---@return boolean ok
---@return string|nil why
function Levers.Check(name, value)
  local lever = byName[name]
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

---Where the values a player changed are kept (the Suite hands over a function that returns that table)
---@param get fun(): table|nil
function Levers.UseStore(get)
  store = get
end

---A lever's value: what the player set, when it is still a value the lever can take, else its default
---@param name string
---@return number
function Levers.Get(name)
  local lever = byName[name]
  if not lever then
    error("unknown lever: " .. tostring(name), 2)
  end

  local saved = store and store()
  local value = saved and saved[name]
  if value ~= nil and Levers.Check(name, value) then
    return value
  end

  return lever.default
end

---Saves what the player wants a lever at (its default saves as nothing). false + why when the value can't be the
---lever's, or no store was handed over. This is the wanted value: the Suggest and TSM's strings move to it together
---at the next write into TSM (Core.Prices.Levers says which values TSM was written with).
---@param name string
---@param value number
---@return boolean ok
---@return string|nil why
function Levers.Set(name, value)
  local ok, why = Levers.Check(name, value)
  if not ok then
    return false, why
  end

  local saved = store and store()
  if type(saved) ~= "table" then
    return false, "RoboTools' settings aren't loaded yet."
  end

  if value == byName[name].default then
    saved[name] = nil
  else
    saved[name] = value
  end

  if Core.Prices then
    Core.Prices.Clear()
  end -- (its levers are worked out again)

  return true
end

---Every lever's value, by name (the defaults when `defaults` is true)
---@param defaults boolean|nil
---@return table<string, number>
function Levers.Values(defaults)
  local values = {}
  for _, lever in ipairs(Levers.LIST) do
    values[lever.name] = defaults and lever.default or Levers.Get(lever.name)
  end
  return values
end

---Every lever's value as the old custom sources had it typed in (a lever's default, or its `shipped` number where
---the default moved since): what TSM's old strings were made from
---@return table<string, number>
function Levers.Shipped()
  local values = {}
  for _, lever in ipairs(Levers.LIST) do
    values[lever.name] = lever.shipped or lever.default
  end
  return values
end

---A lever's value as players read it: money as gold, silver and copper ("5g"), a percent with its sign ("120%"), a
---number as it is
---@param name string
---@param value number
---@return string
function Levers.Text(name, value)
  local lever = byName[name]
  if not lever or type(value) ~= "number" then
    return tostring(value)
  end

  if lever.kind == "money" then
    return Core.Logic.Eval.NumberText(value, true)
  end

  if lever.kind == "percent" then
    return ("%d%%"):format(value)
  end

  return ("%d"):format(value)
end

---What a player typed for a lever, as its value: money as TSM reads it ("5g", "5g 20s", or copper alone), a
---percent with or without its sign ("120" or "120%"), a number. nil + why when it isn't a value the lever can take.
---@param name string
---@param text string
---@return number|nil value
---@return string|nil why
function Levers.Parse(name, text)
  local lever = byName[name]
  if not lever then
    return nil, ("There is no lever named %s."):format(tostring(name))
  end

  text = type(text) == "string" and text:match("^%s*(.-)%s*$") or ""
  if text == "" then
    return nil, "Type a value."
  end

  local value
  if lever.kind == "money" then
    local Logic = Core.Logic
    local tree = Logic.Lang.Parse(text)
    value = tree and Logic.Eval.Constant(tree)
    if not value then
      return nil, "Type an amount like 5g or 5g 20s."
    end
  else
    -- (a percent's sign is only how it reads: "120%" is 120 here, never TSM's 1.2)
    value = tonumber(lever.kind == "percent" and text:gsub("%s*%%$", "") or text)
    if not value then
      return nil, "Type a whole number."
    end
  end

  local ok, why = Levers.Check(name, value)
  if not ok then
    if lever.min and lever.max and why and why:find("between", 1, true) then
      why = ("It has to be from %s to %s."):format(Levers.Text(name, lever.min), Levers.Text(name, lever.max))
    end

    return nil, why
  end

  return value
end
