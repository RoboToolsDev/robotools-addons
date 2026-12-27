-- RoboToolsCore, back end: linked accounts telling each other their settings (what wins is Settings.lua's, who is in
-- the game Meet.lua's). Nobody presses anything, and nothing is sent while all agree.
--
-- A change the player makes goes to every account we met, at once ("give").
-- Accounts that meet compare: one says how its settings stand, in one short text ("state"). The same on the other one:
--   it says so too, and that was all. Else it answers with a text for each line of settings ("lines"), gets the times
--   of the lines that differ ("have"), and sends what is later on its side and asks for the rest ("give", which the
--   last "give" answers).
-- An account that took something from another compares with the others it knows to stand differently, a little later:
-- so a change passes on through any account that has it, also when the one that made it left halfway.
--
-- What a "give" brings is saved and shown at once, but never while the player is typing, dragging or in a fight: then
-- it waits here, and lands within a second after. The game logging out meanwhile saves it too.
--
-- Each "give" stands on its own, so one that stops halfway loses nothing: what was read is saved with its stamps, and
-- the next time the two meet they compare again.

local _, ns = ...
local Core = ns.Core
local AccountSync = Core.AccountSync
local Meeting = AccountSync.Meeting
local Messages = Core.Messages
local Settings = AccountSync.Settings

local Sharing = {}
AccountSync.Sharing = Sharing

local OWNER = "Linked Accounts" -- (what an error here is logged under)
local MEET_SECONDS = 1 -- after meeting an account, until we compare
local PASS_ON_SECONDS = 5 -- after taking something, until we compare with the others: they mostly have it by then
local SPREAD_SECONDS = 3 -- up to this much more, by account: the others hear one of two, and not both at once
local JUST_SECONDS = 60 -- how long after an account read a setting it isn't told it again
local GIVING_SECONDS = 60 -- how long after one part of what an account gives the next one may take
local GIVE_LENGTH = 2000 -- characters of settings in one message, about: a long list goes in several

-- The kinds of message
local STATE, LINES, HAVE, GIVE = "state", "lines", "have", "give"

-- This session's, by account ID
-- { character, state = how it last said it stands, saidAt = the number of that, isNew = whether it was new then,
--   schemas = { [module name] = its schema }, givingAt = when it last gave with more to come }
local heard = {}
local owed = {} -- the settings it still has to get: { [module name] = { [path] = { [key] = true } } }
local wanted = {} -- the settings we still have to ask it for, the same way
local sending = {} -- the "give" on its way to it
-- What it was told, by the same three keys: { said = the entry it was given, readAt = when it had read it, nil while
-- that is on its way }. Two accounts that meet both compare, so each would tell and be asked the same things twice. One
-- that asks how we stand starts over: it may have lost what it was told.
local told = {}
local waiting = {} -- what came while the player was busy, in order: { { id, data = the "give" }, ... }

local isPlayerBusy -- fn() -> whether the player is in the middle of something

local checkAt -- when we next compare; nil = not planned
local lastSaid = 0 -- the number of the last thing we said of how we stand

-- Everything about the others
function Sharing.Forget()
  heard, owed, wanted, sending, told, waiting, checkAt = {}, {}, {}, {}, {}, {}, nil
end

-- The Suite says how to tell that the player is in the middle of something (called once, as it loads)
---@param isBusy fun(): boolean
function AccountSync.UseBusyCheck(isBusy)
  isPlayerBusy = isBusy
end

-- Whether settings from another account have to wait now
---@return boolean
function AccountSync.IsPlayerBusy()
  return isPlayerBusy ~= nil and isPlayerBusy()
end

local function Heard(id)
  heard[id] = heard[id] or {}
  return heard[id]
end

-- Sends something to an account. onDone(isRead) runs later; one that isn't there any more is looked for again.
local function Send(link, id, kind, data, onDone)
  local character = Meeting.CharacterOf(id) or Heard(id).character
  local isSent = character and Messages.Send(character, kind, data, function(ok, why)
    if AccountSync.Saved() ~= link then return end
    if not ok and why ~= Messages.REFUSED then Meeting.Lost(link, id, character, why) end
    if onDone then onDone(ok) end
  end)
  if not isSent and onDone then onDone(false) end
end

-- Adds how this account stands to a message. Two messages can arrive in either order: the higher number is the later
-- one, after a new login too.
local function WithState(link, data)
  lastSaid = math.max(lastSaid + 1, GetServerTime() * 1000)
  data.state, data.saidAt, data.isNew = Settings.State(link), lastSaid, link.isNew
  return data
end

-- isAnswer = the other side doesn't have to say anything back
local function SendState(link, id, isAnswer)
  Send(link, id, STATE, WithState(link, { isAnswer = isAnswer }))
end

-- ============================================================================
-- Comparing
-- ============================================================================

local CheckLater

local function CheckAll()
  AccountSync.NoteChanges()
  local link = AccountSync.Saved()
  if not link or not AccountSync.IsWatching() then return end
  local state, isAnyGiving = Settings.State(link), false
  for id in pairs(Meeting.Met()) do
    local them = Heard(id)
    if link.members[id] and them.state ~= state then
      -- (one that is still giving would hear that we stand differently, and give what is on its way again: it is asked
      -- once it is done)
      local isGiving = them.givingAt ~= nil and Core.Now() - them.givingAt < GIVING_SECONDS
      if isGiving then isAnyGiving = true else SendState(link, id) end
    end
  end
  if isAnyGiving then CheckLater(PASS_ON_SECONDS) end
end

-- Compares with every account that, as far as we know, stands differently, in a moment
---@param seconds number
function CheckLater(seconds)
  local link = AccountSync.Saved()
  if not link then return end
  local thisCheck = Core.Now() + seconds + (tonumber(link.id:sub(-2), 16) or 0) / 255 * SPREAD_SECONDS
  if checkAt and checkAt <= thisCheck then return end
  checkAt = thisCheck
  C_Timer.After(thisCheck - Core.Now(), Core.Guard(OWNER, "comparing settings with your other account", function()
    if checkAt ~= thisCheck then return end
    checkAt = nil
    CheckAll()
  end))
end

-- Settings changed that no account was told about: something was taken, or given up
function Sharing.PassOn()
  CheckLater(PASS_ON_SECONDS)
end

-- An account came into the game, or on another character. What we knew of it is old.
---@param id string
function Sharing.Met(id)
  heard[id], owed[id], wanted[id], sending[id], told[id] = nil, nil, nil, nil, nil
  CheckLater(MEET_SECONDS)
end

-- The settings are watched from now on: accounts we met before that are waiting
function Sharing.Started()
  CheckLater(MEET_SECONDS)
end

-- ============================================================================
-- Giving
-- ============================================================================

-- Takes settings off a list of them until there is enough for one message. Returns what it says of them.
local function NextEntries(link, list)
  local modules, length = {}, 0
  local function AddModule(moduleName)
    for path, keys in pairs(list[moduleName] or {}) do
      for key in pairs(keys) do
        if length >= GIVE_LENGTH then return end
        keys[key] = nil
        length = length + Settings.AddEntry(link, modules, moduleName, path, key)
      end
      list[moduleName][path] = nil
    end
    list[moduleName] = nil
  end
  for moduleName in pairs(list) do
    if length < GIVE_LENGTH then AddModule(moduleName) end
  end
  return modules
end

-- target[key], made when it isn't there yet
local function Under(target, key)
  if target[key] == nil then target[key] = {} end
  return target[key]
end

-- Notes that an account is told the settings in a "give". isRead = it has read them, false = it didn't, nil = they are
-- on their way
local function NoteTold(id, modules, isRead)
  for moduleName, module in pairs(modules) do
    for path, entries in pairs(module.lines) do
      local keys = Under(Under(Under(told, id), moduleName), path)
      for key, said in pairs(entries) do
        keys[key] = isRead ~= false and { said = said, readAt = isRead and Core.Now() or nil } or nil
      end
    end
  end
end

-- The settings on a list that an account isn't being told already, nor just was, the way they are now
local function NotTold(link, id, settings)
  local list = {}
  for moduleName, lines in pairs(settings) do
    for path, keys in pairs(lines) do
      local keysTold = Under(Under(Under(told, id), moduleName), path)
      for key in pairs(keys) do
        local last, now = keysTold[key], {}
        Settings.AddEntry(link, now, moduleName, path, key)
        local isTold = last and (not last.readAt or Core.Now() - last.readAt <= JUST_SECONDS)
          and now[moduleName] and Core.Same(last.said, now[moduleName].lines[path][key])
        if not isTold then Under(Under(list, moduleName), path)[key] = true end
      end
    end
  end
  return list
end

-- Sends an account what it still has to get, one message after the other
local function Give(link, id)
  if sending[id] then return end
  local list = owed[id] or {}
  local modules, asked = NextEntries(link, list), wanted[id]
  owed[id], wanted[id] = next(list) and list or nil, nil
  if not next(modules) and not asked then return end
  local this = {}
  sending[id] = this
  NoteTold(id, modules)
  local data = WithState(link, { modules = modules, wanted = asked, isMore = owed[id] ~= nil or nil })
  Send(link, id, GIVE, data, function(isRead)
    if sending[id] ~= this then return end
    sending[id] = nil
    NoteTold(id, modules, isRead)
    if isRead then Give(link, id) else owed[id], wanted[id] = nil, nil end
  end)
end

-- Adds settings, a list as Settings.Compare gives it, to another
local function AddTo(lists, id, list)
  for moduleName, lines in pairs(list) do
    for path, keys in pairs(lines) do
      local onList = Under(Under(Under(lists, id), moduleName), path)
      for key in pairs(keys) do onList[key] = true end
    end
  end
end

-- The player changed settings: every account we met gets them. changes = { { M = module, setting, key }, ... }
---@param link table
---@param changes table[]
function Sharing.Push(link, changes)
  local list = {}
  for _, change in ipairs(changes) do
    local name, path = change.M.name, change.setting.path
    list[name] = list[name] or {}
    list[name][path] = list[name][path] or {}
    list[name][path][change.key] = true
  end
  for id in pairs(Meeting.Met()) do
    if link.members[id] then
      AddTo(owed, id, list)
      Give(link, id)
    end
  end
end

-- ============================================================================
-- What the others say
-- ============================================================================

-- How an account says it stands. When that is how we stand, and it isn't new itself, we have the others' settings.
local function NoteState(link, id, data)
  if type(data.state) ~= "string" or type(data.saidAt) ~= "number" then return end
  local them = Heard(id)
  if data.saidAt >= (them.saidAt or 0) then -- (else it has said something newer since)
    them.state, them.saidAt, them.isNew = data.state, data.saidAt, data.isNew
  end
  if link.isNew and not them.isNew and them.state == Settings.State(link) then link.isNew = nil end
end

local function NoteSchemas(id, modules)
  local schemas = {}
  for name, module in pairs(modules) do schemas[name] = module.schema end
  Heard(id).schemas = schemas
end

local function OnState(link, id, data)
  if type(data.state) ~= "string" then return end
  NoteState(link, id, data)
  Heard(id).givingAt = nil -- (it gave all it had, or starts over)
  if data.isAnswer then return true end
  told[id] = nil
  if data.state == Settings.State(link) then
    SendState(link, id, true)
  else
    Send(link, id, LINES, Settings.Lines(link))
  end
  return true
end

local function OnLines(link, id, data)
  local modules = Settings.Stamps(link, data)
  if not modules then return end
  NoteSchemas(id, data)
  Send(link, id, HAVE, { modules = modules, isNew = link.isNew })
  return true
end

local function OnHave(link, id, data)
  local theirNew = type(data.isNew) == "number" and data.isNew or nil
  local later, asked = Settings.Compare(link, data.modules, theirNew)
  if not later then return end
  NoteSchemas(id, data.modules)
  later = NotTold(link, id, later)
  AddTo(owed, id, later)
  if next(asked) then AddTo(wanted, id, asked) end
  if next(later) or next(asked) then Give(link, id) else SendState(link, id, true) end
  return true
end

-- A list of settings another account asks for, or nil when it isn't one
local function ReadWanted(list)
  if type(list) ~= "table" then return nil end
  for _, lines in pairs(list) do
    if type(lines) ~= "table" then return nil end
    for _, keys in pairs(lines) do
      if type(keys) ~= "table" then return nil end
      for key in pairs(keys) do
        if type(key) ~= "string" then return nil end
      end
    end
  end
  return next(list) and list or nil
end

-- Takes what one or more "give" messages bring: { { id, data }, ... }. Returns false when none can be read.
local function TakeGiven(link, given, isLeaving)
  local messages = {}
  for index, one in ipairs(given) do messages[index] = one.data.modules end
  local isTaken = Settings.Take(link, messages, isLeaving)
  if isTaken == nil then return false end
  if isTaken then Sharing.PassOn() end
  for _, one in ipairs(given) do NoteState(link, one.id, one.data) end
  return true
end

-- What came while the player was busy lands, once they aren't, all of it together (the watch asks once a second).
-- isLeaving = the game is logging out: saved now, whatever the player is doing.
---@param isLeaving boolean|nil
function Sharing.LandWaiting(isLeaving)
  if #waiting == 0 or (not isLeaving and AccountSync.IsPlayerBusy()) then return end
  local link, came, given = AccountSync.Saved(), waiting, {}
  waiting = {}
  if not link or not AccountSync.IsWatching() then return end
  for _, one in ipairs(came) do
    if link.members[one.id] then given[#given + 1] = one end -- (else unlinked meanwhile)
  end
  if not TakeGiven(link, given, isLeaving) or isLeaving then return end
  local isTold = {} -- (they heard how we stood before this, and may have changed since themselves: they answer)
  for _, one in ipairs(given) do
    if not isTold[one.id] then SendState(link, one.id) end
    isTold[one.id] = true
  end
end

local function OnGive(link, id, data)
  local asked = ReadWanted(data.wanted)
  if (data.wanted ~= nil and not asked) or type(data.modules) ~= "table" then return end
  local given = { id = id, data = data }
  Heard(id).givingAt = data.isMore and Core.Now() or nil
  if AccountSync.IsPlayerBusy() then
    waiting[#waiting + 1] = given
  elseif not TakeGiven(link, { given }) then
    return
  end
  asked = NotTold(link, id, asked or {})
  if next(asked) then
    AddTo(owed, id, asked)
    Give(link, id)
  elseif not data.isMore then
    SendState(link, id, true)
  end
  return true
end

-- Reads a kind of message, from linked accounts only
local function Read(kind, fn)
  Messages.Read(kind, function(data, character)
    local link = AccountSync.Saved()
    local id = link and not link.leaving and Meeting.AccountOf(link, character)
    if not id or type(data) ~= "table" then return end
    AccountSync.NoteChanges() -- (what the player changed in the last second counts)
    if not AccountSync.IsWatching() then return true end -- (we compare once we do: Sharing.Started)
    Heard(id).character = character
    return fn(link, id, data)
  end)
end

Read(STATE, OnState)
Read(LINES, OnLines)
Read(HAVE, OnHave)
Read(GIVE, OnGive)

-- ============================================================================
-- For the page
-- ============================================================================

-- Whether an account that is in the game has the same settings as this one
---@param id string
---@return boolean
function Sharing.IsUpToDate(id)
  local link = AccountSync.Saved()
  return link ~= nil and AccountSync.IsWatching() and heard[id] ~= nil and heard[id].state == Settings.State(link)
end

-- Which side needs a RoboTools update before all settings can cross: "here", "there", or nil for none (as far as we
-- know: we ask when the two stand differently)
---@param id string
---@return string|nil
function Sharing.NeedsUpdate(id)
  local schemas, side = heard[id] and heard[id].schemas or {}, nil
  for _, M in ipairs(Core.ModulesOnOwnSettings()) do
    local theirs, mine = schemas[M.name], M.spec.schema or 0
    if theirs and theirs > mine then return "here" end
    if theirs and theirs < mine then side = "there" end
  end
  return side
end
