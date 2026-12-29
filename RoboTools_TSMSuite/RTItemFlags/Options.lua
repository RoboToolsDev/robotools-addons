--- RT Item Flags: options page

local _, ns = ...
local Core, M, S = ns.Core, ns.RTItemFlags, ns.Suite
local Options = Core.Options

--- Write the how-to list, with the things to press or type in the player's TSM key color
local function BuildHowToText()
  -- From the player's TSM theme, so it's read as the page is built
  local keyColor = Options.GetCode("key")
  return "- Pick a flag on the left. The three RoboTools flags and what they read are read-only.\n"
    .. "- "
    .. keyColor
    .. "Shift-click|r an item: every line shows its value. Branches TSM didn't take are dimmed.\n"
    .. "- "
    .. keyColor
    .. "Copy to my own|r makes a source of yours with the same logic. Edit it, then "
    .. keyColor
    .. "Run|r.\n"
    .. "- Or type "
    .. keyColor
    .. "/rts flags|r."
end

--- Build the settings page
function M.CreateOptions()
  local page = Options.NewPage(M, { parent = S.page })
  M.optionsPage = page
  local anchor = page:AddText(page.title, M.spec.description, nil, -8)

  local openButton = Options.CreateSmallButton(page.panel, "Open Flag Editor", 200)
  openButton:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -10)
  openButton:SetScript(
    "OnClick",
    Core.Guard(M, "opening the Flag Editor", function() M.Open() end)
  )
  page.openButton = openButton

  anchor = page:AddHeader(openButton, "How to use it")
  local howTo = page:AddText(anchor, BuildHowToText())
  page:AddTextTip(
    howTo,
    nil,
    "Defaults never change, so every item gets the same suggest everywhere. Your own sources are yours to tune."
  )

  page:Register()
end
