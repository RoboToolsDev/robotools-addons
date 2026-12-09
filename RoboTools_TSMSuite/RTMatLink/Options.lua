-- RT Mat Link: options page (a child of the Suite's page).

local _, ns = ...
local Core, M, S = ns.Core, ns.RTMatLink, ns.Suite
local Options = Core.Options

-- From M:OnEnable (RTMatLink.lua)
function M.CreateOptions()
  local page = Options.NewPage(M, { parent = S.page })
  M.optionsPage = page

  local anchor = page:Text(page.title, "Shift-click a craft line to put its mats in your chat box.", nil, -8)
  anchor = page:Header(anchor, "How to use it")
  local GOLD = Options.Code("key") -- (a color code: the key words in the lines below show in gold)
  local howTo = page:Text(anchor,
    "- Open a profession in " .. GOLD .. "TSM's Crafting window|r.\n" ..
    "- " .. GOLD .. "Shift-click|r a line in TSM's crafting queue: mats for the queued amount.\n" ..
    "- " .. GOLD .. "Shift-click|r a recipe: mats for one craft.\n" ..
    "- Check the chat box, then press " .. GOLD .. "Enter|r.")
  page:TipOver(howTo, "RT Mat Link", "The recipe's link goes first, so others can see you craft it. Then the " ..
    "mats, as item links with counts, on the channel your chat box is set to. Long lists split into parts: " ..
    "Shift-click again for each. Nothing is sent until you press Enter.")

  anchor = page:CheckRow(howTo, "Shift-click links mats instead of the recipe",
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
