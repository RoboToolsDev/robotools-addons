-- TSM Bags: options page (a child of the Suite's page). Keep the player-facing text short.

local _, ns = ...
local Core, M, S = ns.Core, ns.TSMBags, ns.Suite
local Options = Core.Options

function M.CreateOptions()
  local page = Options.NewPage(M, { parent = S.page, noSave = true })
  M.optionsPage = page

  local anchor = page:Text(page.title, "Your bags in sections by what TSM says to do with each item.")
  local status = page:Text(anchor, "", "GameFontNormal", -8)
  page.status = status
  page:Loader(function()
    local other = M.otherAddon or M.OtherBagAddon()
    status:SetText(other and ("|cffff6060%s is on, so TSM Bags stays out of the way. Turn %s off to use it.|r")
      :format(other, other) or "")
  end)

  anchor = page:Header(status, "How to use it")
  anchor = page:Text(anchor,
    "- |cffffd100B|r opens it, like your normal bags.\n" ..
    "- Sections: AH, Disenchant, Vendor (from your TSM flag sources), Other, then DNS / Ungrouped.\n" ..
    "- |cffffd100Search|r darkens everything else. |cffffd100Sort|r orders each section by item type.\n" ..
    "- Drop an item on |cffffd100N free|r to put it in a free slot.\n" ..
    "|cff999999Items never move in your real bags.|r", nil, -6)

  -- Sorting (saves right away, like the rest of this page)
  anchor = page:Header(anchor, "Sort")
  local labels = {}
  for i, mode in ipairs(M.SORT_MODES) do labels[i] = M.SORT_LABELS[mode] end
  local dd, update, ddX
  local function PickSort(label)
    Core.SafeCall(M, "saving when your bags sort", function()
      for mode, text in pairs(M.SORT_LABELS) do
        if text == label then M.db.global.autoSort = mode end
      end
      update()
    end)
  end
  dd, update, ddX = Options.ProfileDropdown(page.panel, 260, "",
    function() return labels end,
    function(label) return M.SORT_LABELS[M.db.global.autoSort] == label end,
    PickSort)
  dd:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", ddX, -8)
  page.sortDropdown, page.PickSort = dd, PickSort
  page:Loader(update)
  local note = page:Note(anchor, "")
  note:ClearAllPoints()
  note:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -44)
  note:SetText("Between sorts, new items go at the end of their section, so nothing moves under your cursor.")
  page:Register()
end
