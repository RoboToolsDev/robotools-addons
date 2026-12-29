-- RoboToolsCore, front end: what one module offers the others through the core (part of UI.lua, split from
-- UI/GroupTree.lua), so two modules never call each other: a switch for each group, the folds, the groups sidebar,
-- the bags' views, the picked item, the bag item under the mouse. Also the eye those switches are drawn with.

local _, ns = ...
local Core = ns.Core
local UI = Core.UI

-- A switch for each group that one module offers every group tree that asks for it (RT Bags: show the
-- group as a section in your bags), so another module's tree can show it without the two calling each other.
-- UI.SetGroupToggle({ isOn = fn(path) -> bool, set = fn(path, on), title = its tooltip's title, titleFor =
-- fn(path, isOn) -> the title for that group and state, or nil for title, tip = what it
-- does, tipFor = fn(path) -> that group's own tip or nil (a group with a job: what its box holds), module = M,
-- hasEye = fn(path) -> bool: false for a group with no switch }). One at a time; nil = none. The module's own tree
-- (its settings page) can take the same table as opts.groupToggle.
UI.groupToggle = nil
---@param toggle table|nil
function UI.SetGroupToggle(toggle)
  UI.groupToggle = toggle
end

-- What shows an eye (a group tree, the RT Bags page's checkboxes) asks to hear when one changes anywhere, so every
-- place that shows the one setting redraws at once; whoever changes one calls UI.GroupToggleChanged.
local groupToggleListeners = Core.Listeners.New(nil, "redrawing a group's switch")
---@param fn fun()
function UI.OnGroupToggleChanged(fn)
  groupToggleListeners.Add(fn)
end

function UI.GroupToggleChanged()
  groupToggleListeners.Tell()
end

-- The folds one module keeps for your groups (RT Bags: which boxes and subgroups are folded in your bags), offered
-- so every group tree that asks folds the same groups, both ways (kitchen T62, N29): fold a group anywhere and it
-- folds everywhere. UI.SetFolds({ isFolded = fn(path) -> true / false, or nil for a group the module knows nothing
-- about (the tree's own start then), setFolded = fn(path, folded), module = M }). path is a tree path: a TSM group's,
-- or a view row's ("view:<key>"). One at a time; nil = none. The module's own tree (its settings page) can take the
-- same table as opts.folds; true asks for this one.
UI.folds = nil
---@param folds table|nil
function UI.SetFolds(folds)
  UI.folds = folds
end

-- Every tree that follows the folds asks to hear when one changes anywhere; whoever changes one calls UI.FoldsChanged
local foldsListeners = Core.Listeners.New(nil, "folding a group everywhere")
---@param fn fun()
function UI.OnFoldsChanged(fn)
  foldsListeners.Add(fn)
end

function UI.FoldsChanged()
  foldsListeners.Tell()
end

-- A sidebar for your TSM groups that one module offers (RT Group Picker's, beside the bags), so another module's
-- window can have a button for it without the two calling each other.
-- UI.SetGroupPanel({ toggle = fn() opens or folds it, isOpen = fn() -> whether it's open now,
-- isOnLeft = fn() -> whether it opens on the window's left, minHeight = the least height it needs (the window
-- is at least that tall while it's open, so the two bottom edges line up), module = M }). One at a time; nil = none.
UI.groupPanel = nil
---@param groupPanel table|nil
function UI.SetGroupPanel(groupPanel)
  UI.groupPanel = groupPanel
end

-- Whoever offers the sidebar calls UI.GroupPanelChanged() each time it opens or shuts; a window that shows something
-- in its place while it's shut (the bags' Sync and Cancel) hears it with UI.OnGroupPanelChanged(fn)
local groupPanelListeners = Core.Listeners.New(nil, "following the groups sidebar")
---@param fn fun()
function UI.OnGroupPanelChanged(fn)
  groupPanelListeners.Add(fn)
end

function UI.GroupPanelChanged()
  groupPanelListeners.Tell()
end

-- The boxes a window shows that are no TSM group (RT Bags: Suggest, Other, Junk, Full Inventory), offered so a group
-- tree can list them among the groups in the same order, as views (one order in RT Bags, its settings page and the
-- Group Picker). UI.SetViewRows({ rows = fn() -> { { key, label, before = the top-level
-- group's path it sits right above (nil = below the last), under = a group's path it sits under instead (its last
-- row while it's open), fixed = true when it's always shown, noGroup = true when it never gets a TSM group (no sync
-- mark, no Sync line), groupType = its Group Type icon (GroupTypeInfo's key; nil = none), tip, children = its
-- parts { { key, label, tip, noGroup, groupType } } (Suggest's Vendor, Disenchant,
-- AH and No Suggestion: rows under it, the same switch) } },
-- isOn = fn(key), set = fn(key, on), titleFor = fn(key, isOn) -> its switch tip's title by state (nil: the
-- view's name), place = fn(key, beside, below) (beside = { view = key } or { path = a top-level
-- group's path }), module = M }). One at a time; nil = none. The tree side: UI/GroupTreeViews.lua.
UI.viewRows = nil
---@param viewRows table|nil
function UI.SetViewRows(viewRows)
  UI.viewRows = viewRows
end

-- The item a module is working on right now (RT Group Picker's sidebar: the item row last clicked or moved), for any
-- other module that wants to follow along (the Flag Editor's test item). UI.SetPickedItem(link) says it;
-- UI.OnPickedItem(fn) hears it: fn(link) each time a new item is picked.
local pickedItemListeners = Core.Listeners.New(nil, "following the picked item")
---@param link string an item link
function UI.SetPickedItem(link)
  if type(link) ~= "string" then
    return
  end
  pickedItemListeners.Tell(link)
end

---@param fn fun(link: string)
function UI.OnPickedItem(fn)
  pickedItemListeners.Add(fn)
end

-- The bag item under the mouse right now (RT Bags says it, for its bags and its bank), so another module can show
-- where it belongs (RT Group Picker's tree). UI.SetHoveredItem(item) says it, nil when the mouse leaves; item =
-- { itemString, link, boxPaths = fn() -> the group tree rows its box stands for, nearest first: where an item in no
-- group shows }. UI.OnHoveredItem(fn) hears it: fn(item) at every change, at once (whoever listens waits as long as
-- it wants).
local hoveredItemListeners = Core.Listeners.New(nil, "following the bag item under the mouse")
---@param item table|nil
function UI.SetHoveredItem(item)
  hoveredItemListeners.Tell(item)
end

---@param fn fun(item: table|nil)
function UI.OnHoveredItem(fn)
  hoveredItemListeners.Add(fn)
end

local EYE_OFF_ALPHA = 0.45 -- the eye of something that isn't shown: there, but quiet

-- Paints an eye switch's icon: lit (the accent color) while what it stands for is shown, dim while it isn't
---@param icon Texture
---@param isOn boolean
function UI.PaintEye(icon, isOn)
  UI.SetIcon(icon, "visible", isOn and "accent" or "textDim")
  icon:SetAlpha(isOn and 1 or EYE_OFF_ALPHA)
end

UI.EYE_SIZE = 16 -- an eye switch's click area (the icon itself is TSM's 14px one)
