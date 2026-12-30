--[[
  Account Sync's one merge rule: of two accounts' values for a setting the later change is right, on every account and
  in whatever order they meet. This file checks what comes in and saves it, while the settings are watched. It sends
  nothing (Sharing.lua does).

  An entry is what an account says of one setting: { at, account, value, sum }. No value = it isn't there, sum = the
  value's hash. The later at wins, then the higher account ID, then the higher sum. at is the server's time, or:
    0: nobody changed it since the accounts were linked. Every setting without a stamp, also one that isn't there
    below 0: given up. What an account had before it joined, or what an unlinked one changed after it was out. Whatever
      the others say of it wins, "it isn't there" included. An account let in by one that was new itself gives up more
      (-2 and on), and what a new account doesn't have counts for as little as what it has
  A deleted setting keeps its stamp, with gone = true: for the link it isn't there, also when this account made it again
  by itself
]]

local _, ns = ...
local Core = ns.Core
local AccountSync = Core.AccountSync
local DataText = Core.DataText
local Members = AccountSync.Members

local Settings = {}
AccountSync.Settings = Settings

local OWNER = Core.Messages.OWNER -- what an error here is logged under
local UNCHANGED, GIVEN_UP = 0, -1 -- an entry's at when it's no time
Settings.MOST_NEW = 100 -- how far below 0 an at can go
local NOBODY = "" -- the account of such an entry
local NO_SUM = "" -- the sum of a setting that isn't there, under every other
local STAMP_FORMAT, STAMP_PATTERN = "%d:%s:%s", "^(%-?%d+):(%x*):(%x*)$" -- at, account, sum
local ANY_KEY = AccountSync.ANY_KEY -- a part of a path: any key
local MAX_KEY = 200 -- bytes in a setting's key (a realm and faction, an item)
local MAX_VALUE = 100000 -- bytes of one setting as text
local SAVING = "saving a setting from your other account"

local arrivedListeners = Core.Listeners.NewList(OWNER, "showing the settings from your other account")

--- Make the entry of a setting that a list leaves out. newLevel is that account's isNew (AccountSync.lua), or nil
local function CreateMissingEntry(newLevel)
  return { at = -(newLevel or 0), account = NOBODY, sum = NO_SUM }
end

--- What this account says of each setting

local entriesByLine = {} -- crossLine (AccountSync.GetCrossLines) -> { key -> its entry }, as of the last look

--- Forget the entries. Call it when a setting or a stamp changed
function Settings.ForgetEntries()
  entriesByLine = {}
end

--- Get the stamps of a line of crosses
local function ReadStamps(link, moduleName, path)
  local lines = type(link.stamps) == "table" and link.stamps[moduleName]
  local stamps = type(lines) == "table" and lines[path]
  return type(stamps) == "table" and stamps or nil
end

--- Get a saved stamp, or nil when there is none that can be read
local function ReadStamp(stamps, key)
  local stamp = stamps and type(key) == "string" and stamps[key]
  if
    type(stamp) == "table"
    and type(stamp.at) == "number"
    and stamp.at == math.floor(stamp.at)
    and (stamp.account == NOBODY or Members.IsID(stamp.account))
  then
    return stamp
  end
end

--- Save an entry's stamp, or clear it when the entry says no more than a missing one would
local function SetStamp(link, M, crossLine, key, entry)
  local stamps = AccountSync.EnsureStamps(link, M, crossLine)
  if entry.at == UNCHANGED or (entry.at < UNCHANGED and entry.value == nil) then
    stamps[key] = nil
  else
    stamps[key] = { at = entry.at, account = entry.account, gone = entry.value == nil or nil }
  end
end

local function CalculateSum(value)
  return value == nil and NO_SUM or DataText.CalculateHash(DataText.Serialize(value))
end

--- Get every entry of a line of crosses, by key
local function GetEntries(link, M, crossLine)
  if entriesByLine[crossLine] then
    return entriesByLine[crossLine]
  end

  local seenValues = AccountSync.GetSeen(M, crossLine) or {}
  local stamps, entries = ReadStamps(link, M.name, crossLine.path), {}
  local function NoteEntry(key)
    local stamp = ReadStamp(stamps, key)
    local value = seenValues[key]
    -- Deleted for the link, also when this account made it again by itself
    if stamp and stamp.gone then
      value = nil
    end

    entries[key] = {
      at = stamp and stamp.at or UNCHANGED,
      account = stamp and stamp.account or NOBODY,
      value = value,
      sum = CalculateSum(value),
    }
  end

  for key in pairs(seenValues) do NoteEntry(key) end
  for key in pairs(stamps or {}) do
    if ReadStamp(stamps, key) and not entries[key] then
      NoteEntry(key)
    end
  end

  entriesByLine[crossLine] = entries
  return entries
end

--- Check whether an entry wins over another one of the same setting
local function IsLater(entry, otherEntry)
  if entry.at ~= otherEntry.at then
    return entry.at > otherEntry.at
  end

  if entry.account ~= otherEntry.account then
    return entry.account > otherEntry.account
  end

  return entry.sum > otherEntry.sum
end

--- Run callback(M, crossLine) on every line of crosses that is watched
local function ForEachLine(callback)
  for _, M in ipairs(Core.GetModulesOnOwnSettings()) do
    for _, crossLine in ipairs(AccountSync.GetCrossLines(M)) do
      if AccountSync.GetSeen(M, crossLine) then
        callback(M, crossLine)
      end
    end
  end
end

--- Get target[key], made when it isn't there yet
local function EnsureTable(target, key)
  if target[key] == nil then
    target[key] = {}
  end
  return target[key]
end

--- Get a module's part of a message, made when there is none: its settings' schema, and something for each line
local function EnsureModulePart(modules, M)
  if not modules[M.name] then
    modules[M.name] = { schema = M.spec.schema or 0, lines = {} }
  end
  return modules[M.name]
end

--- Build the short text of each of a line's entries, by key: everything but the value
local function BuildStampTexts(link, M, crossLine)
  local stampTexts = {}
  for key, entry in pairs(GetEntries(link, M, crossLine)) do
    stampTexts[key] = STAMP_FORMAT:format(entry.at, entry.account, entry.sum)
  end

  return stampTexts
end

--- Get a short text for each line of crosses, the same on two accounts that agree on all of its settings
---@param link table
---@return table modules
function Settings.GetLines(link)
  local modules = {}
  ForEachLine(function(M, crossLine)
    local lineHash = DataText.CalculateHash(DataText.Serialize(BuildStampTexts(link, M, crossLine)))
    EnsureModulePart(modules, M).lines[crossLine.path] = lineHash
  end)

  return modules
end

--- Get one short text for all of it, the same on two accounts that agree on everything
---@param link table
---@return string
function Settings.GetState(link)
  return DataText.CalculateHash(DataText.Serialize(Settings.GetLines(link)))
end

--- Two accounts compared

--- Run callback(M, crossLine, theirs) on each line of another account's message that we have too. False for a bad one
local function ForEachShared(modules, callback)
  if type(modules) ~= "table" then
    return false
  end

  for _, modulePart in pairs(modules) do
    if type(modulePart) ~= "table" or type(modulePart.schema) ~= "number" or type(modulePart.lines) ~= "table" then
      return false
    end
  end

  -- A module that another version saves differently waits until both have the same one
  ForEachLine(function(M, crossLine)
    local modulePart = modules[M.name]
    if modulePart and modulePart.schema == (M.spec.schema or 0) and modulePart.lines[crossLine.path] ~= nil then
      callback(M, crossLine, modulePart.lines[crossLine.path])
    end
  end)

  return true
end

--- List our entries, without values, where another account's Settings.GetLines differ from ours. nil: it can't be read
---@param link table
---@param theirLines any the other account's Settings.GetLines
---@return table|nil modules
function Settings.ListDifferingStamps(link, theirLines)
  local ownLines, modules = Settings.GetLines(link), {}
  -- Every module is in it, also with nothing to say: its schema tells the other side who is behind
  ForEachLine(function(M) EnsureModulePart(modules, M) end)
  local isRead = ForEachShared(theirLines, function(M, crossLine, line)
    if line ~= ownLines[M.name].lines[crossLine.path] then
      modules[M.name].lines[crossLine.path] = BuildStampTexts(link, M, crossLine)
    end
  end)

  return isRead and modules or nil
end

--- Read a setting's text from another account's stamps as an entry without a value, or nil when it isn't one
local function ReadStampText(text)
  local changedAt, account, sum = tostring(text):match(STAMP_PATTERN)
  if not changedAt then
    return nil
  end

  return { at = tonumber(changedAt), account = account, sum = sum }
end

--- Compare one line of their stamps with our entries, and note which keys are later here or there. False: unreadable
local function CompareLine(ownEntries, stampTexts, ownMissingEntry, theirMissingEntry, noteLater, noteWanted)
  if type(stampTexts) ~= "table" then
    return false
  end

  for key, text in pairs(stampTexts) do
    local entry = ReadStampText(text)
    if not entry or type(key) ~= "string" then
      return false
    end

    if IsLater(entry, ownEntries[key] or ownMissingEntry) then
      noteWanted(key)
    end

    if IsLater(ownEntries[key] or ownMissingEntry, entry) then
      noteLater(key)
    end
  end

  for key, entry in pairs(ownEntries) do
    if stampTexts[key] == nil then
      if IsLater(entry, theirMissingEntry) then
        noteLater(key)
      end

      if IsLater(theirMissingEntry, entry) then
        noteWanted(key)
      end
    end
  end

  return true
end

--- Compare another account's ListDifferingStamps with ours: what we have later, and what they have. nil: unreadable
---@param link table
---@param theirStamps any
---@param theirNewLevel number|nil how new that account says it is (its link's isNew)
---@return table|nil later
---@return table|nil wanted
function Settings.Compare(link, theirStamps, theirNewLevel)
  local ourLater, wanted, isGood = {}, {}, true
  local ownMissingEntry, theirMissingEntry = CreateMissingEntry(link.isNew), CreateMissingEntry(theirNewLevel)
  local function NoteSetting(list, M, crossLine, key)
    EnsureTable(EnsureTable(list, M.name), crossLine.path)[key] = true
  end

  local isRead = ForEachShared(theirStamps, function(M, crossLine, stampTexts)
    local function NoteLater(key) NoteSetting(ourLater, M, crossLine, key) end
    local function NoteWanted(key) NoteSetting(wanted, M, crossLine, key) end

    local ownEntries = GetEntries(link, M, crossLine)
    if not CompareLine(ownEntries, stampTexts, ownMissingEntry, theirMissingEntry, NoteLater, NoteWanted) then
      isGood = false
    end
  end)

  if not isRead or not isGood then
    return nil
  end

  return ourLater, wanted
end

--- Put one entry, value and all, into a message. Returns about how long it is as text, 0 when we don't watch that line
---@param link table
---@param modules table the message so far
---@param moduleName string
---@param path string
---@param key string
---@return number length
function Settings.AddEntry(link, modules, moduleName, path, key)
  local length = 0
  ForEachLine(function(M, crossLine)
    if M.name ~= moduleName or crossLine.path ~= path then
      return
    end

    local entry = GetEntries(link, M, crossLine)[key] or CreateMissingEntry(link.isNew)
    local sentEntry = { value = entry.value }
    if entry.at ~= UNCHANGED then
      sentEntry.at, sentEntry.account = entry.at, entry.account
    end

    EnsureTable(EnsureModulePart(modules, M).lines, path)[key] = sentEntry
    length = #DataText.Serialize(sentEntry) + #key
  end)

  return length
end

--- Taking what another account has

--- Check whether a value is a text of up to this many bytes, with no line breaks or other control characters
---@param value any
---@param maxLength number
---@return boolean
function AccountSync.IsText(value, maxLength)
  return type(value) == "string" and #value <= maxLength and not value:find("%c")
end

--- Read an entry from a message, or nil when any of it isn't right
local function ReadEntry(link, crossLine, key, theirEntry)
  if type(theirEntry) ~= "table" then
    return nil
  end

  local changedAt, account, value = theirEntry.at or UNCHANGED, theirEntry.account or NOBODY, theirEntry.value
  if
    type(changedAt) ~= "number"
    or changedAt ~= math.floor(changedAt)
    or changedAt < -Settings.MOST_NEW
    or changedAt > GetServerTime() + Members.MAX_AHEAD
  then
    return nil
  end

  if changedAt > UNCHANGED then
    -- What an unlinked account changed after it was out doesn't count
    if not Members.IsID(account) or (link.removed[account] and changedAt > link.removed[account]) then
      return nil
    end
  elseif account ~= NOBODY then
    return nil
  end

  if crossLine.hasKey and (key == "" or not AccountSync.IsText(key, MAX_KEY)) then
    return nil
  end

  if not crossLine.hasKey and key ~= "" then
    return nil
  end

  -- A line without a check takes no value
  if
    value ~= nil and (not crossLine.check or #DataText.Serialize(value) > MAX_VALUE or not crossLine.check(value, key))
  then
    return nil
  end

  return { at = changedAt, account = account, value = value, sum = CalculateSum(value) }
end

--- Get the saved key a part of a path stands for, in the setting with this key
local function GetSavedKey(part, key)
  if part == ANY_KEY then
    return key
  end

  return part
end

--- Write a value into the module's saved settings, nil to take it out
local function PutValue(M, crossLine, key, value)
  if crossLine.saves then
    value = crossLine.saves(value)
  elseif type(value) == "table" then
    value = Core.Copy(value)
  end

  local saved, parts = M.db.saved, crossLine.parts
  for depth = 1, #parts - 1 do
    local savedKey = GetSavedKey(parts[depth], key)
    if type(saved[savedKey]) ~= "table" then
      if value == nil then
        return
      end

      saved[savedKey] = {}
    end

    saved = saved[savedKey]
  end

  saved[GetSavedKey(parts[#parts], key)] = value
end

--[[
  Run callback() after settings from another account were saved, once for all that came together. Whatever shows or uses
  a shared setting has to read it again there. Never while the player is busy (AccountSync.IsPlayerBusy), and what
  callback writes into a setting that crosses is no change of the player's
]]
---@param callback fun()
function AccountSync.OnSettingsArrived(callback)
  arrivedListeners.Add(callback)
end

--- Add one line's entries from a message to latestEntries, where they beat ours and those of earlier messages
local function NoteLaterEntries(link, M, crossLine, theirEntries, latestEntries)
  local ownEntries = GetEntries(link, M, crossLine)
  if type(theirEntries) ~= "table" then
    return
  end

  for key, theirEntry in pairs(theirEntries) do
    local entry, takenEntries = ReadEntry(link, crossLine, key, theirEntry), EnsureTable(latestEntries, crossLine)
    if entry then
      local bestEntry
      if takenEntries[key] then
        bestEntry = takenEntries[key].entry
      else
        bestEntry = ownEntries[key] or CreateMissingEntry(link.isNew)
      end

      if IsLater(entry, bestEntry) then
        takenEntries[key] = { M = M, entry = entry }
      end
    end
  end
end

--- Check whether any setting has an entry to save
local function HasEntries(latestEntries)
  for _, takenEntries in pairs(latestEntries) do
    if next(takenEntries) ~= nil then
      return true
    end
  end

  return false
end

--- Save the entries taken from another account, with their stamps. Returns whether a saved setting was written
local function SaveEntries(link, latestEntries)
  local isWritten = false
  local function WriteValue(M, crossLine, key, value)
    PutValue(M, crossLine, key, value)
    isWritten = true
    return true
  end

  for crossLine, takenEntries in pairs(latestEntries) do
    local values
    for key, change in pairs(takenEntries) do
      values = values or AccountSync.GetValues(change.M, crossLine)
      local value = change.entry.value
      -- One that couldn't be saved gets no stamp
      if
        Core.IsSame(values[key], value)
        or Core.RunSafely(OWNER, SAVING, WriteValue, change.M, crossLine, key, value)
      then
        SetStamp(link, change.M, crossLine, key, change.entry)
      end
    end
  end

  return isWritten
end

--- Save what other accounts have later than ours. Returns whether anything was, or nil when no message can be read
---@param link table
---@param messages any[] what "give" messages hold, one or more
---@param isLeaving boolean|nil the game is logging out: saved, shown nowhere
---@return boolean|nil
function Settings.Take(link, messages, isLeaving)
  local latestEntries, isRead = {}, false -- [crossLine][key] = { M, entry }: one setting can be in several messages
  for _, modules in ipairs(messages) do
    isRead = ForEachShared(modules, function(M, crossLine, theirEntries)
      NoteLaterEntries(link, M, crossLine, theirEntries, latestEntries)
    end) or isRead
  end

  if not isRead then
    return nil
  end

  if not HasEntries(latestEntries) then
    return false
  end

  AccountSync.RunUnstamped(function()
    local isWritten = SaveEntries(link, latestEntries)
    if not isWritten or isLeaving then
      return
    end

    Core.Suggest.Clear() -- it's worked out from the marks and the levers
    arrivedListeners.Tell()
  end)

  Settings.ForgetEntries()
  return true
end

--- Giving up what this account has

--- Give up all this account had, as it joins others: whatever they say of a setting wins
---@param link table
function Settings.GiveUpAll(link)
  link.stamps = {}
  ForEachLine(function(M, crossLine)
    for key in pairs(AccountSync.GetSeen(M, crossLine)) do
      AccountSync.EnsureStamps(link, M, crossLine)[key] = { at = -link.isNew, account = NOBODY }
    end
  end)

  Settings.ForgetEntries()
end

--- Give up the stamps of one line that an unlinked account made after it was out. Returns whether there was any
local function GiveUpStamps(link, stamps)
  local hasGivenUp = false
  for key in pairs(stamps) do
    local stamp = ReadStamp(stamps, key)
    local removedAt = stamp and link.removed[stamp.account]
    -- It came through an account that hadn't heard yet
    if removedAt and stamp.at > removedAt then
      stamp.at, stamp.account, hasGivenUp = GIVEN_UP, NOBODY, true
    end
  end

  return hasGivenUp
end

--- Give up what an unlinked account changed after it was out. Returns whether there was any
---@param link table
---@return boolean
function Settings.GiveUpUnlinked(link)
  local hasGivenUp = false
  for _, lines in pairs(type(link.stamps) == "table" and link.stamps or {}) do
    for _, stamps in pairs(type(lines) == "table" and lines or {}) do
      if type(stamps) == "table" then
        hasGivenUp = GiveUpStamps(link, stamps) or hasGivenUp
      end
    end
  end

  if hasGivenUp then
    Settings.ForgetEntries()
  end

  return hasGivenUp
end

--- Check whether the player changed or deleted a setting on any linked account since they were linked
---@param path string
---@param key string
---@return boolean
function Settings.WasChanged(path, key)
  local link = AccountSync.GetSavedLink()
  for moduleName in pairs(link and type(link.stamps) == "table" and link.stamps or {}) do
    local stamp = ReadStamp(ReadStamps(link, moduleName, path), key)
    if stamp and stamp.at > UNCHANGED then
      return true
    end
  end

  return false
end
