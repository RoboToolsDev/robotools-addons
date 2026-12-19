-- RoboToolsCore, back end: the Suggest. One answer to "what should happen to this item": keep it, vendor it,
-- disenchant it, or post it on the AH. Every part of the Suite that sorts or labels items by that asks here,
-- so they can't disagree.
-- The answer, in order:
--   1. Keep. Do Not Sell first: an item the game leaves no way out, else one in a Do Not Sell group
--      (Core.FileSystem.IsDNS). Then equipment (an equipment set, the player's Equipment list or group), a key, a
--      quest item. No flag undoes a keep.
--   2. Junk: a grey item is vendored, without waiting on price data.
--   3. The RoboTools flags (vendor, disenchant, AH), worked out by the Suite from the nets (Suggest.FlagsFromInputs;
--      the flags' own formulas where a net has no value), then the core's rule for a flag an item can't use
--      (Core.Item.Suggestions).
-- A key, a quest item and junk are read from the game: nothing turns them off.
-- TSM only supplies its own prices: the nets are the default logic's formulas, worked out in Core.Prices, so the
-- Suggest needs none of RoboTools' custom sources in TSM.

local _, ns = ...
local Core = ns.Core
local Item = Core.Item

local Suggest = {}
Core.Suggest = Suggest

-- The kinds of Suggest. "keep" wins over every flag; among the flags Vendor beats Disenchant beats AH (the
-- order RT Bags and RT Mail have always used; the default logic flags one action by its gold value, so this
-- only breaks a tie between custom formulas).
Suggest.KEEP = "keep"
-- Why an item is kept (Suggest.For's `why`): Do Not Sell, equipment (a set or marked by hand), a quest item, a key
Suggest.WHY_DNS = "dns"
Suggest.WHY_EQUIPMENT = "equipment"
Suggest.WHY_QUEST = "quest"
Suggest.WHY_KEY = "key"
-- Why a junk item says Vendor: it's grey, whatever the flags say
Suggest.WHY_JUNK = "junk"
Suggest.FLAG_ORDER = { "vendor", "de", "ah" }

-- What the flags say for an item, kept for the session: "<item string>|<item ID>|<bound or not>|<can this character
-- disenchant>" -> { flagged = what the flags say, says = that after the core's rule }. Working them out is the slow
-- part (TSM's prices for each item, then a tree of formulas); Suggest.Clear() empties it, so new prices (and levers)
-- are read again.
local cache = {}

function Suggest.Clear()
  cache = {}
  Core.Prices.Clear() -- (and the moment-old price read: TSM's prices are asked again)
  Core.FileSystem.ClearInferred() -- (TSM's operations may have been changed too)
end

-- told after Suggest.Refresh: every window that shows a Suggest asks again
local refreshed = Core.Listeners.New(Suggest, "redrawing after the Suggest was read again from new prices")

-- fn() runs after Suggest.Refresh (RT Bags redraws, so an open window agrees with the mailbox's list)
---@param fn fun()
function Suggest.OnRefreshed(fn)
  refreshed.Add(fn)
end

-- New prices for every window: clears the kept flags (Suggest.Clear) and tells every window that shows a Suggest to
-- ask again. The mailbox opening and Send call it, so what RT Mail lists and mails comes from fresh prices, and the
-- bags agree with it. (A window clearing for itself, like RT Bags' sort, calls Clear: it redraws anyway.)
function Suggest.Refresh()
  Suggest.Clear()
  refreshed.Tell()
end

local NO_FLAGS = { flagged = {}, says = {} } -- (an item TSM has no item string for: nothing to price)
local NO_FACTS = {} -- (an item nobody holds a copy of: not bound, in no set, no slot to ask about)

-- The three flags worked out in Lua from the nets, the same way the rtauction, rtdisenchant and rtvendor formulas
-- do (Logic/Formulas.lua). The disenchant value only counts when the item can really be disenchanted:
-- TSM's destroy value also counts transforming, milling and prospecting, which would hand an essence, an herb or an
-- ore a disenchant flag it can't use. 1 = 1 copper.
---@param inputs { ahNet: number, deNet: number, vendorNet: number, vendorFloor: number, vendorSell: number }
---@param canBeDisenchanted boolean
---@param isBound boolean|nil
---@return { ah: boolean, de: boolean, vendor: boolean }
function Suggest.FlagsFromInputs(inputs, canBeDisenchanted, isBound)
  local deNet = canBeDisenchanted and inputs.deNet or 0
  local bar = math.max(inputs.vendorFloor, deNet) -- (what the AH has to beat: the vendor bar or the disenchant net)
  local postToAH = inputs.ahNet > 1 and inputs.ahNet >= bar
  local disenchant = deNet > inputs.vendorNet and bar > inputs.ahNet
  local sellToVendor = inputs.vendorSell >= 1 and inputs.vendorNet >= deNet
    and (inputs.vendorFloor > inputs.ahNet or inputs.ahNet <= 1)
  -- (a soulbound item that can't be disenchanted and would have gone to the AH can't be posted: it's vendored, if it
  -- has a vendor price)
  if isBound and not canBeDisenchanted and postToAH and inputs.vendorSell >= 1 then sellToVendor = true end
  return { ah = postToAH, de = disenchant, vendor = sellToVendor }
end

-- The numbers the three flags are worked out from, by the Suite (Core.Prices: the default logic's formulas over
-- TSM's own prices), or nil when one of the nets has no value (an item with no price data at all)
local function Inputs(read)
  local nets = Core.Config.NET_SOURCES
  local ahNet, deNet = read(nets.ahNet), read(nets.deNet)
  local vendorNet, vendorFloor = read(nets.vendorNet), read(nets.vendorFloor)
  if not (ahNet and deNet and vendorNet and vendorFloor) then return nil end
  return { ahNet = ahNet, deNet = deNet, vendorNet = vendorNet, vendorFloor = vendorFloor,
    vendorSell = read(nets.vendorSell) or 0 }
end

-- What the three flags' own formulas say (each 1 or nothing): the answer for an item a net has no value for, as
-- the flag sources in TSM gave it before the Suite worked the flags out
local function FlagFormulas(read)
  local flagged = {}
  for key, name in pairs(Core.Config.SOURCES) do flagged[key] = read(name) ~= nil end
  return flagged
end

-- The flags for an item, from the cache or worked out now. Every caller gets the session's kept flags, so every
-- window gives one answer: to see new prices, a caller clears them first (Suggest.Refresh, Suggest.Clear).
local function FlagsFor(itemString, itemID, isBound)
  if not itemString then return NO_FLAGS end
  -- (the item ID is in the key: whether the item can be disenchanted is asked by it, and a caged pet's slot says Pet
  -- Cage where its item string names the species, so a copy asked by the item alone must not answer for the slot's)
  local key = itemString .. "|" .. tostring(itemID or Item.ItemID(itemString) or "")
    .. (isBound and "|bound" or "|free") .. (Item.CanDisenchant() and "|enchanter" or "|none")
  local flags = cache[key]
  if not flags then
    local read = Core.Prices.Reader(itemString)
    local inputs = Inputs(read)
    local flagged = inputs and Suggest.FlagsFromInputs(inputs, Item.CanBeDisenchanted(itemID or itemString), isBound)
      or FlagFormulas(read)
    flags = { flagged = flagged, says = Item.Suggestions(flagged, itemID or itemString, isBound) }
    cache[key] = flags
  end
  return flags
end

-- What a junk item's flags say: Vendor and nothing else (so RT Mail never sends a grey item to an AH or DE alt)
local JUNK_SAYS = { vendor = true }

-- What a kept item's Suggest says after "Suggest: ": DNS, then its subtype if it has one
---@param sub string|nil Suggest.For's `sub`
---@return string
function Suggest.KeptText(sub)
  local name = Core.Config.DNS_SUBTYPES[sub or ""]
  return Core.Config.DNS_NAME .. (name and (" > " .. name) or "")
end

-- A Suggest as the words after "Suggest: ": what a kept item is kept as, else the one thing to do with it, else
-- "No Suggestion". For a caller that shows one line (RT Tooltip lists every flag on a line of its own).
---@param answer table Suggest.For's
---@return string
function Suggest.Text(answer)
  if answer.isKept then return Suggest.KeptText(answer.sub) end
  return Core.Config.SUGGESTIONS[answer.kind or ""] or Core.Config.NO_SUGGESTION
end

-- The Suggest for one item.
-- facts = what the game says about the copy being asked about (Core.Item.SlotFacts): { isBound, inSet, isQuest,
-- isKey, itemID, quality }; a bag copy's come from Core.Bags.FactsOf, and its Suggest is asked through
-- Core.Bags.SuggestOf, so every window gives it one answer. Left out, the item counts as not bound, in no set, no
-- quest item and no key, and its quality is the game's item info. The flags are the ones kept this session.
-- Returns { kind = "keep" / "vendor" / "de" / "ah" / nil (nothing to suggest), why = the reason for the kind:
-- Suggest.WHY_DNS, WHY_EQUIPMENT, WHY_QUEST or WHY_KEY for a keep, WHY_JUNK for a grey item, else the flag's key
-- ("vendor" / "de" / "ah"), isKept, isDNS (kept because it's Do Not Sell, FileSystem.DNSFrom: the first reason),
-- isJunk, sub (a kept item's DNS subtype: "equipment", else "key", else "quest", or nil for plain DNS; nil when it
-- isn't kept), says = { ah, de, vendor } (what the flags say after the core's rule, whether it's kept or not; a junk
-- item that isn't kept says Vendor only), flagged = what the flags say before the core's rule }.
-- The tables are shared: read them, don't change them.
---@param itemString string|nil nil for an item TSM has no item string for: no flag says anything
---@param facts table|nil
---@return table the fields are listed above
function Suggest.For(itemString, facts)
  facts = facts or NO_FACTS
  local isBound = facts.isBound and true or false
  local flags = FlagsFor(itemString, facts.itemID, isBound)
  -- Keep has reasons, applied before any flag, in this order: Do Not Sell, equipment (a set, or marked by hand), a
  -- key, a quest item (a key that the game also flags as a quest item says Key). The flags never change.
  local isDNS = Core.FileSystem.IsDNS(itemString, isBound) -- (the game's own limit, else its group's)
  local role = Core.DNSGroup.ItemRole(itemString) -- (an item sitting in the Equipment, Quest or Keys group)
  local isEquipment = facts.inSet or Core.EquipmentList.Has(itemString) or role == "equipment"
  local isKey, isQuest = facts.isKey, facts.isQuest
  local keepWhy = (isDNS and Suggest.WHY_DNS) or (isEquipment and Suggest.WHY_EQUIPMENT)
    or (isKey and Suggest.WHY_KEY) or (isQuest and Suggest.WHY_QUEST) or nil
  local isKept = keepWhy ~= nil
  -- Then junk: a grey item says Vendor, as if its vendor flag were on, without waiting on price data
  local isJunk = not isKept and Item.IsJunk(itemString, facts.quality)
  local says = isJunk and JUNK_SAYS or flags.says
  local kind, why = nil, nil
  if isKept then
    kind, why = Suggest.KEEP, keepWhy
  elseif isJunk then
    kind, why = "vendor", Suggest.WHY_JUNK
  else
    for _, flagKey in ipairs(Suggest.FLAG_ORDER) do
      if says[flagKey] then
        kind, why = flagKey, flagKey
        break
      end
    end
  end
  -- A kept item names its subtype, in the order Equipment, Keys, Quest; none = plain DNS
  local sub = isKept and ((isEquipment and "equipment") or (isKey and "key") or (isQuest and "quest")
    or (role == "key" and "key") or (role == "quest" and "quest")) or nil
  return { kind = kind, why = why, isKept = isKept, isDNS = isDNS, isJunk = isJunk, sub = sub, says = says,
    flagged = flags.flagged }
end
