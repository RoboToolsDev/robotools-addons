-- RoboToolsCore, back end: the verdict. One answer to "what should happen to this item": keep it, vendor it,
-- disenchant it, or post it on the AH. Every part of the Suite that sorts or labels items by that asks here,
-- so they can't disagree.
-- Where the answer comes from today: the RoboTools flags (TSM custom sources, read through Core.TSM), the
-- core's rule for a Disenchant flag an item can't use (Core.Item.Suggestions), what the player keeps (the DNS
-- flag, an equipment set), and the flags the game's own facts give (a key, a quest item, junk: ADR 0005, each one
-- only turned on or off). It never reads a TSM group name: the TSM group DNS is only a mirror of the DNS flag.
-- The math behind the flags still runs in TSM; when it moves into the Suite, it moves in behind this file and
-- nothing that asks has to change.

local _, ns = ...
local Core = ns.Core
local TSM, Item = Core.TSM, Core.Item

local Verdict = {}
Core.Verdict = Verdict

-- The kinds of verdict. "keep" wins over every flag; among the flags Vendor beats Disenchant beats AH (the
-- order RT Bags and RT Mail have always used; the default logic flags one action by its gold value, so this
-- only breaks a tie between custom formulas).
Verdict.KEEP = "keep"
-- Why an item is kept (Verdict.For's `why`): the DNS flag, equipment (a set or marked by hand), a quest item, a key
Verdict.WHY_DNS = "dns"
Verdict.WHY_EQUIPMENT = "equipment"
Verdict.WHY_QUEST = "quest"
Verdict.WHY_KEY = "key"
-- Why a junk item says Vendor (rtjunk, ADR 0005): a grey item, whatever the flags say
Verdict.WHY_JUNK = "junk"
Verdict.FLAG_ORDER = { "vendor", "de", "ah" }

-- The flags the game's own facts give (rules.md section 2, ADR 0005): never hand marked or edited, only turned on
-- or off (all on by default). Off = the verdict ignores that flag. In the order the settings page lists them. Saved
-- under these plain keys (not the flags' rt names), so renaming a flag later needs no migration: junk = rtjunk,
-- questItem = rtquestitem, keys = rtkeys.
Verdict.INFERRED = { "junk", "questItem", "keys" }

local getStore -- fn() -> the saved switches { [flag name] = false when off }, or nil until the settings are ready
local listeners = {}

-- The Suite says where the switches are saved (called once, when it loads)
---@param get fun(): table|nil
function Verdict.UseStore(get)
  getStore = get
end

-- Whoever shows verdicts asks to hear when a switch changes (RT Bags redraws; the tooltip asks each time)
---@param fn fun()
function Verdict.OnChanged(fn)
  listeners[#listeners + 1] = fn
end

-- Whether an inferred flag is on (one of Verdict.INFERRED). Nothing saved = on.
---@param name string
---@return boolean
function Verdict.IsOn(name)
  local saved = getStore and getStore()
  return not (type(saved) == "table" and saved[name] == false)
end

-- Turn an inferred flag on or off (on = nothing saved), then tell whoever listens
---@param name string
---@param on boolean
function Verdict.SetOn(name, on)
  local saved = getStore and getStore()
  if type(saved) ~= "table" then return end
  if on then saved[name] = nil else saved[name] = false end
  for _, fn in ipairs(listeners) do Core.SafeCall(Verdict, "redrawing after a flag was turned on or off", fn) end
end

-- What the flags say for an item, kept for the session: "<item string>|<bound or not>|<can this character
-- disenchant>" -> { flagged = what TSM's flag sources say, says = that after the core's rule }. Asking TSM is
-- the slow part (three sources per item, each a tree of others); Verdict.Clear() empties it, so a source the
-- player retuned in TSM is read again.
local cache = {}

function Verdict.Clear()
  cache = {}
end

local NO_FLAGS = { flagged = {}, says = {} } -- (an item TSM has no item string for: nothing to price)

-- The flags for an item, from the cache or from TSM (fresh = from TSM now, whatever the cache holds)
local function FlagsFor(itemString, itemID, isBound, fresh)
  if not itemString then return NO_FLAGS end
  local key = itemString .. (isBound and "|bound" or "|free") .. (Item.CanDisenchant() and "|enchanter" or "|none")
  local flags = not fresh and cache[key] or nil
  if not flags then
    local flagged = TSM.Flags(itemString)
    flags = { flagged = flagged, says = Item.Suggestions(flagged, itemID or itemString, isBound) }
    cache[key] = flags
  end
  return flags
end

-- What a junk item's flags say: Vendor and nothing else (so RT Mail never sends a grey item to an AH or DE alt)
local JUNK_SAYS = { vendor = true }

-- The verdict for one item. item = { itemString, itemID (optional), isBound, inSet = true when it's part of an
-- equipment set, isQuest, isKey (read from the game: Core.Item.IsQuestItem / IsKey), quality (optional: the bag
-- slot's, else the game's item info is asked), fresh = true to ask TSM now instead of using what's kept (one item
-- being looked at, where a just-retuned source should show) }.
-- Returns { kind = "keep" / "vendor" / "de" / "ah" / nil (nothing to suggest), why = the reason for the kind:
-- Verdict.WHY_DNS, WHY_EQUIPMENT, WHY_QUEST or WHY_KEY for a keep, WHY_JUNK for a grey item, else the flag's key
-- ("vendor" / "de" / "ah"), isKept, isDNS (kept because it's Do Not Sell, FileSystem.DNSFrom: the first reason),
-- isJunk, says = { ah, de, vendor } (what the flags say after the core's rule, whether it's kept or not; a junk
-- item that isn't kept says Vendor only), flagged = what the flag sources say }.
-- The tables are shared: read them, don't change them.
---@param item table
---@return {kind: string?, why: string?, isKept: boolean, isDNS: boolean, isJunk: boolean, says: table, flagged: table}
function Verdict.For(item)
  local itemString, isBound = item.itemString, item.isBound and true or false
  local flags = FlagsFor(itemString, item.itemID, isBound, item.fresh)
  -- Keep has reasons, applied before any flag, in this order: the DNS flag, equipment (a set, or marked by hand),
  -- a key, a quest item (a key that the game also flags as a quest item says Key: UAT 1m, Gyromast's Key). The
  -- flags never change. A key or a quest item counts only while that flag is on.
  local isDNS = Core.FileSystem.IsDNS(itemString, isBound) -- (Blizzard's default, else its group's: ADR 0014)
  local isEquipment = item.inSet or Core.EquipmentList.Has(itemString)
  local isKey = item.isKey and Verdict.IsOn("keys")
  local isQuest = item.isQuest and Verdict.IsOn("questItem")
  local keepWhy = (isDNS and Verdict.WHY_DNS) or (isEquipment and Verdict.WHY_EQUIPMENT)
    or (isKey and Verdict.WHY_KEY) or (isQuest and Verdict.WHY_QUEST) or nil
  local isKept = keepWhy ~= nil
  -- Then junk (rtjunk, ADR 0005): a grey item says Vendor, as if rtvendor were 1, without waiting on price data
  local isJunk = not isKept and Verdict.IsOn("junk") and Item.IsJunk(itemString, item.quality) or false
  local says = isJunk and JUNK_SAYS or flags.says
  local kind, why = nil, nil
  if isKept then
    kind, why = Verdict.KEEP, keepWhy
  elseif isJunk then
    kind, why = "vendor", Verdict.WHY_JUNK
  else
    for _, flagKey in ipairs(Verdict.FLAG_ORDER) do
      if says[flagKey] then
        kind, why = flagKey, flagKey
        break
      end
    end
  end
  return { kind = kind, why = why, isKept = isKept, isDNS = isDNS, isJunk = isJunk, says = says,
    flagged = flags.flagged }
end
