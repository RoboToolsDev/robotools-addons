-- RoboToolsCore, back end: the Suggest. One answer to "what should happen to this item": keep it, vendor it,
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

local Suggest = {}
Core.Suggest = Suggest

-- The kinds of Suggest. "keep" wins over every flag; among the flags Vendor beats Disenchant beats AH (the
-- order RT Bags and RT Mail have always used; the default logic flags one action by its gold value, so this
-- only breaks a tie between custom formulas).
Suggest.KEEP = "keep"
-- Why an item is kept (Suggest.For's `why`): the DNS flag, equipment (a set or marked by hand), a quest item, a key
Suggest.WHY_DNS = "dns"
Suggest.WHY_EQUIPMENT = "equipment"
Suggest.WHY_QUEST = "quest"
Suggest.WHY_KEY = "key"
-- Why a junk item says Vendor (rtjunk, ADR 0005): a grey item, whatever the flags say
Suggest.WHY_JUNK = "junk"
Suggest.FLAG_ORDER = { "vendor", "de", "ah" }

-- The flags the game's own facts give (rules.md section 2, ADR 0005): never hand marked or edited, only turned on
-- or off (all on by default). Off = the Suggest ignores that flag. In the order the settings page lists them. Saved
-- under these plain keys (not the flags' rt names), so renaming a flag later needs no migration: junk = rtjunk,
-- questItem = rtquestitem, keys = rtkeys.
Suggest.INFERRED = { "junk", "questItem", "keys" }

local getStore -- fn() -> the saved switches { [flag name] = false when off }, or nil until the settings are ready
local listeners = {}

-- The Suite says where the switches are saved (called once, when it loads)
---@param get fun(): table|nil
function Suggest.UseStore(get)
  getStore = get
end

-- Whoever shows Suggests asks to hear when a switch changes (RT Bags redraws; the tooltip asks each time)
---@param fn fun()
function Suggest.OnChanged(fn)
  listeners[#listeners + 1] = fn
end

-- Whether an inferred flag is on (one of Suggest.INFERRED). Nothing saved = on.
---@param name string
---@return boolean
function Suggest.IsOn(name)
  local saved = getStore and getStore()
  return not (type(saved) == "table" and saved[name] == false)
end

-- Turn an inferred flag on or off (on = nothing saved), then tell whoever listens
---@param name string
---@param on boolean
function Suggest.SetOn(name, on)
  local saved = getStore and getStore()
  if type(saved) ~= "table" then return end
  if on then saved[name] = nil else saved[name] = false end
  for _, fn in ipairs(listeners) do Core.SafeCall(Suggest, "redrawing after a flag was turned on or off", fn) end
end

-- What the flags say for an item, kept for the session: "<item string>|<bound or not>|<can this character
-- disenchant>" -> { flagged = what TSM's flag sources say, says = that after the core's rule }. Asking TSM is
-- the slow part (three sources per item, each a tree of others); Suggest.Clear() empties it, so a source the
-- player retuned in TSM is read again.
local cache = {}

function Suggest.Clear()
  cache = {}
  Core.FileSystem.ClearInferred() -- (TSM's operations may have been changed too)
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

-- What a kept item's Suggest says after "Suggest: " (ADR 0016): DNS, then its subtype if it has one
---@param sub string|nil Suggest.For's `sub`
---@return string
function Suggest.KeptText(sub)
  local name = Core.Config.DNS_SUBTYPES[sub or ""]
  return Core.Config.DNS_NAME .. (name and (" > " .. name) or "")
end

-- The Suggest for one item. item = { itemString, itemID (optional), isBound, inSet = true when it's part of an
-- equipment set, isQuest, isKey (read from the game: Core.Item.IsQuestItem / IsKey), quality (optional: the bag
-- slot's, else the game's item info is asked), fresh = true to ask TSM now instead of using what's kept (one item
-- being looked at, where a just-retuned source should show) }.
-- Returns { kind = "keep" / "vendor" / "de" / "ah" / nil (nothing to suggest), why = the reason for the kind:
-- Suggest.WHY_DNS, WHY_EQUIPMENT, WHY_QUEST or WHY_KEY for a keep, WHY_JUNK for a grey item, else the flag's key
-- ("vendor" / "de" / "ah"), isKept, isDNS (kept because it's Do Not Sell, FileSystem.DNSFrom: the first reason),
-- isJunk, sub (a kept item's DNS subtype, ADR 0016: "equipment", else "key", else "quest", or nil for plain DNS;
-- nil when it isn't kept), says = { ah, de, vendor } (what the flags say after the core's rule, whether it's kept or
-- not; a junk item that isn't kept says Vendor only), flagged = what the flag sources say }.
-- The tables are shared: read them, don't change them.
---@param item table
---@return table the fields are listed above
function Suggest.For(item)
  local itemString, isBound = item.itemString, item.isBound and true or false
  local flags = FlagsFor(itemString, item.itemID, isBound, item.fresh)
  -- Keep has reasons, applied before any flag, in this order: the DNS flag, equipment (a set, or marked by hand),
  -- a key, a quest item (a key that the game also flags as a quest item says Key: UAT 1m, Gyromast's Key). The
  -- flags never change. A key or a quest item counts only while that flag is on.
  local isDNS = Core.FileSystem.IsDNS(itemString, isBound) -- (Blizzard's default, else its group's: ADR 0014)
  local role = Core.DNSGroup.ItemRole(itemString) -- (an item sitting in DNS > Equipment / Quest / Keys: ADR 0017)
  local isEquipment = item.inSet or Core.EquipmentList.Has(itemString) or role == "equipment"
  local isKey = item.isKey and Suggest.IsOn("keys")
  local isQuest = item.isQuest and Suggest.IsOn("questItem")
  local keepWhy = (isDNS and Suggest.WHY_DNS) or (isEquipment and Suggest.WHY_EQUIPMENT)
    or (isKey and Suggest.WHY_KEY) or (isQuest and Suggest.WHY_QUEST) or nil
  local isKept = keepWhy ~= nil
  -- Then junk (rtjunk, ADR 0005): a grey item says Vendor, as if rtvendor were 1, without waiting on price data
  local isJunk = not isKept and Suggest.IsOn("junk") and Item.IsJunk(itemString, item.quality) or false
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
  -- A kept item is DNS = 1 and names its subtype, in the order Equipment, Keys, Quest (ADR 0016); none = plain DNS
  local sub = isKept and ((isEquipment and "equipment") or (isKey and "key") or (isQuest and "quest")
    or (role == "key" and "key") or (role == "quest" and "quest")) or nil
  return { kind = kind, why = why, isKept = isKept, isDNS = isDNS, isJunk = isJunk, sub = sub, says = says,
    flagged = flags.flagged }
end
