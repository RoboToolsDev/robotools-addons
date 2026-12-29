--[[
  The items the player marked Equipment by hand (dragged into Equipment in RT Group Picker). An item is kept as
  Equipment when it's in an equipment set, worn or on this list. Marking one never moves it out of its TSM group.
]]

local _, ns = ...
local Core = ns.Core

local EquipmentList = Core.FlagList.New("equipment list")
Core.EquipmentList = EquipmentList
