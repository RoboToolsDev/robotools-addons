-- The right-click menu every module shares. It uses the dropdown's sizes, so UI/Dropdown.lua loads first

local _, ns = ...
local Core = ns.Core
local Theme = Core.Theme
local UI = Core.UI

--- Settings

local ROW_HEIGHT, EDGE = UI.DROPDOWN_ROW_HEIGHT, UI.MENU_EDGE
local MENU_NAME, MENU_ROW_WIDTH = "RoboTools_Menu", 170
local ESC_BUTTON = "RoboTools_MenuEscape"
local UNDER_GAP = 2 -- between the menu and its owner, like a dropdown's list
local ROW_TEXT_MARGIN = 6 -- a row's words, from each side

--- The menu

local menu -- made on first use
local escButton -- the hidden button Esc is bound to while the menu shows

--- Run the caller's onClose once, whichever way the menu shuts
local function RunOnClose()
  local onClose = menu.onClose
  menu.onClose = nil
  if onClose then
    Core.RunSafely(menu.module, "closing a menu", onClose)
  end
end

--[[
  Esc while the menu shows. Its key handler alone didn't hold in the game, and Esc closed the bags under it too, so Esc
  is also bound to a hidden button. A binding can't change in combat: one left behind is let go of after it.
]]

--- Unbind Esc from the hidden button, or in combat note that it has to happen after
local function ReleaseEsc()
  if not (menu and menu.isEscBound) then
    return
  end

  if InCombatLockdown and InCombatLockdown() then
    menu.needsEscRelease = true
    return
  end

  if ClearOverrideBindings then
    ClearOverrideBindings(menu)
  end

  menu.isEscBound, menu.needsEscRelease = false, false
end

--- Close the menu
local function CloseMenu()
  menu:Hide()
  ReleaseEsc()
  RunOnClose()
end

--- Close the menu on Esc. With no menu up, from a binding left behind in combat, do what Esc always does
local function OnEscButton()
  if menu and menu:IsShown() then
    CloseMenu()
    return
  end

  ReleaseEsc()
  if CloseSpecialWindows and CloseSpecialWindows() then
    return
  end

  if ToggleGameMenu then
    ToggleGameMenu()
  end
end

--- Bind Esc to the hidden button, out of combat only
local function BindEsc()
  if menu.isEscBound or not (SetOverrideBindingClick and CreateFrame) then
    return
  end

  if InCombatLockdown and InCombatLockdown() then
    return
  end

  if not escButton then
    escButton = CreateFrame("Button", ESC_BUTTON, UIParent)
    -- The one button outlives every menu, so an error goes to the module whose menu is open now
    escButton:SetScript("OnClick", function()
      Core.RunSafely(menu.module, "closing a menu", OnEscButton)
    end)
  end

  SetOverrideBindingClick(menu, true, "ESCAPE", ESC_BUTTON)
  menu.isEscBound = true
end

--- Hook the menu's owner once, so the menu shuts when it hides
local function HookOwnerHide(owner)
  if owner.isMenuCloseHooked or not owner.HookScript then
    return
  end

  owner.isMenuCloseHooked = true
  owner:HookScript("OnHide", function(self)
    if menu and menu.owner == self then
      CloseMenu()
    end
  end)
end

--- Get an entry's tip: why it's off, else its own
local function GetEntryTip(row)
  if row.isDisabled then
    return row.reason
  end
  return row.tip
end

--- Get the module whose menu is open, since every menu shares the rows
local function GetMenuModule()
  return menu.module
end

--- Get a menu row, made the first time
local function GetMenuRow(index)
  local row = menu.rows[index]
  if row then
    return row
  end

  row = CreateFrame("Button", nil, menu)
  row:SetHeight(ROW_HEIGHT)
  row:SetPoint("TOPLEFT", menu, "TOPLEFT", EDGE, -EDGE - (index - 1) * ROW_HEIGHT)
  row:SetPoint("TOPRIGHT", menu, "TOPRIGHT", -EDGE, -EDGE - (index - 1) * ROW_HEIGHT)

  UI.AddHoverFill(row)
  UI.AddDevInfo(row, "menu entry", nil, nil, function(self)
    return self.text and self.text:GetText()
  end)

  row.text = Theme.StyleText(row:CreateFontString(nil, "ARTWORK"), "text")
  row.text:SetPoint("LEFT", row, "LEFT", ROW_TEXT_MARGIN, 0)
  row.text:SetPoint("RIGHT", row, "RIGHT", -ROW_TEXT_MARGIN, 0)
  row.text:SetJustifyH("LEFT")
  row.text:SetWordWrap(false)

  row:SetScript("OnEnter", function(self)
    if not self.isDisabled then
      UI.SetHover(self, true)
    end
  end)

  row:SetScript("OnLeave", function(self) UI.SetHover(self, false) end)

  -- A grayed entry says why it's off, and a cut one shows in full on a pause
  UI.AddTip(
    row,
    { text = GetEntryTip, reveals = row.text, module = GetMenuModule, context = "showing a menu entry's tip" }
  )

  row:SetScript("OnClick", function(self)
    if self.isDisabled then
      return
    end
    CloseMenu()
    Core.RunSafely(menu.module, menu.context, self.onPick)
  end)

  menu.rows[index] = row
  return row
end

--- Fill a row. Every menu shares the rows, so each open sets all of a row again
local function FillRow(row, entry)
  local isDisabled = entry.disabled == true
  row.onPick, row.isDisabled, row.reason = entry.onPick, isDisabled, isDisabled and entry.reason or nil
  row.tip = entry.tip
  row.text:SetText(entry.label)
  row.text:SetTextColor(Theme.GetColor(isDisabled and "textDim" or "text"))
  row.text:SetAlpha(isDisabled and Theme.DISABLED_ALPHA or 1)
  UI.SetHover(row, false)
end

--- Get the open menu's dev tooltip lines
local function GetMenuFields(shownMenu)
  local owner = shownMenu.owner
  return {
    { "Opened from", UI.GetFrameName(owner) or (owner and "an unnamed frame") or "nothing" },
    { "Entries", tostring(shownMenu.entryCount or 0) },
    { "What it does", tostring(shownMenu.context) },
  }
end

--- After combat, let go of a binding left behind, or bind Esc for a menu opened in combat
local function OnCombatEnd()
  if menu:IsShown() then
    menu.needsEscRelease = false
    BindEsc()
  elseif menu.needsEscRelease then
    ReleaseEsc()
  end
end

--- Make the one menu frame
local function CreateMenu(module)
  menu = CreateFrame("Frame", MENU_NAME, UIParent, UI.BACKDROP_TEMPLATE)
  -- Esc closes only the menu. On the game's Esc list, it would close every window at once
  UI.CloseOnEscapeAlone(menu, CloseMenu)
  menu:SetFrameStrata("FULLSCREEN_DIALOG")
  menu:SetClampedToScreen(true)
  menu:EnableMouse(true)
  menu:Hide()

  menu.rows = {}
  UI.AddMenuBox(menu)
  UI.AddDevInfo(menu, "menu", module, GetMenuFields)

  UI.HideOnClickAway(menu, function() return menu.owner end, "closing a menu")
  menu:HookScript("OnHide", RunOnClose)
  menu:HookScript("OnShow", BindEsc)
  menu:HookScript("OnHide", ReleaseEsc)
  Core.RegisterEvent(menu, "PLAYER_REGEN_ENABLED", OnCombatEnd, "setting the Esc key right after combat")

  UI.menu = menu -- Options.CreateMenuButton reads it to close its own menu, and so do the tests
end

--- Show the entries in the menu's rows, and size the menu to them
local function FillMenu(entries, module)
  menu:SetSize(MENU_ROW_WIDTH + 2 * EDGE, #entries * ROW_HEIGHT + 2 * EDGE)

  for index, entry in ipairs(entries) do
    local row = GetMenuRow(index)
    UI.SetDevOwner(row, module)
    FillRow(row, entry)
    row:Show()
  end

  for index = #entries + 1, #menu.rows do menu.rows[index]:Hide() end
end

--- Put the menu's top left corner at the cursor
local function PlaceAtCursor()
  local cursorX, cursorY = 0, 0
  if GetCursorPosition then
    cursorX, cursorY = GetCursorPosition()
  end

  local scale = tonumber(UIParent.GetEffectiveScale and UIParent:GetEffectiveScale()) or 1
  menu:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", cursorX / scale, cursorY / scale)
end

--[[
  Open a menu at the cursor. A pick, a click elsewhere, Esc or the owner hiding closes it
  owner: the frame it came from. A press on it doesn't close the menu, so its own click can open it again
  entries: disabled grays one out and reason is its tip then. tip is for one that works
  module, context: for error messages
  onClose(): runs once it shuts, however it does
  isUnderOwner: true to open it under its owner, like a dropdown's list
]]
---@param owner Frame
---@param entries table[] { label = string, onPick = fun(), disabled = boolean?, reason = string?, tip = string? }
---@param module RoboTools.Module|nil
---@param context string|nil
---@param onClose fun()|nil
---@param isUnderOwner boolean|nil
function UI.OpenMenu(owner, entries, module, context, onClose, isUnderOwner)
  -- One already open shuts first, so its onClose runs
  if menu then
    CloseMenu()
  end

  if not menu then
    CreateMenu(module)
  end

  menu.owner, menu.module, menu.context, menu.onClose = owner, module, context or "using a menu", onClose
  menu.entryCount = #entries
  UI.SetDevOwner(menu, module) -- it belongs to whoever opened it last
  HookOwnerHide(owner)
  FillMenu(entries, module)

  menu:ClearAllPoints()
  if isUnderOwner then
    menu:SetPoint("TOPLEFT", owner, "BOTTOMLEFT", 0, -UNDER_GAP)
  else
    PlaceAtCursor()
  end

  menu:Show()
end
