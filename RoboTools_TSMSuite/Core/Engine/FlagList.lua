--[[
  A flag the player sets on items by hand: a saved list of items, account-wide in the Suite's settings. Equipment
  (Core.EquipmentList) is one.
]]

local _, ns = ...
local Core = ns.Core

local FlagList = {}
Core.FlagList = FlagList

--- Make a list. description = what an error line calls it ("equipment list")
---@param description string
---@return table list
function FlagList.New(description)
  local list = {}
  local getStore -- fn() -> the saved list { [base item string] = true }, or nil
  local listeners = Core.Listeners.New(list, "redrawing after the " .. description .. " changed")

  --- Take where the list is saved from the Suite, once as it loads
  ---@param get fun(): table|nil
  function list.UseStore(get) getStore = get end

  --- Run fn() when the list changes
  ---@param fn fun()
  function list.OnChanged(fn) listeners.Add(fn) end

  local function Changed() listeners.Tell() end

  --- Get the saved list. Asked each time, so a settings reload is picked up
  local function Store()
    local saved = getStore and getStore()
    return type(saved) == "table" and saved or nil
  end

  --- Get an item's key on the list, its base item string, so every variant is on it ("i:9292" for "i:9292::1:12750")
  ---@param itemString string|nil
  ---@return string|nil
  function list.Key(itemString)
    if type(itemString) ~= "string" then
      return nil
    end
    return Core.Item.Key(itemString) or itemString
  end

  ---@param itemString string|nil
  ---@return boolean
  function list.Has(itemString)
    local saved, key = Store(), list.Key(itemString)
    return saved ~= nil and key ~= nil and saved[key] ~= nil
  end

  --- Put an item on the list, and say whether it's new there. quiet = tell nobody: call list.Refresh after the batch
  ---@param itemString string
  ---@param quiet boolean|nil
  ---@return boolean
  function list.Add(itemString, quiet)
    local saved, key = Store(), list.Key(itemString)
    if not saved or not key or saved[key] ~= nil then
      return false
    end

    saved[key] = true
    if not quiet then
      Changed()
    end

    return true
  end

  --- Take an item off the list, and say whether it was on it
  ---@param itemString string
  ---@return boolean
  function list.Remove(itemString)
    local saved, key = Store(), list.Key(itemString)
    if not (saved and key and saved[key] ~= nil) then
      return false
    end

    saved[key] = nil
    Changed()
    return true
  end

  --- Tell everyone the list changed, after a batch of quiet Adds
  function list.Refresh() Changed() end

  --- Get the key of every item on the list, sorted
  ---@return string[]
  function list.Keys()
    local keys = {}
    for key in pairs(Store() or {}) do keys[#keys + 1] = key end
    table.sort(keys)
    return keys
  end

  --- Count the items on the list
  ---@return integer
  function list.Count()
    local count = 0
    for _ in pairs(Store() or {}) do count = count + 1 end
    return count
  end

  return list
end
