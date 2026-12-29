-- RT Bags: its settings page

local _, ns = ...
local Core, M, S = ns.Core, ns.RTBags, ns.Suite
local Options, UI = Core.Options, Core.UI

local TURN_OFF_WIDTH, TURN_OFF_HEIGHT = 320, 22 -- the "Turn off <addon>" button, at its narrowest
local TURN_OFF_POPUP = "ROBOTOOLS_RTBAGS_TURN_OFF_OTHER"
local SECTIONS_WIDTH = 400 -- with room for a scrollbar, though it never scrolls: the page does
local SECTIONS_OPEN_LEVELS = 0 -- every group shut, like the Group Picker
local SORT_WIDTH = 260
local SORT_TIP = "Select when your bags will be sorted."
local ITEM_GROUPS = "Item Groups"

--- Title a row's tip by what a click does, the same here and on the Group Picker's eyes
local function SwitchTitle(_, isOn)
  return isOn and UI.HIDE_IN_BAGS or UI.SHOW_IN_BAGS
end

M.GROUP_TOGGLE.titleFor = SwitchTitle
M.VIEW_ROWS.titleFor = SwitchTitle

local COULD_NOT_TURN_OFF = "Couldn't turn it off here."

--- Turn another bag addon off and reload, inside the click that asked for it (UI.Reload)
local function TurnOffAndReload(name)
  if M.TurnOffOtherBagAddon(name) then
    Core.UI.Reload()
  else
    M:Print(COULD_NOT_TURN_OFF)
  end
end

-- The page's Turn off button asks first
Core.UI.Confirm(
  TURN_OFF_POPUP,
  "Turn off %s for all your characters and reload?\n\nRT Bags takes over "
    .. "your bags. You can turn it back on in the AddOns list.",
  function(_, name) TurnOffAndReload(name) end,
  { accept = "Turn off and reload", module = M, context = "turning off another bag addon" }
)

local NOTE_WIDTH = 460 -- the note under RT Bags' box on the setup panel

--- Get the other bag addon the tour turns off as it finishes, or nil
local function OtherAddonToTurnOff()
  local name = M.otherAddon or M.OtherBagAddon()
  return name and M.ShouldAskToTurnOff(name) and name or nil
end

--- Write what the note says, or nil when there's nothing to say
local function SetupNote()
  local name = OtherAddonToTurnOff()
  if name then
    return ("%s goes off when the tour finishes so RT Bags can take your bags. Untick RT Bags to keep it."):format(name)
  end

  local other = M.otherAddon or M.OtherBagAddon()
  if other and not M.CanTurnOff(other) then
    return M.OtherBagAddonNote()
  end
end

-- The tour's row under RT Bags' box. Unticking RT Bags keeps the other addon
S.AddSetupRow(M, {
  key = "otherbags",
  order = 1,
  underModule = true,
  --- The value isn't used: apply asks the game again
  fill = function() return OtherAddonToTurnOff() or false end,
  plan = function()
    local name = OtherAddonToTurnOff()
    if name then
      return { reload = true, line = ("Turn off %s for all your characters."):format(name) }
    end
  end,
  apply = function()
    local name = OtherAddonToTurnOff()
    if name and not M.TurnOffOtherBagAddon(name) then
      return ("%s: %s"):format(name, COULD_NOT_TURN_OFF)
    end
  end,
  shown = function() return SetupNote() ~= nil end,
  build = function(parent)
    local note = Options.Note(parent, NOTE_WIDTH)
    function note.Refresh() note:Set(SetupNote(), "warn") end
    return note
  end,
})

--- The page, top to bottom. Each part hangs under what the one before it returns

--- Add the module's line, and with another bag addon on, why nothing happens and a button that turns it off
local function AddOtherAddonNote(page)
  local description = page:Text(page.title, Options.ModuleLine(M), nil, -8)
  local status = page:Note(description, "", nil, -8)
  page.status = status
  local turnOff = Options.SmallButton(page.panel, "", TURN_OFF_WIDTH)
  turnOff:SetPoint("TOPLEFT", status, "BOTTOMLEFT", 0, -6)
  turnOff:SetScript(
    "OnClick",
    Core.Guard(M, "asking to turn off another bag addon", function()
      local other = M.otherAddon or M.OtherBagAddon()
      if M.CanTurnOff(other) then
        Core.UI.ShowConfirm(TURN_OFF_POPUP, other, nil, other)
      end
    end)
  )
  Options.AddTip(
    turnOff,
    nil,
    "Turns it off for every character on this account, then reloads so "
      .. "RT Bags takes over. You can turn it back on in the AddOns list.",
    M
  )
  page.turnOff = turnOff
  page:Loader(function()
    local other = M.otherAddon or M.OtherBagAddon()
    local note = M.OtherBagAddonNote()
    status:Set(note, "bad")
    -- Not while the tour runs: its Finish turns the addon off
    local canTurnOff = M.CanTurnOff(other) and not S.IsGuided()
    turnOff:SetText(canTurnOff and ("Turn off %s for all characters and reload"):format(other) or "")
    -- As wide as its text needs, with the addon's name in it
    Options.FitButton(turnOff, TURN_OFF_WIDTH)
    turnOff:SetShown(canTurnOff)
    turnOff:SetHeight(canTurnOff and TURN_OFF_HEIGHT or 1) -- folded away, so what's below moves up
  end)

  return turnOff
end

--- Add when the bags sort, whether that tidies the real bags too, and a box for each mark on the squares
local function AddLookSection(page, anchor)
  anchor = page:Header(anchor, Options.LOOK_AND_FEEL, -10)
  local sortLabel = page:Text(anchor, "Sort", "text", -6)
  page:TipOver(sortLabel, nil, SORT_TIP)
  page.sortLabel = sortLabel
  -- The dropdown shows each mode's label and hands back its key
  local sortModes = {}
  for index, mode in ipairs(M.SORT_MODES) do
    sortModes[index] = { text = M.SORT_LABELS[mode], value = mode }
  end

  local sortDropdown, refreshSortDropdown
  local function PickSort(mode)
    Core.SafeCall(M, "saving when your bags sort", function()
      if M.SORT_LABELS[mode] then
        M.db.global.autoSort = mode
      end
      refreshSortDropdown()
    end)
  end

  sortDropdown, refreshSortDropdown = Options.Dropdown(page.panel, SORT_WIDTH, "Sort", function()
    return sortModes
  end, function(mode)
    return M.SortMode() == mode
  end, PickSort)

  sortDropdown:SetPoint("TOPLEFT", sortLabel, "BOTTOMLEFT", 0, -4)
  Options.AddTip(sortDropdown, nil, SORT_TIP, M)
  page.sortDropdown, page.PickSort = sortDropdown, PickSort
  page:Loader(refreshSortDropdown)
  local afterSort = page:Marker(sortLabel, 0, -34) -- under the dropdown

  anchor = page:CheckRow(
    afterSort,
    "Also tidy your real WoW bags",
    function() return M.TidyOn() end,
    function(on) -- nothing saved means on
      if on then
        M.db.global.tidy = nil
      else
        M.db.global.tidy = false
      end
    end,
    nil,
    {
      toggles = "tidying your real WoW bags",
      text = "Moves the actual items in your WoW bags and bank: stacks combine, special bags fill first.",
    },
    "global.tidy (nothing saved = on)"
  )
  page.tidyCheck = anchor.check

  --- Add the box for one of our marks on the squares
  local function MarkRow(after, label, setting, IsOn, toggles, text)
    return page:CheckRow(after, label, IsOn, function(on) -- nothing saved means on
      if on then
        M.db.global[setting] = nil
      else
        M.db.global[setting] = false
      end
    end, function()
      M.RefreshAll(false)
    end, { toggles = toggles, text = text }, ("global.%s (nothing saved = on)"):format(setting))
  end

  anchor = MarkRow(
    anchor,
    "Highlight newly looted items",
    "newItemGlow",
    M.NewItemGlowOn,
    "the new loot highlight",
    "New loot glows until you hover it or close your bags."
  )
  page.glowCheck = anchor.check
  anchor = MarkRow(
    anchor,
    "Highlight items you can't use",
    "unusableMark",
    M.UnusableMarkOn,
    "the can't-use highlight",
    "Items you can't use get a red edge and glow."
  )
  page.unusableCheck = anchor.check
  anchor = MarkRow(
    anchor,
    "Dim items whose group is open",
    "dimShownAbove",
    M.DimShownAboveOn,
    "the dimming in Full Inventory",
    "In Full Inventory, items already showing in an open group above are dimmed."
  )
  page.dimCheck = anchor.check
  anchor = MarkRow(
    anchor,
    "Mark Equipment items",
    "setMark",
    M.SetMarkOn,
    "the Equipment mark",
    "A small shield marks the items you keep as Equipment, like gear from your equipment sets."
  )
  page.setMarkCheck = anchor.check
  return anchor
end

--- Add Item Groups: every box the bags can show, as a tree in their order. A row's checkbox is its eye
local function AddSectionsTree(page, anchor)
  anchor = page:Header(anchor, ITEM_GROUPS)
  page:TipOver(
    anchor,
    ITEM_GROUPS,
    "Everything your bags show, in their order. Tick a row to show it in your "
      .. "bags. Drag a row onto the top or bottom edge of one beside it to move it there. A TSM group moves in TSM "
      .. "too (a number in front of its name there) and waits for Sync, like any group move. A gray row has no "
      .. "TSM group yet: Sync makes it."
  )
  local reading = false -- the page itself is reading the groups, so it needs no reload for them
  local opened = false -- the first load opens the tree shut, later ones keep what's open
  local tree
  tree = Core.UI.GroupTree(page.panel, {
    width = SECTIONS_WIDTH,
    module = M,
    model = Core.FileSystem.TreeModel(),
    noSearch = true,
    fitRows = true,
    listName = "Item Groups list",
    toggleStyle = "checkbox",
    groupToggle = M.GROUP_TOGGLE,
    viewRows = M.VIEW_ROWS,
    openLevels = SECTIONS_OPEN_LEVELS,
    folds = M.FOLDS, -- a group folds here and in the bags at once
    context = "showing the bags' sections",
    onPlaceGroup = function(path, beside, below)
      if M.PlaceGroup(path, beside, below) then
        M.SectionsChanged()
        tree:Reload()
      end
    end,
    canPlaceGroup = function(path, beside, below)
      return M.CanPlaceGroup(path, beside, below)
    end,
    --- The page is as tall as the tree needs, so it follows a group opening or shutting
    onLayout = function() page:Relayout() end,
  })
  tree:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -6)
  page.sectionsTree = tree
  page:Loader(function()
    reading = true
    if opened then
      tree:Reload()
    else
      tree:Open(nil)
    end

    opened = true
    reading = false
  end)

  --- Reload the page when a group moves, so its rows follow the order waiting for Sync
  function M.GroupsMoved()
    if reading or not (page.panel and page.panel:IsVisible()) then
      return
    end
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
  -- Item Groups is no stop of the tour: RoboTools' groups reach TSM only with its Finish and the reload
  S.AddSetupStep(
    M,
    { Options.LOOK_AND_FEEL },
    { [Options.LOOK_AND_FEEL] = "When your bags sort, and the marks RT Bags puts on your items." },
    "Type /rts bags to pick the groups your bags show."
  )
end
