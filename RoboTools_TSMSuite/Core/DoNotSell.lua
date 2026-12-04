-- RoboToolsCore, back end: the DNS flag (Do Not Sell). The list of items the player keeps: a DNS item is kept,
-- whatever any flag or group says. The Verdict applies it first (DNS -> Keep), RT Bags shows the items in the DNS
-- box, RT Mail never mails them, RT Tooltip says "DNS". The list is the truth; the TSM group DNS only mirrors it so
-- TSM skips these items too (RT Group Picker writes that mirror as a waiting move, and reads the group back into
-- the list at login). DNS is the one name an RT flag shares with a TSM group.
-- The list is saved account-wide in the Suite's settings (not per TSM profile, so it survives a profile switch and a
-- Quick Setup restore): the Suite offers it here with DoNotSell.UseStore, and nothing in the core reads a module.

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

local DoNotSell = {}
Core.DoNotSell = DoNotSell

local getStore -- fn() -> the saved list { [base item string] = true }, or nil
local listeners = {}

-- The Suite offers where the list is saved (called once when the Suite loads; the list is read each time, so a
-- profile or settings reload is picked up).
---@param get fun(): table|nil
function DoNotSell.UseStore(get)
  getStore = get
end

-- Whoever shows DNS items asks to hear when the list changes (RT Bags redraws)
---@param fn fun()
function DoNotSell.OnChanged(fn)
  listeners[#listeners + 1] = fn
end

local function Changed()
  for _, fn in ipairs(listeners) do Core.SafeCall(DoNotSell, "redrawing after the DNS list changed", fn) end
end

local function Store()
  local saved = getStore and getStore()
  return type(saved) == "table" and saved or nil
end

-- An item is DNS in every variant: its base item string is the key ("i:9292" for "i:9292::1:12750")
---@param itemString string|nil
---@return string|nil
function DoNotSell.Key(itemString)
  if type(itemString) ~= "string" then return nil end
  return TSM.BaseItemString(itemString) or itemString
end

---@param itemString string|nil
---@return boolean
function DoNotSell.IsDNS(itemString)
  local saved, key = Store(), DoNotSell.Key(itemString)
  return saved ~= nil and key ~= nil and saved[key] ~= nil
end

-- Puts an item on the list. `quiet` = don't tell the windows (a batch: the caller asks for one redraw with
-- DoNotSell.Refresh). Returns true when it wasn't on the list yet.
---@param itemString string
---@param quiet boolean|nil
---@return boolean
function DoNotSell.Add(itemString, quiet)
  local saved, key = Store(), DoNotSell.Key(itemString)
  if not saved or not key or saved[key] ~= nil then return false end
  saved[key] = true
  if not quiet then Changed() end
  return true
end

-- Takes an item off the list. Returns true when it was on it.
---@param itemString string
---@return boolean
function DoNotSell.Remove(itemString)
  local saved, key = Store(), DoNotSell.Key(itemString)
  if not (saved and key and saved[key] ~= nil) then return false end
  saved[key] = nil
  Changed()
  return true
end

-- The windows redraw (after a batch of quiet Adds)
function DoNotSell.Refresh()
  Changed()
end

-- How many items are on the list
---@return integer
function DoNotSell.Count()
  local count = 0
  for _ in pairs(Store() or {}) do count = count + 1 end
  return count
end
