--[[
  Linked accounts telling each other their settings. What wins is Settings.lua's, who is in the game Meet.lua's. Nothing
  is sent while all agree.

  give: a change the player makes goes to every account we met, at once
  Accounts that meet compare:
    state: one says how its settings stand, in one short text. The same on the other one: it says so too, and that's all
    lines: else the other one answers with a text for each line of settings
    have: the first one sends its stamps of the lines that differ
    give: the other one sends what is later on its side and asks for the rest, which comes back in a give too
  An account that took something compares with the others a little later, so a change passes on through any that has it
  Each give stands on its own, so one that stops halfway loses nothing: the two compare again the next time they meet
]]

local _, ns = ...
local Core = ns.Core
local AccountSync = Core.AccountSync
local Meeting = AccountSync.Meeting
local Messages = Core.Messages
local Settings = AccountSync.Settings

local Sharing = {}
AccountSync.Sharing = Sharing

local OWNER = Messages.OWNER -- what an error here is logged under
local MEET_SECONDS = 1 -- after meeting an account, until we compare
local PASS_ON_SECONDS = 5 -- after taking something, until we compare with the others: they mostly have it by then
local SPREAD_SECONDS = 3 -- up to this much more, by account: the others hear one of two, and not both at once
local JUST_SECONDS = 60 -- how long after an account read a setting it isn't told it again
local GIVING_SECONDS = 60 -- how long after one part of what an account gives the next one may take
local GIVE_LENGTH = 2000 -- bytes of settings in one message, about: a long list goes in several

-- The kinds of message
local STATE, LINES, HAVE, GIVE = "state", "lines", "have", "give"

--[[
  This session's, by account ID: { character, state = how it last said it stands, saidAt = the number of that, isNew =
  whether it was new then, schemas = { [module name] = its schema }, givingAt = when it last gave with more to come }
]]
local heardAccounts = {}
local owedSettings = {} -- the settings it still has to get: { [module name] = { [path] = { [key] = true } } }
local wantedSettings = {} -- the settings we still have to ask it for, the same way
local sendingGives = {} -- the "give" on its way to it
--[[
  What it was told, by the same three keys: { said = the entry it was given, readAt = when it had read it, nil while
  that is on its way }. Two accounts that meet both compare, so each would tell and be asked the same things twice
]]
local toldEntries = {}
local waitingGives = {} -- the gives that came while the player was busy, in order: { { id, message }, ... }

local isPlayerBusy -- callback() -> whether the player is in the middle of something

local comparison -- plans when we next compare (NewDelay)
local lastSaid = 0 -- the number of the last thing we said of how we stand

--- Forget everything about the others
function Sharing.Forget()
  heardAccounts, owedSettings, wantedSettings, sendingGives, toldEntries, waitingGives = {}, {}, {}, {}, {}, {}
  comparison.Cancel()
end

--- Take how to tell that the player is in the middle of something from the Suite, once as it loads
---@param isBusy fun(): boolean
function AccountSync.UseBusyCheck(isBusy)
  isPlayerBusy = isBusy
end

--- Check whether settings from another account have to wait, because the player is in the middle of something
---@return boolean
function AccountSync.IsPlayerBusy()
  return isPlayerBusy ~= nil and isPlayerBusy()
end

local function EnsureHeard(id)
  heardAccounts[id] = heardAccounts[id] or {}
  return heardAccounts[id]
end

--[[
  Plan a compare() with the other accounts. Plan(seconds) runs it once by then, unless it's planned sooner already.
  Each account adds a little time of its own, so of two that both want to, the other hears the first. Cancel() ends it
]]
---@param context string for the error line
---@param compare fun()
---@return { Plan: fun(seconds: number), Cancel: fun() } delay
function Sharing.NewDelay(context, compare)
  local delay, compareAt = {}, nil

  function delay.Cancel() compareAt = nil end

  function delay.Plan(seconds)
    local link = AccountSync.GetSavedLink()
    if not link then
      return
    end

    local thisCompare = Core.GetNow() + seconds + (tonumber(link.id:sub(-2), 16) or 0) / 255 * SPREAD_SECONDS
    if compareAt and compareAt <= thisCompare then
      return
    end

    compareAt = thisCompare
    C_Timer.After(
      thisCompare - Core.GetNow(),
      Core.Guard(OWNER, context, function()
        if compareAt ~= thisCompare then
          return
        end

        compareAt = nil
        compare()
      end)
    )
  end

  return delay
end

--- Send something to an account, and look for it again when it's gone. onDone(isRead, reason) can run before it returns
local function Send(link, id, kind, data, onDone)
  local character = Meeting.GetMetCharacter(id) or EnsureHeard(id).character
  local isSent = character
    and Messages.Send(character, kind, data, function(ok, reason)
      if AccountSync.GetSavedLink() ~= link then
        return
      end

      if not ok and reason ~= Messages.REFUSED then
        Meeting.LoseAccount(link, id, character, reason)
      end

      if onDone then
        onDone(ok, reason)
      end
    end)

  if not isSent and onDone then
    onDone(false)
  end
end

Sharing.Send = Send -- for SharedGroups/Crossing.lua, as is Sharing.SetLinkedReader below

--- Add how this account stands to a message
local function AddState(link, message)
  -- Two messages can arrive in either order: the higher number is the later one, after a new login too
  lastSaid = math.max(lastSaid + 1, GetServerTime() * 1000)
  message.state, message.saidAt, message.isNew = Settings.GetState(link), lastSaid, link.isNew
  return message
end

--- Say how this account stands. isAnswer = the other side doesn't have to say anything back
local function SendState(link, id, isAnswer)
  Send(link, id, STATE, AddState(link, { isAnswer = isAnswer }))
end

--- Comparing

--- Check whether an account is in the middle of giving, with more of it to come
local function IsStillGiving(heardAccount)
  return heardAccount.givingAt ~= nil and Core.GetNow() - heardAccount.givingAt < GIVING_SECONDS
end

--- Compare with every account we met that, as far as we know, stands differently
local function CompareWithAll()
  AccountSync.NoteChanges()
  local link = AccountSync.GetSavedLink()
  if not link or not AccountSync.IsWatching() then
    return
  end

  local state, isAnyGiving = Settings.GetState(link), false
  for id in pairs(Meeting.GetMetCharacters()) do
    local heardAccount = EnsureHeard(id)
    if link.members[id] and heardAccount.state ~= state then
      -- One that is still giving would give what is on its way again, so it's asked once it's done
      if IsStillGiving(heardAccount) then
        isAnyGiving = true
      else
        SendState(link, id)
      end
    end
  end

  if isAnyGiving then
    comparison.Plan(PASS_ON_SECONDS)
  end
end

comparison = Sharing.NewDelay("comparing settings with your other account", CompareWithAll)

--- Compare with the others soon. Call it when settings were taken or given up, which no account was told about
function Sharing.PassOn()
  comparison.Plan(PASS_ON_SECONDS)
end

--- Forget what we knew of an account that came into the game or changed characters, and compare soon
---@param id string
function Sharing.OnMet(id)
  heardAccounts[id], owedSettings[id], wantedSettings[id], sendingGives[id], toldEntries[id] = nil, nil, nil, nil, nil
  comparison.Plan(MEET_SECONDS)
end

--- Compare with the accounts we met before the settings were watched
function Sharing.OnStarted()
  comparison.Plan(MEET_SECONDS)
end

--- Giving

--- Get target[key], made when it isn't there yet
local function EnsureTable(target, key)
  if target[key] == nil then
    target[key] = {}
  end
  return target[key]
end

--- Take settings off a list until one message is full, and build that message's entries
local function TakeNextEntries(link, list)
  local modules, length = {}, 0
  local function AddModule(moduleName)
    for path, keys in pairs(list[moduleName] or {}) do
      for key in pairs(keys) do
        if length >= GIVE_LENGTH then
          return
        end

        keys[key] = nil
        length = length + Settings.AddEntry(link, modules, moduleName, path, key)
      end

      list[moduleName][path] = nil
    end

    list[moduleName] = nil
  end

  for moduleName in pairs(list) do
    if length < GIVE_LENGTH then
      AddModule(moduleName)
    end
  end

  return modules
end

--- Note one line's entries of a give in what an account was told
local function NoteToldLine(keysTold, entries, isRead)
  for key, theirEntry in pairs(entries) do
    if isRead == false then
      keysTold[key] = nil
    else
      keysTold[key] = { said = theirEntry, readAt = isRead and Core.GetNow() or nil }
    end
  end
end

--- Note that an account is told the settings in a give. isRead = nil while they're on their way, false when it didn't
local function NoteTold(id, modules, isRead)
  for moduleName, modulePart in pairs(modules) do
    for path, entries in pairs(modulePart.lines) do
      NoteToldLine(EnsureTable(EnsureTable(EnsureTable(toldEntries, id), moduleName), path), entries, isRead)
    end
  end
end

--- Read a setting's entry as a give would hold it now, or nil when we don't watch it
local function ReadEntryNow(link, moduleName, path, key)
  local modules = {}
  Settings.AddEntry(link, modules, moduleName, path, key)
  return modules[moduleName] and modules[moduleName].lines[path][key]
end

--- Check whether an account is being told a setting as it is now, or read it a moment ago
local function IsJustTold(told, entry)
  return told ~= nil
    and (not told.readAt or Core.GetNow() - told.readAt <= JUST_SECONDS)
    and entry ~= nil
    and Core.IsSame(told.said, entry)
end

--- List the keys of one line that an account has to hear
local function ListNotToldKeys(link, id, moduleName, path, keys)
  local keysTold, notTold = EnsureTable(EnsureTable(EnsureTable(toldEntries, id), moduleName), path), {}
  for key in pairs(keys) do
    if not IsJustTold(keysTold[key], ReadEntryNow(link, moduleName, path, key)) then
      notTold[key] = true
    end
  end

  return notTold
end

--- List the settings of a list, as they are now, that an account isn't being told already and wasn't just told
local function GetNotTold(link, id, settings)
  local list = {}
  for moduleName, lines in pairs(settings) do
    for path, keys in pairs(lines) do
      local notTold = ListNotToldKeys(link, id, moduleName, path, keys)
      if next(notTold) then
        EnsureTable(list, moduleName)[path] = notTold
      end
    end
  end

  return list
end

--- Send an account what it still has to get, one message after the other
local function Give(link, id)
  if sendingGives[id] then
    return
  end

  local list = owedSettings[id] or {}
  local modules, askedSettings = TakeNextEntries(link, list), wantedSettings[id]
  owedSettings[id], wantedSettings[id] = next(list) and list or nil, nil
  if not next(modules) and not askedSettings then
    return
  end

  local thisSend = {}
  sendingGives[id] = thisSend
  NoteTold(id, modules)

  local data = AddState(link, { modules = modules, wanted = askedSettings, isMore = owedSettings[id] ~= nil or nil })
  Send(link, id, GIVE, data, function(isRead)
    if sendingGives[id] ~= thisSend then
      return
    end

    sendingGives[id] = nil
    NoteTold(id, modules, isRead)
    if isRead then
      Give(link, id)
    else
      owedSettings[id], wantedSettings[id] = nil, nil
    end
  end)
end

--- Add settings, a list as Settings.Compare gives it, to an account's list
local function AddSettings(lists, id, list)
  for moduleName, lines in pairs(list) do
    for path, keys in pairs(lines) do
      local onList = EnsureTable(EnsureTable(EnsureTable(lists, id), moduleName), path)
      for key in pairs(keys) do onList[key] = true end
    end
  end
end

--- Give every account we met what the player changed. changes = { { M = module, crossLine, key }, ... }
---@param link table
---@param changes table[]
function Sharing.Push(link, changes)
  local list = {}
  for _, change in ipairs(changes) do
    EnsureTable(EnsureTable(list, change.M.name), change.crossLine.path)[change.key] = true
  end

  for id in pairs(Meeting.GetMetCharacters()) do
    if link.members[id] then
      AddSettings(owedSettings, id, list)
      Give(link, id)
    end
  end
end

--- What the others say

--- Note how an account says it stands
local function NoteState(link, id, message)
  if type(message.state) ~= "string" or type(message.saidAt) ~= "number" then
    return
  end

  local heardAccount = EnsureHeard(id)
  -- Else it has said something newer since
  if message.saidAt >= (heardAccount.saidAt or 0) then
    heardAccount.state, heardAccount.saidAt, heardAccount.isNew = message.state, message.saidAt, message.isNew
  end

  -- It stands as we do and isn't new itself, so we have the others' settings
  if link.isNew and not heardAccount.isNew and heardAccount.state == Settings.GetState(link) then
    link.isNew = nil
  end
end

--- Note each module's settings schema, as another account's message says it
local function NoteSchemas(id, modules)
  local schemas = {}
  for name, modulePart in pairs(modules) do
    schemas[name] = modulePart.schema
  end
  EnsureHeard(id).schemas = schemas
end

--- Take how an account says it stands, and start comparing when we differ
local function OnState(link, id, message)
  if type(message.state) ~= "string" then
    return
  end

  NoteState(link, id, message)
  EnsureHeard(id).givingAt = nil -- it gave all it had, or starts over
  if message.isAnswer then
    return true
  end

  -- One that asks how we stand starts over: it may have lost what it was told
  toldEntries[id] = nil
  if message.state == Settings.GetState(link) then
    SendState(link, id, true)
  else
    Send(link, id, LINES, Settings.GetLines(link))
  end

  return true
end

--- Answer an account's line texts with our stamps of the lines that differ
local function OnLines(link, id, theirLines)
  local modules = Settings.ListDifferingStamps(link, theirLines)
  if not modules then
    return
  end

  NoteSchemas(id, theirLines)
  Send(link, id, HAVE, { modules = modules, isNew = link.isNew })
  return true
end

--- Compare an account's stamps with ours, then give it what is later here and ask for what is later there
local function OnHave(link, id, message)
  local theirNewLevel
  if type(message.isNew) == "number" then
    theirNewLevel = message.isNew
  end

  local laterSettings, askedSettings = Settings.Compare(link, message.modules, theirNewLevel)
  if not laterSettings then
    return
  end

  NoteSchemas(id, message.modules)
  laterSettings = GetNotTold(link, id, laterSettings)
  AddSettings(owedSettings, id, laterSettings)
  if next(askedSettings) then
    AddSettings(wantedSettings, id, askedSettings)
  end

  if next(laterSettings) or next(askedSettings) then
    Give(link, id)
  else
    SendState(link, id, true)
  end

  return true
end

--- Check whether a table's keys are all setting keys
local function IsKeySet(keys)
  if type(keys) ~= "table" then
    return false
  end

  for key in pairs(keys) do
    if type(key) ~= "string" then
      return false
    end
  end

  return true
end

--- Read the settings another account asks for, or nil when there are none or it isn't a list of them
local function ReadWanted(list)
  if type(list) ~= "table" then
    return nil
  end

  for _, lines in pairs(list) do
    if type(lines) ~= "table" then
      return nil
    end

    for _, keys in pairs(lines) do
      if not IsKeySet(keys) then
        return nil
      end
    end
  end

  return next(list) and list or nil
end

--- Save what one or more gives bring: { { id, message }, ... }. Returns false when none can be read
local function TakeGiven(link, gives, isLeaving)
  local messages = {}
  for index, give in ipairs(gives) do messages[index] = give.message.modules end
  local isTaken = Settings.Take(link, messages, isLeaving)
  if isTaken == nil then
    return false
  end

  if isTaken then
    Sharing.PassOn()
  end

  for _, give in ipairs(gives) do NoteState(link, give.id, give.message) end
  return true
end

--- Save what came while the player was busy, all of it together, once they aren't. isLeaving = the game logs out: now
---@param isLeaving boolean|nil
function Sharing.SaveWaitingGives(isLeaving)
  if #waitingGives == 0 or (not isLeaving and AccountSync.IsPlayerBusy()) then
    return
  end

  local link, arrivedGives, gives = AccountSync.GetSavedLink(), waitingGives, {}
  waitingGives = {}
  if not link or not AccountSync.IsWatching() then
    return
  end

  for _, give in ipairs(arrivedGives) do
    -- Else it was unlinked meanwhile
    if link.members[give.id] then
      gives[#gives + 1] = give
    end
  end

  if not TakeGiven(link, gives, isLeaving) or isLeaving then
    return
  end

  -- They heard how we stood before this and may have changed since, so they have to answer
  local isTold = {}
  for _, give in ipairs(gives) do
    if not isTold[give.id] then
      SendState(link, give.id)
    end

    isTold[give.id] = true
  end
end

--- Take the settings an account gives, and give it the ones it asks for
local function OnGive(link, id, message)
  local askedSettings = ReadWanted(message.wanted)
  if (message.wanted ~= nil and not askedSettings) or type(message.modules) ~= "table" then
    return
  end

  local give = { id = id, message = message }
  EnsureHeard(id).givingAt = message.isMore and Core.GetNow() or nil
  if AccountSync.IsPlayerBusy() then
    waitingGives[#waitingGives + 1] = give
  elseif not TakeGiven(link, { give }) then
    return
  end

  askedSettings = GetNotTold(link, id, askedSettings or {})
  if next(askedSettings) then
    AddSettings(owedSettings, id, askedSettings)
    Give(link, id)
  elseif not message.isMore then
    SendState(link, id, true)
  end

  return true
end

--- Set who reads a kind of message, from linked accounts only: callback(link, id, message) -> true when it took it
---@param kind string
---@param callback fun(link: table, id: string, message: table): boolean|nil
function Sharing.SetLinkedReader(kind, callback)
  Messages.SetReader(kind, function(message, character)
    local link = AccountSync.GetSavedLink()
    local id = link and not link.leaving and Meeting.FindAccount(link, character)
    if not id or type(message) ~= "table" then
      return
    end

    EnsureHeard(id).character = character
    return callback(link, id, message)
  end)
end

--- The same for the settings, which only count while they're watched
local function SetSettingsReader(kind, callback)
  Sharing.SetLinkedReader(kind, function(link, id, message)
    AccountSync.NoteChanges() -- what the player changed in the last second counts
    -- Not watching yet: we compare once we do (Sharing.OnStarted)
    if not AccountSync.IsWatching() then
      return true
    end

    return callback(link, id, message)
  end)
end

SetSettingsReader(STATE, OnState)
SetSettingsReader(LINES, OnLines)
SetSettingsReader(HAVE, OnHave)
SetSettingsReader(GIVE, OnGive)

--- For the page

--- Check whether an account in the game has the same settings as this one
---@param id string
---@return boolean
function Sharing.IsUpToDate(id)
  local link, heardAccount = AccountSync.GetSavedLink(), heardAccounts[id]
  return link ~= nil
    and AccountSync.IsWatching()
    and heardAccount ~= nil
    and heardAccount.state == Settings.GetState(link)
end

--- Find which side needs a RoboTools update before all settings can cross: "here", "there", or nil for none we know of
---@param id string
---@return string|nil
function Sharing.FindSideToUpdate(id)
  local schemas, side = heardAccounts[id] and heardAccounts[id].schemas or {}, nil
  for _, M in ipairs(Core.GetModulesOnOwnSettings()) do
    local theirSchema, ownSchema = schemas[M.name], M.spec.schema or 0
    if theirSchema and theirSchema > ownSchema then
      return "here"
    end

    if theirSchema and theirSchema < ownSchema then
      side = "there"
    end
  end

  return side
end
