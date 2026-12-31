--[[
  Messages between a player's own WoW accounts, for Account Sync. Two accounts can only talk in the game, both logged
  in, by addon messages whispered from character to character: 255 bytes each at most, and any can get lost. This
  file makes whole messages of them.

  Nothing is read before Messages.Start, which says whose messages count. Anyone else's are dropped unread and
  unanswered, but for a kind a reader takes from strangers too (Messages.SetStrangerReader)
  A message goes in parts. One of more than one part asks first what the other side misses of it, so an account that is
  offline, or isn't linked back, costs one short whisper. The answer is the parts it misses, "taken" or "refused", and
  the question is asked again until it comes. So a part that is lost, late, twice or out of order does no harm
  A long message is packed first, by the game itself. A client that can't pack sends it as it is, and one that refuses
  a packed message gets it once more unpacked
  What arrives is read as data, never run as code (Core.DataText), and the reader checks everything it is handed
  Two messages can arrive in either order, and one can, rarely, be read twice: a reader must be fine with both
]]

local _, ns = ...
local Core = ns.Core
local DataText = Core.DataText

local Messages = {}
Core.Messages = Messages

-- Why a message didn't get through (onDone's second value)
Messages.OFFLINE = "offline" -- no such character in the game now
--[[
  In the game, but silent: no RoboTools there, one that doesn't listen to us, or one the game holds back in a fight. It
  may have been read all the same: try again later
]]
Messages.NO_ANSWER = "no answer"
Messages.REFUSED = "refused" -- it arrived, and the other side couldn't use it (another version's, say)
Messages.TOO_BIG = "too big"
Messages.NOT_STARTED = "not started"

local OWNER = "Linked Accounts" -- what an error in Account Sync or its messages is logged under
Messages.OWNER = OWNER
local SENDING = "sending to your other account"
local PREFIX, CHANNEL = "RoboToolsSync", "WHISPER"
local PRIORITY = "BULK" -- the limiter's last in line: nobody waits for a setting to cross

-- A whisper: "1<line>:<message id>:<number>:<parts in all>:<the rest>". 1 = this format, and any other is dropped
local LINE_FORMAT = "1%s:%s:%d:%d:%s"
local LINE_PATTERN = "^1(%u):(%x+):(%d+):(%d+):(.*)$"
local PART = "P" -- the number = which part, the rest = its text
local ASK = "Q" -- what do you miss of this message? The number = which question, and its answer says it back
local MISSING = "M" -- the rest = how many parts are missing, and which: "3:4,7,9", or "9:*" for all of them
local TAKEN, REFUSED = "T", "R"
local ALL_PARTS = "*"

local MAX_WHISPER = 255 -- bytes, the game's own limit
local MAX_ID = 12
local MAX_PARTS = 2000
local PART_LENGTH = MAX_WHISPER - #LINE_FORMAT:format(PART, ("f"):rep(MAX_ID), MAX_PARTS, MAX_PARTS, "")
local MAX_LISTED = 40 -- missing parts named in one answer: it has to fit in a whisper. The next answer names more
local CHECKSUM_LENGTH = 8 -- in front of the message's text
local PACKED = "=" -- in front of a text that is packed: no other one starts with it
local PACK_FROM = 400 -- bytes: a shorter one is two whispers at most anyway
local MAX_UNPACKED = 2 ^ 21 -- bytes: a short text can unpack into a huge one

local ANSWER_SECONDS = 5 -- how long an answer may take before we ask again
local MAX_TRIES = 5 -- questions in a row that bring nothing new, before giving up
local NOT_FOUND_SECONDS = 5 -- how long after our whisper the game's "No player named ..." still counts as ours
local HEARD_SECONDS = 2 -- heard from them this lately: such a line is about a whisper from before they came in
local FORGET_SECONDS = 300 -- a message that stopped halfway, or was read, is forgotten after this
local MAX_OPEN = 20 -- messages one character can have halfway at once
local IDLE_SECONDS = 30 -- over that, the one that stood still longest makes room, once it did for this long
local LINE_ID = 11 -- where a chat event has the line's own number

local canRead -- callback(character) -> whether that character's messages count; nil = not started
local readers = {} -- kind -> callback(data, character) -> true when it took it
local strangerReaders = {} -- the same, for the kinds a character whose messages don't count may send too
--[[
  What we are sending, by message id: { id, character, key, text, total, missing = how many parts the other side last
  said it misses, tries, round = the number of the last question, isSending, isHeld = the game holds it back, onDone }
]]
local outgoingMessages = {}
local sessionTag = ("%04x"):format(math.random(0, 0xffff)) -- a reload counts from 1 again: its ids must be new ones
local lastNumber = 0
-- What is coming in, by character key and message id: { total, parts, count, at, answer = TAKEN or REFUSED once read }
local incomingRecords = {}
local whisperTimes = {} -- character key -> when we whispered them, oldest first, the last NOT_FOUND_SECONDS
local heardAt = {} -- character key -> when we last heard from them
local offlineCharacters = {} -- character key -> true: the game said so, and nothing came from them since
local notFoundPattern -- the game's "No player named ..." as a Lua pattern, in the player's language
-- The last such line looked at: { id, text, at, key }. Our event and each chat window ask about the same one
local lastLine = {}

--- Get a character's name as a whisper takes it. On WoW Forever names are unique, so a realm behind it goes
local function GetPlainName(character)
  if Core.IsForever() then
    character = character:gsub("%-.*$", "")
  end

  return strtrim(character)
end

--- Get one text for a character in whatever letter case its name is written, and on WoW Forever with or without a realm
---@param character string
---@return string
function Messages.GetCharacterKey(character)
  return GetPlainName(character):lower()
end

--- Whispers

--- Find one of the game's results for a sent whisper by its name, or nil on a client without them
local function FindResultCode(name)
  local codes = Enum.SendAddonMessageResult
  return codes and codes[name]
end

--- Check whether a send's result is the game's one of this name. Never on a client without them
local function IsResult(result, name)
  return result ~= nil and result == FindResultCode(name)
end

--- Drop a character's whispers too old for a "No player named ..." line, and get the rest
local function PruneWhispers(key)
  local sentTimes = whisperTimes[key] or {}
  whisperTimes[key] = sentTimes
  while sentTimes[1] and Core.GetNow() - sentTimes[1] > NOT_FOUND_SECONDS do
    table.remove(sentTimes, 1)
  end

  return sentTimes
end

--- Note that something came from this character, so they are in the game
local function NoteHeard(key)
  heardAt[key], offlineCharacters[key] = Core.GetNow(), nil
end

--- Whisper one line. onSent(result) runs once it's handed to the game: right away, or when the limiter lets it go
local function SendWhisper(character, line, onSent)
  local key = Messages.GetCharacterKey(character)
  local function OnHandedOver(_, _, result)
    local sentTimes = PruneWhispers(key)
    sentTimes[#sentTimes + 1] = Core.GetNow()
    if onSent then
      onSent(result)
    end
  end

  -- TSM brings ChatThrottleLib. Through it, all addons together stay under the game's limit
  local limiter = ChatThrottleLib
  if limiter and limiter.SendAddonMessage then
    limiter:SendAddonMessage(PRIORITY, PREFIX, line, CHANNEL, character, nil, Core.Guard(OWNER, SENDING, OnHandedOver))
  else
    -- The game drops what is over its limit, and the next question finds out
    OnHandedOver(nil, nil, C_ChatInfo.SendAddonMessage(PREFIX, line, CHANNEL, character))
  end
end

--- Packing

--- Get a message's text packed, or as it is when that's no longer or the game can't
local function PackText(text)
  local encoder = C_EncodingUtil
  if #text < PACK_FROM or not (encoder and encoder.CompressString and encoder.EncodeBase64) then
    return text
  end

  -- The game can give nothing back, or raise an error
  local isPacked, packedText = pcall(function()
    return encoder.EncodeBase64(encoder.CompressString(text))
  end)
  if isPacked and type(packedText) == "string" and packedText ~= "" and #PACKED + #packedText < #text then
    return PACKED .. packedText
  end

  return text
end

--- Unpack a packed text. nil: it isn't one after all
local function UnpackText(packedText)
  local encoder = C_EncodingUtil
  if not (encoder and encoder.DecompressString and encoder.DecodeBase64) then
    return nil
  end

  -- The game can raise an error on a text that isn't packed right
  local isRead, text = pcall(function()
    return encoder.DecompressString(encoder.DecodeBase64(packedText:sub(#PACKED + 1)))
  end)
  if isRead and type(text) == "string" and #text <= MAX_UNPACKED then
    return text
  end
end

--- Sending

--- End a message that is through or given up on, and tell whoever sent it, once
local function Finish(message, ok, reason)
  if outgoingMessages[message.id] ~= message then
    return
  end

  outgoingMessages[message.id] = nil
  if message.onDone then
    Core.RunSafely(OWNER, SENDING, message.onDone, ok, reason)
  end
end

--- Give up everything on its way to a character the game says isn't there
local function MarkOffline(key)
  offlineCharacters[key] = true
  -- Listed first: Finish takes them out of outgoingMessages, and its onDone can put new ones in
  local stoppedMessages = {}
  for _, message in pairs(outgoingMessages) do
    if message.key == key then
      stoppedMessages[#stoppedMessages + 1] = message
    end
  end

  for _, message in ipairs(stoppedMessages) do
    Finish(message, false, Messages.OFFLINE)
  end
end

local SendRound

--- Ask again when no answer comes
local function WaitForAnswer(message)
  local round = message.round
  C_Timer.After(
    ANSWER_SECONDS,
    Core.Guard(OWNER, SENDING, function()
      if outgoingMessages[message.id] ~= message or message.isSending or message.round ~= round then
        return
      end

      -- One the game wouldn't send (it holds addon messages back in some fights) doesn't count: the message waits
      if not message.isHeld then
        message.tries = message.tries + 1
      end

      if message.tries >= MAX_TRIES then
        return Finish(message, false, Messages.NO_ANSWER)
      end

      SendRound(message, {}, true)
    end)
  )
end

--- Build one line of a round: the part with this number, or with none the question
local function BuildLine(message, part)
  if not part then
    return LINE_FORMAT:format(ASK, message.id, message.round, message.total, "")
  end

  local from = (part - 1) * PART_LENGTH + 1
  return LINE_FORMAT:format(PART, message.id, part, message.total, message.text:sub(from, from + PART_LENGTH - 1))
end

--- Whisper these parts of a message, then (shouldAsk) the question what is still missing
---@param message table one of outgoingMessages
---@param parts number[]
---@param shouldAsk boolean
function SendRound(message, parts, shouldAsk)
  message.isSending, message.isHeld = true, false
  -- The same question asked again keeps its number, so a slow answer to the first one still counts
  if #parts > 0 then
    message.round = message.round + 1
  end

  local lineCount, nextLine = #parts + (shouldAsk and 1 or 0), 1

  --- Send the next line once the limiter let the last one go, so one that turns out to be offline gets no more
  local function SendOn()
    while nextLine <= lineCount do
      if outgoingMessages[message.id] ~= message then
        return
      end

      local line = BuildLine(message, parts[nextLine])
      nextLine = nextLine + 1

      -- One that goes at once is back here before SendWhisper returns: the loop takes the next, so calls don't pile up
      local isInside, isSent = true, false
      SendWhisper(message.character, line, function(result)
        isSent = true
        if IsResult(result, "TargetOffline") then
          return MarkOffline(message.key)
        end

        if IsResult(result, "AddOnMessageLockdown") then
          -- Held back by the game: send no more of this round, and ask again later
          message.isHeld, nextLine = true, lineCount + 1
        end

        if not isInside then
          SendOn()
        end
      end)

      isInside = false
      if not isSent then
        return
      end
    end

    if outgoingMessages[message.id] ~= message then
      return
    end

    message.isSending = false
    WaitForAnswer(message)
  end

  SendOn()
end

--- List the part numbers an answer asks for: every part for "*", else the ones it names
local function ListAskedParts(message, numbers)
  local parts = {}
  if numbers == ALL_PARTS then
    for part = 1, message.total do parts[part] = part end
    return parts
  end

  for number in numbers:gmatch("%d+") do
    local part = tonumber(number)
    if part >= 1 and part <= message.total and #parts < MAX_LISTED then
      parts[#parts + 1] = part
    end
  end

  return parts
end

--- Send the parts the other side says it misses again ("3:4,7,9")
local function OnMissing(message, round, missingText)
  local count, numbers = missingText:match("^(%d+):([%d,%*]+)$")
  count = tonumber(count)
  -- Only the answer to the last question counts, and only once: an old one says nothing new
  if message.isSending or round ~= message.round or not count then
    return
  end

  if count < message.missing then
    message.missing, message.tries = count, 0
  else
    message.tries = message.tries + 1
    if message.tries >= MAX_TRIES then
      return Finish(message, false, Messages.NO_ANSWER)
    end
  end

  SendRound(message, ListAskedParts(message, numbers), true)
end

--- Send a message's text, packed or not
local function SendBody(character, body, onDone)
  local text = DataText.CalculateChecksum(body) .. body
  local total = math.ceil(#text / PART_LENGTH)
  if total > MAX_PARTS then
    return false, Messages.TOO_BIG
  end

  -- The game ends a whisper at a zero byte
  if text:find("%z") then
    return false, Messages.REFUSED
  end

  lastNumber = lastNumber + 1
  local message = {
    id = sessionTag .. ("%x"):format(lastNumber),
    character = GetPlainName(character),
    key = Messages.GetCharacterKey(character),
    text = text,
    total = total,
    missing = total + 1,
    tries = 0,
    round = 0,
    onDone = onDone,
  }
  outgoingMessages[message.id] = message

  if total == 1 then
    SendRound(message, { 1 }, false)
  else
    SendRound(message, {}, true)
  end

  return true
end

--[[
  Send data (tables, strings, numbers, true / false) to a character of another account. Messages.SetReader says who
  reads its kind there. onDone(ok, reason) runs once, and can run before this returns. When it can't be sent at all,
  this returns false and the reason, and onDone never runs
]]
---@param character string its full name, spelled as the game does (it tells an e from an accented one)
---@param kind string
---@param data any
---@param onDone fun(ok: boolean, reason: string|nil)|nil
---@return boolean ok
---@return string|nil reason
function Messages.Send(character, kind, data, onDone)
  if not canRead then
    return false, Messages.NOT_STARTED
  end

  local body = DataText.Serialize({ kind = kind, data = data })
  local packedBody = PackText(body)
  if packedBody == body then
    return SendBody(character, body, onDone)
  end

  return SendBody(character, packedBody, function(ok, reason)
    -- An older version can't unpack it, so it gets it as it is
    if reason == Messages.REFUSED and SendBody(character, body, onDone) then
      return
    end

    if onDone then
      onDone(ok, reason)
    end
  end)
end

--- Check whether the game said this character isn't there, and nothing came from them since
---@param character string
---@return boolean
function Messages.IsOffline(character)
  return offlineCharacters[Messages.GetCharacterKey(character)] == true
end

--- Receiving

--[[
  Set who reads a kind of message. callback(data, character) checks everything it is handed and returns true when it
  took it. Anything else, an error too, tells the other side it was refused
]]
---@param kind string
---@param callback fun(data: any, character: string): boolean|nil
function Messages.SetReader(kind, callback)
  readers[kind] = callback
end

--[[
  The same for a kind that fits in one part, from a character whose messages don't count (yet): callback has to make
  sure who it is. What it doesn't take is dropped, and the sender hears nothing
]]
---@param kind string
---@param callback fun(data: any, character: string): boolean|nil
function Messages.SetStrangerReader(kind, callback)
  strangerReaders[kind] = callback
end

--- Whisper an answer. round = the question it answers, 0 when none was asked
local function Answer(character, answer, id, round, total, answerText)
  SendWhisper(character, LINE_FORMAT:format(answer, id, round, total, answerText or ""))
end

--- Say how many parts of a message we miss, and which
local function AnswerMissing(character, id, round, total, record)
  if not record or record.count == 0 then
    return Answer(character, MISSING, id, round, total, total .. ":" .. ALL_PARTS)
  end

  local listedParts = {}
  for part = 1, total do
    if not record.parts[part] then
      listedParts[#listedParts + 1] = part
      if #listedParts == MAX_LISTED then
        break
      end
    end
  end

  Answer(character, MISSING, id, round, total, (total - record.count) .. ":" .. table.concat(listedParts, ","))
end

--- Create a record for a message whose first part just came, or nil when this character has too many halfway
local function CreateRecord(records, id, total)
  local now, openCount, idleID = Core.GetNow(), 0, nil
  for oldID, record in pairs(records) do
    if now - record.at > FORGET_SECONDS then
      records[oldID] = nil
    elseif not record.answer then
      openCount = openCount + 1
      if not idleID or record.at < records[idleID].at then
        idleID = oldID
      end
    end
  end

  if openCount >= MAX_OPEN then
    if now - records[idleID].at < IDLE_SECONDS then
      return nil
    end

    records[idleID] = nil
  end

  records[id] = { total = total, parts = {}, count = 0, at = now }
  return records[id]
end

--- Hand a whole message's text to its kind's reader. Returns whether it took it, or nil for a text mangled on the way
local function ReadText(text, kindReaders, character)
  local body = text:sub(CHECKSUM_LENGTH + 1)
  if DataText.CalculateChecksum(body) ~= text:sub(1, CHECKSUM_LENGTH) then
    return nil
  end

  -- Only what a linked account sends is ever long enough to be packed
  if body:sub(1, #PACKED) == PACKED then
    body = kindReaders == readers and UnpackText(body) or ""
  end

  local message = DataText.Deserialize(body)
  if type(message) ~= "table" or type(message.kind) ~= "string" then
    return false
  end

  local reader = kindReaders[message.kind]
  if not reader then
    return false
  end

  return Core.RunSafely(OWNER, "reading what your other account sent", reader, message.data, character) == true
end

--- Read a message whose parts are all here, and answer it
local function ReadWhole(character, id, record)
  local text = table.concat(record.parts)
  record.parts, record.count = {}, 0
  local isTaken = ReadText(text, readers, character)
  -- Mangled: we have none of it, and say so when asked
  if isTaken == nil then
    return
  end

  record.answer = isTaken and TAKEN or REFUSED
  Answer(character, record.answer, id, 0, record.total)
end

--- Keep a part that came, and read the message once it has them all
local function OnPart(character, records, id, part, total, partText)
  if part < 1 or part > total then
    return
  end

  local record = records[id] or CreateRecord(records, id, total)
  -- Read already: a part that came twice. If our answer got lost, the other side asks
  if not record or record.answer or record.total ~= total then
    return
  end

  record.at = Core.GetNow()
  if record.parts[part] then
    return
  end

  record.parts[part], record.count = partText, record.count + 1
  if record.count == total then
    ReadWhole(character, id, record)
  end
end

--- Answer the question what we miss of a message
local function OnAsk(character, records, id, round, total)
  local record = records[id]
  if record and record.answer then
    return Answer(character, record.answer, id, round, total)
  end

  if record and record.total ~= total then
    return
  end

  AnswerMissing(character, id, round, total, record)
end

--- Read a stranger's message of one part. No answer when no reader takes it
local function ReadFromStranger(character, key, id, partText)
  if ReadText(partText, strangerReaders, character) then
    NoteHeard(key)
    Answer(character, TAKEN, id, 0, 1)
  end
end

--- Take an answer about a message we are sending. It counts only from the one the message is for
local function OnAnswer(key, line, id, number, answerText)
  local message = outgoingMessages[id]
  if not message or message.key ~= key then
    return
  end

  NoteHeard(key)
  if line == TAKEN then
    Finish(message, true)
  elseif line == REFUSED then
    Finish(message, false, Messages.REFUSED)
  elseif line == MISSING then
    OnMissing(message, number, answerText)
  end
end

--- Sort an addon whisper of ours: a part, a question or an answer
local function OnWhisper(_, prefix, text, channel, sender)
  if prefix ~= PREFIX or channel ~= CHANNEL then
    return
  end

  local line, id, number, total, partText = text:match(LINE_PATTERN)
  if not line or #id > MAX_ID then
    return
  end

  number, total = tonumber(number), tonumber(total)
  if total < 1 or total > MAX_PARTS then
    return
  end

  local character, key = GetPlainName(sender), Messages.GetCharacterKey(sender)
  if line ~= PART and line ~= ASK then
    return OnAnswer(key, line, id, number, partText)
  end

  if not canRead(character) then
    -- From a stranger only a kind of one part
    if line == PART and total == 1 then
      ReadFromStranger(character, key, id, partText)
    end

    return
  end

  NoteHeard(key)
  incomingRecords[key] = incomingRecords[key] or {}
  if line == PART then
    OnPart(character, incomingRecords[key], id, number, total, partText)
  else
    OnAsk(character, incomingRecords[key], id, number, total)
  end
end

--- "No player named ..."

--[[
  The game says a character is offline only in this chat line, about a second after the whisper: the send itself returns
  success for them too, not TargetOffline. The line is hidden when our own whisper caused it
]]

--- Match a "No player named ..." line to a whisper of ours, which it uses up. Returns the character's key, or nil
local function MatchNotFoundLine(text, lineID)
  text = Core.GetReadable(text)
  local name = type(text) == "string" and text:match(notFoundPattern)
  if not name then
    return nil
  end

  -- The game says one line for each whisper, so each of ours takes one. The player's own whisper keeps its line
  if lastLine.id ~= lineID or lastLine.text ~= text or lastLine.at ~= Core.GetNow() then
    local key = Messages.GetCharacterKey(name)
    local isOurs = table.remove(PruneWhispers(key), 1) ~= nil
    lastLine = { id = lineID, text = text, at = Core.GetNow(), key = isOurs and key or nil }
  end

  return lastLine.key
end

--- Take the game's offline line as the end of what we are sending to that character
local function OnSystemLine(_, ...)
  local key = MatchNotFoundLine((...), (select(LINE_ID, ...)))
  if not key then
    return
  end

  local isJustHeard = heardAt[key] and Core.GetNow() - heardAt[key] < HEARD_SECONDS
  if not isJustHeard then
    MarkOffline(key)
  end
end

--- Build the pattern that finds the name in the game's "No player named '%s' is ..."
local function BuildNotFoundPattern()
  -- Everything but the %s (or %1$s) stands for itself
  local before, after = ERR_CHAT_PLAYER_NOT_FOUND_S:match("^(.-)%%[%d%$]*s(.*)$")
  local function EscapePattern(text) return (text:gsub("%p", "%%%0")) end

  return "^" .. EscapePattern(before) .. "(.-)" .. EscapePattern(after) .. "$"
end

--- Start listening. callback(character) is asked for each part and question. Called again, it only replaces that answer
---@param callback fun(character: string): boolean
function Messages.Start(callback)
  local isStarted = canRead ~= nil
  canRead = callback
  if isStarted then
    return
  end

  C_ChatInfo.RegisterAddonMessagePrefix(PREFIX)
  Core.RegisterEvent(Messages, "CHAT_MSG_ADDON", OnWhisper, "hearing from your other account")

  notFoundPattern = BuildNotFoundPattern()
  Core.RegisterEvent(Messages, "CHAT_MSG_SYSTEM", OnSystemLine, "noticing that your other account is offline")

  -- A chat window asks the filter for each line it is about to show: true = leave it out
  ChatFrameUtil.AddMessageEventFilter(
    "CHAT_MSG_SYSTEM",
    Core.Guard(OWNER, "hiding a chat line our own message caused", function(_, _, ...)
      return MatchNotFoundLine((...), (select(LINE_ID, ...))) ~= nil
    end)
  )
end
