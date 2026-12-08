-- RT Bags: the order of the boxes (RTBags.lua is the module; this is part of it, logic only). One order everywhere
-- (ADR 0020, Robot 2026-12-08): every TSM group's box (Equipment, Quest and Keys included) sits where TSM's numbered
-- order puts it, so a drag in the Group Picker, on the RT Bags page or in /tsm moves it in the bags too. The boxes
-- that are no TSM group (Suggest, Other, Junk, Full Inventory, and Equipment / Quest / Keys before their groups are
-- built) can be dragged too: each is saved as "right after the box above it" (global.boxOrder, the whole order as the
-- page last saved it), so it rides along when the groups move. Nothing saved = the default order.
-- Keys: a group's box is "box:<its plain name, lowercase>", a built-in one its section key ("gear", "quest", "keys",
-- "dns", "junk"), Suggest "actions", Full Inventory "all". Plain names, so numbering a group never loses its place.

local _, ns = ...
local Core, M = ns.Core, ns.RTBags

-- Where the boxes go when nothing is saved: today's order. GROUPS stands for "after the last group box that isn't
-- Keys", so Junk and Full Inventory sit right above Keys, below the player's groups.
local GROUPS = "*groups*"
local DEFAULT_ORDER = { "gear", "actions", "dns", "quest", GROUPS, "junk", "all", "keys" }
-- The boxes that are never a TSM group
M.BOX_VIEWS = { "actions", "dns", "junk", "all" }

-- The order the page last saved (a list of keys), or nil
local function SavedOrder()
  local saved = M.db and M.db.global
  local order = saved and saved.boxOrder
  return type(order) == "table" and #order > 0 and order or nil
end

local function IndexOf(list, key)
  for index, entry in ipairs(list) do
    if entry == key then return index end
  end
end

-- The boxes in order. groupKeys = the TSM groups' boxes in TSM's order (they keep that order among themselves);
-- floatingKeys = the boxes that aren't a top-level TSM group, each put right after the box it follows in the saved
-- order (or the default), skipping any that aren't there. Returns the full list of keys.
---@param groupKeys string[]
---@param floatingKeys string[]
---@return string[]
function M.OrderBoxes(groupKeys, floatingKeys)
  local result, isGroup, placed = {}, {}, {}
  for _, key in ipairs(groupKeys) do
    result[#result + 1], isGroup[key], placed[key] = key, true, true
  end
  local floating = {}
  for _, key in ipairs(floatingKeys) do floating[key] = true end
  local function InsertAfter(anchor, key)
    local after = anchor and IndexOf(result, anchor) or 0
    table.insert(result, after + 1, key)
    placed[key] = true
  end
  local function LastGroupBox()
    for index = #result, 1, -1 do
      if isGroup[result[index]] and result[index] ~= "keys" then return result[index] end
    end
  end
  -- Puts key right after the nearest box above it in `list` that is already placed
  local function Place(key, list)
    local position = IndexOf(list, key)
    for above = (position or 1) - 1, 1, -1 do
      local entry = list[above]
      if entry == GROUPS then
        local last = LastGroupBox()
        if last then return InsertAfter(last, key) end
      elseif placed[entry] then
        return InsertAfter(entry, key)
      end
    end
    InsertAfter(nil, key)
  end
  local saved = SavedOrder()
  for _, list in ipairs({ saved or DEFAULT_ORDER, DEFAULT_ORDER }) do
    for _, key in ipairs(list) do
      if floating[key] and not placed[key] then Place(key, list) end
    end
  end
  for _, key in ipairs(floatingKeys) do -- (one neither list knows: at the end)
    if not placed[key] then result[#result + 1], placed[key] = key, true end
  end
  return result
end

-- Every box the RT Bags page lists, in order, shown or not: { key, label, rowKey (its checkbox's row in
-- M.SECTION_LIST, nil for a group and Full Inventory), list ("parts", "role", "group" or nil: what the list next to
-- its checkbox holds), path and subs (a group's), group = true for a top-level TSM group's box }. Reads TSM's groups
-- again first.
---@return table[]
function M.PageBoxes()
  local groupRows = M.GroupRows() -- (reads the tree again)
  local rowOfBox = {}
  for _, row in ipairs(groupRows) do rowOfBox[M.BoxKey(row.path)] = row end
  local groupKeys, pathOf = {}, {}
  for _, top in ipairs(M.TopBoxKeys()) do
    groupKeys[#groupKeys + 1], pathOf[top.key] = top.key, top.path
  end
  local floatingKeys = {}
  for _, key in ipairs({ "gear", "actions", "dns", "quest", "junk", "all", "keys" }) do
    if not pathOf[key] then floatingKeys[#floatingKeys + 1] = key end
  end
  local boxes = {}
  for _, key in ipairs(M.OrderBoxes(groupKeys, floatingKeys)) do
    local box = { key = key, path = pathOf[key], group = pathOf[key] ~= nil }
    if key == "actions" then
      box.rowKey, box.list = "suggest", "parts"
    elseif key == "all" then
      box.label = M.AllItemsLabel()
    elseif M.ROLE_SECTIONS[key] then
      box.rowKey, box.list = key, "role"
    elseif rowOfBox[key] then
      box.label, box.subs, box.list = rowOfBox[key].label, rowOfBox[key].subs, "group"
    else
      box.rowKey = key
    end
    box.label = box.label or M.RowName(box.rowKey)
    boxes[#boxes + 1] = box
  end
  return boxes
end

-- Moves a box on the RT Bags page next to another (below = right after it). A TSM group's box moves the group in TSM
-- too (its number, Core.Order.Move: waiting for Resync and reload, like any group move); the order the page shows is
-- saved, so the boxes that aren't groups stay where they were dropped. Says why in chat when it can't. Returns whether
-- anything changed.
---@param key string
---@param beside string
---@param below boolean|nil
---@return boolean
function M.PlaceBox(key, beside, below)
  if key == beside then return false end
  local boxes = M.PageBoxes()
  local order, boxOf = {}, {}
  for _, box in ipairs(boxes) do
    boxOf[box.key] = box
    if box.key ~= key then order[#order + 1] = box.key end
  end
  local target = IndexOf(order, beside)
  if not (boxOf[key] and target) then return false end
  if below then target = target + 1 end
  table.insert(order, target, key)
  local unchanged = true
  for index, box in ipairs(boxes) do
    if order[index] ~= box.key then unchanged = false end
  end
  if unchanged then return false end
  local moved = boxOf[key]
  if moved.group then -- (its place among the groups: right above the next group box, else right below the last one)
    local besidePath, groupBelow
    for index = target + 1, #order do
      if boxOf[order[index]].group then besidePath = boxOf[order[index]].path break end
    end
    if not besidePath then
      for index = target - 1, 1, -1 do
        if boxOf[order[index]].group then besidePath, groupBelow = boxOf[order[index]].path, true break end
      end
    end
    if besidePath then
      local _, why = Core.Order.Move(moved.path, besidePath, groupBelow)
      if why then
        M:Print(why)
        return false
      end
    end
  end
  M.db.global.boxOrder = order
  if not M.GroupsChanged() then M.Rebuild() end
  return true
end

-- The boxes that are no TSM group, offered through the core (UI.SetViewRows) as views among a group tree's top-level
-- groups (RT Group Picker's), in the bags' order, with the same names and the same switch as their checkbox on the
-- RT Bags page (ADR 0020, amended 2026-12-08). A view dragged there moves here too (M.PlaceBox).
local VIEW_ROW_KEY = { actions = "suggest" } -- (a view's checkbox row, where its key isn't its row's)
local isView = {}
for _, key in ipairs(M.BOX_VIEWS) do isView[key] = true end
M.VIEW_ROWS = {
  module = M,
  rows = function()
    local rows, waiting = {}, {}
    for _, box in ipairs(M.PageBoxes()) do
      if isView[box.key] then
        local rowKey = VIEW_ROW_KEY[box.key] or box.key
        local view = { key = box.key, label = box.label, fixed = box.key == "all" or nil }
        view.tip = view.fixed and "Every slot, each in its real bag spot. Always shown." or M.SectionTip(rowKey)
        rows[#rows + 1], waiting[#waiting + 1] = view, view
      elseif box.group then -- (the views waiting for a group to sit above: this one)
        for _, view in ipairs(waiting) do view.before = box.path end
        waiting = {}
      end
    end
    return rows
  end,
  isOn = function(key)
    if key == "all" then return true end
    return M.IsRowShown(VIEW_ROW_KEY[key] or key)
  end,
  set = function(key, on)
    if key == "all" then return end
    M.SetRowShown(VIEW_ROW_KEY[key] or key, on)
    M.SectionsChanged()
  end,
  place = function(key, beside, below)
    local besideKey = type(beside) == "table" and beside.view
    if not besideKey and type(beside) == "table" then
      for _, box in ipairs(M.PageBoxes()) do
        if box.group and box.path == beside.path then besideKey = box.key end
      end
    end
    if besideKey and M.PlaceBox(key, besideKey, below) then M.SectionsChanged() end
  end,
}
