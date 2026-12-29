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

--[[
  What the flags say, kept for the session because it's slow to work out: a tree of formulas over TSM's prices, per item
  cachedFlags[decider id][key] = { flagged, says }, before and after Blizzard's limits. The key: GetItemFlags
  answers[key] = the rows' answers put together: { flagged, says, first = the first row by priority that says yes }
]]
local cachedFlags, answers = {}, {}

--- Forget every kept answer, so prices, levers and TSM's operations are read again. Windows that are open aren't told
function Suggest.Clear()
  cachedFlags, answers = {}, {}
  Core.Prices.Clear()
  Core.FileSystem.ClearInferred()
end

-- Told after Suggest.Refresh
local refreshed = Core.Listeners.NewList(Suggest, "redrawing after the Suggest was read again from new prices")

--- Run callback() after new prices, to redraw
---@param callback fun()
function Suggest.OnRefreshed(callback)
  refreshed.Add(callback)
end

--- Read new prices and have every window with a Suggest ask again. One that redraws itself calls Suggest.Clear
function Suggest.Refresh()
  Suggest.Clear()
  refreshed.Tell()
end

-- A flag row was added, changed or removed
Core.Flags.OnChanged(function() Suggest.Refresh() end)

local NO_FLAGS = { flagged = {}, says = {} } -- for an item TSM has no item string for
local NO_FACTS = {} -- for an item with no copy to ask about

--- Get a decider's answer for an item, kept or worked out now
local function GetDeciderAnswer(id, key, ask)
  local deciderAnswers = cachedFlags[id]
  if not deciderAnswers then
    deciderAnswers = {}
    cachedFlags[id] = deciderAnswers
  end

  local answer = deciderAnswers[key]
  if not answer then
    if not ask.read then
      ask.read = Core.Prices.CreateReader(ask.itemString)
    end

    local flaggedKeys, says = Core.Flags.RunDecider(id, ask)
    answer = { flagged = flaggedKeys, says = says }
    deciderAnswers[key] = answer
  end

  return answer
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
  local flags = answers[key]
  if not flags then
    local ask = { itemString = itemString, item = itemID or itemString, isBound = isBound }
    flags = { flagged = {}, says = {} }
    for _, row in ipairs(Core.Flags.GetKeys()) do
      local id, answerKey = Core.Flags.GetDecider(row)
      local answer = GetDeciderAnswer(id, key, ask)
      flags.flagged[row] = answer.flagged[answerKey] and true or false
      flags.says[row] = answer.says[answerKey] and true or false
      if flags.says[row] and not flags.first then
        flags.first = row
      end
    end

    answers[key] = flags
  end

  return flags
end

-- A junk item's flags say only Vendor, so a Suggest > AH or Disenchant pick in RT Mail never takes a grey item
local JUNK_SAYS = { [Core.Flags.GetJunkKey()] = true }

--- Write a Suggest as the words after "Suggest: "
---@param answer table Suggest.GetItemSuggest's
---@return string
function Suggest.GetSuggestText(answer)
  if answer.isKept then
    return Core.Config.DNS_NAME
  end
  return Core.Flags.GetSuggestion(answer.kind) or Core.Config.NO_SUGGESTION
end

--[[
  Get the Suggest for an item. The tables in it are shared: read them, never change them
  facts: what the game says about this copy (Core.Item.GetSlotFacts). A bag copy's come from Core.Bags.GetFacts, so
    every window gives it the same answer. Left out = not bound, in no set, not worn, no quest item and no key
  kind: "keep", a flag row's key, or nil for no suggestion. why: one of Suggest.WHY_..., or the flag row's key
  isKept, isDNS = kept because it's Do Not Sell, isJunk
  sub: what a kept item is kept as, "equipment", "key" or "quest", nil for plain Do Not Sell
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
  -- The first reason counts. A key the game also marks as a quest item says Key
  local isDNS = Core.FileSystem.IsDNS(itemString, isBound) -- the game's own limit, or its group's
  local role = Core.DNSGroup.GetItemRole(itemString) -- it sits in the Equipment, Quest or Keys group
  local isEquipment = facts.inSet or facts.isWorn or Core.EquipmentList.Has(itemString) or role == "equipment"
  local isKey, isQuest = facts.isKey, facts.isQuest
  local keepReason = (isDNS and Suggest.WHY_DNS)
    or (isEquipment and Suggest.WHY_EQUIPMENT)
    or (isKey and Suggest.WHY_KEY)
    or (isQuest and Suggest.WHY_QUEST)
    or nil
  local isKept = keepReason ~= nil
  -- A grey item says Vendor without waiting on price data
  local isJunk = not isKept and Item.IsJunk(itemString, facts.quality)
  local says = isJunk and JUNK_SAYS or flags.says
  local kind, reason = nil, nil
  if isKept then
    kind, reason = Suggest.KEEP, keepReason
  elseif isJunk then
    kind, reason = Core.Flags.GetJunkKey(), Suggest.WHY_JUNK
  else
    kind, reason = flags.first, flags.first
  end

  -- A kept item says what it is, in this order. nil = plain Do Not Sell
  -- stylua: ignore
  local sub = isKept
      and ((isEquipment and "equipment") or (isKey and "key") or (isQuest and "quest")
        or (role == "key" and "key") or (role == "quest" and "quest"))
    or nil
  return {
    kind = kind,
    reason = reason,
    isKept = isKept,
    isDNS = isDNS,
    isJunk = isJunk,
    sub = sub,
    says = says,
    flagged = flags.flagged,
  }
end
