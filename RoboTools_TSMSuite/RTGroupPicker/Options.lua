-- RT Group Picker: options page (a child of the Suite's page). It explains how it works. Keep the player-facing
-- text short.

local _, ns = ...
local Core, M, S = ns.Core, ns.RTGroupPicker, ns.Suite
local Options = Core.Options

function M.CreateOptions()
  local page = Options.NewPage(M, { parent = S.page })
  M.optionsPage = page

  local anchor = page:Text(page.title, "Your TSM groups beside your bags, like a file browser.", nil, -8)
  anchor = page:Header(anchor, "How to use it")
  local GOLD = Options.Code("key") -- (a color code: the key words in the lines below show in gold)
  local howToUse = page:Text(anchor,
    "- Click " .. GOLD .. "Groups|r on your bags to open it. The items you own show inside their groups.\n" ..
    "- " .. GOLD .. "Drag|r an item from your bags onto a group, or an item or group onto another group, " ..
    "to move it.\n" ..
    "- " .. GOLD .. "Right-click|r a group: New subgroup, Rename, Delete, Do Not Sell, Show or Hide in bags, " ..
    "Properties. Right-click an item: Equipment, Take out of group, Properties. Right-click the empty room " ..
    "for a new group.\n" ..
    "- Every change waits for " .. GOLD .. "Resync and reload|r. The small arrow is gray while a change " ..
    "waits. Closing your bags cancels what is waiting.\n" ..
    "- " .. GOLD .. "Do Not Sell|r on a group keeps everything in it. An item you can't sell or move is " ..
    "always Do Not Sell.")
  anchor = page:Text(howToUse, "Reload before renaming or deleting groups in /tsm.", "header", -10)
  page:Register()
end
