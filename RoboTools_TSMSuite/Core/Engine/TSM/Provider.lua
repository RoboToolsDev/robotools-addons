-- RoboToolsCore, back end: TSM as a price provider. TSM signs up with Core.Sources under its Sync
-- entry: its columns are its own price sources (every name it knows: it works any string out), one item's row is
-- TSM.PriceInputs, a whole price string is TSM.PriceValue, its check is TSM.IsPriceValid and its list of sources to
-- pick from is TSM.PriceSources. Loads after Core/Engine/Sync.lua (its entry there is the "prices" authority).

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

Core.Sources.AddProvider(Core.Sync.TSM_SOURCE, {
  label = "TradeSkillMaster",
  read = TSM.PriceInputs,
  expression = TSM.PriceValue,
  valid = TSM.IsPriceValid,
  list = TSM.PriceSources,
})
