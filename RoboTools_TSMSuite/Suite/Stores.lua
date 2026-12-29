-- The Suite: where the core's shared pieces keep their saved data (Suite.lua is the module; this is part of it).
-- Each piece is handed a function that gives its table in the Suite's own settings (RoboTools_TSMSuiteDB.modules.Suite,
-- the shape: Suite.lua), read when it's needed, so nothing here runs before login. The backups are the one exception:
-- they have a saved table of their own, never the main settings.

local _, ns = ...
local Core = ns.Core
local S = ns.Suite

-- The backups (Core.Backups: RT Setup's TSM setups, the Flag Editor's sources) keep their own saved table. The
-- TOC's SavedVariables line lists the same name, so the game saves it in the Suite's saved file, as its own table.
Core.Backups.UseFile("RoboTools_TSMSuiteBackupsDB")

-- The list of items marked Equipment by hand (Core.EquipmentList) is saved in the Suite's settings, account-wide
Core.EquipmentList.UseStore(function()
  return S.db and S.db.global.equipment
end)

-- ...and the waiting group moves (Core/Engine/TSM/Moves.lua), tied to the TSM profile they were made in
Core.UseMovesStore(function() return S.db and S.db.global.moves end)
-- ...and the Suite's file system (Core/Engine/FileSystem.lua): the groups' attributes
Core.UseFileSystemStore(function() return S.db and S.db.global.fileSystem end)
-- ...and what the sync last saw of each TSM profile's groups (Core/Engine/Sync.lua), to tell which side changed
Core.UseSyncStore(function() return S.db and S.db.global.sync end)
-- ...and whether those are the saved ones: not in a session where the Suite runs on defaults (Core.ProfileData)
Core.ProfileData.UseSavedCheck(function()
  return S.db ~= nil and not (S.newerSettings or S.brokenSettings or Core.newerSettings)
end)

-- ...and the two debug switches (Core.IsDebugOn, UI.IsDevTooltipOn)
Core.UseDebugStore(function() return S.db and S.db.global end)
-- ...and the levers the player set, account-wide (Core.Levers), with what was last written into TSM from them
-- (Core.Prices: tsmWritten, leverImport)
Core.Levers.UseStore(function() return S.db and S.db.global.levers end)
Core.Prices.UseStore(function() return S.db and S.db.global end)
-- ...and the link with the player's other WoW accounts (Core.AccountSync)
Core.AccountSync.UseStore(function()
  return S.db and S.db.global.accountSync
end, function(saved)
  S.db.global.accountSync = saved
end)

-- ...which never changes a setting under the player's hands
Core.AccountSync.UseBusyCheck(Core.UI.IsPlayerBusy)
-- ...and the theme follows TSM's: it is handed where TSM's theme setting is read (Core.Theme)
Core.Theme.UseThemeSource(function(name) return Core.TSM.Global(name) end)
