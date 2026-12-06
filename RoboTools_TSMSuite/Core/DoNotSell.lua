-- RoboToolsCore, back end: the old hand-set DNS list (Do Not Sell set on an item by hand). Gone as a source since
-- ADR 0014 (Robot 2026-12-06): an item is DNS by Blizzard's default or by its group (Core.FileSystem.DNSFrom). Only
-- Core.FileSystem.Upgrade reads it, moving its items into TSM's DNS group and taking each off once TSM has it there.
-- Saved account-wide in the Suite's settings (global.dns); the Suite offers it with DoNotSell.UseStore.

local _, ns = ...
local Core = ns.Core

local DoNotSell = Core.FlagList.New("old DNS list")
Core.DoNotSell = DoNotSell
