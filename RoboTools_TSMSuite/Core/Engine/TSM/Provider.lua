-- Signs TSM up as a price provider. Loads after Core/Engine/Sync.lua, which has its name

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

Core.Sources.AddProvider(Core.Sync.TSM_SOURCE, {
  label = "TradeSkillMaster",
  read = TSM.CreatePriceReader,
  --- Only asked once a second provider is on, to tell whose column a name is
  has = function(column) return TSM.IsPriceValid(column) and true or false end,
  expression = TSM.GetPriceValue,
  valid = TSM.IsPriceValid,
  list = TSM.GetPriceSources,
})
