-- RoboToolsCore, back end: Account Sync's one merge rule. Every linked account keeps, for each setting that crosses,
-- when it last changed and on which account; of two that differ the later one is right, on every account and in
-- whatever order they meet, so all of them end up the same. This file is that rule, the check of what comes in and the
-- write into the saved settings, after which every window and page shows them (AccountSync.OnArrived). It sends nothing
-- (Sharing.lua does), and only works while the settings are watched.
--
-- An entry is what an account says of one setting: { at, account, value (nil = it isn't there), sum = the value's
-- hash }. The later at wins; then the higher account ID; then the higher sum. at is the server's time, but for:
--   0 = nobody changed it since the accounts were linked. Every setting without a stamp, also one that isn't there.
--   below 0 = given up: what an account had before it joined, or what an unlinked account changed after it was out.
--     Whatever the others say of it wins, "it isn't there" included. An account that joined one that was new itself
--     gives up more (-2 and on), and what a new account doesn't have counts for as little as what it has.
--
-- Deleted settings keep their stamp, with gone = true: for the link the setting isn't there, also when something
-- on this account made it again by itself.

local _, ns = ...
local Core = ns.Core
local AccountSync = Core.AccountSync
local DataText = Core.DataText
local Members = AccountSync.Members

local Settings = {}
AccountSync.Settings = Settings

local OWNER = "Linked Accounts" -- (what an error here is logged under)
local UNCHANGED, GIVEN_UP = 0, -1 -- an entry's at, when it is no time
Settings.MOST_NEW = 100 -- the lowest at there is is this below 0
local NOBODY = "" -- the account of such an entry
local NO_SUM = "" -- the sum of a setting that isn't there: under every other
local STAMP_FORMAT, STAMP_PATTERN = "%d:%s:%s", "^(%-?%d+):(%x*):(%x*)$" -- at, account, sum: an entry, but its value
local ANY_KEY = "*" -- a part of a line's path: any key
local MAX_KEY = 200 -- characters in a setting's key (a realm and faction, an item)
local MAX_VALUE = 100000 -- characters of one setting as text

local arrived = Core.Listeners.New(OWNER, "showing the settings from your other account")

-- What a list of entries says of a setting by leaving it out. isNew = the account's (AccountSync.lua), nil = it isn't.
local function NotThere(isNew)
  return { at = -(isNew or 0), account = NOBODY, sum = NO_SUM }
end

-- ============================================================================
-- What this account says of each setting
-- ============================================================================

local entriesOf = {} -- setting (AccountSync.SettingsOf) -> { key -> its entry }, as of the last look

-- A setting or a stamp changed: the entries are worked out again
function Settings.Changed()
  entriesOf = {}
end

-- The stamps of one line of crosses, or nil
local function StampsOf(link, moduleName, path)
  local lines = type(link.stamps) == "table" and link.stamps[moduleName]
  local stamps = type(lines) == "table" and lines[path]
  return type(stamps) == "table" and stamps or nil
end

-- A stamp as it was saved, or nil when there is none that can be read
local function ReadStamp(stamps, key)
  local stamp = stamps and type(key) == "string" and stamps[key]
  if type(stamp) == "table" and type(stamp.at) == "number" and stamp.at == math.floor(stamp.at)
    and (stamp.account == NOBODY or Members.IsID(stamp.account)) then
    return stamp
  end
end

local function SetStamp(link, M, setting, key, entry)
  local stamps = AccountSync.StampsFor(link, M, setting)
  if entry.at == UNCHANGED or (entry.at < UNCHANGED and entry.value == nil) then
    stamps[key] = nil
  else
    stamps[key] = { at = entry.at, account = entry.account, gone = entry.value == nil or nil }
  end
end

local function SumOf(value)
  return value == nil and NO_SUM or DataText.Hash(DataText.Serialize(value))
end

-- Every entry of one line of crosses, by key
local function EntriesOf(link, M, setting)
  if entriesOf[setting] then return entriesOf[setting] end
  local seen, stamps, entries = AccountSync.Seen(M, setting) or {}, StampsOf(link, M.name, setting.path), {}
  local function Add(key)
    local stamp = ReadStamp(stamps, key)
    local value = seen[key]
    if stamp and stamp.gone then value = nil end
    entries[key] = { at = stamp and stamp.at or UNCHANGED, account = stamp and stamp.account or NOBODY, value = value,
      sum = SumOf(value) }
  end
  for key in pairs(seen) do Add(key) end
  for key in pairs(stamps or {}) do
    if ReadStamp(stamps, key) and not entries[key] then Add(key) end
  end
  entriesOf[setting] = entries
  return entries
end

local function IsLater(entry, other)
  if entry.at ~= other.at then return entry.at > other.at end
  if entry.account ~= other.account then return entry.account > other.account end
  return entry.sum > other.sum
end

-- Every line of crosses that is watched: runs fn(M, setting) on each
local function EachLine(fn)
  for _, M in ipairs(Core.ModulesOnOwnSettings()) do
    for _, setting in ipairs(AccountSync.SettingsOf(M)) do
      if AccountSync.Seen(M, setting) then fn(M, setting) end
    end
  end
end

-- target[key], made when it isn't there yet
local function Under(target, key)
  if target[key] == nil then target[key] = {} end
  return target[key]
end

-- What a message says of a module: its settings' schema, and something for each line
local function ForModule(modules, M)
  if not modules[M.name] then modules[M.name] = { schema = M.spec.schema or 0, lines = {} } end
  return modules[M.name]
end

-- A short text for each line of crosses, the same on two accounts that agree on all of its settings:
-- { [module name] = { schema, lines = { [path] = text } } }
---@param link table
---@return table modules
function Settings.Lines(link)
  local modules = {}
  EachLine(function(M, setting)
    local stamped = {}
    for key, entry in pairs(EntriesOf(link, M, setting)) do
      stamped[key] = STAMP_FORMAT:format(entry.at, entry.account, entry.sum)
    end
    ForModule(modules, M).lines[setting.path] = DataText.Hash(DataText.Serialize(stamped))
  end)
  return modules
end

-- One short text for all of it: the same on two accounts that agree on everything
---@param link table
---@return string
function Settings.State(link)
  return DataText.Hash(DataText.Serialize(Settings.Lines(link)))
end

-- ============================================================================
-- Two accounts compared
-- ============================================================================

-- Runs fn(M, setting, theirs) on each line in another account's message that this one has too, saved the same way
-- (a module whose settings another version saves differently waits until both have the same one). Returns false when
-- the message isn't one.
local function EachShared(modules, fn)
  if type(modules) ~= "table" then return false end
  for _, module in pairs(modules) do
    if type(module) ~= "table" or type(module.schema) ~= "number" or type(module.lines) ~= "table" then return false end
  end
  EachLine(function(M, setting)
    local module = modules[M.name]
    if module and module.schema == (M.spec.schema or 0) and module.lines[setting.path] ~= nil then
      fn(M, setting, module.lines[setting.path])
    end
  end)
  return true
end

-- Which entries this account has (without their values) in every line where another one's Lines differ from ours:
-- { [module name] = { schema, lines = { [path] = { [key] = text } } } }, or nil when theirs can't be read. Every
-- module is in it, with no lines when there is nothing to say: its schema tells the other side who is behind.
---@param link table
---@param theirs any the other account's Settings.Lines
---@return table|nil modules
function Settings.Stamps(link, theirs)
  local mine, modules = Settings.Lines(link), {}
  EachLine(function(M) ForModule(modules, M) end)
  local isRead = EachShared(theirs, function(M, setting, line)
    if line == mine[M.name].lines[setting.path] then return end
    local stamped = {}
    for key, entry in pairs(EntriesOf(link, M, setting)) do
      stamped[key] = STAMP_FORMAT:format(entry.at, entry.account, entry.sum)
    end
    modules[M.name].lines[setting.path] = stamped
  end)
  return isRead and modules or nil
end

-- Compares another account's Settings.Stamps with ours. Returns two lists of settings, { [module name] = { [path] =
-- { [key] = true } } }: those this account has a later entry for, and those the other one has. nil = can't be read.
---@param link table
---@param theirs any
---@param theirNew number|nil how new that account says it is (its link's isNew)
---@return table|nil later
---@return table|nil wanted
function Settings.Compare(link, theirs, theirNew)
  local later, wanted, isGood = {}, {}, true
  local notHere, notThere = NotThere(link.isNew), NotThere(theirNew)
  local function Note(list, M, setting, key) Under(Under(list, M.name), setting.path)[key] = true end
  local isRead = EachShared(theirs, function(M, setting, stamped)
    if type(stamped) ~= "table" then isGood = false return end
    local mine = EntriesOf(link, M, setting)
    for key, text in pairs(stamped) do
      local changedAt, account, sum = tostring(text):match(STAMP_PATTERN)
      if not changedAt or type(key) ~= "string" then isGood = false return end
      local entry = { at = tonumber(changedAt), account = account, sum = sum }
      if IsLater(entry, mine[key] or notHere) then Note(wanted, M, setting, key) end
      if IsLater(mine[key] or notHere, entry) then Note(later, M, setting, key) end
    end
    for key, entry in pairs(mine) do
      if stamped[key] == nil then
        if IsLater(entry, notThere) then Note(later, M, setting, key) end
        if IsLater(notThere, entry) then Note(wanted, M, setting, key) end
      end
    end
  end)
  if not isRead or not isGood then return nil end
  return later, wanted
end

-- Puts one entry, value and all, into a message: { [module name] = { schema, lines = { [path] = { [key] = entry } } }
-- }. Returns about how long it is as text; 0 when this account has no such setting.
---@param link table
---@param modules table the message so far
---@param moduleName string
---@param path string
---@param key string
---@return number length
function Settings.AddEntry(link, modules, moduleName, path, key)
  local length = 0
  EachLine(function(M, setting)
    if M.name ~= moduleName or setting.path ~= path then return end
    local entry = EntriesOf(link, M, setting)[key] or NotThere(link.isNew)
    local said = { value = entry.value }
    if entry.at ~= UNCHANGED then said.at, said.account = entry.at, entry.account end
    Under(ForModule(modules, M).lines, path)[key] = said
    length = #DataText.Serialize(said) + #key
  end)
  return length
end

-- ============================================================================
-- Taking what another account has
-- ============================================================================

-- Whether a value is a text of up to so many characters, with no line breaks or other control characters
---@param value any
---@param maxLength number
---@return boolean
function AccountSync.IsText(value, maxLength)
  return type(value) == "string" and #value <= maxLength and not value:find("%c")
end

-- An entry from a message, or nil when any of it isn't right: a time to come, an unlinked account's change from after
-- it was out, a value the setting can't have
local function ReadEntry(link, setting, key, said)
  if type(said) ~= "table" then return nil end
  local changedAt, account, value = said.at or UNCHANGED, said.account or NOBODY, said.value
  if type(changedAt) ~= "number" or changedAt ~= math.floor(changedAt) or changedAt < -Settings.MOST_NEW
    or changedAt > GetServerTime() + Members.MAX_AHEAD then
    return nil
  end
  if changedAt > UNCHANGED then
    if not Members.IsID(account) or (link.removed[account] and changedAt > link.removed[account]) then return nil end
  elseif account ~= NOBODY then
    return nil
  end
  if setting.hasKey and (key == "" or not AccountSync.IsText(key, MAX_KEY)) then return nil end
  if not setting.hasKey and key ~= "" then return nil end
  if value ~= nil and (not setting.check or #DataText.Serialize(value) > MAX_VALUE
    or not setting.check(value, key)) then
    return nil
  end
  return { at = changedAt, account = account, value = value, sum = SumOf(value) }
end

-- Writes a value into the module's saved settings (nil takes it out)
local function Put(M, setting, key, value)
  if setting.saves then
    value = setting.saves(value)
  elseif type(value) == "table" then
    value = Core.Copy(value)
  end
  local saved, parts = M.db.saved, setting.parts
  for depth, part in ipairs(parts) do
    if part == ANY_KEY then part = key end
    if depth == #parts then
      saved[part] = value
    else
      if type(saved[part]) ~= "table" then
        if value == nil then return end
        saved[part] = {}
      end
      saved = saved[part]
    end
  end
end

-- fn() runs after settings from another account were saved, once for all that came together: whatever shows a shared
-- setting, or a Suggest worked out from one, reads it again. Never while the player is in the middle of something
-- (AccountSync.IsPlayerBusy). What a listener writes into a setting that crosses is no change of the player's.
---@param fn fun()
function AccountSync.OnArrived(fn)
  arrived.Add(fn)
end

-- Takes from another account's entries those later than ours. What can't be right is left out, the rest is taken.
-- Returns whether anything was, or nil when none of the messages can be read.
---@param link table
---@param messages any[] what "give" messages hold, one or more
---@param isLeaving boolean|nil the game is logging out: saved, shown nowhere
---@return boolean|nil
function Settings.Take(link, messages, isLeaving)
  local latest, isRead = {}, false -- latest[setting][key] = { M, entry }: one setting can be in several messages
  for _, modules in ipairs(messages) do
    isRead = EachShared(modules, function(M, setting, entries)
      local mine = EntriesOf(link, M, setting)
      for key, said in pairs(type(entries) == "table" and entries or {}) do
        local entry, taken = ReadEntry(link, setting, key, said), Under(latest, setting)
        if entry and IsLater(entry, taken[key] and taken[key].entry or mine[key] or NotThere(link.isNew)) then
          taken[key] = { M = M, entry = entry }
        end
      end
    end) or isRead
  end
  if not isRead then return nil end
  local isAny = false
  for _, taken in pairs(latest) do isAny = isAny or next(taken) ~= nil end
  if not isAny then return false end
  AccountSync.ByItself(function()
    local isWritten = false
    local function Write(M, setting, values, key, value)
      return Core.Same(values[key], value)
        or Core.SafeCall(OWNER, "saving a setting from your other account", function()
          Put(M, setting, key, value)
          isWritten = true
          return true
        end)
    end
    for setting, taken in pairs(latest) do
      local values
      for key, change in pairs(taken) do
        values = values or AccountSync.ValuesOf(change.M, setting)
        if Write(change.M, setting, values, key, change.entry.value) then
          SetStamp(link, change.M, setting, key, change.entry)
        end
      end
    end
    if not isWritten or isLeaving then return end
    Core.Suggest.Clear() -- (worked out from the marks and the levers)
    arrived.Tell()
  end)
  Settings.Changed()
  return true
end

-- ============================================================================
-- Giving up what this account has
-- ============================================================================

-- This account joined others: whatever they say of a setting wins over what it had
---@param link table
function Settings.GiveUpAll(link)
  link.stamps = {}
  EachLine(function(M, setting)
    for key in pairs(AccountSync.Seen(M, setting)) do
      AccountSync.StampsFor(link, M, setting)[key] = { at = -link.isNew, account = NOBODY }
    end
  end)
  Settings.Changed()
end

-- What an unlinked account changed after it was out doesn't count, though it came through one that hadn't heard yet.
-- Returns whether there was any.
---@param link table
---@return boolean
function Settings.GiveUpUnlinked(link)
  local isAny = false
  for _, lines in pairs(type(link.stamps) == "table" and link.stamps or {}) do
    for path in pairs(type(lines) == "table" and lines or {}) do
      for key in pairs(type(lines[path]) == "table" and lines[path] or {}) do
        local stamp = ReadStamp(lines[path], key)
        local removedAt = stamp and link.removed[stamp.account]
        if removedAt and stamp.at > removedAt then
          stamp.at, stamp.account, isAny = GIVEN_UP, NOBODY, true
        end
      end
    end
  end
  if isAny then Settings.Changed() end
  return isAny
end

-- Whether the player changed or deleted this setting since the accounts were linked, on any of them. path = its line of
-- crosses, key = what its * stands for.
---@param path string
---@param key string
---@return boolean
function Settings.WasChanged(path, key)
  local link = AccountSync.Saved()
  for moduleName in pairs(link and type(link.stamps) == "table" and link.stamps or {}) do
    local stamp = ReadStamp(StampsOf(link, moduleName, path), key)
    if stamp and stamp.at > UNCHANGED then return true end
  end
  return false
end
