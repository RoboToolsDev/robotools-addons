-- RoboToolsCore, front end: the group popup (UI widget, part of UI.lua). Split from UI/GroupTree.lua, whose tree it
-- holds and whose sizes it uses.

local _, ns = ...
local Core = ns.Core
local Theme = Core.Theme
local UI = Core.UI
local SIZE = Theme.SIZE

-- A popup that asks for a TSM group: a title, the close X and the group tree. popup:OpenAt(anchor, current)
-- shows it under anchor (the button that asked). A pick, Esc, the X or a click anywhere else closes it.
-- opts = { title ("Pick a TSM group"), width (a side panel's), module = M, context = what picking does,
--   onPick = fn(path), isChecked = fn(path) (see UI.GroupTree), sizes = fn() -> the module's table its size
--   is kept in (under name; default UI.SavedSizes()) }. popup.tree is the tree, popup.grip its resize grip
-- (width, and the most the list grows to).
local GROUP_POPUP_EDGE = 10 -- the popup's edge to its title and tree
---@param name string the popup's global name
---@param opts table
---@return Frame popup
function UI.GroupPopup(name, opts)
  local width = opts.width or SIZE.panel
  local popup = CreateFrame("Frame", name, UIParent, UI.BACKDROP_TEMPLATE)
  popup:SetFrameStrata("FULLSCREEN_DIALOG") -- above the settings it's opened from
  popup:SetClampedToScreen(true)
  UI.AddWindowMouse(popup, opts.module)
  popup:SetWidth(width)
  popup:Hide()
  UI.PopupBox(popup)
  UI.AddDevInfo(popup, "group popup", opts.module, function(self)
    local anchor = self.anchor
    local current = self.tree and self.tree.current
    return {
      { "Opened from", UI.FrameName(anchor) or (anchor and "an unnamed frame") or "nothing" },
      { "Current group", current and current ~= "" and current or "none" },
    }
  end, function(self) return self.title and self.title:GetText() end)
  popup.close = UI.CloseButton(popup, function() popup:Hide() end, opts.module, "closing the group list")
  popup.close:SetPoint("TOPRIGHT", popup, "TOPRIGHT", -SIZE.pad, -SIZE.pad)
  popup.title = Theme.Text(popup:CreateFontString(nil, "ARTWORK", "GameFontNormal"), "title")
  popup.title:SetPoint("LEFT", popup, "TOPLEFT", GROUP_POPUP_EDGE, -SIZE.pad - SIZE.button / 2) -- level with the X
  popup.title:SetPoint("RIGHT", popup.close, "LEFT", -SIZE.pad, 0)
  popup.title:SetJustifyH("LEFT")
  popup.title:SetWordWrap(false)
  popup.title:SetText(opts.title or "Pick a TSM group")
  UI.AddTip(popup.title, { kind = "reveal", module = opts.module, context = "showing the group list's full title" })
  local treeTop = SIZE.pad + SIZE.button + SIZE.pad -- the tree starts under the title's row
  popup.tree = UI.GroupTree(popup, {
    width = width - 2 * GROUP_POPUP_EDGE, module = opts.module, context = opts.context, isChecked = opts.isChecked,
    onPick = function(path)
      popup:Hide()
      opts.onPick(path)
    end,
    onEscape = function() popup:Hide() end,
    onOpenTSMGroups = function() popup:Hide() end, -- (TSM's window takes over)
    onLayout = function(treeHeight) popup:SetHeight(treeTop + treeHeight + GROUP_POPUP_EDGE) end,
  })
  popup.tree:SetPoint("TOPLEFT", popup, "TOPLEFT", GROUP_POPUP_EDGE, -treeTop)
  -- The grip: a new width, and the most the list grows to (the popup stays as tall as what it shows)
  local frameRoom = treeTop + GROUP_POPUP_EDGE -- the popup's height around its tree
  local function ApplySize(newWidth, newHeight)
    popup:SetWidth(newWidth)
    popup.tree:Resize(newWidth - 2 * GROUP_POPUP_EDGE, newHeight - frameRoom)
  end
  popup.grip = UI.SavedSizeGrip(popup, name, { module = opts.module, context = "resizing the group list",
    sizes = opts.sizes, apply = ApplySize, minWidth = SIZE.panel * 0.75,
    minHeight = frameRoom + UI.GROUP_TREE_MIN_HEIGHT,
    defaultWidth = width, defaultHeight = frameRoom + UI.GROUP_TREE_HEIGHT })
  -- (popup.anchor = the button that opened it: OpenAt sets it)
  UI.HideOnClickAway(popup, function() return popup.anchor end, "closing the group list")
  UI.CloseOnEscape(name)

  function popup:OpenAt(anchor, current)
    Theme.Refresh() -- picks up a TSM theme switch
    self.anchor = anchor
    ApplySize(self.grip:SavedSize())
    self.tree:Open(current)
    self:ClearAllPoints()
    self:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -2)
    self:Show()
    self:Raise()
  end
  return popup
end
