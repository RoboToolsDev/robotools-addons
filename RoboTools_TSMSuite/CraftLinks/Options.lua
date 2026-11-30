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
    "|cff999999Nothing is sent until you press Enter.|r", nil, -6)

  anchor = page:Header(anchor, "Window")
  anchor = page:CheckRow(anchor, "Start collapsed (same as the < / > button on the window)",
    function() return M.db.global.collapsed end,
    function(v) M.db.global.collapsed = v end,
    M.Layout)
  anchor = page:Note(anchor, "/robotools collapse toggles it while the Crafting window is open.")

  page:Register()
end

function M:OnEnable()
  CreateOptions()
  M.EnableWindow()
end
