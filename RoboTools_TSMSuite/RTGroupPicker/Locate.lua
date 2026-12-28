--[[
  RT Group Picker: rest the mouse on an item in the bags or the bank, and its nearest row in the open sidebar glows.
  RT Bags says which item it is through the core (UI.OnHoveredItem), so the two modules never call each other.
  Nothing is clicked in the bags and nothing opens by itself in the tree. The glow goes when the mouse leaves the item.
]]

local _, ns = ...
local Core, M = ns.Core, ns.RTGroupPicker
local UI = Core.UI
local PanelIsOpen = M.pickerParts.PanelIsOpen

local REST_SECONDS = 0.5 -- how long the mouse rests on an item before its row glows

--[[
  Find where an item is in the tree, nearest first, as tree:Locate wants it: its group, then the groups above that.
  An item in no group gets the rows its box in the bags stands for (boxPaths, from RT Bags).
]]
local function SpotOf(itemString, boxPaths)
  local group = M.CurrentGroup(itemString)
  local paths
  if group then
    paths = M.GroupsAbove(group)
    table.insert(paths, 1, group)
  end

  return { itemString = itemString, paths = paths or boxPaths and boxPaths() or {} }
end

--- Light the row of an item the sidebar just moved, for a while, since the mouse is on no bag item then
---@param itemString string
function M.LocateMoved(itemString)
  local tree = M.panel.tree
  tree:Locate(function() return SpotOf(itemString) end)
  tree:LetGoSoon()
end

-- The hovered item the wait is for, so a wait that's over can check the mouse is still on it
local restingOn

--- Start the wait when the mouse goes onto a bag item, and drop the glow when it leaves one (nil)
local function OnHover(item)
  restingOn = item
  if not PanelIsOpen() then
    return
  end

  if not item then
    return M.panel.tree:LetGo()
  end

  C_Timer.After(
    REST_SECONDS,
    Core.Guard(M, "finding a bag item's group", function()
      -- The mouse moved on, the sidebar shut, or something is being dragged, which lights the rows its own way
      if restingOn ~= item or not PanelIsOpen() then
        return
      end

      local tree = M.panel.tree
      if tree.dragged or Core.Item.CursorLink() then
        return
      end

      tree:Locate(function() return SpotOf(item.itemString, item.boxPaths) end)
    end)
  )
end

--- Start following the bag item under the mouse (M.EnableUI calls this)
function M.EnableLocate()
  UI.OnHoveredItem(Core.Guard(M, "following the bag item under the mouse", OnHover))
end
