-- RoboToolsCore, back end: the lists of TSM group names that modules keep. A module that holds group names in
-- its settings (RT Mail's Do Not Mail list) registers that list here; whoever changes the groups (RT Setup's
-- Apply) asks here which of those names would be left without a group, and never learns which module keeps
-- them. A module never reads another module's settings: this is where one offers and the other asks.

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

local GroupRefs = {}
Core.GroupRefs = GroupRefs

local registered = {} -- in the order they registered: { label = what to call the list, get = fn giving its names }

-- A module offers the group names it keeps.
-- label = the list as a player knows it ("Do Not Mail (RT Mail)"); get() = its names right now ({ "Name", ... }).
---@param label string
---@param get fun(): string[]
function GroupRefs.Register(label, get)
  for _, entry in ipairs(registered) do
    if entry.label == label then entry.get = get return end
  end
  registered[#registered + 1] = { label = label, get = get }
end

-- Every group's and subgroup's own name in a set of group paths ("Farming`DNS" -> Farming, DNS): { [name] = true }
---@param paths string[]
---@return table<string, boolean>
function GroupRefs.NameSet(paths)
  local known = {}
  for _, path in ipairs(paths or {}) do
    for _, level in ipairs(TSM.PlainLevels(path)) do known[level] = true end
  end
  return known
end

-- The names a list holds that no group in these paths is called, as { "Name", ... } (the list's own order)
---@param names string[]
---@param paths string[]
---@return string[]
function GroupRefs.MissingNames(names, paths)
  local known, missing = GroupRefs.NameSet(paths), {}
  for _, name in ipairs(names or {}) do
    if not known[name] then missing[#missing + 1] = name end
  end
  return missing
end

-- Which registered lists hold names that none of these group paths has: { { label = ..., names = { ... } }, ... },
-- only the lists that would lose a name. Nothing at all while there are no paths (no groups loaded yet says
-- nothing about what would be missing).
---@param paths string[]
---@return table[]
function GroupRefs.Missing(paths)
  local found = {}
  if #(paths or {}) == 0 then return found end
  for _, entry in ipairs(registered) do
    local names = GroupRefs.MissingNames(entry.get() or {}, paths)
    if #names > 0 then found[#found + 1] = { label = entry.label, names = names } end
  end
  return found
end
