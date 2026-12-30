-- Signs TSM up as a price provider. Loads after Core/Engine/Sync.lua, which names it (Sync.TSM_SOURCE)

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

Core.Sources.AddProvider(Core.Sync.TSM_SOURCE, {
  label = "TradeSkillMaster",
  read = TSM.CreatePriceReader,
  --- Only asked once a second provider is on, to tell whose column a name is
  hasColumn = function(column)
    return TSM.IsPriceValid(column) and true or false
  end,
  calculateText = TSM.GetPriceValue,
  checkText = TSM.IsPriceValid,
  listColumns = TSM.GetPriceSources,
})
