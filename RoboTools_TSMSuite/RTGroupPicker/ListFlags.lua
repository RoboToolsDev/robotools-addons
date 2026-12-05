-- RT Group Picker: the flags the player sets by hand, one item at a time (the logic, RTGroupPicker.lua is the
-- module). DNS (DoNotSell.lua, with its TSM mirror) and Equipment (this file: the list alone, nothing is written to
-- TSM and the item keeps its TSM group). The sidebar's flag rows, their menus and the button beside Ungroup all ask
-- M.LIST_FLAGS, so a row is the same for both.

local _, ns = ...
local Core, M = ns.Core, ns.RTGroupPicker
local EquipmentList, Config = Core.EquipmentList, Core.Config

-- Puts an item on the Equipment list: it counts as equipment (rtequipment), is kept, and keeps its TSM group.
-- Returns true when it's on the list now.
---@param itemString string TSM's item string
---@param link string|nil
---@return boolean
function M.AddToEquipment(itemString, link)
  if not itemString then return false end
  local name = link or itemString
  if EquipmentList.Has(itemString) then
    M:Print(("%s is on the %s list already."):format(name, Config.EQUIPMENT_NAME))
    return false
  end
  EquipmentList.Add(itemString)
  M:Print(("%s is %s now: RoboTools keeps it (never mailed, never suggested for the AH, the vendor or " ..
    "disenchanting). It stays in its TSM group."):format(name, Config.EQUIPMENT_NAME))
  return true
end

-- Takes an item off the Equipment list (an item in one of your equipment sets still counts as equipment).
-- Returns true when it was on it.
---@param itemString string TSM's item string
---@param link string|nil
---@return boolean
function M.RemoveFromEquipment(itemString, link)
  if not itemString then return false end
  local name = link or itemString
  if not EquipmentList.Remove(itemString) then
    M:Print(("%s isn't on the %s list."):format(name, Config.EQUIPMENT_NAME))
    return false
  end
  M:Print(("%s is off the %s list."):format(name, Config.EQUIPMENT_NAME))
  return true
end

-- Adds or removes, whichever the item needs. Returns whether it's on the list now.
---@param itemString string
---@param link string|nil
---@return boolean
function M.ToggleEquipment(itemString, link)
  if EquipmentList.Has(itemString) then
    M.RemoveFromEquipment(itemString, link)
    return false
  end
  return M.AddToEquipment(itemString, link)
end

-- The flags the sidebar's rows and buttons work on, by the key a row carries (`listFlag`): the name the player
-- reads, whether an item is on it, and how to add it or toggle it.
M.LIST_FLAGS = {
  dns = { name = Config.DNS_NAME, has = Core.DoNotSell.Has, add = function(...) return M.AddToDNS(...) end,
    toggle = function(...) return M.ToggleDNS(...) end },
  equipment = { name = Config.EQUIPMENT_NAME, has = EquipmentList.Has,
    add = function(...) return M.AddToEquipment(...) end, toggle = function(...) return M.ToggleEquipment(...) end },
}
