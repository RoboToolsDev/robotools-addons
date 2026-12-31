--[[
  A flag the player sets on items by hand: a saved list of items, account-wide in the Suite's settings. Equipment
  (Core.EquipmentList) is one.
]]

local _, ns = ...
local Core = ns.Core

local FlagList = {}
Core.FlagList = FlagList

--- Get an item's key on a list, its base item string, so every variant is on it ("i:9292" for "i:9292::1:12750")
---@param itemString string|nil
---@return string|nil
local function GetListKey(itemString)
  if type(itemString) ~= "string" then
    return nil
  end
  return Core.Item.GetKey(itemString) or itemString
end

--- Give a list its questions: is an item on it, which are, and how many
local function AddQueries(list, findSaved)
  ---@param itemString string|nil
  ---@return boolean
  function list.Has(itemString)
    local saved, key = findSaved(), list.GetKey(itemString)
    return saved ~= nil and key ~= nil and saved[key] ~= nil
  end

  --- Get the key of every item on the list, sorted
  ---@return string[]
  function list.GetKeys()
    local keys = {}
    for key in pairs(findSaved() or {}) do keys[#keys + 1] = key end
    table.sort(keys)
    return keys
  end

  --- Count the items on the list
  ---@return integer
  function list.Count()
    local count = 0
    for _ in pairs(findSaved() or {}) do count = count + 1 end
    return count
  end
end

--- Give a list its changes. tellChanged() tells whoever listens
local function AddChanges(list, findSaved, tellChanged)
  --- Put an item on the list, and say whether it's new there. isQuiet = tell nobody: call list.Refresh after the batch
  ---@param itemString string
  ---@param isQuiet boolean|nil
  ---@return boolean
  function list.Add(itemString, isQuiet)
    local saved, key = findSaved(), list.GetKey(itemString)
    if not saved or not key or saved[key] ~= nil then
      return false
    end

    saved[key] = true
    if not isQuiet then
      tellChanged()
    end

    return true
  end

  --- Take an item off the list, and say whether it was on it
  ---@param itemString string
  ---@return boolean
  function list.Remove(itemString)
    local saved, key = findSaved(), list.GetKey(itemString)
    if not (saved and key and saved[key] ~= nil) then
      return false
    end

    saved[key] = nil
    tellChanged()
    return true
  end

  --- Tell everyone the list changed, after a batch of quiet Adds
  function list.Refresh() tellChanged() end
end

--- Create a list. description = what an error line calls it ("equipment list")
---@param description string
---@return table list
function FlagList.NewList(description)
  local list = {}
  local getStore -- callback() -> the saved list { [base item string] = true }, or nil
  local listeners = Core.Listeners.NewList(list, "redrawing after the " .. description .. " changed")

  --- Take where the list is saved from the Suite, once as it loads
  ---@param callback fun(): table|nil
  function list.UseStore(callback) getStore = callback end

  --- Run callback() when the list changes
  ---@param callback fun()
  function list.OnChanged(callback) listeners.Add(callback) end

  --- Find the saved list. Asked each time, so a settings reload is picked up
  local function FindSaved()
    local saved = getStore and getStore()
    if type(saved) ~= "table" then
      return nil
    end
    return saved
  end

  local function TellChanged() listeners.Tell() end

  list.GetKey = GetListKey
  AddQueries(list, FindSaved)
  AddChanges(list, FindSaved, TellChanged)
  return list
end
