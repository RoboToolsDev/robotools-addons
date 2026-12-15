-- RoboToolsCore, back end: the jobs hand-out, the part of the file system (Core/FileSystem.lua) that brings an earlier
-- build's group jobs over, and the check point's prune of jobs whose group is gone (FileSystem.PruneJobs, at the
-- end). A group's job (FileSystem.ROLE_ATTR) belongs to one TSM profile now; an
-- earlier build saved it under the path for the whole account (global.fileSystem.attrs), so two profiles with the
-- same path shared it. That table is handed out once, at the first read of a job once TSM lists its profiles (the
-- file system asks for it; a check point asks too, for a share still held):
--   a profile with a shape state (the shape was built or offered there, Core/DNSGroup.lua)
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
local PART_OF = { vendor = "suggest", de = "suggest", ah = "suggest" } -- (the shape's parts and the job they sit under)

local busy, failed = false, false -- (busy: the hand-out reads jobs itself; failed: it hit an error, not tried again)

-- One share (an earlier build's { [path] = { dnsRole } }) handed into one profile's jobs. groups = the profile's saved
-- groups; built = it has a shape state.
local function HandOut(share, profile, groups, jobs, built)
  local has = {} -- (the jobs its groups hold already; one kept on a path it hasn't got, PruneJobs', doesn't count)
  for path, values in pairs(jobs) do
    if type(groups[path]) == "table" and type(values) == "table" and values[ROLE] ~= nil then
      has[values[ROLE]] = true
    end
  end
  local paths = {}
  for path in pairs(share) do
    if type(path) == "string" and path ~= "" and type(groups[path]) == "table" then paths[#paths + 1] = path end
  end
  table.sort(paths, TSM.ByDepth)
  for _, path in ipairs(paths) do
    local role = type(share[path]) == "table" and share[path][ROLE] or nil
    local own = type(jobs[path]) == "table" and jobs[path] or nil
    if type(role) == "string" and not role:find("^class:") and not has[role] and not (own and own[ROLE] ~= nil) then
      local fits = built
      if not fits then
        local parent = PART_OF[role] and jobs[TSM.ParentGroup(path)]
        fits = Core.DNSGroup.CanTakeJob(path, role, true, profile, true)
          and (not PART_OF[role] or (type(parent) == "table" and parent[ROLE] == PART_OF[role]))
      end
      if fits then
        own = own or {}
        own[ROLE] = role
        jobs[path], has[role] = own, true
      end
    end
  end
end

local function Run(store, names)
  local before = type(store.attrs) == "table" and next(store.attrs) and store.attrs or nil
  local held = type(store.jobsHeld) == "table" and store.jobsHeld or {}
  local shape = FileSystem.Section("dnsGroup")
  local states = shape and type(shape.profiles) == "table" and shape.profiles or {}
  local listed = {}
  for _, profile in ipairs(names) do
    listed[profile] = true
    local shares = { held[profile], before }
    held[profile] = nil
    local groups = TSM.ProfileTable("groups", profile)
    if type(groups) == "table" then
      store.groupAttrs = type(store.groupAttrs) == "table" and store.groupAttrs or {}
      local jobs = type(store.groupAttrs[profile]) == "table" and store.groupAttrs[profile] or {}
      for index = 1, 2 do
        if type(shares[index]) == "table" then HandOut(shares[index], profile, groups, jobs, states[profile] ~= nil) end
      end
      if next(jobs) then store.groupAttrs[profile] = jobs end
    else
      local keep = {}
      for index = 1, 2 do
        for path, values in pairs(type(shares[index]) == "table" and shares[index] or {}) do
          if keep[path] == nil and type(values) == "table" then keep[path] = Core.Copy(values) end
        end
      end
      if next(keep) then held[profile] = keep end
    end
  end
  for profile in pairs(held) do
    if not listed[profile] then held[profile] = nil end -- (a profile TSM no longer has)
  end
  store.jobsHeld = next(held) and held or nil
  store.attrs = nil -- (last: an error above leaves it, and every profile goes on reading it as before)
  return true
end

-- Hands an earlier build's account-wide jobs out to the TSM profiles, and a held share to its profile once TSM can
-- read it (the header has the rule). Nothing to do (a new install, or done): returns at once. Until TSM names a
-- profile and lists them all, nothing changes and the file system goes on reading the one table. Safe to call again.
function FileSystem.UpgradeJobs()
  if busy or failed then return end
  local store = Store()
  if not store then return end
  if store.attrs ~= nil and (type(store.attrs) ~= "table" or not next(store.attrs)) then store.attrs = nil end
  if store.attrs == nil and type(store.jobsHeld) ~= "table" then return end
  if not TSM.Profile() then return end
  local names = TSM.Profiles()
  if #names == 0 then return end
  busy = true
  local ok = Core.SafeCall(FileSystem, "handing your groups' jobs out to your TSM profiles", Run, store, names)
  busy = false
  if not ok then failed = true end
end

-- A check point's cleanup of the saved jobs (TSM.PruneKept's twin, called beside it): in that profile, a job on a
-- path that is neither in TSM's own table nor among the groups shown goes once a group that is there holds the same
-- job (one group per job; until then it stays, so a group the player puts back by its name in TSM is ours again).
-- A group waiting to be made counts as there, and so does one a waiting
-- delete or move took off the tree, so a Cancel finds its job again. A profile TSM no longer lists loses its jobs
-- (only when TSM lists some). Nothing goes while an earlier build's table isn't handed out, or while TSM can't read
-- that profile's groups.
---@param profile string|nil the TSM profile (the one in use when left out)
function FileSystem.PruneJobs(profile)
  local store = Store()
  if not store or store.attrs ~= nil or type(store.groupAttrs) ~= "table" then return end
  local names = TSM.Profiles()
  if #names > 0 then
    local listed = {}
    for _, name in ipairs(names) do listed[name] = true end
    for name in pairs(store.groupAttrs) do
      if not listed[name] then store.groupAttrs[name] = nil end
    end
  end
  local name = TSM.ProfileName(profile)
  local jobs, raw = store.groupAttrs[name], TSM.RawGroupPaths(name)
  if type(jobs) ~= "table" or not raw then return end
  local there = {}
  for _, path in ipairs(raw) do there[path] = true end
  if name == TSM.ProfileName() then -- (the waiting changes are laid over the profile in use only)
    for _, path in ipairs(FileSystem.FolderPaths()) do there[path] = true end
  end
  local held = {} -- (the jobs a group that is there holds)
  for path, values in pairs(jobs) do
    if there[path] and type(values) == "table" and values[ROLE] ~= nil then held[values[ROLE]] = true end
  end
  for path, values in pairs(jobs) do
    if not there[path] and (type(values) ~= "table" or values[ROLE] == nil or held[values[ROLE]]) then
      jobs[path] = nil
    end
  end
  if not next(jobs) then store.groupAttrs[name] = nil end
end
