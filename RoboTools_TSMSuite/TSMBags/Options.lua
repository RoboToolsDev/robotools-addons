-- RoboTools Bags: options page (a child of the Suite's page). Keep the player-facing text short.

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
    status:SetText(other and ("|cffff6060%s is on, so RoboTools Bags stays out of the way. Turn %s off to use it.|r")
      :format(other, other) or "")
  end)

  anchor = page:Header(status, "How to use it")
  anchor = page:Text(anchor,
    "- |cffffd100B|r opens it, like your normal bags. Your bank opens in the same design at the banker.\n" ..
    "- Bank: |cffffd100Buy tab|r on top buys your next bank tab (it asks first).\n" ..
    "- |cffffd100All items|r (on top) shows every slot. Items that are in an open section below are dimmed there.\n" ..
    "- Sections: Equipment (your equipment sets + soulbound gear), DNS, AH / Disenchant / Vendor (your TSM " ..
    "flag sources), Other, Quest. Click a header to fold it.\n" ..
    "- Hover your gold to see every character's on this realm and faction.\n" ..
    "- |cffffd100Search|r darkens everything else. |cffffd100Sort|r orders each section by item type.\n" ..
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

  -- Look (saves right away)
  anchor = page:Header(note, "Look")
  anchor = page:CheckRow(anchor, "Highlight newly looted items",
    function() return M.db.global.newItemGlow ~= false end,
    function(v) -- on = nothing saved
      if v then M.db.global.newItemGlow = nil else M.db.global.newItemGlow = false end
    end,
    function() M.RefreshAll(false) end)
  page.glowCheck = anchor.check
  anchor = page:Note(anchor, "The glow goes once you hover the item or close your bags.")

  -- Section order (saves right away)
  anchor = page:Header(anchor, "Section order")
  anchor = page:Note(anchor, "The order sections show in your bags. AH / Disenchant / Vendor move together. " ..
    "Keys use smaller squares.")
  local rows = {}
  local function Moved()
    page:Reload()
    M.RefreshAll(true)
  end
  for i = 1, #M.DEFAULT_UNITS do
    local row = CreateFrame("Frame", nil, page.panel)
    row:SetSize(400, 24)
    row:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, i == 1 and -8 or -2)
    row.label = row:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    row.label:SetPoint("LEFT", row, "LEFT", 0, 0)
    row.label:SetWidth(180)
    row.label:SetJustifyH("LEFT")
    row.up = Options.SmallButton(row, "Up", 60)
    row.up:SetPoint("LEFT", row, "LEFT", 190, 0)
    row.down = Options.SmallButton(row, "Down", 60)
    row.down:SetPoint("LEFT", row.up, "RIGHT", 4, 0)
    row.up:SetScript("OnClick", Core.Guard(M, "moving a bag section", function()
      if M.MoveUnit(row.key, -1) then Moved() end
    end))
    row.down:SetScript("OnClick", Core.Guard(M, "moving a bag section", function()
      if M.MoveUnit(row.key, 1) then Moved() end
    end))
    rows[i], anchor = row, row
  end
  page.orderRows = rows
  local reset = Options.SmallButton(page.panel, "Reset order", 120)
  reset:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -8)
  reset:SetScript("OnClick", Core.Guard(M, "resetting the bag section order", function()
    M.ResetOrder()
    Moved()
  end))
  page.resetOrder = reset
  page:Loader(function()
    local sections = M.Units()
    for i, row in ipairs(rows) do
      local s = sections[i]
      row.key = s and s.key
      row.label:SetText(s and ("%d. %s"):format(i, s.label) or "")
      row.up:SetEnabled(i > 1)
      row.down:SetEnabled(i < #sections)
    end
  end)
  page:Register()
end
