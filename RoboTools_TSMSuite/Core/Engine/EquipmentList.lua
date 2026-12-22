-- RoboToolsCore, back end: the items the player marked Equipment by hand (dragged into Equipment in RT Group
-- Picker). With the character's equipment sets and what they wear this is the rtequipment flag: kept when it is in
-- a set, worn OR on this list. A Core.FlagList, saved account-wide in the Suite's settings (the Suite offers it with
-- EquipmentList.UseStore, global.equipment). Setting it never moves the item out of its TSM group.

local _, ns = ...
local Core = ns.Core

local EquipmentList = Core.FlagList.New("equipment list")
Core.EquipmentList = EquipmentList
