-- RT Group Picker: options page (a child of the Suite's page). Keep the text players read short

local _, ns = ...
local Core, M, S = ns.Core, ns.RTGroupPicker, ns.Suite
local Options = Core.Options

-- One bullet each
local HOW_TO_USE = {
  "Click Groups on the top left of your bags to open the Group Picker.",
  "Drag and drop Items from your bags onto Groups.",
  "Right-click a Group or Item to see more options (Create new Group, Rename, Delete, Mark for Do Not Sell, "
    .. "Hide/Show in bags, etc.)",
  "When TSM and RT are out of Sync, a button will appear at the bottom of the Group Picker or Bags window to Sync. "
    .. "The UI will reload when you Sync.",
}

--- Build the settings page (M:OnEnable calls this)
function M.CreateOptions()
  local page = Options.NewPage(M, { parent = S.page })
  M.optionsPage = page

  local anchor = page:Text(page.title, Options.ModuleLine(M), nil, -8)
  local howToUse = page:HowToUse(anchor, HOW_TO_USE)
  page:Text(howToUse, "Reload before renaming or deleting groups in /tsm.", "header", -10)
  page:Register()
end
