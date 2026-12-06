-- RT Group Picker: options page (a child of the Suite's page). It explains how it works. Keep the player-facing
-- text short.

local _, ns = ...
local Core, M, S = ns.Core, ns.RTGroupPicker, ns.Suite
local Options = Core.Options

function M.CreateOptions()
  local page = Options.NewPage(M, { parent = S.page })
  M.optionsPage = page

  local anchor = page:Text(page.title, "Your folders beside your bags, like a file browser.", nil, -8)
  anchor = page:Header(anchor, "How to use it")
  local GOLD = Options.Code("key") -- (a color code: the key words in the lines below show in gold)
  local howToUse = page:Text(anchor, "- " .. GOLD .. "Drag|r an item from your bags onto a folder to move it.\n" ..
    "- " .. GOLD .. "Drag|r a folder onto another to move it inside.\n" ..
    "- " .. GOLD .. "Right-click|r a folder: New folder, Rename, Delete, Do Not Sell. Right-click the empty " ..
    "room under the folders for a new one at the top.\n" ..
    "- A folder is an RT folder (RoboTools only) or a TSM group (marked TSM: its changes wait for Confirm & Reload).")
  anchor = page:Text(howToUse, "Reload before renaming or deleting groups in /tsm.", "header", -10)
  page:Register()
end
