-- Craft Links: options page (a child of the Suite's page).

local _, ns = ...
local Core, M, S = ns.Core, ns.CraftLinks, ns.Suite
local Options = Core.Options

local function CreateOptions()
  local page = Options.NewPage(M, { parent = S.page, noSave = true })
  M.optionsPage = page

  local anchor = page:Text(page.title, "A window on TSM's Crafting window listing your queued crafts.")
  anchor = page:Header(anchor, "How to use it")
  anchor = page:Text(anchor,
    "- |cffffd100Click|r a craft: its mats (queued amount) go in your chat box as links.\n" ..
    "- |cffffd100Shift-click|r: mats for one craft.\n" ..
    "- Hover to preview. Long lists split into parts: click again for each.\n" ..
    "- |cffffd100< / >|r on the window hides or shows it. It stays that way.\n" ..
    "|cff999999Nothing is sent until you press Enter.|r", nil, -6)

  page:Register()
end

function M:OnEnable()
  CreateOptions()
  M.EnableWindow()
end
