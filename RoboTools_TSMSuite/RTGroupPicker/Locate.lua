--[[
  RT Group Picker: rest the mouse on an item in the bags or the bank, and its nearest row in the sidebar glows. RT Bags
  says which item through the core (UI.OnHoveredItem), so the two modules never call each other.
]]

local _, ns = ...
local Core, M = ns.Core, ns.RTGroupPicker
local UI = Core.UI
local IsPanelOpen = M.pickerParts.IsPanelOpen

local REST_SECONDS = 0.5 -- how long the mouse rests on an item before its row glows

--- List where to look for an item in the tree, nearest first: its group, then the groups above that
local function BuildSpot(itemString, boxPaths)
  local groupPath = M.GetCurrentGroup(itemString)
  local paths = {}
  if groupPath then
    paths = M.GetGroupsAbove(groupPath)
    table.insert(paths, 1, groupPath)
  elseif boxPaths then
    paths = boxPaths() or {}
  end

  return { itemString = itemString, paths = paths }
end

--- Light the row of an item the sidebar just moved
---@param itemString string
function M.LocateMoved(itemString)
  local tree = M.panel.tree
  tree:Locate(function() return BuildSpot(itemString) end)
  tree:LetGoSoon()
end

-- The hovered item the wait is for
local restingOn

--- Light the row of the item the mouse rested on
local function ShowRestedGlow(item)
  -- The mouse moved on, the sidebar shut, or something is being dragged, which lights rows its own way
  if restingOn ~= item or not IsPanelOpen() then
    return
  end

  local tree = M.panel.tree
  if tree.dragged or Core.Item.GetCursorLink() then
    return
  end

  tree:Locate(function() return BuildSpot(item.itemString, item.boxPaths) end)
end

--- Start the wait when the mouse goes onto a bag item, and drop the glow when it leaves one
local function OnHover(item)
  restingOn = item
  if not IsPanelOpen() then
    return
  end

  if not item then
    return M.panel.tree:LetGo()
  end

  C_Timer.After(
    REST_SECONDS,
    Core.Guard(M, "finding a bag item's group", function()
      ShowRestedGlow(item)
    end)
  )
end

--- Start following the bag item under the mouse
function M.EnableLocate()
  UI.OnHoveredItem(Core.Guard(M, "following the bag item under the mouse", OnHover))
end
