-- RoboToolsCore, back end: messages between a player's own WoW accounts, for Account Sync. Two accounts can only talk
-- in the game, both logged in, by addon messages whispered from character to character: 255 characters at most each,
-- and nobody promises that one arrives. This file makes whole messages of them: Messages.Send(character, kind, data)
-- on one account hands data to that kind's reader (Messages.Read) on the other.
--
-- - Asleep until Messages.Start, which says whose messages count. Anyone else's are dropped unread and unanswered, but
--   for a kind of one part that a reader takes from strangers too (Messages.ReadFromStrangers): how a linked account's
--   new character says who it is. One the reader doesn't take gets no answer either.
-- - A message goes in parts. One that needs more than one part asks first ("what do you miss of it?"), so an account
--   that is offline, or isn't linked back, costs one short whisper. The other side answers with the parts it misses, or
--   with "taken" or "refused", and that question is asked again until it does. So a lost part is sent again, and
--   one that comes late, twice or in the wrong order does no harm.
-- - What arrives is read as data, never run as code (Core.DataText). It is refused when no reader knows its kind or
--   the reader doesn't say true: a reader checks everything it is handed.
-- - Two messages can arrive in either order, and one can, rarely, be read twice (its "taken" got lost for
--   minutes): a reader must be fine with both.
-- - The game says a character is offline only in chat ("No player named ..."), about a second after a whisper.
--   That line is read here, and hidden when our own whisper caused it.
-- - The whispers go through ChatThrottleLib (TSM brings it), so all addons together stay under the game's limit.

local _, ns = ...
local Core = ns.Core
local DataText = Core.DataText

local Messages = {}
Core.Messages = Messages

-- Why a message didn't get through (onDone's second value)
Messages.OFFLINE = "offline" -- no such character in the game now
-- In the game, but silent: no RoboTools there, one that doesn't listen to us, or one the game holds back in a fight.
-- It may have been read all the same: try again later.
Messages.NO_ANSWER = "no answer"
Messages.REFUSED = "refused" -- it arrived, and the other side couldn't use it (another version's, say)
Messages.TOO_BIG = "too big"
Messages.NOT_STARTED = "not started"

local OWNER = "Linked Accounts" -- (what an error here is logged under)
local SENDING = "sending to your other account"
local PREFIX, CHANNEL = "RoboToolsSync", "WHISPER"
local PRIORITY = "BULK" -- the limiter's last in line: nobody waits for a setting to cross

-- A whisper: "1<line>:<message id>:<number>:<parts in all>:<the rest>". 1 = this format: another one is dropped.
local LINE_FORMAT = "1%s:%s:%d:%d:%s"
local LINE_PATTERN = "^1(%u):(%x+):(%d+):(%d+):(.*)$"
local PART = "P" -- (the number = which part, the rest = its text)
local ASK = "Q" -- what do you miss of this message? (the number = which question; its answer says it back)
local MISSING = "M" -- (the rest = how many parts are missing, and which: "3:4,7,9", or "9:*" for all of them)
local TAKEN, REFUSED = "T", "R"
local ALL_PARTS = "*"

local MAX_WHISPER = 255 -- characters, the game's own limit
local MAX_ID = 12
local MAX_PARTS = 2000
local PART_LENGTH = MAX_WHISPER - #LINE_FORMAT:format(PART, ("f"):rep(MAX_ID), MAX_PARTS, MAX_PARTS, "")
local MAX_LISTED = 40 -- missing parts named in one answer (it has to fit in a whisper); the next answer names more
local CHECKSUM_LENGTH = 8 -- (in front of the message's text)

local ANSWER_SECONDS = 5 -- how long an answer may take before we ask again
local MAX_TRIES = 5 -- questions in a row that bring nothing new, before giving up
local NOT_FOUND_SECONDS = 5 -- how long after our whisper the game's "No player named ..." still counts as ours
local HEARD_SECONDS = 2 -- heard from them this lately: such a line is about a whisper from before they came in
local FORGET_SECONDS = 300 -- a message that stopped halfway, or was read, is forgotten after this
local MAX_OPEN = 20 -- messages one character can have halfway at once
local IDLE_SECONDS = 30 -- ...over that, the one that stood still longest makes room, once it did for this long

local accepts -- fn(character) -> whether that character's messages count; nil = not started
local readers = {} -- kind -> fn(data, character) -> true when it took it
local strangerReaders = {} -- the same, for the kinds a character whose messages don't count may send too
-- What we are sending: message id -> { id, character, key, text, total, missing = parts the other side last said it
-- misses, tries, round = the number of the last question, sending, held, onDone }
local outgoing = {}
-- What is coming in: character key -> message id -> { total, parts, count, at, answer = TAKEN / REFUSED once read }
local incoming = {}
local whispers = {} -- character key -> when we whispered them (Core.Now), oldest first, the last NOT_FOUND_SECONDS
local heardAt = {} -- character key -> when we last heard from them
local offline = {} -- character key -> true: the game said so, and nothing came from them since

-- A character's name as a whisper takes it: on WoW Forever names are unique, so a realm behind it goes
local function PlainName(character)
  if Core.IsForever() then character = character:gsub("%-.*$", "") end
  return strtrim(character)
end

-- ...and as our tables know it: the game takes a name in any letter case
local function CharacterKey(character)
  return PlainName(character):lower()
end

-- One text for a character however its name is written: with a realm or not, in any letter case
---@param character string
---@return string
function Messages.CharacterKey(character)
  return CharacterKey(character)
end

-- ============================================================================
-- Whispers
-- ============================================================================

-- One of the game's results for a sent whisper, by name (nil on a client without them)
local function ResultCode(name)
  local codes = Enum.SendAddonMessageResult
  return codes and codes[name]
end

-- Our whispers to a character that the game may still answer with "No player named ..."
local function LateWhispers(key)
  local list = whispers[key] or {}
  whispers[key] = list
  while list[1] and Core.Now() - list[1] > NOT_FOUND_SECONDS do table.remove(list, 1) end
  return list
end

-- Something came from this character: they are in the game
local function NoteHeard(key)
  heardAt[key], offline[key] = Core.Now(), nil
end

-- Whispers one line. onSent(result) runs once it is handed to the game: right away, or later when the limiter holds it.
local function Whisper(character, line, onSent)
  local key = CharacterKey(character)
  local function OnHandedOver(_, _, result)
    local list = LateWhispers(key)
    list[#list + 1] = Core.Now()
    if onSent then onSent(result) end
  end
  local limiter = ChatThrottleLib
  if limiter and limiter.SendAddonMessage then
    limiter:SendAddonMessage(PRIORITY, PREFIX, line, CHANNEL, character, nil, Core.Guard(OWNER, SENDING, OnHandedOver))
  else -- (the game drops what is over its limit; the next question finds out)
    OnHandedOver(nil, nil, C_ChatInfo.SendAddonMessage(PREFIX, line, CHANNEL, character))
  end
end

-- ============================================================================
-- Sending
-- ============================================================================

-- The message is through, or given up on (why). Whoever sent it is told once.
local function Finish(message, ok, why)
  if outgoing[message.id] ~= message then return end
  outgoing[message.id] = nil
  if message.onDone then Core.SafeCall(OWNER, SENDING, message.onDone, ok, why) end
end

-- The game says this character isn't there: everything on its way to them is off
local function MarkOffline(key)
  offline[key] = true
  local stopped = {}
  for _, message in pairs(outgoing) do
    if message.key == key then stopped[#stopped + 1] = message end
  end
  for _, message in ipairs(stopped) do Finish(message, false, Messages.OFFLINE) end
end

local SendRound

-- Asks again when no answer comes. A question the game wouldn't send (it holds addon messages back in some fights)
-- isn't counted: the message waits for the fight to end.
local function WaitForAnswer(message)
  local round = message.round
  C_Timer.After(ANSWER_SECONDS, Core.Guard(OWNER, SENDING, function()
    if outgoing[message.id] ~= message or message.sending or message.round ~= round then return end
    if not message.held then message.tries = message.tries + 1 end
    if message.tries >= MAX_TRIES then return Finish(message, false, Messages.NO_ANSWER) end
    SendRound(message, {}, true)
  end))
end

-- Whispers these parts of a message, then (ask) the question what is still missing. One line at a time, the next once
-- the limiter let the last one go: when the character turns out to be offline, nothing more is on its way to them.
---@param message table one of outgoing's
---@param parts number[]
---@param ask boolean
function SendRound(message, parts, ask)
  message.sending, message.held = true, false
  -- (the same question asked again keeps its number, so a slow answer to the first one still counts)
  if #parts > 0 then message.round = message.round + 1 end
  local lineCount, nextLine = #parts + (ask and 1 or 0), 1

  local function SendOn()
    while nextLine <= lineCount do
      if outgoing[message.id] ~= message then return end
      local part = parts[nextLine]
      nextLine = nextLine + 1
      local line
      if part then
        local from = (part - 1) * PART_LENGTH + 1
        line = LINE_FORMAT:format(PART, message.id, part, message.total, message.text:sub(from, from + PART_LENGTH - 1))
      else
        line = LINE_FORMAT:format(ASK, message.id, message.round, message.total, "")
      end
      -- (a line that goes at once comes back here before Whisper returns: the loop takes the next one, so a long
      -- message isn't a call inside a call for every part)
      local isInside, isSent = true, false
      Whisper(message.character, line, function(result)
        isSent = true
        if result ~= nil and result == ResultCode("TargetOffline") then return MarkOffline(message.key) end
        if result ~= nil and result == ResultCode("AddOnMessageLockdown") then
          message.held, nextLine = true, lineCount + 1
        end
        if not isInside then SendOn() end
      end)
      isInside = false
      if not isSent then return end
    end
    if outgoing[message.id] ~= message then return end
    message.sending = false
    WaitForAnswer(message)
  end

  SendOn()
end

-- The other side says which parts it misses ("3:4,7,9"): they go again. Only the answer to the last question counts,
-- once: an old one, or one that comes twice, says nothing new.
local function OnMissing(message, round, rest)
  local count, list = rest:match("^(%d+):([%d,%*]+)$")
  count = tonumber(count)
  if message.sending or round ~= message.round or not count then return end
  if count < message.missing then
    message.missing, message.tries = count, 0
  else
    message.tries = message.tries + 1
    if message.tries >= MAX_TRIES then return Finish(message, false, Messages.NO_ANSWER) end
  end
  local parts = {}
  if list == ALL_PARTS then
    for part = 1, message.total do parts[part] = part end
  else
    for number in list:gmatch("%d+") do
      local part = tonumber(number)
      if part >= 1 and part <= message.total and #parts < MAX_LISTED then parts[#parts + 1] = part end
    end
  end
  SendRound(message, parts, true)
end

local sessionTag = ("%04x"):format(math.random(0, 0xffff)) -- (a reload counts from 1 again: its ids must be new ones)
local lastNumber = 0

-- Sends data (tables, strings, numbers, true / false) to a character of another account. kind = who reads it there
-- (Messages.Read). onDone(ok, why) runs once, later: ok = the other side took it, else why is one of the reasons at the
-- top. Returns true, or false and why when it can't be sent at all (onDone isn't called then).
---@param character string its full name, spelled as the game does (it tells an e from an accented one)
---@param kind string
---@param data any
---@param onDone fun(ok: boolean, why: string|nil)|nil
---@return boolean ok
---@return string|nil why
function Messages.Send(character, kind, data, onDone)
  if not accepts then return false, Messages.NOT_STARTED end
  local body = DataText.Serialize({ kind = kind, data = data })
  local text = DataText.Checksum(body) .. body
  local total = math.ceil(#text / PART_LENGTH)
  if total > MAX_PARTS then return false, Messages.TOO_BIG end
  if text:find("%z") then return false, Messages.REFUSED end -- (the game ends a whisper there)
  lastNumber = lastNumber + 1
  local message = {
    id = sessionTag .. ("%x"):format(lastNumber), character = PlainName(character), key = CharacterKey(character),
    text = text, total = total, missing = total + 1, tries = 0, round = 0, onDone = onDone,
  }
  outgoing[message.id] = message
  if total == 1 then SendRound(message, { 1 }, false) else SendRound(message, {}, true) end
  return true
end

-- Whether the game said this character isn't there, and nothing came from them since
---@param character string
---@return boolean
function Messages.IsOffline(character)
  return offline[CharacterKey(character)] == true
end

-- ============================================================================
-- Receiving
-- ============================================================================

-- Says who reads a kind of message: fn(data, character) checks what it is handed, all of it, and returns true when it
-- took it. Anything else, an error too, tells the other side it was refused.
---@param kind string
---@param fn fun(data: any, character: string): boolean|nil
function Messages.Read(kind, fn)
  readers[kind] = fn
end

-- The same for a kind that fits in one part, sent by a character whose messages don't count (yet): fn makes sure who it
-- is. What it doesn't take is dropped, and the sender hears nothing.
---@param kind string
---@param fn fun(data: any, character: string): boolean|nil
function Messages.ReadFromStrangers(kind, fn)
  strangerReaders[kind] = fn
end

-- round = the question this answers (0 = none was asked: the last part just came)
local function Answer(character, answer, id, round, total, rest)
  Whisper(character, LINE_FORMAT:format(answer, id, round, total, rest or ""))
end

local function AnswerMissing(character, id, round, total, record)
  if not record or record.count == 0 then
    return Answer(character, MISSING, id, round, total, total .. ":" .. ALL_PARTS)
  end
  local listed = {}
  for part = 1, total do
    if not record.parts[part] then
      listed[#listed + 1] = part
      if #listed == MAX_LISTED then break end
    end
  end
  Answer(character, MISSING, id, round, total, (total - record.count) .. ":" .. table.concat(listed, ","))
end

-- A record for a message whose first part just came, or nil when this character has too many halfway
local function NewRecord(records, id, total)
  local now, open, idleID = Core.Now(), 0, nil
  for oldID, record in pairs(records) do
    if now - record.at > FORGET_SECONDS then
      records[oldID] = nil
    elseif not record.answer then
      open = open + 1
      if not idleID or record.at < records[idleID].at then idleID = oldID end
    end
  end
  if open >= MAX_OPEN then
    if now - records[idleID].at < IDLE_SECONDS then return nil end
    records[idleID] = nil
  end
  records[id] = { total = total, parts = {}, count = 0, at = now }
  return records[id]
end

-- Hands a whole message's text to its kind's reader among these: true or false, whether it took it; nil = the text was
-- mangled on the way
local function ReadText(text, kindReaders, character)
  local body = text:sub(CHECKSUM_LENGTH + 1)
  if DataText.Checksum(body) ~= text:sub(1, CHECKSUM_LENGTH) then return nil end
  local message = DataText.Deserialize(body)
  local reader = type(message) == "table" and type(message.kind) == "string" and kindReaders[message.kind]
  return reader ~= nil and reader ~= false
    and Core.SafeCall(OWNER, "reading what your other account sent", reader, message.data, character) == true
end

-- Every part is here: the message is checked, read, and answered
local function ReadWhole(character, id, record)
  local text = table.concat(record.parts)
  record.parts, record.count = {}, 0
  local isTaken = ReadText(text, readers, character)
  if isTaken == nil then return end -- (we have none of it, and say so when asked)
  record.answer = isTaken and TAKEN or REFUSED
  Answer(character, record.answer, id, 0, record.total)
end

local function OnPart(character, records, id, part, total, rest)
  if part < 1 or part > total then return end
  local record = records[id] or NewRecord(records, id, total)
  -- (read already = a part that came twice; if our answer got lost, the other side asks)
  if not record or record.answer or record.total ~= total then return end
  record.at = Core.Now()
  if record.parts[part] then return end
  record.parts[part], record.count = rest, record.count + 1
  if record.count == total then ReadWhole(character, id, record) end
end

local function OnAsk(character, records, id, round, total)
  local record = records[id]
  if record and record.answer then return Answer(character, record.answer, id, round, total) end
  if record and record.total ~= total then return end
  AnswerMissing(character, id, round, total, record)
end

local function OnWhisper(_, prefix, text, channel, sender)
  if prefix ~= PREFIX or channel ~= CHANNEL then return end
  local line, id, number, total, rest = text:match(LINE_PATTERN)
  if not line or #id > MAX_ID then return end
  number, total = tonumber(number), tonumber(total)
  if total < 1 or total > MAX_PARTS then return end
  local character, key = PlainName(sender), CharacterKey(sender)

  if line == PART or line == ASK then
    if not accepts(character) then
      if line == PART and total == 1 and ReadText(rest, strangerReaders, character) then
        NoteHeard(key)
        Answer(character, TAKEN, id, 0, total)
      end
      return
    end
    NoteHeard(key)
    incoming[key] = incoming[key] or {}
    if line == PART then
      OnPart(character, incoming[key], id, number, total, rest)
    else
      OnAsk(character, incoming[key], id, number, total)
    end
    return
  end

  -- An answer: only from the one the message is for
  local message = outgoing[id]
  if not message or message.key ~= key then return end
  NoteHeard(key)
  if line == TAKEN then
    Finish(message, true)
  elseif line == REFUSED then
    Finish(message, false, Messages.REFUSED)
  elseif line == MISSING then
    OnMissing(message, number, rest)
  end
end

-- ============================================================================
-- "No player named ..."
-- ============================================================================

local notFoundPattern -- the game's line as a Lua pattern, in the player's language

-- The last such line looked at: { id, text, at, key }. Our event and each chat window ask about the same one.
local lastLine = {}

-- The character a chat line says isn't there (their key), when a whisper of ours caused it, or nil. The game says one
-- line for each whisper, so each of ours takes one: the player's own whisper to the same character gets its line.
local function OurNotFound(text, lineID)
  text = Core.Readable(text)
  local name = type(text) == "string" and text:match(notFoundPattern)
  if not name then return nil end
  if lastLine.id ~= lineID or lastLine.text ~= text or lastLine.at ~= Core.Now() then
    local key = CharacterKey(name)
    local isOurs = table.remove(LateWhispers(key), 1) ~= nil
    lastLine = { id = lineID, text = text, at = Core.Now(), key = isOurs and key or nil }
  end
  return lastLine.key
end

local LINE_ID = 11 -- where a chat event has the line's own number

local function OnSystemLine(_, ...)
  local key = OurNotFound((...), (select(LINE_ID, ...)))
  if key and not (heardAt[key] and Core.Now() - heardAt[key] < HEARD_SECONDS) then MarkOffline(key) end
end

-- Starts listening. mayRead(character) says whether that character's messages count; it is asked for each whisper.
-- Called again, only that answer is replaced.
---@param mayRead fun(character: string): boolean
function Messages.Start(mayRead)
  local isStarted = accepts ~= nil
  accepts = mayRead
  if isStarted then return end
  C_ChatInfo.RegisterAddonMessagePrefix(PREFIX)
  Core.RegisterEvent(Messages, "CHAT_MSG_ADDON", OnWhisper, "hearing from your other account")
  -- "No player named '%s' is ...": everything but the %s (or %1$s) stands for itself
  local before, after = ERR_CHAT_PLAYER_NOT_FOUND_S:match("^(.-)%%[%d%$]*s(.*)$")
  local function Escaped(text) return (text:gsub("%p", "%%%0")) end
  notFoundPattern = "^" .. Escaped(before) .. "(.-)" .. Escaped(after) .. "$"
  Core.RegisterEvent(Messages, "CHAT_MSG_SYSTEM", OnSystemLine, "noticing that your other account is offline")
  -- (a chat window asks the filter for each line it is about to show: true = leave it out)
  ChatFrameUtil.AddMessageEventFilter("CHAT_MSG_SYSTEM",
    Core.Guard(OWNER, "hiding a chat line our own message caused", function(_, _, ...)
      return OurNotFound((...), (select(LINE_ID, ...))) ~= nil
    end))
end
