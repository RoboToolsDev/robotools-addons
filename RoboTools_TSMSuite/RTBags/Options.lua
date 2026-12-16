-- RT Bags: options page (a child of the Suite's page). Short: the windows explain themselves; help is in
-- tooltips.

local _, ns = ...
local Core, M, S = ns.Core, ns.RTBags, ns.Suite
local Options, UI = Core.Options, Core.UI

local TURN_OFF_WIDTH, TURN_OFF_HEIGHT = 320, 22 -- the "Turn off <other bag addon>" button, at its narrowest
local TURN_OFF_PAD = 12 -- the room each side of its text when the text is wider than that
local TURN_OFF_POPUP = "ROBOTOOLS_RTBAGS_TURN_OFF_OTHER"
local SECTIONS_WIDTH = 400 -- the Item Groups tree (its scrollbar room included: it never scrolls, the page does)
local SECTIONS_OPEN_LEVELS = 0 -- it opens with every group shut, like the Group Picker
local SORT_WIDTH = 260 -- the sort dropdown
local SORT_TIP = "Select when your bags will be sorted." -- Sort's hover, on its label and its dropdown
local ITEM_GROUPS = "Item Groups" -- the tree's section (the guided setup lights it by this header)

-- Every switch for a box in the bags titles its tip by what a click does: "Hide in bags" while it's on, "Show in
-- bags" while it's off. Set on the two offers here (the logic files never name a window's words), so the Group
-- Picker's eyes and the page's Item Groups all read the same.
local function SwitchTitle(_, isOn) return isOn and UI.HIDE_IN_BAGS or UI.SHOW_IN_BAGS end
M.GROUP_TOGGLE.titleFor = SwitchTitle
M.VIEW_ROWS.titleFor = SwitchTitle

local COULD_NOT_TURN_OFF = "Couldn't turn it off here."

-- Turns another bag addon off and reloads right away (inside the click that asked for it: UI.Reload with nothing,
-- see UI.Reload)
local function TurnOffAndReload(name)
  if M.TurnOffOtherBagAddon(name) then Core.UI.Reload() else M:Print(COULD_NOT_TURN_OFF) end
end

-- The page's Turn off button asks first
Core.UI.Confirm(TURN_OFF_POPUP, "Turn off %s for all your characters and reload?\n\nRT Bags takes over " ..
  "your bags. You can turn it back on in the AddOns list.", function(_, name) TurnOffAndReload(name) end,
  { accept = "Turn off and reload", module = M, context = "turning off another bag addon" })

-- The setup's row under RT Bags' box in the Suite page's Modules while the guided setup runs (underModule: the Suite
-- draws it there; /rts setup; at login it's only a chat line, Takeover.lua: nothing of ours pops up on its own): with
-- another bag add-on on, one line says Set up turns it off in its reload. RT Bags unticked keeps it (the row is only
-- shown and asked while RT Bags is ticked). ElvUI's bags can't be turned off from here: the line says where instead.
-- Its value is unused: what it does is read from the game at Set up.
local NOTE_WIDTH = 460 -- the note line under RT Bags' box on the setup panel
local function OtherAddonToTurnOff()
  local name = M.otherAddon or M.OtherBagAddon()
  return name and M.ShouldAskToTurnOff(name) and name or nil
end
-- What the note says, or nil when there's nothing to say (no other bag add-on, or one kept before)
local function SetupNote()
  local name = OtherAddonToTurnOff()
  if name then
    return ("%s goes off in the reload so RT Bags can take your bags. Untick RT Bags to keep it."):format(name)
  end
  local other = M.otherAddon or M.OtherBagAddon()
  if other and not M.CanTurnOff(other) then return M.OtherBagAddonNote() end
end
S.AddSetupRow(M, { key = "otherbags", order = 1, underModule = true,
  fill = function() return OtherAddonToTurnOff() or false end,
  plan = function()
    if OtherAddonToTurnOff() then return { reload = true } end
  end,
  apply = function()
    local name = OtherAddonToTurnOff()
    if name and not M.TurnOffOtherBagAddon(name) then return ("%s: %s"):format(name, COULD_NOT_TURN_OFF) end
  end,
  shown = function() return SetupNote() ~= nil end,
  build = function(parent)
    local note = Options.Note(parent, NOTE_WIDTH) -- (a warn note; note.text is its words)
    function note.Refresh() note:Set(SetupNote(), "warn") end
    return note
  end,
})

-- The setup's RT Bags step, Item Groups (drawn on this page in place of the tree while the guided setup runs, which
-- saves at once): "Use RT Default Item Groups"; unticked, RoboTools' default boxes, each with its switch, and for a
-- new player a grip to put them in an order of their own, which the setup's TSM Apply makes the groups in. Its value
-- and what Set up does with it: BoxOrder.lua's M.SetupGroupsFill / M.ApplySetupGroups. Runs before the TSM row (its
-- order), so the Apply has the order. Every change makes a new value through set(): the draft keeps only what set()
-- was given (S.FreshenSetupDraft refills a row nobody picked in).
local DEFAULTS_LABEL = "Use RT Default Item Groups"
local DEFAULTS_TIP = "On: RoboTools' groups as it sets them, all shown but Junk. Untick to pick which show, and " ..
  "their order on a first setup."
local DEFAULTS_THING = "RT Default Item Groups" -- (the box's tip title: "Enable / Disable <thing>")
local SETUP_LIST_WIDTH = 300 -- the default boxes' list
local SETUP_CONTEXT = "picking the item groups in the setup"

-- A copy of the step's value, to change and hand to set()
local function CopyValue(value)
  local copy = { defaults = value.defaults, shown = {} }
  for key, on in pairs(value.shown or {}) do copy.shown[key] = on end
  if value.order then
    copy.order = {}
    for index, key in ipairs(value.order) do copy.order[index] = key end
  end
  return copy
end

S.AddSetupRow(M, { key = "groups", order = 5,
  fill = function() return M.SetupGroupsFill(S.SetupPending()) end,
  plan = function(value)
    local switches, order = M.SetupGroupsChanges(value)
    if #switches > 0 or order then return {} end
  end,
  apply = function(value) M.ApplySetupGroups(value) end,
  build = function(parent, get, set)
    local page = M.optionsPage
    local function Value() return get() or M.SetupGroupsFill(S.SetupPending()) end
    local frame = CreateFrame("Frame", nil, parent)
    frame:SetSize(SETUP_LIST_WIDTH, Options.CHECKBOX_ROW)
    local box = UI.Checkbox(frame, nil, M)
    UI.SetDevName(box, DEFAULTS_LABEL)
    box:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    local label = Core.Theme.Text(frame:CreateFontString(nil, "ARTWORK"), "text")
    label:SetPoint("LEFT", box, "RIGHT", 6, 0)
    label:SetText(DEFAULTS_LABEL)
    Options.AddTip(box, function() return Options.ToggleTitle(DEFAULTS_THING, box:GetChecked() and true or false) end,
      DEFAULTS_TIP, M, label)
    -- (ticked: every box shown, a new player's order back to the default; unticked: the list, as it was)
    box:SetScript("OnClick", Core.Guard(M, SETUP_CONTEXT, function(self)
      local value = Value()
      if self:GetChecked() then
        local defaults = M.SetupGroupsDefaults(value)
        M.HandOverSetupOrder(defaults)
        set(defaults)
      else
        local copy = CopyValue(value)
        copy.defaults = false
        set(copy)
      end
    end))
    local list = Options.ReorderList(page, box, { parent = frame, width = SETUP_LIST_WIDTH, module = M,
      context = SETUP_CONTEXT,
      items = function()
        local value, items = get(), {}
        if not value then return items end
        for index, key in ipairs(value.order or M.DefaultBoxOrder()) do
          items[index] = { key = key, label = M.BoxLabel(key) }
        end
        return items
      end,
      -- (a new player's only: a rerun's rows have no grip, and its reordering stays on this page's tree)
      move = function(key, toIndex)
        local copy = CopyValue(Value())
        if not copy.order then return end
        for index, listed in ipairs(copy.order) do
          if listed == key then
            table.remove(copy.order, index)
            break
          end
        end
        table.insert(copy.order, math.max(1, math.min(toIndex, #copy.order + 1)), key)
        M.HandOverSetupOrder(copy) -- (so the setup's TSM preview numbers the groups the same way)
        set(copy, true)
      end,
      switch = {
        isOn = function(key) return Value().shown[key] ~= false end,
        set = function(key, on)
          local copy = CopyValue(Value())
          copy.shown[key] = on and true or false
          set(copy, true)
        end,
        title = SwitchTitle,
        tip = function(key) return M.SectionTip(M.RowKeyOf(key)) end,
      } })
    function frame.Refresh()
      local value = Value()
      box:SetChecked(value.defaults and true or false)
      local listShown = not value.defaults
      list:SetShown(listShown)
      if listShown then
        list.Refresh()
        for _, row in ipairs(list.rows) do
          if row.grip then row.grip:SetShown(value.order ~= nil) end
        end
      end
      frame:SetHeight(Options.CHECKBOX_ROW + (listShown and 6 + (tonumber(list:GetHeight()) or 0) or 0))
    end
    frame.box, frame.list = box, list
    return frame
  end,
})

-- ============================================================================
-- The page: M.CreateOptions, in the parts it adds top to bottom. Each hangs under what the one before it returns.
-- ============================================================================

-- What the module is (a short line under the title, like every other page), then, with another bag addon on: why
-- nothing happens, and one button that turns it off for every character (asks, then reloads). Folded to nothing
-- when there's none, so the first section starts right under it.
local function AddOtherAddonNote(page)
  local description = page:Text(page.title, Options.ModuleLine(M), nil, -8)
  local status = page:Note(description, "", nil, -8) -- (a bad note: another bag addon keeps RT Bags off)
  page.status = status
  local turnOff = Options.SmallButton(page.panel, "", TURN_OFF_WIDTH)
  turnOff:SetPoint("TOPLEFT", status, "BOTTOMLEFT", 0, -6)
  turnOff:SetScript("OnClick", Core.Guard(M, "asking to turn off another bag addon", function()
    local other = M.otherAddon or M.OtherBagAddon()
    if M.CanTurnOff(other) then Core.UI.ShowConfirm(TURN_OFF_POPUP, other, nil, other) end
  end))
  Options.AddTip(turnOff, nil,"Turns it off for every character on this account, then reloads so " ..
    "RT Bags takes over. You can turn it back on in the AddOns list.", M)
  page.turnOff = turnOff
  page:Loader(function()
    local other = M.otherAddon or M.OtherBagAddon()
    local note = M.OtherBagAddonNote()
    status:Set(note, "bad")
    -- (hidden while the guided setup runs, which turns nothing off before Set up: the note under RT Bags' box in the
    -- Suite page's Modules says what Set up does)
    local canTurnOff = M.CanTurnOff(other) and not S.IsGuided()
    turnOff:SetText(canTurnOff and ("Turn off %s for all characters and reload"):format(other) or "")
    -- (as wide as its text needs, the add-on's name in it: "Baganator" ran past the edge, T45)
    local textWidth = tonumber(turnOff.label:GetStringWidth()) or 0
    turnOff:SetWidth(math.max(TURN_OFF_WIDTH, textWidth + 2 * TURN_OFF_PAD))
    turnOff:SetShown(canTurnOff)
    turnOff:SetHeight(canTurnOff and TURN_OFF_HEIGHT or 1) -- (folded away, the sections below move up)
  end)
  return turnOff
end

-- Look and Feel (saves right away), the same name as the Suite page's look section. Sort is its first part: a white
-- "Sort" over the dropdown (like RT Tooltip's "Show Tooltip"; no header of its own), then whether a sort also tidies
-- the real bags. Then a box for each mark of ours on the squares, the new-loot glow first.
local function AddLookSection(page, anchor)
  anchor = page:Header(anchor, Options.LOOK_AND_FEEL, -10)
  local sortLabel = page:Text(anchor, "Sort", "text", -6)
  page:TipOver(sortLabel, nil, SORT_TIP)
  page.sortLabel = sortLabel
  -- The dropdown shows each mode's label on screen and hands back its key ("open" / "button")
  local sortModes = {}
  for index, mode in ipairs(M.SORT_MODES) do sortModes[index] = { text = M.SORT_LABELS[mode], value = mode } end
  local sortDropdown, refreshSortDropdown
  local function PickSort(mode)
    Core.SafeCall(M, "saving when your bags sort", function()
      if M.SORT_LABELS[mode] then M.db.global.autoSort = mode end
      refreshSortDropdown()
    end)
  end
  -- (drafted: while the guided setup runs a pick waits for Set up)
  sortDropdown, refreshSortDropdown = Options.Dropdown(page.panel, SORT_WIDTH, "Sort",
    function() return sortModes end,
    function(mode) return M.SortMode() == mode end,
    PickSort, true)
  sortDropdown:SetPoint("TOPLEFT", sortLabel, "BOTTOMLEFT", 0, -4)
  Options.AddTip(sortDropdown, nil, SORT_TIP, M)
  page.sortDropdown, page.PickSort = sortDropdown, PickSort
  page:Loader(refreshSortDropdown)
  local afterSort = page:Marker(sortLabel, 0, -34) -- (under the dropdown)

  -- Whether a sort also moves items in the real bags (Tidy.lua); on unless turned off
  anchor = page:CheckRow(afterSort, "Also tidy your real WoW bags",
    function() return M.TidyOn() end,
    function(on) -- on = nothing saved
      if on then M.db.global.tidy = nil else M.db.global.tidy = false end
    end,
    nil,
    { toggles = "tidying your real WoW bags",
      text = "Moves the actual items in your WoW bags and bank: stacks combine, special bags fill first." },
    "global.tidy (nothing saved = on)")
  page.tidyCheck = anchor.check

  -- Then a box for each mark RT Bags paints on the game's squares (every mark of ours can be turned off;
  -- Blizzard's own, like the quality border, stay as the game draws them). All on unless turned off; each box reads
  -- the same reader the squares do (SlotInfo.lua).
  local function MarkRow(after, label, setting, IsOn, toggles, text)
    return page:CheckRow(after, label, IsOn,
      function(on) -- on = nothing saved
        if on then M.db.global[setting] = nil else M.db.global[setting] = false end
      end,
      function() M.RefreshAll(false) end,
      { toggles = toggles, text = text },
      ("global.%s (nothing saved = on)"):format(setting))
  end
  anchor = MarkRow(anchor, "Highlight newly looted items", "newItemGlow", M.NewItemGlowOn, "the new loot highlight",
    "New loot glows until you hover it or close your bags.")
  page.glowCheck = anchor.check
  anchor = MarkRow(anchor, "Highlight items you can't use", "unusableMark", M.UnusableMarkOn,
    "the can't-use highlight", "Items you can't use get a red edge and glow.")
  page.unusableCheck = anchor.check
  anchor = MarkRow(anchor, "Dim items whose group is open", "dimShownAbove", M.DimShownAboveOn,
    "the dimming in Full Inventory", "In Full Inventory, items already showing in an open group above are dimmed.")
  page.dimCheck = anchor.check
  anchor = MarkRow(anchor, "Mark Equipment items", "setMark", M.SetMarkOn, "the Equipment mark",
    "A small shield marks the items you keep as Equipment, like gear from your equipment sets.")
  page.setMarkCheck = anchor.check
  return anchor
end

-- Item Groups: every box the bags can show, in the bags' order, as a tree that reads like the Group Picker's: the TSM
-- groups (Equipment, Quest and Keys included) with their subgroups under them, and the boxes that are no group
-- (Suggest with Vendor, Disenchant and AH under it, Other, Junk, Full Inventory, and a default box whose group was
-- deleted or not made yet: gray, its checkbox still works). No Suggestion is the last row under Suggest, its group
-- built or not (BoxOrder.lua's VIEW_ROWS). A row's checkbox is its eye in the Group Picker (one setting); a row
-- dropped on the edge of one beside it goes there, and a group moves in TSM too.
local function AddSectionsTree(page, anchor)
  anchor = page:Header(anchor, ITEM_GROUPS)
  page:TipOver(anchor, ITEM_GROUPS, "Everything your bags show, in their order. Tick a row to show it in your " ..
    "bags. Drag a row onto the top or bottom edge of one beside it to move it there. A TSM group moves in TSM " ..
    "too (a number in front of its name there) and waits for Sync, like any group move. A gray row has no " ..
    "TSM group yet: Sync makes it.")
  local reading = false -- (the page itself is reading the groups: it needs no second reload for them)
  local opened = false -- (the first load opens the tree with its groups shut; the next ones keep what's open)
  local tree
  tree = Core.UI.GroupTree(page.panel, { width = SECTIONS_WIDTH, module = M, noSearch = true, fitRows = true,
    listName = "Item Groups list",
    toggleStyle = "checkbox", groupToggle = M.GROUP_TOGGLE, viewRows = M.VIEW_ROWS, openLevels = SECTIONS_OPEN_LEVELS,
    context = "showing the bags' sections",
    onPlaceGroup = function(path, beside, below)
      if M.PlaceGroup(path, beside, below) then
        M.SectionsChanged()
        tree:Reload()
      end
    end,
    canPlaceGroup = function(path, beside, below) return M.CanPlaceGroup(path, beside, below) end,
    -- (the tree is as tall as its rows: the page and its box follow it when a group opens or shuts)
    onLayout = function() page:Relayout() end })
  tree:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -6)
  page.sectionsTree = tree
  -- (while the guided setup runs the setup's list takes the tree's place: the tree saves its switches and moves at
  -- once)
  local setupList = S.SetupRowFrame("groups", page.panel, function() page:Reload() end)
  if setupList then setupList:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -6) end
  page.setupGroups = setupList
  page:Loader(function()
    local guided = S.IsGuided()
    tree:SetShown(not guided)
    if setupList then
      setupList:SetShown(guided)
      if guided then setupList.Refresh() end
    end
    if guided then return end
    reading = true
    if opened then tree:Reload() else tree:Open(nil) end
    opened = true
    reading = false
  end)
  -- (a group moved, waiting for Sync: the rows follow the waiting order now, like the bags and the Group
  -- Picker, not after the reload)
  function M.GroupsMoved()
    if reading or not (page.panel and page.panel:IsVisible()) then return end
    page:Reload()
  end
  return tree
end

function M.CreateOptions()
  local page = Options.NewPage(M, { parent = S.page })
  M.optionsPage = page
  local anchor = AddOtherAddonNote(page)
  anchor = AddLookSection(page, anchor)
  AddSectionsTree(page, anchor)
  page:Register()
  -- (the guided setup's RT Bags step lights these, in the page's order: Sort and the marks, then the default groups)
  S.AddSetupStep(M, { Options.LOOK_AND_FEEL, ITEM_GROUPS })
end
