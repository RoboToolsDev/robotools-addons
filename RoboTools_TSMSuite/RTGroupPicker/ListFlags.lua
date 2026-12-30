--- RT Group Picker: the flag a player sets by hand on one item, Equipment

local _, ns = ...
local Core, M = ns.Core, ns.RTGroupPicker
local EquipmentList, Config = Core.EquipmentList, Core.Config

--- Check whether an item is marked Equipment by hand
---@param itemString string
---@return boolean
local function IsMarked(itemString)
  return EquipmentList.Has(itemString) or Core.DNSGroup.GetItemRole(itemString) == "equipment"
end

--- Move an item into the built Equipment group, and say so
local function MoveToEquipmentGroup(itemString, link, equipmentPath)
  if not M.AssignItem(itemString, equipmentPath, link) then
    return false
  end

  M:Print(
    ("%s is %s now: it moves into %s (Sync writes it into TSM), and RoboTools keeps it."):format(
      link or itemString,
      Config.EQUIPMENT_NAME,
      M.FormatPath(equipmentPath)
    )
  )
  return true
end

--- Put an item on the Equipment list, and say so
local function PutOnEquipmentList(itemString, link)
  EquipmentList.Add(itemString)
  M:Print(
    (
      "%s is %s now: RoboTools keeps it (never suggested for the AH, the vendor or disenchanting). It "
      .. "stays in its TSM group."
    ):format(link or itemString, Config.EQUIPMENT_NAME)
  )
  return true
end

--- Mark an item Equipment. It moves into the Equipment group, or goes on the Equipment list while that isn't built
---@param itemString string TSM's item string
---@param link string|nil
---@return boolean
function M.AddToEquipment(itemString, link)
  if not itemString then
    return false
  end

  local name = link or itemString
  if IsMarked(itemString) then
    M:Print(("%s is on the %s list already."):format(name, Config.EQUIPMENT_NAME))
    return false
  end

  if not Core.Item.IsWearable(itemString) then
    M:Print(Core.DNSGroup.GetNotWearableLine(name, itemString))
    return false
  end

  local equipmentPath = Core.DNSGroup.GetRolePath("equipment")
  if equipmentPath then
    return MoveToEquipmentGroup(itemString, link, equipmentPath)
  end
  return PutOnEquipmentList(itemString, link)
end

--- Take an item off the Equipment list, or out of the Equipment group
---@param itemString string TSM's item string
---@param link string|nil
---@return boolean
function M.RemoveFromEquipment(itemString, link)
  if not itemString then
    return false
  end

  local name = link or itemString
  local wasInGroup = Core.DNSGroup.GetItemRole(itemString) == "equipment"

  -- TakeOut says why when it can't, and the item is still Equipment
  if wasInGroup and not M.TakeOut(itemString, link) then
    return false
  end

  local wasOnList = EquipmentList.Remove(itemString)
  if not (wasInGroup or wasOnList) then
    M:Print(("%s isn't on the %s list."):format(name, Config.EQUIPMENT_NAME))
    return false
  end

  M:Print(("%s is off the %s list."):format(name, Config.EQUIPMENT_NAME))
  return true
end

--- Mark an item Equipment, or unmark it when it's marked already
---@param itemString string
---@param link string|nil
---@return boolean
function M.ToggleEquipment(itemString, link)
  if IsMarked(itemString) then
    M.RemoveFromEquipment(itemString, link)
    return false
  end
  return M.AddToEquipment(itemString, link)
end

--[[
  Check whether an item is kept without a mark: it's in the Equipment group, or in one of Blizzard's equipment sets
]]
---@param itemString string
---@return boolean
local function IsKeptAsEquipment(itemString)
  if Core.DNSGroup.GetItemRole(itemString) == "equipment" then
    return true
  end
  return Core.Item.IsInEquipmentSet(Core.Item.GetItemID(itemString))
end

-- The flags the sidebar's item menu offers. One is left out when its inGroup(itemString) is true
M.LIST_FLAGS = {
  equipment = {
    name = Config.EQUIPMENT_NAME,
    has = IsMarked,
    inGroup = IsKeptAsEquipment,
    toggle = function(...) return M.ToggleEquipment(...) end,
  },
}
