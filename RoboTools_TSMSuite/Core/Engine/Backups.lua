-- RoboToolsCore, back end: Core.Backups, the one service that takes, lists, renames, deletes and prunes backups.
-- A backup sits on a shelf; whoever knows what a backup of that kind holds offers the shelf once
-- when it loads (Backups.AddShelf: where its list is kept, how it captures one, how many are kept), and everyone else
-- asks the service by the shelf's name, core to core: the waiting group moves (Core/Engine/TSM/Moves.lua) and Reset
-- RoboTools Settings (Core/Engine/Reset.lua) back up the setup shelf before they change anything, and RT Setup's
-- Apply, Restore, Update TSM and Back up now use it too. The Flag Editor's Save and Delete back up on its own shelf.
--
-- Shelves:
--   Backups.SETUP  whole setups: the TSM setup plus every module's settings (RT Setup offers it; RTSetup/Saves.lua).
--     Its entries keep the shape RT Setup's saves always had. Kinds: Backups.MOVES_KIND (the one before the first
--     group move of a batch) and Backups.RESET_KIND (the one before a reset): one of each is kept and neither counts
--     toward the shelf's max; a new "moves" replaces the older one, a new "reset" turns the older one into an
--     ordinary backup that counts.
--   Backups.SOURCES  custom sources: what each source one Flag Editor save, delete or undo touched held just before
--     (RT Item Flags offers it; RTItemFlags/Edit.lua). 10 kept, no numbers, no kinds; Undo last save puts the newest
--     back. Not listed in RT Setup's Backups.
--
-- A refused write leaves every backup as it was: Backups.Before takes the backup, runs the write,
-- and puts the backup on its shelf (numbering it and pruning the oldest) only when the write went in. A write that
-- stops on an error may have written part of it, so its backup is kept.
--
-- Where they're kept: a saved table of their own, never the Suite's main settings (RoboTools_TSMSuiteDB). The Suite
-- names it (Backups.UseFile, Suite/Stores.lua; it's on the TOC's SavedVariables line, so the game keeps it in the same
-- saved file as the settings, as its own table) and the core opens it at login (Backups.OpenFile, Core.lua), before
-- any module's settings load:
--   RoboTools_TSMSuiteBackupsDB = { schema = 1, shelves = { [shelf name] = { entries = { newest first },
--     lastNumber = the last number given (numbered shelves only: a deleted entry's number never comes back) } } }
--   schema = 1 (1: first layout; the setup shelf's entries came from RT Setup's global.saves, the sources
--     shelf's from RT Item Flags' global.undo, each adopted at the first login after its module's upgrade)
-- A file saved by a newer version is left alone: no shelf is ready this session. Nothing here prints.

local _, ns = ...
local Core = ns.Core

local Backups = {}
Core.Backups = Backups

local FILE_SCHEMA = 1
local FILE_MIGRATIONS = {} -- [n] = fn(file): upgrades the file's own layout to schema n (never edit an old one)
local fileName -- the saved table's global name (Backups.UseFile)
local file -- that table this session, once opened; nil before login or when a newer version saved it
local fileWhy -- why there's no file this session

Backups.SETUP = "setup" -- the shelf of whole setups
Backups.SOURCES = "sources" -- the shelf of custom sources (the Flag Editor's)
Backups.MOVES_KIND = "moves" -- an entry's `kind`: the backup before group moves (one kept, not counted)
Backups.RESET_KIND = "reset" -- an entry's `kind`: the backup before a reset (an older one stays, counted)
-- why a write that stopped on an error didn't go through (its backup is kept)
Backups.WHY_STOPPED = "it stopped on an error (type /rts errors to see it)"
local NO_SHELF = "there's nowhere to keep it yet"
local NEWER_FILE = "your backups were saved by a newer version of RoboTools"

---@class RoboTools.Shelf
---@field owner table|string the module that offers it (named in a caught error)
---@field ready (fun(): boolean, string|nil)|nil whether its owner can keep a backup now (its settings readable, no
---  older list still waiting to move in): true, or false + why
---@field max number how many counted entries are kept (one of a kind isn't counted)
---@field capture fun(kind: string|nil, opts: table): table|nil, string|nil a new entry, or nil + why it can't be made
---@field numbered (fun(entry: table): boolean)|nil whether an entry gets the next number when it joins
---@field keepOlder table<string, boolean>|nil kinds whose older entry stays, as an ordinary one, when a new one joins

local shelves = {} -- name -> RoboTools.Shelf

-- The owner of a shelf offers it (called once when its file loads)
---@param name string
---@param spec RoboTools.Shelf
function Backups.AddShelf(name, spec)
  shelves[name] = spec
end

-- Names the saved table the backups are kept in (the Suite, once, when its file loads; the TOC's SavedVariables line
-- lists the same name)
---@param globalName string
function Backups.UseFile(globalName)
  fileName = globalName
end

-- At login (Core.lua, before any module's settings load): opens the saved table, made when missing, and upgrades its
-- own layout. One a newer version saved is left exactly as it is, and no shelf is ready this session.
function Backups.OpenFile()
  file, fileWhy = nil, nil
  if not fileName then
    fileWhy = NO_SHELF
    return
  end
  local saved = _G[fileName]
  if type(saved) ~= "table" then
    saved = {}
    _G[fileName] = saved
  end
  if not Core.Migrate(saved, FILE_SCHEMA, FILE_MIGRATIONS) then
    fileWhy = NEWER_FILE
    return
  end
  if type(saved.shelves) ~= "table" then saved.shelves = {} end
  file = saved
end

-- The shelf's spec and the table holding its entries (made when missing), or nil + why there's none this session.
-- Doesn't ask the owner whether it's ready (Open does).
local function Holder(name)
  local spec = shelves[name]
  if not spec then return nil, nil, NO_SHELF end
  if not file then return nil, nil, fileWhy or NO_SHELF end
  local holder = file.shelves[name]
  if type(holder) ~= "table" then
    holder = {}
    file.shelves[name] = holder
  end
  if type(holder.entries) ~= "table" then holder.entries = {} end
  return spec, holder
end

-- The shelf's spec and its holder, or nil + why it isn't ready (no file, or its owner says not now)
local function Open(name)
  local spec, holder, why = Holder(name)
  if not spec then return nil, nil, why end
  if spec.ready then
    local ok, whyNot = spec.ready()
    if not ok then return nil, nil, whyNot or NO_SHELF end
  end
  return spec, holder
end

-- Whether a backup can be kept on this shelf now (offered, and its store ready). Changes nothing.
---@param name string
---@return boolean ok, string|nil why
function Backups.Ready(name)
  local spec, _, why = Open(name)
  if not spec then return false, why end
  return true
end

-- The shelf's entries, newest first ({} when it isn't ready). The shelf's own list: read it, never change it.
---@param name string
---@return table[]
function Backups.List(name)
  local spec, holder = Open(name)
  return spec and holder.entries or {}
end

-- The entry at index, or nil
---@param name string
---@param index number
---@return table|nil
function Backups.Get(name, index)
  return Backups.List(name)[index]
end

-- Where an entry sits on the shelf right now, or nil once it's gone (the list shifts as backups are made and
-- deleted, so anything that asks first, a popup, holds on to the entry and looks its spot up after)
---@param name string
---@param entry table
---@return number|nil
function Backups.Index(name, entry)
  for index, existing in ipairs(Backups.List(name)) do
    if existing == entry then return index end
  end
end

-- Whether an entry of that kind is on the shelf
---@param name string
---@param kind string
---@return boolean
function Backups.Has(name, kind)
  for _, entry in ipairs(Backups.List(name)) do
    if entry.kind == kind then return true end
  end
  return false
end

-- Too many counted entries: the oldest automatic one goes first, else the oldest. Never the newest (index 1): that's
-- the one just made, and the write it came before counts on it being there. One of a kind isn't counted.
local function Prune(list, max)
  local function Counted()
    local count = 0
    for _, entry in ipairs(list) do
      if not entry.kind then count = count + 1 end
    end
    return count
  end
  while Counted() > max do
    local oldestAutomatic, oldest
    for index = #list, 1, -1 do
      local entry = list[index]
      if not entry.kind then
        oldest = oldest or index
        if index >= 2 and entry.auto and not oldestAutomatic then oldestAutomatic = index end
      end
    end
    table.remove(list, oldestAutomatic or oldest)
  end
end

-- A new backup, not on its shelf yet (Backups.Commit puts it there): the shelf's own capture. kind = one of the
-- shelf's kinds, or nil; opts = what the capture reads (the setup shelf: auto, label, profile). Changes nothing.
---@param name string
---@param kind string|nil
---@param opts table|nil
---@return table|nil entry, string|nil why
function Backups.Take(name, kind, opts)
  local spec, _, why = Open(name)
  if not spec then return nil, why end
  local entry, whyNot = spec.capture(kind, opts or {})
  if type(entry) ~= "table" then return nil, whyNot or NO_SHELF end
  return entry
end

-- Puts a backup Take made on its shelf, newest first: it gets the next number when the shelf numbers it, an older
-- one of its kind goes (or stays as an ordinary one, keepOlder), and the oldest counted ones past the max go.
-- An entry already on the shelf is left where it is.
---@param name string
---@param entry table
---@return table|nil entry, string|nil why
function Backups.Commit(name, entry)
  local spec, holder, why = Open(name)
  if not spec then return nil, why end
  local list = holder.entries
  for _, existing in ipairs(list) do
    if existing == entry then return entry end
  end
  if spec.numbered and spec.numbered(entry) then
    holder.lastNumber = (tonumber(holder.lastNumber) or 0) + 1
    entry.number = holder.lastNumber
  end
  if entry.kind then
    for index = #list, 1, -1 do
      local older = list[index]
      if older.kind == entry.kind then
        if spec.keepOlder and spec.keepOlder[entry.kind] then older.kind = nil else table.remove(list, index) end
      end
    end
  end
  table.insert(list, 1, entry)
  Prune(list, spec.max)
  return entry
end

-- A backup made and put on its shelf at once (Back up now, the one before group moves or a reset)
---@param name string
---@param kind string|nil
---@param opts table|nil
---@return table|nil entry, string|nil why
function Backups.Make(name, kind, opts)
  local entry, why = Backups.Take(name, kind, opts)
  if not entry then return nil, why end
  return Backups.Commit(name, entry)
end

-- A write with a backup first: takes the backup (refused: nothing runs), then write(entry) -> true, or false + why.
-- The backup joins its shelf when the write went in, and when it stopped on an error (caught and logged here, with
-- opts.context; part of it may be written); a refusal leaves the shelf exactly as it was. Returns what write did, or
-- false + Backups.WHY_STOPPED.
---@param name string
---@param kind string|nil
---@param opts table|nil also context = what the write is doing, for a caught error ("applying a setup to TSM")
---@param write fun(entry: table): boolean, string|nil
---@return boolean ok, string|nil why
function Backups.Before(name, kind, opts, write)
  local entry, why = Backups.Take(name, kind, opts)
  if not entry then return false, why end
  local spec = shelves[name]
  local ran, ok, whyNot = Core.SafeCall(spec.owner, opts and opts.context or "writing after a backup", function()
    return true, write(entry)
  end)
  if not ran then
    Backups.Commit(name, entry)
    return false, Backups.WHY_STOPPED
  end
  if ok then Backups.Commit(name, entry) end
  return ok and true or false, whyNot
end

-- Gives the entry at index a name of its own (blank: left as it was)
---@param name string
---@param index number
---@param label string|nil
function Backups.Rename(name, index, label)
  local entry = Backups.Get(name, index)
  label = strtrim(tostring(label or ""))
  if entry and label ~= "" then entry.label = label end
end

-- Takes the entry at index off its shelf
---@param name string
---@param index number
function Backups.Delete(name, index)
  local spec, holder = Open(name)
  if spec and holder.entries[index] then table.remove(holder.entries, index) end
end

-- Whether two entries are the same backup (a list adopted twice would hold copies, not the same tables)
local function SameBackup(first, second)
  return first.date == second.date and first.label == second.label and first.number == second.number
    and first.kind == second.kind
end

-- At login, a module's own older list moves onto its shelf (the owner calls it while that list still waits, so the
-- owner's own ready check isn't asked): every entry as it was, numbers, names and kinds included, nothing renumbered
-- or pruned. Entries already on the shelf were made after, so they stay in front; one that's already there isn't
-- added twice. lastNumber = the last number the old list gave (the shelf's own counter keeps the higher). The owner
-- clears its old list only once this says true.
---@param name string
---@param entries table[]|nil newest first
---@param lastNumber number|nil
---@return boolean adopted, string|nil why
function Backups.Adopt(name, entries, lastNumber)
  local spec, holder, why = Holder(name)
  if not spec then return false, why end
  local list = holder.entries
  for _, entry in ipairs(type(entries) == "table" and entries or {}) do
    local present = false
    for _, existing in ipairs(list) do
      if type(entry) == "table" and SameBackup(existing, entry) then present = true end
    end
    if type(entry) == "table" and not present then list[#list + 1] = entry end
  end
  if spec.numbered and tonumber(lastNumber) then
    holder.lastNumber = math.max(tonumber(holder.lastNumber) or 0, tonumber(lastNumber))
  end
  return true
end

-- The global key a module's upgrade sets its old list aside under ({ entries, lastNumber }) until the login moves it
-- onto the shelf: the module lists it in keepGlobal, so a Reset or a Restore never touches it meanwhile
Backups.WAITING_KEY = "backupsToMove"

-- Whether a module's settings still hold an old list waiting to move in (its shelf isn't ready until it has)
---@param global table|nil the module's account-wide settings
---@return boolean
function Backups.Waiting(global)
  return type(global) == "table" and global[Backups.WAITING_KEY] ~= nil
end

-- At login (the owner's OnSettingsLoaded): the old list its upgrade set aside moves onto the shelf (Backups.Adopt),
-- then leaves the module's settings. Kept there when it can't move this session (the file is a newer version's), so
-- a later login tries again. Returns true when nothing waits any more.
---@param name string
---@param global table|nil
---@return boolean moved, string|nil why
function Backups.AdoptWaiting(name, global)
  if not Backups.Waiting(global) then return true end
  local waiting = global[Backups.WAITING_KEY]
  local entries = type(waiting) == "table" and waiting.entries or nil
  local lastNumber = type(waiting) == "table" and waiting.lastNumber or nil
  local moved, why = Backups.Adopt(name, entries, lastNumber)
  if moved then global[Backups.WAITING_KEY] = nil end
  return moved, why
end
