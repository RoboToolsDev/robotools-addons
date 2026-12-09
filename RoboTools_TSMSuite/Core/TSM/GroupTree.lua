-- RoboToolsCore, back end: TSM's groups as a tree, the part of Core/TSM/Groups.lua that lists them (nodes for
-- anything that draws or walks the groups; UI.GroupTree draws it). Split out of Groups.lua to keep both files short.

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

-- ============================================================================
-- The group tree: TSM's groups as nodes, for anything that lists them (UI.GroupTree draws it)
-- ============================================================================

-- "Sell > Mats" from "Sell`Mats"
---@param path string
---@return string
function TSM.FormatGroup(path)
  return table.concat(TSM.PlainLevels(path), " > ")
end

-- { name, level, path, children = { ... } } nodes for every group, in the order of ADR 0020 at every level (the
-- numbered ones by number, then the rest a-z); name = its plain name, level = its name as TSM has it (numbered).
-- paths = the paths to build it from (the Suite's folders, Core.FS.FolderPaths); left out, TSM's groups.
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
  -- The node for a path, made (with the nodes above it) the first time it's asked for
  local function Node(path)
    if byPath[path] then return byPath[path] end
    local levels = TSM.GroupLevels(path)
    local node = { name = Core.Order.PlainName(levels[#levels] or path), level = levels[#levels] or path, path = path,
      children = {} }
    byPath[path] = node
    local parentPath = #levels > 1 and table.concat(levels, TSM.GROUP_SEPARATOR, 1, #levels - 1) or nil
    local parent = parentPath and Node(parentPath) or root
    parent.children[#parent.children + 1] = node
    return node
  end
  for _, path in ipairs(paths) do Node(path) end
  local function Sort(node)
    table.sort(node.children, function(a, b) return Core.Order.Compare(a.level, b.level) end)
    for _, child in ipairs(node.children) do Sort(child) end
  end
  Sort(root)
  return root.children
end

-- The node at a path in a TSM.GroupTree (its subgroups under it), or nil when there's no such group
---@param tree table[] from TSM.GroupTree
---@param path string
---@return table|nil
function TSM.GroupNode(tree, path)
  for _, node in ipairs(tree) do
    if node.path == path then return node end
    if TSM.GroupContains(node, path) then return TSM.GroupNode(node.children, path) end
  end
  return nil
end

-- true when path is node's own group or one of its subgroups
---@param node table a TSM.GroupTree node
---@param path string|nil
---@return boolean
function TSM.GroupContains(node, path)
  return path ~= nil and (path == node.path or path:sub(1, #node.path + 1) == node.path .. TSM.GROUP_SEPARATOR)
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
        if not collapsed[node.path] then Walk(node.children, depth + 1) end
      end
    end
  end
  Walk(tree, 0)
  return rows
end

-- Groups that start collapsed: every one with subgroups, except the branch holding `current` and the top
-- `openLevels` levels (2 = the top-level groups and their subgroups start open; default 0)
---@param tree table[] from TSM.GroupTree
---@param current string|nil a group path
---@param openLevels number|nil
---@return table<string, boolean>
function TSM.CollapsedGroups(tree, current, openLevels)
  local collapsed = {}
  local function Walk(nodes, depth)
    for _, node in ipairs(nodes) do
      if #node.children > 0 then
        local startsOpen = depth < (openLevels or 0) or TSM.GroupContains(node, current)
        if not startsOpen then collapsed[node.path] = true end
        Walk(node.children, depth + 1)
      end
    end
  end
  Walk(tree, 0)
  return collapsed
end
