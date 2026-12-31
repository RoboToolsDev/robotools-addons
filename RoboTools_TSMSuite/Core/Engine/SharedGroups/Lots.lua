--[[
  A short text of the shared groups, to tell where two accounts' trees differ without sending them. Every group and item
  is in one lot by its key, the same lot on every account. A lot's sum is that of the hashes of what's in it, so one
  change costs one hash, whatever the lot holds.

  Only the tree that crosses is followed. Working it out the first time is spread over frames, since a heavy player has
  10,000 items. After that it keeps up with each change by itself
]]

local _, ns = ...
local Core = ns.Core
local DataText, SharedGroups = Core.DataText, Core.SharedGroups

local Lots = {}
SharedGroups.Lots = Lots

local LOT_COUNTS = { groups = 16, items = 128 } -- the same on every account, or no two of them ever agree
local NAME_FORMAT, NAME_PATTERN = "%s %d", "^(%l+) (%d+)$" -- kind, number
local SUM_MODULUS = 2 ^ 32
local NOTHING = 0 -- the sum of a lot with nothing in it, and the hash of what isn't in the tree
local FRAME_MS = 1 -- how long one frame's work may take
local FRAME_KEYS = 200 -- and how many keys it takes, on a client that can't tell the time
local OWNER = Core.Messages.OWNER -- what an error here is logged under

local Clock = debugprofilestop or function()
  return 0
end

local followedTree -- the tree the lots are of
local lots = {} -- [name] = { sum, hashes = { [key] = its hash } }
local waitingKeys, waitingGroupCount = {}, 0 -- what still has to go in: that many group IDs, then items
local waitingFrom = 1 -- the first of those that isn't in yet
local readyListeners -- told once all are in

--- Lots

--- Get the name of the lot a group or item is in
local function GetLotName(kind, key)
  local hash = tonumber(DataText.CalculateHash(key), 16)
  return NAME_FORMAT:format(kind, hash % LOT_COUNTS[kind])
end

--- Get a lot, made when it isn't there yet
local function EnsureLot(name)
  lots[name] = lots[name] or { sum = NOTHING, hashes = {} }
  return lots[name]
end

--- Calculate the hash of a group or item as it is in the tree now
local function CalculateEntryHash(kind, key)
  local entry = followedTree[kind][key]
  if not entry then
    return NOTHING
  end

  if kind == "items" then
    return tonumber(DataText.CalculateHash(key .. "=" .. entry), 16)
  end

  local pieces = { key }
  for _, field in ipairs(SharedGroups.FIELDS) do
    pieces[#pieces + 1] = tostring(entry.stamps[field])
    pieces[#pieces + 1] = tostring(entry[field])
  end

  return tonumber(DataText.CalculateHash(table.concat(pieces, "=")), 16)
end

--- Put a group or item in its lot as it is now, in place of how it was
local function NoteEntry(kind, key)
  local lot, hash = EnsureLot(GetLotName(kind, key)), CalculateEntryHash(kind, key)
  lot.sum = (lot.sum - (lot.hashes[key] or NOTHING) + hash) % SUM_MODULUS
  lot.hashes[key] = hash
end

--- Following a tree

--- Check whether the lots of a tree are worked out
---@param tree table
---@return boolean
function Lots.IsReady(tree)
  return tree == followedTree and waitingFrom > #waitingKeys
end

--- Put in what still waits, as much as a frame has time for, and go on in the next
local function WorkOn()
  local startedAt, workedTree, keyCount = Clock(), followedTree, 0
  while waitingFrom <= #waitingKeys and keyCount < FRAME_KEYS and Clock() - startedAt < FRAME_MS do
    NoteEntry(waitingFrom <= waitingGroupCount and "groups" or "items", waitingKeys[waitingFrom])
    waitingFrom, keyCount = waitingFrom + 1, keyCount + 1
  end

  if waitingFrom <= #waitingKeys then
    C_Timer.After(
      0,
      Core.Guard(OWNER, "getting the shared groups ready to compare", function()
        -- Else another tree is followed by now, with frames of its own
        if followedTree == workedTree then
          WorkOn()
        end
      end)
    )
    return
  end

  waitingKeys, waitingFrom = {}, 1
  readyListeners.Tell()
end

--- Follow a tree in place of the one before, and run onReady() once its lots are worked out: at once when they are
---@param tree table
---@param onReady fun()
function Lots.Follow(tree, onReady)
  if Lots.IsReady(tree) then
    return onReady()
  end

  if tree == followedTree then
    readyListeners.Add(onReady)
    return
  end

  followedTree, lots, waitingKeys, waitingFrom = tree, {}, {}, 1
  readyListeners = Core.Listeners.NewList(OWNER, "comparing the shared groups with another account's")
  readyListeners.Add(onReady)
  for groupID in pairs(tree.groups) do
    waitingKeys[#waitingKeys + 1] = groupID
  end
  waitingGroupCount = #waitingKeys
  for itemString in pairs(tree.items) do
    waitingKeys[#waitingKeys + 1] = itemString
  end
  WorkOn()
end

--- Follow none, once the shared groups are off
function Lots.Forget()
  followedTree, lots, waitingKeys, waitingFrom = nil, {}, {}, 1
end

--- Keep up with a change of a tree
---@param tree table
---@param kind string
---@param key string
function Lots.NoteChange(tree, kind, key)
  if tree == followedTree then
    NoteEntry(kind, key)
  end
end

--- Reading them. Only of a tree that is ready

--- Get the sum of every lot that has something in it
---@return table<string, number>
function Lots.GetSums()
  local sums = {}
  for name, lot in pairs(lots) do
    if lot.sum ~= NOTHING then
      sums[name] = lot.sum
    end
  end

  return sums
end

--- Get one short text, the same on two accounts whose trees are
---@return string
function Lots.GetState()
  return DataText.CalculateHash(DataText.Serialize(Lots.GetSums()))
end

--- List the lots whose sum isn't the same as another account's, items first: they are sent from the end
---@param theirSums table
---@return string[] names
function Lots.ListDiffering(theirSums)
  local ownSums, names = Lots.GetSums(), {}
  for kind, lotCount in pairs(LOT_COUNTS) do
    for number = 0, lotCount - 1 do
      local name = NAME_FORMAT:format(kind, number)
      if ownSums[name] ~= theirSums[name] then
        names[#names + 1] = name
      end
    end
  end

  table.sort(names, function(a, b) return a > b end)
  return names
end

--- Get what kind of thing a lot holds, "groups" or "items", or nil for a name no lot has
---@param name any
---@return string|nil kind
function Lots.GetKind(name)
  local kind, number = tostring(name):match(NAME_PATTERN)
  if LOT_COUNTS[kind] and tonumber(number) < LOT_COUNTS[kind] then
    return kind
  end
end

--- Get the hash of all that is in a lot, by group ID or item
---@param name string
---@return table<string, number>
function Lots.GetHashes(name)
  return Core.Copy(lots[name] and lots[name].hashes or {})
end
