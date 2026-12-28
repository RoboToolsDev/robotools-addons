-- RT Group Picker: what you see, "where does this go?". Rest the mouse on an item in your bags or your bank while the
-- sidebar is open, and the nearest row for it glows in the tree (the core's tree:Locate). RT Bags says which item the
-- mouse is on through the core (UI.OnHoveredItem), so the two modules never call each other. Nothing is clicked in the
-- bags, and nothing opens by itself in the tree. The glow goes as soon as the mouse leaves the item.

local _, ns = ...
local Core, M = ns.Core, ns.RTGroupPicker
local UI = Core.UI
local PanelIsOpen = M.pickerParts.PanelIsOpen

local REST_SECONDS = 0.5 -- how long the mouse rests on an item before its row glows

-- Where an item is in the tree, nearest first (tree:Locate's shape): its group and the groups above that; for an item
-- in no group the rows its box in the bags stands for (item.boxPaths, from RT Bags)
local function SpotOf(itemString, boxPaths)
  local group = M.CurrentGroup(itemString)
  local paths
  if group then
    paths = M.GroupsAbove(group)
    table.insert(paths, 1, group)
  end

  return { itemString = itemString, paths = paths or boxPaths and boxPaths() or {} }
end

-- Lights the row of an item the sidebar just moved, for a while (the mouse is on no bag item then)
---@param itemString string
function M.LocateMoved(itemString)
  local tree = M.panel.tree
  tree:Locate(function() return SpotOf(itemString) end)
  tree:LetGoSoon()
end

-- The hovered item the wait is for (UI.SetHoveredItem's table), so a wait that's over checks the mouse is still on it
local restingOn

--- The mouse went onto a bag item, or left one (nil)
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
      -- (moved on, the sidebar shut, or something is being dragged: a drag lights the rows its own way)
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

--- Start up (from M.EnableUI)
function M.EnableLocate()
  UI.OnHoveredItem(Core.Guard(M, "following the bag item under the mouse", OnHover))
end
