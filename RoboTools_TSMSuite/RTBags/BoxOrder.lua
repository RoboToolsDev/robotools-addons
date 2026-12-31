-- RT Bags: the order of the boxes, and which ones are folded. Makes no frames

local _, ns = ...
local Core, M = ns.Core, ns.RTBags

-- The order when nothing is saved. GROUPS is the spot after the last group's box that isn't Keys
local GROUPS = "*groups*"
local DEFAULT_ORDER = { "gear", "actions", "dns", "quest", GROUPS, "junk", "all", "keys" }
-- The built-in boxes. Each sits where the player put it, until a top-level TSM group has its job
local IS_BUILT_IN = {}
for _, key in ipairs(DEFAULT_ORDER) do
  if key ~= GROUPS then
    IS_BUILT_IN[key] = true
  end
end

local SUGGEST_BOX, SUGGEST_ROW = "actions", "suggest" -- the Suggest box's key, and its checkbox's row
-- No Suggestion's row. It never has a TSM group, and Suggest's switch leaves it alone
local NO_SUGGESTION_ROW = "other"
local NO_SUGGESTION_TYPE = "nosuggestion" -- in Config.GROUP_TYPES
-- What starts folded on a new install: the boxes you keep things in, but Other only in the bank
local FOLDED_AT_START = {
  bags = { gear = true, quest = true, keys = true },
  bank = { gear = true, quest = true, keys = true, dns = true },
}

--- Get a box's checkbox row: its own key, except the Suggest box's
function M.GetRowKey(boxKey)
  return boxKey == SUGGEST_BOX and SUGGEST_ROW or boxKey
end

--- Check whether a box is one of RoboTools' default groups, for the "(RT)" on its heading
---@param boxKey string
---@return boolean
function M.IsDefaultBox(boxKey)
  if IS_BUILT_IN[boxKey] then
    return true
  end

  for _, topBox in ipairs(M.GetTopBoxes()) do
    if topBox.key == boxKey or M.GetBoxKey(topBox.path) == boxKey then
      return Core.DNSGroup.IsDefault(topBox.path)
    end
  end

  return false
end

--- Get the order the page last saved
local function GetSavedOrder()
  local saved = M.db and M.db.global
  local order = saved and saved.boxOrder
  if type(order) == "table" and #order > 0 then
    return order
  end

  return nil
end

--- Find where a key is in a list
local function FindIndex(list, key)
  for index, entry in ipairs(list) do
    if entry == key then
      return index
    end
  end
end

--- Put the built-in boxes among the groups' boxes, each right after the one it follows in the saved order
---@param groupKeys string[]
---@return string[]
function M.OrderBoxes(groupKeys)
  local orderedKeys, isGroup, placedKeys = {}, {}, {}
  for _, key in ipairs(groupKeys) do
    orderedKeys[#orderedKeys + 1], isGroup[key], placedKeys[key] = key, true, true
  end

  local function InsertAfter(anchor, key)
    local anchorIndex = anchor and FindIndex(orderedKeys, anchor) or 0
    table.insert(orderedKeys, anchorIndex + 1, key)
    placedKeys[key] = true
  end

  local function FindLastGroupBox()
    for index = #orderedKeys, 1, -1 do
      if isGroup[orderedKeys[index]] and orderedKeys[index] ~= "keys" then
        return orderedKeys[index]
      end
    end
  end

  --- Put a box right after the nearest one above it in the list that has its place already
  local function PlaceBuiltIn(key, list)
    local keyIndex = FindIndex(list, key)
    for indexAbove = (keyIndex or 1) - 1, 1, -1 do
      local entry = list[indexAbove]
      if entry == GROUPS then
        local lastGroupKey = FindLastGroupBox()
        if lastGroupKey then
          return InsertAfter(lastGroupKey, key)
        end
      elseif placedKeys[entry] then
        return InsertAfter(entry, key)
      end
    end

    InsertAfter(nil, key)
  end

  -- The saved order first. A box it doesn't name takes its default place
  for _, list in ipairs({ GetSavedOrder() or DEFAULT_ORDER, DEFAULT_ORDER }) do
    for _, key in ipairs(list) do
      if IS_BUILT_IN[key] and not placedKeys[key] then
        PlaceBuiltIn(key, list)
      end
    end
  end

  return orderedKeys
end

--- List every box in order for the RT Bags page, on or off
---@return table[]
function M.GetPageBoxes()
  local labelOfBox = {}
  -- Before GetTopBoxes: this reads TSM's groups again
  for _, row in ipairs(M.GetGroupRows()) do
    labelOfBox[M.GetBoxKey(row.path)] = row.label
  end

  local groupKeys, pathOf = {}, {}
  for _, topBox in ipairs(M.GetTopBoxes()) do
    groupKeys[#groupKeys + 1], pathOf[topBox.key] = topBox.key, topBox.path
  end

  local boxes = {}
  for _, key in ipairs(M.OrderBoxes(groupKeys)) do
    local box = { key = key, path = pathOf[key], group = pathOf[key] ~= nil }
    if key == "all" then
      box.label = M.GetAllItemsLabel()
    else
      box.label = labelOfBox[key] or M.GetRowName(M.GetRowKey(key))
    end

    boxes[#boxes + 1] = box
  end

  return boxes
end

--- List the box keys without one of them, and every box by its key
local function ListOtherKeys(boxes, key)
  local order, boxOf = {}, {}
  for _, box in ipairs(boxes) do
    boxOf[box.key] = box
    if box.key ~= key then
      order[#order + 1] = box.key
    end
  end

  return order, boxOf
end

--- Check whether the boxes are in this order already
local function IsSameOrder(boxes, order)
  for index, box in ipairs(boxes) do
    if order[index] ~= box.key then
      return false
    end
  end

  return true
end

--- Find the group a moved group goes beside: above the next group's box, else below the last one (true then)
local function FindNeighborGroup(order, boxOf, targetIndex)
  for index = targetIndex + 1, #order do
    if boxOf[order[index]].group then
      return boxOf[order[index]].path
    end
  end

  for index = targetIndex - 1, 1, -1 do
    if boxOf[order[index]].group then
      return boxOf[order[index]].path, true
    end
  end
end

--- Move a group in TSM to where its box went. False, with the reason told, when it can't
local function MoveGroupWithBox(path, order, boxOf, targetIndex)
  local besidePath, isBelow = FindNeighborGroup(order, boxOf, targetIndex)
  if not besidePath then
    return true
  end

  local _, reason = Core.Order.Move(path, besidePath, isBelow)
  if reason then
    M:Print(reason)
    return false
  end

  return true
end

--- Move a box next to another one. A group's box moves the group in TSM too, at the next Sync
---@param key string
---@param besideKey string
---@param isBelow boolean|nil
---@return boolean
function M.PlaceBox(key, besideKey, isBelow)
  if key == besideKey then
    return false
  end

  local boxes = M.GetPageBoxes()
  local order, boxOf = ListOtherKeys(boxes, key)
  local targetIndex = FindIndex(order, besideKey)
  if not (boxOf[key] and targetIndex) then
    return false
  end

  if isBelow then
    targetIndex = targetIndex + 1
  end

  table.insert(order, targetIndex, key)
  if IsSameOrder(boxes, order) then
    return false
  end

  local movedBox = boxOf[key]
  if movedBox.group and not MoveGroupWithBox(movedBox.path, order, boxOf, targetIndex) then
    return false
  end

  M.db.global.boxOrder = order
  if not M.RebuildGroups() then
    M.Rebuild()
  end

  return true
end

--- Find a top-level group's box key, or nil for a subgroup
local function FindTopBoxKey(path)
  for _, topBox in ipairs(M.GetTopBoxes()) do
    if topBox.path == path then
      return topBox.key
    end
  end
end

--- Move a group next to one with the same parent, as the page's tree drags it
---@param path string
---@param besidePath string
---@param isBelow boolean|nil
---@return boolean
function M.PlaceGroup(path, besidePath, isBelow)
  M.RebuildGroups()
  local key, besideKey = FindTopBoxKey(path), FindTopBoxKey(besidePath)
  if key and besideKey then
    return M.PlaceBox(key, besideKey, isBelow)
  end

  local queuedCount, reason = Core.Order.Move(path, besidePath, isBelow)
  if reason then
    M:Print(reason)
  end

  if not (queuedCount and queuedCount > 0) then
    return false
  end

  if not M.RebuildGroups() then
    M.Rebuild()
  end

  return true
end

--- Check whether a group can go there, so the tree draws its line only where it can
---@param path string
---@param besidePath string
---@param isBelow boolean|nil
---@return boolean
function M.CanPlaceGroup(path, besidePath, isBelow)
  if FindTopBoxKey(path) and FindTopBoxKey(besidePath) then
    return true
  end
  return Core.Order.CanMove(path, besidePath, isBelow) and true or false
end

--- Make No Suggestion's row, under Suggest's group once that's built
local function CreateNoSuggestionPart(groupPath)
  return {
    key = NO_SUGGESTION_ROW,
    label = M.GetRowName(NO_SUGGESTION_ROW),
    tip = M.GetSectionTip(NO_SUGGESTION_ROW),
    noGroup = true,
    under = groupPath,
    groupType = NO_SUGGESTION_TYPE,
  }
end

--- List Suggest's parts as rows under it. Once its group is built, only the ones no TSM group stands for
local function GetSuggestParts(groupPath)
  local builtKeys = {}
  if groupPath then
    for _, key in ipairs(Core.Flags.GetShapeKeys()) do builtKeys[key] = true end
  end

  local parts = {}
  for _, row in ipairs(M.SECTION_LIST.rows()) do
    if row.parent == SUGGEST_ROW and not builtKeys[row.key] then
      parts[#parts + 1] = {
        key = row.key,
        label = row.label,
        tip = M.GetSectionTip(row.key),
        groupType = M.GetSectionRole(row.key),
        noGroup = groupPath and true or nil,
        under = groupPath,
      }
    end
  end

  parts[#parts + 1] = CreateNoSuggestionPart(groupPath)
  return parts
end

--- Make the tree row of a box with no group, Suggest's with its parts under it
local function CreateViewRow(box)
  local viewRow = {
    key = box.key,
    label = box.label,
    tip = M.GetSectionTip(M.GetRowKey(box.key)),
    groupType = M.GetSectionRole(box.key),
  }
  if box.key == SUGGEST_BOX then
    viewRow.children = GetSuggestParts()
  end

  return viewRow
end

--- List the rows of the boxes with no group, each saying which group it goes right above
local function ListViewRows()
  local rows, waitingRows = {}, {}
  for _, box in ipairs(M.GetPageBoxes()) do
    if not box.group then
      local viewRow = CreateViewRow(box)
      rows[#rows + 1], waitingRows[#waitingRows + 1] = viewRow, viewRow
    else
      -- The views so far go right above this group
      for _, viewRow in ipairs(waitingRows) do viewRow.before = box.path end
      waitingRows = {}
    end

    -- Suggest's group has its own subgroups, so only the parts without one go under it
    if box.group and box.key == SUGGEST_BOX then
      local parts = GetSuggestParts(box.path)
      for _, part in ipairs(parts) do rows[#rows + 1] = part end
    end
  end

  return rows
end

--- Find the box a drag in a tree was dropped beside: a view row's, or a group row's
local function FindBesideKey(besidePlace)
  if type(besidePlace) ~= "table" then
    return nil
  end

  if besidePlace.view then
    return besidePlace.view
  end

  for _, box in ipairs(M.GetPageBoxes()) do
    if box.group and box.path == besidePlace.path then
      return box.key
    end
  end
end

-- The boxes with no TSM group behind them, as rows for every group tree (UI.SetViewRows)
M.VIEW_ROWS = {
  module = M,
  rows = ListViewRows,
  isOn = function(key) return M.IsRowShown(M.GetRowKey(key)) end,
  set = function(key, isShown)
    M.SetRowShown(M.GetRowKey(key), isShown)
    M.OnSectionsChanged()
  end,
  place = function(key, besidePlace, isBelow)
    local besideKey = FindBesideKey(besidePlace)
    if besideKey and M.PlaceBox(key, besideKey, isBelow) then
      M.OnSectionsChanged()
    end
  end,
}

-- The eye on each group in a group tree: on, the group is a section in your bags
M.GROUP_TOGGLE = {
  module = M,
  title = "Show in your bags",
  tip = "On: this group gets its own section in RT Bags.\n"
    .. "Off: its items go to the nearest group above it that's on, or where the other sections put them.\n"
    .. "It turns the groups under it the same way; each can still be switched on its own after.",
  isOn = function(path) return M.IsGroupShown(path) end,
  --- A group with a job gets the same tip as its checkbox on the RT Bags page
  tipFor = function(path)
    local boxKey = M.GetPathRoleSection(path)
    return boxKey and M.GetSectionTip(M.GetRowKey(boxKey)) or nil
  end,
  hasEye = function() return true end,
  set = function(path, isShown)
    M.SetGroupShown(path, isShown)
    M.OnSectionsChanged()
  end,
  setBranch = function(path, isShown)
    M.SetGroupBranchShown(path, isShown)
    M.OnSectionsChanged()
  end,
}

--- Which boxes are folded, kept apart for the bags and the bank

--- Get the saved folds of the bags or the bank
local function GetCollapsedTable(viewKey)
  local setting = "collapsed"
  if viewKey == "bank" then
    setting = "bankCollapsed"
  end

  if type(M.db.global[setting]) ~= "table" then
    M.db.global[setting] = {}
  end
  return M.db.global[setting]
end

--- Check whether a box or section is folded in this window, as saved or as a new install starts
function M.IsCollapsed(unitKey, viewKey)
  local saved = GetCollapsedTable(viewKey)[unitKey]
  if saved ~= nil then
    return saved == true
  end

  -- Bags from before schema 7 have foldNew off, so every unsaved box stays open
  local startsFolded = FOLDED_AT_START.bags
  if viewKey == "bank" then
    startsFolded = FOLDED_AT_START.bank
  end

  return M.db.global.foldNew == true and startsFolded[unitKey] == true
end

function M.SetCollapsed(unitKey, viewKey, isFolded)
  -- Open is saved too: some boxes start folded, and would fold again at the next login
  GetCollapsedTable(viewKey)[unitKey] = isFolded and true or false
end

function M.ToggleCollapsed(unitKey, viewKey)
  M.SetCollapsed(unitKey, viewKey, not M.IsCollapsed(unitKey, viewKey))
end

--- Get the fold key of a group that stands for no built-in box
local function GetOwnFoldKey(path)
  if Core.FileSystem.GetParent(path) == "" then
    return M.GetBoxKey(path)
  end

  return M.GetGroupSectionKey(path)
end

--- Get the fold key of a group tree's row: a TSM group's path, or "view:<key>"
---@param path string
---@return string
function M.GetFoldKey(path)
  local viewKey = path:match("^view:(.+)$")
  if viewKey then
    return viewKey
  end

  local role = M.GetPathRoleSection(path)
  if role then
    return role
  end

  return GetOwnFoldKey(path)
end

--- Put the folds of groups that another account renamed or moved on their new paths, in the bags and in the bank
---@param moves { from: string, to: string }[]
function M.CarryFolds(moves)
  for _, viewKey in ipairs({ "bags", "bank" }) do
    local collapsed, folds = GetCollapsedTable(viewKey), {}
    for index, move in ipairs(moves) do
      folds[index] = collapsed[GetOwnFoldKey(move.from)]
    end

    -- All off first: one group can take the path another one had
    for _, move in ipairs(moves) do
      collapsed[GetOwnFoldKey(move.from)] = nil
    end
    for index, move in ipairs(moves) do
      -- One with a job folds with its box, wherever it is
      if not M.GetPathRoleSection(move.to) then
        collapsed[GetOwnFoldKey(move.to)] = folds[index]
      end
    end
  end
end

--- List the group tree rows an item in no group stands for, nearest first (the Group Picker's glow)
---@param item table a scan's item
---@return string[] paths
function M.GetTreePaths(item)
  local paths = {}
  local function AddTreePath(sectionKey)
    paths[#paths + 1] = Core.DNSGroup.GetRolePath(M.GetSectionRole(sectionKey)) or ("view:" .. sectionKey)
  end

  local key = item.section or "all"
  AddTreePath(key)
  if key == NO_SUGGESTION_ROW or Core.Flags.Has(key) then
    AddTreePath(SUGGEST_BOX)
  end

  return paths
end

--- Get the outermost folded subgroup above a group in this window, as its fold key
---@param path string
---@param viewKey string
---@return string|nil
function M.FindFoldedGroupAbove(path, viewKey)
  local outermostKey
  local parent = Core.FileSystem.GetParent(path)
  while parent ~= "" and Core.FileSystem.GetParent(parent) ~= "" do
    local key = M.GetFoldKey(parent)
    -- One the bags don't show (its eye off) hides nothing: there'd be no label to open it again
    if M.HasFold(key) and M.IsCollapsed(key, viewKey) then
      outermostKey = key
    end

    parent = Core.FileSystem.GetParent(parent)
  end

  return outermostKey
end

--- Tell the windows and every group tree that a fold changed. Takeover.lua sets this
function M.OnFoldsChanged() end

-- The bags window's folds, offered to every group tree, so a group folds in all of them at once
M.FOLDS = {
  module = M,
  isFolded = function(path)
    local key = M.GetFoldKey(path)
    local saved = GetCollapsedTable("bags")[key]
    if saved ~= nil then
      return saved == true
    end

    -- nil leaves one the bags don't show to the tree
    if M.HasFold(key) then
      return M.IsCollapsed(key, "bags")
    end

    return nil
  end,
  setFolded = function(path, isFolded)
    M.SetCollapsed(M.GetFoldKey(path), "bags", isFolded)
    M.OnFoldsChanged()
  end,
}
