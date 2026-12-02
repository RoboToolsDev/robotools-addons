-- RoboTools Bags: options page (a child of the Suite's page). Short: the windows explain themselves; help is in
-- tooltips.

local _, ns = ...
local Core, M, S = ns.Core, ns.TSMBags, ns.Suite
local Options = Core.Options

local SECTIONS_W, ROW_H = 520, 30 -- the Sections list: wide enough for a name and the group's path
local BUTTON_W, BUTTON_GAP = 120, 8 -- the buttons under it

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

  -- Whether a sort also moves items in the real bags (Tidy.lua); on unless turned off
  anchor = page:CheckRow(afterSort, "Sorting also tidies your real bags",
    function() return M.TidyOn() end,
    function(v) -- on = nothing saved
      if v then M.db.global.tidy = nil else M.db.global.tidy = false end
    end,
    nil,
    "On: every sort (the Sort button, and opening your bags when that's picked above) first moves items in " ..
    "your real bags. Stacks of the same item combine, the reagent bag and other special bags fill first, then " ..
    "one bag at a time. Your bank is tidied the same way while you're at the banker. Off: sorting only orders " ..
    "what the window shows.")
  page.tidyCheck = anchor.check

  -- Look (saves right away)
  anchor = page:Header(anchor, "Look")
  anchor = page:CheckRow(anchor, "Highlight newly looted items",
    function() return M.db.global.newItemGlow ~= false end,
    function(v) -- on = nothing saved
      if v then M.db.global.newItemGlow = nil else M.db.global.newItemGlow = false end
    end,
    function() M.RefreshAll(false) end,
    "New loot glows until you hover it or close your bags.")
  page.glowCheck = anchor.check

  -- After a change to the sections or containers: the open bags, and the page's height
  local function Shown()
    M.RefreshAll(true)
    page:Relayout()
  end
  local function Redraw()
    page.sectionList.Refresh()
    Shown()
  end

  -- Sections: the bags' layout in one list, top to bottom. A container (a shaded row) is followed by the
  -- sections in it, set in; everything is moved by its grip: a section onto a container to put it in, to
  -- another spot in it, or out from under it to stand on its own; a container moves with what's in it. Yours
  -- (sections, one per TSM group, and containers) can be renamed and removed. A built-in section's minus
  -- only turns it off: it waits in "Turned off" under the list, with a plus that puts it back (the built-in
  -- container too). All items always stays. Saves right away.
  anchor = page:Header(anchor, "Sections")
  page:TipOver(anchor, "Sections", "Your bags, top to bottom. Drag a row by its grip to move it.\n\n" ..
    "A container (the shaded rows) shows its sections side by side in one box, with one arrow that folds " ..
    "them all. Drag a section onto a container to put it in, and out from under it to take it out.\n\n" ..
    "Add a section for any TSM group: its items (subgroups too) show there. Yours are checked after DNS and " ..
    "before the AH / Disenchant / Vendor flags. Keys use smaller squares.\n\n" ..
    "The minus takes a row out of your bags. The built-in ones (Equipment, DNS, ...) wait under Turned off: " ..
    "click the plus to put one back.")
  local sectionList = Options.ReorderList(page, anchor, {
    module = M, context = "changing your bags' sections", width = SECTIONS_W, rowHeight = ROW_H, nested = true,
    items = function()
      local out = {}
      for _, r in ipairs(M.LayoutRows()) do
        local note = r.group
        if r.missing then
          note = "TSM group not found: " .. r.group
        elseif r.empty then
          note = "Empty: drag sections here"
        end
        out[#out + 1] = { key = r.key, label = r.label, note = note, bad = r.missing,
          depth = r.container and 1 or 0, holds = r.kind == "container", top = r.kind == "all",
          fixed = r.kind == "all", plain = r.builtIn }
      end
      return out
    end,
    -- What's turned off waits under the list, with a plus to put it back
    availableTitle = "Turned off",
    available = function()
      local out = {}
      for _, r in ipairs(M.TurnedOff()) do
        out[#out + 1] = { key = r.key, label = r.kind == "container" and (r.label .. " (container)") or r.label }
      end
      return out
    end,
    add = function(key) M.PutBack(key) end,
    move = function(key, before, into) M.Place(key, before, into) end,
    remove = function(key)
      if M.IsContainer(key) then M.RemoveContainer(key) else M.RemoveSection(key) end
    end,
    rename = function(key, text)
      if M.IsContainer(key) then M.RenameContainer(key, text) else M.RenameSection(key, text) end
    end,
    changed = Shown,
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
  local addSection = Options.SmallButton(page.panel, "Add a section", BUTTON_W)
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

  -- A new container: an empty shaded row in the list, ready to name and to drag sections onto
  local newContainer = Options.SmallButton(page.panel, "New container", BUTTON_W)
  newContainer:SetPoint("LEFT", addSection, "RIGHT", BUTTON_GAP, 0)
  newContainer:SetScript("OnClick", Core.Guard(M, "adding a bag container", function()
    M.AddContainer()
    Redraw()
  end))
  Options.AddTip(newContainer, "New container", "Adds an empty container to the list. Name it, then drag " ..
    "sections onto it. Deleting a container keeps its sections: they go back to standing on their own.", M)
  page.newContainer = newContainer

  local reset = Options.SmallButton(page.panel, "Reset order", BUTTON_W)
  reset:SetPoint("LEFT", newContainer, "RIGHT", BUTTON_GAP, 0)
  reset:SetScript("OnClick", Core.Guard(M, "resetting the bag section order", function()
    M.ResetOrder()
    Redraw()
  end))
  Options.AddTip(reset, "Reset order", "Puts the sections and containers back in their default order. What's " ..
    "in each container stays.", M)
  page.resetOrder = reset
  page:Register()
end
