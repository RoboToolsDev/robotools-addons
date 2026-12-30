--[[
  Hands an older build's group jobs out to the TSM profiles (it had one table for the whole account), drops the jobs of
  groups that are gone, and moves what's saved with a renamed or copied TSM profile.
  Nothing in here prints or writes into TSM.
]]

local _, ns = ...
local Core = ns.Core
local TSM, FileSystem = Core.TSM, Core.FileSystem
local GetStore = FileSystem.parts.GetStore

local ROLE = FileSystem.ROLE_ATTR

--- Get the job a shape part sits under. DNSGroup.lua loads after this file
local function GetParentRole(role)
  return Core.DNSGroup.GetParentRole(role)
end

--[[
  isBusy: a hand-out is running, and it reads jobs itself
  hasFailed: it hit an error, so no second try
  isUnlisted: TSM listed no profiles, so only a check point asks again
]]
local isBusy, hasFailed, isUnlisted = false, false, false

local function HasJob(values)
  return type(values) == "table" and values[ROLE] ~= nil
end

--- List the jobs a profile's groups have already: after a downgrade and back, this hands out again
local function ListTakenRoles(jobs, groups)
  local isTaken = {}
  for path, values in pairs(jobs) do
    if type(groups[path]) == "table" and HasJob(values) then
      isTaken[values[ROLE]] = true
    end
  end

  return isTaken
end

--- List the jobs a share offers on paths the profile has, the groups above first, and how often each job is offered
local function ListOffers(share, groups, jobs)
  local paths = {}
  for path in pairs(share) do
    if type(path) == "string" and path ~= "" and type(groups[path]) == "table" then
      paths[#paths + 1] = path
    end
  end

  table.sort(paths, TSM.IsHigherGroup)
  local offers, offerCounts = {}, {}
  for _, path in ipairs(paths) do
    local role = type(share[path]) == "table" and share[path][ROLE] or nil
    -- "class:<item class ID>" was an older build's job. It's none now, so that group is the player's own
    if type(role) == "string" and not role:find("^class:") and not HasJob(jobs[path]) then
      offers[#offers + 1] = { path = path, role = role }
      offerCounts[role] = (offerCounts[role] or 0) + 1
    end
  end

  return offers, offerCounts
end

--- Check whether a group can take the offered job, a Suggest part only under Suggest's group unless isBuilt
local function CanTakeOffer(offer, profile, jobs, isBuilt)
  local partOf = GetParentRole(offer.role)
  local parent = partOf and jobs[TSM.GetParentGroup(offer.path)]
  if not Core.DNSGroup.CanTakeJob(offer.path, offer.role, true, profile, true) then
    return false
  end
  return isBuilt or not partOf or (type(parent) == "table" and parent[ROLE] == partOf)
end

--[[
  Hand one share out into one profile's jobs, one group per job, only on paths the profile has.
  isBuilt: the shape was built or offered there, so it keeps its jobs without a check (one of ours with a stray item has
  to stay ours). When several paths have the same job, the one that can take it wins, else the first.
  In any other profile the group has to be able to take the job, and a Suggest part has to sit under Suggest's group.
]]
local function HandOutShare(share, profile, groups, jobs, isBuilt)
  local isTaken = ListTakenRoles(jobs, groups)
  local offers, offerCounts = ListOffers(share, groups, jobs)
  local passCount = 1
  if isBuilt then
    passCount = 2
  end

  -- The first pass gives a job to a group that can take it. A built shape's second gives what's left to the first group
  for pass = 1, passCount do
    for _, offer in ipairs(offers) do
      local path, role = offer.path, offer.role
      local isOpen = not isTaken[role] and not HasJob(jobs[path])
      local isSure = pass == 2 or (isBuilt and offerCounts[role] == 1)
      if isOpen and (isSure or CanTakeOffer(offer, profile, jobs, isBuilt)) then
        local ownValues = type(jobs[path]) == "table" and jobs[path] or {}
        ownValues[ROLE] = role
        jobs[path], isTaken[role] = ownValues, true
      end
    end
  end
end

--- Hand a profile's shares out into its jobs. Gives the jobs, or nil when it has none
local function HandOutToProfile(shares, profile, groups, savedJobs, isBuilt)
  local jobs = type(savedJobs) == "table" and savedJobs or {}
  -- Not ipairs: the first share is nil when nothing was held
  for index = 1, 2 do
    if type(shares[index]) == "table" then
      HandOutShare(shares[index], profile, groups, jobs, isBuilt)
    end
  end

  return next(jobs) and jobs or nil
end

--- Join a profile's shares into one copy to hold, the first one winning. Nil when there's nothing to hold
local function MergeShares(shares)
  local mergedShare = {}
  -- Not ipairs: the first share is nil when nothing was held
  for index = 1, 2 do
    for path, values in pairs(type(shares[index]) == "table" and shares[index] or {}) do
      if mergedShare[path] == nil and type(values) == "table" then
        mergedShare[path] = Core.Copy(values)
      end
    end
  end

  if next(mergedShare) then
    return mergedShare
  end
  return nil
end

--- Hand the older jobs out to every profile, on copies saved at the end, so an error leaves each saved table as it was
local function HandOutJobs(store, names)
  local accountJobs = type(store.attrs) == "table" and next(store.attrs) and store.attrs or nil
  local heldJobs = type(store.jobsHeld) == "table" and Core.Copy(store.jobsHeld) or {}
  local allJobs = type(store.groupAttrs) == "table" and Core.Copy(store.groupAttrs) or {}
  local shape = FileSystem.GetSection("dnsGroup")
  local states = shape and type(shape.profiles) == "table" and shape.profiles or {}

  local listedProfiles = {}
  for _, profile in ipairs(names) do
    listedProfiles[profile] = true
    local shares = { heldJobs[profile], accountJobs }
    heldJobs[profile] = nil
    local groups = TSM.GetProfileTable("groups", profile)
    if type(groups) == "table" then
      allJobs[profile] = HandOutToProfile(shares, profile, groups, allJobs[profile], states[profile] ~= nil)
    else
      heldJobs[profile] = MergeShares(shares)
    end
  end

  for profile in pairs(heldJobs) do
    -- TSM no longer has this profile
    if not listedProfiles[profile] then
      heldJobs[profile] = nil
    end
  end

  store.groupAttrs = next(allJobs) and allJobs or nil
  store.jobsHeld = next(heldJobs) and heldJobs or nil
  store.attrs = nil
  return true
end

--[[
  Hand the older jobs out, and a held share once TSM can read its profile. Until TSM lists its profiles nothing changes.
  Safe to call again.
  check: a check point asks, so ask TSM for its profiles again even if it listed none last time
]]
---@param check boolean|nil
function FileSystem.UpgradeJobs(check)
  if isBusy or hasFailed or (isUnlisted and not check) then
    return
  end

  local store = GetStore()
  if not store then
    return
  end

  if store.attrs ~= nil and (type(store.attrs) ~= "table" or not next(store.attrs)) then
    store.attrs = nil
  end

  if store.attrs == nil and type(store.jobsHeld) ~= "table" then
    return
  end

  if not TSM.GetProfile() then
    return
  end

  local names = TSM.GetProfiles()
  isUnlisted = #names == 0
  if isUnlisted then
    return
  end

  isBusy = true
  local ok = Core.RunSafely(FileSystem, "handing your groups' jobs out to your TSM profiles", HandOutJobs, store, names)
  isBusy = false
  if not ok then
    hasFailed = true
  end
end

--- Drop the jobs of TSM profiles that are gone, once the renamed ones have taken theirs along
local function DropGoneProfiles(store)
  if not Core.ProfileMatch.Run() then
    return
  end

  local listedProfiles = {}
  for _, name in ipairs(TSM.GetProfiles()) do listedProfiles[name] = true end
  for name in pairs(store.groupAttrs) do
    if not listedProfiles[name] then
      store.groupAttrs[name] = nil
    end
  end
end

--- List the paths a profile has a group at, those waiting for Sync too
local function ListExistingPaths(name, rawPaths)
  local existingPaths = {}
  for _, path in ipairs(rawPaths) do existingPaths[path] = true end
  -- The waiting changes only show in the profile in use
  if name == TSM.GetProfileName() then
    for _, path in ipairs(FileSystem.GetGroupPaths()) do
      existingPaths[path] = true
    end
  end

  return existingPaths
end

--- Drop the jobs of groups that are gone, but keep a job no other group has
local function DropGoneGroups(jobs, existingPaths)
  local heldRoles = {} -- the jobs of the groups that are there
  for path, values in pairs(jobs) do
    if existingPaths[path] and type(values) == "table" and values[ROLE] ~= nil then
      heldRoles[values[ROLE]] = true
    end
  end

  for path, values in pairs(jobs) do
    if not existingPaths[path] and (type(values) ~= "table" or values[ROLE] == nil or heldRoles[values[ROLE]]) then
      jobs[path] = nil
    end
  end
end

--[[
  Drop the jobs of groups that are gone, once another group has the same job. Until then a job stays, so a group the
  player makes again in TSM is ours again. A waiting change counts as still there, so a Cancel finds its job.
  A TSM profile that's gone loses its jobs too, after a renamed one took them along (ProfileMatch). Nothing goes while
  an older build's table isn't handed out or TSM can't read the groups.
]]
---@param profile string|nil the TSM profile (the one in use when left out)
function FileSystem.PruneJobs(profile)
  local store = GetStore()
  if not store or store.attrs ~= nil or type(store.groupAttrs) ~= "table" then
    return
  end

  DropGoneProfiles(store)

  local name = TSM.GetProfileName(profile)
  local jobs, rawPaths = store.groupAttrs[name], TSM.GetRawGroupPaths(name)
  if type(jobs) ~= "table" or not rawPaths then
    return
  end

  DropGoneGroups(jobs, ListExistingPaths(name, rawPaths))
  if not next(jobs) then
    store.groupAttrs[name] = nil
  end
end

--- A TSM profile renamed or copied in TSM (Core/Engine/ProfileMatch.lua says which became which)

-- Where the store saves by TSM profile, as the keys down. RT Setup's backups have these names too, so never rename one
local PLACES = {
  jobs = { "groupAttrs" },
  held = { "jobsHeld" },
  settings = { "dnsBefore", "profiles" },
  state = { "dnsGroup", "profiles" },
  made = { "dnsGroup", "made" },
  skipped = { "dnsGroup", "skipped" },
}

--[[
  Get each of those tables. One never saved is left out, or made when `neededTables` has something for it. An older
  build's attrs aren't in here until they're handed out.
]]
local function EnsureProfileTables(neededTables)
  local tables = {}
  for name, keys in pairs(PLACES) do
    local place = GetStore()
    for _, key in ipairs(keys) do
      if type(place) ~= "table" then
        break
      end

      if type(place[key]) ~= "table" and neededTables and neededTables[name] ~= nil then
        place[key] = {}
      end

      place = place[key]
    end

    if type(place) == "table" then
      tables[name] = place
    end
  end

  return tables
end

--- Get jobs by the paths TSM has, with the waiting moves taken back. A group TSM doesn't have yet is left out
local function GetJobsInTSM(jobs, profile)
  local jobsInTSM = {}
  for path, values in pairs(jobs) do
    local savedPath = TSM.GetPathBeforeWaiting(path, profile)
    if savedPath then
      jobsInTSM[savedPath] = values
    end
  end

  return jobsInTSM
end

--[[
  Copy what a copy of a TSM profile starts with. Nothing that waits for Sync, since a copy has the groups TSM has.
  Gives { jobs, held, settings, state ("built"), skipped }, each left out when there's none.
]]
---@param profile string
---@return table
function FileSystem.CopySavedForProfile(profile)
  local saved = {}
  for name, byProfile in pairs(EnsureProfileTables()) do
    local savedValue = byProfile[profile]
    if name == "state" then
      if savedValue == "built" then
        saved.state = savedValue
      end
    elseif name ~= "made" and type(savedValue) == "table" then
      savedValue = Core.Copy(name == "jobs" and GetJobsInTSM(savedValue, profile) or savedValue)
      if next(savedValue) then
        saved[name] = savedValue
      end
    end
  end

  return saved
end

--- List the TSM profiles with jobs saved, or a held share
---@return string[]
function FileSystem.GetProfilesWithJobs()
  local names, tables = {}, EnsureProfileTables()
  for _, byProfile in ipairs({ tables.jobs or {}, tables.held or {} }) do
    for name in pairs(byProfile) do names[#names + 1] = name end
  end
  return names
end

--- Copy what's saved for a profile to another, in place of anything left under that name
---@param fromProfile string
---@param toProfile string
function FileSystem.CopyProfile(fromProfile, toProfile)
  FileSystem.PutForProfile(toProfile, FileSystem.CopySavedForProfile(fromProfile))
end

--- Replace all that's saved for a profile with a copy of this, shaped like FileSystem.CopySavedForProfile's
---@param profile string
---@param saved table
function FileSystem.PutForProfile(profile, saved)
  for name, byProfile in pairs(EnsureProfileTables(saved)) do
    local value = saved[name]
    if type(value) == "table" then
      value = Core.Copy(value)
    end
    byProfile[profile] = value
  end
end

--- Move all that's saved for a profile to another, over anything there. Without what waits, jobs go by TSM's paths
---@param fromProfile string
---@param toProfile string
---@param withoutWaiting boolean|nil
function FileSystem.MoveProfile(fromProfile, toProfile, withoutWaiting)
  for name, byProfile in pairs(EnsureProfileTables()) do
    local savedValue = byProfile[fromProfile]
    if name == "jobs" and withoutWaiting and type(savedValue) == "table" then
      savedValue = GetJobsInTSM(savedValue, fromProfile)
    end

    byProfile[toProfile], byProfile[fromProfile] = savedValue, nil
  end
end
