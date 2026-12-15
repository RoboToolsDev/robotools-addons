-- RoboToolsCore, back end: the default logic's values for an item, worked out by the Suite itself from TSM's own price
-- sources (the formulas: Logic/Formulas.lua; TSM's rules: Logic/Eval.lua; TSM's prices: TSM.PriceInputs). TSM keeps
-- only the short list of custom sources RT Setup writes, so every other name of the default logic (ahnet's helpers,
-- the nets, the three flags) has its value here. The Suggest, RT Tooltip's lines, the file system's one read and the
-- Flag Editor ask here, so they all get the value the Suggest goes by.

local _, ns = ...
local Core = ns.Core
local TSM, Levers, Lang, Eval, Formulas = Core.TSM, Core.Levers, Core.Logic.Lang, Core.Logic.Eval, Core.Logic.Formulas

local Prices = {}
Core.Prices = Prices

-- The levers the Suite works its values out with. These must be the values TSM's strings were last written with, so
-- the Suggest and TSM's Auctioning can't drift apart (a lever change waits for one "Update TSM" click). Until the
-- Suite keeps what it wrote (RT Setup's write), that is the levers as they stand.
---@return table<string, number> lever name -> value
function Prices.Levers()
  return Levers.Values()
end

-- The formulas' trees with the levers typed in, kept for the lever values they were made with (one parse per
-- formula, not one per item)
local bound = { key = nil, trees = nil }

local function TreesFor(levers)
  local parts = {}
  for index, lever in ipairs(Levers.LIST) do parts[index] = tostring(levers[lever.name]) end
  local key = table.concat(parts, ",")
  if bound.key ~= key then bound.key, bound.trees = key, {} end
  return bound.trees
end

-- The last item's read, reused for a moment: a tooltip asks for several of the default logic's names (and the
-- Suggest) for one item on every redraw, and TSM's prices don't move within a second
local REUSE_SECONDS = 1
local last = { itemString = nil, trees = nil, time = 0, read = nil }

-- A read of the default logic's values for one item: read(name) -> a formula's value as TSM reads a named custom
-- source (whole copper, 0 or below = nil), or any other name as TSM holds it (TSM.PriceInputs). Each name is
-- worked out once per read function: ask for one per item and read every name you need from it. fresh = ask TSM
-- now, never the moment-old read (one item being looked at, where new prices should show).
---@param itemString string
---@param fresh boolean|nil
---@return fun(name: string): number|nil read
function Prices.Reader(itemString, fresh)
  local levers = Prices.Levers()
  local trees, now = TreesFor(levers), Core.Now()
  if not fresh and last.itemString == itemString and last.trees == trees and now - last.time < REUSE_SECONDS then
    return last.read
  end
  local read = Eval.Reader(Formulas.SOURCES, TSM.PriceInputs(itemString), levers, trees)
  last.itemString, last.trees, last.time, last.read = itemString, trees, now, read
  return read
end

-- Forgets the moment-old read, so the next one asks TSM again (Core.Suggest.Clear: prices or settings changed)
function Prices.Clear()
  last.itemString, last.read = nil, nil
end

-- A source name as TSM matches it: trimmed, lowercase
local function Plain(source)
  return type(source) == "string" and strtrim(source):lower() or ""
end

-- Whether a name is one of the default logic's (Formulas.SOURCES): the Suite has its value whether TSM has it or not
---@param source string|nil
---@return boolean
function Prices.IsFormula(source)
  return Formulas.SOURCES[Plain(source)] ~= nil
end

-- The Suite's value for one of the default logic's names (nil for any other name, or when it has no value). A
-- RoboTools flag's name, new or old (Core/Config.lua), reads as that flag: 1 when it's on, else nil.
---@param source string|nil
---@param itemString string|nil
---@return number|nil
function Prices.Formula(source, itemString)
  if not itemString then return nil end
  local name = Plain(source)
  local flagKey = TSM.FlagKey(name)
  if flagKey then name = Core.Config.SOURCES[flagKey] end
  if not Formulas.SOURCES[name] then return nil end
  return Prices.Reader(itemString)(name)
end

-- What a source gives for an item, for anything that reads one by name (a tooltip line, the file system's read, the
-- Flag Editor): a RoboTools flag is always the Suite's (the Suggest goes by it, whatever TSM still has under that
-- name); another name of the default logic is TSM's while TSM has it (an account that hasn't taken the short list
-- yet), else the Suite's; anything else (TSM's own sources, the player's, a whole price string) is TSM's. A whole
-- price string that names a source TSM no longer has gets nothing. `tsmHas` = the caller's own check of whether TSM
-- has a source (RT Tooltip keeps its answers); left out, TSM is asked.
---@param source string
---@param itemString string|nil
---@param tsmHas (fun(source: string): boolean)|nil
---@return number|nil
function Prices.Value(source, itemString, tsmHas)
  if not itemString then return nil end
  local name = Plain(source)
  if TSM.FlagKey(name) then return Prices.Formula(name, itemString) end
  if Formulas.SOURCES[name] and not (tsmHas or TSM.IsPriceValid)(name) then
    return Prices.Formula(name, itemString)
  end
  return TSM.PriceValue(source, itemString)
end

-- The default logic's formulas as TSM text with the levers in use typed in as numbers (the helpers stay named): for
-- a reader that shows or hands TSM the formulas themselves (the Flag Editor). Kept for the lever values they were
-- made with; read the table, don't change it.
local texts = { trees = nil, byName = nil } -- (made again whenever the lever values change: TreesFor's table does)

---@return table<string, string> name -> TSM text
function Prices.FormulaTexts()
  local levers = Prices.Levers()
  local trees = TreesFor(levers)
  if texts.trees ~= trees then
    local byName = {}
    for name, text in pairs(Formulas.SOURCES) do
      byName[name] = Lang.ToTSM(Eval.Bind(assert(Lang.Parse(text)), levers))
    end
    texts.trees, texts.byName = trees, byName
  end
  return texts.byName
end

-- The default logic's names with how each reads ("gold", "number" or "pct", as TSM names a custom source's format),
-- for a list of sources to pick from: the Suite has a value for each, whether TSM has it or not
---@return table<string, string>
function Prices.Formats()
  return Formulas.FORMATS
end
