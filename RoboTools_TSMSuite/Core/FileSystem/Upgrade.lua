-- RoboToolsCore, back end: the file system's upgrade, the part of Core/FileSystem.lua that reads what an earlier
-- build saved (its RoboTools-only folders, and the Do Not Sell list that was set by hand) and turns it into waiting
-- changes. Called at login, after the last session's moves are TSM's. Split out of FileSystem.lua to keep it short.
-- Nothing in here prints: the module that called says what waits.

local _, ns = ...
local Core = ns.Core
local TSM, FileSystem = Core.TSM, Core.FileSystem
local Store, Changed = FileSystem.parts.Store, FileSystem.parts.Changed

-- Each item on the old Do Not Sell list (Core.DoNotSell): off the list for good once TSM has it in a Do Not Sell
-- group, else a waiting move into TSM's top-level DNS group (made, waiting, when TSM has none). Returns how many
-- changes wait because of it.
local function UpgradeDNSList(dnsGroup)
  local old, queued = Core.DoNotSell, 0
  if old.Count() == 0 then return 0 end
  if not TSM.GroupExists(dnsGroup) then
    if not TSM.AddWaitingGroup(dnsGroup, "") then return 0 end
    queued = queued + 1
    FileSystem.SaveFolderAttr(dnsGroup, FileSystem.DNS_ATTR, true)
  end
  for _, key in ipairs(old.Keys()) do
    local saved = TSM.CurrentGroup(key)
    if saved and FileSystem.InheritedAttr(saved, FileSystem.DNS_ATTR) == true then
      old.Remove(key)
    elseif TSM.AssignGroup(key, dnsGroup) then
      queued = queued + 1
    end
  end
  return queued
end

-- Turns an earlier build's RoboTools-only folders into waiting new groups and their items into waiting moves (there
-- is one kind of group now: TSM's), gives TSM's top-level DNS group the Do Not Sell attribute once, and moves the old
-- Do Not Sell list into that group (UpgradeDNSList). A folder TSM has as a group by now (a Sync wrote it) is
-- forgotten, and so is an item already in it; the rest waits again at every login until then (a reload without Sync
-- cancels them).
---@return integer folders the old folders' waiting groups and moves
---@return integer dns the old DNS list's waiting changes
function FileSystem.Upgrade()
  local store = Store()
  if not store then return 0, 0 end
  local dnsGroup = Core.Config.DNS_GROUP
  if not store.dnsGroupMarked and TSM.GroupExists(dnsGroup) then
    FileSystem.SaveFolderAttr(dnsGroup, FileSystem.DNS_ATTR, true)
    store.dnsGroupMarked = true
  end
  local folders = type(store.folders) == "table" and store.folders or {}
  local files = type(store.files) == "table" and store.files or {}
  local paths, queued = {}, 0
  for path in pairs(folders) do paths[#paths + 1] = path end
  table.sort(paths) -- (a folder before the ones in it)
  local wasThere = {} -- (checked before any is made: right after login nothing else waits)
  for _, path in ipairs(paths) do wasThere[path] = TSM.GroupExists(path) end
  for _, path in ipairs(paths) do
    if wasThere[path] then
      folders[path] = nil
    elseif TSM.AddWaitingGroup(TSM.FormatGroup(path), "") then
      queued = queued + 1
    end
  end
  for key, path in pairs(files) do
    if type(path) ~= "string" or TSM.CurrentGroup(key) == path then
      files[key] = nil
    elseif TSM.GroupExists(path) and TSM.AssignGroup(key, path) then
      queued = queued + 1
    end
  end
  store.folders = next(folders) and folders or nil
  store.files = next(files) and files or nil
  local dnsQueued = UpgradeDNSList(dnsGroup)
  if queued + dnsQueued > 0 then Changed() end
  return queued, dnsQueued
end
