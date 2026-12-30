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

local checkSaved -- says whether the stores are the saved ones

--- Take the check from the Suite. When its settings can't be read, the stores are empty tables that go at logout
---@param callback fun(): boolean
function ProfileData.UseSavedCheck(callback)
  checkSaved = callback
end

--- Check whether what the stores hold is what gets saved
local function AreStoresSaved()
  return checkSaved and checkSaved()
end

---@class RoboTools.ProfileData
---@field files table the file system's part (FileSystem.CopySavedForProfile)
---@field kept table TSM's kept operations (TSM.CopyKeptOperationsForProfile)
---@field snapshot table|nil the sync's reading of the groups these belong to (Sync.Capture); only in a backup

--- Get what a copy of this profile would start with, or nil when nothing is saved for it
---@param profile string
---@return RoboTools.ProfileData|nil
function ProfileData.GetSavedForProfile(profile)
  local files, keptOperations = FileSystem.CopySavedForProfile(profile), TSM.CopyKeptOperationsForProfile(profile)
  if not next(files) and not next(keptOperations) then
    return nil
  end
  return { files = files, kept = keptOperations }
end

--[[
  Get what's saved for a profile, for a backup. With nothing saved it's an empty one, so a Restore puts "nothing" back
  too. Nil when our settings can't be read, so a Restore puts none of ours back.
]]
---@param profile string
---@return RoboTools.ProfileData|nil
function ProfileData.Capture(profile)
  if not AreStoresSaved() then
    return nil
  end

  local groupData = ProfileData.GetSavedForProfile(profile) or { files = {}, kept = {} }
  groupData.files.settings = groupData.files.settings or FileSystem.GetUnsplitDNSSettings()
  groupData.snapshot = Sync.Capture(profile)
  return groupData
end

--- Take a copy of every store. Gives a function that puts them all back
---@return fun() undo
function ProfileData.CreateUndo()
  local undoFiles, undoSync =
    Core.CreateTableUndo(FileSystem.parts.GetStore()), Core.CreateTableUndo(Sync.parts.GetStore())
  local undoWaiting = TSM.CreateWaitingUndo()
  return function()
    undoFiles()
    undoSync()
    undoWaiting()
  end
end

--- Put each store's part of a captured piece in place
local function PutParts(profile, groupData)
  FileSystem.PutForProfile(profile, type(groupData.files) == "table" and groupData.files or {})
  TSM.PutKeptOperations(profile, type(groupData.kept) == "table" and groupData.kept or {})
  if type(groupData.snapshot) == "table" then
    Sync.PutSnapshot(profile, groupData.snapshot)
  end

  return true
end

--- Put a captured piece in place of all that's saved for a profile, or none of it when it hits an error
---@param profile string
---@param groupData RoboTools.ProfileData
---@return boolean, string|nil
function ProfileData.PutBack(profile, groupData)
  if not AreStoresSaved() then
    return false, WHY_NOT_SAVED
  end

  local undo = ProfileData.CreateUndo()
  local context = "putting back what a backup kept of your groups"
  local isDone = Core.RunSafely("TSM profiles", context, PutParts, profile, groupData)
  if not isDone then
    undo()
  end

  return isDone == true
end
