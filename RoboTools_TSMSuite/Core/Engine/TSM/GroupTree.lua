-- TSM's groups as a tree of nodes, for anything that draws or walks them (UI.CreateGroupTree draws it)

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

--- Format a group's path for the screen: "Sell`Mats" gives "Sell > Mats"
---@param path string
---@return string
function TSM.FormatGroup(path)
  return table.concat(TSM.GetPlainLevels(path), " > ")
end

--- Sort a level and all under it. A new group with no number goes last, in the order made, as Sync will number it
local function SortChildren(node)
  local madePlaces = {}
  for _, child in ipairs(node.children) do
    madePlaces[child] = not Core.Order.GetNumber(child.level) and TSM.GetWaitingGroupPlace(child.path) or nil
  end

  table.sort(node.children, function(a, b)
    local placeA, placeB = madePlaces[a], madePlaces[b]
    if (placeA ~= nil) ~= (placeB ~= nil) then
      return placeB ~= nil
    end

    if placeA and placeA ~= placeB then
      return placeA < placeB
    end

    return Core.Order.IsBefore(a.level, b.level)
  end)

  for _, child in ipairs(node.children) do SortChildren(child) end
end

--[[
  Build the group tree, every level in TSM's order: numbered groups first, then a-z. Without paths, it's every group.
  A node is { name, level, path, children }. name is the plain name, and level is TSM's own, with its number.
  FileSystem.BuildTree adds to it: item nodes, with isFile, and synced on every node.
]]
---@param paths string[]|nil
---@return table[] nodes the top-level groups
function TSM.BuildGroupTree(paths)
  local root, byPath = { children = {} }, {}
  local groupPaths = paths or TSM.GetGroupPaths()

  -- Each path once. false = listed, but no node yet
  local uniquePaths = {}
  for _, path in ipairs(groupPaths) do
    if type(path) == "string" and not byPath[path] then
      uniquePaths[#uniquePaths + 1] = path
      byPath[path] = false
    end
  end

  Core.SortNames(uniquePaths)

  --- Get the node for a path. The first ask makes it, and the ones above it
  local function GetNode(path)
    if byPath[path] then
      return byPath[path]
    end

    local levels = TSM.SplitGroupPath(path)
    local node = {
      name = Core.Order.GetPlainName(levels[#levels] or path),
      level = levels[#levels] or path,
      path = path,
      children = {},
    }
    byPath[path] = node

    local parentPath = #levels > 1 and table.concat(levels, TSM.GROUP_SEPARATOR, 1, #levels - 1) or nil
    local parent = parentPath and GetNode(parentPath) or root
    parent.children[#parent.children + 1] = node
    return node
  end

  for _, path in ipairs(uniquePaths) do GetNode(path) end

  SortChildren(root)
  return root.children
end

--- Get a search result's label: an item in a group shows its own name, a group its full path
local function GetMatchLabel(node)
  if node.isFile then
    return node.name
  end
  return TSM.FormatGroup(node.path)
end

--- List the rows a group list shows: the open part of the tree, or while searching every match, with its full path
---@param tree table[] from TSM.BuildGroupTree
---@param collapsedPaths table<string, boolean> group paths whose subgroups are folded away
---@param filter string|nil the search text
---@return { node: table, depth: number, label: string }[]
function TSM.GetGroupRows(tree, collapsedPaths, filter)
  local rows = {}
  filter = strtrim(filter or ""):lower()

  local function Walk(nodes, depth)
    for _, node in ipairs(nodes) do
      if filter == "" then
        rows[#rows + 1] = { node = node, depth = depth, label = node.name }
        if not collapsedPaths[node.path] then
          Walk(node.children, depth + 1)
        end
      else
        if node.name:lower():find(filter, 1, true) then
          rows[#rows + 1] = { node = node, depth = 0, label = GetMatchLabel(node) }
        end

        Walk(node.children, depth + 1)
      end
    end
  end

  Walk(tree, 0)
  return rows
end

--- Check whether a branch holds an item whose move waits for Sync
local function DoesHoldWaiting(node)
  for _, child in ipairs(node.children) do
    if child.isFile then
      if child.synced == false then
        return true
      end
    elseif DoesHoldWaiting(child) then
      return true
    end
  end

  return false
end

--[[
  Pick the groups that start folded: all with subgroups, but for the top `openLevels` levels (0 when left out).
  A branch that holds `currentPath`, or an item that waits for Sync, starts open.
]]
---@param tree table[] from TSM.BuildGroupTree
---@param currentPath string|nil a group path
---@param openLevels number|nil
---@return table<string, boolean>
function TSM.GetCollapsedGroups(tree, currentPath, openLevels)
  local collapsedPaths = {}

  local function Walk(nodes, depth)
    for _, node in ipairs(nodes) do
      if #node.children > 0 then
        -- A group that lists items starts folded at any level. On a big profile they'd bury the groups
        local holdsItems = node.children[1].isFile
        local startsOpen = (depth < (openLevels or 0) and not holdsItems)
          or TSM.IsUnder(currentPath, node.path)
          or DoesHoldWaiting(node)
        if not startsOpen then
          collapsedPaths[node.path] = true
        end

        Walk(node.children, depth + 1)
      end
    end
  end

  Walk(tree, 0)
  return collapsedPaths
end
