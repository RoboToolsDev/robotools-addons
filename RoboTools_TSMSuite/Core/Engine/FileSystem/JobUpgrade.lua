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
  busy: a hand-out is running, and it reads jobs itself
  failed: it hit an error, so no second try
  unlisted: TSM listed no profiles, so only a check point asks again
]]
local busy, failed, unlisted = false, false, false

local function Has(values)
  return type(values) == "table" and values[ROLE] ~= nil
end

--[[
  Hand one share out into one profile's jobs, one group per job, only on paths the profile has.
  built: the shape was built or offered there, so it keeps its jobs without a check (one of ours with a stray item has
  to stay ours). When several paths have the same job, the one that can take it wins, else the first.
  In any other profile the group has to be able to take the job, and a Suggest part has to sit under Suggest's group.
]]
local function HandOutShare(share, profile, groups, jobs, built)
  -- The jobs its groups have already: after a downgrade and back, this hands out again
  local has = {}
  for path, values in pairs(jobs) do
    if type(groups[path]) == "table" and Has(values) then
      has[values[ROLE]] = true
    end
  end

  local paths = {}
  for path in pairs(share) do
    if type(path) == "string" and path ~= "" and type(groups[path]) == "table" then
      paths[#paths + 1] = path
    end
  end

  table.sort(paths, TSM.IsHigherGroup)
  local offers, count = {}, {}
  for _, path in ipairs(paths) do
    local role = type(share[path]) == "table" and share[path][ROLE] or nil
    -- "class:<item class ID>" was an older build's job. It's none now, so that group is the player's own
    if type(role) == "string" and not role:find("^class:") and not Has(jobs[path]) then
      offers[#offers + 1] = { path = path, role = role }
      count[role] = (count[role] or 0) + 1
    end
  end

  for pass = 1, built and 2 or 1 do
    for _, offer in ipairs(offers) do
      local path, role = offer.path, offer.role
      if not has[role] and not Has(jobs[path]) then
        local fits = pass == 2 or (built and count[role] == 1)
        if not fits then
          local partOf = GetParentRole(role)
          local parent = partOf and jobs[TSM.GetParentGroup(path)]
          fits = Core.DNSGroup.CanTakeJob(path, role, true, profile, true)
            and (built or not partOf or (type(parent) == "table" and parent[ROLE] == partOf))
        end

        if fits then
          local own = type(jobs[path]) == "table" and jobs[path] or {}
          own[ROLE] = role
          jobs[path], has[role] = own, true
        end
      end
    end
  end
end

--- Work on copies and save them at the end, so an error leaves every saved table as it was
local function Run(store, names)
  local before = type(store.attrs) == "table" and next(store.attrs) and store.attrs or nil
  local held = type(store.jobsHeld) == "table" and Core.Copy(store.jobsHeld) or {}
  local all = type(store.groupAttrs) == "table" and Core.Copy(store.groupAttrs) or {}
  local shape = FileSystem.GetSection("dnsGroup")
  local states = shape and type(shape.profiles) == "table" and shape.profiles or {}
  local listed = {}
  for _, profile in ipairs(names) do
    listed[profile] = true
    local shares = { held[profile], before }
    held[profile] = nil
    local groups = TSM.GetProfileTable("groups", profile)
    if type(groups) == "table" then
      local jobs = type(all[profile]) == "table" and all[profile] or {}
      for index = 1, 2 do
        if type(shares[index]) == "table" then
          HandOutShare(shares[index], profile, groups, jobs, states[profile] ~= nil)
        end
      end

      all[profile] = next(jobs) and jobs or nil
    else
      local keep = {}
      for index = 1, 2 do
        for path, values in pairs(type(shares[index]) == "table" and shares[index] or {}) do
          if keep[path] == nil and type(values) == "table" then
            keep[path] = Core.Copy(values)
          end
        end
      end

      if next(keep) then
        held[profile] = keep
      end
    end
  end

  for profile in pairs(held) do
    -- TSM no longer has this profile
    if not listed[profile] then
      held[profile] = nil
    end
  end

  store.groupAttrs = next(all) and all or nil
  store.jobsHeld = next(held) and held or nil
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
  if busy or failed or (unlisted and not check) then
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
  unlisted = #names == 0
  if unlisted then
    return
  end

  busy = true
  local ok = Core.RunSafely(FileSystem, "handing your groups' jobs out to your TSM profiles", Run, store, names)
  busy = false
  if not ok then
    failed = true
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

  if Core.ProfileMatch.Run() then
    local listed = {}
    for _, name in ipairs(TSM.GetProfiles()) do listed[name] = true end
    for name in pairs(store.groupAttrs) do
      if not listed[name] then
        store.groupAttrs[name] = nil
      end
    end
  end

  local name = TSM.GetProfileName(profile)
  local jobs, raw = store.groupAttrs[name], TSM.GetRawGroupPaths(name)
  if type(jobs) ~= "table" or not raw then
    return
  end

  local there = {}
  for _, path in ipairs(raw) do there[path] = true end
  -- The waiting changes only show in the profile in use
  if name == TSM.GetProfileName() then
    for _, path in ipairs(FileSystem.GetFolderPaths()) do there[path] = true end
  end

  local held = {} -- the jobs of the groups that are there
  for path, values in pairs(jobs) do
    if there[path] and type(values) == "table" and values[ROLE] ~= nil then
      held[values[ROLE]] = true
    end
  end

  for path, values in pairs(jobs) do
    if not there[path] and (type(values) ~= "table" or values[ROLE] == nil or held[values[ROLE]]) then
      jobs[path] = nil
    end
  end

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
  Get each of those tables. One never saved is left out, or made when `needed` has something for it. An older build's
  attrs aren't in here until they're handed out.
]]
local function GetProfileTables(needed)
  local tables = {}
  for name, keys in pairs(PLACES) do
    local place = GetStore()
    for _, key in ipairs(keys) do
      if type(place) ~= "table" then
        break
      end

      if type(place[key]) ~= "table" and needed and needed[name] ~= nil then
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
  local inTSM = {}
  for path, values in pairs(jobs) do
    local saved = TSM.GetPathBeforeWaiting(path, profile)
    if saved then
      inTSM[saved] = values
    end
  end

  return inTSM
end

--[[
  Copy what a copy of a TSM profile starts with. Nothing that waits for Sync, since a copy has the groups TSM has.
  Gives { jobs, held, settings, state ("built"), skipped }, each left out when there's none.
]]
---@param profile string
---@return table
function FileSystem.CopySavedForProfile(profile)
  local saved = {}
  for name, byProfile in pairs(GetProfileTables()) do
    local own = byProfile[profile]
    if name == "state" then
      saved.state = own == "built" and own or nil
    elseif name ~= "made" and type(own) == "table" then
      own = Core.Copy(name == "jobs" and GetJobsInTSM(own, profile) or own)
      saved[name] = next(own) and own or nil
    end
  end

  return saved
end

--- List the TSM profiles with jobs saved, or a held share
---@return string[]
function FileSystem.GetProfilesWithJobs()
  local names, tables = {}, GetProfileTables()
  for _, byProfile in ipairs({ tables.jobs or {}, tables.held or {} }) do
    for name in pairs(byProfile) do names[#names + 1] = name end
  end
  return names
end

--- Copy what's saved for a profile to another, in place of anything left under that name
---@param from string
---@param to string
function FileSystem.CopyProfile(from, to)
  FileSystem.PutForProfile(to, FileSystem.CopySavedForProfile(from))
end

--- Replace all that's saved for a profile with a copy of this, shaped like FileSystem.CopySavedForProfile's
---@param profile string
---@param saved table
function FileSystem.PutForProfile(profile, saved)
  for name, byProfile in pairs(GetProfileTables(saved)) do
    local value = saved[name]
    byProfile[profile] = type(value) == "table" and Core.Copy(value) or value
  end
end

--- Move all that's saved for a profile to another, over anything there. Without what waits, jobs go by TSM's paths
---@param from string
---@param to string
---@param withoutWaiting boolean|nil
function FileSystem.MoveProfile(from, to, withoutWaiting)
  for name, byProfile in pairs(GetProfileTables()) do
    local own = byProfile[from]
    if name == "jobs" and withoutWaiting and type(own) == "table" then
      own = GetJobsInTSM(own, from)
    end

    byProfile[to], byProfile[from] = own, nil
  end
end
