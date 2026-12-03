-- Group Picker: options page (a child of the Suite's page). Nothing to set; it explains how it works.
-- Keep the player-facing text short.

local _, ns = ...
local Core, M, S = ns.Core, ns.GroupPicker, ns.Suite
local Options = Core.Options

function M.CreateOptions()
  local page = Options.NewPage(M, { parent = S.page })
  M.optionsPage = page

  local anchor = page:Text(page.title, "Put items in TSM groups straight from your bags.", nil, -8)
  anchor = page:Header(anchor, "How to use it")
  local GOLD = Options.Code("key") -- (a color code: the key words in the lines below show in gold)
  anchor = page:Text(anchor,
    "- " .. GOLD .. M.KEYS_TEXT .. "|r over a bag or bank item: its TSM group.\n" ..
    "- " .. GOLD .. M.KEYS_TEXT .. "+right-click|r: pick a group. Ungroup takes it out.")
  anchor = page:Text(anchor, "Reload before renaming or deleting groups in /tsm.", "GameFontNormal", -10)
  page:Register()
end

-- Opens this page (the picker's gear)
function M.OpenOptions()
  if M.optionsPage then M.optionsPage:Open() end
end
