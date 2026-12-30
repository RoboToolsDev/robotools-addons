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

-- The window, made at its first use
local window

-- Gets the open window's properties, or nil once its group is gone
local readProperties

-- The path of the group it's about. An item has none
local groupPath

-- The boxes the player changed: [key] = what it should be
local touchedBoxes = {}

--- Rows

--- Add a thin line in the theme's border color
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

--- Make a checkbox row: the box, its label and its note
local function CreateBoxRow()
  local row = CreateFrame("Button", nil, window)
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
  return row
end

--- Tick or untick a row's box, and keep that for OK
local function ClickBox(row)
  if not row.box.canSet then
    return
  end

  local isChecked = not row.check:GetChecked()
  row.check:SetChecked(isChecked)
  touchedBoxes[row.box.key] = isChecked

  -- The note says where the setting comes from, so it goes while the box says something else
  row.note:SetShown(isChecked == row.box.isOn)
end

--- Give a checkbox row its hover, click and tip
local function AddBoxRowScripts(row)
  row:SetScript("OnEnter", function(self)
    UI.SetHover(self, self.box.canSet)
  end)
  row:SetScript("OnLeave", function(self) UI.SetHover(self, false) end)
  row:SetScript("OnClick", Core.Guard(M, "changing a property", ClickBox))

  UI.AddTip(row, {
    text = function()
      if row.box.canSet and row.box.tip then
        return row.box.tip
      end
      return row.box.reason
    end,
    reveals = row.note,
    module = M,
    context = "explaining a property",
  })
end

--- Get the row of a checkbox, made the first time. The whole row takes the click: a disabled button shows no tip
local function GetBoxRow(index)
  local row = window.boxes[index]
  if row then
    return row
  end

  row = CreateBoxRow()
  AddBoxRowScripts(row)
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

--- Put a dividing line this far down, and give back where the next thing goes
local function PlaceRule(rule, top)
  PlaceAcross(rule, top)
  return top + SIZE.pad
end

--- Draw the facts from top down, and give back where they end
local function DrawFacts(factRows, top)
  for index, fact in ipairs(factRows) do
    local row = GetFactRow(index)
    local label, value = fact[1], fact[2]
    row.label:SetText(label)
    row.value:SetText(value)
    PlaceAcross(row, top)
    top = top + ROW_HEIGHT
  end

  PlaceValues(#factRows)
  for index = #factRows + 1, #window.facts do window.facts[index]:Hide() end

  return top
end

--- Draw one checkbox row, as the player left it if it was touched
local function DrawBox(row, box, top)
  row.box = box
  local isChecked = touchedBoxes[box.key]
  if isChecked == nil or not box.canSet then
    isChecked = box.isOn
  end

  row.check:SetChecked(isChecked)

  -- Grayed, not disabled: the game may draw a disabled box with no check mark. The row's click asks box.canSet
  row.check:SetAlpha(box.canSet and 1 or Theme.DISABLED_ALPHA)

  Theme.StyleText(row.label, box.canSet and "text" or "dim")
  row.label:SetText(box.label)
  row.note:SetText(box.note or "")
  row.note:SetShown(isChecked == box.isOn)
  PlaceAcross(row, top)
end

--- Draw the checkboxes from top down
local function DrawBoxes(boxes, top)
  for index, box in ipairs(boxes) do
    DrawBox(GetBoxRow(index), box, top)
    top = top + BOX_ROW_HEIGHT
  end

  for index = #boxes + 1, #window.boxes do window.boxes[index]:Hide() end
end

--- Drawing, and OK

--- Draw what the properties say now, keeping the boxes the player touched
local function Draw()
  local properties = readProperties()
  if not properties then
    return window:Hide()
  end

  window.title:SetText(("Properties: %s"):format(properties.name))
  window.name:SetText(properties.name)
  window.icon:SetTexture(properties.icon)

  local top = PlaceRule(window.nameRule, UI.WINDOW_BODY_TOP + HEAD_ICON + SIZE.pad)
  top = DrawFacts(properties.rows, top) + SIZE.pad
  top = PlaceRule(window.boxesRule, top)
  DrawBoxes(properties.boxes, top)
end

--- List the boxes the player changed from how they are now
local function GetChanges()
  local properties, changes = readProperties(), {}
  for _, box in ipairs(properties and properties.boxes or {}) do
    local isChecked = touchedBoxes[box.key]
    if box.canSet and isChecked ~= nil and isChecked ~= box.isOn then
      changes[#changes + 1] = { box = box, isOn = isChecked }
    end
  end

  return changes
end

--- Do what the player changed. The window shuts first, so what those calls redraw finds it closed
local function Accept()
  local changes = GetChanges()

  window:Hide()
  for _, change in ipairs(changes) do
    Core.RunSafely(change.box.module or M, "changing " .. change.box.label, change.box.set, change.isOn)
  end

  -- Not every change is one TSM waits for, so the tree is drawn here too
  if #changes > 0 then
    M.OnPendingChanged()
  end
end

--- Making the window

--- Make the lines, the big icon and the name at the top
local function AddHead()
  window.nameRule = AddRule()
  window.boxesRule = AddRule()

  window.icon = window:CreateTexture(nil, "ARTWORK")
  window.icon:SetSize(HEAD_ICON, HEAD_ICON)
  window.icon:SetPoint("TOPLEFT", window, "TOPLEFT", SIZE.edge, -UI.WINDOW_BODY_TOP)

  -- Level with the middle of the icon on both sides
  window.name = AddText(window, "title")
  window.name:SetPoint("LEFT", window.icon, "RIGHT", SIZE.pad, 0)
  window.name:SetPoint("RIGHT", window, "TOPRIGHT", -SIZE.edge, -(UI.WINDOW_BODY_TOP + HEAD_ICON / 2))
end

--- Make OK and Cancel at the bottom
local function AddButtons()
  local buttonWidth = UI.GetFooterButtonWidth(WINDOW.minWidth)
  window.ok = UI.CreateButton(window, buttonWidth)
  window.ok:SetText("OK")
  window.ok:SetScript("OnClick", Core.Guard(M, "saving Properties", Accept))

  window.cancel = UI.CreateButton(window, buttonWidth)
  window.cancel:SetText("Cancel")
  window.cancel:SetScript("OnClick", function() window:Hide() end)

  UI.PlaceFooterRow(window, window.ok, window.cancel, { grip = true })
end

--- Make what's in the window. The fact and checkbox rows come as they're needed
local function CreateContents()
  window.facts, window.boxes = {}, {}
  AddHead()
  AddButtons()
end

--- Make the Properties window at its saved size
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
    build = CreateContents,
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

--- Opening the window, following changes and closing it

--- Open the window on what callback() says
local function Open(path, callback)
  if not window then
    CreateWindow()
  end

  groupPath, readProperties, touchedBoxes = path, callback, {}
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

  local function AskToggle(callback)
    return Core.RunSafely(toggle.module, "checking a group's switch", callback, path)
  end

  if toggle.hasEye and not AskToggle(toggle.hasEye) then
    return nil
  end

  local isOn = AskToggle(toggle.isOn) and true or false
  local tip = toggle.tip
  if toggle.tipFor then
    tip = AskToggle(toggle.tipFor) or toggle.tip
  end

  return {
    key = "eye",
    label = "Show in bags",
    isOn = isOn,
    canSet = true,
    module = toggle.module,
    tip = tip,
    set = function(isChecked)
      local setEye = toggle.setBranch or toggle.set
      setEye(path, isChecked)
    end,
  }
end

---@param path string
function M.OpenGroupProperties(path)
  Open(path, function()
    local properties = M.GetGroupProperties(groupPath)
    if properties then
      properties.boxes[#properties.boxes + 1] = BuildInBagsBox(groupPath)
    end
    return properties
  end)
end

---@param itemString string
---@param link string|nil
function M.OpenItemProperties(itemString, link)
  Open(nil, function() return M.GetItemProperties(itemString, link) end)
end

--- Show the properties again. A group that's gone may only be renamed, which comes right after, so it asks next frame
function M.RefreshProperties()
  if not (window and window:IsShown()) then
    return
  end

  if readProperties() then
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

--- Follow groups that were renamed or moved: getNewPath(path) gives a path's new one
---@param getNewPath fun(path: string): string
function M.MovePropertiesGroup(getNewPath)
  if not groupPath then
    return
  end
  groupPath = getNewPath(groupPath)
  M.RefreshProperties()
end

--- Shut it, changing nothing
function M.CloseProperties()
  if window then
    window:Hide()
  end
end

UI.OnGroupToggleChanged(Core.Guard(M, "following a group's switch", function()
  M.RefreshProperties()
end))
