--[[
  TSM's own Crafting and Disenchant blocks on item tooltips. They're two of its settings, and TSM reads both live (it
  keeps an item's finished lines for a few seconds). RT Tooltip shows its own block only while TSM's is off. RT Setup's
  "Keep my TSM groups" turns one off only where ours shows instead. Start fresh into a new profile and an imported setup
  don't check that.
]]

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

local CRAFTING = "Crafting" -- TSM's name for the module whose tooltip lines these are
local HIDDEN = "none" -- TSM's value for "don't show what it breaks down into"
local standIns -- what shows each of TSM's blocks instead, offered by RT Tooltip. With no offer, nothing does

-- TSM's own defaults: its two Crafting lines, and its "break down" format
local DEFAULTS = { craftingCost = true, detailedMats = false, destroy = "simple" }

--- Get TSM's settings for its two blocks. One it hasn't saved yet reads as its default
---@return { craftingCost: boolean, detailedMats: boolean, destroy: string }
local function GetTSMBlockSettings()
  local modules, destroy = TSM.GetGlobal("moduleTooltips"), TSM.GetGlobal("destroyTooltip")
  local crafting = type(modules) == "table" and modules[CRAFTING]
  if type(crafting) ~= "table" then
    crafting = {}
  end

  local function IsBlockShown(name)
    if type(crafting[name]) == "boolean" then
      return crafting[name]
    end
    return DEFAULTS[name]
  end

  return {
    craftingCost = IsBlockShown("craftingCost"),
    detailedMats = IsBlockShown("detailedMats"),
    destroy = type(destroy) == "string" and destroy or DEFAULTS.destroy,
  }
end

--- Check whether TSM adds to item tooltips at all. One that waits for Alt or Ctrl counts as on
---@return boolean
function TSM.DoesShowTooltips()
  return TSM.GetGlobal("tooltipsEnabled") ~= false
end

--- Check which of TSM's two blocks are on
---@return { crafting: boolean, disenchant: boolean }
function TSM.GetTSMBlocksShown()
  local settings = GetTSMBlockSettings()
  return { crafting = settings.craftingCost or settings.detailedMats, disenchant = settings.destroy ~= HIDDEN }
end

--- Take the offer of what shows each of TSM's blocks instead
---@param callback fun(): { crafting: boolean, disenchant: boolean }
function TSM.SetBlockStandIns(callback)
  standIns = callback
end

--- Get TSM's settings with its blocks off, only what would change and only where ours shows instead. Writes nothing
---@return table<string, any>
function TSM.GetSettingsWithBlocksOff()
  local settings = {}
  if not (standIns and TSM.DoesShowTooltips()) then
    return settings
  end

  local ourBlocks, shownBlocks = standIns(), TSM.GetTSMBlocksShown()
  local modules = TSM.GetGlobal("moduleTooltips")
  if ourBlocks.crafting and shownBlocks.crafting and type(modules) == "table" then
    -- The whole setting gets replaced, so the copy keeps the rest of TSM's lines
    modules = Core.Copy(modules)
    if type(modules[CRAFTING]) ~= "table" then
      modules[CRAFTING] = {}
    end

    -- Write false, never nothing: TSM fills a missing one in with its default
    modules[CRAFTING].craftingCost, modules[CRAFTING].detailedMats = false, false
    settings[TSM.KEYS.moduleTooltips] = modules
  end

  if ourBlocks.disenchant and shownBlocks.disenchant and type(TSM.GetGlobal("destroyTooltip")) == "string" then
    settings[TSM.KEYS.destroyTooltip] = HIDDEN
  end

  return settings
end

--- Tell which of TSM's blocks writing these settings turns off. isReplaced: ours shows in place of each
---@param changedSettings string[]
---@return { crafting: boolean, disenchant: boolean, isReplaced: boolean }
function TSM.GetBlocksTurnedOff(changedSettings)
  local isChanged, shownBlocks = {}, TSM.GetTSMBlocksShown()
  for _, setting in ipairs(changedSettings) do isChanged[setting] = true end

  local isShowing, ourBlocks = TSM.DoesShowTooltips(), standIns and standIns() or {}
  local crafting = isShowing and shownBlocks.crafting and isChanged[TSM.KEYS.moduleTooltips] or false
  local disenchant = isShowing and shownBlocks.disenchant and isChanged[TSM.KEYS.destroyTooltip] or false

  local isCraftingCovered = ourBlocks.crafting or not crafting
  local isDisenchantCovered = ourBlocks.disenchant or not disenchant
  return {
    crafting = crafting,
    disenchant = disenchant,
    isReplaced = isCraftingCovered and isDisenchantCovered and true or false,
  }
end
