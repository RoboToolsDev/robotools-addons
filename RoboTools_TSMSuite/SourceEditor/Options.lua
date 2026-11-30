-- Source Editor: options page (a child of the Suite's page). Keep the player-facing text short.

local _, ns = ...
local Core, M, S = ns.Core, ns.SourceEditor, ns.Suite
local Options = Core.Options

function M.CreateOptions()
  local page = Options.NewPage(M, { parent = S.page, noSave = true })
  M.optionsPage = page
  local anchor = page:Text(page.title, "Read any TSM custom source as Python, see each part's value for an item, " ..
    "and tune your uvars.")
  local open = Options.SmallButton(page.panel, "Open Source Editor", 200)
  open:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -10)
  open:SetScript("OnClick", Core.Guard(M, "opening the Source Editor", function() M.Open() end))
  page.openBtn = open
  anchor = page:Header(open, "How to use it")
  page:Text(anchor,
    "- Pick a source on the left. |cffffd100Shift-click|r an item (or drop one on the slot) to see every line's value.\n" ..
    "- Branches TSM didn't take are dimmed.\n" ..
    "- |cffffd100uvars|r: change values, then Save & Reload. Unsaved values already show in the source view.\n" ..
    "|cff999999Or type /robotools sources.|r", nil, -6)
  page:Register()
end
