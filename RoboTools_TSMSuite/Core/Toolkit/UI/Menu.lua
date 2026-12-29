-- RoboToolsCore, front end: the shared right-click menu (UI.OpenMenu, part of UI.lua). It borrows its row look and
-- sizes from the dropdown (UI/Dropdown.lua, which loads first).

local _, ns = ...
local Core = ns.Core
local Theme = Core.Theme
local UI = Core.UI

local ROW_HEIGHT, EDGE = UI.DROPDOWN_ROW_HEIGHT, UI.MENU_EDGE

-- A small menu at the cursor (a right-click menu): one row per entry, in the dropdown's look. entries =
-- { { label = "Open in Flag Editor", onPick = fn() }, ... }. owner = the frame it came from (a press on it doesn't
-- close the menu, so its own click can open it again); module / context name it in error messages. A pick, a
-- click elsewhere, Esc (that Esc only, the window under it stays) or the owner hiding (its window closing) closes it.
-- An entry that can't be picked now: { label, disabled = true, why = "the reason" }. It is drawn faint, its hover
-- (help) shows why, and a click on it does nothing (the menu stays open). The row stays a live button, so its hover
-- works.
-- An entry that can be picked may carry tip = "what it does" for its hover.
local menu -- the one menu every caller shares (made on first use)
local escButton -- the hidden button Esc is bound to while the menu shows (made on first use)
local MENU_NAME, MENU_ROW_WIDTH = "RoboTools_Menu", 170
local UNDER_GAP = 2 -- (a menu opened under its owner: the room between them, like a dropdown's list)

--- Its caller's onClose, once (whichever way it shuts: Shut, or its OnHide for a click elsewhere)
local function RunOnClose()
  local closed = menu.onClose
  menu.onClose = nil
  if closed then
    Core.SafeCall(menu.module, "closing a menu", closed)
  end
end

local ReleaseEsc -- (below)

--- An entry's tip: why it's off for a grayed one, else its own tip if it has one
local function WhyOff(row)
  if row.disabled then
    return row.why
  end
  return row.tip
end

--- The module whose menu is open (the rows are shared by every menu)
local function MenuModule()
  return menu.module
end

--- Shuts the menu (its rows hiding take a tip of theirs with them)
local function Shut()
  menu:Hide()
  ReleaseEsc()
  RunOnClose()
end

-- Esc while the menu shows: the menu's own key handler alone didn't hold in the game (Esc closed the bags under it
-- too), so while it shows Esc is also bound to a hidden button that shuts only the menu. A binding can't change in
-- combat, and the key handler is off then (UI.CloseOnEscapeAlone): a menu up when combat starts keeps its binding, so
-- Esc still shuts it alone; a menu opened in combat has neither, so Esc is the game's (it closes the window under
-- the menu, and the menu with it). A binding left behind is let go of after combat.
local ESC_BUTTON = "RoboTools_MenuEscape"

function ReleaseEsc()
  if not (menu and menu.escBound) then
    return
  end

  if InCombatLockdown and InCombatLockdown() then
    menu.escRelease = true
    return
  end

  if ClearOverrideBindings then
    ClearOverrideBindings(menu)
  end

  menu.escBound, menu.escRelease = false, false
end

-- Esc, through the hidden button: shuts the menu; with no menu up (a binding left behind in combat), Esc does what
-- it always does
local function OnEscButton()
  if menu and menu:IsShown() then
    Shut()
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

local function BindEsc()
  if menu.escBound or not (SetOverrideBindingClick and CreateFrame) then
    return
  end

  if InCombatLockdown and InCombatLockdown() then
    return
  end

  if not escButton then
    escButton = CreateFrame("Button", ESC_BUTTON, UIParent)
    -- (an error is logged for the module whose menu is open now: the one button outlives every menu)
    escButton:SetScript("OnClick", function()
      Core.SafeCall(menu.module, "closing a menu", OnEscButton)
    end)
  end

  SetOverrideBindingClick(menu, true, "ESCAPE", ESC_BUTTON)
  menu.escBound = true
end

local function CloseWithOwner(owner) -- (hooked once per owner)
  if owner.menuCloseHooked or not owner.HookScript then
    return
  end

  owner.menuCloseHooked = true
  owner:HookScript("OnHide", function(self)
    if menu and menu.owner == self then
      Shut()
    end
  end)
end

local function MenuRow(index)
  local row = menu.rows[index]
  if row then
    return row
  end

  row = CreateFrame("Button", nil, menu)
  row:SetHeight(ROW_HEIGHT)
  row:SetPoint("TOPLEFT", menu, "TOPLEFT", EDGE, -EDGE - (index - 1) * ROW_HEIGHT)
  row:SetPoint("TOPRIGHT", menu, "TOPRIGHT", -EDGE, -EDGE - (index - 1) * ROW_HEIGHT)
  UI.HoverFill(row)
  UI.AddDevInfo(row, "menu entry", nil, nil, function(self)
    return self.text and self.text:GetText()
  end)

  row.text = Theme.Text(row:CreateFontString(nil, "ARTWORK"), "text")
  row.text:SetPoint("LEFT", row, "LEFT", 6, 0)
  row.text:SetPoint("RIGHT", row, "RIGHT", -6, 0)
  row.text:SetJustifyH("LEFT")
  row.text:SetWordWrap(false)
  row:SetScript("OnEnter", function(self)
    if not self.disabled then
      UI.SetHover(self, true)
    end
  end)

  row:SetScript("OnLeave", function(self) UI.SetHover(self, false) end)
  -- (a grayed entry says why it's off, which is help; an entry cut to fit shows in full on a pause when it has nothing
  -- to say)
  UI.AddTip(row, { text = WhyOff, reveals = row.text, module = MenuModule, context = "showing a menu entry's tip" })
  row:SetScript("OnClick", function(self)
    if self.disabled then
      return
    end
    Shut()
    Core.SafeCall(menu.module, menu.context, self.onPick)
  end)

  menu.rows[index] = row
  return row
end

--- One entry onto its row. The rows are shared by every menu, so each open sets all of a row's state again.
local function FillRow(row, entry)
  local disabled = entry.disabled == true
  row.onPick, row.disabled, row.why = entry.onPick, disabled, disabled and entry.why or nil
  row.tip = entry.tip
  row.text:SetText(entry.label)
  row.text:SetTextColor(Theme.Color(disabled and "textDim" or "text"))
  row.text:SetAlpha(disabled and Theme.DISABLED_ALPHA or 1)
  UI.SetHover(row, false)
end

-- onClose = fn() once the menu shuts, however it does (a row keeps its lit look while its menu is open). under =
-- true: it opens under its owner, left edges lined up, like a dropdown's list (a button's menu, More on the Suite
-- page); left out, at the cursor (a right-click menu).
---@param owner Frame
---@param entries table[] { label = string, onPick = fun(), disabled = boolean|nil, why = string|nil, tip = string|nil }
---@param module RoboTools.Module|nil
---@param context string|nil
---@param onClose fun()|nil
---@param under boolean|nil
function UI.OpenMenu(owner, entries, module, context, onClose, under)
  if menu then
    Shut()
  end -- (a menu already open elsewhere shuts first: its onClose runs, its click-away restarts)

  if not menu then
    menu = CreateFrame("Frame", MENU_NAME, UIParent, UI.BACKDROP_TEMPLATE)
    -- Esc closes the menu and nothing else (the game's own Esc list closes every window in it at once, so the
    -- menu isn't in that list, like the Confirm popup): any other key goes on to the game. Hidden, it takes no keys;
    -- nor in combat (UI.CloseOnEscapeAlone).
    UI.CloseOnEscapeAlone(menu, Shut)
    menu:SetFrameStrata("FULLSCREEN_DIALOG")
    menu:SetClampedToScreen(true)
    menu:EnableMouse(true)
    menu:Hide()
    menu.rows = {}
    UI.MenuBox(menu)
    UI.AddDevInfo(menu, "menu", module, function(self)
      local owner = self.owner
      return {
        { "Opened from", UI.FrameName(owner) or (owner and "an unnamed frame") or "nothing" },
        { "Entries", tostring(self.entryCount or 0) },
        { "What it does", tostring(self.context) },
      }
    end)

    UI.HideOnClickAway(menu, function() return menu.owner end, "closing a menu")
    menu:HookScript("OnHide", RunOnClose)
    menu:HookScript("OnShow", BindEsc)
    menu:HookScript("OnHide", ReleaseEsc)
    -- (combat over: a binding left behind by a menu that shut in combat goes; a menu still up, opened in combat
    -- with no binding, gets its own)
    Core.RegisterEvent(menu, "PLAYER_REGEN_ENABLED", function()
      if menu:IsShown() then
        menu.escRelease = false
        BindEsc()
      elseif menu.escRelease then
        ReleaseEsc()
      end
    end, "setting the Esc key right after combat")

    UI.menu = menu -- (the shared menu frame, for tests)
  end

  menu.owner, menu.module, menu.context, menu.onClose = owner, module, context or "using a menu", onClose
  menu.entryCount = #entries
  UI.SetDevOwner(menu, module) -- (the one shared menu belongs to whoever opened it last)
  CloseWithOwner(owner)
  menu:SetSize(MENU_ROW_WIDTH + 2 * EDGE, #entries * ROW_HEIGHT + 2 * EDGE)
  for index, entry in ipairs(entries) do
    local row = MenuRow(index)
    UI.SetDevOwner(row, module)
    FillRow(row, entry)
    row:Show()
  end

  for index = #entries + 1, #menu.rows do menu.rows[index]:Hide() end
  menu:ClearAllPoints()
  if under then
    menu:SetPoint("TOPLEFT", owner, "BOTTOMLEFT", 0, -UNDER_GAP)
    menu:Show()
    return
  end

  local cursorX, cursorY = 0, 0
  if GetCursorPosition then
    cursorX, cursorY = GetCursorPosition()
  end

  local scale = tonumber(UIParent.GetEffectiveScale and UIParent:GetEffectiveScale()) or 1
  menu:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", cursorX / scale, cursorY / scale)
  menu:Show()
end
