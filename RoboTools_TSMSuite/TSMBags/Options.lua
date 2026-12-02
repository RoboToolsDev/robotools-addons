-- RoboTools Bags: options page (a child of the Suite's page). Short: the windows explain themselves; help is in
-- tooltips.

local _, ns = ...
local Core, M, S = ns.Core, ns.TSMBags, ns.Suite
local Options = Core.Options

local SECTIONS_W, ROW_H = 600, 30 -- the Sections list: wide enough for a name, a dropdown and the group's path
local ADD_W = 120 -- the Add a section button
local NO_CONTAINER = "" -- the Container dropdown's value for a section that stands on its own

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
  dd, update, ddX = Options.Dropdown(page.panel, 260, "",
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

  -- After a change to the sections or containers: every list that shows them, and the open bags
  local function Redraw()
    page.sectionList.Refresh()
    page.containerList.Refresh()
    page.orderList.Refresh()
    M.RefreshAll(true)
    page:Relayout()
  end

  -- Sections: each container's sections together, then the ones on their own. Yours (one per TSM group) can
  -- be renamed and removed; the built-in ones only move. Drag one by its grip: under a section that's in a
  -- container to join it there (or to reorder a container), under one on its own to take it out. Saves right
  -- away.
  anchor = page:Header(anchor, "Sections")
  page:TipOver(anchor, "Sections", "Add a section for any TSM group: its items (subgroups too) show there. " ..
    "Yours are checked after DNS and before the AH / Disenchant / Vendor flags. Sections in the same container " ..
    "show side by side in one box, in this order: drag one by its grip to reorder them, or under another " ..
    "container's section to move it there.")
  local sectionList = Options.ReorderList(page, anchor, {
    module = M, context = "changing a bag section", width = SECTIONS_W, rowHeight = ROW_H,
    items = function()
      local out = {}
      for _, s in ipairs(M.SectionRows()) do
        out[#out + 1] = { key = s.key, label = s.label, fixed = s.builtIn, bad = s.missing,
          note = s.missing and ("TSM group not found: " .. s.group) or s.group }
      end
      return out
    end,
    move = function(key, index) M.MoveSectionTo(key, index) end,
    remove = function(key) M.RemoveSection(key) end,
    rename = function(key, text) M.RenameSection(key, text) end,
    choice = {
      items = function()
        local out = { { text = "No container", value = NO_CONTAINER } }
        for _, c in ipairs(M.Containers()) do out[#out + 1] = { text = c.label, value = c.key } end
        return out
      end,
      selected = function(key) return M.ContainerOf(key) or NO_CONTAINER end,
      pick = function(key, value) M.SetContainer(key, value ~= NO_CONTAINER and value or nil) end,
    },
    changed = Redraw,
  })
  page.sectionList = sectionList

  -- A new section: pick the TSM group in the core's group tree (the same searchable list Group Picker shows;
  -- groups that already have a section are checked)
  function page.AddSection(path)
    Core.SafeCall(M, "adding a bag section", function()
      local key, why = M.AddSection(path)
      if not key then M:Print(why) end
      Redraw()
    end)
  end
  local addSection = Options.SmallButton(page.panel, "Add a section", ADD_W)
  addSection:SetPoint("TOPLEFT", sectionList, "BOTTOMLEFT", 0, -8)
  addSection:SetScript("OnClick", Core.Guard(M, "opening the TSM group list", function(button)
    if not page.groupPopup then
      page.groupPopup = Core.UI.GroupPopup("RoboToolsBagsGroupPopup", {
        title = "Add a section for a TSM group", module = M, context = "adding a bag section",
        onPick = page.AddSection, isChecked = M.HasSection,
      })
    end
    if page.groupPopup:IsShown() then page.groupPopup:Hide() else page.groupPopup:OpenAt(button) end
  end))
  Options.AddTip(addSection, "Add a section", "Pick one of your TSM groups. Type to search them. A checked " ..
    "group already has a section.", M)
  page.addSection = addSection

  -- Containers: boxes that show their sections side by side and fold as one
  anchor = page:Header(addSection, "Containers")
  page:TipOver(anchor, "Containers", "A container shows its sections side by side in one box, with one arrow " ..
    "that folds them all. Deleting a container keeps its sections: they go back to standing on their own.")
  local containerList = Options.ReorderList(page, anchor, {
    module = M, context = "changing a bag container", width = 300,
    items = function()
      local out = {}
      for _, c in ipairs(M.Containers()) do out[#out + 1] = { key = c.key, label = c.label } end
      return out
    end,
    remove = function(key) M.RemoveContainer(key) end,
    rename = function(key, text) M.RenameContainer(key, text) end,
    changed = Redraw,
  })
  page.containerList = containerList
  local newContainer = Options.SmallButton(page.panel, "New container", 120)
  newContainer:SetPoint("TOPLEFT", containerList, "BOTTOMLEFT", 0, -8)
  newContainer:SetScript("OnClick", Core.Guard(M, "adding a bag container", function()
    M.AddContainer()
    Redraw()
  end))
  Options.AddTip(newContainer, "New container", "Adds an empty container. Name it, then pick it on a section's " ..
    "row above.", M)
  page.newContainer = newContainer

  -- Section order: drag by the grip (saves right away)
  anchor = page:Header(newContainer, "Section order")
  page:TipOver(anchor, "Section order", "Drag a section by its grip to move it. A container's sections move " ..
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
  Options.AddTip(reset, "Reset order", "Puts the sections back in their default order.", M)
  page.resetOrder = reset
  page:Register()
end
