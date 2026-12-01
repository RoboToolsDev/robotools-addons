-- RoboTools Bags: options page (a child of the Suite's page). Short: the windows explain themselves; help is in
-- tooltips.

local _, ns = ...
local Core, M, S = ns.Core, ns.TSMBags, ns.Suite
local Options = Core.Options

function M.CreateOptions()
  local page = Options.NewPage(M, { parent = S.page })
  M.optionsPage = page

  -- Another bag addon on: why nothing happens
  local status = page:Text(page.title, "", "GameFontNormal", -8)
  page.status = status
  page:Loader(function()
    local other = M.otherAddon or M.OtherBagAddon()
    status:SetText(other and (Options.Code("bad") .. ("%s is on, so RoboTools Bags stays out of the way. Turn %s "
      .. "off to use it.|r"):format(other, other)) or "")
  end)

  -- Sort (saves right away)
  local anchor = page:Header(status, "Sort", -10)
  page:TipOver(anchor, "Sort", "When your bags sort themselves. The Sort button always works. Nothing ever sorts " ..
    "while the bags are open, so nothing moves under your cursor.")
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
    function(label) return M.SORT_LABELS[M.SortMode()] == label end,
    PickSort)
  dd:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", ddX, -6)
  page.sortDropdown, page.PickSort = dd, PickSort
  page:Loader(update)
  local afterSort = CreateFrame("Frame", nil, page.panel)
  afterSort:SetSize(1, 1)
  afterSort:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -36)

  -- Look (saves right away)
  anchor = page:Header(afterSort, "Look")
  anchor = page:CheckRow(anchor, "Highlight newly looted items",
    function() return M.db.global.newItemGlow ~= false end,
    function(v) -- on = nothing saved
      if v then M.db.global.newItemGlow = nil else M.db.global.newItemGlow = false end
    end,
    function() M.RefreshAll(false) end,
    "New loot glows until you hover it or close your bags.")
  page.glowCheck = anchor.check

  -- Section order: drag by the grip (saves right away)
  anchor = page:Header(anchor, "Section order")
  page:TipOver(anchor, "Section order", "Drag a section by its grip to move it. AH / Disenchant / Vendor move " ..
    "together. Keys use smaller squares.")
  local list = Options.ReorderList(page, anchor, {
    module = M, context = "moving a bag section", width = 300,
    items = function()
      local out = {}
      for _, u in ipairs(M.Units()) do out[#out + 1] = { key = u.key, label = u.label } end
      return out
    end,
    move = function(key, index)
      M.MoveUnitTo(key, index)
      M.RefreshAll(true)
    end,
  })
  page.orderList = list
  local reset = Options.SmallButton(page.panel, "Reset order", 120)
  reset:SetPoint("TOPLEFT", list, "BOTTOMLEFT", 0, -8)
  reset:SetScript("OnClick", Core.Guard(M, "resetting the bag section order", function()
    M.ResetOrder()
    list.Refresh()
    M.RefreshAll(true)
  end))
  Options.AddTip(reset, "Reset order", "Puts the sections back in their default order.")
  page.resetOrder = reset
  page:Register()
end
