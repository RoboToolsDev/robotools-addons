-- RoboToolsCore, back end: a TSM profile keeps what RoboTools saves for it when the player renames or duplicates it in
-- TSM. TSM's rename is a copy under the new name, then the old one deleted; its duplicate is the copy alone, and it
-- tells no addon about either. RoboTools saves by the profile's name, so without this a renamed profile reads as one
-- it never saw. This file works out what became of each profile; each store moves or copies its own part
-- (FileSystem.MoveProfile, TSM.MoveKeptOperations, TSM.MoveWaiting, Sync.MoveProfile and their Copy twins).
--
-- When. ProfileMatch.Run is the first thing at login and at every check point (Suite/Sync.lua), before anything reads
-- by the profile's name, and before anything writes or cancels what waits. It does nothing while TSM lists no profiles.
-- The words. Seen = TSM listed it at the last run. Gone = seen, not listed now. New = listed, not seen (and not made
-- by RoboTools: ProfileMatch.Made). Its base = its groups, operation marks and item signatures as last read.
-- The rules, in order:
--   exact       at least one group, and the same as the other profile's base (an item move that waits for Sync counts
--               as where TSM last had it)
--   renamed     a gone profile and the one new profile it exactly matches: everything moves, over any leftovers there
--   reused      the same onto a seen name that doesn't match its own base any more: the old profile of that name is
--               gone too, whatever TSM lists, so it is matched the same way (Main became Backup, then Alt became Main)
--   both        a gone profile that several match: each gets a copy; what is left (the waiting changes, the account's
--               pick) moves to the one this character is on
--   duplicated  a new profile that equals a listed one now, or else what that one was at the last run (the original
--               was edited since): a copy
--   edited      one gone profile with something saved for its groups, and just one of the new ones left over has them
--               all: it moves, without the waiting changes
--   can't tell  nothing is guessed: two different answers to any of these is no answer
-- Nothing is written into TSM, nothing prints, no ask. A run that breaks half way is undone: the next one does it all.
--
-- Where it's saved: profilesSeen in the file system's table (global.fileSystem), { [TSM profile] = true, or its base
-- while the sync has no snapshot of it (a profile no character of the player's was on yet), or an older one than our
-- last write there (its own mark: isWritten) }.

local _, ns = ...
local Core = ns.Core
local TSM, FileSystem, Sync = Core.TSM, Core.FileSystem, Core.Sync

local ProfileMatch = {}
Core.ProfileMatch = ProfileMatch

local busy = false
local renames = {} -- { from, to, isUnsure } done this session, for whoever signs up later
local renamedListeners = Core.Listeners.New("TSM profiles", "following a renamed TSM profile")
local deletions = {} -- { name } found deleted this session, the same
local goneListeners = Core.Listeners.New("TSM profiles", "forgetting a deleted TSM profile")

-- fn(from, to, isUnsure) runs for every TSM profile found renamed, the ones found earlier this session included (a
-- module's settings load after the first run). isUnsure = another profile fits as well, so `to`, which got its data,
-- may be a copy the player made.
---@param fn fun(from: string, to: string, isUnsure: boolean)
function ProfileMatch.OnRenamed(fn)
  for _, rename in ipairs(renames) do
    local from, to = rename.from, rename.to
    Core.SafeCall("TSM profiles", "following a renamed TSM profile", fn, from, to, rename.isUnsure)
  end
  renamedListeners.Add(fn)
end

-- fn(name) runs for every TSM profile that is gone and that no other one was matched to (deleted, or renamed past
-- telling), also when another profile has its name now. Told before the renames of the same run, since a name it gives
-- may be one of theirs next; the ones found earlier this session included, so sign up here first.
---@param fn fun(name: string)
function ProfileMatch.OnGone(fn)
  for _, deletion in ipairs(deletions) do
    Core.SafeCall("TSM profiles", "forgetting a deleted TSM profile", fn, deletion.name)
  end
  goneListeners.Add(fn)
end

-- The saved list, or nil when there is none yet
local function SavedList()
  local store = FileSystem.parts.Store()
  return store and type(store.profilesSeen) == "table" and store.profilesSeen or nil
end

-- RoboTools made this TSM profile itself (RT Setup's Apply): it isn't new, so it is never matched to another
---@param name string
function ProfileMatch.Made(name)
  local list = SavedList()
  if list then list[name] = true end
end

-- The base kept here is out of date: the sync saved a snapshot, or one of our writes is about to change the groups
---@param name string
function ProfileMatch.BaseIsOld(name)
  local list = SavedList()
  if list and list[name] then list[name] = true end
end

-- ============================================================================
-- Comparing
-- ============================================================================

local MARKS = { "paths", "own", "none", "signature" }

-- Whether two readings of a profile's groups say the same (one an older build saved without every mark can't)
local function SameReading(now, base)
  if type(now) ~= "table" or type(base) ~= "table" then return false end
  for _, mark in ipairs(MARKS) do
    if type(base[mark]) ~= "table" or not Core.Same(now[mark], base[mark]) then return false end
  end
  return next(now.paths) ~= nil
end

-- One group's operations, as compared: per kind whether the group sets it itself, and the names in order
local function SameOperations(first, second)
  if type(first) ~= "table" or type(second) ~= "table" then return false end
  for _, kind in ipairs(TSM.OPERATION_KINDS) do
    local firstNames = type(first[kind]) == "table" and first[kind] or {}
    local secondNames = type(second[kind]) == "table" and second[kind] or {}
    if (firstNames.override == true) ~= (secondNames.override == true) then return false end
    if #firstNames ~= #secondNames then return false end
    for index, name in ipairs(firstNames) do
      if secondNames[index] ~= name then return false end
    end
  end
  return true
end

-- Whether two listed profiles hold the same groups, operations and items in TSM now. An item whose move waits for
-- Sync in `listed` is left out: the copy may have been made before or after the move.
local function SameNow(fresh, listed)
  local groups, others = TSM.ProfileTable("groups", fresh), TSM.ProfileTable("groups", listed)
  local items, otherItems = TSM.ProfileTable("groupItems", fresh), TSM.ProfileTable("groupItems", listed)
  if not (groups and others and items and otherItems) then return false end
  local hasGroup = false
  for path, operations in pairs(groups) do
    if not SameOperations(operations, others[path]) then return false end
    hasGroup = hasGroup or path ~= TSM.BASE_GROUP
  end
  for path in pairs(others) do
    if groups[path] == nil then return false end
  end
  local waiting = TSM.WaitingMovesIn(listed)
  for item, path in pairs(items) do
    if otherItems[item] ~= path and not waiting[item] then return false end
  end
  for item in pairs(otherItems) do
    if items[item] == nil and not waiting[item] then return false end
  end
  return hasGroup
end

-- Whether two listed profiles have the same operations in every group both have
local function SameWhereBoth(fresh, listed)
  local groups, others = TSM.ProfileTable("groups", fresh), TSM.ProfileTable("groups", listed)
  if not (groups and others) then return false end
  for path, operations in pairs(groups) do
    if others[path] and not SameOperations(operations, others[path]) then return false end
  end
  return true
end

-- What a copy of this profile would start with: { files = the file system's part, kept = TSM's kept operations }, or
-- nil when RoboTools saves nothing for it
local function SavedFor(profile)
  local files, kept = FileSystem.SavedForProfile(profile), TSM.KeptForProfile(profile)
  if not next(files) and not next(kept) then return nil end
  return { files = files, kept = kept }
end

-- Whether a listed profile has none of the groups RoboTools keeps a job on there (false when it keeps none): what the
-- jobs were for is gone, so another profile has its name now
---@param profile string
---@return boolean
function ProfileMatch.IsReplaced(profile)
  local jobs, groups = FileSystem.SavedForProfile(profile).jobs, TSM.ProfileTable("groups", profile)
  if not (jobs and groups) then return false end
  for path in pairs(jobs) do
    if groups[path] then return false end
  end
  return true
end

-- ============================================================================
-- What became of each profile (reads only)
-- ============================================================================

local Match = {}
Match.__index = Match

-- One run's facts: names = what TSM lists now, seen = [name] = true or its base, sourceOf = [profile] = the one it was
-- before, isUnclear = [profile] = whether any gone one matched it (FindExact fills both), renamed = { from, to } moved
local function NewMatch(names)
  local list = SavedList()
  local self = setmetatable({ names = names, listed = {}, seen = {}, wasSeen = {}, gone = {}, fresh = {}, isFresh = {},
    sourceOf = {}, isUnclear = {}, renamed = {} }, Match)
  if list then
    for name, base in pairs(list) do self.seen[name] = base end
  else -- (the first run ever: what has jobs or a snapshot was there before)
    for _, name in ipairs(FileSystem.ProfilesWithJobs()) do self.seen[name] = true end
    for _, name in ipairs(Sync.SnapshotProfiles()) do self.seen[name] = true end
  end
  for _, name in ipairs(names) do
    self.listed[name] = true
    if not self.seen[name] then self.fresh[#self.fresh + 1], self.isFresh[name] = name, true end
  end
  for name in pairs(self.seen) do
    self.wasSeen[name] = true -- (seen changes as the data moves)
    if not self.listed[name] then self.gone[#self.gone + 1] = name end
  end
  table.sort(self.gone)
  return self
end

-- A profile's groups as last read: its own base while the sync has none newer, else the sync's snapshot
---@param profile string
---@return table|nil base
function Match:Base(profile)
  local base = self.seen[profile]
  return type(base) == "table" and base or Sync.Snapshot(profile)
end

-- Whether `target`'s groups now are exactly what `source`'s were (with source's waiting item moves taken back)
---@param target string
---@param source string
---@return boolean
function Match:IsExact(target, source)
  local base = self:Base(source)
  return base ~= nil and SameReading(Sync.Capture(target, source), base)
end

-- The one source `target` exactly matches, or nil; and whether any did. When several do, the ones RoboTools saved
-- nothing for don't count: only one of them has anything to follow.
---@param target string
---@param sources string[]
---@return string|nil source
---@return boolean anyMatched
function Match:SourceOf(target, sources)
  local matches = {}
  for _, source in ipairs(sources) do
    if source ~= target and self:IsExact(target, source) then matches[#matches + 1] = source end
  end
  if #matches > 1 then
    local saved = {}
    for _, source in ipairs(matches) do
      if SavedFor(source) or Sync.Snapshot(source) or next(TSM.WaitingMovesIn(source)) then
        saved[#saved + 1] = source
      end
    end
    if #saved == 1 then matches = saved end
  end
  return #matches == 1 and matches[1] or nil, #matches > 0
end

-- The seen names that don't match their own base any more. One of our own writes changed the groups since that was
-- read: that is why.
---@return string[]
function Match:ReusedNames()
  local reused = {}
  for _, name in ipairs(self.names) do
    local base = self.seen[name]
    local isOurs = Sync.IsSyncing(name) and not (type(base) == "table" and base.isWritten)
    if base and not isOurs and self:Base(name) and not self:IsExact(name, name) then reused[#reused + 1] = name end
  end
  return reused
end

-- Fills sourceOf[target] = the gone profile it was, for every exact match
function Match:FindExact()
  if #self.gone == 0 then return end
  local sources, isSource, targets = {}, {}, {}
  for _, name in ipairs(self.gone) do sources[#sources + 1] = name end
  for _, name in ipairs(self.fresh) do targets[#targets + 1] = name end
  for _, name in ipairs(self:ReusedNames()) do targets[#targets + 1] = name end
  local found
  repeat
    found = false
    for _, target in ipairs(targets) do
      self.sourceOf[target], self.isUnclear[target] = self:SourceOf(target, sources)
    end
    for _, target in ipairs(targets) do -- (a name that was reused: what it was before is gone too)
      if self.sourceOf[target] and self.listed[target] and self.seen[target] and not isSource[target] then
        sources[#sources + 1], isSource[target], found = target, true, true
      end
    end
  until not found
  -- (a listed profile only moves on when another takes its name, so each chain has to start at a gone one: two that
  -- swapped names would only chase each other)
  local loose = {}
  for target, source in pairs(self.sourceOf) do
    local steps = 0
    while source and self.listed[source] and steps <= #targets do
      source, steps = self.sourceOf[source], steps + 1
    end
    if not source or self.listed[source] then loose[#loose + 1] = target end
  end
  for _, target in ipairs(loose) do self.sourceOf[target] = nil end
end

-- The groups RoboTools keeps something on in a gone profile that its base had (all of them when it has none)
---@param profile string
---@return table<string, boolean>
function Match:KeptGroups(profile)
  local saved, base, groups = SavedFor(profile), self:Base(profile), {}
  if not saved then return groups end
  for _, byPath in ipairs({ saved.files.jobs or {}, saved.files.held or {}, saved.files.settings or {},
      saved.kept.dnsStash or {}, saved.kept.dnsGiven or {} }) do
    for path in pairs(byPath) do
      if not base or type(base.paths) ~= "table" or base.paths[path] then groups[path] = true end
    end
  end
  return groups
end

-- ============================================================================
-- Moving and copying
-- ============================================================================

-- Everything RoboTools saves for `from` is `to`'s now. withWaiting = its waiting changes go too; left behind, the
-- jobs a waiting rename took along go back to the path TSM has.
---@param from string
---@param to string
---@param withWaiting boolean
---@param isUnsure boolean|nil another profile fits as well (ProfileMatch.OnRenamed)
function Match:Move(from, to, withWaiting, isUnsure)
  FileSystem.MoveProfile(from, to, not withWaiting)
  TSM.MoveKeptOperations(from, to)
  Sync.MoveProfile(from, to)
  TSM.DropWaiting(to)
  if withWaiting then TSM.MoveWaiting(from, to) end
  self.seen[to], self.seen[from] = self.seen[from], nil
  self.renamed[#self.renamed + 1] = { from = from, to = to, isUnsure = isUnsure == true }
end

-- `to` starts with a copy, over any leftovers under its name; `from` keeps its own
---@param from string
---@param to string
function Match:Copy(from, to)
  FileSystem.CopyProfile(from, to)
  TSM.CopyKeptOperations(from, to)
  Sync.ForgetProfile(to)
  TSM.DropWaiting(to)
  self.seen[to] = nil -- (read again at the end of the run)
end

-- Carries every exact match out. A name that was reused hands on what it had before it is written over.
function Match:CarryExact()
  local targetsOf, current = {}, TSM.Profile()
  for _, target in ipairs(self.names) do
    local source = self.sourceOf[target]
    if source then
      targetsOf[source] = targetsOf[source] or {}
      table.insert(targetsOf[source], target)
    end
  end
  local function Carry(source)
    local targets = targetsOf[source]
    if not targets then return end
    targetsOf[source] = nil
    local whole = #targets == 1 and targets[1] or nil
    for _, target in ipairs(targets) do
      Carry(target)
      if target == current then whole = target end
    end
    for _, target in ipairs(targets) do
      if target ~= whole then self:Copy(source, target) end
    end
    if whole then self:Move(source, whole, true, #targets > 1) end
  end
  local sources = {}
  for source in pairs(targetsOf) do sources[#sources + 1] = source end
  table.sort(sources)
  for _, source in ipairs(sources) do Carry(source) end
end

-- The listed profile that a new one is a copy of, by isSame(fresh, listed), and whether any was. When several are, they
-- have to agree (one RoboTools saved nothing for has nothing to say).
---@param fresh string
---@param isSame fun(fresh: string, listed: string): boolean
---@return string|nil original
---@return boolean anySame
function Match:OriginalOf(fresh, isSame)
  local anySame, from, saved, agree = false, nil, nil, true
  for _, listed in ipairs(self.names) do
    if not self.isFresh[listed] and isSame(fresh, listed) then
      anySame = true
      local own = SavedFor(listed)
      if own and saved and not Core.Same(own, saved) then agree = false end
      if own and not saved then from, saved = listed, own end
    end
  end
  return agree and from or nil, anySame
end

-- Gives each new profile that is a listed one's copy a copy of what is saved for it. When that listed one was replaced
-- since (renamed, then its name given to another profile), the first is no copy: it is the renamed one, and everything
-- moves. Returns the new profiles that are no one's.
---@return string[] left
function Match:CarryDuplicates()
  -- (the original was edited since: its base has no operation names, so those are compared as they are now)
  local function WasSame(fresh, listed) return self:IsExact(fresh, listed) and SameWhereBoth(fresh, listed) end
  local function WasReplaced(fresh, listed)
    return self.seen[listed] and self:IsExact(fresh, listed) and ProfileMatch.IsReplaced(listed)
  end
  local function CountOf(isSame, listed)
    local count = 0
    for _, fresh in ipairs(self.fresh) do
      if isSame(fresh, listed) then count = count + 1 end
    end
    return count
  end
  local left = {}
  for _, fresh in ipairs(self.fresh) do
    if not self.sourceOf[fresh] then
      local from, anySame, wasRenamed = nil, false, false
      if not self.isUnclear[fresh] then
        from, anySame = self:OriginalOf(fresh, SameNow)
        if not anySame then
          from, anySame = self:OriginalOf(fresh, WasReplaced)
          wasRenamed = from ~= nil
        end
        if not anySame then from, anySame = self:OriginalOf(fresh, WasSame) end
      end
      if wasRenamed then
        self:Move(from, fresh, true, CountOf(WasReplaced, from) > 1)
      elseif from then
        self:Copy(from, fresh)
      end
      if not anySame then left[#left + 1] = fresh end
    end
  end
  return left
end

-- With one gone profile left over, a rename whose groups were edited since: the one new profile that has them all
---@param left string[] the new profiles nothing matched
function Match:CarryEdited(left)
  local moved, from = {}, nil
  for _, source in pairs(self.sourceOf) do moved[source] = true end
  local count = 0
  for _, name in ipairs(self.gone) do
    if not moved[name] and SavedFor(name) then from, count = name, count + 1 end
  end
  if count ~= 1 then return end
  local kept, fits = self:KeptGroups(from), {}
  if not next(kept) then return end
  for _, fresh in ipairs(left) do
    local groups = TSM.ProfileTable("groups", fresh)
    local hasAll = groups ~= nil
    for path in pairs(hasAll and kept or {}) do
      if type(groups[path]) ~= "table" then hasAll = false end
    end
    if hasAll then fits[#fits + 1] = fresh end
  end
  if #fits ~= 1 or self.isUnclear[fits[1]] then return end
  local isUnsure = false -- (one that was listed before has them all too: the new one may be a copy of it)
  for _, name in ipairs(self.names) do
    local groups = not self.isFresh[name] and TSM.ProfileTable("groups", name)
    local hasAll = groups and true or false
    for path in pairs(hasAll and kept or {}) do
      if type(groups[path]) ~= "table" then hasAll = false end
    end
    isUnsure = isUnsure or hasAll
  end
  self:Move(from, fits[1], false, isUnsure)
end

-- Saves what TSM lists now, with a base for every profile the sync has no snapshot of, or one older than our last write
-- there (read once TSM has loaded that write)
function Match:Remember()
  local list = {}
  for _, name in ipairs(self.names) do
    local base = self.seen[name]
    local _, isWritten = Sync.IsSyncing(name)
    if isWritten and not (type(base) == "table" and base.isWritten) then
      base = Sync.Capture(name) or base
      if type(base) == "table" then base.isWritten = true end
    elseif base == nil or (base == true and not Sync.Snapshot(name)) then
      base = Sync.Capture(name) or base
    end
    list[name] = base
  end
  FileSystem.parts.Store().profilesSeen = list
end

local undo -- () puts every store back as it was before this run; nil while the run has nothing to carry

local function Run(names)
  local match = NewMatch(names)
  if #match.gone > 0 or #match.fresh > 0 then
    local undoFiles, undoSync = Core.KeepTable(FileSystem.parts.Store()), Core.KeepTable(Sync.parts.Store())
    local undoWaiting = TSM.KeepWaiting()
    undo = function()
      undoFiles()
      undoSync()
      undoWaiting()
    end
    match:FindExact()
    match:CarryExact()
    match:CarryEdited(match:CarryDuplicates())
  end
  match:Remember()
  local moved, deleted = {}, {}
  for _, rename in ipairs(match.renamed) do moved[rename.from] = true end
  for _, name in ipairs(match.gone) do
    if not moved[name] then deleted[#deleted + 1] = name end
  end
  for name in pairs(match.sourceOf) do -- (a name that was reused: the profile it was)
    if match.wasSeen[name] and not moved[name] then deleted[#deleted + 1] = name end
  end
  return match.renamed, deleted
end

-- Finds the TSM profiles renamed or duplicated since the last run and lets what RoboTools saves follow (the header has
-- the rules). Safe to call any time; with nothing new it only compares names. Returns whether it could tell (false
-- while TSM doesn't say which profiles it has: nothing may be dropped as a deleted profile's then).
---@return boolean done
function ProfileMatch.Run()
  if busy then return false end
  if not FileSystem.parts.Store() or not TSM.Profile() then return false end
  local names = TSM.Profiles()
  if #names == 0 then return false end
  busy, undo = true, nil
  local renamed, deleted = Core.SafeCall("TSM profiles", "matching renamed TSM profiles", Run, names)
  if not renamed and undo then
    Core.SafeCall("TSM profiles", "putting a half-followed TSM profile back", undo)
  end
  busy, undo = false, nil
  for _, name in ipairs(deleted or {}) do
    deletions[#deletions + 1] = { name = name }
    goneListeners.Tell(name)
  end
  for _, rename in ipairs(renamed or {}) do
    renames[#renames + 1] = rename
    renamedListeners.Tell(rename.from, rename.to, rename.isUnsure)
  end
  return renamed ~= nil
end
