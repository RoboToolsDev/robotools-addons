--[[
  The items the player marked Equipment by hand while no TSM group has the Equipment job. With such a group, marking one
  moves it in there instead (RTGroupPicker/ListFlags.lua). An item is kept as Equipment when it's in an equipment set,
  worn, on this list or in that group.
]]

local _, ns = ...
local Core = ns.Core

local EquipmentList = Core.FlagList.NewList("equipment list")
Core.EquipmentList = EquipmentList
