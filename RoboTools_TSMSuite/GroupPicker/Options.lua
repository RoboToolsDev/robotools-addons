-- Group Picker: options page (a child of the Suite's page). Nothing to set; it explains how it works.
-- Keep the player-facing text short.

local _, ns = ...
local Core, M, S = ns.Core, ns.GroupPicker, ns.Suite
local Options = Core.Options

function M.CreateOptions()
  local page = Options.NewPage(M, { parent = S.page, noSave = true })
  M.optionsPage = page

  local anchor = page:Text(page.title, "Put items in TSM groups straight from your bags.")
  anchor = page:Header(anchor, "How to use it")
  anchor = page:Text(anchor,
    "- |cffffd100Alt|r over a bag or bank item: shows its TSM group.\n" ..
    "- |cffffd100Alt+right-click|r: pick a group (search, or use the arrows). Ungroup takes it out.\n" ..
    "- Plain right-click works as normal.", nil, -6)
  anchor = page:Header(anchor, "Applying moves")
  anchor = page:Text(anchor,
    "TSM reads group changes when it loads. The moves bar has:\n" ..
    "- |cffffd100Confirm & Reload|r: apply them.\n" ..
    "- |cffffd100Cancel moves|r: put everything back.\n" ..
    "|cff999999Reload before renaming or deleting groups in /tsm.|r", nil, -6)
  page:Register()
end
