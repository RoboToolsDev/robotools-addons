-- RoboToolsCore, back end: the items the player marked Equipment by hand (dragged into Equipment in RT Group
-- Picker). Together with the character's equipment sets this is the rtequipment flag: an item is kept when it is in
-- a set OR on this list. A Core.FlagList, saved account-wide in the Suite's settings (the Suite offers it with
-- EquipmentList.UseStore, global.equipment). Setting it never moves the item out of its TSM group.

local _, ns = ...
local Core = ns.Core

local EquipmentList = Core.FlagList.New("equipment list")
Core.EquipmentList = EquipmentList
