-- RoboToolsCore, back end: TSM as a price provider. TSM signs up with Core.Sources under its Sync entry: its columns
-- are its own price sources and custom sources (the names its check takes: asked only once a second provider is on,
-- to tell whose column a name is), one item's row is TSM.PriceInputs, a whole price string is TSM.PriceValue, its
-- check is TSM.IsPriceValid and its list of sources to pick from is TSM.PriceSources. Loads after
-- Core/Engine/Sync.lua (its entry there is the "prices" authority).

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

Core.Sources.AddProvider(Core.Sync.TSM_SOURCE, {
  label = "TradeSkillMaster",
  read = TSM.PriceInputs,
  has = function(column) return TSM.IsPriceValid(column) and true or false end,
  expression = TSM.PriceValue,
  valid = TSM.IsPriceValid,
  list = TSM.PriceSources,
})
