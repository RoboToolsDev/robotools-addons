--[[
  RT Group Picker: the flag a player sets by hand on one item, Equipment. The sidebar's item menu asks M.LIST_FLAGS.
  A marked item is on the Equipment list, or in the Equipment group once the kept-item groups are built.
  Do Not Sell isn't one of these: it comes from Blizzard or the item's group.
]]

local _, ns = ...
local Core, M = ns.Core, ns.RTGroupPicker
local EquipmentList, Config = Core.EquipmentList, Core.Config

--- Check whether an item is marked Equipment by hand: on the list, or in the Equipment group
---@param itemString string
---@return boolean
local function IsMarked(itemString)
  return EquipmentList.Has(itemString) or Core.DNSGroup.ItemRole(itemString) == "equipment"
end

--[[
  Mark an item Equipment: it's kept, and never suggested for the auction house. Returns true when this marked it.
  RT Mail mails it only when a mail line picks its group.
  Only an item that can be worn can be marked. Anything else gets a chat line pointing to Do Not Sell.
  With the kept-item groups built (Core.DNSGroup) it moves into the Equipment group, a waiting move. Without them it
  goes on the Equipment list and keeps its TSM group.
]]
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
    M:Print(Core.DNSGroup.NotWearableLine(name, itemString))
    return false
  end

  local treePath = Core.DNSGroup.PathOf("equipment")
  if treePath then
    if not M.Assign(itemString, treePath, link) then
      return false
    end

    M:Print(
      ("%s is %s now: it moves into %s (Sync writes it into TSM), and RoboTools keeps it."):format(
        name,
        Config.EQUIPMENT_NAME,
        M.FormatPath(treePath)
      )
    )
    return true
  end

  EquipmentList.Add(itemString)
  M:Print(
    (
      "%s is %s now: RoboTools keeps it (never suggested for the AH, the vendor or disenchanting). It "
      .. "stays in its TSM group."
    ):format(name, Config.EQUIPMENT_NAME)
  )
  return true
end

--[[
  Take an item off the Equipment list, or out of the Equipment group. Returns true when it was marked.
  An item in one of the player's equipment sets still counts as equipment.
]]
---@param itemString string TSM's item string
---@param link string|nil
---@return boolean
function M.RemoveFromEquipment(itemString, link)
  if not itemString then
    return false
  end

  local name = link or itemString
  local wasInGroup = Core.DNSGroup.ItemRole(itemString) == "equipment"
  local wasOnList = EquipmentList.Remove(itemString)
  if wasInGroup then
    M.TakeOut(itemString, link)
  end

  if not (wasInGroup or wasOnList) then
    M:Print(("%s isn't on the %s list."):format(name, Config.EQUIPMENT_NAME))
    return false
  end

  M:Print(("%s is off the %s list."):format(name, Config.EQUIPMENT_NAME))
  return true
end

--- Mark an item Equipment, or unmark it when it's marked already. Returns whether it's marked now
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
  Check whether an item is in the Equipment group already: moved there, or in one of Blizzard's equipment sets, which
  puts it there by default (Core.DNSGroup.RefuseItem).
  A menu doesn't offer a group the item is in. Take out of group takes it out.
]]
---@param itemString string
---@return boolean
local function IsInGroup(itemString)
  if Core.DNSGroup.ItemRole(itemString) == "equipment" then
    return true
  end
  return Core.Item.IsInEquipmentSet(Core.Item.ItemID(itemString))
end

--[[
  The flags the sidebar's item menu offers.
  name: what the player reads. has: whether an item has the flag. toggle: turns it on or off.
  inGroup: whether the item is in the flag's group already, which leaves the flag out of the menu.
]]
M.LIST_FLAGS = {
  equipment = {
    name = Config.EQUIPMENT_NAME,
    has = IsMarked,
    inGroup = IsInGroup,
    toggle = function(...) return M.ToggleEquipment(...) end,
  },
}
