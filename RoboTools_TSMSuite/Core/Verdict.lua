-- RoboToolsCore, back end: the verdict. One answer to "what should happen to this item": keep it, vendor it,
-- disenchant it, or post it on the AH. Every part of the Suite that sorts or labels items by that asks here,
-- so they can't disagree.
-- Where the answer comes from today: the RoboTools flags (TSM custom sources, read through Core.TSM), the
-- core's rule for a Disenchant flag an item can't use (Core.Item.Suggestions), and what the player keeps
-- (held with RT Hold Item, a DNS or Equipment group, an equipment set). The math behind the flags still runs in
-- TSM; when it moves into the Suite, it moves in behind this file and nothing that asks has to change.

local _, ns = ...
local Core = ns.Core
local TSM, Item, Config = Core.TSM, Core.Item, Core.Config

local Verdict = {}
Core.Verdict = Verdict

-- The kinds of verdict. "keep" wins over every flag; among the flags Vendor beats Disenchant beats AH (the
-- order RT Bags and RT Mail have always used).
Verdict.KEEP = "keep"
Verdict.FLAG_ORDER = { "vendor", "de", "ah" }

-- The groups whose items the player keeps, at any level of an item's group path
local KEPT_GROUPS = { Config.DNS_GROUP, Config.EQUIPMENT_GROUP }

-- What the flags say for an item, kept for the session: "<item string>|<bound or not>|<can this character
-- disenchant>" -> { flagged = what TSM's flag sources say, says = that after the core's rule }. Asking TSM is
-- the slow part (three sources per item, each a tree of others); Verdict.Clear() empties it, so a source the
-- player retuned in TSM is read again.
local cache = {}

function Verdict.Clear()
  cache = {}
end

-- Whether a group path is one the player keeps: a DNS or Equipment group at any of its levels (any letter case)
---@param path string|nil
---@return boolean
function Verdict.IsKeptGroup(path)
  if not path then return false end
  for _, level in ipairs(TSM.GroupLevels(path)) do
    for _, keptName in ipairs(KEPT_GROUPS) do
      if level:lower() == keptName:lower() then return true end
    end
  end
  return false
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

-- The verdict for one item. item = { itemString, itemID (optional), isBound, inSet = true when it's part of an
-- equipment set, group = its TSM group path, or false for "in none" (left out: TSM is asked, a waiting Group
-- Picker move counted already), fresh = true to ask TSM now instead of using what's kept (one item being looked
-- at, where a just-retuned source should show) }.
-- Returns { kind = "keep" / "vendor" / "de" / "ah" / nil (nothing to suggest), isKept, isHeld (kept because
-- it's on the Hold list: the first reason), says = { ah, de, vendor } (what the flags say after the core's rule,
-- whether it's kept or not), flagged = what the flag sources themselves say }. The tables are shared: read
-- them, don't change them.
---@param item table
---@return { kind: string|nil, isKept: boolean, isHeld: boolean, says: table<string, boolean>, flagged: table }
function Verdict.For(item)
  local itemString, isBound = item.itemString, item.isBound and true or false
  local flags = FlagsFor(itemString, item.itemID, isBound, item.fresh)
  local group = item.group
  if group == nil and itemString then group = TSM.GroupPath(itemString) end
  -- Keep has reasons, applied before any flag: Hold (RT Hold Item, the first), an equipment set, a DNS or
  -- Equipment group. The flags never change.
  local isHeld = Core.Hold.IsHeld(itemString)
  local isKept = isHeld or (item.inSet and true or false) or Verdict.IsKeptGroup(group or nil)
  local kind = isKept and Verdict.KEEP or nil
  if not kind then
    for _, flagKey in ipairs(Verdict.FLAG_ORDER) do
      if flags.says[flagKey] then
        kind = flagKey
        break
      end
    end
  end
  return { kind = kind, isKept = isKept, isHeld = isHeld, says = flags.says, flagged = flags.flagged }
end
