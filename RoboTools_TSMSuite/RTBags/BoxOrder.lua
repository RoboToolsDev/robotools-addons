-- RT Bags: the order of the boxes (RTBags.lua is the module; this is part of it, logic only). One order everywhere:
-- every TSM group's box (Equipment, Quest and Keys included) sits where TSM's numbered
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
-- The built-in boxes: each floats (sits where the player put it) until a top-level TSM group has its job
local IS_BUILT_IN = {}
for _, key in ipairs(DEFAULT_ORDER) do
  if key ~= GROUPS then IS_BUILT_IN[key] = true end
end
local SUGGEST_BOX, SUGGEST_ROW = "actions", "suggest" -- the Suggest box's key, and its checkbox's row

-- A built-in box's checkbox row (M.IsRowShown, M.SectionTip...): its own key, except the Suggest box's
function M.RowKeyOf(boxKey)
  return boxKey == SUGGEST_BOX and SUGGEST_ROW or boxKey
end

-- Whether a box in the bags is one of RoboTools' default groups, for the "(RT)" tag on its heading: a built-in box
-- (its group built or not yet, like a view row in a group tree), or the box of a top-level group the core calls a
-- default (Core.DNSGroup.IsDefault). A box of the player's own groups isn't, wherever it sits.
---@param boxKey string
---@return boolean
function M.IsDefaultBox(boxKey)
  if IS_BUILT_IN[boxKey] then return true end
  for _, top in ipairs(M.TopBoxKeys()) do
    if top.key == boxKey or M.BoxKey(top.path) == boxKey then return Core.DNSGroup.IsDefault(top.path) end
  end
  return false
end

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

-- The boxes in order. groupKeys = the TSM groups' boxes in TSM's order (they keep that order among themselves). Every
-- built-in box that isn't one of them floats: it goes right after the box it follows in the saved order (or the
-- default), skipping any that aren't there. Returns the full list of keys.
---@param groupKeys string[]
---@return string[]
function M.OrderBoxes(groupKeys)
  local result, isGroup, placed = {}, {}, {}
  for _, key in ipairs(groupKeys) do
    result[#result + 1], isGroup[key], placed[key] = key, true, true
  end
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
  -- (the saved order first; a built-in box it doesn't name takes its default place)
  for _, list in ipairs({ SavedOrder() or DEFAULT_ORDER, DEFAULT_ORDER }) do
    for _, key in ipairs(list) do
      if IS_BUILT_IN[key] and not placed[key] then Place(key, list) end
    end
  end
  return result
end

-- Every box the RT Bags page lists, in order, shown or not: { key, label, path (a group's), group = true for a
-- top-level TSM group's box }. Reads TSM's groups again first.
---@return table[]
function M.PageBoxes()
  local labelOfBox = {}
  for _, row in ipairs(M.GroupRows()) do labelOfBox[M.BoxKey(row.path)] = row.label end -- (reads the tree again)
  local groupKeys, pathOf = {}, {}
  for _, top in ipairs(M.TopBoxKeys()) do
    groupKeys[#groupKeys + 1], pathOf[top.key] = top.key, top.path
  end
  local boxes = {}
  for _, key in ipairs(M.OrderBoxes(groupKeys)) do
    local box = { key = key, path = pathOf[key], group = pathOf[key] ~= nil }
    if key == "all" then
      box.label = M.AllItemsLabel()
    else -- (one of the player's own groups: its name; a built-in box: its row's name)
      box.label = labelOfBox[key] or M.RowName(M.RowKeyOf(key))
    end
    boxes[#boxes + 1] = box
  end
  return boxes
end

-- Moves a box on the RT Bags page next to another (below = right after it). A TSM group's box moves the group in TSM
-- too (its number, Core.Order.Move: waiting for Sync, like any group move); the order the page shows is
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

-- The top-level box a group is, or nil for a subgroup (TSM's groups as they were last read)
local function TopBoxKey(path)
  for _, top in ipairs(M.TopBoxKeys()) do
    if top.path == path then return top.key end
  end
end

-- Moves a group next to one beside it (same parent; below = right after it), as the RT Bags page's tree drags it: a
-- top-level group is its box (M.PlaceBox, so the boxes that are no group stay where they were), a subgroup moves
-- among its neighbors in TSM (its number, Core.Order.Move). Either waits for Sync like any group move.
-- Says why in chat when it can't. Returns whether anything changed.
---@param path string
---@param beside string
---@param below boolean|nil
---@return boolean
function M.PlaceGroup(path, beside, below)
  M.GroupsChanged()
  local key, besideKey = TopBoxKey(path), TopBoxKey(beside)
  if key and besideKey then return M.PlaceBox(key, besideKey, below) end
  local queued, why = Core.Order.Move(path, beside, below)
  if why then M:Print(why) end
  if not (queued and queued > 0) then return false end
  if not M.GroupsChanged() then M.Rebuild() end
  return true
end

-- ============================================================================
-- The setup's RT Bags step (Options.lua draws it in place of the Item Groups tree while the guided setup runs):
-- RoboTools' default boxes, each on or off, and for a new player their order. Its value is a draft until Set up:
-- { defaults = the "Use RT Default Item Groups" box, shown = { [box key] = on }, order = the box keys in the picked
-- order (a new player's only; nil on a rerun, whose step only switches) }. Set up saves the switches and the order,
-- and hands the order to the core, so the setup's TSM Apply makes the groups in it (Core.DNSGroup.SetSetupOrder).
-- ============================================================================

-- RoboTools' default boxes in their default order, and how many come before the player's own groups (the core numbers
-- the groups the same way: Core/OrderPlan.lua's top level)
M.DEFAULT_BOXES = {}
local OWN_GROUPS_AFTER
for _, key in ipairs(DEFAULT_ORDER) do
  if key == GROUPS then
    OWN_GROUPS_AFTER = #M.DEFAULT_BOXES
  else
    M.DEFAULT_BOXES[#M.DEFAULT_BOXES + 1] = key
  end
end

local function SameList(first, second)
  if #first ~= #second then return false end
  for index, key in ipairs(first) do
    if second[index] ~= key then return false end
  end
  return true
end

-- A default box's name on screen (the bags', the RT Bags page's)
---@param key string
---@return string
function M.BoxLabel(key)
  if key == "all" then return M.AllItemsLabel() end
  return M.RowName(M.RowKeyOf(key))
end

-- The default boxes in the order the bags show them now (each once; one the page doesn't list goes at the end)
---@return string[]
function M.DefaultBoxOrder()
  local order, seen = {}, {}
  for _, box in ipairs(M.PageBoxes()) do
    if IS_BUILT_IN[box.key] and not seen[box.key] then order[#order + 1], seen[box.key] = box.key, true end
  end
  for _, key in ipairs(M.DEFAULT_BOXES) do
    if not seen[key] then order[#order + 1] = key end
  end
  return order
end

-- Whether a default box is on in RoboTools' defaults (Junk isn't: M.OFF_BY_DEFAULT)
local function OnByDefault(key)
  return not M.OFF_BY_DEFAULT[M.RowKeyOf(key)]
end

-- The step's value as things are now, so a rerun clears nothing: each box's switch, a new player's order, and the
-- defaults box ticked while every box is as RoboTools' defaults have it (and, for a new player, in the default order).
-- A new player whose TSM profile already holds RoboTools' groups (a reinstall) gets no order: those groups' numbers
-- are the order, and the setup's Apply makes none (Core.DNSGroup.CanPickOrder).
---@param newPlayer boolean a first setup (it can reorder)
---@return table value
function M.SetupGroupsFill(newPlayer)
  local canOrder = newPlayer and Core.DNSGroup.CanPickOrder()
  local value = { shown = {}, order = canOrder and M.DefaultBoxOrder() or nil }
  local asDefaults = true
  for _, key in ipairs(M.DEFAULT_BOXES) do
    value.shown[key] = M.IsRowShown(M.RowKeyOf(key))
    if value.shown[key] ~= OnByDefault(key) then asDefaults = false end
  end
  value.defaults = asDefaults and (value.order == nil or SameList(value.order, M.DEFAULT_BOXES))
  return value
end

-- The defaults box ticked: every box as RoboTools' defaults have it (Junk off), and a new player's order back to the
-- default one
---@param value table
---@return table defaults
function M.SetupGroupsDefaults(value)
  local defaults = { defaults = true, shown = {} }
  for _, key in ipairs(M.DEFAULT_BOXES) do defaults.shown[key] = OnByDefault(key) end
  if type(value) == "table" and value.order then
    defaults.order = {}
    for index, key in ipairs(M.DEFAULT_BOXES) do defaults.order[index] = key end
  end
  return defaults
end

-- What Set up would change for this value: the boxes to switch ({ key, on }), and the order when it is one to keep
-- (it differs from the bags' order now or from the default one), else nil. Reads only.
---@param value table|nil
---@return table[] switches, string[]|nil order
function M.SetupGroupsChanges(value)
  local switches = {}
  if type(value) ~= "table" or type(value.shown) ~= "table" then return switches, nil end
  for _, key in ipairs(M.DEFAULT_BOXES) do
    local on = value.shown[key] ~= false
    if on ~= M.IsRowShown(M.RowKeyOf(key)) then switches[#switches + 1] = { key = key, on = on } end
  end
  local order = value.order
  if type(order) ~= "table" or #order ~= #M.DEFAULT_BOXES
    or (SameList(order, M.DEFAULT_BOXES) and SameList(order, M.DefaultBoxOrder())) then
    order = nil
  end
  return switches, order
end

-- Hands the value's order to the core as the step changes it, so the setup's TSM preview and its Apply make the groups
-- in it (Core.DNSGroup.SetSetupOrder; the setup closing drops it); no order (a rerun's) is the default one
---@param value table|nil
function M.HandOverSetupOrder(value)
  local order = type(value) == "table" and value.order
  if type(order) ~= "table" or #order ~= #M.DEFAULT_BOXES then
    Core.DNSGroup.SetSetupOrder(nil)
    return
  end
  local roles = {}
  for index, key in ipairs(order) do roles[index] = M.SectionRole(key) end
  Core.DNSGroup.SetSetupOrder(roles)
end

-- Set up: the switches saved, and a picked order saved as the bags' order (the player's own groups between the fourth
-- and the fifth box, as the core numbers them) and handed to the core for the setup's TSM Apply, which runs after
-- this in the same click
---@param value table|nil
function M.ApplySetupGroups(value)
  local switches, order = M.SetupGroupsChanges(value)
  if order then
    local saved = {}
    for index, key in ipairs(order) do
      if index == OWN_GROUPS_AFTER + 1 then saved[#saved + 1] = GROUPS end
      saved[#saved + 1] = key
    end
    M.HandOverSetupOrder(value)
    M.db.global.boxOrder = saved
    if not M.GroupsChanged() then M.Rebuild() end
  end
  for _, switch in ipairs(switches) do M.SetRowShown(M.RowKeyOf(switch.key), switch.on) end
  if order or #switches > 0 then M.SectionsChanged() end
end

-- Whether a group can go next to `beside` (the tree draws the line only where it can)
---@param path string
---@param beside string
---@param below boolean|nil
---@return boolean
function M.CanPlaceGroup(path, beside, below)
  if TopBoxKey(path) and TopBoxKey(beside) then return true end
  return Core.Order.CanMove(path, beside, below) and true or false
end

-- The boxes that have no TSM group behind them (RoboTools' own groups not built yet, or one of them deleted), offered
-- through the core (UI.SetViewRows) as views among a group tree's top-level groups (RT Group Picker's), in the bags'
-- order, with the same names and the same switch as their checkbox on the RT Bags page, so the
-- Picker, the page and the bags always list the same things. A view dragged there moves here too (M.PlaceBox).
-- No Suggestion's row in a group tree: a part of the Suggest box with no TSM group, ever (it's what's left once no flag
-- applies). It sits last under Suggest, as a view's part or under Suggest's built group, with its own switch. Suggest's
-- switch leaves it alone (M.SetRowShown: it turns Vendor, Disenchant and AH only). It reads as a default RT row like
-- the rest: the "(RT)" tag and a Group Type of its own, No Suggestion's gold coin.
local NO_SUGGESTION_ROW = "other"
local NO_SUGGESTION_TYPE = "nosuggestion" -- its Group Type (Config.GROUP_TYPES)
local function NoSuggestionPart(under)
  return { key = NO_SUGGESTION_ROW, label = M.RowName(NO_SUGGESTION_ROW), tip = M.SectionTip(NO_SUGGESTION_ROW),
    noGroup = true, under = under, groupType = NO_SUGGESTION_TYPE }
end
-- Suggest's parts (Vendor, Disenchant, AH, then No Suggestion) as its view's children: the rows under it in a group
-- tree, each its own switch (the RT Bags page's Item Groups read like the Group Picker's tree)
local function SuggestParts()
  local parts = {}
  for _, row in ipairs(M.SECTION_LIST.rows()) do
    if row.parent == SUGGEST_ROW then
      parts[#parts + 1] = { key = row.key, label = row.label, tip = M.SectionTip(row.key),
        groupType = M.SectionRole(row.key) }
    end
  end
  parts[#parts + 1] = NoSuggestionPart()
  return parts
end
M.VIEW_ROWS = {
  module = M,
  rows = function()
    local rows, waiting = {}, {}
    for _, box in ipairs(M.PageBoxes()) do
      if not box.group then
        -- (Full Inventory has its switch too, like its group's eye)
        local view = { key = box.key, label = box.label, tip = M.SectionTip(M.RowKeyOf(box.key)),
          groupType = M.SectionRole(box.key) }
        if box.key == SUGGEST_BOX then view.children = SuggestParts() end
        rows[#rows + 1], waiting[#waiting + 1] = view, view
      else -- (the views waiting for a group to sit above: this one)
        for _, view in ipairs(waiting) do view.before = box.path end
        waiting = {}
        -- (Suggest's group built: its subgroups are Vendor, Disenchant and AH, and No Suggestion goes under it)
        if box.key == SUGGEST_BOX then rows[#rows + 1] = NoSuggestionPart(box.path) end
      end
    end
    return rows
  end,
  isOn = function(key)
    return M.IsRowShown(M.RowKeyOf(key))
  end,
  set = function(key, on)
    M.SetRowShown(M.RowKeyOf(key), on)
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
