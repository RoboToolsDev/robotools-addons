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
  local parentPath = FileSystem.GetParent(path)
  while parentPath ~= "" do
    if entries[parentPath] == true then
      return true
    end

    parentPath = FileSystem.GetParent(parentPath)
  end

  return false
end

--- Queue an "on" edit for a group that isn't Do Not Sell yet. True when one was queued
local function AddOnEdit(path)
  if FileSystem.IsDNSGroup(path) then
    return false
  end
  return (FileSystem.SetDNS(path, true))
end

--[[
  Settle the setting of a group TSM doesn't have: dropped, but an older build's own folder keeps its "on" until TSM has
  the group.
  Gives whether it's settled, and whether an "on" edit was queued.
]]
local function SettleGoneGroup(folders, path, isOn, isInUse)
  if not (isOn and folders[path]) then
    return true, false
  end

  local isQueued = isInUse and FileSystem.DoesGroupExist(path) and AddOnEdit(path)
  return false, isQueued
end

--[[
  Settle the setting of a group TSM has.
  On, with operations in TSM: a waiting "on" edit. It stays held until TSM agrees or the player takes it back, so an
    edit that was never written is queued again at the next login
  Off, with none in TSM: dropped, and named for chat, since it's Do Not Sell now
  TSM says the same: dropped. But an "off" under a held "on" gets an "off" edit, so that one doesn't cover it
  Gives whether it's settled, whether an "on" edit was queued, and whether to name it.
]]
local function SettleListedGroup(profile, entries, path, isInUse)
  local isOn = entries[path] == true
  local hasOperations = TSM.HasOperations(path, profile)
  if hasOperations == false then
    local isSettled = isOn or isInUse
    return isSettled, false, isSettled and not isOn
  end

  if hasOperations and isOn then
    return false, isInUse and AddOnEdit(path)
  end

  if hasOperations then
    local isSettled = not IsHeldOnAbove(entries, path)
    if not isSettled and isInUse and FileSystem.IsDNSGroup(path) then
      FileSystem.SetDNS(path, false)
    end
    return isSettled
  end

  -- TSM can't say, so it stays held
  return false
end

--[[
  Settle what it can of one profile's settings, the groups above first. isInUse: TSM is on this profile. Another one
  only gets the drops that need no edit and no chat line.
  Gives how many "on" edits it queued, and the names of the groups that are Do Not Sell now.
]]
local function SettleProfile(store, profile, entries, isInUse)
  local queuedCount, groupNames = 0, {}
  local groups = TSM.GetProfileTable("groups", profile)
  -- TSM's data isn't there. The next try reads it
  if not groups then
    return queuedCount, groupNames
  end

  local folders = type(store.folders) == "table" and store.folders or {}
  local paths = {}
  for path in pairs(entries) do paths[#paths + 1] = path end
  table.sort(paths, TSM.IsHigherGroup)

  for _, path in ipairs(paths) do
    local isOn = entries[path] == true
    local isSettled, isQueued, isNamed
    if type(groups[path]) ~= "table" then
      isSettled, isQueued = SettleGoneGroup(folders, path, isOn, isInUse)
    else
      isSettled, isQueued, isNamed = SettleListedGroup(profile, entries, path, isInUse)
    end

    if isQueued then
      queuedCount = queuedCount + 1
    end

    if isNamed then
      groupNames[#groupNames + 1] = TSM.FormatGroup(path)
    end

    if isSettled then
      entries[path] = nil
    end
  end

  return queuedCount, groupNames
end

--- Turn the one list into a copy per TSM profile. False while TSM can't list them
local function SplitByProfile(heldSettings, names)
  if type(heldSettings.settings) ~= "table" then
    return true
  end

  -- An older build's waiting edits have no direction. The settings do, and they're compared after this
  TSM.TakeOldDNSChanges()
  if next(heldSettings.settings) and #names == 0 then
    return false
  end

  heldSettings.profiles = {}
  for _, profile in ipairs(names) do
    if next(heldSettings.settings) then
      heldSettings.profiles[profile] = Core.Copy(heldSettings.settings)
    end
  end

  heldSettings.settings = nil
  return true
end

--- Get a copy of the settings while they're still one list, so every profile's. Nil once each has its own
---@return table<string, boolean>|nil
function FileSystem.GetUnsplitDNSSettings()
  local store = GetStore()
  local heldSettings = store and store.dnsBefore
  local settings = type(heldSettings) == "table" and heldSettings.settings
  if type(settings) == "table" and next(settings) then
    return Core.Copy(settings)
  end
  return nil
end

--- Check whether any older settings are still held
---@return boolean
function FileSystem.HasDNSUpgrade()
  local store = GetStore()
  return store ~= nil and type(store.dnsBefore) == "table"
end

--[[
  Settle every profile's held settings, and forget those of a profile TSM no longer has. Gives what SettleProfile
  does, for the profile in use.
]]
local function SettleProfiles(store, profiles, names)
  local listedProfiles = {}
  for _, profile in ipairs(names) do listedProfiles[profile] = true end
  local currentProfile = TSM.GetProfile()
  FileSystem.ClearInferred() -- so TSM's operations are read fresh

  local queuedCount, groupNames = 0, {}
  for profile, entries in pairs(profiles) do
    if not listedProfiles[profile] or type(entries) ~= "table" then
      profiles[profile] = nil -- TSM no longer has it
    else
      local nowQueued, nowNamed = SettleProfile(store, profile, entries, profile == currentProfile)
      if profile == currentProfile then
        queuedCount, groupNames = nowQueued, nowNamed
      end

      if not next(entries) then
        profiles[profile] = nil
      end
    end
  end

  return queuedCount, groupNames
end

--[[
  Bring the older settings over for the TSM profile in use. Safe to call again, so a profile switched to later gets its
  turn. Gives how many "on" edits it queued, and the groups that were off but are Do Not Sell now, for the caller to
  say.
]]
---@return integer queued, string[] named
function FileSystem.UpgradeDNS()
  local store = GetStore()
  local heldSettings = store and store.dnsBefore
  -- In the shared groups an edit would cross as the player's
  if type(heldSettings) ~= "table" or Core.SharedGroups.GetRefusal() then
    return 0, {}
  end

  local names = TSM.GetProfiles()
  if not SplitByProfile(heldSettings, names) then
    return 0, {}
  end

  local profiles = type(heldSettings.profiles) == "table" and heldSettings.profiles or {}
  local queuedCount, groupNames = 0, {}
  if #names > 0 then
    queuedCount, groupNames = SettleProfiles(store, profiles, names)
  end

  if not next(profiles) then
    store.dnsBefore = nil
  end

  return queuedCount, groupNames
end

--- Get what's held for the TSM profile in use: the store, dnsBefore, the profile, and its settings or nil
local function GetHeldInUse()
  local store = GetStore()
  local heldSettings = store and store.dnsBefore
  local profile = TSM.GetProfile()
  local entries
  if type(heldSettings) == "table" and type(heldSettings.profiles) == "table" and profile then
    entries = heldSettings.profiles[profile]
  end
  return store, heldSettings, profile, type(entries) == "table" and entries or nil
end

--- List the held settings the player answered, by TSM's path: one group's, or every group whose edit waits
local function ListAnsweredPaths(entries, path)
  if path then
    local savedPath = TSM.GetSavedGroupPath(path) or path
    if entries[savedPath] == true then
      return { savedPath }
    end
    return {}
  end

  local answeredPaths = {}
  for _, shownPath in ipairs(TSM.GetGroupPaths()) do
    -- No `or shownPath`: a group TSM doesn't have yet stays held, since the next login makes its folder again
    local savedPath = TSM.GetSavedGroupPath(shownPath)
    local heldSetting = savedPath and entries[savedPath]
    if heldSetting ~= nil and TSM.GetDNSEdit(shownPath) == heldSetting then
      answeredPaths[#answeredPaths + 1] = savedPath
    end
  end

  return answeredPaths
end

--- Drop an answered setting. An "on" group's answer covers the "on" groups in it too, since its edit kept them all
local function DropAnswered(entries, group)
  local wasOn = entries[group] == true
  entries[group] = nil
  if not wasOn then
    return
  end

  for heldPath, isOn in pairs(entries) do
    if isOn == true and TSM.IsUnder(heldPath, group) then
      entries[heldPath] = nil
    end
  end
end

--[[
  Stop holding a setting because the player answered: they removed Do Not Sell from a group, or clicked Cancel (no path:
  every group whose edit waits). Call it before the cancel. A cancel that isn't the player's never calls it.
  path: the group as shown. What's held is under TSM's name for it, which differs while a rename waits
]]
---@param path string|nil
function FileSystem.AnswerDNSUpgrade(path)
  local store, heldSettings, profile, entries = GetHeldInUse()
  if not entries then
    return
  end

  for _, group in ipairs(ListAnsweredPaths(entries, path)) do
    DropAnswered(entries, group)
  end

  if not next(entries) then
    heldSettings.profiles[profile] = nil
  end

  if not next(heldSettings.profiles) then
    store.dnsBefore = nil
  end
end

--[[
  Move what's held to the new path of a group renamed in TSM, or it would read as "the group is gone". The one list is
  split first, so only the profile the rename was made in follows it.
]]
---@param oldPath string
---@param newPath string
function FileSystem.CarryDNSUpgrade(oldPath, newPath)
  local store = GetStore()
  local unsplit = store and store.dnsBefore
  if type(unsplit) == "table" and not SplitByProfile(unsplit, TSM.GetProfiles()) then
    return
  end

  local _, heldSettings, profile, entries = GetHeldInUse()
  if not entries then
    return
  end

  local carriedEntries = {}
  for path, isOn in pairs(entries) do
    carriedEntries[TSM.GetPathAfterMove(path, oldPath, newPath) or path] = isOn
  end

  heldSettings.profiles[profile] = carriedEntries
end
