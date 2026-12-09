-- RoboToolsCore, back end: what operations TSM has applied to a group. Like TSM.lua, it reads TSM's saved data (the
-- keys are in TSM.KEYS); nothing else in the Suite does that. A group's saved operations already include what it
-- takes from the group above (TSM copies them down), so a group "has operations" when any kind lists one.

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

-- Whether a group has any operation of any kind (its own or the ones it takes from above). Base Group ("") counts
-- too. false when it has none; nil when TSM doesn't have the group (a new one still waiting for the reload) or its
-- data isn't there (+ why).
---@param path string
---@param profile string|nil the TSM profile (the active one when left out)
---@return boolean|nil hasOperations, string|nil why
function TSM.GroupHasOperations(path, profile)
  local groups, why = TSM.ProfileTable("groups", profile)
  if not groups then return nil, why end
  local operations = groups[path]
  if type(operations) ~= "table" then return nil, "TSM doesn't have that group yet" end
  for _, kind in ipairs(TSM.OPERATION_KINDS) do
    local names = operations[kind]
    if type(names) == "table" and #names > 0 then return true end
  end
  return false
end

-- Whether a group sets operations of its own, not the ones it takes from the group above (ADR 0018): some kind has
-- override on and at least one operation. This is what a player applies in TSM, so it tells those apart from what
-- Do Not Sell leaves behind (every kind override on, no operation). false when it has none; nil when TSM doesn't have
-- the group yet or its data isn't there.
---@param path string
---@param profile string|nil
---@return boolean|nil hasOwnOperations, string|nil why
function TSM.GroupHasOwnOperations(path, profile)
  local groups, why = TSM.ProfileTable("groups", profile)
  if not groups then return nil, why end
  local operations = groups[path]
  if type(operations) ~= "table" then return nil, "TSM doesn't have that group yet" end
  for _, kind in ipairs(TSM.OPERATION_KINDS) do
    local names = operations[kind]
    if type(names) == "table" and names.override == true and #names > 0 then return true end
  end
  return false
end

-- Whether a group, or any group inside it, has an operation. false = nothing in that whole branch has any (the state
-- Do Not Sell leaves a group in, ADR 0013), so it can sit inside a DNS group without losing anything. nil when TSM
-- doesn't have the group.
---@param path string
---@param profile string|nil
---@return boolean|nil hasOperations, string|nil why
function TSM.BranchHasOperations(path, profile)
  local groups, why = TSM.ProfileTable("groups", profile)
  if not groups then return nil, why end
  if type(groups[path]) ~= "table" then return nil, "TSM doesn't have that group yet" end
  for groupPath in pairs(groups) do
    if type(groupPath) == "string" and (groupPath == path or groupPath:sub(1, #path + 1) == path .. TSM.GROUP_SEPARATOR)
      and TSM.GroupHasOperations(groupPath, profile) then
      return true
    end
  end
  return false
end
