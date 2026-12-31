--[[
  Linked accounts telling each other their shared groups. What wins is SharedGroups.lua's, who is in the game is
  AccountSync/Meet.lua's, and what may come in Check.lua's. Only accounts with the same set of shared groups exchange
  any, and nothing is sent while all agree.

  groupGive: a change the player makes goes to every account we met, in the next frame
  Accounts that meet compare:
    groupState: one says which set it has and how that stands, in one short text. The same on the other one: it says so
      too, and that's all
    groupLots: else the other one answers with the sum of each lot (Lots.lua)
    groupHave: the first one sends the hash of each group and item in the lots that differ, a few lots at a time
    groupGive: the other one gives its own of what differs and asks for the first one's, which come in a give too
  Both sides send what they had before this, also what lost: Cancel goes back to it on the other side (MergeArrived)
  An account that took something compares with the others a little later, so a change passes on through any that has it
  Each give stands on its own. One that stops halfway only costs what didn't arrive: the rest agrees at the next meeting

  Joining: a new one asks one account that has all of them. It says how it stands and gets the rest, and gives only what
  it got from another one before. It shows them once both stand the same, however many logins that takes
]]

local _, ns = ...
local Core = ns.Core
local AccountSync, Messages, SharedGroups = Core.AccountSync, Core.Messages, Core.SharedGroups
local Lots = SharedGroups.Lots
local Meeting, Sharing = AccountSync.Meeting, AccountSync.Sharing

local Crossing = {}
SharedGroups.Crossing = Crossing

local OWNER = Messages.OWNER -- what an error here is logged under
local MEET_SECONDS = 1 -- after meeting an account, until we compare
local PASS_ON_SECONDS = 5 -- after taking something, until we compare with the others: they mostly have it by then
local ASKED_SECONDS = 60 -- how long an exchange may be silent before we start another
local BUSY_SECONDS = 1 -- between two looks whether the player is still in the middle of something
local PIECE_LENGTH = 8000 -- bytes of groups and items in one message, about. Packed it's a handful of whispers
local GROUP_LENGTH = 300 -- bytes one group takes, about
-- Items in one message: taking them costs a frame's time, but one that joins takes them bit by bit (TAKE_ITEMS a frame)
local PIECE_ITEMS, JOIN_PIECE_ITEMS, TAKE_ITEMS = 100, 600, 50
local ITEM_SEPARATOR = "," -- between items on their way
local HAVE_KEYS = 200 -- hashes in one "have", about: a frame has time for no more

-- The kinds of message
local STATE, LOTS, HAVE, GIVE = "groupState", "groupLots", "groupHave", "groupGive"

local SESSION = math.random(1, 2 ^ 16) -- tells the others that we start over after a reload

--[[
  This session's, by account ID: { set, state, isJoining, session, groups, items = how many it has, saidAt = the
  number of when it said so }. No set: its shared groups are off. No saidAt: we haven't heard
]]
local heardAccounts = {}
local askedAt = {} -- when we asked it how it stands, until it answers
local activeAt = {} -- when we last asked it that, or something of the exchange after it came
local comparedStates = {} -- our state and its state when we last heard that they still differ
local lotsToSend = {} -- the lots it still has to hear our hashes of: { name, ... }
local sendingHaves = {} -- the "have" on its way to it
--[[
  What it still has to get, as it was then: { groups = { [ID] = group }, items = { [key] = text }, ... }, and
  itemsByText = { [text] = { key, ... } }, so the items that say the same go in one message and pack well
]]
local owedEntries = {}
local wantedKeys = {} -- what we still have to ask it for: { groups = { [ID] = true }, items = { [key] = true }, ... }
local sendingGives = {} -- the "give" on its way to it

local waitingParts = {} -- what came while the player was busy, in order: { { id, part }, ... }
local isTakePlanned = false -- a look whether the player is still busy is on its way
local changedKeys -- what the player changed since the last push, as in wantedKeys. nil: nothing
local isTaking = false -- what changes in the tree now came from another account
local giverID -- the account we join from
local refusingAccounts = {} -- [account ID] = true: it couldn't read how we stand, so its RoboTools is older
local lastSaid = 0 -- the number of the last thing we said of how we stand
local comparison -- plans when we next compare

--- Forget what goes on with an account
local function ForgetExchange(id)
  askedAt[id], activeAt[id], comparedStates[id], lotsToSend[id], sendingHaves[id] = nil, nil, nil, nil, nil
  owedEntries[id], wantedKeys[id], sendingGives[id] = nil, nil, nil
end

--- Forget what goes on with all of them
local function ForgetExchanges()
  askedAt, activeAt, comparedStates, lotsToSend, sendingHaves = {}, {}, {}, {}, {}
  owedEntries, wantedKeys, sendingGives = {}, {}, {}
  waitingParts, changedKeys, giverID = {}, nil, nil
  comparison.Cancel()
end

--- Get the link and the shared groups, the groups under this account's ID in the link. nil while either isn't there
local function GetShared()
  local link = AccountSync.IsLinked() and AccountSync.GetSavedLink()
  if not link or not SharedGroups.GetSaved() then
    return nil
  end

  SharedGroups.UseLinkAccount(link)
  local saved = SharedGroups.GetSaved()
  if saved then
    return link, saved
  end
end

--- Run callback(link, saved) once the lots are worked out, unless the link or the shared groups ended by then
local function RunWithLots(callback)
  local link, saved = GetShared()
  if not saved then
    return
  end

  Lots.Follow(saved.tree, function()
    local linkNow, savedNow = GetShared()
    if savedNow == saved and linkNow == link then
      callback(link, saved)
    end
  end)
end

--- Note that an exchange with an account goes on
local function NoteActive(id)
  activeAt[id] = Core.GetNow()
end

--- Check whether a time kept for an account isn't long ago
local function IsRecent(times, id)
  return times[id] ~= nil and Core.GetNow() - times[id] < ASKED_SECONDS
end

local function IsActive(id)
  return IsRecent(activeAt, id)
end

--- Send something to an account. When it doesn't get there the exchange is over, and starts again when we meet
local function Send(link, id, kind, message, onRead)
  Sharing.Send(link, id, kind, message, function(isRead, reason)
    if kind == STATE then
      refusingAccounts[id] = not isRead and reason == Core.Messages.REFUSED or nil
    end

    if not isRead then
      ForgetExchange(id)
      local saved = SharedGroups.GetSaved()
      if saved and saved.joining then
        comparison.Plan(PASS_ON_SECONDS)
      end

      return
    end

    if onRead then
      onRead()
    end
  end)
end

--- How we stand

local offerListeners = Core.Listeners.NewList("TSM groups", "offering your other account's groups")
local offeredSet -- the set the listeners were told of last

--- Add which shared groups this account has and how they stand to a message
local function AddState(saved, message)
  -- Two messages can arrive in either order: the higher number is the later one, after a new login too
  lastSaid = math.max(lastSaid + 1, GetServerTime() * 1000)
  message.saidAt, message.session = lastSaid, SESSION
  if saved then
    message.set, message.isJoining = saved.set, saved.joining
    message.state = Lots.IsReady(saved.tree) and Lots.GetState() or nil
  end

  return message
end

--- Say how this account stands. isAnswer = the other side doesn't have to say anything back
local function SendState(link, saved, id, isAnswer)
  if not isAnswer then
    NoteActive(id)
    askedAt[id] = Core.GetNow()
  end

  local message = AddState(saved, { isAnswer = isAnswer })
  -- One that can take them is told how many there are, for its question
  if saved and not saved.joining and (heardAccounts[id] or {}).set ~= saved.set then
    message.groups, message.items = SharedGroups.CountShown(saved)
  end

  Send(link, id, STATE, message)
end

--- Note how an account says it stands
local function NoteHeard(id, message)
  local heardAccount = heardAccounts[id] or {}
  heardAccounts[id] = heardAccount
  -- Else it has said something newer since
  if type(message.saidAt) == "number" and message.saidAt >= (heardAccount.saidAt or 0) then
    -- It was reloaded, so it knows nothing of what was going on
    if heardAccount.saidAt and message.session ~= heardAccount.session then
      ForgetExchange(id)
    end

    heardAccount.session = message.session
    heardAccount.saidAt, heardAccount.set, heardAccount.state = message.saidAt, message.set, message.state
    heardAccount.isJoining = message.isJoining == true
    heardAccount.groups = tonumber(message.groups) or heardAccount.groups
    heardAccount.items = tonumber(message.items) or heardAccount.items
  end
end

--- Check whether an account has the same shared groups as this one
local function HasSameSet(saved, id)
  return heardAccounts[id] ~= nil and heardAccounts[id].set == saved.set
end

--- Check whether an account said that it has other shared groups than these, or none
local function HasOtherSet(saved, id)
  return heardAccounts[id] ~= nil and heardAccounts[id].saidAt ~= nil and heardAccounts[id].set ~= saved.set
end

--- List the linked accounts in the game, in the same order each time
local function ListMetAccounts(link)
  local ids = {}
  for id in pairs(Meeting.GetMetCharacters()) do
    if link.members[id] then
      ids[#ids + 1] = id
    end
  end

  table.sort(ids)
  return ids
end

--- Check whether an account in the game has all of a set
local function CanGive(id, set)
  local heardAccount = heardAccounts[id]
  return heardAccount ~= nil and heardAccount.set == set and not heardAccount.isJoining
end

--- Find the account to join from: the one we asked before while it's there, so only one sends them
local function FindGiver(link, saved)
  if giverID and link.members[giverID] and Meeting.GetMetCharacter(giverID) and CanGive(giverID, saved.set) then
    return giverID
  end

  giverID = nil
  for _, id in ipairs(ListMetAccounts(link)) do
    if CanGive(id, saved.set) then
      giverID = id
      break
    end
  end

  return giverID
end

--- Find a set of shared groups to join, of an account in the game that has all of it. Not the one we have
---@return string|nil set
---@return string|nil id the account's
function Crossing.FindSet()
  local link, saved = AccountSync.IsLinked() and AccountSync.GetSavedLink(), SharedGroups.GetSaved()
  for _, id in ipairs(link and ListMetAccounts(link) or {}) do
    local set = heardAccounts[id] and heardAccounts[id].set
    if set and CanGive(id, set) and not (saved and saved.profile and saved.set == set) then
      return set, id
    end
  end
end

--- Check whether the account we join from is in the game
---@return boolean
function Crossing.HasGiver()
  local link, saved = GetShared()
  return saved ~= nil and FindGiver(link, saved) ~= nil
end

--[[
  Get the groups another account has for this one to take, or nil: { set, character, groups, items, isOther }
  isOther: both share their own, so they never become the same by themselves. Each side can take the other's then
  The account whose settings were kept at the link is offered none before it shares its own
]]
---@return table|nil offer
function SharedGroups.GetOffer()
  local saved, link = SharedGroups.GetSaved(), AccountSync.GetSavedLink()
  if link and link.startsGroups then
    return nil
  end

  local set, id = Crossing.FindSet()
  if set then
    local heardAccount = heardAccounts[id]
    return {
      set = set,
      character = Meeting.GetMetCharacter(id),
      groups = heardAccount.groups or 0,
      items = heardAccount.items or 0,
      isOther = saved ~= nil and saved.profile ~= nil and not link.takesGroups,
    }
  end
end

--- Run callback(offer) once when there are groups to take (SharedGroups.GetOffer)
---@param callback fun(offer: table)
function SharedGroups.OnOffered(callback)
  offerListeners.Add(callback)
end

--- Tell the listeners about a set that can be taken, once
local function TellOffer()
  local saved, offer = SharedGroups.GetSaved(), SharedGroups.GetOffer()
  if offer and offer.set ~= offeredSet and not (saved and saved.joining) then
    offeredSet = offer.set
    offerListeners.Tell(offer)
  end
end

--- Ask the account we join from for what is missing, again when it has gone silent
local function AskGiver(link, saved)
  local id = FindGiver(link, saved)
  if id and not IsActive(id) then
    SendState(link, saved, id)
  end

  comparison.Plan(ASKED_SECONDS)
end

--- Ask the accounts we haven't heard how they stand, while ours are off: there can be some to join
local function AskOthers()
  local link = AccountSync.IsLinked() and AccountSync.GetSavedLink()
  for _, id in ipairs(link and ListMetAccounts(link) or {}) do
    if not heardAccounts[id] then
      SendState(link, nil, id)
    end
  end
end

--- Compare with every account we met that, as far as we know, stands differently
local function CompareWithAll()
  if not SharedGroups.GetSaved() then
    return AskOthers()
  end

  RunWithLots(function(link, saved)
    if saved.joining then
      return AskGiver(link, saved)
    end

    local state, isAnyActive = Lots.GetState(), false
    for _, id in ipairs(ListMetAccounts(link)) do
      local isSame = HasSameSet(saved, id) and heardAccounts[id].state == state
      if isSame or HasOtherSet(saved, id) then
        -- Nothing to compare
      elseif IsActive(id) then
        isAnyActive = true
      else
        SendState(link, saved, id)
      end
    end

    -- One that is in the middle of an exchange is asked once that is over
    if isAnyActive then
      comparison.Plan(PASS_ON_SECONDS)
    end
  end)
end

comparison = Sharing.NewDelay("comparing groups with your other account", CompareWithAll)

--- Giving

--- Get lists[id], made when it isn't there yet
local function EnsureList(lists, id)
  lists[id] = lists[id] or SharedGroups.NewPart()
  return lists[id]
end

--- Note that an account has to get a group or item as it is now. Once noted it stays so, unless the player changed it
local function AddOwed(saved, id, kind, key, isChanged)
  local entry = saved.tree[kind][key]
  if not entry then
    return
  end

  local owed = EnsureList(owedEntries, id)
  if not isChanged and owed[kind][key] then
    return
  end

  owed[kind][key] = kind == "groups" and Core.Copy(entry) or entry
  if kind == "items" then
    owed.itemsByText = owed.itemsByText or {}
    owed.itemsByText[entry] = owed.itemsByText[entry] or {}
    table.insert(owed.itemsByText[entry], key)
  end
end

--[[
  Take owed items off a list until a message is full, as { [text] = "item,item,..." }. Returns them, how long they are,
  and whether that was all
]]
local function TakeItems(owed, length, maxItems)
  local itemLists, itemCount = {}, 0
  for text, keys in pairs(owed.itemsByText or {}) do
    local taken = {}
    while #keys > 0 and length < PIECE_LENGTH and itemCount < maxItems do
      local key = table.remove(keys)
      -- Else the player changed it since, and it's under its new text
      if owed.items[key] == text then
        taken[#taken + 1], owed.items[key] = key, nil
        length, itemCount = length + #key, itemCount + 1
      end
    end

    if #taken > 0 then
      itemLists[text], length = table.concat(taken, ITEM_SEPARATOR), length + #text
    end

    if #keys > 0 then
      return itemLists, length, false
    end

    owed.itemsByText[text] = nil
  end

  return itemLists, length, true
end

--- Take entries off a list until a message is full. Returns them, how long they are, and whether that was all
local function TakePiece(list, length)
  local piece = SharedGroups.NewPart()
  for _, kind in ipairs(SharedGroups.KINDS) do
    for key, entry in pairs(kind == "items" and list.itemsByText and {} or list[kind]) do
      if length >= PIECE_LENGTH then
        return piece, length, false
      end

      piece[kind][key], list[kind][key] = entry, nil
      length = length + #key
      if type(entry) == "table" then
        length = length + GROUP_LENGTH
      elseif type(entry) == "string" then
        length = length + #entry
      end
    end
  end

  return piece, length, true
end

--[[
  Ask an account for what we want and send it what it still has to get, one message after the other. The asking goes
  first: once it took ours, it has lost its own that ours won over, and Cancel here goes back to those
]]
local function Give(link, id)
  local saved = SharedGroups.GetSaved()
  if sendingGives[id] or not saved then
    return
  end

  local owed, wanted, length, isAll = owedEntries[id], wantedKeys[id], 0, true
  local message, wantedPart = SharedGroups.NewPart(), nil
  if wanted then
    wantedPart, length, isAll = TakePiece(wanted, length)
    wantedKeys[id] = not isAll and wanted or nil
  end

  if owed and isAll then
    message, length, isAll = TakePiece(owed, length)
    if isAll then
      local isJoining = heardAccounts[id] and heardAccounts[id].isJoining
      message.itemLists, length, isAll = TakeItems(owed, length, isJoining and JOIN_PIECE_ITEMS or PIECE_ITEMS)
    end

    owedEntries[id] = not isAll and owed or nil
  end

  if length == 0 then
    return
  end

  local thisSend = {}
  sendingGives[id], message.wanted = thisSend, wantedPart
  message.isMore = owedEntries[id] ~= nil or wantedKeys[id] ~= nil
  Send(link, id, GIVE, AddState(saved, message), function()
    if sendingGives[id] == thisSend then
      sendingGives[id] = nil
      Give(link, id)
    end
  end)
end

--- Give every account we met with the same shared groups what the player changed
local function PushChanges()
  local keys = changedKeys
  changedKeys = nil
  local link, saved = GetShared()
  if not saved or not keys then
    return
  end

  for _, id in ipairs(ListMetAccounts(link)) do
    if HasSameSet(saved, id) then
      for kind, kindKeys in pairs(keys) do
        for key in pairs(kindKeys) do AddOwed(saved, id, kind, key, true) end
      end

      Give(link, id)
    end
  end
end

SharedGroups.WatchSets(function(tree, kind, key)
  Lots.NoteChange(tree, kind, key)
  SharedGroups.ForgetWaiting()
  local saved = SharedGroups.GetSaved()
  if isTaking or not saved or saved.tree ~= tree then
    return
  end

  if not changedKeys then
    changedKeys = SharedGroups.NewPart()
    C_Timer.After(0, Core.Guard(OWNER, "sending your group changes to your other account", PushChanges))
  end

  changedKeys[kind][key] = true
end)

--- Taking

--- Run callback(...), which puts something of another account in the tree, so none of it counts as the player's change
local function RunTaking(callback, ...)
  isTaking = true
  local isChanged = Core.RunSafely(OWNER, "taking the groups from your other account", callback, ...)
  isTaking = false
  return isChanged
end

local PlanTake

--- Show the groups we joined once we have all of them, and the player isn't in the middle of something
local function TryFinishJoin(link, saved)
  local id = FindGiver(link, saved)
  if not id or not Lots.IsReady(saved.tree) or heardAccounts[id].state ~= Lots.GetState() then
    return
  end

  if AccountSync.IsPlayerBusy() then
    return PlanTake()
  end

  SharedGroups.FinishJoin()
  -- The others have to hear that we have all of them now
  for _, metID in ipairs(ListMetAccounts(link)) do
    SendState(link, saved, metID, true)
  end
  comparison.Plan(PASS_ON_SECONDS)
end

--- Merge parts of trees that came in, and show it once for all of them. isLeaving = the game logs out
local function TakeParts(saved, parts, isLeaving)
  local viewBefore, isChanged = SharedGroups.GetView(), false
  for _, part in ipairs(parts) do
    isChanged = RunTaking(SharedGroups.MergeArrived, part) or isChanged
  end

  if not isChanged then
    return
  end

  if not saved.joining then
    SharedGroups.TellArrived(viewBefore, isLeaving)
  end

  comparison.Plan(PASS_ON_SECONDS)
end

--- Take what came while the player was busy. isLeaving = the game logs out
local function TakeWaiting(isLeaving)
  local link, saved = GetShared()
  local arrivedParts, parts = waitingParts, {}
  waitingParts = {}
  if not saved then
    return
  end

  for _, arrived in ipairs(arrivedParts) do
    -- Else it was unlinked meanwhile. Another one can be too, so its changes are looked at again
    if link.members[arrived.id] then
      parts[#parts + 1] = SharedGroups.ReadPart(link, arrived.part)
    end
  end

  TakeParts(saved, parts, isLeaving)
  if saved.joining and not isLeaving then
    TryFinishJoin(link, saved)
  end
end

--- Look again in a second whether the player is still busy
function PlanTake()
  if isTakePlanned then
    return
  end

  isTakePlanned = true
  C_Timer.After(
    BUSY_SECONDS,
    Core.Guard(OWNER, "taking the groups from your other account", function()
      isTakePlanned = false
      if AccountSync.IsPlayerBusy() then
        return PlanTake()
      end

      TakeWaiting()
    end)
  )
end

--- Take what came while the player was busy, though they still are
function Crossing.TakeNow()
  if #waitingParts > 0 then
    TakeWaiting()
  end
end

Core.RegisterEvent(Crossing, "PLAYER_LOGOUT", function()
  if #waitingParts > 0 then
    TakeWaiting(true)
  end
end, "saving the groups from your other account")

--- What the others say

--- Check whether what an account asks for is a list of keys
local function IsKeyList(list)
  if type(list) ~= "table" then
    return false
  end

  for _, kind in ipairs(SharedGroups.KINDS) do
    if type(list[kind]) ~= "table" then
      return false
    end

    for key in pairs(list[kind]) do
      if type(key) ~= "string" then
        return false
      end
    end
  end

  return true
end

--[[
  Compare once more when an account's answer says that we still differ: something changed on the way. Never twice at the
  same two states, or a group that one of us can't take would keep us asking
]]
local function CompareAgain(id)
  local states = tostring(heardAccounts[id].state) .. Lots.GetState()
  if heardAccounts[id].state ~= Lots.GetState() and comparedStates[id] ~= states then
    comparedStates[id] = states
    comparison.Plan(PASS_ON_SECONDS)
  end
end

--- Check whether every other linked account said that it hasn't got the groups we are joining
local function HasNobodySet(link, saved)
  for id in pairs(link.members) do
    if id ~= link.id and not HasOtherSet(saved, id) then
      return false
    end
  end

  return true
end

--- Go on without an account that turned out not to have the groups we are joining. giverBefore: who we got them from
local function JoinWithout(link, saved, id, giverBefore)
  if FindGiver(link, saved) then
    comparison.Plan(PASS_ON_SECONDS)
  elseif id == giverBefore or HasNobodySet(link, saved) then
    SharedGroups.Stop()
  end
end

--- Take how an account says it stands, and start comparing when we differ
local function OnState(link, id, message)
  if (message.set ~= nil and not AccountSync.Members.IsID(message.set)) or type(message.saidAt) ~= "number" then
    return
  end

  local giverBefore = giverID
  NoteHeard(id, message)
  if message.isAnswer then
    askedAt[id], activeAt[id] = nil, nil
  end

  local saved = SharedGroups.GetSaved()
  if not saved or not HasSameSet(saved, id) then
    -- It has to hear that ours are others, or off
    if not message.isAnswer then
      SendState(link, saved, id, true)
    end

    if saved and saved.joining then
      JoinWithout(link, saved, id, giverBefore)
    end

    TellOffer()
    return true
  end

  RunWithLots(function(_, savedNow)
    if savedNow.joining then
      TryFinishJoin(link, savedNow)
      -- Only the one we ask counts, and it answers with its lots once we say how we stand
      if savedNow.joining and not message.isAnswer and FindGiver(link, savedNow) == id and not IsActive(id) then
        SendState(link, savedNow, id)
      end

      return
    end

    if message.isAnswer then
      return CompareAgain(id)
    end

    if message.state == Lots.GetState() then
      return SendState(link, savedNow, id, true)
    end

    -- Both asked at once: the account with the lower ID is answered, and the other one's question is the same
    if IsRecent(askedAt, id) and link.id < id and not message.isJoining then
      return comparison.Plan(ASKED_SECONDS)
    end

    NoteActive(id)
    Send(link, id, LOTS, { set = savedNow.set, sums = Lots.GetSums() })
  end)

  return true
end

--- Send our hashes of the lots that differ, a few at a time
local function SendHaves(link, saved, id)
  local names = lotsToSend[id]
  if not names or sendingHaves[id] then
    return
  end

  local lots, keyCount = {}, 0
  while #names > 0 and keyCount < HAVE_KEYS do
    local name = table.remove(names)
    lots[name] = Lots.GetHashes(name)
    for _ in pairs(lots[name]) do keyCount = keyCount + 1 end
  end

  if #names == 0 then
    lotsToSend[id] = nil
  end

  local thisSend = {}
  sendingHaves[id] = thisSend
  Send(link, id, HAVE, { set = saved.set, lots = lots }, function()
    if sendingHaves[id] == thisSend then
      sendingHaves[id] = nil
      NoteActive(id)
      RunWithLots(function(_, savedNow) SendHaves(link, savedNow, id) end)
    end
  end)
end

--- Answer an account's sums with what we have in the lots that differ
local function OnLots(link, id, message)
  if type(message.sums) ~= "table" then
    return
  end

  RunWithLots(function(_, saved)
    if message.set ~= saved.set then
      return
    end

    NoteActive(id)
    askedAt[id] = nil
    local names = Lots.ListDiffering(message.sums)
    if #names == 0 then
      -- It came to the same meanwhile
      return SendState(link, saved, id, true)
    end

    lotsToSend[id] = names
    SendHaves(link, saved, id)
  end)

  return true
end

--- Owe an account our own of what differs in one lot, and note what we want of it
local function CompareLot(saved, id, name, theirHashes)
  local kind, ownHashes = Lots.GetKind(name), Lots.GetHashes(name)
  for key, hash in pairs(ownHashes) do
    if theirHashes[key] ~= hash then
      AddOwed(saved, id, kind, key)
    end
  end

  for key, hash in pairs(theirHashes) do
    if ownHashes[key] ~= hash then
      EnsureList(wantedKeys, id)[kind][key] = true
    end
  end
end

--- Compare an account's hashes with ours, then give it our own of what differs and ask for its own
local function OnHave(link, id, message)
  if type(message.lots) ~= "table" then
    return
  end

  for name, theirHashes in pairs(message.lots) do
    if not Lots.GetKind(name) or type(theirHashes) ~= "table" then
      return
    end

    for key in pairs(theirHashes) do
      if type(key) ~= "string" then
        return
      end
    end
  end

  RunWithLots(function(_, saved)
    if message.set ~= saved.set or saved.joining then
      return
    end

    NoteActive(id)
    for name, theirHashes in pairs(message.lots) do
      CompareLot(saved, id, name, theirHashes)
    end

    if owedEntries[id] or wantedKeys[id] then
      Give(link, id)
    else
      SendState(link, saved, id, true)
    end
  end)

  return true
end

--- Put the items of a give back in its part, as { [item] = text }. Returns whether they are what they should be
local function ReadItemLists(message)
  local itemLists = message.itemLists or {}
  if type(itemLists) ~= "table" or type(message.items) ~= "table" then
    return false
  end

  for text, list in pairs(itemLists) do
    if type(text) ~= "string" or type(list) ~= "string" then
      return false
    end

    for key in list:gmatch("[^" .. ITEM_SEPARATOR .. "]+") do
      message.items[key] = text
    end
  end

  return true
end

--[[
  Take the groups an account gives while we join, some items each frame, then run callback(). Nobody sees them yet, so
  they needn't all be there at once
]]
local function TakeBitByBit(link, message, callback)
  local items, key, text = message.items, nil, nil
  message.items = {}

  local function TakeSome()
    local linkNow, savedNow = GetShared()
    -- It ended meanwhile, or others are being joined
    if linkNow ~= link or not savedNow or savedNow.set ~= message.set or not savedNow.joining then
      return
    end

    local part, itemCount = SharedGroups.NewPart(), 0
    repeat
      key, text = next(items, key)
      if key then
        part.items[key], itemCount = text, itemCount + 1
      end
    until not key or itemCount >= TAKE_ITEMS

    TakeParts(savedNow, { SharedGroups.ReadPart(link, part) })
    if key then
      C_Timer.After(0, Core.Guard(OWNER, "taking the groups from your other account", TakeSome))
    else
      callback(savedNow)
    end
  end

  TakeParts(SharedGroups.GetSaved(), { SharedGroups.ReadPart(link, message) })
  TakeSome()
end

--- Go on once a give is in: give what we still owe, or say how we stand
local function GoOnAfterGive(link, id, message)
  if message.isMore then
    NoteActive(id)
  end

  local isOwing = owedEntries[id] ~= nil
  if isOwing then
    Give(link, id)
  elseif not message.isMore then
    activeAt[id] = nil
  end

  RunWithLots(function(_, savedNow)
    if savedNow.joining then
      -- After each one: a big one is taken bit by bit, and the last can be done before it
      TryFinishJoin(link, savedNow)
    elseif not isOwing and not message.isMore then
      SendState(link, savedNow, id, true)
    end
  end)
end

--- Take what an account gives, and give it what it asks for
local function OnGive(link, id, message)
  local saved, wanted = SharedGroups.GetSaved(), message.wanted
  if (wanted ~= nil and not IsKeyList(wanted)) or not ReadItemLists(message) then
    return
  end

  -- A joining one reads them bit by bit, so here only whether it's a part at all
  local isJoining = saved ~= nil and saved.joining == true and message.set == saved.set
  local part = isJoining and SharedGroups.NewPart() or SharedGroups.ReadPart(link, message)
  if not part or (isJoining and not SharedGroups.IsPart(message)) then
    return
  end

  NoteHeard(id, message)
  -- It gives no more once it hears that ours are off or others
  if not saved or message.set ~= saved.set then
    SendState(link, saved, id, true)
    return true
  end

  -- As they are before this one is merged: what loses to it is what Cancel goes back to over there
  for _, kind in ipairs(wanted and SharedGroups.KINDS or {}) do
    for key in pairs(wanted[kind]) do AddOwed(saved, id, kind, key) end
  end

  -- Nobody sees the groups we join yet, so those never wait
  if saved.joining then
    TakeBitByBit(link, message, function() GoOnAfterGive(link, id, message) end)
    return true
  end

  if AccountSync.IsPlayerBusy() then
    waitingParts[#waitingParts + 1] = { id = id, part = part }
    PlanTake()
  else
    TakeParts(saved, { part })
  end

  GoOnAfterGive(link, id, message)
  return true
end

Sharing.SetLinkedReader(STATE, OnState)
Sharing.SetLinkedReader(LOTS, OnLots)
Sharing.SetLinkedReader(HAVE, OnHave)
Sharing.SetLinkedReader(GIVE, OnGive)

--- Coming and going

--- Tell the others that the shared groups were turned on or are being joined, and compare
function Crossing.OnTurnedOn()
  RunWithLots(function(link, saved)
    if saved.joining then
      return AskGiver(link, saved)
    end

    for _, id in ipairs(ListMetAccounts(link)) do SendState(link, saved, id) end
  end)
end

--- Stop sending any, and tell the others
function Crossing.OnTurnedOff()
  ForgetExchanges()
  Lots.Forget()
  local link = AccountSync.IsLinked() and AccountSync.GetSavedLink()
  for _, id in ipairs(link and ListMetAccounts(link) or {}) do
    SendState(link, nil, id, true)
  end
end

Meeting.OnMet(function(id)
  heardAccounts[id] = nil
  ForgetExchange(id)
  comparison.Plan(MEET_SECONDS)
end)

--- Give up joining when there's nobody left to get the groups from
local function StopJoining()
  local saved = SharedGroups.GetSaved()
  if saved and saved.joining then
    SharedGroups.Stop()
  end
end

Meeting.OnForgotten(function()
  heardAccounts = {}
  ForgetExchanges()
  StopJoining()
end)

Meeting.OnListLearned(function(link)
  if not AccountSync.IsLinked() then
    return StopJoining()
  end

  local _, saved = GetShared()
  if not saved then
    return
  end

  -- That walks the whole tree, so only when another one is out
  local unlinkedAccounts = Core.DataText.Serialize(link.removed)
  if saved.givenUp == unlinkedAccounts then
    return
  end

  local viewBefore = SharedGroups.GetView()
  saved.givenUp = unlinkedAccounts
  if RunTaking(SharedGroups.GiveUpUnlinked, link, saved.tree) then
    SharedGroups.TellArrived(viewBefore)
    comparison.Plan(PASS_ON_SECONDS)
  end
end)

--- For the page

--- Check whether an account in the game has the same shared groups as this one, but not all of the changes yet
---@param id string
---@return boolean
function Crossing.IsBehind(id)
  local saved = SharedGroups.GetSaved()
  return saved ~= nil and not saved.joining and HasSameSet(saved, id) and not Crossing.IsUpToDate(id)
end

--- Check whether an account in the game shares other groups than this one does
---@param id string
---@return boolean
function Crossing.HasOtherGroups(id)
  local saved, heardAccount = SharedGroups.GetSaved(), heardAccounts[id]
  return saved ~= nil
    and saved.profile ~= nil
    and not saved.joining
    and heardAccount ~= nil
    and heardAccount.set ~= nil
    and heardAccount.set ~= saved.set
end

--- Check whether an account in the game has a RoboTools from before groups could cross, while this one shares its own
---@param id string
---@return boolean
function Crossing.IsTooOld(id)
  return SharedGroups.GetSaved() ~= nil and refusingAccounts[id] == true
end

--- Check whether an account in the game has the same shared groups as this one, all of them
---@param id string
---@return boolean
function Crossing.IsUpToDate(id)
  local saved = SharedGroups.GetSaved()
  return saved ~= nil
    and not saved.joining
    and HasSameSet(saved, id)
    and Lots.IsReady(saved.tree)
    and heardAccounts[id].state == Lots.GetState()
end
