-- RoboToolsCore, back end: linking a player's WoW accounts. What linked accounts do from then on is Meet.lua's, the
-- list of them Members.lua's.
--
-- Linking. The player types the name of a character logged in on the other account, once on each side (LinkTo).
-- Only then does either listen to the other. Each says how it stands ("link"), and then:
--   one of them is linked already: the other joins it, and with it every account in that link;
--   neither is: the player picks which account's settings to start from, on the side that typed last (StartFrom);
--   both are, and not to each other: nothing happens until one is unlinked.
-- The one that is linked, or was picked, hands over its list ("welcome"). The other enters itself in it and goes to say
-- hello to every account there.

local _, ns = ...
local Core = ns.Core
local AccountSync = Core.AccountSync
local Members = AccountSync.Members
local Messages = Core.Messages
local Meeting = AccountSync.Meeting

-- How linking stands (AccountSync.Linking)
AccountSync.LINKING = {
  WAITING = "waiting", -- this account's name isn't typed on the other one yet
  OFFLINE = "offline", -- no such character in the game now
  CHOOSE = "choose", -- the player picks which settings to start from, here (StartFrom)
  CHOOSE_THERE = "choose there", -- ...or on the other account
  JOINING = "joining",
  TWO_LINKS = "two links", -- both are linked to other accounts: unlink one first
  FAILED = "failed", -- the other account stopped answering halfway
  LINKED = "linked",
}
local ENDED, LINKING = AccountSync.ENDED, AccountSync.LINKING

-- The kinds of message
local LINK, HOST, WELCOME = "link", "host", "welcome"

-- The linking under way: { character, key, at = when it was typed, state, theirs = what the other account last said,
--   isTold = it has read what we said, tellNumber, isHosting = our welcome is on its way, isDone }
local linking

local function IsPartner(character)
  return linking ~= nil and not linking.isDone and linking.key == Messages.CharacterKey(character)
end

local function Finish(state)
  linking.state, linking.isDone = state, true
end

-- Whether the player typed this character's name to link it. Also once linking is over: it may still ask whether its
-- last message arrived.
---@param character string
---@return boolean
function AccountSync.IsTyped(character)
  return linking ~= nil and linking.key == Messages.CharacterKey(character)
end

-- A linked account was met on this character: the one being linked is in, also when its last answer got lost
---@param character string
function AccountSync.NoteMet(character)
  if IsPartner(character) then
    Finish(LINKING.LINKED)
  end
end

local Decide

--- Tells the other account how we stand. What we said before may be on its way still: only the last answer counts.
local function Tell()
  local this, link = linking, AccountSync.Saved()
  if link and link.leaving then
    link = nil
  end

  this.isTold, this.tellNumber = false, this.tellNumber + 1
  local number = this.tellNumber
  Messages.Send(this.character, LINK, {
    at = this.at,
    id = link and link.id,
    isLinked = AccountSync.IsLinked(),
    knowsYou = link ~= nil and Members.HasCharacter(link.members[link.id], this.character),
  }, function(ok, why)
    if linking ~= this or this.isDone or this.tellNumber ~= number then
      return
    end

    if ok then
      this.isTold = true
      Decide()
    elseif not this.theirs then
      this.state = why == Messages.OFFLINE and LINKING.OFFLINE or LINKING.WAITING
    else
      this.state = LINKING.FAILED
    end
  end)
end

--- Hands our list to the account that joins. With no link yet, this account starts one.
local function Host()
  local this, link = linking, AccountSync.Saved()
  if this.isHosting then
    return
  end

  if not link or link.leaving then
    Meeting.Forget()
    link = { id = Members.NewID(), key = Members.NewID(), keyAt = GetServerTime(), members = {}, removed = {} }
    Members.Add(link, link.id, Core.CharacterKey())
    Meeting.NoteOwnCharacters(link)
    AccountSync.Save(link)
  end

  local welcome = Members.ListOf(link)
  welcome.from, welcome.isNew = link.id, link.isNew
  this.isHosting, this.state = true, LINKING.JOINING
  Messages.Send(this.character, WELCOME, welcome, function(ok)
    if linking ~= this or this.isDone then
      return
    end

    this.isHosting = false
    if ok then
      Finish(LINKING.LINKED)
    else
      this.state = LINKING.FAILED
    end
  end)
end

-- Both have the same ID: one runs on a copy of the other's file. The copy is the one that has the other's character
-- among its own. When both have, or neither, it can't be told, and both links end.
local function SettleCopy(link, theirs)
  if theirs.knowsYou and not Members.HasCharacter(link.members[link.id], linking.character) then
    return
  end
  Meeting.End(ENDED.COPIED)
  Tell() -- (it goes on from there as an account with no link)
end

--- Once each knows how the other stands: what happens next
function Decide()
  local this, link = linking, AccountSync.Saved()
  local theirs = this.theirs
  if not theirs or not this.isTold or this.isHosting then
    return
  end

  if link and link.leaving then
    link = nil
  end

  if link and theirs.id == link.id then
    return SettleCopy(link, theirs)
  end

  local isLinked = AccountSync.IsLinked()
  if isLinked and theirs.isLinked then
    if not link.members[theirs.id] then
      return Finish(LINKING.TWO_LINKS)
    end

    Finish(LINKING.LINKED) -- (to each other, already. The player typed both names: this is that account, so it gets our
    -- list, whatever character and key it came with.)
    Meeting.Meet(link, theirs.id, this.character)
    Meeting.SendList(link, theirs.id, this.character)
  elseif isLinked then
    Host()
  elseif theirs.isLinked then
    this.state = LINKING.JOINING
  else
    local mine, other = Messages.CharacterKey(Core.CharacterKey()), this.key
    local isLast = this.at > theirs.at or (this.at == theirs.at and mine > other)
    this.state = isLast and LINKING.CHOOSE or LINKING.CHOOSE_THERE
  end
end

local function OnLink(data, character)
  if
    AccountSync.IsTyped(character)
    and linking.isDone
    and linking.theirs
    and type(data) == "table"
    and data.at == linking.theirs.at
  then
    return true -- (said again, and we were done with it already)
  end

  if
    not IsPartner(character)
    or type(data) ~= "table"
    or type(data.at) ~= "number"
    or (data.id ~= nil and not Members.IsID(data.id))
  then
    return
  end

  linking.character = character -- (the way the game spells it, whatever was typed)
  local before = linking.theirs
  linking.theirs = { at = data.at, id = data.id, isLinked = data.isLinked == true, knowsYou = data.knowsYou == true }
  local isFirst, isTypedAgain = not before, before ~= nil and before.at ~= data.at
  -- (the first word from there: what we said before it listened is lost. Typed again: it has to hear from us again.)
  if isTypedAgain or (isFirst and not linking.isTold) then
    Tell()
  else
    Decide()
  end

  return true
end

local function OnHost(_, character)
  if not IsPartner(character) or not linking.theirs or AccountSync.IsLinked() then
    return
  end
  Host()
  return true
end

-- The other account's list: we enter it as a new account. Of an older link of ours only the unlinked accounts are kept:
-- they stay out.
local function OnWelcome(data, character)
  if not IsPartner(character) or AccountSync.IsLinked() then
    return
  end

  local link = Members.Read(data) -- (the list, and from here on the link)
  if not link or not Members.IsID(data.from) or not link.members[data.from] then
    return
  end

  local old = AccountSync.Saved()
  AccountSync.StopWatching()
  Meeting.Forget()
  -- (let in by one that is new itself, its settings still count for less than that one's)
  local hostNew = type(data.isNew) == "number" and data.isNew or 0
  link.id, link.isNew = Members.NewID(), math.max(1, math.min(math.floor(hostNew) + 1, AccountSync.Settings.MOST_NEW))
  Members.Add(link, link.id, Core.CharacterKey(), data.from)
  if old then
    for id, removedAt in pairs(type(old.removed) == "table" and old.removed or {}) do
      link.removed[id] = math.min(link.removed[id] or removedAt, removedAt)
    end

    link.removed[old.id] = GetServerTime() -- (ours, from before: it may be in this list still)
  end

  Members.Settle(link)
  Meeting.NoteOwnCharacters(link)
  AccountSync.Save(link)
  Finish(LINKING.LINKED)
  Meeting.ListChanged(link)
  return true
end

Messages.Read(LINK, OnLink)
Messages.Read(HOST, OnHost)
Messages.Read(WELCOME, OnWelcome)

--- Spell a typed name the way the game does: a capital on each part, the realm behind it as typed
local function SpellName(typed)
  local name, realm = typed:match("^([^%-]*)(.*)$")

  name = name:gsub("%S+", function(part)
    return part:sub(1, 1):upper() .. part:sub(2):lower()
  end)

  return name .. realm
end

-- Links this account to the one this character is logged in on. The same has to be done over there, with this
-- character's name; either can come first. AccountSync.Linking says how it goes. Returns false for a name that can't
-- be one.
---@param character string its full name
---@return boolean
function AccountSync.LinkTo(character)
  character = strtrim(character)
  if character == "" or Meeting.IsSame(character, Core.CharacterKey()) then
    return false
  end

  linking = {
    character = SpellName(character),
    key = Messages.CharacterKey(character),
    at = GetServerTime(),
    state = LINKING.WAITING,
    tellNumber = 0,
  }
  Meeting.Listen()
  Tell()
  return true
end

-- The player's pick when neither account was linked (the state is CHOOSE): mine = every account starts from this one's
-- settings, else from the other one's
---@param mine boolean
function AccountSync.StartFrom(mine)
  if not linking or linking.state ~= LINKING.CHOOSE then
    return
  end

  if mine then
    return Host()
  end

  local this = linking
  this.state = LINKING.JOINING
  Messages.Send(this.character, HOST, true, function(ok)
    if not ok and linking == this and not this.isDone then
      this.state = LINKING.FAILED
    end
  end)
end

--- Stops linking (a link already made stays)
function AccountSync.StopLinking()
  linking = nil
end

-- How linking stands: the character typed and one of AccountSync.LINKING, or nil when nothing was typed
---@return string|nil character
---@return string|nil state
function AccountSync.Linking()
  if linking then
    return linking.character, linking.state
  end
end
