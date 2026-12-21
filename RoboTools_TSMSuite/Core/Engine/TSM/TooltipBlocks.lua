-- RoboToolsCore, back end: TSM's own Crafting and Disenchant blocks on item tooltips, read and switched. Two of TSM's
-- settings (the keys are in TSM.KEYS): which lines its Crafting section shows, and how it shows what an item breaks
-- down into. TSM reads both live, so a change needs no reload (it keeps an item's finished lines a few seconds).
-- Who asks: RT Tooltip (its blocks take the place of TSM's, never both), which asks the player and backs up before a
-- write.

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

local CRAFTING = "Crafting" -- TSM's name for the module whose tooltip lines these are
local HIDDEN = "none" -- TSM's value for "don't show what it breaks down into"

-- What RT Tooltip writes: craftingCost and detailedMats = TSM's two Crafting lines, destroy = its "break down" format
TSM.OWN_BLOCKS_OFF = { craftingCost = false, detailedMats = false, destroy = HIDDEN }
-- (TSM's own defaults, for a player whose settings before weren't kept)
TSM.OWN_BLOCKS_ON = { craftingCost = true, detailedMats = false, destroy = "simple" }

-- TSM's settings for its two blocks: { craftingCost, detailedMats, destroy }. One TSM hasn't saved yet reads as TSM's
-- default for it.
---@return { craftingCost: boolean, detailedMats: boolean, destroy: string }
function TSM.OwnBlockSettings()
  local modules, destroy = TSM.Global("moduleTooltips"), TSM.Global("destroyTooltip")
  local crafting = type(modules) == "table" and modules[CRAFTING]
  if type(crafting) ~= "table" then crafting = {} end
  local default = TSM.OWN_BLOCKS_ON
  local function Shown(name)
    if type(crafting[name]) == "boolean" then return crafting[name] end
    return default[name]
  end
  return { craftingCost = Shown("craftingCost"), detailedMats = Shown("detailedMats"),
    destroy = type(destroy) == "string" and destroy or default.destroy }
end

-- Whether TSM adds anything to item tooltips at all (its own switch). One that waits for a key (Alt or Ctrl) counts as
-- on: its blocks are there the moment the key is down.
---@return boolean
function TSM.ShowsTooltips()
  return TSM.Global("tooltipsEnabled") ~= false
end

-- Whether each of TSM's two blocks is switched on
---@return { crafting: boolean, disenchant: boolean }
function TSM.OwnBlocks()
  local settings = TSM.OwnBlockSettings()
  return { crafting = settings.craftingCost or settings.detailedMats, disenchant = settings.destroy ~= HIDDEN }
end

-- Whether TSM keeps both settings where this version expects them, so a write would go in: true, or false + why
---@return boolean ok, string|nil why
function TSM.CanWriteOwnBlocks()
  if not TSM.DB() then return false, TSM.WHY_NO_TSM end
  if type(TSM.Global("moduleTooltips")) ~= "table" or type(TSM.Global("destroyTooltip")) ~= "string" then
    return false, ("TSM doesn't keep its tooltip settings where this version expects (built for TSM %s). "
      .. "Nothing was changed."):format(TSM.BUILT_FOR)
  end
  return true
end

-- Writes TSM's settings for its two blocks (TSM.OwnBlockSettings' shape). Every other line of TSM's Crafting section
-- stays as it is. true, or false + why
---@param settings { craftingCost: boolean, detailedMats: boolean, destroy: string }
---@return boolean ok, string|nil why
function TSM.WriteOwnBlocks(settings)
  local ok, why = TSM.CanWriteOwnBlocks()
  if not ok then return false, why end
  local saved = TSM.Global("moduleTooltips")[CRAFTING]
  local crafting = type(saved) == "table" and Core.Copy(saved) or {}
  -- (false is written, never nothing: TSM fills a missing one in with its default)
  crafting.craftingCost = settings.craftingCost and true or false
  crafting.detailedMats = settings.detailedMats and true or false
  ok, why = TSM.WriteSaved(TSM.GlobalKey(TSM.KEYS.moduleTooltips), { [CRAFTING] = crafting }, true)
  if not ok then return false, why end
  return TSM.WriteSaved(TSM.GlobalKey(TSM.KEYS.destroyTooltip), settings.destroy)
end
