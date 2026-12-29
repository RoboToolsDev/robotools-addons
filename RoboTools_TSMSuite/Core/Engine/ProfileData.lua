-- RoboToolsCore, back end: what RoboTools saves for one TSM profile's groups (their jobs, the shape's state, the
-- operations kept while a group is Do Not Sell), as one piece. The groups are TSM's, so this only fits groups it was
-- taken with: a backup of a TSM profile holds both and a Restore puts both back, and a profile renamed or
-- copied in TSM takes it along (Core/Engine/ProfileMatch.lua). Each store keeps, reads and writes its own part. Never
-- in it: what waits for Sync, the syncing mark, a profile's name.

local _, ns = ...
local Core = ns.Core
local TSM, FileSystem, Sync = Core.TSM, Core.FileSystem, Core.Sync

local ProfileData = {}
Core.ProfileData = ProfileData

local WHY_NOT_SAVED = "RoboTools' saved settings couldn't be read"

local isSaved -- fn() -> whether the stores are the saved ones

-- The Suite says whether its stores are the saved ones (called once when the Suite loads). In a session where its
-- settings can't be read they are empty tables that go at logout: nothing there to keep, and nothing put there stays.
---@param fn fun(): boolean
function ProfileData.UseSavedCheck(fn)
  isSaved = fn
end

---@class RoboTools.ProfileData
---@field files table the file system's part (FileSystem.SavedForProfile)
---@field kept table TSM's kept operations (TSM.KeptForProfile)
---@field snapshot table|nil the sync's reading of the groups these belong to (Sync.Capture); only in a backup

-- What a copy of this profile would start with, or nil when RoboTools saves nothing for it
---@param profile string
---@return RoboTools.ProfileData|nil
function ProfileData.SavedFor(profile)
  local files, kept = FileSystem.SavedForProfile(profile), TSM.KeptForProfile(profile)
  if not next(files) and not next(kept) then
    return nil
  end
  return { files = files, kept = kept }
end

-- The same for a backup: with the snapshot of TSM's groups as they are, and a table also when nothing is saved (so a
-- Restore puts "nothing" back too). nil when what is saved can't be read this session.
---@param profile string
---@return RoboTools.ProfileData|nil
function ProfileData.Capture(profile)
  if not (isSaved and isSaved()) then
    return nil
  end

  local data = ProfileData.SavedFor(profile) or { files = {}, kept = {} }
  data.files.settings = data.files.settings or FileSystem.UnsplitDNSSettings()
  data.snapshot = Sync.Capture(profile)
  return data
end

-- Keeps every store as it is now: the function returned puts them all back
---@return fun() undo
function ProfileData.Keep()
  local undoFiles, undoSync = Core.KeepTable(FileSystem.parts.Store()), Core.KeepTable(Sync.parts.Store())
  local undoWaiting = TSM.KeepWaiting()
  return function()
    undoFiles()
    undoSync()
    undoWaiting()
  end
end

-- Makes a captured piece this profile's, in place of what is saved for it now: all of it, or (an error, caught and
-- logged) none of it. Returns true, or false + why (nil when it was an error).
---@param profile string
---@param data RoboTools.ProfileData
---@return boolean, string|nil
function ProfileData.PutBack(profile, data)
  if not (isSaved and isSaved()) then
    return false, WHY_NOT_SAVED
  end

  local undo = ProfileData.Keep()
  local done = Core.SafeCall("TSM profiles", "putting back what a backup kept of your groups", function()
    FileSystem.PutForProfile(profile, type(data.files) == "table" and data.files or {})
    TSM.PutKept(profile, type(data.kept) == "table" and data.kept or {})
    if type(data.snapshot) == "table" then
      Sync.PutSnapshot(profile, data.snapshot)
    end

    return true
  end)

  if not done then
    undo()
  end

  return done == true
end
