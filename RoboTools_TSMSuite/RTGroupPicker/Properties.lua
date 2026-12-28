--[[
  RT Group Picker: a group's or an item's Properties, laid out like a file browser's: its icon and name on top, the
  facts under it, then what the player can set as checkboxes, and OK and Cancel.
  Nothing changes until OK, and then only the boxes the player touched. What goes to TSM waits for Sync like any other
  change. A group's eye and the Equipment list change at once.
  What it says comes from the module's logic (M.GroupProperties, M.ItemProperties).
]]

local _, ns = ...
local Core, M = ns.Core, ns.RTGroupPicker
local UI, Theme = Core.UI, Core.Theme
local SIZE = Theme.SIZE

local WINDOW_NAME = "RoboTools_RTGroupPickerProperties"
local WINDOW = SIZE.windows.properties
local HEAD_ICON = 32 -- the big icon beside the name
local LABEL_WIDTH = 104 -- the labels' column, wider when a label needs it
local ROW_HEIGHT, BOX_ROW_HEIGHT = SIZE.row, SIZE.button
local RULES = 2 -- the lines across: under the name, and over the checkboxes

-- The window, made at its first use (also M.properties)
local win

-- fn() that gets the open window's facts, in M.GroupProperties' shape, or nil once its group is gone
local Read

-- The path of the group it's about, kept in step with a rename or a move. An item has none
local groupPath

-- The boxes the player changed: [key] = what it should be
local touched = {}

--- Add a line across the window
local function AddRule()
  local rule = win:CreateTexture(nil, "ARTWORK")
  rule:SetHeight(1)
  local function Paint() rule:SetColorTexture(Theme.Color("border")) end
  Paint()
  Theme.OnRefresh(Paint)
  return rule
end

--- Put something across the window, this far down from its top edge
local function PlaceAcross(region, top)
  region:ClearAllPoints()
  region:SetPoint("TOPLEFT", win, "TOPLEFT", SIZE.edge, -top)
  region:SetPoint("TOPRIGHT", win, "TOPRIGHT", -SIZE.edge, -top)
  region:Show()
end

--- Add one line of text. When it's cut, resting the mouse on it shows it in full
local function AddText(parent, role)
  local text = Theme.Text(parent:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), role)
  text:SetJustifyH("LEFT")
  text:SetWordWrap(false)
  UI.AddTip(text, { kind = "reveal", module = M, context = "showing a property in full" })
  return text
end

--- Get the row of a fact, its dim label and its value, made the first time
local function FactRow(index)
  local row = win.facts[index]
  if row then
    return row
  end

  row = CreateFrame("Frame", nil, win)
  row:SetHeight(ROW_HEIGHT)

  row.label = Theme.Text(row:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
  row.label:SetPoint("LEFT", row, "LEFT", 0, 0)

  row.value = AddText(row, "text")
  row.value:SetPoint("RIGHT", row, "RIGHT", 0, 0)

  win.facts[index] = row
  return row
end

--[[
  Get the row of a checkbox, made the first time: the box, its label and a dim note.
  The whole row takes the click, so its tip can say why a box can't be changed (a disabled button of the game's shows
  no tip of its own).
]]
local function BoxRow(index)
  local row = win.boxes[index]
  if row then
    return row
  end

  row = CreateFrame("Button", nil, win)
  row:SetHeight(BOX_ROW_HEIGHT)
  UI.HoverFill(row)

  row.check = UI.Checkbox(row, nil, M)
  row.check:SetPoint("LEFT", row, "LEFT", 0, 0)
  row.check:EnableMouse(false)

  row.label = Theme.Text(row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
  row.label:SetPoint("LEFT", row.check, "RIGHT", SIZE.pad, 0)

  row.note = Theme.Text(row:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall"), "dim")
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
      touched[self.box.key] = on

      -- The note says where the setting comes from, so it goes while the box says something else
      self.note:SetShown(on == self.box.on)
    end)
  )
  UI.AddTip(row, {
    text = function() return row.box.can and row.box.tip or row.box.why end,
    reveals = row.note,
    module = M,
    context = "explaining a property",
  })
  win.boxes[index] = row
  return row
end

--- Start every value right of the widest label
local function PlaceValues(count)
  local column = LABEL_WIDTH
  for index = 1, count do
    local labelWidth = tonumber(win.facts[index].label:GetStringWidth()) or 0
    column = math.max(column, labelWidth + SIZE.pad)
  end

  for index = 1, count do
    local row = win.facts[index]
    row.value:SetPoint("LEFT", row, "LEFT", column, 0)
  end
end

--- Draw what Read() says now, keeping the boxes the player touched. Shuts when what it's about is gone
local function Draw()
  local facts = Read()
  if not facts then
    return win:Hide()
  end

  win.title:SetText(("Properties: %s"):format(facts.name))
  win.name:SetText(facts.name)
  win.icon:SetTexture(facts.icon)

  local top = UI.WINDOW_BODY_TOP + HEAD_ICON + SIZE.pad
  PlaceAcross(win.rules[1], top)
  top = top + SIZE.pad

  for index, fact in ipairs(facts.rows) do
    local row = FactRow(index)
    row.label:SetText(fact[1])
    row.value:SetText(fact[2])
    PlaceAcross(row, top)
    top = top + ROW_HEIGHT
  end

  PlaceValues(#facts.rows)
  for index = #facts.rows + 1, #win.facts do win.facts[index]:Hide() end

  top = top + SIZE.pad
  PlaceAcross(win.rules[2], top)
  top = top + SIZE.pad

  for index, box in ipairs(facts.boxes) do
    local row = BoxRow(index)
    row.box = box
    local choice = touched[box.key]
    if choice == nil or not box.can then
      choice = box.on
    end

    row.check:SetChecked(choice)

    -- Grayed, not disabled: the game may draw a disabled box with no check mark. The row's click asks box.can
    row.check:SetAlpha(box.can and 1 or Theme.DISABLED_ALPHA)

    Theme.Text(row.label, box.can and "text" or "dim")
    row.label:SetText(box.label)
    row.note:SetText(box.note or "")
    row.note:SetShown(choice == box.on)
    PlaceAcross(row, top)
    top = top + BOX_ROW_HEIGHT
  end

  for index = #facts.boxes + 1, #win.boxes do win.boxes[index]:Hide() end
end

--[[
  Do what the player changed, each through the same call as its menu entry.
  The window shuts first, so what those calls redraw finds it closed.
]]
local function Accept()
  local facts, changes = Read(), {}
  for _, box in ipairs(facts and facts.boxes or {}) do
    local choice = touched[box.key]
    if box.can and choice ~= nil and choice ~= box.on then
      changes[#changes + 1] = { box = box, on = choice }
    end
  end

  win:Hide()
  for _, change in ipairs(changes) do
    Core.SafeCall(change.box.module or M, "changing " .. change.box.label, change.box.set, change.on)
  end

  -- The tree is drawn again too: not every change is one TSM waits for
  if #changes > 0 then
    M.PendingChanged()
  end
end

local function CreateWindow()
  UI.Window(WINDOW_NAME, {
    width = WINDOW.width,
    height = WINDOW.height,
    module = M,
    toplevel = true,
    strata = "FULLSCREEN_DIALOG",
    box = "popup",
    onCreate = function(frame) win, M.properties = frame, frame end,
    chrome = { titleRole = "popupTitle", module = M, context = "closing Properties" },
    build = function()
      win.facts, win.boxes, win.rules = {}, {}, {}
      for index = 1, RULES do win.rules[index] = AddRule() end

      win.icon = win:CreateTexture(nil, "ARTWORK")
      win.icon:SetSize(HEAD_ICON, HEAD_ICON)
      win.icon:SetPoint("TOPLEFT", win, "TOPLEFT", SIZE.edge, -UI.WINDOW_BODY_TOP)

      -- Level with the middle of the icon on both sides
      win.name = AddText(win, "title")
      win.name:SetPoint("LEFT", win.icon, "RIGHT", SIZE.pad, 0)
      win.name:SetPoint("RIGHT", win, "TOPRIGHT", -SIZE.edge, -(UI.WINDOW_BODY_TOP + HEAD_ICON / 2))

      local buttonWidth = UI.FooterButtonWidth(WINDOW.minWidth)
      win.ok = UI.Button(win, buttonWidth)
      win.ok:SetText("OK")
      win.ok:SetScript("OnClick", Core.Guard(M, "saving Properties", Accept))

      win.cancel = UI.Button(win, buttonWidth)
      win.cancel:SetText("Cancel")
      win.cancel:SetScript("OnClick", function() win:Hide() end)

      UI.FooterRow(win, win.ok, win.cancel, { grip = true })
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
  win:SetSize(win.grip:SavedSize())
end

--- Open the window on what read() says, with nothing touched yet
local function Open(path, read)
  if not win then
    CreateWindow()
  end

  groupPath, Read, touched = path, read, {}
  win:Show()
  win:Raise()
  Draw()
end

--- Build the checkbox for a group's eye in the bags, or nil when no module offers that or the group has no eye
local function InBagsBox(path)
  local toggle = UI.groupToggle
  if not toggle then
    return nil
  end

  local function Ask(fn)
    return Core.SafeCall(toggle.module, "checking a group's switch", fn, path)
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

--- Open a group's Properties
---@param path string
function M.ShowGroupProperties(path)
  Open(path, function()
    local facts = M.GroupProperties(groupPath)
    if facts then
      facts.boxes[#facts.boxes + 1] = InBagsBox(groupPath)
    end
    return facts
  end)
end

--- Open an item's Properties
---@param itemString string
---@param link string|nil
function M.ShowItemProperties(itemString, link)
  Open(nil, function() return M.ItemProperties(itemString, link) end)
end

--[[
  Show the facts again after something changed while it's open.
  A group that's gone may only have a new name, which the sidebar says right after the change (M.MovePropertiesGroup).
  So it's asked again on the next frame, and the window shuts if the group really is gone.
]]
function M.RefreshProperties()
  if not (win and win:IsShown()) then
    return
  end

  if Read() then
    return Draw()
  end

  C_Timer.After(
    0,
    Core.Guard(M, "following a group's Properties", function()
      if win:IsShown() then
        Draw()
      end
    end)
  )
end

--- Follow groups that were renamed or moved: newPathOf(path) gives a path's new one. What the player ticked stays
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

--- Shut it with the sidebar, changing nothing
function M.HideProperties()
  if win then
    win:Hide()
  end
end
