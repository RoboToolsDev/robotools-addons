--[[
  The view rows in a group tree: boxes a module shows that TSM has no group for, like Suggest or Junk (UI.SetViewRows).
  A view is dim and takes no items or menu until Sync makes its group.
]]

local _, ns = ...
local Core = ns.Core
local UI = Core.UI

local VIEW_ROW_NOTE = "Not in TSM yet: Sync makes its group. Until then no items go in it."

--- Get the view rows an offer holds
local function GetOfferedRows(offer)
  if not (offer and offer.rows) then
    return {}
  end
  local rows = Core.RunSafely(offer.module, "reading the bags' views", offer.rows)
  return type(rows) == "table" and rows or {}
end

--- Get the offer a view row came from: the tree's own, else the one offered through the core
local function GetNodeOffer(node)
  return node.offer or UI.viewRows
end

--- Get a view row's path, which is never a TSM group's. What's open is kept by path
local function GetViewPath(key)
  return "view:" .. key
end

--- Make a view's node. A part has its view's key in parentView, and one under a group has that group in underGroup
local function CreateViewNode(view, offer, parentKey)
  local node = {
    isView = true,
    viewKey = view.key,
    name = tostring(view.label or view.key),
    path = GetViewPath(view.key),
    children = {},
    fixed = view.fixed,
    noGroup = view.noGroup == true,
    groupType = type(view.groupType) == "string" and view.groupType or nil,
    tip = view.tip,
    offer = offer,
    parentView = parentKey,
    underGroup = type(view.under) == "string" and view.under or nil,
  }

  local parts = type(view.children) == "table" and view.children or {}
  for _, part in ipairs(parts) do
    if type(part.key) == "string" then
      node.children[#node.children + 1] = CreateViewNode(part, offer, view.key)
    end
  end

  return node
end

--- Find a group's own row: its place in the rows, and the row
local function FindGroupRow(rows, path)
  for index, shownRow in ipairs(rows) do
    if not shownRow.node.isView and shownRow.node.path == path then
      return index, shownRow
    end
  end
end

--- Add a view as the last row of the group it sits under, while that group is open
local function AddViewUnderGroup(rows, view, offer, collapsedPaths)
  local groupPlace, groupRow = FindGroupRow(rows, view.under)
  if not groupPlace then
    return
  end

  -- With no subgroups there's no caret to open it with, so an old shut mark doesn't count
  if collapsedPaths[view.under] and #groupRow.node.children > 0 then
    return
  end

  local place = groupPlace + 1
  while rows[place] and rows[place].depth > groupRow.depth do
    place = place + 1
  end

  local node = CreateViewNode(view, offer)
  table.insert(rows, place, { node = node, depth = groupRow.depth + 1, label = node.name })
end

--- Get where a top-level view goes: above the group it names, else at the end
local function GetTopViewPlace(rows, view)
  if view.before then
    for index, shownRow in ipairs(rows) do
      if shownRow.depth == 0 and not shownRow.node.isView and shownRow.node.path == view.before then
        return index
      end
    end
  end

  return #rows + 1
end

--- Add a view among the top-level rows, with its parts under it while it's open
local function AddTopView(rows, view, offer, collapsedPaths)
  local node = CreateViewNode(view, offer)
  local place = GetTopViewPlace(rows, view)
  table.insert(rows, place, { node = node, depth = 0, label = node.name })
  if collapsedPaths[node.path] then
    return
  end

  for index, part in ipairs(node.children) do
    table.insert(rows, place + index, { node = part, depth = 1, label = part.name })
  end
end

--- Add an offer's view rows to a tree's rows: above the group each one names, under it, or at the end
---@param rows table[]
---@param offer table|nil
---@param collapsedPaths table|nil
function UI.AddViewRows(rows, offer, collapsedPaths)
  offer = offer or UI.viewRows
  collapsedPaths = collapsedPaths or {}
  for _, view in ipairs(GetOfferedRows(offer)) do
    if type(view.key) == "string" then
      if type(view.under) == "string" then
        AddViewUnderGroup(rows, view, offer, collapsedPaths)
      else
        AddTopView(rows, view, offer, collapsedPaths)
      end
    end
  end
end

--- Check if a view has parts, so a caret folds it
local function HasParts(view)
  return type(view.key) == "string" and type(view.children) == "table" and #view.children > 0
end

--- Shut every view that has parts, for a tree that starts with its groups shut
---@param collapsedPaths table
---@param offer table|nil
function UI.ShutViewRows(collapsedPaths, offer)
  for _, view in ipairs(GetOfferedRows(offer or UI.viewRows)) do
    if HasParts(view) then
      collapsedPaths[GetViewPath(view.key)] = true
    end
  end
end

--- Get the paths of the views that have parts, the ones a caret folds
---@param offer table|nil
---@return string[]
function UI.GetViewRowPaths(offer)
  local paths = {}
  for _, view in ipairs(GetOfferedRows(offer or UI.viewRows)) do
    if HasParts(view) then
      paths[#paths + 1] = GetViewPath(view.key)
    end
  end

  return paths
end

--- Check if a view row's switch is on
---@param node table a view row's node
---@return boolean
function UI.IsViewRowOn(node)
  local offer = GetNodeOffer(node)
  if node.fixed then
    return true
  end

  if not (offer and offer.isOn) then
    return false
  end

  return Core.RunSafely(offer.module, "checking a view's switch", offer.isOn, node.viewKey) and true or false
end

--- Flip a view row's switch, unless it's always shown
---@param node table
function UI.FlipViewRow(node)
  local offer = GetNodeOffer(node)
  if node.fixed or not (offer and offer.set) then
    return
  end
  Core.RunSafely(offer.module, "switching a view", offer.set, node.viewKey, not UI.IsViewRowOn(node))
end

--- Check if a view row can be dragged: not a view's part, nor one under a group
---@param node table
---@return boolean
function UI.CanDragViewRow(node)
  local offer = GetNodeOffer(node)
  return node.parentView == nil and node.underGroup == nil and offer ~= nil and offer.place ~= nil
end

--- Move a view next to a top-level row: { view = key } or { path = a group's }
---@param node table
---@param besidePlace table
---@param isBelow boolean
function UI.PlaceViewRow(node, besidePlace, isBelow)
  local offer = GetNodeOffer(node)
  if not (offer and offer.place) then
    return
  end
  Core.RunSafely(offer.module, "moving a view among your groups", offer.place, node.viewKey, besidePlace, isBelow)
end

--- Get a view row's switch tip: its title, its lines and the module it's from
---@param node table
---@return string title, string[] lines, RoboTools.Module|nil module
function UI.GetViewTip(node)
  local offer = GetNodeOffer(node)
  local lines = {}
  if not node.noGroup then
    lines[1] = VIEW_ROW_NOTE
  end

  if type(node.tip) == "string" and node.tip ~= "" then
    lines[#lines + 1] = node.tip
  end

  local title = offer
    and offer.titleFor
    and Core.RunSafely(offer.module, "explaining a view's switch", offer.titleFor, node.viewKey, UI.IsViewRowOn(node))
  if type(title) ~= "string" or title == "" then
    title = node.name
  end

  return title, lines, offer and offer.module
end

--- Get a view row's dev tooltip lines
---@param node table
---@return table[]
function UI.GetViewRowFields(node)
  local offer = GetNodeOffer(node)
  return {
    { "View", node.viewKey },
    { "Part of", node.parentView or node.underGroup or "none" },
    { "Gets a TSM group", tostring(not node.noGroup) },
    { "Shown", tostring(UI.IsViewRowOn(node)) },
    { "Always shown", tostring(node.fixed and true or false) },
    { "Offered by", offer and type(offer.module) == "table" and offer.module.title or "none" },
  }
end
