-- RT Bags: options page (a child of the Suite's page). Short: the windows explain themselves; help is in
-- tooltips.

local _, ns = ...
local Core, M, S = ns.Core, ns.RTBags, ns.Suite
local Options, UI = Core.Options, Core.UI

local TURN_OFF_WIDTH, TURN_OFF_HEIGHT = 320, 22 -- the "Turn off <other bag addon>" button
local TURN_OFF_POPUP = "ROBOTOOLS_RTBAGS_TURN_OFF_OTHER"
local SECTIONS_WIDTH = 400 -- the Item Groups tree (its scrollbar room included: it never scrolls, the page does)
local SECTIONS_OPEN_LEVELS = 0 -- it opens with every group shut, like the Group Picker
local SORT_WIDTH = 260 -- the sort dropdown
local SORT_TIP = "Select when your bags will be sorted." -- Sort's hover, on its label and its dropdown
local NO_SUGGESTION_KEY = "other" -- No Suggestion's section: its switch is a checkbox under the Item Groups tree

-- Every switch for a box in the bags titles its tip by what a click does: "Hide in bags" while it's on, "Show in
-- bags" while it's off. Set on the two offers here (the logic files never name a window's words), so the Group
-- Picker's eyes, the page's Item Groups and the No Suggestion box all read the same.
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

-- The setup panel's row under RT Bags' box (/rts setup; at login it's only a chat line, Takeover.lua: nothing of
-- ours pops up on its own): with another bag add-on on, one line says Set up turns it off in its reload. RT Bags
-- unticked keeps it (the row is only asked while RT Bags is ticked). ElvUI's bags can't be turned off from here: the
-- line says where instead. Its value is unused: what it does is read from the game at Set up.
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
S.AddSetupRow(M, { key = "otherbags", order = 1,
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
    local frame = CreateFrame("Frame", nil, parent)
    frame:SetSize(NOTE_WIDTH, 1)
    local note = Core.Theme.Text(frame:CreateFontString(nil, "ARTWORK"), "text")
    note:SetWidth(NOTE_WIDTH)
    note:SetJustifyH("LEFT")
    note:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    frame.text = note
    function frame.Refresh()
      note:SetText(Options.Code("warn") .. (SetupNote() or "") .. "|r")
      frame:SetHeight(math.max(1, tonumber(note:GetStringHeight()) or 0))
    end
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
  local status = page:Text(description, "", "header", -8)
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
    status:SetText(note and (Options.Code("bad") .. note .. "|r") or "")
    local canTurnOff = M.CanTurnOff(other)
    turnOff:SetText(canTurnOff and ("Turn off %s for all characters and reload"):format(other) or "")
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
  sortDropdown, refreshSortDropdown = Options.Dropdown(page.panel, SORT_WIDTH, "",
    function() return sortModes end,
    function(mode) return M.SortMode() == mode end,
    PickSort)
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

-- No Suggestion's switch: a checkbox under the Item Groups tree, the same setting as a row's switch would be
-- (global.hidden.other) with the same tip, titled by what a click does. It's no row of the tree: No Suggestion is a
-- part of the Suggest box with no TSM group, and once Suggest's group is built the tree has no place under it.
local function AddNoSuggestionRow(page, anchor)
  local row = page:CheckRow(anchor, Core.Config.NO_SUGGESTION,
    function() return M.IsRowShown(NO_SUGGESTION_KEY) end,
    function(on) M.SetRowShown(NO_SUGGESTION_KEY, on) end,
    function() M.SectionsChanged() end,
    nil, "global.hidden.other (true = hidden; nothing saved = shown)")
  local function Title() return SwitchTitle(nil, M.IsRowShown(NO_SUGGESTION_KEY)) end
  local function Text() return M.SectionTip(NO_SUGGESTION_KEY) end
  -- (on the box, like every switch's tip; the label's hover shows the same one, on the box)
  Options.AddTip(row.check, Title, Text, M)
  local labelArea = CreateFrame("Frame", nil, page.panel)
  labelArea:SetAllPoints(row.label)
  row.label.rtTipHover = labelArea
  Options.AddTip(labelArea, Title, Text, M, row.check)
  page.noSuggestionCheck = row.check
  return row
end

-- Item Groups: every box the bags can show, in the bags' order, as a tree that reads like the Group Picker's: the TSM
-- groups (Equipment, Quest and Keys included) with their subgroups under them, and the boxes that are no group
-- (Suggest with Vendor, Disenchant and AH under it, Other, Junk, Full Inventory, and a default box whose group was
-- deleted or not made yet: gray, its checkbox still works). A row's checkbox is its eye in the Group Picker (one
-- setting); a row dropped on the edge of one beside it goes there, and a group moves in TSM too.
local function AddSectionsTree(page, anchor)
  anchor = page:Header(anchor, "Item Groups")
  page:TipOver(anchor, "Item Groups", "Everything your bags show, in their order. Tick a row to show it in your " ..
    "bags. Drag a row onto the top or bottom edge of one beside it to move it there. A TSM group moves in TSM " ..
    "too (a number in front of its name there) and waits for Sync, like any group move. A gray row has no " ..
    "TSM group yet: Sync makes it.")
  local reading = false -- (the page itself is reading the groups: it needs no second reload for them)
  local opened = false -- (the first load opens the tree with its groups shut; the next ones keep what's open)
  local tree
  tree = Core.UI.GroupTree(page.panel, { width = SECTIONS_WIDTH, module = M, noSearch = true, fitRows = true,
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
  page:Loader(function()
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
  anchor = AddSectionsTree(page, anchor)
  AddNoSuggestionRow(page, anchor)
  page:Register()
end
