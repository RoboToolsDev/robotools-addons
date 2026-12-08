-- RT Group Picker: the flags the player sets by hand, one item at a time (the logic, RTGroupPicker.lua is the
-- module): Equipment (the list, and once the kept-item groups are built a move into the Equipment group). Do Not Sell
-- isn't one any more: it comes from Blizzard or the item's group (ADR 0014). The sidebar's item menu asks
-- M.LIST_FLAGS.

local _, ns = ...
local Core, M = ns.Core, ns.RTGroupPicker
local EquipmentList, Config = Core.EquipmentList, Core.Config

-- Whether an item counts as marked Equipment by hand: on the list, or in the Equipment group (ADR 0017)
---@param itemString string
---@return boolean
local function IsMarked(itemString)
  return EquipmentList.Has(itemString) or Core.DNSGroup.ItemRole(itemString) == "equipment"
end

-- Marks an item Equipment (rtequipment): it counts as equipment, is kept, and never mailed or suggested for the AH.
-- Only an item you can wear (it has an equip slot) can be: anything else gets a line pointing to Do Not Sell. With
-- the groups built (Core.DNSGroup), the item moves into the Equipment group (a waiting move, kept by Confirm &
-- Reload); with no tree it goes on the Equipment list and keeps its TSM group. Returns true when it's marked now.
---@param itemString string TSM's item string
---@param link string|nil
---@return boolean
function M.AddToEquipment(itemString, link)
  if not itemString then return false end
  local name = link or itemString
  if IsMarked(itemString) then
    M:Print(("%s is on the %s list already."):format(name, Config.EQUIPMENT_NAME))
    return false
  end
  if not Core.Item.IsWearable(itemString) then
    M:Print(("%s can't be worn, so it isn't %s. To keep it, put it in a Do Not Sell group."):format(
      name, Config.EQUIPMENT_NAME))
    return false
  end
  local treePath = Core.DNSGroup.PathOf("equipment")
  if treePath then
    if not M.Assign(itemString, treePath, link) then return false end
    M:Print(("%s is %s now: it moves into %s (Resync and reload writes it into TSM), and RoboTools keeps it."):format(
      name, Config.EQUIPMENT_NAME, M.FormatPath(treePath)))
    return true
  end
  EquipmentList.Add(itemString)
  M:Print(("%s is %s now: RoboTools keeps it (never mailed, never suggested for the AH, the vendor or " ..
    "disenchanting). It stays in its TSM group."):format(name, Config.EQUIPMENT_NAME))
  return true
end

-- Takes an item off the Equipment list, or out of the Equipment group (an item in one of your equipment sets
-- still counts as equipment). Returns true when it was marked.
---@param itemString string TSM's item string
---@param link string|nil
---@return boolean
function M.RemoveFromEquipment(itemString, link)
  if not itemString then return false end
  local name = link or itemString
  local wasInGroup = Core.DNSGroup.ItemRole(itemString) == "equipment"
  local wasOnList = EquipmentList.Remove(itemString)
  if wasInGroup then M.TakeOut(itemString, link) end
  if not (wasInGroup or wasOnList) then
    M:Print(("%s isn't on the %s list."):format(name, Config.EQUIPMENT_NAME))
    return false
  end
  M:Print(("%s is off the %s list."):format(name, Config.EQUIPMENT_NAME))
  return true
end

-- Adds or removes, whichever the item needs. Returns whether it's marked now.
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

-- Whether an item is in the Equipment group already: moved there, or in one of Blizzard's equipment sets (which puts
-- it in Equipment by default, Core.DNSGroup.RefuseItem). A menu doesn't offer a group the item is in (Robot, UAT 1zb
-- r9 N9); Take out of group takes it out.
---@param itemString string
---@return boolean
local function IsInGroup(itemString)
  if Core.DNSGroup.ItemRole(itemString) == "equipment" then return true end
  local itemID = tonumber(tostring(itemString):match("^i:(%d+)"))
  return itemID ~= nil and Core.Item.IsInEquipmentSet(itemID) and true or false
end

-- The flags the sidebar's rows and buttons work on, by the key a row carries (`listFlag`): the name the player
-- reads, whether an item is on it, whether it's in that flag's group already (inGroup: no menu entry for it), and
-- how to add it or toggle it.
M.LIST_FLAGS = {
  equipment = { name = Config.EQUIPMENT_NAME, has = IsMarked, inGroup = IsInGroup,
    add = function(...) return M.AddToEquipment(...) end, toggle = function(...) return M.ToggleEquipment(...) end },
}
