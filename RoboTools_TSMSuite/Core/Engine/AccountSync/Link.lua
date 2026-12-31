--[[
  Linking a player's WoW accounts. What linked accounts do from then on is Meet.lua's.

  The player types the name of a character logged in on the other account, once on each side (LinkTo). Only then does
  either listen to the other. Each says how it stands ("link"), and then:
    one of them is linked already: the other joins it, and with it every account in that link
    neither is: the player picks whose settings to start from, on the side that typed last (StartFrom). Picking the
      other side's sends it a "host"
    both are, and not to each other: nothing happens until one is unlinked
  The one that is linked, or was picked, sends its list ("welcome"). The other enters itself and greets everyone in it
]]

local _, ns = ...
local Core = ns.Core
local AccountSync = Core.AccountSync
local Members = AccountSync.Members
local Messages = Core.Messages
local Meeting = AccountSync.Meeting

-- How linking stands (AccountSync.GetLinking)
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

--[[
  The linking under way: { character, key, at = when it was typed, state, theirs = what the other account last said,
  isTold = it has read what we said, tellNumber, isHosting = our welcome is on its way, isDone }
]]
local linking

--- Check whether a character is the one being linked, and linking isn't over
local function IsPartner(character)
  return linking ~= nil and not linking.isDone and linking.key == Messages.GetCharacterKey(character)
end

local function FinishLinking(state)
  linking.state, linking.isDone = state, true
end

--- Get the saved link, unless there is none or this account is leaving it
local function FindStayingLink()
  local link = AccountSync.GetSavedLink()
  if link and link.leaving then
    return nil
  end

  return link
end

--- Check whether the player typed this character's name to link it
---@param character string
---@return boolean
function AccountSync.IsTyped(character)
  -- Also once linking is over: it may still ask whether its last message arrived
  return linking ~= nil and linking.key == Messages.GetCharacterKey(character)
end

--- Finish linking when this character is met as a linked account, also when its last answer got lost
---@param character string
function AccountSync.NoteMet(character)
  if IsPartner(character) then
    FinishLinking(LINKING.LINKED)
  end
end

local DecideNextStep

--- Tell the other account how we stand
local function SendOwnState()
  local attempt, link = linking, FindStayingLink()
  attempt.isTold, attempt.tellNumber = false, attempt.tellNumber + 1
  local number = attempt.tellNumber

  Messages.Send(attempt.character, LINK, {
    at = attempt.at,
    id = link and link.id,
    isLinked = AccountSync.IsLinked(),
    knowsYou = link ~= nil and Members.HasCharacter(link.members[link.id], attempt.character),
  }, function(ok, reason)
    -- What we said before may still be on its way: only the answer to the last one counts
    if linking ~= attempt or attempt.isDone or attempt.tellNumber ~= number then
      return
    end

    if ok then
      attempt.isTold = true
      DecideNextStep()
    elseif attempt.theirs then
      attempt.state = LINKING.FAILED
    elseif reason == Messages.OFFLINE then
      attempt.state = LINKING.OFFLINE
    else
      attempt.state = LINKING.WAITING
    end
  end)
end

--- Send our list to the account that joins, starting a link when there is none yet
local function SendHostList()
  local attempt, link = linking, FindStayingLink()
  if attempt.isHosting then
    return
  end

  if not link then
    Meeting.Forget()
    link = { id = Members.NewID(), key = Members.NewID(), keyAt = GetServerTime(), members = {}, removed = {} }
    Members.Add(link, link.id, Core.GetOwnCharacterName())
    Meeting.NoteOwnCharacters(link)
    AccountSync.SaveLink(link)
  end

  if not AccountSync.IsLinked() then
    -- Everything starts from here, unshared TSM groups too. Its link can be an old one, with all the others unlinked
    link.startsGroups, link.takesGroups = Core.SharedGroups.GetSaved() == nil or nil, nil
  end

  local welcome = Members.GetList(link)
  welcome.from, welcome.isNew = link.id, link.isNew
  attempt.isHosting, attempt.state = true, LINKING.JOINING
  Messages.Send(attempt.character, WELCOME, welcome, function(ok)
    if linking ~= attempt or attempt.isDone then
      return
    end

    attempt.isHosting = false
    if ok then
      FinishLinking(LINKING.LINKED)
    else
      attempt.state = LINKING.FAILED
    end
  end)
end

--- Settle two accounts with the same ID: one runs on a copy of the other's file
local function SettleCopy(link, theirState)
  -- The copy has the other's character among its own. When both have, or neither, it can't be told, and both links end
  if theirState.knowsYou and not Members.HasCharacter(link.members[link.id], linking.character) then
    return
  end

  Meeting.End(ENDED.COPIED)
  SendOwnState() -- it goes on from there as an account with no link
end

--- Decide what happens next, once each knows how the other stands
function DecideNextStep()
  local attempt = linking
  local theirState = attempt.theirs
  if not theirState or not attempt.isTold or attempt.isHosting then
    return
  end

  local link = FindStayingLink()
  if link and theirState.id == link.id then
    return SettleCopy(link, theirState)
  end

  local isLinked = AccountSync.IsLinked()
  if isLinked and theirState.isLinked then
    if not link.members[theirState.id] then
      return FinishLinking(LINKING.TWO_LINKS)
    end

    -- Linked to each other already. The player typed both names, so it gets our list whatever its character and key are
    FinishLinking(LINKING.LINKED)
    Meeting.MeetAccount(link, theirState.id, attempt.character)
    Meeting.SendList(link, theirState.id, attempt.character)
  elseif isLinked then
    SendHostList()
  elseif theirState.isLinked then
    attempt.state = LINKING.JOINING
  else
    local ownKey, otherKey = Messages.GetCharacterKey(Core.GetOwnCharacterName()), attempt.key
    local isLast = attempt.at > theirState.at or (attempt.at == theirState.at and ownKey > otherKey)
    attempt.state = isLast and LINKING.CHOOSE or LINKING.CHOOSE_THERE
  end
end

--- Check whether the other account says again what we were already done with
local function IsSaidAgain(message, character)
  return AccountSync.IsTyped(character)
    and linking.isDone
    and linking.theirs
    and type(message) == "table"
    and message.at == linking.theirs.at
end

--- Take how the account being linked says it stands
local function OnLink(message, character)
  if IsSaidAgain(message, character) then
    return true
  end

  if
    not IsPartner(character)
    or type(message) ~= "table"
    or type(message.at) ~= "number"
    or (message.id ~= nil and not Members.IsID(message.id))
  then
    return
  end

  linking.character = character -- the way the game spells it, whatever was typed
  local saidBefore = linking.theirs
  linking.theirs =
    { at = message.at, id = message.id, isLinked = message.isLinked == true, knowsYou = message.knowsYou == true }

  local isFirst, isTypedAgain = not saidBefore, saidBefore ~= nil and saidBefore.at ~= message.at
  -- What we said before it listened is lost, and one that typed our name again has to hear from us again
  if isTypedAgain or (isFirst and not linking.isTold) then
    SendOwnState()
  else
    DecideNextStep()
  end

  return true
end

--- Send our list, when the other account picked our settings to start from
local function OnHost(_, character)
  if not IsPartner(character) or not linking.theirs or AccountSync.IsLinked() then
    return
  end

  SendHostList()
  return true
end

--- Keep an older link's unlinked accounts, so they stay out
local function KeepUnlinked(link, oldLink)
  for id, removedAt in pairs(type(oldLink.removed) == "table" and oldLink.removed or {}) do
    link.removed[id] = math.min(link.removed[id] or removedAt, removedAt)
  end

  link.removed[oldLink.id] = GetServerTime() -- ours from before: it may still be in this list
end

--- Enter this account in the other one's list
local function OnWelcome(message, character)
  if not IsPartner(character) or AccountSync.IsLinked() then
    return
  end

  local link = Members.Read(message) -- the list, and from here on the link
  if not link or not Members.IsID(message.from) or not link.members[message.from] then
    return
  end

  local oldLink = AccountSync.GetSavedLink()
  AccountSync.StopWatching()
  Meeting.Forget()

  -- Let in by one that is new itself, our settings count for even less than that one's
  local hostNewLevel = type(message.isNew) == "number" and message.isNew or 0
  link.id = Members.NewID()
  link.isNew = math.max(1, math.min(math.floor(hostNewLevel) + 1, AccountSync.Settings.MOST_NEW))
  link.takesGroups = true -- it's asked for the others' groups, also when it shared its own before
  Members.Add(link, link.id, Core.GetOwnCharacterName(), message.from)
  if oldLink then
    KeepUnlinked(link, oldLink)
  end

  Members.Settle(link)
  Meeting.NoteOwnCharacters(link)
  AccountSync.SaveLink(link)
  FinishLinking(LINKING.LINKED)
  Meeting.OnListChanged(link)
  return true
end

Messages.SetReader(LINK, OnLink)
Messages.SetReader(HOST, OnHost)
Messages.SetReader(WELCOME, OnWelcome)

--- Spell a typed name the way the game does: a capital on each part, the realm behind it as typed
local function SpellName(typedName)
  local name, realm = typedName:match("^([^%-]*)(.*)$")

  name = name:gsub("%S+", function(part)
    return part:sub(1, 1):upper() .. part:sub(2):lower()
  end)

  return name .. realm
end

--- Start linking to the account this character is on, or return false for a name that can't be one. Both sides type
---@param character string its full name
---@return boolean
function AccountSync.LinkTo(character)
  character = strtrim(character)
  if character == "" or Meeting.IsSameCharacter(character, Core.GetOwnCharacterName()) then
    return false
  end

  linking = {
    character = SpellName(character),
    key = Messages.GetCharacterKey(character),
    at = GetServerTime(),
    state = LINKING.WAITING,
    tellNumber = 0,
  }
  Meeting.Listen()
  SendOwnState()
  return true
end

--- Pick whose settings every account starts from in the CHOOSE state: this one's (keepOwnSettings) or the other's
---@param keepOwnSettings boolean
function AccountSync.StartFrom(keepOwnSettings)
  if not linking or linking.state ~= LINKING.CHOOSE then
    return
  end

  if keepOwnSettings then
    return SendHostList()
  end

  local attempt = linking
  attempt.state = LINKING.JOINING
  Messages.Send(attempt.character, HOST, true, function(ok)
    if not ok and linking == attempt and not attempt.isDone then
      attempt.state = LINKING.FAILED
    end
  end)
end

--- Stop linking. A link already made stays
function AccountSync.StopLinking()
  linking = nil
end

--- Get the character typed and how linking stands, or nil when nothing was typed
---@return string|nil character
---@return string|nil state
function AccountSync.GetLinking()
  if linking then
    return linking.character, linking.state
  end
end
