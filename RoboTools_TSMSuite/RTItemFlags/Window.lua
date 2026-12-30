--- The Flag Editor: what its window shows and what a click does. Frame.lua builds it

local _, ns = ...
local Core, M = ns.Core, ns.RTItemFlags
local UI, Theme, Item = Core.UI, Core.Theme, Core.Item

local LIST_ROW_HEIGHT, CODE_ROW_HEIGHT, CODE_INDENT = 20, 17, 14
local VALUE_WIDTH = 220 -- the room for each line's value
local DIMMED_ALPHA = 0.4 -- a branch TSM didn't take
local ANYTHING = "%S" -- a cell with anything but spaces in it
local SAVE_POPUP, DELETE_POPUP = "ROBOTOOLS_RTITEMFLAGS_SAVE", "ROBOTOOLS_RTITEMFLAGS_DELETE"
local UNDO_POPUP = "ROBOTOOLS_RTITEMFLAGS_UNDO"
local KEPT_LINE = "A backup is kept: Undo last save puts it back.\n\nYour UI will reload."

-- M.window, which Frame.lua makes the first time it opens
local window

-- The name of the source on screen
local selectedName

--- Get the name of the source on screen
function M.GetSelectedSource()
  return selectedName
end

--- Text colors, from the theme

local function GetGoldCode()
  return Theme.GetCode("accent")
end

local function GetDimCode()
  return Theme.GetCode("textDim")
end

local function GetBadCode()
  return Theme.GetCode("negative")
end

local function GetGoodCode()
  return Theme.GetCode("positive")
end

--- Color Python's if, else and None in a line
local function PaintKeywords(text)
  local gold = GetGoldCode()
  return (
    text
      :gsub("^(if )", gold .. "%1|r")
      :gsub("^(else)", gold .. "%1|r")
      :gsub("( if )", gold .. "%1|r")
      :gsub("( else )", gold .. "%1|r")
      :gsub("None", gold .. "None|r")
  )
end

--- Left: the list

local listRows = {}

--- Get the list's row at this place, making it the first time
local function GetListRow(index)
  if listRows[index] then
    return listRows[index]
  end

  local row = CreateFrame("Button", nil, window.listChild)
  row:SetHeight(LIST_ROW_HEIGHT)
  UI.AddHoverFill(row)

  row.text = Theme.StyleText(row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
  row.text:SetPoint("LEFT", 6, 0)
  row.text:SetPoint("RIGHT", -4, 0)
  row.text:SetJustifyH("LEFT")
  row.text:SetWordWrap(false)

  row:HookScript("OnEnter", function(self)
    if self.key then
      UI.SetHover(self, true)
    end
  end)

  row:HookScript("OnLeave", function(self)
    UI.SetHover(self, self.key == selectedName)
  end)

  UI.AddTip(row, { kind = "reveal", reveals = row.text, module = M, context = "showing a source's full name" })
  row:SetScript(
    "OnClick",
    Core.Guard(M, "picking a source", function(self)
      if self.key then
        M.Select(self.key)
      end
    end)
  )

  listRows[index] = row
  return row
end

--- Add a heading and the names the search text is in, unless none are
local function AddListGroup(entries, title, names, filter, shouldMarkNew)
  local shownNames = {}
  for _, name in ipairs(names) do
    if filter == "" or name:find(filter, 1, true) then
      shownNames[#shownNames + 1] = name
    end
  end

  if #shownNames == 0 then
    return
  end

  entries[#entries + 1] = { isHeading = true, text = title }
  for _, name in ipairs(shownNames) do
    entries[#entries + 1] =
      { key = name, text = name .. (shouldMarkNew and M.drafts[name] and (GetDimCode() .. "  new|r") or "") }
  end
end

--- Put a heading or a source's name on the list's row at this place
local function ShowListRow(index, entry)
  local row = GetListRow(index)
  row.key = entry.key
  row:ClearAllPoints()
  row:SetPoint("TOPLEFT", window.listChild, "TOPLEFT", 0, -(index - 1) * LIST_ROW_HEIGHT)
  row:SetPoint("TOPRIGHT", window.listChild, "TOPRIGHT", 0, -(index - 1) * LIST_ROW_HEIGHT)
  Theme.StyleText(row.text, entry.isHeading and "header" or "text")
  row.text:SetText(entry.text)
  UI.SetHover(row, entry.key ~= nil and entry.key == selectedName)
  row:Show()
end

--- Draw the list again, with only the names the search text is in
function M.RefreshList(listing)
  local filter = (window.search:GetText() or ""):lower()
  listing = listing or M.GetListing()

  local entries = {}
  AddListGroup(entries, "RoboTools defaults", listing.defaults, filter, false)
  AddListGroup(entries, "Your sources", listing.yours, filter, true)

  for index, entry in ipairs(entries) do ShowListRow(index, entry) end
  for index = #entries + 1, #listRows do listRows[index]:Hide() end

  UI.SetListHeight(window.listScroll, window.listChild, #entries * LIST_ROW_HEIGHT)
  window.listEntries = entries
end

--- Right: the notebook cell and Run's output

local codeRows = {}
M.codeRows = codeRows

--- Get the source's line row at this place, making it the first time
local function GetCodeRow(index)
  if codeRows[index] then
    return codeRows[index]
  end

  local row = CreateFrame("Frame", nil, window.codeChild)
  row:SetHeight(CODE_ROW_HEIGHT)

  row.code = Theme.StyleText(row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "text")
  row.code:SetJustifyH("LEFT")
  row.code:SetWordWrap(false)

  row.value = Theme.StyleText(row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"), "number")
  row.value:SetPoint("RIGHT", row, "RIGHT", -4, 0)
  row.value:SetWidth(VALUE_WIDTH)
  row.value:SetJustifyH("RIGHT")
  row.value:SetWordWrap(false)

  UI.AddTip(row.code, { kind = "reveal", module = M, context = "showing a line of the source in full" })
  UI.AddTip(row.value, { kind = "reveal", module = M, context = "showing a line's full value" })

  codeRows[index] = row
  return row
end

local COMPARISON_RESULT_TEXT = {
  yes = function() return GetGoodCode() .. "yes|r" end,
  no = function() return GetBadCode() .. "no|r" end,
  none = function() return GetDimCode() .. "no value|r" end,
}

--- Write a line's value column, colored
local function BuildValueText(line)
  if not line.value then
    return ""
  end

  if line.comparisonResult then
    return ("%s: %s"):format(line.value, COMPARISON_RESULT_TEXT[line.comparisonResult]())
  end

  if line.hasNoValue then
    return GetDimCode() .. line.value .. "|r"
  end

  return line.value
end

--- Put one line of the source and its value on the row at this place
local function ShowLine(index, line)
  local row = GetCodeRow(index)
  row:ClearAllPoints()
  row:SetPoint("TOPLEFT", window.codeChild, "TOPLEFT", 0, -(index - 1) * CODE_ROW_HEIGHT)
  row:SetPoint("TOPRIGHT", window.codeChild, "TOPRIGHT", 0, -(index - 1) * CODE_ROW_HEIGHT)
  row.code:ClearAllPoints()
  row.code:SetPoint("LEFT", row, "LEFT", 4 + line.depth * CODE_INDENT, 0)
  row.code:SetPoint("RIGHT", row.value, "LEFT", -8, 0)
  row.code:SetText(PaintKeywords(line.text))
  row.value:SetText(BuildValueText(line))
  row:SetAlpha(line.isDim and DIMMED_ALPHA or 1)
  row:Show()
end

--- Draw the source's lines, none when lines is nil
local function ShowLines(lines)
  lines = lines or {}
  for index, line in ipairs(lines) do ShowLine(index, line) end
  for index = #lines + 1, #codeRows do codeRows[index]:Hide() end

  UI.SetListHeight(window.codeScroll, window.codeChild, #lines * CODE_ROW_HEIGHT)
  window.lines = lines
end

--- Write what saving does to one variable, with its value and who else reads it
local function BuildUvarText(uvar, itemString, formats)
  local status
  if uvar.status == "new" then
    status = GetGoodCode() .. "new|r"
  elseif uvar.status == "changed" then
    status = GetGoldCode() .. "was " .. tostring(uvar.old) .. "|r"
  else
    status = GetDimCode() .. "unchanged|r"
  end

  local sharedText = ""
  if #uvar.usedBy > 0 and uvar.status ~= "same" then
    sharedText = GetBadCode() .. "  also changes " .. table.concat(uvar.usedBy, ", ") .. "|r"
  end

  local valueText = ""
  if itemString then
    valueText = "  = " .. M.FormatValue(uvar.value, uvar.format or M.GetValueKind(uvar.tree, formats))
  end

  return ("%s = %s  %s%s%s"):format(uvar.name, uvar.text, status, valueText, sharedText)
end

--- Write a run's output: the value, what it saves, each variable, and anything wrong
local function BuildRunText(run)
  local formats = M.GetFormats()
  local textParts = {}
  local _, itemString = M.GetTestItem()
  if itemString then
    textParts[#textParts + 1] = GetGoldCode()
      .. "Value:|r "
      .. M.FormatValue(run.value, run.format or M.GetValueKind(run.result, formats))
  end

  textParts[#textParts + 1] = GetGoldCode() .. "Saves as:|r " .. GetDimCode() .. run.text .. "|r"
  for _, uvar in ipairs(run.uvars) do
    textParts[#textParts + 1] = BuildUvarText(uvar, itemString, formats)
  end

  if not run.isValid then
    textParts[#textParts + 1] = GetBadCode() .. "TSM won't take it: " .. tostring(run.reason) .. "|r"
  end

  if run.refusal then
    textParts[#textParts + 1] = GetGoldCode() .. run.refusal .. "|r"
  end

  return table.concat(textParts, "\n")
end

--- Show Run's output and the lines under it, then turn the buttons on or off to match
local function ShowOutput(text, lines)
  window.output:SetText(text)
  ShowLines(lines)
  M.RefreshButtons()
end

--- Run the cell on screen and show its output
function M.RunCell()
  if not (window and selectedName) then
    return
  end

  local cellText = window.cell:GetText() or ""
  M.SetCell(selectedName, cellText)
  window.run = nil
  if not cellText:find(ANYTHING) then
    ShowOutput(
      GetDimCode()
        .. "Write the formula on the last line (name = value lines above it become "
        .. "variables), then Run.|r",
      {}
    )
    return
  end

  local _, itemString = M.GetTestItem()
  local run, reason, line = M.Run(selectedName, cellText, itemString)
  window.run = run
  if not run then
    ShowOutput(GetBadCode() .. ("Line %s: %s"):format(tostring(line or "?"), tostring(reason)) .. "|r", {})
    return
  end

  ShowOutput(BuildRunText(run), run.lines)
end

--- Keep what the player typed for the session. A default is read-only, so its own text goes back
function M.OnCellEdited()
  if M.IsDefault(selectedName) then
    window.cell:SetText(M.GetCell(selectedName))
    return
  end

  M.SetCell(selectedName, window.cell:GetText())
  window.output:SetText(GetDimCode() .. "Edited: Run to see the result.|r")

  -- Save runs the cell first, so an edit can always try
  window.save:SetEnabled(true)
end

--- Write what goes after a source's name: that it's a default, that it's new, or nothing
local function BuildBadge(name)
  if M.IsDefault(name) then
    return GetDimCode() .. "  default, read-only|r"
  end

  if M.drafts[name] then
    return GetDimCode() .. "  new, not saved yet|r"
  end

  return ""
end

--- Show the test item on its slot, or the hint to pick one
local function RefreshTestItem()
  local link, itemString = M.GetTestItem()
  local icon = nil
  if itemString then
    icon = Item.GetIcon(itemString)
  end

  window.testIcon:SetTexture(icon)
  window.testText:SetText(
    link and ("Test item: " .. link) or (GetDimCode() .. "Shift-click an item, or drop one here, to see values.|r")
  )
  window.clearTest:SetShown(link ~= nil)
end

--- Show one source in the pane: its name, the test item and its cell, then Run it
local function RefreshSource(name)
  window.empty:Hide()
  window.pane:Show()
  window.sourceName:SetText(name .. BuildBadge(name))

  RefreshTestItem()

  if window.cellFor ~= name or window.cell:HasFocus() ~= true then
    window.cell:SetText(M.GetCell(name))
    window.cellFor = name
  end

  M.RunCell()
end

--- Save, Delete, Undo: each asks in a popup first, saying what will change

--- Make a popup's yes: write, then reload, still inside the click, since the game only reloads on one
local function CreateWriteAccept(write)
  return function(_, popupData)
    local ok, reason = write(popupData)
    if ok then
      UI.Reload()
    else
      M:Print(reason)
    end
  end
end

--- Make the three popups that ask before anything is written into TSM
local function RegisterPopups()
  local function GetWindow() return window end

  UI.CreateConfirm(
    SAVE_POPUP,
    "Save to TSM?\n\n%s\n\n" .. KEPT_LINE,
    CreateWriteAccept(function(popupData)
      return M.Save(popupData.name, popupData.run)
    end),
    { accept = "Save & Reload", module = M, context = "saving a source to TSM", window = GetWindow }
  )

  UI.CreateConfirm(
    DELETE_POPUP,
    "Delete %s from TSM?\n\n" .. KEPT_LINE,
    CreateWriteAccept(function(popupData) return M.Delete(popupData.name) end),
    { accept = DELETE or "Delete", module = M, context = "deleting a source from TSM", window = GetWindow }
  )

  UI.CreateConfirm(
    UNDO_POPUP,
    "%s\n\nYour UI will reload.",
    CreateWriteAccept(function() return M.Undo() end),
    { accept = "Undo & Reload", module = M, context = "undoing the last save", window = GetWindow }
  )
end

--- Ask to save, or say why it can't
function M.AskSave()
  if not selectedName then
    return
  end

  -- What's in the cell now is what gets saved
  M.RunCell()
  local writes, reason = M.BuildSavePlan(selectedName, window.run)
  if not writes then
    M:Print(reason)
    return
  end

  UI.ShowConfirm(SAVE_POPUP, M.BuildPlanText(writes), nil, { name = selectedName, run = window.run })
end

--- Ask to delete a saved source, or drop a new one straight away
function M.AskDelete()
  if not selectedName then
    return
  end

  local ok, reason = M.CanDelete(selectedName)
  if not ok then
    M:Print(reason)
    return
  end

  if not M.IsSaved(selectedName) then
    M.Delete(selectedName)
    M.Select(nil)
    return
  end

  UI.ShowConfirm(DELETE_POPUP, selectedName, nil, { name = selectedName })
end

--- Ask to undo the last save, or say why it can't
function M.AskUndo()
  local ok, reason = M.CanUndo()
  if not ok then
    M:Print(reason)
    return
  end

  UI.ShowConfirm(UNDO_POPUP, M.BuildUndoText())
end

--- Turn on the bottom row's buttons that can do something now
function M.RefreshButtons()
  window.save:SetEnabled(selectedName ~= nil and M.BuildSavePlan(selectedName, window.run) ~= nil)
  window.delete:SetEnabled(selectedName ~= nil and M.CanDelete(selectedName) == true)
  window.undo:SetEnabled(M.GetLastBackup() ~= nil)
end

--- Opening the window, picking a source, drawing it again

--- Check whether the list has this name, under either heading
local function IsInListing(listing, name)
  for _, names in ipairs({ listing.defaults, listing.yours }) do
    for _, listedName in ipairs(names) do
      if listedName == name then
        return true
      end
    end
  end

  return false
end

--- Draw the window again for what's picked
function M.Refresh()
  if not (window and window:IsShown()) then
    return
  end

  local listing = M.GetListing()
  if not IsInListing(listing, selectedName) then
    selectedName = nil
  end

  M.RefreshList(listing)
  if selectedName then
    RefreshSource(selectedName)
  else
    window.pane:Hide()
    window.empty:Show()
  end
end

function M.IsOpen()
  return window ~= nil and window:IsShown()
end

local isFollowing = false

--- Follow the item picked in RT Group Picker's sidebar as the test item
function M.FollowPickedItem()
  if isFollowing then
    return
  end

  isFollowing = true
  UI.OnPickedItem(Core.Guard(M, "following the item picked in the sidebar", function(link)
    M.SetTestItem(link)
  end))
end

--- Open the window, on the source called name when there's one
function M.Open(name)
  if not M.window then
    M.CreateWindow()
    RegisterPopups()
  end

  window = M.window
  Theme.Refresh()
  if name and name ~= "" and (M.GetSources()[name] or M.drafts[name]) then
    selectedName = name
  end

  if not selectedName then
    -- Nothing picked yet: the first default flag, else the player's first source
    local listing = M.GetListing()
    selectedName = listing.defaults[1] or listing.yours[1]
  end

  window:Show()
  M.Refresh()
end

--- Put this source on screen, or none when name is nil
function M.Select(name)
  selectedName = name
  if window then
    window.cellFor = nil
  end
  M.Refresh()
end
