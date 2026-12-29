-- RoboToolsCore, back end: the jobs hand-out, the part of the file system (Core/Engine/FileSystem.lua) that brings an
-- earlier build's group jobs over, and the check point's prune of jobs whose group is gone (FileSystem.PruneJobs,
-- at the end), and what a TSM profile renamed or copied in TSM takes along of the file system's (MoveProfile,
-- CopyProfile). A group's job (FileSystem.ROLE_ATTR) belongs to one TSM profile now; an
-- earlier build saved it under the path for the whole account (global.fileSystem.attrs), so two profiles with the
-- same path shared it. That table is handed out once, at the first read of a job once TSM lists its profiles (the
-- file system asks for it; a check point asks too, for a share still held):
--   a profile with a shape state (the shape was built or offered there, Core/Engine/DNSGroup.lua)
--                                  keeps every job on a path it has, as before (our own Other with a stray item keeps
--                                  its job)
--   any other profile              gets a job only where that group can take it (DNSGroup.CanTakeJob for that
--                                  profile), and a Suggest part only under the group that got the Suggest job
--   every profile                  one group per job (paths in a fixed order, parents first; a job it holds already
--                                  counts: a downgrade and back hands the table out again, into what is there);
--                                  a path it hasn't got gets nothing; an item-class job (`class:`) is no job now
--   a profile TSM can't read yet   keeps its share held (global.fileSystem.jobsHeld) and reads it until it can
--   a path no profile has          dropped with the table
-- Nothing is written into TSM, nothing waits, nothing prints, no ask.

local _, ns = ...
local Core = ns.Core
local TSM, FileSystem = Core.TSM, Core.FileSystem
local Store = FileSystem.parts.Store

local ROLE = FileSystem.ROLE_ATTR

-- The job a shape part sits under (Suggest, for its flag rows), or nil (asked when it runs: Core/Engine/DNSGroup.lua
-- loads after this file)
local function PartOf(role)
  return Core.DNSGroup.PartOf(role)
end

-- (busy: the hand-out reads jobs itself; failed: it hit an error, not tried again; unlisted: TSM named a profile but
-- listed none, so only a check point asks again, not every read of a job)
local busy, failed, unlisted = false, false, false

local function Has(values)
  return type(values) == "table" and values[ROLE] ~= nil
end

-- One share (an earlier build's { [path] = { dnsRole } }) handed into one profile's jobs. groups = the profile's saved
-- groups; built = it has a shape state. A built profile keeps a job without a check when one path of its own holds it
-- in the share; when several do (another profile's group of that name, beside the one its own build made), the one
-- that can take it wins, and only if none can, the first.
local function HandOut(share, profile, groups, jobs, built)
  local has = {} -- (the jobs its groups hold already; one kept on a path it hasn't got, PruneJobs', doesn't count)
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

  table.sort(paths, TSM.ByDepth)
  local offers, count = {}, {}
  for _, path in ipairs(paths) do
    local role = type(share[path]) == "table" and share[path][ROLE] or nil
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
          local partOf = PartOf(role)
          local parent = partOf and jobs[TSM.ParentGroup(path)]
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

-- (works on copies and saves them at the end, so an error part way leaves every saved table as it was)
local function Run(store, names)
  local before = type(store.attrs) == "table" and next(store.attrs) and store.attrs or nil
  local held = type(store.jobsHeld) == "table" and Core.Copy(store.jobsHeld) or {}
  local all = type(store.groupAttrs) == "table" and Core.Copy(store.groupAttrs) or {}
  local shape = FileSystem.Section("dnsGroup")
  local states = shape and type(shape.profiles) == "table" and shape.profiles or {}
  local listed = {}
  for _, profile in ipairs(names) do
    listed[profile] = true
    local shares = { held[profile], before }
    held[profile] = nil
    local groups = TSM.ProfileTable("groups", profile)
    if type(groups) == "table" then
      local jobs = type(all[profile]) == "table" and all[profile] or {}
      for index = 1, 2 do
        if type(shares[index]) == "table" then
          HandOut(shares[index], profile, groups, jobs, states[profile] ~= nil)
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
    if not listed[profile] then
      held[profile] = nil
    end -- (a profile TSM no longer has)
  end

  store.groupAttrs = next(all) and all or nil
  store.jobsHeld = next(held) and held or nil
  store.attrs = nil -- (an error above leaves all three, and every profile goes on reading as before)
  return true
end

-- Hands an earlier build's account-wide jobs out to the TSM profiles, and a held share to its profile once TSM can
-- read it (the header has the rule). Nothing to do (a new install, or done): returns at once. Until TSM names a
-- profile and lists them all, nothing changes and the file system goes on reading the one table. Safe to call again.
-- check = asked by a check point: TSM is asked for its profiles again even if it listed none last time (a read of a
-- job asks only until then).
---@param check boolean|nil
function FileSystem.UpgradeJobs(check)
  if busy or failed or (unlisted and not check) then
    return
  end

  local store = Store()
  if not store then
    return
  end

  if store.attrs ~= nil and (type(store.attrs) ~= "table" or not next(store.attrs)) then
    store.attrs = nil
  end

  if store.attrs == nil and type(store.jobsHeld) ~= "table" then
    return
  end

  if not TSM.Profile() then
    return
  end

  local names = TSM.Profiles()
  unlisted = #names == 0
  if unlisted then
    return
  end

  busy = true
  local ok = Core.SafeCall(FileSystem, "handing your groups' jobs out to your TSM profiles", Run, store, names)
  busy = false
  if not ok then
    failed = true
  end
end

-- A check point's cleanup of the saved jobs (TSM.PruneKept's twin, called beside it): in that profile, a job on a
-- path that is neither in TSM's own table nor among the groups shown goes once a group that is there holds the same
-- job (one group per job; until then it stays, so a group the player puts back by its name in TSM is ours again).
-- A group waiting to be made counts as there, and so does one a waiting delete or move took off the tree, so a Cancel
-- finds its job again. A profile TSM no longer lists loses its jobs (only when TSM lists some), once a renamed one's
-- followed it (Core/Engine/ProfileMatch.lua, asked first). Nothing goes while an earlier build's table isn't handed
-- out, or while TSM can't read that profile's groups.
---@param profile string|nil the TSM profile (the one in use when left out)
function FileSystem.PruneJobs(profile)
  local store = Store()
  if not store or store.attrs ~= nil or type(store.groupAttrs) ~= "table" then
    return
  end

  if Core.ProfileMatch.Run() then
    local listed = {}
    for _, name in ipairs(TSM.Profiles()) do listed[name] = true end
    for name in pairs(store.groupAttrs) do
      if not listed[name] then
        store.groupAttrs[name] = nil
      end
    end
  end

  local name = TSM.ProfileName(profile)
  local jobs, raw = store.groupAttrs[name], TSM.RawGroupPaths(name)
  if type(jobs) ~= "table" or not raw then
    return
  end

  local there = {}
  for _, path in ipairs(raw) do there[path] = true end
  if name == TSM.ProfileName() then -- (the waiting changes are laid over the profile in use only)
    for _, path in ipairs(FileSystem.FolderPaths()) do there[path] = true end
  end

  local held = {} -- (the jobs a group that is there holds)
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

-- Where the file system saves by TSM profile, { [name here] = the keys down from the store }
local PLACES = {
  jobs = { "groupAttrs" },
  held = { "jobsHeld" },
  settings = { "dnsBefore", "profiles" },
  state = { "dnsGroup", "profiles" },
  made = { "dnsGroup", "made" },
  skipped = { "dnsGroup", "skipped" },
}

-- Every table it saves by TSM profile, { [name here] = the table }; one never saved is left out, or made when `needed`
-- has something for it. Read as saved: an account-wide table not handed out yet is every profile's, so there is nothing
-- of one profile's in it.
local function ProfileTables(needed)
  local tables = {}
  for name, keys in pairs(PLACES) do
    local place = Store()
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

-- Jobs under the paths TSM has their groups at: that profile's waiting renames and moves taken back, a group still
-- waiting to be made left out
local function JobsInTSM(jobs, profile)
  local inTSM = {}
  for path, values in pairs(jobs) do
    local saved = TSM.PathBeforeWaiting(path, profile)
    if saved then
      inTSM[saved] = values
    end
  end

  return inTSM
end

-- What a copy of a TSM profile starts with of the file system's, as a copy: { jobs, held (a share it couldn't read
-- yet), settings (an earlier build's Do Not Sell settings), state ("built" only), skipped }, each left out when there
-- is none. Nothing of what waits for Sync: a copy has the groups as TSM has them.
---@param profile string
---@return table
function FileSystem.SavedForProfile(profile)
  local saved = {}
  for name, byProfile in pairs(ProfileTables()) do
    local own = byProfile[profile]
    if name == "state" then
      saved.state = own == "built" and own or nil
    elseif name ~= "made" and type(own) == "table" then
      own = Core.Copy(name == "jobs" and JobsInTSM(own, profile) or own)
      saved[name] = next(own) and own or nil
    end
  end

  return saved
end

-- The TSM profiles that have jobs saved, or a held share of an earlier build's
---@return string[]
function FileSystem.ProfilesWithJobs()
  local names, tables = {}, ProfileTables()
  for _, byProfile in ipairs({ tables.jobs or {}, tables.held or {} }) do
    for name in pairs(byProfile) do names[#names + 1] = name end
  end
  return names
end

-- `to` gets a copy of what is saved for `from`, in place of anything a deleted profile left under its name
---@param from string
---@param to string
function FileSystem.CopyProfile(from, to)
  FileSystem.PutForProfile(to, FileSystem.SavedForProfile(from))
end

-- `profile` gets a copy of this (FileSystem.SavedForProfile's shape), in place of all that is saved for it
---@param profile string
---@param saved table
function FileSystem.PutForProfile(profile, saved)
  for name, byProfile in pairs(ProfileTables(saved)) do
    local value = saved[name]
    byProfile[profile] = type(value) == "table" and Core.Copy(value) or value
  end
end

-- All that is saved for `from` is `to`'s now, in place of anything left under that name. withoutWaiting = its waiting
-- changes stay behind, so its jobs go back to the paths TSM has.
---@param from string
---@param to string
---@param withoutWaiting boolean|nil
function FileSystem.MoveProfile(from, to, withoutWaiting)
  for name, byProfile in pairs(ProfileTables()) do
    local own = byProfile[from]
    if name == "jobs" and withoutWaiting and type(own) == "table" then
      own = JobsInTSM(own, from)
    end

    byProfile[to], byProfile[from] = own, nil
  end
end
