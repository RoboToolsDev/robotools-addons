--[[
  What one module offers the others through the core, so two modules never call each other.
  There's one offer of each kind at a time, and nil takes it back.
]]

local _, ns = ...
local Core = ns.Core
local UI = Core.UI

local EYE_OFF_ALPHA = 0.45 -- there, but quiet
UI.EYE_SIZE = 16 -- an eye's click area. TSM's icon in it is 14

--- What is offered

UI.groupToggle = nil
--[[
  Offer every group tree a switch for each group, like RT Bags' eye that gives a group its section in the bags
  toggle.isOn(path), toggle.set(path, on): read it, and set it
  toggle.setBranch(path, on): sets the groups under it too. A click uses it when given, but set is always needed
  toggle.title, toggle.titleFor(path, isOn): its tip's title, and one for that group and state, or nil for title
  toggle.tip, toggle.tipFor(path): what it does, and that group's own words, or nil for tip
  toggle.hasEye(path): false for a group with no switch
  toggle.module: for error messages
]]
---@param toggle table|nil
function UI.SetGroupToggle(toggle)
  UI.groupToggle = toggle
end

local groupToggleListeners = Core.Listeners.NewList(nil, "redrawing a group's switch")

--- Hear when a group's switch changes anywhere
---@param callback fun()
function UI.OnGroupToggleChanged(callback)
  groupToggleListeners.Add(callback)
end

--- Tell every place that shows a group's switch that one changed. Whoever changes one has to call it
function UI.TellGroupToggleChanged()
  groupToggleListeners.Tell()
end

UI.folds = nil
--[[
  Offer the folds a module keeps, so a group folds the same in every tree that asks for them
  folds.isFolded(path): true or false, or nil for a group it knows nothing about, which the tree then decides
  folds.setFolded(path, folded): keeps it. A path is a group's, or a view row's ("view:<key>")
  folds.module: for error messages
]]
---@param folds table|nil
function UI.SetFolds(folds)
  UI.folds = folds
end

local foldsListeners = Core.Listeners.NewList(nil, "folding a group everywhere")

--- Hear when a fold changes anywhere
---@param callback fun()
function UI.OnFoldsChanged(callback)
  foldsListeners.Add(callback)
end

--- Tell every tree that a fold changed. Whoever changes one has to call it
function UI.TellFoldsChanged()
  foldsListeners.Tell()
end

UI.groupPanel = nil
--[[
  Offer a sidebar for the player's groups, so another module's window can have a button for it
  groupPanel.toggle(), groupPanel.isOpen(): open or fold it, and check if it's open
  groupPanel.isOnLeft(): true when it opens on the window's left
  groupPanel.minHeight: the window is at least this tall while it's open, so their bottom edges line up
  groupPanel.module: for error messages
]]
---@param groupPanel table|nil
function UI.SetGroupPanel(groupPanel)
  UI.groupPanel = groupPanel
end

local groupPanelListeners = Core.Listeners.NewList(nil, "following the groups sidebar")

--- Hear when the groups sidebar opens or shuts
---@param callback fun()
function UI.OnGroupPanelChanged(callback)
  groupPanelListeners.Add(callback)
end

--- Tell the listeners that the groups sidebar opened or shut. Whoever offers it has to call it each time
function UI.TellGroupPanelChanged()
  groupPanelListeners.Tell()
end

UI.viewRows = nil
--[[
  Offer the boxes that are no TSM group, like Suggest or Junk, for a group tree to list as views (UI/GroupTreeViews.lua)
  viewRows.rows(): the views in order, each with a key, a label and a tip, and maybe:
    before: the path of the top-level group it sits right above, or nil for the end
    under: the path of a group it sits under instead, as its last row
    fixed: true when it's always shown, so it has no switch
    noGroup: true when it never gets a TSM group, so it has no sync mark
    groupType: its type, as FileSystem.GetGroupTypeInfo takes it. Kept on the row, but nothing draws it yet
    children: its parts, { key, label, tip, noGroup, groupType } each
  viewRows.isOn(key), viewRows.set(key, on): its switch
  viewRows.titleFor(key, isOn): its switch tip's title, or nil for the view's name
  viewRows.place(key, beside, below): moves it next to { view = key } or { path = a top-level group's }
  viewRows.module: for error messages
]]
---@param viewRows table|nil
function UI.SetViewRows(viewRows)
  UI.viewRows = viewRows
end

local pickedItemListeners = Core.Listeners.NewList(nil, "following the picked item")

--- Say which item a module is working on, like the one last clicked in the Group Picker
---@param link string an item link
function UI.SetPickedItem(link)
  if type(link) ~= "string" then
    return
  end

  pickedItemListeners.Tell(link)
end

--- Hear each time another item is picked
---@param callback fun(link: string)
function UI.OnPickedItem(callback)
  pickedItemListeners.Add(callback)
end

local hoveredItemListeners = Core.Listeners.NewList(nil, "following the bag item under the mouse")
--[[
  Say which bag item is under the mouse, or nil when the mouse leaves
  item: { itemString, link, boxPaths }. boxPaths() gives the group tree rows its box stands for, nearest first
]]
---@param item table|nil
function UI.SetHoveredItem(item)
  hoveredItemListeners.Tell(item)
end

--- Hear every change of the bag item under the mouse, right away
---@param callback fun(item: table|nil)
function UI.OnHoveredItem(callback)
  hoveredItemListeners.Add(callback)
end

--- The eye that shows a switch

--- Paint an eye: lit while what it stands for is shown, dim while it isn't
---@param icon Texture
---@param isOn boolean
function UI.PaintEye(icon, isOn)
  UI.SetIcon(icon, "visible", isOn and "accent" or "textDim")
  icon:SetAlpha(isOn and 1 or EYE_OFF_ALPHA)
end
