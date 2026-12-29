-- RoboToolsCore, back end: the Do Not Sell upgrade, the part of the file system (Core/Engine/FileSystem.lua) that
-- brings an earlier build's saved Do Not Sell settings over. Do Not Sell is read from TSM's operations now
-- (Core/Engine/FileSystem/DNS.lua), so a setting saved per group has nothing to say any more. The Suite's settings
-- upgrade sets them aside
-- (Suite.lua, schema 6), and this file compares each one with TSM, once per TSM profile, the first time that profile
-- is in use.
--
-- The rule: the upgrade never turns a Keep into a sell without the player. For each setting, in one profile:
--   TSM has no group there                dropped (the group is gone; a setting can't be left under a dead path)
--   on,  TSM lists no operation           dropped (TSM says the same)
--   on,  TSM lists operations             a waiting Do Not Sell edit, like a click in a RoboTools window: shown at
--                                         once, written at Sync. The setting stays held until TSM agrees or the
--                                         player takes the edit back (FileSystem.AnswerDNSUpgrade), so an edit that
--                                         was queued but never written is queued again at the next login
--   off, TSM lists operations             dropped (TSM says the same); under a group whose "on" is still held it
--                                         gets a waiting "off" edit, so that group's edit doesn't cover it
--   off, TSM lists no operation           dropped: it is Do Not Sell now, and the caller names it in chat once
-- An earlier build's RoboTools-only folder TSM doesn't have yet (Core/Engine/FileSystem/Upgrade.lua makes it a waiting
-- group at each login) keeps its "on" held until TSM has the group, with the edit on its waiting group meanwhile.
-- Another profile than the one in use gets only the drops that need no edit and no chat line; the rest waits for it.
--
-- Where it's saved, in the file system's own table (global.fileSystem), gone once nothing is left:
--   dnsBefore = { settings = { [group path] = true (on) or false (off) },   as the Suite's schema 6 set them aside;
--                                                    copied to every TSM profile once TSM can list them, then gone
--                 profiles = { [TSM profile] = { [group path] = on } } }     what is still held in each profile
-- Nothing in here prints, and nothing in here writes into TSM: the edits wait for Sync like any other.

local _, ns = ...
local Core = ns.Core
local TSM, FileSystem = Core.TSM, Core.FileSystem
local Store = FileSystem.parts.Store

--- Whether a group above `path` still has its "on" held in this profile (its waiting edit would cover `path` too)
local function HeldOnAbove(entries, path)
  local above = FileSystem.Parent(path)
  while above ~= "" do
    if entries[above] == true then
      return true
    end

    above = FileSystem.Parent(above)
  end

  return false
end

-- Settles what it can of one profile's held settings (the table at the top says how), parents first. inUse = TSM is
-- on this profile, so edits can be queued and a group can be named. Returns how many "on" edits it queued and the
-- groups that are Do Not Sell now though they were set off (their names as shown, "Sell > Mats").
local function Settle(store, profile, entries, inUse)
  local queued, named = 0, {}
  local groups = TSM.ProfileTable("groups", profile)
  if not groups then
    return queued, named
  end -- (TSM's data isn't there: the next try reads it)

  local folders = type(store.folders) == "table" and store.folders or {}
  local paths = {}
  for path in pairs(entries) do paths[#paths + 1] = path end
  table.sort(paths, TSM.ByDepth)
  for _, path in ipairs(paths) do
    local on, settled = entries[path] == true, false
    if type(groups[path]) ~= "table" then
      if on and folders[path] then
        if inUse and FileSystem.Exists(path) and not FileSystem.IsDNSGroup(path) and FileSystem.SetDNS(path, true) then
          queued = queued + 1
        end
      else
        settled = true
      end
    else
      local hasOperations = TSM.GroupHasOperations(path, profile)
      if hasOperations == false then
        settled = on or inUse
        if settled and not on then
          named[#named + 1] = TSM.FormatGroup(path)
        end
      elseif hasOperations and on then
        if inUse and not FileSystem.IsDNSGroup(path) and FileSystem.SetDNS(path, true) then
          queued = queued + 1
        end
      elseif hasOperations then
        settled = not HeldOnAbove(entries, path)
        if not settled and inUse and FileSystem.IsDNSGroup(path) then
          FileSystem.SetDNS(path, false)
        end
      end
    end

    if settled then
      entries[path] = nil
    end
  end

  return queued, named
end

-- The settings as the Suite's schema 6 set them aside (one list) become one copy per TSM profile, since each profile
-- is compared on its own. names = TSM's profiles. Returns false while TSM can't list them (the next try does); true
-- once the copies are there, also when they were there already.
local function SplitByProfile(held, names)
  if type(held.settings) ~= "table" then
    return true
  end

  -- (an older build's waiting edits carry no direction; each one's setting, compared after this, is its direction)
  TSM.TakeOldDNSChanges()
  if next(held.settings) and #names == 0 then
    return false
  end

  held.profiles = {}
  for _, profile in ipairs(names) do
    if next(held.settings) then
      held.profiles[profile] = Core.Copy(held.settings)
    end
  end

  held.settings = nil
  return true
end

-- The settings while they are still one list (the first login on this build, until UpgradeDNS runs), as a copy: every
-- profile's then. nil once each profile has its own, or when there are none.
---@return table<string, boolean>|nil
function FileSystem.UnsplitDNSSettings()
  local store = Store()
  local held = store and store.dnsBefore
  local settings = type(held) == "table" and held.settings
  return type(settings) == "table" and next(settings) and Core.Copy(settings) or nil
end

-- Whether an earlier build's Do Not Sell settings are still held for any TSM profile (false for a new install, and
-- once every profile is done: there is nothing for FileSystem.UpgradeDNS to do)
---@return boolean
function FileSystem.HasDNSUpgrade()
  local store = Store()
  return store ~= nil and type(store.dnsBefore) == "table"
end

-- Brings an earlier build's Do Not Sell settings over for the TSM profile in use (the header has the rule). Safe to
-- call again: at login, and at every check point, so a profile switched to later is done the first time it's in use.
-- Nothing to bring over (a new install, or every profile done): it returns at once. Returns how many Do Not Sell
-- edits it queued just now, and the groups that were set off but are Do Not Sell now (TSM lists no operation for
-- them), by the name each is shown under, for the caller to say.
---@return integer queued, string[] named
function FileSystem.UpgradeDNS()
  local store = Store()
  local held = store and store.dnsBefore
  if type(held) ~= "table" then
    return 0, {}
  end

  local names, listed = TSM.Profiles(), {}
  for _, profile in ipairs(names) do listed[profile] = true end
  if not SplitByProfile(held, names) then
    return 0, {}
  end

  local profiles = type(held.profiles) == "table" and held.profiles or {}
  local queued, named = 0, {}
  if #names > 0 then
    local current = TSM.Profile()
    FileSystem.ClearInferred() -- (what TSM lists is read now, not as an earlier look kept it)
    for profile, entries in pairs(profiles) do
      if not listed[profile] or type(entries) ~= "table" then
        profiles[profile] = nil -- (a profile TSM no longer has)
      else
        local nowQueued, nowNamed = Settle(store, profile, entries, profile == current)
        if profile == current then
          queued, named = nowQueued, nowNamed
        end

        if not next(entries) then
          profiles[profile] = nil
        end
      end
    end
  end

  if not next(profiles) then
    store.dnsBefore = nil
  end

  return queued, named
end

-- What is held for the TSM profile in use: the file system's saved table, dnsBefore, the profile's name and its
-- { [group path] = on }; the last is nil when nothing is held there
local function HeldInUse()
  local store = Store()
  local held = store and store.dnsBefore
  local profile = TSM.Profile()
  local entries = type(held) == "table" and type(held.profiles) == "table" and profile and held.profiles[profile]
  return store, held, profile, type(entries) == "table" and entries or nil
end

-- The player's own answer to an edit the upgrade queued: taken back, so the setting behind it is no longer held and
-- the next login doesn't queue it again. path = the group Do Not Sell was just removed from in a RoboTools window
-- (FileSystem.SetDNS says so itself); left out = every group whose edit waits right now, called by the footer's
-- Cancel before it cancels them. An answer for a group covers the groups in it. A cancel that isn't the player's (RT
-- Setup's Apply and Restore) doesn't call this, and a group TSM doesn't have yet keeps its setting (its folder comes
-- back at the next login too). The answer is given under the name a group is shown by; what is held is under the
-- name TSM has, and the two differ while a rename or move made in a RoboTools window waits.
---@param path string|nil
function FileSystem.AnswerDNSUpgrade(path)
  local store, held, profile, entries = HeldInUse()
  if not entries then
    return
  end

  local answered = {}
  if path then
    local saved = TSM.SavedGroupPath(path) or path
    if entries[saved] == true then
      answered[1] = saved
    end
  else
    for _, shown in ipairs(TSM.GroupPaths()) do
      local saved = TSM.SavedGroupPath(shown)
      local on = saved and entries[saved]
      if on ~= nil and TSM.DNSEdit(shown) == on then
        answered[#answered + 1] = saved
      end
    end
  end

  -- (an answer for a group that was on covers the groups in it that were on too: its edit kept them all, so they had
  -- none of their own to answer)
  for _, group in ipairs(answered) do
    local wasOn = entries[group] == true
    entries[group] = nil
    for heldPath, on in pairs(entries) do
      if wasOn and on == true and TSM.IsUnder(heldPath, group) then
        entries[heldPath] = nil
      end
    end
  end

  if not next(entries) then
    held.profiles[profile] = nil
  end

  if not next(held.profiles) then
    store.dnsBefore = nil
  end
end

-- A group renamed in TSM keeps what is held for it, and the groups in it theirs, in the profile in use (the sync
-- matched the old path to the new; FileSystem.CarryAttrs passes it on). The next look queues the edit under the new
-- path, so a rename made in TSM never reads as "the group is gone". A rename made before the first login on this
-- build is read at that login's check point, while the settings are still one list: each profile gets its copy
-- first, so only the profile the rename was made in follows it.
---@param from string
---@param to string
function FileSystem.CarryDNSUpgrade(from, to)
  local store = Store()
  local before = store and store.dnsBefore
  if type(before) == "table" and not SplitByProfile(before, TSM.Profiles()) then
    return
  end

  local _, held, profile, entries = HeldInUse()
  if not entries then
    return
  end

  local carried = {}
  for path, on in pairs(entries) do
    carried[TSM.MovePath(path, from, to) or path] = on
  end

  held.profiles[profile] = carried
end
