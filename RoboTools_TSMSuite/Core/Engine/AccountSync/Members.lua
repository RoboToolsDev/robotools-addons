-- RoboToolsCore, back end: Account Sync's list of accounts (AccountSync.lua is the start of it, Link.lua sends the list
-- around). Every linked account keeps the whole list, and two lists that meet become one, the same one whichever
-- account does it and in whatever order they meet. This file is only that list: it sends nothing and saves nothing.
--
-- The list, inside the saved link (AccountSync.lua says where):
--   key = a secret all linked accounts know, keyAt = when it was made. A character nobody has seen yet proves with it
--     that it belongs to a linked account. Unlinking an account makes a new one, which that account never hears.
--   members[account's ID] = { characters = { names seen on it, oldest first }, others = { its characters by TSM's list
--     that weren't seen yet, nil: none }, at = when that account last changed this entry, joined = when it was linked,
--     host = the ID of the account that let it in (nil: the first one) }. The others only say whose a character is:
--     they never prove a message, end a link, or get a whisper.
--   removed[account's ID] = when it was unlinked. Never taken back and never forgotten: an account linked again gets
--     a new ID, so an old list that turns up late can't bring an unlinked one back.
-- Times are the server's.

local _, ns = ...
local Core = ns.Core
local DataText = Core.DataText
local Messages = Core.Messages

local Members = {}
Core.AccountSync.Members = Members

local ID_PATTERN = "^" .. ("%x"):rep(16) .. "$"
Members.MAX_AHEAD = 86400 -- (seconds) a time further ahead than this isn't one the server gave
local MAX_NAME = 100 -- characters in a name, realm included, well over the game's own limit
local MAX_OTHERS = 100 -- names in an account's others, well over the characters one account can have

-- ============================================================================
-- Making and checking one
-- ============================================================================

-- A new ID or key: 16 hex digits nobody made before. The random half alone could repeat (two games started together).
---@return string
function Members.NewID()
  local seed = ("%s %s %s"):format(Core.CharacterKey(), GetServerTime(), GetTime())
  return ("%s%04x%04x"):format(DataText.Checksum(seed), math.random(0, 0xffff), math.random(0, 0xffff))
end

---@param id any
---@return boolean
function Members.IsID(id)
  return type(id) == "string" and id:find(ID_PATTERN) ~= nil
end

-- Whether a value is a time, and (latest) none that is still to come: one far ahead would win over every real change
local function IsTime(value, latest)
  return type(value) == "number" and value >= 0 and value == math.floor(value) and (not latest or value <= latest)
end

local function IsName(name)
  return type(name) == "string" and name ~= "" and #name <= MAX_NAME and not name:find("[%c|]")
end

--- Copy a list of names, or nil when it's empty or one of them can't be a name
local function ReadNames(names)
  if type(names) ~= "table" then
    return nil
  end

  local copy = {}
  for index, name in ipairs(names) do
    if not IsName(name) then
      return nil
    end
    copy[index] = name
  end

  return #copy > 0 and copy or nil
end

-- A list from outside, or from the saved file: a clean copy with nothing in it but what is named at the top, or nil
-- when any of it isn't right. isSaved = from the saved file.
---@param data any
---@param isSaved boolean|nil
---@return table|nil list
function Members.Read(data, isSaved)
  local latest = not isSaved and GetServerTime() + Members.MAX_AHEAD or nil
  if type(data) ~= "table" or not Members.IsID(data.key) or not IsTime(data.keyAt, latest)
    or type(data.members) ~= "table" or type(data.removed) ~= "table" then
    return nil
  end
  local list = { key = data.key, keyAt = data.keyAt, members = {}, removed = {} }
  for id, record in pairs(data.members) do
    local characters = type(record) == "table" and ReadNames(record.characters)
    if not Members.IsID(id) or not characters or not IsTime(record.at, latest) or not IsTime(record.joined, latest)
      or (record.host ~= nil and not Members.IsID(record.host)) then
      return nil
    end

    local others = ReadNames(record.others)
    if record.others ~= nil and (not others or #others > MAX_OTHERS) then
      return nil
    end

    list.members[id] = { characters = characters, others = others, at = record.at, joined = record.joined,
      host = record.host }
  end
  for id, removedAt in pairs(data.removed) do
    if not Members.IsID(id) or not IsTime(removedAt, latest) then return nil end
    list.removed[id] = removedAt
  end
  return list
end

-- The list alone, as it is sent (the saved link holds more)
---@param link table
---@return table list
function Members.ListOf(link)
  return { key = link.key, keyAt = link.keyAt, members = link.members, removed = link.removed }
end

-- A short text that is the same on two accounts whose lists are
---@param link table
---@return string
function Members.Digest(link)
  return DataText.Checksum(DataText.Serialize(Members.ListOf(link)))
end

-- ============================================================================
-- Asking it
-- ============================================================================

local function HasName(names, character)
  local key = Messages.CharacterKey(character)
  for _, name in ipairs(names) do
    if Messages.CharacterKey(name) == key then
      return true
    end
  end

  return false
end

--- Say whether a character was seen on a member's account
---@param record table one of the members
---@param character string
---@return boolean
function Members.HasCharacter(record, character)
  return HasName(record.characters, character)
end

--- Say whether a character is on a member's account, seen or only in its TSM's list
---@param record table one of the members
---@param character string
---@return boolean
function Members.IsOn(record, character)
  return HasName(record.characters, character) or HasName(record.others or {}, character)
end

-- The ID of the linked account this character was seen on, or nil
---@param link table
---@param character string
---@return string|nil id
function Members.HolderOf(link, character)
  for id, record in pairs(link.members) do
    if Members.HasCharacter(record, character) then return id end
  end
end

-- ============================================================================
-- Changing it
-- ============================================================================

local function MarkRemoved(link, id, removedAt)
  link.members[id] = nil
  link.removed[id] = math.min(link.removed[id] or removedAt, removedAt)
end

-- Whether two members were seen with the same character
local function ShareCharacter(record, other)
  for _, name in ipairs(record.characters) do
    if Members.HasCharacter(other, name) then return true end
  end
  return false
end

-- When a member has to go, by the list itself, or nil. It was unlinked; or an account let it in after being unlinked
-- itself (it didn't know yet, or it is no longer the player's); or one of its characters was linked again
-- later: a character is on one account only, so the older entry is what is left of a link that is gone.
local function RemovedAt(link, id, record)
  local removedAt = link.removed[id]
  local hostRemovedAt = record.host and link.removed[record.host]
  if hostRemovedAt and record.joined > hostRemovedAt then
    removedAt = math.min(removedAt or record.joined, record.joined)
  end
  for otherID, other in pairs(link.members) do
    local isLater = other.joined > record.joined or (other.joined == record.joined and otherID > id)
    if otherID ~= id and isLater and ShareCharacter(record, other) then
      removedAt = math.min(removedAt or other.joined, other.joined)
    end
  end
  return removedAt
end

-- Takes out every member that has to go. Each one gone can make another go, so until nothing changes.
---@param link table
function Members.Settle(link)
  repeat
    local gone = {}
    for id, record in pairs(link.members) do gone[id] = RemovedAt(link, id, record) end
    for id, removedAt in pairs(gone) do MarkRemoved(link, id, removedAt) end
  until next(gone) == nil
end

local function CreateKey(link)
  link.key, link.keyAt = Members.NewID(), math.max(GetServerTime(), link.keyAt + 1)
end

-- Whether one list of unlinked accounts names one the other doesn't
local function KnowsMore(removed, other)
  for id in pairs(removed) do
    if other[id] == nil then return true end
  end
  return false
end

-- Brings another account's list (Members.Read) into this one. An account writes only its own entry, so the later one of
-- two is right; unlinked wins over linked. The later key wins too, unless who made it hadn't heard of every unlinked
-- account: it may have given it to one of them, so there is a new one.
---@param link table
---@param list table
function Members.Merge(link, list)
  if list.key ~= link.key then
    local isTheirs = list.keyAt > link.keyAt or (list.keyAt == link.keyAt and list.key > link.key)
    local winner, loser = link.removed, list.removed
    if isTheirs then winner, loser = loser, winner end
    local isLeaked = KnowsMore(loser, winner)
    if isTheirs then link.key, link.keyAt = list.key, list.keyAt end
    if isLeaked then CreateKey(link) end
  end
  for id, removedAt in pairs(list.removed) do MarkRemoved(link, id, removedAt) end
  for id, record in pairs(list.members) do
    local mine = link.members[id]
    -- (the same time and not the same entry = a copied saved file: any rule does, as long as every account has it)
    local isLater = not mine or record.at > mine.at
      or (record.at == mine.at and DataText.Serialize(record) > DataText.Serialize(mine))
    if isLater and not link.removed[id] then link.members[id] = Core.Copy(record) end
  end
  Members.Settle(link)
end

-- A new member's entry, with the one character it is linked from. Its time is later than every other member's, so an
-- old entry for the same character is the one that goes.
---@param link table
---@param id string
---@param character string
---@param host string|nil the ID of the account that let it in
function Members.Add(link, id, character, host)
  local joined = GetServerTime()
  for _, record in pairs(link.members) do joined = math.max(joined, record.joined + 1) end
  link.members[id] = { characters = { character }, at = joined, joined = joined, host = host }
end

-- Notes a character in this account's own entry. An older entry of this account that still has it (its link was lost,
-- in a crash say) goes.
---@param link table
---@param character string
function Members.AddCharacter(link, character)
  local record = link.members[link.id]
  record.characters[#record.characters + 1] = character
  record.at = math.max(GetServerTime(), record.at + 1)
  Members.Settle(link)
end

--- Note this account's characters by TSM's list in its own entry, the ones not seen yet
---@param link table
---@param names string[]
function Members.NoteOthers(link, names)
  local record, others = link.members[link.id], {}
  -- Settle takes our own entry out when the account that let us in is one we unlinked
  if not record then
    return
  end

  for _, name in ipairs(names) do
    -- The others take none of a list with a bad name in it, so one never goes in
    if IsName(name) and not Members.HasCharacter(record, name) and #others < MAX_OTHERS then
      others[#others + 1] = name
    end
  end

  if Core.Same(others, record.others or {}) then
    return
  end

  record.others = #others > 0 and others or nil
  record.at = math.max(GetServerTime(), record.at + 1)
end

-- Unlinks an account, and makes a new key: it knows the old one
---@param link table
---@param id string
function Members.Remove(link, id)
  MarkRemoved(link, id, GetServerTime())
  CreateKey(link)
  Members.Settle(link)
end
