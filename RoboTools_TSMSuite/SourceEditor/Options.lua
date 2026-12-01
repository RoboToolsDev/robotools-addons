-- Source Editor: options page (a child of the Suite's page). Keep the player-facing text short.

local _, ns = ...
local Core, M, S = ns.Core, ns.SourceEditor, ns.Suite
local Options = Core.Options

function M.CreateOptions()
  local page = Options.NewPage(M, { parent = S.page, noSave = true })
  M.optionsPage = page
  local anchor = page:Text(page.title, "Write and test TSM custom sources in Python, and manage your uvars.")
  local open = Options.SmallButton(page.panel, "Open Source Editor", 200)
  open:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -10)
  open:SetScript("OnClick", Core.Guard(M, "opening the Source Editor", function() M.Open() end))
  page.openBtn = open
  anchor = page:Header(open, "How to use it")
  page:Text(anchor,
    "- Pick a source (or |cffffd100+ New|r): it opens as Python. Edit, then |cffffd100Run|r.\n" ..
    "- |cffffd100name = value|r lines become uvars (saleratemin -> uvarsaleratemin). The last line is the source.\n" ..
    "- |cffffd100Shift-click|r an item to see every line's value. Branches TSM didn't take are dimmed.\n" ..
    "- |cffffd100Result as|r Gold / Number / Percent: how TSM shows the value.\n" ..
    "- |cffffd100Save & Reload|r writes it to TSM. |cffffd100Undo last save|r puts it back.\n" ..
    "|cff999999Or type /robotools sources.|r", nil, -6)
  page:Register()
end
