-- RoboToolsCore, back end: the Suggest. One answer to "what should happen to this item": keep it, vendor it,
-- disenchant it, or post it on the AH. Every part of the Suite that sorts or labels items by that asks here,
-- so they can't disagree.
-- The answer, in order:
--   1. Keep. Do Not Sell first: an item the game leaves no way out, else one in a Do Not Sell group
--      (Core.FileSystem.IsDNS). Then equipment (a set, one you wear, the player's Equipment list or group), a key, a
--      quest item. No flag undoes a keep.
--   2. Junk: a grey item is vendored, without waiting on price data.
--   3. The flag rows (Core.Flags: Vendor, Disenchant, AH), walked by priority; the first that says yes is the
--      Suggest. RoboTools' three are answered by the default decider: the Suite's rule over the nets (the flags' own
--      formulas where a net has no value), then Blizzard's limits for a flag an item can't use.
-- A key, a quest item and junk are read from the game: nothing turns them off.
-- TSM only supplies its own prices: the nets are the default logic's formulas, worked out in Core.Prices, so the
-- Suggest needs none of RoboTools' custom sources in TSM.

local _, ns = ...
local Core = ns.Core
local Item = Core.Item

local Suggest = {}
Core.Suggest = Suggest

-- The kinds of Suggest. "keep" wins over every flag; among the flags the rows' priority decides (Core.Flags: Vendor
-- beats Disenchant beats AH, the order RT Bags and RT Mail have always used; the default logic flags one action by
-- its gold value, so this only breaks a tie between custom formulas).
Suggest.KEEP = "keep"
-- Why an item is kept (Suggest.For's `why`): Do Not Sell, equipment (a set or marked by hand), a quest item, a key
Suggest.WHY_DNS = "dns"
Suggest.WHY_EQUIPMENT = "equipment"
Suggest.WHY_QUEST = "quest"
Suggest.WHY_KEY = "key"
-- Why a junk item says Vendor: it's grey, whatever the flags say
Suggest.WHY_JUNK = "junk"

-- What the flags say for an item, kept for the session, per decider: decider id -> "<item string>|<item
-- ID>|<bound or not>|<can this character disenchant>" -> { flagged = what it says, says = that after Blizzard's
-- limits }; and the rows' answer put together from them, by the same key: { flagged, says, first = the first row by
-- priority that says yes }. Working them out is the slow part (TSM's prices for each item, then a tree of formulas);
-- Suggest.Clear() empties both, so new prices (and levers) are read again.
local cache, answers = {}, {}

function Suggest.Clear()
  cache, answers = {}, {}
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

-- (a flag row added, changed or removed: every window asks again, so it shows in the Suggest at once)
Core.Flags.OnChanged(function() Suggest.Refresh() end)

local NO_FLAGS = { flagged = {}, says = {} } -- (an item TSM has no item string for: nothing to price)
local NO_FACTS = {} -- (an item nobody holds a copy of: not bound, in no set, no slot to ask about)

-- One decider's answer for an item, from the cache or worked out now
local function DeciderAnswer(id, key, ask)
  local kept = cache[id]
  if not kept then
    kept = {}
    cache[id] = kept
  end
  local answer = kept[key]
  if not answer then
    if not ask.read then ask.read = Core.Prices.Reader(ask.itemString) end
    local flagged, says = Core.Flags.Decide(id, ask)
    answer = { flagged = flagged, says = says }
    kept[key] = answer
  end
  return answer
end

-- The flags for an item, from the cache or worked out now: every row by priority, each from its decider's answer.
-- Every caller gets the session's kept flags, so every window gives one answer: to see new prices, a caller clears
-- them first (Suggest.Refresh, Suggest.Clear).
local function FlagsFor(itemString, itemID, isBound)
  if not itemString then return NO_FLAGS end
  -- (the item ID is in the key: whether the item can be disenchanted is asked by it, and a caged pet's slot says Pet
  -- Cage where its item string names the species, so a copy asked by the item alone must not answer for the slot's)
  local key = itemString .. "|" .. tostring(itemID or Item.ItemID(itemString) or "")
    .. (isBound and "|bound" or "|free") .. (Item.CanDisenchant() and "|enchanter" or "|none")
  local flags = answers[key]
  if not flags then
    local ask = { itemString = itemString, item = itemID or itemString, isBound = isBound }
    flags = { flagged = {}, says = {} }
    for _, row in ipairs(Core.Flags.Keys()) do
      local id, answerKey = Core.Flags.AnsweredBy(row)
      local answer = DeciderAnswer(id, key, ask)
      flags.flagged[row] = answer.flagged[answerKey] and true or false
      flags.says[row] = answer.says[answerKey] and true or false
      if flags.says[row] and not flags.first then flags.first = row end
    end
    answers[key] = flags
  end
  return flags
end

-- What a junk item's flags say: the junk row (Vendor) and nothing else (so RT Mail never sends a grey item to an AH
-- or DE alt)
local JUNK_SAYS = { [Core.Flags.JunkKey()] = true }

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
  return Core.Flags.Suggestion(answer.kind) or Core.Config.NO_SUGGESTION
end

-- The Suggest for one item.
-- facts = what the game says about the copy being asked about (Core.Item.SlotFacts): { isBound, inSet, isWorn,
-- isQuest, isKey, itemID, quality }; a bag copy's come from Core.Bags.FactsOf, and its Suggest is asked through
-- Core.Bags.SuggestOf, so every window gives it one answer. Left out, the item counts as not bound, in no set, no
-- quest item and no key, and its quality is the game's item info. The flags are the ones kept this session.
-- Returns { kind = "keep" / a flag row's key (Core.Flags) / nil (nothing to suggest), why = the reason for the kind:
-- Suggest.WHY_DNS, WHY_EQUIPMENT, WHY_QUEST or WHY_KEY for a keep, WHY_JUNK for a grey item, else the flag row's key,
-- isKept, isDNS (kept because it's Do Not Sell, FileSystem.DNSFrom: the first reason), isJunk, sub (a kept item's DNS
-- subtype: "equipment", else "key", else "quest", or nil for plain DNS; nil when it isn't kept), says = { [row key]
-- = true / false } (what each flag row says after Blizzard's limits, whether it's kept or not; a junk item that isn't
-- kept says the junk row, Vendor, only), flagged = what the rows say before Blizzard's limits }.
-- The tables are shared: read them, don't change them.
---@param itemString string|nil nil for an item TSM has no item string for: no flag says anything
---@param facts table|nil
---@return table the fields are listed above
function Suggest.For(itemString, facts)
  facts = facts or NO_FACTS
  local isBound = facts.isBound and true or false
  local flags = FlagsFor(itemString, facts.itemID, isBound)
  -- Keep has reasons, applied before any flag, in this order: Do Not Sell, equipment (a set, worn, or marked by
  -- hand), a key, a quest item (a key that the game also flags as a quest item says Key). The flags never change.
  local isDNS = Core.FileSystem.IsDNS(itemString, isBound) -- (the game's own limit, else its group's)
  local role = Core.DNSGroup.ItemRole(itemString) -- (an item sitting in the Equipment, Quest or Keys group)
  local isEquipment = facts.inSet or facts.isWorn or Core.EquipmentList.Has(itemString) or role == "equipment"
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
    kind, why = Core.Flags.JunkKey(), Suggest.WHY_JUNK
  else
    kind, why = flags.first, flags.first -- (the first flag row by priority that says yes: the walk, FlagsFor)
  end
  -- A kept item names its subtype, in the order Equipment, Keys, Quest; none = plain DNS
  local sub = isKept and ((isEquipment and "equipment") or (isKey and "key") or (isQuest and "quest")
    or (role == "key" and "key") or (role == "quest" and "quest")) or nil
  return { kind = kind, why = why, isKept = isKept, isDNS = isDNS, isJunk = isJunk, sub = sub, says = says,
    flagged = flags.flagged }
end
