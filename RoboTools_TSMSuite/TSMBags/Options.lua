-- RoboTools Bags: options page (a child of the Suite's page). Short: the windows explain themselves; help is in
-- tooltips.

local _, ns = ...
local Core, M, S = ns.Core, ns.TSMBags, ns.Suite
local Options = Core.Options

local TURN_OFF_WIDTH, TURN_OFF_HEIGHT = 320, 22 -- the "Turn off <other bag addon>" button
local TURN_OFF_POPUP = "ROBOTOOLS_BAGS_TURN_OFF_OTHER"

-- Turning another bag addon off: asks first, then reloads right away (inside the popup's click: UI.Reload with
-- nothing, see UI.Reload)
Core.UI.Confirm(TURN_OFF_POPUP, "Turn off %s for all your characters and reload?\n\nRoboTools Bags takes over " ..
  "your bags. You can turn it back on in the AddOns list.", function(_, name)
    if M.TurnOffOtherBagAddon(name) then Core.UI.Reload() else M:Print("Couldn't turn it off here.") end
  end, { accept = "Turn off and reload", module = M, context = "turning off another bag addon" })

-- The Show checkboxes, top to bottom: the parts of the window that aren't TSM groups (the keys of M.PARTS)
local PART_ROWS = {
  { part = "suggest", label = "Suggest (Vendor, Disenchant, AH)",
    tip = "On: items the RoboTools flags mark show under Vendor, Disenchant or AH.\nOff: they only show in " ..
      "Full Inventory." },
  { part = "quest", label = "Quest items", tip = "On: quest items get their own section." },
  { part = "keys", label = "Keys", tip = "On: keys and the keyring get their own section, in smaller squares." },
  { part = "other", label = "Other grouped items",
    tip = "On: items in a TSM group that no other section shows get a section called Other." },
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

  -- Show: the parts of the window that aren't TSM groups, one checkbox each (saves right away). The groups
  -- themselves are picked where the groups are: the eye on each one in the Group Picker's sidebar, beside the bags.
  anchor = page:Header(anchor, "Show")
  page:TipOver(anchor, "Show", "What shows above Full Inventory, besides your TSM groups.\n\n" ..
    "Your groups have their own switch: the eye on each group in the Groups sidebar (the Groups button at the " ..
    "top of your bags). Groups inside DNS start on. The sections follow TSM's group tree, so they're named " ..
    "and ordered as in TSM.")
  page.partChecks = {}
  for _, row in ipairs(PART_ROWS) do
    anchor = page:CheckRow(anchor, row.label,
      function() return M.IsPartShown(row.part) end,
      function(on) M.SetPartShown(row.part, on) end,
      function() M.RefreshAll(true) end,
      row.tip)
    page.partChecks[row.part] = anchor.check
  end
  page:Register()
end

-- Opens this page (the windows' gear; in combat the page says it opens after)
function M.OpenOptions()
  if M.optionsPage then M.optionsPage:Open() end
end
