-- RT Mat Link: options page (a child of the Suite's page).

local _, ns = ...
local Core, M, S = ns.Core, ns.RTMatLink, ns.Suite
local Options = Core.Options

-- From M:OnEnable (RTMatLink.lua)
function M.CreateOptions()
  local page = Options.NewPage(M, { parent = S.page })
  M.optionsPage = page

  local anchor = page:Text(page.title, "A window on TSM's Crafting window listing your queued crafts.", nil, -8)
  anchor = page:Header(anchor, "How to use it")
  local GOLD = Options.Code("key") -- (a color code: the key words in the lines below show in gold)
  local howTo = page:Text(anchor,
    "- Open a profession with " .. GOLD .. "TSM's Crafting window|r showing (not Blizzard's): RT Mat Link sits " ..
    "next to it.\n" ..
    "- " .. GOLD .. "Click|r a craft: its mats go in your chat box as links.\n" ..
    "- " .. GOLD .. "Shift-click|r: mats for one craft.\n" ..
    "- " .. GOLD .. "< / >|r hides or shows the window.")
  page:TipOver(howTo, "RT Mat Link", "Hover a craft to preview. Long lists split into parts: click again for each. " ..
    "Nothing is sent until you press Enter.")

  anchor = page:Header(howTo, "Shift-click")
  anchor = page:Text(anchor,
    "- " .. GOLD .. "Shift-click|r a line in TSM's crafting queue: mats for the queued amount.\n" ..
    "- " .. GOLD .. "Shift-click|r a recipe, in TSM's Crafting window or the game's: mats for one craft.")
  anchor = page:CheckRow(anchor, "Shift-click links mats instead of the recipe",
    function() return M.LinkMatsOn() end,
    function(on) -- on = nothing saved
      if on then M.db.global.linkMats = nil else M.db.global.linkMats = false end
    end,
    function() end,
    "Off: Shift-click on a recipe links the recipe, like the game does. A queue line always links its mats.",
    "global.linkMats (nothing saved = on)")
  page.linkMatsCheck = anchor.check

  page:Register()
end
