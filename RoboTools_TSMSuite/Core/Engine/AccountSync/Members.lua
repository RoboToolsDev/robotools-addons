--[[
  Account Sync's list of accounts. Every linked account keeps the whole list, and two lists that meet become one, the
  same whichever account does it and in whatever order. This file sends nothing and saves nothing.

  The list, inside the saved link (AccountSync.lua). Times are the server's
  key: a secret all linked accounts know. A character nobody has seen proves with it that it belongs to one of them.
    Unlinking an account makes a new key, which that account never hears
  keyAt: when the key was made
  members: { [account's ID] = its entry }
    characters: the names seen on it, oldest first
    others: its characters on TSM's list that weren't seen yet, nil for none. They only say whose a character is: they
      never prove a message, end a link, or get a whisper
    at: when that account last changed this entry
    joined: when it was linked
    host: the ID of the account that let it in, nil for the first one
  removed: { [account's ID] = when it was unlinked }. Never forgotten, so an old list can't bring an unlinked account
    back. One that is linked again gets a new ID
]]

local _, ns = ...
local Core = ns.Core
local DataText = Core.DataText
local Messages = Core.Messages

local Members = {}
Core.AccountSync.Members = Members

local ID_PATTERN = "^" .. ("%x"):rep(16) .. "$"
Members.MAX_AHEAD = 86400 -- seconds. A time further ahead than this isn't one the server gave
local MAX_NAME = 100 -- bytes in a name, realm included, well over the game's own limit
local MAX_OTHERS = 100 -- names in an account's others, well over what one account can have

--- Making and checking one

--- Make a new ID or key: 16 hex digits nobody made before
---@return string
function Members.NewID()
  -- The random half alone could repeat, when two games start together
  local seed = ("%s %s %s"):format(Core.GetOwnCharacterName(), GetServerTime(), GetTime())
  return ("%s%04x%04x"):format(DataText.CalculateChecksum(seed), math.random(0, 0xffff), math.random(0, 0xffff))
end

---@param id any
---@return boolean
function Members.IsID(id)
  return type(id) == "string" and id:find(ID_PATTERN) ~= nil
end

--- Check whether a value is a time, and not after latestTime: one far ahead would win over every real change
local function IsTime(value, latestTime)
  return type(value) == "number"
    and value >= 0
    and value == math.floor(value)
    and (not latestTime or value <= latestTime)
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

--- Copy one account's entry from outside, or nil when any of it isn't right
local function ReadRecord(record, latestTime)
  local characters = type(record) == "table" and ReadNames(record.characters)
  if
    not characters
    or not IsTime(record.at, latestTime)
    or not IsTime(record.joined, latestTime)
    or (record.host ~= nil and not Members.IsID(record.host))
  then
    return nil
  end

  local otherNames = ReadNames(record.others)
  if record.others ~= nil and (not otherNames or #otherNames > MAX_OTHERS) then
    return nil
  end

  return { characters = characters, others = otherNames, at = record.at, joined = record.joined, host = record.host }
end

--- Copy a list from outside or from the saved file, with nothing else in it, or nil when any of it isn't right
---@param rawList any
---@param isSaved boolean|nil
---@return table|nil list
function Members.Read(rawList, isSaved)
  local latestTime = not isSaved and GetServerTime() + Members.MAX_AHEAD or nil
  if
    type(rawList) ~= "table"
    or not Members.IsID(rawList.key)
    or not IsTime(rawList.keyAt, latestTime)
    or type(rawList.members) ~= "table"
    or type(rawList.removed) ~= "table"
  then
    return nil
  end

  local list = { key = rawList.key, keyAt = rawList.keyAt, members = {}, removed = {} }
  for id, record in pairs(rawList.members) do
    local entry = Members.IsID(id) and ReadRecord(record, latestTime)
    if not entry then
      return nil
    end

    list.members[id] = entry
  end

  for id, removedAt in pairs(rawList.removed) do
    if not Members.IsID(id) or not IsTime(removedAt, latestTime) then
      return nil
    end

    list.removed[id] = removedAt
  end

  return list
end

--- Get the list alone, as it's sent. The saved link holds more, so never send that
---@param link table
---@return table list
function Members.GetList(link)
  return { key = link.key, keyAt = link.keyAt, members = link.members, removed = link.removed }
end

--- Get a short text that is the same on two accounts whose lists are
---@param link table
---@return string
function Members.GetDigest(link)
  return DataText.CalculateChecksum(DataText.Serialize(Members.GetList(link)))
end

--- Asking it

--- Check whether a list of names has this character, however it is written
local function HasName(names, character)
  local key = Messages.GetCharacterKey(character)
  for _, name in ipairs(names) do
    if Messages.GetCharacterKey(name) == key then
      return true
    end
  end

  return false
end

--- Check whether a character was seen on a member's account
---@param record table one of the members
---@param character string
---@return boolean
function Members.HasCharacter(record, character)
  return HasName(record.characters, character)
end

--- Check whether a character is on a member's account, seen or only on its TSM's list
---@param record table one of the members
---@param character string
---@return boolean
function Members.IsOn(record, character)
  return HasName(record.characters, character) or HasName(record.others or {}, character)
end

--- Find the linked account this character was seen on
---@param link table
---@param character string
---@return string|nil id
function Members.FindHolder(link, character)
  for id, record in pairs(link.members) do
    if Members.HasCharacter(record, character) then
      return id
    end
  end
end

--- Changing it

local function MarkRemoved(link, id, removedAt)
  link.members[id] = nil
  link.removed[id] = math.min(link.removed[id] or removedAt, removedAt)
end

--- Check whether two members were seen with the same character
local function HasSharedCharacter(record, otherRecord)
  for _, name in ipairs(record.characters) do
    if Members.HasCharacter(otherRecord, name) then
      return true
    end
  end

  return false
end

--- Get when a member has to go, by the list itself, or nil when it stays
local function GetRemovedAt(link, id, record)
  local removedAt = link.removed[id]
  -- Let in by an account that was already unlinked: that one didn't know yet, or it isn't the player's any more
  local hostRemovedAt = record.host and link.removed[record.host]
  if hostRemovedAt and record.joined > hostRemovedAt then
    removedAt = math.min(removedAt or record.joined, record.joined)
  end

  -- A character is on one account only, so the older entry with it is what is left of a link that is gone
  for otherID, otherRecord in pairs(link.members) do
    local isLater = otherRecord.joined > record.joined or (otherRecord.joined == record.joined and otherID > id)
    if otherID ~= id and isLater and HasSharedCharacter(record, otherRecord) then
      removedAt = math.min(removedAt or otherRecord.joined, otherRecord.joined)
    end
  end

  return removedAt
end

--- Take out every member that has to go. Each one gone can make another go, so until nothing changes
---@param link table
function Members.Settle(link)
  repeat
    local removals = {}
    for id, record in pairs(link.members) do
      removals[id] = GetRemovedAt(link, id, record)
    end

    for id, removedAt in pairs(removals) do MarkRemoved(link, id, removedAt) end
  until next(removals) == nil
end

local function CreateKey(link)
  link.key, link.keyAt = Members.NewID(), math.max(GetServerTime(), link.keyAt + 1)
end

--- Check whether one list of unlinked accounts names one the other doesn't
local function DoesKnowMore(unlinkedAccounts, otherUnlinked)
  for id in pairs(unlinkedAccounts) do
    if otherUnlinked[id] == nil then
      return true
    end
  end

  return false
end

--- Take the later of two lists' keys
local function MergeKeys(link, list)
  if list.key == link.key then
    return
  end

  -- The later key wins. Who made it may have given it to an account it didn't know was unlinked: then make a new one
  local isTheirs = list.keyAt > link.keyAt or (list.keyAt == link.keyAt and list.key > link.key)
  local winnerRemoved, loserRemoved = link.removed, list.removed
  if isTheirs then
    winnerRemoved, loserRemoved = loserRemoved, winnerRemoved
  end

  local isLeaked = DoesKnowMore(loserRemoved, winnerRemoved)
  if isTheirs then
    link.key, link.keyAt = list.key, list.keyAt
  end

  if isLeaked then
    CreateKey(link)
  end
end

--- Check whether their entry of an account replaces ours. An account writes only its own, so the later one is right
local function IsLaterRecord(record, ownRecord)
  if not ownRecord then
    return true
  end

  if record.at ~= ownRecord.at then
    return record.at > ownRecord.at
  end

  -- The same time but not the same entry is a copied saved file: any rule does, as long as every account has it
  return DataText.Serialize(record) > DataText.Serialize(ownRecord)
end

--- Bring another account's list into this one. It has to come from Members.Read
---@param link table
---@param list table
function Members.Merge(link, list)
  MergeKeys(link, list)

  -- Unlinked wins over linked
  for id, removedAt in pairs(list.removed) do
    MarkRemoved(link, id, removedAt)
  end

  for id, record in pairs(list.members) do
    if IsLaterRecord(record, link.members[id]) and not link.removed[id] then
      link.members[id] = Core.Copy(record)
    end
  end

  Members.Settle(link)
end

--- Add a new member with the one character it's linked from
---@param link table
---@param id string
---@param character string
---@param host string|nil the ID of the account that let it in
function Members.Add(link, id, character, host)
  -- Later than every other member's, so an old entry for the same character is the one that goes
  local joinedAt = GetServerTime()
  for _, record in pairs(link.members) do
    joinedAt = math.max(joinedAt, record.joined + 1)
  end

  link.members[id] = { characters = { character }, at = joinedAt, joined = joinedAt, host = host }
end

--- Note a character in this account's own entry
---@param link table
---@param character string
function Members.AddCharacter(link, character)
  local record = link.members[link.id]
  record.characters[#record.characters + 1] = character
  record.at = math.max(GetServerTime(), record.at + 1)
  -- An older entry of this account that still has it goes: its link was lost, in a crash say
  Members.Settle(link)
end

--- Note this account's characters on TSM's list in its own entry, the ones not seen yet
---@param link table
---@param names string[]
function Members.NoteOthers(link, names)
  local record, otherNames = link.members[link.id], {}
  -- Settle takes our own entry out when the account that let us in is one we unlinked
  if not record then
    return
  end

  for _, name in ipairs(names) do
    -- The other accounts refuse a whole list with a bad name in it, so one never goes in
    if IsName(name) and not Members.HasCharacter(record, name) and #otherNames < MAX_OTHERS then
      otherNames[#otherNames + 1] = name
    end
  end

  if Core.IsSame(otherNames, record.others or {}) then
    return
  end

  record.others = #otherNames > 0 and otherNames or nil
  record.at = math.max(GetServerTime(), record.at + 1)
end

--- Unlink an account, and make a new key: it knows the old one
---@param link table
---@param id string
function Members.Remove(link, id)
  MarkRemoved(link, id, GetServerTime())
  CreateKey(link)
  Members.Settle(link)
end
