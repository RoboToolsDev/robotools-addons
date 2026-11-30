-- Group Picker: options page (a child of the Suite's page). Nothing to set; it explains how it works.

local _, ns = ...
local Core, M, S = ns.Core, ns.GroupPicker, ns.Suite
local Options = Core.Options

function M.CreateOptions()
  local page = Options.NewPage(M, { parent = S.page, noSave = true })
  M.optionsPage = page

  local anchor = page:Text(page.title, "Put items in TSM groups straight from your bags, no /tsm needed.")
  anchor = page:Header(anchor, "How to use it")
  anchor = page:Text(anchor, "Hold Alt over an item in your bags or bank: its tooltip shows only the item's TSM " ..
    "group. Let go of Alt for the normal tooltip.\nAlt+right-click the item: your TSM group tree opens next to it, " ..
    "with its group checked. Click a group to move it there (the arrows open groups, the search box finds one), " ..
    "or Ungroup to take it out. Esc or a click elsewhere closes it.\nPlain right-click still uses, sells or " ..
    "attaches the item like normal.")
  anchor = page:Header(anchor, "Reload")
  anchor = page:Text(anchor, "TSM only reads group changes when it loads, so moves take effect after a reload. " ..
    "A small bar counts the moves waiting: Confirm & Reload applies them, Cancel moves puts every item back " ..
    "where it was (no reload needed). Drag the bar to move it. After the reload, one " ..
    "chat line says what TSM picked up.\nUntil then TSM still uses the old groups for mailing and posting. Reload " ..
    "before renaming or deleting groups in /tsm.")
  page:Register()
end
