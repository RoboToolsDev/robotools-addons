-- RoboToolsCore, back end: a per-item flag the player sets by hand. The list of items on it is the truth, saved
-- account-wide in the Suite's settings (the Suite offers where, with list.UseStore; the list is read each time, so
-- a profile or settings reload is picked up). Do Not Sell (Core.DoNotSell) and Equipment (Core.EquipmentList) are two
-- of them; the Flags registry later builds on the same shape.

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

local FlagList = {}
Core.FlagList = FlagList

-- A new list. description = what an error or a log line calls it ("DNS list").
---@param description string
---@return table list
function FlagList.New(description)
  local list = {}
  local getStore -- fn() -> the saved list { [base item string] = true }, or nil
  local listeners = {}

  -- The Suite offers where the list is saved (called once when the Suite loads)
  ---@param get fun(): table|nil
  function list.UseStore(get)
    getStore = get
  end

  -- Whoever shows these items asks to hear when the list changes (RT Bags redraws)
  ---@param fn fun()
  function list.OnChanged(fn)
    listeners[#listeners + 1] = fn
  end

  local function Changed()
    for _, fn in ipairs(listeners) do Core.SafeCall(list, "redrawing after the " .. description .. " changed", fn) end
  end

  local function Store()
    local saved = getStore and getStore()
    return type(saved) == "table" and saved or nil
  end

  -- An item is on the list in every variant: its base item string is the key ("i:9292" for "i:9292::1:12750")
  ---@param itemString string|nil
  ---@return string|nil
  function list.Key(itemString)
    if type(itemString) ~= "string" then return nil end
    return Core.Item.Key(itemString) or itemString -- (the item's one key, ADR 0012)
  end

  ---@param itemString string|nil
  ---@return boolean
  function list.Has(itemString)
    local saved, key = Store(), list.Key(itemString)
    return saved ~= nil and key ~= nil and saved[key] ~= nil
  end

  -- Puts an item on the list. `quiet` = don't tell the windows (a batch: the caller asks for one redraw with
  -- list.Refresh). Returns true when it wasn't on the list yet.
  ---@param itemString string
  ---@param quiet boolean|nil
  ---@return boolean
  function list.Add(itemString, quiet)
    local saved, key = Store(), list.Key(itemString)
    if not saved or not key or saved[key] ~= nil then return false end
    saved[key] = true
    if not quiet then Changed() end
    return true
  end

  -- Takes an item off the list. Returns true when it was on it.
  ---@param itemString string
  ---@return boolean
  function list.Remove(itemString)
    local saved, key = Store(), list.Key(itemString)
    if not (saved and key and saved[key] ~= nil) then return false end
    saved[key] = nil
    Changed()
    return true
  end

  -- The windows redraw (after a batch of quiet Adds)
  function list.Refresh()
    Changed()
  end

  -- Every item on the list (its key), sorted
  ---@return string[]
  function list.Keys()
    local keys = {}
    for key in pairs(Store() or {}) do keys[#keys + 1] = key end
    table.sort(keys)
    return keys
  end

  -- How many items are on the list
  ---@return integer
  function list.Count()
    local count = 0
    for _ in pairs(Store() or {}) do count = count + 1 end
    return count
  end

  return list
end
