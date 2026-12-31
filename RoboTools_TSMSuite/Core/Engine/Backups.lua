--[[
  Core.Backups: takes, lists, renames, deletes and prunes backups. A backup sits on a shelf, which the module that knows
  what's in it offers (Backups.AddShelf). Nothing in here prints.
  They're saved in a table of their own, RoboTools_TSMSuiteBackupsDB:
  schema: the file's own layout. A file from a newer version is left alone, and then no shelf is ready this session
  shelves: { [shelf name] = { entries, lastNumber } }. entries has the newest first, and lastNumber is the last number
    given, so a deleted backup's number never comes back
]]

local _, ns = ...
local Core = ns.Core

local Backups = {}
Core.Backups = Backups

local FILE_SCHEMA = 1
local FILE_MIGRATIONS = {} -- [n] = callback(file), upgrades the file to schema n. Never edit an old one
local fileName -- the saved table's global name
local file -- that table once opened, or nil before login or when a newer version saved it
local fileRefusal -- why there's no file this session

Backups.SETUP = "setup" -- the shelf of TSM setups, offered by RT Setup
Backups.SOURCES = "sources" -- the shelf of custom sources, offered by RT Item Flags
Backups.MOVES_KIND = "moves" -- before group moves, or a Sync of the shared groups. One is kept, and it isn't counted
Backups.GROUPS_KIND = "groups" -- before the day's first write of the shared groups
Backups.REMOVED_KIND = "removed" -- before a write of the shared groups that took many groups or items out of TSM
Backups.JOINED_KIND = "joined" -- before this account took another one's groups. The player deletes those
-- How many are kept, 1 of any other kind
local KIND_MAX = { [Backups.GROUPS_KIND] = 3, [Backups.REMOVED_KIND] = 5, [Backups.JOINED_KIND] = 20 }
-- For a write that stopped on an error. Its backup is kept
Backups.WHY_STOPPED = "it stopped on an error (type /rts errors to see it)"
-- Where an upgrade leaves a module's old list until login. It has to be in its keepGlobal, or a reset deletes it
Backups.WAITING_KEY = "backupsToMove"
local NO_SHELF = "there's nowhere to keep it yet"
local NEWER_FILE = "your backups were saved by a newer version of RoboTools"

---@class RoboTools.Shelf
---@field owner table|string the module that offers it (named in a caught error)
---@field ready (fun(): boolean, string|nil)|nil whether its owner can keep a backup now (its settings readable, no
---  older list still waiting to move in): true, or false + why
---@field max number how many counted entries are kept (one of a kind isn't counted)
---@field capture fun(kind: string|nil, options: table): table|nil, string|nil a new entry, or nil + why there's none
---@field numbered (fun(entry: table): boolean)|nil whether an entry gets the next number when it joins

local shelves = {} -- by name

--- The shelves

--- Take a shelf from its owner, once as it loads
---@param name string
---@param spec RoboTools.Shelf
function Backups.AddShelf(name, spec)
  shelves[name] = spec
end

--- Take the name of the saved table from the Suite. The TOC's SavedVariables line has to list the same one
---@param globalName string
function Backups.UseFile(globalName)
  fileName = globalName
end

--- Open the saved table at login, before any module's settings load
function Backups.OpenFile()
  file, fileRefusal = nil, nil
  if not fileName then
    fileRefusal = NO_SHELF
    return
  end

  local saved = _G[fileName]
  if type(saved) ~= "table" then
    saved = {}
    _G[fileName] = saved
  end

  saved.schema = tonumber(saved.schema)
  if not Core.MigrateSettings(saved, FILE_SCHEMA, FILE_MIGRATIONS) then
    fileRefusal = NEWER_FILE
    return
  end

  if type(saved.shelves) ~= "table" then
    saved.shelves = {}
  end

  file = saved
end

--- Find a shelf and its saved table, without asking its owner if it's ready. Nil, nil + why when there's none
local function FindShelf(name)
  local spec = shelves[name]
  if not spec then
    return nil, nil, NO_SHELF
  end

  if not file then
    return nil, nil, fileRefusal or NO_SHELF
  end

  local savedShelf = file.shelves[name]
  if type(savedShelf) ~= "table" then
    savedShelf = {}
    file.shelves[name] = savedShelf
  end

  if type(savedShelf.entries) ~= "table" then
    savedShelf.entries = {}
  end

  return spec, savedShelf
end

--- Find a shelf and its saved table, only while its owner says it's ready
local function FindReadyShelf(name)
  local spec, savedShelf, reason = FindShelf(name)
  if not spec then
    return nil, nil, reason
  end

  if spec.ready then
    local ok, refusal = spec.ready()
    if not ok then
      return nil, nil, refusal or NO_SHELF
    end
  end

  return spec, savedShelf
end

--- Check whether a backup can be kept on a shelf now
---@param name string
---@return boolean ok, string|nil reason
function Backups.IsReady(name)
  local spec, _, reason = FindReadyShelf(name)
  if not spec then
    return false, reason
  end
  return true
end

--- List a shelf's entries, newest first. It's the shelf's own list, so never change it
---@param name string
---@return table[]
function Backups.GetList(name)
  local spec, savedShelf = FindReadyShelf(name)
  return spec and savedShelf.entries or {}
end

---@param name string
---@param index number
---@return table|nil
function Backups.Get(name, index)
  return Backups.GetList(name)[index]
end

--- Get where an entry sits now, or nil once it's gone. The list shifts, so a popup holds the entry and asks this after
---@param name string
---@param entry table
---@return number|nil
function Backups.FindIndex(name, entry)
  for index, listedEntry in ipairs(Backups.GetList(name)) do
    if listedEntry == entry then
      return index
    end
  end
end

--- Taking and keeping

--- Count the entries the max is about: one of a kind isn't counted
local function CountLimitedEntries(list)
  local count = 0
  for _, entry in ipairs(list) do
    if not entry.kind then
      count = count + 1
    end
  end

  return count
end

--- Find the entry to take out: the oldest automatic one behind the newest, else the oldest
local function FindPruneIndex(list)
  local oldestIndex
  for index = #list, 1, -1 do
    local entry = list[index]
    if not entry.kind then
      -- Not the newest: the write it was made for counts on it
      if index >= 2 and entry.auto then
        return index
      end

      oldestIndex = oldestIndex or index
    end
  end

  return oldestIndex
end

--- Take out what's over the max
local function PruneList(list, maxCount)
  while CountLimitedEntries(list) > maxCount do
    table.remove(list, FindPruneIndex(list))
  end
end

--- Check whether this very entry is on the list
local function IsListed(list, entry)
  for _, listedEntry in ipairs(list) do
    if listedEntry == entry then
      return true
    end
  end

  return false
end

--- Take the oldest entries of a kind off the list, until one more fits
local function RemoveOldestOfKind(list, kind)
  local places, maxCount = {}, KIND_MAX[kind] or 1
  for index, entry in ipairs(list) do
    if entry.kind == kind then
      places[#places + 1] = index
    end
  end

  -- They're listed newest first
  for place = #places, maxCount, -1 do table.remove(list, places[place]) end
end

--- Make a new backup that isn't on its shelf yet (Backups.CommitBackup puts it there)
---@param name string
---@param kind string|nil
---@param options table|nil
---@return table|nil entry, string|nil reason
function Backups.TakeBackup(name, kind, options)
  local spec, _, reason = FindReadyShelf(name)
  if not spec then
    return nil, reason
  end

  local entry, refusal = spec.capture(kind, options or {})
  if type(entry) ~= "table" then
    return nil, refusal or NO_SHELF
  end

  return entry
end

--- Put a backup on its shelf. It takes the place of the oldest of its kind, and the oldest over the max go
---@param name string
---@param entry table
---@return table|nil entry, string|nil reason
function Backups.CommitBackup(name, entry)
  local spec, savedShelf, reason = FindReadyShelf(name)
  if not spec then
    return nil, reason
  end

  local list = savedShelf.entries
  if IsListed(list, entry) then
    return entry
  end

  if spec.numbered and spec.numbered(entry) then
    savedShelf.lastNumber = (tonumber(savedShelf.lastNumber) or 0) + 1
    entry.number = savedShelf.lastNumber
  end

  if entry.kind then
    RemoveOldestOfKind(list, entry.kind)
  end

  table.insert(list, 1, entry)
  PruneList(list, spec.max)
  return entry
end

--- Make a backup and put it on its shelf
---@param name string
---@param kind string|nil
---@param options table|nil
---@return table|nil entry, string|nil reason
function Backups.Create(name, kind, options)
  local entry, reason = Backups.TakeBackup(name, kind, options)
  if not entry then
    return nil, reason
  end
  return Backups.CommitBackup(name, entry)
end

--[[
  Run a write with a backup first: no backup, no write. The backup is kept when the write went in, and when it stopped
  on an error, since part of it may be written. A refused write leaves the shelf as it was, so nothing old gets pushed
  out.
]]
---@param name string
---@param kind string|nil
---@param options table|nil also context = what the write is doing, for a caught error ("applying a setup to TSM")
---@param write fun(entry: table): boolean, string|nil
---@return boolean ok, string|nil reason
function Backups.RunWithBackup(name, kind, options, write)
  local entry, reason = Backups.TakeBackup(name, kind, options)
  if not entry then
    return false, reason
  end

  local context = "writing after a backup"
  if options and options.context then
    context = options.context
  end

  local hasRun, ok, refusal = Core.RunSafely(shelves[name].owner, context, function()
    return true, write(entry)
  end)

  if not hasRun then
    Backups.CommitBackup(name, entry)
    return false, Backups.WHY_STOPPED
  end

  if ok then
    Backups.CommitBackup(name, entry)
  end

  return ok and true or false, refusal
end

--- Rename a backup. A blank name changes nothing
---@param name string
---@param index number
---@param label string|nil
function Backups.Rename(name, index, label)
  local entry = Backups.Get(name, index)
  label = strtrim(tostring(label or ""))
  if entry and label ~= "" then
    entry.label = label
  end
end

---@param name string
---@param index number
function Backups.Delete(name, index)
  local spec, savedShelf = FindReadyShelf(name)
  if spec and savedShelf.entries[index] then
    table.remove(savedShelf.entries, index)
  end
end

--- Moving an older list in

--- Check whether two entries are the same backup, since a list taken over twice has copies
local function IsSameBackup(firstEntry, secondEntry)
  return firstEntry.date == secondEntry.date
    and firstEntry.label == secondEntry.label
    and firstEntry.number == secondEntry.number
    and firstEntry.kind == secondEntry.kind
end

--- Check whether the list has this backup already, as itself or as a copy
local function HasSameBackup(list, entry)
  for _, listedEntry in ipairs(list) do
    if IsSameBackup(listedEntry, entry) then
      return true
    end
  end

  return false
end

--[[
  Move a module's older list onto its shelf at login, just as it was: nothing renumbered or pruned, and nothing added
  twice. The owner clears its old list only once this says true.
]]
---@param name string
---@param entries table[]|nil newest first
---@param lastNumber number|nil
---@return boolean adopted, string|nil reason
function Backups.Adopt(name, entries, lastNumber)
  -- Not FindReadyShelf: the owner isn't ready until this list has moved
  local spec, savedShelf, reason = FindShelf(name)
  if not spec then
    return false, reason
  end

  if type(entries) ~= "table" then
    entries = {}
  end

  local list = savedShelf.entries
  for _, entry in ipairs(entries) do
    -- What's on the shelf already is newer, so these go after it
    if type(entry) == "table" and not HasSameBackup(list, entry) then
      list[#list + 1] = entry
    end
  end

  if spec.numbered and tonumber(lastNumber) then
    savedShelf.lastNumber = math.max(tonumber(savedShelf.lastNumber) or 0, tonumber(lastNumber))
  end

  return true
end

--- Check whether an old list still waits to move onto its shelf
---@param global table|nil the module's account-wide settings
---@return boolean
function Backups.IsWaiting(global)
  return type(global) == "table" and global[Backups.WAITING_KEY] ~= nil
end

--- Move the old list a module's upgrade left onto its shelf. It stays for a later login when it can't move now
---@param name string
---@param global table|nil
---@return boolean moved, string|nil reason
function Backups.AdoptWaiting(name, global)
  if not Backups.IsWaiting(global) then
    return true
  end

  local waitingShelf = global[Backups.WAITING_KEY]
  if type(waitingShelf) ~= "table" then
    waitingShelf = {}
  end

  local isMoved, reason = Backups.Adopt(name, waitingShelf.entries, waitingShelf.lastNumber)
  if isMoved then
    global[Backups.WAITING_KEY] = nil
  end

  return isMoved, reason
end
