-- RoboToolsCore, front end: the view rows in a group tree (part of UI/GroupTree.lua, split off for room). A module
-- offers the boxes it shows that are no TSM group through UI.SetViewRows (RT Bags: Suggest, Other, Junk, Full
-- Inventory); a tree made with opts.viewRows lists them among the top-level groups, in the module's own order (one
-- order in RT Bags, its settings page and the Group Picker). A view row is a box whose group TSM hasn't got (setup
-- said No, or the group was deleted in TSM): a normal row, dim, its sync mark gray; its eye is the module's switch
-- for it (none on a box that's always shown); it can be dragged among the top-level rows (UI/GroupTreeDrag.lua). No
-- items drop on it, no menu, until a resync makes its group. A view can have parts under it (Suggest's Vendor,
-- Disenchant and AH), each with its own switch; they fold with the view's caret and don't drag.

local _, ns = ...
local Core = ns.Core
local UI = Core.UI

local VIEW_ROW_NOTE = "Not in TSM yet: Sync makes its group. Until then no items go in it."

-- The view rows an offer holds, in its order: { key, label, before, fixed, tip, children }, or {} when there's none
local function OfferedRows(offer)
  if not (offer and offer.rows) then return {} end
  local rows = Core.SafeCall(offer.module, "reading the bags' views", offer.rows)
  return type(rows) == "table" and rows or {}
end

-- The offer a view row came from (the tree's own, else the one offered through the core)
local function OfferOf(node)
  return node.offer or UI.viewRows
end

-- A view row's path in the tree: never a TSM group's (the open and shut groups are kept by path)
local function ViewPath(key)
  return "view:" .. key
end

-- A view's node: { isView = true, viewKey, name, path (ViewPath), children (its parts' nodes), fixed, tip, offer,
-- parentView (a part's: its view's key) }
local function ViewNode(view, offer, parentKey)
  local node = { isView = true, viewKey = view.key, name = tostring(view.label or view.key), path = ViewPath(view.key),
    children = {}, fixed = view.fixed, tip = view.tip, offer = offer, parentView = parentKey }
  for _, part in ipairs(type(view.children) == "table" and view.children or {}) do
    if type(part.key) == "string" then node.children[#node.children + 1] = ViewNode(part, offer, view.key) end
  end
  return node
end

-- Puts an offer's view rows into a tree's rows (TSM.GroupRows' shape: { node, depth, label }), each right above the
-- top-level group it comes before, or at the end. A view's parts (Suggest's Vendor, Disenchant and AH: view.children,
-- { key, label, tip } each, the same switch as a view) sit under it one level in, unless collapsed[its path] shuts it.
-- offer: left out, the one offered through the core (UI.viewRows).
---@param rows table[]
---@param offer table|nil
---@param collapsed table|nil
function UI.AddViewRows(rows, offer, collapsed)
  offer = offer or UI.viewRows
  collapsed = collapsed or {}
  for _, view in ipairs(OfferedRows(offer)) do
    if type(view.key) == "string" then
      local node = ViewNode(view, offer)
      local place = #rows + 1
      for index, shown in ipairs(rows) do
        if view.before and shown.depth == 0 and not shown.node.isView and shown.node.path == view.before then
          place = index
          break
        end
      end
      table.insert(rows, place, { node = node, depth = 0, label = node.name })
      if not collapsed[node.path] then
        for index, part in ipairs(node.children) do
          table.insert(rows, place + index, { node = part, depth = 1, label = part.name })
        end
      end
    end
  end
end

-- Shuts every view that has parts (a tree that starts with its groups shut starts with these shut too)
---@param collapsed table
---@param offer table|nil
function UI.ShutViewRows(collapsed, offer)
  for _, view in ipairs(OfferedRows(offer or UI.viewRows)) do
    if type(view.key) == "string" and type(view.children) == "table" and #view.children > 0 then
      collapsed[ViewPath(view.key)] = true
    end
  end
end

-- Whether a view row's switch is on
---@param node table a view row's node
---@return boolean
function UI.ViewRowOn(node)
  local offer = OfferOf(node)
  if node.fixed then return true end
  if not (offer and offer.isOn) then return false end
  return Core.SafeCall(offer.module, "checking a view's switch", offer.isOn, node.viewKey) and true or false
end

-- Flips a view row's switch (not one that's always shown)
---@param node table
function UI.FlipViewRow(node)
  local offer = OfferOf(node)
  if node.fixed or not (offer and offer.set) then return end
  Core.SafeCall(offer.module, "switching a view", offer.set, node.viewKey, not UI.ViewRowOn(node))
end

-- Whether a view row can be dragged: a view (not one of its parts) whose offer can move it
---@param node table
---@return boolean
function UI.CanDragViewRow(node)
  local offer = OfferOf(node)
  return node.parentView == nil and offer ~= nil and offer.place ~= nil
end

-- Moves a view row next to a top-level row (beside = { view = key } or { path = a group's path }; below = after it)
---@param node table
---@param beside table
---@param below boolean
function UI.PlaceViewRow(node, beside, below)
  local offer = OfferOf(node)
  if not (offer and offer.place) then return end
  Core.SafeCall(offer.module, "moving a view among your groups", offer.place, node.viewKey, beside, below)
end

-- A view row's switch tip: its title (the offer's titleFor by the switch's state, else the view's name), the lines
-- under it (what a view is, then the module's own line), and the module that offers the view
---@param node table
---@return string title, string[] lines, RoboTools.Module|nil module
function UI.ViewTip(node)
  local offer = OfferOf(node)
  local lines = { VIEW_ROW_NOTE }
  if type(node.tip) == "string" and node.tip ~= "" then lines[2] = node.tip end
  local title = offer and offer.titleFor and Core.SafeCall(offer.module, "explaining a view's switch", offer.titleFor,
    node.viewKey, UI.ViewRowOn(node))
  if type(title) ~= "string" or title == "" then title = node.name end
  return title, lines, offer and offer.module
end

-- A view row's dev tooltip lines
---@param node table
---@return table[]
function UI.ViewRowFields(node)
  local offer = OfferOf(node)
  return {
    { "View", node.viewKey },
    { "Part of", node.parentView or "none" },
    { "Shown", tostring(UI.ViewRowOn(node)) },
    { "Always shown", tostring(node.fixed and true or false) },
    { "Offered by", offer and type(offer.module) == "table" and offer.module.title or "none" },
  }
end
