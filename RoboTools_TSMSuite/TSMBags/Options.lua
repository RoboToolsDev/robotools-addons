-- RoboTools Bags: options page (a child of the Suite's page). Short: the windows explain themselves; help is in
-- tooltips.

local _, ns = ...
local Core, M, S = ns.Core, ns.TSMBags, ns.Suite
local Options = Core.Options

local SECTIONS_WIDTH, ROW_HEIGHT = 520, 30 -- the Sections list: wide enough for a name and the group's path
local BUTTON_WIDTH, BUTTON_GAP = 120, 8 -- the buttons under it
local TURN_OFF_WIDTH, TURN_OFF_HEIGHT = 320, 22 -- the "Turn off <other bag addon>" button
local TURN_OFF_POPUP = "ROBOTOOLS_BAGS_TURN_OFF_OTHER"

-- Turning another bag addon off: asks first, then reloads right away (inside the popup's click: UI.Reload with
-- nothing, see UI.Reload)
Core.UI.Confirm(TURN_OFF_POPUP, "Turn off %s for all your characters and reload?\n\nRoboTools Bags takes over " ..
  "your bags. You can turn it back on in the AddOns list.", function(_, name)
    if M.TurnOffOtherBagAddon(name) then Core.UI.Reload() else M:Print("Couldn't turn it off here.") end
  end, { accept = "Turn off and reload", module = M, context = "turning off another bag addon" })

-- Reset to default: asks first, then puts the sections back as a new install has them
local RESET_POPUP = "ROBOTOOLS_BAGS_RESET_LAYOUT"
Core.UI.Confirm(RESET_POPUP, "Put RoboTools Bags' sections back to how they started?\n\nYour own sections " ..
  "and containers are removed, and the built-in ones get their own names back.", function()
    M.ResetLayout()
    local page = M.optionsPage
    if page and page.RefreshListAndBags then page.RefreshListAndBags() end
  end, { accept = "Reset", module = M, context = "resetting your bag sections" })

-- What hovering a row's minus says, by what the row is
local REMOVE_TIPS = {
  section = "Removes this section. Its items go back to where the other sections put them.",
  builtIn = "Turns this section off. It waits under Turned off, and the plus puts it back.",
  container = "Deletes this container. Its sections stay, each standing on its own.",
}

function M.CreateOptions()
  local page = Options.NewPage(M, { parent = S.page })
  M.optionsPage = page

  -- Another bag addon on: why nothing happens, and one button that turns it off for every character (asks, then
  -- reloads). Folded to nothing when there's none, so the page starts right under it.
  local status = page:Text(page.title, "", "GameFontNormal", -8)
  page.status = status
  local turnOff = Options.SmallButton(page.panel, "", TURN_OFF_WIDTH)
  turnOff:SetPoint("TOPLEFT", status, "BOTTOMLEFT", 0, -6)
  turnOff:SetScript("OnClick", Core.Guard(M, "asking to turn off another bag addon", function()
    local other = M.otherAddon or M.OtherBagAddon()
    if M.CanTurnOff(other) then StaticPopup_Show(TURN_OFF_POPUP, other, nil, other) end
  end))
  Options.AddTip(turnOff, "Turn it off", "Turns it off for every character on this account, then reloads so " ..
    "RoboTools Bags takes over. You can turn it back on in the AddOns list.", M)
  page.turnOff = turnOff
  page:Loader(function()
    local other = M.otherAddon or M.OtherBagAddon()
    local note = M.OtherBagAddonNote()
    status:SetText(note and (Options.Code("bad") .. note .. "|r") or "")
    local canTurnOff = M.CanTurnOff(other)
    turnOff:SetText(canTurnOff and ("Turn off %s for all characters and reload"):format(other) or "")
    turnOff:SetShown(canTurnOff)
    turnOff:SetHeight(canTurnOff and TURN_OFF_HEIGHT or 1) -- (folded away, the sections below move up)
  end)

  -- Sort (saves right away)
  local anchor = page:Header(turnOff, "Sort", -10)
  page:TipOver(anchor, "Sort", "When your bags sort themselves. The Sort button always works. Nothing ever sorts " ..
    "while the bags are open, so nothing moves under your cursor.")
  -- The dropdown shows each mode's label on screen and hands back its key ("open" / "button")
  local sortModes = {}
  for index, mode in ipairs(M.SORT_MODES) do sortModes[index] = { text = M.SORT_LABELS[mode], value = mode } end
  local sortDropdown, refreshSortDropdown, dropdownOffset
  local function PickSort(mode)
    Core.SafeCall(M, "saving when your bags sort", function()
      if M.SORT_LABELS[mode] then M.db.global.autoSort = mode end
      refreshSortDropdown()
    end)
  end
  sortDropdown, refreshSortDropdown, dropdownOffset = Options.Dropdown(page.panel, 260, "",
    function() return sortModes end,
    function(mode) return M.SortMode() == mode end,
    PickSort)
  sortDropdown:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", dropdownOffset, -6)
  page.sortDropdown, page.PickSort = sortDropdown, PickSort
  page:Loader(refreshSortDropdown)
  local afterSort = page:Marker(anchor, 0, -36) -- (under the dropdown)

  -- Whether a sort also moves items in the real bags (Tidy.lua); on unless turned off
  anchor = page:CheckRow(afterSort, "Sorting also tidies your real bags",
    function() return M.TidyOn() end,
    function(on) -- on = nothing saved
      if on then M.db.global.tidy = nil else M.db.global.tidy = false end
    end,
    nil,
    "On: every sort also tidies your real bags. Stacks combine, the reagent and special bags fill first, then " ..
    "one bag at a time. At the banker, your bank too.\n" ..
    "Off: a sort only orders what the window shows.")
  page.tidyCheck = anchor.check

  -- Look (saves right away)
  anchor = page:Header(anchor, "Look")
  anchor = page:CheckRow(anchor, "Highlight newly looted items",
    function() return M.db.global.newItemGlow ~= false end,
    function(on) -- on = nothing saved
      if on then M.db.global.newItemGlow = nil else M.db.global.newItemGlow = false end
    end,
    function() M.RefreshAll(false) end,
    "New loot glows until you hover it or close your bags.")
  page.glowCheck = anchor.check

  -- After a change to the sections or containers: the open bags, and the page's height
  local function RefreshBags()
    M.RefreshAll(true)
    page:Relayout()
  end
  -- ...and the Sections list itself, when the change didn't come from the list
  local function RefreshListAndBags()
    page.sectionList.Refresh()
    RefreshBags()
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
    module = M, context = "changing your bags' sections", width = SECTIONS_WIDTH, rowHeight = ROW_HEIGHT,
    nested = true,
    -- The layout's rows (M.LayoutRows) as the list's items (see Options.ReorderList for what each field does)
    items = function()
      local items = {}
      for _, row in ipairs(M.LayoutRows()) do
        -- (what the row is tied to: its TSM group, or what a built-in one shows)
        local note = row.group and ("TSM group: " .. row.group) or M.BUILT_IN_NOTES[row.key]
        if row.missing then
          note = "TSM group not found: " .. row.group
        elseif row.empty then
          note = "Empty: drag sections here"
        end
        local removeTip = REMOVE_TIPS.section
        if row.kind == "container" then
          removeTip = REMOVE_TIPS.container
        elseif row.builtIn then
          removeTip = REMOVE_TIPS.builtIn
        end
        -- (every row can be renamed; Full Inventory is the one that can't be removed)
        items[#items + 1] = { key = row.key, label = row.label, note = note, bad = row.missing,
          depth = row.container and 1 or 0, holds = row.kind == "container", top = row.kind == "all",
          keep = row.kind == "all", removeTip = removeTip }
      end
      return items
    end,
    -- What's turned off waits under the list, with a plus to put it back
    availableTitle = "Turned off",
    addTip = "Puts this back in your bags, where it was.",
    available = function()
      local items = {}
      for _, turnedOff in ipairs(M.TurnedOff()) do
        local label = turnedOff.kind == "container" and (turnedOff.label .. " (container)") or turnedOff.label
        items[#items + 1] = { key = turnedOff.key, label = label }
      end
      return items
    end,
    add = function(key) M.PutBack(key) end,
    move = function(key, beforeKey, containerKey) M.Place(key, beforeKey, containerKey) end,
    remove = function(key)
      if M.IsContainer(key) then M.RemoveContainer(key) else M.RemoveSection(key) end
    end,
    rename = function(key, text)
      if M.IsContainer(key) then M.RenameContainer(key, text) else M.RenameSection(key, text) end
    end,
    changed = RefreshBags,
  })
  page.sectionList = sectionList

  -- A new section: pick the TSM group in the core's group tree (the same searchable list Group Picker shows;
  -- groups that already have a section are checked)
  function page.AddSection(path)
    Core.SafeCall(M, "adding a bag section", function()
      local key, why = M.AddSection(path)
      if not key then M:Print(why) end
      RefreshListAndBags()
    end)
  end
  -- Under the list, in the order things go in: a container, then sections, then the reset
  -- A new container: an empty shaded row in the list, ready to name and to drag sections onto
  local newContainer = Options.SmallButton(page.panel, "New container", BUTTON_WIDTH)
  newContainer:SetPoint("TOPLEFT", sectionList, "BOTTOMLEFT", 0, -8)
  newContainer:SetScript("OnClick", Core.Guard(M, "adding a bag container", function()
    M.AddContainer()
    RefreshListAndBags()
  end))
  Options.AddTip(newContainer, "New container", "Adds an empty container to the list. Name it, then drag " ..
    "sections onto it.\nDeleting a container keeps its sections: they stand on their own again.", M)
  page.newContainer = newContainer

  local addSection = Options.SmallButton(page.panel, "Add a section", BUTTON_WIDTH)
  addSection:SetPoint("LEFT", newContainer, "RIGHT", BUTTON_GAP, 0)
  addSection:SetScript("OnClick", Core.Guard(M, "opening the TSM group list", function(button)
    if not page.groupPopup then
      page.groupPopup = Core.UI.GroupPopup("RoboToolsBagsGroupPopup", {
        title = "Add a section for a TSM group", module = M, context = "adding a bag section",
        onPick = page.AddSection, isChecked = M.HasSection, sizes = function() return M.db.global.sizes end,
      })
    end
    if page.groupPopup:IsShown() then page.groupPopup:Hide() else page.groupPopup:OpenAt(button) end
  end))
  Options.AddTip(addSection, "Add a section", "Pick one of your TSM groups. Type to search them. A checked " ..
    "group already has a section. The eye on each group in the Group Picker (" .. Core.Config.PICKER_KEYS ..
    "+right-click an item) does the same.", M)
  page.addSection = addSection

  -- Reset to default: asks first (it removes your own sections and containers)
  page.RefreshListAndBags = RefreshListAndBags
  local resetLayout = Options.SmallButton(page.panel, "Reset to default", BUTTON_WIDTH)
  resetLayout:SetPoint("LEFT", addSection, "RIGHT", BUTTON_GAP, 0)
  resetLayout:SetScript("OnClick", function() StaticPopup_Show(RESET_POPUP) end)
  Options.AddTip(resetLayout, "Reset to default", "Puts the sections back the way they started: the built-in " ..
    "ones shown, with their own names, in the default order.\nYour own sections and containers are removed. " ..
    "Asks first.", M)
  page.resetLayout = resetLayout
  page:Register()
end

-- Opens this page (the windows' gear; in combat the page says it opens after)
function M.OpenOptions()
  if M.optionsPage then M.optionsPage:Open() end
end
