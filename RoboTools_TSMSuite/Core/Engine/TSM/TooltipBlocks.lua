-- RoboToolsCore, back end: TSM's own Crafting and Disenchant blocks on item tooltips. Two of TSM's settings (the keys
-- are in TSM.KEYS): which lines its Crafting section shows, and how it shows what an item breaks down into.
-- TSM reads both live (it keeps an item's finished lines a few seconds). RT Tooltip has blocks of its own and shows
-- each only while TSM's is off; RT Setup's Keep my TSM groups turns TSM's off, each one only where something shows it
-- instead, so that choice never leaves a player with neither.

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

local CRAFTING = "Crafting" -- TSM's name for the module whose tooltip lines these are
local HIDDEN = "none" -- TSM's value for "don't show what it breaks down into"

-- TSM's own defaults: craftingCost and detailedMats = its two Crafting lines, destroy = its "break down" format
local DEFAULTS = { craftingCost = true, detailedMats = false, destroy = "simple" }

-- TSM's settings for its two blocks: { craftingCost, detailedMats, destroy }. One TSM hasn't saved yet reads as TSM's
-- default for it.
---@return { craftingCost: boolean, detailedMats: boolean, destroy: string }
local function OwnBlockSettings()
  local modules, destroy = TSM.Global("moduleTooltips"), TSM.Global("destroyTooltip")
  local crafting = type(modules) == "table" and modules[CRAFTING]
  if type(crafting) ~= "table" then
    crafting = {}
  end

  local function Shown(name)
    if type(crafting[name]) == "boolean" then
      return crafting[name]
    end
    return DEFAULTS[name]
  end

  return {
    craftingCost = Shown("craftingCost"),
    detailedMats = Shown("detailedMats"),
    destroy = type(destroy) == "string" and destroy or DEFAULTS.destroy,
  }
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
  local settings = OwnBlockSettings()
  return { crafting = settings.craftingCost or settings.detailedMats, disenchant = settings.destroy ~= HIDDEN }
end

-- What shows each of TSM's blocks instead: fn() -> { crafting = bool, disenchant = bool }, offered by RT Tooltip.
-- Nobody offered: nothing does.
local standIns
---@param fn fun(): { crafting: boolean, disenchant: boolean }
function TSM.SetBlockStandIns(fn)
  standIns = fn
end

-- TSM's settings with its own two blocks off, each only where ours shows instead: { [setting, as a setup keeps it] =
-- its whole new value }, only what would change. Every other line of TSM's Crafting section stays as it is. {} when
-- there is nothing to turn off, or TSM keeps them another way. Nothing is written here: RT Setup's plan does that.
---@return table<string, any>
function TSM.OwnBlocksOff()
  local settings = {}
  if not (standIns and TSM.ShowsTooltips()) then
    return settings
  end

  local ours, shown = standIns(), TSM.OwnBlocks()
  local modules = TSM.Global("moduleTooltips")
  if ours.crafting and shown.crafting and type(modules) == "table" then
    modules = Core.Copy(modules)
    if type(modules[CRAFTING]) ~= "table" then
      modules[CRAFTING] = {}
    end

    -- (false is written, never nothing: TSM fills a missing one in with its default)
    modules[CRAFTING].craftingCost, modules[CRAFTING].detailedMats = false, false
    settings[TSM.KEYS.moduleTooltips] = modules
  end

  if ours.disenchant and shown.disenchant and type(TSM.Global("destroyTooltip")) == "string" then
    settings[TSM.KEYS.destroyTooltip] = HIDDEN
  end

  return settings
end

-- Which of TSM's own blocks writing these settings turns off (`changed` = a list of setting names, as a setup keeps
-- them): one that shows now. isReplaced = something of ours shows in place of each one that goes.
---@param changed string[]
---@return { crafting: boolean, disenchant: boolean, isReplaced: boolean }
function TSM.BlocksTurnedOff(changed)
  local isChanged, shown = {}, TSM.OwnBlocks()
  for _, setting in ipairs(changed) do isChanged[setting] = true end
  local isShowing, ours = TSM.ShowsTooltips(), standIns and standIns() or {}
  local crafting = isShowing and shown.crafting and isChanged[TSM.KEYS.moduleTooltips] or false
  local disenchant = isShowing and shown.disenchant and isChanged[TSM.KEYS.destroyTooltip] or false
  return {
    crafting = crafting,
    disenchant = disenchant,
    isReplaced = (ours.crafting or not crafting) and (ours.disenchant or not disenchant) and true or false,
  }
end
