-- Craft Links: options page (a child of the Suite's page).

local _, ns = ...
local Core, M, S = ns.Core, ns.CraftLinks, ns.Suite
local Options = Core.Options

-- From M:OnEnable (CraftLinks.lua)
function M.CreateOptions()
  local page = Options.NewPage(M, { parent = S.page })
  M.optionsPage = page

  local anchor = page:Text(page.title, "A window on TSM's Crafting window listing your queued crafts.", nil, -8)
  anchor = page:Header(anchor, "How to use it")
  local GOLD = Options.Code("key") -- (a color code: the key words in the lines below show in gold)
  local howTo = page:Text(anchor,
    "- Open a profession with " .. GOLD .. "TSM's Crafting window|r showing (not Blizzard's): Craft Links sits " ..
    "next to it.\n" ..
    "- " .. GOLD .. "Click|r a craft: its mats go in your chat box as links.\n" ..
    "- " .. GOLD .. "Shift-click|r: mats for one craft.\n" ..
    "- " .. GOLD .. "< / >|r hides or shows the window.")
  page:TipOver(howTo, "Craft Links", "Hover a craft to preview. Long lists split into parts: click again for each. " ..
    "Nothing is sent until you press Enter.")

  page:Register()
end

-- Opens this page (the side window's gear)
function M.OpenOptions()
  if M.optionsPage then M.optionsPage:Open() end
end
