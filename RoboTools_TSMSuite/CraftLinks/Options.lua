-- Craft Links: options page (a child of the Suite's page).

local _, ns = ...
local Core, M, S = ns.Core, ns.CraftLinks, ns.Suite
local Options = Core.Options

local function CreateOptions()
  local page = Options.NewPage(M, { parent = S.page })
  M.optionsPage = page

  local anchor = page:Text(page.title, "A window on TSM's Crafting window listing your queued crafts.", nil, -8)
  anchor = page:Header(anchor, "How to use it")
  local KEY = Options.Code("key")
  local howTo = page:Text(anchor,
    "- " .. KEY .. "Click|r a craft: its mats go in your chat box as links.\n" ..
    "- " .. KEY .. "Shift-click|r: mats for one craft.\n" ..
    "- " .. KEY .. "< / >|r hides or shows the window.")
  page:TipOver(howTo, "Craft Links", "Hover a craft to preview. Long lists split into parts: click again for each. " ..
    "Nothing is sent until you press Enter.")

  page:Register()
end

function M:OnEnable()
  CreateOptions()
  M.EnableWindow()
end
