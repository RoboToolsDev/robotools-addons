--- RT Item Flags: options page

local _, ns = ...
local Core, M, S = ns.Core, ns.RTItemFlags, ns.Suite
local Options = Core.Options

--- Build the settings page
function M.CreateOptions()
  local page = Options.NewPage(M, { parent = S.page })
  M.optionsPage = page

  local anchor = page:AddText(page.title, M.spec.description, nil, -8)

  local open = Options.CreateSmallButton(page.panel, "Open Flag Editor", 200)
  open:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -10)
  open:SetScript(
    "OnClick",
    Core.Guard(M, "opening the Flag Editor", function() M.Open() end)
  )
  page.openButton = open
  anchor = page:AddHeader(open, "How to use it")

  -- From the player's TSM theme, so it's read as the page is built
  local GOLD = Options.GetCode("key")
  local howTo = page:AddText(
    anchor,
    "- Pick a flag on the left. The three RoboTools flags and what they read are read-only.\n"
      .. "- "
      .. GOLD
      .. "Shift-click|r an item: every line shows its value. Branches TSM didn't take are dimmed.\n"
      .. "- "
      .. GOLD
      .. "Copy to my own|r makes a source of yours with the same logic. Edit it, then "
      .. GOLD
      .. "Run|r.\n"
      .. "- Or type "
      .. GOLD
      .. "/rts flags|r."
  )
  page:AddTextTip(
    howTo,
    nil,
    "Defaults never change, so every item gets the same suggest " .. "everywhere. Your own sources are yours to tune."
  )

  page:Register()
end
