--[[
  The Suggest: keep an item, vendor it, disenchant it or post it on the AH. Every window that sorts or labels items by
  that asks here, so they can't disagree. The first of these that fits is the answer:
  1. Keep: Do Not Sell, then equipment (a set, worn, or marked by hand), a key, a quest item
  2. Junk: a grey item is vendored, without waiting on price data
  3. The first flag by priority that says yes (Core.Flags)
  A key, a quest item and junk are read from the game, so no setting turns them off
]]

local _, ns = ...
local Core = ns.Core
local Item = Core.Item

local Suggest = {}
Core.Suggest = Suggest

-- The kind of a kept item. Any other kind is a flag row's key
Suggest.KEEP = "keep"
-- Why an item is kept
Suggest.WHY_DNS = "dns"
Suggest.WHY_EQUIPMENT = "equipment"
Suggest.WHY_QUEST = "quest"
Suggest.WHY_KEY = "key"
-- Why a junk item says Vendor
Suggest.WHY_JUNK = "junk"

local NO_FLAGS = { flagged = {}, says = {} } -- for an item TSM has no item string for
local NO_FACTS = {} -- for an item with no copy to ask about
-- A junk item's flags say only Vendor, so a Suggest > AH or Disenchant pick in RT Mail never takes a grey item
local JUNK_SAYS = { [Core.Flags.FindJunkKey()] = true }

--[[
  What the flags say, kept for the session because it's slow to work out: a tree of formulas over TSM's prices, per item
  cachedFlags[decider id][key] = { flagged, says }, before and after Blizzard's limits. The key: GetItemFlags
  cachedAnswers[key] = the rows' answers put together: { flagged, says, first = the first row by priority to say yes }
]]
local cachedFlags, cachedAnswers = {}, {}

--- Forget every kept answer, so prices, levers and TSM's operations are read again. Windows that are open aren't told
function Suggest.Clear()
  cachedFlags, cachedAnswers = {}, {}
  Core.Prices.Clear()
  Core.FileSystem.ClearInferred()
end

-- Told after Suggest.Refresh
local refreshedListeners = Core.Listeners.NewList(Suggest, "redrawing after the Suggest was read again from new prices")

--- Run callback() after new prices, to redraw
---@param callback fun()
function Suggest.OnRefreshed(callback)
  refreshedListeners.Add(callback)
end

--- Read new prices and have every window with a Suggest ask again. One that redraws itself calls Suggest.Clear
function Suggest.Refresh()
  Suggest.Clear()
  refreshedListeners.Tell()
end

-- A flag row was added, changed or removed
Core.Flags.OnChanged(function() Suggest.Refresh() end)

--- Get a decider's answer for an item, kept or worked out now. question.read is made for the first decider that runs
local function GetDeciderAnswer(id, key, question)
  local deciderAnswers = cachedFlags[id]
  if not deciderAnswers then
    deciderAnswers = {}
    cachedFlags[id] = deciderAnswers
  end

  local answer = deciderAnswers[key]
  if not answer then
    if not question.read then
      question.read = Core.Prices.CreateReader(question.itemString)
    end

    local flaggedKeys, says = Core.Flags.RunDecider(id, question)
    answer = { flagged = flaggedKeys, says = says }
    deciderAnswers[key] = answer
  end

  return answer
end

--- Put every flag row's answer for an item together
local function BuildFlags(key, question)
  local flags = { flagged = {}, says = {} }
  for _, rowKey in ipairs(Core.Flags.GetKeys()) do
    local id, answerKey = Core.Flags.GetDecider(rowKey)
    local answer = GetDeciderAnswer(id, key, question)
    flags.flagged[rowKey] = answer.flagged[answerKey] and true or false
    flags.says[rowKey] = answer.says[answerKey] and true or false
    if flags.says[rowKey] and not flags.first then
      flags.first = rowKey
    end
  end

  return flags
end

--- Get the flags for an item, kept or worked out now
local function GetItemFlags(itemString, itemID, isBound)
  if not itemString then
    return NO_FLAGS
  end

  -- With the item ID: a caged pet's slot says Pet Cage while its item string names the species, so the answers differ
  local key = itemString
    .. "|"
    .. tostring(itemID or Item.GetItemID(itemString) or "")
    .. (isBound and "|bound" or "|free")
    .. (Item.CanDisenchant() and "|enchanter" or "|none")
  local flags = cachedAnswers[key]
  if not flags then
    flags = BuildFlags(key, { itemString = itemString, item = itemID or itemString, isBound = isBound })
    cachedAnswers[key] = flags
  end

  return flags
end

--- Write a Suggest as the words after "Suggest: "
---@param suggest table Suggest.GetItemSuggest's
---@return string
function Suggest.GetSuggestText(suggest)
  if suggest.isKept then
    return Core.Config.DNS_NAME
  end
  return Core.Flags.GetSuggestion(suggest.kind) or Core.Config.NO_SUGGESTION
end

--- Find the first reason to keep an item. A key the game also marks as a quest item says Key
local function FindKeepReason(isDNS, isEquipment, isKey, isQuest)
  if isDNS then
    return Suggest.WHY_DNS
  elseif isEquipment then
    return Suggest.WHY_EQUIPMENT
  elseif isKey then
    return Suggest.WHY_KEY
  elseif isQuest then
    return Suggest.WHY_QUEST
  end
end

--- Find what a kept item is kept as, in this order. nil = plain Do Not Sell
local function FindKeptAs(facts, isEquipment, role)
  if isEquipment then
    return "equipment"
  elseif facts.isKey then
    return "key"
  elseif facts.isQuest then
    return "quest"
  elseif role == "key" or role == "quest" then
    return role
  end
end

--- Pick the kind of Suggest and why: kept first, then junk, then the first flag that says yes
local function PickKind(keepReason, isJunk, flags)
  if keepReason then
    return Suggest.KEEP, keepReason
  elseif isJunk then
    return Core.Flags.FindJunkKey(), Suggest.WHY_JUNK
  end

  return flags.first, flags.first
end

--[[
  Get the Suggest for an item. The tables in it are shared: read them, never change them
  facts: what the game says about this copy (Core.Item.GetSlotFacts). A bag copy's come from Core.Bags.GetFacts, so
    every window gives it the same answer. Left out = not bound, in no set, not worn, no quest item and no key
  kind: "keep", a flag row's key, or nil for no suggestion. reason: one of Suggest.WHY_..., or the flag row's key
  isKept, isDNS = kept because it's Do Not Sell, isJunk
  keptAs: what a kept item is kept as, "equipment", "key" or "quest", nil for plain Do Not Sell
  says: { [row key] = boolean }, each flag after Blizzard's limits, for a kept item too. Junk says only Vendor
  flagged: the same before the limits
]]
---@param itemString string|nil nil for an item TSM has no item string for: no flag says anything
---@param facts table|nil
---@return table the fields are listed above
function Suggest.GetItemSuggest(itemString, facts)
  facts = facts or NO_FACTS
  local isBound = facts.isBound and true or false
  local flags = GetItemFlags(itemString, facts.itemID, isBound)
  local isDNS = Core.FileSystem.IsDNS(itemString, isBound) -- the game's own limit, or its group's
  local role = Core.DNSGroup.GetItemRole(itemString) -- it sits in the Equipment, Quest or Keys group
  local isEquipment = facts.inSet or facts.isWorn or Core.EquipmentList.Has(itemString) or role == "equipment"
  local keepReason = FindKeepReason(isDNS, isEquipment, facts.isKey, facts.isQuest)
  local isKept = keepReason ~= nil

  -- A grey item says Vendor without waiting on price data
  local isJunk = not isKept and Item.IsJunk(itemString, facts.quality)
  local says = flags.says
  if isJunk then
    says = JUNK_SAYS
  end

  local kind, reason = PickKind(keepReason, isJunk, flags)
  local keptAs = nil
  if isKept then
    keptAs = FindKeptAs(facts, isEquipment, role)
  end

  return {
    kind = kind,
    reason = reason,
    isKept = isKept,
    isDNS = isDNS,
    isJunk = isJunk,
    keptAs = keptAs,
    says = says,
    flagged = flags.flagged,
  }
end
