--[[
  Keeps what RoboTools saves for a TSM profile when the player renames or copies it in TSM. TSM's rename is a copy with
  the old one deleted after, and it tells no addon. We save by the profile's name, so without this a renamed one looks
  new. Run it first at login and at every check point, before anything reads by the profile's name, writes, or cancels
  what waits. Nothing is written into TSM. When it can't tell what a new one was, nothing moves. When several match the
  gone one exactly, each gets a copy.
  Seen: TSM listed it at the last run. Gone: seen, but not listed now. New: listed, but not seen
  Base: a profile's groups as last read
  Reused: a seen name whose groups don't match its base, so it may be another profile now
  It's saved in global.fileSystem.profilesSeen: { [profile] = true, or its base when the sync's snapshot is missing or
  older than our last write (isWritten) }
]]

local _, ns = ...
local Core = ns.Core
local TSM, FileSystem, Sync = Core.TSM, Core.FileSystem, Core.Sync
local GetSavedForProfile = Core.ProfileData.GetSavedForProfile

local ProfileMatch = {}
Core.ProfileMatch = ProfileMatch

local busy = false
local renames = {} -- { from, to, isUnsure } found this session, for whoever signs up later
local renamedListeners = Core.Listeners.NewList("TSM profiles", "following a renamed TSM profile")
local deletions = {} -- { name } found this session, the same
local goneListeners = Core.Listeners.NewList("TSM profiles", "forgetting a deleted TSM profile")

--[[
  Run callback(from, to, isUnsure) for every renamed TSM profile, also those found earlier this session. isUnsure:
  another profile fits too, so `to` may be a copy the player made.
]]
---@param callback fun(from: string, to: string, isUnsure: boolean)
function ProfileMatch.OnRenamed(callback)
  for _, rename in ipairs(renames) do
    local from, to = rename.from, rename.to
    Core.RunSafely("TSM profiles", "following a renamed TSM profile", callback, from, to, rename.isUnsure)
  end
  renamedListeners.Add(callback)
end

--[[
  Run callback(name) for every TSM profile that's gone and wasn't moved to a new name (one that was only copied counts),
  also when another one has its name now, and also those found earlier this session. Sign up here before OnRenamed: a
  deleted profile's name can be a renamed one's next.
]]
---@param callback fun(name: string)
function ProfileMatch.OnGone(callback)
  for _, deletion in ipairs(deletions) do
    Core.RunSafely("TSM profiles", "forgetting a deleted TSM profile", callback, deletion.name)
  end
  goneListeners.Add(callback)
end

--- Get the saved list, or nil when there's none yet
local function GetSavedList()
  local store = FileSystem.parts.GetStore()
  return store and type(store.profilesSeen) == "table" and store.profilesSeen or nil
end

--- Mark a profile RoboTools made itself, so it's never matched to another
---@param name string
function ProfileMatch.NoteMade(name)
  local list = GetSavedList()
  if list then
    list[name] = true
  end
end

--- Drop a profile's base, when the sync saved a snapshot or our own write is about to change its groups
---@param name string
function ProfileMatch.DropBase(name)
  local list = GetSavedList()
  if list and list[name] then
    list[name] = true
  end
end

--- Comparing

local MARKS = { "paths", "own", "none", "signature" }

--- Check whether two readings of a profile's groups match. One from an older build, without every mark, never does
local function IsSameReading(now, base)
  if type(now) ~= "table" or type(base) ~= "table" then
    return false
  end

  for _, mark in ipairs(MARKS) do
    if type(base[mark]) ~= "table" or not Core.IsSame(now[mark], base[mark]) then
      return false
    end
  end

  -- With no groups they never match, or any new empty profile would
  return next(now.paths) ~= nil
end

--- Check whether two groups have the same operations, in the same order
local function HasSameOperations(first, second)
  if type(first) ~= "table" or type(second) ~= "table" then
    return false
  end

  for _, kind in ipairs(TSM.OPERATION_KINDS) do
    local firstNames = type(first[kind]) == "table" and first[kind] or {}
    local secondNames = type(second[kind]) == "table" and second[kind] or {}
    if (firstNames.override == true) ~= (secondNames.override == true) then
      return false
    end

    if #firstNames ~= #secondNames then
      return false
    end

    for index, name in ipairs(firstNames) do
      if secondNames[index] ~= name then
        return false
      end
    end
  end

  return true
end

--- Check whether two profiles are the same in TSM now, waiting items left out: the copy may be older than those
local function IsSameNow(fresh, listed)
  local groups, others = TSM.GetProfileTable("groups", fresh), TSM.GetProfileTable("groups", listed)
  local items, otherItems = TSM.GetProfileTable("groupItems", fresh), TSM.GetProfileTable("groupItems", listed)
  if not (groups and others and items and otherItems) then
    return false
  end

  local hasGroup = false
  for path, operations in pairs(groups) do
    if not HasSameOperations(operations, others[path]) then
      return false
    end

    hasGroup = hasGroup or path ~= TSM.BASE_GROUP
  end

  for path in pairs(others) do
    if groups[path] == nil then
      return false
    end
  end

  local waiting = TSM.GetWaitingMovesIn(listed)
  for item, path in pairs(items) do
    if otherItems[item] ~= path and not waiting[item] then
      return false
    end
  end

  for item in pairs(otherItems) do
    if items[item] == nil and not waiting[item] then
      return false
    end
  end

  -- With no groups they never match, or any new empty profile would
  return hasGroup
end

--- Check whether two profiles have the same operations in every group both have
local function IsSameWhereBoth(fresh, listed)
  local groups, others = TSM.GetProfileTable("groups", fresh), TSM.GetProfileTable("groups", listed)
  if not (groups and others) then
    return false
  end

  for path, operations in pairs(groups) do
    if others[path] and not HasSameOperations(operations, others[path]) then
      return false
    end
  end

  return true
end

--- Check whether every group with a job is gone, so another profile has its name now. False when none has a job
---@param profile string
---@return boolean
function ProfileMatch.IsReplaced(profile)
  local jobs, groups = FileSystem.CopySavedForProfile(profile).jobs, TSM.GetProfileTable("groups", profile)
  if not (jobs and groups) then
    return false
  end

  for path in pairs(jobs) do
    if groups[path] then
      return false
    end
  end

  return true
end

--- What became of each profile. These only read

local Match = {}
Match.__index = Match

--[[
  One run's facts
  seen: { [profile] = true or its base }, changed as the data moves
  sourceOf: { [profile] = the profile it was before }
  isUnclear: { [profile] = whether any gone profile matched it }
]]
local function NewMatch(names)
  local list = GetSavedList()
  local self = setmetatable({
    names = names,
    listed = {},
    seen = {},
    wasSeen = {},
    gone = {},
    fresh = {},
    isFresh = {},
    sourceOf = {},
    isUnclear = {},
    renamed = {},
  }, Match)
  if list then
    for name, base in pairs(list) do self.seen[name] = base end
  else
    -- The first run ever: what has jobs or a snapshot was there before
    for _, name in ipairs(FileSystem.GetProfilesWithJobs()) do
      self.seen[name] = true
    end

    for _, name in ipairs(Sync.GetSnapshotProfiles()) do
      self.seen[name] = true
    end
  end

  for _, name in ipairs(names) do
    self.listed[name] = true
    if not self.seen[name] then
      self.fresh[#self.fresh + 1], self.isFresh[name] = name, true
    end
  end

  for name in pairs(self.seen) do
    self.wasSeen[name] = true -- a copy, since seen changes as the data moves
    if not self.listed[name] then
      self.gone[#self.gone + 1] = name
    end
  end

  table.sort(self.gone)
  return self
end

--- Get a profile's base: its own, else the sync's snapshot
---@param profile string
---@return table|nil base
function Match:GetBase(profile)
  local base = self.seen[profile]
  return type(base) == "table" and base or Sync.GetSnapshot(profile)
end

--- Check whether a profile's groups are exactly what another's were
---@param target string
---@param source string
---@return boolean
function Match:IsExact(target, source)
  local base = self:GetBase(source)
  return base ~= nil and IsSameReading(Sync.Capture(target, source), base)
end

--- Get the one profile this one was, and whether any matched. Of several, the only one with something saved, else nil
---@param target string
---@param sources string[]
---@return string|nil source
---@return boolean anyMatched
function Match:FindSource(target, sources)
  local matches = {}
  for _, source in ipairs(sources) do
    if source ~= target and self:IsExact(target, source) then
      matches[#matches + 1] = source
    end
  end

  if #matches > 1 then
    local saved = {}
    for _, source in ipairs(matches) do
      if GetSavedForProfile(source) or Sync.GetSnapshot(source) or next(TSM.GetWaitingMovesIn(source)) then
        saved[#saved + 1] = source
      end
    end

    if #saved == 1 then
      matches = saved
    end
  end

  return #matches == 1 and matches[1] or nil, #matches > 0
end

--- List the seen names whose groups changed: reused, or just edited in TSM. Our own write doesn't count
---@return string[]
function Match:GetReusedNames()
  local reused = {}
  for _, name in ipairs(self.names) do
    local base = self.seen[name]
    local isOurs = Sync.IsSyncing(name) and not (type(base) == "table" and base.isWritten)
    if base and not isOurs and self:GetBase(name) and not self:IsExact(name, name) then
      reused[#reused + 1] = name
    end
  end

  return reused
end

--- Find the profile each new or reused one was, for the exact matches
function Match:FindExact()
  if #self.gone == 0 then
    return
  end

  local sources, isSource, targets = {}, {}, {}
  for _, name in ipairs(self.gone) do sources[#sources + 1] = name end
  for _, name in ipairs(self.fresh) do targets[#targets + 1] = name end
  for _, name in ipairs(self:GetReusedNames()) do
    targets[#targets + 1] = name
  end
  local found
  repeat
    found = false
    for _, target in ipairs(targets) do
      self.sourceOf[target], self.isUnclear[target] = self:FindSource(target, sources)
    end

    -- What a reused name was before is gone too
    for _, target in ipairs(targets) do
      if self.sourceOf[target] and self.listed[target] and self.seen[target] and not isSource[target] then
        sources[#sources + 1], isSource[target], found = target, true, true
      end
    end
  until not found

  -- Every chain has to start at a gone profile. Two that swapped names would only chase each other
  local loose = {}
  for target, source in pairs(self.sourceOf) do
    local steps = 0
    while source and self.listed[source] and steps <= #targets do
      source, steps = self.sourceOf[source], steps + 1
    end

    if not source or self.listed[source] then
      loose[#loose + 1] = target
    end
  end

  for _, target in ipairs(loose) do self.sourceOf[target] = nil end
end

--- List the groups with something saved in a gone profile, of those its base had
---@param profile string
---@return table<string, boolean>
function Match:GetKeptGroups(profile)
  local saved, base, groups = GetSavedForProfile(profile), self:GetBase(profile), {}
  if not saved then
    return groups
  end

  for _, byPath in ipairs({
    saved.files.jobs or {},
    saved.files.held or {},
    saved.files.settings or {},
    saved.kept.dnsStash or {},
    saved.kept.dnsGiven or {},
  }) do
    for path in pairs(byPath) do
      if not base or type(base.paths) ~= "table" or base.paths[path] then
        groups[path] = true
      end
    end
  end

  return groups
end

--- Moving and copying

--- Move all that's saved for a profile to another, over anything there. Without what waits, jobs go by TSM's paths
---@param from string
---@param to string
---@param withWaiting boolean
---@param isUnsure boolean|nil another profile fits as well (ProfileMatch.OnRenamed)
function Match:Move(from, to, withWaiting, isUnsure)
  FileSystem.MoveProfile(from, to, not withWaiting)
  TSM.MoveKeptOperations(from, to)
  Sync.MoveProfile(from, to)
  TSM.DropWaiting(to)
  if withWaiting then
    TSM.MoveWaiting(from, to)
  end

  self.seen[to], self.seen[from] = self.seen[from], nil
  self.renamed[#self.renamed + 1] = { from = from, to = to, isUnsure = isUnsure == true }
end

--- Copy what's saved for a profile to another, over anything left under that name
---@param from string
---@param to string
function Match:Copy(from, to)
  FileSystem.CopyProfile(from, to)
  TSM.CopyKeptOperations(from, to)
  Sync.ForgetProfile(to)
  TSM.DropWaiting(to)
  self.seen[to] = nil -- read again at the end of the run
end

--[[
  Carry out the exact matches. A reused name hands on what it had before it's written over. When several match one,
  each gets a copy, and the one in use gets the waiting changes too.
]]
function Match:CarryExact()
  local targetsOf, current = {}, TSM.GetProfile()
  for _, target in ipairs(self.names) do
    local source = self.sourceOf[target]
    if source then
      targetsOf[source] = targetsOf[source] or {}
      table.insert(targetsOf[source], target)
    end
  end

  local function Carry(source)
    local targets = targetsOf[source]
    if not targets then
      return
    end

    targetsOf[source] = nil
    local whole = #targets == 1 and targets[1] or nil
    for _, target in ipairs(targets) do
      Carry(target)
      if target == current then
        whole = target
      end
    end

    for _, target in ipairs(targets) do
      if target ~= whole then
        self:Copy(source, target)
      end
    end

    if whole then
      self:Move(source, whole, true, #targets > 1)
    end
  end

  local sources = {}
  for source in pairs(targetsOf) do sources[#sources + 1] = source end
  table.sort(sources)
  for _, source in ipairs(sources) do Carry(source) end
end

--- Get the listed profile a new one is a copy of, and whether any matched. Those with something saved have to agree
---@param fresh string
---@param isSame fun(fresh: string, listed: string): boolean
---@return string|nil original
---@return boolean anySame
function Match:FindOriginal(fresh, isSame)
  local anySame, from, saved, agree = false, nil, nil, true
  for _, listed in ipairs(self.names) do
    if not self.isFresh[listed] and isSame(fresh, listed) then
      anySame = true
      local own = GetSavedForProfile(listed)
      if own and saved and not Core.IsSame(own, saved) then
        agree = false
      end

      if own and not saved then
        from, saved = listed, own
      end
    end
  end

  return agree and from or nil, anySame
end

--- Copy or move to each new profile that matches a listed one. Lists the new ones that match none
---@return string[] left
function Match:CarryDuplicates()
  --- For an original that was edited since. Its base has no operation names, so those are compared as they are now
  local function WasSame(fresh, listed)
    return self:IsExact(fresh, listed) and IsSameWhereBoth(fresh, listed)
  end

  --- The listed one was renamed and its name reused, so the new one is it: a move, not a copy. Ask before WasSame
  local function WasReplaced(fresh, listed)
    return self.seen[listed] and self:IsExact(fresh, listed) and ProfileMatch.IsReplaced(listed)
  end

  local function CountEntries(isSame, listed)
    local count = 0
    for _, fresh in ipairs(self.fresh) do
      if isSame(fresh, listed) then
        count = count + 1
      end
    end

    return count
  end

  local left = {}
  for _, fresh in ipairs(self.fresh) do
    if not self.sourceOf[fresh] then
      local from, anySame, wasRenamed = nil, false, false
      if not self.isUnclear[fresh] then
        from, anySame = self:FindOriginal(fresh, IsSameNow)
        if not anySame then
          from, anySame = self:FindOriginal(fresh, WasReplaced)
          wasRenamed = from ~= nil
        end

        if not anySame then
          from, anySame = self:FindOriginal(fresh, WasSame)
        end
      end

      if wasRenamed then
        self:Move(from, fresh, true, CountEntries(WasReplaced, from) > 1)
      elseif from then
        self:Copy(from, fresh)
      end

      if not anySame then
        left[#left + 1] = fresh
      end
    end
  end

  return left
end

--- Follow a rename that was edited since: one gone profile left, and one new one with every group we saved for
---@param left string[] the new profiles nothing matched
function Match:CarryEdited(left)
  local moved, from = {}, nil
  for _, source in pairs(self.sourceOf) do moved[source] = true end
  local count = 0
  for _, name in ipairs(self.gone) do
    if not moved[name] and GetSavedForProfile(name) then
      from, count = name, count + 1
    end
  end

  if count ~= 1 then
    return
  end

  local kept, fits = self:GetKeptGroups(from), {}
  if not next(kept) then
    return
  end

  for _, fresh in ipairs(left) do
    local groups = TSM.GetProfileTable("groups", fresh)
    local hasAll = groups ~= nil
    for path in pairs(hasAll and kept or {}) do
      if type(groups[path]) ~= "table" then
        hasAll = false
      end
    end

    if hasAll then
      fits[#fits + 1] = fresh
    end
  end

  if #fits ~= 1 or self.isUnclear[fits[1]] then
    return
  end

  -- One listed before may have them all too, and then the new one may be its copy
  local isUnsure = false
  for _, name in ipairs(self.names) do
    local groups = not self.isFresh[name] and TSM.GetProfileTable("groups", name)
    local hasAll = groups and true or false
    for path in pairs(hasAll and kept or {}) do
      if type(groups[path]) ~= "table" then
        hasAll = false
      end
    end

    isUnsure = isUnsure or hasAll
  end

  -- Edited since, so what waited for the old one doesn't come along
  self:Move(from, fits[1], false, isUnsure)
end

--- Save what TSM lists now, with a base where the sync has no snapshot or one older than our last write
function Match:RememberProfiles()
  local list = {}
  for _, name in ipairs(self.names) do
    local base = self.seen[name]
    local _, isWritten = Sync.IsSyncing(name)
    if isWritten and not (type(base) == "table" and base.isWritten) then
      base = Sync.Capture(name) or base
      if type(base) == "table" then
        base.isWritten = true
      end
    elseif base == nil or (base == true and not Sync.GetSnapshot(name)) then
      base = Sync.Capture(name) or base
    end

    list[name] = base
  end

  FileSystem.parts.GetStore().profilesSeen = list
end

local undo -- puts every store back, once the run has something to carry

local function Run(names)
  local match = NewMatch(names)
  if #match.gone > 0 or #match.fresh > 0 then
    undo = Core.ProfileData.Keep()
    match:FindExact()
    match:CarryExact()
    match:CarryEdited(match:CarryDuplicates())
  end

  match:RememberProfiles()
  local moved, deleted = {}, {}
  for _, rename in ipairs(match.renamed) do moved[rename.from] = true end
  for _, name in ipairs(match.gone) do
    if not moved[name] then
      deleted[#deleted + 1] = name
    end
  end

  -- The profile that had a reused name before is gone too
  for name in pairs(match.sourceOf) do
    if match.wasSeen[name] and not moved[name] then
      deleted[#deleted + 1] = name
    end
  end

  return match.renamed, deleted
end

--[[
  Follow the TSM profiles renamed or copied since the last run. False when TSM can't say or the run broke: then drop
  nothing as deleted.
]]
---@return boolean done
function ProfileMatch.Run()
  if busy then
    return false
  end

  if not FileSystem.parts.GetStore() or not TSM.GetProfile() then
    return false
  end

  local names = TSM.GetProfiles()
  if #names == 0 then
    return false
  end

  busy, undo = true, nil
  local renamed, deleted = Core.RunSafely("TSM profiles", "matching renamed TSM profiles", Run, names)
  if not renamed and undo then
    Core.RunSafely("TSM profiles", "putting a half-followed TSM profile back", undo)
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
