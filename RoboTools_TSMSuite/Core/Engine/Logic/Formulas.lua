--[[
  The default logic's formulas, the one home of the math behind the Suggest and TSM's post prices, as TSM custom
  strings. A lever is written "rtvar<name>" (Levers.lua). The Suite works them out itself. TSM gets only the names in
  SHORT_LIST, everything else typed into them (Generate.lua). rtvendor and rtdisenchant never go to TSM: the tooltip
  reads them from here. The Suggest has the rule of all three flags, rtauction too, in Lua as well (Flags.DecideByNets):
  change both together.
]]

local _, ns = ...
local Core = ns.Core
local Formulas = {}
Core.Logic.Formulas = Formulas

-- name -> TSM custom string
Formulas.SOURCES = {
  -- The nets: what an item brings in each way. 1c stands for nothing: it's no price, and no lever
  vendornet = "first(vendorsell,1c)",
  vendorfloor = "rtvarvendorbar%vendornet",
  --[[
    Nothing (1c) for an item that stacks, which gear you can disenchant never does: TSM's destroy value also counts
    turning an essence into its lesser or greater one, which would shut TSM's post gate on it. While TSM doesn't know
    the stack size, the destroy value counts
  ]]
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
  --[[
    The lowest buyout, held between a floor and a cap of the average price, so one troll listing never sets the price.
    While prices crash the floor is the crashfloor lever's. The floor's share is picked before the average price is
    read, so the floor names that long formula once and not twice: it's typed into TSM's string for each name
  ]]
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
  -- The flags. rtauction is also TSM's post gate
  rtauction = "ifgt(ahnet,1c,ifgte(ahnet,max(vendorfloor,denet),1))",
  rtdisenchant = "ifgt(denet,vendornet,ifgt(max(vendorfloor,denet),ahnet,1))",
  rtvendor = "ifgte(vendorsell,1c,ifgte(vendornet,denet,first(ifgt(vendorfloor,ahnet,1),iflte(ahnet,1c,1))))",
  -- What TSM's Crafting and Destroying settings read
  craftvalue = "ifgte(ahnet,max(vendorfloor,denet),ahnet,max(vendornet,denet))",
  --[[
    The cheapest way to get a material: AH, crafting or vendor. A crafting cost far under the AH price isn't one you can
    buy at again (Mooncloth, a craft on a cooldown), so it counts only from the craftfloor lever's share of the AH price
    up, or with no AH price. TSM reads a source once per string, so naming crafting three times is one read
  ]]
  matcostestimate = "min(minbuyoutcorrected,first(ifgte(crafting,rtvarcraftfloor%minbuyoutcorrected,crafting,"
    .. "minbuyoutcorrected),crafting),vendorbuy)",
  --[[
    TSM's Destroying window lists gear worth at least this to destroy, and everything when it's missing. It has to say
    the same as rtdisenchant: what disenchanting has to beat, before the AH cut, plus 1c so a tie isn't listed. An
    operation price is missing when the group lists no such operation (Do Not Sell): that item gets a bar nothing
    reaches
  ]]
  defloor = "first(ifgte(first(auctioningopmin,auctioningopnormal,auctioningopmax,shoppingopmax,sniperopmax),0,"
    .. "ifgte(ahnet,vendorfloor,ahnet,vendornet)/0.95+1c),9999999g)",
}

-- The ones written into TSM by name: the seven its operations and settings read, then four that keep the strings short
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

-- How a value reads in the Flag Editor and the tooltip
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

--[[
  How a formula may be typed into another one, where TSM reads a named source rounded to whole copper, 0 or below as
  missing. Left out = rounded and checked above 0, which is always right
  "flag": 1 or missing, typed in as it is
  "whole": always a whole number of at least 1, typed in as it is (listweight: so are its levers)
  "round": only rounded, because it's never below 1 (vendorfloor: at least 100% of at least 1c. depositloss: its 1c) or
    a 0 gives what missing gives wherever it's read (saleratepct: against levers of at least 1, or in a max with one)
]]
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
