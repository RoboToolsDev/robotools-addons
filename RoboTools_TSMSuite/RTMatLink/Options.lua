-- RT Mat Link: options page (a child of the Suite's page).

local _, ns = ...
local Core, M, S = ns.Core, ns.RTMatLink, ns.Suite
local Options = Core.Options

--- From M:OnEnable (RTMatLink.lua)
function M.CreateOptions()
  local page = Options.NewPage(M, { parent = S.page })
  M.optionsPage = page

  local anchor = page:Text(page.title, Options.ModuleLine(M), nil, -8)
  -- (a color code from the player's TSM theme, read as the page is built: the key words below show in gold)
  local GOLD = Options.Code("key")
  anchor = page:HowToUse(anchor, {
    "Open a profession in " .. GOLD .. "TSM's Crafting window|r.",
    GOLD .. "Shift-click|r a line in TSM's crafting queue: mats for the queued amount.",
    GOLD .. "Shift-click|r a recipe: mats for one craft.",
    "Check the chat box, then press " .. GOLD .. "Enter|r.",
  })

  -- (its own section, out of the how-to; the tip flips with the box)
  anchor = page:Header(anchor, "Settings")
  page:CheckRow(
    anchor,
    "Shift-click links mats instead of the recipe",
    function()
      return M.LinkMatsOn()
    end,
    function(on) -- on = nothing saved
      if on then
        M.db.global.linkMats = nil
      else
        M.db.global.linkMats = false
      end
    end,
    function() end,
    { toggles = "Shift-clicking to link mats for an item craft." },
    "global.linkMats (nothing saved = on)"
  )

  page:Register()
end
