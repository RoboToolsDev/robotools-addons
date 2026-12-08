-- RoboToolsCore, front end: the view rows in a group tree (part of UI/GroupTree.lua, split off for room). A module
-- offers the boxes it shows that are no TSM group through UI.SetViewRows (RT Bags: Suggest, Other, Junk, Full
-- Inventory); a tree made with opts.viewRows lists them among the top-level groups, in the module's own order (ADR
-- 0020, amended 2026-12-08: one order in RT Bags, its settings page and the Group Picker). Since ADR 0022 a view row
-- is a box whose group TSM hasn't got (setup said No, a "Not now" at the sync popup, the group was deleted): a normal
-- row, dim, its sync mark gray (ADR 0018 amended, UAT 1zb r7); its eye is the module's switch for it (none on a box
-- that's always shown); it can be dragged among the top-level rows (UI/GroupTreeDrag.lua). No items drop on it, no
-- menu, no subgroups, until a resync makes its group.

local _, ns = ...
local Core = ns.Core
local UI, Tooltip, Theme = Core.UI, Core.Tooltip, Core.Theme

local VIEW_ROW_NOTE = "Not in TSM yet: Resync and reload makes its group. Until then no items go in it."

-- The view rows the module offers, in its order: { key, label, before, fixed, tip }, or {} when none does
local function OfferedRows()
  local offer = UI.viewRows
  if not (offer and offer.rows) then return {} end
  local rows = Core.SafeCall(offer.module, "reading the bags' views", offer.rows)
  return type(rows) == "table" and rows or {}
end

-- Puts the offered view rows into a tree's rows (TSM.GroupRows' shape: { node, depth, label }), each right above
-- the top-level group it comes before, or at the end. A view's node: { isView = true, viewKey, name, path
-- ("view:<key>", never a TSM group's), children = {}, fixed, tip }.
---@param rows table[]
function UI.AddViewRows(rows)
  for _, view in ipairs(OfferedRows()) do
    if type(view.key) == "string" then
      local node = { isView = true, viewKey = view.key, name = tostring(view.label or view.key),
        path = "view:" .. view.key, children = {}, fixed = view.fixed, tip = view.tip }
      local place = #rows + 1
      for index, shown in ipairs(rows) do
        if view.before and shown.depth == 0 and not shown.node.isView and shown.node.path == view.before then
          place = index
          break
        end
      end
      table.insert(rows, place, { node = node, depth = 0, label = node.name })
    end
  end
end

-- Whether a view row's eye is on
---@param node table a view row's node
---@return boolean
function UI.ViewRowOn(node)
  local offer = UI.viewRows
  if node.fixed then return true end
  if not (offer and offer.isOn) then return false end
  return Core.SafeCall(offer.module, "checking a view's switch", offer.isOn, node.viewKey) and true or false
end

-- Flips a view row's eye (not one that's always shown)
---@param node table
function UI.FlipViewRow(node)
  local offer = UI.viewRows
  if node.fixed or not (offer and offer.set) then return end
  Core.SafeCall(offer.module, "switching a view", offer.set, node.viewKey, not UI.ViewRowOn(node))
end

-- Moves a view row next to a top-level row (beside = { view = key } or { path = a group's path }; below = after it)
---@param node table
---@param beside table
---@param below boolean
function UI.PlaceViewRow(node, beside, below)
  local offer = UI.viewRows
  if not (offer and offer.place) then return end
  Core.SafeCall(offer.module, "moving a view among your groups", offer.place, node.viewKey, beside, below)
end

-- A view row's eye tooltip
---@param owner Frame
---@param node table
function UI.ShowViewTip(owner, node)
  local offer = UI.viewRows
  Tooltip.Show(owner, function(tooltip)
    tooltip:AddLine(node.name, Theme.Color("accent"))
    Tooltip.AddWrapped(tooltip, VIEW_ROW_NOTE)
    if type(node.tip) == "string" and node.tip ~= "" then Tooltip.AddWrapped(tooltip, node.tip) end
  end, { module = offer and offer.module })
end

-- A view row's dev tooltip lines
---@param node table
---@return table[]
function UI.ViewRowFields(node)
  local offer = UI.viewRows
  return {
    { "View", node.viewKey },
    { "Shown", tostring(UI.ViewRowOn(node)) },
    { "Always shown", tostring(node.fixed and true or false) },
    { "Offered by", offer and type(offer.module) == "table" and offer.module.title or "none" },
  }
end
