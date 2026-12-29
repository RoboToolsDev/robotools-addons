--[[
  What RoboTools saves for one TSM profile's groups, as one piece, for backups and for a profile renamed or copied in
  TSM. It only fits the groups it was taken with. What waits for Sync is never in it.
]]

local _, ns = ...
local Core = ns.Core
local TSM, FileSystem, Sync = Core.TSM, Core.FileSystem, Core.Sync

local ProfileData = {}
Core.ProfileData = ProfileData

local WHY_NOT_SAVED = "RoboTools' saved settings couldn't be read"

local isSaved -- says whether the stores are the saved ones

--- Take the check from the Suite. When its settings can't be read, the stores are empty tables that go at logout
---@param callback fun(): boolean
function ProfileData.UseSavedCheck(callback)
  isSaved = callback
end

---@class RoboTools.ProfileData
---@field files table the file system's part (FileSystem.CopySavedForProfile)
---@field kept table TSM's kept operations (TSM.CopyKeptForProfile)
---@field snapshot table|nil the sync's reading of the groups these belong to (Sync.Capture); only in a backup

--- Get what a copy of this profile would start with, or nil when nothing is saved for it
---@param profile string
---@return RoboTools.ProfileData|nil
function ProfileData.GetSavedForProfile(profile)
  local files, keptOperations = FileSystem.CopySavedForProfile(profile), TSM.CopyKeptForProfile(profile)
  if not next(files) and not next(keptOperations) then
    return nil
  end
  return { files = files, kept = keptOperations }
end

--[[
  Get the same for a backup. With nothing saved it's an empty one, so a Restore puts "nothing" back too. Nil when our
  settings can't be read, so a Restore puts none of ours back.
]]
---@param profile string
---@return RoboTools.ProfileData|nil
function ProfileData.Capture(profile)
  if not (isSaved and isSaved()) then
    return nil
  end

  local data = ProfileData.GetSavedForProfile(profile) or { files = {}, kept = {} }
  data.files.settings = data.files.settings or FileSystem.GetUnsplitDNSSettings()
  data.snapshot = Sync.Capture(profile)
  return data
end

--- Take a copy of every store. Gives a function that puts them all back
---@return fun() undo
function ProfileData.Keep()
  local undoFiles, undoSync = Core.KeepTable(FileSystem.parts.GetStore()), Core.KeepTable(Sync.parts.GetStore())
  local undoWaiting = TSM.KeepWaiting()
  return function()
    undoFiles()
    undoSync()
    undoWaiting()
  end
end

--- Put a captured piece in place of all that's saved for a profile, or none of it when it hits an error
---@param profile string
---@param data RoboTools.ProfileData
---@return boolean, string|nil
function ProfileData.PutBack(profile, data)
  if not (isSaved and isSaved()) then
    return false, WHY_NOT_SAVED
  end

  local undo = ProfileData.Keep()
  local isDone = Core.RunSafely("TSM profiles", "putting back what a backup kept of your groups", function()
    FileSystem.PutForProfile(profile, type(data.files) == "table" and data.files or {})
    TSM.PutKept(profile, type(data.kept) == "table" and data.kept or {})
    if type(data.snapshot) == "table" then
      Sync.PutSnapshot(profile, data.snapshot)
    end

    return true
  end)

  if not isDone then
    undo()
  end

  return isDone == true
end
