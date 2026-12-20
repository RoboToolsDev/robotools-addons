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
-- The shelf's list lives where its owner says (the store seam): moving it to its own saved file changes only what
-- AddShelf is handed, never this file or its callers. Nothing here prints.

local _, ns = ...
local Core = ns.Core

local Backups = {}
Core.Backups = Backups

Backups.SETUP = "setup" -- the shelf of whole setups
Backups.SOURCES = "sources" -- the shelf of custom sources (the Flag Editor's)
Backups.MOVES_KIND = "moves" -- an entry's `kind`: the backup before group moves (one kept, not counted)
Backups.RESET_KIND = "reset" -- an entry's `kind`: the backup before a reset (an older one stays, counted)
-- why a write that stopped on an error didn't go through (its backup is kept)
Backups.WHY_STOPPED = "it stopped on an error (type /rts errors to see it)"
local NO_SHELF = "there's nowhere to keep it yet"

---@class RoboTools.Shelf
---@field owner table|string the module that offers it (named in a caught error)
---@field store fun(): table|nil, string|nil the table that holds the list and its counter, or nil + why it isn't ready
---@field list string the key of the list in that table (newest first)
---@field counter string|nil the key of the last number given (a deleted entry's number never comes back)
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

-- The shelf's spec and the table holding its list (the list made when missing), or nil + why it isn't ready
local function Open(name)
  local spec = shelves[name]
  if not spec then return nil, nil, NO_SHELF end
  local holder, why = spec.store()
  if type(holder) ~= "table" then return nil, nil, why or NO_SHELF end
  if type(holder[spec.list]) ~= "table" then holder[spec.list] = {} end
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
  return spec and holder[spec.list] or {}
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
  local list = holder[spec.list]
  for _, existing in ipairs(list) do
    if existing == entry then return entry end
  end
  if spec.counter and spec.numbered and spec.numbered(entry) then
    holder[spec.counter] = (tonumber(holder[spec.counter]) or 0) + 1
    entry.number = holder[spec.counter]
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
  if spec and holder[spec.list][index] then table.remove(holder[spec.list], index) end
end
