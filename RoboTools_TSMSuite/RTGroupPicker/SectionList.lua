-- RT Group Picker: what you see, the sidebar's section list (Sidebar.lua makes the sidebar and puts this under
-- the groups). A heading, then one row per part of the bags that isn't a group (as UI.sectionList gives them,
-- with a label row where a second list starts), each with the group tree's eye and its name. A click on a row's
-- name renames it; a right-click opens its menu (Hide / Show, Rename, and Open in Flag Editor on a flag's row).
-- The DNS row also takes an item dropped on it, and its menu adds or removes the sidebar's item.

local _, ns = ...
local Core, M = ns.Core, ns.RTGroupPicker
local UI, Theme = Core.UI, Core.Theme
local SIZE = Theme.SIZE

local LIST_SCROLLBAR_ROOM = 10 -- the list's right edge, for the thin scrollbar (like the group tree's)
local ROW_TIP_GAP = 4 -- between the sidebar's edge and a row's tooltip
local LIST_HEADING_LEFT = 4 -- a label row's text, in from the list's left edge (level with the eyes)

-- Where a row's tooltip goes: off the sidebar, on the side away from the bags, level with the row, so it never
-- covers the rows or their thin scrollbar (a tooltip at the cursor did)
local function PlaceBesidePanel(tooltip, row)
  tooltip:ClearAllPoints()
  tooltip:SetPoint("TOPLEFT", row, "TOPRIGHT", ROW_TIP_GAP, 0)
  local panel = M.panel
  local win = panel and panel.win
  if not win then return end
  local rowLeft, rowRight = tonumber(row:GetLeft()), tonumber(row:GetRight())
  local winLeft, winRight = tonumber(win:GetLeft()), tonumber(win:GetRight())
  if not (rowLeft and rowRight and winLeft and winRight) then return end
  tooltip:ClearAllPoints()
  if panel.onLeft then -- (the sidebar is on the bags' left: the tooltip goes further left)
    tooltip:SetPoint("TOPRIGHT", row, "TOPLEFT", -(rowLeft - winLeft) - ROW_TIP_GAP, 0)
  else
    tooltip:SetPoint("TOPLEFT", row, "TOPRIGHT", (winRight - rowRight) + ROW_TIP_GAP, 0)
  end
end

-- opts.width = the list's width, opts.titleHeight = its heading's height, opts.askName(key, label) = asks for a
-- row's new name (the sidebar's popup), opts.pickedItem() = the item the sidebar is on (item string, link),
-- opts.onListFlag(listFlag, link, toggle) = set the item's hand-set flag ("dns" or "equipment", M.LIST_FLAGS;
-- toggle: add or remove, whichever it needs)
---@param body Frame the sidebar's body
---@param opts table
local function CreateSectionList(body, opts)
  local list = CreateFrame("Frame", nil, body)
  local rowHeight, listWidth, titleHeight = SIZE.tsmRow, opts.width, opts.titleHeight
  local width = listWidth - LIST_SCROLLBAR_ROOM -- (a row)
  list:SetWidth(listWidth)
  -- list.height = what the heading and every row need; list:SetHeight is what it's given (the player can drag
  -- the line above it: less room, and the rows scroll)
  list.rowPool, list.height = {}, 0
  list.title = Theme.Text(list:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  list.title:SetPoint("TOPLEFT", list, "TOPLEFT", 0, 0)
  list.scroll, list.child = UI.ScrollList(list, width)
  list.scroll:SetPoint("TOPLEFT", list, "TOPLEFT", 0, -titleHeight)
  list.scroll:SetPoint("BOTTOMRIGHT", list, "BOTTOMRIGHT", -LIST_SCROLLBAR_ROOM, 0)
  list.headingPool = {} -- the label rows ("Built-in"), by row position
  -- Opens the Flag Editor on a flag, where a module offers it through the core
  local function OpenFlagEditor(flagKey)
    local editor = UI.logicEditor
    if not (editor and flagKey) then return end
    Core.SafeCall(editor.module, "opening a flag in the Flag Editor", editor.open, flagKey)
  end
  -- Flips a row's eye (shows or hides that part of the bags)
  local function FlipRowEye(row)
    local sectionList = UI.sectionList
    if not sectionList then return end
    Core.SafeCall(sectionList.module, "showing or hiding a section of your bags", sectionList.set,
      row.key, not row.isOn)
    list.Refresh()
  end
  -- An item held on the cursor lands on a hand-set flag's row (DNS, Equipment): it goes back to its bag slot and
  -- gets the flag. Returns whether there was an item to drop.
  local function DropOnFlag(row)
    local link = Core.Item.CursorLink()
    if not link then return false end
    Core.Item.ClearCursor()
    opts.onListFlag(row.listFlag, link)
    return true
  end
  -- A right-click on a row: its eye in words, its name, the Flag Editor on a flag's row, and on a hand-set flag's row
  -- Add to / Remove from it for the item the sidebar is on
  local function OpenRowMenu(row)
    local entries = {
      { label = row.isOn and "Hide" or "Show", onPick = function() FlipRowEye(row) end },
      { label = "Rename", onPick = function() opts.askName(row.key, row.label) end },
    }
    local flag = row.listFlag and M.LIST_FLAGS[row.listFlag]
    if flag then
      local itemString, link = opts.pickedItem()
      if itemString then
        entries[#entries + 1] = { label = (flag.has(itemString) and "Remove from " or "Add to ") .. flag.name,
          onPick = function() opts.onListFlag(row.listFlag, link, true) end }
      end
    end
    if row.flagKey and UI.logicEditor then
      entries[#entries + 1] = { label = "Open in Flag Editor", onPick = function() OpenFlagEditor(row.flagKey) end }
    end
    UI.OpenMenu(row, entries, M, "using a row's menu")
  end
  local function RowButton(index)
    local row = list.rowPool[index]
    if row then return row end
    row = CreateFrame("Button", nil, list.child)
    row:SetSize(width, rowHeight)
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp") -- (left renames it, right opens its menu)
    UI.HoverFill(row)
    UI.AddDevInfo(row, "section row", M, function(self)
      return {
        { "Section key", tostring(self.key) },
        { "Shown in the bags (eye)", tostring(self.isOn) },
        { "Flag", self.flagKey or "none" },
        { "Hand-set flag", self.listFlag or "none" },
      }
    end, function(self) return self.label end)
    row.toggle = CreateFrame("Button", nil, row)
    row.toggle:SetSize(UI.EYE_SIZE, UI.EYE_SIZE)
    row.toggle:SetPoint("LEFT", row, "LEFT", 4, 0)
    row.toggle.row = row
    UI.AddDevInfo(row.toggle, "section eye", M, function(self)
      return { { "Section key", tostring(self.row.key) }, { "Eye on", tostring(self.row.isOn) } }
    end, "Section eye")
    row.toggle.icon = row.toggle:CreateTexture(nil, "ARTWORK")
    row.toggle.icon:SetPoint("CENTER")
    -- A flag's row (AH, Disenchant, Vendor) also has a flag icon that opens the logic behind it, where something
    -- offers that (the Flag Editor, through the core). Either button opens the editor on this flag.
    row.flagButton = UI.IconButton(row, rowHeight - 4, "flag")
    row.flagButton:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    row.flagButton:SetPoint("RIGHT", row, "RIGHT", -2, 0)
    row.flagButton.row = row
    row.flagButton:SetScript("OnClick", Core.Guard(M, "using a flag's icon", function(self)
      OpenFlagEditor(self.row.flagKey)
    end))
    UI.AddTip(row.flagButton, "RT Item Flags", "Opens this flag in the Flag Editor, with the values for the " ..
      "item you picked here.", M, nil, PlaceBesidePanel)
    -- The DNS row's check mark: the picked item is on the DNS flag (like the group tree's check on its group)
    row.check = row:CreateTexture(nil, "ARTWORK")
    UI.SetIcon(row.check, "check", "accent")
    row.check:SetPoint("RIGHT", row, "RIGHT", -6, 0)
    row.check:Hide()
    row.text = Theme.Text(row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
    row.text:SetPoint("LEFT", row.toggle, "RIGHT", 6, 0)
    row.text:SetPoint("RIGHT", row.flagButton, "LEFT", -4, 0)
    row.text:SetJustifyH("LEFT")
    row.text:SetWordWrap(false)
    row:SetScript("OnEnter", function(self) UI.SetHover(self, true) end)
    row:SetScript("OnLeave", function(self) UI.SetHover(self, false) end)
    row:SetScript("OnReceiveDrag", Core.Guard(M, "flagging a dropped item", function(self)
      if self.listFlag then DropOnFlag(self) end
    end))
    row:SetScript("OnClick", Core.Guard(M, "using a section's row", function(self, mouseButton)
      if self.listFlag and DropOnFlag(self) then return end -- (an item in hand is flagged, not a rename)
      if self.listFlag and mouseButton ~= "RightButton" then
        -- (an item picked in the sidebar: a click on a hand-set flag's row sets the flag, or takes it off; rename
        -- is for when no item is picked)
        local itemString, link = opts.pickedItem()
        if itemString then
          opts.onListFlag(self.listFlag, link, true)
          return
        end
      end
      if mouseButton == "RightButton" then
        OpenRowMenu(self)
      else
        opts.askName(self.key, self.label)
      end
    end))
    row.toggle:SetScript("OnClick", Core.Guard(M, "showing or hiding a section of your bags", function(self)
      FlipRowEye(self.row)
    end))
    UI.AddTip(row, "Show in your bags", "The eye turns this on or off in RT Bags.\nClick its name to " ..
      "rename it. Right-click for more.", M, nil, PlaceBesidePanel)
    list.rowPool[index] = row
    return row
  end
  -- A hand-set flag row's check mark: on while the item the sidebar is on has that flag
  function list.RefreshChecks()
    local itemString = opts.pickedItem()
    for _, row in pairs(list.rowPool) do
      if row.check then
        local flag = row.listFlag and M.LIST_FLAGS[row.listFlag]
        row.check:SetShown(flag ~= nil and itemString ~= nil and flag.has(itemString) and row:IsShown())
      end
    end
  end
  function list.Refresh()
    local sectionList = UI.sectionList
    local rows = sectionList and Core.SafeCall(sectionList.module, "listing your bags' sections", sectionList.rows)
      or {}
    list.title:SetText(sectionList and sectionList.title or "")
    for index, shown in ipairs(rows) do -- shown = { key, label, isOn, flagKey } or { heading }
      local row, heading = list.rowPool[index], list.headingPool[index]
      if shown.heading then -- (a label that starts the next list: no eye, no click)
        if row then row:Hide() end
        if not heading then
          heading = Theme.Text(list.child:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
          heading:SetJustifyH("LEFT")
          list.headingPool[index] = heading
        end
        heading:ClearAllPoints()
        heading:SetPoint("LEFT", list.child, "TOPLEFT", LIST_HEADING_LEFT, -(index - 0.5) * rowHeight)
        heading:SetText(shown.heading)
        heading:Show()
      else
        if heading then heading:Hide() end
        row = RowButton(index)
        row.key, row.label, row.isOn = shown.key, shown.label, shown.isOn and true or false
        row.flagKey, row.listFlag = shown.flagKey, shown.listFlag
        row.flagButton:SetShown(shown.flagKey ~= nil and UI.logicEditor ~= nil)
        UI.PaintEye(row.toggle.icon, row.isOn)
        -- (a row that says what fills it: its note, dim, after its name)
        row.text:SetText(shown.note and ("%s %s(%s)|r"):format(shown.label, Theme.Code("textDim"), shown.note)
          or shown.label)
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", list.child, "TOPLEFT", 0, -(index - 1) * rowHeight)
        row:Show()
      end
    end
    for index = #rows + 1, list.drawn or 0 do -- (the pools have gaps, so count by what was drawn last time)
      if list.rowPool[index] then list.rowPool[index]:Hide() end
      if list.headingPool[index] then list.headingPool[index]:Hide() end
    end
    list.drawn = #rows
    list.height = #rows > 0 and (titleHeight + #rows * rowHeight) or 0
    UI.SetListHeight(list.scroll, list.child, #rows * rowHeight)
    list:SetHeight(math.max(list.givenHeight or list.height, 1))
    list:SetShown(#rows > 0)
    list.RefreshChecks()
  end
  return list
end

-- What Sidebar.lua takes from this file
M.sectionListParts = { Create = CreateSectionList }
