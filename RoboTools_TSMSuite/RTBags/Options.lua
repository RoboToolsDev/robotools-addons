-- RT Bags: options page (a child of the Suite's page). Short: the windows explain themselves; help is in
-- tooltips.

local _, ns = ...
local Core, M, S = ns.Core, ns.RTBags, ns.Suite
local Options = Core.Options

local TURN_OFF_WIDTH, TURN_OFF_HEIGHT = 320, 22 -- the "Turn off <other bag addon>" button
local TURN_OFF_POPUP = "ROBOTOOLS_RTBAGS_TURN_OFF_OTHER"
local SECTION_INDENT = 18 -- how far a section's checkbox sits in under its parent (Suggest)
local GROUP_ROWS = 60 -- the most top-level groups the page lists (the Group Picker has the rest)
local SUBGROUP_WIDTH, SUBGROUP_LEFT = 180, 230 -- a group's subgroup list: its width, and its spot from the row's left

-- Turning another bag addon off: asks first, then reloads right away (inside the popup's click: UI.Reload with
-- nothing, see UI.Reload)
Core.UI.Confirm(TURN_OFF_POPUP, "Turn off %s for all your characters and reload?\n\nRT Bags takes over " ..
  "your bags. You can turn it back on in the AddOns list.", function(_, name)
    if M.TurnOffOtherBagAddon(name) then Core.UI.Reload() else M:Print("Couldn't turn it off here.") end
  end, { accept = "Turn off and reload", module = M, context = "turning off another bag addon" })

-- The same question at login and in the first-run setup (Robot 2026-12-07: warn, and offer to turn it off)
local ASK_TITLE = "Another bag add-on is on."
local function AskText(name)
  -- (the add-on's name in yellow: Robot, UAT 1zb r2 N1)
  return ("%s%s|r is on. You can't use RT Bags with it, so we suggest turning it off.\n\nTurn it off for all your " ..
    "characters and reload? You can turn it back on in the AddOns list."):format(Options.Code("key"), name)
end

-- Keep it: never asked again about that addon (the page's Turn off button still can)
local function KeepOtherBagAddon(name)
  M.db.global.keptBagAddons[name] = true
  M:Print(("%s stays on, and RT Bags stays out of the way. To turn it off later: /rts opt, RT Bags."):format(name))
end

local function TurnOffAndReload(name)
  if M.TurnOffOtherBagAddon(name) then Core.UI.Reload() else M:Print("Couldn't turn it off here.") end
end

-- At login, once the welcome and the setup are behind the player (the setup asks it as a step instead)
local AT_LOGIN_POPUP = "ROBOTOOLS_RTBAGS_OTHER_AT_LOGIN"
Core.UI.Confirm(AT_LOGIN_POPUP, "%s", function(_, name) TurnOffAndReload(name) end,
  { accept = "Turn off and reload", cancel = "Keep it", module = M, context = "turning off another bag addon",
    title = ASK_TITLE, atTop = true, dim = false, onCancel = function(_, name) KeepOtherBagAddon(name) end })

-- Asks about another bag addon at login (a few seconds in, like the welcome). Returns whether it will ask.
---@param name string
---@return boolean
function M.AskAboutOtherBagAddon(name)
  if not (M.ShouldAskToTurnOff(name) and S.IsSetupOver()) then return false end
  C_Timer.After(S.WELCOME_DELAY, Core.Guard(M, "asking about another bag addon", function()
    Core.UI.ShowConfirm(AT_LOGIN_POPUP, AskText(name), nil, name)
  end))
  return true
end

-- First-run setup: the same question as a step, right after "Which parts do you want on?" (a Yes reloads; the
-- setup opens again on the next step)
S.AddSetupGateStep(M, {
  key = "otherbags", order = 0.75, reloads = true,
  title = ASK_TITLE,
  yes = "Turn it off and reload", no = "Keep it",
  isOpen = function() return M.ShouldAskToTurnOff(M.otherAddon or M.OtherBagAddon()) end,
  text = function() return AskText(tostring(M.otherAddon or M.OtherBagAddon())) end,
  onYes = function() TurnOffAndReload(M.otherAddon or M.OtherBagAddon()) end,
  onNo = function() KeepOtherBagAddon(M.otherAddon or M.OtherBagAddon()) end,
})

function M.CreateOptions()
  local page = Options.NewPage(M, { parent = S.page })
  M.optionsPage = page

  -- Another bag addon on: why nothing happens, and one button that turns it off for every character (asks, then
  -- reloads). Folded to nothing when there's none, so the page starts right under it.
  -- (what the module is, like every other page: a short line under the title)
  local description = page:Text(page.title, "Your bags and bank in sections by what to do with each item, with " ..
    "every slot in its place below.", nil, -8)
  local status = page:Text(description, "", "header", -8)
  page.status = status
  local turnOff = Options.SmallButton(page.panel, "", TURN_OFF_WIDTH)
  turnOff:SetPoint("TOPLEFT", status, "BOTTOMLEFT", 0, -6)
  turnOff:SetScript("OnClick", Core.Guard(M, "asking to turn off another bag addon", function()
    local other = M.otherAddon or M.OtherBagAddon()
    if M.CanTurnOff(other) then Core.UI.ShowConfirm(TURN_OFF_POPUP, other, nil, other) end
  end))
  Options.AddTip(turnOff, "Turn it off", "Turns it off for every character on this account, then reloads so " ..
    "RT Bags takes over. You can turn it back on in the AddOns list.", M)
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
    "Off: a sort only orders what the window shows.", "global.tidy (nothing saved = on)")
  page.tidyCheck = anchor.check

  -- Look (saves right away)
  anchor = page:Header(anchor, "Look")
  anchor = page:CheckRow(anchor, "Highlight newly looted items",
    function() return M.db.global.newItemGlow ~= false end,
    function(on) -- on = nothing saved
      if on then M.db.global.newItemGlow = nil else M.db.global.newItemGlow = false end
    end,
    function() M.RefreshAll(false) end,
    "New loot glows until you hover it or close your bags.", "global.newItemGlow (nothing saved = on)")
  page.glowCheck = anchor.check
  -- Sections: which of the RoboTools sections the bags show (each saves right away). Your TSM groups have their
  -- own eyes in the Groups sidebar.
  anchor = page:Header(anchor, "Sections")
  page.sectionChecks = {}
  -- The list nests like the boxes (DNS: Equipment, Quest, Keys; Suggest: Vendor, Disenchant, AH): a child row is
  -- indented, and a parent turns its children on or off with it, so every box is redrawn after a click
  local indent = 0
  for _, row in ipairs(M.SECTION_LIST.rows()) do
    if row.key then
      local key = row.key
      local rowIndent = row.indent and SECTION_INDENT or 0
      local holder = page:CheckRow(anchor, row.label, function() return M.IsRowShown(key) end,
        function(on)
          M.SECTION_LIST.set(key, on)
        end,
        function() page:Reload() end, M.SectionTip(key), "global.hidden." .. key .. " (on = not hidden)")
      if rowIndent ~= indent then
        holder:ClearAllPoints()
        holder:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", rowIndent - indent, -4)
        indent = rowIndent
      end
      anchor = holder
      page.sectionChecks[key] = anchor.check
    end
  end
  -- Groups: one checkbox per top-level TSM group (the category groups the first-time offer makes and your own), the
  -- same eye the Group Picker has; a group with subgroups also has a list to tick them one by one (Robot 2026-12-07).
  -- The rows are made once and refilled whenever the page loads, so a group made or deleted in TSM shows up.
  anchor = page:Header(anchor, "Groups")
  page.groupChecks, page.groupLists = {}, {}
  local groupRows = {}
  for slot = 1, GROUP_ROWS do
    local holder = page:CheckRow(anchor, "", function()
      return groupRows[slot] ~= nil and M.IsGroupShown(groupRows[slot].path)
    end, function(on)
      if groupRows[slot] then M.SetGroupBranchShown(groupRows[slot].path, on) end
      M.SectionsChanged()
    end, function() page:Reload() end,
      "A TSM group: its box in your bags, and its eye in the Group Picker. The groups under it are in the list.",
      "global.shown (per group)")
    local rowHeight = holder:GetHeight()
    local subs = Core.UI.Dropdown(page.panel, { width = SUBGROUP_WIDTH, module = M, multi = true,
      placeholder = "Subgroups", context = "picking which subgroups show in the bags",
      items = function()
        local items = {}
        for _, sub in ipairs(groupRows[slot] and groupRows[slot].subs or {}) do
          items[#items + 1] = { key = sub.path, label = sub.label }
        end
        return items
      end,
      isOn = function(key) return M.IsGroupShown(key) end,
      set = function(key, on)
        M.SetGroupShown(key, on)
        M.SectionsChanged()
      end })
    subs:SetPoint("LEFT", holder, "LEFT", SUBGROUP_LEFT, 0)
    subs:SetHeight(rowHeight - 2)
    page.groupChecks[slot], page.groupLists[slot] = holder.check, subs
    -- (an unused row folds away to nothing, so the page ends right after the last group)
    page:Loader(function()
      if slot == 1 then groupRows = M.GroupRows() end
      local row = groupRows[slot]
      holder:SetShown(row ~= nil)
      holder:SetHeight(row and rowHeight or 1)
      holder.label:SetShown(row ~= nil)
      holder.label:SetText(row and row.label or "")
      subs:SetShown(row ~= nil and #row.subs > 0)
      subs:Refresh()
    end)
    anchor = holder
  end
  -- (an eye changed in a group tree: the checkboxes above follow it now, not at the next open)
  Core.UI.OnGroupToggleChanged(function() page:Reload() end)
  page:Register()
end
