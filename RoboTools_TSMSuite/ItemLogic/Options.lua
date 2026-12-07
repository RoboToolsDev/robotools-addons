-- RT Item Flags: options page (a child of the Suite's page).

local _, ns = ...
local Core, M, S = ns.Core, ns.ItemLogic, ns.Suite
local Options = Core.Options

-- The rows for the inferred flags (Core.Verdict.INFERRED): label and hover help, by flag name
local INFERRED_ROWS = {
  rtjunk = { label = "Junk: grey items say Vendor (rtjunk)",
    tip = "On: every grey (Poor quality) item says Vendor in the tooltip, RT Bags and RT Mail, whatever its " ..
      "price. Do Not Sell and Equipment still keep it.\nOff: the RoboTools flags decide, like any other item." },
  rtquestitem = { label = "Quest items are kept (rtquestitem)",
    tip = "On: a quest item is kept, whatever the flags say.\nOff: the flags decide." },
  rtkeys = { label = "Keys are kept (rtkeys)",
    tip = "On: a key (or anything in the keyring) is kept, whatever the flags say.\nOff: the flags decide." },
}

-- From M:OnEnable (ItemLogic.lua)
function M.CreateOptions()
  local page = Options.NewPage(M, { parent = S.page })
  M.optionsPage = page

  local anchor = page:Text(page.title, "Read the logic behind every RoboTools flag, and write your own, in Python.",
    nil, -8)
  local open = Options.SmallButton(page.panel, "Open Flag Editor", 200)
  open:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -10)
  open:SetScript("OnClick", Core.Guard(M, "opening the Flag Editor", function() M.Open() end))
  page.openButton = open
  anchor = page:Header(open, "How to use it")
  local GOLD = Options.Code("key") -- (a color code: the key words in the lines below show in gold)
  local howTo = page:Text(anchor,
    "- Pick a flag on the left. The three RoboTools flags and what they read are read-only.\n" ..
    "- " .. GOLD .. "Shift-click|r an item: every line shows its value. Branches TSM didn't take are dimmed.\n" ..
    "- " .. GOLD .. "Copy to my own|r makes a source of yours with the same logic. Edit it, then " .. GOLD ..
    "Run|r.\n" ..
    "- Or type " .. GOLD .. "/rts flags|r.")
  page:TipOver(howTo, "Flag Editor", "Defaults never change, so every item gets the same verdict " ..
    "everywhere. Your own sources are yours to tune.")

  -- The flags the game's own facts give (Core.Verdict.INFERRED): only on or off, never edited (ADR 0005)
  anchor = page:Header(howTo, "Flags from the game")
  for _, name in ipairs(Core.Verdict.INFERRED) do
    local row = INFERRED_ROWS[name]
    anchor = page:CheckRow(anchor, row.label,
      function() return Core.Verdict.IsOn(name) end,
      function(on) Core.Verdict.SetOn(name, on) end,
      nil, row.tip, "Suite global.inferredFlags." .. name .. " (nothing saved = on)")
  end

  page:Register()
end
