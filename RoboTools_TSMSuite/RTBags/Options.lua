-- RT Bags: options page (a child of the Suite's page). Short: the windows explain themselves; help is in
-- tooltips.

local _, ns = ...
local Core, M, S = ns.Core, ns.RTBags, ns.Suite
local Options = Core.Options

local TURN_OFF_WIDTH, TURN_OFF_HEIGHT = 320, 22 -- the "Turn off <other bag addon>" button
local TURN_OFF_POPUP = "ROBOTOOLS_RTBAGS_TURN_OFF_OTHER"
local GROUP_ROWS = 60 -- the most top-level groups the page lists (the Group Picker has the rest)
local SUBGROUP_WIDTH, SUBGROUP_LEFT = 180, 230 -- a group's subgroup list: its width, and its spot from the row's left
local GRIP_GAP = 8 -- a group row's drag handle, right of its subgroup list
local GROUP_ROW_WIDTH = SUBGROUP_LEFT + SUBGROUP_WIDTH + 30 -- the line that shows where a dragged group row lands
local GHOST_WIDTH = 200 -- the name that follows the cursor while a group row is dragged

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

-- A list of ticks that sits next to a checkbox on the page (a group's subgroups, Suggest's parts). It's on every row:
-- a row with nothing to pick says so and greys out (Robot 2026-12-07, UAT 1zb r4). items() -> { { path, label } },
-- isOn(key), set(key, on).
local function SubList(page, holder, rowHeight, context, items, isOn, set)
  local function Summary()
    local list = items()
    if #list == 0 then return "No subgroups" end
    local ticked = 0
    for _, item in ipairs(list) do
      if isOn(item.path) then ticked = ticked + 1 end
    end
    if ticked == #list then return "All" end
    if ticked == 0 then return "None" end
    return ("%d of %d"):format(ticked, #list)
  end
  local subs = Core.UI.Dropdown(page.panel, { width = SUBGROUP_WIDTH, module = M, multi = true,
    placeholder = "No subgroups", context = context, summary = Summary,
    items = function()
      local entries = {}
      for _, item in ipairs(items()) do entries[#entries + 1] = { key = item.path, label = item.label } end
      return entries
    end,
    isOn = isOn, set = set })
  subs:SetPoint("LEFT", holder, "LEFT", SUBGROUP_LEFT, 0)
  subs:SetHeight(rowHeight - 2)
  return subs
end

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
  -- own eyes in the Groups sidebar. Suggest's parts (Vendor, Disenchant, AH) are the ticks of a list next to its
  -- checkbox; Equipment, Quest and Keys have a list for the groups under theirs (Robot 2026-12-07, UAT 1zb r4).
  anchor = page:Header(anchor, "Sections")
  page.sectionChecks, page.sectionLists = {}, {}
  local sectionRows = M.SECTION_LIST.rows()
  local partsOf = {} -- a parent row's key -> its parts, { { path = key, label }, ... }
  for _, row in ipairs(sectionRows) do
    if row.parent then
      partsOf[row.parent] = partsOf[row.parent] or {}
      table.insert(partsOf[row.parent], { path = row.key, label = row.label })
    end
  end
  for _, row in ipairs(sectionRows) do
    if row.key and not row.parent then
      local key = row.key
      local holder = page:CheckRow(anchor, row.label, function() return M.IsRowShown(key) end,
        function(on)
          M.SECTION_LIST.set(key, on)
        end,
        function() page:Reload() end, M.SectionTip(key), "global.hidden." .. key .. " (on = not hidden)")
      anchor = holder
      page.sectionChecks[key] = anchor.check
      local items
      if partsOf[key] then
        items = function() return partsOf[key] end
      elseif M.ROLE_SECTIONS[key] then
        items = function() return M.RoleGroupSubs(key) end
      end
      if items then
        local isParts = partsOf[key] ~= nil
        local subs = SubList(page, holder, holder:GetHeight(),
          "picking which parts or subgroups show in the bags", items,
          function(path) if isParts then return M.IsRowShown(path) end return M.IsGroupShown(path) end,
          function(path, on)
            if isParts then M.SECTION_LIST.set(path, on) else M.SetGroupShown(path, on) end
            M.SectionsChanged()
            page:Reload()
          end)
        page.sectionLists[key] = subs
        page:Loader(function() subs:Refresh() end)
      end
    end
  end
  -- Groups: one checkbox per top-level TSM group (the category groups the first-time offer makes and your own), the
  -- same eye the Group Picker has; every row has a list to tick its subgroups one by one (Robot 2026-12-07).
  -- The rows are made once and refilled whenever the page loads, so a group made or deleted in TSM shows up.
  anchor = page:Header(anchor, "Groups")
  page:TipOver(anchor, "Groups", "Drag a group by its handle to move it. The new order is TSM's too (a number in " ..
    "front of its name there), and it waits for Resync and reload like any group move.")
  page.groupChecks, page.groupLists, page.groupHolders, page.groupGrips = {}, {}, {}, {}
  local groupRows = {}
  -- Dragging a row by its grip: the ghost follows the cursor, the gold line shows where it lands
  local ghost = Options.DragGhost(GHOST_WIDTH)
  local marker = Options.DropMarker(page.panel, GROUP_ROW_WIDTH)
  local dragFrame = CreateFrame("Frame", nil, page.panel)
  dragFrame:Hide()
  local draggedSlot
  -- Where a row dropped now would land: the group it goes next to and whether below it, and the row the line is on
  local function DropSpot()
    if not GetCursorPosition then return nil end
    local _, cursorY = GetCursorPosition()
    local last
    for slot = 1, GROUP_ROWS do
      local holder, row = page.groupHolders[slot], groupRows[slot]
      if not row then break end
      local _, centerY = holder:GetCenter()
      local scale = holder:GetEffectiveScale()
      if type(centerY) == "number" and type(scale) == "number" and scale > 0 and cursorY / scale > centerY then
        return row.path, false, holder
      end
      last = slot
    end
    if last then return groupRows[last].path, true, page.groupHolders[last] end
  end
  local function EndDrag()
    draggedSlot = nil
    ghost:Hide()
    marker:Hide()
    dragFrame:Hide()
  end
  dragFrame:SetScript("OnUpdate", Core.Guard(M, "dragging a group row", function()
    if not (draggedSlot and GetCursorPosition) then return end
    local cursorX, cursorY = GetCursorPosition()
    local scale = UIParent:GetEffectiveScale()
    ghost:ClearAllPoints()
    ghost:SetPoint("LEFT", UIParent, "BOTTOMLEFT", cursorX / scale + 16, cursorY / scale)
    local _, below, holder = DropSpot()
    marker:ClearAllPoints()
    if holder then
      marker:SetPoint("LEFT", holder, below and "BOTTOMLEFT" or "TOPLEFT", 0, 0)
      marker:Show()
    else
      marker:Hide()
    end
  end))
  page.panel:HookScript("OnHide", Core.Guard(M, "closing its options page", EndDrag))
  local function StopDrag()
    local slot = draggedSlot
    local beside, below = DropSpot()
    EndDrag()
    local row = slot and groupRows[slot]
    if row and beside and M.PlaceGroup(row.path, beside, below) then
      M.SectionsChanged()
      page:Reload()
    end
  end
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
    local subs = SubList(page, holder, rowHeight, "picking which subgroups show in the bags",
      function() return groupRows[slot] and groupRows[slot].subs or {} end,
      function(path) return M.IsGroupShown(path) end,
      function(path, on)
        M.SetGroupShown(path, on)
        M.SectionsChanged()
      end)
    local grip = Options.Grip(holder, Core.Guard(M, "dragging a group row", function()
      local row = groupRows[slot]
      if not row then return end
      draggedSlot = slot
      ghost.text:SetText(row.label)
      ghost:Show()
      dragFrame:Show()
    end), Core.Guard(M, "dropping a group row", StopDrag))
    grip:SetPoint("LEFT", subs, "RIGHT", GRIP_GAP, 0)
    page.groupChecks[slot], page.groupLists[slot], page.groupHolders[slot], page.groupGrips[slot] = holder.check, subs,
      holder, grip
    -- (an unused row folds away to nothing, so the page ends right after the last group)
    page:Loader(function()
      if slot == 1 then groupRows = M.GroupRows() end
      local row = groupRows[slot]
      holder:SetShown(row ~= nil)
      holder:SetHeight(row and rowHeight or 1)
      holder.label:SetShown(row ~= nil)
      holder.label:SetText(row and row.label or "")
      subs:SetShown(row ~= nil)
      grip:SetShown(row ~= nil)
      subs:Refresh()
    end)
    anchor = holder
  end
  -- (an eye changed in a group tree: the checkboxes above follow it now, not at the next open)
  Core.UI.OnGroupToggleChanged(function() page:Reload() end)
  page:Register()
end
