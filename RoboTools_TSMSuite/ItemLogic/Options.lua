-- Item Logic Editor: options page (a child of the Suite's page).

local _, ns = ...
local Core, M, S = ns.Core, ns.ItemLogic, ns.Suite
local Options = Core.Options

-- From M:OnEnable (ItemLogic.lua)
function M.CreateOptions()
  local page = Options.NewPage(M, { parent = S.page })
  M.optionsPage = page

  local anchor = page:Text(page.title, "Read the logic behind every RoboTools flag, and write your own, in Python.",
    nil, -8)
  local open = Options.SmallButton(page.panel, "Open Item Logic Editor", 200)
  open:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -10)
  open:SetScript("OnClick", Core.Guard(M, "opening the Item Logic Editor", function() M.Open() end))
  page.openButton = open
  anchor = page:Header(open, "How to use it")
  local GOLD = Options.Code("key") -- (a color code: the key words in the lines below show in gold)
  local howTo = page:Text(anchor,
    "- Pick a flag on the left. The three RoboTools flags and what they read are read-only.\n" ..
    "- " .. GOLD .. "Shift-click|r an item: every line shows its value. Branches TSM didn't take are dimmed.\n" ..
    "- " .. GOLD .. "Copy to my own|r makes a source of yours with the same logic. Edit it, then " .. GOLD ..
    "Run|r.\n" ..
    "- Or type " .. GOLD .. "/robotools logic|r.")
  page:TipOver(howTo, "Item Logic Editor", "Defaults never change, so every item gets the same verdict " ..
    "everywhere. Your own sources are yours to tune.")

  page:Register()
end
