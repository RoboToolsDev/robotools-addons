-- RoboToolsCore, back end: the file system's upgrade, the part of Core/Engine/FileSystem.lua that reads what an earlier
-- build saved (its RoboTools-only folders) and turns it into waiting changes. Called at login, after the last
-- session's moves are TSM's. Split out of FileSystem.lua to keep it short.
-- Nothing in here prints: the module that called says what waits.

local _, ns = ...
local Core = ns.Core
local TSM, FileSystem = Core.TSM, Core.FileSystem
local Store, Changed = FileSystem.parts.Store, FileSystem.parts.Changed

-- Turns an earlier build's RoboTools-only folders into waiting new groups and their items into waiting moves (there
-- is one kind of group now: TSM's). Nothing gives a group Do Not Sell for its name: it is read from TSM's
-- operations like any group's, and the old hand-set Do Not Sell list is no longer read. A folder TSM has as a group
-- by now (a Sync wrote it) is forgotten, and so is an item already in it; the rest waits again at every login until
-- then (a reload without Sync cancels them).
---@return integer folders the old folders' waiting groups and moves
function FileSystem.Upgrade()
  local store = Store()
  if not store then
    return 0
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
  if queued > 0 then
    Changed()
  end

  return queued
end
