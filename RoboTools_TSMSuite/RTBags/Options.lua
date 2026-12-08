-- RT Bags: options page (a child of the Suite's page). Short: the windows explain themselves; help is in
-- tooltips.

local _, ns = ...
local Core, M, S = ns.Core, ns.RTBags, ns.Suite
local Options = Core.Options

local TURN_OFF_WIDTH, TURN_OFF_HEIGHT = 320, 22 -- the "Turn off <other bag addon>" button
local TURN_OFF_POPUP = "ROBOTOOLS_RTBAGS_TURN_OFF_OTHER"
local BOX_ROWS = 67 -- the most boxes the page lists: the 7 built-in ones and 60 top-level groups (the Group Picker has
-- the rest)
local SUBGROUP_WIDTH, SUBGROUP_LEFT = 180, 230 -- a group's subgroup list: its width, and its spot from the row's left
local GRIP_GAP = 8 -- a row's drag handle, right of its list
local BOX_ROW_WIDTH = SUBGROUP_LEFT + SUBGROUP_WIDTH + 30 -- the line that shows where a dragged row lands
local GHOST_WIDTH = 200 -- the name that follows the cursor while a row is dragged
local GHOST_CURSOR_GAP = 16 -- the ghost, right of the cursor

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

-- First-run setup (Robot after UAT 1zb r8: one screen, one reload): no question of its own. The Preferred step carries
-- the bag choice (RT Bags and RT Group Picker ticked or not) and says in one line that the other bag add-on goes off in
-- its reload, whichever button; RT Bags unticked keeps it.
local function OtherAddonToTurnOff()
  local name = M.otherAddon or M.OtherBagAddon()
  return name and M.ShouldAskToTurnOff(name) and name or nil
end
S.AddSetupReloadPart(M, {
  note = function()
    local name = OtherAddonToTurnOff()
    if not name then return nil end
    return ("%s%s|r is on. This reload turns it off so RT Bags can take your bags (untick RT Bags to keep it)."):format(
      Options.Code("key"), name)
  end,
  apply = function()
    local name = OtherAddonToTurnOff()
    if not name then return false end
    if M.TurnOffOtherBagAddon(name) then return true end
    M:Print("Couldn't turn it off here.")
    return false
  end,
})

-- ...and only when the setup won't ask the Preferred step (TSM isn't there, or it already has them), the old question
-- as a step of its own, right after "Which parts do you want on?" (a Yes reloads; the setup opens again on the next
-- step)
S.AddSetupGateStep(M, {
  key = "otherbags", order = 0.75, reloads = true,
  title = ASK_TITLE,
  yes = "Turn it off and reload", no = "Keep it",
  isOpen = function()
    return OtherAddonToTurnOff() ~= nil and not S.WillAskSetupStep("preferred")
  end,
  text = function() return AskText(tostring(M.otherAddon or M.OtherBagAddon())) end,
  onYes = function() TurnOffAndReload(M.otherAddon or M.OtherBagAddon()) end,
  onNo = function() KeepOtherBagAddon(M.otherAddon or M.OtherBagAddon()) end,
})

-- A list of ticks that sits next to a checkbox on the page (a group's subgroups, Suggest's parts). A row with nothing
-- to pick shows none (Robot, UAT 1zb r5 N4; the page's loader hides it). items() -> { { path, label } },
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
  -- Sections: every box the bags can show, in the bags' order, one row each (Robot 2026-12-08): the TSM groups' boxes
  -- (Equipment, Quest and Keys included) and the ones that are no group (Suggest, Other, Junk, Full Inventory). A
  -- checkbox shows or hides it (a group's is its eye in the Group Picker); the list next to it ticks Suggest's parts
  -- or a group's subgroups; the handle drags it to a new place, and a group moves in TSM too (M.PlaceBox).
  -- The rows are made once and refilled whenever the page loads, so a group made or deleted in TSM shows up.
  anchor = page:Header(anchor, "Sections")
  page:TipOver(anchor, "Sections", "Everything your bags show, in their order. Drag a row by its handle to move it. " ..
    "A TSM group moves in TSM too (a number in front of its name there) and waits for Resync and reload, like any " ..
    "group move.")
  local partsOf = {} -- Suggest's parts, { { path = key, label }, ... }
  for _, row in ipairs(M.SECTION_LIST.rows()) do
    if row.parent then
      partsOf[row.parent] = partsOf[row.parent] or {}
      table.insert(partsOf[row.parent], { path = row.key, label = row.label })
    end
  end
  page.sectionChecks, page.sectionLists = {}, {}
  page.groupChecks, page.groupLists, page.groupHolders, page.groupGrips = {}, {}, {}, {}
  page.boxHolders, page.boxGrips, page.boxLists = {}, {}, {}
  local boxes = {} -- M.PageBoxes() as the page last loaded it
  local function IsShown(box)
    if not box then return false end
    if box.rowKey then return M.IsRowShown(box.rowKey) end
    if box.path then return M.IsGroupShown(box.path) end
    return M.IsRowShown("all") -- (Full Inventory with no group behind it)
  end
  local function TipOf(box)
    if not box then return "" end
    local tip
    if box.rowKey then
      tip = M.SectionTip(box.rowKey)
    elseif box.path then
      tip = "A TSM group: its box in your bags, and its eye in the Group Picker. The groups under it are in the list."
    else
      tip = "Every slot, each in its real bag spot.\nOff: no Full Inventory box in your bags."
    end
    local drag = box.group and "Drag the handle to move it, here and in TSM." or "Drag the handle to move it."
    return tip .. "\n" .. drag
  end
  local function ListItems(box)
    if not box then return {} end
    if box.list == "parts" then return partsOf.suggest or {} end
    if box.list == "role" then return M.RoleGroupSubs(box.rowKey) end
    if box.list == "group" then return box.subs or {} end
    return {}
  end
  -- Dragging a row by its grip: the ghost follows the cursor, the gold line shows where it lands
  local ghost = Options.DragGhost(GHOST_WIDTH)
  local marker = Options.DropMarker(page.panel, BOX_ROW_WIDTH)
  local dragFrame = CreateFrame("Frame", nil, page.panel)
  dragFrame:Hide()
  local draggedSlot
  -- Where a row dropped now would land: the box it goes next to and whether below it, and the row the line is on
  local function DropSpot()
    if not GetCursorPosition then return nil end
    local _, cursorY = GetCursorPosition()
    local last
    for slot = 1, BOX_ROWS do
      local holder, box = page.boxHolders[slot], boxes[slot]
      if not box then break end
      local _, centerY = holder:GetCenter()
      local scale = holder:GetEffectiveScale()
      if type(centerY) == "number" and type(scale) == "number" and scale > 0 and cursorY / scale > centerY then
        return box.key, false, holder
      end
      last = slot
    end
    if last then return boxes[last].key, true, page.boxHolders[last] end
  end
  local function EndDrag()
    draggedSlot = nil
    ghost:Hide()
    marker:Hide()
    dragFrame:Hide()
  end
  dragFrame:SetScript("OnUpdate", Core.Guard(M, "dragging a row of the bags' sections", function()
    if not (draggedSlot and GetCursorPosition) then return end
    local cursorX, cursorY = GetCursorPosition()
    local scale = UIParent:GetEffectiveScale()
    ghost:ClearAllPoints()
    ghost:SetPoint("LEFT", UIParent, "BOTTOMLEFT", cursorX / scale + GHOST_CURSOR_GAP, cursorY / scale)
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
    local box = draggedSlot and boxes[draggedSlot]
    local beside, below = DropSpot()
    EndDrag()
    if box and beside and M.PlaceBox(box.key, beside, below) then
      M.SectionsChanged()
      page:Reload()
    end
  end
  -- The rows' boxes, read again before any row loads (a row's checkbox loads before its own loader, so the first row
  -- once read the list from the last time the page loaded: Equipment showed unticked, UAT 1zb r5 step 7)
  local readingBoxes = false -- (the page itself is reading the groups: it needs no second reload for them)
  page:Loader(function()
    readingBoxes = true
    boxes = M.PageBoxes()
    readingBoxes = false
    for _, map in ipairs({ page.sectionChecks, page.sectionLists, page.groupChecks, page.groupLists,
        page.groupHolders, page.groupGrips }) do
      for key in pairs(map) do map[key] = nil end
    end
    for index, box in ipairs(boxes) do
      local holder = page.boxHolders[index]
      if not holder then break end
      local check, list = holder.check, page.boxLists[index]
      if box.rowKey then
        page.sectionChecks[box.rowKey] = check
        if box.list then page.sectionLists[box.rowKey] = list end
      elseif box.path then
        table.insert(page.groupChecks, check)
        table.insert(page.groupLists, list)
        table.insert(page.groupHolders, holder)
        table.insert(page.groupGrips, page.boxGrips[index])
      end
    end
  end)
  for slot = 1, BOX_ROWS do
    local holder = page:CheckRow(anchor, "", function() return IsShown(boxes[slot]) end, function(on)
      local box = boxes[slot]
      if not box then return end
      if box.rowKey then
        M.SECTION_LIST.set(box.rowKey, on)
      elseif box.path then
        M.SetGroupBranchShown(box.path, on)
        M.SectionsChanged()
      else -- (Full Inventory with no group behind it)
        M.SetRowShown("all", on)
        M.SectionsChanged()
      end
    end, function() page:Reload() end, nil, "global.hidden (a section) or global.shown (a group)")
    Options.AddTip(holder.check, nil, function() return TipOf(boxes[slot]) end, M)
    page:TipOver(holder.label, nil, function() return TipOf(boxes[slot]) end)
    local rowHeight = holder:GetHeight()
    local subs = SubList(page, holder, rowHeight, "picking which parts or subgroups show in the bags",
      function() return ListItems(boxes[slot]) end,
      function(path)
        local box = boxes[slot]
        if box and box.list == "parts" then return M.IsRowShown(path) end
        return M.IsGroupShown(path)
      end,
      function(path, on)
        local box = boxes[slot]
        if box and box.list == "parts" then M.SECTION_LIST.set(path, on) else M.SetGroupShown(path, on) end
        M.SectionsChanged()
        page:Reload()
      end)
    local grip = Options.Grip(holder, Core.Guard(M, "dragging a row of the bags' sections", function()
      local box = boxes[slot]
      if not box then return end
      draggedSlot = slot
      ghost.text:SetText(box.label)
      ghost:Show()
      dragFrame:Show()
    end), Core.Guard(M, "dropping a row of the bags' sections", StopDrag))
    grip:SetPoint("LEFT", holder, "LEFT", SUBGROUP_LEFT + SUBGROUP_WIDTH + GRIP_GAP, 0)
    page.boxHolders[slot], page.boxGrips[slot], page.boxLists[slot] = holder, grip, subs
    -- (an unused row folds away to nothing, so the page ends right after the last box)
    page:Loader(function()
      local box = boxes[slot]
      holder:SetShown(box ~= nil)
      holder:SetHeight(box and rowHeight or 1)
      holder.label:SetShown(box ~= nil)
      holder.label:SetText(box and box.label or "")
      holder.check:SetShown(box ~= nil) -- (Full Inventory too, Robot after UAT 1zb r8 N5)
      -- (a row with nothing to pick shows no list; Suggest's parts are always there. Robot, UAT 1zb r5 N4)
      subs:SetShown(box ~= nil and box.list ~= nil and (box.list == "parts" or #ListItems(box) > 0))
      grip:SetShown(box ~= nil)
      subs:Refresh()
    end)
    anchor = holder
  end
  -- (an eye changed in a group tree: the checkboxes above follow it now, not at the next open)
  Core.UI.OnGroupToggleChanged(function() page:Reload() end)
  -- (a group moved, waiting for Resync and reload: the rows follow the waiting order now, like the bags and the Group
  -- Picker, not after the reload; UAT 1zb r8 step 8d)
  function M.GroupsMoved()
    if readingBoxes or not (page.panel and page.panel:IsVisible()) then return end
    page:Reload()
  end
  page:Register()
end
