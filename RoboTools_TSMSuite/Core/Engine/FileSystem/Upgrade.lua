-- Brings over the groups an older build kept outside TSM. Nothing in here prints

local _, ns = ...
local Core = ns.Core
local TSM, FileSystem = Core.TSM, Core.FileSystem
local GetStore, TellChanged = FileSystem.parts.GetStore, FileSystem.parts.TellChanged

--- Queue a waiting new group for each old folder TSM doesn't have, and forget the ones it has. Gives how many
local function AddOldFolderGroups(folders)
  local paths, queuedCount = {}, 0
  for path in pairs(folders) do paths[#paths + 1] = path end
  table.sort(paths) -- a folder before the ones in it

  -- Checked before any is made
  local wasThere = {}
  for _, path in ipairs(paths) do wasThere[path] = TSM.DoesGroupExist(path) end

  for _, path in ipairs(paths) do
    if wasThere[path] then
      folders[path] = nil
    elseif TSM.AddWaitingGroup(TSM.FormatGroup(path), "") then
      queuedCount = queuedCount + 1
    end
  end

  return queuedCount
end

--- Queue a waiting move for each old folder's item, and forget the ones TSM has there. Gives how many
local function AddOldFileMoves(files)
  local queuedCount = 0
  for key, path in pairs(files) do
    if type(path) ~= "string" or TSM.GetCurrentGroup(key) == path then
      files[key] = nil
    elseif TSM.DoesGroupExist(path) and TSM.AssignGroup(key, path) then
      queuedCount = queuedCount + 1
    end
  end

  return queuedCount
end

--[[
  Turn an older build's own folders into waiting new groups, and their items into waiting moves. What TSM has by now is
  forgotten, and the rest waits again at every login. A name never makes a group Do Not Sell. Call it at login, after
  TSM.StartMoves. Not while the shared groups are on: there it would count as the player's own change.
]]
---@return integer queued how many groups and moves it queued
function FileSystem.UpgradeOldFolders()
  local store = GetStore()
  if not store or Core.SharedGroups.GetRefusal() then
    return 0
  end

  local folders = type(store.folders) == "table" and store.folders or {}
  local files = type(store.files) == "table" and store.files or {}
  local queuedCount = AddOldFolderGroups(folders)
  queuedCount = queuedCount + AddOldFileMoves(files)

  store.folders = next(folders) and folders or nil
  store.files = next(files) and files or nil
  if queuedCount > 0 then
    TellChanged()
  end

  return queuedCount
end
