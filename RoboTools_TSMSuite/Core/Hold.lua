-- RoboToolsCore, back end: RT Hold Item. The list of items the player holds: a held item is kept, whatever
-- any flag or group says. The Verdict applies it first (Hold -> Keep, "Held"), RT Bags shows the items first, RT
-- Mail never mails them, RT Tooltip says "Held". The list is the truth; the TSM group DNS only mirrors it so TSM
-- skips held items too (RT Group Picker writes that mirror, as a waiting move like any other).
-- The list is saved account-wide in the Suite's settings (not per TSM profile, so it survives a profile switch and a
-- Quick Setup restore): the Suite offers it here with Hold.UseStore, and nothing in the core reads a module.

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

local Hold = {}
Core.Hold = Hold

local getStore -- fn() -> the saved list { [base item string] = { from = group path or false } }, or nil
local listeners = {}

-- The Suite offers where the list is saved (called once when the Suite loads; the list is read each time, so a
-- profile or settings reload is picked up).
---@param get fun(): table|nil
function Hold.UseStore(get)
  getStore = get
end

-- Whoever shows held items asks to hear when the list changes (RT Bags redraws)
---@param fn fun()
function Hold.OnChanged(fn)
  listeners[#listeners + 1] = fn
end

local function Changed()
  for _, fn in ipairs(listeners) do Core.SafeCall(Hold, "redrawing after the hold list changed", fn) end
end

local function Store()
  local saved = getStore and getStore()
  return type(saved) == "table" and saved or nil
end

-- A held item is held in every variant: its base item string is the key ("i:9292" for "i:9292::1:12750")
---@param itemString string|nil
---@return string|nil
function Hold.Key(itemString)
  if type(itemString) ~= "string" then return nil end
  return TSM.BaseItemString(itemString) or itemString
end

---@param itemString string|nil
---@return boolean
function Hold.IsHeld(itemString)
  local saved, key = Store(), Hold.Key(itemString)
  return saved ~= nil and key ~= nil and saved[key] ~= nil
end

-- Holds an item. `from` = the TSM group it was in (kept so Release can put it back), nil / false for none.
-- Returns true when it wasn't held yet.
---@param itemString string
---@param from string|nil
---@return boolean
function Hold.Add(itemString, from)
  local saved, key = Store(), Hold.Key(itemString)
  if not saved or not key or saved[key] ~= nil then return false end
  saved[key] = { from = from or false }
  Changed()
  return true
end

-- Releases an item. Returns what was saved for it ({ from = the group it was in or false }), or nil when it
-- wasn't held.
---@param itemString string
---@return { from: string|boolean }|nil
function Hold.Remove(itemString)
  local saved, key = Store(), Hold.Key(itemString)
  local record = saved and key and saved[key] or nil
  if not record then return nil end
  saved[key] = nil
  Changed()
  return record
end

-- The group a held item was in when it was held (a TSM path), false for none, nil when it isn't held
---@param itemString string
---@return string|boolean|nil
function Hold.From(itemString)
  local saved, key = Store(), Hold.Key(itemString)
  local record = saved and key and saved[key] or nil
  return record and record.from
end

-- How many items are held
---@return integer
function Hold.Count()
  local count = 0
  for _ in pairs(Store() or {}) do count = count + 1 end
  return count
end

-- Every held item's key, sorted
---@return string[]
function Hold.Keys()
  local keys = {}
  for key in pairs(Store() or {}) do keys[#keys + 1] = key end
  table.sort(keys)
  return keys
end
