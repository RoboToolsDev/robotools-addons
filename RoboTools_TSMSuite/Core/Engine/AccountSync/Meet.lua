--[[
  Linked WoW accounts finding each other at each login, telling each other what they know of the list of accounts
  (Members.lua), and unlinking. Linking them in the first place is Link.lua's.
]]
--
--[[
  hello: at login an account greets each of the others, trying the characters it knows of until one is there. One that
    isn't in the game is looked for again every few minutes. A new character of a linked account is a stranger to the
    others: its hello counts when it has the link's key
  list: two lists that differ are exchanged and merged, and whoever learned something passes it on to everyone it met
  out: unlinking takes an account out for good, and it's told as soon as one that knows meets it
  A copied saved file makes two accounts with one ID. It shows when this character belongs to an account that was linked
  later than the file's, or when two characters of one account are in the game at once. The copy's link ends, or both
  links when it can't be told which is the copy
]]

local _, ns = ...
local Core = ns.Core
local AccountSync = Core.AccountSync
local Members = AccountSync.Members
local Messages = Core.Messages

-- Why a link ended by itself
AccountSync.ENDED = { COPIED = "copied", UNLINKED = "unlinked", DAMAGED = "damaged" }
local ENDED = AccountSync.ENDED

-- What Link.lua and Sharing.lua use of this file
local Meeting = {}
AccountSync.Meeting = Meeting

local OWNER = "Linked Accounts" -- what an error here is logged under
local RETRY_SECONDS = 60 -- until we greet one again that is there but didn't answer, doubled up to LOOK_SECONDS
-- Also how often we look for one that wasn't in the game: it may have come in, and not know the character we are on
local LOOK_SECONDS = 300
local BOTH_SECONDS = 10 -- two characters that answer this soon after each other: nobody changed characters in between

-- The kinds of message
local HELLO, LIST, OUT = "hello", "list", "out"

-- This session's, by account ID
local metCharacters = {} -- the character we know that account to be on
local greeted = {} -- its entry's time (record.at) when we last looked for it: a later one can name a new character
local greeting = {} -- the search under way
local tries = {} -- how often we looked for it in vain
local barred = {} -- true: it doesn't take this character for ours (NEW_KEY)
local looking = {} -- true: asked whether it's still there (LookNow), and no answer yet
local guests = {} -- character key -> the account's ID it proved, while its name isn't in the list yet

local isNewCharacter = false -- this account's entry didn't have the character we are on before this login
--[[
  Why, in an "out" that ends nothing: the link's key changed while this account was away, and it's on a character nobody
  there has seen. Logging in on one they know gets it the new key, and so does linking the two again
]]
local NEW_KEY = "new key"

local endedListeners = Core.Listeners.NewList(OWNER, "saying that a link ended")

--- Run callback(reason) when the link ends by itself. reason is one of AccountSync.ENDED
---@param callback fun(reason: string)
function AccountSync.OnEnded(callback)
  endedListeners.Add(callback)
end

---@param character string
---@param otherCharacter string
---@return boolean
function Meeting.IsSame(character, otherCharacter)
  return Messages.GetCharacterKey(character) == Messages.GetCharacterKey(otherCharacter)
end

--- Forget everything about who is in the game
function Meeting.Forget()
  metCharacters, greeted, greeting, tries, guests, barred, looking = {}, {}, {}, {}, {}, {}, {}
  AccountSync.Sharing.Forget()
end

--- Get the character each account we met is on, by its ID, as a copy
---@return table<string, string>
function Meeting.GetMet()
  return Core.Copy(metCharacters)
end

---@param id string
---@return string|nil character the one we met it on, nil when we haven't
function Meeting.GetMetCharacter(id)
  return metCharacters[id]
end

--- End the link. With a why it ended by itself and the player hears so, without one it's their own doing
---@param reason string|nil
function Meeting.End(reason)
  AccountSync.StopWatching()
  Meeting.Forget()
  AccountSync.Save(reason and { ended = reason } or nil)
  if reason then
    endedListeners.Tell(reason)
  end
end

--- Whose messages count

--- Find the other linked account this character is on
---@param link table
---@param character string
---@return string|nil id
function Meeting.FindAccount(link, character)
  local id = guests[Messages.GetCharacterKey(character)]
  if not id or link.removed[id] then
    id = Members.FindHolder(link, character)
  end

  if id ~= link.id then
    return id
  end
end

--- Check whether a character's messages count: one the player typed, or one of an account in the link
local function CanRead(character)
  if AccountSync.IsTyped(character) then
    return true
  end

  local link = AccountSync.GetSavedLink()
  -- Also one of this account's own characters: it's in the game while we are, so one of us has a copied file
  return link ~= nil and (Meeting.FindAccount(link, character) ~= nil or Members.FindHolder(link, character) == link.id)
end

--- Meeting the others

local GreetAccount

--- Greet an account again later, if it still hasn't been met by then. isSilent = it's there, but didn't answer
local function GreetLater(link, id, isSilent)
  tries[id] = (tries[id] or 0) + 1
  local try = tries[id]
  local wait = isSilent and math.min(RETRY_SECONDS * 2 ^ (try - 1), LOOK_SECONDS) or LOOK_SECONDS
  C_Timer.After(
    wait,
    Core.Guard(OWNER, "looking for your other account", function()
      if AccountSync.GetSavedLink() == link and link.members[id] and tries[id] == try then
        GreetAccount(link, id)
      end
    end)
  )
end

--- Make a hello. isLeaving = this is the goodbye
local function BuildHello(link, isLeaving)
  local ownRecord = link.members[link.id]
  return {
    id = link.id,
    key = link.key,
    list = Members.GetDigest(link),
    leaving = isLeaving,
    isNew = isNewCharacter or nil,
    host = ownRecord and ownRecord.host,
  }
end

--- Forget that we met an account on this character when it didn't take a message, and look for it again
---@param link table
---@param id string
---@param character string
---@param reason string|nil Messages' reason
function Meeting.LoseAccount(link, id, character, reason)
  if not metCharacters[id] or not Meeting.IsSame(metCharacters[id], character) then
    return
  end

  metCharacters[id] = nil
  if link.members[id] then
    GreetLater(link, id, reason ~= Messages.OFFLINE)
  end
end

--- Send something to an account we met
local function SendTo(link, id, character, kind, data)
  Messages.Send(character, kind, data, function(ok, reason)
    if not ok and AccountSync.GetSavedLink() == link then
      Meeting.LoseAccount(link, id, character, reason)
    end
  end)
end

---@param link table
---@param id string
---@param character string
function Meeting.SendList(link, id, character)
  SendTo(link, id, character, LIST, Members.GetList(link))
end

local function SendOut(character, id, reason)
  Messages.Send(character, OUT, { id = id, why = reason })
end

--- Note that an account is in the game, on this character
---@param link table
---@param id string
---@param character string
function Meeting.MeetAccount(link, id, character)
  local isNew = not metCharacters[id] or not Meeting.IsSame(metCharacters[id], character)
  metCharacters[id], tries[id], barred[id] = character, nil, nil
  guests[Messages.GetCharacterKey(character)] = Members.FindHolder(link, character) ~= id and id or nil
  if link.members[id] then
    link.lastCharacter = link.lastCharacter or {}
    link.lastCharacter[id] = character
  end

  if isNew then
    AccountSync.Sharing.OnMet(id)
  end

  AccountSync.NoteMet(character)
end

--- Tell the account on this character that we leave. One that heard it is enough: it tells the others
local function SayGoodbye(link, character, onFailed)
  -- Our list goes first: we may have unlinked another one just before
  Messages.Send(character, LIST, Members.GetList(link), function(isRead)
    if AccountSync.GetSavedLink() ~= link then
      return
    end

    if not isRead then
      return onFailed()
    end

    Messages.Send(character, HELLO, BuildHello(link, true), function(isTaken)
      if AccountSync.GetSavedLink() ~= link then
        return
      end

      if isTaken then
        Meeting.End()
      else
        onFailed()
      end
    end)
  end)
end

--- Look for an account in the game: the character we last met it on first, then the newest
---@param link table
---@param id string
function GreetAccount(link, id)
  if greeting[id] or metCharacters[id] then
    return
  end

  local names, last = {}, link.lastCharacter and link.lastCharacter[id]
  for _, name in ipairs(link.members[id].characters) do
    if name ~= last and not Meeting.IsSame(name, Core.GetCharacterKey()) then
      table.insert(names, 1, name)
    end
  end

  if type(last) == "string" then
    table.insert(names, 1, last)
  end

  local search, isSilent = {}, false
  greeted[id], greeting[id] = link.members[id].at, search

  local function Try(index)
    if greeting[id] ~= search then
      return
    end

    local name = names[index]
    if metCharacters[id] or not link.members[id] or not name then
      greeting[id] = nil
      if metCharacters[id] or not link.members[id] then
        return
      end

      -- We heard more about it meanwhile
      if link.members[id].at ~= greeted[id] then
        return GreetAccount(link, id)
      end

      -- It isn't in the game, so not knowing this character isn't what stands in the way now
      if not isSilent then
        barred[id] = nil
      end

      GreetLater(link, id, isSilent)
      return
    end

    local hello = BuildHello(link)
    Messages.Send(name, HELLO, hello, function(ok, reason)
      if greeting[id] ~= search then
        return
      end

      if ok then
        if link.leaving then
          return SayGoodbye(link, name, function()
            greeting[id] = nil
            GreetLater(link, id, true)
          end)
        end

        greeting[id] = nil
        if metCharacters[id] or not link.members[id] then
          return
        end

        Meeting.MeetAccount(link, id, name)
        -- Our list changed after the hello left, so what it said of it is old
        if Members.GetDigest(link) ~= hello.list then
          Meeting.SendList(link, id, name)
        end

        return
      end

      isSilent = isSilent or reason ~= Messages.OFFLINE
      Try(index + 1)
    end)
  end

  Try(1)
end

--- Greet every account we haven't looked for yet, by what the list says of it now
local function GreetNewAccounts(link)
  for id, record in pairs(link.members) do
    if id ~= link.id and greeted[id] ~= record.at then
      GreetAccount(link, id)
    end
  end
end

--- Pass a change of the list on to everyone we met, and look for new accounts. fromID = the account it came from
---@param link table
---@param fromID string|nil
function Meeting.OnListChanged(link, fromID)
  if link.removed[link.id] then
    return Meeting.End(ENDED.UNLINKED)
  end

  if AccountSync.Settings.GiveUpUnlinked(link) then
    AccountSync.Sharing.PassOn()
  end

  local charactersToReach = Core.Copy(metCharacters) -- a message that fails at once changes metCharacters
  for id, character in pairs(charactersToReach) do
    if link.removed[id] then
      metCharacters[id] = nil
      SendOut(character, id, ENDED.UNLINKED)
    elseif not fromID then
      Meeting.SendList(link, id, character)
    elseif id ~= fromID then
      -- The others may well have it too, so they get a hello, which asks for the list only where it differs
      SendTo(link, id, character, HELLO, BuildHello(link))
    end
  end

  for id in pairs(link.lastCharacter or {}) do
    if not link.members[id] then
      link.lastCharacter[id] = nil
    end
  end

  if AccountSync.IsLinked() then
    AccountSync.Watch()
    GreetNewAccounts(link)
  else
    -- The last other account is gone. The list stays, so that account can still be told
    AccountSync.StopWatching()
    link.stamps, link.isNew = nil, nil
  end
end

--- Ask two characters of one account whether they're there: if both answer, one of them runs on a copied file
local function CheckCopy(link, id, before, character, onFine)
  local function IsOver()
    return AccountSync.GetSavedLink() ~= link or link.leaving or link.removed[id] ~= nil
  end

  Messages.Send(before, HELLO, BuildHello(link), function(isBeforeThere)
    if IsOver() then
      return
    end

    if not isBeforeThere then
      return onFine()
    end

    local answeredAt = Core.GetNow()
    Messages.Send(character, HELLO, BuildHello(link), function(isThere)
      -- The player changed back: we know it on that one
      if IsOver() or not isThere then
        return
      end

      -- Our question can wait for a fight to end, and the player may have changed back by then
      if Core.GetNow() - answeredAt > BOTH_SECONDS then
        return onFine()
      end

      SendOut(character, id, ENDED.COPIED)
      -- A character that account never had is the copy. One it had by our list: that can be either, so both end
      if not link.members[id] or not Members.HasCharacter(link.members[id], character) then
        return
      end

      SendOut(before, id, ENDED.COPIED)
      metCharacters[id] = nil
      Members.Remove(link, id)
      Meeting.OnListChanged(link)
    end)
  end)
end

--- Settle a hello with this account's own ID: another character in the game, so one of us runs on a copied file
local function OnOwnHello(link, data, character)
  -- Our own hello, or a stranger that has neither the link's key nor a character on its list
  if
    Meeting.IsSame(character, Core.GetCharacterKey())
    or (data.key ~= link.key and not Members.FindHolder(link, character))
  then
    return
  end

  -- The copy is the one whose character is new to the account. Both or neither new: it can't be told, so both links end
  local isTheirsNew = data.isNew == true
  if isTheirsNew or not isNewCharacter then
    SendOut(character, link.id, ENDED.COPIED)
  end

  if isNewCharacter or not isTheirsNew then
    Meeting.End(ENDED.COPIED)
  end

  return true
end

local function OnHello(data, character)
  local link = AccountSync.GetSavedLink()
  if not link or type(data) ~= "table" or not Members.IsID(data.id) then
    return
  end

  local id = data.id
  if id == link.id then
    return OnOwnHello(link, data, character)
  end

  -- One of the others is here, so now it can be told
  if link.leaving then
    if not link.members[id] or (Members.FindHolder(link, character) ~= id and data.key ~= link.key) then
      return
    end

    greeting[id] = nil
    link.lastCharacter = { [id] = character }
    GreetAccount(link, id)
    return true
  end

  if link.removed[id] then
    if not data.leaving then
      SendOut(character, id, ENDED.UNLINKED)
    end

    return true
  end

  -- A character we never saw on that account counts only with the link's key
  if Members.FindHolder(link, character) ~= id and data.key ~= link.key then
    if link.members[id] then
      SendOut(character, id, NEW_KEY)
    -- Let in by an account that was unlinked, which nobody told us
    elseif data.host and link.removed[data.host] then
      SendOut(character, id, ENDED.UNLINKED)
    end

    return
  end

  if data.leaving then
    metCharacters[id] = nil
    Members.Remove(link, id)
    Meeting.OnListChanged(link)
    return true
  end

  local function WelcomeAccount()
    Meeting.MeetAccount(link, id, character)
    if data.list ~= Members.GetDigest(link) then
      Meeting.SendList(link, id, character)
    end
  end

  if metCharacters[id] and not Meeting.IsSame(metCharacters[id], character) then
    CheckCopy(link, id, metCharacters[id], character, WelcomeAccount)
  else
    WelcomeAccount()
  end

  return true
end

local function OnList(data, character)
  local link = AccountSync.GetSavedLink()
  local id = link and not link.leaving and Meeting.FindAccount(link, character)
  local list = id and Members.Read(data)
  if not list then
    return
  end

  local before = Members.GetDigest(link)
  Members.Merge(link, list)
  local after = Members.GetDigest(link)
  -- It doesn't know all of it yet. Never to one that turns out to be unlinked: the list has the key
  if after ~= Members.GetDigest(list) and not link.removed[id] and not link.removed[link.id] then
    Meeting.SendList(link, id, character)
  end

  if after ~= before then
    Meeting.OnListChanged(link, id)
  end

  return true
end

local function OnOut(data, character)
  local link = AccountSync.GetSavedLink()
  if not link or type(data) ~= "table" or data.id ~= link.id then
    return
  end

  local id = Meeting.FindAccount(link, character)
  if data.why == NEW_KEY then
    if id then
      barred[id] = true
    end

    return id ~= nil
  end

  -- One of our own characters may say so too: it has the real file, and we the copy
  if not id and not (data.why == ENDED.COPIED and Members.FindHolder(link, character) == link.id) then
    return
  end

  if link.leaving then
    Meeting.End()
  else
    Meeting.End(data.why == ENDED.COPIED and ENDED.COPIED or ENDED.UNLINKED)
  end

  return true
end

Messages.Read(HELLO, OnHello)
Messages.ReadFromStrangers(HELLO, OnHello)
Messages.Read(LIST, OnList)
Messages.Read(OUT, OnOut)

--- Start listening to the linked accounts, and to the one being linked
function Meeting.Listen()
  Messages.Start(CanRead)
end

--- Unlinking, and at login

--- Unlink an account from all the others. Without an id this one: it stops at once, and tells them once one is there
---@param id string|nil
function AccountSync.Unlink(id)
  local link = AccountSync.GetSavedLink()
  if not link or link.leaving then
    return
  end

  if id and id ~= link.id then
    if not link.members[id] then
      return
    end

    Members.Remove(link, id)
    return Meeting.OnListChanged(link)
  end

  if not AccountSync.IsLinked() then
    return Meeting.End()
  end

  AccountSync.StopWatching()
  Meeting.Forget()
  link.stamps, link.isNew, link.leaving = nil, nil, true
  GreetNewAccounts(link)
end

--- Ask every other account now whether it's in the game, for the page while it's open
function AccountSync.LookNow()
  local link = AccountSync.IsLinked() and AccountSync.GetSavedLink()
  if not link then
    return
  end

  for id in pairs(link.members) do
    local character = metCharacters[id]
    if id ~= link.id and not character then
      GreetAccount(link, id)
    elseif id ~= link.id and not looking[id] then
      -- It may have left without a word. One question at a time: the game can hold them back for a whole fight
      local lookups = looking
      lookups[id] = true
      Messages.Send(character, HELLO, BuildHello(link), function(ok, reason)
        lookups[id] = nil
        if not ok and AccountSync.GetSavedLink() == link then
          Meeting.LoseAccount(link, id, character, reason)
        end
      end)
    end
  end
end

--- List every linked account, this one included, in the order they were linked
---@return table[]
function AccountSync.GetAccounts()
  local accounts, link = {}, AccountSync.IsLinked() and AccountSync.GetSavedLink()
  if not link then
    return accounts
  end

  for id, record in pairs(link.members) do
    accounts[#accounts + 1] = {
      id = id,
      isThis = id == link.id,
      characters = record.characters,
      joined = record.joined,
      character = id == link.id and Core.GetCharacterKey() or metCharacters[id], -- nil when it isn't in the game
      isBarred = barred[id] == true, -- there, but it doesn't know this character: use one it knows, or link them again
      isUpToDate = id == link.id or AccountSync.Sharing.IsUpToDate(id), -- its settings are this account's
      needsUpdate = AccountSync.Sharing.NeedsUpdate(id), -- "here" or "there": that side needs a newer RoboTools
    }
  end

  table.sort(accounts, function(a, b)
    if a.joined ~= b.joined then
      return a.joined < b.joined
    end
    return a.id < b.id
  end)

  return accounts
end

--- Check whether a character is on another linked account, whatever its realm or faction. Our own don't count
---@param character string
---@return boolean
function AccountSync.IsOnLinkedAccount(character)
  local link = AccountSync.IsLinked() and AccountSync.GetSavedLink()
  if not link then
    return false
  end

  for id, record in pairs(link.members) do
    if id ~= link.id and Members.IsOn(record, character) then
      return true
    end
  end

  return false
end

--- Note this account's other characters in its entry, so the linked accounts know them before they log in
---@param link table
function Meeting.NoteOwnCharacters(link)
  local names = Core.TSM.GetOwnCharacterNames()
  -- Without TSM's list, what the others know stays
  if names then
    Members.NoteOthers(link, names)
  end
end

--- Start at login: make sure a saved link is this account's own, watch the settings and look for the others
function AccountSync.Start()
  local link = AccountSync.GetSavedLink()
  if not link then
    return
  end

  local list = Members.Read(link, true)
  if not list or not list.members[link.id] then
    return Meeting.End(ENDED.DAMAGED)
  end

  if type(link.lastCharacter) ~= "table" then
    link.lastCharacter = nil
  end

  Meeting.Listen()
  if link.leaving then
    return GreetNewAccounts(link)
  end

  local character = Core.GetCharacterKey()
  local ownRecord = link.members[link.id]
  isNewCharacter = not Members.HasCharacter(ownRecord, character)
  if isNewCharacter then
    -- An entry with it from before ours is what is left of an older link of this account. One from after can't be
    local holder = link.members[Members.FindHolder(link, character)]
    if holder and holder.joined > ownRecord.joined then
      return Meeting.End(ENDED.COPIED)
    end

    local otherCharacters = Core.Copy(ownRecord.characters)
    Members.AddCharacter(link, character)
    -- New to this account, or the file is a copy: then one of its other characters may be in the game
    for _, name in ipairs(otherCharacters) do
      Messages.Send(name, HELLO, BuildHello(link))
    end
  end

  Meeting.NoteOwnCharacters(link)
  AccountSync.Watch()
  GreetNewAccounts(link)
end
