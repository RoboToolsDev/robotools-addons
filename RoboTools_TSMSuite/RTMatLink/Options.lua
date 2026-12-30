--- RT Mat Link: options page

local _, ns = ...
local Core, M, S = ns.Core, ns.RTMatLink, ns.Suite
local Options = Core.Options

--- Save the checkbox
local function SaveLinkMats(isOn)
  -- On is how it starts, so nothing is saved for it
  if isOn then
    M.db.global.linkMats = nil
  else
    M.db.global.linkMats = false
  end
end

--- Build the settings page
function M.CreateOptions()
  local page = Options.NewPage(M, { parent = S.page })
  M.optionsPage = page

  local anchor = page:AddText(page.title, Options.GetDescriptionLine(M), nil, -8)

  -- From the player's TSM theme, so it's read as the page is built
  local keyColor = Options.GetCode("key")
  anchor = page:AddHowToUse(anchor, {
    "Open a profession in " .. keyColor .. "TSM's Crafting window|r.",
    keyColor .. "Shift-click|r a line in TSM's crafting queue: mats for the queued amount.",
    keyColor .. "Shift-click|r a recipe: mats for one craft.",
    "Check the chat box, then press " .. keyColor .. "Enter|r.",
  })

  anchor = page:AddHeader(anchor, "Settings")
  page:AddCheckRow(
    anchor,
    "Shift-click links mats instead of the recipe",
    function() return M.IsLinkMatsOn() end,
    SaveLinkMats,
    function() end,
    { toggles = "Shift-clicking to link mats for an item craft." },
    "global.linkMats (nothing saved = on)"
  )

  page:Register()
end
