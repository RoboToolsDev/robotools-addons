-- RoboToolsCore, back end: TSM's groups as a tree, the part of Core/Engine/TSM/Groups.lua that lists them (nodes for
-- anything that draws or walks the groups; UI.GroupTree draws it). Split out of Groups.lua to keep both files short.

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

-- "Sell > Mats" from "Sell`Mats"
---@param path string
---@return string
function TSM.FormatGroup(path)
  return table.concat(TSM.PlainLevels(path), " > ")
end

-- { name, level, path, children = { ... } } nodes for every group, in TSM's order at every level (Core.Order.Compare:
-- the numbered ones by number, then the rest a-z); name = its plain name, level = its name as TSM has it (numbered).
-- paths = the paths to build it from; left out, every group as shown now (TSM.GroupPaths).
---@param paths string[]|nil
---@return table[] nodes the top-level groups
function TSM.GroupTree(paths)
  local root, byPath = { children = {} }, {}
  local given = paths or TSM.GroupPaths()
  paths = {}
  for _, path in ipairs(given) do
    if type(path) == "string" and not byPath[path] then
      paths[#paths + 1] = path
      byPath[path] = false
    end
  end

  Core.SortNames(paths)
  --- The node for a path, made (with the nodes above it) the first time it's asked for
  local function Node(path)
    if byPath[path] then
      return byPath[path]
    end

    local levels = TSM.GroupLevels(path)
    local node = {
      name = Core.Order.PlainName(levels[#levels] or path),
      level = levels[#levels] or path,
      path = path,
      children = {},
    }
    byPath[path] = node
    local parentPath = #levels > 1 and table.concat(levels, TSM.GROUP_SEPARATOR, 1, #levels - 1) or nil
    local parent = parentPath and Node(parentPath) or root
    parent.children[#parent.children + 1] = node
    return node
  end

  for _, path in ipairs(paths) do Node(path) end
  -- (a new group with no number, waiting to be made, goes after the rest of its level, in the order they were made:
  -- the place the Sync reload numbers it at, Order.Plan)
  local function Sort(node)
    local made = {}
    for _, child in ipairs(node.children) do
      made[child] = not Core.Order.NumberOf(child.level) and TSM.WaitingGroupPlace(child.path) or nil
    end

    table.sort(node.children, function(a, b)
      local madeA, madeB = made[a], made[b]
      if (madeA ~= nil) ~= (madeB ~= nil) then
        return madeB ~= nil
      end

      if madeA and madeA ~= madeB then
        return madeA < madeB
      end

      return Core.Order.Compare(a.level, b.level)
    end)

    for _, child in ipairs(node.children) do Sort(child) end
  end

  Sort(root)
  return root.children
end

-- The rows a group list shows: the tree without collapsed groups' subgroups, indented by depth; or, while
-- searching, every group whose name matches, flat with its full path (like TSM's own group tree).
---@param tree table[] from TSM.GroupTree
---@param collapsed table<string, boolean> group paths whose subgroups are folded away
---@param filter string|nil the search text
---@return { node: table, depth: number, label: string }[]
function TSM.GroupRows(tree, collapsed, filter)
  local rows = {}
  filter = strtrim(filter or ""):lower()
  local function Walk(nodes, depth)
    for _, node in ipairs(nodes) do
      if filter ~= "" then
        if node.name:lower():find(filter, 1, true) then
          -- (a file node, an item in a group: its own name)
          rows[#rows + 1] = { node = node, depth = 0, label = node.isFile and node.name or TSM.FormatGroup(node.path) }
        end

        Walk(node.children, depth + 1)
      else
        rows[#rows + 1] = { node = node, depth = depth, label = node.name }
        if not collapsed[node.path] then
          Walk(node.children, depth + 1)
        end
      end
    end
  end

  Walk(tree, 0)
  return rows
end

-- Groups that start collapsed: every one with subgroups, except the branch holding `current` and the top
-- `openLevels` levels (2 = the top-level groups and their subgroups start open; default 0). A group that lists items
-- (file nodes, the Group Picker's sidebar) starts shut at any level; a branch holding `current` or an item whose move
-- waits for Sync starts open.
---@param tree table[] from TSM.GroupTree
---@param current string|nil a group path
---@param openLevels number|nil
---@return table<string, boolean>
function TSM.CollapsedGroups(tree, current, openLevels)
  local collapsed = {}
  --- Whether an item whose move waits for Sync is listed anywhere in this branch
  local function HoldsWaiting(node)
    for _, child in ipairs(node.children) do
      if child.isFile then
        if child.synced == false then
          return true
        end
      elseif HoldsWaiting(child) then
        return true
      end
    end

    return false
  end

  local function Walk(nodes, depth)
    for _, node in ipairs(nodes) do
      if #node.children > 0 then
        -- (a group that lists items starts shut: on a big profile they'd bury the groups. A branch with an item
        -- whose move waits for Sync starts open, so the move shows where it went)
        local holdsItems = node.children[1].isFile
        local startsOpen = (depth < (openLevels or 0) and not holdsItems)
          or TSM.IsUnder(current, node.path)
          or HoldsWaiting(node)
        if not startsOpen then
          collapsed[node.path] = true
        end

        Walk(node.children, depth + 1)
      end
    end
  end

  Walk(tree, 0)
  return collapsed
end
