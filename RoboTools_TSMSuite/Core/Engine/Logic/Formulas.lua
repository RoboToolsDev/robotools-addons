-- RoboToolsCore, back end: the default logic's formulas, the one home of the math behind the Suggest and TSM's post
-- prices. Each is a TSM custom string; a lever is named "rtvar<name>" (Core/Engine/Levers.lua) with its value from the
-- registry. The Suite works every formula out itself (Logic/Eval.lua) from TSM's own price sources; only the names
-- in SHORT_LIST are written into TSM, with every other formula and every lever typed into them
-- (Logic/Generate.lua). rtvendor and rtdisenchant stay here as the record of the rule: the Suggest works those two
-- out in Lua and TSM never gets them.
-- Pure data, no game calls.

local _, ns = ...
local Core = ns.Core
local Formulas = {}
Core.Logic.Formulas = Formulas

-- name -> TSM custom string
Formulas.SOURCES = {
  -- The nets: what an item brings in each way
  vendornet = "first(vendorsell,1c)",
  vendorfloor = "rtvarvendorbar%vendornet",
  -- (nothing for an item that stacks: gear never does, and TSM's destroy value also counts turning an essence into
  -- its lesser or greater one, which would shut TSM's post gate on it. While TSM doesn't know the stack size, the
  -- destroy value counts.)
  denet = "first(ifgt(maxstack,1,1c),destroy*0.95,1c)",
  ahprofit = "predictedsaleprice*0.95-depositloss",
  ahnet = "first(ifgte(predictedsaleprice,rtvarhighvalue,ifgte(saleratepct,rtvarhighsaleratemin,ahprofit)),"
    .. "ifgte(saleratepct,rtvarsaleratemin,ifgte(dbregionsoldperday,rtvardailysoldmin,ahprofit)),1c)",
  -- Demand and cost
  saleratepct = "first(dbregionsalerate,0)*100",
  depositloss = "max(vendornet*0.025*rtvarposthours*min(rtvarreposthours*(100/max(saleratepct,rtvardepositsalerate)-1)"
    .. "/rtvarposthours,rtvarmaxexpires),1c)",
  -- Trend
  rising = "ifgt(dbrecent,(100+rtvarmovepct)/100*dbmarket,1)",
  hardrising = "ifgt(dbrecent,(100+rtvarhardmovepct)/100*dbmarket,1)",
  crashing = "iflt(dbrecent,(100-rtvarmovepct)/100*dbmarket,1)",
  hardcrashing = "iflt(dbrecent,(100-rtvarhardmovepct)/100*dbmarket,1)",
  -- The price we expect to sell at
  mktavgprice = "first((rtvarrecentweight*dbrecent+dbmarket)/(rtvarrecentweight+1),dbrecent,dbmarket)",
  -- (the lowest buyout held between the floor and the cap of the average price, so a troll-low listing never sets the
  -- price; while crashing the floor is the crashfloor lever's share instead of buyoutfloor's. The average price is
  -- read three times; the floor is one read, its share picked first)
  minbuyoutcorrected = "first(check(dbminbuyout,max("
    .. "first(check(crashing,rtvarcrashfloor),rtvarbuyoutfloor)%mktavgprice,"
    .. "min(rtvarbuyoutcap%mktavgprice,dbminbuyout))),mktavgprice,dbregionmarketavg)",
  listweight = "first(check(hardcrashing,rtvarswingweight),check(hardrising,rtvarswingweight),rtvarlistweight)",
  predictedsaleprice = "first((listweight*minbuyoutcorrected+(100-listweight)*dbregionsaleavg)/100,"
    .. "minbuyoutcorrected,dbregionsaleavg)",
  -- Post prices (TSM's Auctioning reads these)
  minpostprice = "max(vendorfloor/0.95,first(check(hardrising,rtvarminposthardrising%predictedsaleprice),"
    .. "check(rising,rtvarminpostrising%predictedsaleprice),"
    .. "check(hardcrashing,rtvarminposthardcrashing%predictedsaleprice),"
    .. "check(crashing,rtvarminpostcrashing%predictedsaleprice),rtvarminpoststeady%predictedsaleprice))",
  normalpostprice = "rtvarnormalpost%minpostprice",
  maxpostprice = "rtvarmaxpost%minpostprice",
  -- The flags (rtauction is also TSM's post gate)
  rtauction = "ifgt(ahnet,1c,ifgte(ahnet,max(vendorfloor,denet),1))",
  rtdisenchant = "ifgt(denet,vendornet,ifgt(max(vendorfloor,denet),ahnet,1))",
  rtvendor = "ifgte(vendorsell,1c,ifgte(vendornet,denet,first(ifgt(vendorfloor,ahnet,1),iflte(ahnet,1c,1))))",
  -- What TSM's Crafting and Destroying settings read
  craftvalue = "ifgte(ahnet,max(vendorfloor,denet),ahnet,max(vendornet,denet))",
  -- (the cheapest way to get a material: AH, crafting or vendor. A crafting cost far under the AH price isn't a
  -- price you can buy at again, like a craft on a cooldown (Mooncloth: 2 Felcloth against its AH price), so crafting
  -- counts only from the craftfloor lever's share of the AH price up; under it the material costs its AH price. With
  -- no AH price, crafting counts as it is. TSM reads a source once per string, so naming crafting three times is one
  -- read.)
  matcostestimate = "min(minbuyoutcorrected,first(ifgte(crafting,rtvarcraftfloor%minbuyoutcorrected,crafting,"
    .. "minbuyoutcorrected),crafting),vendorbuy)",
  -- (TSM's Destroying window lists gear whose destroy value is at least this, and everything when it is missing. The
  -- net disenchanting has to beat, before the AH cut, plus 1c so a tie isn't listed, as the Disenchant flag has it.
  -- An operation price is missing when the item's group lists no such operation, as a Do Not Sell group does: that
  -- item, or one a net is missing for, gets a bar nothing reaches.)
  defloor = "first(ifgte(first(auctioningopmin,auctioningopnormal,auctioningopmax,shoppingopmax,sniperopmax),0,"
    .. "ifgte(ahnet,vendorfloor,ahnet,vendornet)/0.95+1c),9999999g)",
}

-- The ones written into TSM by name, in this order: the seven TSM's operations and settings read, then four
-- building blocks kept by name so no string runs long
Formulas.SHORT_LIST = {
  "rtauction",
  "minpostprice",
  "normalpostprice",
  "maxpostprice",
  "craftvalue",
  "defloor",
  "matcostestimate",
  "minbuyoutcorrected",
  "predictedsaleprice",
  "ahnet",
  "ahprofit",
}

-- How a value reads (the Flag Editor and the tooltip): "gold", "number" or "pct"
Formulas.FORMATS = {
  ahnet = "gold",
  ahprofit = "gold",
  craftvalue = "gold",
  crashing = "number",
  defloor = "gold",
  denet = "gold",
  depositloss = "gold",
  hardcrashing = "number",
  hardrising = "number",
  listweight = "number",
  matcostestimate = "gold",
  maxpostprice = "gold",
  minbuyoutcorrected = "gold",
  minpostprice = "gold",
  mktavgprice = "gold",
  normalpostprice = "gold",
  predictedsaleprice = "gold",
  rising = "number",
  rtauction = "number",
  rtdisenchant = "number",
  rtvendor = "number",
  saleratepct = "pct",
  vendorfloor = "gold",
  vendornet = "gold",
}

-- What a formula's value can be, for typing it into another one the way TSM reads a named source (rounded to
-- whole copper, 0 or below read as missing): "flag" = 1 or missing, typed in as it is; "whole" = always a whole
-- number of at least 1, as it is; "round" = only rounded, because it is never below 1, or because everywhere it is
-- read a 0 gives what missing gives; anything else is rounded and checked above 0. (listweight: its levers are
-- whole and at least 1; vendorfloor: at least 100% of a vendor net that is at least 1c; depositloss: never below its
-- 1c; saleratepct: read only against the sale-rate levers, at least 1, and by max(..., 5).)
Formulas.SHAPES = {
  rising = "flag",
  hardrising = "flag",
  crashing = "flag",
  hardcrashing = "flag",
  listweight = "whole",
  vendorfloor = "round",
  depositloss = "round",
  saleratepct = "round",
}
