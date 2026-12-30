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

-- What two readings of a profile's groups are compared by
local MARKS = { "paths", "own", "none", "signature" }

local isBusy = false
local undo -- puts every store back, once a run has something to carry
local renames = {} -- { oldName, newName, isUnsure } found this session, for whoever signs up later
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
    local oldName, newName = rename.oldName, rename.newName
    Core.RunSafely("TSM profiles", "following a renamed TSM profile", callback, oldName, newName, rename.isUnsure)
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

--- Note a profile RoboTools made itself, so it's never matched to another
---@param name string
function ProfileMatch.NoteMadeProfile(name)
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

--- Check whether two readings of a profile's groups match. One from an older build, without every mark, never does
local function IsSameReading(currentSnapshot, base)
  if type(currentSnapshot) ~= "table" or type(base) ~= "table" then
    return false
  end

  for _, mark in ipairs(MARKS) do
    if type(base[mark]) ~= "table" or not Core.IsSame(currentSnapshot[mark], base[mark]) then
      return false
    end
  end

  -- With no groups they never match, or any new empty profile would
  return next(currentSnapshot.paths) ~= nil
end

--- Check whether two lists of one kind of operation match, in the same order
local function HasSameNames(firstNames, secondNames)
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

  return true
end

--- Check whether two groups have the same operations, in the same order
local function HasSameOperations(firstOperations, secondOperations)
  if type(firstOperations) ~= "table" or type(secondOperations) ~= "table" then
    return false
  end

  for _, kind in ipairs(TSM.OPERATION_KINDS) do
    local firstNames = type(firstOperations[kind]) == "table" and firstOperations[kind] or {}
    local secondNames = type(secondOperations[kind]) == "table" and secondOperations[kind] or {}
    if not HasSameNames(firstNames, secondNames) then
      return false
    end
  end

  return true
end

--- Check whether two profiles have the same groups with the same operations, at least one group beside Base Group
local function HasSameGroups(groups, otherGroups)
  local hasGroup = false
  for path, operations in pairs(groups) do
    if not HasSameOperations(operations, otherGroups[path]) then
      return false
    end

    hasGroup = hasGroup or path ~= TSM.BASE_GROUP
  end

  for path in pairs(otherGroups) do
    if groups[path] == nil then
      return false
    end
  end

  -- With no groups they never match, or any new empty profile would
  return hasGroup
end

--- Check whether two profiles have the same items in the same groups, leaving out the items with a waiting move
local function HasSameItems(items, otherItems, waitingMoves)
  for item, path in pairs(items) do
    if otherItems[item] ~= path and not waitingMoves[item] then
      return false
    end
  end

  for item in pairs(otherItems) do
    if items[item] == nil and not waitingMoves[item] then
      return false
    end
  end

  return true
end

--- Check whether two profiles are the same in TSM now, waiting items left out: the copy may be older than those
local function IsSameNow(newProfile, listedProfile)
  local groups, otherGroups = TSM.GetProfileTable("groups", newProfile), TSM.GetProfileTable("groups", listedProfile)
  local items, otherItems =
    TSM.GetProfileTable("groupItems", newProfile), TSM.GetProfileTable("groupItems", listedProfile)
  if not (groups and otherGroups and items and otherItems) then
    return false
  end

  return HasSameGroups(groups, otherGroups) and HasSameItems(items, otherItems, TSM.GetWaitingMovesIn(listedProfile))
end

--- Check whether two profiles have the same operations in every group both have
local function HasSameOperationsInShared(newProfile, listedProfile)
  local groups, otherGroups = TSM.GetProfileTable("groups", newProfile), TSM.GetProfileTable("groups", listedProfile)
  if not (groups and otherGroups) then
    return false
  end

  for path, operations in pairs(groups) do
    if otherGroups[path] and not HasSameOperations(operations, otherGroups[path]) then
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

--- Read what was seen at the last run, as a copy
local function ReadSeen()
  local seen = {}
  local list = GetSavedList()
  if list then
    for name, base in pairs(list) do seen[name] = base end
    return seen
  end

  -- The first run ever: what has jobs or a snapshot was there before
  for _, name in ipairs(FileSystem.GetProfilesWithJobs()) do
    seen[name] = true
  end

  for _, name in ipairs(Sync.GetSnapshotProfiles()) do seen[name] = true end

  return seen
end

--[[
  Read one run's facts
  seen: { [profile] = true or its base }, changed as the data moves
  sourceOf: { [profile] = the profile it was before }
  hasGoneMatch: { [profile] = whether any gone profile matched it }
]]
local function NewMatch(names)
  local self = setmetatable({
    names = names,
    listed = {},
    seen = ReadSeen(),
    wasSeen = {},
    gone = {},
    fresh = {},
    isFresh = {},
    sourceOf = {},
    hasGoneMatch = {},
    renamed = {},
  }, Match)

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

--- Find a profile's base: its own, else the sync's snapshot
---@param profile string
---@return table|nil base
function Match:FindBase(profile)
  local base = self.seen[profile]
  return type(base) == "table" and base or Sync.GetSnapshot(profile)
end

--- Check whether a profile's groups are exactly what another's were
---@param target string
---@param source string
---@return boolean
function Match:IsExact(target, source)
  local base = self:FindBase(source)
  return base ~= nil and IsSameReading(Sync.Capture(target, source), base)
end

--- Get the one profile this one was, and whether any matched. Of several, the only one with something saved, else nil
---@param target string
---@param sources string[]
---@return string|nil source
---@return boolean hasMatch
function Match:FindSource(target, sources)
  local matchingSources = {}
  for _, source in ipairs(sources) do
    if source ~= target and self:IsExact(target, source) then
      matchingSources[#matchingSources + 1] = source
    end
  end

  if #matchingSources > 1 then
    local savedSources = {}
    for _, source in ipairs(matchingSources) do
      if GetSavedForProfile(source) or Sync.GetSnapshot(source) or next(TSM.GetWaitingMovesIn(source)) then
        savedSources[#savedSources + 1] = source
      end
    end

    if #savedSources == 1 then
      matchingSources = savedSources
    end
  end

  return #matchingSources == 1 and matchingSources[1] or nil, #matchingSources > 0
end

--- List the seen names whose groups changed: reused, or just edited in TSM. Our own write doesn't count
---@return string[]
function Match:GetReusedNames()
  local reusedNames = {}
  for _, name in ipairs(self.names) do
    local base = self.seen[name]
    local isOurs = Sync.IsSyncing(name) and not (type(base) == "table" and base.isWritten)
    if base and not isOurs and self:FindBase(name) and not self:IsExact(name, name) then
      reusedNames[#reusedNames + 1] = name
    end
  end

  return reusedNames
end

--- Forget the matches whose chain doesn't start at a gone profile. Two that swapped names would only chase each other
---@param targetCount integer
function Match:DropLoops(targetCount)
  local looseTargets = {}
  for target, source in pairs(self.sourceOf) do
    local steps = 0
    while source and self.listed[source] and steps <= targetCount do
      source, steps = self.sourceOf[source], steps + 1
    end

    if not source or self.listed[source] then
      looseTargets[#looseTargets + 1] = target
    end
  end

  for _, target in ipairs(looseTargets) do self.sourceOf[target] = nil end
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

  local isFound
  repeat
    isFound = false
    for _, target in ipairs(targets) do
      self.sourceOf[target], self.hasGoneMatch[target] = self:FindSource(target, sources)
    end

    -- What a reused name was before is gone too
    for _, target in ipairs(targets) do
      if self.sourceOf[target] and self.listed[target] and self.seen[target] and not isSource[target] then
        sources[#sources + 1], isSource[target], isFound = target, true, true
      end
    end
  until not isFound

  self:DropLoops(#targets)
end

--- List the groups with something saved in a gone profile, of those its base had
---@param profile string
---@return table<string, boolean>
function Match:GetKeptGroups(profile)
  local saved, base, groups = GetSavedForProfile(profile), self:FindBase(profile), {}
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
---@param oldName string
---@param newName string
---@param withWaiting boolean
---@param isUnsure boolean|nil another profile fits as well (ProfileMatch.OnRenamed)
function Match:Move(oldName, newName, withWaiting, isUnsure)
  FileSystem.MoveProfile(oldName, newName, not withWaiting)
  TSM.MoveKeptOperations(oldName, newName)
  Sync.MoveProfile(oldName, newName)
  TSM.DropWaiting(newName)
  if withWaiting then
    TSM.MoveWaiting(oldName, newName)
  end

  self.seen[newName], self.seen[oldName] = self.seen[oldName], nil
  self.renamed[#self.renamed + 1] = { oldName = oldName, newName = newName, isUnsure = isUnsure == true }
end

--- Copy what's saved for a profile to another, over anything left under that name
---@param source string
---@param target string
function Match:Copy(source, target)
  FileSystem.CopyProfile(source, target)
  TSM.CopyKeptOperations(source, target)
  Sync.ForgetProfile(target)
  TSM.DropWaiting(target)
  self.seen[target] = nil -- read again at the end of the run
end

--- Hand a profile's data to the ones that were it, after they've handed on what they had themselves
---@param source string
---@param targetsOf table<string, string[]> emptied as it goes
---@param currentProfile string|nil
function Match:CarrySource(source, targetsOf, currentProfile)
  local targets = targetsOf[source]
  if not targets then
    return
  end

  targetsOf[source] = nil
  local wholeTarget = #targets == 1 and targets[1] or nil
  for _, target in ipairs(targets) do
    self:CarrySource(target, targetsOf, currentProfile)
    if target == currentProfile then
      wholeTarget = target
    end
  end

  for _, target in ipairs(targets) do
    if target ~= wholeTarget then
      self:Copy(source, target)
    end
  end

  if wholeTarget then
    self:Move(source, wholeTarget, true, #targets > 1)
  end
end

--[[
  Carry out the exact matches. A reused name hands on what it had before it's written over. When several match one,
  each gets a copy, and the one in use gets the waiting changes too.
]]
function Match:CarryExact()
  local targetsOf, currentProfile = {}, TSM.GetProfile()
  for _, target in ipairs(self.names) do
    local source = self.sourceOf[target]
    if source then
      targetsOf[source] = targetsOf[source] or {}
      table.insert(targetsOf[source], target)
    end
  end

  local sources = {}
  for source in pairs(targetsOf) do sources[#sources + 1] = source end
  table.sort(sources)
  for _, source in ipairs(sources) do
    self:CarrySource(source, targetsOf, currentProfile)
  end
end

--- Get the listed profile a new one is a copy of, and whether any matched. Those with something saved have to agree
---@param newProfile string
---@param isSame fun(newProfile: string, listedProfile: string): boolean
---@return string|nil original
---@return boolean hasMatch
function Match:FindOriginal(newProfile, isSame)
  local hasMatch, original, saved, doesAgree = false, nil, nil, true
  for _, listedProfile in ipairs(self.names) do
    if not self.isFresh[listedProfile] and isSame(newProfile, listedProfile) then
      hasMatch = true
      local savedForListed = GetSavedForProfile(listedProfile)
      if savedForListed and saved and not Core.IsSame(savedForListed, saved) then
        doesAgree = false
      end

      if savedForListed and not saved then
        original, saved = listedProfile, savedForListed
      end
    end
  end

  return doesAgree and original or nil, hasMatch
end

--[[
  Find what a new profile copies or replaces: the same as one now, else one renamed with its name reused, else one that
  was edited since. Also gives whether any matched, and whether it's a rename.
]]
---@param newProfile string
---@param wasReplaced fun(newProfile: string, listedProfile: string): boolean
---@param wasSame fun(newProfile: string, listedProfile: string): boolean
---@return string|nil original
---@return boolean hasMatch
---@return boolean wasRenamed
function Match:FindDuplicate(newProfile, wasReplaced, wasSame)
  if self.hasGoneMatch[newProfile] then
    return nil, false, false
  end

  local original, hasMatch = self:FindOriginal(newProfile, IsSameNow)
  if hasMatch then
    return original, hasMatch, false
  end

  original, hasMatch = self:FindOriginal(newProfile, wasReplaced)
  local wasRenamed = original ~= nil
  if not hasMatch then
    original, hasMatch = self:FindOriginal(newProfile, wasSame)
  end

  return original, hasMatch, wasRenamed
end

--- Count the new profiles that match a listed one
---@param isSame fun(newProfile: string, listedProfile: string): boolean
---@param listedProfile string
---@return integer
function Match:CountMatches(isSame, listedProfile)
  local count = 0
  for _, newProfile in ipairs(self.fresh) do
    if isSame(newProfile, listedProfile) then
      count = count + 1
    end
  end

  return count
end

--- Copy or move to each new profile that matches a listed one. Lists the new ones that match none
---@return string[] unmatchedProfiles
function Match:CarryDuplicates()
  --- For an original that was edited since. Its base has no operation names, so those are compared as they are now
  local function WasSame(newProfile, listedProfile)
    return self:IsExact(newProfile, listedProfile) and HasSameOperationsInShared(newProfile, listedProfile)
  end

  --- The listed one was renamed and its name reused, so the new one is it: a move, not a copy. Ask before WasSame
  local function WasReplaced(newProfile, listedProfile)
    return self.seen[listedProfile]
      and self:IsExact(newProfile, listedProfile)
      and ProfileMatch.IsReplaced(listedProfile)
  end

  local unmatchedProfiles = {}
  for _, newProfile in ipairs(self.fresh) do
    if not self.sourceOf[newProfile] then
      local original, hasMatch, wasRenamed = self:FindDuplicate(newProfile, WasReplaced, WasSame)
      if wasRenamed then
        self:Move(original, newProfile, true, self:CountMatches(WasReplaced, original) > 1)
      elseif original then
        self:Copy(original, newProfile)
      end

      if not hasMatch then
        unmatchedProfiles[#unmatchedProfiles + 1] = newProfile
      end
    end
  end

  return unmatchedProfiles
end

--- Find the gone profile with something saved that nothing was matched to, when there's exactly one
function Match:FindOnlyUnmatched()
  local movedProfiles = {}
  for _, source in pairs(self.sourceOf) do movedProfiles[source] = true end

  local onlyName, count = nil, 0
  for _, name in ipairs(self.gone) do
    if not movedProfiles[name] and GetSavedForProfile(name) then
      onlyName, count = name, count + 1
    end
  end

  if count ~= 1 then
    return nil
  end
  return onlyName
end

--- Check whether a profile's groups include every one of these paths
local function HasAllGroups(groups, paths)
  if not groups then
    return false
  end

  for path in pairs(paths) do
    if type(groups[path]) ~= "table" then
      return false
    end
  end

  return true
end

--- Follow a rename that was edited since: one gone profile left, and one new one with every group we saved for
---@param unmatchedProfiles string[] the new profiles nothing matched
function Match:CarryEdited(unmatchedProfiles)
  local goneName = self:FindOnlyUnmatched()
  if not goneName then
    return
  end

  local keptGroups = self:GetKeptGroups(goneName)
  if not next(keptGroups) then
    return
  end

  local fittingProfiles = {}
  for _, newProfile in ipairs(unmatchedProfiles) do
    if HasAllGroups(TSM.GetProfileTable("groups", newProfile), keptGroups) then
      fittingProfiles[#fittingProfiles + 1] = newProfile
    end
  end

  if #fittingProfiles ~= 1 or self.hasGoneMatch[fittingProfiles[1]] then
    return
  end

  -- One listed before may have them all too, and then the new one may be its copy
  local isUnsure = false
  for _, name in ipairs(self.names) do
    if not self.isFresh[name] and HasAllGroups(TSM.GetProfileTable("groups", name), keptGroups) then
      isUnsure = true
    end
  end

  -- Edited since, so what waited for the old one doesn't come along
  self:Move(goneName, fittingProfiles[1], false, isUnsure)
end

--- The run

--- Get the base to save for a listed profile: read again where there's none, or one older than our last write
---@param name string
---@return table|boolean|nil base
function Match:GetBaseToRemember(name)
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

  return base
end

--- Save what TSM lists now, with a base where the sync has no snapshot or one older than our last write
function Match:RememberProfiles()
  local list = {}
  for _, name in ipairs(self.names) do
    list[name] = self:GetBaseToRemember(name)
  end
  FileSystem.parts.GetStore().profilesSeen = list
end

--- List the profiles that are gone for good: not moved to a new name
function Match:ListDeleted()
  local movedProfiles, goneNames = {}, {}
  for _, rename in ipairs(self.renamed) do
    movedProfiles[rename.oldName] = true
  end

  for _, name in ipairs(self.gone) do
    if not movedProfiles[name] then
      goneNames[#goneNames + 1] = name
    end
  end

  -- The profile that had a reused name before is gone too
  for name in pairs(self.sourceOf) do
    if self.wasSeen[name] and not movedProfiles[name] then
      goneNames[#goneNames + 1] = name
    end
  end

  return goneNames
end

--- Match what TSM lists now with the last run, and carry what's saved along. Gives the renames and the deleted names
local function MatchProfiles(names)
  local match = NewMatch(names)
  if #match.gone > 0 or #match.fresh > 0 then
    undo = Core.ProfileData.CreateUndo()
    match:FindExact()
    match:CarryExact()
    match:CarryEdited(match:CarryDuplicates())
  end

  match:RememberProfiles()
  return match.renamed, match:ListDeleted()
end

--- Tell whoever signed up what a run found, the deletions first, and keep it for those who sign up later
local function TellProfileChanges(renamed, goneNames)
  for _, name in ipairs(goneNames) do
    deletions[#deletions + 1] = { name = name }
    goneListeners.Tell(name)
  end

  for _, rename in ipairs(renamed) do
    renames[#renames + 1] = rename
    renamedListeners.Tell(rename.oldName, rename.newName, rename.isUnsure)
  end
end

--[[
  Follow the TSM profiles renamed or copied since the last run. False when TSM can't say or the run broke: then drop
  nothing as deleted.
]]
---@return boolean done
function ProfileMatch.Run()
  if isBusy then
    return false
  end

  if not FileSystem.parts.GetStore() or not TSM.GetProfile() then
    return false
  end

  local names = TSM.GetProfiles()
  if #names == 0 then
    return false
  end

  isBusy, undo = true, nil
  local renamed, goneNames = Core.RunSafely("TSM profiles", "matching renamed TSM profiles", MatchProfiles, names)
  if not renamed and undo then
    Core.RunSafely("TSM profiles", "putting a half-followed TSM profile back", undo)
  end

  isBusy, undo = false, nil
  TellProfileChanges(renamed or {}, goneNames or {})
  return renamed ~= nil
end
