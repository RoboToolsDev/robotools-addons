-- RT Group Picker: options page (a child of the Suite's page). It explains how it works. Keep the player-facing
-- text short.

local _, ns = ...
local Core, M, S = ns.Core, ns.RTGroupPicker, ns.Suite
local Options = Core.Options

function M.CreateOptions()
  local page = Options.NewPage(M, { parent = S.page })
  M.optionsPage = page

  local anchor = page:Text(page.title, "Put items in TSM groups straight from your bags.", nil, -8)
  anchor = page:Header(anchor, "How to use it")
  local GOLD = Options.Code("key") -- (a color code: the key words in the lines below show in gold)
  local howToUse = page:Text(anchor, "- " .. GOLD .. "Drag|r an item from your bags onto a group in the panel.\n" ..
    "- Or " .. GOLD .. M.CLICK_KEYS_TEXT .. "|r an item: pick a group. Ungroup takes it out.\n" ..
    "- " .. GOLD .. M.REMOVE_KEYS_TEXT .. "|r an item: takes it out of its group (back to its item group if " ..
    "you added them, else ungrouped). It waits for the reload like any move.")
  anchor = page:Text(howToUse, "Reload before renaming or deleting groups in /tsm.", "header", -10)
  page:Register()
end
