--[[
  Brings an older build's saved Do Not Sell settings over. Do Not Sell is read from TSM now, so each setting is compared
  with TSM once per TSM profile. It never turns a Keep into a sell without the player.
  Nothing in here prints or writes into TSM. The edits it queues wait for Sync.
  It's saved in global.fileSystem.dnsBefore, gone once nothing is left:
  settings: { [group path] = true for on, false for off }, one list, until TSM can list its profiles
  profiles: { [TSM profile] = the same }, what's still held in each
]]

local _, ns = ...
local Core = ns.Core
local TSM, FileSystem = Core.TSM, Core.FileSystem
local GetStore = FileSystem.parts.GetStore

--- Check whether a group above still has its "on" held, since that edit would cover this one too
local function IsHeldOnAbove(entries, path)
  local above = FileSystem.GetParent(path)
  while above ~= "" do
    if entries[above] == true then
      return true
    end

    above = FileSystem.GetParent(above)
  end

  return false
end

--[[
  Settle what it can of one profile's settings, the groups above first. inUse: TSM is on this profile. Another one only
  gets the drops that need no edit and no chat line.
  Group gone from TSM: dropped. An older build's own folder keeps its "on" until TSM has the group
  On, with operations in TSM: a waiting "on" edit. It stays held until TSM agrees or the player takes it back, so an
    edit that was never written is queued again at the next login
  Off, with none in TSM: dropped, and named for chat, since it's Do Not Sell now
  TSM says the same: dropped. But an "off" under a held "on" gets an "off" edit, so that one doesn't cover it
  Gives how many "on" edits it queued, and those names.
]]
local function Settle(store, profile, entries, inUse)
  local queued, named = 0, {}
  local groups = TSM.GetProfileTable("groups", profile)
  -- TSM's data isn't there. The next try reads it
  if not groups then
    return queued, named
  end

  local folders = type(store.folders) == "table" and store.folders or {}
  local paths = {}
  for path in pairs(entries) do paths[#paths + 1] = path end
  table.sort(paths, TSM.IsHigherGroup)
  for _, path in ipairs(paths) do
    local on, settled = entries[path] == true, false
    if type(groups[path]) ~= "table" then
      if on and folders[path] then
        if
          inUse
          and FileSystem.DoesGroupExist(path)
          and not FileSystem.IsDNSGroup(path)
          and FileSystem.SetDNS(path, true)
        then
          queued = queued + 1
        end
      else
        settled = true
      end
    else
      local hasOperations = TSM.HasOperations(path, profile)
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
        settled = not IsHeldOnAbove(entries, path)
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

--- Turn the one list into a copy per TSM profile. False while TSM can't list them
local function SplitByProfile(held, names)
  if type(held.settings) ~= "table" then
    return true
  end

  -- An older build's waiting edits have no direction. The settings do, and they're compared after this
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

--- Get a copy of the settings while they're still one list, so every profile's. Nil once each has its own
---@return table<string, boolean>|nil
function FileSystem.GetUnsplitDNSSettings()
  local store = GetStore()
  local held = store and store.dnsBefore
  local settings = type(held) == "table" and held.settings
  return type(settings) == "table" and next(settings) and Core.Copy(settings) or nil
end

--- Check whether any older settings are still held
---@return boolean
function FileSystem.HasDNSUpgrade()
  local store = GetStore()
  return store ~= nil and type(store.dnsBefore) == "table"
end

--[[
  Bring the older settings over for the TSM profile in use. Safe to call again, so a profile switched to later gets its
  turn. Gives how many "on" edits it queued, and the groups that were off but are Do Not Sell now, for the caller to
  say.
]]
---@return integer queued, string[] named
function FileSystem.UpgradeDNS()
  local store = GetStore()
  local held = store and store.dnsBefore
  if type(held) ~= "table" then
    return 0, {}
  end

  local names, listed = TSM.GetProfiles(), {}
  for _, profile in ipairs(names) do listed[profile] = true end
  if not SplitByProfile(held, names) then
    return 0, {}
  end

  local profiles = type(held.profiles) == "table" and held.profiles or {}
  local queued, named = 0, {}
  if #names > 0 then
    local current = TSM.GetProfile()
    FileSystem.ClearInferred() -- so TSM's operations are read fresh
    for profile, entries in pairs(profiles) do
      if not listed[profile] or type(entries) ~= "table" then
        profiles[profile] = nil -- TSM no longer has it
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

--- Get what's held for the TSM profile in use: the store, dnsBefore, the profile, and its settings or nil
local function GetHeldInUse()
  local store = GetStore()
  local held = store and store.dnsBefore
  local profile = TSM.GetProfile()
  local entries = type(held) == "table" and type(held.profiles) == "table" and profile and held.profiles[profile]
  return store, held, profile, type(entries) == "table" and entries or nil
end

--[[
  Stop holding a setting because the player answered: they removed Do Not Sell from a group, or clicked Cancel (no path:
  every group whose edit waits). Call it before the cancel. A cancel that isn't the player's never calls it.
  path: the group as shown. What's held is under TSM's name for it, which differs while a rename waits
]]
---@param path string|nil
function FileSystem.AnswerDNSUpgrade(path)
  local store, held, profile, entries = GetHeldInUse()
  if not entries then
    return
  end

  local answered = {}
  if path then
    local saved = TSM.GetSavedGroupPath(path) or path
    if entries[saved] == true then
      answered[1] = saved
    end
  else
    for _, shown in ipairs(TSM.GetGroupPaths()) do
      -- No `or shown`: a group TSM doesn't have yet stays held, since the next login makes its folder again
      local saved = TSM.GetSavedGroupPath(shown)
      local on = saved and entries[saved]
      if on ~= nil and TSM.GetDNSEdit(shown) == on then
        answered[#answered + 1] = saved
      end
    end
  end

  -- An "on" group's answer covers the "on" groups in it too, since its edit kept them all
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

--[[
  Move what's held to the new path of a group renamed in TSM, or it would read as "the group is gone". The one list is
  split first, so only the profile the rename was made in follows it.
]]
---@param from string
---@param to string
function FileSystem.CarryDNSUpgrade(from, to)
  local store = GetStore()
  local before = store and store.dnsBefore
  if type(before) == "table" and not SplitByProfile(before, TSM.GetProfiles()) then
    return
  end

  local _, held, profile, entries = GetHeldInUse()
  if not entries then
    return
  end

  local carried = {}
  for path, on in pairs(entries) do
    carried[TSM.GetPathAfterMove(path, from, to) or path] = on
  end

  held.profiles[profile] = carried
end
