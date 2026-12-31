--[[
  Linked WoW accounts finding each other at each login, telling each other what they know of the list of accounts
  (Members.lua), and unlinking. Linking them in the first place is Link.lua's.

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

-- What Link.lua, Sharing.lua and SharedGroups/Crossing.lua use of this file
local Meeting = {}
AccountSync.Meeting = Meeting

local OWNER = Messages.OWNER -- what an error here is logged under
local RETRY_SECONDS = 60 -- until we greet one again that is there but didn't answer, doubled up to LOOK_SECONDS
-- Also how often we look for one that wasn't in the game: it may have come in, and not know the character we are on
local LOOK_SECONDS = 300
local BOTH_SECONDS = 10 -- two characters that answer this soon after each other: nobody changed characters in between
--[[
  Why, in an "out" that ends nothing: the link's key changed while this account was away, and it's on a character nobody
  there has seen. Logging in on one they know gets it the new key, and so does linking the two again
]]
local NEW_KEY = "new key"

-- The kinds of message
local HELLO, LIST, OUT = "hello", "list", "out"

-- This session's, by account ID
local metCharacters = {} -- the character we know that account to be on
local greetedEntryTimes = {} -- its entry's record.at when we last looked for it: a later one can name a new character
local searches = {} -- the search under way
local tryCounts = {} -- how often we looked for it in vain
local barredAccounts = {} -- true: it doesn't take this character for ours (NEW_KEY)
local askedAccounts = {} -- true: asked whether it's still there (LookNow), and no answer yet
local guests = {} -- character key -> the account's ID it proved, while its name isn't in the list yet

local isNewCharacter = false -- this account's entry didn't have the character we are on before this login

local endedListeners = Core.Listeners.NewList(OWNER, "saying that a link ended")
local metListeners = Core.Listeners.NewList(OWNER, "comparing groups with your other account")
local forgottenListeners = Core.Listeners.NewList(OWNER, "stopping to send groups to your other account")
local listListeners = Core.Listeners.NewList(OWNER, "following who is linked")

--- Run callback(reason) when the link ends by itself. reason is one of AccountSync.ENDED
---@param callback fun(reason: string)
function AccountSync.OnEnded(callback)
  endedListeners.Add(callback)
end

--- Run callback(id) when an account came into the game, or is on another character than before
---@param callback fun(id: string)
function Meeting.OnMet(callback)
  metListeners.Add(callback)
end

--- Run callback() when all that is known of who is in the game is forgotten: the link ended, or is a new one
---@param callback fun()
function Meeting.OnForgotten(callback)
  forgottenListeners.Add(callback)
end

--- Run callback(link) after the list of linked accounts changed
---@param callback fun(link: table)
function Meeting.OnListLearned(callback)
  listListeners.Add(callback)
end

---@param character string
---@param otherCharacter string
---@return boolean
function Meeting.IsSameCharacter(character, otherCharacter)
  return Messages.GetCharacterKey(character) == Messages.GetCharacterKey(otherCharacter)
end

--- Forget everything about who is in the game
function Meeting.Forget()
  metCharacters, greetedEntryTimes, searches, tryCounts, guests, barredAccounts, askedAccounts =
    {}, {}, {}, {}, {}, {}, {}
  AccountSync.Sharing.Forget()
  forgottenListeners.Tell()
end

--- Get the character each account we met is on, by its ID, as a copy
---@return table<string, string>
function Meeting.GetMetCharacters()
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
  AccountSync.SaveLink(reason and { ended = reason } or nil)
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
  tryCounts[id] = (tryCounts[id] or 0) + 1
  local thisTry = tryCounts[id]
  local wait = LOOK_SECONDS
  if isSilent then
    wait = math.min(RETRY_SECONDS * 2 ^ (thisTry - 1), LOOK_SECONDS)
  end

  C_Timer.After(
    wait,
    Core.Guard(OWNER, "looking for your other account", function()
      if AccountSync.GetSavedLink() == link and link.members[id] and tryCounts[id] == thisTry then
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
  if not metCharacters[id] or not Meeting.IsSameCharacter(metCharacters[id], character) then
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
  local isNew = not metCharacters[id] or not Meeting.IsSameCharacter(metCharacters[id], character)
  metCharacters[id], tryCounts[id], barredAccounts[id] = character, nil, nil
  local guestID
  if Members.FindHolder(link, character) ~= id then
    guestID = id
  end

  guests[Messages.GetCharacterKey(character)] = guestID
  if link.members[id] then
    link.lastCharacter = link.lastCharacter or {}
    link.lastCharacter[id] = character
  end

  if isNew then
    AccountSync.Sharing.OnMet(id)
    metListeners.Tell(id)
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

--- List an account's characters in the order to greet them: the one we last met it on first, then the newest
local function ListGreetNames(link, id)
  local names, lastName = {}, link.lastCharacter and link.lastCharacter[id]
  for _, name in ipairs(link.members[id].characters) do
    if name ~= lastName and not Meeting.IsSameCharacter(name, Core.GetOwnCharacterName()) then
      table.insert(names, 1, name)
    end
  end

  if type(lastName) == "string" then
    table.insert(names, 1, lastName)
  end

  return names
end

--- End a search that ran out of names, or of the need for them, and plan the next one
local function EndSearch(link, id, isSilent)
  searches[id] = nil
  if metCharacters[id] or not link.members[id] then
    return
  end

  -- We heard more about it meanwhile
  if link.members[id].at ~= greetedEntryTimes[id] then
    return GreetAccount(link, id)
  end

  -- It isn't in the game, so not knowing this character isn't what stands in the way now
  if not isSilent then
    barredAccounts[id] = nil
  end

  GreetLater(link, id, isSilent)
end

--- Go on once an account took our hello on this character
local function OnGreeted(link, id, name, hello)
  if link.leaving then
    return SayGoodbye(link, name, function()
      searches[id] = nil
      GreetLater(link, id, true)
    end)
  end

  searches[id] = nil
  if metCharacters[id] or not link.members[id] then
    return
  end

  Meeting.MeetAccount(link, id, name)
  -- Our list changed after the hello left, so what it said of it is old
  if Members.GetDigest(link) ~= hello.list then
    Meeting.SendList(link, id, name)
  end
end

--- Greet the search's name at this place, and go on to the next when nobody takes it
local function GreetName(link, id, search, index)
  if searches[id] ~= search then
    return
  end

  local name = search.names[index]
  if metCharacters[id] or not link.members[id] or not name then
    return EndSearch(link, id, search.isSilent)
  end

  local hello = BuildHello(link)
  Messages.Send(name, HELLO, hello, function(ok, reason)
    if searches[id] ~= search then
      return
    end

    if ok then
      return OnGreeted(link, id, name, hello)
    end

    search.isSilent = search.isSilent or reason ~= Messages.OFFLINE
    GreetName(link, id, search, index + 1)
  end)
end

--- Look for an account in the game, one character after the other
---@param link table
---@param id string
function GreetAccount(link, id)
  if searches[id] or metCharacters[id] then
    return
  end

  local search = { names = ListGreetNames(link, id), isSilent = false }
  greetedEntryTimes[id], searches[id] = link.members[id].at, search
  GreetName(link, id, search, 1)
end

--- Greet every account we haven't looked for yet, by what the list says of it now
local function GreetNewAccounts(link)
  for id, record in pairs(link.members) do
    if id ~= link.id and greetedEntryTimes[id] ~= record.at then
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

  listListeners.Tell(link)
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

--[[
  End the copy's link when both of an account's characters are in the game, or both links when it can't be told which
  is the copy
]]
local function EndCopiedLink(link, id, earlierCharacter, character)
  SendOut(character, id, ENDED.COPIED)
  -- A character that account never had is the copy. One it had by our list: that can be either, so both end
  if not link.members[id] or not Members.HasCharacter(link.members[id], character) then
    return
  end

  SendOut(earlierCharacter, id, ENDED.COPIED)
  metCharacters[id] = nil
  Members.Remove(link, id)
  Meeting.OnListChanged(link)
end

--- Ask two characters of one account whether they're there: if both answer, one of them runs on a copied file
local function CheckCopy(link, id, earlierCharacter, character, onFine)
  local function IsOver()
    return AccountSync.GetSavedLink() ~= link or link.leaving or link.removed[id] ~= nil
  end

  Messages.Send(earlierCharacter, HELLO, BuildHello(link), function(isEarlierThere)
    if IsOver() then
      return
    end

    if not isEarlierThere then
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

      EndCopiedLink(link, id, earlierCharacter, character)
    end)
  end)
end

--- Settle a hello with this account's own ID: another character in the game, so one of us runs on a copied file
local function OnOwnHello(link, hello, character)
  -- Our own hello, or a stranger that has neither the link's key nor a character on its list
  if
    Meeting.IsSameCharacter(character, Core.GetOwnCharacterName())
    or (hello.key ~= link.key and not Members.FindHolder(link, character))
  then
    return
  end

  -- The copy is the one whose character is new to the account. Both or neither new: it can't be told, so both links end
  local isTheirsNew = hello.isNew == true
  if isTheirsNew or not isNewCharacter then
    SendOut(character, link.id, ENDED.COPIED)
  end

  if isNewCharacter or not isTheirsNew then
    Meeting.End(ENDED.COPIED)
  end

  return true
end

--- Take a hello while this account is leaving: one of the others is here, so now it can be told
local function OnHelloWhileLeaving(link, hello, character)
  local id = hello.id
  if not link.members[id] or (Members.FindHolder(link, character) ~= id and hello.key ~= link.key) then
    return
  end

  searches[id] = nil
  link.lastCharacter = { [id] = character }
  GreetAccount(link, id)
  return true
end

--- Answer a hello that nothing proves: say why it doesn't count, when we know
local function AnswerUnproven(link, hello, character)
  local id = hello.id
  if link.members[id] then
    SendOut(character, id, NEW_KEY)
  -- Let in by an account that was unlinked, which nobody told us
  elseif hello.host and link.removed[hello.host] then
    SendOut(character, id, ENDED.UNLINKED)
  end
end

--- Take another account saying it's in the game
local function OnHello(hello, character)
  local link = AccountSync.GetSavedLink()
  if not link or type(hello) ~= "table" or not Members.IsID(hello.id) then
    return
  end

  local id = hello.id
  if id == link.id then
    return OnOwnHello(link, hello, character)
  end

  if link.leaving then
    return OnHelloWhileLeaving(link, hello, character)
  end

  if link.removed[id] then
    if not hello.leaving then
      SendOut(character, id, ENDED.UNLINKED)
    end

    return true
  end

  -- A character we never saw on that account counts only with the link's key
  if Members.FindHolder(link, character) ~= id and hello.key ~= link.key then
    AnswerUnproven(link, hello, character)
    return
  end

  if hello.leaving then
    metCharacters[id] = nil
    Members.Remove(link, id)
    Meeting.OnListChanged(link)
    return true
  end

  local function WelcomeAccount()
    Meeting.MeetAccount(link, id, character)
    if hello.list ~= Members.GetDigest(link) then
      Meeting.SendList(link, id, character)
    end
  end

  if metCharacters[id] and not Meeting.IsSameCharacter(metCharacters[id], character) then
    CheckCopy(link, id, metCharacters[id], character, WelcomeAccount)
  else
    WelcomeAccount()
  end

  return true
end

--- Merge another account's list into ours
local function OnList(theirList, character)
  local link = AccountSync.GetSavedLink()
  local id = link and not link.leaving and Meeting.FindAccount(link, character)
  local list = id and Members.Read(theirList)
  if not list then
    return
  end

  local oldDigest = Members.GetDigest(link)
  Members.Merge(link, list)
  local newDigest = Members.GetDigest(link)
  -- It doesn't know all of it yet. Never to one that turns out to be unlinked: the list has the key
  if newDigest ~= Members.GetDigest(list) and not link.removed[id] and not link.removed[link.id] then
    Meeting.SendList(link, id, character)
  end

  if newDigest ~= oldDigest then
    Meeting.OnListChanged(link, id)
  end

  return true
end

--- Take word that this account is out, or isn't known on this character
local function OnOut(message, character)
  local link = AccountSync.GetSavedLink()
  if not link or type(message) ~= "table" or message.id ~= link.id then
    return
  end

  local id = Meeting.FindAccount(link, character)
  if message.why == NEW_KEY then
    if id then
      barredAccounts[id] = true
    end

    return id ~= nil
  end

  -- One of our own characters may say so too: it has the real file, and we the copy
  if not id and not (message.why == ENDED.COPIED and Members.FindHolder(link, character) == link.id) then
    return
  end

  if link.leaving then
    Meeting.End()
  elseif message.why == ENDED.COPIED then
    Meeting.End(ENDED.COPIED)
  else
    Meeting.End(ENDED.UNLINKED)
  end

  return true
end

Messages.SetReader(HELLO, OnHello)
Messages.SetStrangerReader(HELLO, OnHello)
Messages.SetReader(LIST, OnList)
Messages.SetReader(OUT, OnOut)

--- Start listening to the linked accounts, and to the one being linked
function Meeting.Listen()
  Messages.Start(CanRead)
end

--- Unlinking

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

--- For the page and the modules

--- Ask an account we met whether it's still on that character. It may have left without a word
local function AskStillThere(link, id, character)
  -- Meeting.Forget puts a new table in its place: a late answer clears only the one it was asked in
  local asked = askedAccounts
  asked[id] = true
  Messages.Send(character, HELLO, BuildHello(link), function(ok, reason)
    asked[id] = nil
    if not ok and AccountSync.GetSavedLink() == link then
      Meeting.LoseAccount(link, id, character, reason)
    end
  end)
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
    -- One question at a time: the game can hold them back for a whole fight
    elseif id ~= link.id and not askedAccounts[id] then
      AskStillThere(link, id, character)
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
      character = id == link.id and Core.GetOwnCharacterName() or metCharacters[id], -- nil when it isn't in the game
      isBarred = barredAccounts[id] == true, -- it doesn't know this character: use one it knows, or link them again
      isUpToDate = id == link.id or AccountSync.Sharing.IsUpToDate(id), -- its settings are this account's
      sideToUpdate = AccountSync.Sharing.FindSideToUpdate(id), -- "here" or "there": that side needs a newer RoboTools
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

--- Check whether a character is one of yours, on this realm and faction or a linked account, or nil when TSM can't say
---@param name string
---@return boolean|nil
function AccountSync.IsOwnCharacter(name)
  -- "Name-Realm" counts as the name
  local character = strtrim(strtrim(name or ""):match("^[^%-]+") or "")

  -- The one you're on
  if character:lower() == Core.GetPlayerFullName():lower() then
    return true
  end

  if AccountSync.IsOnLinkedAccount(character) then
    return true
  end

  local myCharacters = Core.TSM.GetCharacters(Core.GetRealmFaction())
  if not myCharacters then
    return nil
  end

  return myCharacters[character:lower()] ~= nil
end

--- At login

--- Note this account's other characters in its entry, so the linked accounts know them before they log in
---@param link table
function Meeting.NoteOwnCharacters(link)
  local names = Core.TSM.GetOwnCharacterNames()
  -- Without TSM's list, what the others know stays
  if names then
    Members.NoteOthers(link, names)
  end
end

--- Enter a character this account's entry doesn't have yet. False: that showed the file is a copy, and the link ended
local function AddOwnCharacter(link, character)
  local ownRecord = link.members[link.id]
  -- An entry with it from before ours is what is left of an older link of this account. One from after can't be
  local holder = link.members[Members.FindHolder(link, character)]
  if holder and holder.joined > ownRecord.joined then
    Meeting.End(ENDED.COPIED)
    return false
  end

  local otherCharacters = Core.Copy(ownRecord.characters)
  Members.AddCharacter(link, character)
  -- New to this account, or the file is a copy: then one of its other characters may be in the game
  for _, name in ipairs(otherCharacters) do
    Messages.Send(name, HELLO, BuildHello(link))
  end

  return true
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

  local character = Core.GetOwnCharacterName()
  isNewCharacter = not Members.HasCharacter(link.members[link.id], character)
  if isNewCharacter and not AddOwnCharacter(link, character) then
    return
  end

  Meeting.NoteOwnCharacters(link)
  AccountSync.Watch()
  GreetNewAccounts(link)
end
