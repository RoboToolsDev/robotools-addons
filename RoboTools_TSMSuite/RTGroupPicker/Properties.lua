--- RT Group Picker: a group's or an item's Properties window. Nothing changes until OK, and then only what was touched

local _, ns = ...
local Core, M = ns.Core, ns.RTGroupPicker
local UI, Theme = Core.UI, Core.Theme
local SIZE = Theme.SIZE

local WINDOW_NAME = "RoboTools_RTGroupPickerProperties"
local WINDOW = SIZE.windows.properties
local HEAD_ICON = 32 -- the big icon beside the name
local LABEL_WIDTH = 104 -- the labels' column, wider when a label needs it
local ROW_HEIGHT, BOX_ROW_HEIGHT = SIZE.row, SIZE.button
local RULES = 2 -- under the name, and over the checkboxes

-- The window, made at its first use
local window

-- callback() that gets the open window's facts, or nil once its group is gone
local Read

-- The path of the group it's about. An item has none
local groupPath

-- The boxes the player changed: [key] = what it should be
local touchedBoxes = {}

local function AddRule()
  local rule = window:CreateTexture(nil, "ARTWORK")
  rule:SetHeight(1)
  local function Paint() rule:SetColorTexture(Theme.GetColor("border")) end
  Paint()
  Theme.OnRefresh(Paint)
  return rule
end

--- Put something across the window, this far down from its top edge
local function PlaceAcross(region, top)
  region:ClearAllPoints()
  region:SetPoint("TOPLEFT", window, "TOPLEFT", SIZE.edge, -top)
  region:SetPoint("TOPRIGHT", window, "TOPRIGHT", -SIZE.edge, -top)
  region:Show()
end

--- Add one line of text. When it's cut, its hover shows it in full
local function AddText(parent, role)
  local text = Theme.StyleText(parent:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), role)
  text:SetJustifyH("LEFT")
  text:SetWordWrap(false)
  UI.AddTip(text, { kind = "reveal", module = M, context = "showing a property in full" })
  return text
end

--- Get the row of a fact, made the first time
local function GetFactRow(index)
  local row = window.facts[index]
  if row then
    return row
  end

  row = CreateFrame("Frame", nil, window)
  row:SetHeight(ROW_HEIGHT)

  row.label = Theme.StyleText(row:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  row.label:SetPoint("LEFT", row, "LEFT", 0, 0)

  row.value = AddText(row, "text")
  row.value:SetPoint("RIGHT", row, "RIGHT", 0, 0)

  window.facts[index] = row
  return row
end

--- Get the row of a checkbox. The whole row takes the click, since a disabled button of the game's shows no tip
local function GetBoxRow(index)
  local row = window.boxes[index]
  if row then
    return row
  end

  row = CreateFrame("Button", nil, window)
  row:SetHeight(BOX_ROW_HEIGHT)
  UI.AddHoverFill(row)

  row.check = UI.CreateCheckbox(row, nil, M)
  row.check:SetPoint("LEFT", row, "LEFT", 0, 0)
  row.check:EnableMouse(false)

  row.label = Theme.StyleText(row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
  row.label:SetPoint("LEFT", row.check, "RIGHT", SIZE.pad, 0)

  row.note = Theme.StyleText(row:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  row.note:SetPoint("LEFT", row.label, "RIGHT", SIZE.pad, 0)
  row.note:SetPoint("RIGHT", row, "RIGHT", 0, 0)
  row.note:SetJustifyH("LEFT")
  row.note:SetWordWrap(false)

  row:SetScript("OnEnter", function(self) UI.SetHover(self, self.box.can) end)
  row:SetScript("OnLeave", function(self) UI.SetHover(self, false) end)

  row:SetScript(
    "OnClick",
    Core.Guard(M, "changing a property", function(self)
      if not self.box.can then
        return
      end

      local on = not self.check:GetChecked()
      self.check:SetChecked(on)
      touchedBoxes[self.box.key] = on

      -- The note says where the setting comes from, so it goes while the box says something else
      self.note:SetShown(on == self.box.on)
    end)
  )
  UI.AddTip(row, {
    text = function() return row.box.can and row.box.tip or row.box.reason end,
    reveals = row.note,
    module = M,
    context = "explaining a property",
  })
  window.boxes[index] = row
  return row
end

--- Start every value right of the widest label
local function PlaceValues(count)
  local column = LABEL_WIDTH
  for index = 1, count do
    local labelWidth = tonumber(window.facts[index].label:GetStringWidth()) or 0
    column = math.max(column, labelWidth + SIZE.pad)
  end

  for index = 1, count do
    local row = window.facts[index]
    row.value:SetPoint("LEFT", row, "LEFT", column, 0)
  end
end

--- Draw what Read() says now, keeping the boxes the player touched
local function Draw()
  local facts = Read()
  if not facts then
    return window:Hide()
  end

  window.title:SetText(("Properties: %s"):format(facts.name))
  window.name:SetText(facts.name)
  window.icon:SetTexture(facts.icon)

  local top = UI.WINDOW_BODY_TOP + HEAD_ICON + SIZE.pad
  PlaceAcross(window.rules[1], top)
  top = top + SIZE.pad

  for index, fact in ipairs(facts.rows) do
    local row = GetFactRow(index)
    row.label:SetText(fact[1])
    row.value:SetText(fact[2])
    PlaceAcross(row, top)
    top = top + ROW_HEIGHT
  end

  PlaceValues(#facts.rows)
  for index = #facts.rows + 1, #window.facts do window.facts[index]:Hide() end

  top = top + SIZE.pad
  PlaceAcross(window.rules[2], top)
  top = top + SIZE.pad

  for index, box in ipairs(facts.boxes) do
    local row = GetBoxRow(index)
    row.box = box
    local choice = touchedBoxes[box.key]
    if choice == nil or not box.can then
      choice = box.on
    end

    row.check:SetChecked(choice)

    -- Grayed, not disabled: the game may draw a disabled box with no check mark. The row's click asks box.can
    row.check:SetAlpha(box.can and 1 or Theme.DISABLED_ALPHA)

    Theme.StyleText(row.label, box.can and "text" or "dim")
    row.label:SetText(box.label)
    row.note:SetText(box.note or "")
    row.note:SetShown(choice == box.on)
    PlaceAcross(row, top)
    top = top + BOX_ROW_HEIGHT
  end

  for index = #facts.boxes + 1, #window.boxes do window.boxes[index]:Hide() end
end

--- Do what the player changed. The window shuts first, so what those calls redraw finds it closed
local function Accept()
  local facts, changes = Read(), {}
  for _, box in ipairs(facts and facts.boxes or {}) do
    local choice = touchedBoxes[box.key]
    if box.can and choice ~= nil and choice ~= box.on then
      changes[#changes + 1] = { box = box, on = choice }
    end
  end

  window:Hide()
  for _, change in ipairs(changes) do
    Core.RunSafely(change.box.module or M, "changing " .. change.box.label, change.box.set, change.on)
  end

  -- Not every change is one TSM waits for, so the tree is drawn here too
  if #changes > 0 then
    M.OnPendingChanged()
  end
end

local function CreateWindow()
  UI.CreateWindow(WINDOW_NAME, {
    width = WINDOW.width,
    height = WINDOW.height,
    module = M,
    toplevel = true,
    strata = "FULLSCREEN_DIALOG",
    box = "popup",
    onCreate = function(frame) window, M.properties = frame, frame end,
    chrome = { titleRole = "popupTitle", module = M, context = "closing Properties" },
    build = function()
      window.facts, window.boxes, window.rules = {}, {}, {}
      for index = 1, RULES do window.rules[index] = AddRule() end

      window.icon = window:CreateTexture(nil, "ARTWORK")
      window.icon:SetSize(HEAD_ICON, HEAD_ICON)
      window.icon:SetPoint("TOPLEFT", window, "TOPLEFT", SIZE.edge, -UI.WINDOW_BODY_TOP)

      -- Level with the middle of the icon on both sides
      window.name = AddText(window, "title")
      window.name:SetPoint("LEFT", window.icon, "RIGHT", SIZE.pad, 0)
      window.name:SetPoint("RIGHT", window, "TOPRIGHT", -SIZE.edge, -(UI.WINDOW_BODY_TOP + HEAD_ICON / 2))

      local buttonWidth = UI.GetFooterButtonWidth(WINDOW.minWidth)
      window.ok = UI.CreateButton(window, buttonWidth)
      window.ok:SetText("OK")
      window.ok:SetScript("OnClick", Core.Guard(M, "saving Properties", Accept))

      window.cancel = UI.CreateButton(window, buttonWidth)
      window.cancel:SetText("Cancel")
      window.cancel:SetScript("OnClick", function() window:Hide() end)

      UI.PlaceFooterRow(window, window.ok, window.cancel, { grip = true })
    end,
    grip = {
      module = M,
      context = "resizing Properties",
      minWidth = WINDOW.minWidth,
      minHeight = WINDOW.minHeight,
      defaultWidth = WINDOW.width,
      defaultHeight = WINDOW.height,
    },
  })
  window:SetSize(window.grip:GetSavedSize())
end

--- Open the window on what read() says
local function Open(path, read)
  if not window then
    CreateWindow()
  end

  groupPath, Read, touchedBoxes = path, read, {}
  window:Show()
  window:Raise()
  Draw()
end

--- Build the checkbox for a group's eye in the bags
local function BuildInBagsBox(path)
  local toggle = UI.groupToggle
  if not toggle then
    return nil
  end

  local function Ask(callback)
    return Core.RunSafely(toggle.module, "checking a group's switch", callback, path)
  end

  if toggle.hasEye and not Ask(toggle.hasEye) then
    return nil
  end

  return {
    key = "eye",
    label = "Show in bags",
    on = Ask(toggle.isOn) and true or false,
    can = true,
    module = toggle.module,
    tip = toggle.tipFor and Ask(toggle.tipFor) or toggle.tip,
    set = function(on) (toggle.setBranch or toggle.set)(path, on) end,
  }
end

---@param path string
function M.ShowGroupProperties(path)
  Open(path, function()
    local facts = M.GetGroupProperties(groupPath)
    if facts then
      facts.boxes[#facts.boxes + 1] = BuildInBagsBox(groupPath)
    end
    return facts
  end)
end

---@param itemString string
---@param link string|nil
function M.ShowItemProperties(itemString, link)
  Open(nil, function() return M.GetItemProperties(itemString, link) end)
end

--- Show the facts again. A group that's gone may only have a new name, which comes right after, so it asks next frame
function M.RefreshProperties()
  if not (window and window:IsShown()) then
    return
  end

  if Read() then
    return Draw()
  end

  C_Timer.After(
    0,
    Core.Guard(M, "following a group's Properties", function()
      if window:IsShown() then
        Draw()
      end
    end)
  )
end

--- Follow groups that were renamed or moved: newPathOf(path) gives a path's new one
---@param newPathOf fun(path: string): string
function M.MovePropertiesGroup(newPathOf)
  if not groupPath then
    return
  end
  groupPath = newPathOf(groupPath)
  M.RefreshProperties()
end

UI.OnGroupToggleChanged(Core.Guard(M, "following a group's switch", function()
  M.RefreshProperties()
end))

--- Shut it, changing nothing
function M.HideProperties()
  if window then
    window:Hide()
  end
end
