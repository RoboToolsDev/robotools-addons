-- RoboToolsCore, back end: linked WoW accounts finding each other at each login, telling each other what they know of
-- the list of accounts (Members.lua), and unlinking. Linking them in the first place is Link.lua's.
--
-- Meeting. At login an account says "hello" to each of the others, trying the characters it knows of until one is
-- there. One that isn't in the game is looked for again every few minutes. When the two lists differ they are
-- exchanged ("list") and merged, and whoever learned something passes it on to everyone it has met. So any account can
-- bring news to any other.
--
-- A new character of a linked account is a stranger to the others: its hello counts when it has the link's key.
--
-- Unlinking takes an account out of the list for good, and it is told ("out") as soon as one that knows meets it.
--
-- A copied saved file makes two accounts with one ID. It shows when this character belongs to an account that was
-- linked later than the one the file is of, or when two characters of one account are in the game at the same time,
-- which one account can't do. The copy's link ends (both, when it can't be told which is the copy) and it asks to be
-- linked again.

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

local OWNER = "Linked Accounts" -- (what an error here is logged under)
local RETRY_SECONDS = 60 -- until we greet an account again that is there but didn't answer; doubled each time...
-- ...up to this, which is also how often we look for one that wasn't in the game: it may have come in since and not
-- know the character we are on
local LOOK_SECONDS = 300
local BOTH_SECONDS = 10 -- two characters that answer this soon after each other: nobody changed characters in between

-- The kinds of message
local HELLO, LIST, OUT = "hello", "list", "out"

-- This session's, by account ID
local met = {} -- the character we know that account to be on
local greeted = {} -- the time of its entry (record.at) when we last looked for it: a later one can name a new character
local greeting = {} -- the search under way
local tries = {} -- how often we looked for it and it didn't answer
local barred = {} -- true: it doesn't take this character for ours (see NEW_KEY)
local looking = {} -- true: asked whether it is still there (LookNow), and no answer yet
local guests = {} -- character key -> the account's ID it proved, while its name isn't in the list yet

local isNewCharacter = false -- this account's entry didn't have the character we are on before this login
-- (why, in an "out" that ends nothing: the link's key changed while this account was away, and it is on a character
-- nobody there has seen. A character they know gets the new key, and so does linking the two again.)
local NEW_KEY = "new key"

local ended = Core.Listeners.New(OWNER, "saying that a link ended")

-- fn(why) runs when the link ends by itself: why is one of AccountSync.ENDED
---@param fn fun(why: string)
function AccountSync.OnEnded(fn)
  ended.Add(fn)
end

---@param character string
---@param other string
---@return boolean
function Meeting.IsSame(character, other)
  return Messages.CharacterKey(character) == Messages.CharacterKey(other)
end

--- Everything about who is in the game
function Meeting.Forget()
  met, greeted, greeting, tries, guests, barred, looking = {}, {}, {}, {}, {}, {}, {}
  AccountSync.Sharing.Forget()
end

-- The accounts we met: { [ID] = the character it is on }, a copy
---@return table<string, string>
function Meeting.Met()
  return Core.Copy(met)
end

---@param id string
---@return string|nil character the one we met it on, nil when we haven't
function Meeting.CharacterOf(id)
  return met[id]
end

-- The link is gone. why = it ended by itself, and the player hears so; nil = the player's own doing.
---@param why string|nil
function Meeting.End(why)
  AccountSync.StopWatching()
  Meeting.Forget()
  AccountSync.Save(why and { ended = why } or nil)
  if why then
    ended.Tell(why)
  end
end

--- Whose messages count

-- The ID of the other linked account this character is on, or nil
---@param link table
---@param character string
---@return string|nil id
function Meeting.AccountOf(link, character)
  local id = guests[Messages.CharacterKey(character)]
  if not id or link.removed[id] then
    id = Members.HolderOf(link, character)
  end

  if id ~= link.id then
    return id
  end
end

local function MayRead(character)
  if AccountSync.IsTyped(character) then
    return true
  end

  local link = AccountSync.Saved()
  -- (one of this account's own characters: it is in the game while we are, so one of us has a copied file)
  return link ~= nil and (Meeting.AccountOf(link, character) ~= nil or Members.HolderOf(link, character) == link.id)
end

--- Meeting the others

local Greet

--- Greets an account again later, when it still hasn't been met by then. isSilent = it is there, but didn't answer
local function GreetLater(link, id, isSilent)
  tries[id] = (tries[id] or 0) + 1
  local try = tries[id]
  local wait = isSilent and math.min(RETRY_SECONDS * 2 ^ (try - 1), LOOK_SECONDS) or LOOK_SECONDS
  C_Timer.After(
    wait,
    Core.Guard(OWNER, "looking for your other account", function()
      if AccountSync.Saved() == link and link.members[id] and tries[id] == try then
        Greet(link, id)
      end
    end)
  )
end

--- isLeaving = this is the goodbye
local function Hello(link, isLeaving)
  local own = link.members[link.id]
  return {
    id = link.id,
    key = link.key,
    list = Members.Digest(link),
    leaving = isLeaving,
    isNew = isNewCharacter or nil,
    host = own and own.host,
  }
end

-- An account we met on this character didn't take a message: it isn't met any more, and is looked for again
---@param link table
---@param id string
---@param character string
---@param why string|nil Messages' reason
function Meeting.Lost(link, id, character, why)
  if not met[id] or not Meeting.IsSame(met[id], character) then
    return
  end

  met[id] = nil
  if link.members[id] then
    GreetLater(link, id, why ~= Messages.OFFLINE)
  end
end

--- Sends something to an account we met
local function SendTo(link, id, character, kind, data)
  Messages.Send(character, kind, data, function(ok, why)
    if not ok and AccountSync.Saved() == link then
      Meeting.Lost(link, id, character, why)
    end
  end)
end

---@param link table
---@param id string
---@param character string
function Meeting.SendList(link, id, character)
  SendTo(link, id, character, LIST, Members.ListOf(link))
end

local function SendOut(character, id, why)
  Messages.Send(character, OUT, { id = id, why = why })
end

-- An account is in the game, on this character
---@param link table
---@param id string
---@param character string
function Meeting.Meet(link, id, character)
  local isNew = not met[id] or not Meeting.IsSame(met[id], character)
  met[id], tries[id], barred[id] = character, nil, nil
  guests[Messages.CharacterKey(character)] = Members.HolderOf(link, character) ~= id and id or nil
  if link.members[id] then
    link.lastCharacter = link.lastCharacter or {}
    link.lastCharacter[id] = character
  end

  if isNew then
    AccountSync.Sharing.Met(id)
  end

  AccountSync.NoteMet(character)
end

-- Tells the account on this character that we leave: our list first (we may have unlinked another one just before),
-- then the goodbye. One that heard it is enough: it tells the others.
local function SayGoodbye(link, character, onFailed)
  Messages.Send(character, LIST, Members.ListOf(link), function(isRead)
    if AccountSync.Saved() ~= link then
      return
    end

    if not isRead then
      return onFailed()
    end

    Messages.Send(character, HELLO, Hello(link, true), function(isTaken)
      if AccountSync.Saved() ~= link then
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

-- Looks for an account in the game: its characters one after the other, the one we last met it on first, then the
-- newest
---@param link table
---@param id string
function Greet(link, id)
  if greeting[id] or met[id] then
    return
  end

  local names, last = {}, link.lastCharacter and link.lastCharacter[id]
  for _, name in ipairs(link.members[id].characters) do
    if name ~= last and not Meeting.IsSame(name, Core.CharacterKey()) then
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
    if met[id] or not link.members[id] or not name then
      greeting[id] = nil
      if met[id] or not link.members[id] then
        return
      end

      if link.members[id].at ~= greeted[id] then
        return Greet(link, id)
      end -- (we heard more about it meanwhile)

      if not isSilent then
        barred[id] = nil
      end -- (it left the game: that is why, now)

      GreetLater(link, id, isSilent)
      return
    end

    local hello = Hello(link)
    Messages.Send(name, HELLO, hello, function(ok, why)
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
        if met[id] or not link.members[id] then
          return
        end

        Meeting.Meet(link, id, name)
        -- (our list changed after the hello left: what it said of it is old)
        if Members.Digest(link) ~= hello.list then
          Meeting.SendList(link, id, name)
        end

        return
      end

      isSilent = isSilent or why ~= Messages.OFFLINE
      Try(index + 1)
    end)
  end

  Try(1)
end

--- Greets every account we haven't looked for yet, by what the list says of it now
local function GreetNew(link)
  for id, record in pairs(link.members) do
    if id ~= link.id and greeted[id] ~= record.at then
      Greet(link, id)
    end
  end
end

-- The list changed: everyone we met hears it, one that was unlinked hears that, and a new one is looked for.
-- fromID = the account the change came from: the others may well have it too, so they get a hello, which asks for the
-- list only where it differs.
---@param link table
---@param fromID string|nil
function Meeting.ListChanged(link, fromID)
  if link.removed[link.id] then
    return Meeting.End(ENDED.UNLINKED)
  end

  if AccountSync.Settings.GiveUpUnlinked(link) then
    AccountSync.Sharing.PassOn()
  end

  local reached = Core.Copy(met) -- (a message that fails at once changes met)
  for id, character in pairs(reached) do
    if link.removed[id] then
      met[id] = nil
      SendOut(character, id, ENDED.UNLINKED)
    elseif not fromID then
      Meeting.SendList(link, id, character)
    elseif id ~= fromID then
      SendTo(link, id, character, HELLO, Hello(link))
    end
  end

  for id in pairs(link.lastCharacter or {}) do
    if not link.members[id] then
      link.lastCharacter[id] = nil
    end
  end

  if AccountSync.IsLinked() then
    AccountSync.Watch()
    GreetNew(link)
  else -- (the last other account is gone; the list stays, so that account can still be told)
    AccountSync.StopWatching()
    link.stamps, link.isNew = nil, nil
  end
end

-- An account says it is there on one character while we know it on another. A player who changed characters left
-- the first one; when both still answer there are two of them, and one runs on a copied file. Both are asked, and have
-- to answer soon after each other: our question can wait for a fight to end, and the player may have changed back by
-- then.
local function CheckCopy(link, id, before, character, onFine)
  local function IsOver()
    return AccountSync.Saved() ~= link or link.leaving or link.removed[id] ~= nil
  end

  Messages.Send(before, HELLO, Hello(link), function(isBeforeThere)
    if IsOver() then
      return
    end

    if not isBeforeThere then
      return onFine()
    end

    local answeredAt = Core.Now()
    Messages.Send(character, HELLO, Hello(link), function(isThere)
      if IsOver() or not isThere then
        return
      end -- (changed back: we know it on that one)

      if Core.Now() - answeredAt > BOTH_SECONDS then
        return onFine()
      end

      SendOut(character, id, ENDED.COPIED)
      -- (a character that account never had: the copy. One it had by our list: that can be either.)
      if not link.members[id] or not Members.HasCharacter(link.members[id], character) then
        return
      end

      SendOut(before, id, ENDED.COPIED)
      met[id] = nil
      Members.Remove(link, id)
      Meeting.ListChanged(link)
    end)
  end)
end

-- A hello with this account's own ID, from another character in the game: one of us runs on a copied file. The copy is
-- the one whose character is new to the account; both or neither new, and it can't be told, so both links end.
local function OnOwnHello(link, data, character)
  if
    Meeting.IsSame(character, Core.CharacterKey())
    or (data.key ~= link.key and not Members.HolderOf(link, character))
  then
    return
  end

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
  local link = AccountSync.Saved()
  if not link or type(data) ~= "table" or not Members.IsID(data.id) then
    return
  end

  local id = data.id
  if id == link.id then
    return OnOwnHello(link, data, character)
  end

  if link.leaving then -- (one of the others is here: now it can be told)
    if not link.members[id] or (Members.HolderOf(link, character) ~= id and data.key ~= link.key) then
      return
    end

    greeting[id] = nil
    link.lastCharacter = { [id] = character }
    Greet(link, id)
    return true
  end

  if link.removed[id] then
    if not data.leaving then
      SendOut(character, id, ENDED.UNLINKED)
    end

    return true
  end

  if Members.HolderOf(link, character) ~= id and data.key ~= link.key then
    if link.members[id] then
      SendOut(character, id, NEW_KEY)
    elseif data.host and link.removed[data.host] then -- (let in by an account that was unlinked, which nobody told us)
      SendOut(character, id, ENDED.UNLINKED)
    end

    return
  end

  if data.leaving then
    met[id] = nil
    Members.Remove(link, id)
    Meeting.ListChanged(link)
    return true
  end

  local function Welcome()
    Meeting.Meet(link, id, character)
    if data.list ~= Members.Digest(link) then
      Meeting.SendList(link, id, character)
    end
  end

  if met[id] and not Meeting.IsSame(met[id], character) then
    CheckCopy(link, id, met[id], character, Welcome)
  else
    Welcome()
  end

  return true
end

local function OnList(data, character)
  local link = AccountSync.Saved()
  local id = link and not link.leaving and Meeting.AccountOf(link, character)
  local list = id and Members.Read(data)
  if not list then
    return
  end

  local before = Members.Digest(link)
  Members.Merge(link, list)
  local after = Members.Digest(link)
  -- (it doesn't know all of it yet. Never to one that turns out to be unlinked: the list has the key.)
  if after ~= Members.Digest(list) and not link.removed[id] and not link.removed[link.id] then
    Meeting.SendList(link, id, character)
  end

  if after ~= before then
    Meeting.ListChanged(link, id)
  end

  return true
end

local function OnOut(data, character)
  local link = AccountSync.Saved()
  if not link or type(data) ~= "table" or data.id ~= link.id then
    return
  end

  local id = Meeting.AccountOf(link, character)
  if data.why == NEW_KEY then
    if id then
      barred[id] = true
    end

    return id ~= nil
  end

  -- (from one of our own characters: it has the real file, and we the copy)
  if not id and not (data.why == ENDED.COPIED and Members.HolderOf(link, character) == link.id) then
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

--- Starts listening to the linked accounts, and to the one being linked
function Meeting.Listen()
  Messages.Start(MayRead)
end

--- Unlinking, and at login

-- Unlinks an account from all the others. id = which (AccountSync.Accounts); nil = this one: it stops at once, and
-- tells the others as soon as one is in the game.
---@param id string|nil
function AccountSync.Unlink(id)
  local link = AccountSync.Saved()
  if not link or link.leaving then
    return
  end

  if id and id ~= link.id then
    if not link.members[id] then
      return
    end

    Members.Remove(link, id)
    return Meeting.ListChanged(link)
  end

  if not AccountSync.IsLinked() then
    return Meeting.End()
  end

  AccountSync.StopWatching()
  Meeting.Forget()
  link.stamps, link.isNew, link.leaving = nil, nil, true
  GreetNew(link)
end

-- Asks every other account now whether it is in the game, for the page while it is open: one that left without a word
-- counts as met until something sent to it fails, and one that wasn't there is looked for only every few minutes.
function AccountSync.LookNow()
  local link = AccountSync.IsLinked() and AccountSync.Saved()
  if not link then
    return
  end

  for id in pairs(link.members) do
    local character = met[id]
    if id ~= link.id and not character then
      Greet(link, id)
    elseif id ~= link.id and not looking[id] then -- (one at a time: the game can hold them back for a whole fight)
      local these = looking
      these[id] = true
      Messages.Send(character, HELLO, Hello(link), function(ok, why)
        these[id] = nil
        if not ok and AccountSync.Saved() == link then
          Meeting.Lost(link, id, character, why)
        end
      end)
    end
  end
end

-- Every linked account, this one included, in the order they were linked: { id, isThis, characters, character = the one
-- it was last heard on this session, nil when it isn't in the game, isBarred = true: it is in the game but doesn't
-- know this character (log in on one it knows, or link the two again), isUpToDate = true: its settings are this
-- account's, needsUpdate = "here" or "there": some settings can't cross before RoboTools is updated on that side }.
-- Empty while this account isn't linked.
---@return table[]
function AccountSync.Accounts()
  local accounts, link = {}, AccountSync.IsLinked() and AccountSync.Saved()
  if not link then
    return accounts
  end

  for id, record in pairs(link.members) do
    accounts[#accounts + 1] = {
      id = id,
      isThis = id == link.id,
      characters = record.characters,
      joined = record.joined,
      character = id == link.id and Core.CharacterKey() or met[id],
      isBarred = barred[id] == true,
      isUpToDate = id == link.id or AccountSync.Sharing.IsUpToDate(id),
      needsUpdate = AccountSync.Sharing.NeedsUpdate(id),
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

--- Say whether a character is on another account linked to this one, by the names each account told
--- (whatever realm or faction; this account's own characters aren't meant: TSM knows those, realm and all)
---@param character string
---@return boolean
function AccountSync.IsOnLinkedAccount(character)
  local link = AccountSync.IsLinked() and AccountSync.Saved()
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
  local names = Core.TSM.OwnCharacterNames()
  -- Without TSM's list what the others know stays
  if names then
    Members.NoteOthers(link, names)
  end
end

--- At login, with a saved link: makes sure it is this account's own, watches the settings and looks for the others
function AccountSync.Start()
  local link = AccountSync.Saved()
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
    return GreetNew(link)
  end

  local character = Core.CharacterKey()
  local own = link.members[link.id]
  isNewCharacter = not Members.HasCharacter(own, character)
  if isNewCharacter then
    -- (an entry with it from before ours is what is left of an older link of this account; one from after can't be)
    local holder = link.members[Members.HolderOf(link, character)]
    if holder and holder.joined > own.joined then
      return Meeting.End(ENDED.COPIED)
    end

    local others = Core.Copy(own.characters)
    Members.AddCharacter(link, character)
    -- (new to this account, or the file is a copy: then one of its other characters may be in the game)
    for _, name in ipairs(others) do Messages.Send(name, HELLO, Hello(link)) end
  end

  Meeting.NoteOwnCharacters(link)
  AccountSync.Watch()
  GreetNew(link)
end
