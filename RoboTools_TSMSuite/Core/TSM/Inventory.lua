-- RoboToolsCore, back end: what TSM knows you own. Like TSM.lua, it reads TSM's saved data (the keys are in
-- TSM.KEYS); nothing else in the Suite does that.

local _, ns = ...
local Core = ns.Core
local TSM = Core.TSM

-- Every item your characters have, as TSM counted them when each last played: bags, bank, mailbox and
-- auctions, and the warband bank. { [item string] = true }. Empty when TSM's data isn't there.
---@return table<string, boolean>
function TSM.OwnedItems()
  local owned, db = {}, TSM.DB()
  if not db then return owned end
  local function AddAll(quantities)
    if type(quantities) ~= "table" then return end
    for itemString, count in pairs(quantities) do
      if type(itemString) == "string" and type(count) == "number" and count > 0 then owned[itemString] = true end
    end
  end
  AddAll(db[TSM.GlobalKey(TSM.KEYS.warbankQuantity)])
  for key, quantities in pairs(db) do
    -- ("s@<name> - <realm + faction>@internalData@bagQuantity": one table per place, per character)
    local place = type(key) == "string" and key:sub(1, 2) == "s@" and key:match("@(internalData@%a+Quantity)$")
    if place then
      for _, kept in ipairs(TSM.KEYS.characterQuantities) do
        if place == kept then AddAll(quantities) end
      end
    end
  end
  return owned
end
