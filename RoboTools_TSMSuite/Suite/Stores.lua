--[[
  Gives the core's shared pieces their tables in the Suite's settings (Suite/Saved.lua has the shape). Each one is read
  when it's needed, so nothing here runs before login.
]]

local _, ns = ...
local Core = ns.Core
local S = ns.Suite

-- The backups have a saved table of their own. The TOC's SavedVariables line has to list the same name
Core.Backups.UseFile("RoboTools_TSMSuiteBackupsDB")

Core.EquipmentList.UseStore(function()
  return S.db and S.db.global.equipment
end)

Core.UseMovesStore(function() return S.db and S.db.global.moves end)
Core.UseFileSystemStore(function() return S.db and S.db.global.fileSystem end)
Core.UseSyncStore(function() return S.db and S.db.global.sync end)

-- Tells whether those are the saved ones. In a session on defaults, they aren't
Core.ProfileData.UseSavedCheck(function()
  return S.db ~= nil and not (S.hasNewerSettings or S.hasBrokenSettings or Core.hasNewerSettings)
end)

Core.UseDebugStore(function() return S.db and S.db.global end)
Core.Levers.UseStore(function() return S.db and S.db.global.levers end)
Core.Prices.UseStore(function() return S.db and S.db.global end)

Core.AccountSync.UseStore(function()
  return S.db and S.db.global.accountSync
end, function(saved)
  S.db.global.accountSync = saved
end)

Core.SharedGroups.UseStore(function()
  return S.db and S.db.global.sharedGroups
end, function(saved)
  S.db.global.sharedGroups = saved
end)

-- Nothing goes into TSM before the setup is done
Core.SharedGroups.SetWriteCheck(function() return not S.IsSetupPending() end)

-- What a linked account sends waits while the player is busy, but not at logout
Core.AccountSync.UseBusyCheck(Core.UI.IsPlayerBusy)

-- Our theme follows TSM's
Core.Theme.UseThemeSource(function(name) return Core.TSM.GetGlobal(name) end)
